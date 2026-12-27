import Proofs.Spec.Inference
import Proofs.Properties.Value

open Aeneas Aeneas.Std Result agent_memory agent_memory.inference MemorySpec

set_option warningAsError true

namespace MemoryProperties

@[step] theorem fact_eq_spec (a b : Fact) :
    Fact.Insts.CoreCmpPartialEqFact.eq a b ⦃ result => result = true ↔ a = b ⦄ := by
  unfold Fact.Insts.CoreCmpPartialEqFact.eq
  step as ⟨same, hsame⟩
  split <;> cases a <;> cases b <;> simp_all

@[step] theorem profile_fact_spec (entry : MemoryEntry) :
    profile_fact entry ⦃ result => result = EntryFact entry ⦄ := by
  cases entry with
  | mk key payload => cases key <;> cases payload <;> simp [profile_fact, EntryFact]

theorem entry_fact_key {entry : MemoryEntry} {fact : Fact}
    (h : EntryFact entry = some fact) : entry.key = .Profile fact.key := by
  cases entry with
  | mk key payload =>
    cases key <;> cases payload <;> simp_all [EntryFact]
    exact congrArg Fact.key h

private theorem base_of_recalled {state : ValidatedState} {key : ProfileKey} {fact : Fact}
    {entry : MemoryEntry} (hrecall : RecallSpec state.state.entries.val (.Profile key) (some entry))
    (hfact : EntryFact entry = some fact) : BaseFact state.state fact := by
  obtain ⟨i, hi, _, heq, _⟩ := hrecall
  exact ⟨entry, by rw [← heq]; exact List.getElem_mem hi, hfact⟩

private theorem recalled_base {state : ValidatedState} {key : ProfileKey} {fact : Fact}
    {result : Option MemoryEntry} (hunique : UniqueKeys state.state.entries.val)
    (hkey : key = fact.key) (hrecall : RecallSpec state.state.entries.val (.Profile key) result)
    (hbase : BaseFact state.state fact) :
    ∃ entry, result = some entry ∧ EntryFact entry = some fact := by
  obtain ⟨entry, hmem, hfact⟩ := hbase
  have hek := entry_fact_key hfact
  obtain ⟨i, hi, heq⟩ := List.mem_iff_getElem.mp hmem
  rw [← heq, ← hkey] at hek
  cases result with
  | none => exact (hrecall i hi hi hek).elim
  | some current =>
    obtain ⟨j, hj, hjkey, hcurrent, _⟩ := hrecall
    have hij := hunique i j hi hj (hek.trans hjkey.symm)
    subst j
    exact ⟨current, rfl, by rw [← hcurrent, heq]; exact hfact⟩

@[step] theorem current_base_spec (state : ValidatedState) (key : ProfileKey) (fact : Fact)
    (hunique : UniqueKeys state.state.entries.val) :
    current_base state key fact ⦃ result => result = true ↔ key = fact.key ∧ BaseFact state.state fact ⦄ := by
  unfold current_base
  have hkeq := profile_key_eq_spec key fact.key
  step as ⟨different, hdifferent⟩
  split
  · rename_i ht
    simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
    exact fun h => (hdifferent.mp ht) h.1
  · rename_i hf
    have hkey : key = fact.key := by
      by_contra hne
      exact hf (hdifferent.mpr hne)
    step as ⟨found, hfound⟩
    cases found with
    | none =>
      simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
      intro h
      obtain ⟨entry, hnone, _⟩ := recalled_base hunique hkey hfound h.2
      contradiction
    | some entry =>
      step as ⟨current, hcurrent⟩
      cases current with
      | none =>
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        intro h
        obtain ⟨other, heq, hfact⟩ := recalled_base hunique hkey hfound h.2
        have he := Option.some.inj heq
        subst other
        rw [hfact] at hcurrent
        contradiction
      | some value =>
        apply WP.spec_mono (fact_eq_spec value fact)
        intro r hr
        rw [hr]
        constructor
        · intro heq
          exact ⟨hkey, base_of_recalled hfound (hcurrent.symm.trans (congrArg some heq))⟩
        · intro h
          obtain ⟨other, heq, hfact⟩ := recalled_base hunique hkey hfound h.2
          have he := Option.some.inj heq
          subst other
          rw [hfact] at hcurrent
          exact Option.some.inj hcurrent

@[step] theorem find_rule_index_spec (rules : alloc.vec.Vec GroundRule) (id : U32) :
    find_rule_index rules id ⦃ result => FindProjectedSpec rules.val GroundRule.id id result ⦄ := by
  unfold find_rule_index find_rule_index_loop
  apply loop.spec_decr_nat (fun i => rules.val.length - i.val)
    (fun i => i.val ≤ rules.val.length ∧ NoProjectedMatchBefore rules.val GroundRule.id id i.val)
  · intro i ⟨hi, hprior⟩
    unfold find_rule_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < rules.val.length := by scalar_tac
      step as ⟨rule, hrule⟩
      split
      · rename_i hid
        simp only [WP.spec_ok, FindProjectedSpec]
        exact ⟨hb, by simpa [hrule] using hid, hprior⟩
      · rename_i hid
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        intro j hj hjnext
        by_cases hji : j < i.val
        · exact hprior j hj hji
        · have heq : j = i.val := by scalar_tac
          subst j
          simpa [hrule] using hid
    · rename_i hge
      simp only [WP.spec_ok, FindProjectedSpec]
      intro j hj _
      exact hprior j hj (by scalar_tac)
  · constructor
    · scalar_tac
    · intro j hj hjlt
      scalar_tac

@[step] theorem rule_ids_unique_spec (rules : alloc.vec.Vec GroundRule) :
    rule_ids_unique rules ⦃ result => result = true ↔ RuleIdsUnique rules.val ⦄ := by
  unfold rule_ids_unique rule_ids_unique_loop
  apply loop.spec_decr_nat (fun i => rules.val.length - i.val)
    (fun i => i.val ≤ rules.val.length ∧ AllBefore rules.val (FirstAt rules.val GroundRule.id) i.val)
  · intro i ⟨hi, hprefix⟩
    unfold rule_ids_unique_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < rules.val.length := by scalar_tac
      step as ⟨rule, hrule⟩
      step as ⟨found, hfound⟩
      have hf := find_at_current hb (by simpa [hrule] using hfound)
      cases found with
      | none => exact hf.elim
      | some first =>
        simp only []
        split
        · rename_i heq
          have hcurrent := hf.mp (by scalar_tac)
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          rw [hnext]
          exact extend_prefix hb hprefix hcurrent
        · rename_i hne
          simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
          intro hvalid
          have heq := hf.mpr (unique_iff_first.mp hvalid i.val hb)
          exact hne (by scalar_tac)
    · rename_i hge
      simp only [WP.spec_ok, true_iff]
      apply unique_iff_first.mpr
      intro j hj
      exact hprefix j hj (by scalar_tac)
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

@[step] theorem premises_match_spec (steps : alloc.vec.Vec ProofStep) (before : Usize)
    (premises : alloc.vec.Vec Fact) (references : alloc.vec.Vec Usize) :
    premises_match steps before premises references ⦃ result => result = true ↔
      ReferencesMatch steps.val before.val premises.val references.val ⦄ := by
  unfold premises_match
  simp only []
  split
  · rename_i hne
    simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
    intro h
    have := h.1
    scalar_tac
  · rename_i heq
    have hlen : references.val.length = premises.val.length := by scalar_tac
    unfold premises_match_loop
    apply loop.spec_decr_nat (fun i => premises.val.length - i.val)
      (fun i => i.val ≤ premises.val.length ∧
        AllBefore premises.val (fun j hj => ∃ (hr : j < references.val.length)
          (hs : references.val[j].val < steps.val.length),
          references.val[j].val < before.val ∧ steps.val[references.val[j].val].fact = premises.val[j]) i.val)
    · intro i ⟨hi, hprefix⟩
      unfold premises_match_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < premises.val.length := by scalar_tac
        step as ⟨previous, hprevious⟩
        split
        · rename_i hlate
          simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
          intro h
          obtain ⟨hr, hs, hbefore, _⟩ := h.2 i.val hb
          scalar_tac
        · rename_i hbefore
          split
          · rename_i hout
            simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
            intro h
            obtain ⟨hr, hs, _, _⟩ := h.2 i.val hb
            scalar_tac
          · rename_i hin
            step as ⟨priorStep, hstep⟩
            step as ⟨premise, hpremise⟩
            have heq := fact_eq_spec priorStep.fact premise
            step as ⟨different, hdifferent⟩
            split
            · rename_i ht
              simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
              intro h
              obtain ⟨hr, hs, _, hf⟩ := h.2 i.val hb
              exact (hdifferent.mp ht) (by simpa [hstep, hpremise, hprevious] using hf)
            · rename_i hf
              have hsame : priorStep.fact = premise := by
                by_contra hne
                exact hf (hdifferent.mpr hne)
              step as ⟨next, hnext⟩
              refine ⟨by scalar_tac, ?_, by scalar_tac⟩
              rw [hnext]
              apply extend_prefix hb hprefix
              refine ⟨by scalar_tac, by scalar_tac, by scalar_tac, ?_⟩
              simpa [hstep, hpremise, hprevious] using hsame
      · rename_i hge
        simp only [WP.spec_ok, true_iff, ReferencesMatch]
        exact ⟨hlen, fun j hj => hprefix j hj (by scalar_tac)⟩
    · constructor
      · scalar_tac
      · intro j hj hlt
        scalar_tac

private theorem unique_member_eq {α β : Type} {items : List α} {keyOf : α → β}
    (hunique : UniqueBy items keyOf) {a b : α} (ha : a ∈ items) (hb : b ∈ items)
    (hkey : keyOf a = keyOf b) : a = b := by
  obtain ⟨i, hi, rfl⟩ := List.mem_iff_getElem.mp ha
  obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hb
  have hij := hunique i j hi hj hkey
  subst j
  rfl

@[step] theorem check_step_spec (state : ValidatedState) (rules : alloc.vec.Vec GroundRule)
    (steps : alloc.vec.Vec ProofStep) (index : Usize) (hi : index.val < steps.val.length)
    (hunique : UniqueKeys state.state.entries.val) (hids : RuleIdsUnique rules.val) :
    check_step state rules steps index ⦃ result => result = true ↔
      StepValid state.state rules.val steps.val index.val hi ⦄ := by
  unfold check_step
  step as ⟨proofStep, hproof⟩
  cases hreason : proofStep.reason with
  | Base key =>
    simpa [StepValid, ← hproof, hreason] using current_base_spec state key proofStep.fact hunique
  | ByRule id references =>
    step as ⟨found, hfound⟩
    cases found with
    | none =>
      simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
      intro h
      simp only [StepValid, ← hproof, hreason] at h
      obtain ⟨rule, hmem, hid, _, _⟩ := h
      obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
      exact hfound j hj hj hid
    | some rule_index =>
      obtain ⟨hr, hid, _⟩ := hfound
      step as ⟨rule, hrule⟩
      have hmem : rule ∈ rules.val := by rw [hrule]; exact List.getElem_mem hr
      have hqid : rule.id = id := by simpa [hrule] using hid
      have hlocal : StepValid state.state rules.val steps.val index.val hi ↔
          rule.conclusion = proofStep.fact ∧
          ReferencesMatch steps.val index.val rule.premises.val references.val := by
        simp only [StepValid, ← hproof, hreason]
        constructor
        · rintro ⟨other, hother, hotherid, hconclusion, hreferences⟩
          have heq := unique_member_eq hids hother hmem (hotherid.trans hqid.symm)
          subst other
          exact ⟨hconclusion, hreferences⟩
        · intro h
          exact ⟨rule, hmem, hqid, h⟩
      step as ⟨same, hsame⟩
      split
      · rename_i ht
        have hconclusion := hsame.mp ht
        apply WP.spec_mono (premises_match_spec steps index rule.premises references)
        intro result hr
        rw [hlocal, hr]
        simp [hconclusion]
      · rename_i hf
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        rw [hlocal]
        exact fun h => hf (hsame.mpr h.1)

@[step] theorem check_steps_spec (state : ValidatedState) (rules : alloc.vec.Vec GroundRule)
    (steps : alloc.vec.Vec ProofStep) (hunique : UniqueKeys state.state.entries.val)
    (hids : RuleIdsUnique rules.val) :
    check_steps state rules steps ⦃ result => result = true ↔
      ∀ i (hi : i < steps.val.length), StepValid state.state rules.val steps.val i hi ⦄ := by
  unfold check_steps check_steps_loop
  apply loop.spec_decr_nat (fun i => steps.val.length - i.val)
    (fun i => i.val ≤ steps.val.length ∧ AllBefore steps.val (StepValid state.state rules.val steps.val) i.val)
  · intro i ⟨hi, hprefix⟩
    unfold check_steps_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < steps.val.length := by scalar_tac
      step as ⟨valid, hvalid⟩
      split
      · rename_i ht
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        rw [hnext]
        exact extend_prefix hb hprefix (hvalid.mp ht)
      · rename_i hf
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        exact fun h => hf (hvalid.mpr (h i.val hb))
    · rename_i hge
      simp only [WP.spec_ok, true_iff]
      intro j hj
      exact hprefix j hj (by scalar_tac)
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

/-- The production checker accepts exactly the independently specified ordered witnesses. -/
@[step] theorem check_witness_spec (state : ValidatedState) (rules : alloc.vec.Vec GroundRule)
    (query : Fact) (witness : ProofWitness) (hunique : UniqueKeys state.state.entries.val) :
    check_witness state rules query witness ⦃ result => result = true ↔
      WitnessValid state.state rules.val query witness ⦄ := by
  unfold check_witness
  step as ⟨unique, huniqueRules⟩
  split
  · rename_i ht
    have hids := huniqueRules.mp ht
    have heq := fact_eq_spec witness.conclusion query
    step as ⟨different, hdifferent⟩
    split
    · rename_i hbad
      simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
      exact fun h => (hdifferent.mp hbad) h.2.1
    · rename_i hgood
      have hconclusion : witness.conclusion = query := by
        by_contra hne
        exact hgood (hdifferent.mpr hne)
      step as ⟨empty, hempty⟩
      split
      · rename_i hzero
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        intro h
        obtain ⟨i, hi, _, _⟩ := h.2.2.1
        have hlen := hempty.mp hzero
        scalar_tac
      · rename_i hnonempty
        have hpos : 0 < witness.steps.val.length := by
          by_contra hnot
          apply hnonempty
          apply hempty.mpr
          scalar_tac
        step as ⟨last, hlast⟩
        have hb : last.val < witness.steps.val.length := by scalar_tac
        step as ⟨step, hstep⟩
        have heq := fact_eq_spec step.fact query
        step as ⟨differentLast, hdifferentLast⟩
        split
        · rename_i hbad
          simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
          intro h
          obtain ⟨i, hi, hend, hfact⟩ := h.2.2.1
          have heq : i = last.val := by scalar_tac
          subst i
          exact (hdifferentLast.mp hbad) (by simpa [hstep] using hfact)
        · rename_i hgood
          have hfact : step.fact = query := by
            by_contra hne
            exact hgood (hdifferentLast.mpr hne)
          apply WP.spec_mono (check_steps_spec state rules witness.steps hunique hids)
          intro result hr
          rw [hr]
          constructor
          · intro h
            exact ⟨hids, hconclusion, ⟨last.val, hb, by scalar_tac, by simpa [hstep] using hfact⟩, h⟩
          · exact fun h => h.2.2.2
  · rename_i hf
    simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
    exact fun h => hf (huniqueRules.mpr h.1)

/-- Earlier checked steps provide derivations for every rule premise. -/
theorem checked_steps_derivable (state : MemoryState) (rules : List GroundRule) (steps : List ProofStep)
    (hsteps : ∀ i (hi : i < steps.length), StepValid state rules steps i hi) :
    ∀ i (hi : i < steps.length), Derivable state rules steps[i].fact := by
  intro i
  induction i using Nat.strong_induction_on with
  | ind i ih =>
    intro hi
    have h := hsteps i hi
    simp only [StepValid] at h
    cases hreason : steps[i].reason with
    | Base key =>
      simp only [hreason] at h
      exact Derivable.base h.2
    | ByRule id references =>
      simp only [hreason] at h
      obtain ⟨rule, hmem, _, hconclusion, hpremises⟩ := h
      rw [← hconclusion]
      apply Derivable.rule hmem
      intro premise hpm
      obtain ⟨j, hj, heq⟩ := List.mem_iff_getElem.mp hpm
      obtain ⟨hr, hs, hbefore, hfact⟩ := hpremises.2 j hj
      have hproof := ih references.val[j].val hbefore hs
      rw [hfact, heq] at hproof
      exact hproof

/-- Witness validity establishes the query in the independent inductive derivation relation. -/
theorem witness_valid_sound (state : MemoryState) (rules : List GroundRule) (query : Fact)
    (witness : ProofWitness) (h : WitnessValid state rules query witness) :
    Derivable state rules query := by
  obtain ⟨_, _, ⟨i, hi, _, hfact⟩, hsteps⟩ := h
  rw [← hfact]
  exact checked_steps_derivable state rules witness.steps.val hsteps i hi

/-- Machine-checked soundness of the actual translated Rust proof checker. -/
theorem check_witness_sound (state : ValidatedState) (rules : alloc.vec.Vec GroundRule)
    (query : Fact) (witness : ProofWitness) (hunique : UniqueKeys state.state.entries.val) :
    check_witness state rules query witness ⦃ accepted =>
      accepted = true → Derivable state.state rules.val query ⦄ := by
  apply WP.spec_mono (check_witness_spec state rules query witness hunique)
  intro accepted hresult ht
  exact witness_valid_sound state.state rules.val query witness (hresult.mp ht)

end MemoryProperties
