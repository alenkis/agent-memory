use agent_memory::{
    EventStatus, Fact, GroundRule, InferenceResult, MemoryChange, MemoryKey, MemoryState,
    Observation, Payload, Profile, ProfileKey, RecallFilter, Record, SourceGrant, SourceMetadata,
    check_witness, current_status, infer, recall, recall_filtered, remember, validate_snapshot,
};

fn main() {
    let key = ProfileKey {
        subject: 1,
        predicate: 1,
    };
    let evidence = vec![SourceMetadata {
        id: 1,
        scope: 1,
        grant: SourceGrant::OwnScope,
    }];
    let state = validate_snapshot(
        MemoryState {
            scope: 1,
            entries: Vec::new(),
        },
        1,
        &evidence,
        16,
    )
    .expect("empty snapshot is valid");
    let state = remember(
        state,
        &vec![
            MemoryChange::UpsertProfile(
                key,
                Profile {
                    value: 42,
                    sources: vec![1],
                },
            ),
            MemoryChange::ObserveEvent(
                1,
                7,
                Observation {
                    id: 1,
                    source_order: 1,
                    status: EventStatus::Open,
                    description: b"Review the implementation".to_vec(),
                    sources: vec![1],
                },
            ),
            MemoryChange::UpsertRecord(
                1,
                Record {
                    gist: b"Discussion of the implementation plan".to_vec(),
                    keywords: vec![7],
                    sources: vec![1],
                },
            ),
        ],
        &evidence,
    )
    .expect("valid batch fits in the empty snapshot");
    let value = recall(&state, MemoryKey::Profile(key)).and_then(|entry| match &entry.payload {
        Payload::Profile(profile) => Some(profile.value),
        _ => None,
    });
    let status = recall(&state, MemoryKey::Event(1)).and_then(|entry| match &entry.payload {
        Payload::Event(event) => Some(current_status(event)),
        _ => None,
    });
    println!("Profile 1: {value:?}");
    println!("Event 1: {status:?}");
    println!(
        "Recalled {} memory entries",
        recall_filtered(&state, RecallFilter::all(3)).len()
    );
    let query = Fact {
        key: ProfileKey {
            subject: 1,
            predicate: 2,
        },
        value: 42,
    };
    let rules = vec![GroundRule {
        id: 1,
        premises: vec![Fact { key, value: 42 }],
        conclusion: query,
    }];
    if let InferenceResult::Proven(witness) =
        infer(&state, &rules, query, 1).expect("valid rule catalog")
    {
        println!(
            "Derived a checked consequence: {}",
            check_witness(&state, &rules, query, &witness)
        );
    }
}
