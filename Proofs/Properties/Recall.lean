import Proofs.Spec.Recall
import Proofs.Spec.Transition
import Proofs.Properties.Value

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

@[step] theorem symbol_matches_spec (filter : SymbolFilter) (value : U32) :
    symbol_matches filter value ⦃ r => r = true ↔ SymbolMatches filter value ⦄ := by
  cases filter <;> simp [symbol_matches, SymbolMatches]

@[step] theorem contains_keyword_spec (keywords : alloc.vec.Vec U32) (filter : SymbolFilter) :
    contains_keyword keywords filter ⦃ result => result = true ↔ KeywordMatches keywords.val filter ⦄ := by
  cases filter with
  | Any => simp [contains_keyword, KeywordMatches]
  | Exact keyword =>
    unfold contains_keyword contains_keyword_loop
    simp only [KeywordMatches]
    apply loop.spec_decr_nat (fun i => keywords.val.length - i.val)
      (fun i => i.val ≤ keywords.val.length ∧
        ∀ j (hj : j < keywords.val.length), j < i.val → keywords.val[j] ≠ keyword)
    · intro i ⟨hi, hprior⟩
      unfold contains_keyword_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < keywords.val.length := by scalar_tac
        step as ⟨value, hvalue⟩
        split
        · rename_i heq
          simp only [WP.spec_ok, true_iff]
          rw [← heq, hvalue]
          exact List.getElem_mem hb
        · rename_i hne
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          intro j hj hjnext
          by_cases hji : j < i.val
          · exact hprior j hj hji
          · have heq : j = i.val := by scalar_tac
            subst j
            simpa [hvalue] using hne
      · rename_i hge
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        intro hmem
        obtain ⟨j, hj, heq⟩ := List.mem_iff_getElem.mp hmem
        exact hprior j hj (by scalar_tac) heq
    · constructor
      · scalar_tac
      · intro j hj hlt
        scalar_tac

@[step] theorem time_matches_spec (observations : alloc.vec.Vec Observation) (filter : TimeFilter) :
    time_matches observations filter ⦃ result => result = true ↔ TimeMatches observations.val filter ⦄ := by
  cases filter with
  | Any => simp [time_matches, TimeMatches]
  | Between start stop =>
    unfold time_matches time_matches_loop
    simp only [TimeMatches]
    apply loop.spec_decr_nat (fun i => observations.val.length - i.val)
      (fun i => i.val ≤ observations.val.length ∧
        ∀ j (hj : j < observations.val.length), j < i.val →
          ¬ (start ≤ observations.val[j].source_order ∧ observations.val[j].source_order ≤ stop))
    · intro i ⟨hi, hprior⟩
      unfold time_matches_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < observations.val.length := by scalar_tac
        step as ⟨item, hitem⟩
        split
        · rename_i hlo
          split
          · rename_i hhi
            simp only [WP.spec_ok, true_iff]
            exact ⟨item, by rw [hitem]; exact List.getElem_mem hb, hlo, hhi⟩
          · rename_i hhi
            step as ⟨next, hnext⟩
            refine ⟨by scalar_tac, ?_, by scalar_tac⟩
            intro j hj hjnext
            by_cases hji : j < i.val
            · exact hprior j hj hji
            · have heq : j = i.val := by scalar_tac
              subst j
              intro h
              exact hhi (by simpa [hitem] using h.2)
        · rename_i hlo
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, by scalar_tac⟩
          intro j hj hjnext
          by_cases hji : j < i.val
          · exact hprior j hj hji
          · have heq : j = i.val := by scalar_tac
            subst j
            intro h
            exact hlo (by simpa [hitem] using h.1)
      · rename_i hge
        simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
        rintro ⟨item, hmem, hlo, hhi⟩
        obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
        exact hprior j hj (by scalar_tac) ⟨hlo, hhi⟩
    · constructor
      · scalar_tac
      · intro j hj hlt
        scalar_tac

@[step] theorem entry_matches_spec (entry : MemoryEntry) (query : RecallFilter) :
    entry_matches entry query ⦃ result => result = true ↔ Matches entry query ⦄ := by
  cases entry with
  | mk key payload =>
    cases key <;> cases payload <;> simp only [entry_matches, Matches]
    all_goals try (simp only [WP.spec_ok, Bool.false_eq_true, iff_self])
    case Profile.Profile key profile =>
      cases query with
      | mk kind subject predicate topic keyword time limit =>
        cases kind <;> cases topic <;> cases keyword <;> cases time <;> simp
        all_goals cases subject <;> cases predicate <;> simp [symbol_matches, SymbolMatches]
        all_goals split <;> simp_all
    case Event.Event id event =>
      cases query with
      | mk kind subject predicate topic keyword time limit =>
        cases kind <;> cases subject <;> cases predicate <;> cases keyword <;> simp
        all_goals cases topic <;> simp [symbol_matches, SymbolMatches]
        all_goals first
          | exact time_matches_spec event.observations time
          | split <;> simp_all [time_matches_spec]
    case Record.Record id record =>
      cases query with
      | mk kind subject predicate topic keyword time limit =>
        cases kind <;> cases subject <;> cases predicate <;> cases topic <;> cases time <;> simp
        all_goals exact contains_keyword_spec record.keywords keyword

@[step] theorem recall_filtered_spec (state : ValidatedState) (query : RecallFilter) :
    recall_filtered state query ⦃ result => FilteredRecallSpec state query result ⦄ := by
  unfold recall_filtered recall_filtered_loop
  apply loop.spec_decr_nat (fun p => state.state.entries.val.length - p.2.val)
    (fun p => p.2.val ≤ state.state.entries.val.length ∧ p.1.val.length ≤ query.limit.val ∧
      p.1.val = (state.state.entries.val.take p.2.val).filter (MatchBool query))
  · rintro ⟨results, i⟩ ⟨hi, hlimit, hresults⟩
    unfold recall_filtered_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < state.state.entries.val.length := by scalar_tac
      split
      · rename_i hroom
        step as ⟨entry, hentry⟩
        step as ⟨matched, hmatches⟩
        split
        · rename_i ht
          step as ⟨nextResults, hnextResults⟩
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, ?_, ?_, by scalar_tac⟩
          · simp [hnextResults]; scalar_tac
          · rw [hnext, List.take_succ_eq_append_getElem hb, List.filter_append]
            have hm := hmatches.mp ht
            simp [hnextResults, hresults, MatchBool, ← hentry, hm]
        · rename_i hf
          step as ⟨next, hnext⟩
          refine ⟨by scalar_tac, hlimit, ?_, by scalar_tac⟩
          rw [hnext, List.take_succ_eq_append_getElem hb, List.filter_append]
          have hm : ¬ Matches entry query := fun h => hf (hmatches.mpr h)
          simp [hresults, MatchBool, ← hentry, hm]
      · rename_i hfull
        simp only [WP.spec_ok, FilteredRecallSpec]
        have heq : results.val.length = query.limit.val := by scalar_tac
        have happend : state.state.entries.val.filter (MatchBool query) =
            (state.state.entries.val.take i.val).filter (MatchBool query) ++
              (state.state.entries.val.drop i.val).filter (MatchBool query) := by
          rw [← List.filter_append, List.take_append_drop]
        rw [happend, ← hresults, ← heq]
        simp
    · rename_i hge
      simp only [WP.spec_ok, FilteredRecallSpec]
      have hall : state.state.entries.val.length ≤ i.val := by scalar_tac
      rw [List.take_of_length_le hall] at hresults
      rw [← hresults, List.take_of_length_le hlimit]
  · exact ⟨by scalar_tac, by simp, rfl⟩

/-- The latest observation is the final element of the chronologically ordered timeline. -/
theorem current_observation_spec (event : Event) :
    current_observation event ⦃ result => result = event.observations.val.getLast? ⦄ := by
  unfold current_observation
  step as ⟨empty, hempty⟩
  split
  · rename_i ht
    have hlen := hempty.mp ht
    have heq : event.observations.val = [] := by simpa using hlen
    simp [heq]
  · rename_i hf
    have hpos : 0 < event.observations.val.length := by
      by_contra hnot
      apply hf
      apply hempty.mpr
      scalar_tac
    step as ⟨index, hindex⟩
    step as ⟨observation, hobs⟩
    simp [hobs, hindex, List.getLast?_eq_getElem?]

/-- A chronological reverse scan ignores descriptive observations with unspecified status. -/
theorem current_status_spec (event : Event) :
    current_status event ⦃ result => CurrentStatusSpec event.observations.val result ⦄ := by
  unfold current_status current_status_loop
  apply loop.spec_decr_nat (fun i => i.val)
    (fun i => i.val ≤ event.observations.val.length ∧
      ∀ j (hj : j < event.observations.val.length), i.val ≤ j →
        event.observations.val[j].status = .Unspecified)
  · intro i ⟨hi, hprior⟩
    unfold current_status_loop.body
    split
    · rename_i hpos
      step as ⟨next, hnext⟩
      have hb : next.val < event.observations.val.length := by scalar_tac
      step as ⟨observation, hobs⟩
      cases hstatus : observation.status with
      | Unspecified =>
        simp only [WP.spec_ok]
        refine ⟨by scalar_tac, ?_, by scalar_tac⟩
        intro j hj hlt
        by_cases hji : i.val ≤ j
        · exact hprior j hj hji
        · have heq : j = next.val := by scalar_tac
          subst j
          simpa [hobs] using hstatus
      | Open =>
        simp only [WP.spec_ok, CurrentStatusSpec]
        exact ⟨next.val, hb, by simpa [hobs] using hstatus, fun j hj hlt => hprior j hj (by scalar_tac)⟩
      | Resolved =>
        simp only [WP.spec_ok, CurrentStatusSpec]
        exact ⟨next.val, hb, by simpa [hobs] using hstatus, fun j hj hlt => hprior j hj (by scalar_tac)⟩
    · rename_i hzero
      simp only [WP.spec_ok, CurrentStatusSpec]
      intro observation hmem
      obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
      exact hprior j hj (by scalar_tac)
  · exact ⟨by simp, by intro j hj hlt; scalar_tac⟩

end MemoryProperties
