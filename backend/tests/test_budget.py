"""The budget guard: unknown models, the daily cap, the hard stop and search continuations."""

from __future__ import annotations

from dataclasses import replace
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from sidekick import budget
from sidekick.claude_client import (
    AnthropicBackend,
    Claude,
    ClaudeError,
    ClaudeReply,
    Usage,
    dearest,
)
from sidekick.config import DEFAULT_PRICES
from sidekick.pipeline import Deps, handle_command

from .conftest import spend
from .test_receipt import receipt


def with_settings(deps: Deps, **changes) -> Deps:
    settings = replace(deps.settings, **changes)
    return Deps(
        settings=settings, conn=deps.conn, claude=Claude(deps.claude.backend, settings, deps.conn)
    )


# --- unknown models ------------------------------------------------------------------------


def test_a_model_with_no_price_is_never_called(deps, fake):
    """The review's case: an unknown model ID was costed at $0, which switched the guard off."""
    odd = with_settings(deps, fast_model="claude-haiku-9")
    with pytest.raises(ClaudeError) as e:
        odd.claude.ask(purpose="ask", tier="fast", system="s", text="hello")
    assert "won't use it" in e.value.speech
    assert fake.calls == []


def test_the_nightly_review_is_not_queued_on_a_model_with_no_price(deps, fake):
    from sidekick.brain_job import BrainFindings

    odd = with_settings(deps, smart_model="claude-opus-9", fast_model="claude-opus-9")
    with pytest.raises(ClaudeError):
        odd.claude.submit_batch(tier="smart", system="s", text="t", schema=BrainFindings)
    assert fake.calls == []


def test_an_answer_from_a_model_with_no_price_is_costed_at_the_dearest_rate(deps):
    reply = ClaudeReply(
        model="claude-something-new",
        usage=Usage(input_tokens=1_000_000, output_tokens=1_000_000),
    )
    cost = deps.claude._log(reply, "ask", None)
    top = dearest(DEFAULT_PRICES)
    assert cost == top.input + top.output == 60.0, "Fable 5.1, a fallback for the deep model"
    assert budget.month_spend(deps.conn) == 60.0


# --- the hard stop: a ceiling on receipts --------------------------------------------------


def test_receipts_still_run_at_the_cap_but_stop_at_120_percent(deps, fake, photo):
    spend(deps, 15.0)
    fake.answers = [receipt()]
    assert handle_command(deps, "log this receipt", [photo]).data["saved"] is True
    spend(deps, 3.0)  # now 120% of $15
    r = handle_command(deps, "log this receipt", [photo])
    assert r.data["refused"] == "budget" and "stopped everything" in r.speech
    assert len(fake.calls) == 1


def test_free_things_still_work_past_the_hard_stop(deps, fake):
    spend(deps, 30.0)
    assert handle_command(deps, "add eggs to my shopping list").data.get("refused") is None
    assert handle_command(deps, "forget that").data["forgot"] == 1
    assert fake.calls == []


def test_every_single_call_checks_the_hard_stop(deps, fake):
    """A mode that makes several calls, or a retry loop, is stopped part-way."""
    spend(deps, 17.9)
    priced = with_settings(deps)
    fake.answers = ["one"]
    priced.claude.ask(purpose="ask", tier="fast", system="s", text="first")
    spend(deps, 0.2)
    with pytest.raises(ClaudeError) as e:
        priced.claude.ask(purpose="ask", tier="fast", system="s", text="second")
    assert "stopped everything" in e.value.speech and len(fake.calls) == 1


# --- the daily cap -------------------------------------------------------------------------


def test_the_daily_cap_blocks_what_is_not_essential(deps, fake, photo):
    capped = with_settings(deps, daily_budget_usd=1.50)
    spend(capped, 1.50)
    r = handle_command(capped, "what colour is that sign?", [photo])
    assert r.data["refused"] == "budget" and "until tomorrow" in r.speech
    fake.answers = [receipt()]
    assert handle_command(capped, "log this receipt", [photo]).data["saved"] is True
    spend(capped, 0.30)  # 120% of the day
    r = handle_command(capped, "log this receipt", [photo])
    assert r.data["refused"] == "budget" and "until tomorrow" in r.speech


def test_the_daily_cap_counts_only_today_and_can_be_turned_off(deps):
    capped = with_settings(deps, daily_budget_usd=1.50)
    central = timezone(timedelta(hours=-6))
    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens,"
        " cache_write_tokens, cache_read_tokens, cost_usd)"
        " VALUES ('2026-12-15T05:30:00+00:00', 'test', 'm', 0, 0, 0, 0, 2.0)"
    )
    # 05:30 UTC on the 15th is 11:30 pm on the 14th in Central time.
    late = datetime(2026, 12, 14, 23, 45, tzinfo=central)
    next_morning = datetime(2026, 12, 15, 9, 0, tzinfo=central)
    assert budget.status(deps.conn, capped.settings, late).blocked
    assert not budget.status(deps.conn, capped.settings, next_morning).blocked
    assert not budget.status(deps.conn, deps.settings, late).blocked  # daily cap 0: off


def test_the_month_rolls_over_at_local_midnight(deps):
    central = timezone(timedelta(hours=-6))
    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens,"
        " cache_write_tokens, cache_read_tokens, cost_usd)"
        " VALUES ('2026-12-01T01:00:00+00:00', 'test', 'm', 0, 0, 0, 0, 5.0)"
    )
    # 01:00 UTC on Dec 1 is 7 pm on Nov 30 in Central time: still November's spending.
    assert budget.month_spend(deps.conn, datetime(2026, 11, 30, 20, 0, tzinfo=central)) == 5.0
    assert budget.month_spend(deps.conn, datetime(2026, 12, 1, 8, 0, tzinfo=central)) == 0.0


def test_status_reports_the_daily_cap(deps):
    from fastapi.testclient import TestClient

    from sidekick.app import create_app

    capped = with_settings(deps, daily_budget_usd=1.50)
    body = (
        TestClient(create_app(capped))
        .get("/v1/status", headers={"Authorization": "Bearer test-token"})
        .json()
    )
    assert body["daily_budget_usd"] == 1.50 and body["budget_usd"] == 15.0


# --- web search continuations --------------------------------------------------------------


def response(stop: str, tokens: int, searches: int):
    usage = SimpleNamespace(
        input_tokens=tokens,
        output_tokens=tokens,
        cache_creation_input_tokens=0,
        cache_read_input_tokens=0,
        server_tool_use=SimpleNamespace(web_search_requests=searches),
    )
    text = SimpleNamespace(type="text", text="Found it.")
    return SimpleNamespace(stop_reason=stop, usage=usage, content=[text], model="claude-sonnet-5-6")


def test_every_continuation_of_a_search_is_counted(monkeypatch):
    """The review's case: only the last response of a paused search was counted."""
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key-not-real")
    backend = AnthropicBackend()
    replies = [
        response("pause_turn", 1000, 2),
        response("pause_turn", 500, 1),
        response("end_turn", 100, 0),
    ]
    sent = []

    class Messages:
        def create(self, **kwargs):
            sent.append(kwargs)
            return replies[len(sent) - 1]

    # No network: every client the backend could use is replaced.
    stub = SimpleNamespace(messages=Messages(), beta=SimpleNamespace(messages=Messages()))
    for name in ("_client", "_search_client", "_batch_client"):
        monkeypatch.setattr(backend, name, stub)
    reply = backend.complete(
        model="claude-sonnet-5-6",
        system="s",
        text="t",
        images=[],
        schema=None,
        max_tokens=100,
        effort="low",
        web_search=True,
    )
    assert len(sent) == 3
    assert reply.usage.input_tokens == 1600 and reply.usage.output_tokens == 1600
    assert reply.usage.web_searches == 3
