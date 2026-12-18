"""Tunable numbers: defaults, data/tuning.json overrides, /v1/controls and the rules that use
them. FakeClaude only; nothing costs money."""

from __future__ import annotations

import dataclasses
import json
import logging

import pytest
from fastapi.testclient import TestClient

from sidekick.__main__ import main
from sidekick.app import create_app
from sidekick.fake_claude import FakeBackend
from sidekick.modes import STANDARD
from sidekick.pipeline import build_deps, fragment, handle_command
from sidekick.router import quick_ask, route, simple_ask
from sidekick.tuning import DEFAULTS, SHORT_COMMANDS, Tuning, load_tuning, load_tuning_with_source

from .test_core import intent

AUTH = {"Authorization": "Bearer test-token"}


def write(data_dir, content) -> None:
    data_dir.mkdir(parents=True, exist_ok=True)
    text = content if isinstance(content, str) else json.dumps(content)
    (data_dir / "tuning.json").write_text(text, encoding="utf-8")


def test_defaults(tmp_path):
    t, source = load_tuning_with_source(tmp_path)
    assert source == "defaults" and t == Tuning() == DEFAULTS
    assert (t.end_silence_s, t.hold_quiet_s, t.hold_min_s, t.hold_max_s) == (1.0, 0.3, 0.4, 1.2)
    assert (t.wake_alone_s, t.fragment_min_words, t.pc_voice_wait_s) == (6.0, 3, 0.8)
    assert t.mic_retry_s == (1, 5, 15, 30)
    assert (t.earcon_gain, t.quick_ask_max_words) == (1.0, 15)
    # One sorted, unique, lowercase list with the backend's and the phone's short commands.
    assert list(t.short_commands) == sorted(set(t.short_commands))
    assert all(c == c.lower() for c in t.short_commands)
    for phrase in (
        "stop",
        "nevermind",
        "unpause",
        "privacy pause",
        "what's this",
        "translate this",
    ):
        assert phrase in SHORT_COMMANDS


def test_partial_override_file(tmp_path, caplog):
    write(
        tmp_path,
        {
            "end_silence_s": 1.5,
            "fragment_min_words": 2,
            "short_commands": ["Hold On", "stop", "stop"],
            "mic_retry_s": [2, 4],
            "mystery": 7,
        },
    )
    with caplog.at_level(logging.WARNING, logger="sidekick"):
        t, source = load_tuning_with_source(tmp_path)
    assert source == str(tmp_path / "tuning.json")
    assert t.end_silence_s == 1.5 and t.fragment_min_words == 2
    assert t.short_commands == ("hold on", "stop")
    assert t.mic_retry_s == (2, 4)
    # Everything not in the file keeps its default.
    assert t.hold_quiet_s == 0.3 and t.quick_ask_max_words == 15 and t.earcon_gain == 1.0
    assert "mystery" in caplog.text


@pytest.mark.parametrize(
    "content",
    [
        "{not json",
        "[1, 2]",
        {"earcon_gain": 3.0},
        {"earcon_gain": "loud"},
        {"fragment_min_words": 2.5},
        {"fragment_min_words": True},
        {"mic_retry_s": []},
        {"mic_retry_s": [1, -5]},
        {"short_commands": "stop"},
        {"hold_min_s": 2.0, "hold_max_s": 1.0},
        # One bad value throws out the whole file, good values included.
        {"end_silence_s": 2.0, "quick_ask_max_words": 0},
    ],
)
def test_an_invalid_file_falls_back_to_defaults(tmp_path, caplog, content):
    write(tmp_path, content)
    with caplog.at_level(logging.WARNING, logger="sidekick"):
        t, source = load_tuning_with_source(tmp_path)
    assert t == DEFAULTS
    assert source.startswith("defaults (") and "tuning.json" in caplog.text


def test_build_deps_reads_the_file_once(settings):
    write(settings.data_dir, {"quick_ask_max_words": 5})
    deps = build_deps(settings, FakeBackend())
    try:
        assert deps.tuning.quick_ask_max_words == 5
    finally:
        deps.conn.close()


def test_controls_include_tuning_and_keep_their_fields(deps):
    deps.tuning = dataclasses.replace(DEFAULTS, earcon_gain=0.5)
    got = TestClient(create_app(deps)).get("/v1/controls", headers=AUTH).json()
    assert {"inputs", "actions", "contexts", "mapping", "defaults", "conflicts"} <= set(got)
    tuning = got["tuning"]
    assert tuning["earcon_gain"] == 0.5
    assert tuning["mic_retry_s"] == [1, 5, 15, 30]
    assert tuning["short_commands"] == list(SHORT_COMMANDS)
    assert set(tuning) == {f.name for f in dataclasses.fields(Tuning)}
    assert tuning == json.loads(json.dumps(tuning))


def test_fragment_rule_follows_fragment_min_words_and_short_commands():
    # "Biscuit's bowl empty" is three words: a command by default, a fragment at four.
    assert not fragment("Biscuit's bowl empty", STANDARD)
    four = dataclasses.replace(DEFAULTS, fragment_min_words=4)
    assert fragment("Biscuit's bowl empty", STANDARD, four)
    # "Hold on" is a fragment until it is listed as a short command.
    assert fragment("hold on", STANDARD)
    listed = dataclasses.replace(DEFAULTS, short_commands=("hold on",))
    assert not fragment("hold on", STANDARD, listed)
    # And "stop" is no longer a short command once the list leaves it out.
    assert fragment("stop", STANDARD, listed)


def test_the_pipeline_uses_the_tuning_on_deps(deps, fake):
    deps.tuning = dataclasses.replace(DEFAULTS, short_commands=("hold on",))
    r = handle_command(deps, "stop", heard=True)
    assert r.data["mode"] == "ignored" and fake.calls == []


# 18 words: a plain question, but over the default limit of 15.
LONG = "why do stars twinkle so brightly when seen across a dark winter sky in the quiet hours"


def test_quick_ask_respects_the_word_limit(fake):
    short = "why is the sky blue"
    assert quick_ask(short) and simple_ask(short)
    assert not simple_ask(LONG)
    assert simple_ask(LONG, 18) and quick_ask(LONG, 18)
    assert not quick_ask(short, 4)
    # route() skips the routing call only under the limit.
    assert route(short, None, quick_max_words=15) == "ask"
    assert route(LONG, None, quick_max_words=18) == "ask"


def test_the_pipeline_passes_the_word_limit_to_routing(deps, fake):
    from sidekick.modes.ask import AskAnswer

    deps.tuning = dataclasses.replace(DEFAULTS, quick_ask_max_words=3)
    fake.answers = [intent("ask"), AskAnswer(speech="Light scatters.", full="Light scatters.")]
    handle_command(deps, "why is the sky blue")
    # Five words is over the limit of three, so the routing model was asked before the answer.
    assert len(fake.calls) == 2


def test_under_the_limit_routing_is_skipped(deps, fake):
    from sidekick.modes.ask import AskAnswer

    fake.answers = [AskAnswer(speech="Light scatters.", full="Light scatters.")]
    handle_command(deps, "why is the sky blue")
    assert len(fake.calls) == 1


def test_cli_prints_the_values_and_source(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("SIDEKICK_DATA_DIR", str(tmp_path))
    write(tmp_path, {"earcon_gain": 0.75})
    assert main(["tuning"]) == 0
    out = capsys.readouterr().out
    assert str(tmp_path / "tuning.json") in out and "earcon_gain: 0.75" in out
    assert load_tuning(tmp_path).earcon_gain == 0.75
