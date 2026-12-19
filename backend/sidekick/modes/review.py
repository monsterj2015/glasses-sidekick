"""review: spaced review (Brain 2.0, feature 5). "Keep this" marks the newest saved note, and
it comes back as a short spoken quiz tomorrow, then after 3, 7, 16, 35 and 90 days.

Marking makes one fast-model call (the note's words become a question and an answer), and
only for a thing saved in the last hour. Everything else here is free: "I missed that one",
"got it" and "drop that one" (about a quiz asked in the last few minutes), "what am I
reviewing" and "review me". Off unless SIDEKICK_REVIEW is on, and never offered to the router:
only its own phrases reach it.

"Keep that" is not one of them. It has always meant "save that" (the note mode), and still
does. "Quiz me" still starts a quiz game (the games mode).
"""

from __future__ import annotations

import re
from dataclasses import replace
from datetime import datetime

from pydantic import BaseModel

from .. import budget, review
from .base import CommandContext, Mode, Reply
from .note import NoteMode
from .util import local, plural, when_words

# Plain regexes: these go to the phone's keyword rules (ICU), so no named groups and no
# lookbehind. Every rule is a whole command, from its first word to its last, so "keep going",
# "keep the receipt" and "I got it at Target, log this receipt" stay where they were.
_START = r"^\W*(?:(?:hey\s+)?sidekick\W+)?(?:please\s+)?"
_END = r"\W*$"
_THAT = r"(?:it|that(?:\s+one)?)"

# "Keep this", "keep it", "keep the last one", "keep this in mind", "mark that as keep".
MARK = (
    _START + r"(?:keep\s+(?:this(?:\s+one|\s+in\s+mind)?|it|the\s+last\s+(?:one|note))"
    r"(?:\s+for\s+(?:review|later))?"
    r"|mark\s+(?:this|that|it)(?:\s+one)?\s+(?:as\s+)?keep)" + _END
)
# "Keep in mind that the wifi password at the cabin is trout42", "keep this: ...": the words
# are saved as a note and kept in one go. The group is what gets saved: two words or more, so
# "keep in mind that" alone saves nothing. Without "that" or a pause to mark where the words
# start ("keep in mind the bins go out on Tuesday") it takes three, so "keep in mind for
# tomorrow" is not a note.
WORDS = (
    _START + r"keep\s+(?:(?:this\s+)?in\s+mind(?:\s*[:,]\s*(?:that\s+)?|\s+that\s+)"
    r"|this\s*[:,]\s*)(?!that\b)(\S+\s+\S.*)$"
)
WORDS_BARE = _START + r"keep\s+in\s+mind\s+(?!that\b)(\S+\s+\S+\s+\S.*)$"
MISSED = (
    _START + rf"(?:(?:i\s+)?(?:missed|forgot)\s+{_THAT}|i\s+got\s+{_THAT}\s+wrong"
    rf"|i\s+didn'?t\s+know\s+{_THAT})" + _END
)
GOT = _START + rf"(?:(?:i\s+)?got\s+{_THAT}(?:\s+right)?|i\s+knew\s+{_THAT})" + _END
RETIRE = (
    _START + r"(?:stop\s+(?:quizzing|asking)\s+me\s+(?:on|about)\s+that(?:\s+one)?"
    r"|stop\s+reviewing\s+that(?:\s+one)?|drop\s+that\s+one)" + _END
)
LIST = (
    _START + r"(?:what\s+am\s+i\s+(?:reviewing|keeping)|(?:what(?:'s|\s+is)\s+on\s+)?my\s+review"
    r"\s+list|(?:list\s+)?my\s+reviews)" + _END
)
NOW = (
    _START + r"(?:review\s+(?:me\s+)?now|review\s+me|review\s+time"
    r"|(?:start|do)\s+(?:my|the|a)\s+review|(?:my\s+)?next\s+review)" + _END
)

NOTHING_KEPT = "You're not reviewing anything. Save a note, then say keep this."
NOT_YET = "I haven't quizzed you on anything yet."
NOT_JUST_NOW = "I haven't quizzed you just now."
TRY_AGAIN = "Say keep this to try again."


class Nothing(BaseModel):
    pass


def _flags(pattern: str, transcript: str) -> re.Match | None:
    return re.search(pattern, transcript, re.IGNORECASE)


def _said_words(transcript: str) -> str | None:
    found = _flags(WORDS, transcript) or _flags(WORDS_BARE, transcript)
    return found.group(1).strip() if found else None


def _card(row) -> str:
    return f"Question: {row['question']}\nAnswer: {row['answer']}"


def _why_not(ctx: CommandContext, reason: str) -> str:
    """Why no quiz was made, as the middle of a sentence."""
    if reason == "budget":
        state = budget.status(ctx.conn, ctx.settings)
        limit = "today's" if state.ratio < 1.0 else "this month's"
        return f"{limit} Claude limit is used up"
    if reason == "empty":
        return "I couldn't find anything in it to quiz you on"
    return "I couldn't make a quiz from it"


class ReviewMode(Mode):
    camera = "none"
    name = "review"
    # "Keep this" saves something, so the phone holds it until the PC is back.
    offline = "keep"
    examples = ["keep this", "keep in mind that the wifi password is trout42", "review me"]
    keywords = [WORDS, WORDS_BARE, MARK, MISSED, GOT, RETIRE, LIST, NOW]
    # The quiz writer's prompt and schema live in review.py, with the one call that uses them.
    system_prompt = ""
    output_schema = Nothing
    routable = False

    def free(self, transcript: str) -> bool:
        # Always let through: "keep in mind that ..." must save its words whatever the budget,
        # and "keep this" often needs no model (already kept, or kept again after a drop).
        # The one call that costs money, writing a quiz, checks the budget itself (review.mark).
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        said = ctx.transcript
        words = _said_words(said)
        if words:
            return self._keep_words(ctx, words)
        if _flags(MARK, said):
            return self._keep_last(ctx)
        if _flags(MISSED, said):
            return self._missed(ctx)
        if _flags(GOT, said):
            return self._got(ctx)
        if _flags(RETIRE, said):
            return self._retire(ctx)
        if _flags(LIST, said):
            return self._list(ctx)
        if _flags(NOW, said):
            return self._now(ctx)
        hint = 'Say "keep this" after saving a note, or "review me".'
        return Reply(hint, hint)

    # --- marking -------------------------------------------------------------------------------

    def _kept(self, row, capture_id: str) -> tuple[str, str, dict]:
        # Not worked out from the clock a second time: said a moment after midnight, the quiz
        # set a moment before it would be "today".
        when = review.in_words(review.INTERVALS[0])
        return (
            f"Kept. I'll quiz you {when}: {row['question']}",
            f"Kept for review. First quiz: {when}.\n{_card(row)}",
            {
                # Not "kept": on a reply that word is the commitment catcher's (promises kept).
                "marked": True,
                "review_id": row["id"],
                # The capture the quiz was made from: forgetting it deletes this reply too.
                "review_of": capture_id,
                "question": row["question"],
                "answer": row["answer"],
                "next": when,
            },
        )

    def _keep_last(self, ctx: CommandContext) -> Reply:
        found = review.newest_note(ctx.conn, skip=ctx.capture_id)
        if found is None:
            words = "I have nothing saved to keep. Save a note first, then say keep this."
            return Reply(words, words, {"marked": False})
        capture, note = found
        if local(capture["created_at"]) < datetime.now().astimezone() - review.KEEP_WINDOW:
            # "This" is the thing just saved. An old note is not marked on a guess.
            words = f"Keep what? The last thing I saved was {when_words(capture['created_at'])}."
            return Reply(words, words, {"marked": False})
        marked = review.mark(ctx.conn, ctx.claude, capture["id"], note, command_id=ctx.capture_id)
        # A retry of this same command, cut off after it had kept the quiz, is still "Kept".
        mine = marked.row is not None and marked.row["kept_by"] == ctx.capture_id
        if marked.status == "kept" or (marked.status == "already" and mine):
            return Reply(*self._kept(marked.row, capture["id"]))
        if marked.status == "already":
            words = f"That one is already kept. Next quiz {review.next_words(marked.row)}."
            return Reply(
                words,
                f"{words}\n{_card(marked.row)}",
                {"marked": False, "already": True, "review_of": capture["id"]},
            )
        data = {"marked": False, "reason": marked.reason, "review_of": capture["id"]}
        if marked.reason == "budget":
            state = budget.status(ctx.conn, ctx.settings)
            words = state.hard_refusal() if state.hard else state.refusal()
            return Reply(words, words, {**data, "refused": "budget"})
        if marked.reason == "empty":
            words = "I couldn't find anything in that to quiz you on, so it isn't kept."
            return Reply(words, words, data)
        words = "I couldn't make a quiz from that, so it isn't kept. Try again in a moment."
        return Reply(words, words, data)

    def _keep_words(self, ctx: CommandContext, words: str) -> Reply:
        # Saved the way "save that" saves: the note mode is handed the words as its buffer.
        note = NoteMode().handle(replace(ctx, buffer=words[:1].upper() + words[1:]))
        if not note.data.get("saved"):
            hint = "Keep what? Say it like: keep in mind that the wifi password is trout42."
            return Reply(hint, hint, {"saved": False, "marked": False})
        marked = review.mark(ctx.conn, ctx.claude, ctx.capture_id, str(note.data["note"]))
        if marked.status == "failed":
            sorry = f"Saved, but {_why_not(ctx, marked.reason)}, so it isn't kept for review."
            if marked.reason != "empty":
                sorry += f" {TRY_AGAIN}"
            return Reply(
                sorry,
                f"{note.display}\n\n{sorry}",
                {
                    **note.data,
                    "marked": False,
                    "reason": marked.reason,
                    "review_of": ctx.capture_id,
                },
                search_text=note.search_text,
            )
        # "already" is this command again: a retry of one cut off after it had kept the quiz.
        speech, display, data = self._kept(marked.row, ctx.capture_id)
        return Reply(
            speech,
            f"{note.display}\n\n{display}",
            {**note.data, **data},
            search_text=note.search_text,
        )

    # --- after a quiz --------------------------------------------------------------------------

    def _no_quiz(self, ctx: CommandContext, key: str) -> Reply:
        """Nothing was asked in the last few minutes: say so and change nothing."""
        words = NOT_JUST_NOW if review.ever_asked(ctx.conn) else NOT_YET
        return Reply(words, words, {key: False})

    def _missed(self, ctx: CommandContext) -> Reply:
        row = review.missed(ctx.conn)
        if row is None:
            return self._no_quiz(ctx, "missed")
        return Reply(
            "OK, I'll ask again tomorrow.",
            f"Back to the start: next quiz tomorrow.\n{_card(row)}",
            {"missed": True, "review_id": row["id"], "review_of": row["capture_id"]},
        )

    def _got(self, ctx: CommandContext) -> Reply:
        row = review.last_asked(ctx.conn)
        if row is None:
            return self._no_quiz(ctx, "got")
        when = review.next_words(row)
        return Reply(
            f"Good. I'll ask again {when}.",
            f"Next quiz {when}.\n{_card(row)}",
            {"got": True, "review_id": row["id"], "review_of": row["capture_id"]},
        )

    def _retire(self, ctx: CommandContext) -> Reply:
        row = review.latest(ctx.conn)
        if row is None:
            if not review.kept(ctx.conn):
                return Reply(NOTHING_KEPT, NOTHING_KEPT, {"retired": False})
            # Nothing asked or kept in the last few minutes: "that" is not a guess at which.
            return Reply(NOT_JUST_NOW, NOT_JUST_NOW, {"retired": False})
        review.retire(ctx.conn, row["id"])
        return Reply(
            "OK, I won't ask that one again.",
            f"Dropped from review:\n{_card(row)}",
            {"retired": True, "review_id": row["id"], "review_of": row["capture_id"]},
        )

    def _list(self, ctx: CommandContext) -> Reply:
        rows = review.kept(ctx.conn)
        if not rows:
            return Reply(NOTHING_KEPT, NOTHING_KEPT, {"reviews": []})
        head = f"You're reviewing {plural(len(rows), 'thing')}."
        said = [f"{r['question']} Next: {review.next_words(r)}." for r in rows[:3]]
        if len(rows) > 3:
            said.append(f"And {len(rows) - 3} more.")
        lines = [f"{r['question']}\n  {r['answer']}\n  Next: {review.next_words(r)}" for r in rows]
        return Reply(
            " ".join([head, *said]),
            "\n".join([head, *lines]),
            {
                "reviews": [
                    {"id": r["id"], "question": r["question"], "next": review.next_words(r)}
                    for r in rows
                ]
            },
        )

    def _now(self, ctx: CommandContext) -> Reply:
        """The next due quiz as the reply itself; it moves on as any asked quiz does. Asked
        for, so the daily limit on quizzes handed to the phone neither holds it back nor is
        used up by it."""
        rows = review.due_rows(ctx.conn)
        if not rows:
            words = "Nothing to review right now."
            return Reply(words, words, {"review_id": None, "waiting": 0})
        row = rows[0]
        when = review.asked(ctx.conn, row["id"], on_request=True)
        return Reply(
            f"Quick review. {row['question']} ... The answer: {row['answer'].rstrip('.')}.",
            f"Quick review\n{_card(row)}\nNext quiz: {when}.",
            {
                "review_id": row["id"],
                "review_of": row["capture_id"],
                "question": row["question"],
                "answer": row["answer"],
                "next": when,
                "waiting": len(rows) - 1,
            },
        )
