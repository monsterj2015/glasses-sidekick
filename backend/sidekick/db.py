"""SQLite storage: captures, receipts, usage, app logs and full-text search."""

from __future__ import annotations

import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, datetime
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS captures (
    id          TEXT PRIMARY KEY,
    created_at  TEXT NOT NULL,          -- UTC, ISO 8601
    mode        TEXT NOT NULL,
    transcript  TEXT NOT NULL,
    image_path  TEXT,                   -- relative to the data dir; NULL once deleted
    place       TEXT,
    lat         REAL,
    lon         REAL,
    speech      TEXT NOT NULL,
    display     TEXT NOT NULL,
    data_json   TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS receipts (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id      TEXT NOT NULL REFERENCES captures(id),
    merchant        TEXT,
    date            TEXT,               -- YYYY-MM-DD as printed on the receipt
    subtotal_cents  INTEGER,
    tax_cents       INTEGER,
    tip_cents       INTEGER,
    total_cents     INTEGER,
    payment_type    TEXT,
    card_last4      TEXT,
    category        TEXT,
    return_by       TEXT
);
CREATE INDEX IF NOT EXISTS receipts_dupe ON receipts (date, total_cents);

CREATE TABLE IF NOT EXISTS receipt_items (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    receipt_id  INTEGER NOT NULL REFERENCES receipts(id),
    name        TEXT NOT NULL,
    qty         REAL,
    price_cents INTEGER
);

CREATE TABLE IF NOT EXISTS usage (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    ts                  TEXT NOT NULL,
    capture_id          TEXT,
    purpose             TEXT NOT NULL,  -- 'router' or a mode name
    model               TEXT NOT NULL,
    input_tokens        INTEGER NOT NULL,
    output_tokens       INTEGER NOT NULL,
    cache_write_tokens  INTEGER NOT NULL,
    cache_read_tokens   INTEGER NOT NULL,
    cost_usd            REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS usage_ts ON usage (ts);

-- Small settings documents, such as the silent-controls mapping
CREATE TABLE IF NOT EXISTS settings_kv (
    key         TEXT PRIMARY KEY,
    value_json  TEXT NOT NULL,
    updated_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS logs (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    received_at TEXT NOT NULL,
    ts          TEXT,                   -- time on the phone
    level       TEXT NOT NULL,
    source      TEXT NOT NULL,
    event       TEXT NOT NULL,
    message     TEXT NOT NULL,
    data_json   TEXT NOT NULL
);

-- find: things I asked it to remember
CREATE TABLE IF NOT EXISTS items (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id  TEXT NOT NULL REFERENCES captures(id),
    name        TEXT NOT NULL,
    name_key    TEXT NOT NULL,
    place       TEXT NOT NULL,
    created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS items_key ON items (name_key, created_at);

CREATE TABLE IF NOT EXISTS inventory_snapshots (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id    TEXT NOT NULL REFERENCES captures(id),
    location      TEXT NOT NULL,
    location_key  TEXT NOT NULL,
    created_at    TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS inventory_items (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    snapshot_id  INTEGER NOT NULL REFERENCES inventory_snapshots(id),
    name         TEXT NOT NULL,
    name_key     TEXT NOT NULL,
    count        INTEGER
);

CREATE TABLE IF NOT EXISTS shopping_list (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    name      TEXT NOT NULL,
    name_key  TEXT NOT NULL,
    added_at  TEXT NOT NULL,
    done_at   TEXT,
    capture_id TEXT
);

-- compare: products I price-checked
CREATE TABLE IF NOT EXISTS watchlist (
    id                INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id        TEXT NOT NULL REFERENCES captures(id),
    product           TEXT NOT NULL,
    barcode           TEXT,
    best_price_cents  INTEGER,
    best_store        TEXT,
    offers_json       TEXT NOT NULL,
    created_at        TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plants (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    name        TEXT NOT NULL,
    name_key    TEXT NOT NULL UNIQUE,
    species     TEXT,
    created_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plant_logs (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    plant_id    INTEGER NOT NULL REFERENCES plants(id),
    capture_id  TEXT REFERENCES captures(id),
    created_at  TEXT NOT NULL,
    kind        TEXT NOT NULL,          -- 'check' or 'watered'
    data_json   TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pets (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    name        TEXT NOT NULL,
    name_key    TEXT NOT NULL UNIQUE,
    created_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pet_logs (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    pet_id      INTEGER NOT NULL REFERENCES pets(id),
    capture_id  TEXT REFERENCES captures(id),
    created_at  TEXT NOT NULL,
    worrying    INTEGER NOT NULL,
    data_json   TEXT NOT NULL
);

-- games: the one game in progress, if any
CREATE TABLE IF NOT EXISTS game_state (
    id          INTEGER PRIMARY KEY CHECK (id = 1),
    game        TEXT NOT NULL,
    state_json  TEXT NOT NULL,
    updated_at  TEXT NOT NULL
);

-- brain: reminders I asked for, and things the nightly review found
CREATE TABLE IF NOT EXISTS reminders (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id    TEXT REFERENCES captures(id),
    source        TEXT NOT NULL,        -- 'me', 'brain' or a mode name
    kind          TEXT NOT NULL,
    text          TEXT NOT NULL,
    due           TEXT,                 -- YYYY-MM-DD
    created_at    TEXT NOT NULL,
    delivered_at  TEXT,                 -- when it was spoken as a heads-up
    done_at       TEXT
);

CREATE TABLE IF NOT EXISTS brain_runs (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    started_at   TEXT NOT NULL,
    batch_id     TEXT NOT NULL,
    status       TEXT NOT NULL,         -- 'queued', 'done' or 'failed'
    finished_at  TEXT,
    findings     INTEGER,
    detail       TEXT
);

-- The nightly chief of staff (Round C): one row per model per night, side by side the first week
CREATE TABLE IF NOT EXISTS chief_runs (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    day          TEXT NOT NULL,         -- the local date the brief is for
    model        TEXT NOT NULL,
    batch_id     TEXT NOT NULL,
    status       TEXT NOT NULL,         -- 'queued', 'done' or 'failed'
    started_at   TEXT NOT NULL,
    finished_at  TEXT,
    brief_json   TEXT,
    cost_usd     REAL,
    picked       INTEGER NOT NULL DEFAULT 0,
    detail       TEXT
);

-- The Visual Coach (Round C): one puzzle being worked on, kept 30 minutes after its last use
CREATE TABLE IF NOT EXISTS coach_sessions (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    kind         TEXT NOT NULL,         -- 'cube', 'bill', 'recipe', 'parking', 'sudoku'
    started_at   TEXT NOT NULL,
    updated_at   TEXT NOT NULL,
    state_json   TEXT NOT NULL,
    hint_level   INTEGER NOT NULL DEFAULT 0,
    help_ok      INTEGER                -- competitive puzzles: NULL until asked
);

-- Short replies (Round C fixes): what's left of the newest reply, for "tell me more". One row.
CREATE TABLE IF NOT EXISTS more_parts (
    capture_id   TEXT PRIMARY KEY,
    created_at   TEXT NOT NULL,
    parts_json   TEXT NOT NULL
);

-- Autocorrect (Round C finish): a misheard command the wearer corrected, as words only
-- ("thank card" -> "think hard"). Linked to the capture that corrected it, so forgetting it
-- forgets the pair.
CREATE TABLE IF NOT EXISTS heard_pairs (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at   TEXT NOT NULL,
    capture_id   TEXT,
    said         TEXT NOT NULL,
    meant        TEXT NOT NULL,
    how          TEXT NOT NULL          -- 'repeat', 'said' or 'asked'
);

-- Self-tuning (Round C): the nightly proposals and what became of them (the change log)
CREATE TABLE IF NOT EXISTS tuning_runs (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    day          TEXT NOT NULL,
    batch_id     TEXT NOT NULL,
    status       TEXT NOT NULL,         -- 'queued', 'done' or 'failed'
    started_at   TEXT NOT NULL,
    detail       TEXT
);
CREATE TABLE IF NOT EXISTS tuning_proposals (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id       INTEGER,
    created_at   TEXT NOT NULL,
    kind         TEXT NOT NULL,         -- 'tuning', 'route_rule' or 'heard_fix'
    key          TEXT,
    value        TEXT,
    phrase       TEXT,                  -- a route rule's words, matched whole
    mode         TEXT,
    evidence     TEXT,
    status       TEXT NOT NULL,         -- proposed, approved, rejected, undone, replaced, invalid
    decided_at   TEXT,
    before_json  TEXT,
    detail       TEXT
);

-- review: saved notes marked "keep", asked again as quizzes at growing intervals
CREATE TABLE IF NOT EXISTS reviews (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    capture_id     TEXT NOT NULL REFERENCES captures(id),
    question       TEXT NOT NULL,
    answer         TEXT NOT NULL,
    step           INTEGER NOT NULL DEFAULT 0,  -- 0-based: how many times it has been asked
    due_at         TEXT NOT NULL,          -- UTC; the start of the local day it is due
    created_at     TEXT NOT NULL,
    last_asked_at  TEXT,
    retired_at     TEXT,                   -- "drop that one": kept, but never asked again
    kept_by        TEXT                    -- the command that kept it (most recently)
);
CREATE INDEX IF NOT EXISTS reviews_due ON reviews (due_at);

CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(capture_id UNINDEXED, text);
"""


def now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def parse_time(value: str | None) -> str | None:
    """A time sent by the phone, as the UTC ISO 8601 text the database uses everywhere.

    Stored times are compared as text (ordering, retention, "forget today"), so anything that
    is not a real time, or is in another zone, has to be fixed or refused before it is stored.
    Raises ValueError for text that is not a time. A time with no zone is taken as UTC.
    """
    if value is None or not value.strip():
        return None
    try:
        parsed = datetime.fromisoformat(value.strip().replace("Z", "+00:00"))
    except ValueError as e:
        raise ValueError("time must be an ISO 8601 time such as 2026-12-15T14:03:00Z") from e
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC).isoformat(timespec="seconds")


# How long one connection waits for another's write to finish before giving up.
BUSY_TIMEOUT_MS = 10_000


def open_db(db_path: Path | str) -> sqlite3.Connection:
    """One more connection to a database that `connect` has already set up.

    Each command gets its own, so a slow model call in one command never makes another wait.
    Connections are in autocommit mode: every statement is its own transaction unless it is
    inside `transaction()`. Nothing is ever left open across a model call, so nothing ever
    waits on one. WAL lets readers carry on while one connection writes.
    """
    # check_same_thread=False: FastAPI runs sync endpoints in a thread pool.
    conn = sqlite3.connect(db_path, check_same_thread=False, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute(f"PRAGMA busy_timeout = {BUSY_TIMEOUT_MS}")
    conn.execute("PRAGMA foreign_keys = ON")
    # Deleted rows are overwritten, not just unlinked, so "forget" leaves nothing in the file.
    conn.execute("PRAGMA secure_delete = ON")
    return conn


@contextmanager
def transaction(conn: sqlite3.Connection) -> Iterator[sqlite3.Connection]:
    """Several statements that must all happen or none, such as deleting a capture."""
    if conn.in_transaction:
        # Already inside one (a delete called from a bigger delete): join it.
        yield conn
        return
    conn.execute("BEGIN IMMEDIATE")
    try:
        yield conn
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("COMMIT")


def connect(db_path: Path | str) -> sqlite3.Connection:
    """Open (and create if needed) the database."""
    if str(db_path) != ":memory:":
        Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    conn = open_db(db_path)
    # Write-ahead log: other connections, and other processes such as `sidekick say` run
    # while the server is up, can read during a write. The setting is kept in the file.
    conn.execute("PRAGMA journal_mode = WAL")
    conn.execute("PRAGMA synchronous = NORMAL")
    conn.executescript(SCHEMA)
    # Columns added after a table first shipped. CREATE TABLE IF NOT EXISTS leaves old tables as
    # they were, so add what is missing.
    added = [
        # A Visual Coach session ended by another puzzle or "stop coaching" (Round C fixes).
        ("coach_sessions", "ended_at", "TEXT"),
        ("shopping_list", "capture_id", "TEXT"),
        # Every capture a nightly-review finding was based on, so forgetting any one removes it.
        ("reminders", "sources_json", "TEXT"),
        # The other person in a promise (the commitment catcher), as the wearer said the name.
        ("reminders", "who", "TEXT"),
        # The reason under a reminder's short title (Round B.3 Part C).
        ("reminders", "why", "TEXT"),
        # A "next time" trigger: 'place', 'object' or 'person', what it waits for as it was
        # said ("Costco"), and when it fired.
        ("reminders", "trigger_kind", "TEXT"),
        ("reminders", "trigger_value", "TEXT"),
        ("reminders", "trigger_fired_at", "TEXT"),
        # Spaced review: the "keep this" command that kept the quiz.
        ("reviews", "kept_by", "TEXT"),
        # Why this model did this call (Round C model policy): shown on the card and in logs.
        ("usage", "reason", "TEXT"),
    ]
    for table, column, kind in added:
        have = {row["name"] for row in conn.execute(f"PRAGMA table_info({table})")}
        if column not in have:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {kind}")
    # One quiz for each saved thing. Made here, not in the schema, so a database that already
    # has the table gets the index too, after any second quiz for the same thing is removed.
    conn.execute(
        "DELETE FROM reviews WHERE id NOT IN (SELECT MIN(id) FROM reviews GROUP BY capture_id)"
    )
    conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS reviews_capture ON reviews (capture_id)")
    conn.commit()
    _drop_saved_audio(conn, db_path)
    return conn


def _drop_saved_audio(conn: sqlite3.Connection, db_path: Path | str) -> None:
    """ "Save that" kept an audio clip for a short while in December 2026. It keeps text only
    now, so a database from then has its clips deleted and the column that pointed at them
    removed. A database made since has no such column and nothing happens."""
    have = {row["name"] for row in conn.execute("PRAGMA table_info(captures)")}
    if "audio_path" not in have:
        return
    if str(db_path) != ":memory:":
        folder = (Path(db_path).parent / "audio").resolve()
        rows = conn.execute("SELECT audio_path FROM captures WHERE audio_path IS NOT NULL")
        for row in rows.fetchall():
            clip = (Path(db_path).parent / row["audio_path"]).resolve()
            if folder in clip.parents and clip.is_file():
                clip.unlink()
        # Folders are removed only once empty, deepest first.
        if folder.is_dir():
            for sub in sorted((p for p in folder.rglob("*") if p.is_dir()), reverse=True):
                if not any(sub.iterdir()):
                    sub.rmdir()
            if not any(folder.iterdir()):
                folder.rmdir()
    conn.execute("ALTER TABLE captures DROP COLUMN audio_path")
    conn.commit()
