"""The deep tier (Brain 2.0, feature 10): "Sidekick, think hard about ..." on Claude Fable."""

from __future__ import annotations

import json
import threading
import time
from dataclasses import replace

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from sidekick import app as app_module
from sidekick import brain_job, routes
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.config import Settings, load_settings
from sidekick.db import now_iso
from sidekick.fake_claude import FakeBackend, demo_responder
from sidekick.modes import MODES, active
from sidekick.modes.ask import AskAnswer
from sidekick.modes.deep import NO_PHOTO, OPENING, DeepMode, question
from sidekick.pipeline import Deps, handle_command
from sidekick.router import (
    intent_schema,
    match_keywords,
    needs_photo,
    photo_rules,
    router_prompt,
)
from sidekick.speech_stream import leftover

AUTH = {"Authorization": "Bearer test-token"}
ANSWER = AskAnswer(
    speech="Below. The payment is about 365 dollars.",
    full="Below $370: the payment on $12,000 at 6% over 36 months is about $365.06.",
)


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, deep=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def think(deps, text="think hard about whether to refinance", **kw):
    return handle_command(deps, text, [], **kw)


# --- the switch and the phrase ------------------------------------------------------------------


def test_it_is_off_by_default_and_then_think_hard_is_an_ordinary_question(deps, fake):
    assert "deep" in MODES and "deep" not in active(deps.settings)
    assert match_keywords("think hard about this", active(deps.settings)) is None
    assert Settings().deep is False and Settings().deep_daily_cap_usd == 0.75
    # No rule fits, so the router model is asked (deep is not among its choices), then ask.
    fake.answers = [intent_schema(active(deps.settings))(mode="ask"), ANSWER]
    reply = think(deps)
    assert reply.data["mode"] == "ask"
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5", "claude-haiku-5-5"]


def test_the_switch_and_its_numbers_come_from_the_environment(monkeypatch):
    monkeypatch.setenv("SIDEKICK_DEEP", "1")
    monkeypatch.setenv("SIDEKICK_DEEP_DAILY_CAP_USD", "0.5")
    monkeypatch.setenv("SIDEKICK_DEEP_MODEL", "claude-fable-5-2")
    loaded = load_settings()
    assert loaded.deep and loaded.deep_daily_cap_usd == 0.5
    assert loaded.model_for("deep") == "claude-fable-5-2"
    assert loaded.model_for("smart") == loaded.smart_model


def test_only_the_phrase_reaches_the_deep_model_never_the_router(on, fake):
    assert "deep" in active(on.settings)
    for said in (
        "think hard about whether I should refinance",
        "Sidekick, think hard: is this contract fair?",
        "Think HARD about what I spent this month",
    ):
        assert match_keywords(said, active(on.settings)) == "deep", said
    # The router model is never offered it: a hard question without the phrase stays ordinary.
    assert "- deep:" not in router_prompt(active(on.settings))
    with pytest.raises(ValidationError):
        intent_schema(active(on.settings))(mode="deep")
    assert DeepMode.routable is False


def test_the_question_is_the_words_after_the_phrase():
    assert question("Sidekick, think hard about whether to refinance") == "whether to refinance"
    assert question("think hard: is this fair") == "is this fair"
    assert question("Think hard") == "What am I looking at? Think it through carefully."
    assert question("Thank hard about whether to refinance") == "whether to refinance"
    assert question("think really hard about this") == "this"
    assert question("Thank card about whether to refinance") == "whether to refinance"
    assert question("think card") == "What am I looking at? Think it through carefully."


def test_what_the_recogniser_makes_of_the_phrase_still_reaches_it(on):
    """The phone test of Dec 18: "Thank hard about whether..." went to the fast model."""
    modes = active(on.settings)
    for said in (
        "Thank hard about whether I should take the job",
        "Sidekick, thing hard about this contract",
        "things hard about my budget",
        "think harder about it",
        "thinking hard about whether to refinance",
        "think really hard about whether to refinance",
        # Dec 19: "think hard" heard as "thank card".
        "Thank card about whether to refinance",
        "Sidekick, think card: is this a fair price",
        "think card",
    ):
        assert match_keywords(said, modes) == "deep", said
    # The near-misses count only at the start of a command: these are ordinary sentences.
    for said in (
        "I find these things hard to read",
        "remind me that Jake thinks hard problems are fun",
        "my thing hard drive is full",
        "thank card for grandma",
        "I think card games are fun",
        "remind me to buy a thank you card",
    ):
        assert match_keywords(said, modes) != "deep", said


def test_a_photo_goes_along_only_for_a_question_about_what_is_in_view(on):
    """Dec 18: "think hard about whether..." took a 56 KB photo it never used."""
    modes = active(on.settings)
    for said, photo in (
        ("think hard about whether I should refinance", False),
        ("Thank hard about whether I should take the job", False),
        ("think hard about my budget for December", False),
        ("think hard about whether I should buy it", False),
        ("think hard about what to say to my landlord", False),
        ("think hard about that offer", False),
        ("Thank card about whether to refinance", False),
        ("think hard about this contract", True),
        ("think hard about what I'm looking at", True),
        ("think hard: what does this label say", True),
        ("think hard", True),
        ("Sidekick, think hard.", True),
    ):
        assert match_keywords(said, modes) == "deep", said
        assert needs_photo(said, modes) is photo, said
    # The phone applies the same rule itself, from GET /v1/router.
    rule = next(r for r in photo_rules(modes)["rules"] if r["mode"] == "deep")
    assert rule["photo"] is True and rule["no_photo"] == [NO_PHOTO]


# --- the answer ---------------------------------------------------------------------------------


def test_it_says_it_is_thinking_at_once_then_answers_on_the_deep_model(on, fake):
    fake.answers = [ANSWER]
    heard: list[str] = []
    reply = think(on, on_speech=heard.append)
    assert heard[0] == OPENING, "said before the model is even asked"
    assert heard[1:] == ["Below.", "The payment is about 365 dollars."]
    (call,) = fake.calls
    assert call.model == "claude-fable-5-2" and call.effort == "high"
    assert call.long, "one long try, chosen by the tier (the model can be changed in .env)"
    assert call.text == "whether to refinance" and call.schema is AskAnswer
    assert "think hard" in call.system
    assert reply.speech == ANSWER.speech and reply.display == ANSWER.full
    assert reply.data["mode"] == "deep"
    assert reply.data["route"]["step"] == "deep"
    assert reply.data["route"]["label"] == "Thought hard, Fable 5.2"
    # Priced at the deep rate: 1000 in at $8/M plus 200 out at $40/M.
    assert abs(reply.data["cost_usd"] - (0.008 + 0.008)) < 1e-9
    assert reply.data["deep_today_usd"] == pytest.approx(0.016)
    assert reply.data["deep_cap_usd"] == 0.75
    # The opening is not part of the answer, so nothing is repeated after the stream.
    assert leftover(reply.speech, heard) == ""


def test_without_a_stream_there_is_no_opening_the_answer_arrives_whole(on, fake):
    fake.answers = [ANSWER]
    reply = think(on)
    assert reply.speech == ANSWER.speech
    assert not reply.speech.startswith(OPENING)
    assert fake.calls[0].long
    fake.answers = [ANSWER]
    plain = handle_command(on, "what is this", [])
    assert "deep_cap_usd" not in plain.data and not fake.calls[-1].long


def test_a_heads_up_the_opening_and_a_budget_warning_all_fit_in_one_stream(deps, fake):
    """`leftover` leaves out what was said that is not in the final speech (the opening), and
    still speaks what was added after the model (the warning), even with a heads-up first."""
    settings = replace(deps.settings, deep=True, monthly_budget_usd=0.02)
    on = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    deps.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at) VALUES"
        " ('brain', 'follow_up', 'Return the shoes by Friday.', ?)",
        (now_iso(),),
    )
    deps.conn.commit()
    fake.answers = [ANSWER]
    heard: list[str] = []
    reply = think(on, on_speech=heard.append)
    assert heard[0].startswith("Heads up") and heard[1] == OPENING
    assert "budget" in reply.speech
    assert leftover(reply.speech, heard) == reply.speech.split("dollars. ", 1)[1]


def test_a_photo_goes_along_and_a_bare_think_hard_asks_about_it(on, fake, photo):
    fake.answers = [ANSWER]
    handle_command(on, "think hard", [photo])
    (call,) = fake.calls
    assert len(call.images) == 1
    assert call.text.startswith("What am I looking at?")


# --- the daily cap ------------------------------------------------------------------------------


def test_thinking_hard_stops_at_its_own_daily_cap_and_says_so(on, fake):
    on.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens, cache_write_tokens,"
        " cache_read_tokens, cost_usd) VALUES (?, 'deep', 'm', 0, 0, 0, 0, 0.75)",
        (now_iso(),),
    )
    on.conn.commit()
    heard: list[str] = []
    reply = think(on, on_speech=heard.append)
    assert "75-cent limit for thinking hard is used up" in reply.speech
    assert reply.data["refused"] == "deep_cap" and fake.calls == []
    assert heard == [], "no 'thinking hard' when nothing is going to be thought"
    # Ordinary questions still work: the cap is the deep tier's own.
    fake.answers = [ANSWER]
    assert handle_command(on, "what is this", []).data["mode"] == "ask"


def test_the_cap_can_be_turned_off(deps, fake):
    settings = replace(deps.settings, deep=True, deep_daily_cap_usd=0)
    free = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens, cache_write_tokens,"
        " cache_read_tokens, cost_usd) VALUES (?, 'deep', 'm', 0, 0, 0, 0, 5)",
        (now_iso(),),
    )
    fake.answers = [ANSWER]
    assert think(free).data["mode"] == "deep" and len(fake.calls) == 1


def test_the_monthly_guard_still_holds_above_the_daily_cap(on, fake):
    from .conftest import spend

    spend(on, 15.5)  # past the month's cap
    reply = think(on)
    assert reply.data["refused"] == "budget" and fake.calls == []


# --- the ladder, the status and the dashboard ----------------------------------------------------


def test_the_deep_step_is_its_own_rung_of_the_ladder(on):
    assert routes.step_for("claude-fable-5-2", on.settings) == "deep"
    assert routes.step_for("claude-sonnet-5-6", on.settings) == "smart"
    assert routes.step_for("claude-haiku-5-5", on.settings) == "fast"
    assert routes.model_label("claude-fable-5-2") == "Fable 5.2"


def test_the_dashboard_shows_the_deep_row_only_when_it_is_on_or_was_used(deps, on, fake):
    off = {s["step"] for s in routes.month_by_step(deps.conn, deps.settings, "2000-01-01")}
    assert off == {"free", "fast", "smart"}
    fake.answers = [ANSWER]
    think(on)
    rows = {s["step"]: s for s in routes.month_by_step(on.conn, on.settings, "2000-01-01")}
    assert rows["deep"]["commands"] == 1 and rows["deep"]["cost"] > 0
    assert rows["deep"]["label"] == "Fable 5.2 (think hard)"
    # Switched off again, the row stays while the month has a deep command in it.
    used = {s["step"] for s in routes.month_by_step(deps.conn, deps.settings, "2000-01-01")}
    assert "deep" in used


def test_status_reports_the_switch_and_the_days_deep_spend(deps, on, fake):
    status = TestClient(create_app(deps)).get("/v1/status", headers=AUTH).json()
    assert status["features"]["deep"] is False
    assert status["deep_today_usd"] == 0 and status["deep_cap_usd"] == 0.75
    fake.answers = [ANSWER]
    think(on)
    status = TestClient(create_app(on)).get("/v1/status", headers=AUTH).json()
    assert status["features"]["deep"] is True
    assert status["deep_today_usd"] == pytest.approx(0.016)


# --- the nightly review --------------------------------------------------------------------------


def test_the_nightly_review_stays_on_the_plan_model_when_the_deep_tier_is_on(deps, on, fake):
    handle_command(deps, "remember my passport is in the top drawer", [])
    fake.batches_done = False
    assert fake.batches[brain_job.submit(deps.conn, deps.claude)].model == "claude-opus-5-6"
    assert fake.batches[brain_job.submit(on.conn, on.claude)].model == "claude-opus-5-6"


# --- the stream -----------------------------------------------------------------------------------


def test_the_stream_sends_blank_lines_while_the_model_thinks(on, fake, monkeypatch):
    """The phone gives up on a stream after 45 s without a byte; a long think must not look like
    that. A blank line every so often keeps it alive, and the phone's parser skips blank lines."""
    monkeypatch.setattr(app_module, "STREAM_KEEPALIVE_SECONDS", 0.05)
    started = threading.Event()

    def slow(call):
        started.set()
        time.sleep(0.3)
        return ANSWER

    fake.responder = slow
    client = TestClient(create_app(on))
    r = client.post(
        "/v1/command/stream",
        headers=AUTH,
        data={"transcript": "think hard about whether to refinance", "id": "deep-stream-01"},
    )
    assert r.status_code == 200 and started.is_set()
    lines = r.text.split("\n")
    blanks = sum(1 for line in lines[:-1] if line == "")
    events = [json.loads(line) for line in lines if line]
    assert blanks >= 2, r.text
    assert events[0]["event"] == "sentence" and events[0]["text"] == OPENING
    assert events[-1]["event"] == "done"
    assert events[-1]["reply"]["data"]["mode"] == "deep"
    assert [e["text"] for e in events[1:-1]] == ["Below.", "The payment is about 365 dollars."]


def test_serve_fake_has_a_canned_deep_answer(deps):
    settings = replace(deps.settings, deep=True)
    demo = Deps(
        settings=settings,
        conn=deps.conn,
        claude=Claude(FakeBackend(responder=demo_responder), settings, deps.conn),
    )
    reply = think(demo)
    assert reply.data["mode"] == "deep" and "canned" in reply.speech
    assert handle_command(demo, "what is this", []).speech == "This is a canned answer."
