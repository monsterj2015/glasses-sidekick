"""The Visual Coach engine (Round C, Part 2). Off unless SIDEKICK_COACH=1.

One loop for every puzzle: a photo is read by the smart model (Sonnet 5.6) into the puzzle's
own schema; the puzzle's rules check the reading; if they fail, Opus 5.6 reads the same
photo again with the problems listed; what changed since the last photo is worked out; an
exact solver (no model) finds the answer; and the answer is given as a hint ladder: a nudge,
then more, then the whole answer, each spoken briefly and drawn as a Glance diagram.

Hard rules: never identify people (the reader is told to ignore them); live help is off in
rated games, exams and betting, when that's said clearly; nothing else asks first (Collan,
Dec 19: the coach starts on the first request). Not built: betting or casino play, live help
in rated or money games, exam help.
"""

from __future__ import annotations

import json
import logging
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

SESSION_MINUTES = 10.0  # the default; tuning.json has coach_idle_minutes
DIAGRAM_PREFIX = "diagram-"

log = logging.getLogger(__name__)

NEVER_PEOPLE = (
    "If any people are in the photo, ignore them completely: never describe, count or "
    "identify anyone. Read only the object asked about."
)

# Live help is never given for these, whatever is in view (Collan's rule). Only when it's said
# clearly: phrases, never "test", "game" or "bet" alone ("let me test this", "I bet it's red").
# "Rated" is a game that counts ("a rated game", "it's rated", "rated online"), not a
# difficulty ("rated hard"); a test is the wearer's ("my test", "class quiz", "during the
# exam"), not "our test kitchen" or "quiz night"; a bet is money on it, not "I bet on red".
NO_HELP = re.compile(
    r"\b(?:rated|ranked)\s+(?:game|match|online|puzzle rush|blitz|rapid)\b|"
    r"\b(?:it's|its|this is|we're playing)\s+(?:a\s+)?(?:rated|ranked)\b|\btournament\b|"
    r"\b(?:my|class)\s+(?:test|quiz|exam|midterm)\b(?!\s+(?:kitchen|night|show))|"
    r"\bduring\s+(?:a|an|the|my)\s+(?:test|exam|midterm)\b|\bexams?\b(?!\s+(?:room|table))|"
    r"\b(?:betting|wager\w*|casino|gambl\w*)\b|\bbets?\s+on\s+(?:this|it|the (?:game|match))\b|"
    r"\b(?:have|made|placed)\s+a\s+bet\b|\bfor\s+(?:money|cash|stakes)\b",
    re.IGNORECASE,
)
NO_HELP_SPEECH = "I'll sit this one out. No help with rated games, exams or bets."
STOP = re.compile(r"\bstop coaching\b|\b(?:end|quit|exit|stop) (?:the )?coach(?:ing)?\b", re.I)
HINT = re.compile(r"\b(?:hint|clue|nudge|next step|next move|what next|what now|more)\b", re.I)
ANSWER = re.compile(
    r"\b(?:answer|solve it|solution|whole thing|all of it|give up|tell me everything)\b", re.I
)
RESTART = re.compile(r"\b(?:start over|new (?:cube|puzzle|one)|reset|from scratch)\b", re.I)


@dataclass
class Session:
    """One puzzle being worked on, until another puzzle starts, "stop coaching", or
    `coach_idle_minutes` (tuning.json) without a command."""

    id: int | None
    kind: str
    state: dict[str, Any] = field(default_factory=dict)
    hint_level: int = 0


@dataclass
class Outcome:
    speech: str
    display: str
    diagram: Image.Image | None = None
    title: str = ""
    steps: list[str] = field(default_factory=list)
    caption: str = ""  # a few words under the diagram on Glance; the speech says the rest
    card: dict = field(default_factory=dict)  # more for the diagram's card (the cube's colours)


class Puzzle:
    """What a puzzle plugs into the engine. One file per puzzle in this package."""

    kind: ClassVar[str]
    title: ClassVar[str]
    words: ClassVar[str]  # a regex: a command with these words is about this puzzle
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

    def look(self, reading: BaseModel, image: Image.Image, session: Session) -> None:
        """Anything the puzzle takes from the photo itself, beside the reading (the cube's
        pixels). Nothing by default."""

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        """Take a reading (or None, for a hint asked with no photo) and say what's next."""
        raise NotImplementedError


# --- Sessions -------------------------------------------------------------------------------


def current(
    conn: sqlite3.Connection, kind: str | None, idle_minutes: float = SESSION_MINUTES
) -> Session | None:
    """The live session: not ended, and used in the last `idle_minutes`; of this kind if given."""
    since = (datetime.now(UTC) - timedelta(minutes=idle_minutes)).isoformat(timespec="seconds")
    sql = "SELECT * FROM coach_sessions WHERE updated_at >= ? AND ended_at IS NULL"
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
    )


def end_all(conn: sqlite3.Connection) -> int:
    """Ends every live session (another puzzle is starting, or "stop coaching")."""
    cur = conn.execute(
        "UPDATE coach_sessions SET ended_at = ? WHERE ended_at IS NULL", (now_iso(),)
    )
    conn.commit()
    return cur.rowcount


def save(conn: sqlite3.Connection, session: Session) -> Session:
    state = json.dumps(session.state)
    if session.id is None:
        cur = conn.execute(
            "INSERT INTO coach_sessions (kind, started_at, updated_at, state_json, hint_level)"
            " VALUES (?, ?, ?, ?, ?)",
            (session.kind, now_iso(), now_iso(), state, session.hint_level),
        )
        session.id = cur.lastrowid
    else:
        conn.execute(
            "UPDATE coach_sessions SET updated_at = ?, state_json = ?, hint_level = ? WHERE id = ?",
            (now_iso(), state, session.hint_level, session.id),
        )
    conn.commit()
    return session


# --- Which puzzle a photo shows -------------------------------------------------------------


class PuzzleKind(BaseModel):
    kind: str  # cube, sudoku, bill, recipe, parking, or none


KIND_PROMPT = (
    'Say which one thing this photo mainly shows, as `kind`: "cube" (a Rubik\'s cube), '
    '"sudoku" (a Sudoku grid), "bill" (a restaurant bill or receipt), "recipe" (a recipe card '
    'or page), "parking" (a parking sign), or "none" (anything else).'
)


def kind_of(claude: Claude, image: Image.Image, capture_id: str) -> str | None:
    """The puzzle kind in a photo, for a request that didn't name one (or was misheard, like
    "sudoku"). One small fast-model call; None if it's none of them or the call fails."""
    try:
        reply = claude.ask(
            purpose="coach_kind",
            tier="fast",
            system=KIND_PROMPT + "\n\n" + NEVER_PEOPLE,
            text="What is this?",
            images=[encode_for_claude(image, claude.settings.quick_image_px)],
            schema=PuzzleKind,
            max_tokens=200,
            effort="low",
            capture_id=capture_id,
        )
    except ClaudeError as e:
        log.warning("which-puzzle look failed: %s", e)  # the live puzzle, if any, is used
        return None
    parsed = reply.parsed
    kind = parsed.kind.strip().lower() if isinstance(parsed, PuzzleKind) else ""
    return kind if kind in {"cube", "sudoku", "bill", "recipe", "parking"} else None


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
    """Sonnet reads; if the rules check fails, Opus reads again with the problems listed. On
    Dec 21 it read the hard photos as well as Fable did, for under half the price per token."""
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
            claude, puzzle, image, again, "plan", capture_id,
            reason="a second read after a failed rules check",
        )  # fmt: skip
    except ClaudeError:
        # Opus's day is used up (or it failed): the first problems stand.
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
