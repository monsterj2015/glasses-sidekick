"""Tunable numbers shared by the backend and the phone, so tuning needs a server restart, not a
new app build.

The values are read once when the server starts, from `<data_dir>/tuning.json` if it exists
(data/ is gitignored, so the file never reaches the public repo). The phone gets them in the
`tuning` object of GET /v1/controls, keeps the last ones it got, and uses them when the PC
can't be reached.

The file is a partial override: give only the keys you want to change. Unknown keys are ignored
with a warning. If any value is out of range or the wrong type, the whole file is ignored with
a warning and the built-in defaults are used. For example:

    {
      "end_silence_s": 1.2,
      "fragment_min_words": 2,
      "short_commands": ["stop", "pause", "resume", "yes", "no"],
      "mic_retry_s": [1, 3, 10, 30],
      "earcon_gain": 0.6
    }

`short_commands` replaces the whole list when given. `python -m sidekick tuning` prints the
values in use and where they came from.
"""

from __future__ import annotations

import json
import logging
import math
import re
from dataclasses import asdict, dataclass, fields, replace
from pathlib import Path
from typing import Any

log = logging.getLogger("sidekick")

FILE_NAME = "tuning.json"

_WORDS = re.compile(r"[a-z0-9']+")


def normalize_phrase(text: str) -> str:
    """Lowercase words joined by single spaces, the form the fragment rule compares."""
    return " ".join(_WORDS.findall(text.lower()))


def _phrases(items) -> tuple[str, ...]:
    return tuple(sorted({p for p in (normalize_phrase(i) for i in items) if p}))


# Short heard phrases that are commands even though they are under fragment_min_words long.
# One list for the backend's fragment rule and the phone's.
SHORT_COMMANDS: tuple[str, ...] = _phrases(
    [
        # The backend's own
        "stop", "pause", "resume", "yes", "no", "yeah", "nope", "next", "cancel", "skip",
        "repeat", "again", "help", "save that", "keep that", "forget that", "forget today",
        "camera on", "camera off", "what time", "the time", "go on", "stop talking",
        "never mind", "nevermind",
        # Short replies (Round C fixes). "Thanks" and "that's all" end a conversation on the
        # phone, before this list is looked at; on their own they're still overheard words.
        "tell me more", "more", "keep going", "sure", "okay", "ok", "yes please", "continue",
        "what else", "more please", "and then", "want more",
        # The phone's
        "unpause", "stop listening", "start listening", "privacy pause", "yep", "what's this",
        "what is", "read this", "translate this",
    ]
)  # fmt: skip


@dataclass(frozen=True)
class Tuning:
    # A wake-word command ends after this much silence.
    end_silence_s: float = 1.0
    # After letting go of the talk button: done when the words stood still this long...
    hold_quiet_s: float = 0.3
    # ...but wait at least hold_min_s and at most hold_max_s after the release.
    hold_min_s: float = 0.4
    hold_max_s: float = 1.2
    # The wake word said alone: give up waiting for the command after this.
    wake_alone_s: float = 6.0
    # Heard text under this many words is a fragment unless it is a short command.
    fragment_min_words: int = 3
    short_commands: tuple[str, ...] = SHORT_COMMANDS
    # How long the phone waits for the PC's voice before speaking with its own.
    pc_voice_wait_s: float = 0.8
    # Waits between microphone retries, in seconds.
    mic_retry_s: tuple[float, ...] = (1, 5, 15, 30)
    # Multiplier on the phone's earcon level.
    earcon_gain: float = 1.0
    # A plain question up to this many words skips the routing call.
    quick_ask_max_words: int = 15
    # A Visual Coach session ends after this many minutes without a command.
    coach_idle_minutes: float = 10.0
    # Conversation mode: after a reply, speech starting within this many seconds is a
    # follow-up (no wake word needed).
    followup_s: float = 8.0
    # The most words a spoken reply has; the rest goes on Glance.
    spoken_words: int = 25
    # A command said again this soon with a word or two changed is the wearer correcting a
    # mishearing (autocorrect): it is redone and the pair kept for self-tuning.
    repeat_s: float = 10.0

    def as_json(self) -> dict[str, Any]:
        """The values as JSON numbers and arrays, for /v1/controls."""
        out = asdict(self)
        out["short_commands"] = list(self.short_commands)
        out["mic_retry_s"] = list(self.mic_retry_s)
        return out


DEFAULTS = Tuning()

# (low, high) for each number; both ends allowed.
_FLOATS: dict[str, tuple[float, float]] = {
    "end_silence_s": (0.2, 5.0),
    "hold_quiet_s": (0.05, 3.0),
    "hold_min_s": (0.0, 5.0),
    "hold_max_s": (0.1, 10.0),
    "wake_alone_s": (1.0, 30.0),
    "pc_voice_wait_s": (0.0, 5.0),
    "earcon_gain": (0.25, 2.0),
    "coach_idle_minutes": (1.0, 120.0),
    "followup_s": (2.0, 30.0),
    "repeat_s": (3.0, 30.0),
}
_INTS: dict[str, tuple[int, int]] = {
    "fragment_min_words": (1, 10),
    "quick_ask_max_words": (1, 60),
    "spoken_words": (8, 80),
}
_RETRY_STEP = (0.1, 600.0)
_RETRY_COUNT = (1, 10)
_MAX_COMMANDS = 500


class TuningError(ValueError):
    pass


def _number(key: str, value: Any, low: float, high: float) -> float:
    if isinstance(value, bool) or not isinstance(value, int | float) or not math.isfinite(value):
        raise TuningError(f"{key} must be a number")
    if not low <= value <= high:
        raise TuningError(f"{key} must be between {low} and {high}")
    return value


def parse(raw: Any) -> Tuning:
    """Defaults with the given keys replaced. Raises TuningError if any value is invalid."""
    if not isinstance(raw, dict):
        raise TuningError("the file must hold a JSON object")
    known = {f.name for f in fields(Tuning)}
    unknown = sorted(k for k in raw if k not in known)
    if unknown:
        log.warning("tuning.json: ignoring unknown keys: %s", ", ".join(unknown))
    changes: dict[str, Any] = {}
    for key, value in raw.items():
        if key in _FLOATS:
            changes[key] = float(_number(key, value, *_FLOATS[key]))
        elif key in _INTS:
            if isinstance(value, bool) or not isinstance(value, int):
                raise TuningError(f"{key} must be a whole number")
            changes[key] = int(_number(key, value, *_INTS[key]))
        elif key == "short_commands":
            if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
                raise TuningError("short_commands must be a list of strings")
            if len(value) > _MAX_COMMANDS:
                raise TuningError(f"short_commands may have at most {_MAX_COMMANDS} entries")
            changes[key] = _phrases(value)
        elif key == "mic_retry_s":
            if not isinstance(value, list) or not (
                _RETRY_COUNT[0] <= len(value) <= _RETRY_COUNT[1]
            ):
                raise TuningError(
                    f"mic_retry_s must be a list of {_RETRY_COUNT[0]} to {_RETRY_COUNT[1]} numbers"
                )
            changes[key] = tuple(_number(key, v, *_RETRY_STEP) for v in value)
    tuning = replace(DEFAULTS, **changes)
    if tuning.hold_min_s > tuning.hold_max_s:
        raise TuningError("hold_min_s must not be more than hold_max_s")
    return tuning


def load_tuning_with_source(data_dir: Path) -> tuple[Tuning, str]:
    """The tuning in use and where it came from: the file's path, or "defaults"."""
    path = Path(data_dir) / FILE_NAME
    if not path.is_file():
        return DEFAULTS, "defaults"
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        return parse(raw), str(path)
    except (OSError, ValueError) as e:
        # TuningError and json.JSONDecodeError are both ValueErrors.
        log.warning("Ignoring %s, using the built-in tuning: %s", path, e)
        return DEFAULTS, f"defaults ({path} ignored: {e})"


def load_tuning(data_dir: Path) -> Tuning:
    return load_tuning_with_source(data_dir)[0]
