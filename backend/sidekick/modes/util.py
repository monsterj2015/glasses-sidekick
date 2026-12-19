"""Small helpers shared by modes: name matching and plain-English times."""

from __future__ import annotations

import re
from datetime import date, datetime, timedelta

from ..clock import short

_FILLER = {"my", "the", "our", "a", "an", "some", "this", "that", "these", "those"}


def key(name: str) -> str:
    """A loose matching key: "My Keys" and "the key" both become "key"."""
    words = [w for w in re.findall(r"[a-z0-9]+", name.lower()) if w not in _FILLER]
    words = [
        w[:-1] if len(w) > 3 and w.endswith("s") and not w.endswith("ss") else w for w in words
    ]
    return " ".join(words)


def tidy(name: str) -> str:
    """Trim spaces, trailing punctuation and a leading "my" or "the"."""
    name = re.sub(r"\s+", " ", name).strip(" .,!?")
    return re.sub(r"^(my|the|our)\s+", "", name, flags=re.IGNORECASE)


def local(iso: str) -> datetime:
    """A stored UTC time in this PC's time zone."""
    return datetime.fromisoformat(iso).astimezone()


def today() -> date:
    return datetime.now().astimezone().date()


def when_words(iso: str, now: datetime | None = None) -> str:
    """ "today at 3:40 PM", "yesterday at 9:05 AM", "on Tuesday", "on Dec 3"."""
    then = local(iso)
    now = now or datetime.now().astimezone()
    days = (now.date() - then.date()).days
    clock = short(then)
    if days <= 0:
        return f"today at {clock}"
    if days == 1:
        return f"yesterday at {clock}"
    if days < 7:
        return f"on {then.strftime('%A')}"
    return f"on {then.strftime('%b')} {then.day}"


def day_words(iso_date: str, now: date | None = None) -> str:
    """ "today", "tomorrow", "on Friday", "on Dec 22": a date as it should be said aloud."""
    day = date.fromisoformat(iso_date)
    ahead = (day - (now or today())).days
    if ahead == 0:
        return "today"
    if ahead == 1:
        return "tomorrow"
    if 1 < ahead < 7:
        return f"on {day.strftime('%A')}"
    return f"on {day.strftime('%b')} {day.day}"


_WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]


def parse_due(text: str, start: date | None = None) -> tuple[str, str | None]:
    """Pull a simple date phrase off the end of a reminder.

    "call mom tomorrow" -> ("call mom", "2026-12-16"). Only plain phrases are understood;
    anything else leaves the text alone and the date empty.
    """
    start = start or today()
    patterns: list[tuple[str, object]] = [
        (r"\s+(?:by |on )?today$", lambda m: start),
        (r"\s+(?:by |on )?tomorrow$", lambda m: start + timedelta(days=1)),
        (r"\s+in (\d{1,3}) days?$", lambda m: start + timedelta(days=int(m.group(1)))),
        (r"\s+(?:in a|next) week$", lambda m: start + timedelta(days=7)),
        (
            r"\s+(?:by |on |next )?(" + "|".join(_WEEKDAYS) + r")$",
            lambda m: (
                start
                + timedelta(
                    days=(_WEEKDAYS.index(m.group(1).lower()) - start.weekday() - 1) % 7 + 1
                )
            ),
        ),
    ]
    for pattern, resolve in patterns:
        m = re.search(pattern, text, re.IGNORECASE)
        if m:
            return text[: m.start()].strip(), resolve(m).isoformat()
    return text.strip(), None


def join_words(words: list[str], limit: int = 4) -> str:
    """ "eggs, milk and butter", or the first few plus "and 3 more"."""
    words = list(words)
    if len(words) > limit:
        words = [*words[:limit], f"{len(words) - limit} more"]
    if len(words) <= 1:
        return "".join(words)
    return ", ".join(words[:-1]) + " and " + words[-1]


def plural(n: int, word: str) -> str:
    return f"{n} {word}{'' if n == 1 else 's'}"
