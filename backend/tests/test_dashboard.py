"""Dashboard pages, CSV export, sign-in, and the housekeeping pass."""

from __future__ import annotations

import csv
import io
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import brain_job, jobs
from sidekick.app import create_app
from sidekick.brain_job import BrainFindings, Finding
from sidekick.modes.find import Spot
from sidekick.pipeline import handle_command

from .test_modes import pet_check, plant_check, scan
from .test_receipt import receipt

PAGES = ["/", "/receipts", "/inventory", "/care", "/reminders", "/usage"]


@pytest.fixture
def seeded(deps, fake, photo):
    fake.answers = [
        receipt(),
        scan("eggs", "milk"),
        Spot(place="on the hall table"),
        plant_check(),
        pet_check(worrying=True, concern="She is limping."),
    ]
    handle_command(deps, "log this receipt", [photo])
    handle_command(deps, "inventory the fridge", [photo])
    handle_command(deps, "remember my keys are here", [photo])
    handle_command(deps, "check my plant", [photo])
    handle_command(deps, "check on Biscuit", [photo])
    handle_command(deps, "add oat milk to my shopping list")
    handle_command(deps, "remind me to call mom tomorrow")
    return deps


@pytest.fixture
def browser(seeded) -> TestClient:
    client = TestClient(create_app(seeded), follow_redirects=False)
    r = client.post("/login", data={"token": "test-token"})
    assert r.status_code == 303 and r.headers["location"] == "/"
    return client


@pytest.mark.parametrize("path", [*PAGES, "/receipts.csv", "/media/anything"])
def test_every_page_needs_sign_in(seeded, path):
    client = TestClient(create_app(seeded), follow_redirects=False)
    r = client.get(path)
    assert r.status_code == 303 and r.headers["location"] == "/login"


def test_wrong_token_is_refused_and_the_cookie_is_not_the_token(seeded):
    client = TestClient(create_app(seeded), follow_redirects=False)
    assert client.post("/login", data={"token": "nope"}).status_code == 401
    r = client.post("/login", data={"token": "test-token"})
    assert "test-token" not in r.headers["set-cookie"]
    assert "HttpOnly" in r.headers["set-cookie"]


@pytest.mark.parametrize("path", PAGES)
def test_pages_render(browser, path):
    r = browser.get(path)
    assert r.status_code == 200 and "<nav>" in r.text
    assert "https://" not in r.text and "http://" not in r.text  # nothing loads from outside


def test_the_script_is_served_from_this_server(seeded):
    r = TestClient(create_app(seeded)).get("/static/htmx.min.js")
    assert r.status_code == 200 and 'version:"2.0.4"' in r.text


def test_pages_show_what_was_saved(browser):
    assert "Walmart" in browser.get("/receipts").text
    inventory = browser.get("/inventory").text
    assert "eggs" in inventory and "oat milk" in inventory and "on the hall table" in inventory
    care = browser.get("/care").text
    assert "Monstera deliciosa" in care and "Worth a vet visit." in care
    assert "Call mom" in browser.get("/reminders").text
    usage = browser.get("/usage").text
    assert "of $15 used this month" in usage and "receipt" in usage


def test_timeline_search_and_htmx_partial(browser):
    assert "log this receipt" in browser.get("/").text
    found = browser.get("/", params={"q": "walmart"}).text
    assert "log this receipt" in found and "check on Biscuit" not in found
    partial = browser.get("/", params={"q": "keys"}, headers={"HX-Request": "true"}).text
    assert "<nav>" not in partial and "remember my keys are here" in partial
    assert "Nothing matches." in browser.get("/", params={"q": "zebra"}).text


def test_receipts_csv_export(browser):
    r = browser.get("/receipts.csv")
    assert r.headers["content-type"].startswith("text/csv")
    rows = list(csv.DictReader(io.StringIO(r.text)))
    assert len(rows) == 1
    assert rows[0]["merchant"] == "Walmart" and rows[0]["total"] == "23.41"
    assert rows[0]["date"] == "2026-12-03" and rows[0]["items"] == "Milk"


def test_photos_are_served_and_forget_removes_everything(browser, seeded):
    capture = seeded.conn.execute("SELECT capture_id FROM receipts").fetchone()[0]
    assert browser.get(f"/media/{capture}").headers["content-type"] == "image/jpeg"
    assert browser.post(f"/captures/{capture}/delete").status_code == 200
    assert browser.get(f"/media/{capture}").status_code == 404
    assert "Walmart" not in browser.get("/receipts").text


def test_reminder_can_be_marked_done(browser, seeded):
    row = brain_job.open_reminders(seeded.conn)[0]
    browser.post(f"/reminders/{row['id']}/done")
    assert all(r["id"] != row["id"] for r in brain_job.open_reminders(seeded.conn))


def test_phone_can_fetch_a_capture_photo_with_the_bearer_token(seeded):
    client = TestClient(create_app(seeded))
    capture = seeded.conn.execute("SELECT capture_id FROM items").fetchone()[0]
    auth = {"Authorization": "Bearer test-token"}
    assert client.get(f"/v1/captures/{capture}/image").status_code == 401
    r = client.get(f"/v1/captures/{capture}/image", headers=auth)
    assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg"
    assert client.get("/v1/captures/missing/image", headers=auth).status_code == 404


def test_frames_endpoint_stores_then_skips_a_duplicate(seeded, photo):
    client = TestClient(create_app(seeded))
    auth = {"Authorization": "Bearer test-token"}
    send = lambda: client.post(  # noqa: E731
        "/v1/frames",
        headers=auth,
        data={"labels": "desk, laptop"},
        files={"image": ("f.jpg", photo, "image/jpeg")},
    )
    assert send().json()["stored"] is True
    assert send().json() == {"stored": False, "reason": "near_duplicate"}


def test_housekeeping_runs_retention_and_the_nightly_review(seeded, fake, monkeypatch):
    monkeypatch.setattr(brain_job, "due_tonight", lambda conn, hour=3: True)
    stale = (datetime.now(UTC) - timedelta(days=40)).isoformat(timespec="seconds")
    seeded.conn.execute("UPDATE captures SET created_at = ? WHERE mode = 'receipt'", (stale,))
    first = jobs.run_once(seeded)
    assert first["photos_deleted"] == 1 and first["queued"] == "batch_1"

    monkeypatch.setattr(brain_job, "due_tonight", lambda conn, hour=3: False)
    fake.answers = [
        BrainFindings(
            items=[Finding(kind="other", text="Renew the permit.", due=None, capture_ids=[])]
        )
    ]
    second = jobs.run_once(seeded)
    assert second == {"photos_deleted": 0, "findings": 1}


def test_review_is_queued_once_a_day_and_not_when_over_budget(seeded, fake):
    from .conftest import spend

    assert brain_job.due_tonight(seeded.conn, hour=0)
    brain_job.submit(seeded.conn, seeded.claude)
    assert not brain_job.due_tonight(seeded.conn, hour=0)
    seeded.conn.execute("DELETE FROM brain_runs")
    spend(seeded, 15.0)
    assert "queued" not in jobs.run_once(seeded)


def test_eval_fixtures_are_sound_without_calling_a_model(tmp_path):
    from sidekick.demo_data import seed_brain_fixture
    from sidekick.evals import BRAIN_PLANTED, ROUTER_PHRASES
    from sidekick.modes import MODES
    from sidekick.router import match_keywords

    for phrase, want in ROUTER_PHRASES:
        assert match_keywords(phrase) is None and set(want) <= set(MODES)
    conn = seed_brain_fixture(tmp_path)
    digest = brain_job.build_digest(conn).lower()
    conn.close()
    for words in BRAIN_PLANTED.values():
        assert any(w in digest for w in words)


def test_fake_server_answers_every_mode(settings, photo):
    from sidekick.claude_client import Claude
    from sidekick.db import connect
    from sidekick.fake_claude import FakeBackend, demo_responder
    from sidekick.pipeline import Deps

    conn = connect(settings.db_path)
    demo = Deps(settings, conn, Claude(FakeBackend(responder=demo_responder), settings, conn))
    wanted = {
        "log this receipt": "receipt",
        "inventory the fridge": "inventory",
        "remember my keys are here": "find",
        "compare this": "compare",
        "check my plant": "plant",
        "check on Biscuit": "pet",
        "show me how to tie a bowline": "glance",
        "let's play trivia": "games",
    }
    for text, mode in wanted.items():
        reply = handle_command(demo, text, [photo])
        assert reply.data["mode"] == mode and reply.speech, text
    assert brain_job.review_now(conn, demo.claude) == 0
    conn.close()


def test_real_photo_check_runs_each_photo_through_its_mode(settings, fake, photo, tmp_path):
    from sidekick.evals import PHOTO_CHECKS, find_photos, run_photo_eval
    from sidekick.router import match_keywords

    # Every command is routed by a keyword rule, so routing costs nothing.
    for _, steps in PHOTO_CHECKS:
        for command, _ in steps:
            assert match_keywords(command) is not None, command

    folder = tmp_path / "eval_photos"
    folder.mkdir()
    (folder / "fridge.jpg").write_bytes(photo)
    (folder / "keys-desk.JPG").write_bytes(photo)
    (folder / "notes.txt").write_text("not a photo")
    found, missing = find_photos(folder)
    assert sorted(found) == ["fridge", "keys"] and missing == ["shelf", "plant", "pet"]

    fake.answers = [
        scan("eggs", "milk"),
        Spot(place="on the desk"),
    ]
    results, missing = run_photo_eval(settings, fake, folder)
    assert [(r.name, r.mode) for r in results] == [
        ("fridge", "inventory"),
        ("keys", "find"),
        ("keys", "find"),
    ]
    assert "desk" in results[2].speech
    # The check runs in a scratch folder: the real data folder is untouched.
    assert not settings.data_dir.exists()
