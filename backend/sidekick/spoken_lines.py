"""The fixed spoken lines in the backend's source, found by reading it (Round C fixes, item 7).

A test keeps every one of them inside the spoken word limit and free of stock openers ("Sure!",
"Great question", "I'd be happy to"), so a new line can't slip back into the old stiff voice.
A spoken line is a string given as the speech of a `Reply`, an `Outcome` or a `ClaudeError`,
or assigned to a name for speech (`say`, `speech`, `...SPEECH`, `needs_photo_speech`).
"""

from __future__ import annotations

import ast
import re
from dataclasses import dataclass
from pathlib import Path

PACKAGE = Path(__file__).parent
SPEAKERS = {"Reply", "Outcome", "ClaudeError"}
SPEECH_NAME = re.compile(r"^(?:say|speech|said|.*_SPEECH|SPEECH|.*_speech|NOTHING_MORE)$")
# Not sentences for the ear: prompts, and display-only text.
SKIP_FILES = {"spoken_lines.py"}
OPENERS = re.compile(
    r"^\s*(?:sure\b|certainly\b|of course\b|absolutely\b|great question|good question|"
    r"i'd be happy|i would be happy|happy to help|as an ai\b)",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class Line:
    where: str
    text: str

    @property
    def words(self) -> int:
        return len(self.text.split())


def _text(node: ast.AST) -> str | None:
    """The string a node makes, with each `{...}` counted as one word; None if not a string."""
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    if isinstance(node, ast.JoinedStr):
        parts = []
        for v in node.values:
            parts.append(v.value if isinstance(v, ast.Constant) else "{x}")
        return "".join(str(p) for p in parts)
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        left, right = _text(node.left), _text(node.right)
        if left is None and right is None:
            return None
        return (left if left is not None else "{x}") + (right if right is not None else "{x}")
    if isinstance(node, ast.IfExp):
        return None
    return None


def _speech_arg(call: ast.Call) -> ast.AST | None:
    for kw in call.keywords:
        if kw.arg == "speech":
            return kw.value
    return call.args[0] if call.args else None


def lines(root: Path = PACKAGE) -> list[Line]:
    out: list[Line] = []
    for path in sorted(root.rglob("*.py")):
        if path.name in SKIP_FILES:
            continue
        tree = ast.parse(path.read_text(encoding="utf-8"))
        where = path.relative_to(root).as_posix()
        for node in ast.walk(tree):
            found: list[ast.AST] = []
            if isinstance(node, ast.Call):
                name = getattr(node.func, "id", None) or getattr(node.func, "attr", None)
                if name in SPEAKERS and (arg := _speech_arg(node)) is not None:
                    found.append(arg)
            elif isinstance(node, (ast.Assign, ast.AnnAssign)):
                targets = node.targets if isinstance(node, ast.Assign) else [node.target]
                names = [getattr(t, "id", None) or getattr(t, "attr", None) for t in targets]
                if node.value is not None and any(n and SPEECH_NAME.match(n) for n in names):
                    found.append(node.value)
            for value in found:
                text = _text(value)
                if text and text.strip() and any(c.isalpha() for c in text):
                    out.append(Line(f"{where}:{value.lineno}", " ".join(text.split())))
    return out


def stiff(line: Line) -> bool:
    return OPENERS.search(line.text) is not None
