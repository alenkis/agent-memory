import Proofs.Spec.Validation
import Proofs.Properties.Profile

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

theorem extend_prefix {α : Type} {items : List α}
    {P : ∀ i, i < items.length → Prop} {i : Nat} (hi : i < items.length)
    (hprefix : AllBefore items P i) (hcurrent : P i hi) :
    AllBefore items P (i + 1) := by
  intro j hj hstop
  by_cases hji : j < i
  · exact hprefix j hj hji
  · have heq : j = i := by omega
    subst j
    exact hcurrent

theorem unique_iff_first {α β : Type} {items : List α} {keyOf : α → β} :
    UniqueBy items keyOf ↔ ∀ i (hi : i < items.length), FirstAt items keyOf i hi := by
  constructor
  · intro h i hi j hj hlt heq
    have := h j i hj hi heq
    omega
  · intro h i j hi hj heq
    by_contra hne
    rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
    · exact h j hj i hi hlt heq
    · exact h i hi j hj hgt heq.symm

theorem forall_mem_iff_index {α : Type} {items : List α} {P : α → Prop} :
    (∀ x ∈ items, P x) ↔ ∀ i (hi : i < items.length), P items[i] := by
  constructor
  · intro h i hi
    exact h items[i] (List.getElem_mem hi)
  · intro h x hx
    obtain ⟨i, hi, rfl⟩ := List.mem_iff_getElem.mp hx
    exact h i hi

theorem find_at_current {α β : Type} {items : List α} {keyOf : α → β}
    {i : Nat} (hi : i < items.length) {result : Option Usize}
    (h : FindProjectedSpec items keyOf (keyOf items[i]) result) :
    match result with
    | none => False
    | some first => first.val = i ↔ FirstAt items keyOf i hi := by
  cases result with
  | none => exact h i hi hi rfl
  | some first =>
    obtain ⟨hf, heq, hprior⟩ := h
    constructor
    · intro hfi
      simpa [FirstAt, hfi] using hprior
    · intro hfirst
      by_contra hne
      rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
      · exact hfirst first.val hf hlt heq
      · exact hprior i hi hgt rfl

@[step] theorem find_source_index_spec (items : alloc.vec.Vec SourceMetadata) (id : U32) :
    find_source_index items id ⦃ result => FindProjectedSpec items.val SourceMetadata.id id result ⦄ := by
  unfold find_source_index find_source_index_loop
  apply loop.spec_decr_nat (fun i => items.val.length - i.val)
    (fun i => i.val ≤ items.val.length ∧ NoProjectedMatchBefore items.val SourceMetadata.id id i.val)
  · intro i ⟨hi, hprior⟩
    unfold find_source_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < items.val.length := by scalar_tac
      step as ⟨item, hitem⟩
      split
      · rename_i hid
        simp only [WP.spec_ok, FindProjectedSpec]
        exact ⟨hb, by simpa [hitem] using hid, hprior⟩
      · rename_i hid
        step as ⟨next, hnext⟩
        constructor
        · scalar_tac
        · constructor
          · intro j hj hjnext
            by_cases hji : j < i.val
            · exact hprior j hj hji
            · have heq : j = i.val := by scalar_tac
              subst j
              simpa [hitem] using hid
          · scalar_tac
    · rename_i hge
      simp only [WP.spec_ok, FindProjectedSpec]
      intro j hj _
      apply hprior j hj
      scalar_tac
  · constructor
    · scalar_tac
    · intro j hj hjlt
      scalar_tac

@[step] theorem find_observation_index_spec (items : alloc.vec.Vec Observation) (id : U32) :
    find_observation_index items id ⦃ result => FindProjectedSpec items.val Observation.id id result ⦄ := by
  unfold find_observation_index find_observation_index_loop
  apply loop.spec_decr_nat (fun i => items.val.length - i.val)
    (fun i => i.val ≤ items.val.length ∧ NoProjectedMatchBefore items.val Observation.id id i.val)
  · intro i ⟨hi, hprior⟩
    unfold find_observation_index_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < items.val.length := by scalar_tac
      step as ⟨item, hitem⟩
      split
      · rename_i hid
        simp only [WP.spec_ok, FindProjectedSpec]
        exact ⟨hb, by simpa [hitem] using hid, hprior⟩
      · rename_i hid
        step as ⟨next, hnext⟩
        constructor
        · scalar_tac
        · constructor
          · intro j hj hjnext
            by_cases hji : j < i.val
            · exact hprior j hj hji
            · have heq : j = i.val := by scalar_tac
              subst j
              simpa [hitem] using hid
          · scalar_tac
    · rename_i hge
      simp only [WP.spec_ok, FindProjectedSpec]
      intro j hj _
      apply hprior j hj
      scalar_tac
  · constructor
    · scalar_tac
    · intro j hj hjlt
      scalar_tac

@[step] theorem validate_evidence_spec (evidence : alloc.vec.Vec SourceMetadata) :
    validate_evidence evidence ⦃ result => ValidationResult (CatalogValid evidence.val) result ⦄ := by
  unfold validate_evidence validate_evidence_loop
  apply loop.spec_decr_nat (fun i => evidence.val.length - i.val)
    (fun i => i.val ≤ evidence.val.length ∧
      AllBefore evidence.val (FirstAt evidence.val SourceMetadata.id) i.val)
  · intro i ⟨hi, hprefix⟩
    unfold validate_evidence_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < evidence.val.length := by scalar_tac
      step as ⟨item, hitem⟩
      step as ⟨found, hfound⟩
      have hf := find_at_current hb (by simpa [hitem] using hfound)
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
          simp only [WP.spec_ok, ValidationResult]
          intro hvalid
          have heq := hf.mpr (unique_iff_first.mp hvalid i.val hb)
          exact hne (by scalar_tac)
    · rename_i hge
      simp only [WP.spec_ok, ValidationResult]
      apply unique_iff_first.mpr
      intro j hj
      apply hprefix j hj
      scalar_tac
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

@[step] theorem source_eligible_spec (source : SourceMetadata) (scope : U32) :
    source_eligible source scope ⦃ result => result = true ↔ Eligible source scope ⦄ := by
  unfold source_eligible Eligible
  split
  · simp_all
  · rename_i hscope
    cases h : source.grant <;> simp_all

private theorem absent_source_not_eligible {evidence : List SourceMetadata} {scope id : U32}
    (h : FindProjectedSpec evidence SourceMetadata.id id none) :
    ¬ EligibleRef evidence scope id := by
  rintro ⟨source, hmem, hid, _⟩
  obtain ⟨i, hi, rfl⟩ := List.mem_iff_getElem.mp hmem
  exact h i hi hi hid

private theorem found_source_eligible_iff {evidence : List SourceMetadata} {scope id : U32}
    (hunique : CatalogValid evidence) {i : Nat} (hi : i < evidence.length)
    (hid : evidence[i].id = id) : EligibleRef evidence scope id ↔ Eligible evidence[i] scope := by
  constructor
  · rintro ⟨source, hmem, hsourceid, heligible⟩
    obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
    have hij := hunique i j hi hj (hid.trans hsourceid.symm)
    subst j
    exact heligible
  · intro heligible
    exact ⟨evidence[i], List.getElem_mem hi, hid, heligible⟩

@[step] theorem validate_sources_spec (sources : alloc.vec.Vec U32) (scope : U32)
    (evidence : alloc.vec.Vec SourceMetadata) (hunique : CatalogValid evidence.val) :
    validate_sources sources scope evidence ⦃ result =>
      ValidationResult (ValidSources sources.val scope evidence.val) result ⦄ := by
  unfold validate_sources
  step as ⟨empty, hempty⟩
  split
  · rename_i htrue
    simp only [WP.spec_ok, ValidationResult, ValidSources]
    intro hv
    apply hv.1
    have hlen := hempty.mp htrue
    simpa using hlen
  · rename_i hfalse
    have hnonempty : sources.val ≠ [] := by
      intro heq
      apply hfalse
      apply hempty.mpr
      simp [heq]
    unfold validate_sources_loop
    apply loop.spec_decr_nat (fun i => sources.val.length - i.val)
      (fun i => i.val ≤ sources.val.length ∧
        AllBefore sources.val (fun j _ => EligibleRef evidence.val scope sources.val[j]) i.val)
    · intro i ⟨hi, hprefix⟩
      unfold validate_sources_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < sources.val.length := by scalar_tac
        step as ⟨id, hid⟩
        step as ⟨found, hfound⟩
        cases found with
        | none =>
          simp only [WP.spec_ok, ValidationResult]
          intro hv
          apply absent_source_not_eligible hfound
          exact hv.2 id (by rw [hid]; exact List.getElem_mem hb)
        | some source_index =>
          obtain ⟨hs, hsourceid, _⟩ := hfound
          step as ⟨source, hsource⟩
          step as ⟨eligible, heligible⟩
          have href := found_source_eligible_iff (scope := scope) hunique hs hsourceid
          split
          · rename_i htrue
            have hcurrent : EligibleRef evidence.val scope sources.val[i.val] := by
              rw [← hid]
              apply href.mpr
              simpa [hsource] using heligible.mp htrue
            step as ⟨next, hnext⟩
            refine ⟨by scalar_tac, ?_, by scalar_tac⟩
            rw [hnext]
            exact extend_prefix hb hprefix hcurrent
          · rename_i hfalse
            simp only [WP.spec_ok, ValidationResult]
            intro hv
            apply hfalse
            apply heligible.mpr
            rw [hsource]
            apply href.mp
            exact hv.2 id (by rw [hid]; exact List.getElem_mem hb)
      · rename_i hge
        simp only [WP.spec_ok, ValidationResult, ValidSources]
        refine ⟨hnonempty, forall_mem_iff_index.mpr ?_⟩
        intro j hj
        apply hprefix j hj
        scalar_tac
    · constructor
      · scalar_tac
      · intro j hj hlt
        scalar_tac

@[step] theorem ordered_before_spec (a b : Observation) :
    ordered_before a b ⦃ result => result = true ↔ OrderedBefore a b ⦄ := by
  unfold ordered_before OrderedBefore
  split
  · rename_i heq
    simp [heq]
  · rename_i hne
    simp [hne]

@[step] theorem ordered_at_spec (observations : alloc.vec.Vec Observation) (index : Usize)
    (hi : index.val < observations.val.length) :
    ordered_at observations index ⦃ result => result = true ↔ OrderedAt observations.val index.val hi ⦄ := by
  unfold ordered_at
  split
  · rename_i heq
    simp only [WP.spec_ok, OrderedAt, true_iff]
    intro hpos
    scalar_tac
  · rename_i hne
    have hpos : 0 < index.val := by scalar_tac
    step as ⟨previous, hprevious⟩
    step as ⟨a, ha⟩
    step as ⟨b, hb⟩
    apply WP.spec_mono (ordered_before_spec a b)
    intro result hresult
    rw [hresult]
    unfold OrderedAt
    have hordered : OrderedBefore a b ↔
        OrderedBefore (observations.val[index.val - 1]'(by omega)) observations.val[index.val] := by
      simp [ha, hb, hprevious]
    rw [hordered]
    exact ⟨fun h _ => h, fun h => h hpos⟩

@[step] theorem validate_event_spec (event : Event) (scope : U32)
    (evidence : alloc.vec.Vec SourceMetadata) (hunique : CatalogValid evidence.val) :
    validate_event event scope evidence ⦃ result =>
      ValidationResult (ValidEvent event scope evidence.val) result ⦄ := by
  unfold validate_event
  step as ⟨empty, hempty⟩
  split
  · rename_i htrue
    simp only [WP.spec_ok, ValidationResult, ValidEvent]
    intro hv
    exact hv.1 (by simpa using hempty.mp htrue)
  · rename_i hfalse
    have hnonempty : event.observations.val ≠ [] := by
      intro heq
      apply hfalse
      apply hempty.mpr
      simp [heq]
    unfold validate_event_loop
    apply loop.spec_decr_nat (fun i => event.observations.val.length - i.val)
      (fun i => i.val ≤ event.observations.val.length ∧
        AllBefore event.observations.val (fun j hj =>
          FirstAt event.observations.val Observation.id j hj ∧
          OrderedAt event.observations.val j hj ∧
          ValidSources event.observations.val[j].sources.val scope evidence.val) i.val)
    · intro i ⟨hi, hprefix⟩
      unfold validate_event_loop.body
      simp only []
      split
      · rename_i hlt
        have hb : i.val < event.observations.val.length := by scalar_tac
        step as ⟨observation, hobs⟩
        step as ⟨found, hfound⟩
        have hf := find_at_current hb (by simpa [hobs] using hfound)
        cases found with
        | none => exact hf.elim
        | some first =>
          simp only []
          split
          · rename_i heq
            have hfirst := hf.mp (by scalar_tac)
            step as ⟨ordered, hordered⟩
            split
            · rename_i htrue
              have horder := hordered.mp htrue
              step as ⟨result, hresult⟩
              cases result with
              | Ok _ =>
                have hsource : ValidSources event.observations.val[i.val].sources.val scope evidence.val := by
                  simpa [ValidationResult, hobs] using hresult
                step as ⟨next, hnext⟩
                refine ⟨by scalar_tac, ?_, by scalar_tac⟩
                rw [hnext]
                exact extend_prefix hb hprefix ⟨hfirst, horder, hsource⟩
              | Err err =>
                simp only [WP.spec_ok, ValidationResult] at *
                intro hv
                apply hresult
                rw [hobs]
                exact hv.2.2.2 _ (List.getElem_mem hb)
            · rename_i hfalse
              simp only [WP.spec_ok, ValidationResult]
              intro hv
              exact hfalse (hordered.mpr (hv.2.2.1 i.val hb))
          · rename_i hne
            simp only [WP.spec_ok, ValidationResult]
            intro hv
            have heq := hf.mpr (unique_iff_first.mp hv.2.1 i.val hb)
            exact hne (by scalar_tac)
      · rename_i hge
        simp only [WP.spec_ok, ValidationResult, ValidEvent]
        have hall (j : Nat) (hj : j < event.observations.val.length) :=
          hprefix j hj (by scalar_tac)
        refine ⟨hnonempty, unique_iff_first.mpr ?_, ?_, forall_mem_iff_index.mpr ?_⟩
        · exact fun j hj => (hall j hj).1
        · exact fun j hj => (hall j hj).2.1
        · exact fun j hj => (hall j hj).2.2
    · constructor
      · scalar_tac
      · intro j hj hlt
        scalar_tac

@[step] theorem validate_entry_spec (entry : MemoryEntry) (scope : U32)
    (evidence : alloc.vec.Vec SourceMetadata) (hunique : CatalogValid evidence.val) :
    validate_entry entry scope evidence ⦃ result =>
      ValidationResult (ValidEntry entry scope evidence.val) result ⦄ := by
  cases entry with
  | mk key payload =>
    cases key <;> cases payload <;> simp only [validate_entry, ValidEntry]
    all_goals simp only [WP.spec_ok, ValidationResult, not_false_eq_true]
    case Profile.Profile _ profile => exact validate_sources_spec profile.sources scope evidence hunique
    case Event.Event _ event => exact validate_event_spec event scope evidence hunique
    case Record.Record _ record =>
      step as ⟨empty, hempty⟩
      split
      · rename_i htrue
        simp only [WP.spec_ok]
        intro hv
        exact hv.1 (by simpa using hempty.mp htrue)
      · rename_i hfalse
        have hnonempty : record.gist.val ≠ [] := by
          intro heq
          apply hfalse
          apply hempty.mpr
          simp [heq]
        apply WP.spec_mono (validate_sources_spec _ _ _ hunique)
        intro result hresult
        cases result <;> simp_all [ValidationResult]

@[step] theorem validate_entries_spec (state : MemoryState) (evidence : alloc.vec.Vec SourceMetadata)
    (hunique : CatalogValid evidence.val) :
    validate_entries state evidence ⦃ result => ValidationResult
      (UniqueKeys state.entries.val ∧ ∀ entry ∈ state.entries.val,
        ValidEntry entry state.scope evidence.val) result ⦄ := by
  unfold validate_entries validate_entries_loop
  apply loop.spec_decr_nat (fun i => state.entries.val.length - i.val)
    (fun i => i.val ≤ state.entries.val.length ∧
      AllBefore state.entries.val (fun j hj =>
        FirstAt state.entries.val MemoryEntry.key j hj ∧
        ValidEntry state.entries.val[j] state.scope evidence.val) i.val)
  · intro i ⟨hi, hprefix⟩
    unfold validate_entries_loop.body
    simp only []
    split
    · rename_i hlt
      have hb : i.val < state.entries.val.length := by scalar_tac
      step as ⟨entry, hentry⟩
      step as ⟨found, hfound⟩
      have hf := find_at_current hb (by simpa [hentry] using hfound)
      cases found with
      | none => exact hf.elim
      | some first =>
        simp only []
        split
        · rename_i heq
          have hfirst := hf.mp (by scalar_tac)
          step as ⟨result, hresult⟩
          cases result with
          | Ok _ =>
            have hcurrent : ValidEntry state.entries.val[i.val] state.scope evidence.val := by
              simpa [ValidationResult, hentry] using hresult
            step as ⟨next, hnext⟩
            refine ⟨by scalar_tac, ?_, by scalar_tac⟩
            rw [hnext]
            exact extend_prefix hb hprefix ⟨hfirst, hcurrent⟩
          | Err err =>
            simp only [WP.spec_ok, ValidationResult] at *
            intro hv
            apply hresult
            rw [hentry]
            exact hv.2 _ (List.getElem_mem hb)
        · rename_i hne
          simp only [WP.spec_ok, ValidationResult]
          intro hv
          have heq := hf.mpr (unique_iff_first.mp hv.1 i.val hb)
          exact hne (by scalar_tac)
    · rename_i hge
      simp only [WP.spec_ok, ValidationResult]
      have hall (j : Nat) (hj : j < state.entries.val.length) :=
        hprefix j hj (by scalar_tac)
      exact ⟨unique_iff_first.mpr (fun j hj => (hall j hj).1),
        forall_mem_iff_index.mpr (fun j hj => (hall j hj).2)⟩
  · constructor
    · scalar_tac
    · intro j hj hlt
      scalar_tac

/-- Import accepts exactly the valid snapshots and leaves the validated data unchanged. -/
@[step] theorem validate_snapshot_spec (state : MemoryState) (expectedScope : U32)
    (evidence : alloc.vec.Vec SourceMetadata) (limit : Usize) :
    validate_snapshot state expectedScope evidence limit ⦃ result =>
      SnapshotResult state expectedScope limit evidence.val result ⦄ := by
  unfold validate_snapshot
  split
  · rename_i hscope
    simp only [WP.spec_ok, SnapshotResult]
    intro hv
    simp [hv.2.1] at hscope
  · rename_i hscope
    have hscopeEq : state.scope = expectedScope := by scalar_tac
    simp only []
    split
    · rename_i hlimit
      simp only [WP.spec_ok, SnapshotResult]
      intro hv
      have := hv.2.2.1
      scalar_tac
    · rename_i hlimit
      step as ⟨catalogResult, hcatalog⟩
      cases catalogResult with
      | Err _ =>
        simp only [WP.spec_ok, SnapshotResult, ValidationResult] at *
        exact fun hv => hcatalog hv.1
      | Ok _ =>
        have hc : CatalogValid evidence.val := hcatalog
        step as ⟨entriesResult, hentries⟩
        cases entriesResult with
        | Err _ =>
          simp only [WP.spec_ok, SnapshotResult, ValidationResult] at *
          exact fun hv => hentries hv.2.2.2
        | Ok _ =>
          simp only [WP.spec_ok, SnapshotResult, ValidState]
          exact ⟨trivial, trivial, hcatalog, hscopeEq, by scalar_tac, hentries⟩

/-- The public profile operation checks the new catalog and every new reference. -/
@[step] theorem upsert_spec (state : ValidatedState) (key : ProfileKey) (profile : Profile)
    (evidence : alloc.vec.Vec SourceMetadata) :
    upsert state key profile evidence ⦃ result =>
      ProfileUpdateResult state key profile evidence.val result ⦄ := by
  unfold upsert
  step as ⟨catalogResult, hcatalog⟩
  cases catalogResult with
  | Err _ =>
    simp only [WP.spec_ok, ProfileUpdateResult]
    exact Or.inl hcatalog
  | Ok _ =>
    have hc : CatalogValid evidence.val := hcatalog
    step as ⟨sourcesResult, hsources⟩
    cases sourcesResult with
    | Err _ =>
      simp only [WP.spec_ok, ProfileUpdateResult]
      exact Or.inr (Or.inl hsources)
    | Ok _ =>
      step as ⟨updateResult, hupdate⟩
      cases updateResult with
      | Err _ =>
        simp only [WP.spec_ok, ProfileUpdateResult]
        exact Or.inr (Or.inr hupdate.2)
      | Ok next =>
        simp only [WP.spec_ok, ProfileUpdateResult]
        exact ⟨trivial, hcatalog, hsources, hupdate⟩

/-- Eligibility is monotone as independently attested catalogs are accumulated. -/
theorem valid_sources_mono {sources : List U32} {scope : U32}
    {old new : List SourceMetadata} (h : ValidSources sources scope old)
    (contains : ∀ source ∈ old, source ∈ new) : ValidSources sources scope new := by
  refine ⟨h.1, ?_⟩
  intro id hid
  obtain ⟨source, hmem, heq, heligible⟩ := h.2 id hid
  exact ⟨source, contains source hmem, heq, heligible⟩

theorem valid_entry_mono {entry : MemoryEntry} {scope : U32}
    {old new : List SourceMetadata} (h : ValidEntry entry scope old)
    (contains : ∀ source ∈ old, source ∈ new) : ValidEntry entry scope new := by
  cases entry with
  | mk key payload =>
    cases key <;> cases payload <;> simp only [ValidEntry] at *
    case Profile.Profile => exact valid_sources_mono h contains
    case Event.Event =>
      exact ⟨h.1, h.2.1, h.2.2.1, fun o ho => valid_sources_mono (h.2.2.2 o ho) contains⟩
    case Record.Record => exact ⟨h.1, valid_sources_mono h.2 contains⟩

theorem updated_member {entries updated : List MemoryEntry} {entry item : MemoryEntry}
    (h : ReplaceOrAppend entries entry updated) (hmem : item ∈ updated) :
    item = entry ∨ item ∈ entries := by
  rcases h with ⟨i, hi, _, _, rfl⟩ | ⟨_, rfl⟩
  · obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
    by_cases heq : i = j
    · subst j
      left
      simp
    · right
      rw [List.getElem_set_ne heq]
      exact List.getElem_mem _
  · simpa [or_comm] using hmem

/-- A profile update preserves the state invariant with old and new attested evidence.
    The caller attests that source IDs and grants remain consistent across requests. -/
theorem upsert_preserves_validity (state : ValidatedState) (key : ProfileKey) (profile : Profile)
    (oldEvidence : List SourceMetadata) (evidence : alloc.vec.Vec SourceMetadata) (expectedScope : U32)
    (hvalid : ValidState state.state expectedScope state.limit.val oldEvidence) :
    upsert state key profile evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => ValidState updated.state expectedScope updated.limit.val
          (oldEvidence ++ evidence.val) ⦄ := by
  apply WP.spec_mono (upsert_spec state key profile evidence)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    obtain ⟨hlimit, _, hsources, hscope, hcapacity, hchange⟩ := hresult
    refine ⟨hscope.trans hvalid.1, hlimit ▸ hcapacity,
      replace_or_append_preserves_unique_keys hchange hvalid.2.2.1, ?_⟩
    intro entry hmem
    rw [hscope]
    rcases updated_member hchange hmem with hnew | hold
    · subst entry
      apply valid_sources_mono hsources
      intro source hsource
      exact List.mem_append_right _ hsource
    · apply valid_entry_mono (hvalid.2.2.2 entry hold)
      intro source hsource
      exact List.mem_append_left _ hsource

/-- The public operation makes the full corrected profile, including its evidence, retrievable. -/
theorem profile_read_after_write (state : ValidatedState) (key : ProfileKey) (profile : Profile)
    (evidence : alloc.vec.Vec SourceMetadata) :
    upsert state key profile evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => agent_memory.recall updated (.Profile key) ⦃ result =>
          result = some (ProfileEntry key profile) ⦄ ⦄ := by
  apply WP.spec_mono (upsert_spec state key profile evidence)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    have hwritten := replace_or_append_recall hresult.2.2.2.2.2
    apply WP.spec_mono (recall_spec updated (.Profile key))
    intro value hvalue
    exact recall_spec_unique hvalue hwritten

/-- Replaying the same successful, sourced correction preserves the validated snapshot. -/
theorem profile_upsert_idempotent (state : ValidatedState) (key : ProfileKey) (profile : Profile)
    (evidence : alloc.vec.Vec SourceMetadata) :
    upsert state key profile evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => upsert updated key profile evidence ⦃ result => result = .Ok updated ⦄ ⦄ := by
  apply WP.spec_mono (upsert_spec state key profile evidence)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    obtain ⟨hlimit, hcatalog, hsources, hscope, hcapacity, hchange⟩ := hresult
    have hlookup := replace_or_append_recall hchange
    apply WP.spec_mono (upsert_spec updated key profile evidence)
    intro second hsecond
    cases second with
    | Err _ =>
      rcases hsecond with hbad | hbad | hbad
      · exact (hbad hcatalog).elim
      · rw [hscope] at hbad
        exact (hbad hsources).elim
      · obtain ⟨i, hi, hkey, _, _⟩ := hlookup
        rcases hbad with hlarge | ⟨_, habsent⟩
        · rw [hlimit] at hlarge
          omega
        · exact (habsent i hi hi hkey).elim
    | Ok replayed =>
      obtain ⟨hlimit2, _, _, hscope2, _, hchange2⟩ := hsecond
      have hentries := alloc.vec.Vec.ext _ _ (replace_or_append_idempotent hchange2 hlookup)
      have hstate : replayed.state = updated.state := by
        cases hnew : replayed.state
        cases hold : updated.state
        simp_all
      cases replayed
      cases updated
      simp_all

/-- When each new catalog is part of a consistent authoritative catalog, the
    entire successful snapshot remains valid against that same catalog. -/
theorem upsert_preserves_authoritative_validity (state : ValidatedState) (key : ProfileKey)
    (profile : Profile) (authoritative : List SourceMetadata) (evidence : alloc.vec.Vec SourceMetadata)
    (scope : U32) (hcatalog : CatalogValid authoritative)
    (hvalid : ValidState state.state scope state.limit.val authoritative)
    (hdelta : ∀ source ∈ evidence.val, source ∈ authoritative) :
    upsert state key profile evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => CatalogValid authoritative ∧
          ValidState updated.state scope updated.limit.val authoritative ⦄ := by
  apply WP.spec_mono (upsert_preserves_validity state key profile authoritative evidence scope hvalid)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    obtain ⟨hscope, hcapacity, hunique, hentries⟩ := hresult
    refine ⟨hcatalog, hscope, hcapacity, hunique, ?_⟩
    intro entry hmem
    apply valid_entry_mono (hentries entry hmem)
    intro source hsource
    rcases List.mem_append.mp hsource with hold | hnew
    · exact hold
    · exact hdelta source hnew

end MemoryProperties
