"""How long each stage of a command took, so slow replies can be traced to a stage."""

from __future__ import annotations

import time

# Backend stages, in the order they happen. The phone logs its own (press, release, photo,
# upload, first_byte, first_audio) against the same command ID.
STAGES = [
    "received",
    "image",
    "routed",
    "model_first",
    "model_done",
    "stored",
    "tts_first",
    "tts_done",
]
PHONE_STAGES = ["press", "release", "photo", "upload", "first_byte", "first_audio", "playback_done"]


class Spans:
    """Marks stages as milliseconds since the command arrived."""

    def __init__(self) -> None:
        self._start = time.perf_counter()
        self.ms: dict[str, int] = {"received": 0}

    def elapsed(self) -> int:
        """Milliseconds since the command arrived, now."""
        return round((time.perf_counter() - self._start) * 1000)

    def mark(self, stage: str) -> None:
        # The first mark of a stage wins: "model_first" is the first token, not the last.
        self.ms.setdefault(stage, self.elapsed())

    def as_dict(self) -> dict[str, int]:
        return dict(self.ms)

    def split(self) -> dict[str, int]:
        """The PC's share of a reply in three parts, in milliseconds, for the phone's Status
        page: choosing the mode, the model until its first words, and the voice until the
        first audio. A part whose stages have not both happened yet is left out."""
        parts = {
            "route": ("received", "routed"),
            "model": ("routed", "model_first"),
            "voice": ("model_first", "tts_first"),
        }
        return {
            name: max(0, self.ms[end] - self.ms[start])
            for name, (start, end) in parts.items()
            if start in self.ms and end in self.ms
        }
