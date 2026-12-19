import YianSafety.Semantics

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
def Inv (state : State) : Prop :=
  ObjectIdentitiesUnique state.objects ∧
  ValuesSourced state ∧
  StorageTyped state ∧
  FrameStackInv state.locks ∧
  FrameKeysBound state.locks ∧
  FramesMatch state.frames state.locks.frameStack ∧
  ActiveRecorded state ∧
  ActiveObjectsLive state ∧
  ActiveObjectsDisjoint state ∧
  ActiveStackInFrame state ∧
  ActiveStackDepthBound state ∧
  ActiveHeapTokensUnique state ∧
  FrameTokenObjectsActive state ∧
  HeapHistoryBound state ∧
  FrameHistoryBound state ∧
  FrameObjectsRecorded state ∧
  HeapInactiveKeysStrict state

theorem initial_inv : Inv initialState := by
  refine ⟨?_, ?_, ?_, initialLocks_stackInv, initialLocks_keysBound, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro o1 o2 h1 h2 hid
    simp [initialState] at h1 h2
    cases h1
    cases h2
    rfl
  · intro value hmem
    simp [initialState] at hmem
  · intro address cell hcell
    simp [initialState, emptyStorage] at hcell
  · simp [initialState, initialLocks, FramesMatch]
  · constructor
    · intro object hmem
      simp [initialState] at hmem
      cases hmem
      simp [initialState]
    · simp [initialState, List.nodup_cons]
  · intro object hmem
    simp [initialState] at hmem
    cases hmem
    unfold ObjectActive live staticObject staticKey
    exact ⟨rfl, trivial⟩
  · intro o1 o2 h1 h2 hne
    simp [initialState] at h1 h2
    cases h1
    cases h2
    exact (hne rfl).elim
  · intro object hmem token htok
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htok
  · intro object hmem token htok
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htok
  · constructor
    · intro o1 o2 h1 h2 hk1 hk2 _htok
      simp [initialState] at h1 h2
      cases h1
      cases h2
      simp [staticObject] at hk1
    · intro o1 o2 h1 h2 hk1 hk2 _htok
      simp [initialState] at h1 h2
      cases h1
      cases h2
      rcases hk1 with ⟨token, htoken⟩
      simp [staticObject] at htoken
  · intro object hmem token htok hstack
    simp [initialState, initialLocks] at hstack
  · intro object hmem token htok
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htok
  · intro object hmem token htok
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htok
  · intro frame hmem
    simp [initialState] at hmem
  · intro object hmem token htok
    simp [initialState] at hmem
    cases hmem
    simp [staticObject] at htok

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

theorem cellValid_mono_objects {state state' : State} {address : Nat} {cell : Cell}
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    (h : CellValid state address cell) : CellValid state' address cell := by
  unfold CellValid at h ⊢
  rcases h with ⟨⟨object, hmem, howner, hlo, hhi⟩, hsource⟩
  constructor
  · exact ⟨object, hobjects object hmem, howner, hlo, hhi⟩
  · cases hcontent : cell.content with
    | scalar width bits =>
      simp [TypedValueSourced]
    | pointer view =>
      rw [hcontent] at hsource
      unfold TypedValueSourced at hsource
      exact viewSourced_mono hobjects hsource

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
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | enterFrame_ok =>
    refine ⟨hid, hval, hstor, enterFrame_stackInv hfs, enterFrame_keysBound hfkb,
      ?_, hactrec, ?_, hactdisj, ?_, hactdepth, hhtuniq, ?_, hhb, hfb, ?_, ?_⟩
    · simpa [enterFrame, FramesMatch] using hfm
    · intro object hmem
      exact objectActive_of_heap_slots (hactlive object hmem) rfl rfl
    · intro object hmem token htoken
      rcases hastack object hmem token htoken with ⟨frame0, hf0mem, hobjmem⟩
      exact ⟨frame0, by simp [hf0mem], hobjmem⟩
    · intro object hmem token htok hstack
      exact hftobj object hmem token htok (by simpa [enterFrame] using hstack)
    · intro frame hmem object hobj
      rcases List.mem_cons.mp hmem with rfl | hmemOld
      · simp at hobj
      · exact hfor frame hmemOld object hobj
    · exact hkeys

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
  have hinv0 := hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | acquireFrame_ok hframes hacquire =>
    rename_i frame rest locks' token
    rcases acquireFrame_result hacquire with
      ⟨existing, stackTail, hlock, htoken, hlocks⟩ |
      ⟨stackTail, next, hlock, hdepth, hadv, hdepthEq, hkeyEq, hheapEq,
       hfslotsEq, hstackEq, hfdepthEq, hfcounterEq⟩
    · subst token
      subst locks'
      simpa using hinv0
    · have hfmHead := hfm
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, htailMatch⟩
      have hhb' : HeapHistoryBound { state with locks := locks' } := by
        intro object hmem heapToken htoken
        simpa [hheapEq] using hhb object hmem heapToken htoken
      refine ⟨hid, hval, hstor, acquireFrame_stackInv hfs hacquire,
        acquireFrame_keysBound hfkb hacquire, ?_, hactrec, ?_, hactdisj, hastack,
        ?_, hhtuniq, ?_, hhb', ?_, hfor, ?_⟩
      · rw [hframes, hstackEq]
        simp only [FramesMatch]
        constructor
        · intro object hobj
          rw [hframeEmpty] at hobj
          simp at hobj
        · exact htailMatch
      · intro object hmem
        exact objectActive_acquire_new (hactlive object hmem)
          (hactdepth object hmem) hheapEq hdepthEq hfslotsEq
      · intro object hmem frameToken htoken
        have hlt := hactdepth object hmem frameToken htoken
        rw [hfdepthEq]
        omega
      · intro object hmem frameToken htoken hstack
        rw [hstackEq] at hstack
        rcases List.mem_cons.mp hstack with heq | htailMember
        · have htokenEq : frameToken = token := Option.some.inj heq
          have hbound := hfb object hmem frameToken htoken
          rw [htokenEq, hkeyEq] at hbound
          have hlt := advance_increases hadv
          omega
        · have hmemOld : some frameToken ∈ state.locks.frameStack := by
            rw [hlock]
            exact List.mem_cons.mpr (Or.inr htailMember)
          exact hftobj object hmem frameToken htoken hmemOld
      · intro object hmem frameToken htoken
        have hbound := hfb object hmem frameToken htoken
        rw [hfcounterEq]
        have hlt := advance_increases hadv
        omega
      · simpa [HeapInactiveKeysStrict, hheapEq] using hkeys

theorem allocHeap_preserves_inv {state state' : State} {slot : Slot} {origin : Origin}
    {effect : Effect} (hinv : Inv state)
    (hstep : Step state (.allocHeap slot origin) (.ok state' effect)) :
    Inv state' := by
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    rename_i heap' issued
    refine ⟨?_, ?_, ?_, hfs, hfkb, hfm, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    · intro o1 o2 h1 h2 hidEq
      rw [List.mem_cons] at h1 h2
      rcases h1 with rfl | h1
      · rcases h2 with rfl | h2
        · rfl
        · exact (new_heap_identity_distinct hissue hhb h2 hidEq).elim
      · rcases h2 with rfl | h2
        · exact (new_heap_identity_distinct hissue hhb h1 hidEq.symm).elim
        · exact hid o1 o2 h1 h2 hidEq
    · intro value hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact ⟨initialHeapObject origin issued, by simp,
          by simp [initialHeapView, initialView, initialHeapObject, Object.identity,
            View.identity, View.origin, View.token]⟩
      · have hs := hval value hmem
        cases value with
        | scalar bits => trivial
        | pointer view =>
          rcases (by simpa [ValueSourced] using hs : ViewSourced state view) with
            ⟨object, hobj, hident⟩
          exact ⟨object, by simp [hobj], hident⟩
    · intro address cell hcell
      by_cases hinside : origin.base ≤ address ∧ address < origin.base + origin.requested
      · simp [clearStorageRange, hinside] at hcell
      · simp only [clearStorageRange, hinside, ite_false] at hcell
        exact cellValid_mono_objects (by intro object hmem; simp [hmem])
          (hstor address cell hcell)
    · constructor
      · intro object hmem
        rw [List.mem_cons] at hmem
        rcases hmem with rfl | hmem
        · simp
        · have hobj := hactrec.1 object hmem
          simp [hobj]
      · rw [List.nodup_cons]
        constructor
        · intro hmem
          have hobj := hactrec.1 (initialHeapObject origin issued) hmem
          exact (new_heap_identity_distinct hissue hhb hobj) rfl
        · exact hactrec.2
    · intro object hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact new_heap_object_live hissue
      · exact issue_preserves_objectActive hissue (hactlive object hmem)
    · intro o1 o2 h1 h2 hne
      rw [List.mem_cons] at h1 h2
      rcases h1 with rfl | h1
      · rcases h2 with rfl | h2
        · exact (hne rfl).elim
        · exact (hfresh o2 h2).2
      · rcases h2 with rfl | h2
        · exact originsDisjoint_symm (hfresh o1 h1).2
        · exact hactdisj o1 o2 h1 h2 hne
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htoken
      · rcases hastack object hmem frameToken htoken with ⟨frame0, hf0mem, hobjmem⟩
        exact ⟨frame0, by simp [hf0mem], hobjmem⟩
    · intro object hmem token htok
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htok
      · exact hactdepth object hmem token htok
    · constructor
      · intro o1 o2 h1 h2 hk1 hk2 htok
        rw [List.mem_cons] at h1 h2
        rcases h1 with rfl | h1
        · rcases h2 with rfl | h2
          · rfl
          · exfalso
            exact new_heap_not_same_token_active hissue hactlive h2
              (by simpa [initialHeapObject] using htok.symm)
        · rcases h2 with rfl | h2
          · exfalso
            exact new_heap_not_same_token_active hissue hactlive h1
              (by simpa [initialHeapObject] using htok)
          · exact hhtuniq.1 o1 o2 h1 h2 hk1 hk2 htok
      · intro o1 o2 h1 h2 hk1 hk2 htok
        rw [List.mem_cons] at h1 h2
        rcases h1 with rfl | h1
        · rcases h2 with rfl | h2
          · rfl
          · exfalso
            exact new_heap_not_same_token_active hissue hactlive h2
              (by rw [← htok]; rfl)
        · rcases h2 with rfl | h2
          · exfalso
            exact new_heap_not_same_token_active hissue hactlive h1
              (by rw [htok]; rfl)
          · exact hhtuniq.2 o1 o2 h1 h2 hk1 hk2 htok
    · intro object hmem token htok hstack
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htok
      · have hobj := hftobj object hmem token htok hstack
        simp [hobj]
    · intro object hmem token htok
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htok
        subst token
        obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
        simp [SlotState.key, hheap', hslot, setSlot]
      · obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
        have hbound := hhb object hmem token htok
        by_cases hslotEq : token.slot = slot
        · have hboundKey : token.key.val ≤ key.val := by
            have h := hbound
            rw [hslotEq, hfree] at h
            exact h
          rw [hheap', hslotEq]
          have hnew : (setSlot state.locks.heap slot (.inUse issued.key) slot).key = issued.key := by
            simp [setSlot, SlotState.key]
          rw [hnew]
          exact Nat.le_trans hboundKey (Nat.le_of_lt (advance_increases hadv))
        · simpa [hheap', setSlot, hslotEq] using hbound
    · intro object hmem token htok
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialHeapObject] at htok
      · exact hfb object hmem token htok
    · intro frame hmem object hobj
      have hobjOld := hfor frame hmem object hobj
      simp [hobjOld]
    · intro object hmem token htoken hnotactive
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmemOld
      · exfalso
        exact hnotactive (List.mem_cons.mpr (Or.inl rfl))
      · have hnotOld : object ∉ state.activeObjects := by
          intro ha
          exact hnotactive (List.mem_cons.mpr (Or.inr ha))
        have hstrict := hkeys object hmemOld token htoken hnotOld
        obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
        by_cases hslotEq : token.slot = slot
        · have hkeyOld : (state.locks.heap token.slot).key = key := by
            rw [hslotEq, hfree]
            rfl
          have hstrictKey : token.key.val < key.val := by
            have hs := hstrict
            rw [hkeyOld] at hs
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
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | allocStack_ok hfit hfresh hframes hlock =>
    rename_i frame rest token stack
    refine ⟨?_, ?_, ?_, hfs, hfkb, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    · intro o1 o2 h1 h2 hidEq
      rw [List.mem_cons] at h1 h2
      rcases h1 with rfl | h1
      · rcases h2 with rfl | h2
        · rfl
        · exact (new_stack_identity_distinct hfresh hftobj hlock h2 hidEq).elim
      · rcases h2 with rfl | h2
        · exact (new_stack_identity_distinct hfresh hftobj hlock h1 hidEq.symm).elim
        · exact hid o1 o2 h1 h2 hidEq
    · intro value hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact ⟨initialStackObject origin token, by simp,
          by simp [initialStackView, initialView, initialStackObject, Object.identity,
            View.identity, View.origin, View.token]⟩
      · have hs := hval value hmem
        cases value with
        | scalar bits => trivial
        | pointer view =>
          rcases (by simpa [ValueSourced] using hs : ViewSourced state view) with
            ⟨object, hobj, hident⟩
          exact ⟨object, by simp [hobj], hident⟩
    · intro address cell hcell
      by_cases hinside : origin.base ≤ address ∧ address < origin.base + origin.requested
      · simp [clearStorageRange, hinside] at hcell
      · simp only [clearStorageRange, hinside, ite_false] at hcell
        exact cellValid_mono_objects (by intro object hmem; simp [hmem])
          (hstor address cell hcell)
    · rw [hframes] at hfm ⊢
      rw [hlock] at hfm ⊢
      simp only [addFrameObject, FramesMatch] at hfm ⊢
      constructor
      · intro object hmem
        rw [List.mem_cons] at hmem
        rcases hmem with rfl | hmem
        · exact ⟨token, rfl, rfl⟩
        · exact hfm.1 object hmem
      · exact hfm.2
    · constructor
      · intro object hmem
        rw [List.mem_cons] at hmem
        rcases hmem with rfl | hmem
        · simp
        · have hobj := hactrec.1 object hmem
          simp [hobj]
      · rw [List.nodup_cons]
        constructor
        · intro hmem
          have hobj := hactrec.1 (initialStackObject origin token) hmem
          exact (new_stack_identity_distinct hfresh hftobj hlock hobj) rfl
        · exact hactrec.2
    · intro object hmem
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · exact new_stack_object_live hfs hlock
      · exact hactlive object hmem
    · intro o1 o2 h1 h2 hne
      rw [List.mem_cons] at h1 h2
      rcases h1 with rfl | h1
      · rcases h2 with rfl | h2
        · exact (hne rfl).elim
        · exact (hfresh o2 h2).2
      · rcases h2 with rfl | h2
        · exact originsDisjoint_symm (hfresh o1 h1).2
        · exact hactdisj o1 o2 h1 h2 hne
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · refine ⟨{ frame with objects := initialStackObject origin token :: frame.objects },
          ?_, ?_⟩
        · rw [hframes]
          simp [addFrameObject]
        · simp
      · rcases hastack object hmem frameToken htoken with ⟨frame0, hf0mem, hobjmem⟩
        rw [hframes] at hf0mem
        rcases List.mem_cons.mp hf0mem with hEq | hrest
        · subst frame0
          refine ⟨{ frame with objects := initialStackObject origin token :: frame.objects },
            ?_, ?_⟩
          · rw [hframes]
            simp [addFrameObject]
          · simp [hobjmem]
        · refine ⟨frame0, ?_, hobjmem⟩
          rw [hframes]
          simp [addFrameObject, hrest]
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · have hmemStack : some token ∈ state.locks.frameStack := by
          rw [hlock]
          simp
        have hdepthLt := (frameStackValid_mem (by unfold FrameStackInv at hfs; exact hfs) hmemStack).2.2
        have hframeEq : frameToken = token := by
          have h := htoken
          simp [initialStackObject] at h
          exact h.symm
        rw [hframeEq]
        exact hdepthLt
      · exact hactdepth object hmem frameToken htoken
    · constructor
      · intro o1 o2 h1 h2 hk1 hk2 htok
        rw [List.mem_cons] at h1 h2
        rcases h1 with rfl | h1
        · simp [initialStackObject] at hk1
        · rcases h2 with rfl | h2
          · simp [initialStackObject] at hk2
          · exact hhtuniq.1 o1 o2 h1 h2 hk1 hk2 htok
      · intro o1 o2 h1 h2 hk1 hk2 htok
        rw [List.mem_cons] at h1 h2
        rcases h1 with rfl | h1
        · rcases hk1 with ⟨token, htoken⟩
          simp [initialStackObject] at htoken
        · rcases h2 with rfl | h2
          · rcases hk2 with ⟨token, htoken⟩
            simp [initialStackObject] at htoken
          · exact hhtuniq.2 o1 o2 h1 h2 hk1 hk2 htok
    · intro object hmem token htok hstack
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp
      · have hobj := hftobj object hmem token htok hstack
        simp [hobj]
    · intro object hmem token htok
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialStackObject] at htok
      · exact hhb object hmem token htok
    · intro object hmem frameToken htoken
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · have hmemFrame : some token ∈ state.locks.frameStack := by
          rw [hlock]
          simp
        have hle := frameToken_history_le hfs hfkb hmemFrame
        have hframeEq : frameToken = token := by
          have h := htoken
          simp [initialStackObject] at h
          exact h.symm
        rw [hframeEq]
        exact hle
      · exact hfb object hmem frameToken htoken
    · intro frame' hfmem object hobj
      rw [hframes] at hfmem
      change object ∈ initialStackObject origin token :: state.objects
      rcases List.mem_cons.mp hfmem with hEq | hrest
      · subst frame'
        simp only at hobj
        rcases List.mem_cons.mp hobj with rfl | hobjOld
        · exact List.mem_cons_self
        · have hobjMem := hfor frame (by rw [hframes]; simp) object hobjOld
          exact List.mem_cons.mpr (Or.inr hobjMem)
      · have hobjMem := hfor frame' (by rw [hframes]; simp [hrest]) object hobj
        exact List.mem_cons.mpr (Or.inr hobjMem)
    · intro object hmem token htoken hnotactive
      rw [List.mem_cons] at hmem
      rcases hmem with rfl | hmem
      · simp [initialStackObject] at htoken
      · have hnotOld : object ∉ state.activeObjects := by
          intro ha
          exact hnotactive (List.mem_cons.mpr (Or.inr ha))
        exact hkeys object hmem token htoken hnotOld

theorem exitFrame_preserves_inv {state state' : State} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state .exitFrame (.ok state' effect)) :
    Inv state' := by
  have hinv0 := hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | exitFrame_ok hframes hexit =>
    rename_i frame rest locks' popped
    rcases exitFrame_result hexit with
      ⟨restStack, hlock, hpopped, hlocks⟩ |
      ⟨poppedToken, restStack, hlock, hpopped, hheapEq, hstackEq,
       hfdepthEq, hfslotsEq, hfcounterEq⟩
    · subst popped
      subst locks'
      have hfmHead := hfm
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, htailMatch⟩
      have hactiveEq : removeActiveObjects state.activeObjects frame.objects =
          state.activeObjects := by
        simp [removeActiveObjects, hframeEmpty]
      refine ⟨hid, hval, hstor, exitFrame_stackInv hfs hexit,
        exitFrame_keysBound hfkb hexit, by simpa using htailMatch, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
      · constructor
        · intro object hmem
          have hmemActive : object ∈ state.activeObjects := by
            simpa [hactiveEq] using hmem
          exact hactrec.1 object hmemActive
        · simpa [hactiveEq] using hactrec.2
      · intro object hmem
        have hmemActive : object ∈ state.activeObjects := by
          simpa [hactiveEq] using hmem
        exact objectActive_of_heap_slots (hactlive object hmemActive) rfl rfl
      · intro o1 o2 h1 h2 hne
        have h1a : o1 ∈ state.activeObjects := by simpa [hactiveEq] using h1
        have h2a : o2 ∈ state.activeObjects := by simpa [hactiveEq] using h2
        exact hactdisj o1 o2 h1a h2a hne
      · intro object hmem frameToken htoken
        have hmemActive : object ∈ state.activeObjects := by
          simpa [hactiveEq] using hmem
        rcases hastack object hmemActive frameToken htoken with ⟨frame0, hf0mem, hobjmem⟩
        rw [hframes] at hf0mem
        rcases List.mem_cons.mp hf0mem with hEq | hrest
        · subst frame0
          rw [hframeEmpty] at hobjmem
          simp at hobjmem
        · exact ⟨frame0, hrest, hobjmem⟩
      · intro object hmem frameToken htoken
        have hmemActive : object ∈ state.activeObjects := by
          simpa [hactiveEq] using hmem
        exact hactdepth object hmemActive frameToken htoken
      · constructor
        · intro o1 o2 h1 h2 hk1 hk2 htok
          have h1a : o1 ∈ state.activeObjects := by simpa [hactiveEq] using h1
          have h2a : o2 ∈ state.activeObjects := by simpa [hactiveEq] using h2
          exact hhtuniq.1 o1 o2 h1a h2a hk1 hk2 htok
        · intro o1 o2 h1 h2 hk1 hk2 htok
          have h1a : o1 ∈ state.activeObjects := by simpa [hactiveEq] using h1
          have h2a : o2 ∈ state.activeObjects := by simpa [hactiveEq] using h2
          exact hhtuniq.2 o1 o2 h1a h2a hk1 hk2 htok
      · intro object hmem token htoken hstack
        have hmemOldStack : some token ∈ state.locks.frameStack := by
          rw [hlock]
          simpa using hstack
        have hOldActive := hftobj object hmem token htoken hmemOldStack
        simpa [hactiveEq] using hOldActive
      · intro object hmem heapToken htoken
        exact hhb object hmem heapToken htoken
      · intro object hmem frameToken htoken
        exact hfb object hmem frameToken htoken
      · intro frame' hmem object hobj
        have hmemOld : frame' ∈ state.frames := by
          rw [hframes]
          exact List.mem_cons.mpr (Or.inr hmem)
        exact hfor frame' hmemOld object hobj
      · intro object hmem token htoken hnotactive
        have hnotOld : object ∉ state.activeObjects := by
          intro ha
          apply hnotactive
          simpa [hactiveEq] using ha
        exact hkeys object hmem token htoken hnotOld
    · subst popped
      have hfmHead := hfm
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_some_tail hfmHead with ⟨htailMatch, hframeTokens⟩
      have hfs' : FrameStackInv locks' := exitFrame_stackInv hfs hexit
      have witnessRest : ∀ {object : Object} {frameToken : FrameToken},
          object ∈ removeActiveObjects state.activeObjects frame.objects →
          object.token = .frame frameToken →
          ∃ frame0 ∈ rest, object ∈ frame0.objects := by
        intro object frameToken hmem htoken
        rcases mem_removeActiveObjects_iff.mp hmem with ⟨hOldActive, hNotRemoved⟩
        rcases hastack object hOldActive frameToken htoken with ⟨frame0, hf0mem, hobjmem⟩
        rw [hframes] at hf0mem
        rcases List.mem_cons.mp hf0mem with hEq | hrest
        · subst frame0
          exact (hNotRemoved object hobjmem rfl).elim
        · exact ⟨frame0, hrest, hobjmem⟩
      refine ⟨hid, hval, hstor, hfs', exitFrame_keysBound hfkb hexit,
        by simpa [hstackEq] using htailMatch, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
      · constructor
        · intro object hmem
          exact hactrec.1 object (mem_removeActiveObjects_iff.mp hmem).1
        · exact nodup_removeActiveObjects hactrec.2
      · intro object hmem
        rcases mem_removeActiveObjects_iff.mp hmem with ⟨hOldActive, hNotRemoved⟩
        have hOldActiveObj := hactlive object hOldActive
        cases htk : object.token with
        | heap heapToken =>
          exact objectActive_nonframe_of_heap hOldActiveObj hheapEq
            (by intro token hf; rw [htk] at hf; cases hf)
        | static slot key =>
          exact objectActive_nonframe_of_heap hOldActiveObj hheapEq
            (by intro token hf; rw [htk] at hf; cases hf)
        | frame frameToken =>
          rcases witnessRest hmem htk with ⟨frame0, hf0mem, hobjmem⟩
          rcases framesMatch_object_token_mem htailMatch hf0mem hobjmem with
            ⟨t, htokObj, hmemTail⟩
          have hmemLock : some t ∈ locks'.frameStack := by
            rw [hstackEq]
            exact hmemTail
          have hframeLive := frameStackValid_mem_frameLive hfs' hmemLock
          have hEq : frameToken = t := by
            have h := htk.symm.trans htokObj
            injection h
          unfold ObjectActive
          rw [htk]
          constructor
          · rw [hEq]
            simpa [live] using hframeLive
          · trivial
      · intro o1 o2 h1 h2 hne
        exact hactdisj o1 o2
          (mem_removeActiveObjects_iff.mp h1).1
          (mem_removeActiveObjects_iff.mp h2).1 hne
      · intro object hmem frameToken htoken
        exact witnessRest hmem htoken
      · intro object hmem frameToken htoken
        rcases witnessRest hmem htoken with ⟨frame0, hf0mem, hobjmem⟩
        rcases framesMatch_object_token_mem htailMatch hf0mem hobjmem with
          ⟨t, htokObj, hmemTail⟩
        have hmemLock : some t ∈ locks'.frameStack := by
          rw [hstackEq]
          exact hmemTail
        have hdepthLt : t.depth.val < locks'.frameDepth.val := by
          unfold FrameStackInv at hfs'
          exact (frameStackValid_mem hfs' hmemLock).2.2
        have hEq : frameToken = t := by
          have h := htoken.symm.trans htokObj
          injection h
        rw [hEq]
        exact hdepthLt
      · constructor
        · intro o1 o2 h1 h2 hk1 hk2 htok
          exact hhtuniq.1 o1 o2
            (mem_removeActiveObjects_iff.mp h1).1
            (mem_removeActiveObjects_iff.mp h2).1 hk1 hk2 htok
        · intro o1 o2 h1 h2 hk1 hk2 htok
          exact hhtuniq.2 o1 o2
            (mem_removeActiveObjects_iff.mp h1).1
            (mem_removeActiveObjects_iff.mp h2).1 hk1 hk2 htok
      · intro object hmem token htoken hstack
        rw [hstackEq] at hstack
        have hmemOldStack : some token ∈ state.locks.frameStack := by
          rw [hlock]
          exact List.mem_cons.mpr (Or.inr hstack)
        have hOldActive := hftobj object hmem token htoken hmemOldStack
        rw [mem_removeActiveObjects_iff]
        constructor
        · exact hOldActive
        · intro item hitem hident
          have hframeMem : frame ∈ state.frames := by
            rw [hframes]
            exact List.mem_cons_self
          have hitemObj : item ∈ state.objects := hfor frame hframeMem item hitem
          have hobjMem : object ∈ state.objects := hactrec.1 object hOldActive
          have heqObj : item = object := hid item object hitemObj hobjMem hident
          have hobjInFrame : object ∈ frame.objects := by simpa [heqObj] using hitem
          have htokTop := hframeTokens object hobjInFrame
          have htokenEq : token = poppedToken := by
            have h := htoken.symm.trans htokTop
            injection h
          rw [htokenEq] at hstack
          have hrestValid : FrameStackValid state.locks.frameSlots restStack
              poppedToken.depth.val := by
            unfold FrameStackInv at hfs
            rw [hlock] at hfs
            simp only [FrameStackValid] at hfs
            exact hfs.2.2.2
          have hlt := (frameStackValid_mem hrestValid hstack).2.2
          omega
      · intro object hmem heapToken htoken
        have hbound := hhb object hmem heapToken htoken
        simpa [hheapEq] using hbound
      · intro object hmem frameToken htoken
        have hbound := hfb object hmem frameToken htoken
        simpa [hfcounterEq] using hbound
      · intro frame' hmem object hobj
        have hmemOld : frame' ∈ state.frames := by
          rw [hframes]
          exact List.mem_cons.mpr (Or.inr hmem)
        exact hfor frame' hmemOld object hobj
      · intro object hmem token htoken hnotactive
        have hframeMem : frame ∈ state.frames := by
          rw [hframes]
          exact List.mem_cons_self
        have hnotOld : object ∉ state.activeObjects := by
          intro hactive
          apply hnotactive
          rw [mem_removeActiveObjects_iff]
          constructor
          · exact hactive
          · intro item hitem hident
            have hitemObj : item ∈ state.objects := hfor frame hframeMem item hitem
            have heq : item = object := hid item object hitemObj hmem hident
            have hframeTok := hframeTokens item hitem
            rw [heq] at hframeTok
            rw [htoken] at hframeTok
            cases hframeTok
        have hstrict := hkeys object hmem token htoken hnotOld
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

theorem inv_valuesSourced {state : State} (hinv : Inv state) : ValuesSourced state := by
  rcases hinv with ⟨_, hval, _⟩
  exact hval

theorem inv_storageTyped {state : State} (hinv : Inv state) : StorageTyped state := by
  rcases hinv with ⟨_, _, hstor, _⟩
  exact hstor

theorem inv_heap_live_active {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.objects)
    {token : HeapToken} (htoken : object.token = .heap token)
    (hkey : token.key.val = (state.locks.heap token.slot).key.val) :
    object ∈ state.activeObjects := by
  rcases hinv with
    ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, hkeys⟩
  by_cases hactive : object ∈ state.activeObjects
  · exact hactive
  · have hstrict := hkeys object hmem token htoken hactive
    omega

theorem inv_pointerAvailable_sourced {state : State} (hinv : Inv state)
    {view : View} (havailable : pointerAvailable state view) :
    ViewSourced state view := by
  rcases havailable with hmem | ⟨address, cell, hcell, hcontent⟩
  · have hs := inv_valuesSourced hinv (Value.pointer view) hmem
    simpa [ValueSourced] using hs
  · have hcellValid := inv_storageTyped hinv address cell hcell
    unfold CellValid at hcellValid
    have hs : TypedValueSourced state cell.content := hcellValid.2
    rw [hcontent] at hs
    simpa [TypedValueSourced] using hs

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

theorem inv_objectsUnique {state : State} (hinv : Inv state) :
    ObjectIdentitiesUnique state.objects := by
  rcases hinv with ⟨hid, _⟩
  exact hid

theorem inv_active_recorded {state : State} (hinv : Inv state) :
    ∀ object ∈ state.activeObjects, object ∈ state.objects := by
  rcases hinv with ⟨_, _, _, _, _, _, hactrec, _⟩
  exact hactrec.1

theorem inv_active_nodup {state : State} (hinv : Inv state) :
    state.activeObjects.Nodup := by
  rcases hinv with ⟨_, _, _, _, _, _, hactrec, _⟩
  exact hactrec.2

theorem inv_active_live {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.activeObjects) :
    ObjectActive state object := by
  rcases hinv with ⟨_, _, _, _, _, _, _, hactlive, _⟩
  exact hactlive object hmem

theorem inv_active_credential_live {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.activeObjects) :
    live state.locks object.token :=
  (inv_active_live hinv hmem).1

theorem inv_active_disjoint {state : State} (hinv : Inv state)
    {o1 o2 : Object} (h1 : o1 ∈ state.activeObjects)
    (h2 : o2 ∈ state.activeObjects) (hne : o1.identity ≠ o2.identity) :
    OriginsDisjoint o1.origin o2.origin := by
  rcases hinv with ⟨_, _, _, _, _, _, _, _, hactdisj, _⟩
  exact hactdisj o1 o2 h1 h2 hne

theorem inv_active_stack_in_frame {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.activeObjects)
    {token : FrameToken} (htoken : object.token = .frame token) :
    ∃ frame ∈ state.frames, object ∈ frame.objects := by
  rcases hinv with ⟨_, _, _, _, _, _, _, _, _, hastack, _⟩
  exact hastack object hmem token htoken

theorem inv_frame_token_objects_active {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.objects)
    {token : FrameToken} (htoken : object.token = .frame token)
    (hstack : some token ∈ state.locks.frameStack) :
    object ∈ state.activeObjects := by
  rcases hinv with ⟨_, _, _, _, _, _, _, _, _, _, _, _, hftobj, _⟩
  exact hftobj object hmem token htoken hstack

theorem inv_active_heap_tokens_unique {state : State} (hinv : Inv state) :
    ActiveHeapTokensUnique state := by
  rcases hinv with ⟨_, _, _, _, _, _, _, _, _, _, _, hhtuniq, _⟩
  exact hhtuniq

theorem inv_frame_objects_recorded {state : State} (hinv : Inv state)
    {frame : Frame} (hframe : frame ∈ state.frames)
    {object : Object} (hobject : object ∈ frame.objects) :
    object ∈ state.objects := by
  rcases hinv with ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, hfor, _⟩
  exact hfor frame hframe object hobject

theorem release_preserves_inv {state state' : State} {view : View} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.release view) (.ok state' effect)) : Inv state' := by
  have hinv0 := hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | release_ok havail htoken hdelete hrelease =>
    rename_i token heap'
    rcases release_result hrelease with ⟨hslotKey, next, hadv, hheap'⟩
    have hactiveTarget := release_view_active hinv0 havail hdelete
    refine ⟨hid, hval, hstor, hfs, hfkb, hfm, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    · constructor
      · intro object hmem
        exact hactrec.1 object (mem_removeActiveObject_iff.mp hmem).1
      · exact nodup_removeActiveObject hactrec.2
    · intro object hmem
      rcases mem_removeActiveObject_iff.mp hmem with ⟨hOldActive, hidentNe⟩
      have hOldObj := hactlive object hOldActive
      cases htk : object.token with
      | frame frameToken =>
        unfold ObjectActive live heapLive frameLive staticKey at hOldObj ⊢
        rw [htk] at hOldObj ⊢
        dsimp only at hOldObj ⊢
        rcases hOldObj with ⟨hlive, _⟩
        exact ⟨hlive, trivial⟩
      | static slot key =>
        unfold ObjectActive live heapLive frameLive staticKey at hOldObj ⊢
        rw [htk] at hOldObj ⊢
        dsimp only at hOldObj ⊢
        rcases hOldObj with ⟨hlive, _⟩
        exact ⟨hlive, trivial⟩
      | heap heapToken =>
        unfold ObjectActive live heapLive at hOldObj
        rw [htk] at hOldObj
        dsimp only at hOldObj
        rcases hOldObj with ⟨hliveOld, hinuseOld⟩
        have hdifferent : heapToken.slot ≠ token.slot := by
          intro hslotEq
          rw [hslotEq] at hinuseOld
          rcases hactiveTarget with ⟨target, hTargetActive, hTargetIdent, hTargetTok⟩
          have hTargetObj := hactlive target hTargetActive
          unfold ObjectActive live heapLive at hTargetObj
          have htargetToken : target.token = .heap token := hTargetTok.trans htoken
          rw [htargetToken] at hTargetObj
          dsimp only at hTargetObj
          rcases hTargetObj with ⟨_, hinuseTarget⟩
          have hkeyInj := hinuseOld.symm.trans hinuseTarget
          have hkeyEq : heapToken.key = token.key := by
            injection hkeyInj with hEq
          have htokEq : heapToken = token := by
            cases heapToken with
            | mk hslot hkey =>
              cases token with
              | mk tslot tkey =>
                simp only [HeapToken.mk.injEq]
                exact ⟨hslotEq, hkeyEq⟩
          have hObjEq : object = target := by
            apply hhtuniq.2 object target hOldActive hTargetActive
            · exact ⟨heapToken, htk⟩
            · exact ⟨token, htargetToken⟩
            · rw [htk, htargetToken, htokEq]
          have hidentEq : object.identity = view.identity := by
            rw [hObjEq]
            exact hTargetIdent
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
    · intro o1 o2 h1 h2 hne
      exact hactdisj o1 o2
        (mem_removeActiveObject_iff.mp h1).1
        (mem_removeActiveObject_iff.mp h2).1 hne
    · intro object hmem frameToken htoken
      exact hastack object (mem_removeActiveObject_iff.mp hmem).1 frameToken htoken
    · intro object hmem frameToken htoken
      exact hactdepth object (mem_removeActiveObject_iff.mp hmem).1 frameToken htoken
    · constructor
      · intro o1 o2 h1 h2 hk1 hk2 htok
        exact hhtuniq.1 o1 o2
          (mem_removeActiveObject_iff.mp h1).1
          (mem_removeActiveObject_iff.mp h2).1 hk1 hk2 htok
      · intro o1 o2 h1 h2 hk1 hk2 htok
        exact hhtuniq.2 o1 o2
          (mem_removeActiveObject_iff.mp h1).1
          (mem_removeActiveObject_iff.mp h2).1 hk1 hk2 htok
    · intro object hmem frameToken hobjTok hstack
      have hOldActive := hftobj object hmem frameToken hobjTok hstack
      have hne : object.identity ≠ view.identity := by
        intro heq
        have htokEq := congrArg ObjectId.token heq
        have htokEq' : object.token = view.token := by
          simpa [Object.identity, View.identity] using htokEq
        rw [hobjTok, htoken] at htokEq'
        cases htokEq'
      rw [mem_removeActiveObject_iff]
      exact ⟨hOldActive, hne⟩
    · intro object hmem heapToken hobjTok
      have hbound := hhb object hmem heapToken hobjTok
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
    · exact hfb
    · exact hfor
    · intro object hmem heapToken hobjTok hnotActive
      have hbound := hhb object hmem heapToken hobjTok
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
            injection h1 with hEq
          rw [hheapTokenEq]
        · have hstrict := hkeys object hmem heapToken hobjTok hOldActive
          exact hstrict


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
  have hht := inv_active_heap_tokens_unique hinv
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
  | release_ok havail htoken hdelete hrelease =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | enterFrame_ok =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | acquireFrame_ok hframes hacquire =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | exitFrame_ok hframes hexit =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | copy_ok havail =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | move_ok havail hmove =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | derive_ok havail hderive =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | read_ok havail haccess hcell hwidth hpositive =>
    simpa [ObjectTokenKindConsistent] using hconsistent
  | write_ok havail hvalue hwidth hpositive haccess =>
    simpa [ObjectTokenKindConsistent] using hconsistent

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
  | pointer origin token offset extent fields authorized =>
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

theorem copy_preserves_inv {state state' : State} {view : View} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.copy view) (.ok state' effect)) : Inv state' := by
  have hsourced := inv_pointerAvailable_sourced (view := view) hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | copy_ok havailable =>
    have hviewSourced := hsourced havailable
    refine ⟨hid, ?_, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
      hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    intro value hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · rcases hviewSourced with ⟨object, hobj, hident⟩
      exact ⟨object, by simp [hobj], hident⟩
    · exact hval value hmem

theorem move_preserves_inv {state state' : State} {view : View} {stride : Stride}
    {elements : Int} {next : Nat} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.move view stride elements next) (.ok state' effect)) :
    Inv state' := by
  have hsourced := inv_pointerAvailable_sourced (view := view) hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | move_ok havailable hmove =>
    have hviewSourced := hsourced havailable
    have hchildSourced := viewSourced_of_identity (moveResult_identity hmove) hviewSourced
    refine ⟨hid, ?_, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
      hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    intro value hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · rcases hchildSourced with ⟨object, hobj, hident⟩
      exact ⟨object, by simp [hobj], hident⟩
    · exact hval value hmem

theorem derive_preserves_inv {state state' : State} {view : View} {how : Derivation}
    {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.derive view how) (.ok state' effect)) :
    Inv state' := by
  have hsourced := inv_pointerAvailable_sourced (view := view) hinv
  rcases hinv with
    ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
     hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
  cases hstep with
  | derive_ok havailable hderive =>
    have hviewSourced := hsourced havailable
    have hchildSourced := viewSourced_of_identity (applyDerivation_identity hderive) hviewSourced
    refine ⟨hid, ?_, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
      hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    intro value hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · rcases hchildSourced with ⟨object, hobj, hident⟩
      exact ⟨object, by simp [hobj], hident⟩
    · exact hval value hmem

theorem accessOK_within_origin {state : State} {view : View}
    {offset byteCount : Nat} (h : accessOK state view offset byteCount) :
    Within { start := offset, extent := byteCount } view.origin.userRange :=
  within_trans (access_within_view h.2) (View.authorized view)

theorem valueSourced_mono_objects {state state' : State}
    (hobjects : ∀ object ∈ state.objects, object ∈ state'.objects)
    {value : Value} (h : ValueSourced state value) : ValueSourced state' value := by
  cases value with
  | scalar width bits => trivial
  | pointer view =>
    have hs : ViewSourced state view := by simpa [ValueSourced] using h
    simpa [ValueSourced] using viewSourced_mono hobjects hs

theorem cellValueSourced {state : State} {address : Nat} {cell : Cell}
    (hcity : CellValid state address cell) :
    ValueSourced state cell.content.toValue := by
  unfold CellValid at hcity
  rcases hcity with ⟨_, hsource⟩
  cases hcontent : cell.content with
  | scalar width bits =>
    simp [TypedValue.toValue, ValueSourced]
  | pointer view =>
    rw [hcontent] at hsource
    unfold TypedValueSourced at hsource
    simpa [TypedValue.toValue, ValueSourced] using hsource

theorem read_preserves_inv {state state' : State} {view : View} {offset byteCount : Nat}
    {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.read view offset byteCount) (.ok state' effect)) :
    Inv state' := by
  cases hstep with
  | read_ok havail haccess hcell hwidth hpositive =>
    rename_i cell
    rcases hinv with
      ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
       hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    refine ⟨hid, ?_, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
      hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    intro value hmem
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmem
    · have hcv := hstor (view.origin.base + offset) cell hcell
      exact valueSourced_mono_objects (by intro object hobject; exact hobject)
        (cellValueSourced hcv)
    · exact valueSourced_mono_objects (by intro object hobject; exact hobject)
        (hval value hmem)

theorem write_preserves_inv {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hinv : Inv state)
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    Inv state' := by
  have hinv0 := hinv
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    have hsourced := inv_pointerAvailable_sourced hinv0 havail
    have haccessWithin := accessOK_within_origin haccess
    rcases hinv with
      ⟨hid, hval, hstor, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
       hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    rcases hsourced with ⟨owner, hownerMem, hownerIdent⟩
    have horigin : owner.origin = view.origin := by
      have h := congrArg ObjectId.origin hownerIdent
      simpa [Object.identity, View.identity] using h
    have hstop : offset + byteCount ≤ view.origin.requested := by
      have h := haccessWithin.2
      simpa [Within, ByteRange.stop, Origin.userRange] using h
    have hwidthCell : (TypedValue.ofValue value).width = byteCount := by
      rw [TypedValue.width_ofValue, hwidth]
    have hcellWithin : CellWithinObject state (view.origin.base + offset)
        { owner := view.identity, content := TypedValue.ofValue value } := by
      refine ⟨owner, hownerMem, hownerIdent, ?_, ?_⟩
      · have hle : owner.origin.base ≤ owner.origin.base + offset :=
          Nat.le_add_right owner.origin.base offset
        simp [horigin]
      · rw [horigin]
        change view.origin.base + offset + (TypedValue.ofValue value).width ≤
          view.origin.base + view.origin.requested
        rw [hwidthCell]
        omega
    have hcontentSource : TypedValueSourced state (TypedValue.ofValue value) := by
      cases value with
      | scalar width bits => simp [TypedValue.ofValue, TypedValueSourced]
      | pointer storedView =>
        have hp : pointerAvailable state storedView := by
          simpa [valueAvailable] using hvalue
        have hvs := inv_pointerAvailable_sourced hinv0 hp
        simpa [TypedValue.ofValue, TypedValueSourced] using hvs
    have hcellValid : CellValid state (view.origin.base + offset)
        { owner := view.identity, content := TypedValue.ofValue value } :=
      ⟨hcellWithin, hcontentSource⟩
    refine ⟨hid, hval, ?_, hfs, hfkb, hfm, hactrec, hactlive, hactdisj,
      hastack, hactdepth, hhtuniq, hftobj, hhb, hfb, hfor, hkeys⟩
    intro address cell hcell
    by_cases heq : address = view.origin.base + offset
    · subst address
      unfold setStorageAt at hcell
      dsimp only at hcell
      rw [ite_eq_left rfl] at hcell
      cases hcell
      exact cellValid_mono_objects (by intro object hobject; exact hobject) hcellValid
    · unfold setStorageAt at hcell
      dsimp only at hcell
      rw [ite_eq_right heq] at hcell
      exact cellValid_mono_objects (by intro object hobject; exact hobject)
        (hstor address cell hcell)

theorem read_preserves_locks {state state' : State} {view : View}
    {offset byteCount : Nat} {effect : Effect}
    (hstep : Step state (.read view offset byteCount) (.ok state' effect)) :
    state'.locks = state.locks := by
  cases hstep
  rfl

theorem read_preserves_storage {state state' : State} {view : View}
    {offset byteCount : Nat} {effect : Effect}
    (hstep : Step state (.read view offset byteCount) (.ok state' effect)) :
    state'.storage = state.storage := by
  cases hstep
  rfl

theorem read_preserves_objects {state state' : State} {view : View}
    {offset byteCount : Nat} {effect : Effect}
    (hstep : Step state (.read view offset byteCount) (.ok state' effect)) :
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
    {offset byteCount : Nat} {effect : Effect}
    (hstep : Step state (.read view offset byteCount) (.ok state' effect))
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
      some { owner := view.identity, content := TypedValue.ofValue value } := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    unfold setStorageAt
    dsimp only
    rw [ite_eq_left rfl]

theorem write_storage_other {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect))
    {address : Nat} (hne : address ≠ view.origin.base + offset) :
    state'.storage address = state.storage address := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
    unfold setStorageAt
    dsimp only
    rw [ite_eq_right hne]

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
  have hstor := inv_storageTyped hinv'
  have hvalid := hstor (view.origin.base + offset)
    { owner := view.identity, content := TypedValue.ofValue value } hcell
  unfold CellValid CellWithinObject at hvalid
  rcases hvalid with ⟨⟨owner, hmem, howner, hlo, hhi⟩, _⟩
  have hmem' : owner ∈ state.objects := by
    cases hstep
    exact hmem
  have hwidthCell : (TypedValue.ofValue value).width = byteCount := by
    rw [TypedValue.width_ofValue, hwidth]
  refine ⟨owner, hmem', howner, ?_, ?_⟩
  · cases hstep
    exact hlo
  · cases hstep
    rw [hwidthCell] at hhi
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
      Step state' (.read view offset byteCount) (.ok state'' effect') ∧
        effect' = Effect.read view offset byteCount value := by
  have hwidth := write_ok_width hwrite
  have hpositive := write_ok_positive_width hwrite
  let cell : Cell := { owner := view.identity, content := TypedValue.ofValue value }
  have hstored : state'.storage (view.origin.base + offset) = some cell :=
    write_stores_cell hwrite
  refine ⟨_, _, Step.read_ok (cell := cell) havailable haccess hstored ?_ hpositive, ?_⟩
  · rw [TypedValue.width_ofValue]
    exact hwidth
  · simp [cell, TypedValue.toValue_ofValue]

theorem pointer_write_read_source {state state' : State} {view : View}
    {offset byteCount : Nat} {stored : View} {effect : Effect}
    (hinv : Inv state)
    (hwrite : Step state (.write view offset byteCount (.pointer stored)) (.ok state' effect))
    (havailable : pointerAvailable state' view)
    (haccess : accessOK state' view offset byteCount) :
    ViewSourced state stored ∧
      ∃ state'' effect',
        Step state' (.read view offset byteCount) (.ok state'' effect') ∧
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
    (∀ offset byteCount : Nat,
        Step state (.read view offset byteCount) (.terminated "read")) ∧
      (∀ offset byteCount : Nat, ∀ value : Value,
        Step state (.write view offset byteCount value) (.terminated "write")) ∧
      Step state (.release view) (.terminated "release") := by
  constructor
  · intro offset byteCount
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
    {oldView readView : View} {offset byteCount : Nat} {effect1 effect2 : Effect}
    (hrelease : Step state (.release oldView) (.ok state1 effect1))
    (hread : Step state1 (.read readView offset byteCount) (.ok state2 effect2)) :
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
  | read_ok havail0 haccess hcell hwidth hpositive =>
    exact read_preserves_inv hinv
      (Step.read_ok havail0 haccess hcell hwidth hpositive)
  | write_ok havail0 hvalue0 hwidth0 hpositive0 haccess0 =>
    exact write_preserves_inv hinv
      (Step.write_ok havail0 hvalue0 hwidth0 hpositive0 haccess0)

theorem reachable_inv {state : State} (hreach : Reachable state) : Inv state := by
  induction hreach with
  | initial => exact initial_inv
  | ok hreach hstep ih => exact preserve ih hstep

theorem inv_inactive_heap_strict {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.objects) {token : HeapToken}
    (htoken : object.token = .heap token) (hnot : object ∉ state.activeObjects) :
    token.key.val < (state.locks.heap token.slot).key.val := by
  rcases hinv with
    ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, hkeys⟩
  exact hkeys object hmem token htoken hnot

theorem inv_frame_history {state : State} (hinv : Inv state)
    {object : Object} (hmem : object ∈ state.objects) {token : FrameToken}
    (htoken : object.token = .frame token) :
    token.key.val ≤ state.locks.frameCounter.val := by
  rcases hinv with
    ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, _, hfb, _, _⟩
  exact hfb object hmem token htoken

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

theorem inv_framesMatch {state : State} (hinv : Inv state) :
    FramesMatch state.frames state.locks.frameStack := by
  rcases hinv with ⟨_, _, _, _, _, hfm, _⟩
  exact hfm

/-- Inactive historical objects have dead credentials. -/
def InactiveNotLive (state : State) : Prop :=
  ∀ object ∈ state.objects, object ∉ state.activeObjects →
    ¬ live state.locks object.token

theorem initial_inactiveNotLive : InactiveNotLive initialState := by
  intro object hmem hnot
  simp [initialState] at hmem
  cases hmem
  exact (hnot (by simp [initialState])).elim

theorem inactiveNotLive_preserves_step {state state' : State} {op : Op} {effect : Effect}
    (hinv : Inv state) (hcomp : InactiveNotLive state)
    (hstep : Step state op (.ok state' effect)) : InactiveNotLive state' := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    rename_i heap' issued
    intro object hmem hnot
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmemOld
    · exfalso
      exact hnot (List.mem_cons.mpr (Or.inl rfl))
    · have hnotOld : object ∉ state.activeObjects := by
        intro ha
        exact hnot (List.mem_cons.mpr (Or.inr ha))
      cases htok : object.token with
      | heap token =>
        have hstrict := inv_inactive_heap_strict hinv hmemOld htok hnotOld
        intro hlive
        exact issue_not_live_of_strict hissue hstrict
          (by simpa [live] using hlive)
      | frame token =>
        have hold := hcomp object hmemOld hnotOld
        intro hlive
        exact hold (by simpa [live, frameLive, htok] using hlive)
      | static slot key =>
        have hold := hcomp object hmemOld hnotOld
        intro hlive
        exact hold (by simpa [live, staticKey, htok] using hlive)
  | allocStack_ok hfit hfresh hframes hlock =>
    intro object hmem hnot
    rw [List.mem_cons] at hmem
    rcases hmem with rfl | hmemOld
    · exfalso
      exact hnot (List.mem_cons.mpr (Or.inl rfl))
    · have hnotOld : object ∉ state.activeObjects := by
        intro ha
        exact hnot (List.mem_cons.mpr (Or.inr ha))
      exact hcomp object hmemOld hnotOld
  | release_ok havail htoken hdelete hrelease =>
    rename_i view token heap'
    intro object hmem hnot
    by_cases hOldActive : object ∈ state.activeObjects
    · have hidentEq : object.identity = view.identity := by
        by_cases heq : object.identity = view.identity
        · exact heq
        · exfalso
          apply hnot
          rw [mem_removeActiveObject_iff]
          exact ⟨hOldActive, heq⟩
      rcases release_view_active hinv havail hdelete with
        ⟨target, hTargetActive, hTargetIdent, hTargetTok⟩
      have htargetMem : target ∈ state.objects :=
        inv_active_recorded hinv target hTargetActive
      have hObjEq : object = target :=
        inv_objectsUnique hinv object target hmem htargetMem
          (hidentEq.trans hTargetIdent.symm)
      have htargetToken : object.token = .heap token := by
        rw [hObjEq, hTargetTok, htoken]
      rw [htargetToken]
      intro hlive
      have hlive' : heapLive heap' token := by
        simpa [live] using hlive
      exact release_old_not_live hrelease hlive'
    · cases htok : object.token with
      | heap token =>
        have hstrict := inv_inactive_heap_strict hinv hmem htok hOldActive
        intro hlive
        exact release_not_live_of_strict hrelease hstrict
          (by simpa [live] using hlive)
      | frame token =>
        have hold := hcomp object hmem hOldActive
        intro hlive
        exact hold (by simpa [live, frameLive, htok] using hlive)
      | static slot key =>
        have hold := hcomp object hmem hOldActive
        intro hlive
        exact hold (by simpa [live, staticKey, htok] using hlive)
  | enterFrame_ok =>
    intro object hmem hnot
    have hold := hcomp object hmem hnot
    intro hlive
    apply hold
    simpa [live, heapLive, frameLive, staticKey, enterFrame] using hlive
  | acquireFrame_ok hframes hacquire =>
    rename_i frame rest locks' token
    intro object hmem hnot
    rcases acquireFrame_result hacquire with
      ⟨existing, stackTail, hlock, htoken, hlocks⟩ |
      ⟨stackTail, next, hlock, hdepth, hadv, hdepthEq, hkeyEq, hheapEq,
       hfslotsEq, hstackEq, hfdepthEq, hfcounterEq⟩
    · subst token
      subst locks'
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
          have hbound := inv_frame_history hinv hmem htok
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
    · subst popped
      subst locks'
      intro object hmem hnot
      have hfmHead := inv_framesMatch hinv
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_none_tail hfmHead with ⟨hframeEmpty, _⟩
      have hactiveEq : removeActiveObjects state.activeObjects frame.objects =
          state.activeObjects := by
        simp [removeActiveObjects, hframeEmpty]
      by_cases hOldActive : object ∈ state.activeObjects
      · exact (hnot (by simpa [hactiveEq] using hOldActive)).elim
      · have hold := hcomp object hmem hOldActive
        intro hlive
        apply hold
        simpa [live, heapLive, frameLive, staticKey] using hlive
    · subst popped
      intro object hmem hnot
      have hfmHead := inv_framesMatch hinv
      rw [hframes, hlock] at hfmHead
      rcases framesMatch_some_tail hfmHead with ⟨htailMatch, hframeTokens⟩
      by_cases hOldActive : object ∈ state.activeObjects
      · have hwitness : ∃ item ∈ frame.objects, item.identity = object.identity := by
          by_cases hw : ∃ item ∈ frame.objects, item.identity = object.identity
          · exact hw
          · exfalso
            apply hnot
            rw [mem_removeActiveObjects_iff]
            refine ⟨hOldActive, ?_⟩
            intro item hitem heq
            exact hw ⟨item, hitem, heq⟩
        rcases hwitness with ⟨item, hitem, hidentEq⟩
        have hframeMem : frame ∈ state.frames := by
          rw [hframes]
          exact List.mem_cons_self
        have hitemObj : item ∈ state.objects :=
          inv_frame_objects_recorded hinv hframeMem hitem
        have hObjEq : item = object :=
          inv_objectsUnique hinv item object hitemObj hmem hidentEq
        have htokenEq : object.token = .frame poppedToken := by
          rw [← hObjEq]
          exact hframeTokens item hitem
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
  | copy_ok havail0 =>
    simpa [InactiveNotLive] using hcomp
  | move_ok havail0 hmove =>
    simpa [InactiveNotLive] using hcomp
  | derive_ok havail0 hderive =>
    simpa [InactiveNotLive] using hcomp
  | read_ok havail0 haccess hcell hwidth hpositive =>
    simpa [InactiveNotLive] using hcomp
  | write_ok havail0 hvalue0 hwidth0 hpositive0 haccess0 =>
    simpa [InactiveNotLive] using hcomp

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
    exact (inv_active_live (reachable_inv hreach) hactive).1

theorem failed_step_no_effect {state : State} {op : Op} {code : String}
    (_hstep : Step state op (.terminated code)) :
    (Outcome.terminated code).effect? = none ∧
      (Outcome.terminated code).nextState? = none :=
  ⟨terminated_has_no_effect code, terminated_has_no_next_state code⟩

end YianSafety
