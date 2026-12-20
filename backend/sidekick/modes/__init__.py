"""Mode registry. To add a mode: write backend/sidekick/modes/<name>.py, add one line here.

Order matters: keyword rules are tried top to bottom and the first match wins, so the narrow
commands (forget, save that, show me) come before the broad ones.
"""

from __future__ import annotations

from .ask import AskMode
from .base import CommandContext, Mode, Reply
from .brain import BrainMode
from .coach import CoachMode
from .compare import CompareMode
from .deep import DeepMode
from .find import FindMode
from .forget import ForgetMode
from .games import GamesMode
from .glance import GlanceMode
from .inventory import InventoryMode
from .live import LiveMode
from .note import NoteMode
from .pet import PetMode
from .plant import PlantMode
from .promise import PromiseMode
from .receipt import ReceiptMode
from .review import ReviewMode
from .rules import RulesMode
from .spend import SpendMode
from .translate import TranslateMode
from .trigger import TriggerMode

DEFAULT_MODE = "ask"

MODES: dict[str, Mode] = {
    mode.name: mode
    for mode in (
        ForgetMode(),
        NoteMode(),
        # Its phrase comes first, so "think hard about what I spent" is a deep question, not
        # a spend rule.
        DeepMode(),
        # "Next time I'm at Costco, remind me ...": before brain, which owns "remind me".
        TriggerMode(),
        RulesMode(),
        SpendMode(),
        TranslateMode(),
        GlanceMode(),
        GamesMode(),
        # After games, so "hint" in a quiz stays the quiz's.
        CoachMode(),
        BrainMode(),
        ReceiptMode(),
        InventoryMode(),
        PlantMode(),
        CompareMode(),
        PetMode(),
        FindMode(),
        # "I sent Priya the report": after every saving mode, so a tie goes to them.
        PromiseMode(),
        # "Keep this", "got it", "review me" (spaced review): whole commands only, and after
        # every mode that was here first, so a phrase any of them claims is still theirs
        # ("keep that" saves a note, "quiz me" starts a game).
        ReviewMode(),
        # After every narrower mode, so "what did I spend today" and "price check this" stay
        # where they were; before ask, so a question about today is not answered from memory.
        LiveMode(),
        AskMode(),
    )
}

# Modes that are off until their setting is switched on.
FLAGGED = {
    "translate": "translator",
    "deep": "deep",
    "promise": "promises",
    "trigger": "triggers",
    "review": "review",
    "coach": "coach",
}


def active(settings) -> dict[str, Mode]:
    """The modes that are switched on. Keyword order is the registry's order."""
    return {
        name: mode
        for name, mode in MODES.items()
        if name not in FLAGGED or getattr(settings, FLAGGED[name], False)
    }


# What runs with every switch off. The router's own defaults use this.
STANDARD: dict[str, Mode] = {name: mode for name, mode in MODES.items() if name not in FLAGGED}

__all__ = [
    "DEFAULT_MODE",
    "FLAGGED",
    "MODES",
    "STANDARD",
    "CommandContext",
    "Mode",
    "Reply",
    "active",
]
