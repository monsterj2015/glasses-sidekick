"""The morning brief (Brain 2.0, feature 6): built from saved data, no model, under 70 words."""

from __future__ import annotations

from dataclasses import replace
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import morning_brief
from sidekick.app import create_app
from sidekick.db import now_iso

from .conftest import spend
from .test_phone_views import remind

AUTH = {"Authorization": "Bearer test-token"}
# A Wednesday morning.
MORNING = datetime(2026, 12, 16, 7, 30).astimezone()


@pytest.fixture
def client(deps) -> TestClient:
    return TestClient(create_app(deps))


def test_the_brief_names_what_is_due_today_and_what_comes_next(deps):
    remind(deps, "Water the fern", due="2026-12-16")
    remind(deps, "Call the dentist.", due="2026-12-14")  # overdue counts as today
    remind(deps, "IRS form", due="2026-12-20")  # an initialism keeps its capitals
    remind(deps, "Renew the passport", due="2026-12-18")
    remind(deps, "Done thing", due="2026-12-16", done=True)
    deps.conn.execute(
        "INSERT INTO shopping_list (name, name_key, added_at) VALUES ('milk', 'milk', ?)",
        (now_iso(),),
    )
    deps.conn.commit()
    out = morning_brief.brief(deps.conn, deps.settings, MORNING)
    assert out["speech"] == (
        "Good morning. It's Wednesday, December 16. Today: call the dentist and water the fern."
        " Next up: renew the passport on Friday. 1 thing on the shopping list."
    )
    (card,) = out["cards"]
    assert card["type"] == "brief" and card["date"] == "Wed, Dec 16"
    assert card["lines"][0] == "Today: call the dentist and water the fern."
    assert out["card_size"] == 600
    assert morning_brief._spoken("IRS form.") == "IRS form"


def test_an_empty_morning_says_so_and_the_brief_stays_short(deps):
    out = morning_brief.brief(deps.conn, deps.settings, MORNING)
    assert out["speech"] == "Good morning. It's Wednesday, December 16. Nothing is due."
    for n in range(12):
        remind(deps, f"A rather long reminder number {n} about something", due="2026-12-16")
    out = morning_brief.brief(deps.conn, deps.settings, MORNING)
    assert len(out["speech"].split()) <= morning_brief.MOST_WORDS
    assert ", and 9 more." in out["speech"], "three are named, the rest counted"


def test_yesterdays_saves_and_the_months_spend_are_one_sentence_each(deps, fake, photo):
    from sidekick.pipeline import handle_command

    from .test_receipt import receipt

    fake.answers = [receipt()]
    handle_command(deps, "log this receipt", [photo])
    # The receipt was saved "now"; a brief tomorrow morning counts it as yesterday's.
    tomorrow = datetime.now().astimezone().replace(hour=8, minute=0) + timedelta(days=1)
    # The spend is written at the brief's own time: on the last day of a month, a row written
    # "now" would belong to the month before the brief's and not be counted.
    spend(deps, 2.4, ts=tomorrow.astimezone(UTC).isoformat(timespec="seconds"))
    out = morning_brief.brief(deps.conn, deps.settings, tomorrow)
    assert "You saved 1 thing yesterday." in out["speech"]
    assert "Sidekick has cost $2 this month." in out["speech"]
    assert not any(c.schema is None for c in fake.calls), "the brief itself called no model"


def test_the_brief_endpoint_is_behind_its_switch(client, deps):
    assert client.get("/v1/brief/morning", headers=AUTH).status_code == 404
    assert client.get("/v1/status", headers=AUTH).json()["features"]["morning_brief"] is False
    deps.settings = replace(deps.settings, morning_brief=True)
    on = TestClient(create_app(deps))
    assert on.get("/v1/brief/morning").status_code == 401, "the token is still needed"
    body = on.get("/v1/brief/morning", headers=AUTH).json()
    assert body["speech"].startswith(("Good morning.", "Hello."))
    assert on.get("/v1/status", headers=AUTH).json()["features"]["morning_brief"] is True
