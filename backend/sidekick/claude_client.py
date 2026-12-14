"""The one place that talks to Claude.

`Claude` adds cost logging on top of a backend. `AnthropicBackend` is the real one;
tests use `FakeBackend` from fake_claude.py, which costs nothing.

API reference: https://platform.claude.com/docs/en/build-with-claude/vision
and https://platform.claude.com/docs/en/build-with-claude/structured-outputs
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from typing import Protocol

from pydantic import BaseModel, ValidationError

from .config import Price, Settings
from .db import now_iso
from .images import EncodedImage

# Models whose declined requests Anthropic can re-run on an earlier model in the same call.
# Haiku has no such option.
FALLBACK_BETA = "server-side-fallback-2026-07-01"
FALLBACK_MODELS = ("claude-sonnet-5-5",)


class ClaudeError(Exception):
    """A Claude call failed. `speech` is safe to say out loud to the user."""

    def __init__(self, speech: str, detail: str = "") -> None:
        super().__init__(detail or speech)
        self.speech = speech


@dataclass(frozen=True)
class Usage:
    input_tokens: int = 0
    output_tokens: int = 0
    cache_write_tokens: int = 0
    cache_read_tokens: int = 0


@dataclass(frozen=True)
class ClaudeReply:
    model: str  # the model that actually answered
    usage: Usage
    parsed: BaseModel | None = None
    text: str = ""
    refused: bool = False
    truncated: bool = False
    cost_usd: float = 0.0


class Backend(Protocol):
    def complete(
        self,
        *,
        model: str,
        system: str,
        text: str,
        images: list[EncodedImage],
        schema: type[BaseModel] | None,
        max_tokens: int,
        effort: str,
    ) -> ClaudeReply: ...


def price_for(model: str, prices: dict[str, Price]) -> Price | None:
    """Match the longest known model ID that the reported model starts with."""
    for key in sorted(prices, key=len, reverse=True):
        if model.startswith(key):
            return prices[key]
    return None


def cost_of(usage: Usage, price: Price | None) -> float:
    if price is None:
        return 0.0
    return (
        usage.input_tokens * price.input
        + usage.output_tokens * price.output
        + usage.cache_write_tokens * price.cache_write
        + usage.cache_read_tokens * price.cache_read
    ) / 1_000_000


class AnthropicBackend:
    """Calls the Claude API through the official SDK."""

    def __init__(self) -> None:
        import anthropic

        self._anthropic = anthropic
        # The SDK retries rate limits, overloads and connection errors with backoff.
        self._client = anthropic.Anthropic(max_retries=3, timeout=60.0)

    def check_models(self, models: list[str]) -> list[str]:
        """Return the configured model IDs that GET /v1/models does not know."""
        missing = []
        for model in models:
            try:
                self._client.models.retrieve(model)
            except self._anthropic.NotFoundError:
                missing.append(model)
        return missing

    def complete(
        self,
        *,
        model: str,
        system: str,
        text: str,
        images: list[EncodedImage],
        schema: type[BaseModel] | None,
        max_tokens: int,
        effort: str,
    ) -> ClaudeReply:
        anthropic = self._anthropic
        # Images go before the text: the vision docs say Claude reads them best that way.
        content: list[dict] = [
            {
                "type": "image",
                "source": {"type": "base64", "media_type": img.media_type, "data": img.data},
            }
            for img in images
        ]
        content.append({"type": "text", "text": text})
        kwargs: dict = {
            "model": model,
            "max_tokens": max_tokens,
            # The system prompt is the stable part, so it carries the cache marker. Prompts
            # shorter than the model's minimum (512 tokens) are simply not cached.
            "system": [{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
            "messages": [{"role": "user", "content": content}],
            "output_config": {"effort": effort},
        }
        if model.startswith(FALLBACK_MODELS):
            messages = self._client.beta.messages
            kwargs["betas"] = [FALLBACK_BETA]
            kwargs["fallbacks"] = "default"
        else:
            messages = self._client.messages

        try:
            if schema is not None:
                response = messages.parse(output_format=schema, **kwargs)
            else:
                response = messages.create(**kwargs)
        except ValidationError as e:
            # The reply was cut off or otherwise did not match the schema.
            raise ClaudeError("I couldn't make sense of Claude's answer. Try again.", str(e)) from e
        except anthropic.AuthenticationError as e:
            raise ClaudeError("The Claude API key was rejected. Check the backend's .env.") from e
        except anthropic.NotFoundError as e:
            raise ClaudeError(f"Claude does not know the model {model}. Check the config.") from e
        except anthropic.RateLimitError as e:
            raise ClaudeError("Claude is rate limiting me. Try again in a minute.") from e
        except anthropic.BadRequestError as e:
            raise ClaudeError("Claude rejected that request.", e.message) from e
        except anthropic.APIStatusError as e:
            raise ClaudeError("Claude had a server problem. Try again.", e.message) from e
        except anthropic.APIConnectionError as e:
            raise ClaudeError("I couldn't reach Claude. Check the PC's internet.") from e

        u = response.usage
        usage = Usage(
            input_tokens=u.input_tokens or 0,
            output_tokens=u.output_tokens or 0,
            cache_write_tokens=getattr(u, "cache_creation_input_tokens", 0) or 0,
            cache_read_tokens=getattr(u, "cache_read_input_tokens", 0) or 0,
        )
        refused = response.stop_reason == "refusal"
        truncated = response.stop_reason == "max_tokens"
        ok = not refused and not truncated
        return ClaudeReply(
            model=response.model,
            usage=usage,
            parsed=getattr(response, "parsed_output", None) if ok and schema else None,
            text="".join(b.text for b in response.content if b.type == "text") if ok else "",
            refused=refused,
            truncated=truncated,
        )


class Claude:
    """What modes and the router call. Picks the model and logs tokens and cost."""

    def __init__(self, backend: Backend, settings: Settings, conn: sqlite3.Connection) -> None:
        self.backend = backend
        self.settings = settings
        self.conn = conn

    def ask(
        self,
        *,
        purpose: str,
        tier: str,
        system: str,
        text: str,
        images: list[EncodedImage] | None = None,
        schema: type[BaseModel] | None = None,
        max_tokens: int = 4000,
        effort: str = "low",
        capture_id: str | None = None,
    ) -> ClaudeReply:
        """One request. Raises ClaudeError if there is no usable answer."""
        reply = self.backend.complete(
            model=self.settings.model_for(tier),
            system=system,
            text=text,
            images=images or [],
            schema=schema,
            max_tokens=max_tokens,
            effort=effort,
        )
        # If a fallback model answered, this prices the whole call at that model's rate,
        # which is close enough for a budget guard.
        cost = cost_of(reply.usage, price_for(reply.model, self.settings.prices))
        self.conn.execute(
            "INSERT INTO usage (ts, capture_id, purpose, model, input_tokens, output_tokens,"
            " cache_write_tokens, cache_read_tokens, cost_usd) VALUES (?,?,?,?,?,?,?,?,?)",
            (
                now_iso(),
                capture_id,
                purpose,
                reply.model,
                reply.usage.input_tokens,
                reply.usage.output_tokens,
                reply.usage.cache_write_tokens,
                reply.usage.cache_read_tokens,
                cost,
            ),
        )
        self.conn.commit()
        if reply.refused:
            raise ClaudeError("I couldn't process that one.", "Claude declined the request")
        if reply.truncated or (schema is not None and reply.parsed is None):
            raise ClaudeError("Claude's answer was cut off. Try again.", "max_tokens reached")
        return ClaudeReply(
            model=reply.model,
            usage=reply.usage,
            parsed=reply.parsed,
            text=reply.text,
            cost_usd=cost,
        )
