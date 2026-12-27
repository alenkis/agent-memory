//! Deterministic memory operations over caller-authorized snapshots.

/// Stable application identifiers. Scope and source IDs must be globally unambiguous.
pub type Symbol = u32;
pub type Scope = u32;
pub type SourceId = u32;

/// All profile predicates are single-valued in the initial model.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProfileKey {
    pub subject: Symbol,
    pub predicate: Symbol,
}

/// Kind is part of identity. Profile keys are derived from subject and predicate.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemoryKey {
    Profile(ProfileKey),
    Event(u32),
    Record(u32),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Profile {
    pub value: Symbol,
    pub sources: Vec<SourceId>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EventStatus {
    Unspecified,
    Open,
    Resolved,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Observation {
    pub id: u32,
    pub source_order: u64,
    pub status: EventStatus,
    pub description: Vec<u8>,
    pub sources: Vec<SourceId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Event {
    pub topic: Symbol,
    pub observations: Vec<Observation>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Record {
    pub gist: Vec<u8>,
    pub keywords: Vec<Symbol>,
    pub sources: Vec<SourceId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Payload {
    Profile(Profile),
    Event(Event),
    Record(Record),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MemoryEntry {
    pub key: MemoryKey,
    pub payload: Payload,
}

/// An unvalidated, portable snapshot. Scope is assigned by the trusted caller.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MemoryState {
    pub scope: Scope,
    pub entries: Vec<MemoryEntry>,
}

/// An additional scope authorized by the caller for a source.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SourceGrant {
    OwnScope,
    AdditionalScope(Scope),
}

/// Authoritative metadata for one source. `grant` is an optional,
/// explicit grant from the caller (for example, a chat's parent client scope).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SourceMetadata {
    pub id: SourceId,
    pub scope: Scope,
    pub grant: SourceGrant,
}

/// A snapshot checked against authoritative metadata and an operation capacity.
/// Callers must validate restored/untrusted snapshots and revalidate after a purge.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ValidatedState {
    state: MemoryState,
    limit: usize,
}

impl ValidatedState {
    pub fn snapshot(&self) -> &MemoryState {
        &self.state
    }

    pub fn into_snapshot(self) -> MemoryState {
        self.state
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MemoryError {
    CapacityExceeded,
    ScopeMismatch,
    DuplicateKey(MemoryKey),
    DuplicateSource(SourceId),
    KeyPayloadMismatch(MemoryKey),
    EmptySources,
    MissingSource(SourceId),
    IneligibleSource(SourceId),
    EmptyTimeline,
    DuplicateObservation(u32),
    UnorderedTimeline,
    EmptyRecordGist,
    ConflictingObservation(u32),
    EventTopicMismatch(u32),
}

fn find_index(entries: &Vec<MemoryEntry>, key: MemoryKey) -> Option<usize> {
    let mut index = 0;
    while index < entries.len() {
        if entries[index].key == key {
            return Some(index);
        }
        index += 1;
    }
    None
}

fn find_source_index(evidence: &Vec<SourceMetadata>, id: SourceId) -> Option<usize> {
    let mut index = 0;
    while index < evidence.len() {
        if evidence[index].id == id {
            return Some(index);
        }
        index += 1;
    }
    None
}

fn find_observation_index(observations: &Vec<Observation>, id: u32) -> Option<usize> {
    let mut index = 0;
    while index < observations.len() {
        if observations[index].id == id {
            return Some(index);
        }
        index += 1;
    }
    None
}

fn validate_evidence(evidence: &Vec<SourceMetadata>) -> Result<(), MemoryError> {
    let mut index = 0;
    while index < evidence.len() {
        let id = evidence[index].id;
        match find_source_index(evidence, id) {
            Some(first) if first == index => {}
            _ => return Err(MemoryError::DuplicateSource(id)),
        }
        index += 1;
    }
    Ok(())
}

fn source_eligible(source: SourceMetadata, scope: Scope) -> bool {
    if source.scope == scope {
        return true;
    }
    match source.grant {
        SourceGrant::AdditionalScope(eligible) => eligible == scope,
        SourceGrant::OwnScope => false,
    }
}

fn validate_sources(
    sources: &Vec<SourceId>,
    scope: Scope,
    evidence: &Vec<SourceMetadata>,
) -> Result<(), MemoryError> {
    if sources.is_empty() {
        return Err(MemoryError::EmptySources);
    }
    let mut index = 0;
    while index < sources.len() {
        let id = sources[index];
        match find_source_index(evidence, id) {
            Some(source_index) => {
                if !source_eligible(evidence[source_index], scope) {
                    return Err(MemoryError::IneligibleSource(id));
                }
            }
            None => return Err(MemoryError::MissingSource(id)),
        }
        index += 1;
    }
    Ok(())
}

fn ordered_before(previous: &Observation, next: &Observation) -> bool {
    if previous.source_order == next.source_order {
        previous.id < next.id
    } else {
        previous.source_order < next.source_order
    }
}

fn ordered_at(observations: &Vec<Observation>, index: usize) -> bool {
    if index == 0 {
        return true;
    }
    ordered_before(&observations[index - 1], &observations[index])
}

fn validate_event(
    event: &Event,
    scope: Scope,
    evidence: &Vec<SourceMetadata>,
) -> Result<(), MemoryError> {
    if event.observations.is_empty() {
        return Err(MemoryError::EmptyTimeline);
    }
    let mut index = 0;
    while index < event.observations.len() {
        let observation = &event.observations[index];
        match find_observation_index(&event.observations, observation.id) {
            Some(first) if first == index => {}
            _ => return Err(MemoryError::DuplicateObservation(observation.id)),
        }
        if !ordered_at(&event.observations, index) {
            return Err(MemoryError::UnorderedTimeline);
        }
        if let Err(error) = validate_sources(&observation.sources, scope, evidence) {
            return Err(error);
        }
        index += 1;
    }
    Ok(())
}

fn validate_entry(
    entry: &MemoryEntry,
    scope: Scope,
    evidence: &Vec<SourceMetadata>,
) -> Result<(), MemoryError> {
    match (&entry.key, &entry.payload) {
        (MemoryKey::Profile(_), Payload::Profile(profile)) => {
            validate_sources(&profile.sources, scope, evidence)
        }
        (MemoryKey::Event(_), Payload::Event(event)) => validate_event(event, scope, evidence),
        (MemoryKey::Record(_), Payload::Record(record)) => {
            if record.gist.is_empty() {
                return Err(MemoryError::EmptyRecordGist);
            }
            validate_sources(&record.sources, scope, evidence)
        }
        _ => Err(MemoryError::KeyPayloadMismatch(entry.key)),
    }
}

fn validate_entries(
    state: &MemoryState,
    evidence: &Vec<SourceMetadata>,
) -> Result<(), MemoryError> {
    let mut index = 0;
    while index < state.entries.len() {
        let entry = &state.entries[index];
        match find_index(&state.entries, entry.key) {
            Some(first) if first == index => {}
            _ => return Err(MemoryError::DuplicateKey(entry.key)),
        }
        if let Err(error) = validate_entry(entry, state.scope, evidence) {
            return Err(error);
        }
        index += 1;
    }
    Ok(())
}

/// Validate a complete imported snapshot against the expected authorized scope
/// and complete source metadata. Evidence must have unique IDs, even if duplicate
/// rows would be identical. A source is eligible if its own scope matches or the
/// trusted caller explicitly grants eligibility to the expected scope.
pub fn validate_snapshot(
    state: MemoryState,
    expected_scope: Scope,
    evidence: &Vec<SourceMetadata>,
    limit: usize,
) -> Result<ValidatedState, MemoryError> {
    if state.scope != expected_scope {
        return Err(MemoryError::ScopeMismatch);
    }
    if state.entries.len() > limit {
        return Err(MemoryError::CapacityExceeded);
    }
    if let Err(error) = validate_evidence(evidence) {
        return Err(error);
    }
    if let Err(error) = validate_entries(&state, evidence) {
        return Err(error);
    }
    Ok(ValidatedState { state, limit })
}

/// Exact lookup against a validated snapshot.
pub fn recall(state: &ValidatedState, key: MemoryKey) -> Option<&MemoryEntry> {
    match find_index(&state.state.entries, key) {
        Some(index) => Some(&state.state.entries[index]),
        None => None,
    }
}

/// The common replace-or-append primitive. Higher-level operations are responsible
/// for enforcing the change's kind and evidence contract before calling this.
fn upsert_entry(
    mut state: MemoryState,
    entry: MemoryEntry,
    limit: usize,
) -> Result<MemoryState, MemoryError> {
    if state.entries.len() > limit {
        return Err(MemoryError::CapacityExceeded);
    }
    match find_index(&state.entries, entry.key) {
        Some(index) => state.entries[index] = entry,
        None => {
            if state.entries.len() == limit {
                return Err(MemoryError::CapacityExceeded);
            }
            state.entries.push(entry);
        }
    }
    Ok(state)
}

/// Insert or correct a single-valued profile. Only the newly supplied profile
/// references need to appear in this request's evidence catalog. Existing entries
/// retain their validated provenance. The caller attests that source IDs and grants
/// are stable across requests, and must invalidate/revalidate on revocation.
pub fn upsert(
    state: ValidatedState,
    key: ProfileKey,
    profile: Profile,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, MemoryError> {
    if let Err(error) = validate_evidence(evidence) {
        return Err(error);
    }
    if let Err(error) = validate_sources(&profile.sources, state.state.scope, evidence) {
        return Err(error);
    }
    let entry = MemoryEntry {
        key: MemoryKey::Profile(key),
        payload: Payload::Profile(profile),
    };
    let next = match upsert_entry(state.state, entry, state.limit) {
        Ok(next) => next,
        Err(error) => return Err(error),
    };
    Ok(ValidatedState {
        state: next,
        limit: state.limit,
    })
}

/// A change explicitly identifies the memory it affects. Event updates only add
/// observations to an existing timeline; the topic cannot change implicitly.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum MemoryChange {
    UpsertProfile(ProfileKey, Profile),
    UpsertRecord(u32, Record),
    ObserveEvent(u32, Symbol, Observation),
    Forget(MemoryKey),
}

/// Catalog errors precede action execution. Action errors identify the zero-based
/// change index and its domain error, without exposing a working snapshot.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BatchError {
    Evidence(MemoryError),
    Change(usize, MemoryError),
}

/// Replace a record explicitly; a record's original history remains in the application.
fn upsert_record(
    state: ValidatedState,
    id: u32,
    record: Record,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, MemoryError> {
    let entry = MemoryEntry {
        key: MemoryKey::Record(id),
        payload: Payload::Record(record),
    };
    if let Err(error) = validate_entry(&entry, state.state.scope, evidence) {
        return Err(error);
    }
    match upsert_entry(state.state, entry, state.limit) {
        Ok(next) => Ok(ValidatedState {
            state: next,
            limit: state.limit,
        }),
        Err(error) => Err(error),
    }
}

/// Locate the first observation which is not strictly earlier than the new one.
fn observation_insert_index(observations: &Vec<Observation>, observation: &Observation) -> usize {
    let mut index = 0;
    while index < observations.len() {
        if !ordered_before(&observations[index], observation) {
            return index;
        }
        index += 1;
    }
    index
}

fn insert_observation(mut event: Event, observation: Observation) -> Result<Event, MemoryError> {
    match find_observation_index(&event.observations, observation.id) {
        Some(index) => {
            if event.observations[index] == observation {
                return Ok(event);
            }
            return Err(MemoryError::ConflictingObservation(observation.id));
        }
        None => {}
    }
    if event.observations.len().checked_add(1).is_none() {
        return Err(MemoryError::CapacityExceeded);
    }
    let index = observation_insert_index(&event.observations, &observation);
    event.observations.insert(index, observation);
    Ok(event)
}

/// Incorporate an evidenced observation while retaining the previous timeline.
fn observe_event(
    state: ValidatedState,
    id: u32,
    topic: Symbol,
    observation: Observation,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, MemoryError> {
    if let Err(error) = validate_sources(&observation.sources, state.state.scope, evidence) {
        return Err(error);
    }
    let key = MemoryKey::Event(id);
    let event = match recall(&state, key) {
        Some(entry) => match &entry.payload {
            Payload::Event(event) => {
                if event.topic != topic {
                    return Err(MemoryError::EventTopicMismatch(id));
                }
                event.clone()
            }
            _ => return Err(MemoryError::KeyPayloadMismatch(key)),
        },
        None => Event {
            topic,
            observations: Vec::new(),
        },
    };
    let event = match insert_observation(event, observation) {
        Ok(event) => event,
        Err(error) => return Err(error),
    };
    let entry = MemoryEntry {
        key,
        payload: Payload::Event(event),
    };
    match upsert_entry(state.state, entry, state.limit) {
        Ok(next) => Ok(ValidatedState {
            state: next,
            limit: state.limit,
        }),
        Err(error) => Err(error),
    }
}

/// The latest chronological observation, or `None` for an empty raw event.
pub fn current_observation(event: &Event) -> Option<&Observation> {
    if event.observations.is_empty() {
        None
    } else {
        Some(&event.observations[event.observations.len() - 1])
    }
}

/// The latest explicit status in chronology. Unspecified observations carry
/// descriptive evidence and cannot implicitly resolve or reopen a tracked item.
pub fn current_status(event: &Event) -> EventStatus {
    let mut index = event.observations.len();
    while index > 0 {
        index -= 1;
        match event.observations[index].status {
            EventStatus::Unspecified => {}
            status => return status,
        }
    }
    EventStatus::Unspecified
}

/// Explicitly remove a key, preserving snapshot order. Absent keys are no-ops.
pub fn forget(state: ValidatedState, key: MemoryKey) -> ValidatedState {
    let mut entries = Vec::new();
    let mut index = 0;
    while index < state.state.entries.len() {
        if state.state.entries[index].key != key {
            entries.push(state.state.entries[index].clone());
        }
        index += 1;
    }
    ValidatedState {
        state: MemoryState {
            scope: state.state.scope,
            entries,
        },
        limit: state.limit,
    }
}

fn apply_one(
    state: ValidatedState,
    change: MemoryChange,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, MemoryError> {
    match change {
        MemoryChange::UpsertProfile(key, profile) => upsert(state, key, profile, evidence),
        MemoryChange::UpsertRecord(id, record) => upsert_record(state, id, record, evidence),
        MemoryChange::ObserveEvent(id, topic, observation) => {
            observe_event(state, id, topic, observation, evidence)
        }
        MemoryChange::Forget(key) => Ok(forget(state, key)),
    }
}

/// Execute an ordered batch on an owned working snapshot. An action error returns
/// only its index and error. The caller keeps the previously committed snapshot.
pub fn apply(
    mut state: ValidatedState,
    changes: &Vec<MemoryChange>,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, BatchError> {
    if let Err(error) = validate_evidence(evidence) {
        return Err(BatchError::Evidence(error));
    }
    let mut index = 0;
    loop {
        if index == changes.len() {
            break Ok(state);
        }
        match apply_one(state, changes[index].clone(), evidence) {
            Ok(next) => state = next,
            Err(error) => break Err(BatchError::Change(index, error)),
        }
        index += 1;
    }
}

/// The public batch write operation.
pub fn remember(
    state: ValidatedState,
    changes: &Vec<MemoryChange>,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, BatchError> {
    apply(state, changes, evidence)
}

/// Key-kind selection for filtered recall.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KindFilter {
    Any,
    Profile,
    Event,
    Record,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SymbolFilter {
    Any,
    Exact(Symbol),
}

/// Inclusive event source-order range. A reversed range matches no observations.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimeFilter {
    Any,
    Between(u64, u64),
}

/// Filters are conjunctive. A constraint on a kind-specific field excludes other
/// kinds. Time matches any retained event observation, including old observations.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RecallFilter {
    pub kind: KindFilter,
    pub subject: SymbolFilter,
    pub predicate: SymbolFilter,
    pub topic: SymbolFilter,
    pub keyword: SymbolFilter,
    pub time: TimeFilter,
    pub limit: usize,
}

impl RecallFilter {
    pub fn all(limit: usize) -> Self {
        Self {
            kind: KindFilter::Any,
            subject: SymbolFilter::Any,
            predicate: SymbolFilter::Any,
            topic: SymbolFilter::Any,
            keyword: SymbolFilter::Any,
            time: TimeFilter::Any,
            limit,
        }
    }
}

fn symbol_matches(filter: SymbolFilter, value: Symbol) -> bool {
    match filter {
        SymbolFilter::Any => true,
        SymbolFilter::Exact(expected) => expected == value,
    }
}

fn contains_keyword(keywords: &Vec<Symbol>, filter: SymbolFilter) -> bool {
    match filter {
        SymbolFilter::Any => true,
        SymbolFilter::Exact(keyword) => {
            let mut index = 0;
            while index < keywords.len() {
                if keywords[index] == keyword {
                    return true;
                }
                index += 1;
            }
            false
        }
    }
}

fn time_matches(observations: &Vec<Observation>, filter: TimeFilter) -> bool {
    match filter {
        TimeFilter::Any => true,
        TimeFilter::Between(start, end) => {
            let mut index = 0;
            while index < observations.len() {
                let order = observations[index].source_order;
                if start <= order && order <= end {
                    return true;
                }
                index += 1;
            }
            false
        }
    }
}

fn entry_matches(entry: &MemoryEntry, query: RecallFilter) -> bool {
    match (&entry.key, &entry.payload) {
        (MemoryKey::Profile(key), Payload::Profile(_)) => {
            matches!(query.kind, KindFilter::Any | KindFilter::Profile)
                && matches!(query.topic, SymbolFilter::Any)
                && matches!(query.keyword, SymbolFilter::Any)
                && matches!(query.time, TimeFilter::Any)
                && symbol_matches(query.subject, key.subject)
                && symbol_matches(query.predicate, key.predicate)
        }
        (MemoryKey::Event(_), Payload::Event(event)) => {
            matches!(query.kind, KindFilter::Any | KindFilter::Event)
                && matches!(query.subject, SymbolFilter::Any)
                && matches!(query.predicate, SymbolFilter::Any)
                && matches!(query.keyword, SymbolFilter::Any)
                && symbol_matches(query.topic, event.topic)
                && time_matches(&event.observations, query.time)
        }
        (MemoryKey::Record(_), Payload::Record(record)) => {
            matches!(query.kind, KindFilter::Any | KindFilter::Record)
                && matches!(query.subject, SymbolFilter::Any)
                && matches!(query.predicate, SymbolFilter::Any)
                && matches!(query.topic, SymbolFilter::Any)
                && matches!(query.time, TimeFilter::Any)
                && contains_keyword(&record.keywords, query.keyword)
        }
        _ => false,
    }
}

/// Deterministic, bounded results from one snapshot, in stable snapshot order.
pub fn recall_filtered(state: &ValidatedState, query: RecallFilter) -> Vec<&MemoryEntry> {
    let mut results = Vec::new();
    let mut index = 0;
    while index < state.state.entries.len() && results.len() < query.limit {
        if entry_matches(&state.state.entries[index], query) {
            results.push(&state.state.entries[index]);
        }
        index += 1;
    }
    results
}

mod inference;
pub use inference::{
    Fact, GroundRule, InferenceError, InferenceResult, ProofStep, ProofWitness, StepReason,
    check_witness, infer,
};
