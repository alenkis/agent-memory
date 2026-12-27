import Proofs.Spec.Validation

open Aeneas Aeneas.Std agent_memory agent_memory.inference

namespace MemorySpec

/-- The proposition stored by a profile, independent of retrieval or proof search. -/
def EntryFact (entry : MemoryEntry) : Option Fact :=
  match entry.key, entry.payload with
  | .Profile key, .Profile profile => some ⟨key, profile.value⟩
  | _, _ => none

/-- Only current profile facts are axioms of the application's rule system. -/
def BaseFact (state : MemoryState) (fact : Fact) : Prop :=
  ∃ entry ∈ state.entries.val, EntryFact entry = some fact

/-- The independent positive ground derivation relation. -/
inductive Derivable (state : MemoryState) (rules : List GroundRule) : Fact → Prop where
  | base {fact} : BaseFact state fact → Derivable state rules fact
  | rule {rule : GroundRule} : rule ∈ rules →
      (∀ premise ∈ rule.premises.val, Derivable state rules premise) →
      Derivable state rules rule.conclusion

def RuleIdsUnique (rules : List GroundRule) : Prop := UniqueBy rules GroundRule.id

/-- Each premise has exactly one earlier step reference, in the declared premise order. -/
def ReferencesMatch (steps : List ProofStep) (before : Nat) (premises : List Fact)
    (references : List Usize) : Prop :=
  references.length = premises.length ∧
    ∀ i (hi : i < premises.length), ∃ (hr : i < references.length)
      (hs : references[i].val < steps.length),
      references[i].val < before ∧ steps[references[i].val].fact = premises[i]

/-- Local witness validity refers only to the state, declared rules and earlier positions. -/
def StepValid (state : MemoryState) (rules : List GroundRule) (steps : List ProofStep)
    (i : Nat) (hi : i < steps.length) : Prop :=
  let step := steps[i]
  match step.reason with
  | .Base key => key = step.fact.key ∧ BaseFact state step.fact
  | .ByRule id references => ∃ rule ∈ rules,
      rule.id = id ∧ rule.conclusion = step.fact ∧
      ReferencesMatch steps i rule.premises.val references.val

/-- Every step checks, rule IDs are unambiguous, and the final fact is the query. -/
def WitnessValid (state : MemoryState) (rules : List GroundRule) (query : Fact)
    (witness : ProofWitness) : Prop :=
  RuleIdsUnique rules ∧ witness.conclusion = query ∧
    (∃ (i : Nat) (hi : i < witness.steps.val.length),
      i + 1 = witness.steps.val.length ∧ witness.steps.val[i].fact = query) ∧
    ∀ i (hi : i < witness.steps.val.length), StepValid state rules witness.steps.val i hi

/-- Known facts in a finite closure approximation. -/
def Known (steps : List ProofStep) (fact : Fact) : Prop :=
  ∃ step ∈ steps, step.fact = fact

/-- A set is closed under every declared ground rule. -/
def Closed (steps : List ProofStep) (rules : List GroundRule) : Prop :=
  ∀ rule ∈ rules, (∀ premise ∈ rule.premises.val, Known steps premise) → Known steps rule.conclusion

/-- Profile facts seed the initial list, in snapshot order. -/
def BaseStep (fact : Fact) : ProofStep := ⟨fact, .Base fact.key⟩

def SeedList (state : MemoryState) : List ProofStep :=
  state.entries.val.filterMap (fun entry => (EntryFact entry).map BaseStep)

def AllStepsValid (state : MemoryState) (rules : List GroundRule) (steps : List ProofStep) : Prop :=
  ∀ i (hi : i < steps.length), StepValid state rules steps i hi

def BasesCovered (state : MemoryState) (steps : List ProofStep) : Prop :=
  ∀ fact, BaseFact state fact → Known steps fact

/-- A candidate is novel and is justified by an explicitly declared enabled rule. -/
def NovelStep (steps : List ProofStep) (rules : List GroundRule) (step : ProofStep) : Prop :=
  ¬ Known steps step.fact ∧ ∃ rule ∈ rules, ∃ references,
    step.reason = .ByRule rule.id references ∧ step.fact = rule.conclusion ∧
      ReferencesMatch steps steps.length rule.premises.val references.val

def LocatePremisesSpec (steps : List ProofStep) (premises : List Fact)
    (result : Option (alloc.vec.Vec Usize)) : Prop :=
  match result with
  | some references => ReferencesMatch steps steps.length premises references.val
  | none => ∃ premise ∈ premises, ¬ Known steps premise

def NextStepSpec (steps : List ProofStep) (rules : List GroundRule) (result : Option ProofStep) : Prop :=
  match result with
  | some step => NovelStep steps rules step
  | none => Closed steps rules

/-- Each completed nonterminal round added exactly one previously unknown fact. -/
def SearchProgress (state : MemoryState) (rules : List GroundRule) (query : Fact)
    (steps : List ProofStep) (rounds : Nat) : Prop :=
  steps.length = (SeedList state).length + rounds ∧ BasesCovered state steps ∧
    AllStepsValid state rules steps ∧ UniqueBy steps ProofStep.fact ∧ ¬ Known steps query

/-- A successful search is a checked-form witness; an unknown result certifies
    non-derivability; limit exhaustion records the exact round budget consumed. -/
def SearchResult (state : MemoryState) (rules : List GroundRule) (query : Fact) (effort : Nat)
    (result : core.result.Result InferenceResult InferenceError) : Prop :=
  match result with
  | .Ok (.Proven witness) => WitnessValid state rules query witness ∧
      UniqueBy witness.steps.val ProofStep.fact ∧
      ((witness.steps.val.length = 1 ∧ BaseFact state query) ∨
        ((SeedList state).length < witness.steps.val.length ∧
          witness.steps.val.length ≤ (SeedList state).length + effort))
  | .Ok .Unknown => ¬ Derivable state rules query ∧
      ∃ steps rounds, rounds < effort ∧ SearchProgress state rules query steps rounds ∧ Closed steps rules
  | .Ok .LimitExceeded => ∃ steps, SearchProgress state rules query steps effort
  | .Err .CapacityExceeded => ∃ steps rounds, rounds < effort ∧
      SearchProgress state rules query steps rounds ∧ steps.length = Usize.max
  | .Err _ => False

/-- Invalid rule identities are rejected before search. The independent checker guards every proof. -/
def InferResultSpec (state : MemoryState) (rules : List GroundRule) (query : Fact) (effort : Nat)
    (result : core.result.Result InferenceResult InferenceError) : Prop :=
  match result with
  | .Err .DuplicateRuleId => ¬ RuleIdsUnique rules
  | _ => RuleIdsUnique rules ∧ SearchResult state rules query effort result

end MemorySpec
