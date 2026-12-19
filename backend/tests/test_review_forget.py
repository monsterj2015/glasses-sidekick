"""Spaced review: forgetting, the budget, the database and what is logged. The feature's main
tests are in test_review.py."""

from __future__ import annotations

import logging
import sqlite3
from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from sidekick import forget, review
from sidekick.app import create_app
from sidekick.claude_client import Claude, ClaudeError
from sidekick.db import connect
from sidekick.fake_claude import FakeBackend, demo_responder
from sidekick.modes import MODES
from sidekick.modes.games import GameTurn
from sidekick.pipeline import Deps

from .conftest import spend
from .review_helpers import (
    AUTH,
    BINS,
    GATE,
    WIFI,
    everything_stored,
    keep,
    make_due,
    morning,
    rows,
    say,
)


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, review=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


@pytest.fixture
def api(on) -> TestClient:
    return TestClient(create_app(on))


# --- forgetting --------------------------------------------------------------------------------


def test_forgetting_the_note_removes_its_quiz_and_every_reply_that_quoted_it(on, fake, api):
    note = say(on, "remember that the gate code is 4412")
    fake.answers = [GATE]
    kept = say(on, "keep this")
    make_due(on)
    asked = say(on, "review me")
    said = say(on, "I missed that one")
    other = keep(on, fake, "the bins go out on Tuesday", BINS)
    gone = api.delete(f"/v1/captures/{note.data['capture_id']}", headers=AUTH)
    assert gone.status_code == 200
    assert [r["id"] for r in rows(on)] == [other["id"]]
    left = {r["id"] for r in on.conn.execute("SELECT id FROM captures")}
    for reply in (note, kept, asked, said):
        assert reply.data["capture_id"] not in left
    assert other["capture_id"] in left
    assert "4412" not in everything_stored(on) and "gate code" not in everything_stored(on)


def test_forgetting_the_note_removes_a_list_reply_that_named_its_quiz(on, fake, api):
    """ "What am I reviewing" stores the questions and answers it showed. It names quizzes by
    number, not by note, so it is found by those numbers."""
    note = say(on, "remember that the gate code is 4412")
    fake.answers = [GATE]
    say(on, "keep this")
    other = keep(on, fake, "the bins go out on Tuesday", BINS)
    listed = say(on, "what am I reviewing")
    assert "4412" in listed.display and "4412" in everything_stored(on)
    assert api.delete(f"/v1/captures/{note.data['capture_id']}", headers=AUTH).status_code == 200
    stored = everything_stored(on)
    assert "4412" not in stored and "gate code" not in stored
    assert "Tuesday" in stored and [r["id"] for r in rows(on)] == [other["id"]]
    # A list made since names only what is left, and stays when something else is forgotten.
    later = say(on, "my review list")
    say(on, "remember that the spare key is under the mat")
    say(on, "forget that")
    assert on.conn.execute(
        "SELECT 1 FROM captures WHERE id = ?", (later.data["capture_id"],)
    ).fetchone()


def test_a_reply_that_could_not_keep_goes_with_the_note_too(on, fake, api):
    note = say(on, "remember that the gate code is 4412")
    fake.answers = [ClaudeError("Bad output: {'question': 'gate code 4412'}")]
    failed = say(on, "keep this")
    assert failed.data["reason"] == "model" and "error" not in failed.data
    assert failed.data["review_of"] == note.data["capture_id"]
    stored = on.conn.execute(
        "SELECT data_json, display FROM captures WHERE id = ?", (failed.data["capture_id"],)
    ).fetchone()
    assert "4412" not in stored["data_json"] + stored["display"]
    assert api.delete(f"/v1/captures/{note.data['capture_id']}", headers=AUTH).status_code == 200
    assert on.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0] == 0


def test_forget_that_after_keep_this_undoes_the_keep_and_leaves_the_note(on, fake):
    note = say(on, "remember that the gate code is 4412")
    fake.answers = [GATE]
    say(on, "keep this")
    assert len(rows(on)) == 1
    say(on, "forget that")
    assert rows(on) == []
    assert on.conn.execute(
        "SELECT 1 FROM captures WHERE id = ?", (note.data["capture_id"],)
    ).fetchone()
    # Words kept in one go are forgotten in one go.
    fake.answers = [WIFI]
    say(on, "keep in mind that the wifi password at the cabin is trout42")
    say(on, "forget that")
    assert rows(on) == []
    assert on.conn.execute("SELECT COUNT(*) FROM captures WHERE mode = 'review'").fetchone()[0] == 0


def test_forgetting_an_older_keep_command_leaves_a_quiz_that_was_kept_again(on, fake, api):
    """Keep, drop, keep again: the quiz now belongs to the second "keep this". Deleting the
    first command's capture must not take it."""
    say(on, "remember that the gate code is 4412")
    fake.answers = [GATE]
    first = say(on, "keep this")
    say(on, "drop that one")
    second = say(on, "keep this")
    assert second.data["marked"] is True and len(fake.calls) == 1
    (row,) = rows(on)
    assert row["kept_by"] == second.data["capture_id"] and row["retired_at"] is None
    assert api.delete(f"/v1/captures/{first.data['capture_id']}", headers=AUTH).status_code == 200
    assert [r["id"] for r in rows(on)] == [row["id"]]
    assert api.delete(f"/v1/captures/{second.data['capture_id']}", headers=AUTH).status_code == 200
    assert rows(on) == []


def test_forget_today_removes_todays_quiz(on, fake):
    keep(on, fake, "the gate code is 4412", GATE)
    say(on, "what am I reviewing")
    # Stamped far ahead, so they are "today" for the clock on either side of midnight.
    on.conn.execute("UPDATE captures SET created_at = '2999-01-01T00:00:00+00:00'")
    on.conn.commit()
    reply = say(on, "forget today")
    assert reply.data["forgot_scope"] == "today"
    assert rows(on) == [] and "4412" not in everything_stored(on)


def test_forget_everything_leaves_no_quiz(on, fake):
    keep(on, fake, "the gate code is 4412", GATE)
    keep(on, fake, "the bins go out on Tuesday", BINS)
    review.retire(on.conn, rows(on)[0]["id"])
    forget.forget_everything(on.conn, on.settings, skip="nothing")
    assert rows(on) == []
    assert on.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0] == 0


def test_retention_deletes_photos_only_so_a_quiz_outlives_it(on, fake):
    row = keep(on, fake, "the gate code is 4412", GATE)
    forget.run_retention(on.conn, on.settings)
    assert [r["id"] for r in rows(on)] == [row["id"]]


# --- the budget --------------------------------------------------------------------------------


def test_over_budget_keep_in_mind_still_saves_the_words(on, fake):
    """Saving is never lost to the budget: the note is stored, and only the quiz waits."""
    spend(on, 100.0)
    reply = say(on, "keep in mind that the gate code is 4412")
    assert reply.speech.startswith(
        "Saved, but this month's Claude limit is used up, so it isn't kept for review. "
        "Say keep this to try again."
    )
    assert reply.data["saved"] is True and reply.data["note"] == "The gate code is 4412"
    assert reply.data["marked"] is False and reply.data["reason"] == "budget"
    assert "refused" not in reply.data
    assert rows(on) == [] and fake.calls == []
    found = on.conn.execute("SELECT capture_id FROM search WHERE search MATCH '4412'").fetchall()
    assert [r["capture_id"] for r in found] == [reply.data["capture_id"]]


def test_over_budget_only_writing_a_new_quiz_is_refused(on, fake):
    mode = MODES["review"]
    for said in ("keep this", "keep in mind that the gate code is 4412", "got it", "review me"):
        assert mode.free(said), said
    say(on, "remember that the gate code is 4412")
    fake.answers = [GATE]
    say(on, "keep this")
    make_due(on)
    spend(on, 100.0)
    # No model is needed to say it is kept, to drop it, to keep it again or to ask it.
    assert say(on, "keep this").speech.startswith("That one is already kept.")
    assert say(on, "drop that one").data["retired"] is True
    again = say(on, "keep this")
    assert again.data["marked"] is True and "refused" not in again.data
    make_due(on)
    assert say(on, "review me").data["review_id"] == rows(on)[0]["id"]
    # A new quiz needs the model, and that is what is refused.
    newer = say(on, "remember that the bins go out on Tuesday")
    refused = say(on, "keep this")
    assert refused.data["refused"] == "budget" and refused.data["marked"] is False
    assert refused.data["reason"] == "budget"
    assert refused.data["review_of"] == newer.data["capture_id"]
    assert "budget" in refused.speech and len(rows(on)) == 1 and len(fake.calls) == 1


# --- the database ------------------------------------------------------------------------------


def test_two_keeps_of_the_same_note_at_once_leave_one_quiz(on, fake):
    note = say(on, "remember that the gate code is 4412")
    capture_id = note.data["capture_id"]

    def other_keep_lands_first(call):
        # While this "keep this" waits on the model, another one finishes.
        on.conn.execute(
            "INSERT INTO reviews (capture_id, question, answer, step, due_at, created_at)"
            " VALUES (?, 'First?', 'first', 0, ?, ?)",
            (capture_id, review.day_start(morning(), 1), "2026-12-18T09:00:00+00:00"),
        )
        on.conn.commit()
        return GATE

    fake.responder = other_keep_lands_first
    marked = review.mark(on.conn, on.claude, capture_id, "gate code: 4412", now=morning())
    assert marked.status == "already" and marked.row["answer"] == "first"
    assert len(rows(on)) == 1
    with pytest.raises(sqlite3.IntegrityError):
        on.conn.execute(
            "INSERT INTO reviews (capture_id, question, answer, step, due_at, created_at)"
            " VALUES (?, 'q', 'a', 0, 'x', 'x')",
            (capture_id,),
        )


def test_a_database_from_before_the_index_gets_it_and_loses_a_second_quiz(tmp_path):
    path = tmp_path / "older" / "sidekick.db"
    old = connect(path)
    # The table as it first was: no `kept_by`, and nothing to stop two quizzes for one note.
    old.executescript(
        """
        DROP TABLE reviews;
        CREATE TABLE reviews (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            capture_id TEXT NOT NULL REFERENCES captures(id),
            question TEXT NOT NULL, answer TEXT NOT NULL, step INTEGER NOT NULL DEFAULT 0,
            due_at TEXT NOT NULL, created_at TEXT NOT NULL, last_asked_at TEXT, retired_at TEXT
        );
        INSERT INTO captures (id, created_at, mode, transcript, speech, display, data_json)
            VALUES ('note-0001', '2026-12-18T09:00:00+00:00', 'note', 'save that', 'Saved.',
                    '', '{}');
        INSERT INTO reviews (capture_id, question, answer, due_at, created_at)
            VALUES ('note-0001', 'First?', 'first', 'x', 'x'),
                   ('note-0001', 'Again?', 'again', 'x', 'x');
        """
    )
    old.close()
    again = connect(path)
    try:
        kept = again.execute("SELECT * FROM reviews").fetchall()
        assert [r["answer"] for r in kept] == ["first"] and "kept_by" in kept[0].keys()
        indexes = {r["name"]: r["unique"] for r in again.execute("PRAGMA index_list(reviews)")}
        assert indexes.get("reviews_capture") == 1
    finally:
        again.close()


# --- what is logged ----------------------------------------------------------------------------


def test_no_log_line_carries_a_question_or_an_answer(on, fake, api, caplog):
    with caplog.at_level(logging.DEBUG):
        say(on, "remember that the gate code is 4412")
        fake.answers = [GATE]
        say(on, "keep this")
        make_due(on)
        due = api.get("/v1/review/due", headers=AUTH).json()
        assert due["quiz"]["answer"] == "4412"
        api.post(f"/v1/review/{due['quiz']['id']}/asked", headers=AUTH)
        make_due(on)
        assert "4412" in say(on, "review me").speech
        say(on, "what am I reviewing")
        fake.answers = [ClaudeError("Bad output: gate code 4412")]
        say(on, "remember that the bins go out on Tuesday")
        say(on, "keep this")
    logged = "\n".join(
        f"{r.getMessage()} {r.__dict__.get('data', '')} {r.exc_text or ''}" for r in caplog.records
    )
    for words in ("4412", "gate code", "Tuesday", "bins"):
        assert words not in logged, words


# --- with a game going, and with the canned backend --------------------------------------------


def test_mid_game_its_everyday_words_are_still_a_turn_in_the_game(on, fake):
    """ "I missed that one" during trivia is an answer to the host, as it was before the
    switch: without this the keyword rule would end the game."""
    turn = GameTurn(
        speech="Next: capital of Peru?", answered_correctly=None, game_over=False, secret=None
    )
    keep(on, fake, "the gate code is 4412", GATE)
    make_due(on)
    review.asked(on.conn, rows(on)[0]["id"])
    fake.answers = [turn]
    say(on, "let's play trivia")
    fake.answers = [turn]
    reply = say(on, "I missed that one")
    assert reply.data["mode"] == "games" and "game_ended" not in reply.data
    assert rows(on)[0]["step"] == 1
    # A whole sentence to keep is no turn: the game ends and the words are kept.
    fake.answers = [GATE]
    reply = say(on, "keep in mind that the gate code for the side door is 4412")
    assert reply.data["mode"] == "review" and reply.data["game_ended"] is True


def test_the_canned_backend_makes_a_quiz(deps):
    settings = replace(deps.settings, review=True)
    canned = Deps(
        settings=settings,
        conn=deps.conn,
        claude=Claude(FakeBackend(responder=demo_responder), settings, deps.conn),
    )
    say(canned, "remember that the gate code is 4412")
    reply = say(canned, "keep this")
    assert reply.speech == "Kept. I'll quiz you tomorrow: What did you ask me to keep?"
