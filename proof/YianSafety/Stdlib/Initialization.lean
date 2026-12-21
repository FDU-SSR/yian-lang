module

import all YianSafety.Core.Safety

/-! Slot memory, initialization examples, buffer layout and write preservation -/

namespace YianSafety

/-! ## Slot initialization and Read callback boundary -/

private def byteValue : Value := .scalar 1 8

private def stride1 : Stride := ⟨1, by decide, by decide⟩

private def bufOrigin : Origin :=
  { base := 0, requested := 2, capacity := 2, requested_le_capacity := by decide }

private def bufOwner : ObjectId :=
  { origin := bufOrigin, token := .static .literal firstKey }

/-- A writable byte/slot buffer.  The state owns storage and objects;
initialized slots are readable, while slots outside the initialized set may
still contain stale cells. -/
private structure SlotMemory where
  state : State
  owner : ObjectId
  base : Nat
  stride : Nat
  stridePos : 0 < stride
  cap : Nat
  initialized : Nat → Prop
  written : Nat → Prop

private def SlotMemory.slotAddr (m : SlotMemory) (i : Nat) : Nat :=
  m.base + i * m.stride

private def SlotMemory.cellValid (m : SlotMemory) (cell : Cell) : Prop :=
  cell.owner = m.owner ∧ cell.content.width = m.stride ∧
    ValueSourced m.state cell.content

private def SlotMemory.readable (m : SlotMemory) (i : Nat) : Prop :=
  i < m.cap ∧ m.initialized i ∧
    ∃ cell, m.state.storage (m.slotAddr i) = some cell ∧ m.cellValid cell

private def SlotMemory.appendReady (m : SlotMemory) (n : Nat) : Prop :=
  n ≤ m.cap ∧ ∀ i, i < n → m.readable i

private def emptyTwoSlot : SlotMemory :=
  { state := initialState, owner := bufOwner, base := 0, stride := 1,
    stridePos := by decide, cap := 2,
    initialized := fun _ => False, written := fun _ => False }

private def writeSlot (m : SlotMemory) (i : Nat) (v : Value) : SlotMemory :=
  let cell : Cell := { owner := m.owner, content := v }
  { m with
    state := { m.state with
      storage := setStorageAt m.state.storage (m.slotAddr i) cell },
    initialized := fun j => j = i ∨ m.initialized j,
    written := fun j => j = i ∨ m.written j }

/-- `@assume_init` is a proof obligation, not an initialization write.  In the
local model it leaves storage and the initialized set unchanged. -/
private def markAssumeInit (m : SlotMemory) (_i : Nat) : SlotMemory := m

private def declareWritable (m : SlotMemory) (_i : Nat) : SlotMemory := m

private def newRound (m : SlotMemory) : SlotMemory :=
  { m with written := fun _ => False }

private theorem valueSourced_update_storage (s : State) (st : Storage)
    (v : Value) : ValueSourced { s with storage := st } v = ValueSourced s v := by
  cases v <;> rfl

@[simp] private theorem writeSlot_state (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).state =
      { m.state with storage := (setStorageAt m.state.storage (m.slotAddr i) { owner := m.owner, content := v }) } := rfl

@[simp] private theorem writeSlot_base (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).base = m.base := rfl

@[simp] private theorem writeSlot_stride (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).stride = m.stride := rfl

@[simp] private theorem writeSlot_cap (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).cap = m.cap := rfl

@[simp] private theorem writeSlot_owner (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).owner = m.owner := rfl

@[simp] private theorem writeSlot_initialized (m : SlotMemory) (i j : Nat) (v : Value) :
    (writeSlot m i v).initialized j = (j = i ∨ m.initialized j) := rfl

@[simp] private theorem writeSlot_written (m : SlotMemory) (i j : Nat) (v : Value) :
    (writeSlot m i v).written j = (j = i ∨ m.written j) := rfl

@[simp] private theorem writeSlot_slotAddr (m : SlotMemory) (i j : Nat) (v : Value) :
    (writeSlot m i v).slotAddr j = m.slotAddr j := rfl

private theorem writeSlot_storage_self (m : SlotMemory) (i : Nat) (v : Value)
    (hwidth : 0 < v.width) :
    (writeSlot m i v).state.storage (m.slotAddr i) =
      some { owner := m.owner, content := v } := by
  unfold writeSlot
  change (setStorageAt m.state.storage (m.slotAddr i)
    { owner := m.owner, content := v }) (m.slotAddr i) = _
  exact setStorageAt_self (by show v.width ≠ 0; omega)

private theorem writeSlot_storage_other (m : SlotMemory) (i : Nat) (v : Value)
    {addr : Nat} (haddr : addr ≠ m.slotAddr i)
    (hdisjoint : ∀ old, m.state.storage addr = some old →
      ByteRange.disjoint ⟨addr, old.content.width⟩
        ⟨m.slotAddr i, v.width⟩) :
    (writeSlot m i v).state.storage addr = m.state.storage addr := by
  unfold writeSlot
  change (setStorageAt m.state.storage (m.slotAddr i)
    { owner := m.owner, content := v }) addr = m.state.storage addr
  by_cases hnone : m.state.storage addr = none
  · rw [setStorageAt_other_none haddr hnone]
    exact hnone.symm
  · have hsomeEx : ∃ old, m.state.storage addr = some old := by
      cases hst : m.state.storage addr with
      | none => exact (hnone hst).elim
      | some old => exact ⟨old, rfl⟩
    rcases hsomeEx with ⟨old, hstore⟩
    have hdisjOld := hdisjoint old hstore
    rw [setStorageAt_other_some_disjoint haddr hstore hdisjOld]
    exact hstore.symm

@[simp] private theorem newRound_written (m : SlotMemory) (j : Nat) :
    (newRound m).written j = False := rfl

@[simp] private theorem newRound_initialized (m : SlotMemory) (j : Nat) :
    (newRound m).initialized j = m.initialized j := rfl

@[simp] private theorem newRound_state (m : SlotMemory) :
    (newRound m).state = m.state := rfl

@[simp] private theorem newRound_base (m : SlotMemory) : (newRound m).base = m.base := rfl
@[simp] private theorem newRound_stride (m : SlotMemory) : (newRound m).stride = m.stride := rfl
@[simp] private theorem newRound_cap (m : SlotMemory) : (newRound m).cap = m.cap := rfl

private theorem slotAddr_ne (m : SlotMemory) {i j : Nat} (hij : j ≠ i) :
    m.slotAddr j ≠ m.slotAddr i := by
  intro heq
  unfold SlotMemory.slotAddr at heq
  have hmul : j * m.stride = i * m.stride := by omega
  exact hij (Nat.mul_right_cancel m.stridePos hmul)

private theorem slotAddr_intervals_disjoint (m : SlotMemory) {i j : Nat}
    (hij : j ≠ i) :
    ByteRange.disjoint ⟨m.slotAddr j, m.stride⟩ ⟨m.slotAddr i, m.stride⟩ := by
  simpa [SlotMemory.slotAddr] using
    strideRange_disjoint m.base m.stride (j := i) hij

private theorem writeSlot_storage_other_slot (m : SlotMemory) (i j : Nat)
    (v : Value) (hij : j ≠ i) (hwidthV : v.width = m.stride)
    (hwidthOld : ∀ cell, m.state.storage (m.slotAddr j) = some cell →
      cell.content.width = m.stride) :
    (writeSlot m i v).state.storage (m.slotAddr j) =
      m.state.storage (m.slotAddr j) := by
  apply writeSlot_storage_other
  · exact slotAddr_ne m hij
  · intro old hOld
    rw [hwidthOld old hOld, hwidthV]
    exact slotAddr_intervals_disjoint m hij

private theorem writeSlot_readable_self (m : SlotMemory) (i : Nat) (v : Value)
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsource : ValueSourced m.state v) :
    (writeSlot m i v).readable i := by
  have hpos : 0 < v.width := by rw [hwidth]; exact m.stridePos
  refine ⟨by simpa using hcap, Or.inl rfl, ?_⟩
  refine ⟨{ owner := m.owner, content := v }, ?_, ?_⟩
  · change setStorageAt m.state.storage (m.slotAddr i)
      { owner := m.owner, content := v } (m.slotAddr i) =
      some { owner := m.owner, content := v }
    exact writeSlot_storage_self m i v hpos
  · refine ⟨rfl, hwidth, ?_⟩
    rw [valueSourced_update_storage]
    exact hsource

private theorem writeSlot_readable_other (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) (hwidth : v.width = m.stride) (h : m.readable j) :
    (writeSlot m i v).readable j := by
  unfold SlotMemory.readable at h ⊢
  rcases h with ⟨hcap, hinit, cell, hcell, hvalid⟩
  have haddrNe : m.slotAddr j ≠ m.slotAddr i := slotAddr_ne m hij
  refine ⟨by simpa using hcap, Or.inr hinit, ?_⟩
  have hcellWidth : cell.content.width = m.stride := hvalid.2.1
  have hdisj : ByteRange.disjoint ⟨m.slotAddr j, cell.content.width⟩
      ⟨m.slotAddr i, v.width⟩ := by
    rw [hcellWidth, hwidth]
    exact slotAddr_intervals_disjoint m hij
  have hcell' : (setStorageAt m.state.storage (m.slotAddr i)
      { owner := m.owner, content := v }) (m.slotAddr j) = some cell := by
    exact setStorageAt_other_some_disjoint haddrNe hcell hdisj
  refine ⟨cell, ?_, ?_⟩
  · change setStorageAt m.state.storage (m.slotAddr i)
      { owner := m.owner, content := v } (m.slotAddr j) = some cell
    exact hcell'
  · rcases hvalid with ⟨ho, hw, hs⟩
    refine ⟨ho, hw, ?_⟩
    rw [valueSourced_update_storage]
    exact hs

private theorem valueSourced_writeSlot (m : SlotMemory) (i : Nat) (v : Value)
    (x : Value) : ValueSourced (writeSlot m i v).state x ↔ ValueSourced m.state x := by
  cases x <;> rfl

private theorem writeSlot_readable_other_iff (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) (hwidth : v.width = m.stride) :
    (writeSlot m i v).readable j ↔ m.readable j := by
  constructor
  · intro h
    unfold SlotMemory.readable at h ⊢
    rcases h with ⟨hcap, hinit, cell, hcell, hvalid⟩
    have hjinit : m.initialized j := by
      rcases hinit with hji | hold
      · exact absurd hji hij
      · exact hold
    have haddrNe : m.slotAddr j ≠ m.slotAddr i := slotAddr_ne m hij
    have hcell' : setStorageAt m.state.storage (m.slotAddr i)
        { owner := m.owner, content := v } (m.slotAddr j) = some cell := by
      have hstate : (writeSlot m i v).state.storage ((writeSlot m i v).slotAddr j) =
          setStorageAt m.state.storage (m.slotAddr i)
            { owner := m.owner, content := v } (m.slotAddr j) := rfl
      rw [hstate] at hcell
      exact hcell
    rcases setStorageAt_eq_some_cases hcell' with
      ⟨_, hself, _⟩ | ⟨_, old, hOld, _, hEq⟩ | ⟨hzero, hOld⟩
    · exact (slotAddr_ne m hij hself).elim
    · have hcellEq : cell = old := hEq
      subst cell
      refine ⟨by simpa using hcap, hjinit, old, hOld, ?_⟩
      rcases hvalid with ⟨ho, hw, hs⟩
      have hs' : ValueSourced m.state old.content :=
        (valueSourced_writeSlot m i v old.content).mp hs
      exact ⟨ho, hw, hs'⟩
    · have hvzero : v.width = 0 := by simpa using hzero
      rw [hwidth] at hvzero
      exfalso
      have hpos := m.stridePos
      rw [hvzero] at hpos
      exact Nat.lt_irrefl 0 hpos
  · exact writeSlot_readable_other m i j v hij hwidth

private theorem newRound_readable_iff (m : SlotMemory) (i : Nat) :
    (newRound m).readable i ↔ m.readable i := by
  rfl

private theorem markAssumeInit_no_write (m : SlotMemory) (i : Nat) :
    (markAssumeInit m i).state.storage = m.state.storage ∧
      (markAssumeInit m i).initialized = m.initialized ∧
      (markAssumeInit m i).written = m.written := by
  exact ⟨rfl, rfl, rfl⟩

private theorem declareWritable_no_write (m : SlotMemory) (i : Nat) :
    (declareWritable m i).state.storage = m.state.storage ∧
      (declareWritable m i).initialized = m.initialized := by
  exact ⟨rfl, rfl⟩

private structure BufferLayout (m : SlotMemory) : Prop where
  strideFits : m.stride ≤ FAT_MAX_EXTENT_BYTES
  ownerBase : m.owner.origin.base = m.base
  ownerRequested : m.owner.origin.requested = m.cap * m.stride
  heapMax : m.cap * m.stride ≤ FAT_HEAP_MAX_BYTES
  addrFits : addressFits64 (m.base + m.cap * m.stride)
  initReadable : ∀ i, m.initialized i → m.readable i

private theorem writeSlot_initialized_readable (m : SlotMemory) (i : Nat) (v : Value)
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsrc : ValueSourced m.state v)
    (hinit : ∀ j, m.initialized j → m.readable j) :
    ∀ j, (writeSlot m i v).initialized j → (writeSlot m i v).readable j := by
  intro j hj
  simp only [writeSlot_initialized] at hj
  rcases hj with rfl | hjold
  · exact writeSlot_readable_self m j v hcap hwidth hsrc
  · by_cases hji : j = i
    · rw [hji]
      exact writeSlot_readable_self m i v hcap hwidth hsrc
    · exact writeSlot_readable_other m i j v hji hwidth (hinit j hjold)

private theorem writeSlot_bufferLayout (m : SlotMemory) (i : Nat) (v : Value)
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsrc : ValueSourced m.state v) (hlayout : BufferLayout m) :
    BufferLayout (writeSlot m i v) := by
  refine ⟨hlayout.strideFits, ?_, ?_, ?_, ?_, ?_⟩
  · simpa using hlayout.ownerBase
  · simpa using hlayout.ownerRequested
  · simpa using hlayout.heapMax
  · simpa using hlayout.addrFits
  · intro j hj
    exact writeSlot_initialized_readable m i v hcap hwidth hsrc hlayout.initReadable j hj

end YianSafety
