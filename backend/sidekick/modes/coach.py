"""coach: the Visual Coach (Round C, Part 2). Off unless SIDEKICK_COACH=1.

"Help me solve this cube", then a photo per step; "hint" for more, "the answer" for all of it.
The engine is in sidekick/coach; this mode picks the puzzle, keeps the session and turns the
engine's outcome into a reply with a Glance diagram.
"""

from __future__ import annotations

import re
import uuid

from ..coach import PUZZLES, Puzzle
from ..coach import engine as eng
from .base import CommandContext, Mode, Reply

# Said while a coach session is live, these go to the coach (pipeline.py), not to routing.
# Puzzle-shaped phrases only: a bare "ways", "people", "double" or "20 percent" turns up in
# ordinary speech ("two ways to do it", "double check the stove", "20 percent of 80").
_N = r"(?:\d+|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"
FOLLOW_UP = re.compile(
    r"\b(?:give me a hint|a hint|another hint|hint please|clue|nudge|next step|what now|"
    r"what next|(?:the|whole) answer|(?:the|whole) solution|all of it|give up|start over|"
    r"new (?:cube|puzzle|one)|"
    r"next move|next face|check (?:my|it)|"
    rf"(?:split|divide)\b.{{0,20}}\b{_N} ways|{_N} ways instead|"
    rf"split (?:it|this|the bill|the check) in half|{_N} of us|between {_N}|"
    rf"{_N} people|\d+(?:\.\d)? ?(?:%|percent) tip|tip (?:of )?\d+|make it \d+(?:\.\d)? ?"
    r"(?:%|percent)|no tip|tip on|before tax|after tax|halve it|half the recipe|"
    r"double it|double the recipe|triple it|"
    rf"(?:make it|make this|scale it|scale this) (?:for|to) {_N}|(?:for|to) {_N} servings?|"
    rf"\d+ (?:x|times|batch(?:es)?)\b|"
    rf"(?:park|stay|leave it)\b.{{0,20}}\bfor (?:half an|an?|{_N}) (?:hours?|minutes?))\b",
    re.IGNORECASE,
)


def follows_up(conn, transcript: str, idle_minutes: float = eng.SESSION_MINUTES) -> bool:
    """True when this is said within a live coach session and reads as its next step."""
    return (
        FOLLOW_UP.search(transcript) is not None
        and eng.current(conn, None, idle_minutes) is not None
    )


def _puzzle_for(transcript: str) -> Puzzle | None:
    return next((p for p in PUZZLES.values() if re.search(p.words, transcript, re.I)), None)


class CoachMode(Mode):
    name = "coach"
    examples = [
        "help me solve this cube",
        "split this bill four ways with 20 percent tip",
        "make this recipe for six",
        "can I park here",
        "help me with this sudoku",
    ]
    # Only the phrases that open a puzzle (and "next face", said with each scanning photo, so
    # the phone takes the photo). What is said after that ("hint", "the answer", "18 percent")
    # reaches the coach only while a coach session is live: see `follows_up`.
    keywords = [
        r"\b(?:solve|solving|coach|help me with|scan)\b.*\b(?:rubik'?s?|cube)\b",
        r"\brubik'?s?\b",
        r"\bcheck my cube\b",
        r"\bnext face\b",
        r"\bsudoku\b",
        r"\bcan (?:i|we) park\b|\bparking sign\b|\bpark here\b",
        r"\b(?:scale|halve|double|triple|resize)\b.*\brecipe\b",
        r"\brecipe\b.*\b(?:for|to|serves?)\s+(?:\d+|two|three|four|five|six|eight|ten|twelve)\b",
        r"\bsplit\b.*\b(?:bill|check|tab|ways)\b",
        r"\bhow much (?:should|do) (?:i|we) tip\b|\btip on (?:this|the) (?:bill|check)\b",
        r"\bstop coaching\b",
    ]
    # A hint, the answer or "stop coaching" needs no new photo.
    no_photo = [
        r"\b(?:hint|clue|nudge|answer|solution)\b|\bstop coaching\b",
    ]
    camera = "hq_photo"
    tier = "smart"
    # Each puzzle has its own reader prompt (sidekick/coach); the rule about text in photos is
    # added to it where the call is made, as for every mode.
    system_prompt = ""

    def handle(self, ctx: CommandContext) -> Reply:
        said = ctx.transcript
        if eng.NO_HELP.search(said):
            return Reply(eng.NO_HELP_SPEECH, eng.NO_HELP_SPEECH, {"coach": "refused"})
        if eng.STOP.search(said):
            eng.end_all(ctx.conn)
            say = "Okay, coaching's off."
            return Reply(say, say, {"coach": "stopped"})
        idle = ctx.tuning.coach_idle_minutes if ctx.tuning else eng.SESSION_MINUTES
        live = eng.current(ctx.conn, None, idle)
        puzzle = _puzzle_for(said)
        if puzzle is None and ctx.images and not (live and FOLLOW_UP.search(said)):
            # Nothing named (or misheard: "sudoku" often is), and not the next step of the
            # live puzzle: the photo says which puzzle it is.
            ctx.mark("model_start")
            puzzle = PUZZLES.get(eng.kind_of(ctx.claude, ctx.images[0], ctx.capture_id) or "")
            ctx.mark("model_done")
        if puzzle is None and live is not None:
            puzzle = PUZZLES.get(live.kind)
        if puzzle is None:
            say = "Show me the puzzle and say what it is, like: help me solve this cube."
            return Reply(say, say, {"coach": "unknown"})
        session = live if live is not None and live.kind == puzzle.kind else None
        if session is None or eng.RESTART.search(said):
            # A different puzzle (or "start over") ends the one before.
            eng.end_all(ctx.conn)
            session = eng.Session(id=None, kind=puzzle.kind)

        reading = None
        if ctx.images:
            ctx.mark("model_start")
            got = eng.read(ctx.claude, puzzle, ctx.images[0], session, said, ctx.capture_id)
            ctx.mark("model_done")
            if got.reading is None:
                eng.save(ctx.conn, session)
                say = "I couldn't read that clearly: " + got.problems[0] + ". Try another photo."
                return Reply(say, say + "\n- " + "\n- ".join(got.problems), {"coach": "unclear"})
            reading = got.reading
            puzzle.look(reading, ctx.images[0], session)
        elif not session.state and not eng.HINT.search(said) and not eng.ANSWER.search(said):
            eng.save(ctx.conn, session)
            say = puzzle.needs_photo_speech
            return Reply(say, say, {"coach": "needs_photo", "puzzle": puzzle.kind})

        if reading is None and eng.ANSWER.search(said):
            session.hint_level = 2  # the next step of the ladder is the whole answer
        outcome = puzzle.advance(reading, session, said)
        eng.save(ctx.conn, session)
        return self._reply(ctx, puzzle, outcome)

    def _reply(self, ctx: CommandContext, puzzle: Puzzle, outcome: eng.Outcome) -> Reply:
        return coach_reply(ctx.settings.data_dir, ctx.capture_id, puzzle, outcome)


def coach_reply(data_dir, capture_id: str, puzzle: Puzzle, outcome: eng.Outcome) -> Reply:
    """An outcome as a reply: the speech, and the diagram as a Glance card (with the cube's
    colours on it, so the phone can fix a square)."""
    data: dict = {"coach": puzzle.kind}
    cards: list[dict] = []
    if outcome.diagram is not None:
        diagram = eng.store_diagram(data_dir, capture_id, outcome.diagram)
        data["diagram"] = diagram
        cards.append(
            {
                "type": "image",
                "title": outcome.title or puzzle.title,
                # A few words: Glance shows three lines at its size; the voice says the rest.
                "body": outcome.caption or outcome.title or puzzle.title,
                "capture_id": diagram,
                **outcome.card,
            }
        )
    if outcome.steps:
        cards.append({"type": "list", "title": "Moves", "items": outcome.steps})
    if cards:
        data["cards"] = cards
    return Reply(outcome.speech, outcome.display, data)


class FixRefused(ValueError):
    """A tap that can't be applied: no cube being scanned, a centre, or not a colour."""


def fix_sticker(conn, data_dir, idle_minutes: float, index: int, colour: str) -> dict:
    """A square of the cube tapped on the phone (Glance's "Fix colours"): set it, check the
    cube again (and solve it once all six faces are in), and send back what to show."""
    from ..coach.cube import COLOURS, Cube

    session = eng.current(conn, "cube", idle_minutes)
    if session is None or "faces" not in session.state:
        raise FixRefused("No cube is being scanned.")
    if not 0 <= index < 54:
        raise FixRefused("A cube has 54 squares.")
    if index % 9 == 4:
        raise FixRefused("The centres are known from how the cube is held.")
    if colour not in COLOURS:
        raise FixRefused(f"Not a cube colour: {colour}.")
    cube = Cube()
    outcome = cube.fix(session, index, colour)
    eng.save(conn, session)
    reply = coach_reply(data_dir, f"fix-{uuid.uuid4().hex[:12]}", cube, outcome)
    return {"speech": reply.speech, "cards": reply.data.get("cards", [])}
