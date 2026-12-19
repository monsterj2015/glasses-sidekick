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

# "Sidekick, think hard about whether ..." -> "whether ..."; "think hard: is it ..." -> "is it ..."
PHRASE = re.compile(r"^\s*(?:sidekick[,.]?\s+)?think hard(?:\s+about)?[,:.]?\s*", re.IGNORECASE)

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
    keywords = [r"\bthink hard\b"]
    system_prompt = SYSTEM_PROMPT
    output_schema = AskAnswer
    camera = "stream"
    tier = "deep"
    # Reached by its phrase only, never by the router model.
    routable = False

    def handle(self, ctx: CommandContext) -> Reply:
        cap = ctx.settings.deep_daily_cap_usd
        spent = budget.purpose_today(ctx.conn, self.name)
        if cap > 0 and spent >= cap:
            said = (
                f"Today's {cents(cap)} limit for thinking hard is used up, "
                "so I'll answer that the ordinary way if you ask again without the phrase."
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
