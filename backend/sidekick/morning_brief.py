"""The morning brief: a few spoken sentences when the glasses go on for the first time in the
morning. Built from saved data (reminders, the shopping list, yesterday's saves, the month's
spend); no model is called, so it costs nothing and comes back at once.

Brain 2.0, feature 6 (SPEC section 3). Off unless SIDEKICK_MORNING_BRIEF is on; the phone also
has its own switch. The PC decides nothing about delivery: the phone asks when the glasses are
put on and says what comes back, at most once a day, between 5 AM and noon (its rule).
"""

from __future__ import annotations

import sqlite3
from datetime import UTC, date, datetime, time, timedelta

from . import budget, chief
from .config import Settings
from .modes.util import day_words

# Reminders named aloud; the rest are counted.
MOST_NAMED = 3
# The brief stays under this many words, so it is over before the coffee is poured.
MOST_WORDS = 70


def _greeting(now: datetime) -> str:
    return "Good morning." if now.hour < 12 else "Hello."


def _spoken(text: str) -> str:
    """A reminder's text as it reads mid-sentence: no final stop, no capital unless the
    second letter is one too (an initialism such as "IRS" stays)."""
    text = text.strip().rstrip(".")
    if len(text) > 1 and text[1].islower():
        return text[0].lower() + text[1:]
    return text


def _due_line(rows: list[sqlite3.Row], today: date) -> str | None:
    """A line such as "Today: water the fern and call the dentist." Overdue reminders count
    as today's."""
    due = []
    for row in rows:
        try:
            when = date.fromisoformat((row["due"] or "").strip()[:10])
        except ValueError:
            continue
        if when <= today:
            due.append(_spoken(row["text"]))
    if not due:
        return None
    named = due[:MOST_NAMED]
    rest = len(due) - len(named)
    if len(named) == 1:
        text = named[0]
    else:
        text = ", ".join(named[:-1]) + f" and {named[-1]}"
    more = f", and {rest} more" if rest else ""
    return f"Today: {text}{more}."


def _next_line(rows: list[sqlite3.Row], today: date) -> str | None:
    """A line such as "Next up: renew the passport on Friday." The soonest reminder after
    today."""
    for row in rows:
        try:
            when = date.fromisoformat((row["due"] or "").strip()[:10])
        except ValueError:
            continue
        if when > today:
            return f"Next up: {_spoken(row['text'])} {day_words(when.isoformat(), today)}."
    return None


def _utc(moment: datetime) -> str:
    """Captures are stored in UTC; a local midnight must be compared in UTC too."""
    return moment.astimezone(UTC).isoformat(timespec="seconds")


def _saved_yesterday(conn: sqlite3.Connection, now: datetime) -> int:
    start = datetime.combine(now.date() - timedelta(days=1), time.min).astimezone()
    end = datetime.combine(now.date(), time.min).astimezone()
    row = conn.execute(
        "SELECT COUNT(*) FROM captures WHERE created_at >= ? AND created_at < ?"
        " AND mode NOT IN ('forget', 'games', 'glance', 'ask')",
        (_utc(start), _utc(end)),
    ).fetchone()
    return int(row[0]) if row else 0


def _cut(words: list[str], most: int) -> str:
    """The first sentences that fit in `most` words."""
    if len(words) <= most:
        return " ".join(words)
    kept = words[:most]
    for i in range(len(kept) - 1, 0, -1):
        if kept[i].endswith((".", "!", "?")):
            return " ".join(kept[: i + 1])
    return " ".join(kept)


def brief(conn: sqlite3.Connection, settings: Settings, now: datetime | None = None) -> dict:
    """The brief as the phone gets it: `speech` to say and a card to show."""
    now = now or datetime.now().astimezone()
    today = now.date()
    rows = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NULL ORDER BY due IS NULL, due, created_at, id"
    ).fetchall()
    (shopping,) = conn.execute(
        "SELECT COUNT(*) FROM shopping_list WHERE done_at IS NULL"
    ).fetchone()
    saved = _saved_yesterday(conn, now)
    state = budget.status(conn, settings, now)

    parts = [_greeting(now), f"It's {now.strftime('%A, %B')} {now.day}."]
    if settings.chief:
        # The chief of staff's line for today, written overnight (Round C), first.
        line = chief.morning_line(conn, settings, now)
        if line:
            parts.append(line)
    due = _due_line(rows, today)
    if due:
        parts.append(due)
    nxt = _next_line(rows, today)
    if nxt:
        parts.append(nxt)
    if not due and not nxt:
        parts.append("Nothing is due.")
    if shopping:
        parts.append(f"{shopping} thing{'s' if shopping != 1 else ''} on the shopping list.")
    if saved:
        parts.append(f"You saved {saved} thing{'s' if saved != 1 else ''} yesterday.")
    if state.spent_usd >= 1:
        parts.append(f"Sidekick has cost ${state.spent_usd:.0f} this month.")
    speech = _cut(" ".join(parts).split(), MOST_WORDS)

    return {
        "speech": speech,
        "cards": [
            {
                "type": "brief",
                "title": "Morning brief",
                "date": f"{now.strftime('%a, %b')} {now.day}",
                "lines": parts[2:],
            }
        ],
        "card_size": 600,
    }
