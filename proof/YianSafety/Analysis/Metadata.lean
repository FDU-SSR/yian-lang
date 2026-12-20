import YianSafety.Core.Safety

/-!
# Fixed observation model for pointer metadata (D006)

Baseline runtime widths are the existing model constants: full pointer 24
bytes, slice 24 bytes, reference 16 bytes.  A full pointer observation carries
the raw data address, lock word, 32-bit offset and 32-bit extent.  The allowed
runtime query table is the lock table (`live`); Lean history/source tables are
not part of the observation and cannot be queried for free.

All declarations are private.  The three machine-checked separation witnesses
show that hiding offset, extent or the lock word makes the remaining
observation insufficient for one concrete operation, even with the same lock
table.
-/

namespace YianSafety

private inductive PtrField where
  | offset
  | extent
  | word
  deriving DecidableEq

private structure PtrBits where
  data : Nat
  word : Token
  offset : Nat
  extent : Nat

private structure Obs where
  data : Nat
  word : Option Token
  offset : Option Nat
  extent : Option Nat

private def hideField (field : PtrField) (p : PtrBits) : Obs :=
  { data := p.data,
    word := if field = .word then none else some p.word,
    offset := if field = .offset then none else some p.offset,
    extent := if field = .extent then none else some p.extent }

/-- Allowed lock-table query: no history table or source proof is visible. -/
private def lockTableQuery (locks : Locks) (p : PtrBits) : Bool :=
  decide (live locks p.word)

/-- Field-level read precondition in this observation model. -/
private def readAllowed (locks : Locks) (p : PtrBits) (byteOffset byteCount : Nat) : Prop :=
  live locks p.word ∧ byteOffset + byteCount ≤ p.extent

private theorem baseline_widths :
    POINTER_BYTES = 24 ∧ SLICE_BYTES = 24 ∧ REFERENCE_BYTES = 16 :=
  ⟨rfl, rfl, rfl⟩

private theorem slot0_valid : 0 < HEAP_SLOT_COUNT := by
  unfold HEAP_SLOT_COUNT HEAP_LOCK_BASE LOCK_TABLE_SLOTS
  decide

private def slot0 : Slot := ⟨0, slot0_valid⟩

private def issuedKey : Key := ⟨1, by unfold KEY_LIMIT; decide⟩

private theorem advance_firstKey : advance firstKey = some issuedKey := by
  unfold advance firstKey issuedKey
  rw [dite_eq_left (by unfold KEY_LIMIT; decide)]

private def issuedHeap : HeapLocks :=
  setSlot initialHeapLocks slot0 (.inUse issuedKey)

private def issuedToken : HeapToken := { slot := slot0, key := issuedKey }

private theorem issue_slot0 :
    issue initialHeapLocks slot0 = some (issuedHeap, issuedToken) := by
  dsimp only [issue, initialHeapLocks, issuedHeap, issuedToken]
  rw [advance_firstKey]

private def nextKey : Key := ⟨2, by unfold KEY_LIMIT; decide⟩

private theorem advance_issuedKey : advance issuedKey = some nextKey := by
  unfold advance issuedKey nextKey
  rw [dite_eq_left (by unfold KEY_LIMIT; decide)]

private def releasedHeap : HeapLocks :=
  setSlot issuedHeap slot0 (.free nextKey)

private theorem release_issued :
    release issuedHeap issuedToken = some releasedHeap := by
  unfold release issuedToken releasedHeap
  have hslot : issuedHeap slot0 = .inUse issuedKey := by
    simp [issuedHeap, setSlot]
  rw [hslot]
  simp [SlotState.key, advance_issuedKey]

private def heapLocks : Locks :=
  { initialLocks with heap := issuedHeap }

private def liveHeap : Token := .heap issuedToken

private def staleHeap : Token := .heap { slot := slot0, key := firstKey }

private theorem heapLocks_slot0 : heapLocks.heap slot0 = .inUse issuedKey := by
  simp [heapLocks, issuedHeap, setSlot]

private theorem live_liveHeap : live heapLocks liveHeap := by
  simpa [live, heapLocks, liveHeap] using issue_live issue_slot0

private theorem issuedKey_ne_firstKey : issuedKey ≠ firstKey := by
  intro h
  have hv : (1 : Nat) = 0 := by
    simpa [issuedKey, firstKey] using congrArg Fin.val h
  omega

private theorem not_live_staleHeap : ¬ live heapLocks staleHeap := by
  intro h
  change (heapLocks.heap slot0).key = firstKey at h
  rw [heapLocks_slot0] at h
  exact issuedKey_ne_firstKey h

private def reachableOrigin : Origin :=
  { base := 0x2000, requested := 8, capacity := 8,
    requested_le_capacity := by decide }

private theorem reachableOrigin_fit : fitsExtent32 reachableOrigin.requested := by
  unfold fitsExtent32 reachableOrigin
  decide

private theorem reachableOrigin_fresh : FreshOrigin initialState reachableOrigin := by
  unfold FreshOrigin
  intro object hmem
  simp [initialState] at hmem
  subst object
  constructor
  · intro heq
    have hbase : (0x2000 : Nat) = 0x1000 := by
      simpa [reachableOrigin, staticObject, staticOrigin] using congrArg Origin.base heq
    omega
  · unfold OriginsDisjoint reachableOrigin staticObject staticOrigin
    decide

private def heapState : State :=
  { initialState with
    locks := heapLocks
    objects := initialHeapObject reachableOrigin issuedToken :: initialState.objects
    activeObjects := initialHeapObject reachableOrigin issuedToken :: initialState.activeObjects
    values := .pointer (initialHeapView reachableOrigin issuedToken reachableOrigin_fit) ::
      initialState.values
    storage := clearStorageRange initialState.storage
        reachableOrigin.base reachableOrigin.requested }

private theorem heapState_reachable : Reachable heapState := by
  apply Reachable.ok Reachable.initial
  apply Step.allocHeap_ok (state := initialState) (slot := slot0)
    (origin := reachableOrigin) (heap' := issuedHeap) (token := issuedToken)
  · exact reachableOrigin_fresh
  · exact issue_slot0

private theorem rootAuth : Within { start := 0, extent := 8 }
    reachableOrigin.userRange := by
  unfold Within ByteRange.stop Origin.userRange reachableOrigin
  decide

private theorem rootFields : fullPointerFieldsFit32 0 8 := by
  unfold fullPointerFieldsFit32 fitsOffset32 fitsExtent32
  decide

private theorem interiorFields : fullPointerFieldsFit32 4 8 := by
  unfold fullPointerFieldsFit32 fitsOffset32 fitsExtent32
  decide

private def rootBits : View :=
  .pointer reachableOrigin liveHeap 0 8 rootFields rootAuth

private def interiorBits : View :=
  .pointer reachableOrigin liveHeap 4 8 interiorFields rootAuth

private theorem rootBits_eq_initial :
    rootBits = initialHeapView reachableOrigin issuedToken reachableOrigin_fit := by
  unfold rootBits initialHeapView initialView liveHeap
  rfl

private def stride1 : Stride := ⟨1, by decide, by decide⟩

private theorem stepOK_root4 :
    stepOK reachableOrigin.base 0 stride1 4 4 := by
  refine ⟨(4 : Int), ?_, ?_, ?_, ?_⟩
  · unfold signedByteDelta stride1
    decide
  · rfl
  · unfold fitsOffset32
    decide
  · unfold addressFits64 U64_LIMIT reachableOrigin
    decide

private theorem move_root_to_interior :
    moveResult rootBits stride1 4 4 interiorBits := by
  refine ⟨stepOK_root4, ?_⟩
  rfl

private def movedState : State :=
  { heapState with values := .pointer interiorBits :: heapState.values }

private theorem heapState_rootAvailable : pointerAvailable heapState rootBits := by
  unfold pointerAvailable
  left
  change Value.pointer rootBits ∈
    Value.pointer (initialHeapView reachableOrigin issuedToken reachableOrigin_fit) ::
      initialState.values
  rw [rootBits_eq_initial]
  exact List.Mem.head _

private theorem movedStep :
    Step heapState (.move rootBits stride1 4 4)
      (.ok movedState (.move rootBits interiorBits)) :=
  Step.move_ok heapState_rootAvailable move_root_to_interior

private theorem moved_reachable : Reachable movedState :=
  Reachable.ok heapState_reachable movedStep

private theorem moved_rootAvailable : pointerAvailable movedState rootBits := by
  unfold pointerAvailable
  left
  change Value.pointer rootBits ∈
    Value.pointer interiorBits ::
      Value.pointer (initialHeapView reachableOrigin issuedToken reachableOrigin_fit) ::
        initialState.values
  rw [rootBits_eq_initial]
  exact List.Mem.tail _ (List.Mem.head _)

private theorem moved_interiorAvailable : pointerAvailable movedState interiorBits := by
  unfold pointerAvailable
  left
  change Value.pointer interiorBits ∈
    Value.pointer interiorBits :: heapState.values
  exact List.Mem.head _

private theorem moved_root_deleteOK : deleteOK movedState rootBits := by
  refine ⟨?_, rfl, ?_⟩
  · change live heapLocks liveHeap
    exact live_liveHeap
  · exact ⟨issuedToken, rfl⟩

private theorem moved_interior_deleteOK_fails :
    ¬ deleteOK movedState interiorBits := by
  intro h
  have hroot : interiorBits.rootOffset = 0 := h.2.1
  simp [interiorBits, View.rootOffset] at hroot

private def releasedState : State :=
  { movedState with
    locks := { movedState.locks with heap := releasedHeap }
    activeObjects := removeActiveObject movedState.activeObjects rootBits.identity }

private theorem moved_root_releases :
    ∃ next effect, Step movedState (.release rootBits) (.ok next effect) := by
  refine ⟨releasedState, .releaseHeap rootBits, ?_⟩
  apply Step.release_ok (token := issuedToken) (heap' := releasedHeap)
    moved_rootAvailable ?_ moved_root_deleteOK ?_
  · rfl
  · simpa [movedState, heapState, heapLocks] using release_issued

private theorem moved_interior_not_releases :
    ¬ ∃ next effect, Step movedState (.release interiorBits) (.ok next effect) := by
  rintro ⟨next, effect, hstep⟩
  cases hstep with
  | release_ok _ _ hdelete _ =>
      exact moved_interior_deleteOK_fails hdelete

/-- Encode the observable pointer fields from an actual view. -/
private def ptrBitsOfView (view : View) : PtrBits :=
  { data := view.origin.base, word := view.token,
    offset := view.rootOffset, extent := view.bytes.extent }

private def rootPtrBits : PtrBits := ptrBitsOfView rootBits

private def interiorPtrBits : PtrBits := ptrBitsOfView interiorBits

private theorem rootPtrBits_fields :
    rootPtrBits =
      { data := reachableOrigin.base, word := liveHeap, offset := 0, extent := 8 } := by
  simp [rootPtrBits, ptrBitsOfView, rootBits, reachableOrigin, liveHeap,
    View.origin, View.token, View.rootOffset, View.bytes]

private theorem interiorPtrBits_fields :
    interiorPtrBits =
      { data := reachableOrigin.base, word := liveHeap, offset := 4, extent := 8 } := by
  simp [interiorPtrBits, ptrBitsOfView, interiorBits, reachableOrigin, liveHeap,
    View.origin, View.token, View.rootOffset, View.bytes]

private theorem root_interior_hidden_offset :
    hideField .offset rootPtrBits = hideField .offset interiorPtrBits := by
  simp [hideField, ptrBitsOfView, rootPtrBits, interiorPtrBits, rootBits, interiorBits,
    reachableOrigin, liveHeap, View.origin, View.token, View.bytes]

private theorem moved_lockQuery_equal :
    lockTableQuery movedState.locks rootPtrBits =
      lockTableQuery movedState.locks interiorPtrBits := by
  simp [lockTableQuery, ptrBitsOfView, rootPtrBits, interiorPtrBits, rootBits,
    interiorBits, View.token]
  rfl

/-- Hiding offset: two usable views obtained by actual reachable steps share
data/word/extent encodings, and hiding offset leaves the same observation and
lock query; releasing the root view succeeds while releasing the interior view
fails in the same state. -/
private theorem offset_deleteOK_separation :
    ∃ state : State,
      Reachable state ∧
        hideField .offset rootPtrBits = hideField .offset interiorPtrBits ∧
        lockTableQuery state.locks rootPtrBits =
          lockTableQuery state.locks interiorPtrBits ∧
        pointerAvailable state rootBits ∧
        pointerAvailable state interiorBits ∧
        deleteOK state rootBits ∧ ¬ deleteOK state interiorBits ∧
        (∃ next effect, Step state (.release rootBits) (.ok next effect)) ∧
        ¬ ∃ next effect, Step state (.release interiorBits) (.ok next effect) := by
  refine ⟨movedState, moved_reachable, root_interior_hidden_offset,
    moved_lockQuery_equal, moved_rootAvailable, moved_interiorAvailable,
    moved_root_deleteOK, moved_interior_deleteOK_fails, moved_root_releases,
    moved_interior_not_releases⟩

/-- Field-level extent example only: not bound to a reachable usable view. -/
private theorem extent_separation :
    ∃ (locks : Locks) (p q : PtrBits),
      hideField .extent p = hideField .extent q ∧
        lockTableQuery locks p = lockTableQuery locks q ∧
        readAllowed locks p 0 4 ∧ ¬ readAllowed locks q 0 4 := by
  let p : PtrBits :=
    { data := 0x1000, word := liveHeap, offset := 0, extent := 8 }
  let q : PtrBits :=
    { data := 0x1000, word := liveHeap, offset := 0, extent := 2 }
  refine ⟨heapLocks, p, q, ?_, ?_, ?_, ?_⟩
  · simp [hideField, p, q]
  · simp [lockTableQuery, p, q]
  · exact ⟨live_liveHeap, by decide⟩
  · intro h
    have hle : 4 ≤ 2 := h.2
    omega

/-- Field-level lock-word example only: `staleHeap` is a non-issued heap
credential, not a credential proven to have been issued and retired. -/
private theorem word_separation :
    ∃ (locks : Locks) (p q : PtrBits),
      hideField .word p = hideField .word q ∧
        readAllowed locks p 0 1 ∧ ¬ readAllowed locks q 0 1 ∧
        lockTableQuery locks p ≠ lockTableQuery locks q := by
  let p : PtrBits :=
    { data := 0x1000, word := liveHeap, offset := 0, extent := 8 }
  let q : PtrBits :=
    { data := 0x1000, word := staleHeap, offset := 0, extent := 8 }
  refine ⟨heapLocks, p, q, ?_, ?_, ?_, ?_⟩
  · simp [hideField, p, q]
  · exact ⟨live_liveHeap, by decide⟩
  · intro h
    exact not_live_staleHeap h.1
  · have hp : lockTableQuery heapLocks p = true := by
      simp [lockTableQuery, p, live_liveHeap]
    have hq : lockTableQuery heapLocks q = false := by
      simp [lockTableQuery, q, not_live_staleHeap]
    rw [hp, hq]
    decide

/-- The reachable offset witness uses actual usable views and release steps;
the extent and word components remain field-level examples. -/
private theorem metadata_hidden_fields_not_recoverable_for_operation :
    (∃ state : State, Reachable state ∧
      hideField .offset rootPtrBits = hideField .offset interiorPtrBits ∧
      (∃ next effect, Step state (.release rootBits) (.ok next effect)) ∧
      ¬ ∃ next effect, Step state (.release interiorBits) (.ok next effect)) ∧
    (∃ locks p q, hideField .extent p = hideField .extent q ∧
      readAllowed locks p 0 4 ∧ ¬ readAllowed locks q 0 4) ∧
    (∃ locks p q, hideField .word p = hideField .word q ∧
      readAllowed locks p 0 1 ∧ ¬ readAllowed locks q 0 1) := by
  obtain ⟨state, hreach, hobs, _, _, _, _, _, hrel, hnot⟩ :=
    offset_deleteOK_separation
  obtain ⟨l2, p2, q2, h2, _, r2, n2⟩ := extent_separation
  obtain ⟨l3, p3, q3, h3, r3, n3, _⟩ := word_separation
  exact ⟨⟨state, hreach, hobs, hrel, hnot⟩,
    ⟨l2, p2, q2, h2, r2, n2⟩,
    ⟨l3, p3, q3, h3, r3, n3⟩⟩

/-- Candidate table inputs for product review: the fields that remain visible,
the condition under which a candidate could be reconsidered, and the
additional behavior/cost that must be supplied by a recovery function. -/
private inductive CandidateStatus where
  | keep
  | conditionalHide
  | unresolved

private structure MetadataCandidate where
  field : PtrField
  status : CandidateStatus
  remaining : String
  reviewRequirement : String

private def candidateTable : List MetadataCandidate :=
  [ { field := .offset, status := .keep,
      remaining := "data, word, extent",
      reviewRequirement :=
        "rebase data to effective address only if root release/move can still distinguish root position" },
    { field := .extent, status := .conditionalHide,
      remaining := "data, word, offset",
      reviewRequirement :=
        "supply recovery from allocation metadata with an access/cost proof and defined error on stale addresses" },
    { field := .word, status := .keep,
      remaining := "data, offset, extent",
      reviewRequirement :=
        "replace the lock-table identity lookup with an equivalent observation proving old-credential rejection" } ]

end YianSafety
