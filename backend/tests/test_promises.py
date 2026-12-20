"""The commitment catcher (Brain 2.0, feature 1): promises in saved notes become tracked items."""

from __future__ import annotations

from dataclasses import replace
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from sidekick import brain_job, forget, jobs, promises
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.config import Settings, load_settings
from sidekick.fake_claude import FakeBackend, demo_responder
from sidekick.modes import MODES, active
from sidekick.pipeline import Deps, handle_command
from sidekick.promises import Promise, Promises
from sidekick.router import intent_schema, match_keywords

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, promises=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def say(deps, text, **kw):
    return handle_command(deps, text, [], **kw)


def promise(what, who=None, by=None, mine=True, done=False) -> Promise:
    return Promise(mine=mine, who=who, what=what, by=by, done=done)


def seed_fortnight(on, fake):
    """Five saved notes over a fortnight: three promises planted among decoys. The model's
    answers are what the real one is expected to say about each note."""
    thursday = (datetime.now().astimezone() + timedelta(days=3)).date().isoformat()
    fake.answers = [
        Promises(items=[promise("Send the lab report", who="Priya", by=thursday)]),
        Promises(items=[]),  # "just thinking out loud about dinner"
        Promises(items=[promise("Bring the charger to the game", who="Jake")]),
        Promises(items=[]),  # "I should clean the garage": a plan, not a promise
        Promises(items=[promise("Pay back the forty dollars", who="Sam", mine=False)]),
    ]
    notes = [
        "I told Priya I'd send her the lab report by Thursday.",
        "Nothing much, just thinking out loud about dinner.",
        "Jake, I'll bring the charger to the game.",
        "I should really clean the garage some weekend.",
        "Sam said he'd pay me back the forty dollars.",
    ]
    for n, words in enumerate(notes):
        say(on, "save that", buffer=f"[12:0{n}:00] Speaker 1: {words}")


# --- the switch --------------------------------------------------------------------------------


def test_it_is_off_by_default_and_a_note_is_then_only_saved(deps, fake):
    assert Settings().promises is False
    assert "promise" in MODES and "promise" not in active(deps.settings)
    reply = say(deps, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the report.")
    assert reply.speech == "Saved." and "promises" not in reply.data
    assert fake.calls == []
    assert promises.open_promises(deps.conn) == []
    # Off, "I sent Priya the report" is no phrase of the catcher's: the router decides.
    assert match_keywords("I sent Priya the report", active(deps.settings)) is None


def test_the_switch_comes_from_the_environment(monkeypatch):
    monkeypatch.setenv("SIDEKICK_PROMISES", "1")
    assert load_settings().promises is True
    monkeypatch.setenv("SIDEKICK_PROMISES", "0")
    assert load_settings().promises is False


def test_status_shows_the_switch(on):
    body = TestClient(create_app(on)).get("/v1/status", headers=AUTH).json()
    assert body["features"]["promises"] is True


# --- catching ----------------------------------------------------------------------------------


def test_a_fortnight_of_notes_yields_the_three_planted_promises_and_no_decoy(on, fake):
    seed_fortnight(on, fake)
    rows = promises.open_promises(on.conn)
    assert [r["text"] for r in rows] == [
        "Send the lab report (Priya)",
        "Bring the charger to the game (Jake)",
        "Sam promised: pay back the forty dollars",
    ]
    assert [r["who"] for r in rows] == ["Priya", "Jake", "Sam"]
    assert [r["kind"] for r in rows] == ["promise", "promise", "promised_to_me"]
    assert rows[0]["due"] and rows[1]["due"] is None
    assert all(r["source"] == "promise" for r in rows)
    # Each promise points at the note it came from.
    notes = {r["id"] for r in on.conn.execute("SELECT id FROM captures WHERE mode = 'note'")}
    assert all(r["capture_id"] in notes for r in rows)
    # One fast-model call per note, each on the words the phone sent and nothing else.
    assert len(fake.calls) == 5
    assert all(c.model == "claude-haiku-5-5" and not c.images for c in fake.calls)
    assert "lab report" in fake.calls[0].text and "<captured>" in fake.calls[0].text
    for text in ("dinner", "garage", "running"):
        assert not any(text in r["text"].lower() for r in rows)


def test_the_note_reply_says_what_was_caught(on, fake):
    thursday = (datetime.now().astimezone() + timedelta(days=3)).date().isoformat()
    fake.answers = [Promises(items=[promise("Send the lab report", who="Priya", by=thursday)])]
    reply = say(on, "save that", buffer="[12:00:00] Speaker 1: I told Priya I'd send it.")
    assert reply.speech == "Saved. 1 promise noted: Send the lab report (Priya)."
    assert reply.display.endswith("1 promise noted: Send the lab report (Priya).")
    assert reply.data["promises"] == ["Send the lab report (Priya)"] and reply.data["saved"]


def test_on_the_stream_saved_is_said_before_the_model_and_the_catch_follows(on, fake):
    from sidekick.speech_stream import leftover

    fake.answers = [Promises(items=[promise("Send the lab report", who="Priya")])]
    heard: list[str] = []
    reply = say(
        on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya it.", on_speech=heard.append
    )
    assert heard == ["Saved."]
    assert leftover(reply.speech, heard) == "1 promise noted: Send the lab report (Priya)."
    # A note with nothing in it is still said once, with nothing left over.
    fake.answers = [Promises(items=[])]
    heard.clear()
    reply = say(on, "save that", buffer="[12:01:00] Speaker 1: dinner", on_speech=heard.append)
    assert heard == ["Saved."] and leftover(reply.speech, heard) == ""


def test_a_fact_remembered_is_read_too_but_not_a_spot_or_a_rule(on, fake):
    fake.answers = [Promises(items=[promise("Pay Jake twenty dollars", who="Jake")])]
    reply = say(on, "remember that I owe Jake twenty dollars")
    assert reply.data["promises"] == ["Pay Jake twenty dollars (Jake)"]
    # A spot ("my keys are on the desk") and a rule hold no promise; no model call is made.
    say(on, "remember my keys are on the desk")
    say(on, "my rule for today is two trades")
    assert len(fake.calls) == 1


def test_the_same_promise_saved_twice_is_one_item(on, fake):
    fake.answers = [
        Promises(items=[promise("Send the lab report", who="Priya")]),
        Promises(items=[promise("send the lab reports", who="Priya")]),
    ]
    say(on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the lab report.")
    reply = say(on, "save that", buffer="[12:05:00] Speaker 1: I'll send Priya the lab report.")
    assert len(promises.open_promises(on.conn)) == 1
    # Dec 19 phone test: a match got only "Saved.", as if nothing was caught. It names the
    # promise as the list words it, and adds nothing.
    assert reply.speech == "Saved. Already noted: Send the lab report (Priya)."
    assert reply.data["already"] == ["Send the lab report (Priya)"]
    assert reply.data["promises"] == [] and reply.data["kept"] == []


def test_a_second_save_that_rereads_a_promise_with_its_date_is_one_item(on, fake):
    """Dec 19 phone test: "save that" a minute later re-caught "I'll send Priya the lab report
    by Thursday" from the buffer, worded a little differently, and listed it twice."""
    fake.answers = [
        Promises(items=[promise("Send the lab report", who="Priya", by="2026-12-24")]),
        Promises(items=[promise("Send the lab report by Thursday", who="Priya")]),
    ]
    say(on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the lab report by Thursday.")
    again = say(
        on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the lab report by Thursday."
    )
    assert [r["text"] for r in promises.open_promises(on.conn)] == ["Send the lab report (Priya)"]
    assert again.speech.endswith("Already noted: Send the lab report (Priya).")


def test_a_new_promise_and_one_already_listed_are_both_said():
    said = promises.spoken(["Call Mom"], [], ["Send the lab report (Priya)"])
    assert said == "1 promise noted: Call Mom. Already noted: Send the lab report (Priya)."


def test_a_promise_kept_today_is_not_caught_again_but_a_new_one_for_the_same_person_is(on, fake):
    fake.answers = [
        Promises(items=[promise("Send the lab report", who="Priya")]),
        Promises(
            items=[
                promise("Send the lab report", who="Priya"),
                promise("Send the slides", who="Priya"),
                promise("Send the lab report", who="Jake"),
            ]
        ),
    ]
    say(on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the lab report.")
    promises.close(on.conn, promises.open_promises(on.conn)[0]["id"])
    say(on, "save that", buffer="[12:01:00] Speaker 1: I'll send Priya the lab report.")
    assert sorted(r["text"] for r in promises.open_promises(on.conn)) == [
        "Send the lab report (Jake)",
        "Send the slides (Priya)",
    ]


def test_a_promise_kept_more_than_a_day_ago_can_be_made_again(on, fake):
    fake.answers = [
        Promises(items=[promise("Water the plants", who="Sam")]),
        Promises(items=[promise("Water the plants", who="Sam")]),
    ]
    say(on, "save that", buffer="[12:00:00] Speaker 1: I'll water the plants for Sam.")
    row = promises.open_promises(on.conn)[0]
    two_days = (datetime.now(UTC) - timedelta(days=2)).isoformat(timespec="seconds")
    on.conn.execute("UPDATE reminders SET done_at = ? WHERE id = ?", (two_days, row["id"]))
    on.conn.commit()
    say(on, "save that", buffer="[12:00:00] Speaker 1: I'll water the plants for Sam.")
    assert len(promises.open_promises(on.conn)) == 1


def test_same_promise_reads_wordings_not_people():
    assert promises.same_promise(
        "Send the lab report (Priya)", "Send the lab report by Thursday (Priya)"
    )
    assert promises.same_promise("send the lab reports", "Send the lab report")
    assert not promises.same_promise("Send the slides (Priya)", "Send the lab report (Priya)")
    assert not promises.same_promise("Call", "Call the bank")
    # The name is not a shared word: a bare verb does not swallow a longer task.
    assert not promises.same_promise("Email (Priya)", "Email the invoice (Priya)", "Priya")
    assert not promises.same_promise("Call (Mom)", "Call about the lease (Mom)", "Mom")
    assert promises.same_promise(
        "Send the report (Priya)", "Send the report today (Priya)", "Priya"
    )


def test_a_model_failure_leaves_the_note_saved_and_nothing_else(on, fake):
    from sidekick.claude_client import ClaudeError

    fake.answers = [ClaudeError("The model gave no usable answer.")]
    reply = say(on, "save that", buffer="[12:00:00] Speaker 1: I'll send Priya the report.")
    assert reply.speech == "Saved." and reply.data["saved"] is True
    assert promises.open_promises(on.conn) == []


def test_the_models_words_are_tidied_and_capped(on, fake):
    many = [promise(f"Do thing {n}", who="x" * 50 + "1!") for n in range(8)]
    fake.answers = [Promises(items=many)]
    say(on, "save that", buffer="[12:00:00] Speaker 1: a note with far too many promises")
    rows = promises.open_promises(on.conn)
    assert len(rows) == promises.MOST_PER_NOTE
    assert rows[0]["who"] == "X" + "x" * 29 and "!" not in rows[0]["text"]
    assert promises._name("mcDonald") == "McDonald" and promises._name("  ") is None
    assert promises.text_for(promise("  ", who="A")) == ""
    assert promises.text_for(promise("bring the charger", mine=False)) == (
        "Promised to you: Bring the charger"
    )


# --- closing -----------------------------------------------------------------------------------


def test_i_sent_it_closes_the_promise_it_matches(on, fake):
    seed_fortnight(on, fake)
    reply = say(on, "I sent Priya the lab report")
    assert reply.data["mode"] == "promise" and reply.data["kept"] == ["Send the lab report (Priya)"]
    assert reply.speech == "Kept: Send the lab report (Priya)."
    assert [r["who"] for r in promises.open_promises(on.conn)] == ["Jake", "Sam"]
    assert len(fake.calls) == 5  # no model call to close one


def test_mark_done_and_the_reminders_tick_close_a_promise_too(on, fake):
    seed_fortnight(on, fake)
    reply = say(on, "mark the charger done")
    assert reply.data["mode"] == "brain" and reply.speech.startswith("Done: Bring the charger")
    api = TestClient(create_app(on))
    sam = next(r for r in promises.open_promises(on.conn) if r["who"] == "Sam")
    body = api.post(f"/v1/brain/reminders/{sam['id']}", headers=AUTH, data={"done": "true"})
    assert body.status_code == 200
    assert [r["who"] for r in promises.open_promises(on.conn)] == ["Priya"]


def test_a_note_that_says_it_was_done_closes_the_promise(on, fake):
    seed_fortnight(on, fake)
    fake.answers = [Promises(items=[promise("Send the lab report", who="Priya", done=True)])]
    reply = say(on, "save that", buffer="[13:00:00] Speaker 1: Sent Priya the lab report.")
    assert reply.speech == "Saved. Kept: Send the lab report (Priya)."
    assert reply.data["kept"] == ["Send the lab report (Priya)"]
    assert [r["who"] for r in promises.open_promises(on.conn)] == ["Jake", "Sam"]


def test_closing_matches_the_verb_and_the_name_as_a_whole_word_and_only_my_own(on, fake):
    seed_fortnight(on, fake)
    fake.answers = [Promises(items=[promise("Return the headphones", who="Al")])]
    say(on, "save that", buffer="[12:10:00] Speaker 1: Al, I'll return the headphones.")
    # The past tense finds the instruction: "returned" is "Return".
    reply = say(on, "I returned the headphones")
    assert reply.data["kept"] == ["Return the headphones (Al)"]
    # "Al" is not in "already": a name counts only as a whole word.
    assert promises.match_open(on.conn, "I already handed in the form") is None
    # What I did never closes what someone promised me; the tick and "mark done" still can.
    assert promises.match_open(on.conn, "I paid Sam back the forty dollars") is None
    assert say(on, "I paid Sam back").data["kept"] == []
    sam = promises.match_open(on.conn, "Sam paid me the forty dollars", kind="promised_to_me")
    assert sam is not None and sam["who"] == "Sam"


def test_a_statement_that_matches_no_promise_says_so(on, fake):
    seed_fortnight(on, fake)
    reply = say(on, "I paid the electricity bill")
    assert reply.data["mode"] == "promise" and reply.data["kept"] == []
    assert reply.speech == "I don't have a promise about that."
    assert len(promises.open_promises(on.conn)) == 3


def test_what_did_i_promise_lists_the_open_ones_for_free(on, fake):
    assert say(on, "what did I promise").speech == "No open promises."
    seed_fortnight(on, fake)
    reply = say(on, "what did I promise?")
    assert reply.data["mode"] == "promise"
    assert reply.speech.startswith("3 open promises: Send the lab report (Priya), due ")
    assert "Sam promised: pay back the forty dollars" in reply.speech  # one sentence, said whole
    assert "said today at" in reply.display
    assert len(fake.calls) == 5


def test_the_phrases_reach_the_mode_only_when_it_is_on_and_never_the_router(on, deps):
    for said in ("I sent Jake the notes", "I've paid Sam back", "I just emailed the report"):
        assert match_keywords(said, active(on.settings)) == "promise", said
        assert match_keywords(said, active(deps.settings)) is None, said
    assert match_keywords("my promises", active(on.settings)) == "promise"
    # A question or a plan is not a closing phrase.
    assert match_keywords("did I send Jake the notes", active(on.settings)) != "promise"
    assert match_keywords("I'll send Jake the notes", active(on.settings)) != "promise"
    # A command that starts with what I did still goes where it went with the switch off: the
    # statement must be the whole command, with none of the other modes' words in it.
    for said in (
        "I paid 40 dollars at Target log this receipt",
        "I returned the headphones, log this receipt",
        "I gave Jake twenty dollars, log this receipt",
        "I fixed the sink, save that",
        "I dropped off the car, where are my keys",
        "I picked up milk, add eggs to my shopping list",
        "I returned it. Forget that",
        "I called mom yesterday, remind me to call her tomorrow",
        "I sent it, what's two plus two",
    ):
        assert match_keywords(said, active(on.settings)) == match_keywords(
            said, active(deps.settings)
        ), said
        assert match_keywords(said, active(on.settings)) != "promise", said
    with pytest.raises(ValidationError):
        intent_schema(active(on.settings))(mode="promise")


# --- what the phone and the rest of the brain see ----------------------------------------------


def test_the_reminders_list_marks_promises_and_the_timeline_counts_the_note(on, fake):
    seed_fortnight(on, fake)
    api = TestClient(create_app(on))
    body = api.get("/v1/brain/reminders", headers=AUTH).json()
    assert [r["promise"] for r in body["open"]] == [True, True, True]
    assert [r["who"] for r in body["open"]] == ["Priya", "Jake", "Sam"]
    assert all(r["found"] is False for r in body["open"])
    # The phone's offline copy carries them like any open reminder.
    copy = api.get("/v1/phone-copy", headers=AUTH).json()
    assert [r["kind"] for r in copy["reminders"]] == ["promise", "promise", "promised_to_me"]
    # The nightly review is told they are on the list, so it does not raise them again.
    digest = brain_job.build_digest(on.conn)
    assert "- Send the lab report (Priya)" in digest


def test_forgetting_the_note_forgets_its_promise(on, fake):
    seed_fortnight(on, fake)
    first = on.conn.execute("SELECT capture_id FROM reminders WHERE who = 'Priya'").fetchone()[
        "capture_id"
    ]
    assert forget.delete_capture(on.conn, on.settings, first)
    assert [r["who"] for r in promises.open_promises(on.conn)] == ["Jake", "Sam"]


# --- the weekly review -------------------------------------------------------------------------


def test_the_weekly_review_counts_kept_and_missed_and_is_said_once(on, fake):
    seed_fortnight(on, fake)
    say(on, "I sent Priya the lab report")
    # Jake's charger was due two days before the review; Sam's forty dollars has no date.
    sunday_evening = datetime(2026, 12, 20, 18, 30).astimezone()
    on.conn.execute(
        "UPDATE reminders SET due = ? WHERE who = 'Jake'",
        ((sunday_evening - timedelta(days=2)).date().isoformat(),),
    )
    on.conn.commit()
    counts = promises.weekly_counts(on.conn, sunday_evening)
    assert counts["kept"] == ["Send the lab report (Priya)"]
    assert counts["missed"] == ["Bring the charger to the game (Jake)"]
    assert counts["coming"] == [] and counts["owed"] == []
    assert promises.weekly_review(on.conn, sunday_evening) == (
        "This week you kept 1 promise and missed 1: Bring the charger to the game (Jake)."
    )
    # It is the next heads-up, said once, and sits on the Brain tab as something found.
    heads_up = brain_job.heads_up(on.conn)
    assert heads_up == (
        "Heads up: This week you kept 1 promise and missed 1: Bring the charger to the game (Jake)."
    )
    assert brain_job.heads_up(on.conn) is None
    # Recorded at the review's own time, so it is not run again that week.
    assert not promises.weekly_due(on.conn, sunday_evening + timedelta(hours=2))
    assert promises.weekly_due(on.conn, sunday_evening + timedelta(days=7))
    body = TestClient(create_app(on)).get("/v1/brain/reminders", headers=AUTH).json()
    assert any(r["found"] and r["text"].startswith("This week you kept") for r in body["open"])


def test_the_weekly_review_runs_on_sunday_evening_once_from_housekeeping(on, fake, monkeypatch):
    sunday_noon = datetime(2026, 12, 20, 12, 0).astimezone()
    sunday_evening = datetime(2026, 12, 20, 18, 30).astimezone()
    assert not promises.weekly_due(on.conn, sunday_noon)
    assert not promises.weekly_due(on.conn, datetime(2026, 12, 19, 19, 0).astimezone())
    assert promises.weekly_due(on.conn, sunday_evening)
    # A PC that was off on Sunday catches up on Monday, but a week is not reviewed on Wednesday.
    assert promises.weekly_due(on.conn, datetime(2026, 12, 21, 10, 0).astimezone())
    assert not promises.weekly_due(on.conn, datetime(2026, 12, 23, 10, 0).astimezone())
    promises.weekly_review(on.conn, datetime(2026, 12, 21, 10, 0).astimezone())
    assert not promises.weekly_due(on.conn, datetime(2026, 12, 22, 10, 0).astimezone())
    assert promises.weekly_due(on.conn, datetime(2026, 12, 27, 18, 0).astimezone())
    on.conn.execute("DELETE FROM reminders WHERE kind = 'promises_week'")
    on.conn.commit()
    monkeypatch.setattr(promises, "weekly_due", lambda conn, now=None: True)
    monkeypatch.setattr(brain_job, "due_tonight", lambda conn, hour=3: False)
    done = jobs.run_once(on)
    assert done["promises_week"] == "(none)"
    # A week with nothing to say is recorded (as done, so it is never said), and not asked
    # again until next Sunday.
    monkeypatch.undo()
    assert not promises.weekly_due(on.conn, datetime.now().astimezone() + timedelta(hours=1))
    assert brain_job.heads_up(on.conn) is None
    week = on.conn.execute("SELECT * FROM reminders WHERE kind = 'promises_week'").fetchone()
    assert week["done_at"] is not None and week["text"] == "(no promises this week)"
    # With the switch off, housekeeping never looks.
    off = Deps(settings=replace(on.settings, promises=False), conn=on.conn, claude=on.claude)
    monkeypatch.setattr(promises, "weekly_due", lambda conn, now=None: True)
    monkeypatch.setattr(brain_job, "due_tonight", lambda conn, hour=3: False)
    assert "promises_week" not in jobs.run_once(off)


def test_kept_counts_only_what_was_closed_this_week(on, fake):
    seed_fortnight(on, fake)
    say(on, "I sent Priya the lab report")
    old = (datetime.now(UTC) - timedelta(days=9)).isoformat(timespec="seconds")
    on.conn.execute("UPDATE reminders SET done_at = ? WHERE who = 'Priya'", (old,))
    on.conn.commit()
    assert promises.weekly_counts(on.conn)["kept"] == []
    assert promises.weekly_text({"kept": [], "missed": [], "coming": [], "owed": []}) == ""
    assert promises.weekly_text({"kept": ["a", "b"], "missed": [], "coming": []}) == (
        "This week you kept 2 promises."
    )
    # What others promised me is never "missed" by me; overdue, it is owed to me.
    on.conn.execute(
        "UPDATE reminders SET due = '2026-01-01' WHERE who = 'Sam'",
    )
    on.conn.commit()
    counts = promises.weekly_counts(on.conn)
    owed = "Sam promised: pay back the forty dollars"
    assert counts["missed"] == [] and counts["owed"] == [owed]
    assert promises.weekly_text(counts) == f"Still owed to you: {owed}."


# --- serve --fake ------------------------------------------------------------------------------


def test_the_canned_backend_finds_a_promise_only_in_a_note_that_makes_one(deps):
    settings = replace(deps.settings, promises=True)
    on = Deps(
        settings=settings,
        conn=deps.conn,
        claude=Claude(FakeBackend(responder=demo_responder), settings, deps.conn),
    )
    plain = say(on, "save that", buffer="[12:00:00] Speaker 1: the dentist moved to Thursday")
    assert plain.speech == "Saved."
    made = say(on, "save that", buffer="[12:01:00] Speaker 1: I'll send Priya the lab report")
    assert made.speech == "Saved. 1 promise noted: Send the lab report (Priya)."
