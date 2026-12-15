"""The two modes that never call a model: "ask your receipts" and the rule check-in."""

from __future__ import annotations

from datetime import date

import pytest

from sidekick import brain_job, router
from sidekick.modes import spend
from sidekick.modes.receipt import ReceiptItem
from sidekick.pipeline import handle_command

from .conftest import spend as spend_money
from .test_receipt import receipt

NOW = date(2026, 12, 15)  # a Tuesday


@pytest.fixture
def receipts(deps, fake, photo, monkeypatch):
    """Five logged receipts across two months, then no more model answers."""
    monkeypatch.setattr(spend, "today", lambda: NOW)
    fake.answers = [
        receipt(merchant="Walmart", date="2026-12-14", total="23.41"),
        receipt(
            merchant="Costco Wholesale", date="2026-12-02", total="110.00", category="groceries"
        ),
        receipt(
            merchant="Corner Brew",
            date="2026-12-15",
            total="6.50",
            category="dining",
            items=[ReceiptItem(name="Oat latte", qty=1, price="5.25")],
        ),
        receipt(merchant="Walmart", date="2026-11-20", total="40.00", return_by="2026-12-20"),
        receipt(merchant="Best Buy", date="2026-11-05", total="199.99", category="electronics"),
    ]
    for _ in range(5):
        assert handle_command(deps, "log this receipt", [photo]).data["saved"] is True
    fake.calls.clear()
    return deps


@pytest.mark.parametrize(
    ("question", "first", "last", "label"),
    [
        ("how much did I spend", "2026-12-01", "2026-12-15", "this month"),
        ("how much did I spend today", "2026-12-15", "2026-12-15", "today"),
        ("how much did I spend yesterday", "2026-12-14", "2026-12-14", "yesterday"),
        ("how much did I spend this week", "2026-12-14", "2026-12-15", "this week"),
        ("how much did I spend last week", "2026-12-07", "2026-12-13", "last week"),
        ("how much did I spend last month", "2026-11-01", "2026-11-30", "in November"),
        ("what did I spend in November", "2026-11-01", "2026-11-30", "in November"),
        ("what did I spend in feb", "2026-02-01", "2026-02-28", "in February"),
        ("my spending in the last 30 days", "2026-11-16", "2026-12-15", "in the last 30 days"),
        ("how much did I spend this year", "2026-01-01", "2026-12-15", "this year"),
    ],
)
def test_periods(question, first, last, label):
    start, end, name = spend.period(question, NOW)
    assert (start.isoformat(), end.isoformat(), name) == (first, last, label)


def test_spending_this_month_is_added_up_without_a_model(receipts, fake):
    r = handle_command(receipts, "how much did I spend this month?")
    assert r.speech == "$139.91 this month, across 3 receipts."
    assert "Costco Wholesale: $110.00" in r.display
    assert r.data["total_cents"] == 13991 and r.data["mode"] == "spend"
    assert fake.calls == [] and r.data.get("cost_usd", 0) == 0


def test_a_store_a_category_and_an_item(receipts, fake):
    at = handle_command(receipts, "What did I spend at Walmart last month?")
    assert at.speech == "$40.00 in November at Walmart, across 1 receipt."
    on = handle_command(receipts, "how much did I spend on groceries this month")
    assert on.speech == "$133.41 on groceries this month, across 2 receipts."
    item = handle_command(receipts, "how much have I spent on latte this week")
    assert item.speech == "$5.25 on latte this week, from 1 item."
    none = handle_command(receipts, "how much did I spend on boats this year")
    assert none.speech == "I found no receipts or items for boats this year."
    assert fake.calls == []


def test_biggest_count_last_visit_and_returns(receipts, fake):
    big = handle_command(receipts, "what was my biggest purchase last month?")
    assert big.speech.startswith("$199.99 at Best Buy")
    count = handle_command(receipts, "how many receipts this week")
    assert count.speech == "2 receipts this week, $29.91 in all."
    last = handle_command(receipts, "when did I last shop at Costco?")
    assert last.speech.startswith("Costco Wholesale:") and "$110.00" in last.speech
    never = handle_command(receipts, "when did I last go to Ikea")
    assert never.speech == "I have no receipt from Ikea."
    back = handle_command(receipts, "what can I still return?")
    assert back.speech.startswith("Walmart ($40.00): return by") and back.data["returns"] == 1
    assert fake.calls == []


def test_an_empty_period_and_odd_characters_in_a_name(receipts):
    assert handle_command(receipts, "how much did I spend yesterday at Costco").speech == (
        "No receipts logged yesterday at Costco."
    )
    # "%" and "_" in a spoken name are not SQL wildcards.
    assert spend.like("100%_off") == "%100\\%\\_off%"
    r = handle_command(receipts, "how much did I spend at % this year")
    assert r.data["total_cents"] == 37990, "no store was named, so this is everything"


def test_it_still_answers_with_the_budget_gone_and_needs_no_photo(receipts, fake):
    spend_money(receipts, 30.0)
    r = handle_command(receipts, "how much did I spend this month")
    assert r.data.get("refused") is None and r.speech.startswith("$139.91")
    assert router.needs_photo("how much did I spend this week") is False
    assert router.needs_photo("my rule for today is two trades") is False
    assert fake.calls == []


# --- rule check-in -------------------------------------------------------------------------


def test_a_plan_and_a_result_are_saved_in_the_wearers_words_without_a_model(deps, fake):
    plan = handle_command(deps, "My rule for today is two trades and stop after one loss.")
    assert plan.speech == "Plan saved." and plan.data["rule_kind"] == "plan"
    assert plan.display == "Plan (your own words): two trades and stop after one loss."
    result = handle_command(deps, "Sidekick, my result today: three trades, I broke the rule")
    assert result.speech == "Result saved." and result.data["rule_kind"] == "result"
    assert result.data["note"] == "Result: three trades, I broke the rule"
    went = handle_command(deps, "how it went: stuck to the plan")
    assert went.data["note"] == "Result: stuck to the plan"
    back = handle_command(deps, "what are my rules?")
    assert back.speech == "Today you said: two trades and stop after one loss."
    assert fake.calls == []
    modes = [r["mode"] for r in deps.conn.execute("SELECT mode FROM captures")]
    assert modes == ["rules"] * 4


def test_nothing_is_saved_when_no_rule_follows(deps, fake):
    r = handle_command(deps, "my rule for today is")
    assert r.data["saved"] is False and "Say the rule" in r.speech
    assert handle_command(deps, "what is my plan").speech == "You haven't set a rule today."
    assert fake.calls == []


def test_the_nightly_review_gets_plan_and_result_and_is_told_not_to_advise(deps, fake):
    handle_command(deps, "my trading plan for today is one trade, half size")
    handle_command(deps, "my trading result today: two trades, full size")
    digest = brain_job.build_digest(deps.conn)
    assert "note: Plan: one trade, half size" in digest
    assert "note: Result: two trades, full size" in digest
    prompt = brain_job.SYSTEM_PROMPT
    assert "rule_checkin" in prompt
    assert "never give advice about trading, investing or money" in prompt
    assert "Do not bring in market prices" in prompt
    # The review may answer with the new kind.
    finding = brain_job.Finding(
        kind="rule_checkin", text="You planned one trade and reported two.", due=None,
        capture_ids=[],
    )  # fmt: skip
    assert brain_job.store_findings(deps.conn, brain_job.BrainFindings(items=[finding])) == 1
    assert fake.calls == []


def test_forget_that_removes_a_rule(deps):
    handle_command(deps, "my rule for today is no trades after lunch")
    r = handle_command(deps, "forget that")
    assert r.data["forgot"] == 1 and "rule check-in" in r.speech
    assert (
        deps.conn.execute("SELECT COUNT(*) FROM captures WHERE mode = 'rules'").fetchone()[0] == 0
    )
