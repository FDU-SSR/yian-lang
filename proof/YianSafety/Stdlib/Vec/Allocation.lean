module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.Vec.Basic

/-! Vec allocation, resizing, reserve, release and independent source preservation -/

namespace YianSafety

/-! ## Allocation, resizing and release (T008) -/
private def storageCellDisjointFrom (state : State) (base len addr : Nat) : Prop :=
  ∀ cell, state.storage addr = some cell →
    ByteRange.disjoint ⟨addr, cell.content.width⟩ ⟨base, len⟩


private inductive ResizeFailure where
  | exceedsBounds
  deriving DecidableEq

private def resizeCheck (v : VecState) (newCap : Nat) : Except ResizeFailure Nat :=
  if newCap ≤ (U64_LIMIT - 1) / v.stride.bytes ∧
      newCap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES then
    .ok (newCap * v.stride.bytes)
  else
    .error .exceedsBounds

private theorem resize_overflow_rejected {v : VecState} {newCap : Nat}
    (h : ¬ (newCap ≤ (U64_LIMIT - 1) / v.stride.bytes ∧
      newCap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES)) :
    resizeCheck v newCap = .error .exceedsBounds := by
  unfold resizeCheck
  rw [ite_eq_right h]

private structure ResizeResult (old new : VecState) (newCap : Nat) : Prop where
  oldInv : VecInv old
  oldCapPos : 0 < old.mem.cap
  newCapPos : 0 < newCap
  newLen : new.len = old.len
  newStride : new.stride = old.stride
  newTokenNe : new.token ≠ old.token
  newCapEq : new.mem.cap = newCap
  newLive : new.live = true
  capGeLen : old.len ≤ newCap
  capBound : newCap ≤ (U64_LIMIT - 1) / old.stride.bytes
  byteBound : newCap * old.stride.bytes ≤ FAT_HEAP_MAX_BYTES
  memStride : new.mem.stride = new.stride.bytes
  ownerToken : new.mem.owner.token = new.token
  ownerBase : new.mem.owner.origin.base = new.mem.base
  ownerRequested : new.mem.owner.origin.requested = newCap * new.stride.bytes
  addrFits : addressFits64 (new.mem.base + newCap * new.stride.bytes)
  prefixValues : ∀ i, i < old.len →
    ∃ cellO cellN,
      old.mem.state.storage (old.mem.slotAddr i) = some cellO ∧
      new.mem.state.storage (new.mem.slotAddr i) = some cellN ∧
      cellN.content = cellO.content ∧
      cellN.owner = new.mem.owner ∧
      new.mem.readable i
  initCells : ∀ i, new.mem.initialized i → new.mem.readable i
  retired : new.mem.base ≠ old.mem.base
  oldCellsCleared : ∀ i, i < old.mem.cap →
      old.mem.state.storage (old.mem.slotAddr i) ≠ none →
        new.mem.state.storage (old.mem.slotAddr i) = none
  preservesOutside : ∀ addr,
      (∀ i, i < old.mem.cap → addr ≠ old.mem.slotAddr i) →
      (∀ i, i < new.mem.cap → addr ≠ new.mem.slotAddr i) →
      storageCellDisjointFrom old.mem.state old.mem.base
        (old.mem.cap * old.mem.stride) addr →
      storageCellDisjointFrom old.mem.state new.mem.base
        (new.mem.cap * new.mem.stride) addr →
      new.mem.state.storage addr = old.mem.state.storage addr
  allocationSequence : ∃ (hOld hNew : HeapToken) (midHeap finalHeap : HeapLocks)
      (slot : Slot),
    old.token = .heap hOld ∧ new.token = .heap hNew ∧
      issue old.mem.state.locks.heap slot = some (midHeap, hNew) ∧
      hOld.slot ≠ hNew.slot ∧
      release midHeap hOld = some finalHeap ∧
      new.mem.state.locks = { old.mem.state.locks with heap := finalHeap }

private theorem resize_result_inv {old new : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap) : VecInv new := by
  refine ⟨h.memStride, h.ownerToken, h.ownerBase, ?_,
    ?_, ?_, ?_, ?_, h.initCells, ?_, ?_⟩
  · rw [h.newCapEq]
    exact h.ownerRequested
  · rw [h.newCapEq, h.newStride]
    exact h.byteBound
  · rw [h.newCapEq]
    exact h.addrFits
  · rw [h.newLen, h.newCapEq]
    exact h.capGeLen
  · intro i hi
    rw [h.newLen] at hi
    obtain ⟨cellO, cellN, hO, hN, hc, hown, hread⟩ := h.prefixValues i hi
    exact hread
  · intro hcapzero
    have hpos := h.newCapPos
    have hcap : new.mem.cap = newCap := h.newCapEq
    omega
  · intro _; exact h.newLive

private theorem resize_preserves_prefix {old new : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap) :
    VecInv new ∧ new.len = old.len ∧
      ∀ i, i < old.len → ∃ cellO cellN,
        old.mem.state.storage (old.mem.slotAddr i) = some cellO ∧
        new.mem.state.storage (new.mem.slotAddr i) = some cellN ∧
        cellN.content = cellO.content ∧ new.mem.readable i :=
  ⟨resize_result_inv h, h.newLen, fun i hi => by
    obtain ⟨cellO, cellN, hO, hN, hcontent, _, hread⟩ := h.prefixValues i hi
    exact ⟨cellO, cellN, hO, hN, hcontent, hread⟩⟩

private theorem resize_old_token_retired {old new : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap) : ¬ live new.mem.state.locks old.token := by
  rcases h.allocationSequence with
    ⟨hOld, hNew, midHeap, finalHeap, slot, hOldTok, hNewTok, hissue, hne, hrelease,
      hnewLocks⟩
  have hnot := release_old_not_live hrelease
  unfold live heapLive
  rw [hOldTok, hnewLocks]
  exact hnot

private theorem resize_new_token_live {old new : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap) : live new.mem.state.locks new.token := by
  rcases h.allocationSequence with
    ⟨hOld, hNew, midHeap, finalHeap, slot, hOldTok, hNewTok, hissue, hne, hrelease,
      hnewLocks⟩
  have hliveMid : heapLive midHeap hNew := issue_live hissue
  have hsame : finalHeap hNew.slot = midHeap hNew.slot := by
    have hrel := release_other_unchanged hrelease (hne.symm)
    -- hOld.slot ≠ hNew.slot gives hNew.slot ≠ hOld.slot
    exact hrel
  rw [hNewTok]
  change (new.mem.state.locks.heap hNew.slot).key = hNew.key
  have hheap : new.mem.state.locks.heap = finalHeap := by rw [hnewLocks]
  rw [hheap]
  unfold heapLive at hliveMid
  rw [hsame]
  exact hliveMid

private theorem resize_old_alias_fails {old new : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap) {i : Nat}
    (hold : old.mem.readable i) :
    new.mem.state.storage (old.mem.base + i * old.mem.stride) = none ∧
      ¬ live new.mem.state.locks old.token := by
  constructor
  · unfold SlotMemory.readable at hold
    rcases hold with ⟨hlt, _, cell, hcell, _⟩
    apply h.oldCellsCleared i hlt
    change old.mem.state.storage (old.mem.slotAddr i) ≠ none
    rw [hcell]
    simp
  · exact resize_old_token_retired h

private structure AllocateResult (old new : VecState) (newCap : Nat) : Prop where
  oldInv : VecInv old
  oldCapZero : old.mem.cap = 0
  oldLenZero : old.len = 0
  newCapPos : 0 < newCap
  newLen : new.len = 0
  newStride : new.stride = old.stride
  newTokenNe : new.token ≠ old.token
  newCapEq : new.mem.cap = newCap
  newLive : new.live = true
  capBound : newCap ≤ (U64_LIMIT - 1) / old.stride.bytes
  byteBound : newCap * old.stride.bytes ≤ FAT_HEAP_MAX_BYTES
  memStride : new.mem.stride = new.stride.bytes
  ownerToken : new.mem.owner.token = new.token
  ownerBase : new.mem.owner.origin.base = new.mem.base
  ownerRequested : new.mem.owner.origin.requested = newCap * new.stride.bytes
  addrFits : addressFits64 (new.mem.base + newCap * new.stride.bytes)
  initCells : ∀ i, new.mem.initialized i → new.mem.readable i
  retired : new.mem.base ≠ old.mem.base
  preservesOutside : ∀ addr,
      (∀ i, i < old.mem.cap → addr ≠ old.mem.slotAddr i) →
      (∀ i, i < new.mem.cap → addr ≠ new.mem.slotAddr i) →
      storageCellDisjointFrom old.mem.state old.mem.base
        (old.mem.cap * old.mem.stride) addr →
      storageCellDisjointFrom old.mem.state new.mem.base
        (new.mem.cap * new.mem.stride) addr →
      new.mem.state.storage addr = old.mem.state.storage addr
  allocationSequence : ∃ (hNew : HeapToken) (midHeap : HeapLocks) (slot : Slot),
    new.token = .heap hNew ∧
      issue old.mem.state.locks.heap slot = some (midHeap, hNew) ∧
      new.mem.state.locks = { old.mem.state.locks with heap := midHeap }

private theorem allocate_result_inv {old new : VecState} {newCap : Nat}
    (h : AllocateResult old new newCap) : VecInv new := by
  refine ⟨h.memStride, h.ownerToken, h.ownerBase, ?_,
    ?_, ?_, ?_, ?_, h.initCells, ?_, ?_⟩
  · rw [h.newCapEq]
    exact h.ownerRequested
  · rw [h.newCapEq, h.newStride]
    exact h.byteBound
  · rw [h.newCapEq]
    exact h.addrFits
  · rw [h.newLen, h.newCapEq]
    exact Nat.zero_le _
  · intro i hi
    rw [h.newLen] at hi
    omega
  · intro hcapzero
    have hpos := h.newCapPos
    have hcap : new.mem.cap = newCap := h.newCapEq
    omega
  · intro _; exact h.newLive

private inductive GrowResult (old new : VecState) (newCap : Nat) : Prop
  | allocate (h : AllocateResult old new newCap) : GrowResult old new newCap
  | realloc (h : ResizeResult old new newCap) : GrowResult old new newCap

private theorem grow_result_inv {old new : VecState} {newCap : Nat}
    (h : GrowResult old new newCap) : VecInv new := by
  cases h with
  | allocate ha => exact allocate_result_inv ha
  | realloc hr => exact resize_result_inv hr

private theorem grow_result_preserves_outside {old new : VecState} {newCap : Nat}
    (h : GrowResult old new newCap) {addr : Nat}
    (hOld : ∀ i, i < old.mem.cap → addr ≠ old.mem.slotAddr i)
    (hNew : ∀ i, i < new.mem.cap → addr ≠ new.mem.slotAddr i)
    (hdOld : storageCellDisjointFrom old.mem.state old.mem.base
      (old.mem.cap * old.mem.stride) addr)
    (hdNew : storageCellDisjointFrom old.mem.state new.mem.base
      (new.mem.cap * new.mem.stride) addr) :
    new.mem.state.storage addr = old.mem.state.storage addr := by
  cases h with
  | allocate ha => exact ha.preservesOutside addr hOld hNew hdOld hdNew
  | realloc hr => exact hr.preservesOutside addr hOld hNew hdOld hdNew

private theorem grow_result_len {old new : VecState} {newCap : Nat}
    (h : GrowResult old new newCap) : new.len = old.len := by
  cases h with
  | allocate ha => rw [ha.newLen, ha.oldLenZero]
  | realloc hr => exact hr.newLen

private theorem grow_result_prefix {old new : VecState} {newCap : Nat}
    (h : GrowResult old new newCap) :
    ∀ i, i < old.len → ∃ cellO cellN,
      old.mem.state.storage (old.mem.slotAddr i) = some cellO ∧
      new.mem.state.storage (new.mem.slotAddr i) = some cellN ∧
      cellN.content = cellO.content ∧ new.mem.readable i := by
  intro i hi
  cases h with
  | allocate ha =>
      rw [ha.oldLenZero] at hi
      omega
  | realloc hr =>
      obtain ⟨cellO, cellN, hO, hN, hc, _, hr'⟩ := hr.prefixValues i hi
      exact ⟨cellO, cellN, hO, hN, hc, hr'⟩

private inductive ReserveStep : VecState → VecState → Nat → Prop
  | noGrowth {before : VecState} {additional : Nat}
      (hfit : additional ≤ before.mem.cap - before.len) :
      ReserveStep before before additional
  | grown {before after : VecState} {additional : Nat}
      (hneed : before.mem.cap - before.len < additional)
      {newCap : Nat} (hgrow : GrowResult before after newCap)
      (hcap : before.len + additional ≤ after.mem.cap) :
      ReserveStep before after additional

private theorem reserve_step_inv {before after : VecState} {additional : Nat}
    (hinv : VecInv before) (h : ReserveStep before after additional) :
    VecInv after := by
  cases h with
  | noGrowth _ => exact hinv
  | grown _ hgrow _ => exact grow_result_inv hgrow

private theorem reserve_step_len_same {before after : VecState} {additional : Nat}
    (h : ReserveStep before after additional) : after.len = before.len := by
  cases h with
  | noGrowth _ => rfl
  | grown _ hgrow _ => exact grow_result_len hgrow

private theorem reserve_step_capacity {before after : VecState} {additional : Nat}
    (hinv : VecInv before) (h : ReserveStep before after additional) :
    before.len + additional ≤ after.mem.cap := by
  cases h with
  | noGrowth hfit =>
      rcases hinv with ⟨_, _, _, _, _, _, hlenle, _, _, _, _⟩
      omega
  | grown _ _ hcap => exact hcap

private theorem reserve_step_storage_outside {before after : VecState} {additional : Nat}
    (h : ReserveStep before after additional) {addr : Nat}
    (hOld : ∀ i, i < before.mem.cap → addr ≠ before.mem.slotAddr i)
    (hNew : ∀ i, i < after.mem.cap → addr ≠ after.mem.slotAddr i)
    (hdOld : storageCellDisjointFrom before.mem.state before.mem.base
      (before.mem.cap * before.mem.stride) addr)
    (hdNew : storageCellDisjointFrom before.mem.state after.mem.base
      (after.mem.cap * after.mem.stride) addr) :
    after.mem.state.storage addr = before.mem.state.storage addr := by
  cases h with
  | noGrowth _ => rfl
  | grown _ hgrow _ => exact grow_result_preserves_outside hgrow hOld hNew hdOld hdNew

private theorem reserve_step_prefix {before after : VecState} {additional : Nat}
    (hinv : VecInv before) (h : ReserveStep before after additional) :
    ∀ i, i < before.len → ∃ cellO cellN,
      before.mem.state.storage (before.mem.slotAddr i) = some cellO ∧
      after.mem.state.storage (after.mem.slotAddr i) = some cellN ∧
      cellN.content = cellO.content ∧ after.mem.readable i := by
  intro i hi
  cases h with
  | noGrowth _ =>
      rcases hinv with ⟨_, _, _, _, _, _, _, hprefix, _, _, _⟩
      have hr := hprefix i hi
      unfold SlotMemory.readable at hr
      obtain ⟨_, _, cell, hcell, hcellValid⟩ := hr
      exact ⟨cell, cell, hcell, hcell, rfl, hprefix i hi⟩
  | grown _ hgrow _ =>
      exact grow_result_prefix hgrow i hi

private theorem no_growth_reserve_is_identity {before after : VecState} {additional : Nat}
    (h : ReserveStep before after additional)
    (hfit : additional ≤ before.mem.cap - before.len) :
    after = before ∧ after.mem.state.storage = before.mem.state.storage ∧
      after.token = before.token ∧
      (∀ i, after.mem.readable i ↔ before.mem.readable i) := by
  have heq : after = before := by
    cases h with
    | noGrowth _ => rfl
    | grown hneed _ _ => omega
  refine ⟨heq, by rw [heq], by rw [heq], ?_⟩
  intro i
  rw [heq]

private structure ReleaseResult (old after : VecState) : Prop where
  oldInv : VecInv old
  capZero : after.mem.cap = 0
  lenZero : after.len = 0
  cleared : ∀ i, i < old.mem.cap →
    after.mem.state.storage (old.mem.base + i * old.mem.stride) = none
  releaseSequence : ∃ (token : HeapToken) (heap' : HeapLocks),
    old.token = .heap token ∧
      release old.mem.state.locks.heap token = some heap' ∧
      after.mem.state.locks = { old.mem.state.locks with heap := heap' }

private theorem release_old_token_retired {old after : VecState}
    (h : ReleaseResult old after) :
    ¬ live after.mem.state.locks old.token := by
  rcases h.releaseSequence with ⟨token, heap', htok, hrel, hlocks⟩
  have hnot := release_old_not_live hrel
  rw [htok]
  unfold live heapLive
  change ¬ heapLive after.mem.state.locks.heap token
  rw [hlocks]
  -- after locks' heap projection is heap'
  change ¬ heapLive heap' token
  exact hnot

private theorem release_makes_old_slots_unreadable {old after : VecState}
    (h : ReleaseResult old after) (i : Nat) : ¬ after.mem.readable i := by
  intro hr
  unfold SlotMemory.readable at hr
  rcases hr with ⟨hlt, _, _⟩
  rw [h.capZero] at hlt
  omega

private theorem release_old_alias_fails {old after : VecState}
    (h : ReleaseResult old after) {i : Nat}
    (hread : old.mem.readable i) :
    after.mem.state.storage (old.mem.slotAddr i) = none ∧
      ¬ live after.mem.state.locks old.token := by
  constructor
  · unfold SlotMemory.readable at hread
    rcases hread with ⟨hlt, _, _, _⟩
    simpa [SlotMemory.slotAddr] using h.cleared i hlt
  · exact release_old_token_retired h

private theorem resize_failure_unpublished {v : VecState} {newCap : Nat}
    (h : resizeCheck v newCap = .error .exceedsBounds) :
    ¬ (∃ new : VecState, GrowResult v new newCap) := by
  rintro ⟨new, hr⟩
  have hfail : ¬ (newCap ≤ (U64_LIMIT - 1) / v.stride.bytes ∧
      newCap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES) := by
    intro hc
    unfold resizeCheck at h
    rw [ite_eq_left hc] at h
    simp at h
  cases hr with
  | allocate ha =>
      exact hfail ⟨ha.capBound, ha.byteBound⟩
  | realloc hrr =>
      exact hfail ⟨hrr.capBound, hrr.byteBound⟩

private def byteRangesDisjoint (base1 len1 base2 len2 : Nat) : Prop :=
  base1 + len1 ≤ base2 ∨ base2 + len2 ≤ base1
private theorem slotAddr_lt_range (m : SlotMemory) {i : Nat} (hi : i < m.cap) :
    m.base ≤ m.slotAddr i ∧
      m.slotAddr i < m.base + m.cap * m.stride := by
  have hpos := m.stridePos
  have hmul : i * m.stride < m.cap * m.stride :=
    Nat.mul_lt_mul_of_pos_right hi hpos
  unfold SlotMemory.slotAddr
  constructor <;> omega

private theorem slotAddr_end_le_range (m : SlotMemory) {i : Nat} (hi : i < m.cap) :
    m.slotAddr i + m.stride ≤ m.base + m.cap * m.stride := by
  have hpos := m.stridePos
  have hle : (i + 1) * m.stride ≤ m.cap * m.stride :=
    Nat.mul_le_mul_right m.stride (Nat.succ_le_of_lt hi)
  have hstep : m.base + i * m.stride + m.stride = m.base + (i + 1) * m.stride := by
    rw [Nat.succ_mul]
    omega
  unfold SlotMemory.slotAddr
  rw [hstep]
  omega

private theorem slot_intervals_disjoint_of_byteRangesDisjoint
    {m1 m2 : SlotMemory}
    (h : byteRangesDisjoint m1.base (m1.cap * m1.stride)
      m2.base (m2.cap * m2.stride))
    {i j : Nat} (hi : i < m1.cap) (hj : j < m2.cap) :
    ByteRange.disjoint ⟨m1.slotAddr i, m1.stride⟩
      ⟨m2.slotAddr j, m2.stride⟩ := by
  have h1 := slotAddr_lt_range m1 hi
  have h2 := slotAddr_lt_range m2 hj
  have h1e := slotAddr_end_le_range m1 hi
  have h2e := slotAddr_end_le_range m2 hj
  unfold byteRangesDisjoint at h
  rcases h with hbefore | hafter
  · apply byteRange_disjoint_of_stop_le_left
    unfold ByteRange.stop
    dsimp only
    omega
  · apply byteRange_disjoint_of_stop_le_right
    unfold ByteRange.stop
    dsimp only
    omega

private theorem slot_interval_disjoint_range_of_byteRangesDisjoint
    {m1 m2 : SlotMemory}
    (h : byteRangesDisjoint m1.base (m1.cap * m1.stride)
      m2.base (m2.cap * m2.stride))
    {i : Nat} (hi : i < m1.cap) :
    ByteRange.disjoint ⟨m1.slotAddr i, m1.stride⟩
      ⟨m2.base, m2.cap * m2.stride⟩ := by
  have h1 := slotAddr_lt_range m1 hi
  have h1e := slotAddr_end_le_range m1 hi
  unfold byteRangesDisjoint at h
  rcases h with hbefore | hafter
  · apply byteRange_disjoint_of_stop_le_left
    unfold ByteRange.stop
    dsimp only
    omega
  · apply byteRange_disjoint_of_stop_le_right
    unfold ByteRange.stop
    dsimp only
    omega

private theorem slotAddr_ne_of_disjoint
    {source target : SlotMemory} {j i : Nat}
    (hdisjoint : byteRangesDisjoint source.base
      (source.cap * source.stride) target.base (target.cap * target.stride))
    (hj : j < source.cap) (hi : i < target.cap) :
    source.slotAddr j ≠ target.slotAddr i := by
  intro hEq
  have hs := slotAddr_lt_range source hj
  have ht := slotAddr_lt_range target hi
  unfold byteRangesDisjoint at hdisjoint
  rw [hEq] at hs
  omega

private theorem reserve_step_preserves_independent_source
    {before after source : VecState} {additional : Nat}
    (hres : ReserveStep before after additional)
    (hshared : before.mem.state.storage = source.mem.state.storage)
    (hold : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      before.mem.base (before.mem.cap * before.mem.stride))
    (hnew : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      after.mem.base (after.mem.cap * after.mem.stride))
    {j : Nat} (hread : source.mem.readable j) :
    after.mem.state.storage (source.mem.slotAddr j) =
      source.mem.state.storage (source.mem.slotAddr j) := by
  unfold SlotMemory.readable at hread
  rcases hread with ⟨hj, _, cellS, hcellS, hvalidS⟩
  have hOld : ∀ i, i < before.mem.cap →
      source.mem.slotAddr j ≠ before.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hold hj hi
  have hNew : ∀ i, i < after.mem.cap →
      source.mem.slotAddr j ≠ after.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hnew hj hi
  have hCellWidth : cellS.content.width = source.mem.stride := hvalidS.2.1
  have hdOld : storageCellDisjointFrom before.mem.state before.mem.base
      (before.mem.cap * before.mem.stride) (source.mem.slotAddr j) := by
    intro cell hCell
    have hCellEq : cell = cellS := by
      have hs := congrFun hshared (source.mem.slotAddr j)
      rw [hs, hcellS] at hCell
      exact (Option.some.inj hCell).symm
    rw [hCellEq, hCellWidth]
    exact slot_interval_disjoint_range_of_byteRangesDisjoint hold hj
  have hdNew : storageCellDisjointFrom before.mem.state after.mem.base
      (after.mem.cap * after.mem.stride) (source.mem.slotAddr j) := by
    intro cell hCell
    have hCellEq : cell = cellS := by
      have hs := congrFun hshared (source.mem.slotAddr j)
      rw [hs, hcellS] at hCell
      exact (Option.some.inj hCell).symm
    rw [hCellEq, hCellWidth]
    exact slot_interval_disjoint_range_of_byteRangesDisjoint hnew hj
  rw [reserve_step_storage_outside hres hOld hNew hdOld hdNew]
  exact congrFun hshared (source.mem.slotAddr j)

private theorem reserve_step_preserves_independent_source_cell
    {before after source : VecState} {additional : Nat}
    (hres : ReserveStep before after additional)
    (hshared : before.mem.state.storage = source.mem.state.storage)
    (hold : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      before.mem.base (before.mem.cap * before.mem.stride))
    (hnew : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      after.mem.base (after.mem.cap * after.mem.stride))
    {j : Nat} (hread : source.mem.readable j) :
    ∃ cell, source.mem.state.storage (source.mem.slotAddr j) = some cell ∧
      after.mem.state.storage (source.mem.slotAddr j) = some cell := by
  have hreadKeep := hread
  unfold SlotMemory.readable at hread
  rcases hread with ⟨_, _, cell, hcell, _⟩
  refine ⟨cell, hcell, ?_⟩
  rw [reserve_step_preserves_independent_source hres hshared hold hnew hreadKeep]
  exact hcell

private theorem resize_result_preserves_independent_source
    {old new source : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap)
    (hshared : old.mem.state.storage = source.mem.state.storage)
    (hold : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      old.mem.base (old.mem.cap * old.mem.stride))
    (hnew : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      new.mem.base (new.mem.cap * new.mem.stride))
    {j : Nat} (hread : source.mem.readable j) :
    new.mem.state.storage (source.mem.slotAddr j) =
      source.mem.state.storage (source.mem.slotAddr j) := by
  unfold SlotMemory.readable at hread
  rcases hread with ⟨hj, _, cellS, hcellS, hvalidS⟩
  have hOld : ∀ i, i < old.mem.cap →
      source.mem.slotAddr j ≠ old.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hold hj hi
  have hNew : ∀ i, i < new.mem.cap →
      source.mem.slotAddr j ≠ new.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hnew hj hi
  have hCellWidth : cellS.content.width = source.mem.stride := hvalidS.2.1
  have hdOld : storageCellDisjointFrom old.mem.state old.mem.base
      (old.mem.cap * old.mem.stride) (source.mem.slotAddr j) := by
    intro cell hCell
    have hCellEq : cell = cellS := by
      have hs := congrFun hshared (source.mem.slotAddr j)
      rw [hs, hcellS] at hCell
      exact (Option.some.inj hCell).symm
    rw [hCellEq, hCellWidth]
    exact slot_interval_disjoint_range_of_byteRangesDisjoint hold hj
  have hdNew : storageCellDisjointFrom old.mem.state new.mem.base
      (new.mem.cap * new.mem.stride) (source.mem.slotAddr j) := by
    intro cell hCell
    have hCellEq : cell = cellS := by
      have hs := congrFun hshared (source.mem.slotAddr j)
      rw [hs, hcellS] at hCell
      exact (Option.some.inj hCell).symm
    rw [hCellEq, hCellWidth]
    exact slot_interval_disjoint_range_of_byteRangesDisjoint hnew hj
  rw [h.preservesOutside (source.mem.slotAddr j) hOld hNew hdOld hdNew]
  exact congrFun hshared (source.mem.slotAddr j)

private theorem resize_result_preserves_independent_source_cell
    {old new source : VecState} {newCap : Nat}
    (h : ResizeResult old new newCap)
    (hshared : old.mem.state.storage = source.mem.state.storage)
    (hold : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      old.mem.base (old.mem.cap * old.mem.stride))
    (hnew : byteRangesDisjoint source.mem.base
      (source.mem.cap * source.mem.stride)
      new.mem.base (new.mem.cap * new.mem.stride))
    {j : Nat} (hread : source.mem.readable j) :
    ∃ cell, source.mem.state.storage (source.mem.slotAddr j) = some cell ∧
      new.mem.state.storage (source.mem.slotAddr j) = some cell := by
  have hreadKeep := hread
  unfold SlotMemory.readable at hread
  rcases hread with ⟨_, _, cell, hcell, _⟩
  refine ⟨cell, hcell, ?_⟩
  rw [resize_result_preserves_independent_source h hshared hold hnew hreadKeep]
  exact hcell

end YianSafety
