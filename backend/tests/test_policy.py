"""The model policy (Round C, Part 1A): each job's tier and reason, one step up on a failed
check, and each model family's daily cap."""

from __future__ import annotations

import pytest

from sidekick import policy, routes
from sidekick.claude_client import Claude, ClaudeError
from sidekick.config import DEFAULT_PRICES, Settings
from sidekick.db import connect, now_iso
from sidekick.fake_claude import FakeBackend


def test_each_job_has_its_tier_and_words():
    assert policy.choose("router", "fast").reason == "routing the command"
    assert policy.choose("receipt", "smart").reason == "reading a receipt"
    assert policy.choose("brain", "plan").reason == "the nightly review"
    assert policy.choose("deep", "deep").reason == "thinking hard"
    # A mode not listed keeps the tier it asked for, with that tier's words.
    assert policy.choose("plant", "smart").reason == "reading a photo"


def test_escalation_is_one_step_and_says_why():
    up = policy.escalated(policy.choose("ask", "fast"), "the schema check failed")
    assert up is not None and up.tier == "smart" and up.escalated
    assert up.reason == "a quick answer; moved up because the schema check failed"
    assert policy.next_tier("smart") == "plan"
    assert policy.escalated(policy.choose("deep", "deep"), "anything") is None


def test_opus_is_priced_and_has_a_tier():
    settings = Settings()
    assert settings.model_for("plan") == "claude-opus-5-6"
    price = DEFAULT_PRICES["claude-opus-5-6"]
    assert (price.input, price.output, price.cache_read) == (4.0, 20.0, 0.20)
    assert routes.step_for("claude-opus-5-6", settings) == routes.PLAN


@pytest.fixture
def claude(tmp_path):
    settings = Settings(data_dir=tmp_path)
    conn = connect(settings.db_path)
    return Claude(FakeBackend(responder=lambda call: "ok"), settings, conn)


def test_a_call_logs_its_reason(claude):
    reply = claude.ask(purpose="router", tier="fast", system="s", text="hello")
    assert reply.reason == "routing the command"
    row = claude.conn.execute("SELECT reason FROM usage").fetchone()
    assert row["reason"] == "routing the command"


def test_a_model_familys_daily_cap_stops_that_family_only(claude):
    claude.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens, cache_write_tokens,"
        " cache_read_tokens, cost_usd) VALUES (?, 'x', 'claude-haiku-5-5', 0, 0, 0, 0, 0.21)",
        (now_iso(),),
    )
    claude.conn.commit()
    with pytest.raises(ClaudeError) as caught:
        claude.ask(purpose="ask", tier="fast", system="s", text="hi")
    assert caught.value.speech.startswith("Today's $0.20 for Haiku is used up")
    # Sonnet has its own day.
    claude.ask(purpose="receipt", tier="smart", system="s", text="hi")
