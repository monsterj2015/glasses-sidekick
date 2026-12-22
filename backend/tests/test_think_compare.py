"""Think hard, side by side: answers stay unlabelled until one is picked, and a run stops at
its limit and goes on later."""

from __future__ import annotations

from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from sidekick import think_compare
from sidekick.app import create_app
from sidekick.fake_claude import FakeBackend
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import build_deps


@pytest.fixture
def ready(settings):
    fake = FakeBackend(
        responder=lambda call: AskAnswer(speech=f"Said by {call.effort}.", full="Why."),
        titles=("Weighing it",),
    )
    return replace(settings, bearer_token="t"), fake


def test_a_run_stops_at_its_limit_and_the_next_goes_on(ready):
    settings, fake = ready
    rows, spent = think_compare.run(settings, fake, limit=0.0)
    assert [r["name"] for r in rows] == ["Loan math"] and spent > 0
    assert {a["model"] for a in rows[0]["answers"]} == {settings.plan_model, settings.deep_model}
    assert all(a["titles"] == 1 for a in rows[0]["answers"])
    assert {c.effort for c in fake.calls} == {"high"}
    rows, _ = think_compare.run(settings, fake, limit=9.0)
    assert [r["name"] for r in rows] == [name for name, _ in think_compare.QUESTIONS]


def test_the_page_names_the_models_only_after_a_pick(ready):
    settings, fake = ready
    think_compare.run(settings, fake, limit=0.0)
    web = TestClient(create_app(build_deps(settings, fake)))
    web.post("/compare/0/1", follow_redirects=False)
    assert think_compare.load(settings.data_dir)[0]["picked"] is None, "needs a sign-in"
    web.post("/login", data={"token": "t"})
    before = web.get("/compare").text
    assert "Answer A" in before and "Opus" not in before and "Fable" not in before
    assert " s · $" not in before, "time and cost would give the model away"
    assert web.post("/compare/0/1", follow_redirects=False).status_code == 303
    after = web.get("/compare").text
    assert "Opus 5.6" in after and "Fable 5.2" in after and "All picked" in after
    assert web.post("/compare/9/0", follow_redirects=False).status_code == 404
