"""Monthly budget guard for Claude spending."""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from datetime import UTC, datetime

WARN_AT = 0.80


@dataclass(frozen=True)
class BudgetStatus:
    spent_usd: float
    cap_usd: float

    @property
    def ratio(self) -> float:
        return self.spent_usd / self.cap_usd if self.cap_usd > 0 else 1.0

    @property
    def warn(self) -> bool:
        return WARN_AT <= self.ratio < 1.0

    @property
    def blocked(self) -> bool:
        return self.ratio >= 1.0

    def warning(self) -> str:
        return f"Heads up: {self.ratio:.0%} of this month's Claude budget is used."

    def refusal(self) -> str:
        return (
            f"This month's ${self.cap_usd:.0f} Claude budget is used up, "
            "so I can't do that until next month."
        )


def month_spend(conn: sqlite3.Connection, now: datetime | None = None) -> float:
    """Dollars spent since the first of the current month (UTC)."""
    now = now or datetime.now(UTC)
    start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE ts >= ?",
        (start.isoformat(timespec="seconds"),),
    ).fetchone()
    return float(row[0])


def today_spend(conn: sqlite3.Connection, now: datetime | None = None) -> float:
    now = now or datetime.now(UTC)
    start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE ts >= ?",
        (start.isoformat(timespec="seconds"),),
    ).fetchone()
    return float(row[0])


def status(conn: sqlite3.Connection, cap_usd: float, now: datetime | None = None) -> BudgetStatus:
    return BudgetStatus(spent_usd=month_spend(conn, now), cap_usd=cap_usd)
