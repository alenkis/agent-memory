import Proofs.Generated.AgentMemory

open Aeneas Aeneas.Std agent_memory

namespace MemorySpec

/-- All positions before `stop` have a different projected key. -/
def NoProjectedMatchBefore {α β : Type} (entries : List α) (keyOf : α → β)
    (key : β) (stop : Nat) : Prop :=
  ∀ i (h : i < entries.length), i < stop → keyOf entries[i] ≠ key

/-- Exact lookup selects the earliest occurrence of a key. -/
def FindProjectedSpec {α β : Type} (entries : List α) (keyOf : α → β)
    (key : β) (result : Option Usize) : Prop :=
  match result with
  | none => NoProjectedMatchBefore entries keyOf key entries.length
  | some index =>
    ∃ h : index.val < entries.length,
      keyOf entries[index.val] = key ∧ NoProjectedMatchBefore entries keyOf key index.val

abbrev NoMatchBefore (entries : List MemoryEntry) (key : MemoryKey) (stop : Nat) :=
  NoProjectedMatchBefore entries MemoryEntry.key key stop

abbrev FindSpec (entries : List MemoryEntry) (key : MemoryKey) (result : Option Usize) :=
  FindProjectedSpec entries MemoryEntry.key key result

/-- Missing keys have no entry; present keys expose their first entry. -/
def RecallSpec (entries : List MemoryEntry) (key : MemoryKey) (result : Option MemoryEntry) : Prop :=
  match result with
  | none => NoMatchBefore entries key entries.length
  | some entry =>
    ∃ (i : Nat) (h : i < entries.length),
      entries[i].key = key ∧ entries[i] = entry ∧ NoMatchBefore entries key i

/-- Pure specification of the common replace-or-append operation. -/
def ReplaceOrAppend (entries : List MemoryEntry) (entry : MemoryEntry)
    (updated : List MemoryEntry) : Prop :=
  (∃ (i : Nat) (h : i < entries.length),
    entries[i].key = entry.key ∧ NoMatchBefore entries entry.key i ∧
    updated = entries.set i entry) ∨
  (NoMatchBefore entries entry.key entries.length ∧ updated = entries ++ [entry])

/-- A capacity error means the existing snapshot or the proposed insertion is too large. -/
def CapacityError (entries : List MemoryEntry) (entry : MemoryEntry) (limit : Nat) : Prop :=
  entries.length > limit ∨
    (entries.length = limit ∧ NoMatchBefore entries entry.key entries.length)

/-- The common transition returns the precise expected change or a justified capacity error. -/
def UpsertSpec (state : MemoryState) (entry : MemoryEntry) (limit : Nat)
    (result : core.result.Result MemoryState MemoryError) : Prop :=
  match result with
  | .Err error => error = .CapacityExceeded ∧ CapacityError state.entries.val entry limit
  | .Ok updated =>
    updated.scope = state.scope ∧ updated.entries.val.length ≤ limit ∧
    ReplaceOrAppend state.entries.val entry updated.entries.val

/-- Projected keys identify at most one item. -/
def UniqueBy {α β : Type} (entries : List α) (keyOf : α → β) : Prop :=
  ∀ i j (hi : i < entries.length) (hj : j < entries.length),
    keyOf entries[i] = keyOf entries[j] → i = j

abbrev UniqueKeys (entries : List MemoryEntry) := UniqueBy entries MemoryEntry.key

end MemorySpec
