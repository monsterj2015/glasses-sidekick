"""A parking sign: read each panel's rule, then "can I park here now, and until when", exactly.

The sign's rules are checked against the time of the command (Central time, like every time
Sidekick shows). Nothing about where the car is goes anywhere: no location is read, sent or
kept, only the words on the sign.
"""

from __future__ import annotations

import re
from datetime import datetime, timedelta
from typing import Literal

from pydantic import BaseModel

from .. import clock
from .draw import table
from .engine import Outcome, Puzzle, Session

Day = Literal["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
DAYS = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
DAY_NAMES = {
    "mon": "Monday", "tue": "Tuesday", "wed": "Wednesday", "thu": "Thursday", "fri": "Friday",
    "sat": "Saturday", "sun": "Sunday",
}  # fmt: skip
BANNED = ("no_parking", "no_stopping", "no_standing", "tow_away", "street_cleaning")


class Rule(BaseModel):
    kind: Literal[
        "no_parking",
        "no_stopping",
        "no_standing",
        "tow_away",
        "street_cleaning",
        "time_limit",
        "permit_only",
        "loading_zone",
    ]
    days: list[Day]  # empty: every day
    start: str | None  # "16:00", 24-hour; null with end null: all day
    end: str | None
    limit_minutes: int | None  # time_limit only
    permit: str | None  # permit_only: the zone or permit named
    words: str  # the panel's own words, shortened


class SignReading(BaseModel):
    sign_in_view: bool
    rules: list[Rule]


READER = """\
You read a street parking sign from a photo, for a checker that says whether parking is \
allowed now. Give one rule per restriction on the sign: its kind, the days it applies (empty \
for every day; "Mon-Fri" is mon, tue, wed, thu, fri), its start and end as 24-hour HH:MM \
(both null when it applies all day), the time limit in minutes for a limit ("2 HOUR PARKING" \
is 120), the permit or zone for permit-only parking, and the panel's words in short. A sign \
with several panels is several rules. Read only the sign; if none is in view, say \
sign_in_view false.
"""

HHMM = re.compile(r"^(?:([01]?\d|2[0-3]):([0-5]\d)|(24):(00))$")
FOR_HOURS = re.compile(
    r"\bfor\s+(half an|\d+|an?|one|two|three|four|five|six|seven|eight|ten|twelve|fifteen|"
    r"twenty|thirty|forty five|ninety)\s*(hours?|hrs?|minutes?|mins?)\b",
    re.I,
)
SMALL = {
    "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
    "seven": 7, "eight": 8, "ten": 10, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
    "forty five": 45, "ninety": 90,
}  # fmt: skip


def _minutes(hhmm: str) -> int:
    found = HHMM.match(hhmm)
    assert found is not None, hhmm  # problems() refused any other form before this runs
    h, m = (g for g in found.groups() if g is not None)
    return int(h) * 60 + int(m)


def _applies_on(rule: Rule, day: str) -> bool:
    return not rule.days or day in rule.days


def _windows(rule: Rule, day_start: datetime) -> list[tuple[datetime, datetime]]:
    """When the rule is in force on the day starting at `day_start` (local midnight)."""
    day = DAYS[day_start.weekday()]
    if not _applies_on(rule, day):
        return []
    if rule.start is None or rule.end is None:
        return [(day_start, day_start + timedelta(days=1))]
    a, b = _minutes(rule.start), _minutes(rule.end)
    if b <= a:  # overnight, like 22:00 to 06:00
        return [(day_start + timedelta(minutes=a), day_start + timedelta(days=1, minutes=b))]
    return [(day_start + timedelta(minutes=a), day_start + timedelta(minutes=b))]


def _in_force(rule: Rule, at: datetime) -> tuple[datetime, datetime] | None:
    midnight = at.replace(hour=0, minute=0, second=0, microsecond=0)
    for day_start in (midnight - timedelta(days=1), midnight):  # yesterday's overnight rule too
        for start, end in _windows(rule, day_start):
            if start <= at < end:
                return start, end
    return None


def _next_start(rule: Rule, at: datetime, within: timedelta) -> datetime | None:
    midnight = at.replace(hour=0, minute=0, second=0, microsecond=0)
    for days in range(0, 8):
        for start, _ in _windows(rule, midnight + timedelta(days=days)):
            if at < start <= at + within:
                return start
    return None


def verdict(rules: list[Rule], at: datetime, stay: timedelta) -> tuple[bool, str]:
    """Whether parking is allowed at `at` for `stay`, and the sentence that says so."""
    for rule in rules:
        if rule.kind in BANNED or rule.kind == "loading_zone":
            window = _in_force(rule, at)
            if window:
                until = clock.short(window[1])
                what = rule.words or rule.kind.replace("_", " ")
                return False, f"No: {what}, until {until}."
    for rule in rules:
        if rule.kind == "permit_only" and _in_force(rule, at):
            return False, f"Only with a {rule.permit or 'permit'} permit right now."
    limit = None
    for rule in rules:
        if rule.kind == "time_limit" and rule.limit_minutes and _in_force(rule, at):
            limit = min(limit or rule.limit_minutes, rule.limit_minutes)
    leave = at + stay
    if limit is not None:
        leave = min(leave, at + timedelta(minutes=limit))
    # A ban that starts before you'd have to leave anyway; the limit when it ends first.
    soon = [
        (start, rule)
        for rule in rules
        if rule.kind in BANNED or rule.kind in ("loading_zone", "permit_only")
        for start in [_next_start(rule, at, leave - at)]
        if start is not None
    ]
    if soon:
        start, rule = min(soon, key=lambda s: s[0])
        what = rule.words or rule.kind.replace("_", " ")
        return True, f"Yes, but move by {clock.short(start)}: {what}."
    if limit is not None:
        return True, f"Yes, for {_span(limit)}: until {clock.short(at + timedelta(minutes=limit))}."
    return True, "Yep, you're good to park here right now."


def _span(minutes: int) -> str:
    if minutes % 60 == 0:
        h = minutes // 60
        return f"{h} hour{'s' if h != 1 else ''}"
    return f"{minutes} minutes"


def _stay(said: str) -> timedelta:
    m = FOR_HOURS.search(said)
    if not m:
        return timedelta(hours=2)
    word, unit = m.group(1).lower(), m.group(2).lower()
    if word == "half an":
        return timedelta(minutes=30) if unit.startswith("h") else timedelta(seconds=30)
    n = SMALL.get(word) or int(word)
    return timedelta(hours=n) if unit.startswith("h") else timedelta(minutes=n)


class Parking(Puzzle):
    kind = "parking"
    title = "Parking sign"
    words = r"\b(?:park|parking)\b"
    schema = SignReading
    reader_prompt = READER
    needs_photo_speech = "Show me the parking sign and ask again: can I park here?"

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        assert isinstance(reading, SignReading)
        if not reading.sign_in_view:
            return []
        out = []
        if not reading.rules:
            out.append("a sign with no rules was read")
        for rule in reading.rules:
            for t in (rule.start, rule.end):
                if t is not None and not HHMM.match(t):
                    out.append(f"{t!r} is not a 24-hour time")
            if (rule.start is None) != (rule.end is None):
                out.append(f"{rule.words or rule.kind}: a start without an end")
            if rule.kind == "time_limit" and not rule.limit_minutes:
                out.append(f"{rule.words or 'a time limit'}: no limit in minutes")
        return out

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        return self.check_at(reading, session, said, datetime.now(clock.ZONE))

    def check_at(
        self, reading: BaseModel | None, session: Session, said: str, now: datetime
    ) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, SignReading)
            if not reading.sign_in_view:
                return Outcome("I don't see a sign. " + self.needs_photo_speech, "No sign.")
            state["sign"] = reading.model_dump()
        if "sign" not in state:
            return Outcome(self.needs_photo_speech, self.needs_photo_speech)
        sign = SignReading(**state["sign"])
        ok, say = verdict(sign.rules, now.astimezone(clock.ZONE), _stay(said))
        rows = [(r.words or r.kind.replace("_", " "), _when(r)) for r in sign.rules]
        return Outcome(say, say, table("Yes" if ok else "No", rows, say), "Parking")


def _when(rule: Rule) -> str:
    days = ", ".join(DAY_NAMES[d][:3] for d in rule.days) if rule.days else "every day"
    if rule.start is None:
        return f"{days}, all day"
    today = datetime.now(clock.ZONE).replace(second=0, microsecond=0)
    a = today.replace(hour=_minutes(rule.start) // 60 % 24, minute=_minutes(rule.start) % 60)
    b = today.replace(hour=_minutes(rule.end) // 60 % 24, minute=_minutes(rule.end) % 60)
    return f"{days}, {clock.short(a)} to {clock.short(b)}"
