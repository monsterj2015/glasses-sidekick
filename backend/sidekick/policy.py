"""Which model does which job (Round C, Part 1A): one policy, in one place.

Every Claude call names the job it does. The policy gives the job its tier, and the tier its
model, with a plain reason that goes in the usage log and on the reply card:

- fast (Haiku 5.5): instant answers and routing.
- smart (Sonnet 5.6): reading photos (receipts, labels, plants, signs).
- plan (Opus 5.6): the nightly and weekly batches, multi-step plans, and the second read of a
  coach photo whose first read broke the puzzle's rules.
- deep (Fable 5.2): "think hard", lecture guides.

A call moves up one tier only when a check on its answer fails (a rule, the schema, or the
model's own low confidence), once, and never when the budget is tight. Each model also has a
daily cap inside the $15 monthly guard, so one runaway job can't spend the day on one model.

Prices stay in config.py. Pricing checked 2026-12-21 on
https://platform.claude.com/docs/en/about-claude/pricing (Opus 5.6 $4 / $20 per million
tokens; the Batch API halves both, and lists Opus 5.6 and Fable 5.2).
"""

from __future__ import annotations

from dataclasses import dataclass

TIERS = ("fast", "smart", "plan", "deep")

# What each tier is for, said on the card and in the log.
TIER_REASON = {
    "fast": "a quick answer",
    "smart": "reading a photo",
    "plan": "a nightly batch or a plan",
    "deep": "thinking hard",
}

# Each call's purpose (the usage row's `purpose`) and the job it is. A purpose not listed is
# a mode answering a command: it keeps the tier it asked for, with that tier's reason.
PURPOSE_JOB = {
    "router": ("route", "fast", "routing the command"),
    "ask": ("instant", "fast", "a quick answer"),
    "promises": ("instant", "fast", "finding promises in a note"),
    "review": ("instant", "fast", "writing a review quiz"),
    "receipt": ("photo_read", "smart", "reading a receipt"),
    "coach": ("photo_read", "smart", "reading a puzzle"),
    "coach_kind": ("photo_read", "fast", "telling which puzzle a photo shows"),
    "brain": ("batch", "plan", "the nightly review"),
    "chief": ("batch", "plan", "the nightly chief of staff"),
    "tuning": ("batch", "plan", "the nightly tuning proposals"),
    "deep": ("think_hard", "deep", "thinking hard"),
}

# Dollars per model family per day, inside the daily and monthly guards (Collan's numbers,
# Dec 19). Matched on the model ID's start, so a dated snapshot counts too. Haiku routes every
# command, so at its cap (about 2,000 commands at a hundredth of a cent each) only the free
# rules answer until midnight; that is meant as a runaway stop, not a limit a day reaches.
# A quick answer that the smart model's cap stops from moving up keeps its own best effort.
DAILY_CAPS_USD = {
    "claude-haiku": 0.20,
    "claude-sonnet": 0.60,
    "claude-opus": 0.50,
    "claude-fable": 0.75,
}


@dataclass(frozen=True)
class Choice:
    tier: str
    reason: str
    escalated: bool = False


def choose(purpose: str, tier: str) -> Choice:
    """The tier and the reason for one call. The tier a caller asks for stands (the deep
    tier's switch, a mode's own choice); the policy supplies the words for it."""
    job = PURPOSE_JOB.get(purpose)
    if job is not None:
        # The job's own words, on whichever tier it ran (the chief runs on two).
        return Choice(tier, job[2])
    return Choice(tier, TIER_REASON.get(tier, tier))


def next_tier(tier: str) -> str | None:
    """One step up, or None at the top."""
    if tier not in TIERS:
        return None
    index = TIERS.index(tier)
    return TIERS[index + 1] if index + 1 < len(TIERS) else None


def escalated(choice: Choice, failed: str) -> Choice | None:
    """The one step up after a failed check, with the check in the reason; None at the top."""
    up = next_tier(choice.tier)
    if up is None:
        return None
    return Choice(up, f"{choice.reason}; moved up because {failed}", escalated=True)


def cap_for(model: str) -> float | None:
    """The model family's daily cap in dollars, or None for a model with none."""
    for prefix, cap in DAILY_CAPS_USD.items():
        if model.startswith(prefix):
            return cap
    return None


def family(model: str) -> str | None:
    for prefix in DAILY_CAPS_USD:
        if model.startswith(prefix):
            return prefix
    return None
