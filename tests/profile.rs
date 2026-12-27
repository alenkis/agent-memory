use agent_memory::{
    MemoryEntry, MemoryError, MemoryKey, MemoryState, Payload, Profile, ProfileKey, SourceGrant,
    SourceMetadata, recall, upsert, validate_snapshot,
};

const SCOPE: u32 = 7;
const FORMAT: ProfileKey = ProfileKey {
    subject: 10,
    predicate: 20,
};
const LANGUAGE: ProfileKey = ProfileKey {
    subject: 10,
    predicate: 21,
};

fn profile(value: u32, source: u32) -> Profile {
    Profile {
        value,
        sources: vec![source],
    }
}

fn entry(key: ProfileKey, profile: Profile) -> MemoryEntry {
    MemoryEntry {
        key: MemoryKey::Profile(key),
        payload: Payload::Profile(profile),
    }
}

fn source(id: u32) -> SourceMetadata {
    SourceMetadata {
        id,
        scope: SCOPE,
        grant: SourceGrant::OwnScope,
    }
}

#[test]
fn inserts_corrects_and_recalls_canonical_profile_slots() {
    let evidence = vec![source(1), source(2)];
    let state = validate_snapshot(
        MemoryState {
            scope: SCOPE,
            entries: Vec::new(),
        },
        SCOPE,
        &evidence,
        2,
    )
    .unwrap();
    assert_eq!(recall(&state, MemoryKey::Profile(FORMAT)), None);

    let state = upsert(state, FORMAT, profile(20, 1), &evidence).unwrap();
    let state = upsert(state, LANGUAGE, profile(30, 2), &evidence).unwrap();
    let correction = profile(40, 3);
    let delta = vec![source(3)];
    let state = upsert(state, FORMAT, correction.clone(), &delta).unwrap();
    assert_eq!(state.snapshot().scope, SCOPE);
    assert_eq!(
        state.snapshot().entries,
        vec![
            entry(FORMAT, correction.clone()),
            entry(LANGUAGE, profile(30, 2))
        ]
    );
    assert_eq!(
        recall(&state, MemoryKey::Profile(FORMAT)),
        Some(&entry(FORMAT, correction.clone()))
    );
    assert_eq!(recall(&state, MemoryKey::Record(10)), None);

    let retried = upsert(state.clone(), FORMAT, correction, &delta).unwrap();
    assert_eq!(retried, state);

    // Restoring from storage requires complete authoritative metadata, not just the write delta.
    assert_eq!(
        validate_snapshot(state.snapshot().clone(), SCOPE, &delta, 2),
        Err(MemoryError::MissingSource(2)),
    );
    let restored = validate_snapshot(state.into_snapshot(), SCOPE, &vec![source(2), source(3)], 2);
    assert!(restored.is_ok());
}

#[test]
fn capacity_and_provenance_errors_expose_no_updated_snapshot() {
    let evidence = vec![source(1)];
    let state = validate_snapshot(
        MemoryState {
            scope: SCOPE,
            entries: vec![entry(FORMAT, profile(20, 1))],
        },
        SCOPE,
        &evidence,
        1,
    )
    .unwrap();
    assert_eq!(
        upsert(state.clone(), LANGUAGE, profile(30, 1), &evidence),
        Err(MemoryError::CapacityExceeded),
    );
    assert_eq!(
        upsert(state.clone(), FORMAT, profile(40, 9), &evidence),
        Err(MemoryError::MissingSource(9)),
    );
    assert_eq!(
        recall(&state, MemoryKey::Profile(FORMAT)),
        Some(&entry(FORMAT, profile(20, 1)))
    );
    assert_eq!(
        validate_snapshot(state.into_snapshot(), SCOPE, &evidence, 0),
        Err(MemoryError::CapacityExceeded),
    );
}

#[test]
fn subject_and_predicate_both_participate_in_profile_identity() {
    let evidence = vec![source(1)];
    let state = validate_snapshot(
        MemoryState {
            scope: SCOPE,
            entries: Vec::new(),
        },
        SCOPE,
        &evidence,
        3,
    )
    .unwrap();
    let another_subject = ProfileKey {
        subject: 11,
        predicate: FORMAT.predicate,
    };
    let state = upsert(state, FORMAT, profile(20, 1), &evidence).unwrap();
    let state = upsert(state, another_subject, profile(30, 1), &evidence).unwrap();
    let state = upsert(state, LANGUAGE, profile(40, 1), &evidence).unwrap();
    assert_eq!(state.snapshot().entries.len(), 3);
    assert_eq!(
        recall(&state, MemoryKey::Profile(FORMAT)),
        Some(&entry(FORMAT, profile(20, 1)))
    );
    assert_eq!(
        recall(&state, MemoryKey::Profile(another_subject)),
        Some(&entry(another_subject, profile(30, 1)))
    );
    assert_eq!(
        recall(&state, MemoryKey::Profile(LANGUAGE)),
        Some(&entry(LANGUAGE, profile(40, 1)))
    );
}
