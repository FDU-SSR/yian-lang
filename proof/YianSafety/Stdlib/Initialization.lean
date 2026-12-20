module

import YianSafety.Core.Safety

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

private def SlotMemory.freshReady (m : SlotMemory) (n : Nat) : Prop :=
  m.appendReady n ∧ ∀ i, i < n → m.written i

private def SlotMemory.fresh (m : SlotMemory) (i : Nat) : Prop :=
  m.written i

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

private theorem writeSlot_storage_self (m : SlotMemory) (i : Nat) (v : Value) :
    (writeSlot m i v).state.storage (m.slotAddr i) =
      some { owner := m.owner, content := v } := by
  unfold writeSlot
  change (setStorageAt m.state.storage (m.slotAddr i)
    { owner := m.owner, content := v }) (m.slotAddr i) = _
  unfold setStorageAt
  rw [ite_eq_left rfl]

private theorem writeSlot_storage_other (m : SlotMemory) (i : Nat) (v : Value)
    {addr : Nat} (haddr : m.slotAddr i ≠ addr) :
    (writeSlot m i v).state.storage addr = m.state.storage addr := by
  unfold writeSlot
  change (setStorageAt m.state.storage (m.slotAddr i)
    { owner := m.owner, content := v }) addr = m.state.storage addr
  unfold setStorageAt
  have hne : addr ≠ m.slotAddr i := fun h => haddr h.symm
  rw [ite_eq_right hne]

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

private theorem writeSlot_readable_self (m : SlotMemory) (i : Nat) (v : Value)
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsource : ValueSourced m.state v) :
    (writeSlot m i v).readable i := by
  refine ⟨by simpa using hcap, Or.inl rfl, ?_⟩
  refine ⟨{ owner := m.owner, content := v }, ?_, ?_⟩
  · simp [SlotMemory.slotAddr, setStorageAt]
  · refine ⟨rfl, hwidth, ?_⟩
    rw [valueSourced_update_storage]
    exact hsource

private theorem writeSlot_readable_other (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) (h : m.readable j) :
    (writeSlot m i v).readable j := by
  unfold SlotMemory.readable at h ⊢
  rcases h with ⟨hcap, hinit, cell, hcell, hvalid⟩
  have haddrNe := slotAddr_ne m hij
  refine ⟨by simpa using hcap, Or.inr hinit, ?_⟩
  have hcell' : (setStorageAt m.state.storage (m.slotAddr i)
      { owner := m.owner, content := v }) (m.slotAddr j) = some cell := by
    unfold setStorageAt
    rw [ite_eq_right haddrNe]
    exact hcell
  refine ⟨cell, ?_, ?_⟩
  · simpa using hcell'
  · rcases hvalid with ⟨ho, hw, hs⟩
    refine ⟨ho, hw, ?_⟩
    rw [valueSourced_update_storage]
    exact hs

private theorem writeSlot_not_readable_other (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) (hnot : ¬ m.readable j) :
    ¬ (writeSlot m i v).readable j := by
  intro h
  apply hnot
  unfold SlotMemory.readable at h ⊢
  rcases h with ⟨hcap, hinit, cell, hcell, hvalid⟩
  have hjinit : m.initialized j := by
    rcases hinit with hji | hold
    · exact absurd hji hij
    · exact hold
  have haddrNe := slotAddr_ne m hij
  have hcell' : (setStorageAt m.state.storage (m.slotAddr i)
      { owner := m.owner, content := v }) (m.slotAddr j) = some cell := by
    simpa using hcell
  unfold setStorageAt at hcell'
  rw [ite_eq_right haddrNe] at hcell'
  refine ⟨by simpa using hcap, hjinit, cell, hcell', ?_⟩
  rcases hvalid with ⟨ho, hw, hs⟩
  refine ⟨ho, hw, ?_⟩
  rw [valueSourced_update_storage] at hs
  exact hs

private theorem valueSourced_writeSlot (m : SlotMemory) (i : Nat) (v : Value)
    (x : Value) : ValueSourced (writeSlot m i v).state x ↔ ValueSourced m.state x := by
  cases x <;> rfl

private theorem writeSlot_readable_other_iff (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) :
    (writeSlot m i v).readable j ↔ m.readable j := by
  constructor
  · intro h
    unfold SlotMemory.readable at h ⊢
    rcases h with ⟨hcap, hinit, cell, hcell, hvalid⟩
    have hjinit : m.initialized j := by
      rcases hinit with hji | hold
      · exact absurd hji hij
      · exact hold
    have haddrNe := slotAddr_ne m hij
    have hcell' : (setStorageAt m.state.storage (m.slotAddr i)
        { owner := m.owner, content := v }) (m.slotAddr j) = some cell := by
      simpa using hcell
    unfold setStorageAt at hcell'
    rw [ite_eq_right haddrNe] at hcell'
    refine ⟨by simpa using hcap, hjinit, cell, hcell', ?_⟩
    rcases hvalid with ⟨ho, hw, hs⟩
    have hs' : ValueSourced m.state cell.content := (valueSourced_writeSlot m i v cell.content).mp hs
    exact ⟨ho, hw, hs'⟩
  · exact writeSlot_readable_other m i j v hij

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

private theorem assume_init_alone_not_readable :
    ¬ (markAssumeInit emptyTwoSlot 0).readable 0 := by
  simp [markAssumeInit, SlotMemory.readable, emptyTwoSlot, SlotMemory.slotAddr]

private theorem emptyTwoSlot_not_readable (i : Nat) :
    ¬ emptyTwoSlot.readable i := by
  simp [SlotMemory.readable, emptyTwoSlot]

private theorem only_first_slot_readable :
    let m1 := writeSlot emptyTwoSlot 0 byteValue
    m1.readable 0 ∧ ¬ m1.readable 1 ∧ m1.fresh 0 ∧ ¬ m1.fresh 1 := by
  dsimp only
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial
  · exact writeSlot_not_readable_other emptyTwoSlot 0 1 byteValue (by decide)
      (emptyTwoSlot_not_readable 1)
  · simp [SlotMemory.fresh, writeSlot]
  · simp [SlotMemory.fresh, writeSlot, emptyTwoSlot]

private theorem both_slots_need_both_writes :
    let m1 := writeSlot emptyTwoSlot 0 byteValue
    let m2 := writeSlot m1 1 byteValue
    m2.readable 0 ∧ m2.readable 1 ∧ m2.freshReady 2 := by
  dsimp only
  have hm1r0 : (writeSlot emptyTwoSlot 0 byteValue).readable 0 :=
    writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial
  have hm2r0 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 0 :=
    writeSlot_readable_other _ 1 0 byteValue (by decide) hm1r0
  have hm2r1 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 1 :=
    writeSlot_readable_self _ 1 byteValue (by decide) rfl trivial
  refine ⟨hm2r0, hm2r1, ?_⟩
  unfold SlotMemory.freshReady SlotMemory.appendReady
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · simp [writeSlot, emptyTwoSlot]
  · intro i hi
    have hi2 : i < 2 := by simpa [writeSlot, emptyTwoSlot] using hi
    have hcases : i = 0 ∨ i = 1 := by omega
    rcases hcases with rfl | rfl
    · exact hm2r0
    · exact hm2r1
  · intro i hi
    have hi2 : i < 2 := by simpa [writeSlot, emptyTwoSlot] using hi
    have hcases : i = 0 ∨ i = 1 := by omega
    rcases hcases with rfl | rfl <;> simp [writeSlot]

private theorem second_slot_not_implied (m : SlotMemory) (i j : Nat) (v : Value)
    (hij : j ≠ i) (hnot : ¬ m.readable j) :
    ¬ (writeSlot m i v).readable j :=
  writeSlot_not_readable_other m i j v hij hnot

private theorem old_initialized_not_written_new_round :
    let m2 := writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue
    let m3 := newRound m2
    m3.readable 0 ∧ m3.readable 1 ∧ ¬ m3.written 0 ∧ ¬ m3.written 1 ∧
      ¬ m3.freshReady 1 := by
  dsimp only
  have hm1r0 : (writeSlot emptyTwoSlot 0 byteValue).readable 0 :=
    writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial
  have hm2r0 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 0 :=
    writeSlot_readable_other _ 1 0 byteValue (by decide) hm1r0
  have hm2r1 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 1 :=
    writeSlot_readable_self _ 1 byteValue (by decide) rfl trivial
  have hnr := newRound_readable_iff
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · exact hnr _ 0 |>.mpr hm2r0
  · exact hnr _ 1 |>.mpr hm2r1
  · simp [newRound]
  · simp [newRound]
  · intro h
    have hw : (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)).written 0 :=
      h.2 0 (by decide)
    simp [newRound] at hw

private theorem new_write_does_not_make_stale_slot_fresh :
    let m2 := writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue
    let m3 := writeSlot (newRound m2) 0 byteValue
    m3.freshReady 1 ∧ ¬ m3.freshReady 2 ∧ m3.appendReady 2 := by
  dsimp only
  have hm1r0 : (writeSlot emptyTwoSlot 0 byteValue).readable 0 :=
    writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial
  have hm2r0 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 0 :=
    writeSlot_readable_other _ 1 0 byteValue (by decide) hm1r0
  have hm2r1 : (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue).readable 1 :=
    writeSlot_readable_self _ 1 byteValue (by decide) rfl trivial
  have hbase0 : (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)).readable 0 :=
    (newRound_readable_iff _ 0).mpr hm2r0
  have hbase1 : (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)).readable 1 :=
    (newRound_readable_iff _ 1).mpr hm2r1
  have hnew0 := writeSlot_readable_self
    (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)) 0 byteValue
    (by decide) rfl trivial
  have hnew1 := writeSlot_readable_other
    (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)) 0 1 byteValue
    (by decide) hbase1
  refine ⟨?_, ?_, ?_⟩
  · unfold SlotMemory.freshReady SlotMemory.appendReady
    refine ⟨⟨?_, ?_⟩, ?_⟩
    · simp [writeSlot, newRound, emptyTwoSlot]
    · intro i hi
      have hi0 : i = 0 := by omega
      subst hi0
      exact hnew0
    · intro i hi
      have hi0 : i = 0 := by omega
      subst hi0
      simp [writeSlot, newRound]
  · intro h
    have hw : (writeSlot (newRound (writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue)) 0 byteValue).written 1 :=
      h.2 1 (by decide)
    simp [writeSlot, newRound] at hw
  · unfold SlotMemory.appendReady
    refine ⟨?_, ?_⟩
    · simp [writeSlot, newRound, emptyTwoSlot]
    · intro i hi
      have hcases : i = 0 ∨ i = 1 := by omega
      rcases hcases with rfl | rfl
      · exact hnew0
      · exact hnew1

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
    · exact writeSlot_readable_other m i j v hji (hinit j hjold)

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
