"""Sidekick's voice (Round C fixes, item 7): every fixed spoken line is short and has no
stock opener, and every model prompt that writes speech carries the shared voice rule."""

from __future__ import annotations

from sidekick import spoken_lines
from sidekick.modes import ask, deep, glance, live, pet, plant
from sidekick.modes.base import VOICE
from sidekick.tuning import Tuning


def test_the_scanner_finds_the_lines():
    found = spoken_lines.lines()
    assert len(found) > 100
    texts = {line.text for line in found}
    assert "I can't get online. Is the PC's internet up?" in texts
    assert "I didn't catch anything to save." in texts


def test_every_fixed_line_fits_the_spoken_limit():
    limit = Tuning().spoken_words
    long = [f"{x.where} ({x.words}): {x.text}" for x in spoken_lines.lines() if x.words > limit]
    assert long == [], "\n".join(long)


def test_no_fixed_line_opens_with_filler():
    stiff = [f"{x.where}: {x.text}" for x in spoken_lines.lines() if spoken_lines.stiff(x)]
    assert stiff == [], "\n".join(stiff)
    assert spoken_lines.stiff(spoken_lines.Line("x", "Sure! It's a monstera."))
    assert spoken_lines.stiff(spoken_lines.Line("x", "I'd be happy to help with that."))
    assert not spoken_lines.stiff(spoken_lines.Line("x", "Surely not."))


def test_no_please_or_robotic_confirmations():
    robotic = ("please ", "kindly", "successfully", "has been saved", "affirmative")
    bad = [x.text for x in spoken_lines.lines() if any(r in x.text.lower() for r in robotic)]
    assert bad == []


def test_every_speech_prompt_carries_the_voice():
    for prompt in (
        ask.SYSTEM_PROMPT,
        deep.SYSTEM_PROMPT,
        glance.SYSTEM_PROMPT,
        live.SEARCH_PROMPT,
        pet.SYSTEM_PROMPT,
        plant.SYSTEM_PROMPT,
    ):
        assert VOICE in prompt and "{voice}" not in prompt
    assert "friend who gets to the point" in VOICE and "I'd be happy to" in VOICE
