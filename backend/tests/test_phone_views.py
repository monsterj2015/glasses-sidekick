"""The JSON behind the phone's Brain and Glance tabs. No model is called by any of it."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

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
    assert find["headline"] == "Keys: on the desk"
    assert find["detail"] == "Spot \u00b7 \u201cremember my keys are on the desk\u201d"
    assert saved["headline"] == "Walmart, $23.41" and saved["kind"] == "Receipt"
    assert today["saved"] == 2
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
    assert [i["headline"] for d in found["days"] for i in d["items"]] == ["Passport: in the drawer"]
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
    # 20:16 UTC: the card shows Central time, 2:16 PM, whatever the PC's own zone is.
    now = datetime(2026, 12, 16, 20, 16, tzinfo=UTC)
    out = phone_views.now_card(deps.conn, deps.settings, now)
    (card,) = out["cards"]
    assert (card["type"], card["time"], card["ampm"], card["hour"]) == ("now", "2:16", "PM", 14)
    assert card["date"] == "Wed, Dec 16" and card["reminder"] == "Return the desk lamp"
    assert out["speech"] == "It's 2:16 PM. Return the desk lamp is due on Friday."
    assert client.get("/v1/glance/now", headers=AUTH).json()["cards"][0]["type"] == "now"
    assert fake.calls == []


def test_the_new_endpoints_need_the_token(client):
    for path in ("/v1/brain/timeline", "/v1/brain/reminders", "/v1/stats/days", "/v1/glance/now"):
        assert client.get(path).status_code == 401, path
    assert client.post("/v1/brain/reminders/1").status_code == 401


def test_failed_and_empty_results_are_activity_not_saved_things(client, deps, fake, photo):
    fake.answers = [receipt(), receipt()]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "log this receipt", [photo])  # "Already logged"
    handle_command(deps, "where is my wallet", [])  # nothing saved under that name
    body = client.get("/v1/brain/timeline", headers=AUTH).json()
    (today,) = body["days"]
    assert [i["mode"] for i in today["items"]] == ["receipt"], "only the receipt that was stored"
    assert today["saved"] == 1 and body["week"][-1]["count"] == 1
    everything = client.get("/v1/brain/timeline", headers=AUTH, params={"all": "true"}).json()
    (today,) = everything["days"]
    assert [i["saved"] for i in today["items"]] == [False, False, True]
    assert today["items"][1]["headline"].startswith("Already logged")
    assert today["saved"] == 1, "the day's count is of saved things even with everything shown"
    days = client.get("/v1/stats/days", headers=AUTH).json()["days"]
    assert days[-1]["saved"] == 1


def test_repeats_of_the_same_thing_on_one_day_are_one_row(client, deps):
    for _ in range(3):
        handle_command(deps, "remember my keys are on the desk", [])
    handle_command(deps, "remember my keys are in the car", [])
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    assert [(i["headline"], i["repeats"]) for i in today["items"]] == [
        ("Keys: in the car", 1),
        ("Keys: on the desk", 3),
    ]
    assert today["saved"] == 2
    assert (
        len(today["items"][1]["ids"]) == 3
        and today["items"][1]["id"] == today["items"][1]["ids"][0]
    )


def test_a_reminder_i_asked_for_is_a_saved_thing(client, deps):
    handle_command(deps, "remind me to call the dentist", [])
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    (item,) = today["items"]
    assert item["kind"] == "Reminder" and "dentist" in item["headline"].lower()


def test_forget_this_removes_one_saved_thing_and_its_photo(client, deps, fake, photo):
    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "remember my keys are on the desk", [])
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    saved = next(i for i in today["items"] if i["mode"] == "receipt")
    assert client.get(f"/v1/captures/{saved['id']}/image", headers=AUTH).status_code == 200
    assert client.delete(f"/v1/captures/{saved['id']}").status_code == 401
    assert client.delete(f"/v1/captures/{saved['id']}", headers=AUTH).status_code == 200
    assert client.get(f"/v1/captures/{saved['id']}/image", headers=AUTH).status_code == 404
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 0
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    assert [i["mode"] for i in today["items"]] == ["find"], "nothing else was touched"
    found = client.get("/v1/brain/timeline", headers=AUTH, params={"q": "Corner"}).json()
    assert found["days"] == []
    assert client.delete(f"/v1/captures/{saved['id']}", headers=AUTH).status_code == 404


def test_reminders_say_when_the_nightly_review_last_ran(client, deps):
    assert client.get("/v1/brain/reminders", headers=AUTH).json()["reviewed"] is None
    deps.conn.execute(
        "INSERT INTO brain_runs (started_at, batch_id, status, finished_at, findings)"
        " VALUES (?, 'b', 'done', ?, 0)",
        (now_iso(), now_iso()),
    )
    deps.conn.commit()
    assert client.get("/v1/brain/reminders", headers=AUTH).json()["reviewed"].startswith("today at")


def test_the_now_card_lists_the_next_three_reminders(deps):
    for n, due in enumerate(["2026-12-18", "2026-12-17", None, "2026-12-30"]):
        remind(deps, f"Thing {n}", due=due)
    now = datetime(2026, 12, 16, 9, 0).astimezone()
    (card,) = phone_views.now_card(deps.conn, deps.settings, now)["cards"]
    assert card["items"] == [
        "Thing 1, due tomorrow",
        "Thing 0, due on Friday",
        "Thing 3, due on Dec 30",
    ]


def test_a_reminder_with_a_due_date_that_is_not_a_date_does_not_break_the_tabs(client, deps):
    remind(deps, "Renew the lease", due="next Friday", source="brain")
    remind(deps, "Pay rent", due="2026-12-20T00:00:00")
    body = client.get("/v1/brain/reminders", headers=AUTH)
    assert body.status_code == 200
    by_text = {r["text"]: r for r in body.json()["open"]}
    assert (
        by_text["Renew the lease"]["due"] is None
        and by_text["Renew the lease"]["days_left"] is None
    )
    assert by_text["Pay rent"]["due"] == "2026-12-20"
    assert client.get("/v1/glance/now", headers=AUTH).status_code == 200
    lease = by_text["Renew the lease"]["id"]
    assert client.post(f"/v1/brain/reminders/{lease}", headers=AUTH).status_code == 200


def test_the_nightly_review_stores_a_due_date_only_if_it_is_one():
    from sidekick.brain_job import clean_due

    assert clean_due("2026-12-20") == "2026-12-20"
    assert clean_due(" 2026-12-20T09:00:00 ") == "2026-12-20"
    assert (
        clean_due("Friday") is None and clean_due("12/20/2026") is None and clean_due(None) is None
    )


def test_two_saved_photos_are_two_rows_so_forgetting_one_keeps_the_other(client, deps, fake, photo):
    fake.answers = [receipt(), receipt(date="2026-12-01")]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "log this receipt", [photo])
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    receipts = [i for i in today["items"] if i["mode"] == "receipt" and i["saved"]]
    assert len(receipts) == 2 and all(len(i["ids"]) == 1 for i in receipts)
    client.delete(f"/v1/captures/{receipts[0]['id']}", headers=AUTH)
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    assert [i["id"] for i in today["items"]] == [receipts[1]["id"]]


def test_a_busy_day_of_questions_does_not_push_saved_things_out(client, deps, monkeypatch):
    handle_command(deps, "remember my keys are on the desk", [])
    for n in range(12):
        handle_command(deps, f"where is my gadget{n}", [])  # nothing saved under it
    monkeypatch.setattr(phone_views, "MAX_ITEMS", 5)
    body = client.get("/v1/brain/timeline", headers=AUTH).json()
    assert [i["headline"] for d in body["days"] for i in d["items"]] == ["Keys: on the desk"]
    assert body["week"][-1]["count"] == 1
    everything = client.get("/v1/brain/timeline", headers=AUTH, params={"all": "true"}).json()
    assert sum(len(d["items"]) for d in everything["days"]) == 5


def test_a_fact_i_asked_it_to_remember_is_a_saved_thing(client, deps):
    handle_command(deps, "remember that the wifi password is on the fridge", [])
    (today,) = client.get("/v1/brain/timeline", headers=AUTH).json()["days"]
    (item,) = today["items"]
    assert item["saved"] and "wifi password" in item["headline"].lower()
