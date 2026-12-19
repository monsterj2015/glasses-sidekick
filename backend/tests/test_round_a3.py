"""Round A.3: what the phone does with a command while the PC can't be reached."""

from __future__ import annotations

import re

from sidekick.modes import MODES
from sidekick.router import photo_rules

# Modes that save something: the phone holds these until the PC is back.
KEEP = {
    "note",
    "receipt",
    "find",
    "brain",
    "spend",
    "inventory",
    "pet",
    "plant",
    "rules",
    "forget",
    # "I sent Priya the report" closes a promise on the PC; it waits like a reminder does.
    "promise",
    # "Next time I'm at Costco, remind me ...": a reminder too.
    "trigger",
    # "Keep this" marks a note for spaced review: it waits like any other save.
    "review",
}


def test_every_mode_says_keep_or_expire_and_only_the_saving_ones_are_kept():
    for name, mode in MODES.items():
        assert mode.offline in {"keep", "expire"}, name
        assert (mode.offline == "keep") == (name in KEEP), name


def test_the_phones_rules_carry_it_for_each_keyword():
    rules = photo_rules(MODES)["rules"]
    assert rules
    for rule in rules:
        assert rule["offline"] == MODES[rule["mode"]].offline


def test_the_commands_from_the_phone_test_are_sorted_as_asked():
    """Dec 17: two "let's play trivia" commands were sent four minutes late. A game expires;
    a receipt, a note of where something is, a reminder and a spending question are kept."""
    rules = photo_rules(MODES)["rules"]

    def offline(said: str) -> str | None:
        for rule in rules:
            if re.search(rule["pattern"], said, re.IGNORECASE):
                return rule["offline"]
        return None

    assert offline("let's play trivia") == "expire"
    assert offline("log this receipt") == "keep"
    assert offline("remember my keys are on the desk") == "keep"
    assert offline("remind me to call the bank") == "keep"
    assert offline("how much did I spend this week") == "keep"
