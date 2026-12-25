module

public import YianSafety.Core.Semantics
import all YianSafety.Core.Semantics

@[expose] public section

/-!
# Semantic invariants

Object identity uniqueness, pointer-value source relations, typed storage and
activity/credential correspondence for reachable states.
-/

namespace YianSafety

/-- Distinct allocation identities correspond to distinct object records. -/
def ObjectIdentitiesUnique (objects : List Object) : Prop :=
  ∀ o1 o2, o1 ∈ objects → o2 ∈ objects →
    o1.identity = o2.identity → o1 = o2

/-- Every pointer value in temporary values has a source allocation record. -/
def ValuesSourced (state : State) : Prop :=
  ∀ value, value ∈ state.values → ValueSourced state value

/-- Every storage cell belongs to its owner object's requested interval and its
pointer payload (if any) retains a source allocation record. -/
def StorageTyped (state : State) : Prop :=
  ∀ address cell, state.storage address = some cell → CellValid state address cell

/-- Every stored cell has positive width. -/
private def StoragePositive (state : State) : Prop :=
  ∀ address cell, state.storage address = some cell → 0 < cell.content.width

/-- Distinct stored cells occupy disjoint byte intervals. -/
private def StorageCellsDisjoint (state : State) : Prop :=
  ∀ a b ca cb, state.storage a = some ca → state.storage b = some cb →
    a ≠ b → ByteRange.disjoint ⟨a, ca.content.width⟩ ⟨b, cb.content.width⟩

/-- Reachable storage contains only positive-width, pairwise disjoint cells. -/
private def StorageWellFormed (state : State) : Prop :=
  StoragePositive state ∧ StorageCellsDisjoint state

/-- Active object records are part of allocation history and have no duplicates. -/
def ActiveRecorded (state : State) : Prop :=
  (∀ object ∈ state.activeObjects, object ∈ state.objects) ∧
  state.activeObjects.Nodup

/-- Active objects have live credentials and heap slots holding their issued keys. -/
def ActiveObjectsLive (state : State) : Prop :=
  ∀ object ∈ state.activeObjects, ObjectActive state object

/-- Active object source intervals are pairwise disjoint. -/
def ActiveObjectsDisjoint (state : State) : Prop :=
  ∀ o1 o2, o1 ∈ state.activeObjects → o2 ∈ state.activeObjects →
    o1.identity ≠ o2.identity → OriginsDisjoint o1.origin o2.origin

/-- Every active frame-token object belongs to one of the active frames. -/
def ActiveStackInFrame (state : State) : Prop :=
  ∀ object ∈ state.activeObjects, ∀ token : FrameToken,
    object.token = .frame token →
    ∃ frame ∈ state.frames, object ∈ frame.objects

/-- Active stack credentials refer to depths below the current frame depth. -/
def ActiveStackDepthBound (state : State) : Prop :=
  ∀ object ∈ state.activeObjects, ∀ token : FrameToken,
    object.token = .frame token → token.depth.val < state.locks.frameDepth.val

/-- Two active heap objects cannot share one credential, whether classified by
storage kind or by a heap-formed token. -/
def ActiveHeapTokensUnique (state : State) : Prop :=
  (∀ o1 o2, o1 ∈ state.activeObjects → o2 ∈ state.activeObjects →
    o1.kind = .heap → o2.kind = .heap → o1.token = o2.token → o1 = o2) ∧
  (∀ o1 o2, o1 ∈ state.activeObjects → o2 ∈ state.activeObjects →
    (∃ token : HeapToken, o1.token = .heap token) →
    (∃ token : HeapToken, o2.token = .heap token) →
    o1.token = o2.token → o1 = o2)

/-- Historical objects using a frame credential currently present in the lock stack
are active records. -/
def FrameTokenObjectsActive (state : State) : Prop :=
  ∀ object ∈ state.objects, ∀ token : FrameToken,
    object.token = .frame token →
    some token ∈ state.locks.frameStack →
    object ∈ state.activeObjects

/-- Historical heap credentials do not exceed each slot's current stored key. -/
def HeapHistoryBound (state : State) : Prop :=
  ∀ object ∈ state.objects, ∀ token : HeapToken,
    object.token = .heap token →
    token.key.val ≤ (state.locks.heap token.slot).key.val

/-- Historical frame credentials do not exceed the global frame key counter. -/
def FrameHistoryBound (state : State) : Prop :=
  ∀ object ∈ state.objects, ∀ token : FrameToken,
    object.token = .frame token →
    token.key.val ≤ state.locks.frameCounter.val

/-- Objects recorded in active frames remain in allocation history. -/
def FrameObjectsRecorded (state : State) : Prop :=
  ∀ frame ∈ state.frames, ∀ object ∈ frame.objects, object ∈ state.objects

/-- Historical inactive heap credentials strictly lag their slot's current key. -/
def HeapInactiveKeysStrict (state : State) : Prop :=
  ∀ object ∈ state.objects, ∀ token : HeapToken,
    object.token = .heap token →
    object ∉ state.activeObjects →
    token.key.val < (state.locks.heap token.slot).key.val

theorem nodup_removeActiveObject {active : List Object} {id : ObjectId}
    (h : active.Nodup) : (removeActiveObject active id).Nodup :=
  List.Nodup.sublist List.filter_sublist h

theorem nodup_removeActiveObjects {active removed : List Object}
    (h : active.Nodup) : (removeActiveObjects active removed).Nodup := by
  induction removed generalizing active with
  | nil => exact h
  | cons item rest ih =>
    exact nodup_removeActiveObject (ih h)

/-- Structural invariant used by the reachability analysis. -/
structure Inv (state : State) : Prop where
  identities : ObjectIdentitiesUnique state.objects
  values : ValuesSourced state
  storage : StorageTyped state
  frameStack : FrameStackInv state.locks
  frameKeys : FrameKeysBound state.locks
  framesMatch : FramesMatch state.frames state.locks.frameStack
  activeRecorded : ActiveRecorded state
  activeLive : ActiveObjectsLive state
  activeDisjoint : ActiveObjectsDisjoint state
  activeStackInFrame : ActiveStackInFrame state
  activeStackDepth : ActiveStackDepthBound state
  activeHeapTokens : ActiveHeapTokensUnique state
  frameTokensActive : FrameTokenObjectsActive state
  heapHistory : HeapHistoryBound state
  frameHistory : FrameHistoryBound state
  frameObjects : FrameObjectsRecorded state
  inactiveHeapKeys : HeapInactiveKeysStrict state

theorem initial_inv : Inv initialState := by
  refine {
    identities := ?_, values := ?_, storage := ?_
    frameStack := initialLocks_stackInv, frameKeys := initialLocks_keysBound
    framesMatch := by simp [initialState, initialLocks, FramesMatch]
    activeRecorded := ?_, activeLive := ?_, activeDisjoint := ?_
    activeStackInFrame := ?_, activeStackDepth := ?_, activeHeapTokens := ?_
    frameTokensActive := ?_, heapHistory := ?_, frameHistory := ?_
    frameObjects := ?_, inactiveHeapKeys := ?_ }
  · intro o1 o2 h1 h2 _
    simp [initialState] at h1 h2
    rw [h1, h2]
  · intro value hmem; simp [initialState] at hmem
  · intro address cell hcell; simp [initialState, emptyStorage] at hcell
  · constructor
    · intro object hmem
      simp [initialState] at hmem
      cases hmem
      simp [initialState]
    · simp [initialState, List.nodup_cons]
  · intro object hmem
    simp [initialState] at hmem
    cases hmem
    simp [ObjectActive, live, staticObject, staticKey]
  · intro o1 o2 h1 h2 hne
    simp [initialState] at h1 h2
    subst o1; subst o2
    exact (hne rfl).elim
  · intro object hmem token htoken
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htoken
  · intro object hmem token htoken
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htoken
  · constructor
    · intro o1 o2 h1 h2 hk1 hk2 _
      simp [initialState] at h1 h2
      subst o1; subst o2
      simp [staticObject] at hk1
    · intro o1 o2 h1 h2 hk1 hk2 _
      simp [initialState] at h1 h2
      subst o1
      rcases hk1 with ⟨token, htoken⟩
      simp [staticObject] at htoken
  · intro object hmem token htoken hstack
    simp [initialState, initialLocks] at hstack
  · intro object hmem token htoken
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htoken
  · intro object hmem token htoken
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htoken
  · intro frame hmem
    simp [initialState] at hmem
  · intro object hmem token htoken
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htoken

theorem initial_static_object :
    staticObject ∈ initialState.objects ∧ staticObject.kind = .static := by
  constructor
  · simp [initialState]
  · rfl

theorem cell_valid_owner_and_payload {state : State} {address : Nat} {cell : Cell}
    (h : CellValid state address cell) :
    (∃ object ∈ state.objects,
      object.identity = cell.owner ∧
      object.origin.base ≤ address ∧
      address + cell.content.width ≤ object.origin.base + object.origin.requested) ∧
    (∀ view, cell.content = .pointer view → ViewSourced state view) := by
  constructor
  · exact h.1
  · intro view hcontent
    unfold CellValid at h
    rw [hcontent] at h
    exact h.2

theorem originsDisjoint_symm {a b : Origin} (h : OriginsDisjoint a b) :
    OriginsDisjoint b a := by
  unfold OriginsDisjoint at *
  omega

theorem viewSourced_mono {state state' : State}
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    {view : View} (h : ViewSourced state view) : ViewSourced state' view := by
  rcases h with ⟨object, hmem, hidentity⟩
  exact ⟨object, hobjects object hmem, hidentity⟩

theorem valueSourced_mono_objects {state state' : State}
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    {value : Value} (h : ValueSourced state value) : ValueSourced state' value := by
  cases value with
  | scalar width bits => trivial
  | pointer view =>
    have hs : ViewSourced state view := by simpa [ValueSourced] using h
    simpa [ValueSourced] using viewSourced_mono hobjects hs

theorem cellValid_mono_objects {state state' : State} {address : Nat} {cell : Cell}
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    (h : CellValid state address cell) : CellValid state' address cell := by
  rcases h with ⟨⟨object, hmem, howner, hlo, hhi⟩, hsource⟩
  exact ⟨⟨object, hobjects object hmem, howner, hlo, hhi⟩,
    valueSourced_mono_objects hobjects hsource⟩

theorem identities_cons_new {objects : List Object} {object : Object}
    (hid : ObjectIdentitiesUnique objects)
    (hnew : ∀ old ∈ objects, object.identity ≠ old.identity) :
    ObjectIdentitiesUnique (object :: objects) := by
  intro o1 o2 h1 h2 heq
  rw [List.mem_cons] at h1 h2
  rcases h1 with rfl | h1
  · rcases h2 with rfl | h2
    · rfl
    · exact (hnew o2 h2 heq).elim
  · rcases h2 with rfl | h2
    · exact (hnew o1 h1 heq.symm).elim
    · exact hid o1 o2 h1 h2 heq

theorem storageTyped_clearRange {state state' : State} {base length : Nat}
    (h : StorageTyped state)
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    (hstorage : state'.storage = clearStorageRange state.storage base length) :
    StorageTyped state' := by
  intro address cell hcell
  rw [hstorage] at hcell
  rcases clearStorageRange_eq_some_cases hcell with
    ⟨_, old, hstore, _, hcellEq⟩
  have hcellEq' : cell = old := hcellEq
  subst cell
  exact cellValid_mono_objects hobjects (h address old hstore)

private theorem storageWellFormed_of_storage_eq_empty {state : State}
    (hstorage : state.storage = emptyStorage) : StorageWellFormed state := by
  constructor
  · intro address cell hcell
    rw [hstorage] at hcell
    simp [emptyStorage] at hcell
  · intro a b ca cb ha hb hne
    rw [hstorage] at ha
    simp [emptyStorage] at ha

private theorem initial_storageWellFormed : StorageWellFormed initialState :=
  storageWellFormed_of_storage_eq_empty rfl

private theorem storagePositive_clearRange {state state' : State} {base length : Nat}
    (h : StoragePositive state)
    (hstorage : state'.storage = clearStorageRange state.storage base length) :
    StoragePositive state' := by
  intro address cell hcell
  rw [hstorage] at hcell
  rcases clearStorageRange_eq_some_cases hcell with ⟨_, old, hOld, _, hEq⟩
  rw [hEq]
  exact h address old hOld

private theorem storageCellsDisjoint_clearRange {state state' : State} {base length : Nat}
    (h : StorageCellsDisjoint state)
    (hstorage : state'.storage = clearStorageRange state.storage base length) :
    StorageCellsDisjoint state' := by
  intro a b ca cb ha hb hne
  rw [hstorage] at ha hb
  rcases clearStorageRange_eq_some_cases ha with ⟨_, oldA, hOldA, _, hEqA⟩
  rcases clearStorageRange_eq_some_cases hb with ⟨_, oldB, hOldB, _, hEqB⟩
  rw [hEqA, hEqB]
  exact h a b oldA oldB hOldA hOldB hne

private theorem storagePositive_setStorageAt {state state' : State} {address : Nat}
    {cell : Cell} (h : StoragePositive state) (hnew : 0 < cell.content.width)
    (hstorage : state'.storage = setStorageAt state.storage address cell) :
    StoragePositive state' := by
  intro index newCell hcell
  rw [hstorage] at hcell
  rcases setStorageAt_eq_some_cases hcell with
    ⟨_, _, hEq⟩ | ⟨_, old, hOld, _, hEq⟩ | ⟨hzero, _⟩
  · rw [hEq]
    exact hnew
  · rw [hEq]
    exact h index old hOld
  · omega

private theorem storageCellsDisjoint_setStorageAt {state state' : State}
    {address : Nat} {cell : Cell} (h : StorageCellsDisjoint state)
    (hnew : 0 < cell.content.width)
    (hstorage : state'.storage = setStorageAt state.storage address cell) :
    StorageCellsDisjoint state' := by
  intro a b ca cb ha hb hne
  rw [hstorage] at ha hb
  rcases setStorageAt_eq_some_cases ha with
    ⟨_, hselfA, hEqA⟩ | ⟨_, oldA, hOldA, hdisjA, hEqA⟩ | ⟨hzeroA, _⟩
  · rcases setStorageAt_eq_some_cases hb with
      ⟨_, hselfB, hEqB⟩ | ⟨_, oldB, hOldB, hdisjB, hEqB⟩ | ⟨hzeroB, _⟩
    · exact (hne (hselfA.trans hselfB.symm)).elim
    · rw [hEqA, hEqB, hselfA]
      exact (byteRange_disjoint_comm _ _).mpr hdisjB
    · omega
  · rcases setStorageAt_eq_some_cases hb with
      ⟨_, hselfB, hEqB⟩ | ⟨_, oldB, hOldB, _, hEqB⟩ | ⟨hzeroB, _⟩
    · rw [hEqA, hEqB, hselfB]
      exact hdisjA
    · rw [hEqA, hEqB]
      exact h a b oldA oldB hOldA hOldB hne
    · omega
  · omega

private theorem storageWellFormed_of_storage_eq {state state' : State}
    (h : StorageWellFormed state) (hstorage : state'.storage = state.storage) :
    StorageWellFormed state' := by
  constructor
  · intro address cell hcell
    rw [hstorage] at hcell
    exact h.1 address cell hcell
  · intro a b ca cb ha hb hne
    rw [hstorage] at ha hb
    exact h.2 a b ca cb ha hb hne

theorem activeRecorded_cons_new {state : State} {object : Object}
    (h : ActiveRecorded state)
    (hdistinct : ∀ old ∈ state.objects, object.identity ≠ old.identity) :
    ActiveRecorded { state with
      objects := object :: state.objects
      activeObjects := object :: state.activeObjects } := by
  constructor
  · intro target hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · simp
    · have hobj := h.1 target hmem
      simp [hobj]
  · rw [List.nodup_cons]
    constructor
    · intro hmem
      exact (hdistinct object (h.1 object hmem)) rfl
    · exact h.2

theorem activeRecorded_restrict {state : State} {active' : List Object}
    (hsub : ∀ object ∈ active', object ∈ state.activeObjects)
    (hnodup : active'.Nodup) (h : ActiveRecorded state) :
    ActiveRecorded { state with activeObjects := active' } :=
  ⟨fun object hmem => h.1 object (hsub object hmem), hnodup⟩

theorem activeDisjoint_restrict {state : State} {active' : List Object}
    (hsub : ∀ object ∈ active', object ∈ state.activeObjects)
    (h : ActiveObjectsDisjoint state) :
    ActiveObjectsDisjoint { state with activeObjects := active' } := by
  intro o1 o2 h1 h2 hne
  exact h o1 o2 (hsub o1 h1) (hsub o2 h2) hne

theorem activeDisjoint_cons_new {state : State} {object : Object}
    (hdisj : ActiveObjectsDisjoint state)
    (hobject : ∀ old ∈ state.activeObjects,
      OriginsDisjoint object.origin old.origin) :
    ActiveObjectsDisjoint
      { state with activeObjects := object :: state.activeObjects } := by
  intro o1 o2 h1 h2 hne
  rw [List.mem_cons] at h1 h2
  rcases h1 with rfl | h1
  · rcases h2 with rfl | h2
    · exact (hne rfl).elim
    · exact hobject o2 h2
  · rcases h2 with rfl | h2
    · exact originsDisjoint_symm (hobject o1 h1)
    · exact hdisj o1 o2 h1 h2 hne

theorem activeHeapTokens_restrict {state : State} {active' : List Object}
    (hsub : ∀ object ∈ active', object ∈ state.activeObjects)
    (h : ActiveHeapTokensUnique state) :
    ActiveHeapTokensUnique { state with activeObjects := active' } := by
  constructor
  · intro o1 o2 h1 h2 hk1 hk2 htok
    exact h.1 o1 o2 (hsub o1 h1) (hsub o2 h2) hk1 hk2 htok
  · intro o1 o2 h1 h2 hk1 hk2 htok
    exact h.2 o1 o2 (hsub o1 h1) (hsub o2 h2) hk1 hk2 htok

theorem activeStackInFrame_restrict {state : State} {active' : List Object}
    (hsub : ∀ object ∈ active', object ∈ state.activeObjects)
    (h : ActiveStackInFrame state) :
    ActiveStackInFrame { state with activeObjects := active' } := by
  intro object hmem token htoken
  exact h object (hsub object hmem) token htoken

theorem activeHeapTokens_cons_heap {state : State} {object : Object}
    (h : ActiveHeapTokensUnique state)
    (hfresh : ∀ old ∈ state.activeObjects, object.token ≠ old.token) :
    ActiveHeapTokensUnique
      { state with activeObjects := object :: state.activeObjects } := by
  constructor
  · intro o1 o2 h1 h2 hk1 hk2 htok
    rw [List.mem_cons] at h1 h2
    rcases h1 with rfl | h1
    · rcases h2 with rfl | h2
      · rfl
      · exact (hfresh o2 h2 htok).elim
    · rcases h2 with rfl | h2
      · exact (hfresh o1 h1 htok.symm).elim
      · exact h.1 o1 o2 h1 h2 hk1 hk2 htok
  · intro o1 o2 h1 h2 hk1 hk2 htok
    rw [List.mem_cons] at h1 h2
    rcases h1 with rfl | h1
    · rcases h2 with rfl | h2
      · rfl
      · exact (hfresh o2 h2 htok).elim
    · rcases h2 with rfl | h2
      · exact (hfresh o1 h1 htok.symm).elim
      · exact h.2 o1 o2 h1 h2 hk1 hk2 htok

theorem activeHeapTokens_cons_nonheap {state : State} {object : Object}
    (h : ActiveHeapTokensUnique state)
    (hkind : object.kind ≠ .heap)
    (htoken : ∀ token : HeapToken, object.token ≠ .heap token) :
    ActiveHeapTokensUnique
      { state with activeObjects := object :: state.activeObjects } := by
  constructor
  · intro o1 o2 h1 h2 hk1 hk2 htok
    rw [List.mem_cons] at h1 h2
    rcases h1 with rfl | h1
    · exact (hkind hk1).elim
    · rcases h2 with rfl | h2
      · exact (hkind hk2).elim
      · exact h.1 o1 o2 h1 h2 hk1 hk2 htok
  · intro o1 o2 h1 h2 hk1 hk2 htok
    rw [List.mem_cons] at h1 h2
    rcases h1 with rfl | h1
    · rcases hk1 with ⟨token, htokenEq⟩
      exact (htoken token htokenEq).elim
    · rcases h2 with rfl | h2
      · rcases hk2 with ⟨token, htokenEq⟩
        exact (htoken token htokenEq).elim
      · exact h.2 o1 o2 h1 h2 hk1 hk2 htok

theorem heapState_preserved_by_issue {heap heap' : HeapLocks} {slot : Slot}
    {issued token : HeapToken}
    (hissue : issue heap slot = some (heap', issued))
    (hinuse : heap token.slot = .inUse token.key) :
    heap' token.slot = .inUse token.key := by
  obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
  rw [hheap']
  have hne : token.slot ≠ slot := by
    intro heq
    rw [heq, hfree] at hinuse
    cases hinuse
  simp [setSlot, hne, hinuse]

theorem issue_preserves_objectActive {state : State} {slot : Slot}
    {heap' : HeapLocks} {issued : HeapToken}
    (hissue : issue state.locks.heap slot = some (heap', issued))
    {object : Object} (hactive : ObjectActive state object) :
    ObjectActive { state with locks := { state.locks with heap := heap' } } object := by
  unfold ObjectActive at hactive ⊢
  rcases hactive with ⟨hlive, hrest⟩
  cases htok : object.token with
  | heap token =>
    rw [htok] at hlive hrest
    simp only [live, heapLive] at hlive ⊢
    refine ⟨?_, ?_⟩
    · have hnew := heapState_preserved_by_issue hissue hrest
      simp [SlotState.key, hnew]
    · exact heapState_preserved_by_issue hissue hrest
  | frame token =>
    rw [htok] at hlive hrest
    exact ⟨by simpa [live, frameLive] using hlive, trivial⟩
  | static slot key =>
    rw [htok] at hlive hrest
    exact ⟨by simpa [live, staticKey] using hlive, trivial⟩

theorem new_heap_not_same_token_active {state : State} {slot : Slot}
    {heap' : HeapLocks} {issued : HeapToken}
    (hissue : issue state.locks.heap slot = some (heap', issued))
    (hlive : ActiveObjectsLive state)
    {object : Object} (hmem : object ∈ state.activeObjects)
    (htok : object.token = .heap issued) : False := by
  have ha := hlive object hmem
  unfold ObjectActive at ha
  rw [htok] at ha
  simp only [live, heapLive] at ha
  rcases ha with ⟨_, hinuse⟩
  obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
  rw [hslot, hfree] at hinuse
  cases hinuse

theorem new_heap_identity_distinct {state : State} {slot : Slot} {origin : Origin}
    {heap' : HeapLocks} {issued : HeapToken}
    (hissue : issue state.locks.heap slot = some (heap', issued))
    (hhb : HeapHistoryBound state)
    {object : Object} (hmem : object ∈ state.objects) :
    (initialHeapObject origin issued).identity ≠ object.identity := by
  intro heq
  have htoken : object.token = .heap issued := by
    have h := congrArg ObjectId.token heq
    simpa [initialHeapObject, Object.identity] using h.symm
  have hbound := hhb object hmem issued htoken
  obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
  have hkeyEq : (state.locks.heap issued.slot).key = key := by
    rw [hslot, hfree]
    rfl
  rw [hkeyEq] at hbound
  have hlt := advance_increases hadv
  omega

theorem objectActive_of_heap_slots {state : State} {object : Object} {locks : Locks}
    (h : ObjectActive state object)
    (hheap : locks.heap = state.locks.heap)
    (hslots : locks.frameSlots = state.locks.frameSlots) :
    ObjectActive { state with locks := locks } object := by
  unfold ObjectActive live heapLive frameLive staticKey at h ⊢
  cases htok : object.token with
  | heap token =>
    rw [htok] at h
    dsimp only at h ⊢
    rcases h with ⟨hlive, hinuse⟩
    exact ⟨by simpa [hheap] using hlive, by simpa [hheap] using hinuse⟩
  | frame token =>
    rw [htok] at h
    dsimp only at h ⊢
    rcases h with ⟨hlive, _⟩
    exact ⟨by simpa [hslots] using hlive, trivial⟩
  | static slot key =>
    rw [htok] at h
    dsimp only at h ⊢
    rcases h with ⟨hlive, _⟩
    exact ⟨hlive, trivial⟩

theorem enterFrame_preserves_inv {state state' : State} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state .enterFrame (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | enterFrame_ok =>
    refine { hinv with
      frameStack := enterFrame_stackInv hinv.frameStack
      frameKeys := enterFrame_keysBound hinv.frameKeys
      framesMatch := by simpa [enterFrame, FramesMatch] using hinv.framesMatch
      activeLive := ?_
      activeStackInFrame := ?_
      frameTokensActive := ?_
      frameObjects := ?_ }
    · intro object hmem
      exact objectActive_of_heap_slots (hinv.activeLive object hmem) rfl rfl
    · intro object hmem token htoken
      rcases hinv.activeStackInFrame object hmem token htoken with
        ⟨frame0, hf0mem, hobjmem⟩
      exact ⟨frame0, by simp [hf0mem], hobjmem⟩
    · intro object hmem token htoken hstack
      exact hinv.frameTokensActive object hmem token htoken
        (by simpa [enterFrame] using hstack)
    · intro frame hmem object hobj
      rcases List.mem_cons.mp hmem with rfl | hmemOld
      · simp at hobj
      · exact hinv.frameObjects frame hmemOld object hobj

theorem acquireFrame_result {locks locks' : Locks} {token : FrameToken}
    (h : acquireFrame locks = some (locks', token)) :
    (∃ existing rest, locks.frameStack = some existing :: rest ∧
        token = existing ∧ locks' = locks) ∨
      (∃ rest next,
        locks.frameStack = none :: rest ∧
        locks.frameDepth.val < FRAME_LOCK_SLOTS ∧
        advance locks.frameCounter = some next ∧
        token.depth.val = locks.frameDepth.val ∧
        token.key = next ∧
        locks'.heap = locks.heap ∧
        locks'.frameSlots = setFrameSlot locks.frameSlots token.depth (.key next) ∧
        locks'.frameStack = some token :: rest ∧
        locks'.frameDepth.val = locks.frameDepth.val + 1 ∧
        locks'.frameCounter = next) := by
  unfold acquireFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | some existing =>
      simp [hstack] at h
      rcases h with ⟨hlocks, htoken⟩
      subst locks'
      subst token
      left
      exact ⟨existing, rest, rfl, rfl, rfl⟩
    | none =>
      rw [hstack] at h
      dsimp only at h
      by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
      · rw [dite_eq_left hdepth] at h
        cases hadv : advance locks.frameCounter with
        | none => simp [hadv] at h
        | some next =>
          simp only [hadv] at h
          have hp := Option.some.inj h
          cases hp
          right
          exact ⟨rest, next, rfl, hdepth, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
      · rw [dite_eq_right hdepth] at h
        simp at h

theorem exitFrame_result {locks locks' : Locks} {popped : Option FrameToken}
    (h : exitFrame locks = some (locks', popped)) :
    (∃ rest, locks.frameStack = none :: rest ∧ popped = none ∧
        locks' = { locks with frameStack := rest }) ∨
      (∃ token rest,
        locks.frameStack = some token :: rest ∧ popped = some token ∧
        locks'.heap = locks.heap ∧
        locks'.frameStack = rest ∧
        locks'.frameDepth.val = token.depth.val ∧
        locks'.frameSlots = setFrameSlot locks.frameSlots token.depth .sentinel ∧
        locks'.frameCounter = locks.frameCounter) := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | some token =>
      simp [hstack] at h
      rcases h with ⟨hlocks, hpopped⟩
      subst locks'
      subst popped
      right
      exact ⟨token, rest, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
    | none =>
      simp [hstack] at h
      rcases h with ⟨hlocks, hpopped⟩
      subst locks'
      subst popped
      left
      exact ⟨rest, rfl, rfl, rfl⟩

theorem objectActive_nonframe_of_heap {state : State} {object : Object} {locks : Locks}
    (h : ObjectActive state object)
    (hheap : locks.heap = state.locks.heap)
    (hnotframe : ∀ token : FrameToken, object.token ≠ .frame token) :
    ObjectActive { state with locks := locks } object := by
  unfold ObjectActive live heapLive frameLive staticKey at h ⊢
  cases htok : object.token with
  | heap token =>
    rw [htok] at h
    dsimp only at h ⊢
    rcases h with ⟨hlive, hinuse⟩
    exact ⟨by simpa [hheap] using hlive, by simpa [hheap] using hinuse⟩
  | frame token =>
    exact (hnotframe token htok).elim
  | static slot key =>
    rw [htok] at h
    dsimp only at h ⊢
    rcases h with ⟨hlive, _⟩
    exact ⟨hlive, trivial⟩

theorem framesMatch_none_tail {frame : Frame} {rest : List Frame}
    {stack : List (Option FrameToken)}
    (h : FramesMatch (frame :: rest) (none :: stack)) :
    frame.objects = [] ∧ FramesMatch rest stack := by
  simp only [FramesMatch] at h
  constructor
  · cases hobj : frame.objects with
    | nil => rfl
    | cons object restObjects =>
      rcases h.1 object (by simp [hobj]) with ⟨token, hnone, _⟩
      cases hnone
  · exact h.2

theorem framesMatch_some_tail {frame : Frame} {rest : List Frame}
    {stack : List (Option FrameToken)} {token : FrameToken}
    (h : FramesMatch (frame :: rest) (some token :: stack)) :
    FramesMatch rest stack ∧
      ∀ object ∈ frame.objects, object.token = .frame token := by
  simp only [FramesMatch] at h
  constructor
  · exact h.2
  · intro object hobj
    rcases h.1 object hobj with ⟨found, hentry, htok⟩
    have hfound : token = found := Option.some.inj hentry
    rw [htok, ← hfound]

theorem framesMatch_object_token_mem {frames : List Frame}
    {stack : List (Option FrameToken)} {frame : Frame} {object : Object}
    (h : FramesMatch frames stack) (hframe : frame ∈ frames)
    (hobj : object ∈ frame.objects) :
    ∃ token : FrameToken, object.token = .frame token ∧ some token ∈ stack := by
  induction frames generalizing stack with
  | nil => simp at hframe
  | cons head tail ih =>
    cases stack with
    | nil => simp [FramesMatch] at h
    | cons entry rest =>
      simp only [FramesMatch] at h
      rcases List.mem_cons.mp hframe with rfl | htail
      · rcases h.1 object hobj with ⟨token, hentry, htok⟩
        refine ⟨token, htok, ?_⟩
        rw [← hentry]
        exact List.mem_cons_self
      · have hrec := ih h.2 htail
        rcases hrec with ⟨token, htok, hmem⟩
        exact ⟨token, htok, List.mem_cons.mpr (Or.inr hmem)⟩

theorem activeStackInFrame_removeActiveObjects {state : State}
    {frame : Frame} {rest : List Frame}
    (hinv : Inv state) (hframes : state.frames = frame :: rest)
    {object : Object} {frameToken : FrameToken}
    (hmem : object ∈ removeActiveObjects state.activeObjects frame.objects)
    (htoken : object.token = .frame frameToken) :
    ∃ frame0 ∈ rest, object ∈ frame0.objects := by
  rcases mem_removeActiveObjects_iff.mp hmem with ⟨hOldActive, hNotRemoved⟩
  rcases hinv.activeStackInFrame object hOldActive frameToken htoken with
    ⟨frame0, hf0mem, hobjmem⟩
  rw [hframes] at hf0mem
  rcases List.mem_cons.mp hf0mem with hEq | hrest
  · subst frame0
    exact (hNotRemoved object hobjmem rfl).elim
  · exact ⟨frame0, hrest, hobjmem⟩

theorem objectActive_acquire_new {state : State} {object : Object} {locks' : Locks}
    {token : FrameToken} {next : Key}
    (hactive : ObjectActive state object)
    (hdepth : ∀ t : FrameToken, object.token = .frame t →
      t.depth.val < state.locks.frameDepth.val)
    (hheap : locks'.heap = state.locks.heap)
    (htokendepth : token.depth.val = state.locks.frameDepth.val)
    (hslots : locks'.frameSlots = setFrameSlot state.locks.frameSlots token.depth (.key next)) :
    ObjectActive { state with locks := locks' } object := by
  unfold ObjectActive live heapLive frameLive staticKey at hactive ⊢
  cases htok : object.token with
  | heap t =>
    rw [htok] at hactive
    dsimp only at hactive ⊢
    rcases hactive with ⟨hlive, hinuse⟩
    exact ⟨by simpa [hheap] using hlive, by simpa [hheap] using hinuse⟩
  | frame t =>
    rw [htok] at hactive
    dsimp only at hactive ⊢
    rcases hactive with ⟨hlive, _⟩
    have hne : t.depth ≠ token.depth := by
      intro heq
      have hd := hdepth t htok
      rw [heq, htokendepth] at hd
      omega
    rcases hlive with ⟨hnz, hslot⟩
    refine ⟨⟨hnz, ?_⟩, trivial⟩
    rw [hslots]
    simp [setFrameSlot, hne, hslot]
  | static slot key =>
    rw [htok] at hactive
    dsimp only at hactive ⊢
    rcases hactive with ⟨hlive, _⟩
    exact ⟨hlive, trivial⟩

theorem frameToken_history_le {locks : Locks} (hfs : FrameStackInv locks)
    (hkb : FrameKeysBound locks) {token : FrameToken}
    (hmem : some token ∈ locks.frameStack) :
    token.key.val ≤ locks.frameCounter.val := by
  unfold FrameStackInv at hfs
  have hslot := (frameStackValid_mem hfs hmem).1
  exact hkb token.depth token.key hslot

theorem new_stack_object_live {state : State} {origin : Origin}
    {token : FrameToken}
    {stack : List (Option FrameToken)}
    (hfs : FrameStackInv state.locks)
    (hlock : state.locks.frameStack = some token :: stack) :
    ObjectActive state (initialStackObject origin token) := by
  constructor
  · simp only [initialStackObject, live]
    apply frameStackValid_mem_frameLive hfs
    simp [hlock]
  · simp [initialStackObject]

theorem new_stack_identity_distinct {state : State} {origin : Origin}
    {token : FrameToken} {stack : List (Option FrameToken)}
    (hfresh : FreshOrigin state origin)
    (hftobj : FrameTokenObjectsActive state)
    (hlock : state.locks.frameStack = some token :: stack)
    {object : Object} (hmem : object ∈ state.objects) :
    (initialStackObject origin token).identity ≠ object.identity := by
  intro heq
  have htoken : object.token = .frame token := by
    have h := congrArg ObjectId.token heq
    simpa [initialStackObject, Object.identity] using h.symm
  have horigin : origin = object.origin := by
    have h := congrArg ObjectId.origin heq
    simpa [initialStackObject, Object.identity] using h
  have hstack : some token ∈ state.locks.frameStack := by
    rw [hlock]
    simp
  have hactive := hftobj object hmem token htoken hstack
  have hne := (hfresh object hactive).1
  exact hne horigin

theorem new_heap_object_live {state : State} {slot : Slot} {origin : Origin}
    {heap' : HeapLocks} {issued : HeapToken}
    (hissue : issue state.locks.heap slot = some (heap', issued)) :
    ObjectActive { state with locks := { state.locks with heap := heap' } }
      (initialHeapObject origin issued) := by
  constructor
  · simp only [initialHeapObject, live, heapLive]
    exact issue_live hissue
  · simp only [initialHeapObject]
    obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
    rw [hheap', hslot]
    simp [setSlot]

theorem acquireFrame_preserves_inv {state state' : State} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state .acquireFrame (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | acquireFrame_ok hframes hacquire =>
    rename_i frame rest locks' token
    rcases acquireFrame_result hacquire with
      ⟨existing, stackTail, hlock, htoken, hlocks⟩ |
      ⟨stackTail, next, hlock, hdepth, hadv, hdepthEq, hkeyEq, hheapEq,
       hfslotsEq, hstackEq, hfdepthEq, hfcounterEq⟩
    · subst token
      subst locks'
      simpa using hinv
    · have hfmHead := hinv.framesMatch
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, htailMatch⟩
      refine { hinv with
        frameStack := acquireFrame_stackInv hinv.frameStack hacquire
        frameKeys := acquireFrame_keysBound hinv.frameKeys hacquire
        framesMatch := ?_
        activeLive := ?_
        activeStackDepth := ?_
        frameTokensActive := ?_
        heapHistory := ?_
        frameHistory := ?_
        inactiveHeapKeys := ?_ }
      · rw [hframes, hstackEq]
        simp only [FramesMatch]
        constructor
        · intro object hobj
          rw [hframeEmpty] at hobj
          simp at hobj
        · exact htailMatch
      · intro object hmem
        exact objectActive_acquire_new (hinv.activeLive object hmem)
          (hinv.activeStackDepth object hmem) hheapEq hdepthEq hfslotsEq
      · intro object hmem frameToken htoken
        have hlt := hinv.activeStackDepth object hmem frameToken htoken
        rw [hfdepthEq]
        omega
      · intro object hmem frameToken htoken hstack
        rw [hstackEq] at hstack
        rcases List.mem_cons.mp hstack with heq | htailMember
        · have htokenEq : frameToken = token := Option.some.inj heq
          have hbound := hinv.frameHistory object hmem frameToken htoken
          rw [htokenEq, hkeyEq] at hbound
          have hlt := advance_increases hadv
          omega
        · exact hinv.frameTokensActive object hmem frameToken htoken
            (by rw [hlock]; exact List.mem_cons.mpr (Or.inr htailMember))
      · intro object hmem heapToken htoken
        simpa [hheapEq] using hinv.heapHistory object hmem heapToken htoken
      · intro object hmem frameToken htoken
        have hbound := hinv.frameHistory object hmem frameToken htoken
        rw [hfcounterEq]
        have hlt := advance_increases hadv
        omega
      · simpa [HeapInactiveKeysStrict, hheapEq] using hinv.inactiveHeapKeys

theorem allocHeap_preserves_inv {state state' : State} {slot : Slot} {origin : Origin}
    {effect : Effect} (hinv : Inv state)
    (hstep : Step state (.allocHeap slot origin) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    rename_i heap' issued
    obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
    have hnewId : ∀ old ∈ state.objects,
        (initialHeapObject origin issued).identity ≠ old.identity :=
      fun old hmem => new_heap_identity_distinct hissue hinv.heapHistory hmem
    refine { hinv with
      identities := identities_cons_new hinv.identities hnewId
      values := ?_
      storage := ?_
      activeRecorded := activeRecorded_cons_new hinv.activeRecorded hnewId
      activeLive := ?_
      activeDisjoint := activeDisjoint_cons_new hinv.activeDisjoint (by
        intro old hmem; exact (hfresh old hmem).2)
      activeStackInFrame := ?_
      activeStackDepth := ?_
      activeHeapTokens := activeHeapTokens_cons_heap hinv.activeHeapTokens (by
        intro old hmem heq
        exact new_heap_not_same_token_active hissue hinv.activeLive hmem
          (by simpa [initialHeapObject] using heq.symm))
      frameTokensActive := ?_
      heapHistory := ?_
      frameHistory := ?_
      frameObjects := ?_
      inactiveHeapKeys := ?_ }
    · intro value hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact ⟨initialHeapObject origin issued, by simp,
          by simp [initialHeapView, initialView, initialHeapObject, Object.identity,
            View.identity, View.origin, View.token]⟩
      · exact valueSourced_mono_objects
          (by intro object hobj; exact List.mem_cons.mpr (Or.inr hobj))
          (hinv.values value hmem)
    · exact storageTyped_clearRange hinv.storage
        (by intro object hmem; exact List.mem_cons.mpr (Or.inr hmem)) rfl
    · intro object hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact new_heap_object_live hissue
      · exact issue_preserves_objectActive hissue (hinv.activeLive object hmem)
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
      · rcases hinv.activeStackInFrame object hmem frameToken htoken with
          ⟨frame0, hf0mem, hobjmem⟩
        exact ⟨frame0, by simp [hf0mem], hobjmem⟩
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
      · exact hinv.activeStackDepth object hmem frameToken htoken
    · intro object hmem frameToken htoken hstack
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
      · exact List.mem_cons.mpr (Or.inr
          (hinv.frameTokensActive object hmem frameToken htoken hstack))
    · intro object hmem token htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
        subst token
        simp [SlotState.key, hheap', hslot, setSlot]
      · have hbound := hinv.heapHistory object hmem token htoken
        by_cases hslotEq : token.slot = slot
        · have hboundKey : token.key.val ≤ key.val := by
            have h := hbound
            rw [hslotEq, hfree] at h
            exact h
          rw [hheap', hslotEq]
          have hnew : (setSlot state.locks.heap slot (.inUse issued.key) slot).key =
              issued.key := by
            simp [setSlot, SlotState.key]
          rw [hnew]
          exact Nat.le_trans hboundKey (Nat.le_of_lt (advance_increases hadv))
        · simpa [hheap', setSlot, hslotEq] using hbound
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
      · exact hinv.frameHistory object hmem frameToken htoken
    · intro frame hmem object hobj
      exact List.mem_cons.mpr (Or.inr (hinv.frameObjects frame hmem object hobj))
    · intro object hmem token htoken hnotactive
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmemOld
      · exact (hnotactive (List.mem_cons.mpr (Or.inl rfl))).elim
      · have hnotOld : object ∉ state.activeObjects :=
          fun ha => hnotactive (List.mem_cons.mpr (Or.inr ha))
        have hstrict := hinv.inactiveHeapKeys object hmemOld token htoken hnotOld
        by_cases hslotEq : token.slot = slot
        · have hstrictKey : token.key.val < key.val := by
            have hs := hstrict
            rw [hslotEq, hfree] at hs
            exact hs
          rw [hheap', hslotEq]
          have hnew : (setSlot state.locks.heap slot (.inUse issued.key) slot).key =
              issued.key := by
            simp [setSlot, SlotState.key]
          rw [hnew]
          have hlt := advance_increases hadv
          omega
        · simpa [hheap', setSlot, hslotEq] using hstrict

theorem allocStack_preserves_inv {state state' : State} {origin : Origin}
    {effect : Effect} (hinv : Inv state)
    (hstep : Step state (.allocStack origin) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | allocStack_ok hfit hfresh hframes hlock =>
    rename_i frame rest token stack
    have hnewId : ∀ old ∈ state.objects,
        (initialStackObject origin token).identity ≠ old.identity :=
      fun old hmem =>
        new_stack_identity_distinct hfresh hinv.frameTokensActive hlock hmem
    have hmemStack : some token ∈ state.locks.frameStack := by
      rw [hlock]; simp
    refine { hinv with
      identities := identities_cons_new hinv.identities hnewId
      values := ?_
      storage := ?_
      framesMatch := ?_
      activeRecorded := activeRecorded_cons_new hinv.activeRecorded hnewId
      activeLive := ?_
      activeDisjoint := activeDisjoint_cons_new hinv.activeDisjoint (by
        intro old hmem; exact (hfresh old hmem).2)
      activeStackInFrame := ?_
      activeStackDepth := ?_
      activeHeapTokens := activeHeapTokens_cons_nonheap hinv.activeHeapTokens
        (by simp [initialStackObject])
        (by intro heapToken h; simp [initialStackObject] at h)
      frameTokensActive := ?_
      heapHistory := ?_
      frameHistory := ?_
      frameObjects := ?_
      inactiveHeapKeys := ?_ }
    · intro value hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact ⟨initialStackObject origin token, by simp,
          by simp [initialStackView, initialView, initialStackObject, Object.identity,
            View.identity, View.origin, View.token]⟩
      · exact valueSourced_mono_objects
          (by intro object hobj; exact List.mem_cons.mpr (Or.inr hobj))
          (hinv.values value hmem)
    · exact storageTyped_clearRange hinv.storage
        (by intro object hmem; exact List.mem_cons.mpr (Or.inr hmem)) rfl
    · rw [hframes, hlock]
      have hfm := hinv.framesMatch
      rw [hframes, hlock] at hfm
      simp only [addFrameObject, FramesMatch] at hfm ⊢
      constructor
      · intro object hmem
        rw [List.mem_cons] at hmem
        rcases hmem with rfl | hmem
        · exact ⟨token, rfl, rfl⟩
        · exact hfm.1 object hmem
      · exact hfm.2
    · intro object hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact new_stack_object_live hinv.frameStack hlock
      · exact hinv.activeLive object hmem
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · refine ⟨{ frame with objects := initialStackObject origin token :: frame.objects },
          by rw [hframes]; simp [addFrameObject], by simp⟩
      · rcases hinv.activeStackInFrame object hmem frameToken htoken with
          ⟨frame0, hf0mem, hobjmem⟩
        rw [hframes] at hf0mem
        rcases List.mem_cons.mp hf0mem with hEq | hrest
        · subst frame0
          exact ⟨{ frame with objects := initialStackObject origin token :: frame.objects },
            by rw [hframes]; simp [addFrameObject], by simp [hobjmem]⟩
        · exact ⟨frame0, by rw [hframes]; simp [addFrameObject, hrest], hobjmem⟩
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · have hfs := hinv.frameStack
        unfold FrameStackInv at hfs
        have hdepthLt := (frameStackValid_mem hfs hmemStack).2.2
        have hframeEq : frameToken = token := by
          simpa [initialStackObject] using htoken.symm
        rw [hframeEq]
        exact hdepthLt
      · exact hinv.activeStackDepth object hmem frameToken htoken
    · intro object hmem frameToken htoken hstack
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact List.mem_cons_self
      · exact List.mem_cons.mpr (Or.inr
          (hinv.frameTokensActive object hmem frameToken htoken hstack))
    · intro object hmem heapToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialStackObject] at htoken
      · exact hinv.heapHistory object hmem heapToken htoken
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · have hle := frameToken_history_le hinv.frameStack hinv.frameKeys hmemStack
        have hframeEq : frameToken = token := by
          simpa [initialStackObject] using htoken.symm
        rw [hframeEq]
        exact hle
      · exact hinv.frameHistory object hmem frameToken htoken
    · intro frame' hfmem object hobj
      rw [hframes] at hfmem
      change object ∈ initialStackObject origin token :: state.objects
      rcases List.mem_cons.mp hfmem with hEq | hrest
      · subst frame'
        simp only at hobj
        rcases List.mem_cons.mp hobj with rfl | hobjOld
        · exact List.mem_cons_self
        · exact List.mem_cons.mpr (Or.inr
            (hinv.frameObjects frame (by rw [hframes]; simp) object hobjOld))
      · exact List.mem_cons.mpr (Or.inr
          (hinv.frameObjects frame' (by rw [hframes]; simp [hrest]) object hobj))
    · intro object hmem token htoken hnotactive
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialStackObject] at htoken
      · have hnotOld : object ∉ state.activeObjects :=
          fun ha => hnotactive (List.mem_cons.mpr (Or.inr ha))
        exact hinv.inactiveHeapKeys object hmem token htoken hnotOld

theorem exitFrame_preserves_inv {state state' : State} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state .exitFrame (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | exitFrame_ok hframes hexit =>
    rename_i frame rest locks' popped
    rcases exitFrame_result hexit with
      ⟨restStack, hlock, hpopped, hlocks⟩ |
      ⟨poppedToken, restStack, hlock, hpopped, hheapEq, hstackEq,
       hfdepthEq, hfslotsEq, hfcounterEq⟩
    · subst popped
      subst locks'
      have hfmHead := hinv.framesMatch
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, htailMatch⟩
      have hactiveEq : removeActiveObjects state.activeObjects frame.objects =
          state.activeObjects := by
        simp [removeActiveObjects, hframeEmpty]
      have hsub : ∀ object ∈ removeActiveObjects state.activeObjects frame.objects,
          object ∈ state.activeObjects := fun _ hmem => by
        simpa [hactiveEq] using hmem
      refine { hinv with
        frameStack := exitFrame_stackInv hinv.frameStack hexit
        frameKeys := exitFrame_keysBound hinv.frameKeys hexit
        framesMatch := by simpa using htailMatch
        activeRecorded := activeRecorded_restrict hsub
          (by simpa [hactiveEq] using hinv.activeRecorded.2) hinv.activeRecorded
        activeLive := ?_
        activeDisjoint := activeDisjoint_restrict hsub hinv.activeDisjoint
        activeStackInFrame := ?_
        activeStackDepth := ?_
        activeHeapTokens := activeHeapTokens_restrict hsub hinv.activeHeapTokens
        frameTokensActive := ?_
        frameObjects := ?_
        inactiveHeapKeys := ?_ }
      · intro object hmem
        have hmemActive := hsub object hmem
        exact objectActive_of_heap_slots (hinv.activeLive object hmemActive) rfl rfl
      · intro object hmem frameToken htoken
        have hmemActive := hsub object hmem
        rcases hinv.activeStackInFrame object hmemActive frameToken htoken with
          ⟨frame0, hf0mem, hobjmem⟩
        rw [hframes] at hf0mem
        rcases List.mem_cons.mp hf0mem with hEq | hrest
        · subst frame0
          rw [hframeEmpty] at hobjmem
          simp at hobjmem
        · exact ⟨frame0, hrest, hobjmem⟩
      · intro object hmem frameToken htoken
        exact hinv.activeStackDepth object (hsub object hmem) frameToken htoken
      · intro object hmem frameToken htoken hstack
        have hOldActive := hinv.frameTokensActive object hmem frameToken htoken (by
          rw [hlock]
          exact List.mem_cons.mpr (Or.inr hstack))
        simpa [hactiveEq] using hOldActive
      · intro frame' hmem object hobj
        have hmemOld : frame' ∈ state.frames := by
          rw [hframes]
          exact List.mem_cons.mpr (Or.inr hmem)
        exact hinv.frameObjects frame' hmemOld object hobj
      · intro object hmem token htoken hnotactive
        have hnotOld : object ∉ state.activeObjects := by
          intro ha
          exact hnotactive (by simpa [hactiveEq] using ha)
        exact hinv.inactiveHeapKeys object hmem token htoken hnotOld
    · subst popped
      have hfmHead := hinv.framesMatch
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_some_tail hfmHead with ⟨htailMatch, hframeTokens⟩
      have hfs' := exitFrame_stackInv hinv.frameStack hexit
      have hsub : ∀ object ∈ removeActiveObjects state.activeObjects frame.objects,
          object ∈ state.activeObjects :=
        fun object hmem => (mem_removeActiveObjects_iff.mp hmem).1
      refine { hinv with
        frameStack := hfs'
        frameKeys := exitFrame_keysBound hinv.frameKeys hexit
        framesMatch := by simpa [hstackEq] using htailMatch
        activeRecorded := activeRecorded_restrict hsub
          (nodup_removeActiveObjects hinv.activeRecorded.2) hinv.activeRecorded
        activeLive := ?_
        activeDisjoint := activeDisjoint_restrict hsub hinv.activeDisjoint
        activeStackInFrame := ?_
        activeStackDepth := ?_
        activeHeapTokens := activeHeapTokens_restrict hsub hinv.activeHeapTokens
        frameTokensActive := ?_
        heapHistory := ?_
        frameHistory := ?_
        frameObjects := ?_
        inactiveHeapKeys := ?_ }
      · intro object hmem
        have hOldActive := hsub object hmem
        have hOldActiveObj := hinv.activeLive object hOldActive
        cases htk : object.token with
        | heap heapToken =>
          exact objectActive_nonframe_of_heap hOldActiveObj hheapEq
            (by intro token hf; rw [htk] at hf; cases hf)
        | static slot key =>
          exact objectActive_nonframe_of_heap hOldActiveObj hheapEq
            (by intro token hf; rw [htk] at hf; cases hf)
        | frame frameToken =>
          rcases activeStackInFrame_removeActiveObjects hinv hframes hmem htk with ⟨frame0, hf0mem, hobjmem⟩
          rcases framesMatch_object_token_mem htailMatch hf0mem hobjmem with
            ⟨t, htokObj, hmemTail⟩
          have hmemLock : some t ∈ locks'.frameStack := by
            rw [hstackEq]; exact hmemTail
          have hframeLive := frameStackValid_mem_frameLive hfs' hmemLock
          have hEq : frameToken = t := by
            injection htk.symm.trans htokObj
          unfold ObjectActive
          rw [htk, hEq]
          exact ⟨by simpa [live] using hframeLive, trivial⟩
      · intro object hmem frameToken htoken
        exact activeStackInFrame_removeActiveObjects hinv hframes hmem htoken
      · intro object hmem frameToken htoken
        rcases activeStackInFrame_removeActiveObjects hinv hframes hmem htoken with ⟨frame0, hf0mem, hobjmem⟩
        rcases framesMatch_object_token_mem htailMatch hf0mem hobjmem with
          ⟨t, htokObj, hmemTail⟩
        have hmemLock : some t ∈ locks'.frameStack := by
          rw [hstackEq]; exact hmemTail
        have hfs'' := hfs'
        unfold FrameStackInv at hfs''
        have hdepthLt : t.depth.val < locks'.frameDepth.val :=
          (frameStackValid_mem hfs'' hmemLock).2.2
        have hEq : frameToken = t := by
          injection htoken.symm.trans htokObj
        rwa [hEq]
      · intro object hmem token htoken hstack
        rw [hstackEq] at hstack
        have hOldActive := hinv.frameTokensActive object hmem token htoken (by
          rw [hlock]
          exact List.mem_cons.mpr (Or.inr hstack))
        rw [mem_removeActiveObjects_iff]
        refine ⟨hOldActive, ?_⟩
        intro item hitem hident
        have hframeMem : frame ∈ state.frames := by
          rw [hframes]; exact List.mem_cons_self
        have hitemObj := hinv.frameObjects frame hframeMem item hitem
        have hobjMem := hinv.activeRecorded.1 object hOldActive
        have heqObj := hinv.identities item object hitemObj hobjMem hident
        have hobjInFrame : object ∈ frame.objects := by simpa [heqObj] using hitem
        have htokTop := hframeTokens object hobjInFrame
        have htokenEq : token = poppedToken := by
          injection htoken.symm.trans htokTop
        rw [htokenEq] at hstack
        have hrestValid : FrameStackValid state.locks.frameSlots restStack
            poppedToken.depth.val := by
          have hfsOld := hinv.frameStack
          unfold FrameStackInv at hfsOld
          rw [hlock] at hfsOld
          simp only [FrameStackValid] at hfsOld
          exact hfsOld.2.2.2
        have hlt := (frameStackValid_mem hrestValid hstack).2.2
        omega
      · intro object hmem heapToken htoken
        simpa [hheapEq] using hinv.heapHistory object hmem heapToken htoken
      · intro object hmem frameToken htoken
        simpa [hfcounterEq] using hinv.frameHistory object hmem frameToken htoken
      · intro frame' hmem object hobj
        have hmemOld : frame' ∈ state.frames := by
          rw [hframes]; exact List.mem_cons.mpr (Or.inr hmem)
        exact hinv.frameObjects frame' hmemOld object hobj
      · intro object hmem token htoken hnotactive
        have hframeMem : frame ∈ state.frames := by
          rw [hframes]; exact List.mem_cons_self
        have hnotOld : object ∉ state.activeObjects := by
          intro hactive
          apply hnotactive
          rw [mem_removeActiveObjects_iff]
          refine ⟨hactive, ?_⟩
          intro item hitem hident
          have hitemObj := hinv.frameObjects frame hframeMem item hitem
          have heq := hinv.identities item object hitemObj hmem hident
          have hframeTok := hframeTokens item hitem
          rw [heq, htoken] at hframeTok
          cases hframeTok
        have hstrict := hinv.inactiveHeapKeys object hmem token htoken hnotOld
        simpa [hheapEq] using hstrict

theorem deleteOK_live {state : State} {view : View} (h : deleteOK state view) :
    live state.locks view.token :=
  h.1

theorem deleteOK_rootOffset {state : State} {view : View} (h : deleteOK state view) :
    view.rootOffset = 0 :=
  h.2.1

theorem deleteOK_heapToken {state : State} {view : View} (h : deleteOK state view) :
    ∃ token : HeapToken, view.token = .heap token :=
  h.2.2

theorem inv_heap_live_active {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.objects)
    {token : HeapToken} (htoken : object.token = .heap token)
    (hkey : token.key.val = (state.locks.heap token.slot).key.val) :
    object ∈ state.activeObjects := by
  by_cases hactive : object ∈ state.activeObjects
  · exact hactive
  · have hstrict := hinv.inactiveHeapKeys object hmem token htoken hactive
    omega

theorem inv_valueAvailable_sourced {state : State} (hinv : Inv state)
    {value : Value} (havailable : valueAvailable state value) :
    ValueSourced state value := by
  cases value with
  | scalar width bits => trivial
  | pointer view =>
    have hs : ViewSourced state view := by
      rcases havailable with hmem | ⟨address, cell, hcell, hcontent⟩
      · have h := hinv.values (Value.pointer view) hmem
        simpa [ValueSourced] using h
      · have hcellValid := hinv.storage address cell hcell
        unfold CellValid at hcellValid
        rw [hcontent] at hcellValid
        simpa [ValueSourced] using hcellValid.2
    simpa [ValueSourced] using hs

theorem inv_pointerAvailable_sourced {state : State} (hinv : Inv state)
    {view : View} (havailable : pointerAvailable state view) :
    ViewSourced state view := by
  rcases havailable with hmem | ⟨address, cell, hcell, hcontent⟩
  · have hs := hinv.values (Value.pointer view) hmem
    simpa [ValueSourced] using hs
  · have hcellValid := hinv.storage address cell hcell
    unfold CellValid at hcellValid
    rw [hcontent] at hcellValid
    simpa [ValueSourced] using hcellValid.2

theorem release_view_active {state : State} (hinv : Inv state) {view : View}
    (havailable : pointerAvailable state view) (hdelete : deleteOK state view) :
    ∃ object ∈ state.activeObjects,
      object.identity = view.identity ∧ object.token = view.token := by
  rcases inv_pointerAvailable_sourced hinv havailable with ⟨object, hmem, hident⟩
  have htokenEq : object.token = view.token :=
    congrArg ObjectId.token hident
  rcases deleteOK_heapToken hdelete with ⟨token, htview⟩
  have hobjToken : object.token = .heap token := htokenEq.trans htview
  have hlive := deleteOK_live hdelete
  rw [htview] at hlive
  have hkey : token.key.val = (state.locks.heap token.slot).key.val := by
    have h := congrArg (fun key : Key => key.val) hlive
    exact h.symm
  have hactive := inv_heap_live_active hinv hmem hobjToken hkey
  exact ⟨object, hactive, hident, htokenEq⟩

theorem release_preserves_inv {state state' : State} {view : View} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.release view) (.ok state' effect)) : Inv state' := by
  cases hstep with
  | release_ok havail htoken hdelete hrelease =>
    rename_i token heap'
    rcases release_result hrelease with ⟨hslotKey, next, hadv, hheap'⟩
    have hactiveTarget := release_view_active hinv havail hdelete
    have hsub : ∀ object ∈ removeActiveObject state.activeObjects view.identity,
        object ∈ state.activeObjects :=
      fun object hmem => (mem_removeActiveObject_iff.mp hmem).1
    refine { hinv with
      activeRecorded := activeRecorded_restrict hsub
        (nodup_removeActiveObject hinv.activeRecorded.2) hinv.activeRecorded
      activeLive := ?_
      activeDisjoint := activeDisjoint_restrict hsub hinv.activeDisjoint
      activeStackInFrame := activeStackInFrame_restrict hsub hinv.activeStackInFrame
      activeStackDepth := ?_
      activeHeapTokens := activeHeapTokens_restrict hsub hinv.activeHeapTokens
      frameTokensActive := ?_
      heapHistory := ?_
      inactiveHeapKeys := ?_ }
    · intro object hmem
      rcases mem_removeActiveObject_iff.mp hmem with ⟨hOldActive, hidentNe⟩
      have hOldObj := hinv.activeLive object hOldActive
      cases htk : object.token with
      | frame frameToken =>
        unfold ObjectActive live heapLive frameLive staticKey at hOldObj ⊢
        rw [htk] at hOldObj ⊢
        dsimp only at hOldObj ⊢
        exact ⟨hOldObj.1, trivial⟩
      | static slot key =>
        unfold ObjectActive live heapLive frameLive staticKey at hOldObj ⊢
        rw [htk] at hOldObj ⊢
        dsimp only at hOldObj ⊢
        exact ⟨hOldObj.1, trivial⟩
      | heap heapToken =>
        unfold ObjectActive live heapLive at hOldObj
        rw [htk] at hOldObj
        dsimp only at hOldObj
        rcases hOldObj with ⟨hliveOld, hinuseOld⟩
        have hdifferent : heapToken.slot ≠ token.slot := by
          intro hslotEq
          rw [hslotEq] at hinuseOld
          rcases hactiveTarget with ⟨target, hTargetActive, hTargetIdent, hTargetTok⟩
          have hTargetObj := hinv.activeLive target hTargetActive
          unfold ObjectActive live heapLive at hTargetObj
          have htargetToken : target.token = .heap token := hTargetTok.trans htoken
          rw [htargetToken] at hTargetObj
          dsimp only at hTargetObj
          rcases hTargetObj with ⟨_, hinuseTarget⟩
          have hkeyEq : heapToken.key = token.key := by
            injection hinuseOld.symm.trans hinuseTarget
          have htokEq : heapToken = token := by
            cases heapToken; cases token
            simp only [HeapToken.mk.injEq]
            exact ⟨hslotEq, hkeyEq⟩
          have hObjEq : object = target := by
            apply hinv.activeHeapTokens.2 object target hOldActive hTargetActive
            · exact ⟨heapToken, htk⟩
            · exact ⟨token, htargetToken⟩
            · rw [htk, htargetToken, htokEq]
          have hidentEq : object.identity = view.identity := by
            rw [hObjEq]; exact hTargetIdent
          exact hidentNe hidentEq
        have hnewSlot : heap' heapToken.slot = .inUse heapToken.key := by
          rw [hheap', setSlot, ite_eq_right hdifferent]
          exact hinuseOld
        have hnewLive : live { state.locks with heap := heap' } (.heap heapToken) := by
          change heapLive heap' heapToken
          unfold heapLive
          rw [hnewSlot]
          rfl
        unfold ObjectActive
        rw [htk]
        exact ⟨hnewLive, hnewSlot⟩
    · intro object hmem frameToken htoken
      exact hinv.activeStackDepth object (mem_removeActiveObject_iff.mp hmem).1
        frameToken htoken
    · intro object hmem frameToken hobjTok hstack
      have hOldActive := hinv.frameTokensActive object hmem frameToken hobjTok hstack
      have hne : object.identity ≠ view.identity := by
        intro heq
        have htokEq : object.token = view.token := by
          simpa [Object.identity, View.identity] using congrArg ObjectId.token heq
        rw [hobjTok, htoken] at htokEq
        cases htokEq
      rw [mem_removeActiveObject_iff]
      exact ⟨hOldActive, hne⟩
    · intro object hmem heapToken hobjTok
      have hbound := hinv.heapHistory object hmem heapToken hobjTok
      change heapToken.key.val ≤ (heap' heapToken.slot).key.val
      by_cases hslotEq : heapToken.slot = token.slot
      · have hnewKey : (heap' heapToken.slot).key = next := by
          rw [hheap', hslotEq]
          unfold setSlot
          rw [ite_eq_left rfl]
          rfl
        rw [hnewKey]
        have hbound' : heapToken.key.val ≤ token.key.val := by
          have h := hbound
          rw [hslotEq, hslotKey] at h
          exact h
        have hlt := advance_increases hadv
        rw [hslotKey] at hlt
        omega
      · have hnewKey : (heap' heapToken.slot).key =
            (state.locks.heap heapToken.slot).key := by
          rw [hheap']
          simp [setSlot, hslotEq, SlotState.key]
        rw [hnewKey]
        exact hbound
    · intro object hmem heapToken hobjTok hnotActive
      have hbound := hinv.heapHistory object hmem heapToken hobjTok
      change heapToken.key.val < (heap' heapToken.slot).key.val
      by_cases hslotEq : heapToken.slot = token.slot
      · have hnewKey : (heap' heapToken.slot).key = next := by
          rw [hheap', hslotEq]
          unfold setSlot
          rw [ite_eq_left rfl]
          rfl
        rw [hnewKey]
        have hbound' : heapToken.key.val ≤ token.key.val := by
          have h := hbound
          rw [hslotEq, hslotKey] at h
          exact h
        have hlt := advance_increases hadv
        rw [hslotKey] at hlt
        omega
      · have hnewKey : (heap' heapToken.slot).key =
            (state.locks.heap heapToken.slot).key := by
          rw [hheap']
          simp [setSlot, hslotEq, SlotState.key]
        rw [hnewKey]
        by_cases hOldActive : object ∈ state.activeObjects
        · exfalso
          apply hnotActive
          rw [mem_removeActiveObject_iff]
          refine ⟨hOldActive, ?_⟩
          intro hidentEq
          apply hslotEq
          have hobjTokenEq : object.token = view.token := by
            simpa [Object.identity, View.identity] using congrArg ObjectId.token hidentEq
          have hheapTokenEq : heapToken = token := by
            have h1 : (.heap heapToken : Token) = .heap token :=
              hobjTok.symm.trans (hobjTokenEq.trans htoken)
            injection h1
          rw [hheapTokenEq]
        · exact hinv.inactiveHeapKeys object hmem heapToken hobjTok hOldActive

theorem unique_delete_root {state : State} (hinv : Inv state)
    {view1 view2 : View}
    (hav1 : pointerAvailable state view1) (hav2 : pointerAvailable state view2)
    (hdel1 : deleteOK state view1) (hdel2 : deleteOK state view2)
    (htokenEq : view1.token = view2.token) :
    view1.identity = view2.identity ∧
      ∃ object, object ∈ state.activeObjects ∧
        object.identity = view1.identity ∧ object.identity = view2.identity ∧
        object.token = view1.token := by
  rcases release_view_active hinv hav1 hdel1 with ⟨o1, h1active, hid1, ht1⟩
  rcases release_view_active hinv hav2 hdel2 with ⟨o2, h2active, hid2, ht2⟩
  have hht := hinv.activeHeapTokens
  have htokObj : o1.token = o2.token := by
    rw [ht1, ht2, htokenEq]
  have h1exists : ∃ token : HeapToken, o1.token = .heap token := by
    rcases deleteOK_heapToken hdel1 with ⟨token, htoken⟩
    exact ⟨token, ht1.trans htoken⟩
  have h2exists : ∃ token : HeapToken, o2.token = .heap token := by
    rcases deleteOK_heapToken hdel2 with ⟨token, htoken⟩
    exact ⟨token, ht2.trans htoken⟩
  have hobjEq : o1 = o2 :=
    hht.2 o1 o2 h1active h2active h1exists h2exists htokObj
  have hidEq : view1.identity = view2.identity := by
    rw [← hid1, ← hid2, hobjEq]
  refine ⟨hidEq, o1, h1active, hid1, ?_, ht1⟩
  rw [hid1, hidEq]

theorem delete_nonroot_fails {state : State} {view : View}
    (hroot : view.rootOffset ≠ 0) : ¬ deleteOK state view :=
  fun hdelete => hroot (deleteOK_rootOffset hdelete)

theorem slice_delete_requires_zero_start {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hstart : start ≠ 0) :
    ¬ deleteOK state (.slice origin token stride start length authorized) :=
  delete_nonroot_fails (by simpa [View.rootOffset] using hstart)

theorem release_nonroot_fails {state : State} {view : View}
    (hroot : view.rootOffset ≠ 0) :
    Step state (.release view) (.terminated "release") := by
  apply Step.release_fail
  intro h
  rcases h with ⟨_, token, heap', _, hdelete, _⟩
  exact (delete_nonroot_fails hroot hdelete)

theorem release_after_release_fails {state state' : State} {view alias : View}
    {effect : Effect}
    (hstep : Step state (.release view) (.ok state' effect))
    (htoken : alias.token = view.token) :
    Step state' (.release alias) (.terminated "release") := by
  apply Step.release_fail
  intro h
  rcases h with ⟨_, token, heap', _, hdelete, _⟩
  have hlive := deleteOK_live hdelete
  rw [htoken] at hlive
  exact release_kills_view hstep hlive

theorem e3_alias_release_fails {state state' : State} {effect : Effect}
    {rootView aliasView innerView : View}
    (hrelease : Step state (.release rootView) (.ok state' effect))
    (htoken : aliasView.token = rootView.token)
    (hinner : innerView.rootOffset ≠ 0) :
    Step state (.release innerView) (.terminated "release") ∧
      Step state' (.release aliasView) (.terminated "release") :=
  ⟨release_nonroot_fails hinner, release_after_release_fails hrelease htoken⟩

/-- Every historical object has a storage class matching its credential constructor. -/
def ObjectTokenKindConsistent (state : State) : Prop :=
  ∀ object ∈ state.objects,
    (object.kind = .heap ∧ ∃ token : HeapToken, object.token = .heap token) ∨
    (object.kind = .stack ∧ ∃ token : FrameToken, object.token = .frame token) ∨
    (object.kind = .static ∧ ∃ slot key, object.token = .static slot key)

theorem objectTokenKind_initial : ObjectTokenKindConsistent initialState := by
  intro object hmem
  simp [initialState] at hmem
  cases hmem
  exact Or.inr (Or.inr ⟨rfl, ⟨StaticSlot.literal, firstKey, rfl⟩⟩)

theorem objectTokenKind_preserves_step {state state' : State} {op : Op} {effect : Effect}
    (hconsistent : ObjectTokenKindConsistent state)
    (hstep : Step state op (.ok state' effect)) :
    ObjectTokenKindConsistent state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    rename_i heap' issued
    intro object hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · exact Or.inl ⟨rfl, issued, rfl⟩
    · exact hconsistent object hmem
  | allocStack_ok hfit hfresh hframes hlock =>
    rename_i frame rest token stack
    intro object hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · exact Or.inr (Or.inl ⟨rfl, token, rfl⟩)
    · exact hconsistent object hmem
  | _ => simpa [ObjectTokenKindConsistent] using hconsistent

theorem reachable_objectTokenKind {state : State} (hreach : Reachable state) :
    ObjectTokenKindConsistent state := by
  induction hreach with
  | initial => exact objectTokenKind_initial
  | ok hreach hstep ih => exact objectTokenKind_preserves_step ih hstep

theorem reachable_heap_kind_of_heap_token {state : State} (hreach : Reachable state)
    {object : Object} (hmem : object ∈ state.objects)
    {token : HeapToken} (htoken : object.token = .heap token) :
    object.kind = .heap := by
  have hconsistent := reachable_objectTokenKind hreach object hmem
  rcases hconsistent with ⟨hkind, _⟩ | ⟨_, ftoken, hframe⟩ | ⟨_, slot, key, hstatic⟩
  · exact hkind
  · rw [htoken] at hframe
    cases hframe
  · rw [htoken] at hstatic
    cases hstatic

theorem viewStep_identity {parent child : View} (h : ViewStep parent child) :
    child.identity = parent.identity := by
  have hm := view_monotone h
  unfold View.identity
  rw [hm.1, hm.2.1]

theorem moveResult_identity {view : View} {stride : Stride} {elements : Int}
    {next : Nat} {child : View}
    (h : moveResult view stride elements next child) :
    child.identity = view.identity := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
    unfold moveResult at h
    rcases h with ⟨hstep, rfl⟩
    rfl
  | slice origin token stride start length authorized =>
    simp [moveResult] at h
  | reference origin token stride offset authorized =>
    simp [moveResult] at h

theorem applyDerivation_identity {locks : Locks} {view child : View} {how : Derivation}
    (h : applyDerivation locks view how = some child) :
    child.identity = view.identity := by
  cases how with
  | pointerToSlice stride =>
    exact viewStep_identity (ViewStep.pointerSlice (by simpa [applyDerivation] using h))
  | subSlice lo hi =>
    exact viewStep_identity (ViewStep.subSlice (by simpa [applyDerivation] using h))
  | pointerToReference stride =>
    exact viewStep_identity (ViewStep.pointerReference (by simpa [applyDerivation] using h))
  | sliceToReference =>
    exact viewStep_identity (ViewStep.sliceReference (by simpa [applyDerivation] using h))
  | field layout baseOffset =>
    exact viewStep_identity
      (ViewStep.field layout baseOffset (by simpa [applyDerivation] using h))

theorem viewSourced_of_identity {state : State} {view child : View}
    (hid : child.identity = view.identity) (hs : ViewSourced state view) :
    ViewSourced state child := by
  rcases hs with ⟨object, hmem, hident⟩
  exact ⟨object, hmem, hident.trans hid.symm⟩

theorem values_prepend_preserves_inv {state : State} {value : Value}
    (hinv : Inv state) (hsource : ValueSourced state value) :
    Inv { state with values := value :: state.values } := by
  refine { hinv with values := ?_ }
  intro candidate hmem
  rw [List.mem_cons] at hmem
  rcases hmem with rfl | hmem
  · exact hsource
  · exact hinv.values candidate hmem

theorem copy_preserves_inv {state state' : State} {view : View} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.copy view) (.ok state' effect)) : Inv state' := by
  cases hstep with
  | copy_ok havailable =>
    have hsourced : ViewSourced state view :=
      inv_pointerAvailable_sourced hinv havailable
    exact values_prepend_preserves_inv hinv
      (by simpa [ValueSourced] using hsourced)

theorem move_preserves_inv {state state' : State} {view : View} {stride : Stride}
    {elements : Int} {next : Nat} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.move view stride elements next) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | move_ok havailable hmove =>
    have hsourced := inv_pointerAvailable_sourced hinv havailable
    have hchild := viewSourced_of_identity (moveResult_identity hmove) hsourced
    exact values_prepend_preserves_inv hinv (by simpa [ValueSourced] using hchild)

theorem derive_preserves_inv {state state' : State} {view : View} {how : Derivation}
    {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.derive view how) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | derive_ok havailable hderive =>
    have hsourced := inv_pointerAvailable_sourced hinv havailable
    have hchild := viewSourced_of_identity (applyDerivation_identity hderive) hsourced
    exact values_prepend_preserves_inv hinv (by simpa [ValueSourced] using hchild)

theorem accessOK_within_origin {state : State} {view : View}
    {offset byteCount : Nat} (h : accessOK state view offset byteCount) :
    Within { start := offset, extent := byteCount } view.origin.userRange :=
  within_trans (access_within_view h.2) (View.authorized view)

theorem cellValueSourced {state : State} {address : Nat} {cell : Cell}
    (hcity : CellValid state address cell) :
    ValueSourced state cell.content := by
  unfold CellValid at hcity
  exact hcity.2

theorem read_preserves_inv {state state' : State} {view : View} {offset byteCount : Nat}
    {expected : ReadKind} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | read_ok havail haccess hcell hwidth hkind hpositive =>
    rename_i cell
    have hvalid := hinv.storage (view.origin.base + offset) cell hcell
    exact values_prepend_preserves_inv hinv hvalid.2

theorem storageAt_preserves_inv {state : State} {address : Nat} {cell : Cell}
    (hinv : Inv state) (hvalid : CellValid state address cell) :
    Inv { state with storage := setStorageAt state.storage address cell } := by
  refine { hinv with storage := ?_ }
  intro other otherCell hcell
  rcases setStorageAt_eq_some_cases hcell with
    ⟨_, hself, hcellEq⟩ | ⟨_, old, hstore, _, hcellEq⟩ | ⟨_, hcellOld⟩
  · have hother : other = address := hself
    subst other
    have hcellIs : otherCell = cell := hcellEq
    subst otherCell
    exact cellValid_mono_objects (by intro object hmem; exact hmem) hvalid
  · have hcellIs : otherCell = old := hcellEq
    subst otherCell
    exact cellValid_mono_objects (by intro object hmem; exact hmem)
      (hinv.storage other old hstore)
  · exact cellValid_mono_objects (by intro object hmem; exact hmem)
      (hinv.storage other otherCell hcellOld)

theorem write_preserves_inv {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    rcases inv_pointerAvailable_sourced hinv havail with ⟨owner, hownerMem, hownerIdent⟩
    have horigin : owner.origin = view.origin := by
      have h := congrArg ObjectId.origin hownerIdent
      simpa [Object.identity, View.identity] using h
    have hstop : offset + byteCount ≤ view.origin.requested := by
      have h := (accessOK_within_origin haccess).2
      simpa [Within, ByteRange.stop, Origin.userRange] using h
    have hcellWithin : CellWithinObject state (view.origin.base + offset)
        { owner := view.identity, content := value } := by
      refine ⟨owner, hownerMem, hownerIdent, ?_, ?_⟩
      · have hle : owner.origin.base ≤ owner.origin.base + offset :=
          Nat.le_add_right owner.origin.base offset
        simp [horigin]
      · rw [horigin]
        change view.origin.base + offset + value.width ≤
          view.origin.base + view.origin.requested
        rw [hwidth]
        omega
    have hcellValid : CellValid state (view.origin.base + offset)
        { owner := view.identity, content := value } :=
      ⟨hcellWithin, inv_valueAvailable_sourced hinv hvalue⟩
    exact storageAt_preserves_inv hinv hcellValid

theorem read_preserves_locks {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    state'.locks = state.locks := by
  cases hstep
  rfl

theorem read_preserves_storage {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    state'.storage = state.storage := by
  cases hstep
  rfl

theorem read_preserves_objects {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    state'.objects = state.objects ∧ state'.activeObjects = state.activeObjects ∧
      state'.frames = state.frames ∧ state'.storage = state.storage := by
  cases hstep
  exact ⟨rfl, rfl, rfl, rfl⟩

theorem write_preserves_locks {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    state'.locks = state.locks := by
  cases hstep
  rfl

theorem read_live_iff {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect))
    (token : Token) :
    live state'.locks token ↔ live state.locks token := by
  rw [read_preserves_locks hstep]

theorem write_live_iff {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect))
    (token : Token) :
    live state'.locks token ↔ live state.locks token := by
  rw [write_preserves_locks hstep]

theorem release_preserves_storage {state state' : State} {view : View}
    {effect : Effect}
    (hstep : Step state (.release view) (.ok state' effect)) :
    state'.storage = state.storage := by
  cases hstep
  rfl

theorem write_stores_cell {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    state'.storage (view.origin.base + offset) =
      some { owner := view.identity, content := value } := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    have hwidthNe : value.width ≠ 0 := by omega
    dsimp only
    exact setStorageAt_self hwidthNe

theorem write_storage_other {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect))
    {address : Nat} (hne : address ≠ view.origin.base + offset)
    (hdisjoint : ∀ old, state.storage address = some old →
      ByteRange.disjoint ⟨address, old.content.width⟩
        ⟨view.origin.base + offset, byteCount⟩) :
    state'.storage address = state.storage address := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    by_cases hnone : state.storage address = none
    · dsimp only
      rw [setStorageAt_other_none hne hnone]
      exact hnone.symm
    · have hsomeEx : ∃ old, state.storage address = some old := by
        cases hst : state.storage address with
        | none => exact (hnone hst).elim
        | some old => exact ⟨old, rfl⟩
      rcases hsomeEx with ⟨old, hstore⟩
      have hdisjOld := hdisjoint old hstore
      have hdisjValue : ByteRange.disjoint ⟨address, old.content.width⟩
          ⟨view.origin.base + offset, value.width⟩ := by
        simpa [hwidth] using hdisjOld
      dsimp only
      rw [setStorageAt_other_some_disjoint hne hstore hdisjValue]
      exact hstore.symm

theorem write_preserves_objects {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    state'.objects = state.objects ∧ state'.activeObjects = state.activeObjects ∧
      state'.frames = state.frames ∧ state'.values = state.values := by
  cases hstep
  exact ⟨rfl, rfl, rfl, rfl⟩

theorem write_ok_written_authorized {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    ∃ owner ∈ state.objects,
      owner.identity = view.identity ∧
      owner.origin.base ≤ view.origin.base + offset ∧
      view.origin.base + offset + byteCount ≤
        owner.origin.base + owner.origin.requested := by
  have hinv' := write_preserves_inv hinv hstep
  have hwidth := write_ok_width hstep
  have hcell := write_stores_cell hstep
  have hstor := hinv'.storage
  have hvalid := hstor (view.origin.base + offset)
    { owner := view.identity, content := value } hcell
  unfold CellValid CellWithinObject at hvalid
  rcases hvalid with ⟨⟨owner, hmem, howner, hlo, hhi⟩, _⟩
  have hmem' : owner ∈ state.objects := by
    cases hstep
    exact hmem
  refine ⟨owner, hmem', howner, ?_, ?_⟩
  · cases hstep
    exact hlo
  · cases hstep
    rw [hwidth] at hhi
    exact hhi

theorem write_ok_strict_region {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    ∃ owner ∈ state.objects,
      owner.identity = view.identity ∧ 0 < byteCount ∧
      owner.origin.base ≤ view.origin.base + offset ∧
      view.origin.base + offset + byteCount ≤
        owner.origin.base + owner.origin.requested := by
  have hrange := write_ok_written_authorized hinv hstep
  have hpositive := write_ok_positive_width hstep
  rcases hrange with ⟨owner, hmem, hident, hlo, hhi⟩
  exact ⟨owner, hmem, hident, hpositive, hlo, hhi⟩

theorem read_after_write_succeeds {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hwrite : Step state (.write view offset byteCount value) (.ok state' effect))
    (havailable : pointerAvailable state' view)
    (haccess : accessOK state' view offset byteCount) :
    ∃ state'' effect',
      Step state' (.read view offset byteCount value.readKind) (.ok state'' effect') ∧
        effect' = Effect.read view offset byteCount value := by
  have hwidth := write_ok_width hwrite
  have hpositive := write_ok_positive_width hwrite
  let cell : Cell := { owner := view.identity, content := value }
  have hstored : state'.storage (view.origin.base + offset) = some cell :=
    write_stores_cell hwrite
  refine ⟨_, _, Step.read_ok (cell := cell) havailable haccess hstored ?_ ?_ hpositive, ?_⟩
  · exact hwidth
  · rfl
  · rfl

theorem pointer_write_read_source {state state' : State} {view : View}
    {offset byteCount : Nat} {stored : View} {effect : Effect}
    (hinv : Inv state)
    (hwrite : Step state (.write view offset byteCount (.pointer stored)) (.ok state' effect))
    (havailable : pointerAvailable state' view)
    (haccess : accessOK state' view offset byteCount) :
    ViewSourced state stored ∧
      ∃ state'' effect',
        Step state' (.read view offset byteCount (Value.pointer stored).readKind)
            (.ok state'' effect') ∧
          effect' = Effect.read view offset byteCount (.pointer stored) := by
  constructor
  · cases hwrite with
    | write_ok havail hvalue hwidth hpositive haccess =>
      have hp : pointerAvailable state stored := by
        simpa [valueAvailable] using hvalue
      exact inv_pointerAvailable_sourced hinv hp
  · exact read_after_write_succeeds hwrite havailable haccess

theorem stale_view_ops_fail {state : State} {view : View}
    (_havailable : pointerAvailable state view) (hnotlive : ¬ live state.locks view.token) :
    (∀ offset byteCount : Nat, ∀ expected : ReadKind,
        Step state (.read view offset byteCount expected) (.terminated "read")) ∧
      (∀ offset byteCount : Nat, ∀ value : Value,
        Step state (.write view offset byteCount value) (.terminated "write")) ∧
      Step state (.release view) (.terminated "release") := by
  constructor
  · intro offset byteCount expected
    apply Step.read_fail
    intro h
    rcases h with ⟨_, haccess, _, _⟩
    exact hnotlive haccess.1
  constructor
  · intro offset byteCount value
    apply Step.write_fail
    intro h
    rcases h with ⟨_, _, _, _, haccess⟩
    exact hnotlive haccess.1
  · apply Step.release_fail
    intro h
    rcases h with ⟨_, token, heap', _, hdelete, _⟩
    exact hnotlive (deleteOK_live hdelete)

theorem release_then_read_keeps_old_invalid {state state1 state2 : State}
    {oldView readView : View} {offset byteCount : Nat} {expected : ReadKind}
    {effect1 effect2 : Effect}
    (hrelease : Step state (.release oldView) (.ok state1 effect1))
    (hread : Step state1 (.read readView offset byteCount expected) (.ok state2 effect2)) :
    ¬ live state2.locks oldView.token := by
  have hlocks := read_preserves_locks hread
  rw [hlocks]
  exact release_kills_view hrelease

theorem release_then_write_keeps_old_invalid {state state1 state2 : State}
    {oldView writeView : View} {offset byteCount : Nat} {value : Value}
    {effect1 effect2 : Effect}
    (hrelease : Step state (.release oldView) (.ok state1 effect1))
    (hwrite : Step state1 (.write writeView offset byteCount value) (.ok state2 effect2)) :
    ¬ live state2.locks oldView.token := by
  have hlocks := write_preserves_locks hwrite
  rw [hlocks]
  exact release_kills_view hrelease

theorem preserve {state state' : State} {op : Op} {effect : Effect}
    (hinv : Inv state) (hstep : Step state op (.ok state' effect)) : Inv state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    exact allocHeap_preserves_inv hinv (Step.allocHeap_ok hfit hfresh hissue)
  | allocStack_ok hfit hfresh hframes hlock =>
    exact allocStack_preserves_inv hinv (Step.allocStack_ok hfit hfresh hframes hlock)
  | release_ok havail htoken hdelete hrelease =>
    exact release_preserves_inv hinv (Step.release_ok havail htoken hdelete hrelease)
  | enterFrame_ok =>
    exact enterFrame_preserves_inv hinv Step.enterFrame_ok
  | acquireFrame_ok hframes hacquire =>
    exact acquireFrame_preserves_inv hinv (Step.acquireFrame_ok hframes hacquire)
  | exitFrame_ok hframes hexit =>
    exact exitFrame_preserves_inv hinv (Step.exitFrame_ok hframes hexit)
  | copy_ok havail0 =>
    exact copy_preserves_inv hinv (Step.copy_ok havail0)
  | move_ok havail0 hmove =>
    exact move_preserves_inv hinv (Step.move_ok havail0 hmove)
  | derive_ok havail0 hderive =>
    exact derive_preserves_inv hinv (Step.derive_ok havail0 hderive)
  | read_ok havail0 haccess hcell hwidth hkind hpositive =>
    exact read_preserves_inv hinv
      (Step.read_ok havail0 haccess hcell hwidth hkind hpositive)
  | write_ok havail0 hvalue0 hwidth0 hpositive0 haccess0 =>
    exact write_preserves_inv hinv
      (Step.write_ok havail0 hvalue0 hwidth0 hpositive0 haccess0)

private theorem storageWellFormed_preserves_step {state state' : State} {op : Op} {effect : Effect}
    (h : StorageWellFormed state) (hstep : Step state op (.ok state' effect)) :
    StorageWellFormed state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
      exact ⟨storagePositive_clearRange h.1 rfl, storageCellsDisjoint_clearRange h.2 rfl⟩
  | allocStack_ok hfit hfresh hframes hlock =>
      exact ⟨storagePositive_clearRange h.1 rfl, storageCellsDisjoint_clearRange h.2 rfl⟩
  | release_ok havail htoken hdelete hrelease =>
      exact storageWellFormed_of_storage_eq h rfl
  | enterFrame_ok =>
      exact storageWellFormed_of_storage_eq h rfl
  | acquireFrame_ok hframes hacquire =>
      exact storageWellFormed_of_storage_eq h rfl
  | exitFrame_ok hframes hexit =>
      exact storageWellFormed_of_storage_eq h rfl
  | copy_ok havail =>
      exact storageWellFormed_of_storage_eq h rfl
  | move_ok havail hmove =>
      exact storageWellFormed_of_storage_eq h rfl
  | derive_ok havail hderive =>
      exact storageWellFormed_of_storage_eq h rfl
  | read_ok havail haccess hcell hwidth hkind hpositive =>
      exact storageWellFormed_of_storage_eq h rfl
  | write_ok havail hvalue hwidth hpositive haccess =>
      rename_i view offset byteCount value
      have hnew : 0 < value.width := by omega
      let cell : Cell := { owner := view.identity, content := value }
      exact ⟨storagePositive_setStorageAt (cell := cell) h.1 hnew rfl,
        storageCellsDisjoint_setStorageAt (cell := cell) h.2 hnew rfl⟩

theorem reachable_inv {state : State} (hreach : Reachable state) : Inv state := by
  induction hreach with
  | initial => exact initial_inv
  | ok hreach hstep ih => exact preserve ih hstep

private theorem reachable_storageWellFormed {state : State} (hreach : Reachable state) :
    StorageWellFormed state := by
  induction hreach with
  | initial => exact initial_storageWellFormed
  | ok hreach hstep ih => exact storageWellFormed_preserves_step ih hstep

theorem issue_not_live_of_strict {heap heap' : HeapLocks} {slot : Slot}
    {issued token : HeapToken}
    (hissue : issue heap slot = some (heap', issued))
    (hstrict : token.key.val < (heap token.slot).key.val) :
    ¬ heapLive heap' token := by
  intro hlive
  unfold heapLive at hlive
  obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
  by_cases hs : token.slot = slot
  · have hstrict' : token.key.val < key.val := by
      have h := hstrict
      rw [hs, hfree] at h
      exact h
    have hlive' : issued.key = token.key := by
      have h := hlive
      rw [hheap', hs] at h
      simpa [setSlot, SlotState.key] using h
    have hkeyVal : issued.key.val = token.key.val := by rw [hlive']
    have hlt := advance_increases hadv
    omega
  · have h := hlive
    rw [hheap', setSlot, ite_eq_right hs] at h
    have hval : (heap token.slot).key.val = token.key.val := by
      rw [h]
    omega

theorem release_not_live_of_strict {heap heap' : HeapLocks} {released token : HeapToken}
    (hrelease : release heap released = some heap')
    (hstrict : token.key.val < (heap token.slot).key.val) :
    ¬ heapLive heap' token := by
  intro hlive
  unfold heapLive at hlive
  rcases release_result hrelease with ⟨hslotKey, next, hadv, hheap'⟩
  by_cases hs : token.slot = released.slot
  · have hstrict' : token.key.val < released.key.val := by
      have h := hstrict
      rw [hs, hslotKey] at h
      exact h
    have hlive' : next = token.key := by
      have h := hlive
      rw [hheap', hs] at h
      simpa [setSlot, SlotState.key] using h
    have hkeyVal : next.val = token.key.val := by rw [hlive']
    have hslotVal : (heap released.slot).key.val = released.key.val :=
      congrArg (fun key : Key => key.val) hslotKey
    have hlt := advance_increases hadv
    omega
  · have h := hlive
    rw [hheap', setSlot, ite_eq_right hs] at h
    have hval : (heap token.slot).key.val = token.key.val := by
      rw [h]
    omega

/-- Inactive historical objects have dead credentials. -/
def InactiveNotLive (state : State) : Prop :=
  ∀ object ∈ state.objects, object ∉ state.activeObjects →
    ¬ live state.locks object.token

theorem initial_inactiveNotLive : InactiveNotLive initialState := by
  intro object hmem hnot
  simp [initialState] at hmem
  cases hmem
  exact (hnot (by simp [initialState])).elim

theorem inactiveNotLive_add_active {state : State} {object : Object}
    (h : InactiveNotLive state) :
    InactiveNotLive { state with
      objects := object :: state.objects
      activeObjects := object :: state.activeObjects } := by
  intro target hmem hnot hlive
  rw [List.mem_cons] at hmem
  rcases hmem with rfl | hmem
  · exact hnot List.mem_cons_self
  · have hnotOld : target ∉ state.activeObjects :=
      fun ha => hnot (List.mem_cons.mpr (Or.inr ha))
    exact h target hmem hnotOld hlive

theorem inactiveNotLive_of_eq {state state' : State}
    (h : InactiveNotLive state)
    (hobjects : state'.objects = state.objects)
    (hactive : state'.activeObjects = state.activeObjects)
    (hlive : ∀ token, live state'.locks token ↔ live state.locks token) :
    InactiveNotLive state' := by
  intro object hmem hnot hliveObject
  rw [hobjects] at hmem
  rw [hactive] at hnot
  exact h object hmem hnot ((hlive object.token).mp hliveObject)

theorem inactiveNotLive_preserves_step {state state' : State} {op : Op} {effect : Effect}
    (hinv : Inv state) (hcomp : InactiveNotLive state)
    (hstep : Step state op (.ok state' effect)) : InactiveNotLive state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    rename_i heap' issued
    intro object hmem hnot hlive
    rcases List.mem_cons.mp hmem with rfl | hmemOld
    · exact hnot (List.mem_cons.mpr (Or.inl rfl))
    · have hnotOld : object ∉ state.activeObjects :=
        fun ha => hnot (List.mem_cons.mpr (Or.inr ha))
      cases htok : object.token with
      | heap token =>
        exact issue_not_live_of_strict hissue
          (hinv.inactiveHeapKeys object hmemOld token htok hnotOld)
          (by simpa [live, htok] using hlive)
      | frame token =>
        exact hcomp object hmemOld hnotOld
          (by simpa [live, frameLive, htok] using hlive)
      | static slot key =>
        exact hcomp object hmemOld hnotOld
          (by simpa [live, staticKey, htok] using hlive)
  | allocStack_ok hfit hfresh hframes hlock =>
    exact inactiveNotLive_add_active hcomp
  | release_ok havail htoken hdelete hrelease =>
    rename_i view token heap'
    intro object hmem hnot hlive
    by_cases hOldActive : object ∈ state.activeObjects
    · have hident : object.identity = view.identity := by
        by_cases hne : object.identity = view.identity
        · exact hne
        · exact (hnot (mem_removeActiveObject_iff.mpr ⟨hOldActive, hne⟩)).elim
      rcases release_view_active hinv havail hdelete with
        ⟨target, hTargetActive, hTargetIdent, hTargetTok⟩
      have hObj : object = target := hinv.identities object target hmem
        (hinv.activeRecorded.1 target hTargetActive)
        (hident.trans hTargetIdent.symm)
      have htargetToken : object.token = .heap token := by
        rw [hObj, hTargetTok, htoken]
      rw [htargetToken] at hlive
      exact release_old_not_live hrelease (by simpa [live] using hlive)
    · cases htok : object.token with
      | heap token =>
        exact release_not_live_of_strict hrelease
          (hinv.inactiveHeapKeys object hmem token htok hOldActive)
          (by simpa [live, htok] using hlive)
      | frame token =>
        exact hcomp object hmem hOldActive
          (by simpa [live, frameLive, htok] using hlive)
      | static slot key =>
        exact hcomp object hmem hOldActive
          (by simpa [live, staticKey, htok] using hlive)
  | enterFrame_ok =>
    exact inactiveNotLive_of_eq hcomp rfl rfl (fun token => by
      cases token <;> simp [live, frameLive, enterFrame])
  | acquireFrame_ok hframes hacquire =>
    rename_i frame rest locks' token
    intro object hmem hnot
    rcases acquireFrame_result hacquire with
      ⟨existing, stackTail, hlock, htoken, hlocks⟩ |
      ⟨stackTail, next, hlock, hdepth, hadv, hdepthEq, hkeyEq, hheapEq,
       hfslotsEq, hstackEq, hfdepthEq, hfcounterEq⟩
    · subst token; subst locks'
      exact hcomp object hmem hnot
    · have hold := hcomp object hmem hnot
      cases htok : object.token with
      | heap ht =>
        intro hlive
        exact hold (by simpa [live, heapLive, hheapEq, htok] using hlive)
      | static s k =>
        intro hlive
        exact hold (by simpa [live, staticKey, htok] using hlive)
      | frame ft =>
        intro hlive
        by_cases hd : ft.depth = token.depth
        · exfalso
          unfold live frameLive at hlive
          have hkeyEq' : next = ft.key := by
            have h := hlive.2
            rw [hfslotsEq, setFrameSlot, ite_eq_left hd] at h
            cases h
            rfl
          have hbound := hinv.frameHistory object hmem ft htok
          have hlt := advance_increases hadv
          have hval : next.val = ft.key.val := by rw [hkeyEq']
          omega
        · have hold' : ¬ live state.locks (Token.frame ft) := by
            simpa [htok] using hold
          apply hold'
          unfold live frameLive at hlive ⊢
          refine ⟨hlive.1, ?_⟩
          have hs := hlive.2
          rw [hfslotsEq, setFrameSlot, ite_eq_right hd] at hs
          exact hs
  | exitFrame_ok hframes hexit =>
    rename_i frame rest locks' popped
    rcases exitFrame_result hexit with
      ⟨restStack, hlock, hpopped, hlocks⟩ |
      ⟨poppedToken, restStack, hlock, hpopped, hheapEq, hstackEq,
       hfdepthEq, hfslotsEq, hfcounterEq⟩
    · subst popped; subst locks'
      have hfmHead := hinv.framesMatch
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, _⟩
      have hactiveEq : removeActiveObjects state.activeObjects frame.objects =
          state.activeObjects := by simp [removeActiveObjects, hframeEmpty]
      refine inactiveNotLive_of_eq hcomp rfl hactiveEq ?_
      intro token
      cases token <;> simp [live, frameLive]
    · subst popped
      intro object hmem hnot
      have hfmHead := hinv.framesMatch
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_some_tail hfmHead with ⟨htailMatch, hframeTokens⟩
      by_cases hOldActive : object ∈ state.activeObjects
      · have hwitness : ∃ item ∈ frame.objects, item.identity = object.identity := by
          by_cases hw : ∃ item ∈ frame.objects, item.identity = object.identity
          · exact hw
          · exfalso
            apply hnot
            rw [mem_removeActiveObjects_iff]
            exact ⟨hOldActive, fun item hitem heq => hw ⟨item, hitem, heq⟩⟩
        rcases hwitness with ⟨item, hitem, hidentEq⟩
        have hframeMem : frame ∈ state.frames := by
          rw [hframes]; exact List.mem_cons_self
        have hObjEq : item = object := hinv.identities item object
          (hinv.frameObjects frame hframeMem item hitem) hmem hidentEq
        have htokenEq : object.token = .frame poppedToken := by
          rw [← hObjEq]; exact hframeTokens item hitem
        intro hlive
        rw [htokenEq] at hlive
        unfold live frameLive at hlive
        have hslot := hlive.2
        rw [hfslotsEq, setFrameSlot, ite_eq_left rfl] at hslot
        cases hslot
      · have hold := hcomp object hmem hOldActive
        intro hlive
        cases htok : object.token with
        | heap ht =>
          rw [htok] at hlive
          exact hold (by simpa [live, heapLive, hheapEq, htok] using hlive)
        | static s k =>
          rw [htok] at hlive
          exact hold (by simpa [live, staticKey, htok] using hlive)
        | frame ft =>
          rw [htok] at hlive
          by_cases hd : ft.depth = poppedToken.depth
          · exfalso
            unfold live frameLive at hlive
            have hslot := hlive.2
            rw [hfslotsEq, setFrameSlot, ite_eq_left hd] at hslot
            cases hslot
          · have hold' : ¬ live state.locks (Token.frame ft) := by
              simpa [htok] using hold
            apply hold'
            unfold live frameLive at hlive ⊢
            refine ⟨hlive.1, ?_⟩
            have hs := hlive.2
            rw [hfslotsEq, setFrameSlot, ite_eq_right hd] at hs
            exact hs
  | _ => simpa [InactiveNotLive] using hcomp

theorem reachable_inactiveNotLive {state : State} (hreach : Reachable state) :
    InactiveNotLive state := by
  induction hreach with
  | initial => exact initial_inactiveNotLive
  | ok hreach hstep ih => exact inactiveNotLive_preserves_step (reachable_inv hreach) ih hstep

theorem live_iff_active {state : State} (hreach : Reachable state)
    {object : Object} (hmem : object ∈ state.objects) :
    live state.locks object.token ↔ object ∈ state.activeObjects := by
  constructor
  · intro hlive
    by_cases hactive : object ∈ state.activeObjects
    · exact hactive
    · exact (reachable_inactiveNotLive hreach object hmem hactive hlive).elim
  · intro hactive
    exact ((reachable_inv hreach).activeLive object hactive).1

theorem failed_step_no_effect {state : State} {op : Op} {code : String}
    (_hstep : Step state op (.terminated code)) :
    (Outcome.terminated code).effect? = none ∧
      (Outcome.terminated code).nextState? = none :=
  ⟨terminated_has_no_effect code, terminated_has_no_next_state code⟩

end YianSafety
