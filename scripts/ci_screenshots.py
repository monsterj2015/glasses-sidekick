"""Picks the screenshot tour's pictures out of exported xcresult attachments (CI only).

    python scripts/ci_screenshots.py [--move] <exported folder> [<exported folder> ...] <output folder>

`xcrun xcresulttool export attachments` writes each attachment under a generated file name
and describes them in manifest.json. This copies the ones from ScreenshotTour to
"<attachment name>.png" (or the picture's own type), the name the test gave it ("01 Home
ready"). A later folder (the retry's) only fills in names an earlier one didn't have. With
--move, every tour picture is removed from the exported folders afterwards, so the full-size
copies aren't uploaded again with the logs.
"""

from __future__ import annotations

import json
import re
import shutil
import sys
from pathlib import Path

TOUR = "ScreenshotTour"
# Screenshots are PNG unless the test asks for another quality.
PICTURES = {".png", ".jpg", ".jpeg", ".heic"}
# Xcode adds "_<index>_<UUID>" to the name the test gave the attachment.
SUFFIX = re.compile(
    r"_\d+_[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
)


def entries(node, test: str = ""):
    """(test identifier, attachment) for every attachment in the manifest, however nested."""
    if isinstance(node, list):
        for item in node:
            yield from entries(item, test)
    elif isinstance(node, dict):
        test = str(node.get("testIdentifier", test))
        if "exportedFileName" in node:
            yield test, node
        for value in node.values():
            if isinstance(value, (list, dict)):
                yield from entries(value, test)


def shown_name(attachment: dict) -> str:
    """The name the test gave the picture, safe as a file name."""
    raw = str(
        attachment.get("suggestedHumanReadableName") or attachment["exportedFileName"]
    )
    stem = SUFFIX.sub("", Path(raw).stem)
    return re.sub(r"[^A-Za-z0-9 ._-]+", "-", stem).strip() or Path(raw).stem


def collect(folders: list[Path], out: Path, move: bool = False) -> list[str]:
    out.mkdir(parents=True, exist_ok=True)
    taken: list[str] = []
    used: list[Path] = []
    for folder in folders:
        manifest = folder / "manifest.json"
        if not manifest.is_file():
            continue
        for test, attachment in entries(
            json.loads(manifest.read_text(encoding="utf-8"))
        ):
            source = folder / str(attachment["exportedFileName"])
            if (
                TOUR not in test
                or source.suffix.lower() not in PICTURES
                or not source.is_file()
            ):
                continue
            used.append(source)
            name = shown_name(attachment)
            if name in taken:
                continue
            shutil.copyfile(source, out / f"{name}{source.suffix.lower()}")
            taken.append(name)
    if move:
        for source in used:
            source.unlink(missing_ok=True)
    return sorted(taken)


def main(argv: list[str]) -> int:
    move = "--move" in argv
    argv = [a for a in argv if a != "--move"]
    if len(argv) < 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    names = collect([Path(a) for a in argv[:-1]], Path(argv[-1]), move=move)
    print(f"{len(names)} tour pictures")
    for name in names:
        print(f"  {name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
