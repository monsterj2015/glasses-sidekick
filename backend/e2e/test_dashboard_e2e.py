"""The dashboard in a real browser (Playwright, Chromium), with screenshots.

Runs only with SIDEKICK_E2E=1 and the `e2e` extra installed (CI's dashboard job):

    pip install -e "backend[dev,e2e]"
    python -m playwright install chromium
    SIDEKICK_E2E=1 pytest backend/e2e

The server runs in this process on a free local port, on a new folder of made-up data (the
screenshot tour's fortnight plus a night of chief briefs and tuning proposals), with
FakeClaude, so nothing costs anything and nothing leaves the machine. Screenshots go to
backend/e2e/screenshots (CI keeps them as an artifact).
"""

from __future__ import annotations

import io
import json
import os
import socket
import threading
import time
from dataclasses import replace
from pathlib import Path

import pytest
from PIL import Image

if os.environ.get("SIDEKICK_E2E") != "1":
    pytest.skip("browser tests run with SIDEKICK_E2E=1", allow_module_level=True)

sync_api = pytest.importorskip("playwright.sync_api")
uvicorn = pytest.importorskip("uvicorn")

from sidekick import think_compare  # noqa: E402
from sidekick.app import create_app  # noqa: E402
from sidekick.chief import ChiefBrief  # noqa: E402
from sidekick.config import Settings  # noqa: E402
from sidekick.db import now_iso  # noqa: E402
from sidekick.demo_data import seed_tour  # noqa: E402
from sidekick.fake_claude import FakeBackend, demo_responder  # noqa: E402
from sidekick.pipeline import build_deps  # noqa: E402

TOKEN = "e2e-token"
SHOTS = Path(__file__).parent / "screenshots"


def seed_extras(conn) -> None:
    day = time.strftime("%Y-%m-%d")
    for model, text in (
        (
            "claude-opus-5-6",
            "Send Priya the lab report before noon; the gym sign-up closes Friday.",
        ),
        ("claude-fable-5-2", "Two things today: the lab report for Priya, then the gym form."),
    ):
        brief = ChiefBrief(brief=text, today=["Lab report to Priya"], watch=["Gym sign-up"])
        conn.execute(
            "INSERT INTO chief_runs (day, model, batch_id, status, started_at, finished_at,"
            " brief_json, cost_usd) VALUES (?, ?, 'b', 'done', ?, ?, ?, 0.012)",
            (day, model, now_iso(), now_iso(), brief.model_dump_json()),
        )
        # What the two briefs cost, so Usage shows the plan and deep rows.
        conn.execute(
            "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens,"
            " cache_write_tokens, cache_read_tokens, cost_usd, reason)"
            " VALUES (?, 'chief', ?, 3000, 400, 0, 0, 0.012, 'the nightly chief of staff')",
            (now_iso(), model),
        )
    for kind, key, value, pattern, mode, evidence in (
        ("tuning", "end_silence_s", "1.2", "", "", "Commands were cut off mid-sentence 9 times."),
        ("route_rule", "", "", "how much is a", "compare", "12 of 12 went to compare."),
    ):
        conn.execute(
            "INSERT INTO tuning_proposals (run_id, created_at, kind, key, value, phrase, mode,"
            " evidence, status) VALUES (NULL, ?, ?, ?, ?, ?, ?, ?, 'proposed')",
            (now_iso(), kind, key, value, pattern, mode, evidence),
        )
    conn.commit()


def coach_command(deps) -> None:
    """One real coach command (the first cube face) through FakeClaude, so its diagram is on
    the Coach page."""
    from sidekick.coach.cube import CubeFace
    from sidekick.pipeline import handle_command

    deps.claude.backend.responder = None
    deps.claude.backend.answers = [
        CubeFace(
            cube_in_view=True,
            stickers=["red", "white", "blue", "orange", "green", "yellow", "green", "red", "white"],
        )
    ]
    blank = io.BytesIO()
    Image.new("RGB", (300, 300), "white").save(blank, format="JPEG")
    handle_command(deps, "help me solve this cube", [blank.getvalue()])
    deps.claude.backend.responder = demo_responder


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


@pytest.fixture(scope="module")
def server(tmp_path_factory):
    folder = tmp_path_factory.mktemp("data")
    conn = seed_tour(folder)
    seed_extras(conn)
    conn.close()
    said = (
        ("claude-fable-5-2", "Refinance only if you pay it off early.", 14.2, 0.055),
        ("claude-opus-5-6", "Yes, by a little: about 300 dollars in all.", 9.8, 0.027),
    )
    think_compare._save(
        folder,
        [
            {
                "name": "Loan math",
                "question": "whether to refinance my car.",
                "answers": [
                    {
                        "model": m,
                        "speech": s,
                        "full": "The sums.\n\n1. Now\n2. After",
                        "seconds": t,
                        "cost": c,
                    }
                    for m, s, t, c in said
                ],
                "picked": None,
            }
        ],
    )
    settings = replace(
        Settings(bearer_token=TOKEN, data_dir=folder), chief=True, self_tuning=True, coach=True
    )
    deps = build_deps(settings, FakeBackend(responder=demo_responder))
    coach_command(deps)
    port = free_port()
    config = uvicorn.Config(create_app(deps), host="127.0.0.1", port=port, log_level="warning")
    srv = uvicorn.Server(config)
    thread = threading.Thread(target=srv.run, daemon=True)
    thread.start()
    deadline = time.monotonic() + 20
    while not srv.started:
        if time.monotonic() > deadline:
            raise RuntimeError("the dashboard did not start within 20 s")
        time.sleep(0.05)  # waiting on uvicorn's own started flag, which has no event to await
    yield {"url": f"http://127.0.0.1:{port}", "data": folder, "deps": deps}
    srv.should_exit = True
    thread.join(timeout=10)


@pytest.fixture(scope="module")
def page(server):
    SHOTS.mkdir(exist_ok=True)
    with sync_api.sync_playwright() as pw:
        browser = pw.chromium.launch()
        context = browser.new_context(viewport={"width": 1280, "height": 900})
        tab = context.new_page()
        tab.goto(server["url"] + "/login")
        tab.fill("input[name=token]", TOKEN)
        tab.click("text=Sign in")
        tab.wait_for_url(server["url"] + "/")
        yield tab
        browser.close()


def shot(tab, name: str) -> None:
    tab.screenshot(path=str(SHOTS / f"{name}.png"), full_page=True)


def test_usage_shows_spend_by_model(page, server):
    page.goto(server["url"] + "/usage")
    sync_api.expect(page.locator("h1")).to_contain_text("Budget")
    # The nightly chief's spend shows by purpose, on both of its models.
    sync_api.expect(page.get_by_role("cell", name="chief", exact=True)).to_have_count(2)
    shot(page, "usage")


def test_the_chief_page_shows_both_briefs_and_takes_a_pick(page, server):
    page.goto(server["url"] + "/chief")
    runs = page.get_by_test_id("chief-run")
    sync_api.expect(runs).to_have_count(2)
    sync_api.expect(runs.get_by_text("Opus 5.6", exact=True)).to_be_visible()
    sync_api.expect(runs.get_by_text("Fable 5.2", exact=True)).to_be_visible()
    shot(page, "chief-before-pick")
    runs.nth(1).get_by_role("button", name="This one was better").click()
    sync_api.expect(page.get_by_text("Picked", exact=True)).to_have_count(1)
    sync_api.expect(page.get_by_role("button", name="This one was better")).to_have_count(1)
    shot(page, "chief-picked")


def test_think_hard_side_by_side_names_the_models_after_a_pick(page, server):
    page.goto(server["url"] + "/chief")
    page.get_by_role("link", name="Think hard, side by side").click()
    answers = page.get_by_test_id("compare-answer")
    sync_api.expect(answers).to_have_count(2)
    sync_api.expect(page.get_by_text("Fable 5.2")).to_have_count(0)
    shot(page, "compare-before-pick")
    answers.nth(1).get_by_role("button", name="This one is better").click()
    sync_api.expect(answers.get_by_text("Opus 5.6", exact=True)).to_be_visible()
    sync_api.expect(page.get_by_text("Picked", exact=True)).to_have_count(1)
    shot(page, "compare-picked")


def test_a_tuning_proposal_is_approved_then_undone(page, server):
    page.goto(server["url"] + "/tuning")
    sync_api.expect(page.get_by_test_id("proposal")).to_have_count(2)
    shot(page, "tuning-proposed")
    row = page.get_by_test_id("proposal").filter(has_text="end_silence_s")
    row.get_by_role("button", name="Approve").click()
    row = page.get_by_test_id("proposal").filter(has_text="end_silence_s")
    sync_api.expect(row).to_contain_text("approved")
    tuning = json.loads((server["data"] / "tuning.json").read_text())
    assert tuning["end_silence_s"] == 1.2
    assert server["deps"].tuning.end_silence_s == 1.2
    shot(page, "tuning-approved")
    row.get_by_role("button", name="Undo").click()
    row = page.get_by_test_id("proposal").filter(has_text="end_silence_s")
    sync_api.expect(row).to_contain_text("undone")
    assert server["deps"].tuning.end_silence_s == 1.0
    shot(page, "tuning-undone")


def test_the_coach_page_shows_the_diagram_it_drew(page, server):
    page.goto(server["url"] + "/coach")
    diagram = page.get_by_test_id("diagram")
    sync_api.expect(diagram).to_have_count(1)
    sync_api.expect(diagram).to_contain_text("help me solve this cube")
    # The PNG loaded: a broken image has no natural width.
    width = diagram.locator("img").evaluate("img => img.complete && img.naturalWidth")
    assert width == 1200
    shot(page, "coach")
