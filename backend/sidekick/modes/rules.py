"""rules: a check-in on a rule the wearer set for themselves, such as a trading plan.

Two things are recorded, both in the wearer's own words and with no model call:
  "My rule for today is ..." / "My plan for today is ..."   the plan
  "My result today: ..."     / "How it went: ..."            the result
The nightly review then sets the result beside the plan (brain_job.py, kind "rule_checkin").

This only ever handles the wearer's own statements. It reads no market data, looks nothing up,
and gives no advice: it is a mirror, not a coach.
"""

from __future__ import annotations

import json
import re

from pydantic import BaseModel

from .base import CommandContext, Mode, Reply
from .util import local, today

MAX_CHARS = 1000

LEAD = r"^\W*(?:sidekick\W+)?"
PLAN = re.compile(
    LEAD + r"(?:my\s+)?(?:trading\s+)?(?:rules?|plan)\s+(?:for\s+)?"
    r"(?:(?:today|tonight|tomorrow|this session|the session|this week)\s+)?(?:is|are)?\W*(.+)$",
    re.IGNORECASE | re.DOTALL,
)
RESULT = re.compile(
    LEAD + r"(?:(?:my\s+)?(?:trading\s+)?results?(?:\s+(?:for\s+)?(?:today|tonight|this session))?"
    r"|how\s+(?:it|today|the session|my trading)\s+went)\s*(?:is|was|were)?\W*(.+)$",
    re.IGNORECASE | re.DOTALL,
)
READ_BACK = re.compile(
    LEAD + r"what\s+(?:is|are|was|were)\s+my\s+(?:trading\s+)?(?:rules?|plan)\b", re.IGNORECASE
)


class Nothing(BaseModel):
    pass


class RulesMode(Mode):
    camera = "none"
    name = "rules"
    offline = "keep"
    examples = [
        "my rule for today is two trades and stop after one loss",
        "my result today: three trades, I broke the rule",
        "what are my rules",
    ]
    keywords = [
        LEAD + r"(?:my\s+)?(?:trading\s+)?(?:rules?|plan)\s+(?:for\s+)?"
        r"(?:today|tonight|tomorrow|this session|the session|this week)\b",
        LEAD + r"my\s+(?:trading\s+)?(?:rules?|plan)\s+(?:is|are)\b",
        LEAD + r"(?:my\s+)?(?:trading\s+)?results?\s+(?:for\s+)?(?:today|tonight|this session)\b",
        LEAD + r"my\s+(?:trading\s+)?results?\s*(?:is|was|were)\b",
        LEAD + r"how\s+(?:it|today|the session|my trading)\s+went\b",
        LEAD + r"what\s+(?:is|are|was|were)\s+my\s+(?:trading\s+)?(?:rules?|plan)\b",
    ]
    system_prompt = ""
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        text = ctx.transcript.strip()
        if READ_BACK.search(text):
            return self.read_back(ctx)
        for kind, pattern in (("result", RESULT), ("plan", PLAN)):
            m = pattern.match(text)
            words = (m.group(1) if m else "").strip()[:MAX_CHARS]
            # "My rule for today is" with nothing after it: the "is" is not a rule.
            if words.lower().strip(" .:") in ("is", "are", "was", "were"):
                words = ""
            if words:
                label = "Plan" if kind == "plan" else "Result"
                return Reply(
                    f"{label} saved.",
                    f"{label} (your own words): {words}",
                    {"saved": True, "rule_kind": kind, "note": f"{label}: {words}"},
                    search_text=words,
                )
        return Reply(
            "Say the rule after it, like: my rule for today is two trades.",
            'Nothing was saved. Say "My rule for today is …" or "My result today: …".',
            {"saved": False},
        )

    def read_back(self, ctx: CommandContext) -> Reply:
        rows = ctx.conn.execute(
            "SELECT created_at, data_json FROM captures WHERE mode = 'rules' AND id != ?"
            " ORDER BY created_at DESC LIMIT 20",
            (ctx.capture_id,),
        ).fetchall()
        day = today()
        plans = []
        for row in rows:
            data = json.loads(row["data_json"])
            if data.get("rule_kind") == "plan" and local(row["created_at"]).date() == day:
                plans.append(str(data.get("note", "")).removeprefix("Plan: "))
        if not plans:
            said = "You haven't set a rule today."
            return Reply(said, said, {"saved": False, "rules_today": 0})
        plans.reverse()
        said = "Today you said: " + " Then: ".join(plans)
        return Reply(said, said, {"saved": False, "rules_today": len(plans)})
