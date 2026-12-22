"""`sidekick eval models`: the same photos through each model that could read them, with how
many each got right, how long it took and what it cost. The model policy is picked from this
table. Real models, about 40 cents; nothing is saved."""

from __future__ import annotations

import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
from pathlib import Path

from .claude_client import Backend, Claude, ClaudeError, price_for
from .coach import PUZZLES
from .coach.engine import NEVER_PEOPLE
from .coach.hard_samples import hard_samples
from .coach.samples import Sample, _compare, all_samples
from .config import Settings
from .db import connect
from .images import encode_for_claude
from .routes import model_label

# (model, effort, reads the easy photos too). The dear ones read only the hard photos, where a
# second read would be asked for (Collan's plan of Dec 21).
READERS = (
    ("claude-sonnet-5-5", "low", True),
    ("claude-sonnet-5-6", "low", True),
    ("claude-opus-5-6", "low", True),
    ("claude-opus-5-6", "medium", False),
    ("claude-fable-5-2", "medium", False),
)


@dataclass
class ModelRead:
    model: str
    effort: str
    sample: str
    hard: bool
    ok: bool
    detail: str
    seconds: float
    cost: float  # what was really paid
    uncached: float  # the same tokens with nothing cached, so the order of reads is no help

    @property
    def reader(self) -> str:
        return f"{model_label(self.model)} {self.effort}"


def _read(settings: Settings, backend: Backend, job: tuple[str, str, Sample, bool]) -> ModelRead:
    model, effort, sample, hard = job
    puzzle = PUZZLES[sample.kind]
    own = replace(settings, smart_model=model)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        # A database of its own: the reads run at once, and none belongs in the real one.
        conn = connect(Path(folder) / "eval.db")
        started = time.monotonic()
        try:
            reply = Claude(backend, own, conn).ask(
                purpose="eval",
                tier="smart",
                system=puzzle.reader_prompt + "\n\n" + NEVER_PEOPLE,
                text="The wearer said: help me with this",
                images=[encode_for_claude(sample.image, settings.detail_image_px)],
                schema=puzzle.schema,
                effort=effort,
            )
            seconds = time.monotonic() - started
            ok, detail = _compare(sample, reply.parsed)
        except ClaudeError as e:
            seconds, ok, detail = time.monotonic() - started, False, f"no answer: {e.speech}"
        (cost,) = conn.execute("SELECT COALESCE(SUM(cost_usd), 0) FROM usage").fetchone()
        price = price_for(model, settings.prices)
        (tokens_in, tokens_out) = conn.execute(
            "SELECT COALESCE(SUM(input_tokens + cache_write_tokens + cache_read_tokens), 0),"
            " COALESCE(SUM(output_tokens), 0) FROM usage"
        ).fetchone()
        conn.close()
    uncached = (tokens_in * price.input + tokens_out * price.output) / 1_000_000
    return ModelRead(model, effort, sample.name, hard, ok, detail, seconds, cost, uncached)


def run_models_eval(settings: Settings, backend: Backend) -> list[ModelRead]:
    photos = [(s, False) for s in all_samples()] + [(s, True) for s in hard_samples()]
    jobs = [
        (model, effort, sample, hard)
        for model, effort, easy_too in READERS
        for sample, hard in photos
        if hard or easy_too
    ]
    with ThreadPoolExecutor(max_workers=5) as pool:
        return list(pool.map(lambda job: _read(settings, backend, job), jobs))


def table(reads: list[ModelRead]) -> str:
    """One line per reader: right on the easy and the hard photos, seconds and cents a photo
    (as if nothing was cached)."""
    lines = [f"{'':20}{'easy':>7}{'hard':>7}{'median s':>10}{'slowest':>9}{'cents/photo':>13}"]
    for name in dict.fromkeys(r.reader for r in reads):
        mine = [r for r in reads if r.reader == name]

        def right(hard: bool, mine=mine) -> str:
            some = [r.ok for r in mine if r.hard is hard]
            return f"{sum(some)}/{len(some)}" if some else "-"

        seconds = sorted(r.seconds for r in mine)
        lines.append(
            f"{name:20}{right(False):>7}{right(True):>7}{seconds[len(seconds) // 2]:>10.1f}"
            f"{seconds[-1]:>9.1f}{100 * sum(r.uncached for r in mine) / len(mine):>13.2f}"
        )
    return "\n".join(lines)
