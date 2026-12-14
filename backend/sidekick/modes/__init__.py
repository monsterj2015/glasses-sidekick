"""Mode registry. To add a mode: write backend/sidekick/modes/<name>.py, add one line here."""

from __future__ import annotations

from .ask import AskMode
from .base import CommandContext, Mode, Reply
from .receipt import ReceiptMode

DEFAULT_MODE = "ask"

MODES: dict[str, Mode] = {
    mode.name: mode
    for mode in (
        ReceiptMode(),
        AskMode(),
    )
}

__all__ = ["DEFAULT_MODE", "MODES", "CommandContext", "Mode", "Reply"]
