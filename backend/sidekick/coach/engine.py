"""The Visual Coach engine (Round C, Part 2). Off unless SIDEKICK_COACH=1.

One loop for every puzzle: a photo is read by the smart model (Sonnet 5.5) into the puzzle's
own schema; the puzzle's rules check the reading; if they fail, Fable 5.2 reads the same
photo again with the problems listed; what changed since the last photo is worked out; an
exact solver (no model) finds the answer; and the answer is given as a hint ladder: a nudge,
then more, then the whole answer, each spoken briefly and drawn as a Glance diagram.

Hard rules: never identify people (the reader is told to ignore them); live help is off in
rated games, exams and betting; a competitive puzzle asks "Is outside help OK here?" once per
session. Not built: betting or casino play, live help in rated or money games, exam help.
"""

from __future__ import annotations

import json
import re
import sqlite3
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, ClassVar

from PIL import Image
from pydantic import BaseModel

from ..claude_client import Claude, ClaudeError, ClaudeReply
from ..db import now_iso
from ..images import encode_for_claude

SESSION_MINUTES = 30
DIAGRAM_PREFIX = "diagram-"

NEVER_PEOPLE = (
    "If any people are in the photo, ignore them completely: never describe, count or "
    "identify anyone. Read only the object asked about."
)

# Live help is never given for these, whatever is in view (Collan's rule).
# Phrases, not bare words: "I bet that's wrong" or "let me test this" is not a bet or a test.
NO_HELP = re.compile(
    r"\b(?:rated|ranked|tournament|league)\b|\b(?:exams?|homework|graded)\b|"
    r"\b(?:my|an|the|this|a|class)\s+(?:test|quiz)\b|"
    r"\b(?:betting|wager\w*|casino|poker|blackjack|roulette|gambl\w*)\b|"
    r"\bbets?\s+on\b|\b(?:have|made|placed)\s+a\s+bet\b|\bfor\s+(?:money|cash|stakes)\b",
    re.IGNORECASE,
)
NO_HELP_SPEECH = "Live help is off for rated games, exams and betting, so I'll sit this one out."

# Said as an answer to "Is outside help OK here?"; a passing "it's fine" in the opener
# doesn't count.
HELP_OK = re.compile(
    r"\b(?:outside )?help (?:is|'s) (?:ok|okay|fine|allowed)\b|"
    r"\byes,? (?:outside )?help (?:is )?(?:ok|okay|fine|allowed)\b",
    re.I,
)
HINT = re.compile(r"\b(?:hint|clue|nudge|next step|next move|what next|what now|more)\b", re.I)
ANSWER = re.compile(
    r"\b(?:answer|solve it|solution|whole thing|all of it|give up|tell me everything)\b", re.I
)
RESTART = re.compile(r"\b(?:start over|new (?:cube|puzzle|one)|reset|from scratch)\b", re.I)


@dataclass
class Session:
    """One puzzle being worked on: kept for 30 minutes after its last command."""

    id: int | None
    kind: str
    state: dict[str, Any] = field(default_factory=dict)
    hint_level: int = 0
    help_ok: bool | None = None


@dataclass
class Outcome:
    speech: str
    display: str
    diagram: Image.Image | None = None
    title: str = ""
    steps: list[str] = field(default_factory=list)
    caption: str = ""  # a few words under the diagram on Glance; the speech says the rest


class Puzzle:
    """What a puzzle plugs into the engine. One file per puzzle in this package."""

    kind: ClassVar[str]
    title: ClassVar[str]
    words: ClassVar[str]  # a regex: a command with these words is about this puzzle
    competitive: ClassVar[bool] = False
    schema: ClassVar[type[BaseModel]]
    reader_prompt: ClassVar[str]
    # Asked of a command with no photo and no session ("solve this cube" said, nothing seen).
    needs_photo_speech: ClassVar[str] = "Show me the puzzle and ask again."

    def reader_text(self, session: Session, said: str) -> str:
        """What the reader is told besides the photo."""
        return f"The wearer said: {said}"

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        """What breaks the puzzle's rules in this reading; empty when it is fine."""
        return []

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        """Take a reading (or None, for a hint asked with no photo) and say what's next."""
        raise NotImplementedError


# --- Sessions -------------------------------------------------------------------------------


def current(conn: sqlite3.Connection, kind: str | None) -> Session | None:
    """The newest session touched in the last 30 minutes, of this kind if given."""
    since = (datetime.now(UTC) - timedelta(minutes=SESSION_MINUTES)).isoformat(timespec="seconds")
    sql = "SELECT * FROM coach_sessions WHERE updated_at >= ?"
    args: list[Any] = [since]
    if kind:
        sql += " AND kind = ?"
        args.append(kind)
    row = conn.execute(sql + " ORDER BY updated_at DESC, id DESC LIMIT 1", args).fetchone()
    if row is None:
        return None
    return Session(
        id=row["id"],
        kind=row["kind"],
        state=json.loads(row["state_json"] or "{}"),
        hint_level=row["hint_level"],
        help_ok=None if row["help_ok"] is None else bool(row["help_ok"]),
    )


def save(conn: sqlite3.Connection, session: Session) -> Session:
    state = json.dumps(session.state)
    help_ok = None if session.help_ok is None else int(session.help_ok)
    if session.id is None:
        cur = conn.execute(
            "INSERT INTO coach_sessions (kind, started_at, updated_at, state_json, hint_level,"
            " help_ok) VALUES (?, ?, ?, ?, ?, ?)",
            (session.kind, now_iso(), now_iso(), state, session.hint_level, help_ok),
        )
        session.id = cur.lastrowid
    else:
        conn.execute(
            "UPDATE coach_sessions SET updated_at = ?, state_json = ?, hint_level = ?,"
            " help_ok = ? WHERE id = ?",
            (now_iso(), state, session.hint_level, help_ok, session.id),
        )
    conn.commit()
    return session


# --- Reading a photo ------------------------------------------------------------------------


@dataclass
class Read:
    reading: BaseModel | None
    problems: list[str]
    rechecked: bool


def _ask(
    claude: Claude,
    puzzle: Puzzle,
    image: Image.Image,
    text: str,
    tier: str,
    capture_id: str,
    reason: str | None = None,
) -> ClaudeReply:
    return claude.ask(
        purpose="coach",
        tier=tier,
        system=puzzle.reader_prompt + "\n\n" + NEVER_PEOPLE,
        text=text,
        images=[encode_for_claude(image, claude.settings.detail_image_px)],
        schema=puzzle.schema,
        max_tokens=3000,
        effort="low" if tier == "smart" else "medium",
        capture_id=capture_id,
        reason=reason,
    )


def read(
    claude: Claude,
    puzzle: Puzzle,
    image: Image.Image,
    session: Session,
    said: str,
    capture_id: str,
) -> Read:
    """Sonnet reads; if the rules check fails, Fable reads again with the problems listed."""
    text = puzzle.reader_text(session, said)
    first = _ask(claude, puzzle, image, text, "smart", capture_id)
    problems = puzzle.problems(first.parsed, session)
    if not problems:
        return Read(first.parsed, [], False)
    again = (
        text
        + "\n\nA first reading of this photo broke these rules, so look again carefully:\n- "
        + "\n- ".join(problems)
    )
    try:
        second = _ask(
            claude, puzzle, image, again, "deep", capture_id,
            reason="a second read after a failed rules check",
        )  # fmt: skip
    except ClaudeError:
        # Fable's day is used up (or it failed): the first problems stand.
        return Read(None, problems, True)
    still = puzzle.problems(second.parsed, session)
    return Read(None if still else second.parsed, still, True)


# --- Diagrams -------------------------------------------------------------------------------


def diagram_id(capture_id: str) -> str:
    return DIAGRAM_PREFIX + capture_id


def diagram_path(data_dir: Path, diagram: str) -> Path | None:
    """Where a diagram's PNG lives, or None if `diagram` isn't one of ours."""
    if not diagram.startswith(DIAGRAM_PREFIX):
        return None
    name = diagram[len(DIAGRAM_PREFIX) :]
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", name):
        return None
    return Path(data_dir) / "diagrams" / f"{name}.png"


def store_diagram(data_dir: Path, capture_id: str, image: Image.Image) -> str:
    path = diagram_path(data_dir, diagram_id(capture_id))
    assert path is not None
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG", optimize=True)
    return diagram_id(capture_id)
