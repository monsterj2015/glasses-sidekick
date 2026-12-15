"""A stand-in for the Claude API. Tests use it, so they need no key and cost nothing."""

from __future__ import annotations

import itertools
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import date, timedelta

from pydantic import BaseModel

from .claude_client import ClaudeReply, Usage
from .images import EncodedImage


@dataclass
class FakeCall:
    model: str
    system: str
    text: str
    images: list[EncodedImage]
    schema: type[BaseModel] | None
    max_tokens: int
    effort: str
    web_search: bool = False


Answer = BaseModel | str | ClaudeReply | Exception


@dataclass
class FakeBackend:
    """Returns canned answers in order, or whatever `responder` returns for each call.

    An answer may be a Pydantic object (a structured reply), a string (a text reply),
    a full ClaudeReply (to fake a refusal or a cut-off answer) or an exception to raise.
    """

    answers: list[Answer] = field(default_factory=list)
    responder: Callable[[FakeCall], Answer] | None = None
    usage: Usage = field(default_factory=lambda: Usage(input_tokens=1000, output_tokens=200))
    calls: list[FakeCall] = field(default_factory=list)
    batches: dict[str, FakeCall] = field(default_factory=dict)
    # Set to False to make a batch look unfinished.
    batches_done: bool = True

    def complete(
        self, *, model, system, text, images, schema, max_tokens, effort, web_search=False
    ) -> ClaudeReply:
        call = FakeCall(model, system, text, images, schema, max_tokens, effort, web_search)
        self.calls.append(call)
        return self._answer(call)

    def submit_batch(self, *, model, system, text, schema, max_tokens, effort) -> str:
        batch_id = f"batch_{len(self.batches) + 1}"
        self.batches[batch_id] = FakeCall(model, system, text, [], schema, max_tokens, effort)
        return batch_id

    def fetch_batch(self, batch_id: str, schema) -> ClaudeReply | None:
        if not self.batches_done:
            return None
        call = self.batches[batch_id]
        self.calls.append(call)
        return self._answer(call)

    def _answer(self, call: FakeCall) -> ClaudeReply:
        model = call.model
        if self.responder is not None:
            answer = self.responder(call)
        elif self.answers:
            answer = self.answers.pop(0)
        else:
            raise AssertionError(f"FakeBackend got an unexpected call: {call.text!r}")
        if isinstance(answer, Exception):
            raise answer
        if isinstance(answer, ClaudeReply):
            return answer
        if isinstance(answer, BaseModel):
            return ClaudeReply(model=model, usage=self.usage, parsed=answer)
        return ClaudeReply(model=model, usage=self.usage, text=answer)


_demo_counter = itertools.count()


def demo_responder(call: FakeCall) -> Answer:
    """Canned answers for `python -m sidekick serve --fake`. No model is involved.

    CI uses this so the iOS UI test can run a command end to end for free.
    """
    name = call.schema.__name__ if call.schema else ""
    if name == "ReceiptExtraction":
        # A new purchase date each time, so repeated test commands are not duplicates.
        day = date(2026, 1, 1) + timedelta(days=next(_demo_counter))
        return call.schema(
            is_receipt=True,
            merchant="Corner Brew Cafe",
            date=day.isoformat(),
            items=[
                {"name": "Latte 12oz", "qty": 1, "price": "4.75"},
                {"name": "Blueberry muffin", "qty": 1, "price": "3.50"},
            ],
            subtotal="8.25",
            tax="0.66",
            tip="1.50",
            total="10.41",
            payment_type="credit",
            card_last4="2290",
            category="dining",
            return_by=None,
            unreadable_note=None,
        )
    if name == "Intent":
        return call.schema(mode="ask")
    if name == "AskAnswer":
        return call.schema(speech="This is a canned answer.", full="Canned answer from --fake.")
    return "Canned answer from --fake."
