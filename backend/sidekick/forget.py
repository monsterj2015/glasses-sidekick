"""Deleting captures: "forget that", "forget today", "forget everything", the dashboard and
the retention job. Deleting a capture also removes what the app's logs say about it."""

from __future__ import annotations

import json
import sqlite3
from datetime import UTC, datetime, timedelta
from pathlib import Path

from . import heard, review
from .coach import engine as coach_engine
from .config import Settings
from .db import now_iso, transaction

# App logs are for debugging. They are pruned after this many days.
LOG_RETENTION_DAYS = 7
# Modes "forget that" never picks: memory frames arrive by themselves every few seconds, and a
# forget command is not something to forget.
NOT_ON_PURPOSE = ("memory", "forget")
# "Forget everything" has to be confirmed within this many seconds.
CONFIRM_SECONDS = 60
PENDING_KEY = "forget_everything_pending"


def _inside(settings: Settings, stored: str | None, root: Path) -> Path | None:
    """The file a stored relative path points at, if it exists inside `root`."""
    if not stored:
        return None
    path = (settings.data_dir / stored).resolve()
    if root.resolve() not in path.parents or not path.is_file():
        return None
    return path


def _remove_file(settings: Settings, stored: str | None, root: Path | None = None) -> bool:
    # Only ever delete inside the images folder.
    path = _inside(settings, stored, root or settings.images_dir)
    if path is None:
        return False
    path.unlink()
    return True


def delete_capture(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> bool:
    """Remove one capture: its photo, everything extracted from it, and its search entry."""
    row = conn.execute("SELECT image_path FROM captures WHERE id = ?", (capture_id,)).fetchone()
    if row is None:
        return False
    _remove_file(settings, row["image_path"])
    # A Visual Coach diagram made for this command (a drawing, but it goes with it).
    diagram = coach_engine.diagram_path(settings.data_dir, coach_engine.diagram_id(capture_id))
    if diagram is not None and diagram.is_file():
        diagram.unlink()
    with transaction(conn):
        _delete_rows(conn, capture_id)
    return True


def _delete_rows(conn: sqlite3.Connection, capture_id: str) -> None:
    one = (capture_id,)
    # Spaced review: its quiz goes, and so does any reply that quoted the quiz.
    for quoting in review.forgetting(conn, capture_id):
        _delete_rows(conn, quoting)
    # The rest of its reply, kept for "tell me more".
    conn.execute("DELETE FROM more_parts WHERE capture_id = ?", one)
    # A mishearing it corrected (autocorrect).
    conn.execute("DELETE FROM heard_pairs WHERE capture_id = ?", one)
    conn.execute(
        "DELETE FROM receipt_items WHERE receipt_id IN"
        " (SELECT id FROM receipts WHERE capture_id = ?)",
        one,
    )
    conn.execute(
        "DELETE FROM inventory_items WHERE snapshot_id IN"
        " (SELECT id FROM inventory_snapshots WHERE capture_id = ?)",
        one,
    )
    for table in (
        "receipts",
        "inventory_snapshots",
        "items",
        "watchlist",
        "plant_logs",
        "pet_logs",
        "reminders",
        "shopping_list",
    ):
        conn.execute(f"DELETE FROM {table} WHERE capture_id = ?", one)
    # A nightly-review finding built on several captures goes when any one of them does.
    conn.execute(
        "DELETE FROM reminders WHERE sources_json IS NOT NULL AND EXISTS"
        " (SELECT 1 FROM json_each(reminders.sources_json) WHERE value = ?)",
        one,
    )
    conn.execute("UPDATE usage SET capture_id = NULL WHERE capture_id = ?", one)
    conn.execute("DELETE FROM search WHERE capture_id = ?", one)
    conn.execute("DELETE FROM captures WHERE id = ?", one)
    purge_logs(conn, [capture_id])


def purge_logs(conn: sqlite3.Connection, capture_ids: list[str]) -> int:
    """Delete the app's log lines about these commands. The phone tags each line it logs for a
    command with the command's ID, and timing lines carry the ID as their message."""
    removed = 0
    for capture_id in capture_ids:
        removed += conn.execute(
            "DELETE FROM logs WHERE message = ?"
            " OR (json_valid(data_json) AND json_extract(data_json, '$.id') = ?)",
            (capture_id, capture_id),
        ).rowcount
    return removed


def prune_logs(conn: sqlite3.Connection, days: int = LOG_RETENTION_DAYS) -> int:
    """Delete app logs older than `days` days. Returns how many lines went."""
    cutoff = (datetime.now(UTC) - timedelta(days=days)).isoformat(timespec="seconds")
    removed = conn.execute("DELETE FROM logs WHERE received_at < ?", (cutoff,)).rowcount
    conn.commit()
    return removed


def tidy(conn: sqlite3.Connection) -> None:
    """After deleting: merge the search index, so deleted words are gone from its pages too."""
    conn.execute("INSERT INTO search (search) VALUES ('optimize')")
    conn.commit()


def forget_last(conn: sqlite3.Connection, settings: Settings, skip: str) -> sqlite3.Row | None:
    """Delete the most recent capture the wearer made on purpose, other than `skip` (the
    forget command itself). Memory frames are never picked: with one arriving every few
    seconds, the newest row would almost always be a frame, not what "that" meant."""
    marks = ",".join("?" for _ in NOT_ON_PURPOSE)
    row = conn.execute(
        "SELECT id, mode, created_at, image_path FROM captures"
        f" WHERE id != ? AND mode NOT IN ({marks}) ORDER BY created_at DESC, rowid DESC LIMIT 1",
        (skip, *NOT_ON_PURPOSE),
    ).fetchone()
    if row is not None:
        delete_capture(conn, settings, row["id"])
        tidy(conn)
    return row


def forget_today(conn: sqlite3.Connection, settings: Settings, skip: str) -> int:
    """Delete every capture made today (this PC's local day) other than `skip`, memory frames
    included, and every app log line received today."""
    start = datetime.now().astimezone().replace(hour=0, minute=0, second=0, microsecond=0)
    since = start.astimezone(UTC).isoformat(timespec="seconds")
    rows = conn.execute(
        "SELECT id FROM captures WHERE id != ? AND created_at >= ?", (skip, since)
    ).fetchall()
    for row in rows:
        delete_capture(conn, settings, row["id"])
    # Older app versions logged what was said, without a command ID to find the lines by.
    conn.execute("DELETE FROM logs WHERE received_at >= ?", (since,))
    conn.execute("DELETE FROM coach_sessions WHERE updated_at >= ?", (since,))
    conn.execute("DELETE FROM more_parts WHERE created_at >= ?", (since,))
    conn.execute("DELETE FROM heard_pairs WHERE created_at >= ?", (since,))
    _forget_heard_fixes(conn, settings, since)
    conn.execute("DELETE FROM settings_kv WHERE key = 'heard_pending'")
    tidy(conn)
    return len(rows)


def ask_to_confirm_everything(conn: sqlite3.Connection) -> int:
    """Note that "forget everything" was asked for. Returns how many captures it would delete."""
    conn.execute("DELETE FROM settings_kv WHERE key = ?", (PENDING_KEY,))
    conn.execute(
        "INSERT INTO settings_kv (key, value_json, updated_at) VALUES (?,?,?)",
        (PENDING_KEY, json.dumps(True), now_iso()),
    )
    conn.commit()
    return conn.execute("SELECT COUNT(*) FROM captures WHERE mode != 'forget'").fetchone()[0]


def confirm_pending(conn: sqlite3.Connection) -> bool:
    """True if "forget everything" was asked for within the last minute."""
    row = conn.execute(
        "SELECT updated_at FROM settings_kv WHERE key = ?", (PENDING_KEY,)
    ).fetchone()
    if row is None:
        return False
    age = datetime.now(UTC) - datetime.fromisoformat(row["updated_at"])
    return age <= timedelta(seconds=CONFIRM_SECONDS)


def cancel_pending(conn: sqlite3.Connection) -> None:
    conn.execute("DELETE FROM settings_kv WHERE key = ?", (PENDING_KEY,))
    conn.commit()


def forget_everything(conn: sqlite3.Connection, settings: Settings, skip: str) -> int:
    """Delete every capture other than `skip`, and everything else Sidekick has learned:
    lists, reminders, plant and pet profiles, the game in progress and all app logs.

    The spending record stays (amounts and model names only, with no link to a capture), and
    so do settings such as the controls mapping.
    """
    rows = conn.execute("SELECT id FROM captures WHERE id != ?", (skip,)).fetchall()
    for row in rows:
        delete_capture(conn, settings, row["id"])
    with transaction(conn):
        _delete_everything_else(conn, skip)
    _forget_heard_fixes(conn, settings, None)
    tidy(conn)
    return len(rows)


def _forget_heard_fixes(conn: sqlite3.Connection, settings: Settings, since: str | None) -> None:
    """Mishearing fixes hold words the wearer said (names too): proposed or approved since
    `since` (or ever), they go, from the Tuning page and from data/heard_fixes.json."""
    rows = conn.execute(
        "SELECT phrase, value FROM tuning_proposals WHERE kind = 'heard_fix'"
        " AND (? IS NULL OR created_at >= ?)",
        (since, since),
    ).fetchall()
    gone = {(r["phrase"], r["value"]) for r in rows}
    conn.execute(
        "DELETE FROM tuning_proposals WHERE kind = 'heard_fix' AND (? IS NULL OR created_at >= ?)",
        (since, since),
    )
    conn.commit()
    kept = heard.load_fixes(settings.data_dir)
    if since is None:
        left: list[tuple[str, str]] = []
    else:
        left = [fix for fix in kept if fix not in gone]
    if len(left) != len(kept):
        heard.save_fixes(settings.data_dir, left)


def _delete_everything_else(conn: sqlite3.Connection, skip: str) -> None:
    for table in (
        "coach_sessions",
        "more_parts",
        "heard_pairs",
        "receipt_items",
        "receipts",
        "inventory_items",
        "inventory_snapshots",
        "items",
        "watchlist",
        "plant_logs",
        "plants",
        "pet_logs",
        "pets",
        "reminders",
        "reviews",
        "shopping_list",
        "game_state",
        "logs",
    ):
        conn.execute(f"DELETE FROM {table}")
    conn.execute("DELETE FROM search WHERE capture_id != ?", (skip,))
    conn.execute("DELETE FROM settings_kv WHERE key = ?", (PENDING_KEY,))
    conn.execute("DELETE FROM settings_kv WHERE key = 'heard_pending'")


def run_retention(conn: sqlite3.Connection, settings: Settings, dry_run: bool = False) -> int:
    """Delete photos older than the retention period. Extracted text stays.

    Returns how many files were (or would be) deleted.
    """
    cutoff = datetime.now(UTC) - timedelta(days=settings.image_retention_days)
    rows = conn.execute(
        "SELECT id, image_path FROM captures WHERE image_path IS NOT NULL AND created_at < ?",
        (cutoff.isoformat(timespec="seconds"),),
    ).fetchall()
    count = len(rows)
    if dry_run:
        return count
    for row in rows:
        _remove_file(settings, row["image_path"])
        conn.execute("UPDATE captures SET image_path = NULL WHERE id = ?", (row["id"],))
    conn.commit()
    prune_logs(conn)
    return count


def image_file(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> Path | None:
    """The stored photo for a capture, if it still exists."""
    row = conn.execute("SELECT image_path FROM captures WHERE id = ?", (capture_id,)).fetchone()
    return _inside(settings, row["image_path"], settings.images_dir) if row else None
