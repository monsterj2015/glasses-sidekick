"""A stand-in for the Claude API. Tests use it, so they need no key and cost nothing."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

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

    def complete(self, *, model, system, text, images, schema, max_tokens, effort) -> ClaudeReply:
        call = FakeCall(model, system, text, images, schema, max_tokens, effort)
        self.calls.append(call)
        if self.responder is not None:
            answer = self.responder(call)
        elif self.answers:
            answer = self.answers.pop(0)
        else:
            raise AssertionError(f"FakeBackend got an unexpected call: {text!r}")
        if isinstance(answer, Exception):
            raise answer
        if isinstance(answer, ClaudeReply):
            return answer
        if isinstance(answer, BaseModel):
            return ClaudeReply(model=model, usage=self.usage, parsed=answer)
        return ClaudeReply(model=model, usage=self.usage, text=answer)
