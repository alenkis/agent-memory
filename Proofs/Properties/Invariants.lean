import Proofs.Properties.Transition

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

private theorem unique_iff_pairwise {α β : Type} {items : List α} {keyOf : α → β} :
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

private theorem unique_insert {items : List Observation} {observation : Observation} {i : Nat}
    (hi : i ≤ items.length) (hunique : UniqueBy items Observation.id)
    (hfresh : FreshObservation items observation) :
    UniqueBy (items.insertIdx i observation) Observation.id := by
  apply unique_iff_pairwise.mpr
  apply ((List.perm_insertIdx observation items hi).pairwise_iff (fun h => Ne.symm h)).mpr
  exact List.pairwise_cons.mpr ⟨fun old hmem => (hfresh old hmem).symm,
    unique_iff_pairwise.mp hunique⟩

private theorem ordered_reverse {a b : Observation} (hid : a.id ≠ b.id)
    (h : ¬ OrderedBefore a b) : OrderedBefore b a := by
  unfold OrderedBefore at *
  have hf : ¬ a.source_order < b.source_order := fun hlt => h (Or.inl hlt)
  by_cases heq : a.source_order = b.source_order
  · have hlt : ¬ a.id < b.id := fun hlt => h (Or.inr ⟨heq, hlt⟩)
    right
    exact ⟨heq.symm, by scalar_tac⟩
  · left
    scalar_tac

/-- Inserting at the specified chronological position preserves adjacent order. -/
private theorem ordered_insert {items : List Observation} {observation : Observation} {i : Nat}
    (hposition : InsertionPosition items observation i)
    (hfresh : FreshObservation items observation)
    (hordered : ∀ j (hj : j < items.length), OrderedAt items j hj) :
    ∀ j (hj : j < (items.insertIdx i observation).length),
      OrderedAt (items.insertIdx i observation) j hj := by
  obtain ⟨hi, hprefix, hstop⟩ := hposition
  intro j hj hpos
  have hlen := List.length_insertIdx_of_le_length hi observation
  by_cases hjlt : j < i
  · have hj' : j < items.length := by omega
    rw [List.getElem_insertIdx_of_lt (by omega : j - 1 < i), List.getElem_insertIdx_of_lt hjlt]
    exact hordered j hj' hpos
  · by_cases heq : j = i
    · subst j
      rw [List.getElem_insertIdx_of_lt (by omega : i - 1 < i), List.getElem_insertIdx_self]
      exact hprefix (i - 1) (by omega) (by omega)
    · by_cases hnext : j = i + 1
      · subst j
        have hi' : i < items.length := by omega
        have hprev : i + 1 - 1 = i := by omega
        simp only [hprev]
        rw [List.getElem_insertIdx_self, List.getElem_insertIdx_of_gt (by omega : i < i + 1)]
        simp only [hprev]
        exact ordered_reverse (hfresh items[i] (List.getElem_mem hi')) (hstop hi')
      · have hp : i < j - 1 := by omega
        have hj' : j - 1 < items.length := by omega
        rw [List.getElem_insertIdx_of_gt hp, List.getElem_insertIdx_of_gt (by omega : i < j)]
        exact hordered (j - 1) hj' (by omega)

/-- Accepted observations retain the prior history and establish the full event invariant. -/
theorem insert_observation_preserves_validity (event after : Event) (observation : Observation)
    (scope : U32) (evidence : List SourceMetadata)
    (hbase : TimelineValid event.observations.val scope evidence)
    (hsource : ValidSources observation.sources.val scope evidence)
    (hresult : InsertObservationResult event observation (.Ok after)) :
    ValidEvent after scope evidence := by
  rcases hresult.2 with ⟨rfl, hmem⟩ | ⟨hfresh, i, hposition, hnew⟩
  · exact ⟨by intro hempty; simp [hempty] at hmem, hbase⟩
  · unfold ValidEvent
    rw [hnew]
    refine ⟨?_, unique_insert hposition.1 hbase.1 hfresh,
      ordered_insert hposition hfresh hbase.2.1, ?_⟩
    · intro hempty
      have hlen := List.length_insertIdx_of_le_length hposition.1 observation
      rw [hempty] at hlen
      simp at hlen
    · intro old hmem
      rcases (List.mem_insertIdx hposition.1).mp hmem with rfl | hold
      · exact hsource
      · exact hbase.2.2 old hold

private theorem event_base_valid (state : ValidatedState) (id topic : U32) (base : Event)
    (scope : U32) (evidence : List SourceMetadata)
    (hstate : ValidState state.state scope state.limit.val evidence)
    (hbase : EventBase state id topic base) : TimelineValid base.observations.val state.state.scope evidence := by
  rcases hbase with ⟨_, _, hempty⟩ | ⟨entry, hrecall, hp, _⟩
  · rw [hempty]
    simp [TimelineValid, UniqueBy]
  · obtain ⟨i, hi, hk, heq, _⟩ := hrecall
    have hkey : entry.key = .Event id := by rw [← heq]; exact hk
    have hentry := hstate.2.2.2 entry (by rw [← heq]; exact List.getElem_mem hi)
    have hvalid : ValidEvent base state.state.scope evidence := by
      simpa [ValidEntry, hkey, hp] using hentry
    exact hvalid.2

private theorem successful_upsert_valid (state updated : ValidatedState) (entry : MemoryEntry)
    (scope : U32) (evidence : List SourceMetadata)
    (hstate : ValidState state.state scope state.limit.val evidence)
    (hentry : ValidEntry entry state.state.scope evidence)
    (hlimit : updated.limit = state.limit)
    (hresult : UpsertSpec state.state entry state.limit.val (.Ok updated.state)) :
    ValidState updated.state scope updated.limit.val evidence := by
  obtain ⟨hscope, hcapacity, hchange⟩ := hresult
  refine ⟨hscope.trans hstate.1, hlimit ▸ hcapacity,
    replace_or_append_preserves_unique_keys hchange hstate.2.2.1, ?_⟩
  intro item hmem
  rw [hscope]
  rcases updated_member hchange hmem with rfl | hold
  · exact hentry
  · exact hstate.2.2.2 item hold

private theorem forget_valid (state updated : ValidatedState) (key : MemoryKey)
    (scope : U32) (evidence : List SourceMetadata)
    (hstate : ValidState state.state scope state.limit.val evidence)
    (hresult : ForgetResult state key updated) :
    ValidState updated.state scope updated.limit.val evidence := by
  obtain ⟨hlimit, hscope, hentries⟩ := hresult
  refine ⟨hscope.trans hstate.1, ?_, ?_, ?_⟩
  · rw [hlimit, hentries]
    exact (List.length_filter_le ..).trans hstate.2.1
  · rw [hentries]
    exact unique_iff_pairwise.mpr (List.Pairwise.sublist List.filter_sublist
      (unique_iff_pairwise.mp hstate.2.2.1))
  · intro entry hmem
    rw [hscope]
    rw [hentries] at hmem
    exact hstate.2.2.2 entry (List.mem_filter.mp hmem).1

/-- Each accepted action preserves state and provenance against a consistent authoritative catalog. -/
theorem action_preserves_validity (state updated : ValidatedState) (change : MemoryChange)
    (scope : U32) (authoritative evidence : List SourceMetadata)
    (hstate : ValidState state.state scope state.limit.val authoritative)
    (hdelta : ∀ source ∈ evidence, source ∈ authoritative)
    (hresult : ActionResult state change evidence (.Ok updated)) :
    ValidState updated.state scope updated.limit.val authoritative := by
  cases change with
  | UpsertProfile key profile =>
    obtain ⟨hlimit, _, hsources, hupdate⟩ := hresult
    exact successful_upsert_valid state updated (ProfileEntry key profile) scope authoritative hstate
      (valid_sources_mono hsources hdelta) hlimit hupdate
  | UpsertRecord id record =>
    obtain ⟨hlimit, hentry, hupdate⟩ := hresult
    exact successful_upsert_valid state updated (RecordEntry id record) scope authoritative hstate
      (valid_entry_mono hentry hdelta) hlimit hupdate
  | ObserveEvent id topic observation =>
    obtain ⟨hlimit, hsource, before, after, hbase, hinsert, hupdate⟩ := hresult
    have htimeline := event_base_valid state id topic before scope authoritative hstate hbase
    have hevent := insert_observation_preserves_validity before after observation state.state.scope authoritative
      htimeline (valid_sources_mono hsource hdelta) hinsert
    exact successful_upsert_valid state updated (EventEntry id after) scope authoritative hstate hevent hlimit hupdate
  | Forget key => exact forget_valid state updated key scope authoritative hstate hresult

/-- The invariant is inductive over every accepted action in a batch. -/
theorem applied_preserves_validity {initial updated : ValidatedState} {changes : List MemoryChange}
    (scope : U32) (authoritative evidence : List SourceMetadata)
    (hstate : ValidState initial.state scope initial.limit.val authoritative)
    (hdelta : ∀ source ∈ evidence, source ∈ authoritative)
    (htrace : Applied evidence initial changes updated) :
    ValidState updated.state scope updated.limit.val authoritative := by
  induction htrace with
  | nil => exact hstate
  | snoc hsteps haction ih => exact action_preserves_validity _ _ _ scope authoritative evidence ih hdelta haction

/-- The public atomic write preserves the complete invariant on success; errors
    carry only the catalog failure or action index and reason. -/
theorem apply_preserves_validity (initial : ValidatedState) (changes : alloc.vec.Vec MemoryChange)
    (scope : U32) (authoritative : List SourceMetadata) (evidence : alloc.vec.Vec SourceMetadata)
    (hcatalog : CatalogValid authoritative)
    (hstate : ValidState initial.state scope initial.limit.val authoritative)
    (hdelta : ∀ source ∈ evidence.val, source ∈ authoritative) :
    apply initial changes evidence ⦃ result => BatchResult initial changes.val evidence.val result ∧
      (match result with
      | .Err _ => True
      | .Ok updated => CatalogValid authoritative ∧ ValidState updated.state scope updated.limit.val authoritative) ⦄ := by
  apply WP.spec_mono (apply_spec initial changes evidence)
  intro result hresult
  refine ⟨hresult, ?_⟩
  cases result with
  | Err _ => trivial
  | Ok updated => exact ⟨hcatalog, applied_preserves_validity scope authoritative evidence.val hstate hdelta hresult.2⟩

/-- An explicitly unrelated entry is preserved exactly by a replace-or-append action. -/
theorem replace_or_append_isolation {entries updated : List MemoryEntry} {entry other : MemoryEntry}
    (hchange : ReplaceOrAppend entries entry updated) (hkey : other.key ≠ entry.key) :
    other ∈ updated ↔ other ∈ entries := by
  constructor
  · intro hmem
    rcases updated_member hchange hmem with rfl | hold
    · exact (hkey rfl).elim
    · exact hold
  · intro hmem
    rcases hchange with ⟨i, hi, htarget, _, rfl⟩ | ⟨_, rfl⟩
    · obtain ⟨j, hj, rfl⟩ := List.mem_iff_getElem.mp hmem
      have hne : i ≠ j := by
        intro heq
        subst j
        exact hkey htarget
      have hj' : j < (entries.set i entry).length := by simpa using hj
      rw [← List.getElem_set_ne hne hj']
      exact List.getElem_mem hj'
    · exact List.mem_append_left _ hmem

/-- Forgetting retains every unrelated entry, including its full payload and evidence. -/
theorem forget_isolation (state : ValidatedState) (key : MemoryKey) (other : MemoryEntry)
    (hkey : other.key ≠ key) :
    forget state key ⦃ updated => other ∈ updated.state.entries.val ↔ other ∈ state.state.entries.val ⦄ := by
  apply WP.spec_mono (forget_spec state key)
  intro updated hupdated
  rw [hupdated.2.2, List.mem_filter]
  simp [KeepKey, hkey]

private theorem validated_eq {a b : ValidatedState} (hlimit : a.limit = b.limit)
    (hscope : a.state.scope = b.state.scope) (hentries : a.state.entries.val = b.state.entries.val) : a = b := by
  have heq := alloc.vec.Vec.ext _ _ hentries
  cases a with
  | mk aState aLimit =>
    cases b with
    | mk bState bLimit =>
      cases aState
      cases bState
      simp_all

/-- Repeating an explicit deletion produces the identical snapshot. -/
theorem forget_idempotent (state : ValidatedState) (key : MemoryKey) :
    forget state key ⦃ updated => forget updated key ⦃ again => again = updated ⦄ ⦄ := by
  apply WP.spec_mono (forget_spec state key)
  intro updated hupdated
  apply WP.spec_mono (forget_spec updated key)
  intro again hagain
  apply validated_eq hagain.1 hagain.2.1
  rw [hagain.2.2]
  apply List.filter_eq_self.mpr
  intro entry hmem
  rw [hupdated.2.2] at hmem
  exact (List.mem_filter.mp hmem).2

/-- No old observation or source is discarded by a successful insertion. -/
theorem inserted_observations_retained (event after : Event) (observation : Observation)
    (hresult : InsertObservationResult event observation (.Ok after)) :
    observation ∈ after.observations.val ∧
      ∀ old ∈ event.observations.val, old ∈ after.observations.val := by
  rcases hresult.2 with ⟨rfl, hmem⟩ | ⟨_, _, hposition, hnew⟩
  · exact ⟨hmem, fun _ h => h⟩
  · rw [hnew]
    exact ⟨(List.mem_insertIdx hposition.1).mpr (Or.inl rfl),
      fun old hold => (List.mem_insertIdx hposition.1).mpr (Or.inr hold)⟩

private theorem insert_replay_result (event : Event) (observation : Observation)
    (hunique : UniqueBy event.observations.val Observation.id)
    (hmem : observation ∈ event.observations.val)
    (result : core.result.Result Event MemoryError)
    (hresult : InsertObservationResult event observation result) : result = .Ok event := by
  cases result with
  | Ok after =>
    rcases hresult.2 with ⟨rfl, _⟩ | ⟨hfresh, _⟩
    · rfl
    · exact (hfresh observation hmem rfl).elim
  | Err error =>
    cases error <;> simp only [InsertObservationResult] at hresult
    case CapacityExceeded => exact (hresult.1 observation hmem rfl).elim
    case ConflictingObservation id =>
      obtain ⟨rfl, old, hold, hid, hne⟩ := hresult
      obtain ⟨i, hi, heqi⟩ := List.mem_iff_getElem.mp hold
      obtain ⟨j, hj, heqj⟩ := List.mem_iff_getElem.mp hmem
      have hij := hunique i j hi hj (by simpa [heqi, heqj] using hid)
      subst j
      exact (hne (heqi.symm.trans heqj)).elim

/-- A repeated identical observation is a no-op, including all description bytes and sources. -/
theorem insert_observation_idempotent (event : Event) (observation : Observation)
    (hunique : UniqueBy event.observations.val Observation.id)
    (hmem : observation ∈ event.observations.val) :
    insert_observation event observation ⦃ result => result = .Ok event ⦄ := by
  apply WP.spec_mono (insert_observation_spec event observation)
  exact fun result hresult => insert_replay_result event observation hunique hmem result hresult

private theorem existing_entry_upsert_result (state : MemoryState) (entry : MemoryEntry) (limit : Usize)
    (hcapacity : state.entries.val.length ≤ limit.val)
    (hexisting : RecallSpec state.entries.val entry.key (some entry))
    (result : core.result.Result MemoryState MemoryError)
    (hresult : UpsertSpec state entry limit.val result) : result = .Ok state := by
  cases result with
  | Ok next =>
    have heq := alloc.vec.Vec.ext _ _ (replace_or_append_idempotent hresult.2.2 hexisting)
    obtain ⟨hscope, _, _⟩ := hresult
    cases next
    cases state
    simp_all
  | Err error =>
    obtain ⟨i, hi, hkey, _, _⟩ := hexisting
    rcases hresult.2 with hlarge | ⟨_, habsent⟩
    · omega
    · exact (habsent i hi hi hkey).elim

private theorem event_base_eq (state : ValidatedState) (id topic : U32) (event before : Event)
    (hrecall : RecallSpec state.state.entries.val (.Event id) (some (EventEntry id event)))
    (hbase : EventBase state id topic before) : before = event := by
  rcases hbase with ⟨hnone, _⟩ | ⟨entry, hexisting, hp, _⟩
  · have := recall_spec_unique hnone hrecall
    contradiction
  · have heq := recall_spec_unique hexisting hrecall
    have heqEntry : entry = EventEntry id event := Option.some.inj heq
    rw [heqEntry] at hp
    exact (Payload.Event.inj hp).symm

/-- The public event transition preserves the entire snapshot on exact replay. -/
theorem observe_event_idempotent (state : ValidatedState) (id topic : U32) (event : Event)
    (observation : Observation) (evidence : alloc.vec.Vec SourceMetadata)
    (hc : CatalogValid evidence.val)
    (hcapacity : state.state.entries.val.length ≤ state.limit.val)
    (hrecall : RecallSpec state.state.entries.val (.Event id) (some (EventEntry id event)))
    (htopic : event.topic = topic) (hunique : UniqueBy event.observations.val Observation.id)
    (hmem : observation ∈ event.observations.val)
    (hsource : ValidSources observation.sources.val state.state.scope evidence.val) :
    observe_event state id topic observation evidence ⦃ result => result = .Ok state ⦄ := by
  apply WP.spec_mono (observe_event_spec state id topic observation evidence hc)
  intro result hresult
  cases result with
  | Ok updated =>
    obtain ⟨hlimit, _, before, after, hbase, hinsert, hupdate⟩ := hresult
    have hb := event_base_eq state id topic event before hrecall hbase
    subst before
    have ha := insert_replay_result event observation hunique hmem (.Ok after) hinsert
    have hea : after = event := core.result.Result.Ok.inj ha
    subst after
    have hstate := existing_entry_upsert_result state.state (EventEntry id event) state.limit
      hcapacity hrecall (.Ok updated.state) hupdate
    have hm : updated.state = state.state := core.result.Result.Ok.inj hstate
    have heq := validated_eq hlimit (congrArg MemoryState.scope hm) (congrArg (fun s => s.entries.val) hm)
    rw [heq]
  | Err error =>
    rcases hresult with hbad | hbad | hbad | hbad
    · exact (hbad hsource).elim
    · obtain ⟨entry, hexisting, hreason⟩ := hbad
      have heq := Option.some.inj (recall_spec_unique hexisting hrecall)
      subst entry
      rcases hreason with ⟨_, hkind⟩ | ⟨other, hp, hne, _⟩
      · exact (hkind event rfl).elim
      · have heq : event = other := Payload.Event.inj hp
        subst other
        exact (hne htopic).elim
    · obtain ⟨before, hbase, hinsert⟩ := hbad
      have hb := event_base_eq state id topic event before hrecall hbase
      subst before
      have heq := insert_replay_result event observation hunique hmem (.Err error) hinsert
      contradiction
    · obtain ⟨before, after, hbase, hinsert, _, hcap⟩ := hbad
      have hb := event_base_eq state id topic event before hrecall hbase
      subst before
      have hea : after = event := core.result.Result.Ok.inj
        (insert_replay_result event observation hunique hmem (.Ok after) hinsert)
      subst after
      obtain ⟨i, hi, hkey, _, _⟩ := hrecall
      rcases hcap with hlarge | ⟨_, habsent⟩
      · omega
      · exact (habsent i hi hi hkey).elim

/-- A record correction which already has the exact value is an immediate no-op. -/
theorem record_upsert_idempotent (state : ValidatedState) (id : U32) (record : Record)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val)
    (hcapacity : state.state.entries.val.length ≤ state.limit.val)
    (hexisting : RecallSpec state.state.entries.val (.Record id) (some (RecordEntry id record)))
    (hentry : ValidEntry (RecordEntry id record) state.state.scope evidence.val) :
    upsert_record state id record evidence ⦃ result => result = .Ok state ⦄ := by
  apply WP.spec_mono (upsert_record_spec state id record evidence hc)
  intro result hresult
  cases result with
  | Ok updated =>
    obtain ⟨hlimit, _, hupdate⟩ := hresult
    have hm : updated.state = state.state := core.result.Result.Ok.inj
      (existing_entry_upsert_result state.state (RecordEntry id record) state.limit hcapacity
        hexisting (.Ok updated.state) hupdate)
    have heq := validated_eq hlimit (congrArg MemoryState.scope hm) (congrArg (fun s => s.entries.val) hm)
    rw [heq]
  | Err _ =>
    rcases hresult with hbad | hbad
    · exact (hbad hentry).elim
    · obtain ⟨i, hi, hkey, _, _⟩ := hexisting
      rcases hbad with hlarge | ⟨_, habsent⟩
      · omega
      · exact (habsent i hi hi hkey).elim

/-- A successful record correction exposes the exact corrected record on lookup. -/
theorem record_read_after_write (state : ValidatedState) (id : U32) (record : Record)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val) :
    upsert_record state id record evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => agent_memory.recall updated (.Record id) ⦃ result => result = some (RecordEntry id record) ⦄ ⦄ := by
  apply WP.spec_mono (upsert_record_spec state id record evidence hc)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    have hwritten := replace_or_append_recall hresult.2.2.2.2
    apply WP.spec_mono (recall_spec updated (.Record id))
    intro value hvalue
    exact recall_spec_unique hvalue hwritten

/-- Successful event writes expose the updated event, including the supplied observation. -/
theorem event_read_after_write (state : ValidatedState) (id topic : U32) (observation : Observation)
    (evidence : alloc.vec.Vec SourceMetadata) (hc : CatalogValid evidence.val) :
    observe_event state id topic observation evidence ⦃ result =>
      match result with
      | .Err _ => True
      | .Ok updated => agent_memory.recall updated (.Event id) ⦃ result =>
          ∃ event, result = some (EventEntry id event) ∧ observation ∈ event.observations.val ⦄ ⦄ := by
  apply WP.spec_mono (observe_event_spec state id topic observation evidence hc)
  intro result hresult
  cases result with
  | Err _ => trivial
  | Ok updated =>
    obtain ⟨_, _, before, after, _, hinsert, hupdate⟩ := hresult
    have hwritten := replace_or_append_recall hupdate.2.2
    apply WP.spec_mono (recall_spec updated (.Event id))
    intro value hvalue
    exact ⟨after, recall_spec_unique hvalue hwritten, (inserted_observations_retained before after observation hinsert).1⟩

end MemoryProperties
