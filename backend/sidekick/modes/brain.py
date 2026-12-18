"""brain: "what did I miss?" and "remind me about X" (SPEC section 4, mode 9).

The thinking happens in the nightly review (brain_job.py). This mode only reads and writes the
reminders list, so it needs no model call.
"""

from __future__ import annotations

import re

from pydantic import BaseModel

from .. import brain_job
from ..db import now_iso
from .base import CommandContext, Mode, Reply
from .util import day_words, key, parse_due, plural, tidy

REMIND = re.compile(r"\bremind me\s+(?:about\s+|to\s+|that\s+)?(?P<what>.+?)\W*$", re.IGNORECASE)
DONE = re.compile(
    r"\b(?:i(?:'ve| have)?\s+)?(?:done|finished|did|handled)\s+(?:with\s+)?(?P<what>.+?)\W*$",
    re.IGNORECASE,
)
MISSED = re.compile(
    r"\bwhat(?:'d| did| have) i miss|\bmy reminders\b|\banything i (?:missed|forgot)", re.IGNORECASE
)


class Nothing(BaseModel):
    pass


class BrainMode(Mode):
    camera = "none"
    name = "brain"
    offline = "keep"
    examples = [
        "what did I miss?",
        "remind me about the dentist form",
        "remind me to call mom tomorrow",
        "is there anything I've forgotten to follow up on?",
    ]
    keywords = [
        r"\bwhat(?:'d| did| have) i miss",
        r"\bremind me\b",
        r"\bmy reminders\b",
        r"\banything i (?:missed|forgot)",
        r"\bmark\b.+\bdone\b",
    ]
    system_prompt = ""  # the prompt lives with the nightly review in brain_job.py
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        conn = ctx.conn
        remind = REMIND.search(ctx.transcript)
        if remind and not MISSED.search(ctx.transcript):
            text, due = parse_due(tidy(remind.group("what")))
            if not text:
                return Reply("Remind you about what?", "Remind you about what?")
            text = text[0].upper() + text[1:]
            conn.execute(
                "INSERT INTO reminders (capture_id, source, kind, text, due, created_at)"
                " VALUES (?, 'me', 'follow_up', ?, ?, ?)",
                (ctx.capture_id, text, due, now_iso()),
            )
            conn.commit()
            when = f" {day_words(due)}" if due else ""
            return Reply(
                f"I'll remind you{when}: {text}.",
                f"Reminder saved{when}:\n{text}",
                {"saved": True, "reminder": text, "due": due},
                search_text=text,
            )

        mark = re.search(
            r"\bmark\s+(?P<what>.+?)\s+(?:as\s+)?done\b", ctx.transcript, re.IGNORECASE
        )
        if mark:
            wanted = key(tidy(mark.group("what")))
            for row in brain_job.open_reminders(conn):
                if wanted and wanted in key(row["text"]):
                    conn.execute(
                        "UPDATE reminders SET done_at = ? WHERE id = ?", (now_iso(), row["id"])
                    )
                    conn.commit()
                    return Reply(f"Done: {row['text']}", f"Marked done:\n{row['text']}")
            return Reply("I couldn't find that reminder.", "No open reminder matched.")

        rows = brain_job.open_reminders(conn)
        conn.execute(
            "UPDATE reminders SET delivered_at = ? WHERE delivered_at IS NULL AND done_at IS NULL",
            (now_iso(),),
        )
        conn.commit()
        if not rows:
            return Reply(
                "Nothing on your list. You're all caught up.",
                "No open reminders.",
                {"reminders": []},
            )
        speech = f"{plural(len(rows), 'thing')}: {brain_job.spoken_list(rows)}."
        lines = [f"{plural(len(rows), 'open reminder')}:"]
        for r in rows:
            due = f" (due {r['due']})" if r["due"] else ""
            origin = "nightly review" if r["source"] == "brain" else r["source"]
            lines.append(f"  {r['text']}{due}  [{origin}]")
        return Reply(
            speech,
            "\n".join(lines),
            {"reminders": [{"id": r["id"], "text": r["text"], "due": r["due"]} for r in rows]},
        )
