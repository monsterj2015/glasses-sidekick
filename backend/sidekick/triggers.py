""" "Next time" triggers (Brain 2.0, feature 2): a reminder that waits for a place, a thing
or a person instead of a date.

Parsed here by rules, no model, and stored on the reminder. What watches for each kind:

- place: the phone. It finds the place near itself (MapKit) and sets geofences; the PC is told
  only "trigger 12 fired", never where the phone is.
- object: the phone again, from the labels its own classifier gives a photo it was taking
  anyway. The PC gets the trigger, not the labels.
- person: nobody watches. It fires when the wearer says "I'm with Jake". Never a face.
"""

from __future__ import annotations

import re
import sqlite3
from dataclasses import dataclass

from . import story
from .db import now_iso
from .modes.util import key, tidy

KINDS = ("place", "object", "person")
# What the phone watches for; a person trigger never leaves the PC.
WATCHED = ("place", "object")

_LEAD = r"(?:the\s+)?next\s+time|when(?:ever)?"
_AM = r"(?:'m|’m| am)"
_ARTICLE = r"(?:the|a|an|some|my|our)\s+"
# Lazy, so the value stops at the comma or at "remind me"; `_END` is what may follow it.
_VALUE = r"(?P<value>[^,.;!?]+?)"
_END = r"(?=\s*(?:[,.;!?]|$|\b(?:remind|tell|ask|have)\s+me\b|\bi\s+(?:should|need|have|want)\b))"
_CONDITIONS = (
    ("person", rf"\b(?:{_LEAD})\s+i{_AM}\s+with\s+{_VALUE}{_END}"),
    ("person", rf"\b(?:{_LEAD})\s+i\s+(?:talk|speak|chat)\s+(?:to|with)\s+{_VALUE}{_END}"),
    (
        "place",
        rf"\b(?:{_LEAD})\s+i(?:{_AM}(?:\s+(?:back|over|out|shopping))?"
        rf"|\s+(?:get|go|stop|arrive|pass|shop|drive|walk)(?:\s+(?:back|by|past))?)"
        rf"\s+(?:at|to|in|near|by)\s+(?:{_ARTICLE})?{_VALUE}{_END}",
    ),
    ("place", rf"\b(?:{_LEAD})\s+i\s+(?:visit|reach)\s+(?:{_ARTICLE})?{_VALUE}{_END}"),
    (
        "seen",
        rf"\b(?:{_LEAD})\s+i\s+(?:see|spot|find|pass|meet|run\s+into)\s+"
        rf"(?P<article>{_ARTICLE})?{_VALUE}{_END}",
    ),
)
_START = r"^\W*(?:(?:hey\s+)?sidekick\W+)?(?:please\s+)?"
_ASK = re.compile(
    _START + r"(?:(?:remind|tell)\s+me\s+(?:to\s+|about\s+|that\s+)?"
    r"|i\s+(?:should|need to|have to|want to)\s+)?",
    re.IGNORECASE,
)
# "Remind me next time I'm at Costco to buy batteries": the condition sits inside the ask.
_INSIDE = re.compile(
    _START
    + rf"(?:remind|tell)\s+me\s+(?P<cond>(?:{_LEAD})\s+i\b.+)\s+(?:to|that|about)\s+(?P<what>.+)$",
    re.IGNORECASE,
)
_TITLE = re.compile(r"\b(Dr|St|Mr|Mrs|Ms|Mt)\.", re.IGNORECASE)
# Not somewhere Apple Maps can find, or not a place at all ("when I'm in range").
_NOWHERE = {"home", "work", "here", "there", "bed", "town", "range", "school", "office"}
_NOBODY = {"you", "them", "him", "her", "it", "us", "me", "that", "this", "one", "someone"}
_NOTHING = {"", "remind", "remindme", "tell", "tellme", "forget"}
# The mode's keyword rules, which the phone applies too. A trigger is a whole command that
# opens with the condition or with "remind me", so "log this receipt, and next time I'll use
# the other card" and "what should I do next time I get a headache" stay where they were.
KEYWORDS = [
    _START
    + r"(?:the\s+)?next\s+time\s+i\b.+\b(?:(?:remind|tell)\s+me|i\s+(?:should|need|have|want))\b",
    _START + rf"when(?:ever)?\s+i{_AM}\s+(?:at|with|near|back\s+at)\b.+\b(?:remind|tell)\s+me\b",
    _START + r"(?:remind|tell)\s+me\b.+\b(?:the\s+)?next\s+time\s+i\b",
    _START + rf"(?:remind|tell)\s+me\b.+\bwhen(?:ever)?\s+i{_AM}\s+(?:at|with|near|back\s+at)\b",
]
_WITH = (
    _START + rf"i{_AM}\s+(?:here\s+)?with\s+(?:my\s+|the\s+)?"
    r"(?!(?:you|them|him|her|it|us|me|that|this|everyone|someone)\b)"
    r"(?P<who>[A-Za-z][\w'’-]*\.?(?:\s+[A-Za-z][\w'’-]*)?)\W*$"
)
WITH = re.compile(_WITH, re.IGNORECASE)
KEYWORDS.append(_WITH)


def met(transcript: str) -> str | None:
    """ "I'm with Jake" -> "Jake"; "I'm with Dr. Patel" -> "Dr Patel". None for anything else."""
    found = WITH.match(_TITLE.sub(r"\1", transcript))
    if not found:
        return None
    who = " ".join(found.group("who").split())
    return who[0].upper() + who[1:]


@dataclass(frozen=True)
class Parsed:
    kind: str
    value: str
    what: str


def parse(transcript: str) -> Parsed | None:
    """ "Next time I'm at Costco, remind me to buy batteries" -> place, Costco, "Buy batteries".
    None when there is no condition, nothing to be reminded of, or a place no map knows
    ("home"): the command is then an ordinary reminder."""
    text = _TITLE.sub(r"\1", transcript)
    inside = _INSIDE.match(text)
    if inside:
        text = f"{inside.group('cond')}, remind me to {inside.group('what')}"
    for kind, pattern in _CONDITIONS:
        found = re.search(pattern, text, re.IGNORECASE)
        if not found:
            continue
        value = tidy(found.group("value"))
        if kind == "seen":
            # "I see Jake" is a person, "I see a pharmacy" a thing: a name comes with no
            # article and, from the recogniser, with a capital.
            named = not found.group("article") and value[:1].isupper() and len(value.split()) <= 2
            kind = "person" if named else "object"
        rest = (text[: found.start()] + " " + text[found.end() :]).strip(" ,.;!?")
        what = tidy(_ASK.sub("", rest, count=1)).strip(" ,.;!?")
        if not value or value[0].isdigit() or value.lower() in _NOBODY:
            return None
        if re.sub(r"\W+", "", what.lower()) in _NOTHING:
            return None
        if kind == "place" and key(value) in _NOWHERE:
            return None
        return Parsed(kind, value[:60], what[0].upper() + what[1:])
    return None


def lead(kind: str, value: str) -> str:
    """ "Next time at Costco", the label on the reminder's row."""
    if kind == "place":
        return f"Next time at {value}"
    if kind == "person":
        return f"Next time with {value}"
    return f"Next time you see {_a(value)}"


def _a(value: str) -> str:
    return (
        value if value[:1].isupper() else f"{'an' if value[:1].lower() in 'aeiou' else 'a'} {value}"
    )


def label(row: sqlite3.Row) -> str | None:
    if not row["trigger_kind"]:
        return None
    return lead(row["trigger_kind"], row["trigger_value"])


def add(conn: sqlite3.Connection, parsed: Parsed, capture_id: str | None) -> int:
    cursor = conn.execute(
        "INSERT INTO reminders (capture_id, source, kind, text, created_at, trigger_kind,"
        " trigger_value) VALUES (?, 'me', 'follow_up', ?, ?, ?, ?)",
        (capture_id, parsed.what, now_iso(), parsed.kind, parsed.value),
    )
    conn.commit()
    return int(cursor.lastrowid)


def waiting(conn: sqlite3.Connection, kinds: tuple[str, ...] = KINDS) -> list[sqlite3.Row]:
    """Open reminders whose trigger has not fired yet, oldest first."""
    marks = ",".join("?" for _ in kinds)
    return conn.execute(
        f"SELECT * FROM reminders WHERE done_at IS NULL AND trigger_fired_at IS NULL"
        f" AND trigger_kind IN ({marks}) ORDER BY id",
        kinds,
    ).fetchall()


def say(conn: sqlite3.Connection, row: sqlite3.Row, stories: bool) -> str:
    """What is said when it fires: "You're at Costco: Buy batteries." and, with story
    reminders on, when it was asked."""
    kind, value = row["trigger_kind"], row["trigger_value"]
    opening = {
        "place": f"You're at {value}",
        "person": f"With {value}",
        "object": f"There's {_a(value)}",
    }[kind]
    line = f"{opening}: {row['text'].rstrip('.')}."
    told = story.story(conn, row) if stories else None
    return f"{line} {told}" if told else line


def for_phone(conn: sqlite3.Connection, stories: bool = False) -> dict:
    """GET /v1/triggers: what the phone watches for, with the words to say, so a trigger that
    fires with the PC off is still said."""
    return {
        "triggers": [
            {
                "id": row["id"],
                "kind": row["trigger_kind"],
                "value": row["trigger_value"],
                "text": row["text"],
                "say": say(conn, row, stories),
            }
            for row in waiting(conn, WATCHED)
        ]
    }


def fire(conn: sqlite3.Connection, reminder_id: int, kinds: tuple[str, ...] = KINDS) -> bool:
    """Marks one trigger as fired (once: "next time" is one time). The reminder stays open
    until it is ticked. False when there is no such trigger of one of `kinds`."""
    row = conn.execute(
        "SELECT id, trigger_kind, trigger_fired_at FROM reminders WHERE id = ?", (reminder_id,)
    ).fetchone()
    if row is None or row["trigger_kind"] not in kinds:
        return False
    if row["trigger_fired_at"] is None:
        conn.execute(
            "UPDATE reminders SET trigger_fired_at = ?, delivered_at = COALESCE(delivered_at, ?)"
            " WHERE id = ?",
            (now_iso(), now_iso(), reminder_id),
        )
        conn.commit()
    return True


def with_person(conn: sqlite3.Connection, who: str, stories: bool = False) -> list[str]:
    """ "I'm with Jake": fires every waiting trigger for that name and returns what to say.
    Any kind counts: "next time I see my mom" was stored as a thing to look for, since no
    rule can tell a mom from a mailbox, and saying "I'm with Mom" is how it is met."""
    wanted = key(who)
    lines = []
    for row in waiting(conn):
        names = {key(row["trigger_value"])}
        names |= {key(part) for part in re.split(r"\s+(?:and|&)\s+|\s*,\s*", row["trigger_value"])}
        if wanted in names:
            lines.append(say(conn, replace_kind(row), stories))
            fire(conn, row["id"])
    return lines


def replace_kind(row: sqlite3.Row) -> dict:
    """The row as a person trigger, so what is said opens "With Mom", whatever it was filed as."""
    return {**dict(row), "trigger_kind": "person"}
