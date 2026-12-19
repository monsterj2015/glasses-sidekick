"""Router, budget guard, cost logging, image handling and the ask mode."""

from __future__ import annotations

import io

from PIL import Image

from sidekick.claude_client import ClaudeError, Usage, cost_of, price_for
from sidekick.config import DEFAULT_PRICES
from sidekick.images import downscale, encode_for_claude, load_image
from sidekick.modes import MODES
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import handle_command
from sidekick.router import intent_schema, match_keywords, route, router_prompt

from .conftest import spend
from .test_receipt import receipt


def intent(mode: str):
    return intent_schema(MODES)(mode=mode)


# Router


def test_keyword_rule_routes_without_a_model_call(deps, fake):
    assert route("Log this RECEIPT please", deps.claude) == "receipt"
    assert fake.calls == []


def test_no_keyword_falls_back_to_the_fast_model(deps, fake):
    fake.answers = [intent("receipt")]
    assert route("add what I just paid to my expenses", deps.claude) == "receipt"
    (call,) = fake.calls
    assert call.model == deps.settings.fast_model
    assert call.images == []


def test_router_defaults_to_ask(deps, fake):
    fake.answers = [intent("ask"), ClaudeError("down")]
    assert route("what is this bird?", deps.claude) == "ask"
    assert route("what is this bird?", deps.claude) == "ask"  # model failed: still ask
    assert route("", deps.claude) == "ask"


def test_router_prompt_is_stable_and_lists_every_mode_the_model_may_pick():
    assert router_prompt(MODES) == router_prompt(MODES)
    for name, mode in MODES.items():
        assert (f"- {name}:" in router_prompt(MODES)) == mode.routable, name
    assert match_keywords("what is this bird") is None


# Ask mode


def test_ask_mode_end_to_end(deps, fake, photo):
    # No keyword rule fits, so the fast model picks the mode and then answers.
    fake.answers = [intent("ask"), AskAnswer(speech="About 105.", full="A banana: 105 kcal.")]
    reply = handle_command(deps, "I wonder how many calories a banana has", [photo])

    assert reply.speech == "About 105."
    assert reply.display == "A banana: 105 kcal."
    assert reply.data["mode"] == "ask"
    assert [c.model for c in fake.calls] == [deps.settings.fast_model] * 2


def test_a_plain_question_about_what_is_in_view_skips_the_routing_call(deps, fake, photo):
    fake.answers = [AskAnswer(speech="It's a robin.", full="An American robin.")]
    reply = handle_command(deps, "what bird is this?", [photo])

    assert reply.speech == "It's a robin."
    assert reply.data["mode"] == "ask"
    assert len(fake.calls) == 1, "one model call, not two"
    # A keyword rule still wins over the shortcut.
    assert route("is this a good price?", deps.claude) == "compare"


# Cost and budget


def test_cost_uses_the_price_table():
    usage = Usage(input_tokens=1_000_000, output_tokens=100_000, cache_read_tokens=1_000_000)
    sonnet = price_for("claude-sonnet-5-5", DEFAULT_PRICES)
    assert cost_of(usage, sonnet) == 2.00 + 1.00 + 0.10
    # A fallback answer from the previous Sonnet is priced as that model.
    assert price_for("claude-sonnet-5", DEFAULT_PRICES) is DEFAULT_PRICES["claude-sonnet-5"]
    assert price_for("some-unknown-model", DEFAULT_PRICES) is None


def test_every_call_is_logged_with_its_cost(deps, fake, photo):
    fake.usage = Usage(input_tokens=2000, output_tokens=500)
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])

    row = deps.conn.execute("SELECT * FROM usage").fetchone()
    assert (row["purpose"], row["model"]) == ("receipt", "claude-sonnet-5-5")
    assert (row["input_tokens"], row["output_tokens"]) == (2000, 500)
    expected = (2000 * 2.00 + 500 * 10.00) / 1_000_000
    assert abs(row["cost_usd"] - expected) < 1e-12
    assert reply.data["cost_usd"] == round(expected, 6)
    assert row["capture_id"] == reply.data["capture_id"]


def test_no_warning_below_80_percent(deps, fake, photo):
    spend(deps, 11.0)
    fake.answers = [receipt()]
    assert handle_command(deps, "log this receipt", [photo]).speech.endswith("Saved.")


def test_warning_from_80_percent(deps, fake, photo):
    spend(deps, 12.5)
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])
    assert reply.speech.endswith("Heads up: 83% of this month's Claude budget is used.")
    assert reply.data["saved"] is True


def test_at_100_percent_non_essential_calls_are_refused_with_the_reason(deps, fake, photo):
    spend(deps, 15.0)
    reply = handle_command(deps, "what bird is this?", [photo])

    assert "$15 Claude budget is used up" in reply.speech
    assert reply.data["refused"] == "budget"
    assert fake.calls == []  # neither the router model nor the mode was called
    assert not deps.settings.images_dir.exists()  # and the photo was not kept


def test_at_100_percent_receipts_still_work(deps, fake, photo):
    spend(deps, 15.0)
    fake.answers = [receipt()]
    reply = handle_command(deps, "log this receipt", [photo])
    assert reply.data["saved"] is True
    assert "Heads up" in reply.speech


def test_last_months_spend_does_not_count(deps):
    from datetime import UTC, datetime

    from sidekick import budget

    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens,"
        " cache_write_tokens, cache_read_tokens, cost_usd)"
        " VALUES ('2026-11-30T23:59:59+00:00', 'test', 'm', 0, 0, 0, 0, 14.0)"
    )
    now = datetime(2026, 12, 14, tzinfo=UTC)
    assert budget.month_spend(deps.conn, now) == 0.0


# Images


def test_downscale_caps_the_long_edge_and_never_enlarges():
    assert downscale(Image.new("RGB", (4000, 3000)), 1024).size == (1024, 768)
    assert downscale(Image.new("RGB", (300, 400)), 1024).size == (300, 400)


def test_stored_and_sent_images_carry_no_exif():
    src = Image.new("RGB", (800, 600), "white")
    exif = Image.Exif()
    exif[0x010F] = "CameraMaker"  # Make
    exif[0x0112] = 6  # Orientation: rotate 90 degrees
    buf = io.BytesIO()
    src.save(buf, format="JPEG", exif=exif)

    img = load_image(buf.getvalue())
    assert img.size == (600, 800)  # the rotation was applied
    encoded = encode_for_claude(img, 1024)
    import base64

    sent = Image.open(io.BytesIO(base64.b64decode(encoded.data)))
    assert len(sent.getexif()) == 0
    assert encoded.media_type == "image/jpeg"


def test_unreadable_image_gives_a_spoken_error(deps, fake):
    reply = handle_command(deps, "log this receipt", [b"not an image"])
    assert reply.speech == "I couldn't open that photo."
    assert fake.calls == []
