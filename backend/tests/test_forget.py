"""Forgetting: the right capture, everything when asked, and no trace left in the logs."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import forget
from sidekick.app import create_app
from sidekick.brain_job import BrainFindings, Finding, store_findings
from sidekick.db import now_iso, parse_time
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import handle_command, store_frame

from .test_core import intent
from .test_receipt import receipt

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def api(deps) -> TestClient:
    return TestClient(create_app(deps))


def count(deps, table: str, where: str = "1") -> int:
    return deps.conn.execute(f"SELECT COUNT(*) FROM {table} WHERE {where}").fetchone()[0]


def log(deps, event: str, message: str = "", **data) -> None:
    deps.conn.execute(
        "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
        " VALUES (?, ?, 'info', 'command', ?, ?, ?)",
        (now_iso(), now_iso(), event, message, json.dumps(data)),
    )
    deps.conn.commit()


# --- "forget that" -------------------------------------------------------------------------


def test_forget_that_skips_memory_frames(deps, photo):
    """The review's case: a frame arrives after the capture, and "forget that" took the frame."""
    kept = handle_command(deps, "remember my passport is in the desk drawer")
    assert store_frame(deps, photo, ["desk"], None, None)["stored"]
    r = handle_command(deps, "forget that")
    assert r.data["forgot_id"] == kept.data["capture_id"]
    assert count(deps, "captures", "mode = 'memory'") == 1
    assert count(deps, "items") == 0
    assert count(deps, "search", "text MATCH 'passport'") == 0


def test_forget_that_says_what_it_deleted_without_repeating_it(deps):
    handle_command(deps, "remember my passport is in the desk drawer")
    r = handle_command(deps, "forget that")
    assert r.speech.startswith("Forgot the item note from ")
    # The forget command's own record must not carry the words it just deleted.
    stored = deps.conn.execute(
        "SELECT speech, display, data_json FROM captures WHERE mode = 'forget'"
    ).fetchone()
    assert "passport" not in " ".join(stored).lower()
    assert count(deps, "captures", "transcript LIKE '%passport%'") == 0


def test_forget_that_removes_the_commands_log_lines(deps):
    first = handle_command(deps, "remember my passport is in the desk drawer")
    other = handle_command(deps, "add eggs to my shopping list", command_id="other-command-1")
    cid = first.data["capture_id"]
    log(deps, "start", "remember my passport is in the desk drawer", id=cid)
    log(deps, "reply", "Got it.", id=cid, mode="find")
    deps.conn.execute(
        "INSERT INTO logs (received_at, level, source, event, message, data_json)"
        " VALUES (?, 'info', 'timing', 'release', ?, ?)",
        (now_iso(), cid, json.dumps({"ms": "900"})),
    )
    log(deps, "start", "", id=other.data["capture_id"])
    log(deps, "launch", "build 1")
    # "forget that" takes the newest capture, so forget the older one by ID as the dashboard does.
    assert forget.delete_capture(deps.conn, deps.settings, cid)
    left = [r["event"] for r in deps.conn.execute("SELECT event FROM logs ORDER BY id")]
    assert left == ["start", "launch"]
    assert count(deps, "logs", "message LIKE '%passport%'") == 0


def test_a_finding_built_on_several_captures_goes_with_any_of_them(deps):
    a = handle_command(deps, "remember the shoes are in the hall").data["capture_id"]
    b = handle_command(deps, "remember the receipt is in my wallet").data["capture_id"]
    finding = Finding(
        kind="deadline", text="Return the shoes by Friday", due=None, capture_ids=[a, b]
    )
    assert store_findings(deps.conn, BrainFindings(items=[finding])) == 1
    forget.delete_capture(deps.conn, deps.settings, b)  # the second source, not the first
    assert count(deps, "reminders") == 0


# --- "forget everything" -------------------------------------------------------------------


def seed(deps, fake, photo) -> None:
    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "remember my keys are in the bowl")
    handle_command(deps, "add eggs to my shopping list")
    store_frame(deps, photo, ["kitchen"], None, None)
    log(deps, "start", "old style line with words in it")


def test_forget_everything_asks_first_and_deletes_nothing(deps, fake, photo):
    seed(deps, fake, photo)
    r = handle_command(deps, "forget everything")
    assert r.data["confirm"] == "forget_everything" and r.data["forgot"] == 0
    assert "4 captures" in r.speech and "Say yes" in r.speech
    assert count(deps, "captures", "mode != 'forget'") == 4


def test_forget_everything_after_yes_deletes_all_of_it(deps, fake, photo):
    seed(deps, fake, photo)
    handle_command(deps, "forget everything")
    r = handle_command(deps, "Yes.")
    assert r.data["mode"] == "forget" and r.data["forgot_scope"] == "everything"
    assert r.data["forgot"] == 5  # four captures and the question itself
    assert [row["mode"] for row in deps.conn.execute("SELECT mode FROM captures")] == ["forget"]
    for table in ("receipts", "receipt_items", "items", "shopping_list", "logs", "reminders"):
        assert count(deps, table) == 0, table
    assert count(deps, "search", "text MATCH 'walmart OR keys OR eggs OR kitchen'") == 0
    assert not any(p.is_file() for p in deps.settings.images_dir.rglob("*"))
    # The spending record stays, with no link to what was deleted.
    assert count(deps, "usage") == 1 and count(deps, "usage", "capture_id IS NOT NULL") == 0


def test_anything_but_yes_cancels_forget_everything(deps, fake, photo):
    seed(deps, fake, photo)
    handle_command(deps, "forget everything")
    handle_command(deps, "read my shopping list")
    fake.answers = [intent("ask"), AskAnswer(speech="Yes to what?", full="Yes to what?")]
    r = handle_command(deps, "yes")
    assert r.data.get("forgot_scope") != "everything"
    assert count(deps, "receipts") == 1 and count(deps, "items") == 1


def test_forget_that_cancels_a_waiting_forget_everything(deps, fake, photo):
    seed(deps, fake, photo)
    handle_command(deps, "forget everything")
    handle_command(deps, "forget that")
    assert not forget.confirm_pending(deps.conn)
    assert count(deps, "receipts") == 1


def test_yes_too_late_deletes_nothing(deps, fake, photo):
    seed(deps, fake, photo)
    handle_command(deps, "forget everything")
    stale = (datetime.now(UTC) - timedelta(seconds=forget.CONFIRM_SECONDS + 5)).isoformat()
    deps.conn.execute(
        "UPDATE settings_kv SET updated_at = ? WHERE key = ?", (stale, forget.PENDING_KEY)
    )
    deps.conn.commit()
    fake.answers = [intent("ask"), AskAnswer(speech="Yes to what?", full="Yes to what?")]
    handle_command(deps, "yes")
    assert count(deps, "receipts") == 1


def test_forget_today_takes_frames_and_todays_logs(deps, fake, photo):
    seed(deps, fake, photo)
    r = handle_command(deps, "forget today")
    assert r.data["forgot"] == 4 and r.data["forgot_scope"] == "today"
    assert count(deps, "captures", "mode = 'memory'") == 0
    assert count(deps, "logs") == 0


def test_old_app_logs_are_pruned_with_retention(deps):
    log(deps, "launch", "new")
    old = (datetime.now(UTC) - timedelta(days=forget.LOG_RETENTION_DAYS + 1)).isoformat()
    deps.conn.execute(
        "INSERT INTO logs (received_at, level, source, event, message, data_json)"
        " VALUES (?, 'info', 'app', 'launch', 'old', '{}')",
        (old,),
    )
    deps.conn.commit()
    forget.run_retention(deps.conn, deps.settings)
    assert [r["message"] for r in deps.conn.execute("SELECT message FROM logs")] == ["new"]


# --- times from the phone ------------------------------------------------------------------


def test_times_are_stored_as_utc_or_refused():
    assert parse_time("2026-12-15T08:03:00-06:00") == "2026-12-15T14:03:00+00:00"
    assert parse_time("2026-12-15T14:03:00Z") == "2026-12-15T14:03:00+00:00"
    assert parse_time("2026-12-15T14:03:00") == "2026-12-15T14:03:00+00:00"
    assert parse_time(None) is None and parse_time("  ") is None
    for bad in ("not-a-date", "15/12/2026", "2026-13-40T00:00:00Z"):
        with pytest.raises(ValueError):
            parse_time(bad)


def test_a_bad_time_on_a_frame_is_refused_and_the_timeline_still_loads(api, deps, photo):
    """The review's case: time=not-a-date was stored and every timeline load then failed."""
    files = {"image": ("f.jpg", photo, "image/jpeg")}
    bad = api.post("/v1/frames", headers=AUTH, files=files, data={"time": "not-a-date"})
    assert bad.status_code == 422 and count(deps, "captures") == 0
    good = api.post(
        "/v1/frames", headers=AUTH, files=files, data={"time": "2026-12-15T08:03:00-06:00"}
    )
    assert good.json()["stored"]
    stored = deps.conn.execute("SELECT created_at FROM captures").fetchone()["created_at"]
    assert stored == "2026-12-15T14:03:00+00:00"
    api.post("/login", data={"token": "test-token"})
    assert api.get("/").status_code == 200


def test_a_bad_time_already_in_the_database_does_not_break_the_timeline(api, deps, photo):
    store_frame(deps, photo, ["desk"], None, None)
    deps.conn.execute("UPDATE captures SET created_at = 'not-a-date'")
    deps.conn.commit()
    api.post("/login", data={"token": "test-token"})
    assert api.get("/").status_code == 200


def test_a_bad_time_on_a_command_is_refused(api, deps):
    for path in ("/v1/command", "/v1/command/stream"):
        r = api.post(path, headers=AUTH, data={"transcript": "save that", "time": "yesterday"})
        assert r.status_code == 422, path
    assert count(deps, "captures") == 0
