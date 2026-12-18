from __future__ import annotations

import dataclasses

import pytest
from fastapi.testclient import TestClient

from sidekick.app import create_app
from sidekick.modes.ask import AskAnswer

from .test_receipt import receipt

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def client(deps) -> TestClient:
    return TestClient(create_app(deps))


@pytest.mark.parametrize(
    "headers",
    [{}, {"Authorization": "Bearer wrong"}, {"Authorization": "test-token"}],
)
def test_every_endpoint_needs_the_bearer_token(client, headers):
    assert client.post("/v1/command", data={"transcript": "hi"}, headers=headers).status_code == 401
    assert client.post("/v1/logs", json={"entries": []}, headers=headers).status_code == 401
    assert client.get("/v1/status", headers=headers).status_code == 401


def test_no_token_configured_means_nothing_is_served(deps):
    deps.settings = dataclasses.replace(deps.settings, bearer_token="")
    client = TestClient(create_app(deps))
    assert client.get("/v1/status", headers={"Authorization": "Bearer "}).status_code == 503


def test_command_with_a_photo(client, fake, photo):
    fake.answers = [receipt()]
    r = client.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "log this receipt", "place": "kitchen", "lat": "1.5", "lon": "2.5"},
        files={"images": ("r.jpg", photo, "image/jpeg")},
    )
    assert r.status_code == 200
    body = r.json()
    assert set(body) == {"speech", "display", "data", "audio"}
    assert body["audio"] is None
    assert body["speech"] == "$23.41 at Walmart, groceries. Saved."


def test_command_without_a_photo(client, fake):
    # A plain question: no routing call, just the answer.
    fake.answers = [AskAnswer(speech="Four.", full="2 + 2 = 4.")]
    r = client.post("/v1/command", headers=AUTH, data={"transcript": "what is two plus two"})
    assert r.json()["speech"] == "Four."
    assert len(fake.calls) == 1


def test_empty_command_is_rejected(client):
    assert client.post("/v1/command", headers=AUTH, data={"transcript": " "}).status_code == 422


def test_logs_are_stored(client, deps):
    entries = [
        {"event": "session_state", "source": "dat", "message": "started", "data": {"fps": 24}},
        {"event": "upload_failed", "level": "error"},
    ]
    r = client.post("/v1/logs", headers=AUTH, json={"entries": entries})
    assert r.json() == {"stored": 2}
    rows = deps.conn.execute("SELECT * FROM logs ORDER BY id").fetchall()
    assert [(x["source"], x["event"], x["level"]) for x in rows] == [
        ("dat", "session_state", "info"),
        ("app", "upload_failed", "error"),
    ]


def test_status_reports_spend(client, fake, photo):
    fake.answers = [receipt()]
    client.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "log this receipt"},
        files={"images": ("r.jpg", photo, "image/jpeg")},
    )
    body = client.get("/v1/status", headers=AUTH).json()
    assert body["budget_usd"] == 15.0
    assert body["spend_month_usd"] == body["spend_today_usd"] > 0


def test_logs_command_prints_what_the_app_sent(client, deps, capsys, monkeypatch):
    from sidekick import __main__ as cli

    client.post(
        "/v1/logs",
        headers=AUTH,
        json={"entries": [{"event": "launch", "message": "build 7", "ts": "2026-12-14T10:00:00"}]},
    )
    monkeypatch.setattr(cli, "load_settings", lambda: deps.settings)
    assert cli.main(["logs"]) == 0
    assert "INFO    app/launch  build 7" in capsys.readouterr().out


def test_retry_with_the_same_id_does_not_run_twice(client, fake, deps, photo):
    fake.answers = [receipt()]
    form = {"transcript": "log this receipt", "id": "3F2504E0-4F89-11D3-9A0C-0305E82C3301"}
    files = {"images": ("r.jpg", photo, "image/jpeg")}
    first = client.post("/v1/command", headers=AUTH, data=form, files=files).json()
    again = client.post("/v1/command", headers=AUTH, data=form, files=files).json()

    assert first["data"]["capture_id"] == form["id"]
    assert again["speech"] == first["speech"]
    assert again["data"]["replayed"] is True
    assert len(fake.calls) == 1
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 1


def test_bad_command_id_is_rejected(client):
    r = client.post("/v1/command", headers=AUTH, data={"transcript": "hi", "id": "../x"})
    assert r.status_code == 422


def test_fake_server_mode_logs_a_receipt_without_claude(deps, photo):
    from sidekick.claude_client import Claude
    from sidekick.fake_claude import FakeBackend, demo_responder

    deps.claude = Claude(FakeBackend(responder=demo_responder), deps.settings, deps.conn)
    r = TestClient(create_app(deps)).post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "log this receipt"},
        files={"images": ("r.jpg", photo, "image/jpeg")},
    )
    assert r.json()["speech"] == "$10.41 at Corner Brew Cafe, dining. Saved."
