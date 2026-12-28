"""Human-readable replay fixtures, independent of the numeric wire representation."""
from typing import Annotated, Literal

from pydantic import Field, model_validator

from agent_memory.history import SourceMessage
from agent_memory.models import (
    Decimal64, EventKey, EventStatus, ExactQuery, FilterQuery, Kind, Observation,
    ObserveEvent, Profile, ProfileKey, ProfileMemoryKey, RecallFilter, Record,
    RecordKey, SourceMetadata, TimeRange, UInt32, UpsertProfile, UpsertRecord,
    WireModel, encode_text,
)


class Line(WireModel):
    text: Annotated[str, Field(min_length=1, pattern=r"^[^\r\n]+$")]
    sources: Annotated[list[UInt32], Field(min_length=1)]

    def render(self) -> str:
        return f"{self.text} [sources:{','.join(map(str, self.sources))}]"


class Message(WireModel):
    id: UInt32
    role: Literal["user", "assistant"]
    text: str
    scope: UInt32 | None = None
    eligible_scope: UInt32 | None = None

    def to_source(self, scope: int) -> SourceMessage:
        return SourceMessage(
            metadata=SourceMetadata(id=self.id, scope=self.scope if self.scope is not None else scope,
                                    eligible_scope=self.eligible_scope),
            role=self.role, content=self.text,
        )


class ProfileSpec(WireModel):
    kind: Literal["profile"]
    subject: str
    predicate: str
    value: str
    sources: list[UInt32]


class EventSpec(WireModel):
    kind: Literal["event"]
    name: str
    topic: str
    observation: UInt32
    order: Decimal64
    status: EventStatus
    description: str
    sources: list[UInt32]


class RecordSpec(WireModel):
    kind: Literal["record"]
    name: str
    gist: str
    keywords: list[str]
    sources: list[UInt32]


ChangeSpec = Annotated[ProfileSpec | EventSpec | RecordSpec, Field(discriminator="kind")]


class Selector(WireModel):
    kind: Kind
    name: str | None = None
    subject: str | None = None
    predicate: str | None = None
    topic: str | None = None
    keyword: str | None = None
    time: TimeRange | None = None
    limit: UInt32 = 8

    @model_validator(mode="after")
    def valid_selector(self):
        if self.name is not None and self.kind == "profile":
            raise ValueError("named exact lookup requires an event or record")
        if self.name is not None and any(
            value is not None for value in (self.subject, self.predicate, self.topic, self.keyword, self.time)
        ):
            raise ValueError("named exact lookup cannot include filters")
        return self


class Gold(WireModel):
    required: list[Line] = Field(default_factory=list)
    forbidden: list[str] = Field(default_factory=list)
    empty: bool = False
    ordered: list[str] = Field(default_factory=list)

    @model_validator(mode="after")
    def valid_order(self):
        required_pairs = {(line.text, frozenset(line.sources)) for line in self.required}
        if len(required_pairs) != len(self.required):
            raise ValueError("required claims must be distinct")
        required_texts = [line.text for line in self.required]
        if len(set(self.ordered)) != len(self.ordered) or any(
            required_texts.count(text) != 1 for text in self.ordered
        ):
            raise ValueError("ordered claims must be unique required claims")
        return self


class Checkpoint(Gold):
    entry_count: UInt32


class AnswerRubric(WireModel):
    description: Annotated[str, Field(min_length=1)]
    required: list[list[str]] = Field(default_factory=list)
    forbidden: list[str] = Field(default_factory=list)
    ordered: list[list[str]] = Field(default_factory=list)
    unknown: bool = False

    @model_validator(mode="after")
    def valid_rubric(self):
        if self.unknown and (self.required or self.ordered):
            raise ValueError("an unknown-answer rubric cannot require positive facts")
        if not self.unknown and not self.required:
            raise ValueError("an answer rubric needs at least one required fact")
        if any(not alternatives or any(not term.strip() for term in alternatives)
               for alternatives in [*self.required, *self.ordered]) or any(not term.strip() for term in self.forbidden):
            raise ValueError("answer alternatives must be nonempty")
        return self


class Question(Gold):
    id: str
    question: str
    selector: Selector
    additional_selectors: list[Selector] = Field(default_factory=list)
    answer: AnswerRubric | None = None
    support_claims: list[str] | None = None
    alternate_support: dict[str, list[list[UInt32]]] = Field(default_factory=dict)

    def answer_claims(self) -> list[Line]:
        if self.support_claims is None:
            return self.required
        return [line for line in self.required if line.text in self.support_claims]
    record: str | None = None
    evidence_hint: str | None = None
    expected_evidence: list[UInt32] = Field(default_factory=list)

    @model_validator(mode="after")
    def evidence_selector(self):
        required_texts = [line.text for line in self.required]
        if self.support_claims is not None and (
            len(set(self.support_claims)) != len(self.support_claims)
            or any(required_texts.count(text) != 1 for text in self.support_claims)
        ):
            raise ValueError("answer-support claims must be unique required claims")
        answer_texts = {line.text for line in self.answer_claims()}
        if not set(self.alternate_support) <= answer_texts or any(
            not alternatives or any(not ids for ids in alternatives)
            for alternatives in self.alternate_support.values()
        ):
            raise ValueError("alternate source sets must support an answer claim")
        if self.answer is not None and self.answer.unknown != self.empty:
            raise ValueError("unknown answer rubric must match the absence control")
        if self.record is None:
            if self.evidence_hint is not None or self.expected_evidence:
                raise ValueError("evidence questions require a record")
        elif not self.evidence_hint:
            raise ValueError("record expansion needs a summary citation search term")
        return self


class SummaryEdit(WireModel):
    drop: list[str] = Field(default_factory=list)
    append: list[Line] = Field(default_factory=list)


class Turn(WireModel):
    messages: Annotated[list[Message], Field(min_length=1)]
    changes: list[ChangeSpec] = Field(default_factory=list)
    summary: SummaryEdit = Field(default_factory=SummaryEdit)
    checkpoint: Checkpoint | None = None
    questions: list[Question] = Field(default_factory=list)


class Conversation(WireModel):
    name: str
    scope: UInt32
    turns: Annotated[list[Turn], Field(min_length=1)]

    @model_validator(mode="after")
    def causal_references(self):
        if not any(turn.checkpoint is not None for turn in self.turns):
            raise ValueError("fixture needs at least one retention checkpoint")
        if not any(turn.questions for turn in self.turns):
            raise ValueError("fixture needs at least one retrieval question")
        seen = set()
        question_ids = set()
        summary_texts = set()
        for turn in self.turns:
            if any(not message.to_source(self.scope).metadata.eligible_for(self.scope)
                   for message in turn.messages):
                raise ValueError("fixture contains messages outside its authorized scope")
            current = {message.id for message in turn.messages}
            if len(current) != len(turn.messages) or seen.intersection(current):
                raise ValueError("message IDs must be unique")
            seen.update(current)
            if not set(turn.summary.drop) <= summary_texts:
                raise ValueError("summary edit drops a sentence that was never appended")
            summary_texts.update(line.text for line in turn.summary.append)
            if any(not set(change.sources) <= current for change in turn.changes):
                raise ValueError("a proposal references a message outside the current turn")
            checks = list(turn.questions)
            if turn.checkpoint is not None:
                checks.append(turn.checkpoint)
            lines = turn.summary.append + [line for check in checks for line in check.required]
            if any(not set(line.sources) <= seen for line in lines):
                raise ValueError("summary or gold claim references an unseen message")
            for question in turn.questions:
                alternate_ids = {id_ for groups in question.alternate_support.values()
                                 for group in groups for id_ in group}
                if question.id in question_ids or not (set(question.expected_evidence) | alternate_ids) <= seen:
                    raise ValueError("duplicate question ID or unseen evidence")
                question_ids.add(question.id)
        return self


class Catalog:
    """Allocate stable, collision-free IDs in insertion order for a single replay."""

    def __init__(self):
        self._ids: dict[str, int] = {}
        self._labels: dict[int, str] = {}

    def id(self, label: str) -> int:
        if label not in self._ids:
            id_ = len(self._ids) + 1
            self._ids[label] = id_
            self._labels[id_] = label
        return self._ids[label]

    def label(self, id_: int) -> str:
        return self._labels[id_]

    def optional(self, label: str | None) -> int | None:
        return None if label is None else self.id(label)

    def change(self, change: ChangeSpec):
        if isinstance(change, ProfileSpec):
            return UpsertProfile(
                key=ProfileKey(subject=self.id(change.subject), predicate=self.id(change.predicate)),
                profile=Profile(value=self.id(change.value), sources=change.sources),
            )
        if isinstance(change, EventSpec):
            return ObserveEvent(
                id=self.id(change.name), topic=self.id(change.topic),
                observation=Observation(id=change.observation, source_order=change.order,
                                        status=change.status, description=encode_text(change.description),
                                        sources=change.sources),
            )
        return UpsertRecord(
            id=self.id(change.name),
            record=Record(gist=encode_text(change.gist), keywords=[self.id(k) for k in change.keywords],
                          sources=change.sources),
        )

    def query(self, selector: Selector):
        if selector.name is not None:
            key = EventKey(id=self.id(selector.name)) if selector.kind == "event" else RecordKey(id=self.id(selector.name))
            return ExactQuery(key=key)
        return FilterQuery(filter=RecallFilter(
            kind=selector.kind, subject=self.optional(selector.subject), predicate=self.optional(selector.predicate),
            topic=self.optional(selector.topic), keyword=self.optional(selector.keyword),
            time=selector.time, limit=selector.limit,
        ))
