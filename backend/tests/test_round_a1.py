"""Round A.1: fragments, games that end, natural "I left my keys" phrasing, the quick-question
shortcut, the PC's time split and grouped log lines. FakeClaude answers; nothing costs money."""

from __future__ import annotations

import json
import re
import sqlite3
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick.__main__ import group_repeats, log_line
from sidekick.app import create_app
from sidekick.evals import ROUTER_PHRASES
from sidekick.modes import STANDARD
from sidekick.modes.ask import AskAnswer
from sidekick.modes.find import said_spot
from sidekick.modes.games import IDLE, GameTurn, active_game, clearly_a_turn, game_input
from sidekick.pipeline import fragment, handle_command
from sidekick.router import match_keywords, photo_rules, quick_ask, route
from sidekick.speech_stream import SpeechExtractor, split_sentences
from sidekick.timing import Spans
from sidekick.voice import FakeVoice

from .test_core import intent

AUTH = {"Authorization": "Bearer test-token"}


def say(deps, text, photo=None, heard=True, **kw):
    """A command as the phone's microphone heard it."""
    return handle_command(deps, text, [photo] if photo else [], heard=heard, **kw)


def turn(speech, correct=None, over=False):
    return GameTurn(speech=speech, answered_correctly=correct, game_over=over, secret=None)


def captures(deps) -> int:
    return deps.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0]


# --- fragments ---------------------------------------------------------------------------------


def test_a_fragment_is_ignored_with_no_capture_and_no_model_call(deps, fake):
    for text in ("Or", "game", "thank you", "sidekick"):
        r = say(deps, text)
        assert r.speech == ""
        assert r.display == f'Ignored a fragment: "{text}"'
        assert r.data["mode"] == "ignored" and r.data["ignored"] is True
        assert r.data["saved"] is False
    assert captures(deps) == 0 and fake.calls == []


def test_typed_text_is_never_dropped_as_a_fragment(deps, fake):
    # Not heard: a typed "Or" goes to the model like any command.
    try:
        say(deps, "Or", heard=False)
    except AssertionError as e:
        assert "unexpected call" in str(e)
    else:
        pytest.fail("A typed fragment should have reached the model")


@pytest.mark.parametrize(
    "text",
    [
        "stop",
        "Pause.",
        "resume",
        "yes",
        "no",
        "next",
        "cancel",
        "save that",
        "Sidekick, save that",
        "Sidekick, stop",
        "forget that",
        "what's this?",  # a quick question
        "trivia",  # a keyword rule
        "Biscuit's bowl is empty",  # three words or more
    ],
)
def test_short_commands_keyword_rules_and_quick_questions_are_not_fragments(text):
    assert not fragment(text, STANDARD)


def test_a_photo_or_a_game_lets_short_input_through(deps, fake, photo):
    fake.answers = [AskAnswer(speech="A mug.", full="A white mug.")]
    assert say(deps, "", photo).data["mode"] == "ask"
    fake.answers = [turn("Capital of France?"), turn("Right!", correct=True)]
    say(deps, "let's play trivia")
    r = say(deps, "Paris")
    assert r.data["mode"] == "games" and r.data["right"] == 1


def test_a_streamed_fragment_sends_only_done(deps):
    voice = FakeVoice()
    api = TestClient(create_app(deps, voice))
    r = api.post(
        "/v1/command/stream",
        headers=AUTH,
        data={"transcript": "Or", "audio": "true", "heard": "true"},
    )
    lines = [json.loads(line) for line in r.text.splitlines() if line]
    assert [e["event"] for e in lines] == ["done"]
    reply = lines[0]["reply"]
    assert reply["speech"] == "" and reply["data"]["ignored"] is True
    assert voice.spoken == []
    plain = api.post(
        "/v1/command", headers=AUTH, data={"transcript": "Or", "audio": "true", "heard": "true"}
    )
    assert plain.status_code == 200 and plain.json()["audio"] is None


# --- games -------------------------------------------------------------------------------------


def test_games_go_idle_after_three_minutes(deps, fake):
    assert timedelta(minutes=3) == IDLE
    fake.answers = [turn("Capital of France?")]
    say(deps, "let's play trivia")
    old = (datetime.now(UTC) - timedelta(minutes=4)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE game_state SET updated_at = ?", (old,))
    assert active_game(deps.conn) is None


def test_an_unrelated_sentence_mid_game_ends_the_game_and_runs_normally(deps, fake):
    fake.answers = [turn("Capital of France?")]
    say(deps, "let's play trivia")
    r = say(deps, "I left my keys on the desk")
    assert r.data["mode"] == "find" and r.data["item"] == "keys"
    assert r.speech.startswith("Game ended. ") and r.display.startswith("Game ended.\n\n")
    assert r.data["game_ended"] is True and r.data["awaiting_reply"] is False
    assert active_game(deps.conn) is None
    assert len(fake.calls) == 1, "neither the game nor the router was asked"


def test_a_long_non_answer_without_a_keyword_ends_the_game_and_is_routed(deps, fake):
    fake.answers = [turn("Capital of France?"), intent("ask"), AskAnswer(speech="Sure.", full="x")]
    say(deps, "let's play trivia")
    r = say(deps, "I would really like a short story about a dragon and a castle")
    assert r.data["mode"] == "ask" and r.speech == "Game ended. Sure."
    assert active_game(deps.conn) is None


def test_a_streamed_reply_says_game_ended_first(deps, fake):
    fake.answers = [turn("Capital of France?")]
    say(deps, "let's play trivia")
    heard: list[str] = []
    r = say(deps, "my keys are on the counter", on_speech=heard.append)
    assert heard[0] == "Game ended." and r.speech.startswith("Game ended.")


def test_a_clear_turn_stays_in_the_game_even_if_it_matches_a_keyword():
    twenty, trivia = {"game": "twenty_questions"}, {"game": "trivia"}
    assert clearly_a_turn("is it a plant", twenty)
    assert clearly_a_turn("the receipt", trivia)
    assert clearly_a_turn("I think it's the weather", trivia)
    assert not clearly_a_turn("I left my keys on the desk", trivia)
    assert not clearly_a_turn("what's the weather like tomorrow in Paris", trivia)


def test_a_title_never_ends_the_first_spoken_piece():
    assert split_sentences("Prof. Smith wrote it. It was in 1813 and sold well.") == [
        "Prof. Smith wrote it.",
        "It was in 1813 and sold well.",
    ]


def test_what_counts_as_a_turn_in_the_game():
    trivia, twenty = {"game": "trivia"}, {"game": "twenty_questions"}
    for text in ("Paris", "I don't know", "skip", "next question", "is it Paris"):
        assert game_input(text, trivia), text
    assert game_input("I think it might be the city of Paris", trivia)
    assert game_input("is it something you would find in a kitchen", twenty)
    assert game_input("do you know a good recipe for pancakes", twenty)
    assert not game_input("do you know a good recipe for pancakes", trivia)
    assert not game_input("I left my keys on the desk", trivia)
    assert not game_input("I would really like a short story about a dragon", trivia)


# --- find: natural phrasing --------------------------------------------------------------------


@pytest.mark.parametrize(
    ("text", "item", "place"),
    [
        ("I left my keys on the desk", "keys", "on the desk"),
        ("I put my wallet in the car", "wallet", "in the car"),
        ("my keys are on the counter", "keys", "on the counter"),
        ("I dropped my glasses case by the door", "glasses case", "by the door"),
        ("Sidekick, I've just left my bag at the gym.", "bag", "at the gym"),
        ("I parked on level 3", "car", "on level 3"),
    ],
)
def test_saying_where_something_is_saves_a_spot(deps, fake, text, item, place):
    assert match_keywords(text) == "find"
    r = say(deps, text)
    assert r.data["saved"] and (r.data["item"], r.data["place"]) == (item, place)
    assert fake.calls == []
    where = "where's my car" if item == "car" else f"where are my {item}"
    assert place in say(deps, where).speech


@pytest.mark.parametrize(
    "text",
    [
        "where did I leave my keys",
        "are my keys on the counter?",
        "my keys are on the counter?",
        "did I leave my keys on the desk",
        "I put eggs on the shopping list",
        "my flight is in two hours",
        "my mom is in the kitchen",
        "my sister is at the hospital",
        "my meeting is at the office",
        "my flight is in an hour",
        "I set the timer on the oven",
        "my phone is at 5 percent",
    ],
)
def test_questions_and_other_statements_do_not_save_a_spot(text):
    assert said_spot(text) is None


def test_the_phone_rules_stay_icu_compatible():
    # ICU (NSRegularExpression) has no named groups in Python's form and no lookbehind of
    # varying width; the phone downloads these patterns.
    for rule in photo_rules()["rules"]:
        for pattern in [rule["pattern"], *rule["no_photo"]]:
            assert "(?P<" not in pattern and "(?<" not in pattern, pattern
            re.compile(pattern)


# --- the quick-question shortcut ---------------------------------------------------------------


@pytest.mark.parametrize(
    "text",
    [
        "why is the sky blue",
        "how many legs does a spider have",
        "who wrote pride and prejudice",
        "tell me why the sea is salty",
        "are dolphins mammals",
    ],
)
def test_plain_questions_skip_the_routing_call(deps, fake, text):
    assert quick_ask(text)
    assert route(text, deps.claude) == "ask" and fake.calls == []


@pytest.mark.parametrize(
    "text",
    [
        "how do I boil an egg",
        "is it going to be nice out this weekend",
        "what is Apple stock doing this morning",
        "is the pharmacy on main street open",
        "why are the leaves on my fern brown",
        "how much did I spend on coffee",
        "is she limping",
        "what's the score",
    ],
)
def test_questions_for_other_modes_still_go_to_the_router(text):
    assert not quick_ask(text)


def test_the_shortcut_never_takes_a_routing_check_phrase_meant_for_another_mode():
    for phrase, want in ROUTER_PHRASES:
        if "ask" not in want:
            assert not quick_ask(phrase), phrase


def test_a_short_first_sentence_is_spoken_on_its_own():
    assert split_sentences("It's blue. Air scatters blue light the most.") == [
        "It's blue.",
        "Air scatters blue light the most.",
    ]
    extractor = SpeechExtractor()
    assert extractor.feed('{"speech": "Yes, four. Two plus') == ["Yes, four."]
    # Abbreviations are still too short to stand alone.
    assert split_sentences("Dr. Lee wrote this note.") == ["Dr. Lee wrote this note."]


# --- the PC's time split -----------------------------------------------------------------------


def test_spans_split_leaves_out_parts_not_known_yet():
    spans = Spans()
    spans.ms.update({"routed": 5})
    assert spans.split() == {"route": 5}
    spans.ms.update({"model_first": 905, "tts_first": 1205})
    assert spans.split() == {"route": 5, "model": 900, "voice": 300}


def test_server_split_is_on_every_sentence_on_done_and_stored(deps, fake):
    fake.answers = [
        AskAnswer(speech="It's blue. Air scatters blue light most.", full="Rayleigh scattering.")
    ]
    api = TestClient(create_app(deps, FakeVoice()))
    r = api.post(
        "/v1/command/stream",
        headers=AUTH,
        data={"transcript": "why is the sky blue", "audio": "true", "id": "split-0001"},
    )
    lines = [json.loads(line) for line in r.text.splitlines() if line]
    sentences = [e for e in lines if e["event"] == "sentence"]
    assert len(sentences) == 2
    for e in sentences:
        assert set(e["server_split"]) <= {"route", "model", "voice"}
        assert all(isinstance(v, int) and v >= 0 for v in e["server_split"].values())
    done = lines[-1]
    assert set(done["server_split"]) == {"route", "model", "voice"}
    assert done["reply"]["data"]["server_split"] == done["server_split"]
    stored = deps.conn.execute("SELECT data_json FROM captures WHERE id = 'split-0001'").fetchone()
    assert set(json.loads(stored["data_json"])["server_split"]) == {"route", "model", "voice"}
    plain = api.post("/v1/command", headers=AUTH, data={"transcript": "save that"}).json()
    assert set(plain["data"]["server_split"]) == {"route", "model", "voice"}


# --- log lines ---------------------------------------------------------------------------------


def test_repeated_log_lines_are_printed_once_with_a_count():
    conn = sqlite3.connect(":memory:")
    conn.row_factory = sqlite3.Row
    conn.execute(
        "CREATE TABLE logs (id INTEGER PRIMARY KEY, received_at, ts, level, source, event,"
        " message, data_json)"
    )
    rows = [("audio", "session", "Session activation failed")] * 6 + [("dat", "state", "ok")]
    rows += [("audio", "session", "Session activation failed")]
    conn.executemany(
        "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
        " VALUES ('t', 't', 'error', ?, ?, ?, '{}')",
        rows,
    )
    grouped = group_repeats(conn.execute("SELECT * FROM logs ORDER BY id").fetchall())
    assert [n for _, n in grouped] == [6, 1, 1]
    assert log_line(*grouped[0]).endswith("Session activation failed  ×6")
    assert "×" not in log_line(*grouped[1])
    # The database keeps every row.
    assert conn.execute("SELECT COUNT(*) FROM logs").fetchone()[0] == 8
