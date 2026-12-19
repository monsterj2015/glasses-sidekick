"""Story reminders (Brain 2.0, feature 3): each reminder says when and in what words it was made.

A reminder points at the capture it came from, and that capture holds the time and the saved
words. The story is one sentence built from them: "You said that today at 12:03 PM, to Priya:
“I told Priya I'd send her the lab report”." No model is called. Off unless SIDEKICK_STORIES
is on.

Where it was said is not known: the phone never sends a location with a note (SPEC section 3:
location is sent only for a question that needs it and is never written down), so "where" is
the conversation itself, quoted.
"""

from __future__ import annotations

import json
import sqlite3
from datetime import datetime

from .modes.note import spoken_text
from .modes.util import when_words

QUOTE_CHARS = 90


def _quote(capture: sqlite3.Row) -> str:
    """The words the reminder was made in, short enough to say."""
    try:
        data = json.loads(capture["data_json"])
    except (ValueError, TypeError):
        data = {}
    words = ""
    if isinstance(data, dict) and data.get("note"):
        words = spoken_text(str(data["note"]))
    words = words or (capture["transcript"] or "")
    words = " ".join(words.split()).rstrip(".")
    if len(words) > QUOTE_CHARS:
        words = words[: QUOTE_CHARS - 1].rstrip() + "…"
    return words


def story(conn: sqlite3.Connection, row: sqlite3.Row, now: datetime | None = None) -> str | None:
    """One sentence on when and in what words the reminder was made. None for a finding of the
    nightly review with no capture behind it (the weekly promises line, say): those have no
    single moment."""
    capture = (
        conn.execute("SELECT * FROM captures WHERE id = ?", (row["capture_id"],)).fetchone()
        if row["capture_id"]
        else None
    )
    source = row["source"]
    if source == "brain" and capture is None:
        return None
    when = when_words(capture["created_at"] if capture else row["created_at"], now)
    who = row["who"] if "who" in row.keys() and row["who"] else None
    if source == "promise":
        lead = f"You said that {when}" + (f", to {who}" if who else "")
    elif source == "me":
        lead = f"You asked {when}"
    elif source == "brain":
        # The review raised it from something saved; the first of its sources is quoted.
        lead = f"From what you saved {when}"
    else:
        # A mode set it by itself (plant mode's watering day) after this command.
        lead = f"Set {when}"
    quote = _quote(capture) if capture else ""
    return f"{lead}: “{quote}”." if quote else f"{lead}."


def with_story(conn: sqlite3.Connection, row: sqlite3.Row, text: str) -> str:
    """`text` followed by the reminder's story, for speech."""
    tale = story(conn, row)
    return f"{text.rstrip('.')}. {tale}" if tale else text
