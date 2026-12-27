use agent_memory as core;
use memory_cli::{handle, handle_json, wire::*};
use serde_json::{Value, json};
use std::{
    io::Write,
    process::{Command, Stdio},
    sync::OnceLock,
};

const SCOPE: u32 = 10;
const CAPACITY: u32 = 16;
const FORMAT: core::ProfileKey = core::ProfileKey {
    subject: 1,
    predicate: 2,
};
const LANGUAGE: core::ProfileKey = core::ProfileKey {
    subject: 1,
    predicate: 3,
};

fn schema() -> &'static jsonschema::Validator {
    static SCHEMA: OnceLock<jsonschema::Validator> = OnceLock::new();
    SCHEMA.get_or_init(|| {
        let document: Value =
            serde_json::from_str(include_str!("../../../protocol/v1/schema.json")).unwrap();
        jsonschema::validator_for(&document).expect("published protocol schema must be valid")
    })
}

fn assert_conforms(value: &Value) {
    if !schema().is_valid(value) {
        let errors: Vec<String> = schema()
            .iter_errors(value)
            .map(|error| error.to_string())
            .collect();
        panic!("protocol schema mismatch: {errors:?}\n{value}");
    }
}

/// Each exchange uses a newly started executable and closes its stdin.
fn exchange_bytes(input: &[u8]) -> Response {
    let mut child = Command::new(env!("CARGO_BIN_EXE_memory-cli"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input).unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success(), "{:?}", output);
    assert!(output.stderr.is_empty(), "{:?}", output);
    assert_eq!(output.stdout.last(), Some(&b'\n'));
    assert_eq!(
        output.stdout.iter().filter(|byte| **byte == b'\n').count(),
        1
    );
    let value = serde_json::from_slice(&output.stdout).unwrap();
    assert_conforms(&value);
    serde_json::from_slice(&output.stdout).unwrap()
}

fn exchange(request: &Request) -> Response {
    assert_conforms(&serde_json::to_value(request).unwrap());
    let encoded = serde_json::to_vec(request).unwrap();
    let response = exchange_bytes(&encoded);
    assert_eq!(response, handle(request.clone()));
    assert_eq!(response, handle_json(&encoded));
    response
}

fn ok(result: OperationResult) -> Response {
    Response::Ok {
        protocol_version: 1,
        result,
    }
}

fn error(error: ProtocolError) -> Response {
    Response::Error {
        protocol_version: 1,
        error,
    }
}

fn request(state: Snapshot, evidence: &[core::SourceMetadata], operation: Operation) -> Request {
    Request {
        protocol_version: 1,
        expected_scope: SCOPE,
        capacity: CAPACITY,
        state,
        evidence: evidence.iter().copied().map(Into::into).collect(),
        operation,
    }
}

fn empty_state() -> core::MemoryState {
    core::MemoryState {
        scope: SCOPE,
        entries: Vec::new(),
    }
}

fn source(id: u32) -> core::SourceMetadata {
    core::SourceMetadata {
        id,
        scope: 20,
        grant: core::SourceGrant::AdditionalScope(SCOPE),
    }
}

fn profile(value: u32, source: u32) -> core::Profile {
    core::Profile {
        value,
        sources: vec![source],
    }
}

fn observation(id: u32, order: u64, status: core::EventStatus, source: u32) -> core::Observation {
    core::Observation {
        id,
        source_order: order,
        status,
        description: "進捗 🚀".as_bytes().to_vec(),
        sources: vec![source],
    }
}

fn record(gist: Vec<u8>, source: u32) -> core::Record {
    core::Record {
        gist,
        keywords: vec![50],
        sources: vec![source],
    }
}

fn snapshot_result(response: Response) -> Snapshot {
    let Response::Ok {
        protocol_version: 1,
        result: OperationResult::Snapshot { state },
    } = response
    else {
        panic!("expected version 1 snapshot, got {response:?}");
    };
    state
}

fn recall_result(response: Response) -> Vec<Entry> {
    let Response::Ok {
        protocol_version: 1,
        result: OperationResult::Recall { entries },
    } = response
    else {
        panic!("expected version 1 recall, got {response:?}");
    };
    entries
}

fn native_valid(
    state: core::MemoryState,
    evidence: &Vec<core::SourceMetadata>,
) -> core::ValidatedState {
    core::validate_snapshot(state, SCOPE, evidence, CAPACITY as usize).unwrap()
}

fn native_snapshot(state: &core::ValidatedState) -> Snapshot {
    state.snapshot().clone().into()
}

#[test]
fn native_parity_and_fresh_process_snapshot_round_trip() {
    let evidence = vec![source(1), source(2), source(3), source(4)];
    let changes = vec![
        core::MemoryChange::UpsertProfile(FORMAT, profile(20, 1)),
        core::MemoryChange::ObserveEvent(
            5,
            50,
            observation(3, u64::MAX, core::EventStatus::Resolved, 2),
        ),
        core::MemoryChange::UpsertRecord(5, record(vec![0, 255, 128, 13, 10], 3)),
    ];
    let native =
        core::remember(native_valid(empty_state(), &evidence), &changes, &evidence).unwrap();
    let req = request(
        empty_state().into(),
        &evidence,
        Operation::Remember {
            changes: changes.into_iter().map(Into::into).collect(),
        },
    );
    let persisted = snapshot_result(exchange(&req));
    assert_eq!(persisted, native_snapshot(&native));
    let persisted_json = serde_json::to_string(&persisted).unwrap();
    assert!(persisted_json.contains("18446744073709551615"));
    // No native state object or process is reused by this restore operation.
    let restored: Snapshot = serde_json::from_str(&persisted_json).unwrap();
    assert_eq!(
        exchange(&request(
            restored.clone(),
            &evidence,
            Operation::Validate {}
        )),
        ok(OperationResult::Snapshot {
            state: persisted.clone()
        })
    );

    for key in [
        core::MemoryKey::Profile(FORMAT),
        core::MemoryKey::Event(5),
        core::MemoryKey::Record(5),
        core::MemoryKey::Record(999),
    ] {
        let expected: Vec<Entry> = core::recall(&native, key)
            .into_iter()
            .cloned()
            .map(Into::into)
            .collect();
        let entries = recall_result(exchange(&request(
            restored.clone(),
            &evidence,
            Operation::Recall {
                query: RecallQuery::Exact { key: key.into() },
            },
        )));
        assert_eq!(entries, expected);
    }

    let filters = [
        Filter {
            kind: None,
            subject: None,
            predicate: None,
            topic: None,
            keyword: None,
            time: None,
            limit: 2,
        },
        Filter {
            kind: Some(Kind::Event),
            subject: None,
            predicate: None,
            topic: Some(50),
            keyword: None,
            time: Some(TimeRange {
                start: SourceOrder(u64::MAX),
                end: SourceOrder(u64::MAX),
            }),
            limit: 10,
        },
        Filter {
            kind: Some(Kind::Record),
            subject: None,
            predicate: None,
            topic: None,
            keyword: Some(50),
            time: None,
            limit: 10,
        },
        Filter {
            kind: Some(Kind::Profile),
            subject: Some(1),
            predicate: Some(2),
            topic: None,
            keyword: None,
            time: None,
            limit: 10,
        },
    ];
    for filter in filters {
        let expected: Vec<Entry> = core::recall_filtered(&native, filter.into())
            .into_iter()
            .cloned()
            .map(Into::into)
            .collect();
        assert_eq!(
            recall_result(exchange(&request(
                restored.clone(),
                &evidence,
                Operation::Recall {
                    query: RecallQuery::Filter { filter }
                }
            ))),
            expected
        );
    }

    let changes = vec![
        core::MemoryChange::UpsertProfile(FORMAT, profile(30, 4)),
        core::MemoryChange::ObserveEvent(5, 50, observation(1, 0, core::EventStatus::Open, 1)),
        core::MemoryChange::UpsertRecord(
            5,
            record("Corrected café 東京 🚀".as_bytes().to_vec(), 4),
        ),
    ];
    let native = core::remember(native, &changes, &evidence).unwrap();
    let updated = snapshot_result(exchange(&request(
        restored,
        &evidence,
        Operation::Remember {
            changes: changes.into_iter().map(Into::into).collect(),
        },
    )));
    assert_eq!(updated, native_snapshot(&native));

    let keys = vec![
        core::MemoryKey::Profile(FORMAT),
        core::MemoryKey::Record(999),
    ];
    let native = core::apply(
        native,
        &keys
            .iter()
            .copied()
            .map(core::MemoryChange::Forget)
            .collect(),
        &evidence,
    )
    .unwrap();
    let forgotten = snapshot_result(exchange(&request(
        updated,
        &evidence,
        Operation::Forget {
            keys: keys.into_iter().map(Into::into).collect(),
        },
    )));
    assert_eq!(forgotten, native_snapshot(&native));
    assert_eq!(
        exchange(&request(
            forgotten.clone(),
            &evidence,
            Operation::Validate {}
        )),
        ok(OperationResult::Snapshot { state: forgotten })
    );
}

#[test]
fn inference_and_witness_check_have_native_parity() {
    let evidence = vec![source(1), source(2)];
    let first = core::Fact {
        key: FORMAT,
        value: 50,
    };
    let second = core::Fact {
        key: LANGUAGE,
        value: 50,
    };
    let conclusion = core::Fact {
        key: core::ProfileKey {
            subject: 2,
            predicate: 4,
        },
        value: 50,
    };
    let missing = core::Fact {
        key: core::ProfileKey {
            subject: 3,
            predicate: 4,
        },
        value: 50,
    };
    let changes = vec![
        core::MemoryChange::UpsertProfile(FORMAT, profile(50, 1)),
        core::MemoryChange::UpsertProfile(LANGUAGE, profile(50, 2)),
    ];
    let state =
        core::remember(native_valid(empty_state(), &evidence), &changes, &evidence).unwrap();
    let wire_state = native_snapshot(&state);
    let rules = vec![core::GroundRule {
        id: 5,
        premises: vec![first, second],
        conclusion,
    }];
    let wire_rules: Vec<Rule> = rules.iter().cloned().map(Into::into).collect();
    for (query, budget) in [(first, 0), (conclusion, 0), (conclusion, 1), (missing, 2)] {
        let expected = core::infer(&state, &rules, query, budget).unwrap();
        assert_eq!(
            exchange(&request(
                wire_state.clone(),
                &evidence,
                Operation::Infer {
                    query: query.into(),
                    rules: wire_rules.clone(),
                    effort_limit: budget as u32
                }
            )),
            ok(OperationResult::Infer {
                outcome: expected.into()
            })
        );
    }
    let proof_response = exchange(&request(
        wire_state.clone(),
        &evidence,
        Operation::Infer {
            query: conclusion.into(),
            rules: wire_rules.clone(),
            effort_limit: 1,
        },
    ));
    let Response::Ok {
        result:
            OperationResult::Infer {
                outcome: InferenceOutcome::Proven { witness },
            },
        ..
    } = proof_response
    else {
        panic!("expected proof")
    };
    let native_witness: core::ProofWitness = witness.clone().into();
    assert!(core::check_witness(
        &state,
        &rules,
        conclusion,
        &native_witness
    ));
    let encoded = serde_json::to_value(&witness).unwrap();
    assert_eq!(encoded["steps"][2]["reason"]["premises"], json!(["0", "1"]));
    let check = request(
        wire_state.clone(),
        &evidence,
        Operation::CheckWitness {
            query: conclusion.into(),
            rules: wire_rules.clone(),
            witness: witness.clone(),
        },
    );
    assert_eq!(
        exchange(&check),
        ok(OperationResult::WitnessCheck { accepted: true })
    );
    let forgotten = snapshot_result(exchange(&request(
        wire_state,
        &evidence,
        Operation::Forget {
            keys: vec![core::MemoryKey::Profile(FORMAT).into()],
        },
    )));
    assert_eq!(
        exchange(&request(
            forgotten.clone(),
            &evidence,
            Operation::CheckWitness {
                query: conclusion.into(),
                rules: wire_rules.clone(),
                witness
            }
        )),
        ok(OperationResult::WitnessCheck { accepted: false })
    );
    assert_eq!(
        exchange(&request(
            forgotten.clone(),
            &evidence,
            Operation::Infer {
                query: conclusion.into(),
                rules: wire_rules.clone(),
                effort_limit: 2
            }
        )),
        ok(OperationResult::Infer {
            outcome: InferenceOutcome::Unknown
        })
    );
    let duplicate_rules = vec![wire_rules[0].clone(), wire_rules[0].clone()];
    assert_eq!(
        exchange(&request(
            forgotten,
            &evidence,
            Operation::Infer {
                query: conclusion.into(),
                rules: duplicate_rules,
                effort_limit: 2
            }
        )),
        error(ProtocolError::Inference {
            cause: InferenceCause::DuplicateRuleId
        })
    );
}

#[test]
fn invalid_snapshots_and_atomic_batch_errors_are_distinct() {
    let evidence = vec![source(1), source(2)];
    let initial = empty_state();
    let mut wrong_scope = request(initial.clone().into(), &evidence, Operation::Validate {});
    wrong_scope.expected_scope = 22;
    assert_eq!(
        exchange(&wrong_scope),
        error(ProtocolError::InvalidSnapshot {
            cause: MemoryCause::ScopeMismatch
        })
    );

    let wrong_payload = Snapshot {
        scope: SCOPE,
        entries: vec![Entry {
            key: Key::Event { id: 1 },
            payload: Payload::Profile(Profile {
                value: 2,
                sources: vec![1],
            }),
        }],
    };
    assert_eq!(
        exchange(&request(wrong_payload, &evidence, Operation::Validate {})),
        error(ProtocolError::InvalidSnapshot {
            cause: MemoryCause::KeyPayloadMismatch {
                key: Key::Event { id: 1 }
            }
        })
    );

    let first = core::MemoryChange::UpsertProfile(FORMAT, profile(10, 1));
    let native = core::remember(
        native_valid(initial.clone(), &evidence),
        &vec![first.clone()],
        &evidence,
    )
    .unwrap();
    let original = native_snapshot(&native);
    assert_eq!(
        exchange(&request(original.clone(), &[], Operation::Validate {})),
        error(ProtocolError::InvalidSnapshot {
            cause: MemoryCause::MissingSource { id: 1 }
        })
    );
    assert_eq!(
        exchange(&request(
            original.clone(),
            &[source(1), source(1)],
            Operation::Validate {}
        )),
        error(ProtocolError::InvalidSnapshot {
            cause: MemoryCause::DuplicateSource { id: 1 }
        })
    );

    let changes = vec![
        core::MemoryChange::UpsertProfile(FORMAT, profile(20, 2)),
        core::MemoryChange::UpsertRecord(5, record(b"invalid source".to_vec(), 99)),
    ];
    let native_error = core::remember(native.clone(), &changes, &evidence).unwrap_err();
    let rejected = exchange(&request(
        original.clone(),
        &evidence,
        Operation::Remember {
            changes: changes.into_iter().map(Into::into).collect(),
        },
    ));
    assert_eq!(rejected, error(native_error.into()));
    assert_eq!(
        serde_json::to_value(&rejected).unwrap(),
        json!({"protocol_version":1,"status":"error","error":{"type":"batch_action","index":"1","cause":{"code":"missing_source","id":99}}})
    );
    assert_eq!(
        exchange(&request(
            original.clone(),
            &evidence,
            Operation::Validate {}
        )),
        ok(OperationResult::Snapshot {
            state: original.clone()
        })
    );

    let mut ineligible = evidence.clone();
    ineligible.push(core::SourceMetadata {
        id: 3,
        scope: 30,
        grant: core::SourceGrant::OwnScope,
    });
    assert_eq!(
        exchange(&request(
            original.clone(),
            &ineligible,
            Operation::Remember {
                changes: vec![core::MemoryChange::UpsertProfile(FORMAT, profile(20, 3)).into()]
            }
        )),
        error(ProtocolError::BatchAction {
            index: Index(0),
            cause: MemoryCause::IneligibleSource { id: 3 }
        })
    );
    let mut full = request(
        original,
        &evidence,
        Operation::Remember {
            changes: vec![core::MemoryChange::UpsertProfile(LANGUAGE, profile(40, 2)).into()],
        },
    );
    full.capacity = 1;
    assert_eq!(
        exchange(&full),
        error(ProtocolError::BatchAction {
            index: Index(0),
            cause: MemoryCause::CapacityExceeded
        })
    );
}

#[test]
fn strict_versioned_envelope_and_lossless_numeric_encoding() {
    let valid = json!({"protocol_version":1,"expected_scope":10,"capacity":2,"state":{"scope":10,"entries":[]},"evidence":[],"operation":{"type":"validate"}});
    assert_eq!(
        exchange_bytes(valid.to_string().as_bytes()),
        ok(OperationResult::Snapshot {
            state: empty_state().into()
        })
    );
    assert_eq!(
        exchange_bytes(
            br#"{"protocol_version":7,"future_field":true,"operation":{"type":"future"}}"#
        ),
        error(ProtocolError::UnsupportedProtocolVersion {
            received: 7,
            supported: 1
        })
    );

    for malformed in [
        b"".as_slice(),
        b"{",
        b"{}{}",
        b"{\"protocol_version\":\"wrong\",",
        b"\xff",
    ] {
        assert!(
            matches!(
                exchange_bytes(malformed),
                Response::Error {
                    protocol_version: 1,
                    error: ProtocolError::InvalidJson { .. }
                }
            ),
            "{malformed:?}"
        );
    }
    for invalid in [
        json!({"protocol_version":"1"}),
        json!({"state":{}}),
        json!({"protocol_version":1}),
        {
            let mut r = valid.clone();
            r["capacity"] = json!(4294967296u64);
            r
        },
        {
            let mut r = valid.clone();
            r["unexpected"] = json!(true);
            r
        },
        {
            let mut r = valid.clone();
            r["operation"] = json!({"type":"no_such_operation"});
            r
        },
        {
            let mut r = valid.clone();
            r["operation"] = json!({"type":"validate","changes":[]});
            r
        },
        {
            let mut r = valid.clone();
            r["operation"] =
                json!({"type":"recall","query":{"type":"filter","filter":{"limit":-1}}});
            r
        },
    ] {
        assert!(
            !schema().is_valid(&invalid),
            "schema accepted invalid request: {invalid}"
        );
        assert!(
            matches!(
                exchange_bytes(invalid.to_string().as_bytes()),
                Response::Error {
                    error: ProtocolError::InvalidRequest { .. },
                    ..
                }
            ),
            "{invalid}"
        );
    }
    assert!(matches!(
        exchange_bytes(br#"{"protocol_version":1,"protocol_version":2}"#),
        Response::Error {
            error: ProtocolError::InvalidRequest { .. },
            ..
        }
    ));
    let mut request_with_observation = valid.clone();
    request_with_observation["evidence"] = json!([{"id":1,"scope":10}]);
    for invalid_order in [
        json!(1),
        json!("01"),
        json!("-1"),
        json!("18446744073709551616"),
        json!("1 "),
    ] {
        request_with_observation["operation"] = json!({"type":"remember","changes":[{"type":"observe_event","id":2,"topic":0,"observation":{"id":0,"source_order":invalid_order,"status":"unspecified","description":[],"sources":[1]}}]});
        assert!(!schema().is_valid(&request_with_observation));
        assert!(matches!(
            exchange_bytes(request_with_observation.to_string().as_bytes()),
            Response::Error {
                error: ProtocolError::InvalidRequest { .. },
                ..
            }
        ));
    }
    request_with_observation["operation"]["changes"][0]["observation"]["source_order"] =
        json!("18446744073709551615");
    request_with_observation["operation"]["changes"][0]["observation"]["description"] =
        json!([256]);
    assert!(matches!(
        exchange_bytes(request_with_observation.to_string().as_bytes()),
        Response::Error {
            error: ProtocolError::InvalidRequest { .. },
            ..
        }
    ));
    request_with_observation["operation"]["changes"][0]["observation"]["description"] = json!([]);
    let snapshot = snapshot_result(exchange_bytes(
        request_with_observation.to_string().as_bytes(),
    ));
    let Payload::Event(event) = &snapshot.entries[0].payload else {
        panic!("expected event")
    };
    assert_eq!(event.observations[0].source_order, SourceOrder(u64::MAX));
    assert!(event.observations[0].description.is_empty());
}

#[test]
fn every_native_domain_error_has_a_stable_schema_checked_wire_shape() {
    use core::MemoryError as E;
    let key = core::MemoryKey::Profile(FORMAT);
    let encoded_key = json!({"type":"profile","subject":1,"predicate":2});
    let memory_errors = [
        (E::CapacityExceeded, json!({"code":"capacity_exceeded"})),
        (E::ScopeMismatch, json!({"code":"scope_mismatch"})),
        (
            E::DuplicateKey(key),
            json!({"code":"duplicate_key","key":encoded_key}),
        ),
        (
            E::DuplicateSource(7),
            json!({"code":"duplicate_source","id":7}),
        ),
        (
            E::KeyPayloadMismatch(key),
            json!({"code":"key_payload_mismatch","key":encoded_key}),
        ),
        (E::EmptySources, json!({"code":"empty_sources"})),
        (E::MissingSource(7), json!({"code":"missing_source","id":7})),
        (
            E::IneligibleSource(7),
            json!({"code":"ineligible_source","id":7}),
        ),
        (E::EmptyTimeline, json!({"code":"empty_timeline"})),
        (
            E::DuplicateObservation(7),
            json!({"code":"duplicate_observation","id":7}),
        ),
        (E::UnorderedTimeline, json!({"code":"unordered_timeline"})),
        (E::EmptyRecordGist, json!({"code":"empty_record_gist"})),
        (
            E::ConflictingObservation(7),
            json!({"code":"conflicting_observation","id":7}),
        ),
        (
            E::EventTopicMismatch(7),
            json!({"code":"event_topic_mismatch","id":7}),
        ),
    ];
    for (native, expected) in memory_errors {
        let cause: MemoryCause = native.into();
        assert_eq!(serde_json::to_value(&cause).unwrap(), expected);
        assert_conforms(
            &serde_json::to_value(error(ProtocolError::InvalidSnapshot { cause })).unwrap(),
        );
        assert_conforms(
            &serde_json::to_value(error(core::BatchError::Change(3, native).into())).unwrap(),
        );
    }
    assert_eq!(
        serde_json::to_value(error(
            core::BatchError::Evidence(E::DuplicateSource(7)).into()
        ))
        .unwrap(),
        json!({"protocol_version":1,"status":"error","error":{"type":"batch_evidence","cause":{"code":"duplicate_source","id":7}}})
    );
    for (native, expected) in [
        (core::InferenceError::DuplicateRuleId, "duplicate_rule_id"),
        (core::InferenceError::CapacityExceeded, "capacity_exceeded"),
        (core::InferenceError::WitnessRejected, "witness_rejected"),
    ] {
        let value = serde_json::to_value(error(ProtocolError::Inference {
            cause: native.into(),
        }))
        .unwrap();
        assert_eq!(value["error"]["cause"]["code"], expected);
        assert_conforms(&value);
    }
}
