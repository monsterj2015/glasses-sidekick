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

CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(capture_id UNINDEXED, text);
"""


def now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


def connect(db_path: Path | str) -> sqlite3.Connection:
    """Open (and create if needed) the database."""
    if str(db_path) != ":memory:":
        Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    # check_same_thread=False: FastAPI runs sync endpoints in a thread pool.
    conn = sqlite3.connect(db_path, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.executescript(SCHEMA)
    return conn
