"""deep mode: "Sidekick, think hard about ..." (Brain 2.0, feature 10).

The one voice phrase that reaches the deep model (Claude Fable 5.2 by default, at about four
times the smart model's price). Off unless SIDEKICK_DEEP is on; with it off, "think hard about
X" is an ordinary question. The router model never picks this mode: only the phrase does.

It says "Thinking hard, this takes a bit" the moment the command arrives, because the deep
model takes longer, and its own daily cap (SIDEKICK_DEEP_DAILY_CAP_USD, 75 cents) sits inside
the monthly guard. The answer's cost is on its card like every reply's.
"""

from __future__ import annotations

import re

from .. import budget, routes
from ..images import encode_for_claude
from ..speech_stream import SpeechExtractor
from .ask import SYSTEM_PROMPT as ASK_PROMPT
from .ask import AskAnswer
from .base import CommandContext, Mode, Reply
from .live import cents

OPENING = "Thinking hard, this takes a bit."

# "think hard", "think harder", "think really hard", "thinking hard"; and what the phone's
# recogniser makes of the phrase at the start of a command: "thank hard", "thing hard",
# "things hard", "thinks hard" (the phone test of Dec 18 heard "Thank hard about whether").
# Only "think" is taken anywhere in the command; the near-misses must open it, so "I find
# these things hard" stays an ordinary sentence.
# The Dec 19 phone test heard "Thank card about whether to refinance": "card" for "hard" counts
# too, but only opening the command and followed by "about", punctuation or nothing, so "thank
# card for grandma" stays a note.
_HARD = r"(?:\s+(?:really|very))?\s+hard(?:er)?\b"
_CARD = r"\s+card\b(?=\s+about\b|\s*[,:.?!]|\s*$)"
_NEAR = r"(?:think|thinking|thank|thing|things|thinks)"
TRIGGERS = [
    rf"\bthink(?:ing)?{_HARD}",
    rf"^\W*(?:sidekick[,.]?\s+)?(?:thank|thing|things|thinks){_HARD}",
    rf"^\W*(?:sidekick[,.]?\s+)?{_NEAR}{_CARD}",
]
# "Sidekick, think hard about whether ..." -> "whether ..."; "think hard: is it ..." -> "is it ..."
PHRASE = re.compile(
    rf"^\s*(?:sidekick[,.]?\s+)?{_NEAR}(?:{_HARD}|{_CARD})"
    r"(?:\s+about)?[,:.]?\s*",
    re.IGNORECASE,
)
# A photo goes along only when the question is about what is in view (one of IN_VIEW's words),
# or when the phrase stands alone ("think hard" is about the photo). "Think hard about whether
# to refinance" took a 56 KB photo for nothing on Dec 18.
# VISUAL's everyday words ("it", "that", "there", "says") are left out here: for an unmatched
# command an extra photo is the cheaper mistake, but "think hard about whether to buy it" is
# not about what is in view.
IN_VIEW = (
    r"\b(?:this|these|those|here|look(?:s|ing)?|see|seeing|read|sign|label|"
    r"picture|photo|in front of|holding|color|colour|wearing)\b"
)
NO_PHOTO = rf"^(?!.*{IN_VIEW}).*\b(?:hard(?:er)?|card)\b\W+\w"

SYSTEM_PROMPT = (
    ASK_PROMPT
    + """
The wearer asked you to think hard about this one, so reason it through carefully before \
answering: weigh the alternatives, check your own arithmetic and assumptions, and say what \
you are unsure of. `speech` stays short (the answer, then at most two more sentences); put \
the reasoning and the caveats in `full`.
"""
)


def question(transcript: str) -> str:
    """The question without the trigger phrase. A bare "think hard" asks about the photo."""
    stripped = PHRASE.sub("", transcript, count=1).strip()
    return stripped or "What am I looking at? Think it through carefully."


class DeepMode(Mode):
    name = "deep"
    examples = ["think hard about whether I should refinance", "think hard about this contract"]
    keywords = TRIGGERS
    system_prompt = SYSTEM_PROMPT
    output_schema = AskAnswer
    camera = "stream"
    no_photo = [NO_PHOTO]
    tier = "deep"
    # Reached by its phrase only, never by the router model.
    routable = False

    def handle(self, ctx: CommandContext) -> Reply:
        cap = ctx.settings.deep_daily_cap_usd
        spent = budget.purpose_today(ctx.conn, self.name)
        if cap > 0 and spent >= cap:
            said = (
                f"Today's {cents(cap)} limit for thinking hard is used up. "
                "Ask again without the phrase and I'll answer the usual way."
            )
            return Reply(said, said, {"refused": "deep_cap", "deep_today_usd": round(spent, 4)})
        if ctx.on_speech is not None:
            # Said at once, while the model works. The answer's sentences follow as they come.
            ctx.on_speech(OPENING)

        extractor = SpeechExtractor("speech")

        def on_text(piece: str) -> None:
            ctx.mark("model_first")
            if ctx.on_speech is not None:
                for sentence in extractor.feed(piece):
                    ctx.on_speech(sentence)

        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=question(ctx.transcript),
            images=[encode_for_claude(img, ctx.settings.quick_image_px) for img in ctx.images],
            schema=AskAnswer,
            max_tokens=8000,
            effort="high",
            capture_id=ctx.capture_id,
            on_text=on_text if ctx.on_speech is not None else None,
            on_title=ctx.on_title,
        )
        answer = reply.parsed
        assert isinstance(answer, AskAnswer)
        route = routes.describe(ctx.conn, ctx.settings, ctx.capture_id)
        route["label"] = f"Thought hard, {route['label']}"
        # The plain (unstreamed) reply has no opening: it arrives with the answer.
        return Reply(
            answer.speech,
            answer.full,
            {
                "route": route,
                "deep_today_usd": round(budget.purpose_today(ctx.conn, self.name), 4),
                "deep_cap_usd": cap,
            },
            search_text=answer.full,
        )
