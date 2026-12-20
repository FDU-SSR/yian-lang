import YianSafety.Core.Safety

/-!
# Vec initialization, Read buffer responsibility and Vec operation contracts

Local models for the standard-library Vec/String paths and the default
`Read.read_to_bytes` implementation.  Storage cells reuse `State.storage`;
logical length, capacity, stride, allocation identity and initialized slot
sets are tracked separately.  All declarations are private and add no public
API to `YianSafety`.

The file is organized as:
1. slot initialization and `Read` callback boundaries (D004, D008);
2. allocation/resizing, push/pop/as_slice and String.push (D004, T008--T010);
3. non-overlapping copy and overlapping moves (D005, T011--T012).
-/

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

/-! ### Read callback model -/

private inductive ReadResult where
  | ok (n : Nat)
  | err

private inductive CallbackEvent where
  | read (i : Nat)
  | write (i : Nat) (v : Value)

private def wroteIn : List CallbackEvent → Nat → Prop
  | [], _ => False
  | .read _ :: rest, i => wroteIn rest i
  | .write j _ :: rest, i => j = i ∨ wroteIn rest i

private def readIn : List CallbackEvent → Nat → Prop
  | [], _ => False
  | .read j :: rest, i => j = i ∨ readIn rest i
  | .write _ _ :: rest, i => readIn rest i

private inductive TraceRuns : SlotMemory → List CallbackEvent → SlotMemory → Prop
  | nil (m : SlotMemory) : TraceRuns m [] m
  | read {m : SlotMemory} {rest : List CallbackEvent} {m' : SlotMemory} {i : Nat}
      (hr : m.readable i) (hrest : TraceRuns m rest m') :
      TraceRuns m (.read i :: rest) m'
  | write {m : SlotMemory} {rest : List CallbackEvent} {m' : SlotMemory}
      {i : Nat} {v : Value}
      (hcap : i < m.cap) (hwidth : v.width = m.stride)
      (hsrc : ValueSourced m.state v)
      (hrest : TraceRuns (writeSlot m i v) rest m') :
      TraceRuns m (.write i v :: rest) m'

private theorem traceRuns_preserves_cap : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → m'.cap = m.cap := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write i v =>
          cases h with
          | write _ _ _ hrest =>
              rw [ih hrest]
              rfl

private theorem traceRuns_preserves_readable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    m.readable k → m'.readable k := by
  intro m m' trace h k hr
  induction trace generalizing m m' with
  | nil =>
      cases h
      exact hr
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hr
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              by_cases hik : k = i
              · subst k
                exact ih hrest (writeSlot_readable_self m i v hcap hwidth hsrc)
              · have hne : k ≠ i := hik
                exact ih hrest ((writeSlot_readable_other_iff m i k v hne).mpr hr)

private theorem traceRuns_wrote_readable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    wroteIn trace k → m'.readable k := by
  intro m m' trace h k hw
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hw
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              rcases hw with hik | htail
              · subst hik
                exact traceRuns_preserves_readable hrest
                  (writeSlot_readable_self m i v hcap hwidth hsrc)
              · exact ih hrest htail

private theorem traceRuns_wrote_bound : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    wroteIn trace k → k < m.cap := by
  intro m m' trace h k hw
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hw
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              rcases hw with hik | htail
              · subst hik; exact hcap
              · have hbound := ih hrest htail
                simpa [writeSlot] using hbound

private theorem traceRuns_slotAddr : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    ∀ j, m'.slotAddr j = m.slotAddr j := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro j
      rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write i v =>
          cases h with
          | write _ _ _ hrest =>
              intro j
              rw [ih hrest j, writeSlot_slotAddr m i j v]

private theorem traceRuns_read_requires_prior : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    readIn trace k → m.readable k ∨ wroteIn trace k := by
  intro m m' trace h k hr
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hr
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read hrhead hrest =>
              rcases hr with hik | htail
              · subst hik; exact Or.inl hrhead
              · rcases ih hrest htail with hm | hw
                · exact Or.inl hm
                · exact Or.inr hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              have htail : readIn tail k := hr
              rcases ih hrest htail with hm | hw
              · by_cases hik : k = i
                · subst k
                  exact Or.inr (Or.inl rfl)
                · have hne : k ≠ i := hik
                  refine Or.inl ?_
                  exact (writeSlot_readable_other_iff m i k v hne).mp hm
              · exact Or.inr (Or.inr hw)

private def lastWriteValue : List CallbackEvent → Nat → Option Value
  | [], _ => none
  | .read _ :: rest, i => lastWriteValue rest i
  | .write j v :: rest, i =>
      match lastWriteValue rest i with
      | some w => some w
      | none => if j = i then some v else none

private theorem wroteIn_of_lastWriteValue : ∀ {trace : List CallbackEvent} {i : Nat}
    {v : Value}, lastWriteValue trace i = some v → wroteIn trace i := by
  intro trace i v h
  induction trace generalizing i v with
  | nil => simp [lastWriteValue] at h
  | cons event rest ih =>
      cases event with
      | read _ => exact ih h
      | write j w =>
          unfold lastWriteValue at h
          cases hlast : lastWriteValue rest i with
          | some w' =>
              rw [hlast] at h
              exact Or.inr (ih hlast)
          | none =>
              rw [hlast] at h
              by_cases hji : j = i
              · simp [hji] at h
                exact Or.inl hji
              · simp [hji] at h

private theorem lastWriteValue_some_of_wroteIn {trace : List CallbackEvent} {i : Nat}
    (h : wroteIn trace i) : ∃ v, lastWriteValue trace i = some v := by
  induction trace with
  | nil => cases h
  | cons event rest ih =>
      cases event with
      | read _ => exact ih h
      | write j w =>
          by_cases hji : j = i
          · cases hlast : lastWriteValue rest i with
            | some w' => exact ⟨w', by simp [lastWriteValue, hlast]⟩
            | none => exact ⟨w, by simp [lastWriteValue, hlast, hji]⟩
          · have hrest : wroteIn rest i := by
              rcases h with hj | htail
              · exact absurd hj hji
              · exact htail
            obtain ⟨v, hv⟩ := ih hrest
            exact ⟨v, by simp [lastWriteValue, hv]⟩

private theorem traceRuns_storage_lastWrite : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ i,
      (∀ v, lastWriteValue trace i = some v →
        ∃ cell, m'.state.storage (m.slotAddr i) = some cell ∧
          cell.owner = m.owner ∧ cell.content = v) ∧
      (lastWriteValue trace i = none →
        m'.state.storage (m.slotAddr i) = m.state.storage (m.slotAddr i)) := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro i
      constructor
      · intro v hv
        simp [lastWriteValue] at hv
      · intro _; rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write j v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro i
              have hrec := ih hrest i
              constructor
              · intro w hw
                cases hlast : lastWriteValue tail i with
                | some w' =>
                    have hw' : w' = w := by
                      unfold lastWriteValue at hw
                      rw [hlast] at hw
                      injection hw
                    obtain ⟨cell, hcell, howner, hcontent⟩ := hrec.1 w' hlast
                    refine ⟨cell, ?_, ?_, ?_⟩
                    · simpa using hcell
                    · simpa using howner
                    · rw [hcontent, hw']
                | none =>
                    unfold lastWriteValue at hw
                    rw [hlast] at hw
                    have hji : j = i := by
                      by_cases h : j = i
                      · exact h
                      · exfalso
                        simp [h] at hw
                    have hwv : v = w := by
                      simpa [hji] using hw
                    have hfinal : m'.state.storage (m.slotAddr i) =
                        (writeSlot m j v).state.storage (m.slotAddr i) := by
                      have h2 := hrec.2 hlast
                      simpa using h2
                    refine ⟨{ owner := m.owner, content := v }, ?_, rfl, hwv⟩
                    rw [hfinal]
                    rw [show j = i from hji]
                    exact writeSlot_storage_self m i v
              · intro hnone
                cases hlast : lastWriteValue tail i with
                | some w' =>
                    unfold lastWriteValue at hnone
                    rw [hlast] at hnone
                    simp at hnone
                | none =>
                    have hji : ¬ j = i := by
                      intro hji
                      unfold lastWriteValue at hnone
                      rw [hlast] at hnone
                      simp [hji] at hnone
                    have hrecNone := hrec.2 hlast
                    have hm1 : (writeSlot m j v).state.storage (m.slotAddr i) =
                        m.state.storage (m.slotAddr i) := by
                      apply writeSlot_storage_other
                      exact slotAddr_ne m (i := i) (j := j) hji
                    rw [show (writeSlot m j v).slotAddr i = m.slotAddr i from rfl] at hrecNone
                    rw [hrecNone, hm1]

private structure CallbackRun where
  before : SlotMemory
  after : SlotMemory
  result : ReadResult
  trace : List CallbackEvent

private def CallbackRun.wrote (r : CallbackRun) (i : Nat) : Prop :=
  wroteIn r.trace i

private def CallbackRun.reads (r : CallbackRun) (i : Nat) : Prop :=
  readIn r.trace i

private structure CallbackValid (r : CallbackRun) : Prop where
  runs : TraceRuns r.before r.trace r.after

private theorem callback_valid_cap {r : CallbackRun} (h : CallbackValid r) :
    r.after.cap = r.before.cap :=
  traceRuns_preserves_cap h.runs

private theorem callback_valid_wrote_readable {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hw : r.wrote i) : r.after.readable i :=
  traceRuns_wrote_readable h.runs hw

private theorem callback_valid_old_readable {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hr : r.before.readable i) : r.after.readable i :=
  traceRuns_preserves_readable h.runs hr

private theorem callback_valid_wrote_bound {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hw : r.wrote i) : i < r.before.cap :=
  traceRuns_wrote_bound h.runs hw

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

private theorem traceRuns_preserves_initReadable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    (∀ j, m.initialized j → m.readable j) →
    ∀ j, m'.initialized j → m'.readable j := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro hinit j hj
      exact hinit j hj
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest =>
              intro hinit j hj
              exact ih hrest hinit j hj
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro hinit j hj
              have hinit1 := writeSlot_initialized_readable m i v hcap hwidth hsrc hinit
              exact ih hrest hinit1 j hj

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

private theorem traceRuns_preserves_bufferLayout : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    BufferLayout m → BufferLayout m' := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro hl
      exact hl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest =>
              intro hl
              exact ih hrest hl
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro hl
              exact ih hrest (writeSlot_bufferLayout m i v hcap hwidth hsrc hl)

private theorem callback_valid_bufferLayout {r : CallbackRun} (h : CallbackValid r)
    (hlayout : BufferLayout r.before) : BufferLayout r.after :=
  traceRuns_preserves_bufferLayout h.runs hlayout

private def CallbackRun.thisCallFresh (r : CallbackRun) (n : Nat) : Prop :=
  r.after.appendReady n ∧ ∀ i, i < n → r.wrote i

private inductive LoopAction where
  | append (n : Nat)
  | finish
  | propagate
  | failed (code : String)

private def sliceCheck (cap n : Nat) : Except String Unit :=
  if n ≤ cap then .ok () else .error "S001"

private def readToBytesAction (cap : Nat) (result : ReadResult) :
    Except String LoopAction :=
  match result with
  | .ok 0 => .ok .finish
  | .ok n =>
      match sliceCheck cap n with
      | .error code => .error code
      | .ok () => .ok (.append n)
  | .err => .ok .propagate

private def readToBytesCap : Nat := 4096

private theorem ok_zero_finishes (cap : Nat) :
    readToBytesAction cap (.ok 0) = .ok .finish := rfl

private theorem err_propagates (cap : Nat) :
    readToBytesAction cap .err = .ok .propagate := rfl

private theorem over_capacity_fails_s001 :
    readToBytesAction 2 (.ok 3) = .error "S001" := rfl

private theorem within_capacity_appends (cap n : Nat) (hpos : 0 < n)
    (hle : n ≤ cap) :
    readToBytesAction cap (.ok n) = .ok (.append n) := by
  cases n with
  | zero => omega
  | succ k =>
      simp only [readToBytesAction]
      unfold sliceCheck
      rw [ite_eq_left hle]

private structure OutputQueue where
  size : Nat
  dropped : Bool

private def OutputQueue.appendBytes (o : OutputQueue) (n : Nat) : OutputQueue :=
  { o with size := o.size + n }

private def OutputQueue.drop (o : OutputQueue) : OutputQueue :=
  { o with dropped := true }

private def executeReadStep (r : CallbackRun) (out : OutputQueue) :
    LoopAction × SlotMemory × OutputQueue :=
  match r.result with
  | .ok 0 => (.finish, r.after, out)
  | .ok n =>
      match sliceCheck r.before.cap n with
      | .ok () => (.append n, r.after, out.appendBytes n)
      | .error code => (.failed code, r.after, out)
  | .err => (.propagate, r.after, out.drop)

/-- One iteration of the `read_to_bytes` loop: a callback run plus the number
of buffer bytes appended after it (zero for the finish/error rounds). -/
private structure ReadRound where
  run : CallbackRun
  appended : Nat

/-- Finite callback rounds reusing the same buffer memory between rounds. -/
private inductive ReadLoopRuns : SlotMemory → List ReadRound → SlotMemory → Prop
  | nil (m : SlotMemory) : ReadLoopRuns m [] m
  | append {m m' : SlotMemory} {r : CallbackRun} {n : Nat}
      {rest : List ReadRound}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .ok n) (hpos : 0 < n)
      (hfresh : r.thisCallFresh n)
      (hrest : ReadLoopRuns r.after rest m') :
      ReadLoopRuns m ({ run := r, appended := n } :: rest) m'
  | finish {m : SlotMemory} {r : CallbackRun}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .ok 0) :
      ReadLoopRuns m [{ run := r, appended := 0 }] r.after
  | error {m : SlotMemory} {r : CallbackRun}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .err) :
      ReadLoopRuns m [{ run := r, appended := 0 }] r.after

private theorem readLoopRuns_bufferLayout {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    (hlayout : BufferLayout m) : BufferLayout m' := by
  induction h with
  | nil => exact hlayout
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      exact ih (callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout))
  | finish hbefore hvalid hresult =>
      exact callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)
  | error hbefore hvalid hresult =>
      exact callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)

private theorem readLoopRuns_cap_same {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m') : m'.cap = m.cap := by
  induction h with
  | nil => rfl
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      rw [ih, callback_valid_cap hvalid, hbefore]
  | finish hbefore hvalid hresult =>
      rw [callback_valid_cap hvalid, hbefore]
  | error hbefore hvalid hresult =>
      rw [callback_valid_cap hvalid, hbefore]

private theorem readLoopRuns_rounds_bufferLayout {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    (hlayout : BufferLayout m) {item : ReadRound} (hmem : item ∈ rounds) :
    BufferLayout item.run.before ∧ BufferLayout item.run.after := by
  induction h with
  | nil => simp at hmem
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      simp only [List.mem_cons] at hmem
      rcases hmem with rfl | htail
      · refine ⟨?_, ?_⟩
        · rw [hbefore]
          exact hlayout
        · apply callback_valid_bufferLayout hvalid
          rw [hbefore]
          exact hlayout
      · exact ih (callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)) htail
  | finish hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      refine ⟨?_, ?_⟩
      · rw [hbefore]
        exact hlayout
      · apply callback_valid_bufferLayout hvalid
        rw [hbefore]
        exact hlayout
  | error hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      refine ⟨?_, ?_⟩
      · rw [hbefore]
        exact hlayout
      · apply callback_valid_bufferLayout hvalid
        rw [hbefore]
        exact hlayout

private theorem readLoopRuns_round_facts {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    {item : ReadRound} (hmem : item ∈ rounds) (hpos : 0 < item.appended) :
    CallbackValid item.run ∧ item.run.thisCallFresh item.appended ∧
      item.run.result = .ok item.appended ∧
      ∀ j, j < item.appended → item.run.wrote j := by
  induction h with
  | nil => simp at hmem
  | append hbefore hvalid hresult hpos0 hfresh hrest ih =>
      simp only [List.mem_cons] at hmem
      rcases hmem with rfl | htail
      · exact ⟨hvalid, hfresh, hresult, fun j hj => hfresh.2 j hj⟩
      · exact ih htail
  | finish hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      simp at hpos
  | error hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      simp at hpos

private theorem readLoopRuns_appended_from_round {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    {item : ReadRound} (hmem : item ∈ rounds) (hpos : 0 < item.appended)
    {j : Nat} (hj : j < item.appended) :
    ∃ cell v,
      item.run.after.state.storage (item.run.after.slotAddr j) = some cell ∧
      cell.content = v ∧
      lastWriteValue item.run.trace j = some v ∧
      item.run.wrote j := by
  obtain ⟨hvalid, _, _, hwrote⟩ := readLoopRuns_round_facts h hmem hpos
  have hw := hwrote j hj
  obtain ⟨v, hlast⟩ := lastWriteValue_some_of_wroteIn hw
  have hst := (traceRuns_storage_lastWrite hvalid.runs j).1 v hlast
  rcases hst with ⟨cell, hcell, _, hcontent⟩
  refine ⟨cell, v, ?_, hcontent, hlast, hw⟩
  rw [traceRuns_slotAddr hvalid.runs j]
  exact hcell

/-! ### Callback boundary theorems and two-slot examples -/

private def sameMemoryRun (m : SlotMemory) (result : ReadResult) : CallbackRun :=
  { before := m, after := m, result := result, trace := [] }

private theorem sameMemoryRun_valid (m : SlotMemory) (result : ReadResult) :
    CallbackValid (sameMemoryRun m result) :=
  ⟨TraceRuns.nil m⟩

private theorem callback_append_from_readability {r : CallbackRun} {n : Nat}
    (hcap : r.after.cap = r.before.cap) (hbound : n ≤ r.before.cap)
    (hread : ∀ i, i < n → r.after.readable i) :
    r.after.appendReady n := by
  exact ⟨by rw [hcap]; exact hbound, hread⟩

private theorem callback_fresh_from_writes {r : CallbackRun} {n : Nat}
    (hvalid : CallbackValid r) (hbound : n ≤ r.before.cap)
    (hwrote : ∀ i, i < n → r.wrote i) :
    r.thisCallFresh n := by
  refine ⟨⟨?_, ?_⟩, hwrote⟩
  · rw [callback_valid_cap hvalid]
    exact hbound
  · intro i hi
    exact callback_valid_wrote_readable hvalid (hwrote i hi)

private theorem callback_4096_fresh {r : CallbackRun} {n : Nat}
    (hvalid : CallbackValid r) (hcap : r.before.cap = readToBytesCap)
    (hbound : n ≤ 4096) (hwrote : ∀ i, i < n → r.wrote i) :
    r.thisCallFresh n := by
  apply callback_fresh_from_writes hvalid _ hwrote
  rw [hcap]
  exact hbound

private def twoWrittenSlot : SlotMemory :=
  writeSlot (writeSlot emptyTwoSlot 0 byteValue) 1 byteValue

private theorem twoWrittenSlot_readable0 : twoWrittenSlot.readable 0 := by
  have h := both_slots_need_both_writes
  simpa [twoWrittenSlot] using h.1

private theorem twoWrittenSlot_readable1 : twoWrittenSlot.readable 1 := by
  have h := both_slots_need_both_writes
  simpa [twoWrittenSlot] using h.2.1


private theorem read_before_write_rejected (m : SlotMemory) (v : Value)
    (hnot : ¬ m.readable 0) (after : SlotMemory) :
    ¬ TraceRuns m [.read 0, .write 0 v] after := by
  intro h
  cases h with
  | read hr _ => exact hnot hr

private theorem write_then_read_executes :
    TraceRuns emptyTwoSlot [.write 0 byteValue, .read 0]
      (writeSlot emptyTwoSlot 0 byteValue) := by
  refine TraceRuns.write (m := emptyTwoSlot) (i := 0) (v := byteValue)
    (rest := [.read 0]) (m' := writeSlot emptyTwoSlot 0 byteValue)
    (by decide) rfl trivial ?_
  refine TraceRuns.read (i := 0) ?_ (TraceRuns.nil _)
  exact writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial

private theorem read_then_write_same_sets :
    wroteIn [.read 0, .write 0 byteValue] 0 ∧ readIn [.read 0, .write 0 byteValue] 0 ∧
      wroteIn [.write 0 byteValue, .read 0] 0 ∧ readIn [.write 0 byteValue, .read 0] 0 := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact Or.inl rfl
  · exact Or.inl rfl
  · exact Or.inl rfl
  · exact Or.inl rfl

private theorem first_write_one_callback :
    ∃ r : CallbackRun, r.result = .ok 1 ∧ CallbackValid r ∧
      r.after.appendReady 1 ∧ r.thisCallFresh 1 := by
  let before := emptyTwoSlot
  let after := writeSlot before 0 byteValue
  have hafter0 : after.readable 0 :=
    writeSlot_readable_self emptyTwoSlot 0 byteValue (by decide) rfl trivial
  let r : CallbackRun :=
    { before := before, after := after, result := .ok 1,
      trace := [.write 0 byteValue] }
  have htrace : TraceRuns before [.write 0 byteValue] after := by
    refine TraceRuns.write (m := before) (i := 0) (v := byteValue) (rest := [])
      (m' := after) (by decide) rfl trivial (TraceRuns.nil after)
  have hvalid : CallbackValid r := ⟨htrace⟩
  refine ⟨r, rfl, hvalid, ?_, ?_⟩
  · exact callback_append_from_readability (r := r) (n := 1)
      (callback_valid_cap hvalid) (by decide)
      (fun i hi => by
        have hi0 : i = 0 := by omega
        subst hi0
        exact hafter0)
  · exact callback_fresh_from_writes hvalid (by decide)
      (fun i hi => by
        have hi0 : i = 0 := by omega
        subst hi0
        exact Or.inl rfl)

private theorem count_alone_not_readable :
    ∃ r : CallbackRun, r.result = .ok 1 ∧ r.before.cap = 2 ∧
      CallbackValid r ∧ ¬ r.after.appendReady 1 := by
  let r := sameMemoryRun emptyTwoSlot (.ok 1)
  have hvalid : CallbackValid r := sameMemoryRun_valid emptyTwoSlot (.ok 1)
  refine ⟨r, rfl, rfl, hvalid, ?_⟩
  intro h
  have hr0 := h.2 0 (by decide)
  exact emptyTwoSlot_not_readable 0 hr0

private theorem count_alone_not_fresh :
    ∃ r : CallbackRun, r.result = .ok 1 ∧ r.before.cap = 2 ∧
      CallbackValid r ∧ r.after.appendReady 1 ∧ ¬ r.thisCallFresh 1 := by
  let r := sameMemoryRun twoWrittenSlot (.ok 1)
  have hvalid : CallbackValid r := sameMemoryRun_valid twoWrittenSlot (.ok 1)
  have hready : r.after.appendReady 1 := by
    refine ⟨by decide, ?_⟩
    intro i hi
    have hi0 : i = 0 := by omega
    subst hi0
    exact twoWrittenSlot_readable0
  refine ⟨r, rfl, rfl, hvalid, hready, ?_⟩
  intro hfresh
  have hw : r.wrote 0 := hfresh.2 0 (by decide)
  exact hw

private theorem callback_read_requires {r : CallbackRun} {i : Nat}
    (hvalid : CallbackValid r) (hread : r.reads i)
    (hnot : ¬ r.before.readable i) : r.wrote i := by
  rcases traceRuns_read_requires_prior hvalid.runs hread with hbefore | hwrote
  · exact absurd hbefore hnot
  · exact hwrote

private theorem callback_effect_survives_error {r : CallbackRun}
    (hres : r.result = .err) (out : OutputQueue) :
    executeReadStep r out = (.propagate, r.after, out.drop) := by
  unfold executeReadStep
  rw [hres]

private theorem over_capacity_step_keeps_callback_effects {r : CallbackRun}
    (hres : r.result = .ok 3) (hcap : r.before.cap = 2) (out : OutputQueue) :
    executeReadStep r out = (.failed "S001", r.after, out) := by
  unfold executeReadStep
  rw [hres]
  unfold sliceCheck
  rw [hcap]
  rfl

private theorem zero_result_has_no_append_needed (cap : Nat) :
    readToBytesAction cap (.ok 0) = .ok .finish ∧
      (∀ i, i < 0 → False) := by
  exact ⟨rfl, by omega⟩

private theorem over_capacity_rejected_by_slice_check :
    readToBytesAction 2 (.ok 3) = .error "S001" := rfl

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
private def VecInv (v : VecState) : Prop :=
  v.mem.stride = v.stride.bytes ∧
  v.mem.owner.token = v.token ∧
  v.mem.owner.origin.base = v.mem.base ∧
  v.mem.owner.origin.requested = v.mem.cap * v.stride.bytes ∧
  v.mem.cap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES ∧
  addressFits64 (v.mem.base + v.mem.cap * v.stride.bytes) ∧
  v.len ≤ v.mem.cap ∧
  (∀ i, i < v.len → v.mem.readable i) ∧
  (∀ i, v.mem.initialized i → v.mem.readable i) ∧
  (v.mem.cap = 0 → v.len = 0 ∧ v.live = false) ∧
  (0 < v.mem.cap → v.live = true)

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
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · simp [emptyVec, emptyVecMem, stride1]
  constructor
  · unfold addressFits64 U64_LIMIT
    simp [emptyVec, emptyVecMem]
  constructor
  · simp [emptyVec, emptyVecMem]
  constructor
  · intro i hi; simp [emptyVec] at hi
  constructor
  · intro i hi; simp [emptyVec, emptyVecMem] at hi
  constructor
  · intro h; simp [emptyVec, emptyVecMem]
  · intro h; simp [emptyVec, emptyVecMem] at h

private def writeVecSlot (v : VecState) (i : Nat) (value : Value) : VecState :=
  { v with mem := writeSlot v.mem i value }

private theorem writeVecSlot_preserves_inv {v : VecState} {i : Nat} {value : Value}
    (hinv : VecInv v) (hcap : i < v.mem.cap)
    (hwidth : value.width = v.stride.bytes)
    (hsource : ValueSourced v.mem.state value) :
    VecInv (writeVecSlot v i value) := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle, hprefix,
    hinit, hcap0, hcapPos⟩
  have hself : (writeVecSlot v i value).readable i := by
    unfold VecState.readable writeVecSlot
    apply writeSlot_readable_self
    · simpa using hcap
    · simpa [hstride] using hwidth
    · simpa using hsource
  have hother : ∀ j, j ≠ i → v.mem.readable j →
      (writeVecSlot v i value).readable j := by
    intro j hj hr
    exact writeSlot_readable_other v.mem i j value hj hr
  have hnewReadable : ∀ j, (writeVecSlot v i value).mem.initialized j →
      (writeVecSlot v i value).mem.readable j := by
    intro j hj
    unfold VecState.readable at hself
    have hj' : j = i ∨ v.mem.initialized j := by
      simpa [writeVecSlot, writeSlot] using hj
    rcases hj' with rfl | hold
    · exact hself
    · by_cases hji : j = i
      · subst hji
        exact hself
      · exact hother j hji (hinit j hold)
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, hnewReadable, ?_, ?_⟩
  · simpa [writeVecSlot] using hstride
  · simpa [writeVecSlot] using htok
  · simpa [writeVecSlot] using hbase
  · simpa [writeVecSlot] using hreq
  · simpa [writeVecSlot] using hfitmax
  · simpa [writeVecSlot] using haddr
  · simpa [writeVecSlot] using hlenle
  · intro j hj
    by_cases hji : j = i
    · subst hji
      exact hself
    · exact hother j hji (hprefix j hj)
  · intro hcapzero
    have h0 : v.mem.cap = 0 := by simpa [writeVecSlot] using hcapzero
    exact hcap0 h0
  · intro hpos
    exact hcapPos (by simpa [writeVecSlot] using hpos)

private theorem writeVecSlot_cap {v : VecState} {i : Nat} {value : Value} :
    (writeVecSlot v i value).mem.cap = v.mem.cap := rfl

private theorem writeVecSlot_state_storage {v : VecState} {i : Nat} {value : Value} :
    (writeVecSlot v i value).mem.state.storage =
      setStorageAt v.mem.state.storage (v.mem.slotAddr i)
        { owner := v.mem.owner, content := value } := by
  simp [writeVecSlot, writeSlot]

private theorem writeVecSlot_storage_other {v : VecState} {i : Nat} {value : Value}
    {addr : Nat} (haddr : v.mem.slotAddr i ≠ addr) :
    (writeVecSlot v i value).mem.state.storage addr = v.mem.state.storage addr := by
  unfold writeVecSlot writeSlot
  change (if addr = v.mem.slotAddr i then
      some { owner := v.mem.owner, content := value }
    else v.mem.state.storage addr) = v.mem.state.storage addr
  rw [ite_eq_right (fun h => haddr h.symm)]

private theorem writeVecSlot_readable_self {v : VecState} {i : Nat} {value : Value}
    (hcap : i < v.mem.cap) (hwidth : value.width = v.mem.stride)
    (hsource : ValueSourced v.mem.state value) :
    (writeVecSlot v i value).readable i := by
  unfold VecState.readable writeVecSlot
  exact writeSlot_readable_self v.mem i value hcap hwidth hsource

private theorem writeVecSlot_readable_other {v : VecState} {i j : Nat} {value : Value}
    (hij : j ≠ i) (h : v.mem.readable j) :
    (writeVecSlot v i value).readable j := by
  unfold VecState.readable writeVecSlot
  exact writeSlot_readable_other v.mem i j value hij h

private theorem writeVecSlot_len (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).len = v.len := rfl

private theorem writeVecSlot_cap' (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).mem.cap = v.mem.cap := rfl

private theorem writeVecSlot_owner (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).mem.owner = v.mem.owner := rfl

private theorem writeVecSlot_stride' (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).mem.stride = v.mem.stride := rfl

private theorem writeVecSlot_base (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).mem.base = v.mem.base := rfl

private theorem writeVecSlot_token (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).token = v.token := rfl

private theorem writeVecSlot_strideField (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).stride = v.stride := rfl

private theorem writeVecSlot_live (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).live = v.live := rfl


private def readSlotValue (v : VecState) (i : Nat) : Option Value :=
  match v.mem.state.storage (v.mem.slotAddr i) with
  | none => none
  | some cell => some cell.content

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

private theorem writeVecSlot_objects (v : VecState) (i : Nat) (value : Value) :
    (writeVecSlot v i value).mem.state.objects = v.mem.state.objects := rfl

private theorem appendFrom_zero (reserved source : VecState) (targetLen : Nat) :
    appendFrom reserved source targetLen 0 = reserved := rfl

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

private theorem appendFrom_fields (reserved source : VecState) (targetLen count : Nat)
    (vals : Nat → Value)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j)) :
    (appendFrom reserved source targetLen count).mem.cap = reserved.mem.cap ∧
    (appendFrom reserved source targetLen count).mem.stride = reserved.mem.stride ∧
    (appendFrom reserved source targetLen count).mem.owner = reserved.mem.owner ∧
    (appendFrom reserved source targetLen count).mem.base = reserved.mem.base ∧
    (appendFrom reserved source targetLen count).mem.state.objects =
      reserved.mem.state.objects ∧
    (appendFrom reserved source targetLen count).token = reserved.token ∧
    (appendFrom reserved source targetLen count).stride = reserved.stride ∧
    (appendFrom reserved source targetLen count).live = reserved.live := by
  induction count with
  | zero => exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
  | succ k ih =>
      rw [appendFrom_step_some reserved source targetLen k (vals k)
        (hvals k (by omega))]
      have hprev := ih (fun j hj => hvals j (by omega))
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
        simp only [writeVecSlot_cap', writeVecSlot_stride', writeVecSlot_owner,
          writeVecSlot_base, writeVecSlot_token, writeVecSlot_strideField,
          writeVecSlot_live, writeVecSlot_objects] <;>
        first | exact hprev.1 | exact hprev.2.1 | exact hprev.2.2.1 |
          exact hprev.2.2.2.1 | exact hprev.2.2.2.2.1 | exact hprev.2.2.2.2.2.1 |
          exact hprev.2.2.2.2.2.2.1 | exact hprev.2.2.2.2.2.2.2

private theorem appendFrom_slotAddr (reserved source : VecState) (targetLen count : Nat)
    (vals : Nat → Value)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j)) (j : Nat) :
    (appendFrom reserved source targetLen count).mem.slotAddr j =
      reserved.mem.slotAddr j := by
  have hf := appendFrom_fields reserved source targetLen count vals hvals
  unfold SlotMemory.slotAddr
  rw [hf.2.1, hf.2.2.2.1]

private theorem appendFrom_len (reserved source : VecState) (targetLen count : Nat)
    (vals : Nat → Value)
    (hlen : reserved.len = targetLen)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j)) :
    (appendFrom reserved source targetLen count).len = targetLen + count := by
  induction count with
  | zero =>
      rw [appendFrom_zero]
      exact hlen
  | succ k ih =>
      rw [appendFrom_step_some reserved source targetLen k (vals k)
        (hvals k (by omega))]
      rfl

private theorem appendFrom_storage_outside (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (addr : Nat)
    (hnot : ∀ i, i < count → addr ≠ reserved.mem.slotAddr (targetLen + i)) :
    (appendFrom reserved source targetLen count).mem.state.storage addr =
      reserved.mem.state.storage addr := by
  induction count with
  | zero =>
      rw [appendFrom_zero]
  | succ k ih =>
      have hnotk : ∀ i, i < k → addr ≠ reserved.mem.slotAddr (targetLen + i) :=
        fun i hi => hnot i (by omega)
      have hprev := ih (fun j hj => hvals j (by omega)) hnotk
      rw [appendFrom_step_some reserved source targetLen k (vals k)
        (hvals k (by omega))]
      have hfields := appendFrom_fields reserved source targetLen k vals
        (fun j hj => hvals j (by omega))
      have hne : (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k) ≠
          addr := by
        intro heq
        apply hnot k (by omega)
        unfold SlotMemory.slotAddr at heq ⊢
        rw [hfields.2.1, hfields.2.2.2.1] at heq
        exact heq.symm
      change (writeVecSlot (appendFrom reserved source targetLen k) (targetLen + k)
        (vals k)).mem.state.storage addr = _
      rw [writeVecSlot_storage_other hne]
      exact hprev

private theorem appendFrom_old_prefix (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hres : VecInv reserved) (hlen : reserved.len = targetLen)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j)) :
    ∀ i, i < targetLen →
      ∃ cellO cellN,
        reserved.mem.state.storage (reserved.mem.slotAddr i) = some cellO ∧
        (appendFrom reserved source targetLen count).mem.state.storage
          (reserved.mem.slotAddr i) = some cellN ∧
        cellN.content = cellO.content ∧
        cellN.owner = (appendFrom reserved source targetLen count).mem.owner ∧
        (appendFrom reserved source targetLen count).mem.readable i := by
  intro i hi
  induction count with
  | zero =>
      have hi' : i < reserved.len := by rw [hlen]; exact hi
      have hread := hres.2.2.2.2.2.2.2.1 i hi'
      rw [appendFrom_zero]
      unfold SlotMemory.readable at hread
      rcases hread with ⟨hcap, hinit, cell, hcell, hval⟩
      refine ⟨cell, cell, hcell, hcell, rfl, hval.1, ?_⟩
      unfold SlotMemory.readable
      exact ⟨hcap, hinit, cell, hcell, hval⟩
  | succ k ih =>
      have hprev := ih (fun j hj => hvals j (by omega))
      obtain ⟨cellO, cellN, hO, hN, hcontent, howner, hread⟩ := hprev
      rw [appendFrom_step_some reserved source targetLen k (vals k)
        (hvals k (by omega))]
      have hne : reserved.mem.slotAddr (targetLen + k) ≠ reserved.mem.slotAddr i := by
        apply slotAddr_ne reserved.mem
        omega
      have hstorage : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).mem.state.storage (reserved.mem.slotAddr i) =
          some cellN := by
        have hfields := appendFrom_fields reserved source targetLen k vals
          (fun j hj => hvals j (by omega))
        have hnePrev : (appendFrom reserved source targetLen k).mem.slotAddr
            (targetLen + k) ≠ reserved.mem.slotAddr i := by
          unfold SlotMemory.slotAddr
          rw [hfields.2.1, hfields.2.2.2.1]
          exact hne
        rw [writeVecSlot_storage_other hnePrev]
        exact hN
      refine ⟨cellO, cellN, hO, ?_, hcontent, ?_, ?_⟩
      · simpa using hstorage
      · have hfields := appendFrom_fields reserved source targetLen k vals
          (fun j hj => hvals j (by omega))
        have hoprev : (appendFrom reserved source targetLen k).mem.owner = reserved.mem.owner := hfields.2.2.1
        simp [writeVecSlot_owner, howner, hoprev]
      · exact writeVecSlot_readable_other (v := appendFrom reserved source targetLen k)
          (i := targetLen + k) (j := i) (value := vals k) (by omega) hread

private theorem valueSourced_objects_eq {s1 s2 : State} (h : s1.objects = s2.objects)
    (v : Value) : ValueSourced s1 v ↔ ValueSourced s2 v := by
  cases v with
  | scalar width bits => simp [ValueSourced]
  | pointer view =>
      unfold ValueSourced ViewSourced
      rw [h]

private theorem appendFrom_inv (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hinv : VecInv reserved) (hlen : reserved.len = targetLen)
    (hcap : targetLen + count ≤ reserved.mem.cap)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (hwidth : ∀ j, j < count → (vals j).width = reserved.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced reserved.mem.state (vals j)) :
    VecInv (appendFrom reserved source targetLen count) := by
  induction count with
  | zero =>
      rw [appendFrom_zero]
      exact hinv
  | succ k ih =>
      have hprevInv := ih (by omega) (fun j hj => hvals j (by omega))
        (fun j hj => hwidth j (by omega)) (fun j hj => hsource j (by omega))
      have hlenPrev : (appendFrom reserved source targetLen k).len = targetLen + k :=
        appendFrom_len reserved source targetLen k vals hlen
          (fun j hj => hvals j (by omega))
      have hfields := appendFrom_fields reserved source targetLen k vals
        (fun j hj => hvals j (by omega))
      have hcapPrev : (appendFrom reserved source targetLen k).mem.cap = reserved.mem.cap := hfields.1
      have hstridePrev : (appendFrom reserved source targetLen k).stride = reserved.stride :=
        hfields.2.2.2.2.2.2.1
      have hindex : targetLen + k < (appendFrom reserved source targetLen k).mem.cap := by
        rw [hcapPrev]; omega
      have hwidthk : (vals k).width = (appendFrom reserved source targetLen k).stride.bytes := by
        rw [hstridePrev]
        exact hwidth k (by omega)
      have hwidthMem : (vals k).width = (appendFrom reserved source targetLen k).mem.stride :=
        hwidthk.trans hprevInv.1.symm
      have hsrcK : ValueSourced (appendFrom reserved source targetLen k).mem.state (vals k) := by
        have hobj := hfields.2.2.2.2.1
        have hs := hsource k (by omega)
        exact (valueSourced_objects_eq hobj (vals k)).mpr hs
      have hwrittenInv := writeVecSlot_preserves_inv hprevInv hindex hwidthk hsrcK
      have hwrittenLen : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).len = targetLen + k := by
        rw [writeVecSlot_len, hlenPrev]
      have hreadNew : (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)).mem.readable (targetLen + k) :=
        writeVecSlot_readable_self hindex hwidthMem hsrcK
      rw [appendFrom_step_some reserved source targetLen k (vals k)
        (hvals k (by omega))]
      change VecInv { (writeVecSlot (appendFrom reserved source targetLen k)
          (targetLen + k) (vals k)) with len := targetLen + k + 1 }
      have hcapW : targetLen + k + 1 ≤
          (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).mem.cap := by
        rw [writeVecSlot_cap', hcapPrev]; omega
      rcases hwrittenInv with ⟨hs, ht, hb, hreq, hfit, haddr, hlenle, hprefix, hinit,
        hcap0, hcapPos⟩
      refine ⟨hs, ht, hb, hreq, hfit, haddr, ?_, ?_, hinit, ?_, ?_⟩
      · exact hcapW
      · intro i hi
        have hi' : i < (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).len + 1 := by
          simpa [hwrittenLen] using hi
        by_cases hlt : i < (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).len
        · exact hprefix i hlt
        · have heq : i = (writeVecSlot (appendFrom reserved source targetLen k)
              (targetLen + k) (vals k)).len := by omega
          subst heq
          rw [hwrittenLen]
          exact hreadNew
      · intro hcapzero
        have hcapzero' : (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).mem.cap = 0 := by
          simpa using hcapzero
        have := hcapW
        rw [hcapzero'] at this
        omega
      · intro hpos
        exact hcapPos (by simpa using hpos)

private theorem appendFrom_new_values (reserved source : VecState)
    (targetLen count : Nat) (vals : Nat → Value)
    (hinv : VecInv reserved) (hlen : reserved.len = targetLen)
    (hcap : targetLen + count ≤ reserved.mem.cap)
    (hvals : ∀ j, j < count → readSlotValue source j = some (vals j))
    (hwidth : ∀ j, j < count → (vals j).width = reserved.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced reserved.mem.state (vals j)) :
    ∀ j, j < count →
      ∃ cellS cellN,
        source.mem.state.storage (source.mem.slotAddr j) = some cellS ∧
        cellS.content = vals j ∧
        (appendFrom reserved source targetLen count).mem.state.storage
          (reserved.mem.slotAddr (targetLen + j)) = some cellN ∧
        cellN.content = vals j ∧
        cellN.owner = (appendFrom reserved source targetLen count).mem.owner ∧
        (appendFrom reserved source targetLen count).mem.readable (targetLen + j) := by
  induction count with
  | zero =>
      intro j hj
      omega
  | succ k ih =>
      intro j hj
      have hcapk : targetLen + k ≤ reserved.mem.cap := by omega
      have hvalK := hvals k (by omega)
      have hfields := appendFrom_fields reserved source targetLen k vals
        (fun x hx => hvals x (by omega))
      have hprevInv := appendFrom_inv reserved source targetLen k vals hinv hlen hcapk
        (fun x hx => hvals x (by omega)) (fun x hx => hwidth x (by omega))
        (fun x hx => hsource x (by omega))
      rw [appendFrom_step_some reserved source targetLen k (vals k) hvalK]
      by_cases hjk : j < k
      · have hprev := ih hcapk (fun x hx => hvals x (by omega))
          (fun x hx => hwidth x (by omega)) (fun x hx => hsource x (by omega))
        obtain ⟨cellS, cellN, hS, hcS, hN, hcN, hown, hread⟩ := hprev j hjk
        have hN' : (appendFrom reserved source targetLen k).mem.state.storage
            ((appendFrom reserved source targetLen k).mem.slotAddr (targetLen + j)) =
              some cellN := by
          unfold SlotMemory.slotAddr
          rw [hfields.2.1, hfields.2.2.2.1]
          exact hN
        have hne : (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + j) ≠
            (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k) :=
          slotAddr_ne _ (by omega)
        have hswitch : reserved.mem.slotAddr (targetLen + j) =
            (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + j) := by
          unfold SlotMemory.slotAddr
          rw [hfields.2.1, hfields.2.2.2.1]
        have hstorage : (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).mem.state.storage
            (reserved.mem.slotAddr (targetLen + j)) = some cellN := by
          rw [hswitch]
          rw [writeVecSlot_storage_other hne.symm]
          exact hN'
        have hoprev : (appendFrom reserved source targetLen k).mem.owner =
            reserved.mem.owner := hfields.2.2.1
        have howner : cellN.owner = (writeVecSlot (appendFrom reserved source targetLen k)
            (targetLen + k) (vals k)).mem.owner := by
          rw [writeVecSlot_owner, hoprev]
          exact hown.trans (by rw [hoprev])
        refine ⟨cellS, cellN, hS, hcS, ?_, hcN, howner, ?_⟩
        · simpa using hstorage
        · exact writeVecSlot_readable_other (v := appendFrom reserved source targetLen k)
            (i := targetLen + k) (j := targetLen + j) (value := vals k) (by omega) hread
      · have hjk' : j = k := by omega
        subst j
        unfold readSlotValue at hvalK
        cases hstore : source.mem.state.storage (source.mem.slotAddr k) with
        | none => simp [hstore] at hvalK
        | some cellS =>
            have hcS : cellS.content = vals k := by simpa [hstore] using hvalK
            let cellN : Cell :=
              { owner := (appendFrom reserved source targetLen k).mem.owner,
                content := vals k }
            have hoprev : (appendFrom reserved source targetLen k).mem.owner =
                reserved.mem.owner := hfields.2.2.1
            have hwideq : (vals k).width = (appendFrom reserved source targetLen k).stride.bytes := by
              rw [hfields.2.2.2.2.2.2.1]
              exact hwidth k (by omega)
            have hwideqMem : (vals k).width =
                (appendFrom reserved source targetLen k).mem.stride :=
              hwideq.trans hprevInv.1.symm
            have hobj := hfields.2.2.2.2.1
            have hsrcPrev : ValueSourced (appendFrom reserved source targetLen k).mem.state
                (vals k) := (valueSourced_objects_eq hobj (vals k)).mpr (hsource k (by omega))
            have hcapIdx : targetLen + k < (appendFrom reserved source targetLen k).mem.cap := by
              rw [hfields.1]; omega
            have hread : (writeVecSlot (appendFrom reserved source targetLen k)
                (targetLen + k) (vals k)).mem.readable (targetLen + k) :=
              writeVecSlot_readable_self hcapIdx hwideqMem hsrcPrev
            have hswitch : reserved.mem.slotAddr (targetLen + k) =
                (appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k) := by
              unfold SlotMemory.slotAddr
              rw [hfields.2.1, hfields.2.2.2.1]
            have hstoreAddr : (writeVecSlot (appendFrom reserved source targetLen k)
                (targetLen + k) (vals k)).mem.state.storage
                ((appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k)) =
                some cellN := by
              change (setStorageAt (appendFrom reserved source targetLen k).mem.state.storage
                ((appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k))
                { owner := (appendFrom reserved source targetLen k).mem.owner,
                  content := vals k })
                ((appendFrom reserved source targetLen k).mem.slotAddr (targetLen + k)) =
                  some cellN
              unfold setStorageAt
              rw [ite_eq_left rfl]
            have hstoreRes : (writeVecSlot (appendFrom reserved source targetLen k)
                (targetLen + k) (vals k)).mem.state.storage
                (reserved.mem.slotAddr (targetLen + k)) = some cellN := by
              rw [hswitch]
              exact hstoreAddr
            refine ⟨cellS, cellN, rfl, hcS, ?_, rfl, ?_, ?_⟩
            · simpa using hstoreRes
            · simp only [cellN, writeVecSlot_owner, hoprev]
            · simpa using hread

private theorem readSlotValue_of_readable {v : VecState} {i : Nat}
    (h : v.mem.readable i) : ∃ value, readSlotValue v i = some value := by
  unfold SlotMemory.readable at h
  rcases h with ⟨_, _, cell, hcell, _⟩
  unfold readSlotValue
  rw [hcell]
  exact ⟨cell.content, rfl⟩

private theorem push_slot_preserves_inv {v : VecState} {value : Value}
    (hinv : VecInv v) (hspace : v.len < v.mem.cap)
    (hwidth : value.width = v.stride.bytes)
    (hsource : ValueSourced v.mem.state value) :
    VecInv { writeVecSlot v v.len value with len := v.len + 1 } := by
  have hvstride : v.mem.stride = v.stride.bytes := hinv.1
  have hwrite := writeVecSlot_preserves_inv (v := v) (i := v.len) (value := value)
    hinv hspace hwidth hsource
  rcases hwrite with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle,
    hprefix, hinit, hcap0, hcapPos⟩
  refine ⟨hstride, htok, hbase, hreq, hfitmax, haddr, ?_, ?_, hinit, ?_, ?_⟩
  · simpa [writeVecSlot] using Nat.succ_le_of_lt hspace
  · intro i hi
    have hi' : i < v.len ∨ i = v.len := by
      have hi2 : i < v.len + 1 := by simpa [writeVecSlot] using hi
      omega
    rcases hi' with hlt | heq
    · exact hprefix i hlt
    · subst heq
      exact writeSlot_readable_self v.mem v.len value hspace
        (by rw [hvstride]; exact hwidth) hsource
  · intro hcapzero
    have h0 : v.mem.cap = 0 := by simpa [writeVecSlot] using hcapzero
    have hz := hcap0 h0
    omega
  · intro hpos
    exact hcapPos (by simpa [writeVecSlot] using hpos)

private def popVec (v : VecState) : Option (Value × VecState) :=
  if _hzero : v.len = 0 then none
  else
    let last := v.len - 1
    let v' := { v with len := last }
    match readSlotValue v' last with
    | some value => some (value, v')
    | none => none

private theorem pop_empty_none (v : VecState) (hzero : v.len = 0) :
    popVec v = none := by
  unfold popVec
  rw [dite_eq_left hzero]

private theorem pop_nonempty_result {v : VecState} (hinv : VecInv v) (hpos : 0 < v.len) :
    ∃ value v', popVec v = some (value, v') ∧ v' = { v with len := v.len - 1 } ∧
      VecInv v' := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle,
    hprefix, hinit, hcap0, hcapPos⟩
  unfold popVec
  have hzero : ¬ v.len = 0 := by omega
  rw [dite_eq_right hzero]
  have hread : v.mem.readable (v.len - 1) := hprefix (v.len - 1) (by omega)
  have hval : ∃ value, readSlotValue { v with len := v.len - 1 } (v.len - 1) =
      some value := by
    apply readSlotValue_of_readable (v := { v with len := v.len - 1 })
    exact hread
  rcases hval with ⟨value, hvalue⟩
  refine ⟨value, { v with len := v.len - 1 }, ?_, rfl, ?_⟩
  · simp only [hvalue]
  · refine ⟨hstride, htok, hbase, hreq, hfitmax, haddr, ?_, ?_, hinit, ?_, ?_⟩
    · change v.len - 1 ≤ v.mem.cap
      omega
    · intro i hi
      change i < v.len - 1 at hi
      exact hprefix i (by omega)
    · intro hcapzero
      have h0 : v.mem.cap = 0 := by simpa using hcapzero
      have hz := hcap0 h0
      omega
    · exact hcapPos

private theorem readSlotValue_ignore_len (v : VecState) (i : Nat) :
    readSlotValue { v with len := v.len - 1 } i = readSlotValue v i := rfl


/-! ## Allocation, resizing and release (T008) -/

private def resizeCheck (v : VecState) (newCap : Nat) : Except String Nat :=
  if newCap ≤ (U64_LIMIT - 1) / v.stride.bytes ∧
      newCap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES then
    .ok (newCap * v.stride.bytes)
  else
    .error "R001"

private theorem resize_overflow_rejected {v : VecState} {newCap : Nat}
    (h : ¬ (newCap ≤ (U64_LIMIT - 1) / v.stride.bytes ∧
      newCap * v.stride.bytes ≤ FAT_HEAP_MAX_BYTES)) :
    resizeCheck v newCap = .error "R001" := by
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
    (hNew : ∀ i, i < new.mem.cap → addr ≠ new.mem.slotAddr i) :
    new.mem.state.storage addr = old.mem.state.storage addr := by
  cases h with
  | allocate ha => exact ha.preservesOutside addr hOld hNew
  | realloc hr => exact hr.preservesOutside addr hOld hNew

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
    (hNew : ∀ i, i < after.mem.cap → addr ≠ after.mem.slotAddr i) :
    after.mem.state.storage addr = before.mem.state.storage addr := by
  cases h with
  | noGrowth _ => rfl
  | grown _ hgrow _ => exact grow_result_preserves_outside hgrow hOld hNew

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

private theorem reserve_no_growth_unchanged {before after : VecState} {additional : Nat}
    (h : ReserveStep before after additional)
    (hfit : additional ≤ before.mem.cap - before.len) : after = before := by
  cases h with
  | noGrowth _ => rfl
  | grown hneed _ _ => omega

private theorem no_growth_reserve_is_identity {before after : VecState} {additional : Nat}
    (h : ReserveStep before after additional)
    (hfit : additional ≤ before.mem.cap - before.len) :
    after = before ∧ after.mem.state.storage = before.mem.state.storage ∧
      after.token = before.token ∧
      (∀ i, after.mem.readable i ↔ before.mem.readable i) := by
  have heq := reserve_no_growth_unchanged h hfit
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

private theorem release_clears_old_cells {old after : VecState}
    (h : ReleaseResult old after) :
    after.len = 0 ∧ ∀ i, i < old.mem.cap →
      after.mem.state.storage (old.mem.base + i * old.mem.stride) = none :=
  ⟨h.lenZero, h.cleared⟩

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

/-! ## Push, as_slice and pop contracts (T009) -/

private inductive PushStep (v : VecState) (value : Value) : VecState → Prop
  | inPlace (hinv : VecInv v) (hspace : v.len < v.mem.cap)
      (hwidth : value.width = v.stride.bytes)
      (hsource : ValueSourced v.mem.state value) :
      PushStep v value { writeVecSlot v v.len value with len := v.len + 1 }
  | grown {new : VecState} {newCap : Nat} (hres : GrowResult v new newCap)
      (hspace : new.len < new.mem.cap)
      (hwidth : value.width = new.stride.bytes)
      (hsource : ValueSourced new.mem.state value) :
      PushStep v value { writeVecSlot new new.len value with len := new.len + 1 }

private theorem push_step_preserves_inv {v : VecState} {value : Value} {v' : VecState}
    (h : PushStep v value v') : VecInv v' := by
  cases h with
  | inPlace hinv hspace hwidth hsource =>
      exact push_slot_preserves_inv hinv hspace hwidth hsource
  | grown hres hspace hwidth hsource =>
      exact push_slot_preserves_inv (grow_result_inv hres) hspace hwidth hsource

private theorem push_step_len {v : VecState} {value : Value} : ∀ {v' : VecState},
    PushStep v value v' → v'.len = v.len + 1 := by
  intro v' h
  cases h with
  | inPlace _ _ _ _ => rfl
  | grown hres _ _ _ =>
      have hlen := grow_result_len hres
      rw [hlen]

private theorem as_slice_view_exists {v : VecState} (hinv : VecInv v) :
    ∃ auth, Within { start := 0, extent := v.len * v.stride.bytes }
        v.mem.owner.origin.userRange ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).origin =
        v.mem.owner.origin ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).token =
        v.token ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).sliceLength? =
        some v.len := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfit, haddr, hlenle, hprefix, hinit,
    hcap0, hcapPos⟩
  have hwithin : Within { start := 0, extent := v.len * v.stride.bytes }
      v.mem.owner.origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    simp only
    constructor
    · exact Nat.zero_le _
    · rw [hreq]
      simpa using Nat.mul_le_mul_right v.stride.bytes hlenle
  refine ⟨hwithin, hwithin, rfl, rfl, rfl⟩

private def SliceReadable (v : VecState) (w : View) : Prop :=
  match w with
  | .slice origin token stride start len _auth =>
      start = 0 ∧ stride = v.stride ∧ token = v.token ∧
        origin = v.mem.owner.origin ∧ ∀ i, i < len → v.mem.readable i
  | _ => False

private theorem pop_keeps_old_slice_readable {v : VecState} (hinv : VecInv v)
    (hpos : 0 < v.len) (w : View) (hs : SliceReadable v w) :
    ∃ value v', popVec v = some (value, v') ∧ SliceReadable v' w ∧
      v'.len = v.len - 1 := by
  obtain ⟨value, v', hpop, hv', hinv'⟩ := pop_nonempty_result hinv hpos
  refine ⟨value, v', hpop, ?_, ?_⟩
  · subst hv'
    cases w with
    | slice origin token stride start len auth =>
        simp only [SliceReadable] at hs ⊢
        exact ⟨hs.1, hs.2.1, hs.2.2.1, hs.2.2.2.1, hs.2.2.2.2⟩
    | _ => simp [SliceReadable] at hs
  · rw [hv']

private theorem pop_old_last_still_readable {v : VecState} (hinv : VecInv v)
    (hpos : 0 < v.len) :
    ∃ value v', popVec v = some (value, v') ∧
      v'.mem.readable (v.len - 1) := by
  obtain ⟨value, v', hpop, hv', hinv'⟩ := pop_nonempty_result hinv hpos
  refine ⟨value, v', hpop, ?_⟩
  subst hv'
  exact hinv.2.2.2.2.2.2.2.1 (v.len - 1) (by omega)

private theorem pop_after_last_empty_none {v' : VecState}
    (hzero : v'.len = 0) :
    popVec v' = none :=
  pop_empty_none v' hzero

/-! ## String.push and write/advance ordering (T010) -/

private def writeRange (v : VecState) (start : Nat) (count : Nat)
    (bytes : Nat → Value) : VecState :=
  match count with
  | 0 => v
  | k + 1 => writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)

private theorem writeRange_objects (v : VecState) (start count : Nat)
    (bytes : Nat → Value) :
    (writeRange v start count bytes).mem.state.objects = v.mem.state.objects := by
  induction count generalizing v with
  | zero => rfl
  | succ k ih =>
      unfold writeRange
      rw [writeVecSlot_objects, ih]

private theorem writeRange_cap (v : VecState) (start count : Nat)
    (bytes : Nat → Value) :
    (writeRange v start count bytes).mem.cap = v.mem.cap := by
  induction count generalizing v with
  | zero => rfl
  | succ k ih =>
      unfold writeRange
      rw [writeVecSlot_cap, ih]

private theorem writeRange_stride_owner (v : VecState) (start count : Nat)
    (bytes : Nat → Value) :
    (writeRange v start count bytes).mem.stride = v.mem.stride ∧
      (writeRange v start count bytes).mem.owner = v.mem.owner := by
  induction count generalizing v with
  | zero => exact ⟨rfl, rfl⟩
  | succ k ih =>
      unfold writeRange
      rw [show (writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)) =
        { writeVecSlot (writeRange v start k bytes) (start + k) (bytes k) with len :=
          (writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)).len } from rfl]
      constructor
      · simp only [writeVecSlot, writeSlot_stride, (ih v).1]
      · simp only [writeVecSlot, writeSlot_owner, (ih v).2]

private theorem writeRange_preserves_inv {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hinv : VecInv v) (hcap : start + count ≤ v.mem.cap)
    (hwidth : ∀ j, j < count → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced v.mem.state (bytes j)) :
    VecInv (writeRange v start count bytes) := by
  induction count generalizing v with
  | zero => simpa [writeRange] using hinv
  | succ k ih =>
      unfold writeRange
      have hcapk : start + k ≤ v.mem.cap := by omega
      have hwidthk : ∀ j, j < k → (bytes j).width = v.stride.bytes :=
        fun j hj => hwidth j (by omega)
      have hsourcek : ∀ j, j < k → ValueSourced v.mem.state (bytes j) :=
        fun j hj => hsource j (by omega)
      have hprev := ih hinv hcapk hwidthk hsourcek
      have hslot : start + k < (writeRange v start k bytes).mem.cap := by
        rw [writeRange_cap]
        omega
      have hobj := writeRange_objects v start k bytes
      have hsrc : ValueSourced (writeRange v start k bytes).mem.state (bytes k) := by
        have hks := hsource k (by omega)
        exact (valueSourced_objects_eq hobj _).2 hks
      have hstridePrev : (writeRange v start k bytes).mem.stride = v.stride.bytes := by
        rw [(writeRange_stride_owner v start k bytes).1, hinv.1]
      exact writeVecSlot_preserves_inv (v := writeRange v start k bytes)
        (i := start + k) (value := bytes k) hprev hslot
        (by
          have hprevStride : (writeRange v start k bytes).stride.bytes =
              (writeRange v start k bytes).mem.stride := hprev.1.symm
          rw [hprevStride, hstridePrev]
          exact hwidth k (by omega)) hsrc

private theorem writeRange_written {v : VecState} {start count : Nat}
    {bytes : Nat → Value} :
    ∀ j, j < count → (writeRange v start count bytes).mem.written (start + j) := by
  induction count generalizing v with
  | zero => intro j hj; omega
  | succ k ih =>
      intro j hj
      unfold writeRange
      by_cases hjk : j < k
      · have hold := ih (v := v) j hjk
        show (writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)).mem.written (start + j)
        simp [writeVecSlot, writeSlot_written, hold]
      · have hjeq : j = k := by omega
        subst j
        simp [writeVecSlot, writeSlot_written]

private theorem writeRange_readable {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hinv : VecInv v) (hcap : start + count ≤ v.mem.cap)
    (hwidth : ∀ j, j < count → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced v.mem.state (bytes j)) :
    ∀ j, j < count → (writeRange v start count bytes).mem.readable (start + j) := by
  induction count generalizing v with
  | zero => intro j hj; omega
  | succ k ih =>
      intro j hj
      unfold writeRange
      by_cases hjk : j < k
      · have hprev := ih hinv (by omega) (fun x hx => hwidth x (by omega))
          (fun x hx => hsource x (by omega)) j hjk
        have hne : start + j ≠ start + k := by omega
        exact writeSlot_readable_other (writeRange v start k bytes).mem
          (start + k) (start + j) (bytes k) hne hprev
      · have hjeq : j = k := by omega
        subst j
        have hobj := writeRange_objects v start k bytes
        have hsrc : ValueSourced (writeRange v start k bytes).mem.state (bytes k) := by
          exact (valueSourced_objects_eq hobj _).2 (hsource k (by omega))
        have hstridePrev : (writeRange v start k bytes).mem.stride = v.stride.bytes := by
          rw [(writeRange_stride_owner v start k bytes).1, hinv.1]
        have hprevInv := writeRange_preserves_inv (v := v) (start := start) (count := k)
          (bytes := bytes) hinv (by omega)
          (fun x hx => hwidth x (by omega)) (fun x hx => hsource x (by omega))
        exact writeSlot_readable_self (writeRange v start k bytes).mem (start + k)
          (bytes k)
          (by rw [writeRange_cap]; omega)
          (by
            rw [hstridePrev]
            exact hwidth k (by omega)) hsrc

private theorem writeRange_len (v : VecState) (start count : Nat)
    (bytes : Nat → Value) :
    (writeRange v start count bytes).len = v.len := by
  induction count generalizing v with
  | zero => rfl
  | succ k ih =>
      unfold writeRange
      rw [show (writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)).len =
        (writeRange v start k bytes).len from rfl]
      exact ih (v := v)

private theorem writeRange_base (v : VecState) (start count : Nat)
    (bytes : Nat → Value) :
    (writeRange v start count bytes).mem.base = v.mem.base := by
  induction count generalizing v with
  | zero => rfl
  | succ k ih =>
      unfold writeRange
      rw [writeVecSlot_base, ih]

private theorem writeRange_slotAddr (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (i : Nat) :
    (writeRange v start count bytes).mem.slotAddr i = v.mem.slotAddr i := by
  unfold SlotMemory.slotAddr
  rw [writeRange_base, (writeRange_stride_owner v start count bytes).1]

private theorem writeRange_storage_at (v : VecState) (start count : Nat)
    (bytes : Nat → Value) {j : Nat} (hj : j < count) :
    (writeRange v start count bytes).mem.state.storage (v.mem.slotAddr (start + j)) =
      some { owner := v.mem.owner, content := bytes j } := by
  induction count generalizing v with
  | zero => omega
  | succ k ih =>
      unfold writeRange
      by_cases hjk : j < k
      · have hprev := ih (v := v) hjk
        have haddrNe : (writeRange v start k bytes).mem.slotAddr (start + k) ≠
            v.mem.slotAddr (start + j) := by
          rw [writeRange_slotAddr]
          exact slotAddr_ne v.mem (i := start + j) (j := start + k) (by omega)
        rw [writeVecSlot_storage_other (v := writeRange v start k bytes)
          (i := start + k) (value := bytes k) haddrNe]
        exact hprev
      · have hjeq : j = k := by omega
        subst j
        unfold writeVecSlot writeSlot
        change (setStorageAt (writeRange v start k bytes).mem.state.storage
            ((writeRange v start k bytes).mem.slotAddr (start + k))
            { owner := (writeRange v start k bytes).mem.owner, content := bytes k })
            (v.mem.slotAddr (start + k)) = _
        rw [← writeRange_slotAddr v start k bytes (start + k)]
        unfold setStorageAt
        rw [ite_eq_left rfl, (writeRange_stride_owner v start k bytes).2]

private def advanceLen (v : VecState) (count : Nat) : VecState :=
  { v with len := v.len + count }

private theorem advanceLen_preserves_inv {v : VecState} {count : Nat}
    (hinv : VecInv v) (hcap : v.len + count ≤ v.mem.cap)
    (hread : ∀ j, j < count → v.mem.readable (v.len + j)) :
    VecInv (advanceLen v count) := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle, hprefix,
    hinit, hcap0, hcapPos⟩
  refine ⟨hstride, htok, hbase, hreq, hfitmax, haddr, ?_, ?_, hinit, ?_, ?_⟩
  · change v.len + count ≤ v.mem.cap
    exact hcap
  · intro i hi
    change i < v.len + count at hi
    by_cases hold : i < v.len
    · exact hprefix i hold
    · have hnew : ∃ j, j < count ∧ i = v.len + j := by
        refine ⟨i - v.len, ?_, ?_⟩ <;> omega
      rcases hnew with ⟨j, hj, rfl⟩
      exact hread j hj
  · intro hcapzero
    have h0 : v.mem.cap = 0 := by simpa [advanceLen] using hcapzero
    have hz := hcap0 h0
    constructor
    · change v.len + count = 0
      omega
    · simpa [advanceLen] using hz.2
  · intro hpos
    exact hcapPos (by simpa [advanceLen] using hpos)

private theorem advanceLen_inv_implies_capacity {v : VecState} {count : Nat}
    (h : VecInv (advanceLen v count)) : v.len + count ≤ v.mem.cap := by
  rcases h with ⟨_, _, _, _, _, _, hlenle, _, _, _, _⟩
  simpa [advanceLen] using hlenle

private def stringPushStep (v : VecState) (n : Nat) (bytes : Nat → Value) :
    Option VecState :=
  if _h : 1 ≤ n ∧ n ≤ 4 then
    some (advanceLen (writeRange v v.len n bytes) n)
  else
    none

private theorem string_push_spec {v : VecState} {n : Nat} {bytes : Nat → Value}
    (hinv : VecInv v) (hn1 : 1 ≤ n) (hn4 : n ≤ 4)
    (hcap : v.len + n ≤ v.mem.cap)
    (hwidth : ∀ j, j < n → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < n → ValueSourced v.mem.state (bytes j)) :
    ∃ result, stringPushStep v n bytes = some result ∧
      VecInv result ∧ result.len = v.len + n ∧
      (∀ i, i < v.len → result.mem.readable i) ∧
      (∀ j, j < n → result.mem.readable (v.len + j)) ∧
      (∀ j, j < n → (writeRange v v.len n bytes).mem.written (v.len + j)) := by
  have hbound : v.len + n ≤ v.mem.cap := hcap
  have hwInv := writeRange_preserves_inv (v := v) (start := v.len) (count := n)
    (bytes := bytes) hinv (by omega) hwidth hsource
  have hread := writeRange_readable (v := v) (start := v.len) (count := n)
    (bytes := bytes) hinv (by omega) hwidth hsource
  have hcapResize : (writeRange v v.len n bytes).len + n ≤
      (writeRange v v.len n bytes).mem.cap := by
    rw [writeRange_len, writeRange_cap]
    exact hbound
  have hnew := advanceLen_preserves_inv (v := writeRange v v.len n bytes)
    (count := n) hwInv hcapResize
    (by intro j hj; rw [writeRange_len]; exact hread j hj)
  refine ⟨advanceLen (writeRange v v.len n bytes) n, ?_, hnew, ?_, ?_, ?_, ?_⟩
  · unfold stringPushStep
    rw [dite_eq_left ⟨hn1, hn4⟩]
  · simp [advanceLen, writeRange_len]
  · intro i hi
    have hp := hwInv.2.2.2.2.2.2.2.1 i (by simpa [writeRange_len] using hi)
    simpa [advanceLen] using hp
  · intro j hj
    simpa [advanceLen] using hread j hj
  · intro j hj
    exact writeRange_written j hj

private theorem advance_without_write_breaks_inv :
    ¬ VecInv (advanceLen emptyVec 1) := by
  intro h
  have hcap := advanceLen_inv_implies_capacity (v := emptyVec) (count := 1) h
  simp [emptyVec, emptyVecMem] at hcap

/-- `spare(additional)` is derived from an actual `reserve` transition: the
pointer returned at `after.len` belongs to the post-reserve allocation and
uses its token/owner; on growth it points into the new allocation, on the
no-growth branch the reserve transition leaves the state unchanged. -/
private structure SpareResult (before after : VecState) (additional : Nat) where
  beforeInv : VecInv before
  reserveStep : ReserveStep before after additional
  pointerAddr : Nat
  pointerAddrEq : pointerAddr = after.mem.slotAddr after.len
  pointerToken : Token
  pointerTokenEq : pointerToken = after.token
  pointerOwner : ObjectId
  pointerOwnerEq : pointerOwner = after.mem.owner

private theorem spare_result_inv {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) : VecInv after :=
  reserve_step_inv h.beforeInv h.reserveStep

private theorem spare_result_len_same {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) : after.len = before.len :=
  reserve_step_len_same h.reserveStep

private theorem spare_result_capacity {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) :
    before.len + additional ≤ after.mem.cap :=
  reserve_step_capacity h.beforeInv h.reserveStep

private theorem spare_result_of_reserve {before after : VecState} {additional : Nat}
    (hinv : VecInv before) (h : ReserveStep before after additional) :
    ∃ sp : SpareResult before after additional,
      sp.pointerAddr = after.mem.slotAddr after.len ∧
      sp.pointerToken = after.token ∧
      sp.pointerOwner = after.mem.owner := by
  let sp : SpareResult before after additional :=
    { beforeInv := hinv, reserveStep := h,
      pointerAddr := after.mem.slotAddr after.len, pointerAddrEq := rfl,
      pointerToken := after.token, pointerTokenEq := rfl,
      pointerOwner := after.mem.owner, pointerOwnerEq := rfl }
  exact ⟨sp, rfl, rfl, rfl⟩

private theorem string_push_n_branch (n : Nat) (hn1 : 1 ≤ n) (hn4 : n ≤ 4) :
    n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by
  omega

private def stringPushLen (code : Nat) : Nat :=
  if code ≤ 0x7F then 1
  else if code ≤ 0x7FF then 2
  else if code ≤ 0xFFFF then 3
  else 4

private theorem string_push_code_range (code : Nat) :
    1 ≤ stringPushLen code ∧ stringPushLen code ≤ 4 := by
  unfold stringPushLen
  split
  · omega
  · split
    · omega
    · split <;> omega

private theorem string_push_from_code {v : VecState} {code : Nat}
    {bytes : Nat → Value} (hinv : VecInv v)
    (hcap : v.len + stringPushLen code ≤ v.mem.cap)
    (hwidth : ∀ j, j < stringPushLen code → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < stringPushLen code → ValueSourced v.mem.state (bytes j)) :
    let n := stringPushLen code
    ∃ result, stringPushStep v n bytes = some result ∧
      VecInv result ∧ result.len = v.len + n ∧
      (∀ i, i < v.len → result.mem.readable i) ∧
      (∀ j, j < n → result.mem.readable (v.len + j)) ∧
      (∀ j, j < n → (writeRange v v.len n bytes).mem.written (v.len + j)) := by
  have hr := string_push_code_range code
  exact string_push_spec (v := v) (n := stringPushLen code) (bytes := bytes)
    hinv hr.1 hr.2 hcap hwidth hsource


/-! ### Resize, push, pop acceptance corollaries -/

private theorem capacity_change_preserves_prefix {old new : VecState} {newCap : Nat}
    (h : GrowResult old new newCap) :
    VecInv new ∧ new.len = old.len ∧
      ∀ i, i < old.len → ∃ cellO cellN,
        old.mem.state.storage (old.mem.slotAddr i) = some cellO ∧
        new.mem.state.storage (new.mem.slotAddr i) = some cellN ∧
        cellN.content = cellO.content ∧ new.mem.readable i :=
  ⟨grow_result_inv h, grow_result_len h, grow_result_prefix h⟩

private theorem resize_failure_unpublished {v : VecState} {newCap : Nat}
    (h : resizeCheck v newCap = .error "R001") :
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

private theorem push_then_pop_lengths {v : VecState} {value : Value} {v1 : VecState}
    (hpush : PushStep v value v1) (_hinv1 : VecInv v1) :
    v1.len = v.len + 1 ∧ VecInv v1 ∧
      ∃ popped v2, popVec v1 = some (popped, v2) ∧ v2.len = v.len ∧ VecInv v2 := by
  have hlen := push_step_len hpush
  have hinv := push_step_preserves_inv hpush
  have hpos : 0 < v1.len := by omega
  obtain ⟨popped, v2, hpop, hv2, hinv2⟩ := pop_nonempty_result hinv hpos
  refine ⟨hlen, hinv, popped, v2, hpop, ?_, hinv2⟩
  rw [hv2]
  change v1.len - 1 = v.len
  omega

private theorem pop_two_reaches_empty {v : VecState} (hinv : VecInv v) (hlen : v.len = 2) :
    ∃ x1 v1 x2 v2,
      popVec v = some (x1, v1) ∧ popVec v1 = some (x2, v2) ∧
      v2.len = 0 ∧ popVec v2 = none := by
  have hpos1 : 0 < v.len := by omega
  obtain ⟨x1, v1, hp1, hv1, hinv1⟩ := pop_nonempty_result hinv hpos1
  have hvlen : v1.len = 1 := by rw [hv1, hlen]
  have hpos2 : 0 < v1.len := by omega
  obtain ⟨x2, v2, hp2, hv2, hinv2⟩ := pop_nonempty_result hinv1 hpos2
  have hlen0 : v2.len = 0 := by rw [hv2, hvlen]
  exact ⟨x1, v1, x2, v2, hp1, hp2, hlen0, pop_empty_none v2 hlen0⟩

private theorem push_two_then_pop_three {v0 v1 v2 : VecState} {a b : Value}
    (h1 : PushStep v0 a v1) (h2 : PushStep v1 b v2) (h0 : v0.len = 0) :
    v1.len = 1 ∧ v2.len = 2 ∧ VecInv v2 ∧
      ∃ x1 v3 x2 v4,
        popVec v2 = some (x1, v3) ∧ popVec v3 = some (x2, v4) ∧
        v4.len = 0 ∧ popVec v4 = none ∧ VecInv v3 ∧ VecInv v4 := by
  have hl1 : v1.len = v0.len + 1 := push_step_len h1
  have hl2 : v2.len = v1.len + 1 := push_step_len h2
  have hinv2 : VecInv v2 := push_step_preserves_inv h2
  have hlen2 : v2.len = 2 := by omega
  obtain ⟨x1, v3, hp1, hv3, hinv3⟩ := pop_nonempty_result hinv2 (by omega)
  have hlen3 : v3.len = 1 := by rw [hv3, hlen2]
  obtain ⟨x2, v4, hp2, hv4, hinv4⟩ := pop_nonempty_result hinv3 (by omega)
  have hlen4 : v4.len = 0 := by rw [hv4, hlen3]
  exact ⟨by omega, hlen2, hinv2, x1, v3, x2, v4, hp1, hp2, hlen4,
    pop_empty_none v4 hlen4, hinv3, hinv4⟩

private theorem pop_empty_is_none : popVec emptyVec = none :=
  pop_empty_none emptyVec rfl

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

private theorem copy_spec_is_move {before after : VecState} {dest src count : Nat}
    (h : SlotCopySpec before after dest src count) :
    SlotMoveSpec before after dest src count :=
  h.move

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

private def insertIndexCheck (len index : Nat) : Except String Unit :=
  if index ≤ len then .ok () else .error "S001"

private theorem insert_oob_is_s001 (len index : Nat) (h : len < index) :
    insertIndexCheck len index = .error "S001" ∧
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
  have hwritten : (writeVecSlot shifted index value).mem.state.storage
      ((writeVecSlot shifted index value).mem.slotAddr index) =
      some { owner := shifted.mem.owner, content := value } := by
    unfold writeVecSlot writeSlot
    change (setStorageAt shifted.mem.state.storage (shifted.mem.slotAddr index)
      { owner := shifted.mem.owner, content := value }) (shifted.mem.slotAddr index) =
        some { owner := shifted.mem.owner, content := value }
    unfold setStorageAt
    rw [ite_eq_left rfl]
  refine ⟨{ owner := shifted.mem.owner, content := value }, ?_, rfl, ?_⟩
  · simpa [insertWritten, writeVecSlot] using hwritten
  · simp [insertWritten, writeVecSlot_owner]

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

private theorem string_push_composed {before reserved : VecState} {code : Nat}
    {bytes : Nat → Value} (hbeforeInv : VecInv before)
    (hreserve : ReserveStep before reserved (stringPushLen code))
    (hwidth : ∀ j, j < stringPushLen code → (bytes j).width = reserved.stride.bytes)
    (hsource : ∀ j, j < stringPushLen code →
      ValueSourced reserved.mem.state (bytes j)) :
    ∃ sp : SpareResult before reserved (stringPushLen code),
      sp.pointerAddr = reserved.mem.slotAddr reserved.len ∧
      sp.pointerToken = reserved.token ∧
      ∃ out : VecState,
        stringPushStep reserved (stringPushLen code) bytes = some out ∧
          VecInv out ∧ out.len = before.len + stringPushLen code ∧
          (∀ i, i < before.len → out.mem.readable i) ∧
          (∀ j, j < stringPushLen code → out.mem.readable (before.len + j)) ∧
          (∀ j, j < stringPushLen code →
            (writeRange reserved reserved.len (stringPushLen code) bytes).mem.written
              (reserved.len + j)) ∧
          (∀ j, j < stringPushLen code →
            (writeRange reserved reserved.len (stringPushLen code) bytes).mem.state.storage
                (sp.pointerAddr + j * reserved.mem.stride) =
              some { owner := reserved.mem.owner, content := bytes j }) := by
  obtain ⟨sp, hptr, htok, _⟩ := spare_result_of_reserve hbeforeInv hreserve
  have hinv : VecInv reserved := spare_result_inv sp
  have hlenSame : reserved.len = before.len := spare_result_len_same sp
  have hcapacity : before.len + stringPushLen code ≤ reserved.mem.cap :=
    spare_result_capacity sp
  have hcap : reserved.len + stringPushLen code ≤ reserved.mem.cap := by
    rw [hlenSame]
    exact hcapacity
  have hrange := string_push_from_code (v := reserved) (code := code) (bytes := bytes)
    hinv hcap hwidth hsource
  obtain ⟨out, hstep, hinvOut, hlenOut, hold, hnew, hwritten⟩ := hrange
  refine ⟨sp, hptr, htok, out, hstep, hinvOut, ?_, ?_, ?_, ?_, ?_⟩
  · rw [hlenOut, hlenSame]
  · intro i hi
    have hi' : i < before.len := hi
    have hread := hold i (by rw [hlenSame]; exact hi')
    simpa [hlenSame] using hread
  · intro j hj
    have hread := hnew j hj
    simpa [hlenSame] using hread
  · intro j hj
    have hw := hwritten j hj
    simpa [hlenSame] using hw
  · intro j hj
    have hstore := writeRange_storage_at reserved reserved.len (stringPushLen code) bytes hj
    have hbaseAddr : reserved.mem.slotAddr (reserved.len + j) =
        sp.pointerAddr + j * reserved.mem.stride := by
      unfold SlotMemory.slotAddr
      rw [hptr]
      unfold SlotMemory.slotAddr
      rw [Nat.add_mul, Nat.add_assoc]
    rw [hbaseAddr] at hstore
    exact hstore

private theorem insert_middle_preserves_outer_frame {before shifted after : VecState}
    {index : Nat} {value : Value} (h : InsertStep before shifted after index value) :
    after.len = before.len + 1 ∧
      (∀ i, i < index → after.mem.state.storage (after.mem.slotAddr i) =
        before.mem.state.storage (before.mem.slotAddr i)) :=
  ⟨insert_step_len h, fun _ hi => insert_step_prefix h hi⟩
private theorem insert_middle_three {before shifted after : VecState} {value : Value}
    (h : InsertStep before shifted after 1 value) (hlen : before.len = 3) :
    after.len = 4 ∧
      after.mem.state.storage (after.mem.slotAddr 0) =
        before.mem.state.storage (before.mem.slotAddr 0) ∧
      (∀ cellS, before.mem.state.storage (before.mem.slotAddr 1) = some cellS →
        after.mem.state.storage (after.mem.slotAddr 2) =
          some { cellS with owner := after.mem.owner }) ∧
      (∀ cellS, before.mem.state.storage (before.mem.slotAddr 2) = some cellS →
        after.mem.state.storage (after.mem.slotAddr 3) =
          some { cellS with owner := after.mem.owner }) ∧
      ∃ cell, after.mem.state.storage (after.mem.slotAddr 1) = some cell ∧
        cell.content = value ∧ cell.owner = after.mem.owner := by
  obtain ⟨cell, hcell, hcontent, howner⟩ := insert_step_value h
  refine ⟨by rw [insert_step_len h, hlen], ?_, ?_, ?_, cell, hcell, hcontent, howner⟩
  · exact insert_step_prefix h (by decide)
  · intro cellS hS
    exact insert_step_tail h (j := 0) (by rw [hlen]; decide) hS
  · intro cellS hS
    exact insert_step_tail h (j := 1) (by rw [hlen]; decide) hS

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

private def removeIndexCheck (len index : Nat) : Except String Unit :=
  if index < len then .ok () else .error "S001"

private theorem remove_oob_is_s001 (len index : Nat) (h : len ≤ index) :
    removeIndexCheck len index = .error "S001" ∧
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

private theorem remove_head_shifts_three {before shifted after : VecState}
    {returned : Value} (h : RemoveStep before shifted after 0 returned)
    (hlen : before.len = 3) :
    after.len = 2 ∧
      (∀ cellS, before.mem.state.storage (before.mem.slotAddr 1) = some cellS →
        after.mem.state.storage (after.mem.slotAddr 0) =
          some { cellS with owner := after.mem.owner }) ∧
      (∀ cellS, before.mem.state.storage (before.mem.slotAddr 2) = some cellS →
        after.mem.state.storage (after.mem.slotAddr 1) =
          some { cellS with owner := after.mem.owner }) := by
  refine ⟨by rw [remove_step_len h, hlen], ?_, ?_⟩
  · intro cellS hcell
    exact remove_step_tail h (j := 0) (by rw [hlen]; decide) hcell
  · intro cellS hcell
    exact remove_step_tail h (j := 1) (by rw [hlen]; decide) hcell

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
      have hwrite : (writeVecSlot before index lastCell.content).mem.state.storage
          ((writeVecSlot before index lastCell.content).mem.slotAddr index) =
          some { owner := before.mem.owner, content := lastCell.content } := by
        unfold writeVecSlot writeSlot
        change (setStorageAt before.mem.state.storage (before.mem.slotAddr index)
          { owner := before.mem.owner, content := lastCell.content })
          (before.mem.slotAddr index) = _
        unfold setStorageAt
        rw [ite_eq_left rfl]
      change (writeVecSlot before index lastCell.content).mem.state.storage
        ((writeVecSlot before index lastCell.content).mem.slotAddr index) =
          some { lastCell with owner := before.mem.owner }
      rw [hwrite]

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

private theorem swap_remove_head_three {before : VecState} {returned : Value}
    {after : VecState} (h : SwapRemoveStep before 0 returned after)
    (hlen : before.len = 3) :
    after.len = 2 ∧
      ∃ cellS, before.mem.state.storage (before.mem.slotAddr 2) = some cellS ∧
        after.mem.state.storage (after.mem.slotAddr 0) =
          some { cellS with owner := after.mem.owner } ∧
        after.mem.state.storage (after.mem.slotAddr 1) =
          before.mem.state.storage (before.mem.slotAddr 1) ∧
        ∃ cellR, before.mem.state.storage (before.mem.slotAddr 0) = some cellR ∧
          cellR.content = returned := by
  cases h with
  | last hpos hidx hret => omega
  | copy hlt hret lastCell hlast =>
      have hlast' : before.mem.state.storage (before.mem.slotAddr 2) = some lastCell := by
        simpa [hlen] using hlast
      have howner : before.mem.owner = (swapRemoveAfter before 0 lastCell.content).mem.owner := rfl
      have hdest : (swapRemoveAfter before 0 lastCell.content).mem.state.storage
          ((swapRemoveAfter before 0 lastCell.content).mem.slotAddr 0) =
            some { lastCell with owner := (swapRemoveAfter before 0 lastCell.content).mem.owner } := by
        have hwrite : (writeVecSlot before 0 lastCell.content).mem.state.storage
            ((writeVecSlot before 0 lastCell.content).mem.slotAddr 0) =
              some { owner := before.mem.owner, content := lastCell.content } := by
          unfold writeVecSlot writeSlot
          change (setStorageAt before.mem.state.storage (before.mem.slotAddr 0)
            { owner := before.mem.owner, content := lastCell.content })
            (before.mem.slotAddr 0) = _
          unfold setStorageAt
          rw [ite_eq_left rfl]
        change (writeVecSlot before 0 lastCell.content).mem.state.storage
          ((writeVecSlot before 0 lastCell.content).mem.slotAddr 0) =
            some { lastCell with owner := before.mem.owner }
        rw [hwrite]
      have h1 : (swapRemoveAfter before 0 lastCell.content).mem.state.storage
          ((swapRemoveAfter before 0 lastCell.content).mem.slotAddr 1) =
            before.mem.state.storage (before.mem.slotAddr 1) := by
        have haddr : (swapRemoveAfter before 0 lastCell.content).mem.slotAddr 1 =
            before.mem.slotAddr 1 := by
          unfold swapRemoveAfter SlotMemory.slotAddr
          simp [writeVecSlot, writeSlot]
        have hne : before.mem.slotAddr 0 ≠ before.mem.slotAddr 1 :=
          slotAddr_ne before.mem (by decide)
        change (writeVecSlot before 0 lastCell.content).mem.state.storage
          ((writeVecSlot before 0 lastCell.content).mem.slotAddr 1) = _
        rw [show (writeVecSlot before 0 lastCell.content).mem.slotAddr 1 =
          before.mem.slotAddr 1 from by
            unfold SlotMemory.slotAddr; simp [writeVecSlot, writeSlot]]
        rw [writeVecSlot_storage_other hne]
      obtain ⟨cellR, hR, hcR⟩ := readSlotValue_some_storage hret
      refine ⟨by rw [swap_remove_step_len (SwapRemoveStep.copy hlt hret lastCell hlast), hlen],
        lastCell, by simpa [hlen] using hlast, ?_, ?_, cellR, hR, hcR⟩
      · simpa [hlen] using hdest
      · exact h1

private theorem swap_remove_last_three {before : VecState} {returned : Value}
    {after : VecState} (h : SwapRemoveStep before 2 returned after)
    (hlen : before.len = 3) :
    after.len = 2 ∧ after = { before with len := 2 } ∧
      after.mem.state.storage = before.mem.state.storage ∧
      ∃ cellR, before.mem.state.storage (before.mem.slotAddr 2) = some cellR ∧
        cellR.content = returned := by
  cases h with
  | last hpos hidx hret =>
      have hlast : 2 = before.len - 1 := hidx
      have hafter : ({ before with len := before.len - 1 } : VecState) =
          { before with len := 2 } := by
        simp [hlen]
      refine ⟨by simp [hlen], hafter, rfl, ?_⟩
      obtain ⟨cellR, hR, hcR⟩ := readSlotValue_some_storage hret
      exact ⟨cellR, hR, hcR⟩
  | copy hlt hret lastCell hlast => omega

/-! ## extend_from_slice contract derived from sequential copies -/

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
    {j : Nat} (hj : j < source.mem.cap) :
    after.mem.state.storage (source.mem.slotAddr j) =
      source.mem.state.storage (source.mem.slotAddr j) := by
  have hOld : ∀ i, i < before.mem.cap →
      source.mem.slotAddr j ≠ before.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hold hj hi
  have hNew : ∀ i, i < after.mem.cap →
      source.mem.slotAddr j ≠ after.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hnew hj hi
  rw [reserve_step_storage_outside hres hOld hNew]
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
  unfold SlotMemory.readable at hread
  rcases hread with ⟨hj, _, cell, hcell, _⟩
  refine ⟨cell, hcell, ?_⟩
  rw [reserve_step_preserves_independent_source hres hshared hold hnew hj]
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
    {j : Nat} (hj : j < source.mem.cap) :
    new.mem.state.storage (source.mem.slotAddr j) =
      source.mem.state.storage (source.mem.slotAddr j) := by
  have hOld : ∀ i, i < old.mem.cap →
      source.mem.slotAddr j ≠ old.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hold hj hi
  have hNew : ∀ i, i < new.mem.cap →
      source.mem.slotAddr j ≠ new.mem.slotAddr i :=
    fun i hi => slotAddr_ne_of_disjoint hnew hj hi
  rw [h.preservesOutside (source.mem.slotAddr j) hOld hNew]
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
  unfold SlotMemory.readable at hread
  rcases hread with ⟨hj, _, cell, hcell, _⟩
  refine ⟨cell, hcell, ?_⟩
  rw [resize_result_preserves_independent_source h hshared hold hnew hj]
  exact hcell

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

private theorem extend_from_slice_result_inv
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (h : ExtendSetup target source reserved count vals) :
    VecInv (appendFrom reserved source target.len count) :=
  appendFrom_inv reserved source target.len count vals h.reservedInv h.reservedLen
    h.reservedCap h.sourceValues h.sourceWidth h.sourceSourced

private theorem extend_from_slice_result_len
    {target source reserved : VecState} {count : Nat} {vals : Nat → Value}
    (h : ExtendSetup target source reserved count vals) :
    (appendFrom reserved source target.len count).len = target.len + count :=
  appendFrom_len reserved source target.len count vals h.reservedLen h.sourceValues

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
      (∀ addr, (∀ j, j < count → addr ≠ reserved.mem.slotAddr (target.len + j)) →
        (appendFrom reserved source target.len count).mem.state.storage addr =
          reserved.mem.state.storage addr) := by
  have hinv := extend_from_slice_result_inv h
  have hlen := extend_from_slice_result_len h
  refine ⟨hinv, hlen, ?_, ?_, ?_⟩
  · intro i hi
    obtain ⟨cellO, cellN, hO, hN, hcontentO, hownerN, hreadN⟩ :=
      appendFrom_old_prefix reserved source target.len count vals h.reservedInv
        h.reservedLen h.sourceValues i hi
    obtain ⟨cellT, cellR, hT, hR, hcontentR, _⟩ := h.oldPrefixReserved i hi
    have haddrEq := appendFrom_slotAddr reserved source target.len count vals
      h.sourceValues i
    have hN' : (appendFrom reserved source target.len count).mem.state.storage
        ((appendFrom reserved source target.len count).mem.slotAddr i) = some cellN := by
      rw [haddrEq]
      exact hN
    -- cellO is reserved cell (equal to cellR because storage maps agree)
    have hOR : cellO = cellR := by
      rw [hO] at hR
      injection hR
    refine ⟨cellT, cellR, cellN, hT, hR, hN', ?_, hreadN⟩
    rw [hOR] at hcontentO
    exact hcontentO.trans hcontentR
  · intro j hj
    obtain ⟨cellS, cellN, hS, hcS, hN, hcN, hownerN, hreadN⟩ :=
      appendFrom_new_values reserved source target.len count vals h.reservedInv
        h.reservedLen h.reservedCap h.sourceValues h.sourceWidth h.sourceSourced j hj
    have haddrEq := appendFrom_slotAddr reserved source target.len count vals
      h.sourceValues (target.len + j)
    have hN' : (appendFrom reserved source target.len count).mem.state.storage
        ((appendFrom reserved source target.len count).mem.slotAddr (target.len + j)) =
          some cellN := by
      rw [haddrEq]
      exact hN
    exact ⟨cellS, cellN, hS, hN', hcN.trans hcS.symm, hreadN⟩
  · intro addr hnot
    exact appendFrom_storage_outside reserved source target.len count vals
      h.sourceValues addr hnot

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
  obtain ⟨cellS, cellN, _hS, _hcS, hN, hcN, hown, _hread⟩ :=
    appendFrom_new_values reserved source target.len count vals h.reservedInv
      h.reservedLen h.reservedCap h.sourceValues h.sourceWidth h.sourceSourced j hj
  have haddrEq := appendFrom_slotAddr reserved source target.len count vals
    h.sourceValues (target.len + j)
  have hN' : (appendFrom reserved source target.len count).mem.state.storage
      ((appendFrom reserved source target.len count).mem.slotAddr (target.len + j)) =
        some cellN := by
    rw [haddrEq]; exact hN
  have hfields := appendFrom_fields reserved source target.len count vals h.sourceValues
  have hobj := hfields.2.2.2.2.1
  have hwidth : cellN.content.width =
      (appendFrom reserved source target.len count).mem.stride := by
    rw [hcN, h.sourceWidth j hj]
    have hresStrideEq : reserved.mem.stride = reserved.stride.bytes := h.reservedInv.1
    have hfieldsStride : (appendFrom reserved source target.len count).mem.stride =
        reserved.mem.stride := hfields.2.1
    rw [hfieldsStride, hresStrideEq]
  have hsrcN : ValueSourced (appendFrom reserved source target.len count).mem.state
      cellN.content := by
    rw [hcN]
    exact (valueSourced_objects_eq hobj (vals j)).mpr (h.sourceSourced j hj)
  exact ⟨cellN, hN', hown, hwidth, hsrcN⟩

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
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · unfold firstAppendTarget firstAppendTargetMem emptyVecMem stride1 Stride.bytes
    decide
  constructor
  · unfold addressFits64 U64_LIMIT
    change 4096 + 0 * 1 < 18446744073709551616
    decide
  constructor
  · unfold firstAppendTarget
    decide
  constructor
  · intro i hi; simp [firstAppendTarget] at hi
  constructor
  · intro i hi; simp [firstAppendTarget, firstAppendTargetMem, emptyVecMem] at hi
  constructor
  · intro _; exact ⟨rfl, rfl⟩
  · intro h; simp [firstAppendTarget, firstAppendTargetMem, emptyVecMem] at h

private theorem firstAppendSource_inv : VecInv firstAppendSource := by
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · unfold firstAppendSource firstAppendSourceMem emptyTwoSlot stride1 Stride.bytes
    decide
  constructor
  · unfold addressFits64 U64_LIMIT
    change 0 + 2 * 1 < 18446744073709551616
    decide
  constructor
  · unfold firstAppendSource firstAppendSourceMem
    decide
  constructor
  · intro i hi
    have hi0 : i = 0 := by simp [firstAppendSource] at hi; exact hi
    subst hi0
    exact firstAppendSourceMem_readable0
  constructor
  · intro i hi
    unfold firstAppendSource firstAppendSourceMem writeSlot at hi
    simp [emptyTwoSlot] at hi
    subst hi
    exact firstAppendSourceMem_readable0
  constructor
  · intro h
    have hcap : firstAppendSource.mem.cap = 2 := rfl
    rw [hcap] at h
    omega
  · intro _; rfl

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
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · rfl
  constructor
  · unfold firstAppendReserved firstAppendReservedMem stride1 Stride.bytes
    decide
  constructor
  · unfold addressFits64 U64_LIMIT
    change 8192 + 1 * 1 < 18446744073709551616
    decide
  constructor
  · unfold firstAppendReserved
    decide
  constructor
  · intro i hi; simp [firstAppendReserved] at hi
  constructor
  · intro i hi
    change False at hi
    exact False.elim hi
  constructor
  · intro h
    have hcap : firstAppendReserved.mem.cap = 1 := rfl
    rw [hcap] at h
    omega
  · intro _; rfl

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
  · intro addr _ _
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
      (∀ addr, (∀ j, j < n → addr ≠ reserved.mem.slotAddr (target.len + j)) →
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
  refine ⟨hsourceInv, hreservedInv, hinv, hlen, hprefix, ?_, ?_, houtside⟩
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
    have hjCap : j < source.mem.cap := by
      simpa [source, callbackSource] using hjCapAfter
    have hpres := reserve_step_preserves_independent_source hreserve
      (source := source) hsharedStorage hdisjointOld hdisjointReserved hjCap
    constructor
    · simpa [source, callbackSource] using hpres
    · have hresCap : target.len + n ≤ reserved.mem.cap :=
        reserve_step_capacity htargetInv hreserve
      have hnotDest : ∀ i, i < n →
          source.mem.slotAddr j ≠ reserved.mem.slotAddr (target.len + i) := by
        intro i hi
        exact slotAddr_ne_of_disjoint (source := r.after) (target := reserved.mem)
          hdisjointReserved hjCapAfter (by omega)
      have hout := appendFrom_storage_outside reserved source target.len n
        (callbackValues r) hsourceValues (source.mem.slotAddr j) hnotDest
      simpa [source, callbackSource, result] using hout.trans hpres

end YianSafety
