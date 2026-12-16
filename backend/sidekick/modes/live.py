"""live: questions that need current information (weather, the time elsewhere, news, scores,
opening hours, prices, market quotes, anything "today" or "latest").

The cheapest source that can answer is used: this PC's clock, then Open-Meteo (free, no key),
then Claude's web search tool. See sidekick/live.py for the first two.
"""

from __future__ import annotations

import re

from pydantic import BaseModel

from .. import budget, live, routes
from ..fake_claude import FakeBackend
from .base import CommandContext, Mode, Reply
from .compare import site

SEARCH_PROMPT = """\
You answer a question that needs current information for someone wearing smart glasses. Use \
web search, then answer from what the search returned. Never answer from memory, and never \
guess a figure, a score, a time or a price. If the search does not answer the question, say so.

Write exactly two parts, with these labels:

SPEECH: one or two short spoken sentences. Name where the answer comes from in the first one, \
for example "According to Reuters, ...". Plain words only: no links, lists or symbols.
DETAIL: the fuller answer for the phone screen, in a few short lines, with dates and figures. \
Do not write links here; the pages you used are listed for the reader separately.

Prices, exchange rates, stocks, crypto and markets are information only. Give the figure, \
when it is from and where it comes from. Never say or hint whether to buy, sell, hold or \
wait, never predict where a price will go, and never call something a good or bad investment. \
If asked for that, give the figures and say you don't give trade advice.

If the question depends on where the wearer is, their rough location (a city-sized area) is \
given after the question.
"""


class Spoken(BaseModel):
    """The two parts of a live answer. The web search call returns them as labelled text."""

    speech: str
    detail: str


INFO_ONLY = "Information only, not trade advice."
MAX_LINKS = 4


def parts(text: str) -> tuple[str, str]:
    """Split the model's two labelled parts. Without labels, the first two sentences are the
    speech and everything is the detail."""
    found = re.search(r"SPEECH:\s*(.+?)\s*DETAIL:\s*(.+)", text, re.DOTALL | re.IGNORECASE)
    if found:
        return plain(found.group(1)), found.group(2).strip()
    sentences = re.split(r"(?<=[.!?])\s+", text.strip())
    return plain(" ".join(sentences[:2])), text.strip()


def plain(text: str) -> str:
    """Speech is heard, not read: no addresses and no markup."""
    text = re.sub(r"https?://\S+", "", text)
    text = re.sub(r"[*_#`\[\]]", "", text)
    return re.sub(r"\s+", " ", text).strip()


def no_links(text: str) -> str:
    """The detail without any web address in it. A page can talk the model into writing one,
    so the only links shown are the ones listed from the search itself (see `links`)."""
    text = re.sub(r"\[([^\]]*)\]\(\s*https?://[^)\s]*\s*\)", r"\1", text)
    text = re.sub(r"<?https?://[^\s>)\]]+>?", "", text)
    return re.sub(r"[ \t]+\n", "\n", re.sub(r"[ \t]{2,}", " ", text)).strip()


def links(sources: tuple[str, ...]) -> list[str]:
    """Up to a few of the pages the search really returned: https only, one per site. Links
    the model wrote itself are never shown, so a page cannot plant one."""
    kept, seen = [], set()
    for url in sources:
        host = site(url)
        if host is None or host in seen:
            continue
        seen.add(host)
        kept.append(url)
        if len(kept) == MAX_LINKS:
            break
    return kept


class LiveMode(Mode):
    name = "live"
    examples = [
        "what's the weather tomorrow?",
        "what time is it in Tokyo?",
        "what's in the news today?",
        "who won the game last night?",
        "is the hardware store open now?",
        "what's the price of bitcoin?",
        "find a coffee shop near me",
    ]
    keywords = [live.WEATHER_WORDS, live.TIME_WORDS, live.WEB_WORDS]
    system_prompt = SEARCH_PROMPT
    output_schema = Spoken
    camera = "none"
    tier = "fast"

    def free(self, transcript: str) -> bool:
        # The clock and the weather cost nothing, so they still answer with the budget used up.
        return live.kind(transcript) in (live.TIME, live.WEATHER)

    def handle(self, ctx: CommandContext) -> Reply:
        what = live.kind(ctx.transcript) or live.WEB
        try:
            if what == live.TIME:
                return self._time(ctx)
            if what == live.WEATHER:
                return self._weather(ctx)
        except live.LiveError as e:
            return Reply(str(e), str(e), {"live": what, "found": False})
        return self._web(ctx)

    def _time(self, ctx: CommandContext) -> Reply:
        place = live.place_in(ctx.transcript)
        if place is None:
            speech, display = live.local_time()
            return Reply(speech, display, {"live": live.TIME, "source": "This PC's clock"})
        if offline_demo(ctx):
            said = f"It's 9:00 AM in {place}. (Canned: --fake does not use the network.)"
            return Reply(said, said, {"live": live.TIME, "source": live.SOURCE})
        speech, display = live.time_at(live.find_place(place))
        return Reply(
            speech, display, {"live": live.TIME, "source": live.SOURCE, "route": FREE_ROUTE}
        )

    def _weather(self, ctx: CommandContext) -> Reply:
        if offline_demo(ctx):
            said = "According to Open-Meteo, it's 70 degrees and clear. (Canned: --fake.)"
            return Reply(said, said, {"live": live.WEATHER, "source": live.SOURCE})
        spot = live.spot_for(ctx.transcript, ctx.lat, ctx.lon)
        metric = ctx.settings.live_metric
        speech, display = live.weather_reply(
            ctx.transcript, spot, live.forecast(spot, metric), metric
        )
        return Reply(
            speech,
            display,
            {
                "live": live.WEATHER,
                "source": live.SOURCE,
                "links": ["https://open-meteo.com/"],
                "route": FREE_ROUTE,
            },
        )

    def _web(self, ctx: CommandContext) -> Reply:
        cap = ctx.settings.live_daily_cap_usd
        spent = budget.purpose_today(ctx.conn, self.name)
        if cap > 0 and spent >= cap:
            said = (
                f"Today's {cents(cap)} limit for live lookups is used up, "
                "so I can't search the web until tomorrow. Weather and the time still work."
            )
            return Reply(said, said, {"live": live.WEB, "refused": "live_cap"})
        ask = ctx.transcript
        if live.needs_location(ask) and ctx.lat is not None and ctx.lon is not None:
            lat, lon = live.rounded(ctx.lat), live.rounded(ctx.lon)
            ask += f"\nRough location: latitude {lat}, longitude {lon}"
        found = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SEARCH_PROMPT,
            text=ask,
            max_tokens=3000,
            effort="low",
            capture_id=ctx.capture_id,
            web_search=True,
            max_searches=ctx.settings.live_searches,
        )
        speech, detail = parts(found.text)
        if not speech:
            said = "The search didn't give me an answer."
            return Reply(said, said, {"live": live.WEB, "found": False})
        pages = links(found.sources)
        market = live.is_market(ctx.transcript)
        display = no_links(detail)
        if market:
            display += f"\n\n{INFO_ONLY}"
        if pages:
            display += "\n\nSources:\n" + "\n".join(f"{site(u)}\n  {u}" for u in pages)
        route = routes.describe(ctx.conn, ctx.settings, ctx.capture_id)
        route["label"] = f"Web search, {route['label']}"
        return Reply(
            speech,
            display,
            {
                "live": live.WEB,
                "links": pages,
                "info_only": market,
                "route": route,
                "live_today_usd": round(budget.purpose_today(ctx.conn, self.name), 4),
                "live_cap_usd": cap,
            },
        )


def offline_demo(ctx: CommandContext) -> bool:
    """`serve --fake` (CI and demos) must not use the network, so it gets canned answers. Tests
    that replace `live.fetch_json` have no network to reach and run the real code."""
    return isinstance(ctx.claude.backend, FakeBackend) and live.fetch_json is live.REAL_FETCH


FREE_ROUTE = {"step": routes.FREE, "label": "Open-Meteo (free)", "models": [], "calls": 0}


def cents(usd: float) -> str:
    return f"{round(usd * 100)}-cent" if usd < 1 else f"${usd:.2f}"
