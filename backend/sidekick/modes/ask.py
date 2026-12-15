"""ask mode: the default for anything else (SPEC section 4, mode 8)."""

from __future__ import annotations

from pydantic import BaseModel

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


class AskMode(Mode):
    name = "ask"
    examples = ["what is this?", "what does this sign say?", "how many calories are in a banana?"]
    system_prompt = SYSTEM_PROMPT
    output_schema = AskAnswer
    camera = "stream"
    tier = "fast"

    def handle(self, ctx: CommandContext) -> Reply:
        px = ctx.settings.quick_image_px
        on_text = None
        if ctx.on_speech is not None:
            # The spoken part comes first in the answer, so each of its sentences is passed on
            # as soon as it is complete, while the longer text for the phone is still coming.
            extractor = SpeechExtractor("speech")
            say = ctx.on_speech

            def on_text(piece: str) -> None:
                ctx.mark("model_first")
                for sentence in extractor.feed(piece):
                    say(sentence)

        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=ctx.transcript or "What am I looking at?",
            images=[encode_for_claude(img, px) for img in ctx.images],
            schema=AskAnswer,
            max_tokens=4000,
            effort="low",
            capture_id=ctx.capture_id,
            on_text=on_text,
        )
        answer = reply.parsed
        assert isinstance(answer, AskAnswer)
        return Reply(answer.speech, answer.full, search_text=answer.full)
