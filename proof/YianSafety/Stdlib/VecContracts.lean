module

public import YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.ReadContracts
import all YianSafety.Stdlib.Vec.Basic
import all YianSafety.Stdlib.Vec.Allocation
import all YianSafety.Stdlib.Vec.Operations
import all YianSafety.Stdlib.Vec.Bulk
import all YianSafety.Stdlib.Vec.Append
import all YianSafety.Stdlib.StringContracts

/-! # Vec contracts entry -/

namespace YianSafety

private def cellContentAt (m : SlotMemory) (i : Nat) : Value :=
  match m.state.storage (m.slotAddr i) with
  | some cell => cell.content
  | none => byteValue

private def callbackSource (r : CallbackRun) (n : Nat)
    (hlayout : BufferLayout r.after) : VecState :=
  { mem := r.after,
    token := r.after.owner.token,
    stride := ⟨r.after.stride, r.after.stridePos, hlayout.strideFits⟩,
    len := n,
    live := decide (0 < r.after.cap) }

private def callbackValues (r : CallbackRun) : Nat → Value :=
  fun j => cellContentAt r.after j

private theorem callbackSource_inv {r : CallbackRun} {n : Nat}
    (_hvalid : CallbackValid r) (hfresh : r.thisCallFresh n)
    (hlayout : BufferLayout r.after) :
    VecInv (callbackSource r n hlayout) := by
  refine ⟨rfl, rfl, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · exact hlayout.ownerBase
  · exact hlayout.ownerRequested
  · exact hlayout.heapMax
  · exact hlayout.addrFits
  · exact hfresh.1.1
  · exact hfresh.1.2
  · exact hlayout.initReadable
  · intro hcap0
    have hcap0' : r.after.cap = 0 := by simpa [callbackSource] using hcap0
    have hn0 : n = 0 := by
      have hle := hfresh.1.1
      omega
    refine ⟨hn0, ?_⟩
    change decide (0 < r.after.cap) = false
    rw [hcap0']
    decide
  · intro hpos
    have hpos' : 0 < r.after.cap := by simpa [callbackSource] using hpos
    change decide (0 < r.after.cap) = true
    rw [decide_eq_true_iff]
    exact hpos'

private theorem callbackSource_readSlotValue {r : CallbackRun} {n : Nat}
    (_hvalid : CallbackValid r) (hfresh : r.thisCallFresh n)
    (_hlayout : BufferLayout r.after) {j : Nat} (hj : j < n) :
    readSlotValue (callbackSource r n _hlayout) j = some (callbackValues r j) := by
  have hr := hfresh.1.2 j hj
  unfold SlotMemory.readable at hr
  rcases hr with ⟨_, _, cell, hcell, _⟩
  simp [readSlotValue, callbackSource, callbackValues, cellContentAt, hcell]

private theorem callbackSource_value_width {r : CallbackRun} {n : Nat}
    (_hvalid : CallbackValid r) (hfresh : r.thisCallFresh n)
    (_hlayout : BufferLayout r.after) {j : Nat} (hj : j < n)
    {targetStride : Nat} (hstride : targetStride = r.after.stride) :
    (callbackValues r j).width = targetStride := by
  have hr := hfresh.1.2 j hj
  unfold SlotMemory.readable at hr
  rcases hr with ⟨_, _, cell, hcell, hcellValid⟩
  rcases hcellValid with ⟨_, hwidth, _⟩
  have hv : callbackValues r j = cell.content := by
    simp [callbackValues, cellContentAt, hcell]
  rw [hv, hwidth]
  exact hstride.symm

/-! ### First append from an empty Vec with a pre-existing independent buffer

The allocator contract must not require global storage to be empty: callback
writes occur before the first positive append.  The following state has an
empty target Vec (`cap = 0`, `len = 0`) sharing storage with an independent
buffer holding one byte at address 0.  First allocation succeeds, preserves
the source cell, and appends a copy of the byte.
-/

private theorem vec_slot0_valid : 0 < HEAP_SLOT_COUNT := by
  unfold HEAP_SLOT_COUNT HEAP_LOCK_BASE LOCK_TABLE_SLOTS
  decide

private def vecSlot0 : Slot := ⟨0, vec_slot0_valid⟩

private def vecIssuedKey : Key := ⟨1, by unfold KEY_LIMIT; decide⟩

private theorem vec_advance_first : advance firstKey = some vecIssuedKey := by
  unfold advance firstKey vecIssuedKey
  rw [dite_eq_left (by unfold KEY_LIMIT; decide)]

private def vecIssuedHeap : HeapLocks :=
  setSlot initialHeapLocks vecSlot0 (.inUse vecIssuedKey)

private def vecIssuedToken : HeapToken := { slot := vecSlot0, key := vecIssuedKey }

private theorem vec_issue0 :
    issue initialHeapLocks vecSlot0 = some (vecIssuedHeap, vecIssuedToken) := by
  dsimp only [issue, initialHeapLocks, vecIssuedHeap, vecIssuedToken]
  rw [vec_advance_first]

private def firstAppendSourceMem : SlotMemory :=
  writeSlot emptyTwoSlot 0 byteValue

private theorem firstAppendSourceMem_readable0 : firstAppendSourceMem.readable 0 :=
  writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial

private def firstAppendSource : VecState :=
  { mem := firstAppendSourceMem,
    token := .static .literal firstKey,
    stride := stride1,
    len := 1,
    live := true }

private def firstAppendTargetMem : SlotMemory :=
  { emptyVecMem with state := firstAppendSourceMem.state }

private def firstAppendTarget : VecState :=
  { mem := firstAppendTargetMem,
    token := .static .literal firstKey,
    stride := stride1,
    len := 0,
    live := false }

private def firstAppendReservedOrigin : Origin :=
  { base := 0x2000, requested := 1, capacity := 1,
    requested_le_capacity := by decide }

private def firstAppendReservedState : State :=
  { firstAppendTargetMem.state with
      locks := { firstAppendTargetMem.state.locks with heap := vecIssuedHeap } }

private def firstAppendReservedMem : SlotMemory :=
  { state := firstAppendReservedState,
    owner := { origin := firstAppendReservedOrigin, token := .heap vecIssuedToken },
    base := 0x2000, stride := 1, stridePos := by decide,
    cap := 1, initialized := fun _ => False, written := fun _ => False }

private def firstAppendReserved : VecState :=
  { mem := firstAppendReservedMem,
    token := .heap vecIssuedToken,
    stride := stride1,
    len := 0,
    live := true }

private theorem firstAppendTarget_inv : VecInv firstAppendTarget := by
  refine
    { strideEq := rfl
      ownerToken := rfl
      ownerBase := rfl
      requested := rfl
      byteBound := by
        unfold firstAppendTarget firstAppendTargetMem emptyVecMem stride1 Stride.bytes
        decide
      addressBound := by
        unfold addressFits64 U64_LIMIT
        change 4096 + 0 * 1 < 18446744073709551616
        decide
      lenLeCap := by unfold firstAppendTarget; decide
      «prefix» := by intro i hi; simp [firstAppendTarget] at hi
      initialized := by intro i hi; simp [firstAppendTarget, firstAppendTargetMem, emptyVecMem] at hi
      empty := by intro _; exact ⟨rfl, rfl⟩
      positive := by intro h; simp [firstAppendTarget, firstAppendTargetMem, emptyVecMem] at h }

private theorem firstAppendSource_inv : VecInv firstAppendSource := by
  refine
    { strideEq := rfl
      ownerToken := rfl
      ownerBase := rfl
      requested := rfl
      byteBound := by
        unfold firstAppendSource firstAppendSourceMem emptyTwoSlot stride1 Stride.bytes
        decide
      addressBound := by
        unfold addressFits64 U64_LIMIT
        change 0 + 2 * 1 < 18446744073709551616
        decide
      lenLeCap := by unfold firstAppendSource firstAppendSourceMem; decide
      «prefix» := by
        intro i hi
        have hi0 : i = 0 := by simp [firstAppendSource] at hi; exact hi
        subst hi0
        exact firstAppendSourceMem_readable0
      initialized := by
        intro i hi
        unfold firstAppendSource firstAppendSourceMem writeSlot at hi
        simp [emptyTwoSlot] at hi
        subst hi
        exact firstAppendSourceMem_readable0
      empty := by
        intro h
        have hcap : firstAppendSource.mem.cap = 2 := rfl
        rw [hcap] at h
        omega
      positive := by intro _; rfl }

private theorem firstAppendSource_readSlotValue :
    readSlotValue firstAppendSource 0 = some byteValue := by
  have hstore : firstAppendSource.mem.state.storage 0 =
      some { owner := bufOwner, content := byteValue } := by
    unfold firstAppendSource firstAppendSourceMem writeSlot
    change (setStorageAt emptyTwoSlot.state.storage (emptyTwoSlot.slotAddr 0)
      { owner := emptyTwoSlot.owner, content := byteValue }) 0 = _
    have hslot : emptyTwoSlot.slotAddr 0 = 0 := rfl
    rw [hslot]
    unfold setStorageAt
    rw [ite_eq_left rfl]
    rfl
  unfold readSlotValue
  have hslot : firstAppendSource.mem.slotAddr 0 = 0 := rfl
  rw [hslot, hstore]

private theorem firstAppendReserved_inv : VecInv firstAppendReserved := by
  refine
    { strideEq := rfl
      ownerToken := rfl
      ownerBase := rfl
      requested := rfl
      byteBound := by
        unfold firstAppendReserved firstAppendReservedMem stride1 Stride.bytes
        decide
      addressBound := by
        unfold addressFits64 U64_LIMIT
        change 8192 + 1 * 1 < 18446744073709551616
        decide
      lenLeCap := by unfold firstAppendReserved; decide
      «prefix» := by intro i hi; simp [firstAppendReserved] at hi
      initialized := by
        intro i hi
        change False at hi
        exact False.elim hi
      empty := by
        intro h
        have hcap : firstAppendReserved.mem.cap = 1 := rfl
        rw [hcap] at h
        omega
      positive := by intro _; rfl }

private theorem firstAppendAllocate :
    AllocateResult firstAppendTarget firstAppendReserved 1 := by
  refine ⟨firstAppendTarget_inv, rfl, rfl, by decide, rfl, rfl, ?_, rfl, rfl,
    ?_, ?_, rfl, rfl, rfl, rfl, ?_, ?_, ?_, ?_, ?_⟩
  · intro h
    cases h
  · unfold U64_LIMIT
    decide
  · decide
  · unfold addressFits64 U64_LIMIT
    change 8192 + 1 * 1 < 18446744073709551616
    decide
  · intro i hi
    change False at hi
    exact False.elim hi
  · decide
  · intro addr _ _ _ _
    rfl
  · refine ⟨vecIssuedToken, vecIssuedHeap, vecSlot0, rfl, ?_, ?_⟩
    · change issue initialHeapLocks vecSlot0 = some (vecIssuedHeap, vecIssuedToken)
      exact vec_issue0
    · rfl

private theorem firstAppendReserveStep :
    ReserveStep firstAppendTarget firstAppendReserved 1 :=
  ReserveStep.grown (by decide) (GrowResult.allocate firstAppendAllocate) (by decide)

private theorem firstAppendReserved_sourceCell :
    ∃ cell, firstAppendReserved.mem.state.storage 0 = some cell ∧
      cell.content = byteValue := by
  have hpres := reserve_step_preserves_independent_source_cell
    (source := firstAppendSource) firstAppendReserveStep rfl
    (by unfold byteRangesDisjoint; simp [firstAppendSource, firstAppendTarget,
      firstAppendSourceMem, firstAppendTargetMem, emptyVecMem, emptyTwoSlot])
    (by unfold byteRangesDisjoint; simp [firstAppendSource, firstAppendReserved,
      firstAppendSourceMem, firstAppendReservedMem, emptyTwoSlot])
    (by simpa [firstAppendSource] using firstAppendSourceMem_readable0)
  obtain ⟨cell, hsource, hreserved⟩ := hpres
  obtain ⟨cellR, hR, hcR⟩ := readSlotValue_some_storage firstAppendSource_readSlotValue
  have hcellEq : cellR = cell := by
    rw [hR] at hsource
    injection hsource
  have hsourceAddr : firstAppendSource.mem.slotAddr 0 = 0 := rfl
  rw [hsourceAddr] at hreserved
  refine ⟨cell, hreserved, ?_⟩
  · rw [← hcellEq]
    exact hcR

private theorem firstAppendSetup :
    ExtendSetup firstAppendTarget firstAppendSource firstAppendReserved 1
      (fun _ => byteValue) := by
  refine ⟨firstAppendTarget_inv, firstAppendSource_inv, firstAppendReserved_inv,
    by decide, rfl, by decide, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold byteRangesDisjoint
    simp [firstAppendSource, firstAppendReserved, firstAppendSourceMem,
      firstAppendReservedMem, emptyTwoSlot]
  · unfold byteRangesDisjoint
    simp [firstAppendSource, firstAppendTarget, firstAppendSourceMem,
      firstAppendTargetMem, emptyVecMem, emptyTwoSlot]
  · intro i hi
    simp [firstAppendTarget] at hi
  · intro j hj
    have hj0 : j = 0 := by omega
    subst hj0
    exact firstAppendSource_readSlotValue
  · intro j hj
    rfl
  · intro j hj
    trivial

private theorem first_append_with_independent_buffer :
    ReserveStep firstAppendTarget firstAppendReserved 1 ∧
      (∃ cell, firstAppendReserved.mem.state.storage 0 = some cell ∧
        cell.content = byteValue) ∧
      (appendFrom firstAppendReserved firstAppendSource 0 1).len = 1 ∧
      ∃ cellN,
        (appendFrom firstAppendReserved firstAppendSource 0 1).mem.state.storage
            ((appendFrom firstAppendReserved firstAppendSource 0 1).mem.slotAddr 0) =
          some cellN ∧
        cellN.content = byteValue := by
  have hcontract := extend_from_slice_contract firstAppendSetup
  rcases hcontract with ⟨_, hlen, _, hnew, _⟩
  refine ⟨firstAppendReserveStep, firstAppendReserved_sourceCell, hlen, ?_⟩
  obtain ⟨cellS, cellN, hS, hN, hcN, _⟩ := hnew 0 (by decide)
  obtain ⟨cellR, hR, hcR⟩ := readSlotValue_some_storage firstAppendSource_readSlotValue
  have hcellEq : cellR = cellS := by
    have hS' : firstAppendSource.mem.state.storage
        (firstAppendSource.mem.slotAddr 0) = some cellS := by
      simpa [firstAppendSource, firstAppendSourceMem, SlotMemory.slotAddr] using hS
    rw [hR] at hS'
    injection hS'
  refine ⟨cellN, ?_, ?_⟩
  · simpa [firstAppendTarget] using hN
  · rw [hcN, ← hcellEq]
    exact hcR

/-- Compose one callback buffer result with `reserve` and
`extend_from_slice` under shared storage: the buffer and target observe the
same storage before reserve, the reserved state comes from an actual
`ReserveStep`, and the appended cells are shown to carry values whose final
write lies in this callback trace while the independent source buffer remains
unchanged. -/
private theorem extend_from_callback_round
    {target reserved : VecState} {r : CallbackRun} {n : Nat}
    (htargetInv : VecInv target)
    (hreserve : ReserveStep target reserved n)
    (hsharedStorage : target.mem.state.storage = r.after.state.storage)
    (_hresult : r.result = .ok n)
    (hvalid : CallbackValid r)
    (hfresh : r.thisCallFresh n)
    (hlayout : BufferLayout r.after)
    (hstride : reserved.stride.bytes = r.after.stride)
    (hscalar : ∀ j, j < n → ∃ w b, callbackValues r j = .scalar w b)
    (hdisjointReserved : byteRangesDisjoint r.after.base
      (r.after.cap * r.after.stride)
      reserved.mem.base (reserved.mem.cap * reserved.mem.stride))
    (hdisjointOld : byteRangesDisjoint r.after.base
      (r.after.cap * r.after.stride)
      target.mem.base (target.mem.cap * target.mem.stride)) :
    let source := callbackSource r n hlayout
    let result := appendFrom reserved source target.len n
    VecInv source ∧ VecInv reserved ∧ VecInv result ∧ result.len = target.len + n ∧
      (∀ i, i < target.len → ∃ cellT cellR cellN,
        target.mem.state.storage (target.mem.slotAddr i) = some cellT ∧
        reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellR ∧
        result.mem.state.storage (result.mem.slotAddr i) = some cellN ∧
        cellN.content = cellT.content ∧ result.mem.readable i) ∧
      (∀ j, j < n → ∃ cellS cellN v,
        r.after.state.storage (r.after.slotAddr j) = some cellS ∧
        result.mem.state.storage (result.mem.slotAddr (target.len + j)) = some cellN ∧
        cellN.content = cellS.content ∧
        cellS.content = v ∧ lastWriteValue r.trace j = some v ∧
        r.wrote j ∧ result.mem.readable (target.len + j)) ∧
      (∀ j, j < n →
        reserved.mem.state.storage (r.after.slotAddr j) =
            r.after.state.storage (r.after.slotAddr j) ∧
          result.mem.state.storage (r.after.slotAddr j) =
            r.after.state.storage (r.after.slotAddr j)) ∧
      (∀ addr,
        (∀ j, j < n →
          addr ≠ reserved.mem.slotAddr (target.len + j) ∧
            ∀ old, reserved.mem.state.storage addr = some old →
              ByteRange.disjoint ⟨addr, old.content.width⟩
                ⟨reserved.mem.slotAddr (target.len + j), (callbackValues r j).width⟩) →
        result.mem.state.storage addr = reserved.mem.state.storage addr) := by
  intro source result
  have hsourceInv : VecInv source := callbackSource_inv hvalid hfresh hlayout
  have hreservedInv : VecInv reserved := reserve_step_inv htargetInv hreserve
  have hoprefix : ∀ i, i < target.len →
      ∃ cellT cellR,
        target.mem.state.storage (target.mem.slotAddr i) = some cellT ∧
        reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellR ∧
        cellR.content = cellT.content ∧ reserved.mem.readable i :=
    reserve_step_prefix htargetInv hreserve
  have hsourceValues : ∀ j, j < n →
      readSlotValue source j = some (callbackValues r j) := by
    intro j hj
    exact callbackSource_readSlotValue hvalid hfresh hlayout hj
  have hsourceWidth : ∀ j, j < n →
      (callbackValues r j).width = reserved.stride.bytes := by
    intro j hj
    exact callbackSource_value_width hvalid hfresh hlayout hj hstride
  have hsourceSourced : ∀ j, j < n →
      ValueSourced reserved.mem.state (callbackValues r j) := by
    intro j hj
    obtain ⟨w, b, hv⟩ := hscalar j hj
    rw [hv]
    trivial
  have hsetup : ExtendSetup target source reserved n (callbackValues r) :=
    { targetInv := htargetInv
      sourceInv := hsourceInv
      reservedInv := hreservedInv
      countLeSource := Nat.le_refl n
      reservedLen := reserve_step_len_same hreserve
      reservedCap := reserve_step_capacity htargetInv hreserve
      sourceDisjoint := hdisjointReserved
      sourceDisjointOld := hdisjointOld
      oldPrefixReserved := hoprefix
      sourceValues := hsourceValues
      sourceWidth := hsourceWidth
      sourceSourced := hsourceSourced }
  have hcontract := extend_from_slice_contract hsetup
  rcases hcontract with ⟨hinv, hlen, hprefix, hnew, houtside⟩
  refine ⟨hsourceInv, hreservedInv, hinv, hlen, hprefix, ?_, ?_, ?_⟩
  · intro j hj
    obtain ⟨cellS, cellN, hS, hN, hcN, hreadN⟩ := hnew j hj
    have hS' : r.after.state.storage (r.after.slotAddr j) = some cellS := by
      simpa [source, callbackSource] using hS
    have hw : r.wrote j := hfresh.2 j hj
    obtain ⟨v, hlast⟩ := lastWriteValue_some_of_wroteIn hw
    have hst := (traceRuns_storage_lastWrite hvalid.runs j).1 v hlast
    rcases hst with ⟨cellR, hcellR, _, hcontentR⟩
    have hcellR' : r.after.state.storage (r.after.slotAddr j) = some cellR := by
      rw [traceRuns_slotAddr hvalid.runs j]
      exact hcellR
    have hcr : cellR = cellS := by
      rw [hcellR'] at hS'
      injection hS'
    have hcontentS : cellS.content = v := by
      rw [← hcr]
      exact hcontentR
    refine ⟨cellS, cellN, v, hS', ?_, hcN, hcontentS, hlast, hw, hreadN⟩
    simpa [result] using hN
  · intro j hj
    have hjCapAfter : j < r.after.cap := by
      have hle : n ≤ r.after.cap := hfresh.1.1
      omega
    have hreadSource : source.mem.readable j := by
      simpa [source, callbackSource] using hfresh.1.2 j hj
    have hpres := reserve_step_preserves_independent_source hreserve
      (source := source) hsharedStorage hdisjointOld hdisjointReserved hreadSource
    constructor
    · simpa [source, callbackSource] using hpres
    · have hresCap : target.len + n ≤ reserved.mem.cap :=
        reserve_step_capacity htargetInv hreserve
      have hout := houtside (source.mem.slotAddr j) (by
        intro i hi
        constructor
        · have hne := slotAddr_ne_of_disjoint (source := r.after) (target := reserved.mem)
            (i := target.len + i) hdisjointReserved hjCapAfter (by omega)
          simpa [source, callbackSource] using hne
        · intro old hOld
          have hOldAfter : r.after.state.storage (r.after.slotAddr j) = some old := by
            rw [hpres] at hOld
            simpa [source, callbackSource] using hOld
          have hreadJ := hfresh.1.2 j hj
          unfold SlotMemory.readable at hreadJ
          rcases hreadJ with ⟨_, _, cellJ, hcellJ, hvalidJ⟩
          have hOldIsCell : old = cellJ := by
            rw [hcellJ] at hOldAfter
            exact (Option.some.inj hOldAfter).symm
          have hOldWidth : old.content.width = r.after.stride := by
            rw [hOldIsCell]
            exact hvalidJ.2.1
          have hValWidth : (callbackValues r i).width = r.after.stride := by
            have hw := hsourceWidth i hi
            rw [hstride] at hw
            exact hw
          rw [hOldWidth, hValWidth]
          have hdisj := slot_intervals_disjoint_of_byteRangesDisjoint
            (m1 := r.after) (m2 := reserved.mem) (i := j) (j := target.len + i)
            hdisjointReserved hjCapAfter (by have := hresCap; omega)
          have hResStride : reserved.mem.stride = r.after.stride :=
            hreservedInv.strideEq.trans hstride
          simpa [source, callbackSource, hResStride] using hdisj)
      simpa [source, callbackSource, result] using hout.trans hpres
  · intro addr hkeep
    exact houtside addr hkeep

end YianSafety
