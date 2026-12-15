"""A slow model call must not make anything else wait (the review's High 4)."""

from __future__ import annotations

import threading
import time

import pytest
from fastapi.testclient import TestClient

from sidekick.app import create_app
from sidekick.db import connect, open_db
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import handle_command

AUTH = {"Authorization": "Bearer test-token"}
ANSWER = AskAnswer(speech="It's a robin.", full="An American robin.")


@pytest.fixture
def slow(fake):
    """A model that does not answer until it is told to."""
    started, release = threading.Event(), threading.Event()

    def answer(call):
        started.set()
        assert release.wait(10), "the test never released the model"
        return ANSWER

    fake.responder = answer
    yield started, release
    release.set()


def in_background(fn):
    box: dict = {}

    def run():
        try:
            box["result"] = fn()
        except Exception as e:  # shown by the test that reads the box
            box["error"] = e

    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    return thread, box


def test_status_logs_and_the_dashboard_answer_during_a_model_call(deps, slow, photo):
    started, release = slow
    api = TestClient(create_app(deps))
    thread, box = in_background(lambda: handle_command(deps, "what bird is this?", [photo]))
    assert started.wait(5)

    began = time.perf_counter()
    assert api.get("/v1/status", headers=AUTH).status_code == 200
    entry = {"source": "app", "event": "launch", "message": "build 1"}
    assert api.post("/v1/logs", headers=AUTH, json={"entries": [entry]}).status_code == 200
    api.post("/login", data={"token": "test-token"})
    assert api.get("/").status_code == 200
    assert time.perf_counter() - began < 3, "these waited for the model call"
    assert thread.is_alive(), "the command should still be waiting on the model"

    release.set()
    thread.join(5)
    assert box["result"].speech == "It's a robin."


def test_a_free_command_runs_while_another_waits_on_the_model(deps, slow, photo):
    started, release = slow
    thread, box = in_background(lambda: handle_command(deps, "what bird is this?", [photo]))
    assert started.wait(5)
    quick = handle_command(deps, "add eggs to my shopping list")
    assert quick.data["mode"] == "inventory" or quick.speech
    assert thread.is_alive()
    release.set()
    thread.join(5)
    assert "error" not in box
    assert deps.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0] == 2


def test_a_retry_with_the_same_id_waits_and_runs_nothing_twice(deps, slow, photo, fake):
    """The phone gives up after 45 s and sends the command again while the first still runs."""
    started, release = slow
    first, box1 = in_background(
        lambda: handle_command(deps, "what bird is this?", [photo], command_id="retry-0001")
    )
    assert started.wait(5)
    second, box2 = in_background(
        lambda: handle_command(deps, "what bird is this?", [photo], command_id="retry-0001")
    )
    time.sleep(0.3)
    assert second.is_alive(), "the retry should be waiting for the first try"
    release.set()
    first.join(5)
    second.join(5)
    assert box1["result"].speech == box2["result"].speech == "It's a robin."
    assert box2["result"].data["replayed"] is True
    assert len(fake.calls) == 1
    assert deps.running == {}


def test_a_command_that_fails_frees_its_id_for_the_retry(deps, fake, photo):
    def boom(call):
        raise RuntimeError("the model client blew up")

    fake.responder = boom
    with pytest.raises(RuntimeError):
        handle_command(deps, "what bird is this?", [photo], command_id="retry-0002")
    assert deps.running == {}
    fake.responder = lambda call: ANSWER
    again = handle_command(deps, "what bird is this?", [photo], command_id="retry-0002")
    assert again.speech == "It's a robin."


def test_another_process_can_write_while_the_server_is_up(deps, settings):
    """`sidekick say` or `retention` run in a second process: WAL and a busy timeout."""
    assert deps.conn.execute("PRAGMA journal_mode").fetchone()[0] == "wal"
    other = connect(settings.db_path)  # as a second process would
    third = open_db(settings.db_path)
    try:
        assert third.execute("PRAGMA busy_timeout").fetchone()[0] >= 5000
        for n, conn in enumerate((deps.conn, other, third, deps.conn, other)):
            conn.execute(
                "INSERT INTO logs (received_at, level, source, event, message, data_json)"
                " VALUES ('2026-12-15T00:00:00+00:00', 'info', 'app', 'n', ?, '{}')",
                (str(n),),
            )
        assert third.execute("SELECT COUNT(*) FROM logs").fetchone()[0] == 5
    finally:
        other.close()
        third.close()


def test_the_sdk_gives_up_before_the_phone_does():
    from sidekick.claude_client import CALL_RETRIES, CALL_TIMEOUT_SECONDS, SEARCH_TIMEOUT_SECONDS

    phone_timeout = 45  # BackendClient.swift, commandRequest
    assert CALL_TIMEOUT_SECONDS * (CALL_RETRIES + 1) + 2 < phone_timeout
    assert SEARCH_TIMEOUT_SECONDS < phone_timeout
