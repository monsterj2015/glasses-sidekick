from __future__ import annotations

import io
from pathlib import Path

import pytest
from PIL import Image

from sidekick.claude_client import Claude
from sidekick.config import Settings
from sidekick.db import connect
from sidekick.fake_claude import FakeBackend
from sidekick.pipeline import Deps

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture
def settings(tmp_path) -> Settings:
    # The daily cap is off here so tests of the monthly budget can spend freely; it has
    # its own tests.
    return Settings(bearer_token="test-token", data_dir=tmp_path / "data", daily_budget_usd=0)


@pytest.fixture
def fake() -> FakeBackend:
    return FakeBackend()


@pytest.fixture
def deps(settings, fake) -> Deps:
    conn = connect(settings.db_path)
    yield Deps(settings=settings, conn=conn, claude=Claude(fake, settings, conn))
    conn.close()


@pytest.fixture
def photo() -> bytes:
    """A small blank JPEG. FakeClaude never looks at the pixels."""
    buf = io.BytesIO()
    Image.new("RGB", (300, 400), "white").save(buf, format="JPEG")
    return buf.getvalue()


def spend(deps: Deps, usd: float, ts: str | None = None) -> None:
    """Pretend this much has already been spent this month (or at `ts`, a UTC ISO time)."""
    from sidekick.db import now_iso

    deps.conn.execute(
        "INSERT INTO usage (ts, purpose, model, input_tokens, output_tokens,"
        " cache_write_tokens, cache_read_tokens, cost_usd) VALUES (?, 'test', 'm', 0, 0, 0, 0, ?)",
        (ts or now_iso(), usd),
    )
    deps.conn.commit()
