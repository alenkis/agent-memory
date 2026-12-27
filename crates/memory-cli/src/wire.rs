//! Version 1 wire types. The verified crate deliberately has no serialization dependency.

use agent_memory as core;
use serde::{Deserialize, Serialize};

pub const PROTOCOL_VERSION: u32 = 1;

fn parse_decimal(value: &str) -> Result<u64, &'static str> {
    if value.is_empty()
        || (value.len() > 1 && value.starts_with('0'))
        || !value.bytes().all(|byte| byte.is_ascii_digit())
    {
        return Err("expected canonical unsigned decimal string");
    }
    value.parse().map_err(|_| "unsigned decimal exceeds u64")
}

/// Decimal strings preserve the full `u64` range in JSON implementations with
/// IEEE-754 numbers. They have no signs, whitespace or redundant leading zeros.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct SourceOrder(pub u64);

impl TryFrom<String> for SourceOrder {
    type Error = &'static str;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        parse_decimal(&value).map(Self)
    }
}

impl From<SourceOrder> for String {
    fn from(value: SourceOrder) -> Self {
        value.0.to_string()
    }
}

/// A native sequence index written as an exact decimal string. A decoded index
/// must fit the target's `usize`; the checker separately validates its bounds.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Index(pub usize);

impl TryFrom<String> for Index {
    type Error = &'static str;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        usize::try_from(parse_decimal(&value)?)
            .map(Self)
            .map_err(|_| "index exceeds native usize")
    }
}

impl From<Index> for String {
    fn from(value: Index) -> Self {
        value.0.to_string()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProfileKey {
    pub subject: u32,
    pub predicate: u32,
}

impl From<ProfileKey> for core::ProfileKey {
    fn from(key: ProfileKey) -> Self {
        Self {
            subject: key.subject,
            predicate: key.predicate,
        }
    }
}

impl From<core::ProfileKey> for ProfileKey {
    fn from(key: core::ProfileKey) -> Self {
        Self {
            subject: key.subject,
            predicate: key.predicate,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Key {
    Profile { subject: u32, predicate: u32 },
    Event { id: u32 },
    Record { id: u32 },
}

impl From<Key> for core::MemoryKey {
    fn from(key: Key) -> Self {
        match key {
            Key::Profile { subject, predicate } => {
                Self::Profile(core::ProfileKey { subject, predicate })
            }
            Key::Event { id } => Self::Event(id),
            Key::Record { id } => Self::Record(id),
        }
    }
}

impl From<core::MemoryKey> for Key {
    fn from(key: core::MemoryKey) -> Self {
        match key {
            core::MemoryKey::Profile(key) => Self::Profile {
                subject: key.subject,
                predicate: key.predicate,
            },
            core::MemoryKey::Event(id) => Self::Event { id },
            core::MemoryKey::Record(id) => Self::Record { id },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    pub value: u32,
    pub sources: Vec<u32>,
}

impl From<Profile> for core::Profile {
    fn from(profile: Profile) -> Self {
        Self {
            value: profile.value,
            sources: profile.sources,
        }
    }
}

impl From<core::Profile> for Profile {
    fn from(profile: core::Profile) -> Self {
        Self {
            value: profile.value,
            sources: profile.sources,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EventStatus {
    Unspecified,
    Open,
    Resolved,
}

impl From<EventStatus> for core::EventStatus {
    fn from(status: EventStatus) -> Self {
        match status {
            EventStatus::Unspecified => Self::Unspecified,
            EventStatus::Open => Self::Open,
            EventStatus::Resolved => Self::Resolved,
        }
    }
}

impl From<core::EventStatus> for EventStatus {
    fn from(status: core::EventStatus) -> Self {
        match status {
            core::EventStatus::Unspecified => Self::Unspecified,
            core::EventStatus::Open => Self::Open,
            core::EventStatus::Resolved => Self::Resolved,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Observation {
    pub id: u32,
    pub source_order: SourceOrder,
    pub status: EventStatus,
    pub description: Vec<u8>,
    pub sources: Vec<u32>,
}

impl From<Observation> for core::Observation {
    fn from(observation: Observation) -> Self {
        Self {
            id: observation.id,
            source_order: observation.source_order.0,
            status: observation.status.into(),
            description: observation.description,
            sources: observation.sources,
        }
    }
}

impl From<core::Observation> for Observation {
    fn from(observation: core::Observation) -> Self {
        Self {
            id: observation.id,
            source_order: SourceOrder(observation.source_order),
            status: observation.status.into(),
            description: observation.description,
            sources: observation.sources,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Event {
    pub topic: u32,
    pub observations: Vec<Observation>,
}

impl From<Event> for core::Event {
    fn from(event: Event) -> Self {
        Self {
            topic: event.topic,
            observations: event.observations.into_iter().map(Into::into).collect(),
        }
    }
}

impl From<core::Event> for Event {
    fn from(event: core::Event) -> Self {
        Self {
            topic: event.topic,
            observations: event.observations.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Record {
    pub gist: Vec<u8>,
    pub keywords: Vec<u32>,
    pub sources: Vec<u32>,
}

impl From<Record> for core::Record {
    fn from(record: Record) -> Self {
        Self {
            gist: record.gist,
            keywords: record.keywords,
            sources: record.sources,
        }
    }
}

impl From<core::Record> for Record {
    fn from(record: core::Record) -> Self {
        Self {
            gist: record.gist,
            keywords: record.keywords,
            sources: record.sources,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Payload {
    Profile(Profile),
    Event(Event),
    Record(Record),
}

impl From<Payload> for core::Payload {
    fn from(payload: Payload) -> Self {
        match payload {
            Payload::Profile(profile) => Self::Profile(profile.into()),
            Payload::Event(event) => Self::Event(event.into()),
            Payload::Record(record) => Self::Record(record.into()),
        }
    }
}

impl From<core::Payload> for Payload {
    fn from(payload: core::Payload) -> Self {
        match payload {
            core::Payload::Profile(profile) => Self::Profile(profile.into()),
            core::Payload::Event(event) => Self::Event(event.into()),
            core::Payload::Record(record) => Self::Record(record.into()),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Entry {
    pub key: Key,
    pub payload: Payload,
}

impl From<Entry> for core::MemoryEntry {
    fn from(entry: Entry) -> Self {
        Self {
            key: entry.key.into(),
            payload: entry.payload.into(),
        }
    }
}

impl From<core::MemoryEntry> for Entry {
    fn from(entry: core::MemoryEntry) -> Self {
        Self {
            key: entry.key.into(),
            payload: entry.payload.into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Snapshot {
    pub scope: u32,
    pub entries: Vec<Entry>,
}

impl From<Snapshot> for core::MemoryState {
    fn from(snapshot: Snapshot) -> Self {
        Self {
            scope: snapshot.scope,
            entries: snapshot.entries.into_iter().map(Into::into).collect(),
        }
    }
}

impl From<core::MemoryState> for Snapshot {
    fn from(snapshot: core::MemoryState) -> Self {
        Self {
            scope: snapshot.scope,
            entries: snapshot.entries.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SourceMetadata {
    pub id: u32,
    pub scope: u32,
    pub eligible_scope: Option<u32>,
}

impl From<SourceMetadata> for core::SourceMetadata {
    fn from(source: SourceMetadata) -> Self {
        Self {
            id: source.id,
            scope: source.scope,
            grant: match source.eligible_scope {
                Some(scope) => core::SourceGrant::AdditionalScope(scope),
                None => core::SourceGrant::OwnScope,
            },
        }
    }
}

impl From<core::SourceMetadata> for SourceMetadata {
    fn from(source: core::SourceMetadata) -> Self {
        Self {
            id: source.id,
            scope: source.scope,
            eligible_scope: match source.grant {
                core::SourceGrant::AdditionalScope(scope) => Some(scope),
                core::SourceGrant::OwnScope => None,
            },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Change {
    UpsertProfile {
        key: ProfileKey,
        profile: Profile,
    },
    UpsertRecord {
        id: u32,
        record: Record,
    },
    ObserveEvent {
        id: u32,
        topic: u32,
        observation: Observation,
    },
    Forget {
        key: Key,
    },
}

impl From<Change> for core::MemoryChange {
    fn from(change: Change) -> Self {
        match change {
            Change::UpsertProfile { key, profile } => {
                Self::UpsertProfile(key.into(), profile.into())
            }
            Change::UpsertRecord { id, record } => Self::UpsertRecord(id, record.into()),
            Change::ObserveEvent {
                id,
                topic,
                observation,
            } => Self::ObserveEvent(id, topic, observation.into()),
            Change::Forget { key } => Self::Forget(key.into()),
        }
    }
}

impl From<core::MemoryChange> for Change {
    fn from(change: core::MemoryChange) -> Self {
        match change {
            core::MemoryChange::UpsertProfile(key, profile) => Self::UpsertProfile {
                key: key.into(),
                profile: profile.into(),
            },
            core::MemoryChange::UpsertRecord(id, record) => Self::UpsertRecord {
                id,
                record: record.into(),
            },
            core::MemoryChange::ObserveEvent(id, topic, observation) => Self::ObserveEvent {
                id,
                topic,
                observation: observation.into(),
            },
            core::MemoryChange::Forget(key) => Self::Forget { key: key.into() },
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Profile,
    Event,
    Record,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TimeRange {
    pub start: SourceOrder,
    pub end: SourceOrder,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Filter {
    pub kind: Option<Kind>,
    pub subject: Option<u32>,
    pub predicate: Option<u32>,
    pub topic: Option<u32>,
    pub keyword: Option<u32>,
    pub time: Option<TimeRange>,
    pub limit: u32,
}

impl From<Filter> for core::RecallFilter {
    fn from(filter: Filter) -> Self {
        fn symbol(value: Option<u32>) -> core::SymbolFilter {
            value.map_or(core::SymbolFilter::Any, core::SymbolFilter::Exact)
        }
        Self {
            kind: match filter.kind {
                None => core::KindFilter::Any,
                Some(Kind::Profile) => core::KindFilter::Profile,
                Some(Kind::Event) => core::KindFilter::Event,
                Some(Kind::Record) => core::KindFilter::Record,
            },
            subject: symbol(filter.subject),
            predicate: symbol(filter.predicate),
            topic: symbol(filter.topic),
            keyword: symbol(filter.keyword),
            time: match filter.time {
                None => core::TimeFilter::Any,
                Some(range) => core::TimeFilter::Between(range.start.0, range.end.0),
            },
            limit: filter.limit as usize,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum RecallQuery {
    Exact { key: Key },
    Filter { filter: Filter },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Fact {
    pub key: ProfileKey,
    pub value: u32,
}

impl From<Fact> for core::Fact {
    fn from(fact: Fact) -> Self {
        Self {
            key: fact.key.into(),
            value: fact.value,
        }
    }
}

impl From<core::Fact> for Fact {
    fn from(fact: core::Fact) -> Self {
        Self {
            key: fact.key.into(),
            value: fact.value,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Rule {
    pub id: u32,
    pub premises: Vec<Fact>,
    pub conclusion: Fact,
}

impl From<Rule> for core::GroundRule {
    fn from(rule: Rule) -> Self {
        Self {
            id: rule.id,
            premises: rule.premises.into_iter().map(Into::into).collect(),
            conclusion: rule.conclusion.into(),
        }
    }
}

impl From<core::GroundRule> for Rule {
    fn from(rule: core::GroundRule) -> Self {
        Self {
            id: rule.id,
            premises: rule.premises.into_iter().map(Into::into).collect(),
            conclusion: rule.conclusion.into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Reason {
    Base { key: ProfileKey },
    ByRule { rule_id: u32, premises: Vec<Index> },
}

impl From<Reason> for core::StepReason {
    fn from(reason: Reason) -> Self {
        match reason {
            Reason::Base { key } => Self::Base(key.into()),
            Reason::ByRule { rule_id, premises } => {
                Self::ByRule(rule_id, premises.into_iter().map(|index| index.0).collect())
            }
        }
    }
}

impl From<core::StepReason> for Reason {
    fn from(reason: core::StepReason) -> Self {
        match reason {
            core::StepReason::Base(key) => Self::Base { key: key.into() },
            core::StepReason::ByRule(rule_id, premises) => Self::ByRule {
                rule_id,
                premises: premises.into_iter().map(Index).collect(),
            },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Step {
    pub fact: Fact,
    pub reason: Reason,
}

impl From<Step> for core::ProofStep {
    fn from(step: Step) -> Self {
        Self {
            fact: step.fact.into(),
            reason: step.reason.into(),
        }
    }
}

impl From<core::ProofStep> for Step {
    fn from(step: core::ProofStep) -> Self {
        Self {
            fact: step.fact.into(),
            reason: step.reason.into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Witness {
    pub conclusion: Fact,
    pub steps: Vec<Step>,
}

impl From<Witness> for core::ProofWitness {
    fn from(witness: Witness) -> Self {
        Self {
            conclusion: witness.conclusion.into(),
            steps: witness.steps.into_iter().map(Into::into).collect(),
        }
    }
}

impl From<core::ProofWitness> for Witness {
    fn from(witness: core::ProofWitness) -> Self {
        Self {
            conclusion: witness.conclusion.into(),
            steps: witness.steps.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Operation {
    Validate {},
    Remember {
        changes: Vec<Change>,
    },
    Recall {
        query: RecallQuery,
    },
    Forget {
        keys: Vec<Key>,
    },
    Infer {
        query: Fact,
        rules: Vec<Rule>,
        effort_limit: u32,
    },
    CheckWitness {
        query: Fact,
        rules: Vec<Rule>,
        witness: Witness,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Request {
    pub protocol_version: u32,
    pub expected_scope: u32,
    pub capacity: u32,
    pub state: Snapshot,
    pub evidence: Vec<SourceMetadata>,
    pub operation: Operation,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum InferenceOutcome {
    Proven { witness: Witness },
    Unknown,
    LimitExceeded,
}

impl From<core::InferenceResult> for InferenceOutcome {
    fn from(result: core::InferenceResult) -> Self {
        match result {
            core::InferenceResult::Proven(witness) => Self::Proven {
                witness: witness.into(),
            },
            core::InferenceResult::Unknown => Self::Unknown,
            core::InferenceResult::LimitExceeded => Self::LimitExceeded,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum OperationResult {
    Snapshot { state: Snapshot },
    Recall { entries: Vec<Entry> },
    Infer { outcome: InferenceOutcome },
    WitnessCheck { accepted: bool },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "code", rename_all = "snake_case", deny_unknown_fields)]
pub enum MemoryCause {
    CapacityExceeded,
    ScopeMismatch,
    DuplicateKey { key: Key },
    DuplicateSource { id: u32 },
    KeyPayloadMismatch { key: Key },
    EmptySources,
    MissingSource { id: u32 },
    IneligibleSource { id: u32 },
    EmptyTimeline,
    DuplicateObservation { id: u32 },
    UnorderedTimeline,
    EmptyRecordGist,
    ConflictingObservation { id: u32 },
    EventTopicMismatch { id: u32 },
}

impl From<core::MemoryError> for MemoryCause {
    fn from(error: core::MemoryError) -> Self {
        match error {
            core::MemoryError::CapacityExceeded => Self::CapacityExceeded,
            core::MemoryError::ScopeMismatch => Self::ScopeMismatch,
            core::MemoryError::DuplicateKey(key) => Self::DuplicateKey { key: key.into() },
            core::MemoryError::DuplicateSource(id) => Self::DuplicateSource { id },
            core::MemoryError::KeyPayloadMismatch(key) => {
                Self::KeyPayloadMismatch { key: key.into() }
            }
            core::MemoryError::EmptySources => Self::EmptySources,
            core::MemoryError::MissingSource(id) => Self::MissingSource { id },
            core::MemoryError::IneligibleSource(id) => Self::IneligibleSource { id },
            core::MemoryError::EmptyTimeline => Self::EmptyTimeline,
            core::MemoryError::DuplicateObservation(id) => Self::DuplicateObservation { id },
            core::MemoryError::UnorderedTimeline => Self::UnorderedTimeline,
            core::MemoryError::EmptyRecordGist => Self::EmptyRecordGist,
            core::MemoryError::ConflictingObservation(id) => Self::ConflictingObservation { id },
            core::MemoryError::EventTopicMismatch(id) => Self::EventTopicMismatch { id },
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "code", rename_all = "snake_case", deny_unknown_fields)]
pub enum InferenceCause {
    DuplicateRuleId,
    CapacityExceeded,
    WitnessRejected,
}

impl From<core::InferenceError> for InferenceCause {
    fn from(error: core::InferenceError) -> Self {
        match error {
            core::InferenceError::DuplicateRuleId => Self::DuplicateRuleId,
            core::InferenceError::CapacityExceeded => Self::CapacityExceeded,
            core::InferenceError::WitnessRejected => Self::WitnessRejected,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum ProtocolError {
    InvalidJson {
        message: String,
        line: usize,
        column: usize,
    },
    InvalidRequest {
        message: String,
        line: usize,
        column: usize,
    },
    UnsupportedProtocolVersion {
        received: u32,
        supported: u32,
    },
    InvalidSnapshot {
        cause: MemoryCause,
    },
    BatchEvidence {
        cause: MemoryCause,
    },
    BatchAction {
        index: Index,
        cause: MemoryCause,
    },
    Inference {
        cause: InferenceCause,
    },
}

impl From<core::BatchError> for ProtocolError {
    fn from(error: core::BatchError) -> Self {
        match error {
            core::BatchError::Evidence(cause) => Self::BatchEvidence {
                cause: cause.into(),
            },
            core::BatchError::Change(index, cause) => Self::BatchAction {
                index: Index(index),
                cause: cause.into(),
            },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "snake_case", deny_unknown_fields)]
pub enum Response {
    Ok {
        protocol_version: u32,
        result: OperationResult,
    },
    Error {
        protocol_version: u32,
        error: ProtocolError,
    },
}
