"""forget: "forget that" deletes the last capture, "forget today" deletes today's (SPEC 6)."""

from __future__ import annotations

import re

from pydantic import BaseModel

from .. import forget
from .base import CommandContext, Mode, Reply
from .util import plural

TODAY = re.compile(r"\bforget\s+(?:everything\s+(?:from\s+)?)?today\b", re.IGNORECASE)


class Nothing(BaseModel):
    pass


class ForgetMode(Mode):
    camera = "none"
    name = "forget"
    examples = ["forget that", "forget today", "delete the last one"]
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
            return Reply(said, said, {"forgot": n})
        row = forget.forget_last(ctx.conn, ctx.settings, skip=ctx.capture_id)
        if row is None:
            return Reply("There's nothing to forget.", "No captures are stored.", {"forgot": 0})
        what = row["transcript"] or f"a {row['mode']} capture"
        return Reply(
            "Forgotten.",
            f'Deleted the last capture ("{what}"), its photo and everything read from it.',
            {"forgot": 1, "forgot_id": row["id"]},
        )
