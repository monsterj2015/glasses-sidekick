"""ask mode: the default for anything else (SPEC section 4, mode 8)."""

from __future__ import annotations

from pydantic import BaseModel

from .. import budget, policy
from ..claude_client import ClaudeError
from ..images import encode_for_claude
from ..speech_stream import SpeechExtractor
from .base import CommandContext, Mode, Reply

SYSTEM_PROMPT = """\
You are Sidekick, a voice assistant in a pair of smart glasses. The wearer asks a question, \
sometimes with a photo of what they are looking at. Your answer is given two ways: `speech` is \
read aloud through the glasses' small speakers, and `full` is shown on their phone.

- speech: plain spoken English. Start with the answer as one very short sentence of five \
words or fewer, such as "It's a monstera." It is spoken while the rest is still being written. \
Then add at most one more short sentence. No lists, markdown, links or symbols, because it is \
heard, not read.
- full: the complete answer for the phone. It can be longer and use short paragraphs.

Never say who a person in a photo is, and never describe someone in a way meant to identify \
them. If the question needs a photo and none came with it, say so. If you don't know, say so.
"""


class AskAnswer(BaseModel):
    speech: str
    full: str


# Cost-ordered routing: the fast model may pass a question up instead of answering it.
FIRST_TRY_NOTE = """

You are the quick first try. If you can answer correctly, answer as described above and set \
`pass_up` to false. Set `pass_up` to true, and leave `speech` and `full` empty, only when a \
good answer needs careful multi-step reasoning, exact reading of small or dense print, or \
specialist knowledge you are unsure of. A slower model then answers instead. Most questions \
should not be passed up.
"""


class FirstTry(BaseModel):
    pass_up: bool
    speech: str
    full: str


class AskMode(Mode):
    name = "ask"
    examples = ["what is this?", "what does this sign say?", "how many calories are in a banana?"]
    system_prompt = SYSTEM_PROMPT
    output_schema = AskAnswer
    camera = "stream"
    tier = "fast"

    def handle(self, ctx: CommandContext) -> Reply:
        px = ctx.settings.quick_image_px

        def listener():
            """Passes each sentence of the spoken part on as soon as it is complete, while the
            longer text for the phone is still coming. One per model call."""
            if ctx.on_speech is None:
                return None
            extractor = SpeechExtractor("speech")
            say = ctx.on_speech

            def on_text(piece: str) -> None:
                ctx.mark("model_first")
                for sentence in extractor.feed(piece):
                    say(sentence)

            return on_text

        text = ctx.transcript or "What am I looking at?"
        images = [encode_for_claude(img, px) for img in ctx.images]
        if ctx.settings.cost_routing:
            first = ctx.claude.ask(
                purpose=self.name,
                tier="fast",
                system=SYSTEM_PROMPT + FIRST_TRY_NOTE,
                text=text,
                images=images,
                schema=FirstTry,
                max_tokens=4000,
                effort="low",
                capture_id=ctx.capture_id,
                on_text=listener(),
            )
            tried = first.parsed
            assert isinstance(tried, FirstTry)
            answered = bool(tried.speech.strip())
            # The smart model costs about twenty times as much, so it is not used once the
            # budget warning has started. The fast model's best effort is given instead.
            state = budget.status(ctx.conn, ctx.settings)
            tight = state.warn or state.blocked
            if answered and (tight or not tried.pass_up):
                return Reply(tried.speech, tried.full or tried.speech, search_text=tried.full)
            if tight:
                sorry = (
                    "I can't answer that well on the quick model, and the budget is nearly used."
                )
                return Reply(sorry, sorry, {"passed_up": True})
            up = policy.escalated(policy.choose(self.name, "fast"), "the quick model passed it up")
            try:
                reply = ctx.claude.ask(
                    purpose=f"{self.name}:escalated",
                    tier="smart",
                    reason=up.reason if up else None,
                    system=SYSTEM_PROMPT,
                    text=text,
                    images=images,
                    schema=AskAnswer,
                    max_tokens=4000,
                    effort="low",
                    capture_id=ctx.capture_id,
                    on_text=listener() if not answered else None,
                )
            except ClaudeError:
                # The smart model's own day is used up (or it failed): the quick model's best
                # effort beats no answer.
                if not answered:
                    raise
                return Reply(tried.speech, tried.full or tried.speech, search_text=tried.full)
            answer = reply.parsed
            assert isinstance(answer, AskAnswer)
            return Reply(answer.speech, answer.full, search_text=answer.full)

        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=text,
            images=images,
            schema=AskAnswer,
            max_tokens=4000,
            effort="low",
            capture_id=ctx.capture_id,
            on_text=listener(),
        )
        answer = reply.parsed
        assert isinstance(answer, AskAnswer)
        return Reply(answer.speech, answer.full, search_text=answer.full)
