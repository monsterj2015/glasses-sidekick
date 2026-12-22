"""One command, start to finish: store, route, check the budget, run the mode, save."""

from __future__ import annotations

import json
import logging
import re
import sqlite3
import threading
import uuid
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass, field

from PIL import UnidentifiedImageError

from . import autocorrect as hearing
from . import brain_job, brevity, budget, forget, live, promises, routes
from .claude_client import Backend, Claude, ClaudeError
from .coach import engine as coach_engine
from .config import Settings
from .db import connect, now_iso, open_db, parse_time
from .heard import Outcome, hold, load_fixes
from .images import load_image, store_image
from .modes import CommandContext, Reply, active
from .modes.coach import follows_up as coach_follows_up
from .modes.forget import CONFIRM
from .modes.games import active_game, clearly_a_turn, end_game, game_input
from .modes.translate import session_language
from .router import match_keywords, quick_ask, route
from .selftune import load_rules
from .timing import Spans
from .tuning import Tuning, load_tuning

log = logging.getLogger("sidekick")
ID_PATTERN = re.compile(r"[A-Za-z0-9-]{8,64}")


# How long a second request with the same command ID waits for the first one to finish.
SAME_ID_WAIT_SECONDS = 60


@dataclass
class Deps:
    """Everything a command needs. Built once per process.

    `conn` is the one connection shared by quick, database-only work (logs, status, the
    dashboard); `lock` keeps those from using it at the same moment and is never held across
    a model call. Anything slow works on its own connection from `session()`.
    """

    settings: Settings
    conn: sqlite3.Connection
    claude: Claude
    lock: threading.Lock = field(default_factory=threading.Lock)
    # Commands that are running now, by ID, so a retry of one waits instead of running it again.
    running: dict[str, threading.Event] = field(default_factory=dict)
    # Tunable numbers, read once at start from data/tuning.json (see tuning.py), and swapped
    # when a self-tuning proposal is approved or undone.
    tuning: Tuning = field(default_factory=Tuning)
    # Routing rules approved through self-tuning (data/route_rules.json), as (pattern, mode).
    route_rules: tuple[tuple[str, str], ...] = ()
    # Mishearing fixes approved through self-tuning (data/heard_fixes.json), as (said, meant).
    heard_fixes: tuple[tuple[str, str], ...] = ()


def build_deps(settings: Settings, backend: Backend) -> Deps:
    conn = connect(settings.db_path)
    return Deps(
        settings=settings,
        conn=conn,
        claude=Claude(backend, settings, conn),
        tuning=load_tuning(settings.data_dir),
        route_rules=load_rules(settings.data_dir),
        heard_fixes=load_fixes(settings.data_dir),
    )


@contextmanager
def session(deps: Deps) -> Iterator[Deps]:
    """The same dependencies on a connection of their own, for work that calls a model."""
    conn = open_db(deps.settings.db_path)
    try:
        yield Deps(
            settings=deps.settings,
            conn=conn,
            claude=Claude(deps.claude.backend, deps.settings, conn),
            lock=deps.lock,
            running=deps.running,
            tuning=deps.tuning,
            route_rules=deps.route_rules,
            heard_fixes=deps.heard_fixes,
        )
    finally:
        conn.close()


def _stored_reply(conn: sqlite3.Connection, command_id: str) -> Reply | None:
    row = conn.execute(
        "SELECT speech, display, data_json FROM captures WHERE id = ?", (command_id,)
    ).fetchone()
    if row is None or not row["speech"]:
        return None
    return Reply(row["speech"], row["display"], {**json.loads(row["data_json"]), "replayed": True})


def _command_cost(conn: sqlite3.Connection, capture_id: str) -> float:
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE capture_id = ?", (capture_id,)
    ).fetchone()
    return float(row[0])


def handle_command(
    deps: Deps,
    transcript: str,
    image_bytes: list[bytes] | None = None,
    *,
    when: str | None = None,
    place: str | None = None,
    lat: float | None = None,
    lon: float | None = None,
    command_id: str | None = None,
    barcode: str | None = None,
    buffer: str | None = None,
    on_speech: Callable[[str], None] | None = None,
    spans: Spans | None = None,
    heard: bool = False,
    on_title: Callable[[str], None] | None = None,
) -> Reply:
    """Run one command and return {speech, display, data}.

    `on_speech`, if given, is called with each sentence of the spoken reply as soon as it is
    known, which for a quick question is before the reply is complete. `spans` collects how
    long each stage took. `on_title` is called with what a "think hard" is working on.

    `command_id` is chosen by the phone. If a command with that ID already ran, its
    stored reply comes back and nothing runs twice, so the offline queue can retry safely.

    `heard` marks words from the phone's microphone; only those can be dropped as a fragment.
    Typed text and the CLI always run.
    """
    if command_id is not None and not ID_PATTERN.fullmatch(command_id):
        raise ValueError("command_id must be 8 to 64 letters, digits or dashes")
    when = parse_time(when)
    mine: threading.Event | None = None
    if command_id is not None:
        # The phone re-sends a command it got no answer to, with the same ID. If the first
        # try is still running, wait for it and hand back its reply instead of running twice.
        with deps.lock:
            other = deps.running.get(command_id)
            if other is None:
                mine = deps.running[command_id] = threading.Event()
        if other is not None:
            other.wait(SAME_ID_WAIT_SECONDS)
            with deps.lock:
                still = deps.running.get(command_id)
                if still is None:
                    mine = deps.running[command_id] = threading.Event()
            if mine is None:
                busy = "I'm still working on that one."
                return Reply(busy, busy, {"busy": True, "capture_id": command_id})
    try:
        # The command works on its own connection and holds no lock while it runs, so a slow
        # model call never makes logs, status, the dashboard or another command wait.
        with session(deps) as own:
            if command_id is not None:
                stored = _stored_reply(own.conn, command_id)
                if stored is not None:
                    return stored
            return _handle(
                own,
                transcript.strip(),
                image_bytes or [],
                when,
                place,
                lat,
                lon,
                command_id,
                barcode,
                buffer,
                on_speech,
                spans or Spans(),
                heard,
                on_title,
            )
    finally:
        if mine is not None:
            with deps.lock:
                deps.running.pop(command_id, None)
            mine.set()


# Heard text under Tuning.fragment_min_words words is a fragment (a cough, "or", "game") and is
# not run, unless it is one of Tuning.short_commands or matches a keyword rule.
_WAKE = re.compile(r"^(?:hey\s+)?sidekick\b", re.IGNORECASE)
GAME_ENDED = "Game ended."


def fragment(transcript: str, modes, tuning: Tuning | None = None) -> bool:
    """True for heard text too short to be a command: fewer than `fragment_min_words` words
    that are not a known short command, a keyword rule or a plain question such as
    "what's this?"."""
    tuning = tuning or Tuning()
    words = re.findall(r"[a-z0-9']+", _WAKE.sub("", transcript.lower()))
    if len(words) >= tuning.fragment_min_words:
        return False
    if " ".join(words) in tuning.short_commands:
        return False
    return match_keywords(transcript, modes) is None and not quick_ask(
        transcript, tuning.quick_ask_max_words
    )


def ignored(transcript: str, spans: Spans) -> Reply:
    """The reply to a fragment: nothing is said, stored or sent to a model."""
    spans.mark("routed")
    shown = " ".join(transcript.split())[:60]
    return Reply(
        "",
        f'Ignored a fragment: "{shown}"',
        {"mode": "ignored", "ignored": True, "saved": False, "timings": spans.ms},
    )


# Modes whose replies should not have a nightly-review heads-up put in front of them.
NO_HEADS_UP = {"games", "brain", "forget", "note", "review"}
# Modes whose saved words ("save that", "remember that ...", "keep in mind that ...") are read
# for promises.
PROMISE_MODES = {"note", "find", "review"}
# Modes whose phrases are everyday words ("got it", "I missed that one"). Mid-game they are
# weighed as words with no keyword rule are, so their switch changes nothing about a game.
PLAIN_WORDS = {"review"}


def _handle(
    deps,
    transcript,
    image_bytes,
    when,
    place,
    lat,
    lon,
    command_id=None,
    barcode=None,
    buffer=None,
    on_speech=None,
    spans=None,
    heard=False,
    on_title=None,
) -> Reply:
    spans = spans or Spans()
    conn, settings = deps.conn, deps.settings
    capture_id = command_id or uuid.uuid4().hex
    created = now_iso()
    when = when or created

    try:
        images = [load_image(raw) for raw in image_bytes]
    except (UnidentifiedImageError, OSError):
        return Reply("I couldn't open that photo.", "The image file could not be read.")

    spans.mark("image")
    before = budget.status(conn, settings)
    modes = active(settings)
    game = active_game(conn)
    translating = "translate" in modes and session_language(conn) is not None
    # Autocorrect: a misheard command is put right before anything else looks at it ("thank
    # card" -> "think hard"), or asked about first when it would be costly or risky.
    said_as = transcript
    fixing = Outcome(transcript)
    if heard and not images and not translating:
        fixing = hearing.before_routing(
            conn,
            transcript,
            modes,
            game=game is not None,
            coach_live=coach_engine.current(conn, None, deps.tuning.coach_idle_minutes) is not None,
            # Read each time, so a fix forgotten or undone stops at once.
            fixes=load_fixes(settings.data_dir),
            claude=None if before.blocked else deps.claude,
            capture_id=capture_id,
        )
        transcript = fixing.transcript
        if fixing.ask is not None and match_keywords(said_as, modes) == fixing.fix.mode:
            # The words as heard already reach that mode by its own rule ("thank card about"
            # is a near-miss the deep tier lists): nothing to ask.
            fixing.ask = None
        if fixing.ask is not None and fixing.fix is not None:
            hold(conn, said_as, transcript, fixing.fix)
            spans.mark("routed")
            return Reply(
                fixing.ask,
                fixing.ask,
                {
                    "mode": "heard",
                    "asking": True,
                    "heard": fixing.fix.shown(),
                    "awaiting_reply": True,
                    "saved": False,
                    "timings": spans.ms,
                },
            )
    # A fragment heard by the always-on listener ("or", "game") is dropped before anything is
    # stored or a model is asked. A game waiting for an answer and a translate session take
    # every word; a photo means the wearer meant it.
    if (
        heard
        and not images
        and game is None
        and not translating
        and fragment(transcript, modes, deps.tuning)
    ):
        return ignored(transcript, spans)
    if heard and not images and not fixing.checked:
        # The same command again within a few seconds, a word or two changed: the wearer
        # putting a mishearing right. It runs as said now, and the pair is kept.
        again = hearing.repeat_of(conn, said_as, deps.tuning.repeat_s)
        if again is not None:
            fixing.corrects, fixing.pair, fixing.keep = again.capture_id, again.pair, again.keep
            fixing.pair_how = "repeat"
            if again.keep and fixing.fix is not None:
                # The wearer said again the words Sidekick had "corrected": they run as said.
                transcript, fixing.fix = said_as, None
    # "Forget everything" asked "are you sure?". Only a plain yes, said next, answers it;
    # any other command drops the question.
    pending = forget.confirm_pending(conn)
    confirming = pending and CONFIRM.match(transcript) is not None
    if pending and not confirming:
        forget.cancel_pending(conn)
    keyword = match_keywords(transcript, modes)
    game_ended = False
    if game is not None and not confirming and keyword != "games":
        plain = keyword is None or keyword in PLAIN_WORDS
        if game_input(transcript, game) if plain else clearly_a_turn(transcript, game):
            keyword = "games"
        else:
            # Mid-game, something that can't be a turn in the game ("I left my keys on the
            # desk") ends it and is handled as a normal command.
            end_game(conn)
            game_ended = True
    # Once the budget is gone, routing falls back to keyword rules, which are free.
    if confirming:
        mode_name = "forget"
    elif game is not None and keyword == "games":
        # Mid-game: the next answer or guess, or a game command.
        mode_name = "games"
    elif (
        "translate" in modes
        and match_keywords(transcript, modes) not in ("translate", "forget")
        and session_language(conn) is not None
    ):
        # After "translate what I say to Spanish", everything said is the next sentence to
        # translate, even if it sounds like a command ("where is the station"). Only
        # "stop translating" and the forget commands get through.
        mode_name = "translate"
    elif not images and brevity.asks_more(conn, transcript):
        # "Tell me more" / "go on" after a reply that ended "Want more?".
        mode_name = "more"
    elif (
        keyword is None
        and "coach" in modes
        and coach_follows_up(conn, transcript, deps.tuning.coach_idle_minutes)
    ):
        # A Visual Coach session is live: "hint", "the answer", "make it 18 percent".
        mode_name = "coach"
    else:
        mode_name = route(
            transcript,
            deps.claude,
            allow_model=not before.blocked,
            capture_id=capture_id,
            modes=modes,
            quick_max_words=deps.tuning.quick_ask_max_words,
            learned=deps.route_rules,
        )
    mode = brevity.MORE if mode_name == "more" else modes[mode_name]
    spans.mark("routed")
    limit = deps.tuning.spoken_words
    held = (
        brevity.Held(on_speech, limit)
        if on_speech is not None and mode_name not in brevity.NO_CUT
        else on_speech
    )

    image_path = None
    news = ""
    if before.hard and not mode.free(transcript):
        # 120% of a cap: essentials stop too. This is the ceiling on receipts.
        reply = Reply(before.hard_refusal(), before.hard_refusal(), {"refused": "budget"})
    elif before.blocked and not (mode.essential or mode.free(transcript)):
        reply = Reply(before.refusal(), before.refusal(), {"refused": "budget"})
    else:
        if images:
            image_path = store_image(images[0], settings.images_dir, capture_id, created)
        # The phone attaches a location only to a question that needs one. Whatever mode ends
        # up handling it (a translate session, a game), that location is not kept.
        unplaced = mode_name == "live" or live.needs_location(transcript)
        # The capture row goes in first so rows a mode writes can point at it.
        conn.execute(
            # OR IGNORE: a retry of a command that was cut off part-way reuses its row.
            "INSERT OR IGNORE INTO captures (id, created_at, mode, transcript, image_path,"
            " place, lat, lon, speech, display, data_json) VALUES (?,?,?,?,?,?,?,?,'','','{}')",
            (
                capture_id,
                created,
                mode_name,
                transcript,
                image_path.as_posix() if image_path else None,
                # A live question uses the location to answer and then lets it go: it is
                # never written down.
                None if unplaced else place,
                None if unplaced else lat,
                None if unplaced else lon,
            ),
        )
        if unplaced:
            # A retry reuses the row from the first try, which may have been stored with one.
            conn.execute(
                "UPDATE captures SET place = NULL, lat = NULL, lon = NULL WHERE id = ?",
                (capture_id,),
            )
        conn.commit()
        ctx = CommandContext(
            capture_id=capture_id,
            transcript=transcript,
            images=images,
            when=when,
            place=place,
            lat=lat,
            lon=lon,
            conn=conn,
            claude=deps.claude,
            settings=settings,
            barcode=barcode,
            buffer=buffer,
            # Sentences past the spoken limit are held back as they stream (Round C fixes).
            on_speech=held,
            on_title=on_title,
            spans=spans,
            tuning=deps.tuning,
        )
        if on_speech is not None and game_ended:
            on_speech(GAME_ENDED)
        if on_speech is not None and mode_name not in NO_HEADS_UP:
            # When the reply is spoken sentence by sentence, the nightly review's heads-up has
            # to be said first, so it is fetched before the mode runs.
            news = brain_job.heads_up(conn, settings.stories) or ""
            if news:
                on_speech(news)
        try:
            reply = mode.handle(ctx)
            spans.mark("model_first")
            spans.mark("model_done")
        except ClaudeError as e:
            reply = Reply(e.speech, f"{e.speech}\n\nDetail: {e}", {"error": str(e)})
        else:
            if mode_name not in brevity.NO_CUT:
                # One or two short sentences out loud; the rest is on the phone, and "tell me
                # more" says it. Lines the PC adds below (heads-up, budget) aren't cut.
                reply.speech, parts = brevity.fit(
                    reply.speech,
                    reply.display,
                    mode_name,
                    limit,
                    held.said if isinstance(held, brevity.Held) else None,
                )
                brevity.keep(conn, capture_id, parts)
            elif mode_name != "more":
                # A translation, a quiz turn: what an older reply left is no longer "more".
                brevity.keep(conn, capture_id, [])
            if settings.promises and mode_name in PROMISE_MODES and reply.data.get("note"):
                # The commitment catcher: a saved note is read once for promises (Brain 2.0).
                # When the reply is streamed, "Saved." goes out before the model is asked, and
                # what was caught follows it as the rest of the speech.
                if on_speech is not None and reply.speech:
                    on_speech(reply.speech)
                try:
                    caught = promises.catch(
                        conn, deps.claude, capture_id, str(reply.data["note"]), when
                    )
                except Exception:
                    # The note is saved whatever happens to the catch; a failure here is logged
                    # and the reply stays "Saved." rather than failing a command that worked.
                    log.exception("promise catch failed for %s", capture_id)
                    caught = promises.Caught([], [], [])
                if caught.added or caught.closed or caught.already:
                    said = promises.spoken(caught.added, caught.closed, caught.already)
                    reply.speech = f"{reply.speech} {said}".strip()
                    reply.display = f"{reply.display}\n\n{said}"
                    reply.data = {
                        **reply.data,
                        "promises": caught.added,
                        "kept": caught.closed,
                        "already": caught.already,
                    }
            if mode_name not in NO_HEADS_UP:
                # The nightly review's findings are spoken at the next trigger (SPEC mode 9).
                if on_speech is None:
                    news = brain_job.heads_up(conn, settings.stories) or ""
                if news:
                    reply.speech = f"{news} {reply.speech}"
                    reply.display = f"{news}\n\n{reply.display}"

    if game_ended:
        reply.speech = f"{GAME_ENDED} {reply.speech}".strip()
        reply.display = f"{GAME_ENDED}\n\n{reply.display}"
        reply.data = {**reply.data, "game_ended": True}

    after = budget.status(conn, settings)
    reply.data = {
        "capture_id": capture_id,
        "mode": mode_name,
        "cost_usd": round(_command_cost(conn, capture_id), 6),
        # Which step of the cost ladder answered: free, the fast model or the smart one.
        "route": routes.describe(conn, settings, capture_id),
        "budget": {"spent_usd": round(after.spent_usd, 4), "cap_usd": after.cap_usd},
        # True while Sidekick is waiting for an answer (a game in progress). The phone uses it
        # to know when a nod, a head shake or a thumbs-up means "yes" or "no".
        "awaiting_reply": active_game(conn) is not None,
        **reply.data,
    }
    spans.mark("stored")
    # Stages in milliseconds since the command arrived. The API adds the speech stages.
    reply.data["timings"] = spans.ms
    if fixing.fix is not None:
        reply.data["heard"] = fixing.fix.shown()
    if fixing.corrects is not None:
        reply.data["corrects"] = fixing.corrects
    if (after.warn or after.blocked) and "refused" not in reply.data:
        reply.speech = f"{reply.speech} {after.warning()}"
        reply.display = f"{reply.display}\n\n{after.warning()}"

    conn.execute(
        "UPDATE captures SET speech = ?, display = ?, data_json = ? WHERE id = ?",
        (reply.speech, reply.display, json.dumps(reply.data), capture_id),
    )
    if conn.execute("SELECT 1 FROM captures WHERE id = ?", (capture_id,)).fetchone():
        text = " ".join(part for part in (transcript, reply.search_text) if part)
        conn.execute("INSERT INTO search (capture_id, text) VALUES (?, ?)", (capture_id, text))
        if fixing.pair is not None:
            hearing.remember(conn, capture_id, *fixing.pair, fixing.pair_how)
        if fixing.keep:
            hearing.keep_as_said(conn, capture_id, fixing.keep)
        if fixing.corrects is not None:
            hearing.mark_corrected(conn, fixing.corrects, capture_id)
    conn.commit()
    return reply


# Memory mode (SPEC mode 2): one low-res frame every 20 seconds, labelled on the phone.
# Claude never sees these unless a later question needs one.
FRAME_HASH_DISTANCE = 6


def dhash(image) -> int:
    """A 64-bit perceptual hash: near-identical frames differ in only a few bits."""
    small = image.convert("L").resize((9, 8))
    px = small.tobytes()
    bits = 0
    for row in range(8):
        for col in range(8):
            bits = (bits << 1) | (px[row * 9 + col] > px[row * 9 + col + 1])
    return bits


def store_frame(
    deps: Deps, image_bytes: bytes, labels: list[str], when: str | None, place: str | None
) -> dict:
    """Keep a memory-mode frame unless it is a near-duplicate of the last one."""
    try:
        image = load_image(image_bytes)
    except (UnidentifiedImageError, OSError) as e:
        raise ValueError("The image file could not be read") from e
    fingerprint = dhash(image)
    when = parse_time(when)
    with deps.lock:
        conn = deps.conn
        last = conn.execute(
            "SELECT data_json FROM captures WHERE mode = 'memory'"
            " ORDER BY created_at DESC, rowid DESC LIMIT 1"
        ).fetchone()
        if last is not None:
            previous = int(json.loads(last["data_json"]).get("dhash", "0"), 16)
            if (previous ^ fingerprint).bit_count() <= FRAME_HASH_DISTANCE:
                return {"stored": False, "reason": "near_duplicate"}
        capture_id = uuid.uuid4().hex
        created = now_iso()
        path = store_image(image, deps.settings.images_dir, capture_id, created)
        labels = [label.strip().lower() for label in labels if label.strip()][:40]
        conn.execute(
            "INSERT INTO captures (id, created_at, mode, transcript, image_path, place, lat, lon,"
            " speech, display, data_json) VALUES (?,?,'memory','',?,?,NULL,NULL,'',?,?)",
            (
                capture_id,
                when or created,
                path.as_posix(),
                place,
                ", ".join(labels),
                json.dumps({"dhash": f"{fingerprint:016x}", "labels": labels}),
            ),
        )
        conn.execute(
            "INSERT INTO search (capture_id, text) VALUES (?, ?)", (capture_id, " ".join(labels))
        )
        conn.commit()
    return {"stored": True, "capture_id": capture_id}
