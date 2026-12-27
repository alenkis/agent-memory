use agent_memory::{
    Event, EventStatus, MemoryEntry, MemoryError, MemoryKey, MemoryState, Observation, Payload,
    Profile, ProfileKey, Record, SourceGrant, SourceMetadata, ValidatedState, recall, upsert,
    validate_snapshot,
};

const CLIENT: u32 = 100;
const CHAT: u32 = 200;
const OTHER_CHAT: u32 = 300;
const FORMAT: ProfileKey = ProfileKey {
    subject: 1,
    predicate: 2,
};

fn own(id: u32) -> SourceMetadata {
    SourceMetadata {
        id,
        scope: CLIENT,
        grant: SourceGrant::OwnScope,
    }
}

fn chat(id: u32) -> SourceMetadata {
    SourceMetadata {
        id,
        scope: CHAT,
        grant: SourceGrant::AdditionalScope(CLIENT),
    }
}

fn observation(id: u32, order: u64, status: EventStatus, source: u32, text: &str) -> Observation {
    Observation {
        id,
        source_order: order,
        status,
        description: text.as_bytes().to_vec(),
        sources: vec![source],
    }
}

// A replay fixture for a user who sets a preference, opens two related tasks,
// discusses a detailed design, and later resolves one task and corrects the preference.
fn conversation() -> (MemoryState, Vec<SourceMetadata>) {
    let state = MemoryState {
        scope: CLIENT,
        entries: vec![
            MemoryEntry {
                key: MemoryKey::Profile(FORMAT),
                payload: Payload::Profile(Profile {
                    value: 3,
                    sources: vec![1],
                }),
            },
            MemoryEntry {
                key: MemoryKey::Event(5),
                payload: Payload::Event(Event {
                    topic: 50,
                    observations: vec![
                        observation(1, 10, EventStatus::Open, 2, "Review design"),
                        observation(2, 20, EventStatus::Resolved, 4, "Review approved"),
                    ],
                }),
            },
            MemoryEntry {
                key: MemoryKey::Event(6),
                payload: Payload::Event(Event {
                    topic: 50,
                    observations: vec![observation(1, 11, EventStatus::Open, 2, "Write tests")],
                }),
            },
            MemoryEntry {
                key: MemoryKey::Record(5),
                payload: Payload::Record(Record {
                    gist: "Design details: café, 東京, 🚀".as_bytes().to_vec(),
                    keywords: vec![50],
                    sources: vec![2, 3],
                }),
            },
        ],
    };
    (state, vec![chat(3), own(1), chat(2), chat(4)])
}

fn check(
    state: MemoryState,
    evidence: &Vec<SourceMetadata>,
) -> Result<ValidatedState, MemoryError> {
    validate_snapshot(state, CLIENT, evidence, 10)
}

#[test]
fn accepts_all_kinds_and_attested_cross_chat_evidence() {
    let (raw, evidence) = conversation();
    let state = check(raw.clone(), &evidence).unwrap();
    assert_eq!(state.snapshot(), &raw);
    assert_eq!(recall(&state, MemoryKey::Event(5)), Some(&raw.entries[1]));
    assert_eq!(recall(&state, MemoryKey::Record(5)), Some(&raw.entries[3]));

    let updated = upsert(
        state,
        FORMAT,
        Profile {
            value: 4,
            sources: vec![5],
        },
        &vec![chat(5)],
    )
    .unwrap();
    assert_eq!(&updated.snapshot().entries[1..], &raw.entries[1..]);
    let mut complete = evidence;
    complete.push(chat(5));
    assert!(check(updated.into_snapshot(), &complete).is_ok());
}

#[test]
fn rejects_wrong_scope_duplicate_keys_and_mismatched_payloads() {
    let (raw, evidence) = conversation();
    assert_eq!(
        validate_snapshot(raw.clone(), OTHER_CHAT, &evidence, 10),
        Err(MemoryError::ScopeMismatch)
    );
    let mut duplicate = raw.clone();
    duplicate.entries.push(MemoryEntry {
        key: MemoryKey::Profile(FORMAT),
        payload: Payload::Profile(Profile {
            value: 99,
            sources: vec![1],
        }),
    });
    assert_eq!(
        check(duplicate, &evidence),
        Err(MemoryError::DuplicateKey(MemoryKey::Profile(FORMAT)))
    );

    let mut mismatched = raw;
    mismatched.entries[0].key = MemoryKey::Record(99);
    assert_eq!(
        check(mismatched, &evidence),
        Err(MemoryError::KeyPayloadMismatch(MemoryKey::Record(99)))
    );
}

#[test]
fn rejects_missing_ineligible_empty_and_ambiguous_sources() {
    let (raw, evidence) = conversation();
    let mut duplicate = evidence.clone();
    duplicate.push(own(3));
    assert_eq!(
        check(raw.clone(), &duplicate),
        Err(MemoryError::DuplicateSource(3))
    );
    let mut repeated = evidence.clone();
    repeated.push(evidence[0]);
    assert_eq!(
        check(raw.clone(), &repeated),
        Err(MemoryError::DuplicateSource(3))
    );
    let mut missing = evidence.clone();
    missing.retain(|source| source.id != 3);
    assert_eq!(
        check(raw.clone(), &missing),
        Err(MemoryError::MissingSource(3))
    );
    let mut ineligible = evidence.clone();
    ineligible[0] = SourceMetadata {
        id: 3,
        scope: OTHER_CHAT,
        grant: SourceGrant::OwnScope,
    };
    assert_eq!(
        check(raw.clone(), &ineligible),
        Err(MemoryError::IneligibleSource(3))
    );
    let mut empty = raw.clone();
    if let Payload::Profile(profile) = &mut empty.entries[0].payload {
        profile.sources.clear();
    }
    assert_eq!(check(empty, &evidence), Err(MemoryError::EmptySources));
    let valid = check(raw, &evidence).unwrap();
    assert_eq!(
        upsert(
            valid.clone(),
            FORMAT,
            Profile {
                value: 4,
                sources: vec![3]
            },
            &duplicate
        ),
        Err(MemoryError::DuplicateSource(3)),
    );
    assert_eq!(
        upsert(
            valid.clone(),
            FORMAT,
            Profile {
                value: 4,
                sources: Vec::new()
            },
            &evidence
        ),
        Err(MemoryError::EmptySources),
    );
    assert_eq!(
        upsert(
            valid,
            FORMAT,
            Profile {
                value: 4,
                sources: vec![3]
            },
            &ineligible
        ),
        Err(MemoryError::IneligibleSource(3))
    );
}

#[test]
fn validates_timeline_order_identity_and_record_gist() {
    let (raw, evidence) = conversation();
    let mut out_of_order = raw.clone();
    if let Payload::Event(event) = &mut out_of_order.entries[1].payload {
        event.observations.swap(0, 1);
    }
    assert_eq!(
        check(out_of_order, &evidence),
        Err(MemoryError::UnorderedTimeline)
    );
    let mut duplicate = raw.clone();
    if let Payload::Event(event) = &mut duplicate.entries[1].payload {
        event.observations[1].id = event.observations[0].id;
    }
    assert_eq!(
        check(duplicate, &evidence),
        Err(MemoryError::DuplicateObservation(1))
    );
    let mut tied = raw.clone();
    if let Payload::Event(event) = &mut tied.entries[1].payload {
        event.observations[1].source_order = event.observations[0].source_order;
    }
    assert!(check(tied, &evidence).is_ok());
    let mut empty = raw.clone();
    if let Payload::Event(event) = &mut empty.entries[1].payload {
        event.observations.clear();
    }
    assert_eq!(check(empty, &evidence), Err(MemoryError::EmptyTimeline));
    let mut empty_gist = raw;
    if let Payload::Record(record) = &mut empty_gist.entries[3].payload {
        record.gist.clear();
    }
    assert_eq!(
        check(empty_gist, &evidence),
        Err(MemoryError::EmptyRecordGist)
    );
}
