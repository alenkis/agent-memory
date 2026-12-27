use agent_memory::{
    Fact, GroundRule, InferenceError, InferenceResult, MemoryChange, MemoryKey, MemoryState,
    Profile, ProfileKey, ProofStep, ProofWitness, SourceGrant, SourceMetadata, StepReason,
    ValidatedState, check_witness, forget, infer, remember, validate_snapshot,
};

const SCOPE: u32 = 1;

fn fact(subject: u32, predicate: u32, value: u32) -> Fact {
    Fact {
        key: ProfileKey { subject, predicate },
        value,
    }
}

fn rule(id: u32, premises: Vec<Fact>, conclusion: Fact) -> GroundRule {
    GroundRule {
        id,
        premises,
        conclusion,
    }
}

fn snapshot(facts: &[Fact]) -> ValidatedState {
    let initial = validate_snapshot(
        MemoryState {
            scope: SCOPE,
            entries: Vec::new(),
        },
        SCOPE,
        &vec![],
        32,
    )
    .unwrap();
    let evidence = vec![SourceMetadata {
        id: 1,
        scope: SCOPE,
        grant: SourceGrant::OwnScope,
    }];
    let changes = facts
        .iter()
        .map(|fact| {
            MemoryChange::UpsertProfile(
                fact.key,
                Profile {
                    value: fact.value,
                    sources: vec![1],
                },
            )
        })
        .collect();
    remember(initial, &changes, &evidence).unwrap()
}

fn proven(result: InferenceResult) -> ProofWitness {
    match result {
        InferenceResult::Proven(witness) => witness,
        other => panic!("expected proof, got {other:?}"),
    }
}

fn base(fact: Fact) -> ProofStep {
    ProofStep {
        fact,
        reason: StepReason::Base(fact.key),
    }
}

fn application(fact: Fact, id: u32, references: Vec<usize>) -> ProofStep {
    ProofStep {
        fact,
        reason: StepReason::ByRule(id, references),
    }
}

#[test]
fn ground_inference_derives_multiple_steps_with_a_checked_witness() {
    let uses_python = fact(1, 10, 100);
    let prefers_python = fact(2, 11, 100);
    let matches_preference = fact(1, 12, 2);
    let recommended = fact(1, 13, 2);
    // This ordering exercises a second forward round after a prerequisite becomes known.
    let rules = vec![
        rule(20, vec![matches_preference], recommended),
        rule(10, vec![uses_python, prefers_python], matches_preference),
    ];
    let state = snapshot(&[uses_python, prefers_python]);
    let witness = proven(infer(&state, &rules, recommended, 2).unwrap());
    assert_eq!(witness.conclusion, recommended);
    assert_eq!(
        witness.steps,
        vec![
            base(uses_python),
            base(prefers_python),
            application(matches_preference, 10, vec![0, 1]),
            application(recommended, 20, vec![2])
        ]
    );
    assert!(check_witness(&state, &rules, recommended, &witness));
    assert_eq!(
        infer(&state, &rules, recommended, 1),
        Ok(InferenceResult::LimitExceeded)
    );
    assert_eq!(
        infer(&state, &rules, recommended, 0),
        Ok(InferenceResult::LimitExceeded)
    );
    let base_witness = proven(infer(&state, &rules, uses_python, 0).unwrap());
    assert_eq!(base_witness.steps, vec![base(uses_python)]);
    assert!(check_witness(&state, &rules, uses_python, &base_witness));
}

#[test]
fn retraction_and_correction_invalidate_old_proofs_but_alternatives_remain() {
    let a = fact(1, 10, 100);
    let b = fact(2, 11, 100);
    let alternative = fact(3, 14, 100);
    let conclusion = fact(1, 12, 2);
    let rules = vec![
        rule(1, vec![a, b], conclusion),
        rule(2, vec![alternative], conclusion),
    ];
    let state = snapshot(&[a, b]);
    let witness = proven(infer(&state, &rules, conclusion, 1).unwrap());
    let corrected = remember(
        state.clone(),
        &vec![MemoryChange::UpsertProfile(
            a.key,
            Profile {
                value: 999,
                sources: vec![2],
            },
        )],
        &vec![SourceMetadata {
            id: 2,
            scope: SCOPE,
            grant: SourceGrant::OwnScope,
        }],
    )
    .unwrap();
    assert!(!check_witness(&corrected, &rules, conclusion, &witness));
    assert_eq!(
        infer(&corrected, &rules, conclusion, 3),
        Ok(InferenceResult::Unknown)
    );
    let forgotten = forget(state, MemoryKey::Profile(b.key));
    assert!(!check_witness(&forgotten, &rules, conclusion, &witness));
    assert_eq!(
        infer(&forgotten, &rules, conclusion, 3),
        Ok(InferenceResult::Unknown)
    );

    let state = snapshot(&[a, b, alternative]);
    let state = forget(state, MemoryKey::Profile(a.key));
    let alternative_witness = proven(infer(&state, &rules, conclusion, 1).unwrap());
    assert_eq!(
        alternative_witness.steps.last().unwrap().reason,
        StepReason::ByRule(2, vec![1])
    );
    assert!(check_witness(
        &state,
        &rules,
        conclusion,
        &alternative_witness
    ));
    assert_eq!(
        infer(
            &forget(state, MemoryKey::Profile(alternative.key)),
            &rules,
            conclusion,
            2
        ),
        Ok(InferenceResult::Unknown)
    );
}

#[test]
fn closure_budget_cycles_duplicates_and_zero_premise_rules() {
    let a = fact(1, 1, 1);
    let b = fact(2, 2, 2);
    let c = fact(3, 3, 3);
    let state = snapshot(&[]);
    let cycles = vec![rule(1, vec![a], b), rule(2, vec![b], a)];
    assert_eq!(
        infer(&state, &cycles, a, 0),
        Ok(InferenceResult::LimitExceeded)
    );
    assert_eq!(infer(&state, &cycles, a, 1), Ok(InferenceResult::Unknown));
    assert_eq!(infer(&state, &vec![], a, 1), Ok(InferenceResult::Unknown));
    let rules = vec![
        rule(1, vec![], a),
        rule(2, vec![], a),
        rule(3, vec![a, a], b),
        rule(4, vec![b], a),
    ];
    let witness = proven(infer(&state, &rules, b, 2).unwrap());
    assert_eq!(
        witness.steps,
        vec![application(a, 1, vec![]), application(b, 3, vec![0, 0])]
    );
    assert!(check_witness(&state, &rules, b, &witness));
    // The two derivations consume both rounds; a third round certifies closure.
    assert_eq!(
        infer(&state, &rules, c, 2),
        Ok(InferenceResult::LimitExceeded)
    );
    assert_eq!(infer(&state, &rules, c, 3), Ok(InferenceResult::Unknown));
}

#[test]
fn checker_rejects_invalid_witnesses_and_ambiguous_rule_ids() {
    let a = fact(1, 1, 1);
    let b = fact(2, 2, 2);
    let c = fact(3, 3, 3);
    let state = snapshot(&[a, b]);
    let rules = vec![rule(1, vec![a, b], c)];
    let valid = ProofWitness {
        conclusion: c,
        steps: vec![base(a), base(b), application(c, 1, vec![0, 1])],
    };
    assert!(check_witness(&state, &rules, c, &valid));
    let invalid_steps = vec![
        vec![],
        vec![base(a), base(b), application(c, 1, vec![0])],
        vec![base(a), base(b), application(c, 1, vec![1, 0])],
        vec![base(a), base(b), application(c, 1, vec![0, 2])],
        vec![base(a), base(b), application(c, 1, vec![0, usize::MAX])],
        vec![base(a), base(b), application(c, 99, vec![0, 1])],
        vec![base(a), base(b), base(c)],
        vec![base(a), base(b), application(c, 1, vec![0, 1]), base(a)],
        vec![
            ProofStep {
                fact: a,
                reason: StepReason::Base(b.key),
            },
            base(b),
            application(c, 1, vec![0, 1]),
        ],
        vec![
            base(Fact {
                key: a.key,
                value: 999,
            }),
            base(b),
            application(c, 1, vec![0, 1]),
        ],
    ];
    for steps in invalid_steps {
        assert!(!check_witness(
            &state,
            &rules,
            c,
            &ProofWitness {
                conclusion: c,
                steps
            }
        ));
    }
    assert!(!check_witness(
        &state,
        &rules,
        c,
        &ProofWitness {
            conclusion: a,
            steps: valid.steps.clone()
        }
    ));
    assert!(!check_witness(&state, &rules, a, &valid));
    assert!(!check_witness(
        &state,
        &vec![rule(1, vec![a, b], b)],
        c,
        &valid
    ));
    let duplicates = vec![rules[0].clone(), rules[0].clone()];
    assert!(!check_witness(&state, &duplicates, c, &valid));
    assert_eq!(
        infer(&state, &duplicates, a, 0),
        Err(InferenceError::DuplicateRuleId)
    );
}
