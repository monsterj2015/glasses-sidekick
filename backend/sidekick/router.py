"""Pick the mode for a command: keyword rules first, then the fast model."""

from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel, create_model

from .claude_client import Claude, ClaudeError
from .modes import DEFAULT_MODE, MODES, Mode


def match_keywords(transcript: str, modes: dict[str, Mode] = MODES) -> str | None:
    """The first mode with a keyword pattern in the transcript, at no cost."""
    for mode in modes.values():
        if any(re.search(pattern, transcript, re.IGNORECASE) for pattern in mode.keywords):
            return mode.name
    return None


def intent_schema(modes: dict[str, Mode]) -> type[BaseModel]:
    """A JSON schema whose only field must be one of the mode names."""
    return create_model("Intent", mode=(Literal[tuple(modes)], ...))


def router_prompt(modes: dict[str, Mode]) -> str:
    # Built only from the registry, so it is identical on every call and can be cached.
    lines = [
        "You route voice commands for a smart-glasses assistant. Pick the one mode that fits "
        "what the wearer said. A photo may come with the command, but you only see the words.",
        "",
        "Modes:",
    ]
    for mode in modes.values():
        examples = "; ".join(f'"{e}"' for e in mode.examples)
        lines.append(f"- {mode.name}: for example {examples}")
    lines += ["", f'If nothing else clearly fits, pick "{DEFAULT_MODE}".']
    return "\n".join(lines)


def route(
    transcript: str,
    claude: Claude,
    *,
    allow_model: bool = True,
    capture_id: str | None = None,
    modes: dict[str, Mode] = MODES,
) -> str:
    """Return the name of the mode that should handle this command."""
    transcript = transcript.strip()
    hit = match_keywords(transcript, modes)
    if hit:
        return hit
    # With only one candidate there is nothing to decide, so don't pay for a call.
    if not transcript or not allow_model or len(modes) < 2:
        return DEFAULT_MODE
    try:
        reply = claude.ask(
            purpose="router",
            tier="fast",
            system=router_prompt(modes),
            text=transcript,
            schema=intent_schema(modes),
            max_tokens=2000,
            effort="low",
            capture_id=capture_id,
        )
    except ClaudeError:
        return DEFAULT_MODE
    mode = getattr(reply.parsed, "mode", DEFAULT_MODE)
    return mode if mode in modes else DEFAULT_MODE
