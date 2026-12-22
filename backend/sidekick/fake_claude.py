"""A stand-in for the Claude API. Tests use it, so they need no key and cost nothing."""

from __future__ import annotations

import itertools
import time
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
    max_searches: int | None = None
    long: bool = False  # the deep tier's one long try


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
    # The pages a faked web search "returned". Price links must be on one of these sites.
    sources: tuple[str, ...] = ("https://example.com/search",)
    # Thinking titles sent before a streamed answer, and how long the last one stays up.
    titles: tuple[str, ...] = ()
    title_seconds: float = 0.0

    def complete(
        self,
        *,
        model,
        system,
        text,
        images,
        schema,
        max_tokens,
        effort,
        web_search=False,
        on_text=None,
        max_searches=None,
        long=False,
        on_title=None,
    ) -> ClaudeReply:
        call = FakeCall(
            model, system, text, images, schema, max_tokens, effort, web_search, max_searches, long
        )
        self.calls.append(call)
        if on_title is not None and self.titles:
            for title in self.titles:
                on_title(title)
            time.sleep(self.title_seconds)
        reply = self._answer(call)
        if on_text is not None and reply.parsed is not None:
            # As the real API does when streaming: the JSON arrives a few characters at a time.
            written = reply.parsed.model_dump_json()
            for i in range(0, len(written), 7):
                on_text(written[i : i + 7])
        return reply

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
        found = self.sources if call.web_search else ()
        return ClaudeReply(model=model, usage=self.usage, text=answer, sources=found)


_demo_counter = itertools.count()


# Made-up answers for the other modes, keyed by the schema each mode asks for.
DEMO_ANSWERS: dict[str, dict] = {
    "Spot": {"place": "on the desk next to the lamp"},
    "InventoryScan": {
        "items": [{"name": "eggs", "count": 6}, {"name": "milk", "count": 1}],
        "note": None,
    },
    "PriceReport": {
        "product": "Demo Oats 18 oz",
        "shelf_price": "4.49",
        "offers": [
            {
                "store": "Shop A",
                "price": "3.79",
                "unit_price": None,
                "url": "https://example.com/a",
            },
            {
                "store": "Shop B",
                "price": "4.29",
                "unit_price": None,
                "url": "https://example.com/b",
            },
            {
                "store": "Shop C",
                "price": "4.99",
                "unit_price": None,
                "url": "https://example.com/c",
            },
        ],
        "note": None,
    },
    "PlantCheck": {
        "is_plant": True,
        "species": "Pothos",
        "confidence": "medium",
        "issues": [],
        "care_steps": ["Water when the top inch of soil is dry"],
        "water_in_days": 5,
        "speech": "It looks like a healthy pothos.",
    },
    "PetCheck": {
        "sees_animal": True,
        "observations": ["looks relaxed"],
        "bowls": None,
        "worrying": False,
        "concern": None,
        "speech": "Looks relaxed and comfortable.",
    },
    "GameTurn": {
        "speech": "Canned question: what is two plus two?",
        "answered_correctly": None,
        "game_over": False,
        "secret": None,
    },
    "GlanceAnswer": {
        "speech": "Here it is.",
        "cards": [
            {
                "type": "text",
                "title": "Canned card",
                "body": "From --fake.",
                "items": [],
                "query": None,
                "seconds": None,
            }
        ],
    },
    "BrainFindings": {"items": []},
    # Spaced review (SIDEKICK_REVIEW=1): the quiz made when a note is marked "keep this".
    "Quiz": {"question": "What did you ask me to keep?", "answer": "A canned note."},
}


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
    if name == "FirstTry":
        return call.schema(
            pass_up=False, speech="This is a canned answer.", full="Canned answer from --fake."
        )
    if name == "AskAnswer":
        if "think hard" in call.system:
            return call.schema(
                speech="After thinking it through, the canned answer is yes.",
                full="Canned deep answer from --fake. Reasoning: none, it is canned.",
            )
        return call.schema(speech="This is a canned answer.", full="Canned answer from --fake.")
    if name == "Promises":
        # The commitment catcher (SIDEKICK_PROMISES=1): a note with "I'll" in it holds one
        # canned promise, any other note holds none, so the UI tests' notes stay "Saved."
        if "i'll" in call.text.lower():
            return call.schema(
                items=[
                    {
                        "mine": True,
                        "who": "Priya",
                        "what": "Send the lab report",
                        "by": None,
                        "done": False,
                    }
                ]
            )
        return call.schema(items=[])
    canned = DEMO_ANSWERS.get(name)
    if canned is not None:
        return call.schema(**canned)
    if call.web_search and "SPEECH:" in call.system:
        return (
            "SPEECH: According to a canned page, this is a canned live answer.\n"
            "DETAIL: From --fake."
        )
    return "Canned answer from --fake."
