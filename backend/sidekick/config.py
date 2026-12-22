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
    "claude-sonnet-5-6": Price(input=2.00, output=10.00, cache_read=0.10),
    # The older models below also answer when a safety classifier declines a request on a newer
    # one (the API's fallback), and that answer is billed as the model that gave it.
    "claude-sonnet-5-5": Price(input=2.00, output=10.00, cache_read=0.10),
    "claude-sonnet-5": Price(input=2.00, output=10.00, cache_read=0.20),
    # The deep tier ("think hard"), about four times the smart model.
    "claude-fable-5-2": Price(input=8.00, output=40.00, cache_read=0.20),
    "claude-fable-5-1": Price(input=10.00, output=50.00, cache_read=0.25),
    # The plan tier: nightly and weekly batches, multi-step plans (Round C). Checked
    # 2026-12-21 on https://platform.claude.com/docs/en/about-claude/pricing.
    "claude-opus-5-6": Price(input=4.00, output=20.00, cache_read=0.20),
    "claude-opus-5-5": Price(input=4.00, output=20.00, cache_read=0.20),
    "claude-opus-5": Price(input=5.00, output=25.00, cache_read=0.50),
    "claude-opus-4-8": Price(input=5.00, output=25.00, cache_read=0.50),
}


@dataclass(frozen=True)
class Settings:
    bearer_token: str = ""
    monthly_budget_usd: float = 15.0
    # A bad day (a retry storm, a loop) stops here instead of eating the month. 0 turns it off.
    daily_budget_usd: float = 1.50
    fast_model: str = "claude-haiku-5-5"  # routing and quick looks
    smart_model: str = "claude-sonnet-5-6"  # receipts, shopping, plants, pets
    plan_model: str = "claude-opus-5-6"  # nightly and weekly batches, multi-step plans
    data_dir: Path = REPO_ROOT / "data"
    image_retention_days: int = 30
    # Long edge in pixels sent to Claude. Larger keeps small receipt print readable; smaller is
    # quicker to upload and for the model to read (768 since the latency pass, was 1024).
    quick_image_px: int = 768
    detail_image_px: int = 1568
    # Cost-ordered routing (SPEC section 5): an open question goes to the fast model first and
    # only moves up to the smart one when the fast model says it cannot answer well. Off by
    # default. Which route answered is reported on every reply whether this is on or not.
    cost_routing: bool = False
    # The translate mode (signs and menus, and "translate what I say"). Off by default.
    translator: bool = False
    # Brain 2.0: the morning brief, said when the glasses go on in the morning. No model.
    morning_brief: bool = False
    # Brain 2.0: the deep tier. "Sidekick, think hard about ..." goes to the deep model.
    # Off by default.
    deep: bool = False
    deep_model: str = "claude-fable-5-2"
    # Thinking hard stops for the day at this many dollars, inside the monthly guard. 0: off.
    deep_daily_cap_usd: float = 0.75
    # Brain 2.0: the commitment catcher. A saved note is read once by the fast model for
    # promises (who, what, by when), which become reminders. Off by default.
    promises: bool = False
    # Brain 2.0: story reminders. Each reminder also says when, and in what words, it was
    # made, on the Brain tab and in the heads-up. No model. Off by default.
    stories: bool = False
    # Brain 2.0: "next time" triggers. A reminder that waits for a place or a thing (watched
    # for by the phone; the PC never learns where the phone is) or for "I'm with Jake".
    triggers: bool = False
    # Brain 2.0: the Brain MCP server (`python -m sidekick mcp`), read-only, for Claude Code and
    # the Claude desktop app on this PC. Stdio only, and it needs the bearer token. Off by default.
    mcp: bool = False
    # Brain 2.0: spaced review. A note marked "keep this" comes back as a short spoken quiz at
    # growing intervals; marking makes one fast-model call. Off by default.
    review: bool = False
    # Round C: the nightly chief of staff, a morning brief written by Opus 5.6 and Fable 5.2 side
    # by side for a week, then by the one picked more often. Off by default.
    chief: bool = False
    # Round C: self-tuning. A nightly Opus batch proposes changes to data/tuning.json and the
    # routing rules, with evidence; nothing changes until approved on the dashboard. Off.
    self_tuning: bool = False
    # Round C: the Visual Coach (cube, then bills, recipes, parking signs, Sudoku). Off.
    coach: bool = False
    # The most quizzes handed to the phone in one day, so a backlog is not a stream.
    review_daily_max: int = 3
    # Live answers (weather, news, prices...). Web searches for them stop for the day at this
    # many dollars; weather and the time are free and carry on. 0 turns the cap off.
    live_daily_cap_usd: float = 0.25
    # The most web searches one live question may run. Each is billed.
    live_searches: int = 2
    live_metric: bool = False  # Celsius and km/h instead of Fahrenheit and mph
    voice: str = "af_heart"  # Kokoro voice used when the phone doesn't ask for one
    prices: dict[str, Price] = field(default_factory=lambda: dict(DEFAULT_PRICES))

    @property
    def db_path(self) -> Path:
        return self.data_dir / "sidekick.db"

    @property
    def images_dir(self) -> Path:
        return self.data_dir / "images"

    @property
    def voice_dir(self) -> Path:
        return self.data_dir / "voice"

    def model_for(self, tier: str) -> str:
        if tier == "deep":
            return self.deep_model
        if tier == "plan":
            return self.plan_model
        return self.smart_model if tier == "smart" else self.fast_model


def flag(name: str) -> bool:
    """A feature switch from the environment: on for 1, true, yes or on."""
    return os.environ.get(name, "").strip().lower() in {"1", "true", "yes", "on"}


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
        plan_model=os.environ.get("SIDEKICK_PLAN_MODEL", defaults.plan_model),
        data_dir=Path(data_dir) if data_dir else defaults.data_dir,
        cost_routing=flag("SIDEKICK_COST_ROUTING"),
        translator=flag("SIDEKICK_TRANSLATOR"),
        morning_brief=flag("SIDEKICK_MORNING_BRIEF"),
        deep=flag("SIDEKICK_DEEP"),
        promises=flag("SIDEKICK_PROMISES"),
        stories=flag("SIDEKICK_STORIES"),
        triggers=flag("SIDEKICK_TRIGGERS"),
        mcp=flag("SIDEKICK_MCP"),
        review=flag("SIDEKICK_REVIEW"),
        chief=flag("SIDEKICK_CHIEF"),
        self_tuning=flag("SIDEKICK_SELF_TUNING"),
        coach=flag("SIDEKICK_COACH"),
        review_daily_max=int(
            os.environ.get("SIDEKICK_REVIEW_DAILY_MAX", defaults.review_daily_max)
        ),
        deep_model=os.environ.get("SIDEKICK_DEEP_MODEL", defaults.deep_model),
        deep_daily_cap_usd=float(
            os.environ.get("SIDEKICK_DEEP_DAILY_CAP_USD", defaults.deep_daily_cap_usd)
        ),
        live_daily_cap_usd=float(
            os.environ.get("SIDEKICK_LIVE_DAILY_CAP_USD", defaults.live_daily_cap_usd)
        ),
        live_searches=int(os.environ.get("SIDEKICK_LIVE_SEARCHES", defaults.live_searches)),
        live_metric=flag("SIDEKICK_LIVE_METRIC"),
        voice=os.environ.get("SIDEKICK_VOICE", defaults.voice),
        image_retention_days=int(
            os.environ.get("SIDEKICK_IMAGE_RETENTION_DAYS", defaults.image_retention_days)
        ),
    )
