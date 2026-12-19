"""scripts/promote.py and scripts/tested.py: main moves only to a green work commit."""

import importlib.util
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]


def _load(name: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


promote = _load("promote")
tested = _load("tested")
PATTERNS = promote.ios_paths((ROOT / ".github/workflows/ios.yml").read_text(encoding="utf-8"))


def run(sha, conclusion="success", status="completed", id=1, event="push"):
    return {
        "databaseId": id,
        "headSha": sha,
        "status": status,
        "conclusion": conclusion,
        "event": event,
    }


def decide(backend, ios, changed=(), head="h"):
    return promote.decide(
        head, backend, ios, lambda sha: list(changed), lambda a, b: True, PATTERNS
    )


def test_the_ios_paths_are_read_from_the_workflow():
    assert "ios/**" in PATTERNS
    assert "backend/sidekick/app.py" in PATTERNS
    assert "workflow_dispatch:" not in PATTERNS
    assert promote.starts_ios("ios/Sidekick/App/AppModel.swift", PATTERNS)
    assert promote.starts_ios("fixtures/contract/x.json", PATTERNS)
    assert not promote.starts_ios("PROGRESS.md", PATTERNS)
    assert not promote.starts_ios("backend/sidekick/promises.py", PATTERNS)


def test_both_green_on_the_commit_moves_main():
    assert decide([run("h")], [run("h", id=7)]) == (True, "backend green; iOS run 7 green")


def test_an_earlier_green_ios_run_counts_when_nothing_since_starts_ios():
    ok, _ = decide(
        [run("h")], [run("old", id=6)], changed=["PROGRESS.md", "backend/sidekick/report.py"]
    )
    assert ok


def test_an_ios_change_since_the_last_ios_run_holds_main_back():
    ok, why = decide([run("h")], [run("old", id=6)], changed=["ios/Sidekick/App/AppModel.swift"])
    assert not ok and "older than a change to ios/" in why


@pytest.mark.parametrize(
    ("backend", "ios", "words"),
    [
        ([], [run("h")], "no backend run"),
        ([run("h", status="in_progress", conclusion=None)], [run("h")], "still going"),
        ([run("h", conclusion="failure")], [run("h")], "ended failure"),
        ([run("h")], [run("h", status="in_progress", conclusion=None)], "still going"),
        ([run("h")], [run("h", conclusion="cancelled")], "ended cancelled"),
        ([run("h")], [], "no iOS run"),
    ],
)
def test_anything_short_of_green_holds_main_back(backend, ios, words):
    ok, why = decide(backend, ios)
    assert not ok and words in why


def test_a_run_started_by_hand_does_not_count():
    # A release-channel or a few-tests run ends "success" without running every test.
    ok, why = decide([run("h")], [run("h", id=9, event="workflow_dispatch")])
    assert not ok and "no iOS run" in why
    ok, _ = decide([run("h")], [run("h", id=9, event="workflow_dispatch"), run("h", id=8)])
    assert ok


def test_a_run_on_a_commit_that_is_not_in_work_is_ignored():
    ok, why = promote.decide(
        "h", [run("h")], [run("elsewhere")], lambda sha: [], lambda a, b: False, PATTERNS
    )
    assert not ok and "no iOS run" in why


def test_a_tested_tag_is_named_after_a_run_id_only():
    assert tested.tag_name("50473084734") == "tested-50473084734"
    with pytest.raises(SystemExit):
        tested.tag_name("main; rm -rf")


def test_ci_minutes_add_up_each_jobs_own_time():
    minutes = _load("ci_minutes")
    jobs = [
        {"startedAt": "2026-12-19T10:00:00Z", "completedAt": "2026-12-19T10:30:00Z"},
        {"startedAt": "2026-12-19T10:00:00Z", "completedAt": "2026-12-19T10:12:30Z"},
        # Skipped jobs have no real start.
        {"startedAt": "0001-01-01T00:00:00Z", "completedAt": "0001-01-01T00:00:00Z"},
        {"startedAt": None, "completedAt": None},
    ]
    assert minutes.job_minutes(jobs) == 42.5
