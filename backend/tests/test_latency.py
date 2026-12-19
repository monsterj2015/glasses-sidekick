"""The latency pass: sentence streaming, stage timings and the phone's photo rules."""

from __future__ import annotations

import json
import re

import pytest
from fastapi.testclient import TestClient

from sidekick import brain_job
from sidekick.app import create_app
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import handle_command
from sidekick.router import VISUAL, match_keywords, needs_photo, photo_rules
from sidekick.speech_stream import SpeechExtractor, leftover, split_sentences
from sidekick.timing import Spans
from sidekick.voice import FakeVoice

AUTH = {"Authorization": "Bearer test-token"}
ANSWER = AskAnswer(
    speech="That's a monstera. It needs watering about once a week.",
    full="A monstera deliciosa, often called a Swiss cheese plant. Water weekly.",
)


def events(response) -> list[dict]:
    return [json.loads(line) for line in response.text.splitlines() if line]


# --- sentences -----------------------------------------------------------------------------


def test_sentences_are_split_for_speaking():
    assert split_sentences("It is a fern. Water it weekly! Is that all?") == [
        "It is a fern.",
        "Water it weekly!",
        "Is that all?",
    ]
    # Short pieces stay with their neighbours, so "Dr." or "Saved." is never spoken alone.
    assert split_sentences("Dr. Lee wrote this note. Saved.") == ["Dr. Lee wrote this note. Saved."]
    assert split_sentences("$23.41 at Walmart, groceries. Saved.") == [
        "$23.41 at Walmart, groceries. Saved."
    ]
    assert split_sentences("") == []


def test_speech_is_pulled_out_of_the_json_while_it_streams():
    text = json.dumps({"speech": 'It says "Exit". Turn left—then go on.', "full": "Long. Text."})
    for size in (1, 3, 7, 500):
        extractor = SpeechExtractor()
        got: list[tuple[int, str]] = []
        for i in range(0, len(text), size):
            got += [(i, s) for s in extractor.feed(text[i : i + size])]
        assert [s for _, s in got] == ['It says "Exit".', "Turn left—then go on."], size
        assert extractor.finished
        if size == 1:
            # The first sentence is known long before the answer is complete.
            assert got[0][0] < len(text) / 2


def test_only_the_named_field_is_spoken():
    extractor = SpeechExtractor("speech")
    assert extractor.feed('{"full": "Not this one. Nor this.", ') == []
    assert extractor.feed('"speech": "Only this sentence here."}') == ["Only this sentence here."]


def test_leftover_is_what_was_added_after_streaming():
    said = ["That's a monstera.", "It needs watering about once a week."]
    assert leftover(ANSWER.speech, said) == ""
    assert leftover(f"{ANSWER.speech} You have used 85% of the budget.", said) == (
        "You have used 85% of the budget."
    )
    assert leftover("Saved.", []) == "Saved."
    # If the final text is something else entirely, nothing is repeated.
    assert leftover("I couldn't process that one.", said) == ""
    # An opening said before the answer ("Thinking hard...") is not part of it and is skipped.
    assert leftover(ANSWER.speech, ["Thinking hard, this takes a bit.", *said]) == ""
    assert leftover(f"{ANSWER.speech} More.", ["Thinking hard, this takes a bit.", *said]) == (
        "More."
    )


# --- the pipeline --------------------------------------------------------------------------


def test_a_quick_question_is_spoken_sentence_by_sentence(deps, fake, photo):
    fake.answers = [ANSWER]
    heard: list[str] = []
    spans = Spans()
    reply = handle_command(deps, "what is this?", [photo], on_speech=heard.append, spans=spans)
    assert heard == ["That's a monstera.", "It needs watering about once a week."]
    assert reply.speech == ANSWER.speech
    timings = reply.data["timings"]
    assert list(timings)[:4] == ["received", "image", "routed", "model_first"]
    assert timings["model_first"] <= timings["model_done"] <= timings["stored"]


def test_other_modes_still_answer_in_one_piece(deps, fake):
    heard: list[str] = []
    reply = handle_command(deps, "add milk to my shopping list", on_speech=heard.append)
    assert heard == [] and reply.speech
    assert fake.calls == []


def test_the_heads_up_is_said_first_when_streaming(deps, fake, photo, monkeypatch):
    monkeypatch.setattr(
        brain_job, "heads_up", lambda conn, stories=False: "Heads up: return the shoes by Friday."
    )
    fake.answers = [ANSWER]
    heard: list[str] = []
    reply = handle_command(deps, "what is this?", [photo], on_speech=heard.append)
    assert heard[0] == "Heads up: return the shoes by Friday."
    assert reply.speech == f"Heads up: return the shoes by Friday. {ANSWER.speech}"
    assert leftover(reply.speech, heard) == ""


# --- the API -------------------------------------------------------------------------------


@pytest.fixture
def api(deps) -> TestClient:
    return TestClient(create_app(deps, FakeVoice()))


def test_stream_sends_each_sentence_with_its_audio_then_the_reply(api, fake, photo, deps):
    fake.answers = [ANSWER]
    r = api.post(
        "/v1/command/stream",
        headers=AUTH,
        data={"transcript": "what is this?", "audio": "true", "id": "stream-001"},
        files={"images": ("p.jpg", photo, "image/jpeg")},
    )
    assert r.status_code == 200
    got = events(r)
    assert [e["event"] for e in got] == ["sentence", "sentence", "done"]
    assert [e["text"] for e in got[:2]] == [
        "That's a monstera.",
        "It needs watering about once a week.",
    ]
    assert all(e["audio"]["format"] == "wav" and e["audio"]["base64"] for e in got[:2])
    reply = got[2]["reply"]
    assert reply["speech"] == ANSWER.speech and reply["data"]["mode"] == "ask"
    timings = reply["data"]["timings"]
    assert timings["tts_first"] <= timings["tts_done"]
    # The speech stages are stored with the command, for the Speed page.
    row = deps.conn.execute("SELECT data_json FROM captures WHERE id = 'stream-001'").fetchone()
    assert "tts_first" in json.loads(row["data_json"])["timings"]


def test_stream_speaks_a_reply_that_did_not_stream(api, fake):
    got = events(
        api.post(
            "/v1/command/stream",
            headers=AUTH,
            data={"transcript": "add milk to my shopping list", "audio": "true"},
        )
    )
    assert [e["event"] for e in got] == ["sentence", "done"]
    assert got[0]["text"] == got[1]["reply"]["speech"]
    assert fake.calls == []


def test_stream_without_audio_and_a_retry_with_the_same_id(api, fake, photo):
    fake.answers = [ANSWER]
    form = {"transcript": "what is this?", "id": "stream-002"}
    first = events(api.post("/v1/command/stream", headers=AUTH, data=form))
    assert first[0]["audio"] is None
    # The retry runs nothing again (the fake has no second answer) and says the stored reply.
    again = events(api.post("/v1/command/stream", headers=AUTH, data=form))
    assert again[-1]["reply"]["data"]["replayed"] is True
    assert " ".join(e["text"] for e in again[:-1]) == ANSWER.speech


def test_stream_reports_a_failed_model_call_as_a_spoken_reply(api, fake):
    from sidekick.claude_client import ClaudeError

    fake.answers = [ClaudeError("Claude is rate limiting me. Try again in a minute.")]
    got = events(
        api.post(
            "/v1/command/stream", headers=AUTH, data={"transcript": "what colour is that sign?"}
        )
    )
    assert got[-1]["event"] == "done"
    assert " ".join(e["text"] for e in got[:-1]) == (
        "Claude is rate limiting me. Try again in a minute."
    )


def test_stream_checks_the_request_like_the_plain_endpoint(api):
    assert api.post("/v1/command/stream", data={"transcript": "hi there"}).status_code == 401
    assert api.post("/v1/command/stream", headers=AUTH, data={}).status_code == 422
    bad = api.post("/v1/command/stream", headers=AUTH, data={"transcript": "hi", "id": "x"})
    assert bad.status_code == 422


def test_plain_endpoint_records_timings_too(api, fake, photo):
    fake.answers = [ANSWER]
    r = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "what is this?", "audio": "true"},
        files={"images": ("p.jpg", photo, "image/jpeg")},
    ).json()
    assert {"routed", "model_done", "stored", "tts_done"} <= set(r["data"]["timings"])


def test_stream_lines_carry_the_server_time_so_far(api, fake, photo, deps):
    fake.answers = [ANSWER]
    got = events(
        api.post(
            "/v1/command/stream",
            headers=AUTH,
            data={"transcript": "what is this?", "audio": "true", "id": "srvms-0001"},
            files={"images": ("p.jpg", photo, "image/jpeg")},
        )
    )
    sentences = [e for e in got if e["event"] == "sentence"]
    assert set(sentences[0]) == {"event", "index", "text", "audio", "server_ms", "server_split"}
    ms = [e["server_ms"] for e in sentences] + [got[-1]["server_ms"]]
    assert all(isinstance(m, int) and m >= 0 for m in ms)
    assert ms == sorted(ms)
    # The server time is sent, not stored with the command.
    stored = deps.conn.execute("SELECT data_json FROM captures WHERE id = 'srvms-0001'").fetchone()
    assert "server_ms" not in json.loads(stored["data_json"])


def test_plain_reply_carries_the_server_time_next_to_the_timings(api, fake, photo):
    fake.answers = [ANSWER]
    r = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "what is this?", "audio": "true"},
        files={"images": ("p.jpg", photo, "image/jpeg")},
    ).json()
    server_ms = r["data"]["server_ms"]
    assert isinstance(server_ms, int) and server_ms >= r["data"]["timings"]["tts_done"]


def test_speed_page_shows_backend_and_phone_stages(api, fake, photo, deps):
    fake.answers = [ANSWER]
    api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "what is this?", "id": "speed-0001"},
        files={"images": ("p.jpg", photo, "image/jpeg")},
    )
    stages = [("release", 900), ("photo", 1400), ("first_audio", 2300)]
    entries = [
        {"source": "timing", "event": stage, "message": "speed-0001", "data": {"ms": str(ms)}}
        for stage, ms in stages
    ]
    assert api.post("/v1/logs", headers=AUTH, json={"entries": entries}).status_code == 200
    from sidekick.dashboard import speed_report

    report = speed_report(deps.conn)
    assert report["commands"][0]["phone"] == {"release": 900, "photo": 1400, "first_audio": 2300}
    assert report["phone_medians"]["first_audio"] == 2300
    assert report["medians"]["model_done"] is not None
    api.post("/login", data={"token": "test-token"})
    page = api.get("/speed")
    assert page.status_code == 200 and "2300" in page.text and "what is this?" in page.text


# --- photo rules for the phone -------------------------------------------------------------


@pytest.mark.parametrize(
    ("said", "photo"),
    [
        ("what is this?", True),
        ("what does that sign say?", True),
        ("log this receipt", True),
        ("inventory the fridge", True),
        ("check my plant", True),
        ("remember my keys are here", True),
        ("trivia about this", True),
        ("how many calories are in a banana?", False),
        ("where are my keys?", False),
        ("what did I miss?", False),
        ("show me my shopping list", False),
        ("add milk to my shopping list", False),
        ("save that", False),
        ("forget that", False),
        ("I watered the fern", False),
        ("quiz me on accounting", False),
        ("what's the score", False),
        ("remember that the wifi code is on the fridge", False),
    ],
)
def test_the_phone_can_tell_whether_a_command_needs_a_photo(said, photo):
    assert needs_photo(said) is photo


def test_photo_rules_follow_the_router_and_work_in_the_phones_regex_engine():
    table = photo_rules()
    # Same rules, same order, as the keyword router.
    for phrase in ["log this receipt", "where are my keys?", "show me the time", "save that"]:
        first = next(r for r in table["rules"] if re.search(r["pattern"], phrase, re.IGNORECASE))
        assert first["mode"] == match_keywords(phrase)
    # The phone uses NSRegularExpression, which has no named groups in Python's syntax,
    # no conditionals and no possessive tricks that differ. Keep the patterns plain.
    patterns = [r["pattern"] for r in table["rules"]] + [VISUAL]
    patterns += [p for r in table["rules"] for p in r["no_photo"]]
    for pattern in patterns:
        assert "(?P" not in pattern and "(?(" not in pattern and "\\Z" not in pattern, pattern


def test_router_rules_endpoint(api):
    assert api.get("/v1/router").status_code == 401
    table = api.get("/v1/router", headers=AUTH).json()
    assert table["visual"] == VISUAL and len(table["rules"]) > 10


def test_latency_check_times_both_ways_without_touching_real_data(settings, fake, photo):
    from sidekick.evals import run_latency_eval
    from sidekick.modes import MODES
    from sidekick.router import intent_schema

    def answer(call):
        if call.schema is AskAnswer:
            return ANSWER
        return intent_schema(MODES)(mode="ask")

    fake.responder = answer
    voice = FakeVoice()
    results = run_latency_eval(settings, fake, voice, photo, runs=2)
    assert len(results["before"]) == len(results["after"]) == 2
    for run in results["before"] + results["after"]:
        assert run.route_ms <= run.first_text_ms <= run.first_audio_ms <= run.done_ms
    # Before: a routing call and the answer, then the whole speech at once.
    # After: one call, and the first sentence spoken on its own.
    assert len(fake.calls) == 2 * 2 + 2 * 1
    assert voice.spoken.count((ANSWER.speech, None)) == 2
    assert voice.spoken.count(("That's a monstera.", None)) == 2
    assert not settings.data_dir.exists()


def test_the_quick_question_shortcut_stands_aside_for_other_modes_words(deps, fake, photo):
    """Found by the routing check: "what do other shops charge for this" is a price check, but
    the shortcut sent it to ask because it has a question word and "this"."""
    from sidekick import router

    assert router.quick_ask("what is this?")
    assert router.quick_ask("what does that sign say")
    for question in (
        "what do other shops charge for this",
        "how much does this cost elsewhere",
        "where did I put that",
        "what plant is this",
    ):
        assert not router.quick_ask(question), question
    # With the shortcut aside, the routing model is asked, as before the shortcut existed.
    from .test_core import intent

    fake.answers = [intent("compare")]
    assert router.route("what do other shops charge for this", deps.claude) == "compare"
    assert len(fake.calls) == 1
