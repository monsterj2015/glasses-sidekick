"""The copy of spots, reminders and the shopping list that the phone keeps for offline use."""

from fastapi.testclient import TestClient

from sidekick.app import create_app
from sidekick.pipeline import handle_command

AUTH = {"Authorization": "Bearer test-token"}


def test_the_copy_holds_spots_open_reminders_and_the_shopping_list(deps, fake):
    handle_command(deps, "remember my keys are on the hook by the door", [])
    handle_command(deps, "remember my keys are in the blue bowl", [])
    handle_command(deps, "remember my passport is in the desk drawer", [])
    handle_command(deps, "add oat milk to my shopping list", [])
    handle_command(deps, "remind me to call the dentist tomorrow", [])
    api = TestClient(create_app(deps))

    assert api.get("/v1/phone-copy").status_code == 401
    copy = api.get("/v1/phone-copy", headers=AUTH).json()

    spots = {s["key"]: s["place"] for s in copy["spots"]}
    # Only the newest place for a thing is kept.
    assert spots == {"key": "in the blue bowl", "passport": "in the desk drawer"}
    assert copy["shopping"] == ["oat milk"]
    assert [r["text"] for r in copy["reminders"]] == ["Call the dentist"]
    assert copy["made_at"].endswith("+00:00")
    assert fake.calls == []


def test_done_and_forgotten_things_leave_the_copy(deps, fake):
    handle_command(deps, "remember my keys are on the hook", [])
    handle_command(deps, "add oat milk to my shopping list", [])
    handle_command(deps, "forget everything", [])
    handle_command(deps, "yes", [])
    api = TestClient(create_app(deps))
    copy = api.get("/v1/phone-copy", headers=AUTH).json()
    assert copy["spots"] == [] and copy["shopping"] == [] and copy["reminders"] == []


def test_the_copy_has_no_transcripts_photos_or_receipts(deps, fake):
    handle_command(deps, "remember my keys are on the hook", [])
    api = TestClient(create_app(deps))
    copy = api.get("/v1/phone-copy", headers=AUTH).json()
    assert set(copy) == {"made_at", "spots", "reminders", "shopping"}
    assert set(copy["spots"][0]) == {"item", "key", "place", "saved_at"}


def test_status_says_which_optional_features_are_on(deps):
    status = TestClient(create_app(deps)).get("/v1/status", headers=AUTH).json()
    assert status["features"] == {
        "cost_routing": False,
        "translator": False,
        "morning_brief": False,
        "deep": False,
        "promises": False,
        "stories": False,
        "triggers": False,
        "mcp": False,
        "review": False,
    }
