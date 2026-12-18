"""The phone's glasses check: its log lines are kept whole and `logs --check` reads them back."""

from __future__ import annotations

import json

import pytest
from fastapi.testclient import TestClient

from sidekick import __main__ as cli
from sidekick import glasses_check
from sidekick.app import create_app

AUTH = {"Authorization": "Bearer test-token"}

STEPS = [
    ("registration", "pass", "1.2", "Registered with Meta AI"),
    ("permissions", "pass", "0.4", "Camera allowed"),
    ("photo", "pass", "2.8", "Got a 1920x1080 photo"),
    ("stream", "pass", "10.1", "10 s at 24 fps, 3 frames dropped"),
    ("capture_button", "pass", "4.0", "Pressed"),
    ("touchpad", "skipped", "15.0", "No swipe in 15 s"),
    ("motion", "pass", "6.2", "Nod seen on the pitch axis"),
    ("mic_route", "fail", "0.3", "Route is the iPhone mic, not HFP"),
    ("speaker", "pass", "3.0", "Heard on the glasses"),
]

FACTS = {
    "device": "Ray-Ban Meta (Gen 2)",
    "compatibility": "compatible",
    "sdk": "1.2.0",
    "min_app": "260.0",
    "min_firmware": "22.0",
    "photo_path": "Camera.photo",
}


def check_lines(run: str, steps=STEPS, facts=FACTS, summary: bool = True) -> list[dict]:
    lines = [
        {
            "ts": f"2026-12-25T10:00:{i:02d}",
            "source": "glasses_check",
            "event": step,
            "message": message,
            "level": "error" if result == "fail" else "info",
            "data": {"result": result, "run": run, "seconds": seconds},
        }
        for i, (step, result, seconds, message) in enumerate(steps)
    ]
    lines.append(
        {
            "source": "glasses_check",
            "event": "facts",
            "message": "",
            "data": {"result": "pass", "run": run, **facts},
        }
    )
    if summary:
        lines.append(
            {
                "source": "glasses_check",
                "event": "summary",
                "message": "7 of 9 steps passed",
                "data": {"result": "fail", "run": run, "seconds": "46.0"},
            }
        )
    return lines


@pytest.fixture
def api(deps) -> TestClient:
    return TestClient(create_app(deps))


def send(api, lines) -> None:
    assert api.post("/v1/logs", headers=AUTH, json={"entries": lines}).json() == {
        "stored": len(lines)
    }


def run_cli(deps, monkeypatch, capsys) -> str:
    monkeypatch.setattr(cli, "load_settings", lambda: deps.settings)
    assert cli.main(["logs", "--check"]) == 0
    return capsys.readouterr().out


def test_check_lines_keep_every_field(api, deps):
    send(api, check_lines("run-1"))
    rows = deps.conn.execute(
        "SELECT * FROM logs WHERE source = 'glasses_check' ORDER BY id"
    ).fetchall()
    assert len(rows) == len(STEPS) + 2
    stream = json.loads(rows[3]["data_json"])
    assert rows[3]["event"] == "stream"
    assert stream == {"result": "pass", "run": "run-1", "seconds": "10.1"}
    facts = json.loads(rows[-2]["data_json"])
    assert {k: facts[k] for k in FACTS} == FACTS
    assert rows[-1]["event"] == "summary"


def test_check_prints_a_table_the_facts_and_a_verdict(api, deps, monkeypatch, capsys):
    send(api, check_lines("run-1"))
    out = run_cli(deps, monkeypatch, capsys)
    lines = out.splitlines()
    assert lines[0].startswith("Glasses check run-1")
    header = next(i for i, x in enumerate(lines) if x.startswith("Step"))
    table = lines[header + 2 : header + 2 + len(STEPS)]
    assert [row.split()[0] for row in table] == [s[0] for s in STEPS]
    assert "PASS" in table[3] and "10.1" in table[3] and "3 frames dropped" in table[3]
    assert "FAIL" in table[7] and "not HFP" in table[7]
    assert "SKIPPED" in table[5]
    assert "Ray-Ban Meta (Gen 2)" in out and "Minimum Meta AI app" in out and "260.0" in out
    assert "DAT SDK" in out and "1.2.0" in out and "Camera.photo" in out
    assert "7 passed, 1 failed, 1 skipped" in out
    assert "Phone: 7 of 9 steps passed" in out


def test_no_check_yet(api, deps, monkeypatch, capsys):
    send(api, [{"event": "launch", "message": "build 7"}])
    out = run_cli(deps, monkeypatch, capsys)
    assert "No glasses check yet" in out


def test_only_the_latest_run_is_shown(api, deps, monkeypatch, capsys):
    old = [("registration", "fail", "1.0", "Not registered"), ("photo", "fail", "2.0", "Old")]
    send(api, check_lines("run-old", steps=old, facts={"sdk": "1.1.0"}))
    send(api, [{"event": "launch", "message": "build 8"}])  # other lines in between
    send(api, check_lines("run-new", steps=STEPS[:3], summary=False))
    out = run_cli(deps, monkeypatch, capsys)
    assert "run-new" in out and "run-old" not in out
    assert "Not registered" not in out and "1.1.0" not in out
    assert "3 passed, 0 failed, 0 skipped" in out
    assert "still be running" in out


def test_a_step_logged_twice_counts_once(deps):
    lines = check_lines("r", steps=[("photo", "fail", "1", "Timed out")], summary=False)
    lines.append(
        {"source": "glasses_check", "event": "photo", "data": {"result": "pass", "run": "r"}}
    )
    for line in lines:
        deps.conn.execute(
            "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
            " VALUES ('2026-12-25T10:00:00', NULL, 'info', ?, ?, ?, ?)",
            (line["source"], line["event"], line.get("message", ""), json.dumps(line["data"])),
        )
    out = glasses_check.render(glasses_check.latest_run(deps.conn))
    assert "1 passed, 0 failed, 0 skipped" in out


def test_a_run_id_sent_as_a_number_is_still_found(api, deps):
    send(api, check_lines("old"))
    send(api, check_lines(5))  # type: ignore[arg-type]
    rows = glasses_check.latest_run(deps.conn)
    assert len(rows) == len(STEPS) + 2
    assert "No glasses check yet" not in glasses_check.render(rows)
