import Proofs.Spec.Validation

open Aeneas Aeneas.Std agent_memory

namespace MemorySpec

/-- Insertion occurs before the first observation which is not earlier. -/
def InsertionPosition (items : List Observation) (observation : Observation) (i : Nat) : Prop :=
  i ≤ items.length ∧
  (∀ j (hj : j < items.length), j < i → OrderedBefore items[j] observation) ∧
  (∀ hi : i < items.length, ¬ OrderedBefore items[i] observation)

/-- Old observation IDs cannot be silently reused for different content. -/
def FreshObservation (items : List Observation) (observation : Observation) : Prop :=
  ∀ old ∈ items, old.id ≠ observation.id

/-- An observation is either an exact replay or an insertion into the old timeline. -/
def InsertObservationResult (event : Event) (observation : Observation)
    (result : core.result.Result Event MemoryError) : Prop :=
  match result with
  | .Ok next => next.topic = event.topic ∧
    ((next = event ∧ observation ∈ event.observations.val) ∨
      (FreshObservation event.observations.val observation ∧
        ∃ i, InsertionPosition event.observations.val observation i ∧
          next.observations.val = event.observations.val.insertIdx i observation))
  | .Err (.ConflictingObservation id) => id = observation.id ∧
    ∃ old ∈ event.observations.val, old.id = id ∧ old ≠ observation
  | .Err .CapacityExceeded => FreshObservation event.observations.val observation ∧
      event.observations.val.length = Usize.max
  | .Err _ => False

/-- An existing timeline may be empty only while creating an event. -/
def TimelineValid (items : List Observation) (scope : U32) (evidence : List SourceMetadata) : Prop :=
  UniqueBy items Observation.id ∧
    (∀ i (hi : i < items.length), OrderedAt items i hi) ∧
    (∀ observation ∈ items, ValidSources observation.sources.val scope evidence)

/-- Event identity and topic are stable; a new event starts with an empty timeline. -/
def EventBase (state : ValidatedState) (id topic : U32) (event : Event) : Prop :=
  (RecallSpec state.state.entries.val (.Event id) none ∧ event.topic = topic ∧ event.observations.val = []) ∨
  (∃ entry, RecallSpec state.state.entries.val (.Event id) (some entry) ∧
      entry.payload = .Event event ∧ event.topic = topic)

def RecordEntry (id : U32) (record : Record) : MemoryEntry := ⟨.Record id, .Record record⟩
def EventEntry (id : U32) (event : Event) : MemoryEntry := ⟨.Event id, .Event event⟩

/-- An explicit record correction uses the same replace-or-append semantics as a profile. -/
def RecordUpdateResult (state : ValidatedState) (id : U32) (record : Record)
    (evidence : List SourceMetadata) (result : core.result.Result ValidatedState MemoryError) : Prop :=
  match result with
  | .Ok updated => updated.limit = state.limit ∧ ValidEntry (RecordEntry id record) state.state.scope evidence ∧
    UpsertSpec state.state (RecordEntry id record) state.limit.val (.Ok updated.state)
  | .Err _ => ¬ ValidEntry (RecordEntry id record) state.state.scope evidence ∨
      CapacityError state.state.entries.val (RecordEntry id record) state.limit.val

/-- The checked transition preserves event history and uses only new observation evidence. -/
def EventUpdateResult (state : ValidatedState) (id topic : U32) (observation : Observation)
    (evidence : List SourceMetadata) (result : core.result.Result ValidatedState MemoryError) : Prop :=
  match result with
  | .Ok updated => updated.limit = state.limit ∧
    ValidSources observation.sources.val state.state.scope evidence ∧
    ∃ before after, EventBase state id topic before ∧
      InsertObservationResult before observation (.Ok after) ∧
      UpsertSpec state.state (EventEntry id after) state.limit.val (.Ok updated.state)
  | .Err error =>
    ¬ ValidSources observation.sources.val state.state.scope evidence ∨
    (∃ entry, RecallSpec state.state.entries.val (.Event id) (some entry) ∧
      ((error = .KeyPayloadMismatch (.Event id) ∧ ∀ event, entry.payload ≠ .Event event) ∨
        (∃ event, entry.payload = .Event event ∧ event.topic ≠ topic ∧ error = .EventTopicMismatch id))) ∨
    (∃ before, EventBase state id topic before ∧ InsertObservationResult before observation (.Err error)) ∨
    (∃ before after, EventBase state id topic before ∧
      InsertObservationResult before observation (.Ok after) ∧
      error = .CapacityExceeded ∧ CapacityError state.state.entries.val (EventEntry id after) state.limit.val)

noncomputable def KeepKey (key : MemoryKey) (entry : MemoryEntry) : Bool :=
  @decide (entry.key ≠ key) (Classical.propDecidable _)

/-- Forget is a stable filtering operation, with identical behavior for absent keys. -/
def ForgetResult (state : ValidatedState) (key : MemoryKey) (updated : ValidatedState) : Prop :=
  updated.limit = state.limit ∧ updated.state.scope = state.state.scope ∧
    updated.state.entries.val = state.state.entries.val.filter (KeepKey key)

/-- The most recent explicit status; unspecified descriptive observations do not change it. -/
def CurrentStatusSpec (items : List Observation) (status : EventStatus) : Prop :=
  match status with
  | .Unspecified => ∀ item ∈ items, item.status = .Unspecified
  | _ => ∃ (i : Nat) (hi : i < items.length), items[i].status = status ∧
      ∀ j (hj : j < items.length), i < j → items[j].status = .Unspecified

/-- One abstract action has either its typed outcome or a validated change. -/
def ActionResult (state : ValidatedState) (change : MemoryChange) (evidence : List SourceMetadata)
    (result : core.result.Result ValidatedState MemoryError) : Prop :=
  match change with
  | .UpsertProfile key profile => ProfileUpdateResult state key profile evidence result
  | .UpsertRecord id record => RecordUpdateResult state id record evidence result
  | .ObserveEvent id topic observation => EventUpdateResult state id topic observation evidence result
  | .Forget key => match result with
    | .Ok updated => ForgetResult state key updated
    | .Err _ => False

/-- A trace of sequential successful actions, in original request order. -/
inductive Applied (evidence : List SourceMetadata) (initial : ValidatedState) :
    List MemoryChange → ValidatedState → Prop where
  | nil : Applied evidence initial [] initial
  | snoc {prior before change after} :
      Applied evidence initial prior before → ActionResult before change evidence (.Ok after) →
      Applied evidence initial (prior ++ [change]) after

/-- A rejected batch exposes only its error and exact failing index, never a partial state. -/
def BatchResult (initial : ValidatedState) (changes : List MemoryChange)
    (evidence : List SourceMetadata) (result : core.result.Result ValidatedState BatchError) : Prop :=
  match result with
  | .Ok updated => CatalogValid evidence ∧ Applied evidence initial changes updated
  | .Err (.Evidence _) => ¬ CatalogValid evidence
  | .Err (.Change index error) => CatalogValid evidence ∧
      ∃ (hi : index.val < changes.length) (before : ValidatedState),
        Applied evidence initial (changes.take index.val) before ∧
        ActionResult before changes[index.val] evidence (.Err error)

end MemorySpec
