"""trigger: "next time I'm at Costco, remind me to buy batteries" and "I'm with Jake"
(Brain 2.0, feature 2). Rules only, no model. Off until SIDEKICK_TRIGGERS is set."""

from __future__ import annotations

from pydantic import BaseModel

from .. import triggers
from .base import CommandContext, Mode, Reply
from .brain import REMIND as BRAIN_REMIND
from .brain import BrainMode
from .util import key


class Nothing(BaseModel):
    pass


class TriggerMode(Mode):
    camera = "none"
    name = "trigger"
    # Kept while the PC is away and sent when it is back, like any other reminder.
    offline = "keep"
    examples = [
        "next time I'm at Costco, remind me to buy batteries",
        "remind me to ask about the trip next time I'm with Jake",
        "next time I see a pharmacy, remind me to pick up the prescription",
        "I'm with Jake",
    ]
    keywords = triggers.KEYWORDS
    system_prompt = ""
    output_schema = Nothing

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        stories = getattr(ctx.settings, "stories", False)
        who = triggers.met(ctx.transcript)
        if who:
            lines = triggers.with_person(ctx.conn, who, stories)
            # A promise to the same person is worth hearing now too (the commitment catcher).
            owed = [
                row["text"]
                for row in ctx.conn.execute(
                    "SELECT text, who FROM reminders WHERE done_at IS NULL AND source = 'promise'"
                    " AND who IS NOT NULL ORDER BY id"
                )
                if key(row["who"]) == key(who)
            ]
            if owed:
                lines.append(f"Still open with {who}: {'; '.join(owed)}.")
            if not lines:
                return Reply(f"Nothing saved for {who}.", f"Nothing waiting for {who}.")
            return Reply(" ".join(lines), "\n".join(lines), {"with": who, "count": len(lines)})

        parsed = triggers.parse(ctx.transcript)
        if parsed is None:
            # No place a map could find, or nothing the rules can read: an ordinary reminder,
            # as it would be with the switch off, when there is something to remind of.
            if BRAIN_REMIND.search(ctx.transcript):
                return BrainMode().handle(ctx)
            words = "Next time what? Say it like: next time I'm at Costco, remind me to buy milk."
            return Reply(words, words)
        triggers.add(ctx.conn, parsed, ctx.capture_id)
        lead = triggers.lead(parsed.kind, parsed.value)
        return Reply(
            f"OK. {lead}: {parsed.what}.",
            f"{lead}:\n{parsed.what}",
            {"saved": True, "reminder": parsed.what, "trigger": parsed.kind},
            search_text=f"{parsed.what} {parsed.value}",
        )
