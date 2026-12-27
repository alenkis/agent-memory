use agent_memory::{
    BatchError, Event, EventStatus, KindFilter, MemoryChange, MemoryError, MemoryKey, MemoryState,
    Observation, Payload, Profile, ProfileKey, RecallFilter, Record, SourceGrant, SourceMetadata,
    SymbolFilter, TimeFilter, ValidatedState, apply, current_observation, current_status, forget,
    recall, recall_filtered, remember, validate_snapshot,
};

const SCOPE: u32 = 1;
const PROFILE: ProfileKey = ProfileKey {
    subject: 10,
    predicate: 20,
};

fn evidence(id: u32) -> SourceMetadata {
    SourceMetadata {
        id,
        scope: SCOPE,
        grant: SourceGrant::OwnScope,
    }
}

fn empty(limit: usize) -> ValidatedState {
    validate_snapshot(
        MemoryState {
            scope: SCOPE,
            entries: Vec::new(),
        },
        SCOPE,
        &vec![],
        limit,
    )
    .unwrap()
}

fn observation(id: u32, order: u64, status: EventStatus, source: u32) -> Observation {
    Observation {
        id,
        source_order: order,
        status,
        description: format!("Observation {id}").into_bytes(),
        sources: vec![source],
    }
}

fn event(state: &ValidatedState, id: u32) -> &Event {
    let entry = recall(state, MemoryKey::Event(id)).unwrap();
    let Payload::Event(event) = &entry.payload else {
        panic!("expected an event")
    };
    event
}

fn record(text: &str, keyword: u32, source: u32) -> Record {
    Record {
        gist: text.as_bytes().to_vec(),
        keywords: vec![keyword],
        sources: vec![source],
    }
}

#[test]
fn event_observations_merge_by_chronology_and_replay_identically() {
    let later = observation(4, 20, EventStatus::Resolved, 2);
    let older = observation(1, 5, EventStatus::Open, 1);
    let tied_older = observation(3, 20, EventStatus::Open, 3);
    let note = observation(5, 21, EventStatus::Unspecified, 4);
    let state = remember(
        empty(2),
        &vec![MemoryChange::ObserveEvent(1, 50, later.clone())],
        &vec![evidence(2)],
    )
    .unwrap();
    let changes = vec![
        MemoryChange::ObserveEvent(1, 50, note.clone()),
        MemoryChange::ObserveEvent(1, 50, older.clone()),
        MemoryChange::ObserveEvent(1, 50, tied_older.clone()),
        MemoryChange::ObserveEvent(2, 50, observation(1, 6, EventStatus::Open, 1)),
    ];
    let delta = vec![evidence(1), evidence(3), evidence(4)];
    let state = apply(state, &changes, &delta).unwrap();
    assert_eq!(
        event(&state, 1).observations,
        vec![older, tied_older, later.clone(), note.clone()]
    );
    assert_eq!(current_observation(event(&state, 1)), Some(&note));
    assert_eq!(current_status(event(&state, 1)), EventStatus::Resolved);
    assert_eq!(current_status(event(&state, 2)), EventStatus::Open);
    assert_eq!(apply(state.clone(), &changes, &delta).unwrap(), state);

    let reopened = observation(6, 22, EventStatus::Open, 5);
    let state = remember(
        state,
        &vec![MemoryChange::ObserveEvent(1, 50, reopened)],
        &vec![evidence(5)],
    )
    .unwrap();
    assert_eq!(current_status(event(&state, 1)), EventStatus::Open);
    let restored = validate_snapshot(
        state.into_snapshot(),
        SCOPE,
        &(1..=5).map(evidence).collect(),
        2,
    )
    .unwrap();
    assert_eq!(event(&restored, 1).observations.len(), 5);
}

#[test]
fn invalid_observations_reject_entire_batch_at_exact_index() {
    let obs = observation(1, 10, EventStatus::Open, 1);
    let state = apply(
        empty(4),
        &vec![MemoryChange::ObserveEvent(1, 50, obs.clone())],
        &vec![evidence(1)],
    )
    .unwrap();
    let entry = MemoryChange::UpsertRecord(3, record("new record", 50, 2));
    let mut conflicting = obs.clone();
    conflicting.description.push(b'!');
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                entry.clone(),
                MemoryChange::ObserveEvent(1, 50, conflicting)
            ],
            &vec![evidence(1), evidence(2)]
        ),
        Err(BatchError::Change(
            1,
            MemoryError::ConflictingObservation(1)
        ))
    );
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                entry.clone(),
                MemoryChange::ObserveEvent(1, 51, obs.clone())
            ],
            &vec![evidence(1), evidence(2)]
        ),
        Err(BatchError::Change(1, MemoryError::EventTopicMismatch(1)))
    );
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                entry.clone(),
                MemoryChange::ObserveEvent(1, 50, observation(2, 20, EventStatus::Resolved, 99))
            ],
            &vec![evidence(2)]
        ),
        Err(BatchError::Change(1, MemoryError::MissingSource(99)))
    );
    let bad_source = SourceMetadata {
        id: 9,
        scope: 2,
        grant: SourceGrant::OwnScope,
    };
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                entry,
                MemoryChange::ObserveEvent(1, 50, observation(2, 20, EventStatus::Resolved, 9))
            ],
            &vec![evidence(2), bad_source]
        ),
        Err(BatchError::Change(1, MemoryError::IneligibleSource(9)))
    );
    assert_eq!(recall(&state, MemoryKey::Record(3)), None);
    assert_eq!(event(&state, 1).observations, vec![obs]);
    assert_eq!(
        apply(state.clone(), &vec![], &vec![evidence(1), evidence(1)]),
        Err(BatchError::Evidence(MemoryError::DuplicateSource(1)))
    );
    assert_eq!(apply(state.clone(), &vec![], &vec![]), Ok(state));
}

#[test]
fn record_corrections_and_forgetting_are_explicit_and_ordered() {
    let profile = Profile {
        value: 1,
        sources: vec![1],
    };
    let old_record = record("old details", 40, 1);
    let initial = vec![
        MemoryChange::UpsertProfile(PROFILE, profile),
        MemoryChange::UpsertRecord(1, old_record),
        MemoryChange::ObserveEvent(1, 40, observation(1, 10, EventStatus::Open, 1)),
    ];
    let state = apply(empty(3), &initial, &vec![evidence(1)]).unwrap();
    let corrected = record("corrected — 東京", 50, 2);
    let changes = vec![
        MemoryChange::UpsertRecord(1, corrected.clone()),
        MemoryChange::Forget(MemoryKey::Profile(PROFILE)),
        MemoryChange::UpsertRecord(2, record("new", 50, 2)),
        MemoryChange::Forget(MemoryKey::Record(999)),
    ];
    let state = apply(state, &changes, &vec![evidence(2)]).unwrap();
    assert_eq!(
        state
            .snapshot()
            .entries
            .iter()
            .map(|e| e.key)
            .collect::<Vec<_>>(),
        vec![
            MemoryKey::Record(1),
            MemoryKey::Event(1),
            MemoryKey::Record(2)
        ]
    );
    assert_eq!(
        recall(&state, MemoryKey::Record(1)).unwrap().payload,
        Payload::Record(corrected)
    );
    assert_eq!(current_status(event(&state, 1)), EventStatus::Open);
    assert_eq!(forget(state.clone(), MemoryKey::Profile(PROFILE)), state);
    let forgotten = forget(state, MemoryKey::Event(1));
    assert_eq!(recall(&forgotten, MemoryKey::Event(1)), None);
    assert!(recall(&forgotten, MemoryKey::Record(1)).is_some());
}

#[test]
fn invalid_record_and_capacity_failures_are_atomic() {
    let state = empty(1);
    let add = MemoryChange::UpsertRecord(1, record("one", 50, 1));
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                add.clone(),
                MemoryChange::UpsertRecord(2, record("two", 50, 1))
            ],
            &vec![evidence(1)]
        ),
        Err(BatchError::Change(1, MemoryError::CapacityExceeded))
    );
    assert_eq!(
        apply(
            state.clone(),
            &vec![
                add.clone(),
                MemoryChange::UpsertRecord(1, record("", 50, 1))
            ],
            &vec![evidence(1)]
        ),
        Err(BatchError::Change(1, MemoryError::EmptyRecordGist))
    );
    assert!(state.snapshot().entries.is_empty());
    let state = apply(
        state,
        &vec![
            add,
            MemoryChange::Forget(MemoryKey::Record(1)),
            MemoryChange::UpsertRecord(2, record("two", 50, 1)),
        ],
        &vec![evidence(1)],
    )
    .unwrap();
    assert_eq!(state.snapshot().entries[0].key, MemoryKey::Record(2));
}

#[test]
fn filtered_recall_is_conjunctive_limited_and_stable() {
    let state = apply(
        empty(10),
        &vec![
            MemoryChange::UpsertProfile(
                PROFILE,
                Profile {
                    value: 30,
                    sources: vec![1],
                },
            ),
            MemoryChange::ObserveEvent(1, 50, observation(1, 5, EventStatus::Open, 1)),
            MemoryChange::UpsertRecord(1, record("details", 50, 1)),
            MemoryChange::ObserveEvent(2, 50, observation(1, 10, EventStatus::Open, 1)),
            MemoryChange::ObserveEvent(1, 50, observation(2, 20, EventStatus::Resolved, 1)),
            MemoryChange::UpsertRecord(2, record("other", 90, 1)),
        ],
        &vec![evidence(1)],
    )
    .unwrap();
    let keys = |query| {
        recall_filtered(&state, query)
            .iter()
            .map(|e| e.key)
            .collect::<Vec<_>>()
    };
    assert_eq!(keys(RecallFilter::all(0)), vec![]);
    assert_eq!(
        keys(RecallFilter::all(2)),
        vec![MemoryKey::Profile(PROFILE), MemoryKey::Event(1)]
    );
    assert_eq!(
        keys(RecallFilter {
            subject: SymbolFilter::Exact(10),
            predicate: SymbolFilter::Exact(20),
            ..RecallFilter::all(10)
        }),
        vec![MemoryKey::Profile(PROFILE)]
    );
    assert_eq!(
        keys(RecallFilter {
            kind: KindFilter::Event,
            topic: SymbolFilter::Exact(50),
            time: TimeFilter::Between(5, 10),
            ..RecallFilter::all(10)
        }),
        vec![MemoryKey::Event(1), MemoryKey::Event(2)]
    );
    assert_eq!(
        keys(RecallFilter {
            time: TimeFilter::Between(20, 20),
            ..RecallFilter::all(10)
        }),
        vec![MemoryKey::Event(1)]
    );
    assert_eq!(
        keys(RecallFilter {
            time: TimeFilter::Between(20, 10),
            ..RecallFilter::all(10)
        }),
        vec![]
    );
    assert_eq!(
        keys(RecallFilter {
            keyword: SymbolFilter::Exact(50),
            ..RecallFilter::all(10)
        }),
        vec![MemoryKey::Record(1)]
    );
    assert_eq!(
        keys(RecallFilter {
            kind: KindFilter::Record,
            subject: SymbolFilter::Exact(10),
            ..RecallFilter::all(10)
        }),
        vec![]
    );
}
