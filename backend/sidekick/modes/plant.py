"""plant: "check my plant". Species, visible issues, care, watering reminders (SPEC 4, mode 5)."""

from __future__ import annotations

import json
import re
from datetime import timedelta
from typing import Literal

from pydantic import BaseModel

from ..db import now_iso
from ..images import encode_for_claude
from .base import VOICE, CommandContext, Mode, Reply
from .util import key, plural, tidy, today

SYSTEM_PROMPT = """\
You are a plant-care helper in a pair of smart glasses. The wearer sends a photo of one of their \
plants and wants to know how it is doing.

- is_plant: false if the photo does not show a plant; then leave the rest empty.
- species: your best identification, common name first, such as "Monstera deliciosa (Swiss \
cheese plant)". Null if you cannot tell.
- confidence: how sure you are of the species. Many houseplants look alike in a photo, so use \
"high" only when distinctive features are clearly visible.
- issues: problems you can actually see, such as drooping, yellow or brown leaves, dry or soggy \
soil, leggy growth, pests or spots. Say what you see and its likely cause. Empty if it looks well.
- care_steps: at most four short, specific things to do next, most important first.
- water_in_days: how many days until it likely needs water, judged from the soil and leaves you \
can see and the species. 0 means water it now. Null if you cannot judge.
- speech: what it is and the one thing that matters most. {voice}

Base everything on what is visible. If the photo is too dark, blurred or far away, say so.
""".replace("{voice}", VOICE)

NAME = re.compile(
    r"\b(?:check|look at|how(?:'s| is))\s+(?:on\s+)?(?:my|the|our)\s+(?P<name>.+?)\W*$",
    re.IGNORECASE,
)
WATERED = re.compile(r"\b(?:i\s+)?watered\s+(?:my|the|our)\s+(?P<name>.+?)\W*$", re.IGNORECASE)


class PlantCheck(BaseModel):
    is_plant: bool
    species: str | None
    confidence: Literal["low", "medium", "high"] | None
    issues: list[str]
    care_steps: list[str]
    water_in_days: int | None
    speech: str


def plant_row(conn, name: str):
    """Find or create the profile for a named plant."""
    k = key(name) or "plant"
    row = conn.execute("SELECT * FROM plants WHERE name_key = ?", (k,)).fetchone()
    if row is None:
        conn.execute(
            "INSERT INTO plants (name, name_key, created_at) VALUES (?,?,?)", (name, k, now_iso())
        )
        row = conn.execute("SELECT * FROM plants WHERE name_key = ?", (k,)).fetchone()
    return row


def set_water_reminder(conn, plant, capture_id: str | None, days: int) -> str:
    """Replace this plant's open watering reminder with one due in `days` days."""
    text = f"Water the {plant['name']}"
    conn.execute(
        "UPDATE reminders SET done_at = ? WHERE source = 'plant' AND text = ? AND done_at IS NULL",
        (now_iso(), text),
    )
    due = (today() + timedelta(days=max(0, days))).isoformat()
    conn.execute(
        "INSERT INTO reminders (capture_id, source, kind, text, due, created_at)"
        " VALUES (?, 'plant', 'water', ?, ?, ?)",
        (capture_id, text, due, now_iso()),
    )
    return due


class PlantMode(Mode):
    name = "plant"
    offline = "keep"
    examples = ["check my plant", "how's my monstera doing?", "I watered the fern"]
    keywords = [r"\bplants?\b", r"\bwatered\b"]
    system_prompt = SYSTEM_PROMPT
    output_schema = PlantCheck
    camera = "hq_photo"
    no_photo = [r"\bwatered\b"]
    tier = "smart"

    def free(self, transcript: str) -> bool:
        return bool(WATERED.search(transcript))

    def handle(self, ctx: CommandContext) -> Reply:
        conn = ctx.conn
        watered = WATERED.search(ctx.transcript)
        if watered:
            plant = plant_row(conn, tidy(watered.group("name")))
            conn.execute(
                "INSERT INTO plant_logs (plant_id, capture_id, created_at, kind, data_json)"
                " VALUES (?,?,?,'watered','{}')",
                (plant["id"], ctx.capture_id, now_iso()),
            )
            conn.execute(
                "UPDATE reminders SET done_at = ? WHERE source = 'plant' AND text = ?"
                " AND done_at IS NULL",
                (now_iso(), f"Water the {plant['name']}"),
            )
            conn.commit()
            said = f"Logged: {plant['name']} watered."
            return Reply(said, said, {"saved": True, "plant": plant["name"]})

        if not ctx.images:
            return Reply("I need a photo of the plant.", "No photo came with that command.")
        m = NAME.search(ctx.transcript)
        name = tidy(m.group("name")) if m else "plant"
        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=f'The wearer calls this plant "{name}". How is it doing?',
            images=[encode_for_claude(ctx.images[0], ctx.settings.detail_image_px)],
            schema=PlantCheck,
            max_tokens=5000,
            effort="low",
            capture_id=ctx.capture_id,
        )
        check = reply.parsed
        assert isinstance(check, PlantCheck)
        if not check.is_plant:
            said = "I don't see a plant in that photo."
            return Reply(said, said, {"saved": False})

        plant = plant_row(conn, name)
        if check.species and check.confidence in ("medium", "high"):
            conn.execute("UPDATE plants SET species = ? WHERE id = ?", (check.species, plant["id"]))
        conn.execute(
            "INSERT INTO plant_logs (plant_id, capture_id, created_at, kind, data_json)"
            " VALUES (?,?,?,'check',?)",
            (plant["id"], ctx.capture_id, now_iso(), check.model_dump_json()),
        )
        due = None
        if check.water_in_days is not None:
            due = set_water_reminder(conn, plant, ctx.capture_id, check.water_in_days)
        conn.commit()
        checks = conn.execute(
            "SELECT COUNT(*) FROM plant_logs WHERE plant_id = ? AND kind = 'check'", (plant["id"],)
        ).fetchone()[0]

        lines = [f"{plant['name'].capitalize()}: {check.species or 'species unclear'}"]
        if check.species:
            lines.append(f"Confidence: {check.confidence or 'low'}")
        lines.append("Issues: " + ("; ".join(check.issues) if check.issues else "none visible"))
        if check.care_steps:
            lines.append("Care:")
            lines += [f"  {step}" for step in check.care_steps]
        if due:
            lines.append(f"Water by: {due} (reminder set)")
        lines.append(f"{plural(checks, 'check')} on file for this plant.")
        return Reply(
            check.speech,
            "\n".join(lines),
            {
                "saved": True,
                "plant": plant["name"],
                "water_due": due,
                **json.loads(check.model_dump_json()),
            },
            search_text=" ".join([name, check.species or "", *check.issues]),
        )
