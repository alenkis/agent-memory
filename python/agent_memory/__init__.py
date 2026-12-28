"""Framework-independent client for the agent-memory Rust engine."""
from .client import MemoryClient
from .history import InMemorySourceHistory, SourceHistory, SourceHistoryError, SourceMessage
from .pipeline import Extractor, ProposalError, apply_proposal, retain
from .storage import JsonFileSnapshotStorage, SnapshotStorage, StaleSnapshotError, StorageError, VersionedSnapshot
from .transport import AsyncCliTransport, EngineError, TransportError

__all__ = [
    "MemoryClient", "AsyncCliTransport", "EngineError", "TransportError",
    "JsonFileSnapshotStorage", "SnapshotStorage", "StaleSnapshotError",
    "StorageError", "VersionedSnapshot", "InMemorySourceHistory",
    "SourceHistory", "SourceHistoryError", "SourceMessage", "Extractor",
    "ProposalError", "apply_proposal", "retain",
]
