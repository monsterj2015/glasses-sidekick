"""forget: "forget that", "forget today" and "forget everything" (SPEC section 6)."""

from __future__ import annotations

import re

from pydantic import BaseModel

from .. import forget
from .base import CommandContext, Mode, Reply
from .util import local, plural

TODAY = re.compile(r"\bforget\s+(?:everything\s+(?:from\s+)?)?today\b", re.IGNORECASE)
EVERYTHING = re.compile(r"\b(?:forget|delete)\s+everything\b", re.IGNORECASE)
# What counts as "yes" to "forget everything". The pipeline only sends these words here while
# that question is open.
CONFIRM = re.compile(
    r"^\W*(?:sidekick\W+)?(?:yes|yeah|yep|confirm|do it|go ahead)\b[\s\S]{0,40}$", re.IGNORECASE
)

# What each mode's capture is called when Sidekick says what it deleted.
KINDS = {
    "receipt": "receipt",
    "ask": "question",
    "note": "note",
    "find": "item note",
    "compare": "price check",
    "inventory": "inventory",
    "plant": "plant check",
    "pet": "pet check",
    "games": "game turn",
    "glance": "glance",
    "brain": "brain request",
    "rules": "rule check-in",
    "spend": "spending question",
}


def describe(row) -> str:
    """What was deleted, by kind and time, without repeating what it said: the words of a
    forgotten capture must not live on in the forget command's own record."""
    kind = KINDS.get(row["mode"], "capture")
    clock = local(row["created_at"]).strftime("%I:%M %p").lstrip("0")
    extras = [
        name for name, has in (("photo", row["image_path"]), ("audio", row["audio_path"])) if has
    ]
    tail = f" and its {' and '.join(extras)}" if extras else ""
    return f"the {kind} from {clock}{tail}"


class Nothing(BaseModel):
    pass


class ForgetMode(Mode):
    camera = "none"
    name = "forget"
    examples = ["forget that", "forget today", "forget everything", "delete the last one"]
    keywords = [r"^\W*(?:sidekick\W+)?(?:forget|delete)\s+(?:that|today|the last one|everything)"]
    system_prompt = ""
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        if TODAY.search(ctx.transcript):
            n = forget.forget_today(ctx.conn, ctx.settings, skip=ctx.capture_id)
            said = f"Forgot {plural(n, 'capture')} from today." if n else "Nothing from today."
            return Reply(said, said, {"forgot": n, "forgot_scope": "today"})
        if EVERYTHING.search(ctx.transcript):
            n = forget.ask_to_confirm_everything(ctx.conn)
            said = (
                f"That deletes all {plural(n, 'capture')}, with every photo, clip, list and "
                "reminder. Say yes within a minute to do it."
            )
            return Reply(said, said, {"forgot": 0, "confirm": "forget_everything"})
        if CONFIRM.match(ctx.transcript):
            if not forget.confirm_pending(ctx.conn):
                said = "There's nothing waiting to be confirmed."
                return Reply(said, said, {"forgot": 0})
            n = forget.forget_everything(ctx.conn, ctx.settings, skip=ctx.capture_id)
            said = f"Everything is forgotten: {plural(n, 'capture')} and all that came from them."
            return Reply(said, said, {"forgot": n, "forgot_scope": "everything"})
        row = forget.forget_last(ctx.conn, ctx.settings, skip=ctx.capture_id)
        if row is None:
            return Reply("There's nothing to forget.", "No captures are stored.", {"forgot": 0})
        what = describe(row)
        return Reply(
            f"Forgot {what}.",
            f"Deleted {what}, and everything read from it.",
            {"forgot": 1, "forgot_id": row["id"], "forgot_scope": "last"},
        )
