"""promise: closing and listing tracked promises (Brain 2.0, the commitment catcher).

The promises themselves are caught when a note is saved (promises.py). This mode is the voice
side, with no model call: "I sent Priya the lab report" closes the open promise it matches,
and "what did I promise" or "my promises" lists the open ones. Off unless SIDEKICK_PROMISES is
on, and never offered to the router: only its own phrases reach it.
"""

from __future__ import annotations

import re

from pydantic import BaseModel

from .. import promises
from .base import CommandContext, Mode, Reply
from .util import day_words, join_words, plural, when_words

# "I sent Jake the notes", "I've paid Sam back", "I just emailed Priya the report". Plain
# regexes: these go to the phone's keyword rules (ICU), so no named groups or lookbehind. The
# statement must be the whole command: one clause, with none of the other modes' words in it,
# so "I paid 40 dollars at Target, log this receipt" is still a receipt.
OTHER_MODES = (
    r"receipt|shopping list|remind|save that|keep that|forget|where(?:'s| is| are| did)|"
    r"inventory|log this|add .* to|check my|price check|what did i|what's|what is"
)
KEPT = (
    rf"^(?!.*\b(?:{OTHER_MODES})\b)"
    r"\W*(?:sidekick\W+)?i(?:'ve| have)?\s+(?:just\s+|already\s+|finally\s+)?"
    r"(?:sent|emailed|texted|gave|returned|paid|called|phoned|brought|delivered|handed|booked|"
    r"fixed|shared|forwarded|dropped off|picked up)\b[^,.;!?]*[.!]?\s*$"
)
LIST = r"\b(?:what (?:did|have) i promised?|my promises|what do i still owe)\b"


class Nothing(BaseModel):
    pass


class PromiseMode(Mode):
    camera = "none"
    name = "promise"
    offline = "keep"
    examples = ["I sent Priya the lab report", "what did I promise?"]
    keywords = [KEPT, LIST]
    system_prompt = ""
    output_schema = Nothing
    essential = True
    routable = False

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        conn = ctx.conn
        if re.search(LIST, ctx.transcript, re.IGNORECASE):
            rows = promises.open_promises(conn)
            if not rows:
                return Reply("No open promises.", "No open promises.", {"promises": []})
            said = [
                r["text"].rstrip(".") + (f", due {day_words(r['due'])}" if r["due"] else "")
                for r in rows
            ]
            speech = f"{plural(len(rows), 'open promise')}: {join_words(said, 3)}."
            lines = [f"{plural(len(rows), 'open promise')}:"]
            for r in rows:
                due = f" (due {r['due']})" if r["due"] else ""
                lines.append(f"  {r['text']}{due}, said {when_words(r['created_at'])}")
            return Reply(
                speech,
                "\n".join(lines),
                {"promises": [{"id": r["id"], "text": r["text"], "due": r["due"]} for r in rows]},
            )
        row = promises.match_open(conn, ctx.transcript)
        if row is None:
            return Reply(
                "I don't have a promise about that.",
                "No open promise matched what you said.",
                {"kept": []},
            )
        promises.close(conn, row["id"])
        return Reply(
            f"Kept: {row['text'].rstrip('.')}.",
            f"Promise kept:\n{row['text']}",
            {"kept": [row["text"]]},
            search_text=row["text"],
        )
