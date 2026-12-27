import Proofs.Spec.Profile

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

@[step] theorem profile_key_eq_spec (a b : ProfileKey) :
    ProfileKey.Insts.CoreCmpPartialEqProfileKey.eq a b ⦃ r => r = true ↔ a = b ⦄ := by
  cases a; cases b
  unfold ProfileKey.Insts.CoreCmpPartialEqProfileKey.eq
  split <;> simp_all

@[step] theorem memory_key_eq_spec (a b : MemoryKey) :
    MemoryKey.Insts.CoreCmpPartialEqMemoryKey.eq a b ⦃ r => r = true ↔ a = b ⦄ := by
  cases a <;> cases b <;>
    simp [MemoryKey.Insts.CoreCmpPartialEqMemoryKey.eq, MemoryKey.read_discriminant,
      core.cmp.impls.PartialEqU32.eq, lift]
  case Profile.Profile a b => exact profile_key_eq_spec a b

@[step] theorem find_index_spec (entries : alloc.vec.Vec MemoryEntry) (key : MemoryKey) :
    find_index entries key ⦃ result => FindSpec entries.val key result ⦄ := by
  unfold find_index find_index_loop
  apply loop.spec_decr_nat (fun i => entries.val.length - i.val)
    (fun i => i.val ≤ entries.val.length ∧ NoMatchBefore entries.val key i.val)
  · intro i ⟨hi, hprior⟩
    unfold find_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < entries.val.length := by scalar_tac
      step as ⟨p, hp⟩
      step as ⟨same, hsame⟩
      split
      · rename_i hkey
        simp only [WP.spec_ok, FindSpec, FindProjectedSpec]
        exact ⟨hb, by simpa [hp] using hsame.mp hkey, hprior⟩
      · rename_i hkey
        step as ⟨next, hnext⟩
        constructor
        · scalar_tac
        · constructor
          · intro j hj hjnext
            by_cases hji : j < i.val
            · exact hprior j hj hji
            · have heq : j = i.val := by scalar_tac
              subst j
              exact fun heq => hkey (hsame.mpr (by simpa [hp] using heq))
          · scalar_tac
    · rename_i hge
      simp only [WP.spec_ok, FindSpec, FindProjectedSpec]
      intro j hj _
      apply hprior j hj
      scalar_tac
  · constructor
    · scalar_tac
    · intro j hj hjlt
      scalar_tac

@[step] theorem recall_spec (state : ValidatedState) (key : MemoryKey) :
    agent_memory.recall state key ⦃ result => RecallSpec state.state.entries.val key result ⦄ := by
  unfold agent_memory.recall
  step as ⟨result, hresult⟩
  cases result with
  | none => simpa [WP.spec_ok, RecallSpec, FindSpec, FindProjectedSpec] using hresult
  | some index =>
    obtain ⟨hi, hkey, hprior⟩ := hresult
    step as ⟨profile, hprofile⟩
    exact ⟨index.val, hi, hkey, by simp [hprofile], hprior⟩

@[step] theorem upsert_entry_spec (state : MemoryState) (profile : MemoryEntry) (limit : Usize) :
    upsert_entry state profile limit ⦃ result => UpsertSpec state profile limit.val result ⦄ := by
  unfold upsert_entry
  simp only []
  split
  · rename_i hlimit
    simp only [WP.spec_ok, UpsertSpec, CapacityError]
    refine ⟨trivial, Or.inl ?_⟩
    scalar_tac
  · rename_i hlimit
    step as ⟨result, hresult⟩
    cases result with
    | none =>
      simp only []
      split
      · rename_i hfull
        simp only [WP.spec_ok, UpsertSpec, CapacityError]
        exact ⟨trivial, Or.inr ⟨by scalar_tac, hresult⟩⟩
      · rename_i hspace
        have hcapacity : state.entries.val.length < limit.val := by scalar_tac
        step as ⟨updated, hupdated⟩
        simp only [UpsertSpec, ReplaceOrAppend]
        exact ⟨trivial, by simp [hupdated]; scalar_tac, Or.inr ⟨hresult, hupdated⟩⟩
    | some index =>
      obtain ⟨hi, hkey, hprior⟩ := hresult
      step as ⟨old, back, _, hback⟩
      simp only [UpsertSpec, ReplaceOrAppend]
      refine ⟨trivial, ?_, Or.inl ⟨index.val, hi, hkey, hprior, ?_⟩⟩
      · simp [hback]
        scalar_tac
      · simp [hback]

/-- An accepted change makes the new value the first value at its key. -/
theorem replace_or_append_recall {entries updated : List MemoryEntry} {profile : MemoryEntry}
    (h : ReplaceOrAppend entries profile updated) :
    RecallSpec updated profile.key (some profile) := by
  rcases h with ⟨i, hi, _, hprior, rfl⟩ | ⟨hprior, rfl⟩
  · refine ⟨i, by simpa, by simp, by simp, ?_⟩
    intro j hj hji
    have hj' : j < entries.length := by simpa using hj
    rw [List.getElem_set_ne (by omega : i ≠ j)]
    exact hprior j hj' hji
  · refine ⟨entries.length, by simp, ?_, ?_, ?_⟩
    · rw [List.getElem_append_right (Nat.le_refl _)]
      simp
    · rw [List.getElem_append_right (Nat.le_refl _)]
      simp
    · intro j _ hj
      rw [List.getElem_append_left hj]
      exact hprior j hj hj

/-- The abstract lookup specification determines a unique result. -/
theorem recall_spec_unique {entries : List MemoryEntry} {key : MemoryKey} {a b : Option MemoryEntry}
    (ha : RecallSpec entries key a) (hb : RecallSpec entries key b) : a = b := by
  cases a with
  | none =>
    cases b with
    | none => rfl
    | some v =>
      obtain ⟨i, hi, hkey, _, _⟩ := hb
      exact (ha i hi hi hkey).elim
  | some va =>
    obtain ⟨i, hi, hkeyi, hvi, hpriori⟩ := ha
    cases b with
    | none => exact (hb i hi hi hkeyi).elim
    | some vb =>
      obtain ⟨j, hj, hkeyj, hvj, hpriorj⟩ := hb
      have heq : i = j := by
        by_contra hne
        rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
        · exact hpriorj i hi hlt hkeyi
        · exact hpriori j hj hgt hkeyj
      subst j
      simp [← hvi, ← hvj]

/-- The generated upsert and recall compose: on success, the exact written value is retrievable. -/
theorem read_after_write (state : MemoryState) (profile : MemoryEntry) (limit : Usize) :
    upsert_entry state profile limit ⦃ result =>
      match result with
      | .Err err => err = .CapacityExceeded ∧ CapacityError state.entries.val profile limit.val
      | .Ok updated => agent_memory.recall ⟨updated, limit⟩ profile.key ⦃ result =>
          result = some profile ⦄ ⦄ := by
  apply WP.spec_mono (upsert_entry_spec state profile limit)
  intro result hresult
  cases result with
  | Err err =>
    exact hresult
  | Ok updated =>
    have hwritten := replace_or_append_recall hresult.2.2
    apply WP.spec_mono (recall_spec ⟨updated, limit⟩ profile.key)
    intro value hvalue
    exact recall_spec_unique hvalue hwritten

/-- Replacement preserves every key at its position; insertion adds a fresh key. -/
theorem replace_or_append_preserves_unique_keys {entries updated : List MemoryEntry}
    {profile : MemoryEntry} (h : ReplaceOrAppend entries profile updated)
    (hunique : UniqueKeys entries) : UniqueKeys updated := by
  rcases h with ⟨index, hi, hkey, _, rfl⟩ | ⟨habsent, rfl⟩
  · have keys_preserved (i : Nat) (h : i < entries.length) :
        ((entries.set index profile)[i]'(by simpa using h)).key = entries[i].key := by
      by_cases heq : index = i
      · subst i
        simpa using hkey.symm
      · simp [List.getElem_set_ne heq]
    intro i j hi' hj' heq
    have hi : i < entries.length := by simpa using hi'
    have hj : j < entries.length := by simpa using hj'
    exact hunique i j hi hj (by simpa only [keys_preserved i hi, keys_preserved j hj] using heq)
  · intro i j hi hj heq
    by_cases hi' : i < entries.length
    · by_cases hj' : j < entries.length
      · exact hunique i j hi' hj' (by simpa only [List.getElem_append_left hi', List.getElem_append_left hj'] using heq)
      · have hlast : j = entries.length := by simp at hj; omega
        subst j
        rw [List.getElem_append_left hi', List.getElem_append_right (Nat.le_refl _)] at heq
        simp at heq
        exact (habsent i hi' hi' heq).elim
    · have hlast : i = entries.length := by simp at hi; omega
      subst i
      by_cases hj' : j < entries.length
      · rw [List.getElem_append_right (Nat.le_refl _), List.getElem_append_left hj'] at heq
        simp at heq
        exact (habsent j hj' hj' heq.symm).elim
      · simp at hj
        omega

/-- The translated operation preserves the profile key invariant on success. -/
theorem upsert_preserves_unique_keys (state : MemoryState) (profile : MemoryEntry)
    (limit : Usize) (hunique : UniqueKeys state.entries.val) :
    upsert_entry state profile limit ⦃ result =>
      match result with
      | .Err err => err = .CapacityExceeded ∧ CapacityError state.entries.val profile limit.val
      | .Ok updated => UniqueKeys updated.entries.val ⦄ := by
  apply WP.spec_mono (upsert_entry_spec state profile limit)
  intro result hresult
  cases result with
  | Err err =>
    exact hresult
  | Ok updated => exact replace_or_append_preserves_unique_keys hresult.2.2 hunique

/-- The same value at the same first matching slot requires no list change. -/
theorem replace_or_append_idempotent {entries updated : List MemoryEntry} {profile : MemoryEntry}
    (h : ReplaceOrAppend entries profile updated)
    (hexisting : RecallSpec entries profile.key (some profile)) :
    updated = entries := by
  obtain ⟨i, hi, hkey, hvalue, hprior⟩ := hexisting
  rcases h with ⟨j, hj, hkeyj, hpriorj, rfl⟩ | ⟨habsent, _⟩
  · have heq : i = j := by
      by_contra hne
      rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
      · exact hpriorj i hi hlt hkey
      · exact hprior j hj hgt hkeyj
    subst j
    rw [← hvalue, List.set_getElem_self hi]
  · exact (habsent i hi hi hkey).elim

/-- An immediate replay of a previously accepted upsert returns the identical snapshot. -/
theorem upsert_idempotent (state : MemoryState) (profile : MemoryEntry) (limit : Usize) :
    upsert_entry state profile limit ⦃ result =>
      match result with
      | .Err err => err = .CapacityExceeded ∧ CapacityError state.entries.val profile limit.val
      | .Ok updated => upsert_entry updated profile limit ⦃ result => result = .Ok updated ⦄ ⦄ := by
  apply WP.spec_mono (upsert_entry_spec state profile limit)
  intro result hresult
  cases result with
  | Err err =>
    exact hresult
  | Ok updated =>
    obtain ⟨_, hcap, hchange⟩ := hresult
    have hlookup := replace_or_append_recall hchange
    apply WP.spec_mono (upsert_entry_spec updated profile limit)
    intro second hsecond
    cases second with
    | Err error =>
      obtain ⟨_, hsecond⟩ := hsecond
      obtain ⟨i, hi, hkey, _, _⟩ := hlookup
      rcases hsecond with hlarge | ⟨_, habsent⟩
      · omega
      · exact (habsent i hi hi hkey).elim
    | Ok replayed =>
      obtain ⟨hscope, _, hchange2⟩ := hsecond
      have hentries := alloc.vec.Vec.ext _ _ (replace_or_append_idempotent hchange2 hlookup)
      cases updated
      cases replayed
      simp_all

end MemoryProperties
