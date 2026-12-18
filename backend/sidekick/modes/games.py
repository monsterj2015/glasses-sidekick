"""games: trivia, I spy, 20 questions, quizzes. One short spoken turn at a time (SPEC 4, mode 7)."""

from __future__ import annotations

import json
import re
from datetime import UTC, datetime, timedelta

from pydantic import BaseModel

from ..db import now_iso
from ..images import encode_for_claude
from .base import CommandContext, Mode, Reply

SYSTEM_PROMPT = """\
You are the game host in a pair of smart glasses. Everything you say is heard, not read, so each \
turn is one or two short sentences with no lists, symbols or markdown. Play one turn, then wait.

Games:
- trivia: ask one question at a time, about the photo if there is one, otherwise general or on \
the topic given. When the wearer answers, say whether it was right, give the answer in a few \
words, then ask the next question.
- quiz: like trivia, but on the study topic the wearer named. Aim at what an exam would ask.
- i_spy: you pick something visible in the photo and say "I spy something" plus one clue (a \
colour, a shape or a first letter). The wearer guesses. Say warmer or colder, and give a new clue \
after two wrong guesses. Never pick a person.
- twenty_questions: you think of an everyday object, animal or place. The wearer asks yes-or-no \
questions; answer yes, no or "sort of" and say how many questions are left. They win by naming it.

You are given the game, the turns so far and what the wearer just said. Fields:
- speech: your turn.
- answered_correctly: true or false if the wearer's last line was an answer or a guess you could \
judge; null if it was a question, a request or the start of the game.
- game_over: true when the game has reached its end (20 questions used up, the thing guessed, \
or the wearer asked to stop).
- secret: for i_spy and twenty_questions, the thing you picked, so you can stay consistent. Keep \
it the same every turn. Null for trivia and quiz.
"""

GAMES = {
    "trivia": re.compile(r"\btrivia\b", re.IGNORECASE),
    "i_spy": re.compile(r"\bi[\s-]?spy\b", re.IGNORECASE),
    "twenty_questions": re.compile(r"\b(?:20|twenty) questions\b", re.IGNORECASE),
    "quiz": re.compile(r"\bquiz me\b", re.IGNORECASE),
}
STOP = re.compile(r"\b(?:stop|end|quit)\s+(?:the\s+|this\s+)?(?:game|quiz|trivia)\b", re.IGNORECASE)
SCORE = re.compile(r"\bwhat(?:'s| is)\s+(?:the|my)\s+score\b", re.IGNORECASE)
TOPIC = re.compile(r"\b(?:quiz me on|trivia (?:about|on))\s+(?P<topic>.+?)\W*$", re.IGNORECASE)
IDLE = timedelta(minutes=3)
KEPT_TURNS = 12

# Mid-game, what the wearer says only goes to the game if it could be a turn in it. Anything
# else ends the game and is handled as a normal command (pipeline.py).
ANSWER_MAX_WORDS = 5
GAME_WORDS = re.compile(
    r"\b(?:skip|pass|hint|clue|next(?: one| question)?|another (?:one|question)|new question|"
    r"repeat|again|stop|quit|end(?: the)? game|give up|i don'?t know|no idea|not sure|score|"
    r"true|false)\b",
    re.IGNORECASE,
)
# An answer or a guess said as a sentence: "I think it's Paris", "is it the lamp".
ANSWER_LEAD = re.compile(
    r"^\W*(?:is it|is that|it's|it is|it was|was it|the answer is|my answer is|i think|"
    r"i guess|maybe|perhaps|probably|i'd say|my guess is|how about|what about|could it be)\b",
    re.IGNORECASE,
)
# 20 questions and I spy are played with yes-or-no questions.
YES_NO = re.compile(
    r"^\W*(?:is|are|does|do|can|could|would|was|were|has|have|will|did)\b", re.IGNORECASE
)
SENTENCE_MAX_WORDS = 12


def game_input(transcript: str, game: dict) -> bool:
    """True if this could be the wearer's next turn in the game, not a new command."""
    words = re.findall(r"[\w']+", transcript)
    if len(words) <= ANSWER_MAX_WORDS:
        return True
    if len(words) > SENTENCE_MAX_WORDS:
        return False
    if GAME_WORDS.search(transcript) or ANSWER_LEAD.search(transcript):
        return True
    return game.get("game") in ("twenty_questions", "i_spy") and bool(YES_NO.search(transcript))


def clearly_a_turn(transcript: str, game: dict) -> bool:
    """A turn even though it also matches another mode's keyword: a word or three ("the
    receipt"), an answer said as one ("is it a plant"), or a yes-or-no question in 20
    questions and I spy."""
    words = re.findall(r"[\w']+", transcript)
    if len(words) > SENTENCE_MAX_WORDS:
        return False
    if len(words) <= 3 or ANSWER_LEAD.search(transcript):
        return True
    return game.get("game") in ("twenty_questions", "i_spy") and bool(YES_NO.search(transcript))


def end_game(conn) -> None:
    conn.execute("DELETE FROM game_state WHERE id = 1")
    conn.commit()


class GameTurn(BaseModel):
    speech: str
    answered_correctly: bool | None
    game_over: bool
    secret: str | None


def active_game(conn) -> dict | None:
    """The game in progress, unless it has sat idle too long."""
    row = conn.execute("SELECT * FROM game_state WHERE id = 1").fetchone()
    if row is None:
        return None
    if datetime.now(UTC) - datetime.fromisoformat(row["updated_at"]) > IDLE:
        conn.execute("DELETE FROM game_state WHERE id = 1")
        conn.commit()
        return None
    return {"game": row["game"], **json.loads(row["state_json"])}


def score_words(state: dict) -> str:
    return f"{state['right']} out of {state['asked']}"


class GamesMode(Mode):
    name = "games"
    examples = ["trivia about this", "let's play I spy", "20 questions", "quiz me on bond pricing"]
    keywords = [
        r"\btrivia\b",
        r"\bi[\s-]?spy\b",
        r"\b(?:20|twenty) questions\b",
        r"\bquiz me\b",
        r"\b(?:stop|end|quit) (?:the |this )?(?:game|quiz|trivia)\b",
        r"\bwhat(?:'s| is) (?:the|my) score\b",
    ]
    system_prompt = SYSTEM_PROMPT
    output_schema = GameTurn
    camera = "stream"
    no_photo = [
        r"\b(?:20|twenty) questions\b",
        r"\bquiz me\b",
        r"\b(?:stop|end|quit) (?:the |this )?(?:game|quiz|trivia)\b",
        r"\bwhat(?:'s| is) (?:the|my) score\b",
    ]
    tier = "fast"

    def free(self, transcript: str) -> bool:
        return bool(STOP.search(transcript) or SCORE.search(transcript))

    def handle(self, ctx: CommandContext) -> Reply:
        conn = ctx.conn
        state = active_game(conn)
        if STOP.search(ctx.transcript):
            conn.execute("DELETE FROM game_state WHERE id = 1")
            conn.commit()
            if state is None:
                return Reply("No game is running.", "No game is running.")
            said = f"Game over. You got {score_words(state)}."
            return Reply(said, said, {"game": state["game"], "game_over": True})
        if SCORE.search(ctx.transcript):
            said = f"{score_words(state)}." if state else "No game is running."
            return Reply(said.capitalize(), said.capitalize())

        started = next((g for g, pattern in GAMES.items() if pattern.search(ctx.transcript)), None)
        if started or state is None:
            topic = TOPIC.search(ctx.transcript)
            state = {
                "game": started or "trivia",
                "topic": topic.group("topic") if topic else None,
                "turns": [],
                "right": 0,
                "asked": 0,
                "secret": None,
            }
        lines = [f"Game: {state['game']}"]
        if state["topic"]:
            lines.append(f"Topic: {state['topic']}")
        if state["secret"]:
            lines.append(f"Your secret: {state['secret']}")
        lines.append(f"Score so far: {score_words(state)}")
        if state["turns"]:
            lines.append("Turns so far:")
            lines += [f"{who}: {said}" for who, said in state["turns"]]
        lines.append(f"The wearer just said: {ctx.transcript}")
        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text="\n".join(lines),
            images=[encode_for_claude(img, ctx.settings.quick_image_px) for img in ctx.images[:1]],
            schema=GameTurn,
            max_tokens=3000,
            effort="low",
            capture_id=ctx.capture_id,
        )
        turn = reply.parsed
        assert isinstance(turn, GameTurn)
        if turn.answered_correctly is not None:
            state["asked"] += 1
            state["right"] += int(turn.answered_correctly)
        state["secret"] = turn.secret or state["secret"]
        state["turns"] = [*state["turns"], ["Wearer", ctx.transcript], ["You", turn.speech]][
            -KEPT_TURNS:
        ]
        speech = turn.speech
        if turn.game_over:
            conn.execute("DELETE FROM game_state WHERE id = 1")
            if state["asked"]:
                speech = f"{speech} Final score: {score_words(state)}."
        else:
            game = state["game"]
            stored = json.dumps({k: v for k, v in state.items() if k != "game"})
            conn.execute(
                "INSERT INTO game_state (id, game, state_json, updated_at) VALUES (1,?,?,?)"
                " ON CONFLICT(id) DO UPDATE SET game = excluded.game,"
                " state_json = excluded.state_json, updated_at = excluded.updated_at",
                (game, stored, now_iso()),
            )
        conn.commit()
        return Reply(
            speech,
            f"{speech}\n\nScore: {score_words(state)}",
            {
                "game": state["game"],
                "right": state["right"],
                "asked": state["asked"],
                "game_over": turn.game_over,
            },
        )
