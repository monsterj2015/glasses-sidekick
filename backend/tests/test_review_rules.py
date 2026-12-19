"""Spaced review's keyword rules: the phrases they claim, and the ordinary commands (the note
mode's "keep that", the games mode's "quiz me", near misses) they leave where they were."""

from __future__ import annotations

import pytest
from pydantic import ValidationError

from sidekick.config import Settings
from sidekick.modes import MODES, active
from sidekick.router import intent_schema, match_keywords, photo_rules

EVERY_SWITCH = Settings(translator=True, deep=True, promises=True, triggers=True, review=True)

PHRASES = [
    # marking the newest note
    "keep this",
    "Keep this one.",
    "keep it",
    "Sidekick, keep this",
    "hey sidekick please keep the last one",
    "keep the last note",
    "keep this for review",
    "keep this in mind",
    "Keep this in mind for later.",
    "mark that as keep",
    "mark this one keep",
    # saving words and marking them
    "keep in mind that the wifi password at the cabin is trout42",
    "keep in mind the bins go out on Tuesday",
    "keep this: the gate code is 4412",
    "keep this in mind, the gate code is 4412",
    "keep this in mind that the gate code is 4412",
    "keep in mind: gate 4412",
    # after a quiz
    "I missed that one",
    "I forgot that one",
    "missed it",
    "I missed it",
    "I got that wrong",
    "I didn't know that",
    "got it",
    "Got it!",
    "I got it",
    "I knew that",
    "I knew that one",
    "got that one right",
    # dropping one
    "stop quizzing me on that",
    "stop quizzing me on that one",
    "stop asking me about that",
    "stop reviewing that",
    "drop that one",
    # the list
    "what am I reviewing",
    "What am I reviewing?",
    "my review list",
    "what's on my review list",
    "my reviews",
    "what am I keeping",
    # the next quiz now
    "review me",
    "review me now",
    "review now",
    "review time",
    "start my review",
    "next review",
]

ORDINARY = [
    # the note mode's own, as ever
    "keep that",
    "keep that one",
    "Sidekick, keep that",
    "save that",
    "keep that in mind",
    # the games mode's own
    "quiz me",
    "quiz me now",
    "quiz me on bond pricing",
    "quiz me on that later",
    "let's play trivia",
    "trivia about this",
    "20 questions",
    "I spy",
    "stop the quiz",
    "end the game",
    "what's my score",
    # too little after the lead to be a note, or too likely meant for something else
    "keep in mind that",
    "keep in mind that tomorrow",
    "keep in mind for tomorrow",
    "keep this in mind for tomorrow",
    "keep this: that",
    "review that later",
    "review this later",
    "review it later",
    # near misses
    "keep the receipt",
    "keep going",
    "keep it up",
    "keep this receipt, log it",
    "keep it under 20 dollars, what's the cheapest",
    "got it at Target, log this receipt",
    "I got it for 40 dollars, is that a good price",
    "I knew that guy from school",
    "I missed the bus, when is the next one",
    "I forgot that one of my keys is on the desk",
    "missed call from mom, remind me to call her",
    "review this",
    "review my spending this week",
    "drop it",
    "what am I looking at",
    "what am I holding",
    "my reminders",
    "what did I miss",
    "anything I forgot",
    "forget that",
    "forget today",
    "remember that the gate code is 4412",
    "remind me to keep this in mind",
    "where are my keys",
    "log this receipt",
    "how much did I spend this week",
    "next time I'm at Costco, remind me to buy batteries",
    "I sent Priya the lab report",
    "what did I promise",
    "think hard about what to keep in mind",
    "translate keep this to Spanish",
    "what time is it",
    "what's the weather tomorrow",
]


def test_the_rules_claim_their_phrases_and_no_rule_claimed_them_before():
    everything = active(EVERY_SWITCH)
    before = {name: mode for name, mode in everything.items() if name != "review"}
    for said in PHRASES:
        assert match_keywords(said, everything) == "review", said
        assert match_keywords(said, before) is None, said


def test_the_rules_leave_ordinary_commands_where_they_were():
    everything = active(EVERY_SWITCH)
    before = {name: mode for name, mode in everything.items() if name != "review"}
    for said in ORDINARY:
        assert match_keywords(said, everything) != "review", said
        assert match_keywords(said, everything) == match_keywords(said, before), said
    assert match_keywords("keep that", everything) == "note"
    assert match_keywords("quiz me", everything) == "games"
    assert match_keywords("keep the receipt", everything) == "receipt"
    assert match_keywords("keep going", everything) is None


def test_the_phone_gets_the_rules_with_no_photo_and_kept_offline_and_the_router_never_does():
    everything = active(EVERY_SWITCH)
    mine = [r for r in photo_rules(everything)["rules"] if r["mode"] == "review"]
    assert len(mine) == len(MODES["review"].keywords)
    assert all(r["photo"] is False and r["offline"] == "keep" for r in mine)
    # The phone's regex engine (ICU) has no named groups and no lookbehind.
    assert not any("(?P" in r["pattern"] or "(?<" in r["pattern"] for r in mine)
    with pytest.raises(ValidationError):
        intent_schema(everything)(mode="review")


@pytest.mark.parametrize(
    ("said", "saved"),
    [
        ("keep in mind that the gate code is 4412", "the gate code is 4412"),
        ("Sidekick, keep in mind the bins go out on Tuesday", "the bins go out on Tuesday"),
        ("keep this: gate 4412", "gate 4412"),
        ("keep this in mind, that the gate code is 4412", "the gate code is 4412"),
        # One word, or a lead with nothing after it, is not a note.
        ("keep in mind that", None),
        ("keep in mind that tomorrow", None),
        ("keep in mind for tomorrow", None),
        ("keep this in mind for tomorrow", None),
        ("keep this in mind", None),
    ],
)
def test_the_words_to_save_are_what_follows_the_lead_and_at_least_two(said, saved):
    from sidekick.modes.review import _said_words

    assert _said_words(said) == saved
