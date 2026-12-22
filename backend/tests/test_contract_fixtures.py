"""The contract between the PC and the phone: one example of every main message, kept in
`fixtures/contract` at the repo root and read by the tests on both sides.

PC to phone (command replies, the reply stream, the controls, the photo rules): each test here
makes the message with the real API, with FakeClaude and a fake voice so it costs nothing, and
compares it with the committed example. If they differ, the example is rewritten and the test
fails. Commit the rewritten file: the iOS unit tests (ios/SidekickTests/ContractTests.swift)
decode the same file with the app's own types and fail if the PC sends a field the app does
not read, or the app reads one the PC does not send. So a field renamed on one side fails a
test on the other.

Phone to PC (the log upload): `logs_upload.json` is written by hand. It is posted to the real
endpoint here, and the iOS tests check that the app sends exactly that.

Values that differ from run to run (times, milliseconds, costs) are replaced by fixed ones.
"""

from __future__ import annotations

import io
import json
import re
import wave
from dataclasses import replace
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from sidekick import phone_test
from sidekick.app import LogEntry, create_app
from sidekick.claude_client import Claude
from sidekick.modes.ask import AskAnswer
from sidekick.modes.find import Spot
from sidekick.modes.games import GameTurn
from sidekick.modes.glance import GlanceAnswer, ModelCard
from sidekick.modes.translate import SpokenTranslation
from sidekick.pipeline import Deps
from sidekick.voice import FakeVoice

from .test_receipt import receipt

REPO = Path(__file__).resolve().parents[2]
CONTRACT = REPO / "fixtures" / "contract"
IOS_TESTS = REPO / "ios" / "SidekickTests" / "ContractTests.swift"
from sidekick.modes import MODES as ALL_MODES  # noqa: E402
from sidekick.router import photo_rules  # noqa: E402

AUTH = {"Authorization": "Bearer test-token"}
# The time on the phone when the command was given, as the app sends it.
WHEN = "2026-12-18T15:00:00Z"

# Every file in the folder. A new message gets a line here, a test below and an iOS test.
MADE_HERE = (
    "command_reply_receipt.json",
    "command_reply_replayed.json",
    "command_reply_game.json",
    "command_reply_game_ended.json",
    "command_reply_ignored.json",
    "command_reply_forget.json",
    "command_reply_glance.json",
    "command_reply_find.json",
    "command_stream.ndjson",
    "command_stream_translate.ndjson",
    "command_stream_error.ndjson",
    "command_stream_deep.ndjson",
    "controls.json",
    "router_rules.json",
    "brief_morning.json",
    "brain_reminders.json",
    "triggers.json",
    "review_due.json",
    "review_asked.json",
    "phone_test.json",
    "think_hard.json",
    "command_reply_note_already.json",
    "command_reply_coach.json",
    "coach_sticker_reply.json",
    "command_reply_heard.json",
    "command_reply_heard_ask.json",
    "vocabulary.json",
)
WRITTEN_BY_HAND = ("logs_upload.json", "phone_test_result.json")

ISO_TIME = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)?")
CLOCK = re.compile(r"\d{1,2}:\d\d [AP]M")
FIXED_TIME = "2026-12-18T15:00:00+00:00"


class ShortVoice(FakeVoice):
    """Four samples of silence, so the audio in an example is one short line."""

    def speak(self, text: str, voice: str | None = None) -> bytes:
        self.spoken.append((text, voice))
        buf = io.BytesIO()
        with wave.open(buf, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(24000)
            w.writeframes(b"\x00\x00" * 4)
        return buf.getvalue()


def steady(value, key: str = ""):
    """`value` with everything that differs from run to run replaced by a fixed value: times,
    milliseconds and costs. The kind of value is checked first, so a number that turns into
    text still changes the example."""
    if isinstance(value, dict):
        if key in ("timings", "server_split"):
            assert all(type(ms) is int for ms in value.values()), (key, value)
            # By name, not in the order they happened: when a reply is streamed, the voice's
            # stages and the model's are marked by two threads.
            return {stage: 10 * i for i, stage in enumerate(sorted(value))}
        return {k: steady(v, k) for k, v in value.items()}
    if isinstance(value, list):
        return [steady(v, key) for v in value]
    if key == "server_ms":
        assert type(value) is int, value
        return 120
    if key in ("cost_usd", "spent_usd"):
        assert type(value) in (int, float), (key, value)
        # A free command stays at 0. The month's total is always replaced: it would differ
        # for two commands either side of midnight on the 1st.
        return 0.0042 if value or key == "spent_usd" else value
    if isinstance(value, str):
        value = CLOCK.sub("10:00 AM", ISO_TIME.sub(FIXED_TIME, value))
        return value.replace("yesterday at 10:00 AM", "today at 10:00 AM")
    return value


def check(name: str, made) -> None:
    """Compare what the backend sends now with the committed example. If they differ, write
    the new example and fail, so the change is seen, committed and run past the iOS tests."""
    assert name in MADE_HERE, f"add {name} to MADE_HERE"
    made = steady(made)
    if name.endswith(".ndjson"):
        for event in made:
            if event.get("event") == "sentence":
                # Which of the three parts a sentence line carries depends on what had happened
                # when it went out. For a sentence said before the model (the deep tier's
                # opening) that differs from run to run: the line can leave the PC before or
                # after the model's first words are marked. The phone reads a map of whatever
                # parts there are, so the example always shows all three.
                event["server_split"] = {"model": 0, "route": 10, "voice": 20}
        # One event on each line, as on the wire.
        text = "".join(json.dumps(e, sort_keys=True, ensure_ascii=False) + "\n" for e in made)
    else:
        text = json.dumps(made, indent=2, sort_keys=True, ensure_ascii=False) + "\n"
    path = CONTRACT / name
    if path.is_file() and path.read_text(encoding="utf-8") == text:
        return
    CONTRACT.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")
    shown = path.relative_to(REPO).as_posix()
    pytest.fail(
        f"The app-PC contract changed: what the backend sends no longer matched {shown}, so "
        "the file has been rewritten. If the change is meant, commit the file with the backend "
        "change and let the iOS tests run: ContractTests.swift decodes it with the app's own "
        f"types. If it is not meant, fix the backend and restore the file (git checkout {shown})."
    )


@pytest.fixture
def api(deps) -> TestClient:
    return TestClient(create_app(deps, ShortVoice()))


def send(api: TestClient, transcript: str, command_id: str, photo: bytes | None = None, **form):
    """One command, with the form fields the app sends."""
    r = api.post(
        "/v1/command",
        headers=AUTH,
        data={"id": command_id, "transcript": transcript, "time": WHEN, "audio": "true", **form},
        files={"images": ("photo.jpg", photo, "image/jpeg")} if photo else None,
    )
    assert r.status_code == 200, r.text
    return r.json()


def stream(api: TestClient, transcript: str, command_id: str, photo: bytes | None = None):
    """The same command on the streaming route: the events, one for each line."""
    r = api.post(
        "/v1/command/stream",
        headers=AUTH,
        data={"id": command_id, "transcript": transcript, "time": WHEN, "audio": "true"},
        files={"images": ("photo.jpg", photo, "image/jpeg")} if photo else None,
    )
    assert r.status_code == 200, r.text
    assert r.headers["content-type"].startswith("application/x-ndjson")
    return [json.loads(line) for line in r.text.splitlines() if line]


def trivia() -> GameTurn:
    return GameTurn(
        speech="First question: what is the capital of France?",
        answered_correctly=None,
        game_over=False,
        secret=None,
    )


# --- command replies (POST /v1/command) ---------------------------------------------------------


def test_a_receipt_reply_with_audio_cost_and_budget(api, fake, photo):
    fake.answers = [receipt()]
    reply = send(api, "log this receipt", "contract-receipt-0001", photo)
    assert reply["audio"] and reply["data"]["saved"] is True
    check("command_reply_receipt.json", reply)


def test_a_reply_sent_again_for_the_same_id(api, fake, photo):
    fake.answers = [receipt()]
    send(api, "log this receipt", "contract-receipt-0002", photo)
    again = send(api, "log this receipt", "contract-receipt-0002", photo)
    assert again["data"]["replayed"] is True and len(fake.calls) == 1
    check("command_reply_replayed.json", again)


def test_a_game_reply_that_waits_for_an_answer(api, fake):
    fake.answers = [trivia()]
    reply = send(api, "let's play trivia", "contract-game-0001")
    assert reply["data"]["awaiting_reply"] is True
    check("command_reply_game.json", reply)


def test_a_reply_that_ended_a_game(api, fake):
    fake.answers = [trivia()]
    send(api, "let's play trivia", "contract-game-0002")
    reply = send(api, "I left my keys on the desk", "contract-game-0003")
    assert reply["data"]["game_ended"] is True and reply["speech"].startswith("Game ended.")
    check("command_reply_game_ended.json", reply)


def test_the_reply_to_a_fragment_that_was_ignored(api, fake):
    reply = send(api, "Or", "contract-ignored-0001", heard="true")
    assert reply["data"]["ignored"] is True and reply["audio"] is None and fake.calls == []
    check("command_reply_ignored.json", reply)


def test_a_forget_reply_names_what_was_deleted(api, fake):
    send(api, "remember my passport is in the desk drawer", "contract-spot-0001")
    reply = send(api, "forget that", "contract-forget-0001")
    assert reply["data"]["forgot_id"] == "contract-spot-0001"
    check("command_reply_forget.json", reply)


def test_a_glance_reply_with_cards(api, fake):
    fake.answers = [
        GlanceAnswer(
            speech="Here's the knot.",
            cards=[
                ModelCard(
                    type="list",
                    title="Bowline",
                    body="Four steps",
                    items=["Make a loop", "Up through", "Round the back", "Back down"],
                    query=None,
                    seconds=None,
                ),
                ModelCard(
                    type="map",
                    title="Harbour chandlery",
                    body=None,
                    items=[],
                    query="chandlery near the harbour",
                    seconds=None,
                ),
                ModelCard(
                    type="timer", title="Practice", body=None, items=[], query=None, seconds=120
                ),
            ],
        )
    ]
    reply = send(api, "show me how to tie a bowline", "contract-glance-0001")
    assert [c["type"] for c in reply["data"]["cards"]] == ["list", "map", "timer"]
    check("command_reply_glance.json", reply)


def test_a_where_is_reply_that_points_at_a_photo(api, fake, photo):
    fake.answers = [Spot(place="on the hall table")]
    send(api, "remember my keys are here", "contract-spot-0002", photo)
    reply = send(api, "where are my keys?", "contract-find-0001")
    assert reply["data"]["photo_capture_id"] == "contract-spot-0002"
    check("command_reply_find.json", reply)


# --- the reply stream (POST /v1/command/stream) -------------------------------------------------


def test_a_streamed_reply_sentence_by_sentence(api, fake, photo):
    fake.answers = [
        AskAnswer(
            speech="That's a monstera. It needs watering about once a week.",
            full="A monstera deliciosa, often called a Swiss cheese plant. Water weekly.",
        )
    ]
    events = stream(api, "what is this?", "contract-stream-0001", photo)
    assert [e["event"] for e in events] == ["sentence", "sentence", "done"]
    assert all(e["audio"] for e in events[:2])
    check("command_stream.ndjson", events)


def test_a_streamed_translation_names_its_language(deps, fake):
    settings = replace(deps.settings, translator=True)
    on = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    fake.answers = [
        SpokenTranslation(
            translation="¿Dónde está la estación?",
            language="Spanish",
            language_code="es-ES",
            pronunciation=None,
            back="Where is the station?",
        )
    ]
    events = stream(
        TestClient(create_app(on, ShortVoice())),
        "how do you say where is the station in Spanish",
        "contract-stream-0002",
    )
    assert [e["event"] for e in events] == ["sentence", "done"]
    assert events[0]["lang"] == "es-ES" and events[0]["audio"] is None
    check("command_stream_translate.ndjson", events)


def test_a_streamed_deep_answer_opens_with_a_warning_that_it_takes_a_bit(deps, fake):
    """ "Think hard" (Brain 2.0, the deep tier): the first line is said before the deep model is
    asked; then what it is working on; the answer's sentences follow, and the route names the
    deep step."""
    settings = replace(deps.settings, deep=True)
    on = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    fake.titles = ("Comparing the monthly payments",)
    fake.answers = [
        AskAnswer(
            speech="Below. The payment is about 365 dollars.",
            full="Below $370: the payment on $12,000 at 6% over 36 months is about $365.06.",
        )
    ]
    events = stream(
        TestClient(create_app(on, ShortVoice())),
        "think hard about whether the payment is above 370 dollars",
        "contract-stream-0004",
    )
    kinds = [e["event"] for e in events]
    assert kinds == ["sentence", "title", "sentence", "sentence", "done"]
    # Shown, never spoken or kept: the title has no audio and isn't in the reply.
    assert events[1] == {"event": "title", "text": "Comparing the monthly payments"}
    assert "Comparing" not in str(events[-1])
    assert events[0]["text"] == "Thinking hard, this takes a bit."
    assert events[-1]["reply"]["data"]["route"]["step"] == "deep"
    check("command_stream_deep.ndjson", events)


def _deep_api(deps, fake) -> TestClient:
    settings = replace(deps.settings, deep=True)
    on = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    return TestClient(create_app(on, ShortVoice()))


def test_a_reply_to_a_misheard_command_says_what_was_heard(deps, fake):
    """Autocorrect: "thank card" was put right to "think hard" before routing, and the
    command said again a moment later with a word changed corrects the one before."""
    api = _deep_api(deps, fake)
    fake.answers = [AskAnswer(speech="Probably not.", full="Probably not.")]
    send(api, "think hard about the least", "contract-heard-0001", heard="true")
    fake.answers = [AskAnswer(speech="Probably.", full="Probably.")]
    reply = send(api, "Thank card about the lease", "contract-heard-0002", heard="true")
    assert reply["data"]["heard"] == {"said": "Thank card", "meant": "think hard", "how": "rule"}
    assert reply["data"]["corrects"] == "contract-heard-0001"
    check("command_reply_heard.json", reply)


def test_a_costly_guess_is_asked_about_first(deps, fake):
    api = _deep_api(deps, fake)
    fake.answers = [AskAnswer(speech="Probably not.", full="Probably not.")]
    send(api, "think hard about whether to refinance", "contract-heard-0004", heard="true")
    reply = send(api, "bank card about the lease", "contract-heard-0005", heard="true")
    assert reply["data"]["asking"] is True and reply["speech"] == "Think hard about the lease?"
    check("command_reply_heard_ask.json", reply)


def test_the_words_the_recogniser_is_told_to_expect(deps):
    """GET /v1/vocabulary: command phrases, puzzle words and the Brain's names."""
    deps.conn.execute(
        "INSERT INTO reminders (source, kind, text, created_at, who) VALUES (?,?,?,?,?)",
        ("promise", "promise", "Send the lab report", FIXED_TIME, "Priya"),
    )
    deps.conn.commit()
    api = TestClient(create_app(deps, ShortVoice()))
    words = api.get("/v1/vocabulary", headers=AUTH).json()
    assert words["names"] == ["Priya"] and "save that" in words["phrases"]
    check("vocabulary.json", words)


def test_a_stream_that_fails_ends_with_an_error_line(api, fake):
    # Anything but a ClaudeError (those are spoken as a reply) ends the stream this way.
    fake.answers = [RuntimeError("The model client stopped unexpectedly.")]
    events = stream(api, "what colour is that sign?", "contract-stream-0003")
    assert [e["event"] for e in events] == ["error"]
    check("command_stream_error.ndjson", events)


# --- controls and photo rules -------------------------------------------------------------------


def test_the_controls_with_a_saved_mapping_and_the_tuning(api):
    # Saved once first, so the mapping has a time and one binding of every kind of value.
    custom = {"on": True, "action": "say", "text": "what am I looking at", "photo": True}
    saved = api.put(
        "/v1/controls",
        headers=AUTH,
        json={"hold_seconds": 0.6, "bindings": {"finger_2": {"idle": custom}}},
    )
    assert saved.status_code == 200, saved.text
    bundle = api.get("/v1/controls", headers=AUTH).json()
    assert bundle["mapping"]["updated_at"] and bundle["tuning"]["short_commands"]
    check("controls.json", bundle)


def test_the_triggers_the_phone_watches_for(deps):
    """GET /v1/triggers (Brain 2.0): a place and a thing. A person trigger is not in it: it
    waits on the PC for "I'm with Jake"."""
    deps.settings = replace(deps.settings, triggers=True)
    on = Deps(settings=deps.settings, conn=deps.conn, claude=deps.claude)
    api = TestClient(create_app(on, ShortVoice()))
    send(api, "next time I'm at Costco, remind me to buy batteries", "contract-trigger-0001")
    send(api, "next time I see a bicycle, remind me to pump the tires", "contract-trigger-0002")
    send(api, "next time I'm with Jake, remind me to ask about the trip", "contract-trigger-0003")
    body = api.get("/v1/triggers", headers=AUTH).json()
    assert [t["kind"] for t in body["triggers"]] == ["place", "object"]
    check("triggers.json", body)
    listed = api.get("/v1/brain/reminders", headers=AUTH).json()["open"]
    assert [r["trigger"] for r in listed] == [
        "Next time at Costco",
        "Next time you see a bicycle",
        "Next time with Jake",
    ]


def test_the_quiz_that_is_due_for_review(deps, monkeypatch):
    """GET /v1/review/due (Brain 2.0, spaced review): one quiz is due and it is handed out
    (`waiting` counts every quiz that is due, the one handed out included). "Saved on Tuesday"
    is worked out from the PC's clock, so the note's time and the clock are both fixed before
    the example is compared."""
    from datetime import UTC, datetime

    from sidekick import review
    from sidekick.review import Quiz

    deps.settings = replace(deps.settings, review=True)
    on = Deps(
        settings=deps.settings,
        conn=deps.conn,
        claude=Claude(deps.claude.backend, deps.settings, deps.conn),
    )
    api = TestClient(create_app(on, ShortVoice()))
    on.claude.backend.answers = [
        Quiz(question="What's the wifi password at the cabin?", answer="trout42")
    ]
    kept = send(
        api,
        "keep in mind that the wifi password at the cabin is trout42",
        "contract-review-0001",
    )
    assert kept["data"]["marked"] is True and kept["speech"].startswith("Kept. I'll quiz you")
    # Saved at noon on Tuesday the 15th where the PC is (so it is Tuesday in every time zone),
    # due since the 16th, and asked for on Friday the 18th.
    tuesday = (
        datetime(2026, 12, 15, 12, 0).astimezone().astimezone(UTC).isoformat(timespec="seconds")
    )
    deps.conn.execute(
        "UPDATE captures SET created_at = ? WHERE id = ?", (tuesday, "contract-review-0001")
    )
    deps.conn.execute("UPDATE reviews SET due_at = '2026-12-16T00:00:00+00:00'")
    deps.conn.commit()
    fixed = datetime(2026, 12, 18, 7, 30).astimezone()
    real = review.due
    monkeypatch.setattr(review, "due", lambda conn, settings, now=None: real(conn, settings, fixed))
    body = api.get("/v1/review/due", headers=AUTH).json()
    assert body["quiz"]["saved"] == "on Tuesday" and body["waiting"] == 1
    check("review_due.json", body)
    # The phone said it aloud: the quiz moves on to its second interval.
    asked = api.post(f"/v1/review/{body['quiz']['id']}/asked", headers=AUTH).json()
    assert asked == {"ok": True, "next": "in 3 days"}
    check("review_asked.json", asked)


def test_the_morning_brief_with_something_due_and_something_next(deps, monkeypatch):
    """GET /v1/brief/morning (Brain 2.0). The date is the PC's, so the clock is fixed before
    the example is compared."""
    from datetime import datetime

    from sidekick import morning_brief

    deps.settings = replace(deps.settings, morning_brief=True)
    for text, due in (("Water the fern", "2026-12-18"), ("Renew the passport", "2026-12-21")):
        deps.conn.execute(
            "INSERT INTO reminders (source, kind, text, due, created_at)"
            " VALUES ('me', 'reminder', ?, ?, ?)",
            (text, due, FIXED_TIME),
        )
    deps.conn.commit()
    fixed = datetime(2026, 12, 18, 7, 30).astimezone()
    real = morning_brief.brief
    monkeypatch.setattr(
        morning_brief, "brief", lambda conn, settings, now=None: real(conn, settings, fixed)
    )
    api = TestClient(create_app(deps, ShortVoice()))
    body = api.get("/v1/brief/morning", headers=AUTH).json()
    assert body["speech"].startswith(
        "Good morning. It's Friday, December 18. Today: water the fern."
    )
    check("brief_morning.json", body)


def test_the_reminders_list_with_a_promise_and_a_reminder_of_my_own(deps):
    """GET /v1/brain/reminders with a promise the commitment catcher caught (Brain 2.0) next to
    an ordinary reminder, each with its story. Neither has a due date, so the example does not
    change with the day it is made on."""
    from sidekick import promises
    from sidekick.promises import Promise, Promises

    deps.settings = replace(deps.settings, promises=True, stories=True)
    on = Deps(
        settings=deps.settings,
        conn=deps.conn,
        claude=Claude(deps.claude.backend, deps.settings, deps.conn),
    )
    api = TestClient(create_app(on, ShortVoice()))
    send(api, "remind me about the dentist form", "contract-reminder-0001")
    on.claude.backend.answers = [
        Promises(
            items=[Promise(mine=True, who="Priya", what="Send the lab report", by=None, done=False)]
        )
    ]
    send(
        api,
        "save that",
        "contract-promise-0001",
        buffer="[10:00:00] Speaker 1: I told Priya I'd send her the lab report.",
    )
    assert promises.open_promises(deps.conn)
    # And one the nightly review found: a short title, with its reason in `why`.
    from sidekick.brain_job import BrainFindings, Finding, store_findings

    store_findings(
        deps.conn,
        BrainFindings(
            items=[
                Finding(
                    kind="follow_up",
                    text="Save a spot for your passport",
                    why="You mentioned the top drawer.",
                    due=None,
                    capture_ids=[],
                )
            ]
        ),
    )
    body = api.get("/v1/brain/reminders", headers=AUTH).json()
    assert [r["promise"] for r in body["open"]] == [False, True, False]
    assert body["open"][1]["who"] == "Priya"
    assert body["open"][1]["story"].startswith("You said that ")
    assert body["open"][2]["why"] == "You mentioned the top drawer."
    check("brain_reminders.json", body)


def test_a_save_that_whose_promise_is_already_listed(deps):
    """Dec 19 phone test: saving words that hold a promise already on the list said only
    "Saved."; now it says "Already noted: …" with the list's words, and adds nothing."""
    from sidekick.promises import Promise, Promises

    deps.settings = replace(deps.settings, promises=True)
    on = Deps(
        settings=deps.settings,
        conn=deps.conn,
        claude=Claude(deps.claude.backend, deps.settings, deps.conn),
    )
    api = TestClient(create_app(on, ShortVoice()))
    lab = Promise(mine=True, who="Priya", what="Send the lab report", by=None, done=False)
    heard = "[10:00:00] Speaker 1: I'll send Priya the lab report."
    on.claude.backend.answers = [Promises(items=[lab]), Promises(items=[lab])]
    send(api, "save that", "contract-already-0001", buffer=heard)
    reply = send(api, "save that", "contract-already-0002", buffer=heard)
    assert reply["speech"] == "Saved. Already noted: Send the lab report (Priya)."
    assert reply["data"]["already"] == ["Send the lab report (Priya)"]
    check("command_reply_note_already.json", reply)


def test_the_photo_rules_with_one_kept_and_one_expiring_mode(api):
    table = api.get("/v1/router", headers=AUTH).json()
    # Two rules stand for the list (a mode that saves, and one that needs an answer now), so
    # the example changes when a field does and not with every new keyword.
    picked = [next(r for r in table["rules"] if r["mode"] == mode) for mode in ("receipt", "games")]
    # The deep tier's rule too (its switch is off here, so it is taken from the full list): its
    # `no_photo` is a lookahead, which the phone's regex engine must take as this one does.
    picked += [r for r in photo_rules(ALL_MODES)["rules"] if r["mode"] == "deep"]
    check("router_rules.json", {**table, "rules": picked})


# --- phone to PC: the log upload (POST /v1/logs) ------------------------------------------------


def test_the_log_upload_example_is_accepted_and_stored_as_sent(api, deps):
    batch = json.loads((CONTRACT / "logs_upload.json").read_text(encoding="utf-8"))
    assert set(batch) == {"entries"}
    for entry in batch["entries"]:
        # Exactly the fields the backend has: one more or one fewer on either side fails here
        # or in the iOS test, which compares the app's own upload with this file.
        assert set(entry) == set(LogEntry.model_fields), entry
    r = api.post("/v1/logs", headers=AUTH, json=batch)
    assert r.status_code == 200, r.text
    assert r.json() == {"stored": len(batch["entries"])}
    rows = deps.conn.execute(
        "SELECT ts, level, source, event, message, data_json FROM logs ORDER BY id"
    ).fetchall()
    stored = [{**dict(row), "data": json.loads(row["data_json"])} for row in rows]
    for row in stored:
        del row["data_json"]
    assert stored == batch["entries"]


# --- the folder ---------------------------------------------------------------------------------


def test_every_example_is_checked_here_and_decoded_by_the_ios_tests():
    names = {p.name for p in CONTRACT.iterdir()}
    assert names == set(MADE_HERE) | set(WRITTEN_BY_HAND)
    swift = IOS_TESTS.read_text(encoding="utf-8")
    missing = sorted(name for name in names if f'"{name}"' not in swift)
    assert not missing, f"ContractTests.swift does not read {missing}"


def test_the_phone_test_steps(deps, tmp_path, monkeypatch):
    """GET /v1/phone-test (Round B.3): the current round's steps for Status > Phone test."""
    steps = tmp_path / "PHONE_TEST.md"
    steps.write_text(
        '# Phone test: Round B.3\n\n1. Say "save that" twice.\n2. Ask with the PC off.\n',
        encoding="utf-8",
    )
    monkeypatch.setattr(phone_test, "STEPS_FILE", steps)
    api = TestClient(create_app(deps, ShortVoice()))
    body = api.get("/v1/phone-test", headers=AUTH).json()
    assert [s["n"] for s in body["steps"]] == [1, 2]
    check("phone_test.json", body)


def test_a_phone_test_answer_is_read_back_by_the_report(deps, tmp_path):
    """The data of the app's "phone_test"/"result" log line (written by hand; the iOS test
    checks PhoneTest.logData makes exactly this), as `report --test` reads it."""
    from datetime import UTC, datetime, timedelta

    data = json.loads((CONTRACT / "phone_test_result.json").read_text(encoding="utf-8"))
    steps = tmp_path / "PHONE_TEST.md"
    steps.write_text("# Phone test: Round B.3\n\n1. One.\n2. Two.\n", encoding="utf-8")
    now = datetime.now(UTC)
    deps.conn.execute(
        "INSERT INTO logs (received_at, ts, level, source, event, message, data_json) "
        "VALUES (?,?,?,?,?,?,?)",
        (
            now.isoformat(timespec="seconds"),
            None,
            "info",
            "phone_test",
            "result",
            "",
            json.dumps(data),
        ),
    )
    lines = phone_test.results(
        deps.conn, now - timedelta(minutes=1), now + timedelta(minutes=1), steps
    )
    assert lines[2].startswith(" 2. FAIL") and lines[2].endswith("(said it once)")


def test_a_resent_phone_test_answer_is_stored_once(deps, tmp_path, monkeypatch):
    """Dec 19 phone test: step 2's queued Pass arrived three times (a send that timed out on
    the phone after it had arrived). The same tap is kept once; a note sent after the tap,
    as a newer answer, is what the report shows."""
    from datetime import UTC, datetime, timedelta

    steps = tmp_path / "PHONE_TEST.md"
    steps.write_text("# Phone test: Round C\n\n1. One.\n2. Two.\n", encoding="utf-8")
    monkeypatch.setattr(phone_test, "STEPS_FILE", steps)
    api = TestClient(create_app(deps, ShortVoice()))
    tap = {"round": "Round C", "step": "2", "result": "pass", "note": ""}
    line = {"ts": "2026-12-20T02:41:54Z", "level": "info", "source": "phone_test",
            "event": "result", "message": "", "data": tap}  # fmt: skip
    for _ in range(2):
        assert api.post("/v1/logs", json={"entries": [line]}, headers=AUTH).status_code == 200
    # Two copies in one batch (the review's catch) are one too.
    api.post("/v1/logs", json={"entries": [line, line]}, headers=AUTH)
    stored = deps.conn.execute("SELECT COUNT(*) FROM logs WHERE source = 'phone_test'")
    assert stored.fetchone()[0] == 1
    later = {**line, "ts": "2026-12-20T02:42:10Z", "data": {**tap, "note": "worked offline"}}
    api.post("/v1/logs", json={"entries": [later]}, headers=AUTH)
    now = datetime.now(UTC)
    lines = phone_test.results(deps.conn, now - timedelta(minutes=1), now + timedelta(minutes=1))
    assert lines[2].startswith(" 2. PASS") and lines[2].endswith("(worked offline)")


def test_the_think_hard_phrases_the_phone_must_read_as_the_pc_does():
    """The phone shows "thinking hard" on its lens from the command's words, with its own copy
    of the deep tier's rule (ThinkHard.swift); these phrases keep the two the same."""
    from sidekick.modes.deep import TRIGGERS

    def deep(text: str) -> bool:
        # As the router reads a mode's keywords (router.match_keywords), for the deep mode
        # alone: whether its switch is on is the PC's business, and the phone also checks it.
        return any(re.search(pattern, text, re.IGNORECASE) for pattern in TRIGGERS)

    phrases = [
        "Sidekick, think hard about whether I should refinance",
        "think really harder about this contract",
        "Thank hard about whether to buy it",
        "what do you think? thinking hard here",
        "I find these things hard",
        "what do you think about this",
        "things hard to say",
        # The Dec 19 phone test heard "think hard" as "thank card".
        "Thank card about whether to refinance",
        "think card",
        "Sidekick, think card: is this a fair price",
        "thank card for grandma",
        "I think card games are fun",
    ]
    check(
        "think_hard.json",
        [{"text": p, "deep": deep(p)} for p in phrases],
    )


def test_a_coach_reply_with_a_diagram_card(deps, fake, photo):
    """The Visual Coach (Round C): the diagram comes as an image card the phone loads like a
    photo, by its ID, and a coach reply opens Glance by itself."""
    from dataclasses import replace

    from sidekick.claude_client import Claude
    from sidekick.coach.cube import CubeFace
    from sidekick.pipeline import Deps

    settings = replace(deps.settings, coach=True)
    coach = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    api = TestClient(create_app(coach, ShortVoice()))
    fake.answers = [CubeFace(cube_in_view=True, stickers=["green"] * 9)]
    reply = send(api, "help me solve this cube", "contract-coach-0001", photo)
    assert reply["data"]["cards"][0]["capture_id"] == "diagram-contract-coach-0001"
    check("command_reply_coach.json", reply)


def test_a_cube_square_fixed_on_glance(deps, fake, photo, monkeypatch):
    """Round C fixes, item 3: a tap on Glance's "Fix colours" sends one square; the PC answers
    with the speech and the new cards (the cube's 54 colours on the image card)."""
    from dataclasses import replace

    from sidekick.claude_client import Claude
    from sidekick.coach import cube as cube_mod
    from sidekick.coach import cubemodel as cm
    from sidekick.coach.cube import CubeFace
    from sidekick.coach.draw import STANDARD
    from sidekick.pipeline import Deps

    settings = replace(deps.settings, coach=True)
    coach = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    api = TestClient(create_app(coach, ShortVoice()))
    state = cm.apply(cm.SOLVED, cm.scramble(20, seed=7))
    for n, (f, _) in enumerate(cube_mod.SCAN):
        faces = [STANDARD[s] for s in cm.face(state, f)]
        if f == "U":  # two squares misread, so one fix still leaves the count off
            faces[0] = "blue" if faces[0] != "blue" else "green"
            faces[2] = "blue" if faces[2] != "blue" else "green"
        fake.answers = [CubeFace(cube_in_view=True, stickers=faces)]
        send(api, "help me solve this cube" if n == 0 else "next face", f"contract-cube-{n}", photo)
    got = api.post(
        "/v1/coach/sticker", json={"index": 0, "colour": STANDARD[state[0]]}, headers=AUTH
    )
    assert got.status_code == 200, got.text
    reply = got.json()
    card = reply["cards"][0]
    assert len(card["stickers"]) == 54 and card["stickers"][0] == STANDARD[state[0]]
    card["capture_id"] = "diagram-fix-contract"  # a fresh id each time; fixed for the file
    check("coach_sticker_reply.json", reply)
    refused = api.post("/v1/coach/sticker", json={"index": 4, "colour": "red"}, headers=AUTH)
    assert refused.status_code == 409
