"""pet: "check on Biscuit". Visible observations only, logged over time (SPEC 4, mode 6)."""

from __future__ import annotations

import json
import re

from pydantic import BaseModel

from ..db import now_iso
from ..images import encode_for_claude
from .base import VOICE, CommandContext, Mode, Reply
from .util import key, plural, tidy

SYSTEM_PROMPT = """\
You help a pet owner keep a simple log through their smart glasses. They send a photo of their \
pet and you note what can be seen. You are not a vet and you never diagnose.

- sees_animal: false if no animal is visible; then leave the rest empty.
- observations: short notes on what is visible only: coat, eyes, posture, how alert it looks, and \
anything else plainly in view. Describe, don't interpret. Write "eyes look clear", not "healthy".
- bowls: what you can see of the food and water bowls (full, low, empty), or null if none in view.
- worrying: true only if something visible would make a careful owner want a professional to \
look: for example a wound, obvious limp, swelling, discharge, a hunched or pained posture.
- concern: if worrying, the one thing you saw, described plainly. Never name a condition or \
illness, and never suggest a treatment or medicine. Null otherwise.
- speech: what you see, summed up. {voice}
""".replace("{voice}", VOICE)

NAME = re.compile(
    r"\bcheck\s+(?:in\s+)?on\s+(?:my\s+(?:dog|cat|pet)\s+)?(?P<name>[\w' -]+?)\W*$", re.IGNORECASE
)
VET = "Worth a vet visit."


class PetCheck(BaseModel):
    sees_animal: bool
    observations: list[str]
    bowls: str | None
    worrying: bool
    concern: str | None
    speech: str


class PetMode(Mode):
    name = "pet"
    offline = "keep"
    examples = ["check on Biscuit", "check on my dog", "how does the cat look?"]
    keywords = [r"\bcheck (?:in )?on\b", r"\b(?:pet|dog|cat)\b.*\blook"]
    system_prompt = SYSTEM_PROMPT
    output_schema = PetCheck
    camera = "stream"
    tier = "smart"

    def handle(self, ctx: CommandContext) -> Reply:
        if not ctx.images:
            return Reply("I need a photo of your pet.", "No photo came with that command.")
        m = NAME.search(ctx.transcript)
        name = tidy(m.group("name")).title() if m else "Pet"
        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=f"This is {name}. What do you see?",
            images=[encode_for_claude(ctx.images[0], ctx.settings.quick_image_px)],
            schema=PetCheck,
            max_tokens=4000,
            effort="low",
            capture_id=ctx.capture_id,
        )
        check = reply.parsed
        assert isinstance(check, PetCheck)
        if not check.sees_animal:
            said = f"I don't see {name} in that photo."
            return Reply(said, said, {"saved": False})

        conn = ctx.conn
        k = key(name) or "pet"
        pet = conn.execute("SELECT * FROM pets WHERE name_key = ?", (k,)).fetchone()
        if pet is None:
            conn.execute(
                "INSERT INTO pets (name, name_key, created_at) VALUES (?,?,?)", (name, k, now_iso())
            )
            pet = conn.execute("SELECT * FROM pets WHERE name_key = ?", (k,)).fetchone()
        conn.execute(
            "INSERT INTO pet_logs (pet_id, capture_id, created_at, worrying, data_json)"
            " VALUES (?,?,?,?,?)",
            (pet["id"], ctx.capture_id, now_iso(), int(check.worrying), check.model_dump_json()),
        )
        conn.commit()
        entries = conn.execute(
            "SELECT COUNT(*) FROM pet_logs WHERE pet_id = ?", (pet["id"],)
        ).fetchone()[0]

        speech = check.speech.strip()
        if check.worrying and "vet" not in speech.lower():
            speech = f"{speech} {VET}"
        lines = [name, *[f"  {o}" for o in check.observations]]
        if check.bowls:
            lines.append(f"Bowls: {check.bowls}")
        if check.worrying:
            lines.append(f"\n{check.concern or 'Something looked off.'} {VET}")
            lines.append("This is an observation from a photo, not a diagnosis.")
        lines.append(f"\n{plural(entries, 'entry').replace('entrys', 'entries')} in {name}'s log.")
        return Reply(
            speech,
            "\n".join(lines),
            {"saved": True, "pet": name, **json.loads(check.model_dump_json())},
            search_text=" ".join([name, *check.observations]),
        )
