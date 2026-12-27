//! Finite positive ground rules and ordered proof witnesses.

use super::{MemoryEntry, MemoryKey, Payload, ProfileKey, Symbol, ValidatedState, recall};

/// A ground atom. The key identifies its subject and predicate; the value is literal.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Fact {
    pub key: ProfileKey,
    pub value: Symbol,
}

/// All premises are ground facts. An empty premise list is permitted.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GroundRule {
    pub id: u32,
    pub premises: Vec<Fact>,
    pub conclusion: Fact,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum StepReason {
    Base(ProfileKey),
    /// Rule ID and one earlier zero-based step index for each premise, in rule order.
    ByRule(u32, Vec<usize>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProofStep {
    pub fact: Fact,
    pub reason: StepReason,
}

/// The final step must state this conclusion and match the requested query.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProofWitness {
    pub conclusion: Fact,
    pub steps: Vec<ProofStep>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InferenceResult {
    Proven(ProofWitness),
    Unknown,
    LimitExceeded,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InferenceError {
    DuplicateRuleId,
    CapacityExceeded,
    WitnessRejected,
}

fn profile_fact(entry: &MemoryEntry) -> Option<Fact> {
    match (&entry.key, &entry.payload) {
        (MemoryKey::Profile(key), Payload::Profile(profile)) => Some(Fact {
            key: *key,
            value: profile.value,
        }),
        _ => None,
    }
}

fn current_base(state: &ValidatedState, key: ProfileKey, fact: Fact) -> bool {
    if key != fact.key {
        return false;
    }
    match recall(state, MemoryKey::Profile(key)) {
        Some(entry) => match profile_fact(entry) {
            Some(current) => current == fact,
            None => false,
        },
        None => false,
    }
}

fn find_rule_index(rules: &Vec<GroundRule>, id: u32) -> Option<usize> {
    let mut index = 0;
    while index < rules.len() {
        if rules[index].id == id {
            return Some(index);
        }
        index += 1;
    }
    None
}

fn rule_ids_unique(rules: &Vec<GroundRule>) -> bool {
    let mut index = 0;
    while index < rules.len() {
        match find_rule_index(rules, rules[index].id) {
            Some(first) if first == index => {}
            _ => return false,
        }
        index += 1;
    }
    true
}

fn premises_match(
    steps: &Vec<ProofStep>,
    before: usize,
    premises: &Vec<Fact>,
    references: &Vec<usize>,
) -> bool {
    if references.len() != premises.len() {
        return false;
    }
    let mut index = 0;
    while index < premises.len() {
        let previous = references[index];
        if previous >= before || previous >= steps.len() {
            return false;
        }
        if steps[previous].fact != premises[index] {
            return false;
        }
        index += 1;
    }
    true
}

fn check_step(
    state: &ValidatedState,
    rules: &Vec<GroundRule>,
    steps: &Vec<ProofStep>,
    index: usize,
) -> bool {
    let step = &steps[index];
    match &step.reason {
        StepReason::Base(key) => current_base(state, *key, step.fact),
        StepReason::ByRule(id, references) => match find_rule_index(rules, *id) {
            Some(rule_index) => {
                let rule = &rules[rule_index];
                rule.conclusion == step.fact
                    && premises_match(steps, index, &rule.premises, references)
            }
            None => false,
        },
    }
}

fn check_steps(state: &ValidatedState, rules: &Vec<GroundRule>, steps: &Vec<ProofStep>) -> bool {
    let mut index = 0;
    while index < steps.len() {
        if !check_step(state, rules, steps, index) {
            return false;
        }
        index += 1;
    }
    true
}

/// Independently check an ordered witness against current profile facts and the
/// supplied rule set. All premise references must precede their rule application.
pub fn check_witness(
    state: &ValidatedState,
    rules: &Vec<GroundRule>,
    query: Fact,
    witness: &ProofWitness,
) -> bool {
    if !rule_ids_unique(rules) || witness.conclusion != query || witness.steps.is_empty() {
        return false;
    }
    if witness.steps[witness.steps.len() - 1].fact != query {
        return false;
    }
    check_steps(state, rules, &witness.steps)
}

fn base_step(fact: Fact) -> ProofStep {
    ProofStep {
        fact,
        reason: StepReason::Base(fact.key),
    }
}

fn seed_steps(state: &ValidatedState) -> Vec<ProofStep> {
    let mut steps = Vec::new();
    let entries = &state.snapshot().entries;
    let mut index = 0;
    while index < entries.len() {
        if let Some(fact) = profile_fact(&entries[index]) {
            steps.push(base_step(fact));
        }
        index += 1;
    }
    steps
}

fn find_fact_index(steps: &Vec<ProofStep>, fact: Fact) -> Option<usize> {
    let mut index = 0;
    while index < steps.len() {
        if steps[index].fact == fact {
            return Some(index);
        }
        index += 1;
    }
    None
}

fn locate_premises(steps: &Vec<ProofStep>, premises: &Vec<Fact>) -> Option<Vec<usize>> {
    let mut references = Vec::new();
    let mut index = 0;
    loop {
        if index == premises.len() {
            break Some(references);
        }
        match find_fact_index(steps, premises[index]) {
            Some(previous) => references.push(previous),
            None => break None,
        }
        index += 1;
    }
}

/// One deterministic forward-chaining round. Choose the first enabled rule
/// whose conclusion is new. Returning no step certifies a fixed point.
fn next_rule_step(steps: &Vec<ProofStep>, rules: &Vec<GroundRule>) -> Option<ProofStep> {
    let mut index = 0;
    while index < rules.len() {
        let rule = &rules[index];
        if find_fact_index(steps, rule.conclusion).is_none() {
            if let Some(references) = locate_premises(steps, &rule.premises) {
                return Some(ProofStep {
                    fact: rule.conclusion,
                    reason: StepReason::ByRule(rule.id, references),
                });
            }
        }
        index += 1;
    }
    None
}

fn search(
    state: &ValidatedState,
    rules: &Vec<GroundRule>,
    query: Fact,
    effort_limit: usize,
) -> Result<InferenceResult, InferenceError> {
    if current_base(state, query.key, query) {
        let mut steps = Vec::new();
        steps.push(base_step(query));
        return Ok(InferenceResult::Proven(ProofWitness {
            conclusion: query,
            steps,
        }));
    }
    let mut steps = seed_steps(state);
    let mut rounds = 0;
    loop {
        if rounds == effort_limit {
            break Ok(InferenceResult::LimitExceeded);
        }
        match next_rule_step(&steps, rules) {
            None => break Ok(InferenceResult::Unknown),
            Some(step) => {
                if steps.len().checked_add(1).is_none() {
                    break Err(InferenceError::CapacityExceeded);
                }
                let found = step.fact == query;
                steps.push(step);
                if found {
                    break Ok(InferenceResult::Proven(ProofWitness {
                        conclusion: query,
                        steps,
                    }));
                }
            }
        }
        rounds += 1;
    }
}

/// Compute a derivation on demand from the current snapshot and trusted ground rules.
/// One effort unit permits one round of searching for a novel enabled rule, including
/// a final round finding none. Base-fact lookup and witness verification are outside
/// the round budget. The returned proof is always independently checked.
pub fn infer(
    state: &ValidatedState,
    rules: &Vec<GroundRule>,
    query: Fact,
    effort_limit: usize,
) -> Result<InferenceResult, InferenceError> {
    if !rule_ids_unique(rules) {
        return Err(InferenceError::DuplicateRuleId);
    }
    match search(state, rules, query, effort_limit) {
        Ok(InferenceResult::Proven(witness)) => {
            if check_witness(state, rules, query, &witness) {
                Ok(InferenceResult::Proven(witness))
            } else {
                Err(InferenceError::WitnessRejected)
            }
        }
        result => result,
    }
}
