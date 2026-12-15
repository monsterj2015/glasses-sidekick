"""Deleting captures: "forget that", "forget today", the dashboard and the retention job."""

from __future__ import annotations

import sqlite3
from datetime import UTC, datetime, timedelta
from pathlib import Path

from .config import Settings


def _inside(settings: Settings, stored: str | None, root: Path) -> Path | None:
    """The file a stored relative path points at, if it exists inside `root`."""
    if not stored:
        return None
    path = (settings.data_dir / stored).resolve()
    if root.resolve() not in path.parents or not path.is_file():
        return None
    return path


def _remove_file(settings: Settings, stored: str | None, root: Path | None = None) -> bool:
    # Only ever delete inside the images folder (or the audio folder, for a clip).
    path = _inside(settings, stored, root or settings.images_dir)
    if path is None:
        return False
    path.unlink()
    return True


def delete_capture(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> bool:
    """Remove one capture: its photo, everything extracted from it, and its search entry."""
    row = conn.execute(
        "SELECT image_path, audio_path FROM captures WHERE id = ?", (capture_id,)
    ).fetchone()
    if row is None:
        return False
    _remove_file(settings, row["image_path"])
    _remove_file(settings, row["audio_path"], settings.audio_dir)
    one = (capture_id,)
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
    conn.execute("UPDATE usage SET capture_id = NULL WHERE capture_id = ?", one)
    conn.execute("DELETE FROM search WHERE capture_id = ?", one)
    conn.execute("DELETE FROM captures WHERE id = ?", one)
    conn.commit()
    return True


def forget_last(conn: sqlite3.Connection, settings: Settings, skip: str) -> sqlite3.Row | None:
    """Delete the most recent capture other than `skip` (the forget command itself)."""
    row = conn.execute(
        "SELECT id, mode, transcript, created_at FROM captures"
        " WHERE id != ? AND mode != 'forget' ORDER BY created_at DESC, rowid DESC LIMIT 1",
        (skip,),
    ).fetchone()
    if row is not None:
        delete_capture(conn, settings, row["id"])
    return row


def forget_today(conn: sqlite3.Connection, settings: Settings, skip: str) -> int:
    """Delete every capture made today (this PC's local day) other than `skip`."""
    start = datetime.now().astimezone().replace(hour=0, minute=0, second=0, microsecond=0)
    rows = conn.execute(
        "SELECT id FROM captures WHERE id != ? AND created_at >= ?",
        (skip, start.astimezone(UTC).isoformat(timespec="seconds")),
    ).fetchall()
    for row in rows:
        delete_capture(conn, settings, row["id"])
    return len(rows)


def run_retention(conn: sqlite3.Connection, settings: Settings, dry_run: bool = False) -> int:
    """Delete photos and audio clips older than the retention period. Extracted text stays.

    Returns how many files were (or would be) deleted.
    """
    cutoff = datetime.now(UTC) - timedelta(days=settings.image_retention_days)
    rows = conn.execute(
        "SELECT id, image_path, audio_path FROM captures"
        " WHERE (image_path IS NOT NULL OR audio_path IS NOT NULL) AND created_at < ?",
        (cutoff.isoformat(timespec="seconds"),),
    ).fetchall()
    count = sum((r["image_path"] is not None) + (r["audio_path"] is not None) for r in rows)
    if dry_run:
        return count
    for row in rows:
        _remove_file(settings, row["image_path"])
        _remove_file(settings, row["audio_path"], settings.audio_dir)
        conn.execute(
            "UPDATE captures SET image_path = NULL, audio_path = NULL WHERE id = ?", (row["id"],)
        )
    conn.commit()
    return count


def image_file(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> Path | None:
    """The stored photo for a capture, if it still exists."""
    row = conn.execute("SELECT image_path FROM captures WHERE id = ?", (capture_id,)).fetchone()
    return _inside(settings, row["image_path"], settings.images_dir) if row else None


# Audio containers the phone may send, by their first bytes.
AUDIO_TYPES = {"m4a": "audio/mp4", "wav": "audio/wav", "caf": "audio/x-caf"}
MAX_CLIP_BYTES = 8 * 1024 * 1024


def audio_kind(blob: bytes) -> str | None:
    """ "m4a", "wav" or "caf" from the file's own header, or None for anything else."""
    if blob[4:8] == b"ftyp":
        return "m4a"
    if blob[:4] == b"RIFF" and blob[8:12] == b"WAVE":
        return "wav"
    if blob[:4] == b"caff":
        return "caf"
    return None


def store_clip(settings: Settings, capture_id: str, when_iso: str, blob: bytes) -> Path:
    """Save a "save that" clip under audio/YYYY/MM/ and return its path relative to the data dir."""
    kind = audio_kind(blob)
    if kind is None:
        raise ValueError("The audio clip must be an m4a, wav or caf file")
    folder = settings.audio_dir / when_iso[:4] / when_iso[5:7]
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{capture_id}.{kind}"
    path.write_bytes(blob)
    return path.relative_to(settings.data_dir)


def audio_file(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> Path | None:
    """The stored clip for a capture, if it still exists."""
    row = conn.execute("SELECT audio_path FROM captures WHERE id = ?", (capture_id,)).fetchone()
    return _inside(settings, row["audio_path"], settings.audio_dir) if row else None
