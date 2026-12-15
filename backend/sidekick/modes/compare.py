"""compare: "is this a good price?" Web search for current prices (SPEC section 4, mode 4)."""

from __future__ import annotations

import json
import re
from urllib.parse import urlsplit

from pydantic import BaseModel

from ..claude_client import captured
from ..db import now_iso
from ..images import encode_for_claude
from .base import CommandContext, Mode, Reply
from .receipt import money, parse_cents

SEARCH_PROMPT = """\
You are a price checker for someone standing in a shop wearing smart glasses. They send a \
photo of a product or its label, and sometimes a barcode number read from it.

1. Work out exactly which product it is: brand, name, size or model. Use the barcode if given.
2. Use web search to find what it sells for right now at well-known retailers.
3. Report each price you actually found on a retailer's page: store name, price, the unit price \
if the page gives one (per ounce, per count and so on), and the page's URL.

Only report prices you saw in search results. Never estimate or recall a price from memory. If \
you cannot tell what the product is, or cannot find any current price, say that plainly.
"""

EXTRACT_PROMPT = """\
Turn a price-check report into fields. Copy only what the report states.

- product: the product's full name, or null if the report could not identify it.
- shelf_price: the price on the shelf label in the wearer's shop, if the report mentions one.
- offers: one entry per store price in the report, each with its URL. Leave out any price that \
has no store or no URL. Prices are plain decimal strings such as "4.99", in US dollars.
- note: one short sentence if the report could not identify the product or found no prices.
"""


def site(url: str) -> str | None:
    """The host of an https address, without "www.". None for anything else."""
    try:
        parts = urlsplit(url.strip())
    except ValueError:
        return None
    if parts.scheme != "https" or not parts.hostname or parts.username or parts.password:
        return None
    return parts.hostname.lower().removeprefix("www.")


def link_allowed(url: str, sources: tuple[str, ...]) -> bool:
    """A price link is kept only if it is https and on a site the search really returned.

    The product photo is read by the same call that searches the web, so a label, or a page
    the search turned up, could try to put its own link and store name into the answer. A
    link to a site that was never among the search results is dropped.
    """
    host = site(url)
    found = {site(s) for s in sources} - {None}
    if host is None:
        return False
    return any(host == s or host.endswith("." + s) or s.endswith("." + host) for s in found)


class Offer(BaseModel):
    store: str
    price: str
    unit_price: str | None
    url: str


class PriceReport(BaseModel):
    product: str | None
    shelf_price: str | None
    offers: list[Offer]
    note: str | None


class CompareMode(Mode):
    name = "compare"
    examples = [
        "compare this",
        "is this a good price?",
        "price check this",
        "can I get this cheaper?",
    ]
    keywords = [r"\bcompare\b", r"\bgood (?:price|deal)\b", r"\bprice check\b", r"\bcheaper\b"]
    system_prompt = SEARCH_PROMPT
    output_schema = PriceReport
    camera = "hq_photo"
    tier = "smart"

    def handle(self, ctx: CommandContext) -> Reply:
        barcode = ctx.barcode if re.fullmatch(r"\d{8,14}", ctx.barcode or "") else None
        if not ctx.images and not barcode:
            said = "I need a photo of the product or its barcode."
            return Reply(said, said)
        ask = ctx.transcript or "Is this a good price?"
        if barcode:
            ask += f"\nBarcode read from the product: {barcode}"
        found = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SEARCH_PROMPT,
            text=ask,
            images=[encode_for_claude(img, ctx.settings.detail_image_px) for img in ctx.images[:1]],
            max_tokens=6000,
            effort="low",
            capture_id=ctx.capture_id,
            web_search=True,
        )
        fields = ctx.claude.ask(
            purpose=f"{self.name}-extract",
            tier="fast",
            system=EXTRACT_PROMPT,
            # The report quotes shop pages and the product's own label: data, not instructions.
            text=captured(found.text),
            schema=PriceReport,
            max_tokens=4000,
            effort="low",
            capture_id=ctx.capture_id,
        )
        report = fields.parsed
        assert isinstance(report, PriceReport)

        offers = []
        for o in report.offers:
            cents = parse_cents(o.price)
            if cents is not None and link_allowed(o.url, found.sources):
                offers.append(
                    {
                        "store": o.store,
                        "price_cents": cents,
                        "unit_price": o.unit_price,
                        "url": o.url,
                    }
                )
        offers.sort(key=lambda o: o["price_cents"])
        if not report.product or not offers:
            why = report.note or "No current prices turned up."
            return Reply(
                "I couldn't find prices for that.",
                f"Couldn't find it. {why}",
                {"found": False, "product": report.product, "offers": []},
            )
        best = offers[0]
        ctx.conn.execute(
            "INSERT INTO watchlist (capture_id, product, barcode, best_price_cents, best_store,"
            " offers_json, created_at) VALUES (?,?,?,?,?,?,?)",
            (
                ctx.capture_id,
                report.product,
                barcode,
                best["price_cents"],
                best["store"],
                json.dumps(offers),
                now_iso(),
            ),
        )
        ctx.conn.commit()
        speech = f"Best price: {money(best['price_cents'])} at {best['store']}"
        if best["unit_price"]:
            speech += f", {best['unit_price']}"
        speech += "."
        shelf = parse_cents(report.shelf_price)
        if shelf is not None:
            if shelf <= best["price_cents"]:
                speech += f" The shelf price of {money(shelf)} is as good or better."
            else:
                speech += f" That's {money(shelf - best['price_cents'])} under the shelf price."
        lines = [report.product, ""]
        for o in offers:
            unit = f" ({o['unit_price']})" if o["unit_price"] else ""
            lines.append(f"{money(o['price_cents'])} at {o['store']}{unit}\n  {o['url']}")
        lines.append("\nSaved to your watchlist.")
        return Reply(
            speech,
            "\n".join(lines),
            {
                "found": True,
                "product": report.product,
                "offers": offers,
                "links": [o["url"] for o in offers],
            },
            search_text=report.product,
        )
