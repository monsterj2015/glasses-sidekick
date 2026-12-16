"""Pick the mode for a command: keyword rules first, then the fast model."""

from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel, create_model

from .claude_client import Claude, ClaudeError
from .modes import DEFAULT_MODE, Mode
from .modes import STANDARD as MODES


def match_keywords(transcript: str, modes: dict[str, Mode] = MODES) -> str | None:
    """The first mode with a keyword pattern in the transcript, at no cost."""
    for mode in modes.values():
        if any(re.search(pattern, transcript, re.IGNORECASE) for pattern in mode.keywords):
            return mode.name
    return None


# A plain question about the thing in view ("what is this?", "what does that sign say?"). These
# are the commonest commands and the ones where waiting is most noticeable, so they go straight
# to ask mode without paying for, or waiting on, a routing call. It is deliberately narrow: a
# question word followed by this/that/these/those. Anything else unknown still asks the model.
QUICK_ASK = (
    r"\b(?:what|what's|who|which|how|read|describe|translate|tell me)\b.*"
    r"\b(?:this|that|these|those)\b|\bwhat am i (?:looking at|holding|seeing)\b"
)

# Words that mean a question with "this" in it may still belong to another mode ("what do other
# shops charge for this" is a price check). With one of these the shortcut stands aside and the
# routing model decides, as it did before the shortcut existed.
NOT_QUICK = (
    r"\b(?:prices?|costs?|charges?|cheap(?:er|est)?|deals?|worth|shops?|stores?|sells?|"
    r"remember|where|receipts?|plants?|pets?|dog|cat|inventory|lists?|save|log)\b"
)


def quick_ask(transcript: str) -> bool:
    return bool(
        re.search(QUICK_ASK, transcript, re.IGNORECASE)
        and not re.search(NOT_QUICK, transcript, re.IGNORECASE)
    )


# Words that mean the question is about something in view. A command that matches no keyword
# rule is only given a photo if it has one of these: "what is this?" does, "how many calories
# are in a banana?" does not. Skipping the photo saves the slowest step of a command.
VISUAL = (
    r"\b(?:this|that|these|those|here|there|it|look(?:s|ing)?|see|seeing|read|sign|label|"
    r"says?|picture|photo|in front of|holding|color|colour|wearing)\b"
)


def photo_rules(modes: dict[str, Mode] = MODES) -> dict:
    """The keyword rules in a form the phone can apply by itself, before it takes a photo.

    The phone checks `rules` in order, exactly as `match_keywords` does. The first rule whose
    pattern matches decides: no photo if its mode never uses one or one of `no_photo` matches.
    If no rule matches, a photo is taken only when `visual` matches.
    """
    rules = [
        {
            "pattern": pattern,
            "mode": mode.name,
            "photo": mode.camera != "none",
            # "quick" modes only need a small picture, so the phone can shrink it before upload.
            "camera": mode.camera,
            "no_photo": list(mode.no_photo),
        }
        for mode in modes.values()
        for pattern in mode.keywords
    ]
    return {"rules": rules, "visual": VISUAL}


def needs_photo(transcript: str, modes: dict[str, Mode] = MODES) -> bool:
    """What the phone works out from `photo_rules`. Kept here so the two cannot drift apart."""
    table = photo_rules(modes)
    for rule in table["rules"]:
        if re.search(rule["pattern"], transcript, re.IGNORECASE):
            if not rule["photo"]:
                return False
            return not any(re.search(p, transcript, re.IGNORECASE) for p in rule["no_photo"])
    return re.search(table["visual"], transcript, re.IGNORECASE) is not None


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
    shortcut: bool = True,
) -> str:
    """Return the name of the mode that should handle this command.

    `shortcut=False` turns off the quick-ask rule. Only the latency check uses it, to time the
    old behaviour.
    """
    transcript = transcript.strip()
    hit = match_keywords(transcript, modes)
    if hit:
        return hit
    if shortcut and DEFAULT_MODE in modes and quick_ask(transcript):
        return DEFAULT_MODE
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
