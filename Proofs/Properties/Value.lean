import Proofs.Properties.Validation

open Aeneas Aeneas.Std Result agent_memory MemorySpec

set_option warningAsError true

namespace MemoryProperties

private theorem result_eq_ok {α : Type} {m : Result α} {value : α}
    (h : m ⦃ result => result = value ⦄) : m = ok value := by
  cases m <;> simp_all [WP.spec_ok, WP.spec_vis, WP.spec_div]

private theorem vec_clone_identity {α : Type} (inst : core.clone.Clone α)
    (h : ∀ x, inst.clone x = ok x) (v : alloc.vec.Vec α) :
    alloc.vec.CloneVec.clone inst v = ok v := by
  apply result_eq_ok
  unfold alloc.vec.CloneVec.clone
  apply WP.spec_bind (Slice.clone_spec (by intro x _; exact h x))
  intro slice hs
  cases v
  simp_all

private theorem clone_u8 (v : alloc.vec.Vec U8) :
    alloc.vec.CloneVec.clone core.clone.CloneU8 v = ok v := by
  apply vec_clone_identity
  intro x
  rfl

private theorem clone_u32 (v : alloc.vec.Vec U32) :
    alloc.vec.CloneVec.clone core.clone.CloneU32 v = ok v := by
  apply vec_clone_identity
  intro x
  rfl

private theorem clone_profile (x : Profile) :
    Profile.Insts.CoreCloneClone.clone x = ok x := by
  cases x
  simp [Profile.Insts.CoreCloneClone.clone, clone_u32, lift, core.clone.impls.CloneU32.clone]

private theorem clone_observation (x : Observation) :
    Observation.Insts.CoreCloneClone.clone x = ok x := by
  cases x
  simp [Observation.Insts.CoreCloneClone.clone, clone_u8, clone_u32, lift,
    core.clone.impls.CloneU32.clone, core.clone.impls.CloneU64.clone, EventStatus.Insts.CoreCloneClone.clone]

private theorem clone_event (x : Event) : Event.Insts.CoreCloneClone.clone x = ok x := by
  have hvec (v : alloc.vec.Vec Observation) :
      alloc.vec.CloneVec.clone Observation.Insts.CoreCloneClone v = ok v :=
    vec_clone_identity _ clone_observation v
  cases x
  simp [Event.Insts.CoreCloneClone.clone, hvec, lift, core.clone.impls.CloneU32.clone]

private theorem clone_record (x : Record) : Record.Insts.CoreCloneClone.clone x = ok x := by
  cases x
  simp [Record.Insts.CoreCloneClone.clone, clone_u8, clone_u32]

private theorem clone_payload (x : Payload) : Payload.Insts.CoreCloneClone.clone x = ok x := by
  cases x <;> simp [Payload.Insts.CoreCloneClone.clone, clone_profile, clone_event, clone_record]

private theorem clone_entry (x : MemoryEntry) : MemoryEntry.Insts.CoreCloneClone.clone x = ok x := by
  cases x
  simp [MemoryEntry.Insts.CoreCloneClone.clone, MemoryKey.Insts.CoreCloneClone.clone, clone_payload]

private theorem clone_change (x : MemoryChange) : MemoryChange.Insts.CoreCloneClone.clone x = ok x := by
  cases x <;> simp [MemoryChange.Insts.CoreCloneClone.clone, ProfileKey.Insts.CoreCloneClone.clone,
    MemoryKey.Insts.CoreCloneClone.clone, clone_profile, clone_record, clone_observation,
    lift, core.clone.impls.CloneU32.clone]

@[step] theorem clone_event_spec (x : Event) :
    Event.Insts.CoreCloneClone.clone x ⦃ y => y = x ⦄ := by simp [clone_event]

@[step] theorem clone_entry_spec (x : MemoryEntry) :
    MemoryEntry.Insts.CoreCloneClone.clone x ⦃ y => y = x ⦄ := by simp [clone_entry]

@[step] theorem clone_change_spec (x : MemoryChange) :
    MemoryChange.Insts.CoreCloneClone.clone x ⦃ y => y = x ⦄ := by simp [clone_change]

private theorem all_zip_eq {α : Type} (inst : core.cmp.PartialEq α α)
    (cmp : ∀ a b, inst.eq a b ⦃ r => r = true ↔ a = b ⦄)
    (xs ys : List α) (hlen : xs.length = ys.length) :
    (List.zip xs ys).allM (fun (a, b) => inst.eq a b) ⦃ r => r = true ↔ xs = ys ⦄ := by
  induction xs generalizing ys with
  | nil =>
    cases ys <;> simp_all [WP.spec_ok, pure]
  | cons a rest ih =>
    cases ys with
    | nil => simp at hlen
    | cons b bs =>
      simp only [List.zip_cons_cons, List.allM_cons]
      apply WP.spec_bind (cmp a b)
      intro same hsame
      split
      · rename_i ht
        have heq := hsame.mp ht
        subst b
        apply WP.spec_mono (ih bs (by simpa using hlen))
        intro r hr
        simpa using hr
      · rename_i hf
        simp only [pure, WP.spec_ok]
        have hne : a ≠ b := fun heq => hf (hsame.mpr heq)
        simp [hne]

private theorem vec_eq_spec {α : Type} (inst : core.cmp.PartialEq α α)
    (cmp : ∀ a b, inst.eq a b ⦃ r => r = true ↔ a = b ⦄)
    (a b : alloc.vec.Vec α) :
    alloc.vec.partial_eq.PartialEqVec.eq inst a b ⦃ r => r = true ↔ a = b ⦄ := by
  unfold alloc.vec.partial_eq.PartialEqVec.eq
  split
  · rename_i hlen
    apply WP.spec_mono (all_zip_eq inst cmp a.val b.val hlen)
    intro r hr
    rw [hr, alloc.vec.Vec.eq_iff]
  · rename_i hlen
    simp only [WP.spec_ok, Bool.false_eq_true, false_iff]
    intro h
    exact (hlen (congrArg alloc.vec.Vec.length h)).elim

@[step] theorem vec_u8_eq_spec (a b : alloc.vec.Vec U8) :
    alloc.vec.partial_eq.PartialEqVec.eq core.cmp.PartialEqU8 a b ⦃ r => r = true ↔ a = b ⦄ := by
  apply vec_eq_spec
  intro x y
  simp [core.cmp.impls.PartialEqU8.eq]

@[step] theorem vec_u32_eq_spec (a b : alloc.vec.Vec U32) :
    alloc.vec.partial_eq.PartialEqVec.eq core.cmp.PartialEqU32 a b ⦃ r => r = true ↔ a = b ⦄ := by
  apply vec_eq_spec
  intro x y
  simp [core.cmp.impls.PartialEqU32.eq]

@[step] theorem event_status_eq_spec (a b : EventStatus) :
    EventStatus.Insts.CoreCmpPartialEqEventStatus.eq a b ⦃ r => r = true ↔ a = b ⦄ := by
  cases a <;> cases b <;> simp [EventStatus.Insts.CoreCmpPartialEqEventStatus.eq, EventStatus.read_discriminant]

@[step] theorem observation_eq_spec (a b : Observation) :
    Observation.Insts.CoreCmpPartialEqObservation.eq a b ⦃ r => r = true ↔ a = b ⦄ := by
  unfold Observation.Insts.CoreCmpPartialEqObservation.eq
  split
  · rename_i hid
    split
    · rename_i horder
      step as ⟨status, hstatus⟩
      split
      · rename_i htrue
        step as ⟨description, hdescription⟩
        split
        · rename_i hd
          apply WP.spec_mono (vec_u32_eq_spec a.sources b.sources)
          intro result hr
          rw [hr]
          cases a; cases b
          simp_all
        · rename_i hd
          cases a; cases b
          simp_all
      · rename_i hf
        cases a; cases b
        simp_all
    · rename_i horder
      cases a; cases b
      simp_all
  · rename_i hid
    cases a; cases b
    simp_all

end MemoryProperties
