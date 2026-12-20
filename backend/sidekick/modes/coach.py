"""coach: the Visual Coach (Round C, Part 2). Off unless SIDEKICK_COACH=1.

"Help me solve this cube", then a photo per step; "hint" for more, "the answer" for all of it.
The engine is in sidekick/coach; this mode picks the puzzle, keeps the session and turns the
engine's outcome into a reply with a Glance diagram.
"""

from __future__ import annotations

import re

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
    r"help is (?:ok|okay|fine|allowed)|next move|next face|check (?:my|it)|"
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


def follows_up(conn, transcript: str) -> bool:
    """True when this is said within a live coach session and reads as its next step."""
    return FOLLOW_UP.search(transcript) is not None and eng.current(conn, None) is not None


ASK_HELP = (
    "Is outside help OK here? If it is, say: Sidekick, help is OK. Live help is off in rated "
    "games, exams and betting."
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
    ]
    # A hint, the answer or "help is OK" needs no new photo.
    no_photo = [
        r"\b(?:hint|clue|nudge|answer|solution|help is)\b",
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
        puzzle = _puzzle_for(said)
        session = eng.current(ctx.conn, puzzle.kind if puzzle else None)
        if puzzle is None and session is not None:
            puzzle = PUZZLES.get(session.kind)
        if puzzle is None:
            say = "Show me the puzzle and say what it is, like: help me solve this cube."
            return Reply(say, say, {"coach": "unknown"})
        if session is None or eng.RESTART.search(said):
            session = eng.Session(id=None, kind=puzzle.kind)
        if eng.HELP_OK.search(said):
            session.help_ok = True
        if puzzle.competitive and not session.help_ok:
            eng.save(ctx.conn, session)
            return Reply(ASK_HELP, ASK_HELP, {"coach": "ask_help", "puzzle": puzzle.kind})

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
        data: dict = {"coach": puzzle.kind}
        cards: list[dict] = []
        if outcome.diagram is not None:
            diagram = eng.store_diagram(ctx.settings.data_dir, ctx.capture_id, outcome.diagram)
            data["diagram"] = diagram
            cards.append(
                {
                    "type": "image",
                    "title": outcome.title or puzzle.title,
                    # A few words: Glance shows three lines at its size; the voice says the rest.
                    "body": outcome.caption or outcome.title or puzzle.title,
                    "capture_id": diagram,
                }
            )
        if outcome.steps:
            cards.append({"type": "list", "title": "Moves", "items": outcome.steps})
        if cards:
            data["cards"] = cards
        return Reply(outcome.speech, outcome.display, data)
