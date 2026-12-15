"""Mode registry. To add a mode: write backend/sidekick/modes/<name>.py, add one line here.

Order matters: keyword rules are tried top to bottom and the first match wins, so the narrow
commands (forget, save that, show me) come before the broad ones.
"""

from __future__ import annotations

from .ask import AskMode
from .base import CommandContext, Mode, Reply
from .brain import BrainMode
from .compare import CompareMode
from .find import FindMode
from .forget import ForgetMode
from .games import GamesMode
from .glance import GlanceMode
from .inventory import InventoryMode
from .note import NoteMode
from .pet import PetMode
from .plant import PlantMode
from .receipt import ReceiptMode
from .rules import RulesMode
from .spend import SpendMode

DEFAULT_MODE = "ask"

MODES: dict[str, Mode] = {
    mode.name: mode
    for mode in (
        ForgetMode(),
        NoteMode(),
        RulesMode(),
        SpendMode(),
        GlanceMode(),
        GamesMode(),
        BrainMode(),
        ReceiptMode(),
        InventoryMode(),
        PlantMode(),
        CompareMode(),
        PetMode(),
        FindMode(),
        AskMode(),
    )
}

__all__ = ["DEFAULT_MODE", "MODES", "CommandContext", "Mode", "Reply"]
