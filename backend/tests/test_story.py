"""Story reminders (Brain 2.0, feature 3): each reminder says when and in what words it was made."""

from __future__ import annotations

from dataclasses import replace
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import brain_job, story
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.config import Settings, load_settings
from sidekick.db import now_iso
from sidekick.modes.util import local
from sidekick.pipeline import Deps, handle_command
from sidekick.promises import Promise, Promises

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, promises=True, stories=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def promise(what, who=None) -> Promise:
    return Promise(mine=True, who=who, what=what, by=None, done=False)


def reminder_rows(deps):
    return deps.conn.execute("SELECT * FROM reminders ORDER BY id").fetchall()


def tale(deps, row) -> str | None:
    """The story as told at the moment the reminder's own capture was made, so a test that
    runs across local midnight still reads "today at"."""
    capture = deps.conn.execute(
        "SELECT created_at FROM captures WHERE id = ?", (row["capture_id"],)
    ).fetchone()
    stamp = capture["created_at"] if capture else row["created_at"]
    return story.story(deps.conn, row, now=local(stamp))


def seed(deps, fake):
    """A reminder I asked for, a promise caught in a note, and a nightly-review finding with
    nothing saved behind it (the weekly promises line is one)."""
    handle_command(deps, "remind me about the dentist form", [])
    fake.answers = [Promises(items=[promise("Send the lab report", who="Priya")])]
    told = "[12:03:41] Speaker 1: I told Priya I'd send her the lab report."
    handle_command(deps, "save that", [], buffer=told)
    deps.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at) VALUES ('brain', 'other', ?, ?)",
        ("Return the headphones.", now_iso()),
    )
    deps.conn.commit()


def test_it_is_off_by_default_and_then_nothing_changes(deps, fake):
    assert Settings().stories is False
    settings = replace(deps.settings, promises=True)
    on_promises = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    seed(on_promises, fake)
    api = TestClient(create_app(on_promises))
    body = api.get("/v1/brain/reminders", headers=AUTH).json()
    assert [r["story"] for r in body["open"]] == [None, None, None]
    assert brain_job.heads_up(deps.conn, settings.stories) == "Heads up: Return the headphones."


def test_the_switch_comes_from_the_environment(monkeypatch):
    monkeypatch.setenv("SIDEKICK_STORIES", "1")
    assert load_settings().stories is True


def test_each_reminder_says_when_and_in_what_words_it_was_made(on, fake):
    seed(on, fake)
    asked, promised, found = reminder_rows(on)
    assert tale(on, asked).startswith("You asked today at ")
    assert tale(on, asked).endswith(": “remind me about the dentist form”.")
    told = tale(on, promised)
    assert told.startswith("You said that today at ") and ", to Priya: “I told Priya" in told
    # The note's words are quoted without their time stamp, speaker label or final stop.
    assert "[12:03" not in told and "Speaker 1" not in told and told.endswith("lab report”.")
    # A finding with nothing saved behind it has no single moment.
    assert tale(on, found) is None
    body = TestClient(create_app(on)).get("/v1/brain/reminders", headers=AUTH).json()
    assert body["open"][0]["story"] == story.story(on.conn, asked)
    assert TestClient(create_app(on)).get("/v1/status", headers=AUTH).json()["features"]["stories"]


def test_the_story_uses_the_captures_time_and_falls_back_to_the_reminders(on, fake):
    seed(on, fake)
    asked = reminder_rows(on)[0]
    old = (datetime.now(UTC) - timedelta(days=3)).isoformat(timespec="seconds")
    on.conn.execute("UPDATE captures SET created_at = ? WHERE id = ?", (old, asked["capture_id"]))
    on.conn.commit()
    weekday = local(old).strftime("%A")
    assert story.story(on.conn, reminder_rows(on)[0]).startswith(f"You asked on {weekday}: ")
    # A reminder with no capture (the phone's form, say) still has its own time.
    on.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at) VALUES ('me', 'reminder', ?, ?)",
        ("Water the fern", now_iso()),
    )
    on.conn.commit()
    assert tale(on, reminder_rows(on)[-1]).startswith("You asked today at ")
    assert tale(on, reminder_rows(on)[-1]).endswith("M.")


def test_a_reminder_a_mode_set_by_itself_is_not_called_asked_for(on, fake):
    """Plant mode sets the watering day from a photo; the wearer asked about the plant, not for
    the reminder, so the story says so."""
    handle_command(on, "remind me about the dentist form", [])
    row = reminder_rows(on)[0]
    on.conn.execute("UPDATE reminders SET source = 'plant' WHERE id = ?", (row["id"],))
    on.conn.commit()
    assert tale(on, reminder_rows(on)[0]).startswith("Set today at ")


def test_a_long_note_is_quoted_short(on, fake):
    fake.answers = [Promises(items=[promise("Call the plumber")])]
    words = "I'll call the plumber " + "and also " * 40
    handle_command(on, "save that", [], buffer=f"[09:00:00] Speaker 1: {words}")
    told = story.story(on.conn, reminder_rows(on)[0])
    assert told.endswith("…”.") and len(told) < 200


def test_the_heads_up_tells_the_first_finding_with_its_story(on, fake):
    """The nightly review keeps the first capture a finding came from, so the heads-up can say
    where the finding came from; a finding with none (the weekly promises line) is said plain."""
    seed(on, fake)
    note = on.conn.execute("SELECT id FROM captures WHERE mode = 'note'").fetchone()["id"]
    on.conn.execute("DELETE FROM reminders WHERE source = 'brain'")
    on.conn.execute(
        "INSERT INTO reminders (capture_id, source, kind, text, created_at)"
        " VALUES (?, 'brain', 'follow_up', 'Send Priya the lab report.', ?)",
        (note, now_iso()),
    )
    on.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at)"
        " VALUES ('brain', 'promises_week', 'This week you kept 1 promise.', ?)",
        (now_iso(),),
    )
    on.conn.commit()
    said = brain_job.heads_up(on.conn, stories=True)
    opening = "Heads up, 2 things. First: Send Priya the lab report. From what you saved "
    assert said.startswith(opening)
    closing = '“I told Priya I\'d send her the lab report”. Ask "what did I miss" for the rest.'
    assert said.endswith(closing)
    # Both are now told; the plain one would have been said plain.
    assert brain_job.heads_up(on.conn, stories=True) is None
    on.conn.execute("UPDATE reminders SET delivered_at = NULL WHERE kind = 'promises_week'")
    on.conn.commit()
    assert brain_job.heads_up(on.conn, stories=True) == "Heads up: This week you kept 1 promise."
