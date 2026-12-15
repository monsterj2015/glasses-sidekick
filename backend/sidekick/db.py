"""SQLite storage: captures, receipts, usage, app logs and full-text search."""

from __future__ import annotations

import sqlite3
from datetime import UTC, datetime
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS captures (
    id          TEXT PRIMARY KEY,
    created_at  TEXT NOT NULL,          -- UTC, ISO 8601
    mode        TEXT NOT NULL,
    transcript  TEXT NOT NULL,
    image_path  TEXT,                   -- relative to the data dir; NULL once deleted
    audio_path  TEXT,                   -- a "save that" clip; NULL once deleted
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


def connect(db_path: Path | str) -> sqlite3.Connection:
    """Open (and create if needed) the database."""
    if str(db_path) != ":memory:":
        Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    # check_same_thread=False: FastAPI runs sync endpoints in a thread pool.
    conn = sqlite3.connect(db_path, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    # Deleted rows are overwritten, not just unlinked, so "forget" leaves nothing in the file.
    conn.execute("PRAGMA secure_delete = ON")
    conn.executescript(SCHEMA)
    # Columns added after a table first shipped. CREATE TABLE IF NOT EXISTS leaves old tables as
    # they were, so add what is missing.
    added = [
        ("shopping_list", "capture_id", "TEXT"),
        ("captures", "audio_path", "TEXT"),
        # Every capture a nightly-review finding was based on, so forgetting any one removes it.
        ("reminders", "sources_json", "TEXT"),
    ]
    for table, column, kind in added:
        have = {row["name"] for row in conn.execute(f"PRAGMA table_info({table})")}
        if column not in have:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {kind}")
    conn.commit()
    return conn
