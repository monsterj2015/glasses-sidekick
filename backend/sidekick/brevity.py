"""Short spoken replies (Round C fixes, item 6).

A spoken reply is one or two short sentences, at most `spoken_words` (tuning.json, 25) words;
everything else is on the phone (Glance, the reply card). When there is more to say, the voice
ends with "Want more?", and "tell me more" or "go on" says the next part.

The cut is made here, for every mode, after the mode answers and before the PC adds its own
lines (the nightly review's heads-up, a budget warning), which are never cut. When the reply
is streamed sentence by sentence, the sentences past the limit are held back as they come.
"""

from __future__ import annotations

import json
import re
import sqlite3
from collections.abc import Callable
from datetime import UTC, datetime, timedelta

from .db import now_iso
from .modes.base import CommandContext, Mode, Reply
from .speech_stream import leftover

WANT_MORE = "Want more?"
# A pending "more" is offered for this long after the reply.
MORE_MINUTES = 10
# Text on the phone counts as "more" only when it says this many words beyond the speech.
MORE_WORDS = 12
# Modes never cut: a translation, a game's turn or quiz question, and "tell me more" itself
# (already cut) would make no sense in part.
NO_CUT = {"translate", "games", "review", "more", "forget"}
# Modes whose phone text is more of the same answer (worth saying on request). Others show
# lists and tables (receipts, inventory, the coach's diagram) that aren't for reading aloud.
PROSE_MODES = {"ask", "deep", "live", "translate", "compare"}

ASK_MORE = re.compile(
    r"^\s*(?:tell me more|more|go on|keep going|continue|and then|what else|"
    r"yes(?: please)?|yeah|yep|sure|ok(?:ay)?|want more|more please)\W*\s*$",
    re.IGNORECASE,
)
# "Yes" or "sure" only mean "more" right after it was offered; "tell me more" always does.
YES_ONLY = re.compile(r"^\s*(?:yes(?: please)?|yeah|yep|sure|ok(?:ay)?)\W*\s*$", re.I)


def words(text: str) -> int:
    return len(text.split())


_SENTENCE_END = re.compile(r"(?<=[.!?])\s+(?=[A-Z0-9\"'(])")


def sentences(text: str) -> list[str]:
    """Whole sentences (not the speech engine's shorter pieces)."""
    return [s.strip() for s in _SENTENCE_END.split(text.strip()) if s.strip()]


def _ends(said: list[str]) -> bool:
    return bool(said) and said[-1].rstrip().endswith((".", "!", "?"))


class Held:
    """Wraps the streaming callback: pieces go out until the word limit, then are held. The
    first sentence always goes whole, however long, so there's never silence or a cut-off."""

    def __init__(self, on_speech: Callable[[str], None] | None, limit: int) -> None:
        self.on_speech = on_speech
        self.limit = limit
        self.said: list[str] = []
        self.held: list[str] = []

    def __call__(self, piece: str) -> None:
        over = words(" ".join(self.said + [piece])) > self.limit
        if self.held or (_ends(self.said) and over):
            self.held.append(piece)
            return
        self.said.append(piece)
        if self.on_speech is not None:
            self.on_speech(piece)


def fit(
    speech: str, display: str, mode: str, limit: int, said: list[str] | None = None
) -> tuple[str, list[str]]:
    """The speech to say (at most `limit` words, whole sentences; what was streamed already
    is kept as it was) and the parts left for "tell me more", each at most `limit` words."""
    # Only what was streamed and is part of the speech ("Thinking hard, this takes a bit" was
    # said first but isn't part of the answer).
    whole = " ".join(speech.split())
    kept = [s for s in (said or []) if " ".join(s.split()) in whole]
    remaining = leftover(speech, kept) if kept else speech
    rest: list[str] = []
    for sentence in sentences(remaining):
        if rest or (kept and words(" ".join(kept + [sentence])) > limit):
            rest.append(sentence)
        else:
            kept.append(sentence)
    if mode in PROSE_MODES and not rest:
        # The phone's text is "more" only when it says clearly more than was said, not when it
        # restates the answer with exact figures ("about 365 dollars" against "$365.06").
        extra = _beyond(display, kept)
        if extra and words(display) - words(" ".join(kept)) >= MORE_WORDS:
            rest = extra
    parts = _chunks(rest, limit)
    say = " ".join(kept)
    if parts:
        say = f"{say} {WANT_MORE}".strip()
    return say, parts


def _beyond(display: str, said: list[str]) -> list[str]:
    """The phone text's sentences that weren't spoken (by their words, roughly)."""
    spoken = {_key(s) for s in said}
    out = []
    for block in re.split(r"\n+", display):
        block = re.sub(r"^\s*(?:[-*•]|\d+[.)])\s*", "", block).strip()
        # A heading ("Light: bright, indirect...") is for the eye, not the ear.
        block = re.sub(r"^[A-Z][\w ]{0,24}:\s+(?=\S)", "", block)
        for sentence in sentences(block):
            if _key(sentence) not in spoken:
                out.append(sentence)
    return out


def _key(sentence: str) -> str:
    return re.sub(r"\W+", " ", sentence.lower()).strip()


def _chunks(sentences: list[str], limit: int) -> list[str]:
    parts: list[str] = []
    now: list[str] = []
    for sentence in sentences:
        if now and words(" ".join(now + [sentence])) > limit:
            parts.append(" ".join(now))
            now = []
        now.append(sentence)
    if now:
        parts.append(" ".join(now))
    return parts


# --- "Tell me more" ------------------------------------------------------------------------


def keep(conn: sqlite3.Connection, capture_id: str, parts: list[str]) -> None:
    """The parts left of a reply, for "tell me more". The newest reply's only."""
    conn.execute("DELETE FROM more_parts")
    if parts:
        conn.execute(
            "INSERT INTO more_parts (capture_id, created_at, parts_json) VALUES (?, ?, ?)",
            (capture_id, now_iso(), json.dumps(parts)),
        )


def pending(conn: sqlite3.Connection, minutes: float = MORE_MINUTES) -> bool:
    since = (datetime.now(UTC) - timedelta(minutes=minutes)).isoformat(timespec="seconds")
    row = conn.execute("SELECT 1 FROM more_parts WHERE created_at >= ?", (since,)).fetchone()
    return row is not None


def asks_more(conn: sqlite3.Connection, transcript: str) -> bool:
    """True for "tell me more", "go on" (or "yes" right after "Want more?") with more left."""
    if ASK_MORE.match(transcript) is None:
        return False
    return pending(conn, 2 if YES_ONLY.match(transcript) else MORE_MINUTES)


def next_part(conn: sqlite3.Connection) -> tuple[str, bool] | None:
    """The next part to say and whether more is left after it; None when nothing is left."""
    row = conn.execute("SELECT capture_id, parts_json FROM more_parts").fetchone()
    if row is None:
        return None
    parts = json.loads(row["parts_json"])
    if not parts:
        return None
    first, rest = parts[0], parts[1:]
    if rest:
        conn.execute(
            "UPDATE more_parts SET parts_json = ?, created_at = ? WHERE capture_id = ?",
            (json.dumps(rest), now_iso(), row["capture_id"]),
        )
    else:
        conn.execute("DELETE FROM more_parts")
    conn.commit()
    return first, bool(rest)


NOTHING_MORE = "That's all I've got on that."


class MoreMode(Mode):
    """ "Tell me more" / "go on": the next part of the last reply. Reached only through
    `asks_more` in the pipeline, never offered to the router."""

    name = "more"
    examples: list[str] = []
    system_prompt = ""
    camera = "none"
    routable = False
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        got = next_part(ctx.conn)
        if got is None:
            return Reply(NOTHING_MORE, NOTHING_MORE, {"more": False})
        part, left = got
        speech = f"{part} {WANT_MORE}" if left else part
        return Reply(speech, part, {"more": left})


MORE = MoreMode()
