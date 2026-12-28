"""Uniform rolling, citation-bearing text baseline and its demo persistence."""
import asyncio
import os
import re
import tempfile
from pathlib import Path

from .fixture import Line, SummaryEdit
from .metrics import TokenCount, render_lines

_CITATION = re.compile(r"(.+) \[sources:([0-9]+(?:,[0-9]+)*)\]$")


def parse_summary(text: str) -> list[Line]:
    lines = []
    for row in text.splitlines():
        match = _CITATION.fullmatch(row)
        if match is None:
            raise ValueError(f"summary line lacks a valid citation: {row}")
        lines.append(Line(text=match[1], sources=[int(id_) for id_ in match[2].split(",")]))
    return lines


def revise_summary(previous: str, edit: SummaryEdit, tokens: TokenCount, budget: int) -> str:
    """Apply scripted human-style sentence corrections, then evict oldest complete lines."""
    lines = [line for line in parse_summary(previous) if line.text not in edit.drop]
    for line in edit.append:
        if line not in lines:
            lines.append(line)
    while lines and tokens(render_lines(lines)) > budget:
        lines.pop(0)
    return render_lines(lines)


class UniformSummary:
    """One plain-text rolling summary per conversation, persisted by atomic replacement."""

    def __init__(self, path: Path, tokens: TokenCount, budget: int):
        self.path = path
        self.tokens = tokens
        self.budget = budget

    def _load(self) -> str:
        try:
            return self.path.read_text(encoding="utf-8")
        except FileNotFoundError:
            return ""

    def _update(self, edit: SummaryEdit) -> tuple[str, str]:
        old = self._load()
        new = revise_summary(old, edit, self.tokens, self.budget)
        if new != old:
            temporary = None
            try:
                with tempfile.NamedTemporaryFile(dir=self.path.parent, delete=False) as stream:
                    temporary = Path(stream.name)
                    stream.write(new.encode("utf-8"))
                    stream.flush()
                    os.fsync(stream.fileno())
                os.replace(temporary, self.path)
            finally:
                if temporary is not None:
                    temporary.unlink(missing_ok=True)
        return old, new

    async def load(self) -> str:
        return await asyncio.to_thread(self._load)

    async def update(self, edit: SummaryEdit) -> tuple[str, str]:
        return await asyncio.to_thread(self._update, edit)
