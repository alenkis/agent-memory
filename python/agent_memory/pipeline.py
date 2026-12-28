"""Bounded extraction with explicit source grounding and manual proposal support."""
from collections.abc import Collection, Sequence
from typing import Protocol

from .client import MemoryClient
from .history import SourceMessage
from .models import IgnoreProposal, MemoryProposal, PROPOSAL_ADAPTER, change_sources
from .storage import VersionedSnapshot


class ProposalError(ValueError):
    pass


class Extractor(Protocol):
    async def propose(self, messages: Sequence[SourceMessage]) -> MemoryProposal: ...


async def apply_proposal(client: MemoryClient, proposal: MemoryProposal,
                         *, allowed_source_ids: Collection[int]) -> VersionedSnapshot | None:
    proposal = PROPOSAL_ADAPTER.validate_python(proposal)
    if isinstance(proposal, IgnoreProposal):
        return None
    allowed = set(allowed_source_ids)
    for change in proposal.changes:
        if any(source not in allowed for source in change_sources(change)):
            raise ProposalError("proposal references a source outside the authorized input window")
    return await client.remember(proposal.changes)


async def retain(client: MemoryClient, extractor: Extractor,
                 messages: Sequence[SourceMessage], *, max_messages: int = 16,
                 max_characters: int = 16000) -> VersionedSnapshot | None:
    """Send a bounded, chronological suffix of eligible nonblank messages to extraction."""
    if max_messages <= 0 or max_characters <= 0:
        raise ValueError("extraction limits must be positive")
    window = []
    remaining = max_characters
    for message in reversed(messages):
        if not message.metadata.eligible_for(client.scope):
            raise ProposalError("input source is outside the client's scope")
        if not message.content.strip():
            continue
        if len(message.content) > remaining:
            break
        window.append(message)
        remaining -= len(message.content)
        if len(window) == max_messages:
            break
    if not window:
        return None
    window.reverse()
    proposal = await extractor.propose(window)
    return await apply_proposal(
        client, proposal, allowed_source_ids={message.metadata.id for message in window}
    )
