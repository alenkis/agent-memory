import Proofs.Properties.Inference

open Aeneas Aeneas.Std Result agent_memory agent_memory.inference MemorySpec

set_option warningAsError true

namespace MemoryProperties

@[step] theorem base_step_spec (fact : Fact) :
    base_step fact ⦃ result => result = BaseStep fact ⦄ := by simp [base_step, BaseStep]

@[step] theorem seed_steps_spec (state : ValidatedState) :
    seed_steps state ⦃ result => result.val = SeedList state.state ⦄ := by
  unfold seed_steps ValidatedState.snapshot SeedList
  simp
  unfold seed_steps_loop
  apply loop.spec_decr_nat (fun p => state.state.entries.val.length - p.2.val)
    (fun p => p.2.val ≤ state.state.entries.val.length ∧
      p.1.val = (state.state.entries.val.take p.2.val).filterMap (fun e => (EntryFact e).map BaseStep))
  · rintro ⟨steps, i⟩ ⟨hi, hsteps⟩
    unfold seed_steps_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < state.state.entries.val.length := by scalar_tac
      have hlength : steps.val.length ≤ i.val := by
        rw [hsteps]
        exact (List.length_filterMap_le ..).trans (by simp)
      step as ⟨entry, hentry⟩
      step as ⟨found, hfound⟩
      cases found with
      | none =>
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        rw [hnext, List.take_succ_eq_append_getElem hb, List.filterMap_append]
        simp [hsteps, ← hentry, ← hfound]
      | some fact =>
        step as ⟨base, hbase⟩
        step as ⟨nextSteps, hnextSteps⟩
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        rw [hnext, List.take_succ_eq_append_getElem hb, List.filterMap_append]
        simp [hnextSteps, hsteps, hbase, ← hentry, ← hfound]
    · rename_i hge
      simp only [WP.spec_ok]
      rw [hsteps, List.take_of_length_le (by scalar_tac)]
  · exact ⟨by scalar_tac, rfl⟩

@[step] theorem find_fact_index_spec (steps : alloc.vec.Vec ProofStep) (fact : Fact) :
    find_fact_index steps fact ⦃ result => FindProjectedSpec steps.val ProofStep.fact fact result ⦄ := by
  unfold find_fact_index find_fact_index_loop
  apply loop.spec_decr_nat (fun i => steps.val.length - i.val)
    (fun i => i.val ≤ steps.val.length ∧ NoProjectedMatchBefore steps.val ProofStep.fact fact i.val)
  · intro i ⟨hi, hprior⟩
    unfold find_fact_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < steps.val.length := by scalar_tac
      step as ⟨proofStep, hstep⟩
      step as ⟨same, hsame⟩
      split
      · rename_i ht
        simp only [WP.spec_ok, FindProjectedSpec]
        exact ⟨hb, by simpa [hstep] using hsame.mp ht, hprior⟩
      · rename_i hf
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        intro j hj hjnext
        by_cases hji : j < i.val
        · exact hprior j hj hji
        · have heq : j = i.val := by scalar_tac
          subst j
          exact fun heq => hf (hsame.mpr (by simpa [hstep] using heq))
    · rename_i hge
      simp only [WP.spec_ok, FindProjectedSpec]
      intro j hj _
      exact hprior j hj (by scalar_tac)
  · constructor
    · scalar_tac
    · intro j hj hjlt
      scalar_tac

private theorem absent_not_known {steps : List ProofStep} {fact : Fact}
    (h : FindProjectedSpec steps ProofStep.fact fact none) : ¬ Known steps fact := by
  rintro ⟨proofStep, hmem, hfact⟩
  obtain ⟨i, hi, rfl⟩ := List.mem_iff_getElem.mp hmem
  exact h i hi hi hfact

private theorem found_known {steps : List ProofStep} {fact : Fact} {index : Usize}
    (h : FindProjectedSpec steps ProofStep.fact fact (some index)) : Known steps fact := by
  obtain ⟨hi, hfact, _⟩ := h
  exact ⟨steps[index.val], List.getElem_mem hi, hfact⟩

@[step] theorem locate_premises_spec (steps : alloc.vec.Vec ProofStep) (premises : alloc.vec.Vec Fact) :
    locate_premises steps premises ⦃ result => LocatePremisesSpec steps.val premises.val result ⦄ := by
  unfold locate_premises locate_premises_loop
  apply loop.spec_decr_nat (fun p => premises.val.length - p.2.val)
    (fun p => p.2.val ≤ premises.val.length ∧ p.1.val.length = p.2.val ∧
      AllBefore premises.val (fun j hj => ∃ (reference : Usize) (hs : reference.val < steps.val.length),
        p.1.val[j]? = some reference ∧ steps.val[reference.val].fact = premises.val[j]) p.2.val)
  · rintro ⟨references, i⟩ ⟨hi, hlength, hprefix⟩
    unfold locate_premises_loop.body
    simp only []
    split
    · rename_i heq
      simp only [WP.spec_ok, LocatePremisesSpec, ReferencesMatch]
      have hfull : i.val = premises.val.length := by scalar_tac
      refine ⟨hlength.trans hfull, ?_⟩
      intro j hj
      obtain ⟨reference, hs, href, hfact⟩ := hprefix j hj (by scalar_tac)
      obtain ⟨hr, heq⟩ := List.getElem?_eq_some_iff.mp href
      exact ⟨hr, by simpa [heq] using hs, by simpa [heq] using hs, by simpa [heq] using hfact⟩
    · rename_i hmore
      have hb : i.val < premises.val.length := by scalar_tac
      step as ⟨premise, hpremise⟩
      step as ⟨found, hfound⟩
      cases found with
      | none =>
        simp only [WP.spec_ok, LocatePremisesSpec]
        exact ⟨premise, by rw [hpremise]; exact List.getElem_mem hb, absent_not_known hfound⟩
      | some previous =>
        obtain ⟨hs, hfact, _⟩ := hfound
        step as ⟨nextRefs, hnextRefs⟩
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, by simp [hnextRefs, hlength, hnext], ?_, by scalar_tac⟩
        intro j hj hjnext
        by_cases hji : j < i.val
        · obtain ⟨reference, hs, href, hmatch⟩ := hprefix j hj hji
          exact ⟨reference, hs, by rw [hnextRefs, List.getElem?_append_left (by scalar_tac)]; exact href, hmatch⟩
        · have heq : j = i.val := by scalar_tac
          subst j
          refine ⟨previous, hs, ?_, by simpa [hpremise] using hfact⟩
          rw [hnextRefs, List.getElem?_append_right (by scalar_tac), hlength]
          simp
  · refine ⟨by scalar_tac, rfl, ?_⟩
    intro j hj hlt
    scalar_tac

@[step] theorem next_rule_step_spec (steps : alloc.vec.Vec ProofStep) (rules : alloc.vec.Vec GroundRule) :
    next_rule_step steps rules ⦃ result => NextStepSpec steps.val rules.val result ⦄ := by
  unfold next_rule_step next_rule_step_loop
  apply loop.spec_decr_nat (fun i => rules.val.length - i.val)
    (fun i => i.val ≤ rules.val.length ∧
      AllBefore rules.val (fun j hj => (∀ premise ∈ rules.val[j].premises.val, Known steps.val premise) →
        Known steps.val rules.val[j].conclusion) i.val)
  · intro i ⟨hi, hprefix⟩
    unfold next_rule_step_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < rules.val.length := by scalar_tac
      step as ⟨rule, hrule⟩
      step as ⟨found, hfound⟩
      cases found with
      | some previous =>
        simp only [Option.isNone, Bool.false_eq_true, ↓reduceIte]
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        rw [hnext]
        exact extend_prefix hb hprefix (fun _ => by simpa [hrule] using found_known hfound)
      | none =>
        simp only [Option.isNone, ↓reduceIte]
        step as ⟨located, hlocated⟩
        cases located with
        | none =>
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          rw [hnext]
          apply extend_prefix hb hprefix
          intro hall
          obtain ⟨premise, hmem, habsent⟩ := hlocated
          exact (habsent (hall premise (by simpa [hrule] using hmem))).elim
        | some references =>
          simp only [WP.spec_ok, NextStepSpec, NovelStep]
          exact ⟨absent_not_known hfound, rule, by rw [hrule]; exact List.getElem_mem hb,
            references, rfl, rfl, hlocated⟩
    · rename_i hge
      simp only [WP.spec_ok, NextStepSpec, Closed]
      intro rule hmem
      obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
      exact hprefix j hj (by scalar_tac)
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

private theorem seed_member {state : MemoryState} {proofStep : ProofStep}
    (h : proofStep ∈ SeedList state) : ∃ fact, proofStep = BaseStep fact ∧ BaseFact state fact := by
  obtain ⟨entry, hmem, hmap⟩ := List.mem_filterMap.mp h
  cases hf : EntryFact entry with
  | none => simp [hf] at hmap
  | some fact =>
    have heq : BaseStep fact = proofStep := by simpa [hf] using hmap
    exact ⟨fact, heq.symm, entry, hmem, hf⟩

private theorem seed_known_iff (state : MemoryState) (fact : Fact) :
    Known (SeedList state) fact ↔ BaseFact state fact := by
  constructor
  · rintro ⟨proofStep, hmem, heq⟩
    obtain ⟨base, rfl, hbase⟩ := seed_member hmem
    simpa [BaseStep] using heq ▸ hbase
  · rintro ⟨entry, hmem, hfact⟩
    exact ⟨BaseStep fact, List.mem_filterMap.mpr ⟨entry, hmem, by simp [hfact]⟩, rfl⟩

private theorem seed_valid_steps (state : MemoryState) (rules : List GroundRule) :
    AllStepsValid state rules (SeedList state) := by
  intro i hi
  obtain ⟨fact, hstep, hbase⟩ := seed_member (List.getElem_mem hi)
  simp [StepValid, hstep, BaseStep, hbase]

private theorem unique_iff_pairwise_fact {α β : Type} {items : List α} {keyOf : α → β} :
    UniqueBy items keyOf ↔ items.Pairwise (fun a b => keyOf a ≠ keyOf b) := by
  rw [List.pairwise_iff_getElem]
  constructor
  · intro h i j hi hj hij heq
    have := h i j hi hj heq
    omega
  · intro h i j hi hj heq
    by_contra hne
    rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
    · exact h i j hi hj hlt heq
    · exact h j i hj hi hgt heq.symm

private theorem seed_map_key {entry : MemoryEntry} {proofStep : ProofStep}
    (h : (EntryFact entry).map BaseStep = some proofStep) : entry.key = .Profile proofStep.fact.key := by
  cases hf : EntryFact entry with
  | none => simp [hf] at h
  | some fact =>
    have heq : BaseStep fact = proofStep := by simpa [hf] using h
    subst proofStep
    exact entry_fact_key hf

private theorem seed_unique (state : MemoryState) (hunique : UniqueKeys state.entries.val) :
    UniqueBy (SeedList state) ProofStep.fact := by
  apply unique_iff_pairwise_fact.mpr
  unfold SeedList
  apply List.Pairwise.filterMap _ _ (unique_iff_pairwise_fact.mp hunique)
  intro a b hne pa hpa pb hpb heq
  exact hne ((seed_map_key hpa).trans (by rw [heq, ← seed_map_key hpb]))

private theorem references_extend {steps : List ProofStep} {before : Nat} {premises : List Fact}
    {references : List Usize} (newStep : ProofStep)
    (h : ReferencesMatch steps before premises references) :
    ReferencesMatch (steps ++ [newStep]) before premises references := by
  refine ⟨h.1, ?_⟩
  intro i hi
  obtain ⟨hr, hs, hbefore, hfact⟩ := h.2 i hi
  refine ⟨hr, by simp; omega, hbefore, ?_⟩
  rw [List.getElem_append_left hs]
  exact hfact

private theorem steps_valid_extend {state : MemoryState} {rules : List GroundRule}
    {steps : List ProofStep} {newStep : ProofStep} (hvalid : AllStepsValid state rules steps)
    (hnew : NovelStep steps rules newStep) : AllStepsValid state rules (steps ++ [newStep]) := by
  intro i hi
  by_cases hold : i < steps.length
  · have h := hvalid i hold
    simp only [StepValid, List.getElem_append_left hold]
    simp only [StepValid] at h
    cases hreason : steps[i].reason with
    | Base key => simpa [hreason] using h
    | ByRule id refs =>
      simp only [hreason] at h
      obtain ⟨rule, hmem, hid, hfact, hrefs⟩ := h
      exact ⟨rule, hmem, hid, hfact, references_extend newStep hrefs⟩
  · have heq : i = steps.length := by simp at hi; omega
    subst i
    have hlast : (steps ++ [newStep])[steps.length] = newStep := by
      rw [List.getElem_append_right (Nat.le_refl _)]
      simp
    obtain ⟨_, rule, hmem, refs, hreason, hfact, hrefs⟩ := hnew
    simp only [StepValid, hlast, hreason]
    exact ⟨rule, hmem, rfl, hfact.symm, references_extend newStep hrefs⟩

private theorem unique_extend {steps : List ProofStep} {newStep : ProofStep}
    (hunique : UniqueBy steps ProofStep.fact) (hnovel : ¬ Known steps newStep.fact) :
    UniqueBy (steps ++ [newStep]) ProofStep.fact := by
  apply unique_iff_pairwise_fact.mpr
  apply List.pairwise_append.mpr
  refine ⟨unique_iff_pairwise_fact.mp hunique, by simp, ?_⟩
  intro old hold candidate hmem
  have heq : candidate = newStep := by simpa using hmem
  subst candidate
  exact fun heq => hnovel ⟨old, hold, heq⟩

private theorem known_extend {steps : List ProofStep} {newStep : ProofStep} {fact : Fact}
    (h : Known steps fact) : Known (steps ++ [newStep]) fact := by
  obtain ⟨proofStep, hmem, hfact⟩ := h
  exact ⟨proofStep, List.mem_append_left _ hmem, hfact⟩

private theorem unknown_extend {steps : List ProofStep} {newStep : ProofStep} {query : Fact}
    (h : ¬ Known steps query) (hne : newStep.fact ≠ query) : ¬ Known (steps ++ [newStep]) query := by
  rintro ⟨proofStep, hmem, hfact⟩
  rcases List.mem_append.mp hmem with hold | hnew
  · exact h ⟨proofStep, hold, hfact⟩
  · have heq : proofStep = newStep := by simpa using hnew
    subst proofStep
    exact hne hfact

private theorem search_progress_extend {state : MemoryState} {rules : List GroundRule} {query : Fact}
    {steps : List ProofStep} {rounds : Nat} {newStep : ProofStep}
    (hprogress : SearchProgress state rules query steps rounds) (hnew : NovelStep steps rules newStep)
    (hne : newStep.fact ≠ query) : SearchProgress state rules query (steps ++ [newStep]) (rounds + 1) := by
  obtain ⟨hlen, hbase, hvalid, hunique, habsent⟩ := hprogress
  refine ⟨by simp [hlen, Nat.add_assoc], fun fact h => known_extend (hbase fact h),
    steps_valid_extend hvalid hnew, unique_extend hunique hnew.1, unknown_extend habsent hne⟩

/-- Every derivable fact belongs to a set containing the bases and closed under all rules. -/
theorem closed_contains_derivations (state : MemoryState) (rules : List GroundRule) (steps : List ProofStep)
    (hbase : BasesCovered state steps) (hclosed : Closed steps rules) {fact : Fact}
    (h : Derivable state rules fact) : Known steps fact := by
  induction h with
  | base hfact => exact hbase _ hfact
  | rule hmem _ ih => exact hclosed _ hmem ih

private theorem witness_singleton (state : MemoryState) (rules : List GroundRule) (query : Fact)
    (hids : RuleIdsUnique rules) (hbase : BaseFact state query) (witness : ProofWitness)
    (hconclusion : witness.conclusion = query) (hsteps : witness.steps.val = [BaseStep query]) :
    WitnessValid state rules query witness := by
  refine ⟨hids, hconclusion, ?_, ?_⟩
  · refine ⟨0, by simp [hsteps], by simp [hsteps], ?_⟩
    simp [hsteps, BaseStep]
  · intro i hi
    have heq : i = 0 := by simp [hsteps] at hi; omega
    subst i
    simp [StepValid, hsteps, BaseStep, hbase]

private theorem witness_append (state : MemoryState) (rules : List GroundRule) (query : Fact)
    (steps : List ProofStep) (newStep : ProofStep) (hids : RuleIdsUnique rules)
    (hvalid : AllStepsValid state rules steps) (hnew : NovelStep steps rules newStep)
    (hfact : newStep.fact = query) (witness : ProofWitness)
    (hconclusion : witness.conclusion = query) (hsteps : witness.steps.val = steps ++ [newStep]) :
    WitnessValid state rules query witness := by
  refine ⟨hids, hconclusion, ?_, ?_⟩
  · refine ⟨steps.length, by simp [hsteps], by simp [hsteps], ?_⟩
    simp [hsteps, hfact]
  · rw [hsteps]
    exact steps_valid_extend hvalid hnew

/-- Budgeted search returns a well-formed witness, a certified non-derivability
    result at closure, or an exact witness of budget exhaustion. -/
@[step] theorem search_spec (state : ValidatedState) (rules : alloc.vec.Vec GroundRule) (query : Fact)
    (effort : Usize) (hunique : UniqueKeys state.state.entries.val) (hids : RuleIdsUnique rules.val) :
    search state rules query effort ⦃ result => SearchResult state.state rules.val query effort.val result ⦄ := by
  unfold search
  step as ⟨current, hcurrent⟩
  split
  · rename_i ht
    have hbase := hcurrent.mp ht
    step as ⟨proofStep, hstep⟩
    step as ⟨steps, hsteps⟩
    have hlist : steps.val = [BaseStep query] := by simpa [hstep] using hsteps
    simp only [SearchResult]
    refine ⟨witness_singleton state.state rules.val query hids hbase _ rfl hlist, ?_,
      Or.inl ⟨by simp [hlist], hbase⟩⟩
    intro i j hi hj _
    simp [hlist] at hi hj
    omega
  · rename_i hf
    have hnotBase : ¬ BaseFact state.state query := fun h => hf (hcurrent.mpr h)
    step as ⟨seed, hseed⟩
    unfold search_loop
    apply loop.spec_decr_nat (fun p => effort.val - p.2.val)
      (fun p => p.2.val ≤ effort.val ∧ SearchProgress state.state rules.val query p.1.val p.2.val)
    · rintro ⟨steps, rounds⟩ ⟨hrounds, hprogress⟩
      unfold search_loop.body
      simp only []
      split
      · rename_i heq
        simp only [WP.spec_ok, SearchResult]
        have hdone : rounds.val = effort.val := by scalar_tac
        exact ⟨steps.val, hdone ▸ hprogress⟩
      · rename_i hmore
        have hremaining : rounds.val < effort.val := by scalar_tac
        step as ⟨candidate, hcandidate⟩
        cases candidate with
        | none =>
          simp only [WP.spec_ok, SearchResult]
          refine ⟨?_, steps.val, rounds.val, hremaining, hprogress, hcandidate⟩
          intro hderivation
          exact hprogress.2.2.2.2 (closed_contains_derivations state.state rules.val steps.val
            hprogress.2.1 hcandidate hderivation)
        | some newStep =>
          simp only [lift]
          have hchecked := Usize.checked_add_bv_spec steps.len 1#usize
          cases hsum : Usize.checked_add steps.len 1#usize with
          | none =>
            rw [hsum] at hchecked
            simp [SearchResult]
            exact ⟨steps.val, rounds.val, hremaining, hprogress, by scalar_tac⟩
          | some sum =>
            rw [hsum] at hchecked
            have hcapacity : steps.val.length < Usize.max := by scalar_tac
            simp
            step as ⟨found, hfound⟩
            step as ⟨nextSteps, hnextSteps⟩
            split
            · rename_i ht
              have hfact := hfound.mp ht
              simp only [WP.spec_ok, SearchResult]
              refine ⟨witness_append state.state rules.val query steps.val newStep hids
                hprogress.2.2.1 hcandidate hfact _ rfl hnextSteps, ?_, Or.inr ?_⟩
              · rw [hnextSteps]
                exact unique_extend hprogress.2.2.2.1 hcandidate.1
              · simp [hnextSteps, hprogress.1]
                omega
            · rename_i hf
              have hnotQuery : newStep.fact ≠ query := fun h => hf (hfound.mpr h)
              step as ⟨nextRound, hnextRound⟩
              refine ⟨by scalar_tac, ?_, by scalar_tac⟩
              rw [hnextSteps, hnextRound]
              exact search_progress_extend hprogress hcandidate hnotQuery
    · refine ⟨by scalar_tac, ?_⟩
      simp only [SearchProgress, hseed]
      refine ⟨by simp, ?_, seed_valid_steps state.state rules.val, seed_unique state.state hunique, ?_⟩
      · exact fun fact h => (seed_known_iff state.state fact).mpr h
      · exact fun h => hnotBase ((seed_known_iff state.state query).mp h)

/-- Public inference rejects ambiguous rule catalogs, certifies closure and
    budget exhaustion, and checks every positive witness against the same inputs. -/
theorem infer_spec (state : ValidatedState) (rules : alloc.vec.Vec GroundRule) (query : Fact)
    (effort : Usize) (hunique : UniqueKeys state.state.entries.val) :
    infer state rules query effort ⦃ result => InferResultSpec state.state rules.val query effort.val result ⦄ := by
  unfold infer
  step as ⟨unique, huniqueRules⟩
  split
  · rename_i ht
    have hids := huniqueRules.mp ht
    step as ⟨result, hresult⟩
    cases result with
    | Err error =>
      cases error <;> simp only [SearchResult] at hresult
      simp only [WP.spec_ok, InferResultSpec]
      exact ⟨hids, hresult⟩
    | Ok outcome =>
      cases outcome with
      | Unknown =>
        simp only [WP.spec_ok, InferResultSpec]
        exact ⟨hids, hresult⟩
      | LimitExceeded =>
        simp only [WP.spec_ok, InferResultSpec]
        exact ⟨hids, hresult⟩
      | Proven witness =>
        step as ⟨checked, hchecked⟩
        split
        · simp only [WP.spec_ok, InferResultSpec]
          exact ⟨hids, hresult⟩
        · rename_i hf
          exact (hf (hchecked.mpr hresult.1)).elim
  · rename_i hf
    simp only [WP.spec_ok, InferResultSpec]
    exact fun h => hf (huniqueRules.mpr h)

/-- Positive results establish derivability and unknown results establish non-derivability. -/
theorem infer_sound (state : ValidatedState) (rules : alloc.vec.Vec GroundRule) (query : Fact)
    (effort : Usize) (hunique : UniqueKeys state.state.entries.val) :
    infer state rules query effort ⦃ result =>
      match result with
      | .Ok (.Proven _) => Derivable state.state rules.val query
      | .Ok .Unknown => ¬ Derivable state.state rules.val query
      | _ => True ⦄ := by
  apply WP.spec_mono (infer_spec state rules query effort hunique)
  intro result hresult
  cases result with
  | Err error => trivial
  | Ok outcome =>
    cases outcome with
    | Proven witness => exact witness_valid_sound state.state rules.val query witness hresult.2.1
    | Unknown => exact hresult.2.1
    | LimitExceeded => trivial

end MemoryProperties
