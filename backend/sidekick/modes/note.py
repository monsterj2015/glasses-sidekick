"""note: "Sidekick, save that" keeps the last two minutes (SPEC sections 3 and 6).

The phone sends two things: the clip itself, which is stored under data/audio/ and can be played
back from the dashboard, and a transcript it made on-device (who spoke, when, and what sounds it
heard). Only the transcript is text Claude may ever see, through the nightly review. The audio
is never sent to Claude: the Claude API takes text and images, not audio.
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
        if not text and not ctx.has_clip:
            return Reply(
                "I had nothing to save.",
                "No speech was in the buffer, so no note was saved.",
                {"saved": False},
            )
        if not text:
            return Reply(
                "Saved the audio.",
                "Audio saved. No words were recognised in it.",
                {"saved": True, "note": "", "audio": True},
            )
        words = len(text.split())
        kept = "Note and audio saved" if ctx.has_clip else "Note saved"
        return Reply(
            "Saved.",
            f"{kept} ({words} words):\n\n{text}",
            {"saved": True, "note": text, "audio": ctx.has_clip},
            search_text=text,
        )
