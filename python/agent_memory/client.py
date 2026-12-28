"""Stateless engine operations over application-owned snapshots and evidence."""
from collections.abc import Sequence
from typing import TypeVar

from pydantic import TypeAdapter

from .history import SourceHistory, SourceHistoryError, SourceMessage
from .models import (
    Change, CheckWitnessOperation, Entry, ExactQuery, Fact, FilterQuery,
    ForgetOperation, InferenceOutcome, InferOperation, InferResult, MemoryKey,
    Operation, RecallFilter, RecallOperation, RecallQuery, RecallResult, RecordKey,
    RecordPayload, RememberOperation, Request, Result, Rule, SnapshotResult,
    UInt32, ValidateOperation, Witness, WitnessCheckResult,
    change_sources, snapshot_sources,
)
from .storage import SnapshotStorage, VersionedSnapshot
from .transport import AsyncCliTransport, TransportError


ResultT = TypeVar("ResultT", bound=Result)
_UINT32 = TypeAdapter(UInt32)


class MemoryClient:
    def __init__(self, *, scope: int, capacity: int, storage: SnapshotStorage,
                 history: SourceHistory, transport: AsyncCliTransport,
                 rules: Sequence[Rule] = ()):
        self.scope = _UINT32.validate_python(scope, strict=True)
        self.capacity = _UINT32.validate_python(capacity, strict=True)
        self.storage = storage
        self.history = history
        self.transport = transport
        self._rules = tuple(rule.model_copy(deep=True) for rule in rules)

    async def _execute(self, snapshot: VersionedSnapshot, operation: Operation,
                       result_type: type[ResultT]) -> ResultT:
        ids = snapshot_sources(snapshot.state)
        if isinstance(operation, RememberOperation):
            for change in operation.changes:
                ids.extend(change_sources(change))
        ids = list(dict.fromkeys(ids))
        evidence = list(await self.history.metadata(self.scope, ids))
        if any(row.id not in ids for row in evidence):
            raise SourceHistoryError("history returned unrequested metadata")
        request = Request(expected_scope=self.scope, capacity=self.capacity,
                          state=snapshot.state, evidence=evidence, operation=operation)
        result = await self.transport.execute(request)
        if not isinstance(result, result_type):
            raise TransportError(f"unexpected result type for {operation.type}: {result.type}")
        if isinstance(result, SnapshotResult) and result.state.scope != self.scope:
            raise TransportError("memory CLI returned a snapshot for a different scope")
        return result

    async def _write(self, operation: RememberOperation | ForgetOperation) -> VersionedSnapshot:
        snapshot = await self.storage.load(self.scope)
        result = await self._execute(snapshot, operation, SnapshotResult)
        # A no-op still checks the revision, so success never acknowledges a stale write.
        return await self.storage.commit(self.scope, snapshot.revision, result.state)

    async def validate(self) -> VersionedSnapshot:
        snapshot = await self.storage.load(self.scope)
        await self._execute(snapshot, ValidateOperation(), SnapshotResult)
        return snapshot

    async def remember(self, changes: Sequence[Change]) -> VersionedSnapshot:
        return await self._write(RememberOperation(
            changes=[change.model_copy(deep=True) for change in changes]
        ))

    async def forget(self, keys: Sequence[MemoryKey]) -> VersionedSnapshot:
        return await self._write(ForgetOperation(keys=list(keys)))

    async def recall(self, query: RecallQuery) -> list[Entry]:
        snapshot = await self.storage.load(self.scope)
        result = await self._execute(snapshot, RecallOperation(query=query), RecallResult)
        return result.entries

    async def recall_plan(self, filters: Sequence[RecallFilter]) -> list[list[Entry]]:
        """Apply caller-selected per-kind budgets to a single snapshot."""
        snapshot = await self.storage.load(self.scope)
        results = []
        for filter_ in filters:
            result = await self._execute(
                snapshot, RecallOperation(query=FilterQuery(filter=filter_)), RecallResult
            )
            results.append(result.entries)
        return results

    async def infer(self, query: Fact, *, effort_limit: int = 32) -> InferenceOutcome:
        snapshot = await self.storage.load(self.scope)
        result = await self._execute(
            snapshot, InferOperation(query=query, rules=list(self._rules),
                                     effort_limit=effort_limit), InferResult
        )
        return result.outcome

    async def check_witness(self, query: Fact, witness: Witness) -> bool:
        snapshot = await self.storage.load(self.scope)
        result = await self._execute(
            snapshot, CheckWitnessOperation(query=query, rules=list(self._rules),
                                            witness=witness), WitnessCheckResult
        )
        return result.accepted

    async def record_evidence(self, id: int) -> list[SourceMessage]:
        entries = await self.recall(ExactQuery(key=RecordKey(id=id)))
        if not entries:
            return []
        payload = entries[0].payload
        if not isinstance(payload, RecordPayload):
            raise TransportError("record lookup returned a different memory kind")
        ids = list(dict.fromkeys(payload.sources))
        messages = await self.history.messages(self.scope, ids)
        by_id = {}
        for message in messages:
            source = message.metadata
            if source.id not in ids or source.id in by_id or not source.eligible_for(self.scope):
                raise SourceHistoryError("history returned unexpected or ineligible record evidence")
            by_id[source.id] = message
        if any(id not in by_id for id in ids):
            raise SourceHistoryError("record evidence is unavailable")
        return [by_id[id] for id in ids]
