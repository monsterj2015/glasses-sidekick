"""Accuracy check against the real model. Costs money, so it never runs in tests or CI.

SPEC section 4, mode 1: total and date exactly right on at least 9 of 10 receipts.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

from .claude_client import Claude, ClaudeError
from .config import REPO_ROOT
from .images import load_image
from .modes.receipt import extract, parse_cents, parse_date

RECEIPT_FIXTURES = REPO_ROOT / "backend" / "tests" / "fixtures" / "receipts"
PASS_MARK = 9


@dataclass
class ReceiptResult:
    file: str
    expected_total: int | None
    got_total: int | None
    expected_date: str | None
    got_date: str | None
    cost_usd: float
    error: str = ""

    @property
    def ok(self) -> bool:
        return (
            not self.error
            and self.got_total == self.expected_total
            and self.got_date == self.expected_date
        )


def run_receipt_eval(claude: Claude, folder: Path = RECEIPT_FIXTURES) -> list[ReceiptResult]:
    """Read every fixture receipt with the real model and compare total and date."""
    expected = json.loads((folder / "expected.json").read_text(encoding="utf-8"))
    results = []
    for name, want in sorted(expected.items()):
        want_total = parse_cents(want["total"])
        result = ReceiptResult(name, want_total, None, want["date"], None, 0.0)
        try:
            got, reply = extract(claude, load_image((folder / name).read_bytes()), purpose="eval")
            result.got_total = parse_cents(got.total) if got.is_receipt else None
            result.got_date = parse_date(got.date)
            result.cost_usd = reply.cost_usd
        except ClaudeError as e:
            result.error = str(e)
        results.append(result)
    return results
