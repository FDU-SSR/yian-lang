module

import YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.Vec.Basic
import all YianSafety.Stdlib.Vec.Allocation
import all YianSafety.Stdlib.Vec.Operations

/-! Non-overlapping copy and overlapping move contracts -/

namespace YianSafety

/-! ## Non-overlapping copies and overlapping moves (T011/T012) -/

private def slotRangesDisjoint (dest src count : Nat) : Prop :=
  dest + count ≤ src ∨ src + count ≤ dest

private structure SlotMoveSpec (before after : VecState) (dest src count : Nat) : Prop where
  within : dest + count ≤ before.mem.cap ∧ src + count ≤ before.mem.cap
  stride : after.mem.stride = before.mem.stride
  cap : after.mem.cap = before.mem.cap
  token : after.mem.owner.token = before.mem.owner.token
  copyFrame : ∀ j, j < count → ∀ cellS,
    before.mem.state.storage (before.mem.slotAddr (src + j)) = some cellS →
      after.mem.state.storage (after.mem.slotAddr (dest + j)) =
        some { cellS with owner := after.mem.owner } ∧
      after.mem.initialized (dest + j)
  untouched : ∀ addr, (∀ j, j < count → addr ≠ before.mem.slotAddr (dest + j)) →
    after.mem.state.storage addr = before.mem.state.storage addr
  initFrame : ∀ i, after.mem.initialized i →
    before.mem.initialized i ∨ ∃ j, j < count ∧ i = dest + j
  base : after.mem.base = before.mem.base
  owner : after.mem.owner = before.mem.owner
  lenSame : after.len = before.len
  strideField : after.stride = before.stride

private structure SlotCopySpec (before after : VecState) (dest src count : Nat) : Prop where
  move : SlotMoveSpec before after dest src count
  disjoint : slotRangesDisjoint dest src count

private theorem nonzero_overlap_not_copy_spec {before after : VecState}
    {dest src count : Nat} (hoverlap : ¬ slotRangesDisjoint dest src count) :
    ¬ SlotCopySpec before after dest src count := by
  intro h
  exact hoverlap h.disjoint

private theorem zero_count_no_destination_change {before after : VecState}
    {dest src : Nat} (h : SlotMoveSpec before after dest src 0) :
    after.mem.state.storage = before.mem.state.storage := by
  funext addr
  apply h.untouched
  intro j hj
  omega

private theorem move_dest_snapshot {before after : VecState} {dest src count j : Nat}
    {cellS : Cell} (h : SlotMoveSpec before after dest src count) (hj : j < count)
    (hcell : before.mem.state.storage (before.mem.slotAddr (src + j)) = some cellS) :
    after.mem.state.storage (after.mem.slotAddr (dest + j)) =
      some { cellS with owner := after.mem.owner } :=
  (h.copyFrame j hj cellS hcell).1

private theorem move_frame_outside_dest {before after : VecState} {dest src count : Nat}
    (h : SlotMoveSpec before after dest src count) {addr : Nat}
    (hnot : ∀ j, j < count → addr ≠ before.mem.slotAddr (dest + j)) :
    after.mem.state.storage addr = before.mem.state.storage addr :=
  h.untouched addr hnot

/-- `swap_remove` copies one full slot from `last` to `index` only when they
differ; the two point ranges are disjoint for every distinct slot index. -/
private theorem swap_remove_copy_ranges_disjoint (_before : VecState) {index last : Nat}
    (hne : index ≠ last) : slotRangesDisjoint index last 1 := by
  unfold slotRangesDisjoint
  omega

private theorem swap_remove_last_no_copy (before : VecState) (index : Nat)
    (_heq : index = before.len - 1) :
    ∃ after : VecState, after.len = before.len - 1 ∧
      after.mem.state.storage = before.mem.state.storage ∧
      after = { before with len := before.len - 1 } := by
  refine ⟨{ before with len := before.len - 1 }, rfl, rfl, rfl⟩

/-- Actual slot write followed by length publication. -/
private def insertWritten (shifted : VecState) (index : Nat) (value : Value) : VecState :=
  { writeVecSlot shifted index value with len := shifted.len + 1 }

private structure InsertStep (before shifted after : VecState) (index : Nat)
    (value : Value) : Prop where
  indexLe : index ≤ before.len
  tailMove : SlotMoveSpec before shifted (index + 1) index (before.len - index)
  shiftedLen : shifted.len = before.len
  capIndex : index < shifted.mem.cap
  width : value.width = shifted.stride.bytes
  source : ValueSourced shifted.mem.state value
  afterEq : after = insertWritten shifted index value

private inductive BulkFailure where
  | outOfBounds
  deriving DecidableEq

private def insertIndexCheck (len index : Nat) : Except BulkFailure Unit :=
  if index ≤ len then .ok () else .error .outOfBounds

private theorem insert_oob_rejected (len index : Nat) (h : len < index) :
    insertIndexCheck len index = .error .outOfBounds ∧
      ∀ {before shifted after : VecState} {value : Value},
        before.len = len → ¬ InsertStep before shifted after index value := by
  constructor
  · unfold insertIndexCheck
    rw [ite_eq_right (by omega)]
  · intro before shifted after value hlen hstep
    exact absurd (hlen ▸ hstep.indexLe) (by omega)

private theorem insert_step_len {before shifted after : VecState} {index : Nat}
    {value : Value} (h : InsertStep before shifted after index value) :
    after.len = before.len + 1 := by
  rw [h.afterEq]
  simp [insertWritten, h.shiftedLen]

private theorem insert_step_value {before shifted after : VecState} {index : Nat}
    {value : Value} (h : InsertStep before shifted after index value) :
    ∃ cell, after.mem.state.storage (after.mem.slotAddr index) = some cell ∧
      cell.content = value ∧ cell.owner = after.mem.owner := by
  rw [h.afterEq]
  refine ⟨{ owner := shifted.mem.owner, content := value }, ?_, rfl, ?_⟩
  · simpa [insertWritten, SlotMemory.slotAddr] using
      (writeVecSlot_storage_self (v := shifted) (i := index) (value := value))
  · rfl

private theorem insert_step_prefix {before shifted after : VecState} {index : Nat}
    {value : Value} (h : InsertStep before shifted after index value) {i : Nat}
    (hi : i < index) :
    after.mem.state.storage (after.mem.slotAddr i) =
      before.mem.state.storage (before.mem.slotAddr i) := by
  rw [h.afterEq]
  have hmove := h.tailMove
  have hbase := hmove.base
  have hstride := hmove.stride
  have hneSlot : shifted.mem.slotAddr i ≠ shifted.mem.slotAddr index :=
    slotAddr_ne shifted.mem (by omega)
  have hst : (writeVecSlot shifted index value).mem.state.storage
      ((writeVecSlot shifted index value).mem.slotAddr i) =
        shifted.mem.state.storage (shifted.mem.slotAddr i) := by
    have haddr : (writeVecSlot shifted index value).mem.slotAddr i =
        shifted.mem.slotAddr i := by
      unfold SlotMemory.slotAddr
      simp [writeVecSlot, writeSlot]
    rw [haddr]
    exact writeVecSlot_storage_other hneSlot.symm
  have hnotDest : ∀ j, j < before.len - index →
      shifted.mem.slotAddr i ≠ before.mem.slotAddr (index + 1 + j) := by
    intro j hj
    intro heq
    have hbeforeAddr : shifted.mem.slotAddr i = before.mem.slotAddr i := by
      unfold SlotMemory.slotAddr
      rw [hbase, hstride]
    have hdistinct : before.mem.slotAddr i ≠ before.mem.slotAddr (index + 1 + j) :=
      slotAddr_ne before.mem (by omega)
    exact hdistinct (hbeforeAddr.symm.trans heq)
  have hshiftedUntouched : shifted.mem.state.storage (shifted.mem.slotAddr i) =
      before.mem.state.storage (before.mem.slotAddr i) := by
    have hbeforeAddr : shifted.mem.slotAddr i = before.mem.slotAddr i := by
      unfold SlotMemory.slotAddr
      rw [hbase, hstride]
    have hun := hmove.untouched (before.mem.slotAddr i) (by
      intro j hj heq
      exact hnotDest j hj (hbeforeAddr.trans heq))
    rw [hbeforeAddr]
    exact hun
  have hfinal : (writeVecSlot shifted index value).mem.state.storage
      ((writeVecSlot shifted index value).mem.slotAddr i) =
        before.mem.state.storage (before.mem.slotAddr i) :=
    hst.trans hshiftedUntouched
  simpa [insertWritten] using hfinal

private theorem insert_step_tail {before shifted after : VecState} {index : Nat}
    {value : Value} (h : InsertStep before shifted after index value) {j : Nat}
    (hj : j < before.len - index) {cellS : Cell}
    (hcell : before.mem.state.storage (before.mem.slotAddr (index + j)) = some cellS) :
    after.mem.state.storage (after.mem.slotAddr (index + 1 + j)) =
      some { cellS with owner := after.mem.owner } := by
  have hmove := h.tailMove
  have hcopied := (hmove.copyFrame j hj cellS hcell).1
  have hbase := hmove.base
  have hstride := hmove.stride
  have hbeforeAddr : shifted.mem.slotAddr (index + 1 + j) =
      before.mem.slotAddr (index + 1 + j) := by
    unfold SlotMemory.slotAddr
    rw [hbase, hstride]
  have howner : shifted.mem.owner = after.mem.owner := by
    rw [h.afterEq]
    simp [insertWritten, writeVecSlot, writeSlot]
  rw [h.afterEq]
  change (writeVecSlot shifted index value).mem.state.storage
    ((writeVecSlot shifted index value).mem.slotAddr (index + 1 + j)) =
      some { cellS with owner := (insertWritten shifted index value).mem.owner }
  have hafterAddr : (writeVecSlot shifted index value).mem.slotAddr (index + 1 + j) =
      before.mem.slotAddr (index + 1 + j) := by
    unfold SlotMemory.slotAddr
    simp [writeVecSlot, writeSlot]
    rw [hbase, hstride]
  rw [hafterAddr]
  have hne : shifted.mem.slotAddr index ≠ before.mem.slotAddr (index + 1 + j) := by
    rw [← hbeforeAddr]
    exact slotAddr_ne shifted.mem (i := index + 1 + j) (j := index) (by omega)
  rw [writeVecSlot_storage_other hne]
  have hown' : shifted.mem.owner = (insertWritten shifted index value).mem.owner := by
    simp [insertWritten, writeVecSlot, writeSlot]
  rw [hown'] at hcopied
  rw [← hbeforeAddr]
  exact hcopied

private theorem insert_tail_zero_move {before shifted after : VecState} {index : Nat}
    {value : Value} (_h : InsertStep before shifted after index value)
    (htail : index = before.len) :
    before.len - index = 0 := by
  omega


private structure RemoveStep (before shifted after : VecState) (index : Nat)
    (returned : Value) : Prop where
  indexLt : index < before.len
  tailMove : SlotMoveSpec before shifted index (index + 1) (before.len - 1 - index)
  shiftedLen : shifted.len = before.len
  returnedRead : readSlotValue before index = some returned
  afterEq : after = { shifted with len := before.len - 1 }

private def removeIndexCheck (len index : Nat) : Except BulkFailure Unit :=
  if index < len then .ok () else .error .outOfBounds

private theorem remove_oob_rejected (len index : Nat) (h : len ≤ index) :
    removeIndexCheck len index = .error .outOfBounds ∧
      ∀ {before shifted after : VecState} {returned : Value},
        before.len = len → ¬ RemoveStep before shifted after index returned := by
  constructor
  · unfold removeIndexCheck
    rw [ite_eq_right (by omega)]
  · intro before shifted after returned hlen hstep
    exact absurd (hlen ▸ hstep.indexLt) (by omega)

private theorem remove_step_len {before shifted after : VecState} {index : Nat}
    {returned : Value} (h : RemoveStep before shifted after index returned) :
    after.len = before.len - 1 := by
  rw [h.afterEq]

private theorem remove_step_returned {before shifted after : VecState} {index : Nat}
    {returned : Value} (h : RemoveStep before shifted after index returned) :
    ∃ cell, before.mem.state.storage (before.mem.slotAddr index) = some cell ∧
      cell.content = returned :=
  readSlotValue_some_storage h.returnedRead

private theorem remove_step_tail {before shifted after : VecState} {index : Nat}
    {returned : Value} (h : RemoveStep before shifted after index returned) {j : Nat}
    (hj : j < before.len - 1 - index) {cellS : Cell}
    (hcell : before.mem.state.storage (before.mem.slotAddr (index + 1 + j)) = some cellS) :
    after.mem.state.storage (after.mem.slotAddr (index + j)) =
      some { cellS with owner := after.mem.owner } := by
  have hcopied := (h.tailMove.copyFrame j hj cellS hcell).1
  rw [h.afterEq]
  change shifted.mem.state.storage (shifted.mem.slotAddr (index + j)) =
    some { cellS with owner := shifted.mem.owner }
  exact hcopied

private theorem remove_tail_zero_move {before shifted after : VecState}
    {index : Nat} {returned : Value} (_h : RemoveStep before shifted after index returned)
    (htail : index = before.len - 1) :
    before.len - 1 - index = 0 := by
  omega

/-- `swap_remove`: either removing the last slot (no copy) or copying the
last slot content into `index` and then lowering the length. -/
private def swapRemoveAfter (before : VecState) (index : Nat) (lastValue : Value) :
    VecState :=
  { writeVecSlot before index lastValue with len := before.len - 1 }

private inductive SwapRemoveStep (before : VecState) (index : Nat) (returned : Value) :
    VecState → Prop
  | last (hpos : 0 < before.len) (hidx : index = before.len - 1)
      (hret : readSlotValue before index = some returned) :
      SwapRemoveStep before index returned { before with len := before.len - 1 }
  | copy (hlt : index < before.len - 1)
      (hret : readSlotValue before index = some returned)
      (lastCell : Cell)
      (hlast : before.mem.state.storage (before.mem.slotAddr (before.len - 1)) =
        some lastCell) :
      SwapRemoveStep before index returned
        (swapRemoveAfter before index lastCell.content)

private theorem swap_remove_step_len {before : VecState} {index : Nat} {returned : Value}
    {after : VecState} (h : SwapRemoveStep before index returned after) :
    after.len = before.len - 1 := by
  cases h with
  | last _ _ _ => rfl
  | copy _ _ _ => rfl

private theorem swap_remove_step_last_branch {before : VecState} {index : Nat}
    {returned : Value} {after : VecState} (h : SwapRemoveStep before index returned after)
    (hidx : index = before.len - 1) (_hpos : 0 < before.len) :
    after = { before with len := before.len - 1 } ∧
      after.mem.state.storage = before.mem.state.storage := by
  cases h with
  | last _ _ _ => exact ⟨rfl, rfl⟩
  | copy hlt _ _ _ => omega

private theorem swap_remove_step_copy_dest {before : VecState} {index : Nat}
    {returned : Value} {after : VecState} (h : SwapRemoveStep before index returned after)
    (hlt : index < before.len - 1) :
    ∃ cellS, before.mem.state.storage (before.mem.slotAddr (before.len - 1)) = some cellS ∧
      after.mem.state.storage (after.mem.slotAddr index) =
        some { cellS with owner := after.mem.owner } := by
  cases h with
  | last hpos hidx hret => omega
  | copy _ hret lastCell hlast =>
      refine ⟨lastCell, hlast, ?_⟩
      simpa [swapRemoveAfter, writeVecSlot, writeSlot, SlotMemory.slotAddr] using
        (writeVecSlot_storage_self (v := before) (i := index)
          (value := lastCell.content))

private theorem swap_remove_step_outside_untouched {before : VecState} {index : Nat}
    {returned : Value} {after : VecState} (h : SwapRemoveStep before index returned after)
    {addr : Nat} (hnot : addr ≠ before.mem.slotAddr index) :
    after.mem.state.storage addr = before.mem.state.storage addr := by
  cases h with
  | last _ _ _ => rfl
  | copy _ _ lastCell _ =>
      change (writeVecSlot before index lastCell.content).mem.state.storage addr =
        before.mem.state.storage addr
      have haddr : (writeVecSlot before index lastCell.content).mem.slotAddr index =
          before.mem.slotAddr index := by
        unfold SlotMemory.slotAddr
        simp [writeVecSlot, writeSlot]
      exact writeVecSlot_storage_other (v := before) (i := index)
        (value := lastCell.content) (addr := addr) hnot.symm

end YianSafety
