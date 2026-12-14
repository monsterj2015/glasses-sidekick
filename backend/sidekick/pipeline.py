"""One command, start to finish: store, route, check the budget, run the mode, save."""

from __future__ import annotations

import json
import re
import sqlite3
import threading
import uuid
from dataclasses import dataclass, field

from PIL import UnidentifiedImageError

from . import budget
from .claude_client import Backend, Claude, ClaudeError
from .config import Settings
from .db import connect, now_iso
from .images import load_image, store_image
from .modes import MODES, CommandContext, Reply
from .router import route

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
) -> Reply:
    """Run one command and return {speech, display, data}.

    `command_id` is chosen by the phone. If a command with that ID already ran, its
    stored reply comes back and nothing runs twice, so the offline queue can retry safely.
    """
    if command_id is not None and not ID_PATTERN.fullmatch(command_id):
        raise ValueError("command_id must be 8 to 64 letters, digits or dashes")
    with deps.lock:
        if command_id is not None:
            row = deps.conn.execute(
                "SELECT speech, display, data_json FROM captures WHERE id = ?", (command_id,)
            ).fetchone()
            if row is not None and row["speech"]:
                data = {**json.loads(row["data_json"]), "replayed": True}
                return Reply(row["speech"], row["display"], data)
        return _handle(
            deps, transcript.strip(), image_bytes or [], when, place, lat, lon, command_id
        )


def _handle(deps, transcript, image_bytes, when, place, lat, lon, command_id=None) -> Reply:
    conn, settings = deps.conn, deps.settings
    capture_id = command_id or uuid.uuid4().hex
    created = now_iso()
    when = when or created

    try:
        images = [load_image(raw) for raw in image_bytes]
    except (UnidentifiedImageError, OSError):
        return Reply("I couldn't open that photo.", "The image file could not be read.")

    before = budget.status(conn, settings.monthly_budget_usd)
    # Once the budget is gone, routing falls back to keyword rules, which are free.
    mode_name = route(
        transcript, deps.claude, allow_model=not before.blocked, capture_id=capture_id
    )
    mode = MODES[mode_name]

    image_path = None
    if before.blocked and not mode.essential:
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
        )
        try:
            reply = mode.handle(ctx)
        except ClaudeError as e:
            conn.rollback()
            reply = Reply(e.speech, f"{e.speech}\n\nDetail: {e}", {"error": str(e)})

    after = budget.status(conn, settings.monthly_budget_usd)
    reply.data = {
        "capture_id": capture_id,
        "mode": mode_name,
        "cost_usd": round(_command_cost(conn, capture_id), 6),
        "budget": {"spent_usd": round(after.spent_usd, 4), "cap_usd": after.cap_usd},
        **reply.data,
    }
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
