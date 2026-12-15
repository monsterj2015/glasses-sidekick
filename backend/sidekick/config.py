"""Settings, read from the environment and the repo's .env file."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

from dotenv import load_dotenv

REPO_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class Price:
    """US dollars per million tokens."""

    input: float
    output: float
    cache_read: float

    @property
    def cache_write(self) -> float:
        # A 5-minute cache write is billed at 1.25x the input price.
        return self.input * 1.25


# Prices are config, not code: update them here when Anthropic changes them.
DEFAULT_PRICES: dict[str, Price] = {
    "claude-haiku-5-5": Price(input=0.10, output=0.50, cache_read=0.01),
    "claude-sonnet-5-5": Price(input=2.00, output=10.00, cache_read=0.10),
    # Sonnet 5.5 requests can be re-run on this model if a safety classifier declines them.
    "claude-sonnet-5": Price(input=2.00, output=10.00, cache_read=0.20),
}


@dataclass(frozen=True)
class Settings:
    bearer_token: str = ""
    monthly_budget_usd: float = 15.0
    # A bad day (a retry storm, a loop) stops here instead of eating the month. 0 turns it off.
    daily_budget_usd: float = 1.50
    fast_model: str = "claude-haiku-5-5"  # routing and quick looks
    smart_model: str = "claude-sonnet-5-5"  # receipts, shopping, plants, pets
    data_dir: Path = REPO_ROOT / "data"
    image_retention_days: int = 30
    # Long edge in pixels sent to Claude. Larger keeps small receipt print readable; smaller is
    # quicker to upload and for the model to read (768 since the latency pass, was 1024).
    quick_image_px: int = 768
    detail_image_px: int = 1568
    voice: str = "af_heart"  # Kokoro voice used when the phone doesn't ask for one
    prices: dict[str, Price] = field(default_factory=lambda: dict(DEFAULT_PRICES))

    @property
    def db_path(self) -> Path:
        return self.data_dir / "sidekick.db"

    @property
    def images_dir(self) -> Path:
        return self.data_dir / "images"

    @property
    def audio_dir(self) -> Path:
        """Clips kept by "save that". Never sent to Claude."""
        return self.data_dir / "audio"

    @property
    def voice_dir(self) -> Path:
        return self.data_dir / "voice"

    def model_for(self, tier: str) -> str:
        return self.smart_model if tier == "smart" else self.fast_model


def load_settings(env_file: Path | None = None) -> Settings:
    """Read settings. Values already in the environment win over the .env file."""
    load_dotenv(env_file or REPO_ROOT / ".env")
    defaults = Settings()
    data_dir = os.environ.get("SIDEKICK_DATA_DIR")
    return Settings(
        bearer_token=os.environ.get("SIDEKICK_BEARER_TOKEN", ""),
        monthly_budget_usd=float(
            os.environ.get("SIDEKICK_MONTHLY_BUDGET_USD", defaults.monthly_budget_usd)
        ),
        daily_budget_usd=float(
            os.environ.get("SIDEKICK_DAILY_BUDGET_USD", defaults.daily_budget_usd)
        ),
        fast_model=os.environ.get("SIDEKICK_FAST_MODEL", defaults.fast_model),
        smart_model=os.environ.get("SIDEKICK_SMART_MODEL", defaults.smart_model),
        data_dir=Path(data_dir) if data_dir else defaults.data_dir,
        voice=os.environ.get("SIDEKICK_VOICE", defaults.voice),
        image_retention_days=int(
            os.environ.get("SIDEKICK_IMAGE_RETENTION_DAYS", defaults.image_retention_days)
        ),
    )
