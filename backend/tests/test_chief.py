"""The nightly chief of staff (Round C, Part 1B): FakeClaude only, so it costs nothing."""

from __future__ import annotations

from dataclasses import replace
from datetime import datetime

from fastapi.testclient import TestClient

from sidekick import chief, morning_brief
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.db import now_iso
from sidekick.pipeline import Deps

NIGHT = datetime(2026, 12, 20, 4, 0).astimezone()


def chief_on(deps, fake) -> Deps:
    settings = replace(deps.settings, chief=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def seed(conn) -> None:
    conn.execute(
        "INSERT INTO captures (id, created_at, mode, transcript, speech, display, data_json,"
        " place, lat, lon) VALUES ('c1', ?, 'note', 'save that', 'Saved.', 'Note saved',"
        " '{\"note\": \"I need to call the landlord about the heater\"}', 'Secret Street 1',"
        " 41.88, -87.63)",
        (now_iso(),),
    )
    conn.execute(
        "INSERT INTO reminders (source, kind, text, due, created_at, who)"
        " VALUES ('promise', 'promise', 'Send the lab report (Priya)', '2026-12-24', ?, 'Priya')",
        (now_iso(),),
    )
    conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at, trigger_kind, trigger_value)"
        " VALUES ('user', 'reminder', 'Buy batteries', ?, 'place', 'Costco')",
        (now_iso(),),
    )
    conn.commit()


def brief(text="Send Priya the lab report today.") -> chief.ChiefBrief:
    return chief.ChiefBrief(brief=text, today=["Send Priya the lab report"], watch=["Heater"])


def test_the_digest_has_the_day_and_reminder_place_names_but_never_a_location(deps):
    seed(deps.conn)
    digest = chief.build_digest(deps.conn)
    assert "call the landlord" in digest and "Send the lab report (Priya)" in digest
    assert "next time at Costco" in digest
    # Collan's rule: place names on reminders only, never where a capture was taken.
    assert "Secret Street" not in digest and "41.88" not in digest and "-87.63" not in digest


def test_the_first_week_runs_both_models_side_by_side_as_batches(deps, fake):
    on = chief_on(deps, fake)
    seed(on.conn)
    assert chief.due_tonight(on.conn, on.settings, now=NIGHT)
    ids = chief.submit(on.conn, on.claude, now=NIGHT)
    models = sorted(fake.batches[i].model for i in ids)
    assert models == ["claude-fable-5-2", "claude-opus-5-5"]
    assert all(fake.batches[i].schema is chief.ChiefBrief for i in ids)
    assert not chief.due_tonight(on.conn, on.settings, now=NIGHT)

    fake.answers = [brief("Opus says send the report."), brief("Fable says send the report.")]
    assert chief.collect(on.conn, on.claude) == 2
    days = chief.recent(on.conn)
    assert len(days) == 1 and len(days[0]["runs"]) == 2
    # Each is logged at the batch rate with the chief's reason.
    reasons = {r[0] for r in on.conn.execute("SELECT reason FROM usage WHERE purpose = 'chief'")}
    assert reasons == {"the nightly chief of staff"}


def test_after_a_week_only_the_picked_model_runs(deps, fake):
    on = chief_on(deps, fake)
    for night in range(chief.COMPARE_NIGHTS):
        day = f"2026-12-{10 + night:02d}"
        for model, picked in (("claude-opus-5-5", 0), ("claude-fable-5-2", 1)):
            on.conn.execute(
                "INSERT INTO chief_runs (day, model, batch_id, status, started_at, picked)"
                " VALUES (?, ?, 'b', 'done', ?, ?)",
                (day, model, now_iso(), picked),
            )
    assert chief.tiers_tonight(on.conn, on.settings) == ["deep"]
    on.conn.execute("UPDATE chief_runs SET picked = (model = 'claude-opus-5-5')")
    assert chief.tiers_tonight(on.conn, on.settings) == ["plan"]


def test_a_pick_marks_one_run_of_the_night(deps, fake):
    on = chief_on(deps, fake)
    chief.submit(on.conn, on.claude, now=NIGHT)
    fake.answers = [brief("From Opus."), brief("From Fable.")]
    chief.collect(on.conn, on.claude)
    runs = chief.recent(on.conn)[0]["runs"]
    fable = next(r for r in runs if r["model"] == "claude-fable-5-2")
    assert chief.pick(on.conn, fable["id"])
    picked = [r["model"] for r in chief.recent(on.conn)[0]["runs"] if r["picked"]]
    assert picked == ["claude-fable-5-2"]
    assert not chief.pick(on.conn, 999)


def test_the_morning_brief_says_the_chiefs_line_first(deps, fake):
    on = chief_on(deps, fake)
    chief.submit(on.conn, on.claude, now=NIGHT)
    fake.answers = [brief("Opus: send Priya the report."), brief("Fable: send Priya the report.")]
    chief.collect(on.conn, on.claude)
    said = morning_brief.brief(on.conn, on.settings, NIGHT)
    # Nothing picked yet: the preferred model (Opus 5.5) speaks.
    assert "Opus: send Priya the report." in said["speech"]
    assert said["cards"][0]["lines"][0] == "Opus: send Priya the report."
    # Off: no line.
    off = morning_brief.brief(on.conn, deps.settings, NIGHT)
    assert "Opus:" not in off["speech"]


def test_the_dashboard_shows_the_two_side_by_side_and_takes_a_pick(deps, fake):
    on = chief_on(deps, fake)
    chief.submit(on.conn, on.claude, now=NIGHT)
    fake.answers = [brief("From Opus."), brief("From Fable.")]
    chief.collect(on.conn, on.claude)
    web = TestClient(create_app(on))
    web.post("/login", data={"token": "test-token"})
    page = web.get("/chief").text
    assert "From Opus." in page and "From Fable." in page
    assert "Opus 5.5" in page and "Fable 5.2" in page and "This one was better" in page
    run_id = chief.recent(on.conn)[0]["runs"][0]["id"]
    done = web.post(f"/chief/{run_id}/pick", follow_redirects=False)
    assert done.status_code == 303
    assert sum(r["picked"] for r in chief.recent(on.conn)[0]["runs"]) == 1


def test_a_find_reply_never_brings_its_place_into_the_digest(deps):
    """The review's catch: "where are my keys" writes the capture's place into its reply."""
    deps.conn.execute(
        "INSERT INTO captures (id, created_at, mode, transcript, speech, display, data_json,"
        " place) VALUES ('f1', ?, 'find', 'where are my keys', 'On the desk.',"
        " 'Last seen at Secret Street 1', '{}', 'Secret Street 1')",
        (now_iso(),),
    )
    deps.conn.commit()
    digest = chief.build_digest(deps.conn)
    assert "where are my keys" in digest and "Secret Street" not in digest


def test_a_model_refused_tonight_is_recorded_and_tried_again(deps, fake):
    on = chief_on(deps, fake)
    on.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens, cache_write_tokens,"
        " cache_read_tokens, cost_usd) VALUES (?, 'x', 'claude-fable-5-2', 0, 0, 0, 0, 0.80)",
        (now_iso(),),
    )
    ids = chief.submit(on.conn, on.claude, now=NIGHT)
    assert [fake.batches[i].model for i in ids] == ["claude-opus-5-5"]
    failed = on.conn.execute("SELECT model, detail FROM chief_runs WHERE status = 'failed'")
    row = failed.fetchone()
    assert row["model"] == "claude-fable-5-2" and "Fable" in row["detail"]
    # Still due: Fable is tried again on the next pass, Opus is not queued twice.
    assert chief.due_tonight(on.conn, on.settings, now=NIGHT)
    on.conn.execute("DELETE FROM usage")
    again = chief.submit(on.conn, on.claude, now=NIGHT)
    assert [fake.batches[i].model for i in again] == ["claude-fable-5-2"]


def test_a_long_brief_is_cut_so_the_due_reminders_still_fit(deps, fake):
    on = chief_on(deps, fake)
    chief.submit(on.conn, on.claude, now=NIGHT)
    long = " ".join(["word"] * 90)
    fake.answers = [brief(long), brief(long)]
    chief.collect(on.conn, on.claude)
    line = chief.morning_line(on.conn, on.settings, NIGHT)
    assert len(line.split()) == chief.MOST_BRIEF_WORDS and line.endswith(".")


def test_only_a_finished_brief_on_a_night_with_two_can_be_picked(deps, fake):
    on = chief_on(deps, fake)
    chief.submit(on.conn, on.claude, now=NIGHT)
    queued = on.conn.execute("SELECT id FROM chief_runs").fetchone()["id"]
    assert not chief.pick(on.conn, queued)
