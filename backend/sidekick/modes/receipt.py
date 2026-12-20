"""receipt mode: "log this receipt" (SPEC section 4, mode 1)."""

from __future__ import annotations

import re
import sqlite3
from datetime import date
from decimal import Decimal, InvalidOperation
from typing import Literal

from PIL import Image
from pydantic import BaseModel

from ..claude_client import Claude, ClaudeReply
from ..images import encode_for_claude
from .base import CommandContext, Mode, Reply

Category = Literal[
    "groceries",
    "dining",
    "gas",
    "pharmacy",
    "household",
    "clothing",
    "electronics",
    "entertainment",
    "transport",
    "health",
    "other",
]

SYSTEM_PROMPT = """\
You read photos of shopping receipts for one person's expense log. They use the log for \
budgeting and for returns, so a wrong value does more harm than a missing one. If a field is \
not printed, is cut off, smudged or covered, or you cannot read every character of it with \
confidence, return null for that field. Never fill a gap with what the value probably is, and \
never work a missing amount out from other lines: a total you derived by adding items is a \
guess, not a reading.

How to fill the fields:
- is_receipt: false if the photo does not show a receipt. Then leave everything else null or empty.
- merchant: the store or restaurant name as printed at the top, without address or store number.
- date: the purchase date as YYYY-MM-DD. These are US receipts, so 03/04/2026 is March 4. \
Two-digit years are 20xx. Use the transaction date, not a return-by or printed-on date.
- items: one entry per purchased line, in printed order. name as printed. qty is the printed \
quantity or weight, or 1 when a line is a single item with no quantity shown. price is the \
line's total price. Leave out lines that are not purchases (subtotal, tax, payment, change).
- subtotal, tax, tip, total: digits with two decimals and no currency symbol, such as "23.41". \
total is the final amount charged, after tax and tip. tip is null unless a tip is printed or \
handwritten legibly. If a discount line makes a value negative, keep the minus sign.
- payment_type: how it was paid, if the receipt says.
- card_last4: the last four card digits only if they are printed. Never any other card digits.
- category: the best single fit for the purchase as a whole.
- return_by: only if the receipt prints an actual return-by date. A policy such as "returns \
within 30 days" is not a printed date, so that gives null.
- unreadable_note: one short sentence naming what you could not read and why (for example \
"The total is covered by a stain."), or null if everything printed was readable.
"""


class ReceiptItem(BaseModel):
    name: str
    qty: float | None
    price: str | None


class ReceiptExtraction(BaseModel):
    is_receipt: bool
    merchant: str | None
    date: str | None
    items: list[ReceiptItem]
    subtotal: str | None
    tax: str | None
    tip: str | None
    total: str | None
    payment_type: Literal["cash", "credit", "debit", "gift_card", "mobile_wallet", "other"] | None
    card_last4: str | None
    category: Category | None
    return_by: str | None
    unreadable_note: str | None


def parse_cents(value: str | None) -> int | None:
    """'23.41' or '$1,234.50' -> cents. None if it is not a clean amount."""
    if value is None:
        return None
    cleaned = value.strip().replace("$", "").replace(",", "")
    if not re.fullmatch(r"-?\d+(\.\d{1,2})?", cleaned):
        return None
    try:
        return int((Decimal(cleaned) * 100).to_integral_value())
    except InvalidOperation:
        return None


def parse_date(value: str | None) -> str | None:
    """Keep only real YYYY-MM-DD dates."""
    if value is None:
        return None
    try:
        return date.fromisoformat(value.strip()).isoformat()
    except ValueError:
        return None


def money(cents: int) -> str:
    return f"-${-cents / 100:,.2f}" if cents < 0 else f"${cents / 100:,.2f}"


def merchant_key(name: str) -> str:
    return re.sub(r"[^a-z0-9]", "", name.lower())


def extract(
    claude: Claude, image: Image.Image, capture_id: str | None = None, purpose: str = "receipt"
) -> tuple[ReceiptExtraction, ClaudeReply]:
    """Ask Claude to read one receipt photo."""
    reply = claude.ask(
        purpose=purpose,
        tier=ReceiptMode.tier,
        system=SYSTEM_PROMPT,
        text="Read this receipt.",
        images=[encode_for_claude(image, claude.settings.detail_image_px)],
        schema=ReceiptExtraction,
        max_tokens=8000,
        effort="medium",
        capture_id=capture_id,
    )
    assert isinstance(reply.parsed, ReceiptExtraction)
    return reply.parsed, reply


def find_duplicate(
    conn: sqlite3.Connection, merchant: str | None, day: str | None, total_cents: int
) -> sqlite3.Row | None:
    """A receipt already saved with the same merchant, date and total."""
    if not merchant or not day:
        return None
    rows = conn.execute(
        "SELECT * FROM receipts WHERE date = ? AND total_cents = ? AND merchant IS NOT NULL",
        (day, total_cents),
    ).fetchall()
    key = merchant_key(merchant)
    return next((r for r in rows if merchant_key(r["merchant"]) == key), None)


class ReceiptMode(Mode):
    name = "receipt"
    offline = "keep"
    examples = ["log this receipt", "save this receipt", "add this receipt to my expenses"]
    keywords = [r"\breceipts?\b"]
    system_prompt = SYSTEM_PROMPT
    output_schema = ReceiptExtraction
    camera = "hq_photo"
    tier = "smart"
    # Logging a receipt costs about a cent and is the point of the app, so it keeps
    # working after the monthly budget is used up (with the warning in the reply).
    essential = True

    def handle(self, ctx: CommandContext) -> Reply:
        if not ctx.images:
            return Reply("I need a photo of the receipt.", "No photo came with that command.")
        r, _ = extract(ctx.claude, ctx.images[0], ctx.capture_id)
        if not r.is_receipt:
            return Reply(
                "That doesn't look like a receipt. Try another photo?",
                "The photo doesn't show a receipt, so nothing was saved.",
                {"saved": False, "reason": "not_a_receipt"},
            )
        total = parse_cents(r.total)
        if total is None:
            note = r.unreadable_note or "The total wasn't readable."
            return Reply(
                "I can't make out the total. Try another photo?",
                f"{note} Nothing was saved. Retake the photo with the whole receipt in view.",
                {"saved": False, "reason": "total_unreadable"},
            )

        day = parse_date(r.date)
        where = f" at {r.merchant}" if r.merchant else ""
        dupe = find_duplicate(ctx.conn, r.merchant, day, total)
        if dupe is not None:
            return Reply(
                f"Already logged: {money(total)}{where}. Not saved again.",
                f"A receipt for {money(total)}{where} on {day} is already saved.",
                {"saved": False, "reason": "duplicate", "receipt_id": dupe["id"]},
            )

        fields = {
            "merchant": r.merchant,
            "date": day,
            "subtotal_cents": parse_cents(r.subtotal),
            "tax_cents": parse_cents(r.tax),
            "tip_cents": parse_cents(r.tip),
            "total_cents": total,
            "payment_type": r.payment_type,
            "card_last4": r.card_last4 if re.fullmatch(r"\d{4}", r.card_last4 or "") else None,
            "category": r.category,
            "return_by": parse_date(r.return_by),
        }
        cur = ctx.conn.execute(
            f"INSERT INTO receipts (capture_id, {', '.join(fields)})"
            f" VALUES (?, {', '.join('?' * len(fields))})",
            (ctx.capture_id, *fields.values()),
        )
        items = [
            {"name": i.name, "qty": i.qty, "price_cents": parse_cents(i.price)} for i in r.items
        ]
        ctx.conn.executemany(
            "INSERT INTO receipt_items (receipt_id, name, qty, price_cents) VALUES (?,?,?,?)",
            [(cur.lastrowid, i["name"], i["qty"], i["price_cents"]) for i in items],
        )
        ctx.conn.commit()

        category = f", {r.category}" if r.category else ""
        lines = [f"{money(total)}{where}{category}", f"Date: {day or 'not readable'}"]
        for label, key in (("Subtotal", "subtotal"), ("Tax", "tax"), ("Tip", "tip")):
            key += "_cents"
            if fields[key] is not None:
                lines.append(f"{label}: {money(fields[key])}")
        if r.payment_type:
            last4 = f" ending {fields['card_last4']}" if fields["card_last4"] else ""
            lines.append(f"Paid by: {r.payment_type.replace('_', ' ')}{last4}")
        if fields["return_by"]:
            lines.append(f"Return by: {fields['return_by']}")
        lines.append(f"{len(items)} item{'' if len(items) == 1 else 's'}")
        for i in items:
            price = f"  {money(i['price_cents'])}" if i["price_cents"] is not None else ""
            lines.append(f"  {i['name']}{price}")
        if r.unreadable_note:
            lines.append(f"Note: {r.unreadable_note}")
        return Reply(
            f"{money(total)}{where}{category}. Saved.",
            "\n".join(lines),
            {"saved": True, "receipt_id": cur.lastrowid, **fields, "items": items},
            search_text=" ".join([r.merchant or "", r.category or "", *(i["name"] for i in items)]),
        )
