"""The modes added after receipt and ask. FakeClaude answers, so nothing here costs money."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import pytest

from sidekick import brain_job, forget
from sidekick.brain_job import BrainFindings, Finding
from sidekick.claude_client import guarded
from sidekick.modes.compare import Offer, PriceReport
from sidekick.modes.find import Spot
from sidekick.modes.games import GameTurn
from sidekick.modes.glance import GlanceAnswer, ModelCard
from sidekick.modes.inventory import InventoryScan, SeenItem
from sidekick.modes.pet import PetCheck
from sidekick.modes.plant import PlantCheck
from sidekick.modes.util import join_words, key, parse_due, today
from sidekick.pipeline import handle_command, store_frame
from sidekick.router import match_keywords

from .conftest import spend
from .test_core import intent
from .test_receipt import receipt


def say(deps, text, photo=None, **kw):
    return handle_command(deps, text, [photo] if photo else [], **kw)


# Routing by keyword


@pytest.mark.parametrize(
    ("text", "mode"),
    [
        ("forget that", "forget"),
        ("Sidekick, forget today", "forget"),
        ("save that", "note"),
        ("Sidekick, save that", "note"),
        ("show me my shopping list", "glance"),
        ("show me the last receipt", "glance"),
        ("trivia about this", "games"),
        ("let's play I spy", "games"),
        ("quiz me on bond duration", "games"),
        ("what did I miss?", "brain"),
        ("remind me to call mom tomorrow", "brain"),
        ("log this receipt", "receipt"),
        ("inventory the fridge", "inventory"),
        ("add eggs to my shopping list", "inventory"),
        ("check my plant", "plant"),
        ("I watered the fern", "plant"),
        ("compare this", "compare"),
        ("is this a good price?", "compare"),
        ("check on Biscuit", "pet"),
        ("remember my keys are here", "find"),
        ("where are my keys?", "find"),
        ("where did I leave my wallet", "find"),
    ],
)
def test_keywords_route_each_mode(text, mode):
    assert match_keywords(text) == mode


def test_plain_questions_have_no_keyword_rule():
    for text in ("what is this bird", "how tall is that building", "translate this sign"):
        assert match_keywords(text) is None


# Helpers


def test_key_ignores_filler_and_plurals():
    assert key("My Keys") == key("the key") == "key"
    assert join_words(["a", "b", "c"]) == "a, b and c"
    assert join_words(list("abcdef"), limit=2) == "a, b and 4 more"


def test_parse_due_understands_simple_phrases():
    monday = datetime(2026, 12, 14).date()
    assert parse_due("call mom tomorrow", monday) == ("call mom", "2026-12-15")
    assert parse_due("pay rent in 3 days", monday) == ("pay rent", "2026-12-17")
    assert parse_due("the form on friday", monday) == ("the form", "2026-12-18")
    assert parse_due("the dentist form", monday) == ("the dentist form", None)


# find


def test_remember_five_items_and_find_each_with_its_photo(deps, fake, photo):
    spots = {
        "keys": "on the hall table by the lamp",
        "passport": "top drawer of the desk",
        "bike lock": "hook behind the garage door",
        "charger": "left pocket of the backpack",
        "umbrella": "under the coat rack",
    }
    ids = {}
    for item, place in spots.items():
        fake.answers = [Spot(place=place)]
        r = say(deps, f"remember my {item} are here", photo)
        assert r.data["saved"] and r.data["place"] == place
        ids[item] = r.data["capture_id"]
    calls = len(fake.calls)
    for item, place in spots.items():
        r = say(deps, f"where are my {item}?")
        assert place in r.speech
        assert r.data["photo_capture_id"] == ids[item]
    assert len(fake.calls) == calls, "looking something up needs no model call"


def test_remember_with_a_spoken_place_needs_no_model(deps, fake):
    r = say(deps, "remember that my passport is in the top drawer")
    assert r.data["place"] == "in the top drawer" and fake.calls == []
    assert "in the top drawer" in say(deps, "where's my passport").speech


def test_newest_spot_wins_and_unknown_items_say_so(deps, fake):
    say(deps, "remember my keys are in the bowl")
    say(deps, "remember my keys are in my jacket")
    assert "in my jacket" in say(deps, "where are my keys").speech
    assert say(deps, "where is my drill").data["found"] == 0


def test_memory_frames_are_deduplicated_and_searchable(deps, photo):
    import io

    from PIL import Image

    first = store_frame(deps, photo, ["desk", "laptop", "water bottle"], None, "office")
    assert first["stored"]
    assert store_frame(deps, photo, ["desk"], None, "office") == {
        "stored": False,
        "reason": "near_duplicate",
    }
    buf = io.BytesIO()
    img = Image.new("RGB", (300, 400), "white")
    for x in range(0, 300, 20):
        img.paste((0, 0, 0), (x, 0, x + 10, 400))
    img.save(buf, format="JPEG")
    assert store_frame(deps, buf.getvalue(), ["umbrella"], None, "hallway")["stored"]
    r = say(deps, "where is my water bottle")
    assert r.data["from_memory_frame"] and r.data["photo_capture_id"] == first["capture_id"]


# inventory


def scan(*names):
    return InventoryScan(items=[SeenItem(name=n, count=1) for n in names], note=None)


def test_inventory_lists_items_then_reports_what_changed(deps, fake, photo):
    fake.answers = [scan("eggs", "milk", "butter")]
    r = say(deps, "inventory the fridge", photo)
    assert r.speech == "3 items in the fridge."
    fake.answers = [scan("milk", "butter", "yogurt")]
    r = say(deps, "inventory the fridge", photo)
    assert r.data["added"] == ["yogurt"] and r.data["removed"] == ["eggs"]
    assert "Out of eggs since" in r.speech and "New: yogurt." in r.speech


def test_inventory_locations_are_separate_and_need_a_photo(deps, fake, photo):
    fake.answers = [scan("hammer"), scan("rice")]
    say(deps, "inventory my toolbox", photo)
    r = say(deps, "inventory the pantry", photo)
    assert r.data["removed"] == [] and r.data["added"] == []
    assert "photo" in say(deps, "inventory the fridge").speech


def test_shopping_list_add_read_remove(deps, fake):
    assert (
        say(deps, "add eggs and oat milk to my shopping list").speech == "Added eggs and oat milk."
    )
    assert "already on the list" in say(deps, "add eggs to my shopping list").speech
    assert say(deps, "what's on my shopping list").data["shopping_list"] == ["eggs", "oat milk"]
    say(deps, "remove eggs from my shopping list")
    assert say(deps, "read my shopping list").data["shopping_list"] == ["oat milk"]
    assert fake.calls == []


# compare


def test_compare_reports_the_best_of_several_priced_sources(deps, fake, photo):
    fake.answers = [
        "Report: Acme Oats 18 oz. Shop A $4.99, Shop B $3.79, Shop C $4.29.",
        PriceReport(
            product="Acme Rolled Oats 18 oz",
            shelf_price="4.49",
            offers=[
                Offer(store="Shop A", price="4.99", unit_price=None, url="https://a.example/oats"),
                Offer(store="Shop B", price="3.79", unit_price="21c/oz", url="https://b.example/o"),
                Offer(store="Shop C", price="4.29", unit_price=None, url="https://c.example/oats"),
                Offer(store="No link", price="1.00", unit_price=None, url="n/a"),
            ],
            note=None,
        ),
    ]
    fake.sources = ("https://www.a.example/p/1", "https://b.example/", "https://c.example/x")
    r = say(deps, "is this a good price?", photo, barcode="012345678905")
    assert r.speech.startswith("Best price: $3.79 at Shop B, 21c/oz.")
    assert "$0.70 under the shelf price" in r.speech
    assert len(r.data["offers"]) == 3 and all(u.startswith("https://") for u in r.data["links"])
    assert fake.calls[0].web_search and "012345678905" in fake.calls[0].text
    assert not fake.calls[1].web_search
    row = deps.conn.execute("SELECT * FROM watchlist").fetchone()
    assert row["best_price_cents"] == 379 and row["barcode"] == "012345678905"


def test_compare_says_clearly_when_nothing_is_found(deps, fake, photo):
    fake.answers = [
        "I could not identify the product.",
        PriceReport(product=None, shelf_price=None, offers=[], note="The label was unreadable."),
    ]
    r = say(deps, "compare this", photo)
    assert r.speech == "I couldn't find prices for that." and r.data["found"] is False
    assert deps.conn.execute("SELECT COUNT(*) FROM watchlist").fetchone()[0] == 0
    assert "photo" in say(deps, "compare this").speech


# plant


def plant_check(**kw):
    base = {
        "is_plant": True,
        "species": "Monstera deliciosa",
        "confidence": "high",
        "issues": ["lower leaves yellowing, likely overwatering"],
        "care_steps": ["Let the top inch of soil dry out"],
        "water_in_days": 4,
        "speech": "It's a monstera. Ease off the watering.",
    }
    return PlantCheck(**{**base, **kw})


def test_plant_check_builds_a_profile_and_a_watering_reminder(deps, fake, photo):
    # "monstera" has no keyword rule, so the router model picks the mode.
    fake.answers = [intent("plant"), plant_check(), intent("plant"), plant_check(water_in_days=0)]
    r = say(deps, "check my monstera", photo)
    assert r.speech == "It's a monstera. Ease off the watering."
    assert r.data["water_due"] == (today() + timedelta(days=4)).isoformat()
    say(deps, "check my monstera", photo)
    plants = deps.conn.execute("SELECT * FROM plants").fetchall()
    assert len(plants) == 1 and plants[0]["species"] == "Monstera deliciosa"
    open_now = brain_job.open_reminders(deps.conn)
    assert [r["text"] for r in open_now] == ["Water the monstera"]
    assert open_now[0]["due"] == today().isoformat()
    assert say(deps, "I watered the monstera").speech == "Logged: monstera watered."
    assert brain_job.open_reminders(deps.conn) == []


def test_plant_needs_a_plant(deps, fake, photo):
    fake.answers = [plant_check(is_plant=False, species=None, confidence=None, water_in_days=None)]
    assert say(deps, "check my plant", photo).data["saved"] is False
    assert "photo" in say(deps, "check my plant").speech


# pet


def pet_check(**kw):
    base = {
        "sees_animal": True,
        "observations": ["coat looks glossy", "eyes look clear"],
        "bowls": "water bowl about half full",
        "worrying": False,
        "concern": None,
        "speech": "Biscuit looks relaxed and alert.",
    }
    return PetCheck(**{**base, **kw})


def test_pet_check_logs_observations(deps, fake, photo):
    fake.answers = [pet_check(), pet_check()]
    r = say(deps, "check on Biscuit", photo)
    assert r.speech == "Biscuit looks relaxed and alert." and "vet" not in r.speech.lower()
    say(deps, "check on biscuit", photo)
    assert deps.conn.execute("SELECT COUNT(*) FROM pets").fetchone()[0] == 1
    assert deps.conn.execute("SELECT COUNT(*) FROM pet_logs").fetchone()[0] == 2


def test_pet_worry_always_ends_with_a_vet_visit_and_never_a_diagnosis(deps, fake, photo):
    fake.answers = [
        pet_check(
            worrying=True,
            concern="She is holding her back left paw off the ground.",
            speech="Biscuit is keeping weight off one back paw.",
        )
    ]
    r = say(deps, "check on Biscuit", photo)
    assert r.speech.endswith("Worth a vet visit.")
    assert "not a diagnosis" in r.display


# games


def turn(speech, correct=None, over=False, secret=None):
    return GameTurn(speech=speech, answered_correctly=correct, game_over=over, secret=secret)


def test_a_game_keeps_score_and_takes_plain_answers_without_the_router(deps, fake):
    fake.answers = [
        turn("First question: what is the capital of France?"),
        turn("Right, Paris. Next: how many sides has a hexagon?", correct=True),
        turn("No, six. Next: what planet is closest to the sun?", correct=False),
    ]
    assert say(deps, "add milk to my shopping list").data["awaiting_reply"] is False
    started = say(deps, "let's play trivia")
    assert started.data["game"] == "trivia" and started.data["awaiting_reply"] is True
    r = say(deps, "Paris")  # no keyword: goes to the game, not to ask
    assert r.data["mode"] == "games" and (r.data["right"], r.data["asked"]) == (1, 1)
    r = say(deps, "eight")
    assert (r.data["right"], r.data["asked"]) == (1, 2)
    assert "what is the capital of France" in fake.calls[-1].text  # earlier turns are passed on
    assert say(deps, "what's my score").speech == "1 out of 2."
    ended = say(deps, "stop the game")
    assert ended.speech == "Game over. You got 1 out of 2." and not ended.data["awaiting_reply"]
    assert len(fake.calls) == 3


def test_other_commands_still_work_mid_game_and_idle_games_end(deps, fake):
    fake.answers = [turn("I spy something red.", secret="the mug")]
    say(deps, "I spy")
    assert say(deps, "add milk to my shopping list").data["mode"] == "inventory"
    old = (datetime.now(UTC) - timedelta(minutes=20)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE game_state SET updated_at = ?", (old,))
    from sidekick.modes.games import active_game

    assert active_game(deps.conn) is None


def test_game_over_clears_the_game(deps, fake):
    fake.answers = [
        turn("I'm thinking of something.", secret="a kettle"),
        turn("Yes! It was a kettle.", correct=True, over=True),
    ]
    say(deps, "20 questions")
    r = say(deps, "is it a kettle")
    assert r.data["game_over"] and "Final score: 1 out of 1." in r.speech
    assert deps.conn.execute("SELECT COUNT(*) FROM game_state").fetchone()[0] == 0


# brain


def test_remind_me_and_what_did_i_miss_need_no_model(deps, fake):
    r = say(deps, "remind me to call mom tomorrow")
    assert r.data["reminder"] == "Call mom" and r.speech == "I'll remind you tomorrow: Call mom."
    assert r.data["due"] == (today() + timedelta(days=1)).isoformat()
    say(deps, "remind me about the dentist form")
    r = say(deps, "what did I miss?")
    assert [x["text"] for x in r.data["reminders"]] == ["Call mom", "Dentist form"]
    assert "2 things" in r.speech
    assert say(deps, "mark the dentist form done").speech == "Done: Dentist form"
    assert len(say(deps, "what did I miss").data["reminders"]) == 1
    assert fake.calls == []


def seed_fortnight(deps, fake, photo):
    """Ten captures with three follow-ups planted in them."""
    fake.answers = [
        receipt(
            merchant="Best Buy",
            total="129.99",
            category="electronics",
            return_by=(today() + timedelta(days=2)).isoformat(),
        ),
        receipt(merchant="Corner Brew", total="5.25", date="2026-12-01", category="dining"),
        receipt(merchant="Corner Brew", total="6.10", date="2026-12-02", category="dining"),
        scan("eggs", "milk"),
        scan("milk"),
    ]
    say(deps, "log this receipt", photo)
    say(deps, "log this receipt", photo)
    say(deps, "log this receipt", photo)
    say(deps, "inventory the fridge", photo)
    say(deps, "inventory the fridge", photo)
    say(deps, "save that", buffer="I told Priya I'd send her the lab report by Thursday.")
    say(deps, "remember my passport is in the top drawer")
    say(deps, "add oat milk to my shopping list")
    say(deps, "remember that the gym flyer says sign up before the 20th")
    say(deps, "save that", buffer="Nothing much, just thinking out loud about dinner.")


def test_digest_holds_what_the_review_needs_and_nothing_else(deps, fake, photo):
    seed_fortnight(deps, fake, photo)
    digest = brain_job.build_digest(deps.conn)
    assert deps.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0] == 10
    for needle in ("Best Buy", "Return by:", "lab report by Thursday", "Gone: eggs", "oat milk"):
        assert needle in digest
    assert "base64" not in digest and "image_path" not in digest


def test_nightly_review_goes_through_a_batch_and_surfaces_all_three(deps, fake, photo):
    seed_fortnight(deps, fake, photo)
    planted = [
        Finding(
            kind="return_deadline",
            text="Return window at Best Buy closes in two days.",
            due=(today() + timedelta(days=2)).isoformat(),
            capture_ids=[],
        ),
        Finding(
            kind="follow_up",
            text="Send Priya the lab report by Thursday.",
            due=None,
            capture_ids=[],
        ),
        Finding(
            kind="running_low",
            text="You're out of eggs and they aren't on your list.",
            due=None,
            capture_ids=["not-a-real-id"],
        ),
    ]
    fake.batches_done = False
    batch_id = brain_job.submit(deps.conn, deps.claude)
    sent = fake.batches[batch_id]
    assert sent.model == deps.settings.plan_model and sent.schema is BrainFindings
    assert sent.system == guarded(brain_job.SYSTEM_PROMPT) and "lab report" in sent.text
    assert sent.text.startswith("<captured>") and sent.text.endswith("</captured>")
    assert brain_job.collect(deps.conn, deps.claude) is None  # still processing

    fake.batches_done = True
    fake.answers = [BrainFindings(items=planted)]
    assert brain_job.collect(deps.conn, deps.claude) == 3
    assert brain_job.collect(deps.conn, deps.claude) is None  # nothing left queued
    run = deps.conn.execute("SELECT * FROM brain_runs").fetchone()
    assert run["status"] == "done" and run["findings"] == 3

    # Half price: the batch call is logged at 50% of a normal call with the same tokens.
    costs = [r[0] for r in deps.conn.execute("SELECT cost_usd FROM usage WHERE purpose = 'brain'")]
    # The plan tier's model (Opus 5.5) at full price for the same tokens, then halved.
    from sidekick.claude_client import cost_of

    normal = cost_of(fake.usage, deps.settings.prices[deps.settings.plan_model])
    assert costs == [pytest.approx(normal / 2)]

    # Spoken at the next trigger, once.
    fake.answers = [scan("milk")]
    r = say(deps, "inventory the fridge", photo)
    assert r.speech.startswith("Heads up, 3 things. First: Return window at Best Buy")
    fake.answers = [scan("milk")]
    assert not say(deps, "inventory the fridge", photo).speech.startswith("Heads up")
    assert len(say(deps, "what did I miss").data["reminders"]) == 3


def test_review_skips_what_is_already_on_the_list(deps, fake):
    say(deps, "remind me to send Priya the lab report")
    fake.answers = [
        BrainFindings(
            items=[
                Finding(
                    kind="follow_up", text="Send Priya the lab report.", due=None, capture_ids=[]
                ),
                Finding(kind="other", text="Renew the parking permit.", due=None, capture_ids=[]),
            ]
        )
    ]
    assert brain_job.review_now(deps.conn, deps.claude) == 1


def test_a_failed_batch_is_recorded_not_retried_forever(deps, fake):
    from sidekick.claude_client import ClaudeError

    brain_job.submit(deps.conn, deps.claude)
    fake.answers = [ClaudeError("expired")]
    assert brain_job.collect(deps.conn, deps.claude) == 0
    assert deps.conn.execute("SELECT status FROM brain_runs").fetchone()[0] == "failed"


# glance


def test_five_show_me_requests_each_render_the_right_card(deps, fake, photo):
    say(deps, "add eggs to my shopping list")
    fake.answers = [receipt(), Spot(place="on the hall table")]
    say(deps, "log this receipt", photo)
    say(deps, "remember my keys are here", photo)
    calls = len(fake.calls)

    cards = say(deps, "show me my shopping list").data["cards"]
    assert [(c["type"], c["items"]) for c in cards] == [("list", ["eggs"])]

    cards = say(deps, "show me a timer for ten minutes").data["cards"]
    assert cards[0]["type"] == "timer" and cards[0]["seconds"] == 600

    cards = say(deps, "show me the last receipt").data["cards"]
    assert [c["type"] for c in cards] == ["text", "image"] and cards[0]["title"] == "Walmart"

    cards = say(deps, "show me where my keys are").data["cards"]
    assert [c["type"] for c in cards] == ["text", "image"] and "hall table" in cards[0]["body"]

    cards = say(deps, "show me a map of Union Station").data["cards"]
    assert cards[0]["type"] == "map" and cards[0]["query"] == "Union Station"
    assert len(fake.calls) == calls, "cards built from saved data need no model call"


def test_glance_asks_the_model_for_everything_else_and_never_shows_lyrics(deps, fake):
    fake.answers = [
        GlanceAnswer(
            speech="Here's the knot.",
            cards=[
                ModelCard(
                    type="list",
                    title="Bowline",
                    body=None,
                    items=["Make a loop", "Up through", "Round the back", "Back down"],
                    query=None,
                    seconds=None,
                )
            ],
        )
    ]
    r = say(deps, "show me how to tie a bowline")
    assert r.data["cards"][0]["type"] == "list" and r.data["card_size"] == 600
    r = say(deps, "show me the lyrics to this song")
    assert "licensed" in r.data["cards"][0]["body"] and len(fake.calls) == 1


# notes and forgetting


def test_save_that_keeps_the_buffer_text_and_only_text(deps, fake):
    r = say(deps, "Sidekick, save that", buffer="The meeting moved to 3 pm on Friday.")
    assert r.speech == "Saved." and r.data["note"] == "The meeting moved to 3 pm on Friday."
    hit = deps.conn.execute("SELECT capture_id FROM search WHERE text MATCH 'meeting'").fetchone()
    assert hit["capture_id"] == r.data["capture_id"]
    assert say(deps, "save that").data["saved"] is False
    assert fake.calls == []


def two_minutes() -> str:
    """About 2,500 characters of on-device transcript, one time-stamped line per segment."""
    lines = []
    for i in range(40):
        second = 41 + i * 3
        stamp = f"[12:{3 + second // 60:02d}:{second % 60:02d}]"
        lines.append(f"{stamp} Speaker {1 + i % 2}: segment {i} about the garden plan and tools")
    lines.insert(5, "[12:03:56] (sound: door)")
    return "\n".join(lines)


def test_save_that_keeps_a_two_minute_buffer_whole(deps, fake):
    from sidekick import phone_views

    heard = two_minutes()
    assert 2300 < len(heard) < 3000
    r = say(deps, "Sidekick, save that", buffer=heard)
    assert r.speech == "Saved."
    assert r.data["note"] == heard  # whole, times and labels kept, line by line
    assert "segment 0 about" in r.display and "segment 39 about" in r.display
    assert "(sound: door)" in r.display
    assert "12:03 to 12:05" in r.display.splitlines()[0]
    assert r.display.splitlines()[0].startswith("Note saved (")
    row = phone_views.timeline(deps.conn)["days"][0]["items"][0]
    assert row["kind"] == "Note" and row["saved"] is True
    # The Brain title is the first words, never a time stamp or a speaker label.
    assert row["headline"].startswith("Segment 0 about the garden plan")
    assert "[" not in row["headline"] and "Speaker" not in row["headline"]
    # The Brain row shows the whole transcript, a line per segment.
    assert heard in row["display"]
    assert fake.calls == []


def test_save_that_tidies_the_buffer():
    from sidekick.modes.note import clean_buffer, note_title

    messy = "\n  [9:01:02]   Speaker 1:  hello    there \n\n[9:01:05]\n[9:01:06] Speaker 2:\n"
    assert clean_buffer(messy) == "[9:01:02] Speaker 1: hello there"
    assert note_title("[9:01:02] (sound: door)\n[9:01:04] Speaker 1: Pick up milk") == (
        "Pick up milk"
    )
    assert note_title("") == "Note"
    # Too long: the oldest lines go, so the newest words are always kept.
    long = "\n".join(f"[10:00:{i % 60:02d}] line {i} " + "x" * 80 for i in range(100))
    kept = clean_buffer(long, limit=1000)
    assert len(kept) <= 1000 and kept.endswith(long.splitlines()[-1])
    assert kept.splitlines()[0].startswith("[10:00:")


@pytest.mark.parametrize(
    "heard", ["", "   \n\t ", "[12:00:01]\n[12:00:04] Speaker 1:", "[12:00:01] (sound: music)"]
)
def test_save_that_with_nothing_heard_stores_no_note(deps, fake, heard):
    from sidekick import phone_views

    r = say(deps, "save that", buffer=heard)
    assert r.speech == "I didn't catch anything to save." and r.data["saved"] is False
    assert "no note was saved" in r.display
    assert "note" not in r.data
    assert phone_views.timeline(deps.conn)["days"] == []


def test_forget_that_removes_the_last_capture_and_its_photo(deps, fake, photo):
    fake.answers = [receipt()]
    first = say(deps, "log this receipt", photo)
    path = forget.image_file(deps.conn, deps.settings, first.data["capture_id"])
    assert path is not None and path.is_file()
    r = say(deps, "forget that")
    assert r.speech.startswith("Forgot the receipt from ") and r.speech.endswith("and its photo.")
    assert r.data["forgot_id"] == first.data["capture_id"]
    assert not path.exists()
    for table in ("receipts", "receipt_items"):
        assert deps.conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0] == 0
    assert (
        deps.conn.execute("SELECT COUNT(*) FROM search WHERE text MATCH 'walmart'").fetchone()[0]
        == 0
    )
    assert say(deps, "forget that").data["forgot"] == 0  # forget commands don't forget each other


def test_forget_today_leaves_earlier_days(deps, fake, photo):
    say(deps, "remember my keys are in the bowl")
    say(deps, "add eggs to my shopping list")
    old = (datetime.now(UTC) - timedelta(days=3)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE captures SET created_at = ? WHERE mode = 'find'", (old,))
    assert say(deps, "forget today").data["forgot"] == 1
    assert [
        r["mode"] for r in deps.conn.execute("SELECT mode FROM captures ORDER BY created_at")
    ] == [
        "find",
        "forget",
    ]
    assert say(deps, "read my shopping list").data["shopping_list"] == []


def test_retention_deletes_old_photos_and_keeps_the_data(deps, fake, photo):
    fake.answers = [receipt(), receipt(total="9.99")]
    old = say(deps, "log this receipt", photo).data["capture_id"]
    new = say(deps, "log this receipt", photo).data["capture_id"]
    stale = (datetime.now(UTC) - timedelta(days=31)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE captures SET created_at = ? WHERE id = ?", (stale, old))
    old_path = forget.image_file(deps.conn, deps.settings, old)
    assert forget.run_retention(deps.conn, deps.settings, dry_run=True) == 1 and old_path.exists()
    assert forget.run_retention(deps.conn, deps.settings) == 1
    assert not old_path.exists()
    assert forget.image_file(deps.conn, deps.settings, new) is not None
    assert deps.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 2
    assert forget.run_retention(deps.conn, deps.settings) == 0


# Budget


def test_free_commands_still_work_when_the_budget_is_gone(deps, fake, photo):
    spend(deps, 15.0)
    assert say(deps, "add eggs to my shopping list").data.get("refused") is None
    assert say(deps, "where are my keys").data.get("refused") is None
    assert say(deps, "show me my shopping list").data["cards"]
    assert say(deps, "check my plant", photo).data["refused"] == "budget"
    assert say(deps, "compare this", photo).data["refused"] == "budget"
    assert fake.calls == []


def test_stored_reply_data_is_json(deps):
    r = say(deps, "show me a timer for two minutes")
    row = deps.conn.execute("SELECT data_json FROM captures WHERE id = ?", (r.data["capture_id"],))
    assert json.loads(row.fetchone()[0])["cards"][0]["seconds"] == 120


def test_a_notes_title_says_what_the_note_is_about():
    """Round B.3 Part C, item 10: the Dec 18 phone test's note was called by its first words
    heard ("And once online comes out like it's done for"). The title is the sentence that
    says the most, without filler, at most seven words."""
    from sidekick.modes.note import note_title

    heard = (
        "[12:03:41] Speaker 1: And once online comes out like it's done for.\n"
        "[12:03:47] Speaker 1: Um, the gate code for the storage unit is 4412.\n"
        "[12:03:52] Speaker 2: Okay."
    )
    assert note_title(heard) == "The gate code for the storage unit…"
    assert note_title("[9:00:00] Speaker 1: so um basically call Priya about the lab report") == (
        "Call Priya about the lab report"
    )
    assert note_title("[9:00:00] Speaker 1: um. uh.") == "Note"


def test_a_notes_title_keeps_a_mixed_case_first_word():
    from sidekick.modes.note import note_title

    assert note_title("[9:00:00] Speaker 1: iPhone backup finished at noon") == (
        "iPhone backup finished at noon"
    )
