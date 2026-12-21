module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.Vec.Basic
import all YianSafety.Stdlib.Vec.Allocation

/-! Sequential append contract derived from single-slot writes -/

namespace YianSafety

private def appendFrom (reserved source : VecState) (targetLen : Nat)
    (count : Nat) : VecState :=
  Nat.rec reserved
    (fun k ih =>
      match readSlotValue source k with
      | none => ih
      | some v =>
          let written := writeVecSlot ih (targetLen + k) v
          { written with len := targetLen + k + 1 })
    count

private theorem appendFrom_step_some (reserved source : VecState) (targetLen k : Nat)
    (v : Value) (hv : readSlotValue source k = some v) :
    appendFrom reserved source targetLen (Nat.succ k) =
      { writeVecSlot (appendFrom reserved source targetLen k) (targetLen + k) v with
          len := targetLen + k + 1 } := by
  simp only [appendFrom, hv]

private theorem appendFrom_step_none (reserved source : VecState) (targetLen k : Nat)
    (hv : readSlotValue source k = none) :
    appendFrom reserved source targetLen (Nat.succ k) =
      appendFrom reserved source targetLen k := by
  simp only [appendFrom, hv]

private theorem appendFrom_zero (reserved source : VecState) (targetLen : Nat) :
    appendFrom reserved source targetLen 0 = reserved := rfl

private structure AppendShape (reserved : VecState) (targetLen count : Nat)
    (vals : Nat → Value) (r : VecState) : Prop where
  cap : r.mem.cap = reserved.mem.cap
  memStride : r.mem.stride = reserved.mem.stride
  owner : r.mem.owner = reserved.mem.owner
  base : r.mem.base = reserved.mem.base
  objects : r.mem.state.objects = reserved.mem.state.objects
  token : r.token = reserved.token
  stride : r.stride = reserved.stride
  live : r.live = reserved.live
  slotAddr : ∀ i, r.mem.slotAddr i = reserved.mem.slotAddr i
  oldReadable : ∀ i, i < targetLen → reserved.mem.readable i → r.mem.readable i
  len : reserved.len = targetLen → r.len = targetLen + count
  outside : ∀ addr,
    (∀ j, j < count →
      addr ≠ reserved.mem.slotAddr (targetLen + j) ∧
        ∀ old, reserved.mem.state.storage addr = some old →
          ByteRange.disjoint ⟨addr, old.content.width⟩
            ⟨reserved.mem.slotAddr (targetLen + j), (vals j).width⟩) →
    r.mem.state.storage addr = reserved.mem.state.storage addr

private theorem appendFrom_shape (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (hwidth : ∀ j, j < count → (vals j).width = reserved.mem.stride) :
    AppendShape reserved targetLen count vals
      (appendFrom reserved source targetLen count) := by
  induction count with
  | zero =>
      refine
        { cap := rfl
          memStride := rfl
          owner := rfl
          base := rfl
          objects := rfl
          token := rfl
          stride := rfl
          live := rfl
          slotAddr := fun _ => rfl
          oldReadable := by intro i _ h; simpa [appendFrom_zero] using h
          len := by intro _; change reserved.len = targetLen + 0; omega
          outside := by intro _ _; rfl }
  | succ k ih =>
      have hprev := ih (fun j hj => hvals j (by omega)) (fun j hj => hwidth j (by omega))
      have hwidthk : (vals k).width = reserved.mem.stride := hwidth k (by omega)
      change AppendShape reserved targetLen (Nat.succ k) vals
        (appendFrom reserved source targetLen (Nat.succ k))
      rw [appendFrom_step_some reserved source targetLen k (vals k) (hvals k (by omega))]
      refine
        { cap := by simpa [writeVecSlot, writeSlot] using hprev.cap
          memStride := by simpa [writeVecSlot, writeSlot] using hprev.memStride
          owner := by simpa [writeVecSlot, writeSlot] using hprev.owner
          base := by simpa [writeVecSlot, writeSlot] using hprev.base
          objects := by simpa [writeVecSlot, writeSlot] using hprev.objects
          token := by simpa [writeVecSlot] using hprev.token
          stride := by simpa [writeVecSlot] using hprev.stride
          live := by simpa [writeVecSlot] using hprev.live
          slotAddr := by
            intro i
            simpa [writeVecSlot, writeSlot, SlotMemory.slotAddr] using hprev.slotAddr i
          oldReadable := by
            intro i hi hread
            have hwidthMem : (vals k).width =
                (appendFrom reserved source targetLen k).mem.stride := by
              rw [hwidthk, hprev.memStride]
            exact writeVecSlot_readable_other (v := appendFrom reserved source targetLen k)
              (i := targetLen + k) (j := i) (value := vals k) (by omega)
              hwidthMem (hprev.oldReadable i hi hread)
          len := by intro _; rfl
          outside := by
            intro addr hkeep
            have hprevOut := hprev.outside addr (fun j hj => hkeep j (by omega))
            have hne : (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k) ≠
                addr := by
              rw [hprev.slotAddr]
              exact (hkeep k (by omega)).1.symm
            have hdisj : ∀ old, (appendFrom reserved source targetLen k).mem.state.storage addr =
                some old →
                ByteRange.disjoint ⟨addr, old.content.width⟩
                  ⟨(appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k),
                    (vals k).width⟩ := by
              intro old hOld
              have hOldRes : reserved.mem.state.storage addr = some old := by
                rw [← hprevOut]
                exact hOld
              have hcond := (hkeep k (by omega)).2 old hOldRes
              simpa [hprev.slotAddr] using hcond
            have hwrite := writeVecSlot_storage_other
              (v := appendFrom reserved source targetLen k)
              (i := targetLen + k) (value := vals k) (addr := addr) hne hdisj
            change (writeVecSlot (appendFrom reserved source targetLen k)
              (targetLen + k) (vals k)).mem.state.storage addr =
                reserved.mem.state.storage addr
            exact hwrite.trans hprevOut }

private structure AppendFacts (reserved source : VecState) (targetLen count : Nat)
    (vals : Nat → Value) : Prop where
  inv : VecInv (appendFrom reserved source targetLen count)
  len : (appendFrom reserved source targetLen count).len = targetLen + count
  shape : AppendShape reserved targetLen count vals
      (appendFrom reserved source targetLen count)
  oldPrefix : ∀ i, i < targetLen →
    ∃ cellO cellN,
      reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellO ∧
      (appendFrom reserved source targetLen count).mem.state.storage
        (reserved.mem.slotAddr i) = some cellN ∧
      cellN.content = cellO.content ∧
      cellN.owner = (appendFrom reserved source targetLen count).mem.owner ∧
      (appendFrom reserved source targetLen count).mem.readable i
  newValues : ∀ j, j < count →
    ∃ cellS cellN,
      source.mem.state.storage (source.mem.slotAddr j) = some cellS ∧
      cellS.content = vals j ∧
      (appendFrom reserved source targetLen count).mem.state.storage
        ((appendFrom reserved source targetLen count).mem.slotAddr (targetLen + j)) =
          some cellN ∧
      cellN.content = vals j ∧
      cellN.owner = (appendFrom reserved source targetLen count).mem.owner ∧
      (appendFrom reserved source targetLen count).mem.readable (targetLen + j)

private theorem appendFrom_old_prefix (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hres : VecInv reserved) (hlen : reserved.len = targetLen)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (hwidth : ∀ j, j < count → (vals j).width = reserved.stride.bytes) :
    ∀ i, i < targetLen →
      ∃ cellO cellN,
        reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellO ∧
        (appendFrom reserved source targetLen count).mem.state.storage
          (reserved.mem.slotAddr i) = some cellN ∧
        cellN.content = cellO.content ∧
        cellN.owner = (appendFrom reserved source targetLen count).mem.owner ∧
        (appendFrom reserved source targetLen count).mem.readable i := by
  intro i hi
  have hwidthMem : ∀ j, j < count → (vals j).width = reserved.mem.stride := by
    intro j hj
    rw [hwidth j hj, ← hres.strideEq]
  have hshape := appendFrom_shape reserved source targetLen count vals hvals hwidthMem
  have hread := hres.prefix i (by omega)
  unfold SlotMemory.readable at hread
  rcases hread with ⟨hcap, hinit, cell, hcell, hvalid⟩
  have hiLen : i < reserved.len := by omega
  have hkeep : ∀ j, j < count →
      reserved.mem.slotAddr i ≠ reserved.mem.slotAddr (targetLen + j) ∧
        ∀ old, reserved.mem.state.storage (reserved.mem.slotAddr i) = some old →
          ByteRange.disjoint ⟨reserved.mem.slotAddr i, old.content.width⟩
            ⟨reserved.mem.slotAddr (targetLen + j), (vals j).width⟩ := by
    intro j hj
    constructor
    · exact slotAddr_ne reserved.mem (i := targetLen + j) (j := i) (by omega)
    · intro old hOld
      have hEq : old = cell := by
        rw [hcell] at hOld
        exact (Option.some.inj hOld).symm
      have hOldW : old.content.width = reserved.mem.stride := by
        rw [hEq]
        exact hvalid.2.1
      have hValsW : (vals j).width = reserved.mem.stride := hwidthMem j hj
      rw [hOldW, hValsW]
      exact slotAddr_intervals_disjoint reserved.mem (i := targetLen + j) (j := i) (by omega)
  have hstore := hshape.outside (reserved.mem.slotAddr i) hkeep
  refine ⟨cell, cell, hcell, ?_, rfl, ?_, ?_⟩
  · rw [hstore]
    exact hcell
  · rw [hshape.owner]
    exact hvalid.1
  · exact hshape.oldReadable i hi
      (by unfold SlotMemory.readable; exact ⟨hcap, hinit, cell, hcell, hvalid⟩)

private theorem appendFrom_spec (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hinv : VecInv reserved) (hlen : reserved.len = targetLen)
    (hcap : targetLen + count ≤ reserved.mem.cap)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (hwidth : ∀ j, j < count → (vals j).width = reserved.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced reserved.mem.state (vals j)) :
    AppendFacts reserved source targetLen count vals := by
  induction count with
  | zero =>
      have hwidthReserved : ∀ j, j < 0 → (vals j).width = reserved.mem.stride := by
        intro j hj; omega
      have hshape := appendFrom_shape reserved source targetLen 0 vals hvals hwidthReserved
      have hold := appendFrom_old_prefix reserved source targetLen 0 vals hinv hlen hvals hwidth
      refine ⟨?_, hshape.len hlen, hshape, hold, ?_⟩
      · rw [appendFrom_zero]
        exact hinv
      · intro j hj
        omega
  | succ k ih =>
      have hwidthReserved : ∀ j, j < Nat.succ k → (vals j).width = reserved.mem.stride := by
        intro j hj
        rw [hwidth j (by omega), ← hinv.strideEq]
      have hshape := appendFrom_shape reserved source targetLen (Nat.succ k) vals hvals hwidthReserved
      have hold := appendFrom_old_prefix reserved source targetLen (Nat.succ k) vals
        hinv hlen hvals hwidth
      have hprev := ih (by omega) (fun j hj => hvals j (by omega))
        (fun j hj => hwidth j (by omega)) (fun j hj => hsource j (by omega))
      have hshapePrev := hprev.shape
      have hstridePrev : (appendFrom reserved source targetLen k).stride = reserved.stride :=
        hshapePrev.stride
      have hindex : targetLen + k < (appendFrom reserved source targetLen k).mem.cap := by
        rw [hshapePrev.cap]; omega
      have hwidthk : (vals k).width = (appendFrom reserved source targetLen k).stride.bytes := by
        rw [hstridePrev]; exact hwidth k (by omega)
      have hwidthMem : (vals k).width = (appendFrom reserved source targetLen k).mem.stride :=
        hwidthk.trans hprev.inv.strideEq.symm
      have hsrcK : ValueSourced (appendFrom reserved source targetLen k).mem.state (vals k) :=
        (valueSourced_objects_eq hshapePrev.objects (vals k)).mpr (hsource k (by omega))
      have hwriteInv := writeVecSlot_preserves_inv hprev.inv hindex hwidthk hsrcK
      have hreadSelf : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).mem.readable (targetLen + k) :=
        writeVecSlot_readable_self hindex hwidthMem hsrcK
      have hwLen : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).len = targetLen + k := hprev.len
      have hspaceW : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).len <
          (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).mem.cap := by
        rw [hwLen]
        change targetLen + k < (appendFrom reserved source targetLen k).mem.cap
        exact hindex
      have hreadW : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).mem.readable
          (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).len := by
        rw [hwLen]
        exact hreadSelf
      have hfinal := lenSucc_preserves_inv hwriteInv hspaceW hreadW
      refine ⟨?_, hshape.len hlen, hshape, hold, ?_⟩
      · rw [appendFrom_step_some reserved source targetLen k (vals k) (hvals k (by omega))]
        rw [hwLen] at hfinal
        exact hfinal
      · intro j hj
        rw [appendFrom_step_some reserved source targetLen k (vals k) (hvals k (by omega))]
        by_cases hjk : j < k
        · obtain ⟨cellS, cellN, hS, hcS, hN, hcN, hown, hread⟩ := hprev.newValues j hjk
          refine ⟨cellS, cellN, hS, hcS, ?_, hcN, by simpa [writeVecSlot] using hown, ?_⟩
          · have hwidthV : (vals k).width =
                (appendFrom reserved source targetLen k).mem.stride := by
              rw [hwidthReserved k (by omega), ← hshapePrev.memStride]
            have hwidthOld : ∀ cell,
                (appendFrom reserved source targetLen k).mem.state.storage
                    ((appendFrom reserved source targetLen k).mem.slotAddr (targetLen + j)) =
                  some cell → cell.content.width =
                    (appendFrom reserved source targetLen k).mem.stride := by
              intro cell hCell
              have hEq : cell = cellN := by
                rw [hN] at hCell
                exact (Option.some.inj hCell).symm
              rw [hEq, hcN]
              rw [hwidth j (by omega), ← hinv.strideEq, ← hshapePrev.memStride]
            have hstore := writeVecSlot_storage_other_slot
              (v := appendFrom reserved source targetLen k)
              (i := targetLen + k) (j := targetLen + j) (value := vals k)
              (by omega) hwidthV hwidthOld
            simpa [writeVecSlot, writeSlot, SlotMemory.slotAddr] using hstore.trans hN
          · have hwidthV : (vals k).width =
                (appendFrom reserved source targetLen k).mem.stride := by
              rw [hwidthReserved k (by omega), ← hshapePrev.memStride]
            exact writeVecSlot_readable_other (v := appendFrom reserved source targetLen k)
              (i := targetLen + k) (j := targetLen + j) (value := vals k) (by omega)
              hwidthV hread
        · have hjeq : j = k := by omega
          subst j
          obtain ⟨cellS, hS, hcS⟩ := readSlotValue_some_storage (hvals k (by omega))
          let cellN : Cell :=
            { owner := (appendFrom reserved source targetLen k).mem.owner, content := vals k }
          refine ⟨cellS, cellN, hS, hcS, ?_, rfl, ?_, ?_⟩
          · have hpos : 0 < (vals k).width := by
              rw [hwidthReserved k (by omega), ← hshapePrev.memStride]
              exact (appendFrom reserved source targetLen k).mem.stridePos
            simpa [writeVecSlot, SlotMemory.slotAddr] using
              (writeVecSlot_storage_self (v := appendFrom reserved source targetLen k)
                (i := targetLen + k) (value := vals k) hpos)
          · rfl
          · simpa [writeVecSlot] using hreadSelf

/-- Inputs to `extend_from_slice`: the target before the call, the independent
source, the target buffer after a successful `reserve`, and the source values
that will be copied.  The source must be disjoint from both the reserved
buffer and the original target allocation so a reserve move cannot invalidate
an alias to the target. -/
private structure ExtendSetup (target source reserved : VecState)
    (count : Nat) (vals : Nat → Value) : Prop where
  targetInv : VecInv target
  sourceInv : VecInv source
  reservedInv : VecInv reserved
  countLeSource : count ≤ source.len
  reservedLen : reserved.len = target.len
  reservedCap : target.len + count ≤ reserved.mem.cap
  sourceDisjoint : byteRangesDisjoint source.mem.base
    (source.mem.cap * source.mem.stride)
    reserved.mem.base (reserved.mem.cap * reserved.mem.stride)
  sourceDisjointOld : byteRangesDisjoint source.mem.base
    (source.mem.cap * source.mem.stride)
    target.mem.base (target.mem.cap * target.mem.stride)
  oldPrefixReserved : ∀ i, i < target.len →
    ∃ cellT cellR,
      target.mem.state.storage (target.mem.slotAddr i) = some cellT ∧
      reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellR ∧
      cellR.content = cellT.content ∧ reserved.mem.readable i
  sourceValues : ∀ j, j < count → readSlotValue source j = some (vals j)
  sourceWidth : ∀ j, j < count → (vals j).width = reserved.stride.bytes
  sourceSourced : ∀ j, j < count → ValueSourced reserved.mem.state (vals j)

private theorem extend_spec_requires_independent_source
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (h : ExtendSetup target source reserved count vals) :
    byteRangesDisjoint source.mem.base (source.mem.cap * source.mem.stride)
      reserved.mem.base (reserved.mem.cap * reserved.mem.stride) :=
  h.sourceDisjoint

private theorem overlapping_source_cannot_use_extend_spec
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (hoverlap : ¬ byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      reserved.mem.base (reserved.mem.cap * reserved.mem.stride)) :
    ¬ ExtendSetup target source reserved count vals := by
  intro h
  exact hoverlap h.sourceDisjoint

private theorem overlapping_old_target_cannot_use_extend_spec
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (hoverlap : ¬ byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      target.mem.base (target.mem.cap * target.mem.stride)) :
    ¬ ExtendSetup target source reserved count vals := by
  intro h
  exact hoverlap h.sourceDisjointOld

private theorem extend_from_slice_contract
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (h : ExtendSetup target source reserved count vals) :
    VecInv (appendFrom reserved source target.len count) ∧
      (appendFrom reserved source target.len count).len = target.len + count ∧
      (∀ i, i < target.len →
        ∃ cellT cellR cellN,
          target.mem.state.storage (target.mem.slotAddr i) = some cellT ∧
          reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellR ∧
          (appendFrom reserved source target.len count).mem.state.storage
              ((appendFrom reserved source target.len count).mem.slotAddr i) = some cellN ∧
          cellN.content = cellT.content ∧
          (appendFrom reserved source target.len count).mem.readable i) ∧
      (∀ j, j < count →
        ∃ cellS cellN,
          source.mem.state.storage (source.mem.slotAddr j) = some cellS ∧
          (appendFrom reserved source target.len count).mem.state.storage
              ((appendFrom reserved source target.len count).mem.slotAddr (target.len + j)) =
                some cellN ∧
          cellN.content = cellS.content ∧
          (appendFrom reserved source target.len count).mem.readable (target.len + j)) ∧
      (∀ addr,
        (∀ j, j < count →
          addr ≠ reserved.mem.slotAddr (target.len + j) ∧
            ∀ old, reserved.mem.state.storage addr = some old →
              ByteRange.disjoint ⟨addr, old.content.width⟩
                ⟨reserved.mem.slotAddr (target.len + j), (vals j).width⟩) →
        (appendFrom reserved source target.len count).mem.state.storage addr =
          reserved.mem.state.storage addr) := by
  have hspec := appendFrom_spec reserved source target.len count vals h.reservedInv
    h.reservedLen h.reservedCap h.sourceValues h.sourceWidth h.sourceSourced
  refine ⟨hspec.inv, hspec.len, ?_, ?_, ?_⟩
  · intro i hi
    obtain ⟨cellO, cellN, hO, hN, hcontentO, _hownerN, hreadN⟩ := hspec.oldPrefix i hi
    obtain ⟨cellT, cellR, hT, hR, hcontentR, _⟩ := h.oldPrefixReserved i hi
    have hOR : cellO = cellR := by
      rw [hO] at hR
      injection hR
    have hN' : (appendFrom reserved source target.len count).mem.state.storage
        ((appendFrom reserved source target.len count).mem.slotAddr i) = some cellN := by
      rw [hspec.shape.slotAddr i]
      exact hN
    refine ⟨cellT, cellR, cellN, hT, hR, hN', ?_, hreadN⟩
    rw [hOR] at hcontentO
    exact hcontentO.trans hcontentR
  · intro j hj
    obtain ⟨cellS, cellN, hS, hcS, hN, hcN, _hownerN, hreadN⟩ := hspec.newValues j hj
    exact ⟨cellS, cellN, hS, hN, hcN.trans hcS.symm, hreadN⟩
  · intro addr hkeep
    exact hspec.shape.outside addr hkeep

private theorem extend_spec_zero_count_keeps_length
    {target source reserved : VecState} {vals : Nat → Value}
    (h : ExtendSetup target source reserved 0 vals) :
    (appendFrom reserved source target.len 0).len = target.len ∧
      appendFrom reserved source target.len 0 = reserved := by
  refine ⟨?_, appendFrom_zero reserved source target.len⟩
  rw [appendFrom_zero, h.reservedLen]

private theorem extend_spec_new_values_sourced
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (h : ExtendSetup target source reserved count vals) {j : Nat} (hj : j < count) :
    ∃ cellN,
      (appendFrom reserved source target.len count).mem.state.storage
          ((appendFrom reserved source target.len count).mem.slotAddr (target.len + j)) =
            some cellN ∧
        cellN.owner = (appendFrom reserved source target.len count).mem.owner ∧
        cellN.content.width = (appendFrom reserved source target.len count).mem.stride ∧
        ValueSourced (appendFrom reserved source target.len count).mem.state cellN.content := by
  have hspec := appendFrom_spec reserved source target.len count vals h.reservedInv
    h.reservedLen h.reservedCap h.sourceValues h.sourceWidth h.sourceSourced
  obtain ⟨cellS, cellN, _hS, hcS, hN, hcN, hown, _hread⟩ := hspec.newValues j hj
  have hwidth : cellN.content.width =
      (appendFrom reserved source target.len count).mem.stride := by
    rw [hspec.shape.memStride, h.reservedInv.strideEq, hcN]
    exact h.sourceWidth j hj
  have hsrcN : ValueSourced (appendFrom reserved source target.len count).mem.state
      cellN.content := by
    rw [hcN]
    exact (valueSourced_objects_eq hspec.shape.objects (vals j)).mpr
      (h.sourceSourced j hj)
  exact ⟨cellN, hN, hown, hwidth, hsrcN⟩

end YianSafety
