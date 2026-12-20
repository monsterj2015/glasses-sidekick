"""Short spoken replies (Round C fixes, item 6): at most `spoken_words` words out loud, the
rest on the phone, "Want more?" only when there is more, and "tell me more" says it."""

from __future__ import annotations

from dataclasses import replace
from datetime import UTC, datetime, timedelta

from sidekick import brevity
from sidekick.modes import active
from sidekick.modes.ask import AskAnswer
from sidekick.pipeline import handle_command
from sidekick.router import intent_schema

LONG = AskAnswer(
    speech=(
        "That's a monstera. It likes bright light, just not direct sun. Water it when the top "
        "two inches of soil are dry. Wipe the leaves now and then so they can breathe. "
        "In winter it barely grows, so water it about half as often."
    ),
    full="Monstera deliciosa care notes.",
)


def ask(deps, fake, answer, text="how do I look after a monstera", **kw):
    fake.answers = [intent_schema(active(deps.settings))(mode="ask"), answer]
    return handle_command(deps, text, [], **kw)


def test_a_long_answer_is_cut_to_the_limit_and_offers_more(deps, fake):
    reply = ask(deps, fake, LONG)
    # 3 + 8 + 11 words make 22; the next sentence would pass 25.
    assert reply.speech.endswith("Want more?")
    assert brevity.words(reply.speech.removesuffix(" Want more?")) <= 25
    calls = len(fake.calls)

    more = handle_command(deps, "tell me more", [])
    assert more.data["mode"] == "more" and len(fake.calls) == calls, "free: no model"
    said = reply.speech + " " + more.speech
    assert "Water it when the top" in said
    while more.speech.endswith("Want more?"):
        more = handle_command(deps, "go on", [])
        said += " " + more.speech
    assert "half as often" in said
    assert not brevity.asks_more(deps.conn, "tell me more"), "nothing left to say"


def test_a_short_answer_has_no_offer(deps, fake):
    short = AskAnswer(speech="That's a monstera.", full="Monstera deliciosa.")
    reply = ask(deps, fake, short)
    assert reply.speech == "That's a monstera."
    assert not brevity.pending(deps.conn)


def test_the_first_sentence_is_said_whole_however_long(deps, fake):
    one = AskAnswer(speech=" ".join(["word"] * 30) + ".", full="x")
    assert ask(deps, fake, one).speech == " ".join(["word"] * 30) + "."


def test_a_plain_yes_means_more_only_right_after_the_offer(deps, fake):
    ask(deps, fake, LONG)
    assert brevity.asks_more(deps.conn, "yes please")
    old = (datetime.now(UTC) - timedelta(minutes=5)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE more_parts SET created_at = ?", (old,))
    assert not brevity.asks_more(deps.conn, "yes"), "a yes minutes later is something else"
    assert brevity.asks_more(deps.conn, "tell me more"), "tell me more lasts 10 minutes"


def test_the_limit_comes_from_tuning(deps, fake):
    tight = replace(deps, tuning=replace(deps.tuning, spoken_words=8))
    reply = ask(tight, fake, LONG)
    assert reply.speech == "That's a monstera. Want more?"


def test_a_streamed_answer_holds_back_what_is_past_the_limit(deps, fake):
    heard: list[str] = []
    reply = ask(deps, fake, LONG, on_speech=heard.append)
    spoken = " ".join(heard)
    assert "Wipe the leaves" not in spoken and "half as often" not in spoken
    assert reply.speech.startswith(spoken), (spoken, reply.speech)
    assert reply.speech.endswith("Want more?")


def test_translations_are_never_cut():
    # A translation, a game's turn or a quiz question makes no sense in part.
    assert {"translate", "games", "review"} <= brevity.NO_CUT


def test_forget_today_drops_what_was_kept_for_more(deps, fake):
    from sidekick import forget

    ask(deps, fake, LONG)
    assert brevity.pending(deps.conn)
    forget.forget_today(deps.conn, deps.settings, skip="")
    assert not brevity.pending(deps.conn)


def test_keep_going_in_a_translate_session_is_translated(deps, fake):
    """The review's case: an old "Want more?" must not swallow speech meant for translation."""
    from sidekick.modes import translate

    deps = replace(deps, settings=replace(deps.settings, translator=True))
    ask(deps, fake, LONG)
    assert brevity.pending(deps.conn)
    translate.start_session(deps.conn, "Spanish")
    fake.answers = [
        translate.SpokenTranslation(
            translation="Sigue.",
            language="Spanish",
            language_code="es",
            pronunciation=None,
            back="Keep going.",
        )
    ]
    reply = handle_command(deps, "keep going", [])
    assert reply.data["mode"] == "translate"
    assert not brevity.pending(deps.conn), "the old parts went with the next reply"


def test_any_other_reply_clears_what_was_left(deps, fake):
    ask(deps, fake, LONG)
    ask(deps, fake, AskAnswer(speech="Two.", full="Two."))
    assert not brevity.asks_more(deps.conn, "tell me more")


def test_every_answer_to_want_more_gets_past_the_fragment_rule(deps):
    from sidekick.modes import active
    from sidekick.pipeline import fragment

    answers = ["okay", "ok", "yes please", "continue", "what else", "more please", "and then"]
    answers += ["want more", "tell me more", "go on", "keep going", "sure", "yes", "more"]
    for said in answers:
        assert brevity.ASK_MORE.match(said), said
        assert not fragment(said, active(deps.settings), deps.tuning), said


def test_headings_in_the_phone_text_are_not_read_out():
    said, parts = brevity.fit(
        "Monsteras are easy.",
        "Light: bright, indirect light works best for it all year round.\n"
        "Water: when the top two inches of soil are dry, and less in winter.",
        "ask",
        25,
    )
    assert said.endswith("Want more?")
    assert parts[0].startswith("bright, indirect light") and "Water:" not in parts[0]
