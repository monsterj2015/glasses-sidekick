"""note: "Sidekick, save that" keeps the words of the last two minutes (SPEC sections 3 and 6).

The phone sends the transcript it made on-device: who spoke ("Speaker 1"), when, and what
sounds it heard. That text is all that is kept. No audio is uploaded, stored or sent to Claude.
"""

from __future__ import annotations

from pydantic import BaseModel

from .base import CommandContext, Mode, Reply

MAX_NOTE_CHARS = 6000


class Nothing(BaseModel):
    pass


class NoteMode(Mode):
    camera = "none"
    name = "note"
    examples = ["save that", "save what I just said", "keep that"]
    keywords = [r"^\W*(?:sidekick\W+)?(?:save|keep)\s+that\b"]
    system_prompt = ""
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        text = (ctx.buffer or "").strip()[:MAX_NOTE_CHARS]
        if not text:
            return Reply(
                "I had nothing to save.",
                "No speech was in the buffer, so no note was saved.",
                {"saved": False},
            )
        words = len(text.split())
        return Reply(
            "Saved.",
            f"Note saved ({words} words):\n\n{text}",
            {"saved": True, "note": text},
            search_text=text,
        )
