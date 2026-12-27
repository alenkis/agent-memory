import Proofs.Spec.Profile

open Aeneas Aeneas.Std agent_memory

namespace MemorySpec

/-- A property for each position in a prefix of a list. -/
def AllBefore {α : Type} (items : List α) (P : ∀ i, i < items.length → Prop)
    (stop : Nat) : Prop :=
  ∀ i (hi : i < items.length), i < stop → P i hi

/-- A key has no occurrence before its own position. -/
def FirstAt {α β : Type} (items : List α) (keyOf : α → β)
    (i : Nat) (hi : i < items.length) : Prop :=
  NoProjectedMatchBefore items keyOf (keyOf items[i]) i

/-- Source identifiers resolve unambiguously within an authoritative catalog. -/
def CatalogValid (evidence : List SourceMetadata) : Prop :=
  UniqueBy evidence SourceMetadata.id

/-- The caller attests the source's own scope and any additional grant. -/
def Eligible (source : SourceMetadata) (scope : U32) : Prop :=
  source.scope = scope ∨ source.grant = SourceGrant.AdditionalScope scope

/-- A reference is supported by actual eligible supplied metadata. -/
def EligibleRef (evidence : List SourceMetadata) (scope id : U32) : Prop :=
  ∃ source ∈ evidence, source.id = id ∧ Eligible source scope

/-- Every retained claim has at least one eligible source. -/
def ValidSources (sources : List U32) (scope : U32) (evidence : List SourceMetadata) : Prop :=
  sources ≠ [] ∧ ∀ source ∈ sources, EligibleRef evidence scope source

/-- Source order is primary, and observation ID breaks ties. -/
def OrderedBefore (a b : Observation) : Prop :=
  a.source_order < b.source_order ∨ (a.source_order = b.source_order ∧ a.id < b.id)

/-- An observation is ordered after its immediate predecessor if present. -/
def OrderedAt (observations : List Observation) (i : Nat) (hi : i < observations.length) : Prop :=
  ∀ hp : 0 < i, OrderedBefore (observations[i - 1]'(by omega)) observations[i]

/-- The entire imported timeline is nonempty, ordered, unique by ID and sourced. -/
def ValidEvent (event : Event) (scope : U32) (evidence : List SourceMetadata) : Prop :=
  let observations := event.observations.val
  observations ≠ [] ∧ UniqueBy observations Observation.id ∧
    (∀ i (hi : i < observations.length), OrderedAt observations i hi) ∧
    (∀ observation ∈ observations, ValidSources observation.sources.val scope evidence)

/-- Key kind and payload kind must agree. All retained payloads cite eligible sources. -/
def ValidEntry (entry : MemoryEntry) (scope : U32) (evidence : List SourceMetadata) : Prop :=
  match entry.key, entry.payload with
  | .Profile _, .Profile profile => ValidSources profile.sources.val scope evidence
  | .Event _, .Event event => ValidEvent event scope evidence
  | .Record _, .Record record =>
    record.gist.val ≠ [] ∧ ValidSources record.sources.val scope evidence
  | _, _ => False

/-- State validity relative to an attested eligible source catalog or its accumulated evidence. -/
def ValidState (state : MemoryState) (expectedScope : U32) (limit : Nat)
    (evidence : List SourceMetadata) : Prop :=
  state.scope = expectedScope ∧ state.entries.val.length ≤ limit ∧ UniqueKeys state.entries.val ∧
    (∀ entry ∈ state.entries.val, ValidEntry entry state.scope evidence)

/-- A validator succeeds exactly when the independent predicate holds. -/
def ValidationResult (valid : Prop) (result : core.result.Result Unit MemoryError) : Prop :=
  match result with
  | .Ok _ => valid
  | .Err _ => ¬ valid

/-- Import checks both the complete authoritative catalog and the snapshot invariant. -/
def SnapshotResult (state : MemoryState) (expectedScope : U32) (limit : Usize)
    (evidence : List SourceMetadata) (result : core.result.Result ValidatedState MemoryError) : Prop :=
  match result with
  | .Ok validated => validated.state = state ∧ validated.limit = limit ∧
    CatalogValid evidence ∧ ValidState state expectedScope limit.val evidence
  | .Err _ => ¬ (CatalogValid evidence ∧ ValidState state expectedScope limit.val evidence)

/-- A new profile has a single canonical identity independent of its value or evidence. -/
def ProfileEntry (key : ProfileKey) (profile : Profile) : MemoryEntry :=
  ⟨.Profile key, .Profile profile⟩

/-- A write justifies its new evidence and otherwise has the common transition semantics. -/
def ProfileUpdateResult (state : ValidatedState) (key : ProfileKey) (profile : Profile)
    (evidence : List SourceMetadata) (result : core.result.Result ValidatedState MemoryError) : Prop :=
  match result with
  | .Ok updated =>
    updated.limit = state.limit ∧ CatalogValid evidence ∧
    ValidSources profile.sources.val state.state.scope evidence ∧
    UpsertSpec state.state (ProfileEntry key profile) state.limit.val (.Ok updated.state)
  | .Err _ =>
    ¬ CatalogValid evidence ∨ ¬ ValidSources profile.sources.val state.state.scope evidence ∨
    CapacityError state.state.entries.val (ProfileEntry key profile) state.limit.val

end MemorySpec
