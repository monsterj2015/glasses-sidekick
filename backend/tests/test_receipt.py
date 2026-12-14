from __future__ import annotations

import json

import pytest

from sidekick.claude_client import ClaudeReply, Usage
from sidekick.modes.receipt import (
    ReceiptExtraction,
    ReceiptItem,
    money,
    parse_cents,
    parse_date,
)
from sidekick.pipeline import handle_command

from .conftest import FIXTURES


def receipt(**overrides) -> ReceiptExtraction:
    base = {
        "is_receipt": True,
        "merchant": "Walmart",
        "date": "2026-12-03",
        "items": [ReceiptItem(name="Milk", qty=1, price="3.89")],
        "subtotal": "22.10",
        "tax": "1.31",
        "tip": None,
        "total": "23.41",
        "payment_type": "debit",
        "card_last4": "4417",
        "category": "groceries",
        "return_by": None,
        "unreadable_note": None,
    }
    return ReceiptExtraction(**{**base, **overrides})


@pytest.mark.parametrize(
    ("text", "cents"),
    [("23.41", 2341), ("$1,234.50", 123450), ("7", 700), ("-3.65", -365), ("0.5", 50)],
)
def test_parse_cents(text, cents):
    assert parse_cents(text) == cents


@pytest.mark.parametrize("text", [None, "", "23.4.1", "abc", "23.415", "about 20"])
def test_parse_cents_rejects_anything_unclear(text):
    assert parse_cents(text) is None


def test_parse_date_keeps_only_real_dates():
    assert parse_date("2026-12-03") == "2026-12-03"
    assert parse_date("2026-02-30") is None
    assert parse_date("12/03/2026") is None
    assert parse_date(None) is None


def test_money():
    assert money(2341) == "$23.41"
    assert money(123450) == "$1,234.50"
    assert money(-365) == "-$3.65"


def test_logs_a_receipt_and_speaks_the_spec_sentence(deps, fake, photo):
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.speech == "$23.41 at Walmart, groceries. Saved."
    assert reply.data["saved"] is True
    assert reply.data["mode"] == "receipt"
    row = deps.conn.execute("SELECT * FROM receipts").fetchone()
    assert (row["merchant"], row["date"], row["total_cents"]) == ("Walmart", "2026-12-03", 2341)
    assert row["card_last4"] == "4417"
    items = deps.conn.execute("SELECT * FROM receipt_items").fetchall()
    assert [(i["name"], i["price_cents"]) for i in items] == [("Milk", 389)]


def test_receipt_uses_the_smart_model_and_the_larger_image(deps, fake, photo):
    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])

    (call,) = fake.calls  # the keyword rule routed it, so there is no router call
    assert call.model == deps.settings.smart_model
    assert call.schema is ReceiptExtraction
    assert len(call.images) == 1


def test_image_is_stored_under_year_and_month(deps, fake, photo):
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])

    row = deps.conn.execute(
        "SELECT * FROM captures WHERE id = ?", (reply.data["capture_id"],)
    ).fetchone()
    year, month = row["created_at"][:4], row["created_at"][5:7]
    assert row["image_path"] == f"images/{year}/{month}/{row['id']}.jpg"
    assert (deps.settings.data_dir / row["image_path"]).is_file()


def test_unreadable_fields_stay_null(deps, fake, photo):
    fake.answers = [
        receipt(merchant=None, date=None, tax=None, card_last4=None, category=None, items=[])
    ]
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.speech == "$23.41. Saved."
    row = deps.conn.execute("SELECT * FROM receipts").fetchone()
    assert row["merchant"] is None and row["date"] is None and row["tax_cents"] is None
    assert "Date: not readable" in reply.display


def test_values_that_are_not_clean_are_stored_as_null(deps, fake, photo):
    fake.answers = [receipt(date="12/03/2026", tax="about 1", card_last4="44171234")]
    handle_command(deps, "log this receipt", [photo])

    row = deps.conn.execute("SELECT * FROM receipts").fetchone()
    assert row["date"] is None and row["tax_cents"] is None and row["card_last4"] is None


def test_unreadable_total_asks_for_a_retake_and_saves_nothing(deps, fake, photo):
    fake.answers = [receipt(total=None, unreadable_note="The total is covered by a stain.")]
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.speech == "I couldn't read the total. Please retake the photo."
    assert "covered by a stain" in reply.display
    assert reply.data["saved"] is False
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 0


def test_not_a_receipt_saves_nothing(deps, fake, photo):
    fake.answers = [receipt(is_receipt=False, total=None, merchant=None, items=[])]
    reply = handle_command(deps, "log this receipt", [photo])

    assert "doesn't look like a receipt" in reply.speech
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 0


def test_duplicate_is_not_saved_twice(deps, fake, photo):
    fake.answers = [receipt(), receipt(merchant="WALMART ")]
    handle_command(deps, "log this receipt", [photo])
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.speech == "Already logged: $23.41 at WALMART . Not saved again."
    assert reply.data["reason"] == "duplicate"
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 1


def test_same_total_on_another_day_is_not_a_duplicate(deps, fake, photo):
    fake.answers = [receipt(), receipt(date="2026-12-04")]
    handle_command(deps, "log this receipt", [photo])
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.data["saved"] is True
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 2


def test_receipt_without_a_photo(deps, fake):
    reply = handle_command(deps, "log this receipt")
    assert reply.speech == "I need a photo of the receipt."
    assert fake.calls == []


def test_refusal_is_reported_not_raised(deps, fake, photo):
    fake.answers = [ClaudeReply(model="claude-sonnet-5-5", usage=Usage(900, 0), refused=True)]
    reply = handle_command(deps, "log this receipt", [photo])

    assert reply.speech == "I couldn't process that one."
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 0
    # The declined call is still counted against the budget.
    assert deps.conn.execute("SELECT COUNT(*) FROM usage").fetchone()[0] == 1


def test_receipt_is_searchable(deps, fake, photo):
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])

    hit = deps.conn.execute("SELECT capture_id FROM search WHERE search MATCH 'milk'").fetchone()
    assert hit["capture_id"] == reply.data["capture_id"]


def test_fixture_set_is_ten_synthetic_receipts():
    folder = FIXTURES / "receipts"
    expected = json.loads((folder / "expected.json").read_text(encoding="utf-8"))
    assert len(expected) == 10
    for name, want in expected.items():
        assert (folder / name).is_file()
        assert want["total"] is None or parse_cents(want["total"]) is not None
        assert want["date"] is None or parse_date(want["date"]) == want["date"]


def test_eval_scores_total_and_date(deps, fake):
    """The scoring used by `python -m sidekick eval receipts`, driven by FakeClaude."""
    from sidekick.evals import run_receipt_eval

    folder = FIXTURES / "receipts"
    expected = json.loads((folder / "expected.json").read_text(encoding="utf-8"))
    names = sorted(expected)
    answers = [receipt(total=expected[n]["total"], date=expected[n]["date"]) for n in names]
    answers[0] = receipt(total="0.01", date=expected[names[0]]["date"])  # one wrong total
    fake.answers = answers

    results = run_receipt_eval(deps.claude, folder)
    assert [r.ok for r in results] == [False] + [True] * 9
