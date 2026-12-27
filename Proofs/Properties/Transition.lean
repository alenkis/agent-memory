import Proofs.Spec.Transition
import Proofs.Properties.Value

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

@[step] theorem observation_insert_index_spec (items : alloc.vec.Vec Observation) (observation : Observation) :
    observation_insert_index items observation ⦃ result => InsertionPosition items.val observation result.val ⦄ := by
  unfold observation_insert_index observation_insert_index_loop
  apply loop.spec_decr_nat (fun i => items.val.length - i.val)
    (fun i => i.val ≤ items.val.length ∧
      ∀ j (hj : j < items.val.length), j < i.val → OrderedBefore items.val[j] observation)
  · intro i ⟨hi, hprior⟩
    unfold observation_insert_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < items.val.length := by scalar_tac
      step as ⟨item, hitem⟩
      step as ⟨earlier, hearlier⟩
      split
      · rename_i ht
        step as ⟨next, hnext⟩
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        intro j hj hjnext
        by_cases hji : j < i.val
        · exact hprior j hj hji
        · have heq : j = i.val := by scalar_tac
          subst j
          simpa [hitem] using hearlier.mp ht
      · rename_i hf
        simp only [WP.spec_ok, InsertionPosition]
        refine ⟨hi, hprior, fun _ h => hf (hearlier.mpr ?_)⟩
        simpa [hitem] using h
    · rename_i hge
      simp only [WP.spec_ok, InsertionPosition]
      exact ⟨hi, hprior, by intro hb; scalar_tac⟩
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

private theorem fresh_of_find_none {items : List Observation} {observation : Observation}
    (h : FindProjectedSpec items Observation.id observation.id none) :
    FreshObservation items observation := by
  intro old hmem
  obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
  exact h j hj hj

@[step] theorem insert_observation_spec (event : Event) (observation : Observation) :
    insert_observation event observation ⦃ result => InsertObservationResult event observation result ⦄ := by
  unfold insert_observation
  step as ⟨found, hfound⟩
  cases found with
  | none =>
    have hfresh := fresh_of_find_none hfound
    simp only [lift]
    have hchecked := Usize.checked_add_bv_spec event.observations.len 1#usize
    cases hsum : Usize.checked_add event.observations.len 1#usize with
    | none =>
      rw [hsum] at hchecked
      simp [InsertObservationResult, hfresh]
      scalar_tac
    | some sum =>
      rw [hsum] at hchecked
      have hcapacity : event.observations.val.length < Usize.max := by scalar_tac
      simp
      step as ⟨index, hindex⟩
      step as ⟨updated, hupdated⟩
      simp only [InsertObservationResult]
      exact ⟨trivial, Or.inr ⟨hfresh, index.val, hindex, hupdated⟩⟩
  | some index =>
    obtain ⟨hi, hid, _⟩ := hfound
    step as ⟨old, hold⟩
    step as ⟨same, hsame⟩
    split
    · rename_i ht
      simp only [WP.spec_ok, InsertObservationResult]
      refine ⟨trivial, Or.inl ⟨trivial, ?_⟩⟩
      have heq := hsame.mp ht
      rw [← heq, hold]
      exact List.getElem_mem hi
    · rename_i hf
      simp only [WP.spec_ok, InsertObservationResult]
      refine ⟨trivial, old, ?_, ?_, fun h => hf (hsame.mpr h)⟩
      · rw [hold]
        exact List.getElem_mem hi
      · simpa [hold] using hid

@[step] theorem upsert_record_spec (state : ValidatedState) (id : U32) (record : Record)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val) :
    upsert_record state id record evidence ⦃ result =>
      RecordUpdateResult state id record evidence.val result ⦄ := by
  unfold upsert_record
  step as ⟨valid, hvalid⟩
  cases valid with
  | Err _ =>
    simp only [WP.spec_ok, RecordUpdateResult]
    exact Or.inl hvalid
  | Ok _ =>
    step as ⟨updated, hupdated⟩
    cases updated with
    | Err _ =>
      simp only [WP.spec_ok, RecordUpdateResult]
      exact Or.inr hupdated.2
    | Ok _ =>
      simp only [WP.spec_ok, RecordUpdateResult]
      exact ⟨trivial, hvalid, hupdated⟩

@[step] theorem observe_event_spec (state : ValidatedState) (id topic : U32) (observation : Observation)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val) :
    observe_event state id topic observation evidence ⦃ result =>
      EventUpdateResult state id topic observation evidence.val result ⦄ := by
  unfold observe_event
  step as ⟨valid, hvalid⟩
  cases valid with
  | Err _ =>
    simp only [WP.spec_ok, EventUpdateResult]
    exact Or.inl hvalid
  | Ok _ =>
    step as ⟨existing, hexisting⟩
    cases existing with
    | none =>
      let base : Event := ⟨topic, alloc.vec.Vec.new Observation⟩
      have hbase : EventBase state id topic base := Or.inl ⟨hexisting, rfl, rfl⟩
      step as ⟨inserted, hinserted⟩
      cases inserted with
      | Err err =>
        simp only [WP.spec_ok, EventUpdateResult]
        exact Or.inr (Or.inr (Or.inl ⟨base, hbase, hinserted⟩))
      | Ok after =>
        step as ⟨updated, hupdated⟩
        cases updated with
        | Err err =>
          simp only [WP.spec_ok, EventUpdateResult]
          exact Or.inr (Or.inr (Or.inr ⟨base, after, hbase, hinserted, hupdated⟩))
        | Ok _ =>
          simp only [WP.spec_ok, EventUpdateResult]
          exact ⟨trivial, hvalid, base, after, hbase, hinserted, hupdated⟩
    | some entry =>
      cases hp : entry.payload with
      | Profile profile =>
        simp only [hp, WP.spec_ok, EventUpdateResult]
        exact Or.inr (Or.inl ⟨entry, hexisting, Or.inl ⟨trivial, by simp [hp]⟩⟩)
      | Record record =>
        simp only [hp, WP.spec_ok, EventUpdateResult]
        exact Or.inr (Or.inl ⟨entry, hexisting, Or.inl ⟨trivial, by simp [hp]⟩⟩)
      | Event event =>
        simp only [hp]
        split
        · rename_i htopic
          simp only [WP.spec_ok, EventUpdateResult]
          exact Or.inr (Or.inl ⟨entry, hexisting, Or.inr ⟨event, hp, by scalar_tac, trivial⟩⟩)
        · rename_i htopic
          have hbase : EventBase state id topic event :=
            Or.inr ⟨entry, hexisting, hp, by scalar_tac⟩
          step as ⟨copy, hcopy⟩
          step as ⟨inserted, hinserted⟩
          rw [hcopy] at hinserted
          cases inserted with
          | Err err =>
            simp only [WP.spec_ok, EventUpdateResult]
            exact Or.inr (Or.inr (Or.inl ⟨event, hbase, hinserted⟩))
          | Ok after =>
            step as ⟨updated, hupdated⟩
            cases updated with
            | Err err =>
              simp only [WP.spec_ok, EventUpdateResult]
              exact Or.inr (Or.inr (Or.inr ⟨event, after, hbase, hinserted, hupdated⟩))
            | Ok _ =>
              simp only [WP.spec_ok, EventUpdateResult]
              exact ⟨trivial, hvalid, event, after, hbase, hinserted, hupdated⟩

@[step] theorem forget_spec (state : ValidatedState) (key : MemoryKey) :
    forget state key ⦃ updated => ForgetResult state key updated ⦄ := by
  unfold forget
  have hloop : forget_loop state key (alloc.vec.Vec.new MemoryEntry) 0#usize ⦃ result =>
      result.1 = state.state.scope ∧ result.2.1 = state.limit ∧
      result.2.2.val = state.state.entries.val.filter (KeepKey key) ⦄ := by
    unfold forget_loop
    apply loop.spec_decr_nat (fun p => state.state.entries.val.length - p.2.val)
      (fun p => p.2.val ≤ state.state.entries.val.length ∧
        p.1.val = (state.state.entries.val.take p.2.val).filter (KeepKey key))
    · rintro ⟨entries, i⟩ ⟨hi, hentries⟩
      unfold forget_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < state.state.entries.val.length := by scalar_tac
        have hlength : entries.val.length ≤ i.val := by
          rw [hentries]
          exact (List.length_filter_le ..).trans (by simp)
        step as ⟨entry, hentry⟩
        have heq := memory_key_eq_spec entry.key key
        step as ⟨keep, hkeep⟩
        split
        · rename_i ht
          step as ⟨copy, hcopy⟩
          step as ⟨nextEntries, hnextEntries⟩
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          rw [hnext, List.take_succ_eq_append_getElem hb, List.filter_append]
          have hk : entry.key ≠ key := hkeep.mp ht
          simp [hnextEntries, hentries, hcopy, KeepKey, ← hentry, hk]
        · rename_i hf
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          rw [hnext, List.take_succ_eq_append_getElem hb, List.filter_append]
          have hk : entry.key = key := by
            by_contra hne
            exact hf (hkeep.mpr hne)
          simp [hentries, KeepKey, ← hentry, hk]
      · rename_i hge
        simp only [WP.spec_ok]
        exact ⟨trivial, trivial, by rw [hentries, List.take_of_length_le (by scalar_tac)]⟩
    · constructor
      · scalar_tac
      · rfl
  apply WP.spec_bind hloop
  rintro ⟨scope, limit, entries⟩ ⟨hscope, hlimit, hentries⟩
  simp [ForgetResult, hentries]
  exact ⟨hlimit, hscope⟩

/-- Explicit forgetting makes the chosen key absent and retains every other entry in order. -/
theorem forget_deletion (state : ValidatedState) (key : MemoryKey) :
    forget state key ⦃ updated => ForgetResult state key updated ∧
      (∀ entry ∈ updated.state.entries.val, entry.key ≠ key) ⦄ := by
  apply WP.spec_mono (forget_spec state key)
  intro updated hupdated
  refine ⟨hupdated, ?_⟩
  intro entry hmem
  rw [hupdated.2.2] at hmem
  have := (List.mem_filter.mp hmem).2
  simpa [KeepKey] using this

@[step] theorem apply_one_spec (state : ValidatedState) (change : MemoryChange)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val) :
    apply_one state change evidence ⦃ result => ActionResult state change evidence.val result ⦄ := by
  cases change with
  | UpsertProfile key profile => exact upsert_spec state key profile evidence
  | UpsertRecord id record => exact upsert_record_spec state id record evidence hc
  | ObserveEvent id topic observation => exact observe_event_spec state id topic observation evidence hc
  | Forget key =>
    unfold apply_one
    step as ⟨updated, hupdated⟩
    exact hupdated

/-- The generated batch loop implements the abstract sequence of successful actions,
    or rejects with the index and error of the first failed action. -/
@[step] theorem apply_spec (initial : ValidatedState) (changes : alloc.vec.Vec MemoryChange)
    (evidence : alloc.vec.Vec SourceMetadata) :
    apply initial changes evidence ⦃ result => BatchResult initial changes.val evidence.val result ⦄ := by
  unfold apply
  step as ⟨catalogResult, hcatalog⟩
  cases catalogResult with
  | Err _ =>
    simp only [WP.spec_ok, BatchResult]
    exact hcatalog
  | Ok _ =>
    have hc : CatalogValid evidence.val := hcatalog
    unfold apply_loop
    apply loop.spec_decr_nat (fun p => changes.val.length - p.2.val)
      (fun p => p.2.val ≤ changes.val.length ∧ Applied evidence.val initial (changes.val.take p.2.val) p.1)
    · rintro ⟨state, i⟩ ⟨hi, hprior⟩
      unfold apply_loop.body
      simp only []
      split
      · rename_i heq
        simp only [WP.spec_ok, BatchResult]
        exact ⟨hc, by simpa [List.take_of_length_le (by scalar_tac : changes.val.length ≤ i.val)] using hprior⟩
      · rename_i hne
        have hb : i.val < changes.val.length := by scalar_tac
        step as ⟨change, hchange⟩
        step as ⟨copy, hcopy⟩
        step as ⟨result, hresult⟩
        cases result with
        | Err error =>
          simp only [WP.spec_ok, BatchResult]
          exact ⟨hc, hb, state, hprior, by simpa [hcopy, hchange] using hresult⟩
        | Ok next =>
          step as ⟨index, hindex⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          rw [hindex, List.take_succ_eq_append_getElem hb]
          exact Applied.snoc hprior (by simpa [hcopy, hchange] using hresult)
    · exact ⟨by scalar_tac, Applied.nil⟩

end MemoryProperties
