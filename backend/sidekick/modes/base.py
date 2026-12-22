"""What every mode plugin provides, and what it is handed."""

from __future__ import annotations

import sqlite3
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import ClassVar

from PIL import Image
from pydantic import BaseModel

from ..claude_client import Claude
from ..config import Settings
from ..timing import Spans
from ..tuning import Tuning

# Words that mean the question is about something in view. A command that matches no keyword
# rule is only given a photo if it has one of these: "what is this?" does, "how many calories
# are in a banana?" does not. Skipping the photo saves the slowest step of a command. Here,
# not in router.py, so a mode (deep) can use it in its own `no_photo` without a cycle.
VISUAL = (
    r"\b(?:this|that|these|those|here|there|it|look(?:s|ing)?|see|seeing|read|sign|label|"
    r"says?|picture|photo|in front of|holding|color|colour|wearing)\b"
)


@dataclass
class CommandContext:
    capture_id: str
    transcript: str
    images: list[Image.Image]
    when: str  # ISO 8601 time of the command
    place: str | None
    lat: float | None
    lon: float | None
    conn: sqlite3.Connection
    claude: Claude
    settings: Settings
    barcode: str | None = None  # read on the phone (Apple Vision), if any
    # "Save that": the phone's on-device transcript of its 2-minute buffer.
    buffer: str | None = None
    # Streaming: call with each sentence of the spoken answer as soon as it is known, so its
    # audio can be made while the rest is still being written. None when nobody is listening.
    on_speech: Callable[[str], None] | None = None
    # What a "think hard" is working on, for the screen while it runs. Never spoken or kept.
    on_title: Callable[[str], None] | None = None
    spans: Spans | None = None
    # data/tuning.json (the coach's idle time, the spoken-reply length); defaults if None.
    tuning: Tuning | None = None

    def mark(self, stage: str) -> None:
        if self.spans is not None:
            self.spans.mark(stage)


@dataclass
class Reply:
    speech: str  # said through the glasses; keep it short
    display: str  # full text for the phone
    data: dict = field(default_factory=dict)
    search_text: str = ""  # extra words to index for full-text search; not sent to the phone

    def to_dict(self) -> dict:
        return {"speech": self.speech, "display": self.display, "data": self.data}


# How Sidekick talks (Round C fixes, item 7). Every model prompt that writes speech uses it.
VOICE = (
    "Talk like a friend who gets to the point. Answer first, in one or two short sentences "
    "(25 words at most), with contractions and everyday words. Never open with 'Sure', 'Great "
    "question' or 'I'd be happy to', and don't repeat the question back. No lists, markdown, "
    "links or symbols: it's heard, not read. Say numbers, times, prices and amounts exactly."
)


class Mode:
    """Base class for a mode. A new mode is one file here plus one line in the registry."""

    name: ClassVar[str]
    examples: ClassVar[list[str]]  # phrases shown to the router model
    keywords: ClassVar[list[str]] = []  # regexes that route here without a model call
    system_prompt: ClassVar[str]
    output_schema: ClassVar[type[BaseModel]]
    # "stream" (quick frame), "hq_photo", or "none" for a mode that never looks at a photo.
    camera: ClassVar[str] = "stream"
    # Phrases of this mode that need no photo, as regexes. The phone uses them to skip the
    # camera, which is the slowest step of a command.
    no_photo: ClassVar[list[str]] = []
    tier: ClassVar[str] = "fast"  # "fast", "smart" or "deep"
    # False for a mode only its own phrase reaches: the router model is not offered it.
    routable: ClassVar[bool] = True
    # Essential modes keep working after the monthly budget is used up.
    essential: ClassVar[bool] = False
    # What the phone does with a command of this mode while the PC can't be reached. "keep":
    # it saves something, so the phone holds it and sends it when the PC is back. "expire": it
    # needs an answer now, so after about a minute the phone stops trying and says so. An
    # answer to an old question, or a game started on an old photo, helps nobody.
    offline: ClassVar[str] = "expire"

    def free(self, transcript: str) -> bool:
        """True if this command needs no model call, so it still runs once the budget is gone."""
        return False

    def handle(self, ctx: CommandContext) -> Reply:
        raise NotImplementedError
