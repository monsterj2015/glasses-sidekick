"""Budget guard for Claude spending: a monthly cap, a daily cap and a hard stop.

- At a cap (month or day), anything that is not essential is refused. Receipts, notes and the
  like still run.
- At 120% of a cap, everything that costs money is refused, essentials included. This is the
  ceiling on receipts: a retry storm or a run of huge photos stops here.
- Things that cost nothing (forget, lookups answered from the database) always run.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from datetime import UTC, datetime

from .config import Settings

WARN_AT = 0.80
HARD_STOP_AT = 1.20


@dataclass(frozen=True)
class BudgetStatus:
    spent_usd: float
    cap_usd: float
    today_usd: float = 0.0
    daily_cap_usd: float = 0.0  # 0 means no daily cap

    @property
    def ratio(self) -> float:
        return self.spent_usd / self.cap_usd if self.cap_usd > 0 else 1.0

    @property
    def day_ratio(self) -> float:
        return self.today_usd / self.daily_cap_usd if self.daily_cap_usd > 0 else 0.0

    @property
    def warn(self) -> bool:
        return WARN_AT <= self.ratio < 1.0

    @property
    def blocked(self) -> bool:
        """A cap is reached: only essential and free things run."""
        return self.ratio >= 1.0 or self.day_ratio >= 1.0

    @property
    def hard(self) -> bool:
        """120% of a cap: nothing that costs money runs, essentials included."""
        return self.ratio >= HARD_STOP_AT or self.day_ratio >= HARD_STOP_AT

    def warning(self) -> str:
        if self.ratio < 1.0 and self.day_ratio >= 1.0:
            return f"Heads up: today's ${self.daily_cap_usd:.2f} Claude limit is used up."
        return f"Heads up: {self.ratio:.0%} of this month's Claude budget is used."

    def refusal(self) -> str:
        if self.ratio < 1.0 and self.day_ratio >= 1.0:
            return (
                f"Today's ${self.daily_cap_usd:.2f} Claude limit is used up, "
                "so I can't do that until tomorrow."
            )
        return (
            f"This month's ${self.cap_usd:.0f} Claude budget is used up, "
            "so I can't do that until next month."
        )

    def hard_refusal(self) -> str:
        if self.ratio < HARD_STOP_AT:
            return (
                "Today's Claude spending is well past its limit, so I've stopped everything "
                "that costs money until tomorrow."
            )
        return (
            "This month's Claude spending is well past its budget, so I've stopped everything "
            "that costs money until next month."
        )


def _since(conn: sqlite3.Connection, start: datetime) -> float:
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE ts >= ?",
        (start.astimezone(UTC).isoformat(timespec="seconds"),),
    ).fetchone()
    return float(row[0])


def month_spend(conn: sqlite3.Connection, now: datetime | None = None) -> float:
    """Dollars spent since the first of the month, in the time zone of `now` (default: this
    PC's), so the month does not roll over in the early evening of its last day."""
    now = now or datetime.now().astimezone()
    return _since(conn, now.replace(day=1, hour=0, minute=0, second=0, microsecond=0))


def today_spend(conn: sqlite3.Connection, now: datetime | None = None) -> float:
    """Dollars spent since midnight, in the time zone of `now` (default: this PC's)."""
    now = now or datetime.now().astimezone()
    return _since(conn, now.replace(hour=0, minute=0, second=0, microsecond=0))


def purpose_today(conn: sqlite3.Connection, purpose: str, now: datetime | None = None) -> float:
    """Dollars spent since midnight on calls made for one purpose, such as "live"."""
    now = now or datetime.now().astimezone()
    start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE ts >= ? AND purpose = ?",
        (start.astimezone(UTC).isoformat(timespec="seconds"), purpose),
    ).fetchone()
    return float(row[0])


def status(
    conn: sqlite3.Connection, settings: Settings, now: datetime | None = None
) -> BudgetStatus:
    return BudgetStatus(
        spent_usd=month_spend(conn, now),
        cap_usd=settings.monthly_budget_usd,
        today_usd=today_spend(conn, now),
        daily_cap_usd=settings.daily_budget_usd,
    )


def model_today(conn: sqlite3.Connection, prefix: str, now: datetime | None = None) -> float:
    """Dollars spent since midnight on one model family ("claude-opus"), for its daily cap."""
    now = now or datetime.now().astimezone()
    start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    row = conn.execute(
        "SELECT COALESCE(SUM(cost_usd), 0) FROM usage WHERE ts >= ? AND model LIKE ?",
        (start.astimezone(UTC).isoformat(timespec="seconds"), prefix + "%"),
    ).fetchone()
    return float(row[0])
