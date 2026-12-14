"""What every mode plugin provides, and what it is handed."""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass, field
from typing import ClassVar

from PIL import Image
from pydantic import BaseModel

from ..claude_client import Claude
from ..config import Settings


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


@dataclass
class Reply:
    speech: str  # said through the glasses; keep it short
    display: str  # full text for the phone
    data: dict = field(default_factory=dict)
    search_text: str = ""  # extra words to index for full-text search; not sent to the phone

    def to_dict(self) -> dict:
        return {"speech": self.speech, "display": self.display, "data": self.data}


class Mode:
    """Base class for a mode. A new mode is one file here plus one line in the registry."""

    name: ClassVar[str]
    examples: ClassVar[list[str]]  # phrases shown to the router model
    keywords: ClassVar[list[str]] = []  # regexes that route here without a model call
    system_prompt: ClassVar[str]
    output_schema: ClassVar[type[BaseModel]]
    camera: ClassVar[str] = "stream"  # "stream" (quick frame) or "hq_photo"
    tier: ClassVar[str] = "fast"  # "fast" or "smart"
    # Essential modes keep working after the monthly budget is used up.
    essential: ClassVar[bool] = False

    def handle(self, ctx: CommandContext) -> Reply:
        raise NotImplementedError
