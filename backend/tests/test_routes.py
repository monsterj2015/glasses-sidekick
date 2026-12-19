"""Cost-ordered routing: free, then the fast model, then the smart one (SPEC section 5)."""

from dataclasses import replace

from fastapi.testclient import TestClient

from sidekick import routes
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.modes.ask import AskAnswer, FirstTry
from sidekick.pipeline import Deps, handle_command

from .conftest import spend
from .test_receipt import receipt

AUTH = {"Authorization": "Bearer test-token"}


def ladder(deps, fake) -> Deps:
    """The same deps with cost-ordered routing switched on."""
    settings = replace(deps.settings, cost_routing=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def test_a_rule_answer_is_reported_as_free(deps, fake):
    reply = handle_command(deps, "how much did I spend this week", [])
    assert reply.data["route"] == {
        "step": "free",
        "label": "No model (free)",
        "models": [],
        "calls": 0,
    }
    assert reply.data["cost_usd"] == 0 and fake.calls == []


def test_a_quick_question_is_reported_as_the_fast_model(deps, fake):
    fake.answers = [AskAnswer(speech="About 105.", full="A medium banana has about 105 calories.")]
    reply = handle_command(deps, "what is this", [])
    route = reply.data["route"]
    assert route["step"] == "fast" and route["label"] == "Haiku 5.5"
    assert route["models"] == ["claude-haiku-5-5"] and route["calls"] == 1
    assert reply.data["cost_usd"] > 0


def test_a_receipt_is_reported_as_the_smart_model(deps, fake, photo):
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])
    assert reply.data["route"]["step"] == "smart"
    assert reply.data["route"]["label"] == "Sonnet 5.5"


def test_with_the_flag_off_an_open_question_never_reaches_the_smart_model(deps, fake):
    fake.answers = [AskAnswer(speech="It depends.", full="It depends on the lease.")]
    handle_command(deps, "what is this", [])
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5"]
    assert fake.calls[0].schema is AskAnswer


def test_the_fast_model_answers_when_it_can(deps, fake):
    on = ladder(deps, fake)
    fake.answers = [FirstTry(pass_up=False, speech="It's a fern.", full="A Boston fern.")]
    reply = handle_command(on, "what is this", [])
    assert reply.speech == "It's a fern." and reply.display == "A Boston fern."
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5"]
    assert reply.data["route"]["step"] == "fast" and not reply.data["route"]["escalated"]


def test_a_question_the_fast_model_passes_up_goes_to_the_smart_model(deps, fake):
    on = ladder(deps, fake)
    fake.answers = [
        FirstTry(pass_up=True, speech="", full=""),
        AskAnswer(speech="Clause four says no.", full="Clause 4 forbids subletting."),
    ]
    heard = []
    reply = handle_command(on, "what is this", [], on_speech=heard.append)
    assert reply.speech == "Clause four says no."
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5", "claude-sonnet-5-5"]
    # Nothing from the try that passed was spoken, and the real answer was spoken once.
    assert heard == ["Clause four says no."]
    route = reply.data["route"]
    assert route["step"] == "smart" and route["escalated"] and route["calls"] == 2
    # Both calls are paid for and both are counted.
    spent = deps.conn.execute("SELECT COUNT(*), SUM(cost_usd) FROM usage").fetchone()
    assert spent[0] == 2 and abs(spent[1] - reply.data["cost_usd"]) < 1e-9


def test_the_smart_model_is_not_used_once_the_budget_warning_has_started(deps, fake):
    settings = replace(deps.settings, cost_routing=True, monthly_budget_usd=0.001)
    on = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    spend(deps, 0.00085)
    fake.answers = [FirstTry(pass_up=True, speech="", full="")]
    reply = handle_command(on, "what is this", [])
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5"]
    assert "budget" in reply.speech


def test_the_dashboard_shows_the_route_per_command_and_per_month(deps, fake):
    fake.answers = [AskAnswer(speech="About 105.", full="About 105 calories.")]
    handle_command(deps, "what is this", [])
    handle_command(deps, "how much did I spend this week", [])
    web = TestClient(create_app(deps))
    web.post("/login", data={"token": "test-token"})
    page = web.get("/usage").text
    assert "This month by route" in page and "No model (rules, SQL)" in page
    assert "SIDEKICK_COST_ROUTING=1" in page
    steps = {s["step"]: s for s in routes.month_by_step(deps.conn, deps.settings, "2000-01-01")}
    assert steps["free"]["commands"] == 1 and steps["fast"]["commands"] == 1
    assert steps["fast"]["cost"] > 0 and steps["smart"]["commands"] == 0
    assert "Haiku 5.5" in web.get("/").text


def test_model_labels():
    assert routes.model_label("claude-haiku-5-5") == "Haiku 5.5"
    assert routes.model_label("claude-sonnet-5") == "Sonnet 5"
    assert routes.model_label("something-else") == "something-else"


def test_a_passed_up_answer_is_kept_when_the_smart_models_day_is_used_up(deps, fake):
    """Round C's per-model caps: Sonnet's $0.60 spent today must not lose Haiku's answer."""
    from sidekick.db import now_iso

    on = ladder(deps, fake)
    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens, cache_write_tokens,"
        " cache_read_tokens, cost_usd) VALUES (?, 'test', 'claude-sonnet-5-5', 0, 0, 0, 0, 0.61)",
        (now_iso(),),
    )
    fake.answers = [FirstTry(pass_up=True, speech="Probably a fern.", full="Likely a fern.")]
    reply = handle_command(on, "what is this", [])
    assert reply.speech == "Probably a fern."
    assert [c.model for c in fake.calls] == ["claude-haiku-5-5"]


def test_the_escalated_call_says_why_it_moved_up(deps, fake):
    on = ladder(deps, fake)
    fake.answers = [
        FirstTry(pass_up=True, speech="", full=""),
        AskAnswer(speech="Clause four says no.", full="Clause 4 forbids subletting."),
    ]
    reply = handle_command(on, "what is this", [])
    assert reply.data["route"]["reason"] == (
        "a quick answer; moved up because the quick model passed it up"
    )
