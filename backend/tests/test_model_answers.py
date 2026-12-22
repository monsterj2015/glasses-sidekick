"""Opus 5.6 and Sonnet 5.6 (Round C+): an answer can miss its schema, be refused or be cut off
with HTTP 200, live or in a batch. Every one is billed, so every one is logged, and only a
missed schema is tried again, once. No network: the SDK client is replaced."""

from __future__ import annotations

import inspect
import pkgutil
from dataclasses import replace
from datetime import datetime
from importlib import import_module
from types import SimpleNamespace

import pytest
from pydantic import BaseModel

import sidekick
from sidekick import brain_job, chief, claude_client, selftune
from sidekick.claude_client import (
    FALLBACK_BETA,
    THINKING_MIN_TOKENS,
    AnthropicBackend,
    Claude,
    ClaudeError,
    ClaudeReply,
    Usage,
    _json_format,
)
from sidekick.config import load_settings
from sidekick.modes import MODES
from sidekick.router import intent_schema

NIGHT = datetime(2026, 12, 22, 3, 30).astimezone()


class Answer(BaseModel):
    word: str


def message(stop="end_turn", text='{"word": "yes"}', model="claude-sonnet-5-6", tokens=1000):
    usage = SimpleNamespace(input_tokens=tokens, output_tokens=tokens, server_tool_use=None)
    # Thinking comes first on every 5.6 answer.
    blocks = [SimpleNamespace(type="thinking", thinking="", signature="sig")]
    if text is not None:
        blocks.append(SimpleNamespace(type="text", text=text))
    return SimpleNamespace(stop_reason=stop, usage=usage, content=blocks, model=model)


class Stream:
    def __init__(self, final, pieces):
        self.final, self.events = final, pieces

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def __iter__(self):
        for kind, piece in self.events:
            yield SimpleNamespace(type=kind, text=piece, thinking=piece)

    def get_final_message(self):
        return self.final


class Messages:
    """`create` and `stream` only: a call to the SDK's `parse` would fail the test."""

    def __init__(self, replies, pieces=()):
        self.replies, self.pieces, self.sent = list(replies), pieces, []

    def create(self, **kwargs):
        self.sent.append(kwargs)
        return self.replies.pop(0)

    def stream(self, **kwargs):
        self.sent.append(kwargs)
        return Stream(self.replies.pop(0), self.pieces)


@pytest.fixture
def real(deps, monkeypatch):
    """The real backend over canned messages, behind the real cost log."""

    def build(*replies, pieces=()):
        monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key-not-real")
        backend = AnthropicBackend()
        plain, beta = Messages(replies, pieces), Messages(replies, pieces)
        stub = SimpleNamespace(messages=plain, beta=SimpleNamespace(messages=beta))
        for name in ("_client", "_search_client", "_batch_client", "_deep_client"):
            monkeypatch.setattr(backend, name, stub)
        return Claude(backend, deps.settings, deps.conn), plain, beta

    return build


def ask(claude, **more):
    return claude.ask(purpose="t", tier="smart", system="s", text="t", schema=Answer, **more)


def logged(deps) -> int:
    return deps.conn.execute("SELECT COUNT(*) FROM usage").fetchone()[0]


# --- live answers ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    "bad", [message("schema_enforcement_failed", '{"wo'), message("end_turn", "not json")]
)
def test_a_missed_schema_is_logged_and_tried_once_more(real, deps, bad):
    claude, _, beta = real(bad, message())
    reply = ask(claude)
    assert reply.parsed == Answer(word="yes")
    assert logged(deps) == 2 and len(beta.sent) == 2
    # Both tries: 2 x (1000 x $2 + 1000 x $10) per million.
    assert reply.cost_usd == pytest.approx(0.024)


def test_a_second_miss_says_garbled_and_both_are_logged(real, deps):
    claude, _, _ = real(*[message("schema_enforcement_failed", None) for _ in range(2)])
    with pytest.raises(ClaudeError) as e:
        ask(claude)
    assert e.value.speech == "That answer came back garbled. Try again?"
    assert logged(deps) == 2


def test_no_second_try_once_text_has_streamed(real, deps):
    """The words already passed on may have been spoken; a second answer would be said on top."""
    claude, _, beta = real(
        message("schema_enforcement_failed"), message(), pieces=[("text", '{"word')]
    )
    heard = []
    with pytest.raises(ClaudeError, match="schema"):
        ask(claude, on_text=heard.append)
    assert heard == ['{"word'] and len(beta.sent) == 1 and logged(deps) == 1


def test_no_second_try_when_the_phone_would_give_up_first(real, deps, monkeypatch):
    clock = iter([0.0, 25.0])
    monkeypatch.setattr(claude_client.time, "monotonic", lambda: next(clock))
    claude, _, beta = real(message("schema_enforcement_failed"), message())
    with pytest.raises(ClaudeError, match="schema"):
        ask(claude)
    assert len(beta.sent) == 1


@pytest.mark.parametrize("stop", ["refusal", "max_tokens"])
def test_a_refused_or_cut_off_answer_is_logged_and_not_tried_again(real, deps, stop):
    claude, _, beta = real(message(stop, '{"wo'), message())
    with pytest.raises(ClaudeError) as e:
        ask(claude)
    assert "garbled" not in e.value.speech
    assert len(beta.sent) == 1 and logged(deps) == 1


@pytest.mark.parametrize("tier", ["smart", "plan", "deep"])
def test_every_live_thinking_call_has_a_fallback_and_room_to_think(real, tier):
    claude, _, beta = real(message())
    claude.ask(purpose="t", tier=tier, system="s", text="t", schema=Answer, max_tokens=200)
    sent = beta.sent[0]
    assert sent["fallbacks"] == "default" and sent["betas"] == [FALLBACK_BETA]
    assert sent["max_tokens"] == THINKING_MIN_TOKENS


def test_the_fast_tier_keeps_its_own_limit(real):
    claude, plain, _ = real(message(model="claude-haiku-5-5"))
    claude.ask(purpose="t", tier="fast", system="s", text="t", schema=Answer, max_tokens=200)
    assert plain.sent[0]["max_tokens"] == 200 and "fallbacks" not in plain.sent[0]


def test_a_paused_search_sends_the_earlier_turns_back_unchanged(real):
    """5.6 answers 400 if the system prompt, the tools or an earlier turn changed."""
    paused = message("pause_turn", "Looking.")
    claude, _, beta = real(paused, message("end_turn", "Found it."))
    claude.ask(purpose="t", tier="smart", system="s", text="t", web_search=True)
    first, second = beta.sent
    assert second["messages"][: len(first["messages"])] == first["messages"]
    # The very blocks that came back, the thinking block included.
    assert second["messages"][-1] == {"role": "assistant", "content": paused.content}
    assert second["messages"][-1]["content"] is paused.content
    for key in ("system", "tools", "model"):
        assert second[key] == first[key]


# --- thinking titles --------------------------------------------------------------------------


def think(claude, titles, heard):
    return claude.ask(
        purpose="deep", tier="deep", system="s", text="t", schema=Answer,
        on_text=heard.append, on_title=titles.append,
    )  # fmt: skip


def test_titles_go_to_the_screen_and_not_into_the_answer(real, deps, caplog):
    pieces = [
        ("thinking", "Comparing the monthly payments.\n"),
        ("thinking", ""),
        ("thinking", "x" * 200 + "\n"),
        ("text", '{"word": "yes"}'),
    ]
    claude, _, beta = real(message(model="claude-fable-5-2"), pieces=pieces)
    titles, heard = [], []
    with caplog.at_level("DEBUG"):
        reply = think(claude, titles, heard)
    assert titles == ["Comparing the monthly payments.", "x" * claude_client.MOST_TITLE_CHARS]
    assert heard == ['{"word": "yes"}'] and reply.parsed == Answer(word="yes")
    assert "monthly" not in caplog.text
    sent = beta.sent[0]
    assert sent["betas"] == [FALLBACK_BETA, claude_client.TITLES_BETA]
    assert sent["thinking"] == {"type": "adaptive", "display": "titles"}


def test_think_hard_works_as_before_when_the_titles_are_turned_down(real, deps, monkeypatch):
    import anthropic
    import httpx

    claude, _, beta = real(message(model="claude-fable-5-2"), pieces=[("text", "{")])
    real_stream = beta.stream

    def stream(**kwargs):
        if claude_client.TITLES_BETA in kwargs["betas"]:
            request = httpx.Request("POST", "https://example.com")
            raise anthropic.BadRequestError(
                "unknown beta", response=httpx.Response(400, request=request), body=None
            )
        return real_stream(**kwargs)

    monkeypatch.setattr(beta, "stream", stream)
    titles, heard = [], []
    assert think(claude, titles, heard).parsed == Answer(word="yes")
    assert titles == [] and heard == ["{"] and logged(deps) == 1
    assert "thinking" not in beta.sent[0]


# --- schemas --------------------------------------------------------------------------------

# JSON Schema's own words that our schemas may use. Anything else is a 400 on 5.6.
STANDARD = {
    "$defs", "$ref", "additionalProperties", "allOf", "anyOf", "const", "default", "description",
    "enum", "format", "items", "minItems", "properties", "required", "title", "type",
}  # fmt: skip


def keywords(schema) -> set[str]:
    """Every keyword in a schema; the names under `properties` and `$defs` are ours."""
    if isinstance(schema, list):
        return set().union(*map(keywords, schema))
    if not isinstance(schema, dict):
        return set()
    found = set(schema)
    for key, value in schema.items():
        if key in ("properties", "$defs"):
            found |= set().union(*map(keywords, value.values()))
        elif key not in ("default", "const", "enum"):
            found |= keywords(value)
    return found


def every_model() -> list[type[BaseModel]]:
    """Every pydantic model in the backend, so a new answer schema can't be missed."""
    found = {intent_schema(MODES)}
    for info in pkgutil.walk_packages(sidekick.__path__, "sidekick."):
        if info.name.endswith("__main__"):
            continue
        for _, item in inspect.getmembers(import_module(info.name), inspect.isclass):
            if issubclass(item, BaseModel) and item.__module__.startswith("sidekick."):
                found.add(item)
    found.discard(selftune.Applied)  # passed around inside the PC, never sent to a model
    return sorted(found, key=lambda m: m.__name__)


@pytest.mark.parametrize("model", every_model(), ids=lambda m: m.__name__)
def test_our_schemas_use_only_standard_keywords(model):
    assert keywords(_json_format(model)["schema"]) <= STANDARD


def test_the_keyword_check_would_catch_nullable():
    assert "nullable" in keywords({"properties": {"a": {"type": "string", "nullable": True}}})


# --- settings -------------------------------------------------------------------------------


def test_env_goes_back_to_the_models_before(monkeypatch, tmp_path):
    monkeypatch.delenv("SIDEKICK_SMART_MODEL", raising=False)
    monkeypatch.delenv("SIDEKICK_PLAN_MODEL", raising=False)
    now = load_settings(tmp_path / "none.env")
    assert (now.smart_model, now.plan_model) == ("claude-sonnet-5-6", "claude-opus-5-6")
    monkeypatch.setenv("SIDEKICK_SMART_MODEL", "claude-sonnet-5-5")
    monkeypatch.setenv("SIDEKICK_PLAN_MODEL", "claude-opus-5-5")
    back = load_settings(tmp_path / "none.env")
    assert (back.smart_model, back.plan_model) == ("claude-sonnet-5-5", "claude-opus-5-5")
    assert {back.smart_model, back.plan_model} <= set(back.prices)


# --- batches --------------------------------------------------------------------------------


def batch_client(result):
    batches = SimpleNamespace(
        retrieve=lambda _: SimpleNamespace(processing_status="ended"), results=lambda _: result()
    )
    return SimpleNamespace(messages=SimpleNamespace(batches=batches))


@pytest.mark.parametrize(
    ("stop", "said", "declined"),
    [
        ("schema_enforcement_failed", "garbled", False),
        ("max_tokens", "cut off", False),
        ("refusal", "declined", True),
    ],
)
def test_a_batch_that_failed_is_logged_at_half_price(real, deps, monkeypatch, stop, said, declined):
    claude, _, _ = real()
    done = SimpleNamespace(type="succeeded", message=message(stop, None, "claude-opus-5-6"))
    client = batch_client(lambda: iter([SimpleNamespace(result=done)]))
    monkeypatch.setattr(claude.backend, "_batch_client", client)
    with pytest.raises(ClaudeError) as e:
        claude.fetch_batch("b", Answer, purpose="brain")
    assert said in e.value.speech
    assert e.value.declined is declined
    # (1000 x $4 + 1000 x $20) per million, halved.
    (cost,) = deps.conn.execute("SELECT cost_usd FROM usage").fetchone()
    assert cost == pytest.approx(0.012)


def test_a_network_blip_leaves_a_paid_batch_queued(real, monkeypatch):
    import anthropic
    import httpx

    def offline():
        raise anthropic.APIConnectionError(request=httpx.Request("GET", "https://example.com"))

    claude, _, _ = real()
    monkeypatch.setattr(claude.backend, "_batch_client", batch_client(offline))
    assert claude.fetch_batch("b", Answer, purpose="brain") is None


GARBLED = ClaudeReply(model="claude-opus-5-6", usage=Usage(100, 100), malformed=True)
DECLINED = ClaudeReply(model="claude-opus-5-6", usage=Usage(100, 100), refused=True)


def test_the_nightly_review_is_tried_twice_at_most(deps, fake):
    fake.answers = [GARBLED, GARBLED]
    for due_again in (True, False):
        assert brain_job.due_tonight(deps.conn, hour=0)
        brain_job.submit(deps.conn, deps.claude)
        assert not brain_job.due_tonight(deps.conn, hour=0)
        brain_job.collect(deps.conn, deps.claude)
        assert brain_job.due_tonight(deps.conn, hour=0) is due_again


def test_a_declined_review_is_not_asked_again(deps, fake):
    fake.answers = [DECLINED]
    brain_job.submit(deps.conn, deps.claude)
    brain_job.collect(deps.conn, deps.claude)
    assert not brain_job.due_tonight(deps.conn, hour=0)


def test_the_tuning_batch_is_tried_twice_at_most(deps, fake):
    fake.answers = [GARBLED, GARBLED]
    for due_again in (True, False):
        selftune.submit(deps.conn, deps.claude, deps.tuning, now=NIGHT)
        assert not selftune.due_tonight(deps.conn, now=NIGHT)
        selftune.collect(deps.conn, deps.claude)
        assert selftune.due_tonight(deps.conn, now=NIGHT) is due_again


def test_a_chief_batch_is_tried_twice_at_most_and_a_declined_one_once(deps, fake):
    """Before, a failed brief was queued, and paid for, again every ten minutes."""
    fake.answers = [GARBLED, DECLINED, GARBLED]
    assert len(chief.submit(deps.conn, deps.claude, now=NIGHT)) == 2
    chief.collect(deps.conn, deps.claude)
    assert len(chief.submit(deps.conn, deps.claude, now=NIGHT)) == 1
    chief.collect(deps.conn, deps.claude)
    assert not chief.due_tonight(deps.conn, deps.settings, now=NIGHT)
    assert logged(deps) == 3


def test_nights_with_an_older_model_do_not_count(deps):
    def night(day, *models):
        for model in models:
            deps.conn.execute(
                "INSERT INTO chief_runs (day, model, batch_id, status, started_at)"
                " VALUES (?, ?, 'b', 'done', ?)",
                (day, model, day),
            )

    night("2026-12-20", "claude-opus-5-5", "claude-fable-5-2")
    assert chief.nights_compared(deps.conn, deps.settings) == 0
    night("2026-12-22", "claude-opus-5-6", "claude-fable-5-2")
    assert chief.nights_compared(deps.conn, deps.settings) == 1
    # Going back in .env counts the older nights again.
    old = replace(deps.settings, plan_model="claude-opus-5-5")
    assert chief.nights_compared(deps.conn, old) == 1
