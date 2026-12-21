module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization

/-! Vec state, invariant, initialized prefix and single-slot write -/

namespace YianSafety

/-! ## Vec state and initialized prefix -/

private structure VecState where
  mem : SlotMemory
  token : Token
  stride : Stride
  len : Nat
  live : Bool

private def VecState.origin (v : VecState) : Origin := v.mem.owner.origin

private def VecState.readable (v : VecState) (i : Nat) : Prop :=
  v.mem.readable i

/-- Local Vec invariant: layout, identity, logical length bound, readable
initialized prefix, and initialized-only readable slots. -/
private structure VecInv (v : VecState) : Prop where
  strideEq : v.mem.stride = v.stride.bytes
  ownerToken : v.mem.owner.token = v.token
  ownerBase : v.mem.owner.origin.base = v.mem.base
  requested : v.mem.owner.origin.requested = v.mem.cap * v.stride.bytes
  byteBound : v.mem.cap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES
  addressBound : addressFits64 (v.mem.base + v.mem.cap * v.stride.bytes)
  lenLeCap : v.len ≤ v.mem.cap
  «prefix» : ∀ i, i < v.len → v.mem.readable i
  initialized : ∀ i, v.mem.initialized i → v.mem.readable i
  empty : v.mem.cap = 0 → v.len = 0 ∧ v.live = false
  positive : 0 < v.mem.cap → v.live = true

private def emptyVecOrigin : Origin :=
  { base := 0x1000, requested := 0, capacity := 0,
    requested_le_capacity := Nat.le_refl 0 }

private def emptyVecOwner : ObjectId :=
  { origin := emptyVecOrigin, token := .static .literal firstKey }

private def emptyVecMem : SlotMemory :=
  { state := initialState, owner := emptyVecOwner, base := 0x1000,
    stride := 1, stridePos := by decide, cap := 0,
    initialized := fun _ => False, written := fun _ => False }

private def emptyVec : VecState :=
  { mem := emptyVecMem, token := .static .literal firstKey, stride := stride1,
    len := 0, live := false }

private theorem emptyVec_inv : VecInv emptyVec := by
  refine
    { strideEq := rfl
      ownerToken := rfl
      ownerBase := rfl
      requested := rfl
      byteBound := by simp [emptyVec, emptyVecMem, stride1]
      addressBound := by unfold addressFits64 U64_LIMIT; simp [emptyVec, emptyVecMem]
      lenLeCap := by simp [emptyVec, emptyVecMem]
      «prefix» := by intro i hi; simp [emptyVec] at hi
      initialized := by intro i hi; simp [emptyVec, emptyVecMem] at hi
      empty := by intro _; simp [emptyVec, emptyVecMem]
      positive := by intro h; simp [emptyVec, emptyVecMem] at h }

private def writeVecSlot (v : VecState) (i : Nat) (value : Value) : VecState :=
  { v with mem := writeSlot v.mem i value }

private theorem writeVecSlot_storage_self {v : VecState} {i : Nat} {value : Value}
    (hwidth : 0 < value.width) :
    (writeVecSlot v i value).mem.state.storage
        ((writeVecSlot v i value).mem.slotAddr i) =
      some { owner := v.mem.owner, content := value } := by
  unfold writeVecSlot
  simpa [SlotMemory.slotAddr] using writeSlot_storage_self v.mem i value hwidth

private theorem writeVecSlot_storage_other {v : VecState} {i : Nat} {value : Value}
    {addr : Nat} (haddr : v.mem.slotAddr i ≠ addr)
    (hdisjoint : ∀ old, v.mem.state.storage addr = some old →
      ByteRange.disjoint ⟨addr, old.content.width⟩
        ⟨v.mem.slotAddr i, value.width⟩) :
    (writeVecSlot v i value).mem.state.storage addr = v.mem.state.storage addr := by
  unfold writeVecSlot
  exact writeSlot_storage_other v.mem i value (fun h => haddr h.symm) hdisjoint

private theorem writeVecSlot_storage_other_slot {v : VecState} {i j : Nat}
    {value : Value} (hij : j ≠ i) (hwidthV : value.width = v.mem.stride)
    (hwidthOld : ∀ cell, v.mem.state.storage (v.mem.slotAddr j) = some cell →
      cell.content.width = v.mem.stride) :
    (writeVecSlot v i value).mem.state.storage (v.mem.slotAddr j) =
      v.mem.state.storage (v.mem.slotAddr j) := by
  unfold writeVecSlot
  exact writeSlot_storage_other_slot v.mem i j value hij hwidthV hwidthOld

private theorem writeVecSlot_readable_self {v : VecState} {i : Nat} {value : Value}
    (hcap : i < v.mem.cap) (hwidth : value.width = v.mem.stride)
    (hsource : ValueSourced v.mem.state value) :
    (writeVecSlot v i value).readable i := by
  unfold VecState.readable
  unfold writeVecSlot
  exact writeSlot_readable_self v.mem i value hcap hwidth hsource

private theorem writeVecSlot_readable_other {v : VecState} {i j : Nat} {value : Value}
    (hij : j ≠ i) (hwidth : value.width = v.mem.stride) (h : v.mem.readable j) :
    (writeVecSlot v i value).readable j := by
  unfold VecState.readable
  unfold writeVecSlot
  exact writeSlot_readable_other v.mem i j value hij hwidth h

private theorem writeVecSlot_preserves_inv {v : VecState} {i : Nat} {value : Value}
    (hinv : VecInv v) (hcap : i < v.mem.cap)
    (hwidth : value.width = v.stride.bytes)
    (hsource : ValueSourced v.mem.state value) :
    VecInv (writeVecSlot v i value) := by
  have hwidthMem : value.width = v.mem.stride := by
    rw [hinv.strideEq]
    exact hwidth
  have hself : (writeVecSlot v i value).readable i :=
    writeVecSlot_readable_self hcap hwidthMem hsource
  have hother : ∀ j, j ≠ i → v.mem.readable j →
      (writeVecSlot v i value).readable j := by
    intro j hj hr
    exact writeVecSlot_readable_other hj hwidthMem hr
  have hinit : ∀ j, (writeVecSlot v i value).mem.initialized j →
      (writeVecSlot v i value).mem.readable j := by
    intro j hj
    have hj' : j = i ∨ v.mem.initialized j := by
      simpa [writeVecSlot, writeSlot] using hj
    rcases hj' with rfl | hold
    · exact hself
    · by_cases hji : j = i
      · subst j
        exact hself
      · exact hother j hji (hinv.initialized j hold)
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, hinit, ?_, ?_⟩
  · simpa [writeVecSlot] using hinv.strideEq
  · simpa [writeVecSlot] using hinv.ownerToken
  · simpa [writeVecSlot] using hinv.ownerBase
  · simpa [writeVecSlot] using hinv.requested
  · simpa [writeVecSlot] using hinv.byteBound
  · simpa [writeVecSlot] using hinv.addressBound
  · simpa [writeVecSlot] using hinv.lenLeCap
  · intro j hj
    by_cases hji : j = i
    · subst j
      exact hself
    · exact hother j hji (hinv.prefix j (by simpa [writeVecSlot] using hj))
  · intro hcapzero
    have h0 : v.mem.cap = 0 := by simpa [writeVecSlot] using hcapzero
    exact hinv.empty h0
  · intro hpos
    exact hinv.positive (by simpa [writeVecSlot] using hpos)

private theorem lenSucc_preserves_inv {v : VecState} (hinv : VecInv v)
    (hspace : v.len < v.mem.cap) (hread : v.mem.readable v.len) :
    VecInv { v with len := v.len + 1 } := by
  refine ⟨hinv.strideEq, hinv.ownerToken, hinv.ownerBase, hinv.requested,
    hinv.byteBound, hinv.addressBound, ?_, ?_, hinv.initialized, ?_, ?_⟩
  · change v.len + 1 ≤ v.mem.cap
    omega
  · intro i hi
    change i < v.len + 1 at hi
    by_cases hlt : i < v.len
    · exact hinv.prefix i hlt
    · have heq : i = v.len := by omega
      subst heq
      exact hread
  · intro hcapzero
    change v.mem.cap = 0 at hcapzero
    have hl0 := (hinv.empty hcapzero).1
    omega
  · intro hpos
    change 0 < v.mem.cap at hpos
    exact hinv.positive hpos


private def readSlotValue (v : VecState) (i : Nat) : Option Value :=
  match v.mem.state.storage (v.mem.slotAddr i) with
  | none => none
  | some cell => some cell.content

private theorem readSlotValue_some_storage {v : VecState} {i : Nat} {value : Value}
    (h : readSlotValue v i = some value) :
    ∃ cell, v.mem.state.storage (v.mem.slotAddr i) = some cell ∧
      cell.content = value := by
  unfold readSlotValue at h
  cases hstore : v.mem.state.storage (v.mem.slotAddr i) with
  | none => simp [hstore] at h
  | some cell =>
      have hc : cell.content = value := by simpa [hstore] using h
      exact ⟨cell, rfl, hc⟩

private theorem valueSourced_objects_eq {s1 s2 : State} (h : s1.objects = s2.objects)
    (v : Value) : ValueSourced s1 v ↔ ValueSourced s2 v := by
  cases v with
  | scalar width bits => simp [ValueSourced]
  | pointer view =>
      unfold ValueSourced ViewSourced
      rw [h]

private theorem readSlotValue_of_readable {v : VecState} {i : Nat}
    (h : v.mem.readable i) : ∃ value, readSlotValue v i = some value := by
  unfold SlotMemory.readable at h
  rcases h with ⟨_, _, cell, hcell, _⟩
  unfold readSlotValue
  rw [hcell]
  exact ⟨cell.content, rfl⟩

end YianSafety
