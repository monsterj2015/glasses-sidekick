"""One command, start to finish: store, route, check the budget, run the mode, save."""

from __future__ import annotations

import json
import re
import sqlite3
import threading
import uuid
from collections.abc import Callable
from dataclasses import dataclass, field

from PIL import UnidentifiedImageError

from . import brain_job, budget, forget
from .claude_client import Backend, Claude, ClaudeError
from .config import Settings
from .db import connect, now_iso, parse_time
from .images import load_image, store_image
from .modes import MODES, CommandContext, Reply
from .modes.forget import CONFIRM
from .modes.games import active_game
from .router import match_keywords, route
from .timing import Spans

ID_PATTERN = re.compile(r"[A-Za-z0-9-]{8,64}")


@dataclass
class Deps:
    """Everything a command needs. Built once per process."""

    settings: Settings
    conn: sqlite3.Connection
    claude: Claude
    lock: threading.Lock = field(default_factory=threading.Lock)


def build_deps(settings: Settings, backend: Backend) -> Deps:
    conn = connect(settings.db_path)
    return Deps(settings=settings, conn=conn, claude=Claude(backend, settings, conn))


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
    clip: bytes | None = None,
    on_speech: Callable[[str], None] | None = None,
    spans: Spans | None = None,
) -> Reply:
    """Run one command and return {speech, display, data}.

    `on_speech`, if given, is called with each sentence of the spoken reply as soon as it is
    known, which for a quick question is before the reply is complete. `spans` collects how
    long each stage took.

    `clip` is the audio that goes with "save that". It is stored only for that command and is
    dropped for any other. It is never passed to a mode or to Claude.

    `command_id` is chosen by the phone. If a command with that ID already ran, its
    stored reply comes back and nothing runs twice, so the offline queue can retry safely.
    """
    if command_id is not None and not ID_PATTERN.fullmatch(command_id):
        raise ValueError("command_id must be 8 to 64 letters, digits or dashes")
    when = parse_time(when)
    with deps.lock:
        if command_id is not None:
            row = deps.conn.execute(
                "SELECT speech, display, data_json FROM captures WHERE id = ?", (command_id,)
            ).fetchone()
            if row is not None and row["speech"]:
                data = {**json.loads(row["data_json"]), "replayed": True}
                return Reply(row["speech"], row["display"], data)
        return _handle(
            deps,
            transcript.strip(),
            image_bytes or [],
            when,
            place,
            lat,
            lon,
            command_id,
            barcode,
            buffer,
            clip,
            on_speech,
            spans or Spans(),
        )


# Modes whose replies should not have a nightly-review heads-up put in front of them.
NO_HEADS_UP = {"games", "brain", "forget", "note"}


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
    clip=None,
    on_speech=None,
    spans=None,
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
    # "Forget everything" asked "are you sure?". Only a plain yes, said next, answers it;
    # any other command drops the question.
    pending = forget.confirm_pending(conn)
    confirming = pending and CONFIRM.match(transcript) is not None
    if pending and not confirming:
        forget.cancel_pending(conn)
    # Once the budget is gone, routing falls back to keyword rules, which are free.
    if confirming:
        mode_name = "forget"
    elif match_keywords(transcript) is None and active_game(conn) is not None:
        # Mid-game, anything that isn't another command is the next answer or guess.
        mode_name = "games"
    else:
        mode_name = route(
            transcript, deps.claude, allow_model=not before.blocked, capture_id=capture_id
        )
    mode = MODES[mode_name]
    spans.mark("routed")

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
                place,
                lat,
                lon,
            ),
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
            has_clip=bool(clip) and mode_name == "note",
            on_speech=on_speech,
            spans=spans,
        )
        if on_speech is not None and mode_name not in NO_HEADS_UP:
            # When the reply is spoken sentence by sentence, the nightly review's heads-up has
            # to be said first, so it is fetched before the mode runs.
            news = brain_job.heads_up(conn) or ""
            if news:
                on_speech(news)
        try:
            reply = mode.handle(ctx)
            spans.mark("model_first")
            spans.mark("model_done")
        except ClaudeError as e:
            conn.rollback()
            reply = Reply(e.speech, f"{e.speech}\n\nDetail: {e}", {"error": str(e)})
        else:
            if clip and mode_name == "note" and reply.data.get("saved"):
                # Kept only because the wearer said "save that" (SPEC section 6).
                stored = forget.store_clip(settings, capture_id, created, clip)
                conn.execute(
                    "UPDATE captures SET audio_path = ? WHERE id = ?",
                    (stored.as_posix(), capture_id),
                )
            if mode_name not in NO_HEADS_UP:
                # The nightly review's findings are spoken at the next trigger (SPEC mode 9).
                if on_speech is None:
                    news = brain_job.heads_up(conn) or ""
                if news:
                    reply.speech = f"{news} {reply.speech}"
                    reply.display = f"{news}\n\n{reply.display}"

    after = budget.status(conn, settings)
    reply.data = {
        "capture_id": capture_id,
        "mode": mode_name,
        "cost_usd": round(_command_cost(conn, capture_id), 6),
        "budget": {"spent_usd": round(after.spent_usd, 4), "cap_usd": after.cap_usd},
        # True while Sidekick is waiting for an answer (a game in progress). The phone uses it
        # to know when a nod, a head shake or a thumbs-up means "yes" or "no".
        "awaiting_reply": active_game(conn) is not None,
        **reply.data,
    }
    spans.mark("stored")
    # Stages in milliseconds since the command arrived. The API adds the speech stages.
    reply.data["timings"] = spans.ms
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
