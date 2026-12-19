""" "Next time" triggers (Brain 2.0, feature 2): parsed by rules, watched for by the phone."""

from __future__ import annotations

from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from sidekick import triggers
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.modes import MODES, active
from sidekick.pipeline import Deps, handle_command
from sidekick.router import match_keywords

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, triggers=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def say(deps, words, n=[0]):  # noqa: B006 - a counter for unique ids
    n[0] += 1
    return handle_command(deps, words, [], command_id=f"trigger-test-{n[0]:04d}")


@pytest.mark.parametrize(
    ("said", "kind", "value", "what"),
    [
        ("next time I'm at Costco, remind me to buy batteries", "place", "Costco", "Buy batteries"),
        ("Remind me to buy batteries next time I'm at Costco.", "place", "Costco", "Buy batteries"),
        (
            "Sidekick, next time I am at the hardware store remind me to get picture hooks",
            "place",
            "hardware store",
            "Get picture hooks",
        ),
        (
            "next time I go to Trader Joe's, I need to return the lamp",
            "place",
            "Trader Joe's",
            "Return the lamp",
        ),
        (
            "when I'm back at the library remind me to renew my card",
            "place",
            "library",
            "Renew my card",
        ),
        (
            "next time I see a pharmacy, remind me to pick up the prescription",
            "object",
            "pharmacy",
            "Pick up the prescription",
        ),
        (
            "remind me to check the tire pressure next time I see a gas station",
            "object",
            "gas station",
            "Check the tire pressure",
        ),
        (
            "next time I'm with Jake, remind me to ask about the trip",
            "person",
            "Jake",
            "Ask about the trip",
        ),
        (
            "next time I see Priya remind me to give back her charger",
            "person",
            "Priya",
            "Give back her charger",
        ),
    ],
)
def test_the_rules_read_the_condition_and_the_thing(said, kind, value, what):
    assert triggers.parse(said) == triggers.Parsed(kind, value, what)


@pytest.mark.parametrize(
    ("said", "kind", "value", "what"),
    [
        # The review of 2026-12-18: forms the first rules lost or misread.
        ("next time I visit Costco remind me to buy batteries", "place", "Costco", "Buy batteries"),
        (
            "next time I'm shopping at Costco, remind me to buy batteries",
            "place",
            "Costco",
            "Buy batteries",
        ),
        ("remind me next time I'm at Costco to buy batteries", "place", "Costco", "Buy batteries"),
        ("remind me next time I go to Costco to buy batteries", "place", "Costco", "Buy batteries"),
        (
            "next time I talk to Jake, remind me to ask about the trip",
            "person",
            "Jake",
            "Ask about the trip",
        ),
        (
            "next time I'm with my brother, remind me to return his drill",
            "person",
            "brother",
            "Return his drill",
        ),
        (
            "next time I see Dr. Patel, remind me to ask about the results",
            "person",
            "Dr Patel",
            "Ask about the results",
        ),
        (
            "next time I'm at St. Mary's hospital, remind me to pay for parking",
            "place",
            "St Mary's hospital",
            "Pay for parking",
        ),
    ],
)
def test_more_ways_of_saying_it(said, kind, value, what):
    assert triggers.parse(said) == triggers.Parsed(kind, value, what)


@pytest.mark.parametrize(
    "said",
    [
        "next time I'm at Costco",
        "remind me to buy batteries",
        "next time, remind me to stretch",
        # No map knows where home is: an ordinary reminder instead.
        "next time I'm home remind me to water the plants",
        "next time I get to work, remind me to email Sam",
        "remind me when I'm at 50 percent battery",
        "forget the next time I'm at Costco reminder",
    ],
)
def test_a_command_with_no_condition_or_nothing_to_do_is_not_a_trigger(said):
    assert triggers.parse(said) is None


def test_it_is_off_until_its_switch_is_on(deps):
    assert "trigger" in MODES and "trigger" not in active(deps.settings)
    api = TestClient(create_app(deps))
    assert api.get("/v1/triggers", headers=AUTH).status_code == 404
    assert api.post("/v1/triggers/1/fired", headers=AUTH).status_code == 404
    # With the switch off the words stay an ordinary reminder.
    reply = say(deps, "next time I'm at Costco, remind me to buy batteries")
    assert reply.data["mode"] == "brain"


def test_its_phrases_win_over_remind_me_and_leave_the_rest_alone(on):
    modes = active(on.settings)
    for said in (
        "next time I'm at Costco, remind me to buy batteries",
        "Sidekick, remind me to buy batteries when I'm at Costco",
        "remind me next time I'm at Costco to buy batteries",
        "I'm with Jake",
        "Sidekick, I am with Priya.",
        "I'm with my brother",
        "I'm with Dr. Patel",
    ):
        assert match_keywords(said, modes) == "trigger", said
    # A trigger is a whole command that opens with the condition or with "remind me" (the
    # review of 2026-12-18: the first rule, "next time I" anywhere, took all of these).
    for said in (
        "remind me to call mom tomorrow",
        "I'm with Jake at the game, save that",
        "what time is it",
        "I'm with you on that",
        "I'm with them",
        "log this receipt, and next time I'll use the other card",
        "remember that next time I should bring an umbrella",
        "note that next time I need to order two",
        "what should I do next time I get a headache",
        "when is the next time I have a meeting",
        "translate next time I will come earlier into Spanish",
        "forget the next time I'm at Costco reminder",
        "add milk to the shopping list for next time I go to Costco",
        "what did I say I would do next time I'm at Costco",
        "tell me when I'm in range",
        "remind me to take the medicine when I am in bed tonight at 10pm",
    ):
        assert match_keywords(said, modes) != "trigger", said


def test_what_the_rules_cannot_read_is_an_ordinary_reminder_not_a_lost_command(on):
    reply = say(on, "next time I'm home remind me to water the plants")
    assert reply.speech == "I'll remind you: Water the plants."
    row = on.conn.execute("SELECT * FROM reminders").fetchone()
    assert row["trigger_kind"] is None
    assert say(on, "next time I see you tell me").speech.startswith("Next time what?")


def test_a_trigger_filed_as_a_thing_is_still_met_by_saying_who_you_are_with(on):
    say(on, "next time I see my mom, remind me to give her the photos")
    say(on, "next time I'm with Jake and Priya, remind me to plan the trip")
    assert say(on, "I'm with Mom").speech == "With mom: Give her the photos."
    assert say(on, "I'm with Priya").speech == "With Jake and Priya: Plan the trip."
    assert say(on, "I'm with Jake").speech == "Nothing saved for Jake."


def test_the_now_card_does_not_call_a_waiting_trigger_still_open(on):
    from sidekick import phone_views

    say(on, "next time I'm at Costco, remind me to buy batteries")
    assert "Buy batteries" not in phone_views.now_card(on.conn, on.settings)["speech"]


def test_a_place_trigger_is_saved_listed_for_the_phone_and_fires_once(on):
    reply = say(on, "next time I'm at Costco, remind me to buy batteries")
    assert reply.speech == "OK. Next time at Costco: Buy batteries."
    assert reply.data["mode"] == "trigger"
    api = TestClient(create_app(on))
    listed = api.get("/v1/triggers", headers=AUTH).json()["triggers"]
    assert listed == [
        {
            "id": listed[0]["id"],
            "kind": "place",
            "value": "Costco",
            "text": "Buy batteries",
            "say": "You're at Costco: Buy batteries.",
        }
    ]
    row = api.get("/v1/brain/reminders", headers=AUTH).json()["open"][0]
    assert row["trigger"] == "Next time at Costco"

    fired = api.post(f"/v1/triggers/{listed[0]['id']}/fired", headers=AUTH)
    assert fired.status_code == 200 and fired.json() == {"ok": True}
    # Once: it is no longer watched for, and the reminder stays open until it is ticked.
    assert api.get("/v1/triggers", headers=AUTH).json()["triggers"] == []
    row = api.get("/v1/brain/reminders", headers=AUTH).json()["open"][0]
    assert row["trigger"] is None and row["done"] is False
    # The phone may say it twice (a retry after a lost answer).
    assert api.post(f"/v1/triggers/{listed[0]['id']}/fired", headers=AUTH).status_code == 200
    assert api.post("/v1/triggers/9999/fired", headers=AUTH).status_code == 404


def test_the_fired_call_can_carry_nothing_but_the_number(on):
    """The PC cannot be told where the phone is, even by mistake: the route has one path
    parameter and no body, query, header or form field of its own."""
    app = create_app(on)
    route = next(
        r for r in app.routes if getattr(r, "path", "") == "/v1/triggers/{reminder_id}/fired"
    )
    assert route.body_field is None
    assert [p.name for p in route.dependant.path_params] == ["reminder_id"]
    assert route.dependant.query_params == [] and route.dependant.body_params == []
    say(on, "next time I see a pharmacy, remind me to pick up the prescription")
    api = TestClient(app)
    one = api.get("/v1/triggers", headers=AUTH).json()["triggers"][0]
    assert one["kind"] == "object" and one["say"] == "There's a pharmacy: Pick up the prescription."
    # A person trigger is not the phone's to fire.
    say(on, "next time I'm with Jake, remind me to ask about the trip")
    person = on.conn.execute("SELECT id FROM reminders WHERE trigger_kind = 'person'").fetchone()
    assert api.post(f"/v1/triggers/{person['id']}/fired", headers=AUTH).status_code == 404


def test_a_person_trigger_waits_for_the_words_and_never_goes_to_the_phone(on):
    say(on, "next time I'm with Jake, remind me to ask about the trip")
    api = TestClient(create_app(on))
    assert api.get("/v1/triggers", headers=AUTH).json()["triggers"] == []
    assert say(on, "I'm with Priya").speech == "Nothing saved for Priya."
    reply = say(on, "I'm with jake")
    assert reply.speech == "With Jake: Ask about the trip."
    assert say(on, "I'm with Jake").speech == "Nothing saved for Jake."


def test_being_with_someone_also_brings_up_an_open_promise_to_them(on):
    on.conn.execute(
        "INSERT INTO reminders (source, kind, text, who, created_at) VALUES"
        " ('promise', 'follow_up', 'Send the lab report (Priya)', 'Priya', ?)",
        ("2026-12-18T10:00:00+00:00",),
    )
    on.conn.commit()
    assert say(on, "I'm with Priya").speech == "Still open with Priya: Send the lab report (Priya)."


def test_with_stories_on_the_words_say_when_it_was_asked(on):
    on.settings = replace(on.settings, stories=True)
    say(on, "next time I'm at Costco, remind me to buy batteries")
    told = triggers.for_phone(on.conn, stories=True)["triggers"][0]["say"]
    assert told.startswith("You're at Costco: Buy batteries. You asked today at ")


def test_forgetting_the_command_removes_its_trigger(on):
    say(on, "next time I'm at Costco, remind me to buy batteries")
    api = TestClient(create_app(on))
    capture = on.conn.execute("SELECT capture_id FROM reminders").fetchone()[0]
    assert api.delete(f"/v1/captures/{capture}", headers=AUTH).status_code == 200
    assert api.get("/v1/triggers", headers=AUTH).json()["triggers"] == []
