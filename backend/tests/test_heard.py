"""Autocorrect for misheard commands (Round C finish): the phone-test mishearings, the
question asked before a costly or risky guess, and learning from the wearer's corrections."""

from __future__ import annotations

import json
from dataclasses import replace
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import autocorrect, forget, heard, selftune
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.db import now_iso
from sidekick.modes import active
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import Deps, handle_command
from sidekick.router import intent_schema

AUTH = {"Authorization": "Bearer test-token"}
ANSWER = AskAnswer(speech="Probably not this year.", full="Probably not this year.")


@pytest.fixture
def on(deps, fake) -> Deps:
    """Deep and the coach on, as on Collan's PC."""
    settings = replace(deps.settings, deep=True, coach=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def said(deps, text, **kw):
    """Words from the phone's microphone."""
    return handle_command(deps, text, [], heard=True, **kw)


def ask_route(deps):
    return intent_schema(active(deps.settings))(mode="ask")


def last_mode(deps, mode: str, ago_s: float = 30, transcript: str = "earlier") -> str:
    when = (datetime.now(UTC) - timedelta(seconds=ago_s)).isoformat(timespec="seconds")
    cid = f"earlier-{mode}-{ago_s}".replace(".", "-")
    deps.conn.execute(
        "INSERT INTO captures (id, created_at, mode, transcript, speech, display, data_json)"
        " VALUES (?,?,?,?,'','','{}')",
        (cid, when, mode, transcript),
    )
    deps.conn.commit()
    return cid


# --- sounds ---------------------------------------------------------------------------------


def test_words_that_sound_alike():
    assert heard.sounds("thank", "think") == "near"
    assert heard.sounds("card", "hard") == "near"
    assert heard.sounds("Bria", "Priya") == "near"
    assert heard.sounds("fase", "face") == "near"
    assert heard.sounds("safe", "save") == "near"
    assert heard.sounds("base", "face") == "loose"
    # Only the first sound differs: close, but not enough on its own.
    assert heard.sounds("bank", "think") == "loose"
    assert heard.sounds("sidekick", "sudoku") != "near"
    assert heard.sounds("table", "think") == "none"


# --- the rules, on the phone tests' mishearings -----------------------------------------------


def ctx(**kw) -> heard.Context:
    return heard.Context(**kw)


MODES_ON = {"deep", "coach", "note", "forget", "games", "translate", "ask"}


@pytest.mark.parametrize(
    "text, fixed, asks",
    [
        # Letter-off words ("card" for "hard") on the way to the deep model are asked about
        # here; the pipeline skips the question when deep's own rule already takes the words.
        ("Thank card about whether to refinance", "think hard about whether to refinance", True),
        ("Sidekick, think card: is it fair", "Sidekick, think hard: is it fair", True),
        ("think card", "think hard", True),
        ("next fase", "next face", False),
        ("stop coat ching", "stop coat ching", False),  # two words for one: left alone
        ("safe that", "save that", False),
    ],
)
def test_a_command_phrase_heard_nearly_right_is_put_right(text, fixed, asks):
    out = heard.correct(text, MODES_ON, ctx())
    assert out.transcript == fixed
    assert (out.ask is not None) is asks


def test_a_near_miss_that_would_delete_is_asked_about():
    """Review: "forgot that" deleted the last capture without a word."""
    out = heard.correct("forgot that", MODES_ON, ctx())
    assert out.ask == "Forget that?"


@pytest.mark.parametrize(
    "text",
    [
        "thank card for grandma",  # a note, not a question to think about
        "I think card games are fun",
        "bank card about whether to refinance",  # no context: an ordinary question
        "remind me to buy a thank you card",
        "next week I'll try the base model",
        "give me a hand",  # "hand" and "hint" share two sounds only
        # Review: the puzzle-word rule rewrote everyday words.
        "how long is the drive to Hammond",
        "check the stock price",
        "can you carry this",
        "I want curry for dinner",
        "what does a trophy weigh",
        "remember the fix was trivial",
    ],
)
def test_ordinary_speech_is_left_alone(text):
    out = heard.correct(text, MODES_ON, ctx())
    assert out.transcript == text and out.fix is None and out.ask is None


def test_think_hard_is_not_a_correction_while_deep_is_off():
    out = heard.correct("thank card about it", MODES_ON - {"deep"}, ctx())
    assert out.fix is None


def test_bank_card_is_asked_about_when_the_last_reply_thought_hard():
    """A loose match is taken only with context, and as it would use the deep model, asked."""
    out = heard.correct("bank card about whether to refinance", MODES_ON, ctx(last_mode="deep"))
    assert out.ask == "Think hard about whether to refinance?"
    assert out.fix is not None and out.fix.how == "context" and not out.fix.sure


def test_a_loose_match_that_is_not_costly_runs_without_asking():
    assert heard.correct("next base", MODES_ON, ctx()).fix is None
    out = heard.correct("next base", MODES_ON, ctx(coach_live=True))
    assert out.transcript == "next face" and out.ask is None


def test_a_name_from_the_brain():
    out = heard.correct("remind me to call Bria tomorrow", MODES_ON, ctx(), names=("Priya",))
    assert out.transcript == "remind me to call Priya tomorrow"
    assert out.fix is not None and out.fix.shown() == {
        "said": "Bria",
        "meant": "Priya",
        "how": "name",
    }


def test_two_names_a_vowel_apart_are_two_people():
    """Review: "Don" became "Dan" with Dan and Jan in the Brain."""
    for text in ("remind me to call Don tomorrow", "remind me to call Jen"):
        assert heard.correct(text, MODES_ON, ctx(), names=("Dan", "Jan")).fix is None


def test_a_puzzle_word():
    out = heard.correct("help me with this soduku please", MODES_ON, ctx())
    assert "sudoku" in out.transcript


def test_two_phrases_that_fit_equally_are_left_to_the_fast_model(monkeypatch, deps, fake):
    monkeypatch.setattr(
        heard,
        "COMMANDS",
        (("next table", "coach", heard.STANDS_ALONE), ("next cable", "games", heard.STANDS_ALONE)),
    )
    fake.answers = [heard.Pick(choice=1)]
    out = heard.correct("next gable", MODES_ON, ctx(), claude=deps.claude)
    assert out.transcript == "next table" and out.fix.how == "model"
    assert len(fake.calls) == 1 and fake.calls[0].schema is heard.Pick


# --- in the pipeline --------------------------------------------------------------------------


def test_thank_card_runs_as_think_hard_and_the_card_says_what_was_heard(on, fake):
    fake.answers = [ANSWER]
    reply = said(on, "Thank card about whether to refinance")
    assert reply.data["mode"] == "deep"
    assert reply.data["heard"] == {"said": "Thank card", "meant": "think hard", "how": "rule"}


def test_bank_card_about_refinancing_stays_a_normal_question(on, fake):
    """The phone test's mishearing with nothing to suggest think hard."""
    fake.answers = [ask_route(on), ANSWER]
    reply = said(on, "bank card about whether to refinance")
    assert reply.data["mode"] == "ask" and "heard" not in reply.data
    assert all(c.schema is not heard.Pick and not c.long for c in fake.calls)


def test_bank_card_after_a_deep_answer_is_asked_and_yes_thinks_hard(on, fake):
    last_mode(on, "deep")
    asked = said(on, "bank card about whether to refinance")
    assert asked.speech == "Think hard about whether to refinance?"
    assert asked.data["asking"] and asked.data["awaiting_reply"]
    assert fake.calls == []  # nothing run, nothing paid
    fake.answers = [ANSWER]
    reply = said(on, "yes")
    assert reply.data["mode"] == "deep"
    assert reply.data["heard"]["how"] == "asked"
    pairs = on.conn.execute("SELECT said, meant, how FROM heard_pairs").fetchall()
    assert [tuple(p) for p in pairs] == [("bank card", "think hard", "asked")]
    # Put right once by the wearer: clear from now on, so not asked again.
    fake.answers = [ANSWER]
    again = said(on, "bank card about the lease")
    assert again.data["mode"] == "deep"


def test_no_to_the_question_runs_the_words_as_heard(on, fake):
    last_mode(on, "deep")
    said(on, "bank card about whether to refinance")
    fake.answers = [ask_route(on), ANSWER]
    reply = said(on, "no")
    assert reply.data["mode"] == "ask"
    assert on.conn.execute("SELECT COUNT(*) FROM heard_pairs").fetchone()[0] == 0


def test_typed_words_are_never_corrected(on, fake):
    fake.answers = [ask_route(on), ANSWER]
    reply = handle_command(on, "bank card about whether to refinance", [])
    assert "heard" not in reply.data


# --- learning from repeats ----------------------------------------------------------------------


def quick(deps, fake, text, cid):
    fake.answers = [ANSWER]
    return said(deps, text, command_id=cid)


def test_the_same_command_again_within_ten_seconds_is_a_correction(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-1")
    reply = quick(on, fake, "what is the capital of Australia", "second-command-1")
    assert reply.data["corrects"] == "first-command-1"
    pair = on.conn.execute("SELECT said, meant, how, capture_id FROM heard_pairs").fetchone()
    assert tuple(pair) == ("austria", "australia", "repeat", "second-command-1")
    old = on.conn.execute("SELECT data_json FROM captures WHERE id = 'first-command-1'").fetchone()
    assert json.loads(old[0])["corrected_by"] == "second-command-1"


def test_after_twelve_seconds_it_is_a_new_command(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-2")
    old = (datetime.now(UTC) - timedelta(seconds=12)).isoformat(timespec="seconds")
    on.conn.execute("UPDATE captures SET created_at = ? WHERE id = 'first-command-2'", (old,))
    on.conn.commit()
    reply = quick(on, fake, "what is the capital of Australia", "second-command-2")
    assert "corrects" not in reply.data
    assert on.conn.execute("SELECT COUNT(*) FROM heard_pairs").fetchone()[0] == 0


def test_a_new_question_asked_quickly_is_not_a_correction(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-7")
    reply = quick(on, fake, "what is the population of Austria", "second-command-7")
    assert "corrects" not in reply.data


def test_a_follow_up_that_only_adds_words_is_not_a_correction(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-3")
    reply = quick(on, fake, "what is the capital of Austria and its population", "second-c-3")
    assert "corrects" not in reply.data


def test_no_i_said_redoes_it_with_the_new_words(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-4")
    reply = quick(on, fake, "no, I said what is the capital of Australia", "second-command-4")
    assert on.conn.execute(
        "SELECT transcript FROM captures WHERE id = 'second-command-4'"
    ).fetchone()[0] == ("what is the capital of Australia")
    assert reply.data["corrects"] == "first-command-4"
    pair = on.conn.execute("SELECT said, meant, how FROM heard_pairs").fetchone()
    assert tuple(pair) == ("austria", "australia", "said")


def test_forgetting_the_correcting_command_forgets_the_pair(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-5")
    quick(on, fake, "what is the capital of Australia", "second-command-5")
    forget.delete_capture(on.conn, on.settings, "second-command-5")
    assert on.conn.execute("SELECT COUNT(*) FROM heard_pairs").fetchone()[0] == 0


def test_forget_today_forgets_the_pairs_and_an_open_question(on, fake):
    quick(on, fake, "what is the capital of Austria", "first-command-6")
    quick(on, fake, "what is the capital of Australia", "second-command-6")
    heard.hold(on.conn, "x", "y", heard.Fix("x", "y", "context", False))
    forget.forget_today(on.conn, on.settings, skip="none")
    assert on.conn.execute("SELECT COUNT(*) FROM heard_pairs").fetchone()[0] == 0
    assert heard.answer(on.conn, "yes") is None


def test_saying_again_the_words_that_were_corrected_stops_that_correction(on, fake):
    """Review: undoing an autocorrect learned the pair backwards. "Bria" taken as "Priya",
    then "no, I said ... Bria": Bria is kept as said, now and from then on."""
    on.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at, who) VALUES (?,?,?,?,?)",
        ("promise", "promise", "Send the lab report", now_iso(), "Priya"),
    )
    first = quick(on, fake, "remind me to call Bria tomorrow", "first-command-8")
    assert first.data["heard"]["meant"] == "Priya"
    reply = quick(on, fake, "no, I said remind me to call Bria tomorrow", "second-command-8")
    assert "heard" not in reply.data and reply.data["corrects"] == "first-command-8"
    rows = on.conn.execute("SELECT said, meant, how FROM heard_pairs").fetchall()
    assert [tuple(r) for r in rows] == [("bria", "bria", "keep")]
    assert selftune.propose_heard_fixes(on.conn) == 0
    later = quick(on, fake, "remind me to call Bria on Friday", "third-command-8")
    assert "heard" not in later.data


def test_a_quick_question_about_another_place_is_not_a_correction():
    """Review: "in Austin" then "in Boston" counted as a correction."""
    assert not autocorrect.alike("austin", "boston")
    assert not autocorrect.alike("whether to refund", "the lease")
    assert autocorrect.alike("austria", "australia")
    assert autocorrect.alike("thank card", "think hard")
    assert autocorrect.alike("bria", "priya")


def test_forget_everything_forgets_the_fixes_and_their_proposals(on, fake):
    """Review: approved fixes and their proposals (names, words said) survived forgetting."""
    pairs(on, "bria", "priya", 2)
    selftune.propose_heard_fixes(on.conn)
    row = on.conn.execute("SELECT id FROM tuning_proposals").fetchone()
    selftune.decide(on.conn, on.settings.data_dir, row["id"], "approve")
    assert heard.load_fixes(on.settings.data_dir)
    forget.forget_everything(on.conn, on.settings, skip="none")
    assert heard.load_fixes(on.settings.data_dir) == ()
    assert on.conn.execute("SELECT COUNT(*) FROM tuning_proposals").fetchone()[0] == 0


def test_forget_today_forgets_todays_fixes(on, fake):
    pairs(on, "bria", "priya", 2)
    selftune.propose_heard_fixes(on.conn)
    row = on.conn.execute("SELECT id FROM tuning_proposals").fetchone()
    selftune.decide(on.conn, on.settings.data_dir, row["id"], "approve")
    forget.forget_today(on.conn, on.settings, skip="none")
    assert heard.load_fixes(on.settings.data_dir) == ()


# --- self-tuning ----------------------------------------------------------------------------------


def pairs(deps, said_words, meant, n):
    for _ in range(n):
        autocorrect.remember(deps.conn, "c", said_words, meant, "repeat")
    deps.conn.commit()


def test_a_pair_corrected_twice_is_proposed_once_and_once_approved_is_used(on, fake):
    pairs(on, "bria", "priya", 1)
    assert selftune.propose_heard_fixes(on.conn) == 0
    pairs(on, "bria", "priya", 1)
    assert selftune.propose_heard_fixes(on.conn) == 1
    assert selftune.propose_heard_fixes(on.conn) == 0  # not twice
    row = on.conn.execute("SELECT * FROM tuning_proposals").fetchone()
    assert row["kind"] == "heard_fix" and row["phrase"] == "bria" and row["value"] == "priya"
    applied = selftune.decide(on.conn, on.settings.data_dir, row["id"], "approve")
    assert applied.fixes == (("bria", "priya"),)
    out = heard.correct("call bria back", MODES_ON, ctx(), fixes=applied.fixes)
    assert out.transcript == "call priya back" and out.fix.how == "learned"
    undone = selftune.decide(on.conn, on.settings.data_dir, row["id"], "undo")
    assert undone.fixes == ()


def test_a_fix_that_would_rewrite_a_command_is_refused():
    assert selftune._check_fix("save that", "safe that")
    assert selftune._check_fix("a b c d e f g", "x")
    assert selftune._check_fix("bria", "priya") is None


# --- the recogniser's word list ----------------------------------------------------------------


def test_the_vocabulary_has_the_commands_and_the_brains_names_and_changes_with_them(on):
    api = TestClient(create_app(on))
    first = api.get("/v1/vocabulary", headers=AUTH).json()
    assert "think hard" in first["phrases"] and "next face" in first["phrases"]
    assert "sudoku" in first["phrases"]
    on.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at, who) VALUES (?,?,?,?,?)",
        ("promise", "promise", "Send the lab report", now_iso(), "Priya"),
    )
    on.conn.commit()
    second = api.get("/v1/vocabulary", headers=AUTH).json()
    assert second["names"] == ["Priya"] and second["version"] != first["version"]
    controls = api.get("/v1/controls", headers=AUTH).json()
    assert controls["vocabulary_version"] == second["version"]
