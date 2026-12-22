"""`sidekick eval models` with FakeClaude: who reads what, and the table it prints."""

from __future__ import annotations

from sidekick import evals_models
from sidekick.coach.cube import CubeFace
from sidekick.coach.hard_samples import hard_samples
from sidekick.fake_claude import FakeBackend


def test_the_dear_models_read_only_the_hard_photos_and_a_failed_read_is_a_miss(settings):
    truth = next(s for s in hard_samples() if s.name == "cube, tilted").truth["stickers"]

    def answer(call):
        if call.schema is CubeFace:
            fields = {"stickers": truth, "corners": [], "note": None}
            known = {k: v for k, v in fields.items() if k in CubeFace.model_fields}
            return CubeFace.model_construct(**known)
        raise evals_models.ClaudeError("Not this one.")

    fake = FakeBackend(responder=answer)
    reads = evals_models.run_models_eval(settings, fake)
    assert len(reads) == 3 * 10 + 2 * 5
    assert not any(r.model == "claude-fable-5-2" and not r.hard for r in reads)
    assert [r.sample for r in reads if r.ok] == ["cube, tilted"] * len(evals_models.READERS)
    lines = evals_models.table(reads).splitlines()
    assert len(lines) == 1 + len(evals_models.READERS)
    assert lines[1].split()[:5] == ["Sonnet", "5.5", "low", "0/5", "1/5"]
    assert lines[-1].split()[:5] == ["Fable", "5.2", "medium", "-", "1/5"]
