"""Pick the mode for a command: keyword rules first, then the fast model."""

from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel, create_model

from .claude_client import Claude, ClaudeError
from .modes import DEFAULT_MODE, Mode
from .modes import STANDARD as MODES
from .modes.base import VISUAL
from .tuning import DEFAULTS


def phrase_pattern(phrase: str) -> str:
    """A learned rule's phrase as whole words, any spacing between them. Every word is
    escaped, so a rule is always a plain search and can never be slow."""
    return r"\b" + r"\s+".join(re.escape(w) for w in phrase.split()) + r"\b"


def learned_mode(
    transcript: str, learned: tuple[tuple[str, str], ...], modes: dict[str, Mode] = MODES
) -> str | None:
    """The mode of the first approved phrase (self-tuning) in the transcript."""
    for phrase, mode in learned:
        if mode in modes and re.search(phrase_pattern(phrase), transcript, re.IGNORECASE):
            return mode
    return None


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
    r"remember|where|receipts?|plants?|pets?|dog|cat|inventory|lists?|save|log|"
    # Found by the routing check: "what is Apple stock doing this morning" has "this" in it
    # but needs today's figures (live mode).
    r"stocks?|shares?|markets?|news|today|tonight|tomorrow|yesterday|"
    r"this (?:morning|afternoon|evening|week|weekend|month|year))\b"
)

# A plain spoken question with nothing in view and nothing personal: "why is the sky blue",
# "how many legs does a spider have". It goes straight to ask mode, which saves the routing
# call (0.6 to 1.4 s on the phone). It has to start with a question word, be short, and have
# none of the words that point at another mode, at the wearer's own things or at today.
SIMPLE_LEAD = r"^\W*(?:(?:hey\s+)?sidekick\W+)?(?:(?:can you\s+)?(?:tell me|explain)\s+)?"
SIMPLE_ASK = (
    SIMPLE_LEAD + r"(?:what|what's|whats|who|who's|whose|which|when|why|how|is|are|can|could|"
    r"does|do|should|would|define|explain)\b"
)
# The default; the value in use is Tuning.quick_ask_max_words (data/tuning.json).
SIMPLE_MAX_WORDS = DEFAULTS.quick_ask_max_words
NOT_SIMPLE = (
    # The wearer's own things and people (find, brain, spend, pet), and "I", which is often a
    # note or a log ("how much did I spend").
    r"\b(?:i|i'm|i've|i'd|me|my|mine|we|our|us|she|he|her|him|his|they|them|their)\b|"
    # Anything about now (live mode answers it with a search, the clock or the weather).
    r"\b(?:now|currently|current|latest|recent(?:ly)?|tonight|today|tomorrow|yesterday|"
    r"weekend|last (?:night|week|month|year)|next (?:week|month|year)|news|weather|forecast|"
    r"rain(?:ing)?|snow(?:ing)?|temperature|stocks?|shares?|markets?|bitcoin|crypto|scores?|"
    r"won|win|winning|lose|lost|game|match|playing|open|closed|traffic|near|nearby|time)\b|"
    # Other modes' subjects.
    r"\b(?:leaves|leaf|flowers?|water(?:ing|ed)?|soil|fern|monstera|succulents?|puppy|kitten|"
    r"vet|fridge|pantry|freezer|cupboard|groceries|shopping|spen[dt]|spending|money|budget|"
    r"expenses?|bills?|remind(?:er)?s?|calendar|quiz|trivia|play|screen|show|display|"
    r"translat(?:e|ion)|keys|wallet)\b"
)


def quick_ask(transcript: str, max_words: int = SIMPLE_MAX_WORDS) -> bool:
    if re.search(NOT_QUICK, transcript, re.IGNORECASE):
        return False
    if re.search(QUICK_ASK, transcript, re.IGNORECASE):
        return True
    return simple_ask(transcript, max_words)


def simple_ask(transcript: str, max_words: int = SIMPLE_MAX_WORDS) -> bool:
    """A short general-knowledge question with no visual word (see SIMPLE_ASK)."""
    words = re.findall(r"[\w']+", transcript)
    # "Tell me" and "can you" are not about the wearer, so they are taken off before the check.
    rest = re.sub(SIMPLE_LEAD, "", transcript, count=1, flags=re.IGNORECASE)
    return bool(
        words
        and len(words) <= max_words
        and re.search(SIMPLE_ASK, transcript, re.IGNORECASE)
        and not re.search(VISUAL, rest, re.IGNORECASE)
        and not re.search(NOT_SIMPLE, rest, re.IGNORECASE)
    )


def photo_rules(modes: dict[str, Mode] = MODES, learned: tuple[tuple[str, str], ...] = ()) -> dict:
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
            # "keep" or "expire": what the phone does with the command if the PC is unreachable.
            "offline": mode.offline,
        }
        for mode in modes.values()
        for pattern in mode.keywords
    ]
    # Approved phrases (self-tuning) come after, in the order `route` tries them, so the
    # phone takes the photo their mode needs.
    rules += [
        {
            "pattern": phrase_pattern(phrase),
            "mode": mode,
            "photo": modes[mode].camera != "none",
            "camera": modes[mode].camera,
            "no_photo": list(modes[mode].no_photo),
            "offline": modes[mode].offline,
        }
        for phrase, mode in learned
        if mode in modes
    ]
    return {"rules": rules, "visual": VISUAL}


def needs_photo(
    transcript: str, modes: dict[str, Mode] = MODES, learned: tuple[tuple[str, str], ...] = ()
) -> bool:
    """What the phone works out from `photo_rules`. Kept here so the two cannot drift apart."""
    table = photo_rules(modes, learned)
    for rule in table["rules"]:
        if re.search(rule["pattern"], transcript, re.IGNORECASE):
            if not rule["photo"]:
                return False
            return not any(re.search(p, transcript, re.IGNORECASE) for p in rule["no_photo"])
    return re.search(table["visual"], transcript, re.IGNORECASE) is not None


def offered(modes: dict[str, Mode]) -> dict[str, Mode]:
    """The modes the router model may pick: not the ones only their own phrase reaches."""
    return {name: mode for name, mode in modes.items() if mode.routable}


def intent_schema(modes: dict[str, Mode]) -> type[BaseModel]:
    """A JSON schema whose only field must be one of the mode names."""
    return create_model("Intent", mode=(Literal[tuple(offered(modes))], ...))


def router_prompt(modes: dict[str, Mode]) -> str:
    # Built only from the registry, so it is identical on every call and can be cached.
    lines = [
        "You route voice commands for a smart-glasses assistant. Pick the one mode that fits "
        "what the wearer said. A photo may come with the command, but you only see the words.",
        "",
        "Modes:",
    ]
    for mode in offered(modes).values():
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
    quick_max_words: int = SIMPLE_MAX_WORDS,
    learned: tuple[tuple[str, str], ...] = (),
) -> str:
    """Return the name of the mode that should handle this command.

    `shortcut=False` turns off the quick-ask rule. Only the latency check uses it, to time the
    old behaviour.
    """
    transcript = transcript.strip()
    hit = match_keywords(transcript, modes)
    if hit:
        return hit
    # Phrases approved through self-tuning (Round C), after the built-in rules.
    hit = learned_mode(transcript, learned, modes)
    if hit:
        return hit
    if shortcut and DEFAULT_MODE in modes and quick_ask(transcript, quick_max_words):
        return DEFAULT_MODE
    # With only one candidate there is nothing to decide, so don't pay for a call.
    if not transcript or not allow_model or len(offered(modes)) < 2:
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
