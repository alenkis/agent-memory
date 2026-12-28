"""Typed models for memory protocol v1 and model-generated proposals."""
from typing import Annotated, Literal

from pydantic import AfterValidator, BeforeValidator, BaseModel, ConfigDict, Field, TypeAdapter


class WireModel(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, frozen=True)


UInt32 = Annotated[int, Field(ge=0, le=4294967295)]
Byte = Annotated[int, Field(ge=0, le=255)]
NonNegative = Annotated[int, Field(ge=0)]


def _protocol_version(value: object) -> object:
    if type(value) is not int or value != 1:
        raise ValueError("expected integer protocol version 1")
    return value


ProtocolVersion = Annotated[Literal[1], BeforeValidator(_protocol_version)]


def _uint64(value: str) -> str:
    if int(value) > 18446744073709551615:
        raise ValueError("decimal exceeds u64")
    return value


Decimal64 = Annotated[str, Field(pattern=r"^(0|[1-9][0-9]{0,19})$"), AfterValidator(_uint64)]
Kind = Literal["profile", "event", "record"]
EventStatus = Literal["open", "resolved", "unspecified"]


def encode_text(text: str) -> list[int]:
    return list(text.encode("utf-8"))


def decode_text(data: list[int]) -> str:
    return bytes(data).decode("utf-8")


class ProfileKey(WireModel):
    subject: UInt32
    predicate: UInt32


class ProfileMemoryKey(ProfileKey):
    type: Literal["profile"] = "profile"


class EventKey(WireModel):
    type: Literal["event"] = "event"
    id: UInt32


class RecordKey(WireModel):
    type: Literal["record"] = "record"
    id: UInt32


MemoryKey = Annotated[ProfileMemoryKey | EventKey | RecordKey, Field(discriminator="type")]


class Fact(WireModel):
    key: ProfileKey
    value: UInt32


class SourceMetadata(WireModel):
    id: UInt32
    scope: UInt32
    eligible_scope: UInt32 | None = None

    def eligible_for(self, scope: int) -> bool:
        return self.scope == scope or self.eligible_scope == scope


class Profile(WireModel):
    value: UInt32
    sources: list[UInt32]


class Observation(WireModel):
    id: UInt32
    source_order: Decimal64
    status: EventStatus
    description: list[Byte]
    sources: list[UInt32]


class Record(WireModel):
    gist: list[Byte]
    keywords: list[UInt32]
    sources: list[UInt32]


class ProfilePayload(Profile):
    type: Literal["profile"] = "profile"


class EventPayload(WireModel):
    type: Literal["event"] = "event"
    topic: UInt32
    observations: list[Observation]


class RecordPayload(Record):
    type: Literal["record"] = "record"


Payload = Annotated[ProfilePayload | EventPayload | RecordPayload, Field(discriminator="type")]


class Entry(WireModel):
    key: MemoryKey
    payload: Payload


class Snapshot(WireModel):
    scope: UInt32
    entries: list[Entry]


class UpsertProfile(WireModel):
    type: Literal["upsert_profile"] = "upsert_profile"
    key: ProfileKey
    profile: Profile


class ObserveEvent(WireModel):
    type: Literal["observe_event"] = "observe_event"
    id: UInt32
    topic: UInt32
    observation: Observation


class UpsertRecord(WireModel):
    type: Literal["upsert_record"] = "upsert_record"
    id: UInt32
    record: Record


class ForgetChange(WireModel):
    type: Literal["forget"] = "forget"
    key: MemoryKey


RememberChange = Annotated[UpsertProfile | ObserveEvent | UpsertRecord, Field(discriminator="type")]
Change = Annotated[UpsertProfile | ObserveEvent | UpsertRecord | ForgetChange, Field(discriminator="type")]


class TimeRange(WireModel):
    start: Decimal64
    end: Decimal64


class RecallFilter(WireModel):
    kind: Kind | None = None
    subject: UInt32 | None = None
    predicate: UInt32 | None = None
    topic: UInt32 | None = None
    keyword: UInt32 | None = None
    time: TimeRange | None = None
    limit: UInt32


class ExactQuery(WireModel):
    type: Literal["exact"] = "exact"
    key: MemoryKey


class FilterQuery(WireModel):
    type: Literal["filter"] = "filter"
    filter: RecallFilter


RecallQuery = Annotated[ExactQuery | FilterQuery, Field(discriminator="type")]


class Rule(WireModel):
    id: UInt32
    premises: list[Fact]
    conclusion: Fact


class BaseReason(WireModel):
    type: Literal["base"] = "base"
    key: ProfileKey


class RuleReason(WireModel):
    type: Literal["by_rule"] = "by_rule"
    rule_id: UInt32
    premises: list[Decimal64]


Reason = Annotated[BaseReason | RuleReason, Field(discriminator="type")]


class ProofStep(WireModel):
    fact: Fact
    reason: Reason


class Witness(WireModel):
    conclusion: Fact
    steps: list[ProofStep]


class ValidateOperation(WireModel):
    type: Literal["validate"] = "validate"


class RememberOperation(WireModel):
    type: Literal["remember"] = "remember"
    changes: list[Change]


class RecallOperation(WireModel):
    type: Literal["recall"] = "recall"
    query: RecallQuery


class ForgetOperation(WireModel):
    type: Literal["forget"] = "forget"
    keys: list[MemoryKey]


class InferOperation(WireModel):
    type: Literal["infer"] = "infer"
    query: Fact
    rules: list[Rule]
    effort_limit: UInt32


class CheckWitnessOperation(WireModel):
    type: Literal["check_witness"] = "check_witness"
    query: Fact
    rules: list[Rule]
    witness: Witness


Operation = Annotated[
    ValidateOperation | RememberOperation | RecallOperation | ForgetOperation
    | InferOperation | CheckWitnessOperation, Field(discriminator="type")
]


class Request(WireModel):
    protocol_version: ProtocolVersion = 1
    expected_scope: UInt32
    capacity: UInt32
    state: Snapshot
    evidence: list[SourceMetadata]
    operation: Operation


class SnapshotResult(WireModel):
    type: Literal["snapshot"]
    state: Snapshot


class RecallResult(WireModel):
    type: Literal["recall"]
    entries: list[Entry]


class Proven(WireModel):
    type: Literal["proven"]
    witness: Witness


class Unknown(WireModel):
    type: Literal["unknown"]


class LimitExceeded(WireModel):
    type: Literal["limit_exceeded"]


InferenceOutcome = Annotated[Proven | Unknown | LimitExceeded, Field(discriminator="type")]


class InferResult(WireModel):
    type: Literal["infer"]
    outcome: InferenceOutcome


class WitnessCheckResult(WireModel):
    type: Literal["witness_check"]
    accepted: bool


Result = Annotated[SnapshotResult | RecallResult | InferResult | WitnessCheckResult, Field(discriminator="type")]


class SimpleCause(WireModel):
    code: Literal[
        "capacity_exceeded", "scope_mismatch", "empty_sources", "empty_timeline",
        "unordered_timeline", "empty_record_gist"
    ]


class KeyCause(WireModel):
    code: Literal["duplicate_key", "key_payload_mismatch"]
    key: MemoryKey


class IdCause(WireModel):
    code: Literal[
        "duplicate_source", "missing_source", "ineligible_source", "duplicate_observation",
        "conflicting_observation", "event_topic_mismatch"
    ]
    id: UInt32


MemoryCause = Annotated[SimpleCause | KeyCause | IdCause, Field(discriminator="code")]


class InferenceCause(WireModel):
    code: Literal["duplicate_rule_id", "capacity_exceeded", "witness_rejected"]


class DiagnosticError(WireModel):
    type: Literal["invalid_json", "invalid_request"]
    message: str
    line: NonNegative
    column: NonNegative


class VersionError(WireModel):
    type: Literal["unsupported_protocol_version"]
    received: UInt32
    supported: UInt32


class SnapshotError(WireModel):
    type: Literal["invalid_snapshot", "batch_evidence"]
    cause: MemoryCause


class BatchActionError(WireModel):
    type: Literal["batch_action"]
    index: Decimal64
    cause: MemoryCause


class InferenceError(WireModel):
    type: Literal["inference"]
    cause: InferenceCause


Error = Annotated[
    DiagnosticError | VersionError | SnapshotError | BatchActionError | InferenceError,
    Field(discriminator="type")
]


class OkResponse(WireModel):
    protocol_version: ProtocolVersion
    status: Literal["ok"]
    result: Result


class ErrorResponse(WireModel):
    protocol_version: ProtocolVersion
    status: Literal["error"]
    error: Error


Response = Annotated[OkResponse | ErrorResponse, Field(discriminator="status")]
RESPONSE_ADAPTER = TypeAdapter(Response)


class IgnoreProposal(WireModel):
    type: Literal["ignore"] = "ignore"


class RememberProposal(WireModel):
    type: Literal["remember"] = "remember"
    changes: Annotated[list[RememberChange], Field(min_length=1)]


MemoryProposal = Annotated[IgnoreProposal | RememberProposal, Field(discriminator="type")]
PROPOSAL_ADAPTER = TypeAdapter(MemoryProposal)


def change_sources(change: Change) -> list[int]:
    if isinstance(change, UpsertProfile):
        return change.profile.sources
    if isinstance(change, ObserveEvent):
        return change.observation.sources
    if isinstance(change, UpsertRecord):
        return change.record.sources
    return []


def snapshot_sources(snapshot: Snapshot) -> list[int]:
    sources = []
    for entry in snapshot.entries:
        if isinstance(entry.payload, EventPayload):
            for observation in entry.payload.observations:
                sources.extend(observation.sources)
        else:
            sources.extend(entry.payload.sources)
    return list(dict.fromkeys(sources))
