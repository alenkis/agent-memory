import asyncio
import os
import sys
import tempfile
import unittest
from pathlib import Path

from pydantic import ValidationError

from agent_memory import (
    AsyncCliTransport, EngineError, InMemorySourceHistory, JsonFileSnapshotStorage,
    MemoryClient, ProposalError, SourceHistoryError, SourceMessage, StaleSnapshotError,
    StorageError, TransportError, apply_proposal, retain,
)
from agent_memory.models import (
    BatchActionError, EventKey, ExactQuery, Fact, FilterQuery, IgnoreProposal,
    LimitExceeded, Observation, ObserveEvent, Profile, ProfileKey, ProfileMemoryKey,
    Proven, RecallFilter, Record, RecordKey, RememberProposal, Request, Rule, Snapshot,
    SourceMetadata, TimeRange, Unknown, UpsertProfile, UpsertRecord, ValidateOperation,
    Witness, decode_text, encode_text,
)
from agent_memory.storage import VersionedSnapshot


ROOT = Path(__file__).resolve().parents[2]
CLI = Path(os.environ.get("MEMORY_CLI", ROOT / "target/debug/memory-cli"))
SCOPE = 10


def message(id, *, scope=SCOPE, grant=None, content="evidence"):
    return SourceMessage(metadata=SourceMetadata(id=id, scope=scope, eligible_scope=grant),
                         role="user", content=content)


def profile(subject=1, predicate=2, value=3, sources=None):
    return UpsertProfile(key=ProfileKey(subject=subject, predicate=predicate),
                         profile=Profile(value=value, sources=[1] if sources is None else sources))


def observation(id, order, source, status="open", topic=8):
    return ObserveEvent(id=5, topic=topic, observation=Observation(
        id=id, source_order=order, status=status,
        description=encode_text("Tâche 東京"), sources=[source]
    ))


class ClientFixture(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.storage = JsonFileSnapshotStorage(self.directory.name)
        self.history = InMemorySourceHistory([
            message(1), message(2, scope=20, grant=SCOPE),
            message(3, scope=20), message(4, content="Original exact Montréal details."),
        ])
        self.transport = AsyncCliTransport(CLI)
        self.client = self.new_client()

    def new_client(self, *, rules=(), history=None, transport=None, storage=None):
        return MemoryClient(
            scope=SCOPE, capacity=10, history=history or self.history,
            storage=storage or self.storage, transport=transport or self.transport, rules=rules,
        )

class ClientTests(ClientFixture):
    async def test_restart_recall_correction_and_observation_retry(self):
        event = observation(2, "18446744073709551615", 2, "resolved")
        record = UpsertRecord(id=5, record=Record(
            gist=encode_text("résumé 東京"), keywords=[8], sources=[4, 1]
        ))
        first = await self.client.remember([profile(), event, record])
        self.assertEqual(first.revision, 1)
        fresh = self.new_client(storage=JsonFileSnapshotStorage(self.directory.name))
        self.assertEqual(await fresh.validate(), first)
        repeat = await fresh.remember([event])
        self.assertEqual(repeat.state, first.state)
        late = observation(1, "10", 1)
        corrected = await fresh.remember([profile(value=9, sources=[2]), late])
        result = await fresh.recall(ExactQuery(key=ProfileMemoryKey(subject=1, predicate=2)))
        self.assertEqual(result[0].payload.value, 9)
        event_entries = await fresh.recall(FilterQuery(filter=RecallFilter(
            kind="event", topic=8, time=TimeRange(start="10", end="10"), limit=1
        )))
        self.assertEqual([item.id for item in event_entries[0].payload.observations], [1, 2])
        self.assertEqual(event_entries[0].payload.observations[-1].status, "resolved")
        self.assertEqual(decode_text(event_entries[0].payload.observations[0].description), "Tâche 東京")
        records = await fresh.recall(FilterQuery(filter=RecallFilter(kind="record", keyword=8, limit=1)))
        self.assertEqual(decode_text(records[0].payload.gist), "résumé 東京")
        messages = await fresh.record_evidence(5)
        self.assertEqual([m.metadata.id for m in messages], [4, 1])
        self.assertEqual(messages[0].content, "Original exact Montréal details.")
        planned = await fresh.recall_plan([
            RecallFilter(kind="profile", limit=1), RecallFilter(kind="event", limit=1),
            RecallFilter(kind="record", limit=0),
        ])
        self.assertEqual([len(group) for group in planned], [1, 1, 0])
        self.assertEqual(await fresh.validate(), corrected)
        self.assertEqual(await fresh.recall(ExactQuery(key=RecordKey(id=99))), [])

    async def test_atomic_domain_errors_and_ineligible_evidence(self):
        await self.client.remember([observation(1, "1", 1)])
        before = await self.client.validate()
        for change, cause in [
            (profile(sources=[99]), "missing_source"),
            (profile(sources=[3]), "ineligible_source"),
            (observation(1, "2", 1), "conflicting_observation"),
            (observation(2, "2", 1, topic=99), "event_topic_mismatch"),
        ]:
            with self.subTest(cause=cause):
                with self.assertRaises(EngineError) as error:
                    await self.client.remember([profile(), change])
                self.assertIsInstance(error.exception.error, BatchActionError)
                self.assertEqual(error.exception.error.index, "1")
                self.assertEqual(error.exception.error.cause.code, cause)
                self.assertEqual(await self.client.validate(), before)
        purged = self.new_client(history=InMemorySourceHistory([message(2)]))
        with self.assertRaises(EngineError) as error:
            await purged.validate()
        self.assertEqual(error.exception.error.type, "invalid_snapshot")
        self.assertEqual(await self.storage.load(SCOPE), before)

    async def test_inference_and_witness_retraction(self):
        base = Fact(key=ProfileKey(subject=1, predicate=2), value=3)
        other = Fact(key=ProfileKey(subject=2, predicate=3), value=4)
        conclusion = Fact(key=ProfileKey(subject=4, predicate=5), value=6)
        client = self.new_client(rules=[Rule(id=1, premises=[base, other], conclusion=conclusion)])
        await client.remember([profile(), profile(subject=2, predicate=3, value=4)])
        self.assertIsInstance(await client.infer(conclusion, effort_limit=0), LimitExceeded)
        result = await client.infer(conclusion, effort_limit=1)
        self.assertIsInstance(result, Proven)
        self.assertTrue(await client.check_witness(conclusion, result.witness))
        malformed = Witness(conclusion=conclusion, steps=[])
        self.assertFalse(await client.check_witness(conclusion, malformed))
        await client.forget([ProfileMemoryKey(subject=2, predicate=3)])
        self.assertFalse(await client.check_witness(conclusion, result.witness))
        self.assertIsInstance(await client.infer(conclusion), Unknown)

    async def test_failed_cas_and_explicit_retry(self):
        # Both clients must use the same revision before either subprocess may return.
        ready = asyncio.Event()
        arrivals = 0
        real = self.transport

        class BarrierTransport:
            async def execute(self, request):
                nonlocal arrivals
                arrivals += 1
                if arrivals == 2:
                    ready.set()
                await ready.wait()
                return await real.execute(request)

        transport = BarrierTransport()
        one = self.new_client(transport=transport)
        two = self.new_client(transport=transport, storage=JsonFileSnapshotStorage(self.directory.name))
        changes = [[profile(subject=1)], [profile(subject=2)]]
        results = await asyncio.gather(one.remember(changes[0]), two.remember(changes[1]), return_exceptions=True)
        self.assertEqual(sum(isinstance(r, VersionedSnapshot) for r in results), 1)
        self.assertEqual(sum(isinstance(r, StaleSnapshotError) for r in results), 1)
        stale_index = next(i for i, r in enumerate(results) if isinstance(r, StaleSnapshotError))
        self.assertEqual(results[stale_index].expected, 0)
        self.assertEqual(results[stale_index].actual, 1)
        retried = await self.client.remember(changes[stale_index])
        self.assertEqual(retried.revision, 2)
        self.assertEqual(len(retried.state.entries), 2)
        forgotten = await self.client.forget([EventKey(id=27)])
        self.assertEqual(forgotten.state, retried.state)

    async def test_proposal_window_and_ignore(self):
        ignored = await apply_proposal(self.client, IgnoreProposal(), allowed_source_ids=[])
        self.assertIsNone(ignored)
        self.assertEqual((await self.client.validate()).revision, 0)
        with self.assertRaises(ProposalError):
            await apply_proposal(self.client, RememberProposal(changes=[profile(sources=[2])]),
                                 allowed_source_ids=[1])

        class Extractor:
            async def propose(self, messages):
                return RememberProposal(changes=[profile(sources=[messages[0].metadata.id])])

        result = await retain(self.client, Extractor(), [message(1), message(2, grant=SCOPE)],
                              max_messages=1)
        self.assertEqual(result.state.entries[0].payload.sources, [2])
        with self.assertRaises(ProposalError):
            await retain(self.client, Extractor(), [message(3, scope=20)])
        self.assertIsNone(await retain(self.client, Extractor(), [message(1, content=" ")]))
        self.assertEqual((await self.client.validate()).revision, 1)

    async def test_record_history_expansion_checks_returned_metadata(self):
        await self.client.remember([UpsertRecord(id=1, record=Record(
            gist=[1], keywords=[], sources=[1]
        ))])

        class BadHistory(InMemorySourceHistory):
            async def messages(self, scope, ids):
                return [message(1, scope=20)]

        client = self.new_client(history=BadHistory([message(1)]))
        with self.assertRaises(SourceHistoryError):
            await client.record_evidence(1)

    async def test_corrupt_snapshot_is_not_replaced(self):
        path = Path(self.directory.name) / f"scope-{SCOPE}.json"
        path.write_text('{"revision":0,"state":{"scope":11,"entries":[]}}')
        with self.assertRaises(StorageError):
            await self.client.remember([profile()])
        self.assertIn('"scope":11', path.read_text())

    async def test_timeout_and_cancel_do_not_commit(self):
        marker = Path(self.directory.name) / "started"
        command = [sys.executable, "-c",
                   "import sys,time,pathlib; pathlib.Path(sys.argv[1]).touch(); time.sleep(30)",
                   str(marker)]
        with self.assertRaisesRegex(TransportError, "timed out"):
            await self.new_client(transport=AsyncCliTransport(command, timeout=0.2)).remember([profile()])
        self.assertEqual((await self.storage.load(SCOPE)).revision, 0)
        marker.unlink(missing_ok=True)
        task = asyncio.create_task(
            self.new_client(transport=AsyncCliTransport(command)).remember([profile()])
        )
        for _ in range(100):
            if marker.exists():
                break
            await asyncio.sleep(0.01)
        self.assertTrue(marker.exists())
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        self.assertEqual((await self.storage.load(SCOPE)).revision, 0)

    async def test_invalid_transport_response_and_wrong_result(self):
        for response in [
            "not JSON",
            '{"protocol_version":true,"status":"ok","result":{"type":"witness_check","accepted":true}}',
            '{"protocol_version":1,"status":"ok","status":"ok","result":{"type":"witness_check","accepted":true}}',
            '{"protocol_version":1,"status":"ok","result":{"type":"witness_check","accepted":true}}',
            '{"protocol_version":1,"status":"ok","result":{"type":"snapshot","state":{"scope":11,"entries":[]}}}',
        ]:
            with self.subTest(response=response):
                client = self.new_client(transport=AsyncCliTransport(
                    [sys.executable, "-c", "import sys; sys.stdin.read(); print(sys.argv[1])", response]
                ))
                with self.assertRaises(TransportError):
                    await client.remember([profile()])
                self.assertEqual((await self.storage.load(SCOPE)).revision, 0)
        with self.assertRaises(TransportError):
            await self.new_client(transport=AsyncCliTransport(
                [sys.executable, "-c", "raise SystemExit(2)"]
            )).remember([profile()])

    async def test_wire_bounds_and_errors(self):
        for value in ["00", "-1", "1\n", "18446744073709551616"]:
            with self.assertRaises(ValidationError):
                observation(1, value, 1)
        with self.assertRaises(ValidationError):
            profile(subject=True)
        with self.assertRaises(ValidationError):
            Request(protocol_version=True, expected_scope=SCOPE, capacity=1,
                    state=Snapshot(scope=SCOPE, entries=[]), evidence=[], operation=ValidateOperation())
        with self.assertRaises(ValidationError):
            Record(gist=[256], keywords=[], sources=[1])
        with self.assertRaises(ValidationError):
            ProfileKey(subject=4294967296, predicate=2)
        with self.assertRaises(ValidationError):
            ProfileKey.model_validate({"subject": 1, "predicate": 2, "unknown": 3})
