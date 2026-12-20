"""A restaurant bill: read it, check it adds up, then the tip and each person's share, exactly.

"Split this four ways with 20 percent tip." The money is whole cents throughout; a share that
doesn't divide evenly says who pays the extra cent. The tip is on the subtotal before tax
(say "tip on the total" for after), and a service charge already on the bill means no tip is
added unless one is asked for.
"""

from __future__ import annotations

import re

from pydantic import BaseModel

from .draw import table
from .engine import Outcome, Puzzle, Session


class Line(BaseModel):
    name: str
    cents: int


class BillReading(BaseModel):
    bill_in_view: bool
    items: list[Line]
    subtotal_cents: int | None
    tax_cents: int | None
    service_cents: int | None  # a service charge or automatic gratuity printed on the bill
    total_cents: int | None


READER = """\
You read a restaurant bill or check from a photo, for a calculator that splits it.

Give each item line with its price in cents (a line "2 Coffee 7.00" is one line of 700), the \
subtotal, the tax, any service charge or automatic gratuity already added, and the total, all \
in cents, each null if the bill doesn't show it. Leave out discounts' signs: a discount is a \
line with negative cents. Read only what is printed; never work a figure out yourself. If no \
bill is in view, say bill_in_view false.
"""

NUMBERS = {
    "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "twelve": 12, "half": 2,
}  # fmt: skip
PEOPLE = re.compile(
    r"\b(\d+|two|three|four|five|six|seven|eight|nine|ten|twelve|half)\s*"
    r"(?:ways?|people|of us|persons?|-?way)\b|\bbetween\s+(\d+|two|three|four|five|six|seven|"
    r"eight|nine|ten|twelve)\b|\bsplit (?:it|this|the bill|the check|the tab) in (half)\b",
    re.I,
)
# A percent only counts as the tip when "tip" is said with it ("20 percent tip", "tip 18%"),
# so "the tax was 8 percent" doesn't set one.
TIP = re.compile(
    r"\b(\d{1,2}(?:\.\d)?)\s*(?:%|percent|per cent)\s*(?:tip|gratuity)\b|"
    r"\b(?:tip|gratuity)\s+(?:of\s+)?(\d{1,2}(?:\.\d)?)\s*(?:%|percent|per cent)|"
    r"\bmake it (\d{1,2}(?:\.\d)?)\s*(?:%|percent|per cent)",
    re.I,
)
ON_SUBTOTAL = re.compile(r"\btip on (?:the )?subtotal\b|\bbefore tax\b", re.I)
NO_TIP = re.compile(r"\b(?:no tip|without (?:a )?tip|tip included)\b", re.I)
ON_TOTAL = re.compile(r"\btip on (?:the )?total\b|\bafter tax\b", re.I)


def money(cents: int) -> str:
    sign = "-" if cents < 0 else ""
    return f"{sign}${abs(cents) // 100:,}.{abs(cents) % 100:02d}"


def _count(text: str) -> int | None:
    m = PEOPLE.search(text)
    if not m:
        return None
    word = next(g for g in m.groups() if g)
    return int(word) if word.isdigit() else NUMBERS[word.lower()]


class Bill(Puzzle):
    kind = "bill"
    title = "Bill"
    words = r"\b(?:split|tip|bill|tab)\b|\bthe check\b"
    schema = BillReading
    reader_prompt = READER
    needs_photo_speech = "Show me the bill and say how to split it, like: split this four ways."

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        assert isinstance(reading, BillReading)
        if not reading.bill_in_view:
            return []
        out = []
        items = sum(i.cents for i in reading.items)
        if reading.items and reading.subtotal_cents is not None:
            if abs(items - reading.subtotal_cents) > 1:
                out.append(
                    f"the items add up to {money(items)} but the subtotal reads "
                    f"{money(reading.subtotal_cents)}"
                )
        base = reading.subtotal_cents if reading.subtotal_cents is not None else items
        if reading.total_cents is not None and (reading.subtotal_cents or reading.items):
            expected = base + (reading.tax_cents or 0) + (reading.service_cents or 0)
            if abs(expected - reading.total_cents) > 1:
                out.append(
                    f"subtotal, tax and service make {money(expected)} but the total reads "
                    f"{money(reading.total_cents)}"
                )
        if reading.total_cents is None and not reading.items:
            out.append("no total and no item prices were read")
        return out

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, BillReading)
            if not reading.bill_in_view:
                return Outcome("I can't see a bill. " + self.needs_photo_speech, "No bill in view.")
            state["bill"] = reading.model_dump()
            state.setdefault("people", 1)
            state.setdefault("tip", None)
        if "bill" not in state:
            return Outcome(self.needs_photo_speech, self.needs_photo_speech)
        # What was said now changes the split; anything not said keeps the last value.
        people = _count(said)
        if people:
            state["people"] = people
        tip = TIP.search(said)
        if tip:
            state["tip"] = float(next(g for g in tip.groups() if g))
        if NO_TIP.search(said):
            state["tip"] = 0.0
        if ON_TOTAL.search(said):
            state["tip_on_total"] = True
        if ON_SUBTOTAL.search(said):
            state["tip_on_total"] = False
        return self._split(state)

    def _split(self, state: dict) -> Outcome:
        bill = BillReading(**state["bill"])
        extras = (bill.tax_cents or 0) + (bill.service_cents or 0)
        if bill.subtotal_cents is not None:
            subtotal = bill.subtotal_cents
        elif bill.items:
            subtotal = sum(i.cents for i in bill.items)
        else:
            # Only a total was read: the subtotal is what's left after tax and service.
            subtotal = (bill.total_cents or 0) - extras
        total = (
            bill.total_cents
            if bill.total_cents is not None
            else subtotal + (bill.tax_cents or 0) + (bill.service_cents or 0)
        )
        pct = state.get("tip")
        if pct is None:
            pct = 0.0 if bill.service_cents else 20.0
        base = total if state.get("tip_on_total") else subtotal
        # Whole cents, a half cent rounded up (float round() rounds halves to even).
        tip = (base * round(pct * 10) + 500) // 1000
        grand = total + tip
        people = max(1, int(state.get("people") or 1))
        each, extra = divmod(grand, people)
        rows = [("Subtotal", money(subtotal))]
        if bill.tax_cents:
            rows.append(("Tax", money(bill.tax_cents)))
        if bill.service_cents:
            rows.append(("Service already added", money(bill.service_cents)))
        tip_word = f"Tip {pct:g}%" + (" of the total" if state.get("tip_on_total") else "")
        rows += [(tip_word, money(tip)), ("Total to pay", money(grand))]
        if people > 1:
            rows.append((f"Each of {people}", money(each)))
        say = f"With a {pct:g} percent tip of {money(tip)}, the total is {money(grand)}."
        if bill.service_cents and not state.get("tip"):
            say = f"Service of {money(bill.service_cents)} is already on it, so no tip added: "
            say += f"the total is {money(grand)}."
        if people > 1:
            say += f" Each of {people} pays {money(each)}"
            if extra:
                say += f", and {extra} of you pay{'s' if extra == 1 else ''} a cent more"
                rows.append((f"{extra} pay{'s' if extra == 1 else ''} one cent more", ""))
            say += "."
        footer = "Tip on the subtotal before tax." if not state.get("tip_on_total") else ""
        return Outcome(say, say, table("Bill", rows, footer), "Bill")
