"""The JSON behind the phone's Brain and Glance tabs. No model is called by any of it."""

from __future__ import annotations

from datetime import datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import phone_views
from sidekick.app import create_app
from sidekick.db import now_iso
from sidekick.pipeline import handle_command

from .test_receipt import receipt

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def client(deps) -> TestClient:
    return TestClient(create_app(deps))


def remind(deps, text, due=None, source="me", done=False):
    deps.conn.execute(
        "INSERT INTO reminders (source, kind, text, due, created_at, done_at) VALUES (?,?,?,?,?,?)",
        (source, "reminder", text, due, now_iso(), now_iso() if done else None),
    )
    deps.conn.commit()


def test_the_timeline_shows_what_was_saved_on_purpose_and_nothing_else(client, deps, fake, photo):
    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "remember my keys are on the desk", [])
    handle_command(deps, "what time is it", [])  # a question: not part of the timeline
    body = client.get("/v1/brain/timeline", headers=AUTH).json()
    (today,) = body["days"]
    assert today["label"] == "Today"
    modes = [item["mode"] for item in today["items"]]
    assert modes == ["find", "receipt"], "newest first, and the question is left out"
    find, saved = today["items"]
    assert find["headline"] == "Keys" and "desk" in find["detail"]
    assert saved["headline"].startswith("$") and " at " in saved["headline"]
    assert saved["has_image"] is True and find["has_image"] is False
    assert [d["count"] for d in body["week"]] == [0, 0, 0, 0, 0, 0, 2]
    assert len(body["week"][0]["letter"]) == 1
    assert fake.calls and all(c.schema is not None for c in fake.calls), (
        "only the receipt called a model"
    )


def test_search_finds_saved_things_and_cannot_be_used_as_query_syntax(client, deps, fake):
    handle_command(deps, "remember my keys are on the desk", [])
    handle_command(deps, "remember my passport is in the drawer", [])
    found = client.get("/v1/brain/timeline", headers=AUTH, params={"q": "passport"}).json()
    assert [i["headline"] for d in found["days"] for i in d["items"]] == ["Passport"]
    for odd in ['"', "NOT (", "passport OR *", "  "]:
        assert client.get("/v1/brain/timeline", headers=AUTH, params={"q": odd}).status_code == 200
    none = client.get("/v1/brain/timeline", headers=AUTH, params={"q": "zebra"}).json()
    assert none["days"] == []


def test_reminders_come_soonest_first_and_can_be_ticked_off_and_put_back(client, deps):
    soon = (datetime.now().astimezone().date() + timedelta(days=1)).isoformat()
    remind(deps, "Call the dentist")
    remind(deps, "Return the lamp", due=soon, source="brain")
    remind(deps, "Old thing", done=True)
    body = client.get("/v1/brain/reminders", headers=AUTH).json()
    assert [r["text"] for r in body["open"]] == ["Return the lamp", "Call the dentist"]
    lamp = body["open"][0]
    assert lamp["found"] is True and lamp["days_left"] == 1 and lamp["due_words"] == "tomorrow"
    assert [r["text"] for r in body["done"]] == ["Old thing"]
    after = client.post(
        f"/v1/brain/reminders/{lamp['id']}", headers=AUTH, data={"done": "true"}
    ).json()
    assert [r["text"] for r in after["open"]] == ["Call the dentist"]
    back = client.post(
        f"/v1/brain/reminders/{lamp['id']}", headers=AUTH, data={"done": "false"}
    ).json()
    assert len(back["open"]) == 2
    assert client.post("/v1/brain/reminders/999", headers=AUTH).status_code == 404


def test_days_give_spend_and_saved_counts_oldest_first(client, deps, fake, photo):
    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])
    days = client.get("/v1/stats/days", headers=AUTH, params={"days": 14}).json()["days"]
    assert len(days) == 14 and days[0]["date"] < days[-1]["date"]
    assert days[-1]["saved"] == 1 and days[-1]["spend_usd"] > 0
    assert all(d["spend_usd"] == 0 and d["saved"] == 0 for d in days[:-1])


def test_the_now_card_is_built_from_saved_data_without_a_model(client, deps, fake):
    remind(deps, "Return the desk lamp", due="2026-12-18")
    now = datetime(2026, 12, 16, 14, 16).astimezone()
    out = phone_views.now_card(deps.conn, deps.settings, now)
    (card,) = out["cards"]
    assert (card["type"], card["time"], card["ampm"], card["hour"]) == ("now", "2:16", "PM", 14)
    assert card["date"] == "Wed, Dec 16" and card["reminder"] == "Return the desk lamp"
    assert out["speech"] == "It's 2:16. Return the desk lamp is due on Friday."
    assert client.get("/v1/glance/now", headers=AUTH).json()["cards"][0]["type"] == "now"
    assert fake.calls == []


def test_the_new_endpoints_need_the_token(client):
    for path in ("/v1/brain/timeline", "/v1/brain/reminders", "/v1/stats/days", "/v1/glance/now"):
        assert client.get(path).status_code == 401, path
    assert client.post("/v1/brain/reminders/1").status_code == 401
