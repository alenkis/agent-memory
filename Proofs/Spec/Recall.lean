import Proofs.Spec.Profile

open Aeneas Aeneas.Std agent_memory

namespace MemorySpec

def SymbolMatches (filter : SymbolFilter) (value : U32) : Prop :=
  match filter with
  | .Any => True
  | .Exact expected => expected = value

def KeywordMatches (keywords : List U32) (filter : SymbolFilter) : Prop :=
  match filter with
  | .Any => True
  | .Exact keyword => keyword ∈ keywords

def TimeMatches (observations : List Observation) (filter : TimeFilter) : Prop :=
  match filter with
  | .Any => True
  | .Between start stop => ∃ observation ∈ observations,
      start ≤ observation.source_order ∧ observation.source_order ≤ stop

/-- Kind-specific filters are conjunctive, and inapplicable constraints reject the entry. -/
def Matches (entry : MemoryEntry) (query : RecallFilter) : Prop :=
  match entry.key, entry.payload with
  | .Profile key, .Profile _ =>
      (query.kind = .Any ∨ query.kind = .Profile) ∧ query.topic = .Any ∧
      query.keyword = .Any ∧ query.time = .Any ∧ SymbolMatches query.subject key.subject ∧
      SymbolMatches query.predicate key.predicate
  | .Event _, .Event event =>
      (query.kind = .Any ∨ query.kind = .Event) ∧ query.subject = .Any ∧
      query.predicate = .Any ∧ query.keyword = .Any ∧ SymbolMatches query.topic event.topic ∧
      TimeMatches event.observations.val query.time
  | .Record _, .Record record =>
      (query.kind = .Any ∨ query.kind = .Record) ∧ query.subject = .Any ∧
      query.predicate = .Any ∧ query.topic = .Any ∧ query.time = .Any ∧
      KeywordMatches record.keywords.val query.keyword
  | _, _ => False

noncomputable def MatchBool (query : RecallFilter) (entry : MemoryEntry) : Bool :=
  @decide (Matches entry query) (Classical.propDecidable _)

/-- Recall returns precisely the first matching entries in stable snapshot order. -/
def FilteredRecallSpec (state : ValidatedState) (query : RecallFilter)
    (result : alloc.vec.Vec MemoryEntry) : Prop :=
  result.val = (state.state.entries.val.filter (MatchBool query)).take query.limit.val

end MemorySpec
