"""Trusted source metadata and original-message retrieval interfaces."""
from collections.abc import Sequence
from typing import Protocol

from .models import SourceMetadata, WireModel


class SourceMessage(WireModel):
    metadata: SourceMetadata
    role: str
    content: str


class SourceHistory(Protocol):
    async def metadata(self, scope: int, ids: Sequence[int]) -> Sequence[SourceMetadata]: ...

    async def messages(self, scope: int, ids: Sequence[int]) -> Sequence[SourceMessage]: ...


class SourceHistoryError(RuntimeError):
    pass


class InMemorySourceHistory:
    """Example history adapter; applications can use their authorized history store."""

    def __init__(self, messages: Sequence[SourceMessage]):
        self._messages = {message.metadata.id: message.model_copy(deep=True)
                          for message in messages}
        if len(self._messages) != len(messages):
            raise ValueError("duplicate source IDs")

    async def metadata(self, scope: int, ids: Sequence[int]) -> list[SourceMetadata]:
        return [self._messages[id].metadata for id in ids if id in self._messages]

    async def messages(self, scope: int, ids: Sequence[int]) -> list[SourceMessage]:
        return [self._messages[id] for id in ids if id in self._messages
                and self._messages[id].metadata.eligible_for(scope)]
