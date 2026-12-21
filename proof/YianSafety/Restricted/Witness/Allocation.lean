module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.Initialization
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Copy.Layout
import all YianSafety.Restricted.Copy.Transfer
import all YianSafety.Restricted.Copy
import all YianSafety.Restricted.Allocation.Heap
import all YianSafety.Restricted.Allocation.Realloc
import all YianSafety.Restricted.Allocation
import all YianSafety.Restricted.Witness.Copy

/-!
# Restricted allocation and reallocation witnesses

Reachability witnesses for allocation/reallocation failures and the complete
successful reallocation path.  All declarations are private.
-/

namespace YianSafety

/-! ## Reachability witnesses for allocation/reallocation failure branches -/

private def allocUnitStride : Stride := ⟨1, by decide, by decide⟩

private theorem alloc_size_failure_exists :
    ∃ (state : State) (slot : Slot) (count : Nat) (stride : Stride)
      (pool : Option PoolBlock),
      allocRun state slot count stride false pool = .stopped .size [] := by
  refine ⟨initialState, witnessSlot,
    FAT_HEAP_MAX_BYTES / allocUnitStride.bytes + 1, allocUnitStride, none, ?_⟩
  apply allocRun_size_rejected
  omega

private theorem alloc_pool_failure_exists :
    ∃ (state : State) (slot : Slot) (count : Nat) (stride : Stride),
      allocRun state slot count stride false none =
        .stopped .pool [.sizeChecked (allocationBytes count stride)] := by
  refine ⟨initialState, witnessSlot, 0, allocUnitStride, ?_⟩
  apply allocRun_pool_exhausted
  exact Nat.zero_le _

private theorem alloc_metadata_failure_exists :
    ∃ (state : State) (slot : Slot) (count : Nat) (stride : Stride)
      (block : PoolBlock),
      allocRun state slot count stride false (some block) =
        .stopped .metadata
          [.sizeChecked (allocationBytes count stride),
           .poolAcquired block.base block.capacity] := by
  let block : PoolBlock := { base := 0, capacity := 0, alignment := 0 }
  refine ⟨initialState, witnessSlot, 1, allocUnitStride, block, ?_⟩
  apply allocRun_metadata_stopped
  · simp [allocUnitStride, FAT_HEAP_MAX_BYTES]
  · simp [allocationBytes, allocUnitStride, block]

private theorem alloc_lock_failure_exists :
    ∃ (state : State) (slot : Slot) (count : Nat) (stride : Stride)
      (block : PoolBlock),
      allocRun state slot count stride false (some block) =
        .stopped .lock
          [.sizeChecked (allocationBytes count stride),
           .poolAcquired block.base block.capacity] := by
  let state : State :=
    { initialState with
        locks := { initialState.locks with
          heap := fun _ => SlotState.inUse firstKey } }
  let block : PoolBlock := { base := 0, capacity := 0, alignment := 0 }
  refine ⟨state, witnessSlot, 0, allocUnitStride, block, ?_⟩
  apply allocRun_lock_exhausted
  · exact Nat.zero_le _
  · simp [allocationBytes, allocUnitStride, block]
  · simp [issue, state]

private theorem alloc_release_failure_exists :
    ∃ (state : State) (oldView : View) (oldToken : HeapToken),
      oldView.token = .heap oldToken ∧
      release state.locks.heap oldToken = none ∧
      (¬ ∃ post effect, Step state (.release oldView) (.ok post effect)) ∧
      Step state (.release oldView) (.terminated "release") := by
  let token : HeapToken := { slot := witnessSlot, key := limitKey }
  let heap : HeapLocks := setSlot initialHeapLocks witnessSlot (.free limitKey)
  let state : State :=
    { initialState with locks := { initialState.locks with heap := heap } }
  let oldView : View :=
    .pointer witnessOrigin (.heap token) 0 0 24 witnessFields witnessAuthorized
  have htok : oldView.token = .heap token := rfl
  have hslotKey : (heap token.slot).key = limitKey := by
    simp [heap, token, setSlot, limitKey, SlotState.key]
  have hkey : (heap token.slot).key = token.key := by
    simpa [token] using hslotKey
  have hadv : advance (heap token.slot).key = none := by
    rw [hslotKey]
    exact advance_limit_none
  have hrel : release state.locks.heap token = none := by
    change release heap token = none
    unfold release
    rw [ite_eq_left hkey]
    rw [hadv]
  have hno : ¬ ∃ post effect, Step state (.release oldView) (.ok post effect) := by
    rintro ⟨post, effect, hstep⟩
    cases hstep with
    | release_ok hav htokenView hdelete hrelease =>
        rename_i token' heap'
        have hEq : token' = token := by
          have hTok : (.heap token' : Token) = .heap token :=
            htokenView.symm.trans htok
          injection hTok
        subst token'
        rw [hrel] at hrelease
        cases hrelease
  have hterm : Step state (.release oldView) (.terminated "release") := by
    apply Step.release_fail
    intro hc
    rcases hc with ⟨_, token', heap', hviewTok, _, hrelease⟩
    have hEq : token' = token := by
      have hTok : (.heap token' : Token) = .heap token :=
        hviewTok.symm.trans htok
      injection hTok
    subst token'
    rw [hrel] at hrelease
    cases hrelease
  exact ⟨state, oldView, token, htok, hrel, hno, hterm⟩

private theorem realloc_root_failure_exists :
    ∃ (state : State) (slot : Slot) (oldView : View) (anchor : Nat)
      (headers : PoolMeta) (count : Nat) (stride : Stride)
      (pool : Option PoolBlock) (sourceBranch targetBranch : Nat)
      (copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch),
      reallocRun state slot oldView anchor headers count stride false pool
        sourceBranch targetBranch copyPlan = .stopped .root state [] := by
  let stride : Stride := allocUnitStride
  let auth : Within { start := 1, extent := 0 * stride.bytes }
      witnessOrigin.userRange := by
    simp [Within, ByteRange.stop, Origin.userRange, stride, allocUnitStride,
      witnessOrigin]
  let view : View := .slice witnessOrigin (.heap witnessToken) stride 1 0 auth
  have hroot : view.rootOffset ≠ 0 := by
    simp [view, View.rootOffset]
  have hpre := realloc_precheck_nonroot_rejected (state := initialState)
    (view := view) (anchor := witnessOrigin.base)
    (headers := fun _ => none) hroot
  refine ⟨initialState, witnessSlot, view, witnessOrigin.base, fun _ => none,
    0, allocUnitStride, none, 0, 0, fun _ _ => none, ?_⟩
  exact reallocRun_root_rejected hpre

private theorem realloc_header_failure_exists :
    ∃ (state : State) (slot : Slot) (oldView : View) (anchor : Nat)
      (headers : PoolMeta) (count : Nat) (stride : Stride)
      (pool : Option PoolBlock) (sourceBranch targetBranch : Nat)
      (copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch),
      reallocRun state slot oldView anchor headers count stride false pool
        sourceBranch targetBranch copyPlan =
          .stopped .header state [.rootChecked] := by
  rcases witness_allocated_setup with
    ⟨pre, _allocStep, _htrace, _hreach, _hval, _hheap, _hlocks, hlive, _haccess⟩
  let headers : PoolMeta := fun _ => some 0
  have hlive' : live pre.locks (.heap witnessToken) := by
    simpa [witness_view_token] using hlive
  have hpre := realloc_precheck_header_too_short
    (state := pre) (origin := witnessOrigin) (heapToken := witnessToken)
    (dataAt := 0) (offset := 0) (extent := 24) (fields := witnessFields)
    (authorized := witnessAuthorized) (anchor := witnessOrigin.base)
    (headers := headers) (recorded := 0) rfl rfl rfl hlive' rfl (by decide)
  refine ⟨pre, witnessSlot, witnessView, witnessOrigin.base, headers, 0,
    allocUnitStride, none, 0, 0, fun _ _ => none, ?_⟩
  exact reallocRun_header_rejected hpre


/-- Complete reachable realloc success witness: allocation, actual copy of one
stored scalar cell to a fresh non-overlapping block, actual lock release and
publication. -/
private theorem realloc_success_path_witness :
    ∃ (state : State) (slot : Slot) (oldView newView : View) (anchor : Nat)
      (headers : PoolMeta) (count : Nat) (stride : Stride) (block : PoolBlock)
      (copyPlan : ReallocCopyPlan oldView count stride 0 0)
      (finalState : State) (events : List ReallocEvent),
      reallocRun state slot oldView anchor headers count stride false (some block)
          0 0 copyPlan = .published finalState newView events ∧
      Inv finalState ∧ StorageWellFormed finalState ∧
      ¬ live finalState.locks oldView.token ∧
      live finalState.locks newView.token ∧
      ByteRange.disjoint
        (memCopyRange oldView
          (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride)))
        (memCopyRange newView
          (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))) ∧
      (∃ cell, finalState.storage newView.origin.base = some cell ∧
        cell.content = .scalar 1 8) := by
  rcases copy_witness_setup with
    ⟨_hreachPre, _hinvPre, hlivePre, hvalPre, _hwrite, _hreachSnap, hinvSnap,
      hwellSnap, hstoredSnap, _hpreStorageEmpty, _hsnapStorage, _hliveSnap, hsnapOnly⟩
  let pre := copyWitnessPre
  let snap := copyWitnessSnap
  let oldOwner := copyWitnessOwner
  let oldCell := copyWitnessCell
  let unitStride : Stride := ⟨1, by decide, by decide⟩
  let layout1 : FieldLayout :=
    { base := unitStride, fieldOffset := 0, field := unitStride, fits := by decide }
  have hidView : witnessView.identity = oldOwner := by
    simp [View.identity, witnessView, initialHeapView, initialView, oldOwner,
      copyWitnessOwner, View.origin, View.token]
  have hslotLt : 1 < HEAP_SLOT_COUNT := by
    unfold HEAP_SLOT_COUNT LOCK_TABLE_SLOTS HEAP_LOCK_BASE
    decide
  let newSlot : Slot := ⟨1, hslotLt⟩
  let newToken : HeapToken := { slot := newSlot, key := witnessKey1 }
  let heapAfterAlloc : HeapLocks := setSlot witnessHeap1 newSlot (.inUse witnessKey1)
  let heapAfterRelease : HeapLocks :=
    setSlot heapAfterAlloc witnessSlot (.free witnessKey2)
  let block : PoolBlock := { base := 16376, capacity := 24, alignment := 0 }
  let count : Nat := 24
  let stride : Stride := allocUnitStride
  let requested : Nat := allocationBytes count stride
  have hrequested : requested = 24 := by
    simp [requested, count, stride, allocUnitStride, allocationBytes]
  have hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes := by
    simp [count, stride, allocUnitStride, FAT_HEAP_MAX_BYTES]
  have hcap : requested ≤ block.capacity := by
    rw [hrequested]
    simp [block]
  let hfit : fitsExtent32 requested :=
    allocSizeCheck_fits_extent32 (count := count) (stride := stride) hsize
  let newOrigin : Origin := blockOrigin block requested hcap
  let newView : View := blockHeapView block newToken requested hcap hfit
  let allocEvents : List AllocEvent :=
    [.sizeChecked requested, .poolAcquired block.base block.capacity,
     .lockIssued newSlot newToken, .headerWritten block.base requested,
     .rootPublished newView]
  let expectedPost : State :=
    allocHeapPost snap newOrigin heapAfterAlloc newToken newView
  have hheapSnap : snap.locks.heap = witnessHeap1 := rfl
  have hslotNew : witnessHeap1 newSlot = .free firstKey := by
    simp [witnessHeap1, setSlot, newSlot, witnessSlot, initialHeapLocks]
  have hissue : issue snap.locks.heap newSlot =
      some (heapAfterAlloc, newToken) := by
    rw [hheapSnap]
    unfold issue
    rw [hslotNew]
    change (match advance firstKey with
      | some next => some (setSlot witnessHeap1 newSlot (.inUse next),
          { slot := newSlot, key := next })
      | none => none) = some (heapAfterAlloc, newToken)
    rw [witness_advance_first]
  have hallocEq : allocRun snap newSlot count stride false (some block) =
      .published expectedPost allocEvents := by
    have h := allocRun_published (state := snap) (slot := newSlot)
      (count := count) (stride := stride) (block := block)
      (heap' := heapAfterAlloc) (token := newToken) hsize hcap hissue
    dsimp only at h
    simpa [allocEvents, expectedPost, newView, newOrigin, requested] using h
  have hview : allocRootView? allocEvents = some newView := by
    simp [allocEvents, allocRootView?]
  have hfacts : PoolBlockFacts snap block requested := by
    refine ⟨hcap, ?_, ?_, ?_⟩
    · simp [block]
    · exact Or.inl rfl
    · intro object hmem
      simp only [snap, copyWitnessSnap, copyWitnessPre, initialState, List.mem_cons] at hmem
      rcases hmem with rfl | htail
      · constructor
        · intro heq
          simp [block, PoolBlock.payload, HEADER_BYTES, witnessOrigin,
            initialHeapObject] at heq
        · right; right; right
          simp [initialHeapObject, witnessOrigin, block, PoolBlock.payload,
            HEADER_BYTES]
      · rcases htail with rfl | hempty
        · constructor
          · intro heq
            simp [block, PoolBlock.payload, HEADER_BYTES, staticObject,
              staticOrigin] at heq
          · right; left
            rfl
        · simp at hempty
  have hprecheck : reallocPrecheck snap witnessView witnessOrigin.base
      (fun _ => some 24) = .ok () := by
    have hliveTok : live snap.locks (.heap witnessToken) := by
      have h := hlivePre
      rw [show pre.locks = snap.locks from rfl] at h
      rw [show witnessView.token = .heap witnessToken from witness_view_token] at h
      exact h
    have h := realloc_precheck_short_root_passes
      (state := snap) (origin := witnessOrigin) (token := .heap witnessToken)
      (dataAt := 0) (offset := 0) (extent := 24)
      (fields := witnessFields) (authorized := witnessAuthorized)
      (anchor := witnessOrigin.base) (headers := fun _ => some 24)
      (recorded := 24) rfl rfl rfl hliveTok ⟨witnessToken, rfl⟩ rfl (Nat.le_refl 24)
    rw [witness_view_shape]
    exact h
  have holdAbs : View.absAddress witnessView = witnessOrigin.base := by
    simp [View.absAddress, witnessView, initialHeapView, initialView, View.rootOffset,
      View.origin, witnessOrigin]
  have hnewBase : newOrigin.base = 16384 := by
    simp [newOrigin, blockOrigin, block, PoolBlock.payload, HEADER_BYTES]
  have hnewRequested : newOrigin.requested = 24 := by
    simp [newOrigin, blockOrigin, hrequested]
  have hnewAbs : View.absAddress newView = 16384 := by
    have h := blockHeapView_absAddress block newToken requested hcap hfit
    simpa [newView, block, PoolBlock.payload, HEADER_BYTES] using h
  have hnewViewShape : newView =
      View.pointer newOrigin (.heap newToken) 0 0 requested
        ⟨Nat.zero_le _, hfit⟩ (within_refl { start := 0, extent := requested }) := rfl
  have hexpectedOnly : ∀ address cell, expectedPost.storage address = some cell →
      address = witnessOrigin.base ∧ cell = oldCell := by
    intro address cell h
    have hclear : clearStorageRange snap.storage newOrigin.base newOrigin.requested
        address = some cell := by
      simpa [expectedPost, allocHeapPost, newOrigin] using h
    obtain ⟨_, old, hstore, _hdisj, hEq⟩ := clearStorageRange_eq_some_cases hclear
    have hsnap := hsnapOnly address old hstore
    exact ⟨hsnap.1, hEq.trans hsnap.2⟩
  have hstoredExpected : expectedPost.storage witnessOrigin.base = some oldCell := by
    have hout : ¬ (newOrigin.base ≤ witnessOrigin.base ∧
        witnessOrigin.base < newOrigin.base + newOrigin.requested) := by
      rw [hnewBase, hnewRequested]
      simp [witnessOrigin]
    have hdisj : ByteRange.disjoint
        ⟨witnessOrigin.base, oldCell.content.width⟩
        ⟨newOrigin.base, newOrigin.requested⟩ := by
      rw [hnewBase, hnewRequested]
      simp [oldCell, copyWitnessCell, Value.width, witnessOrigin,
        ByteRange.disjoint, ByteRange.stop]
    have h := clearStorageRange_outside_some_disjoint (storage := snap.storage)
      (base := newOrigin.base) (length := newOrigin.requested)
      (index := witnessOrigin.base) (old := oldCell) hout hstoredSnap hdisj
    simpa [expectedPost, allocHeapPost, newOrigin] using h
  let srcProj : FieldProjection :=
    fieldProjection witnessOrigin.base unitStride layout1 0 .scalar
  let tgtProj : FieldProjection :=
    fieldProjection newOrigin.base unitStride layout1 0 .scalar
  have hsrcAddr : srcProj.address = witnessOrigin.base := rfl
  have htgtAddr : tgtProj.address = newOrigin.base := rfl
  have hsrcRange : srcProj.range = { start := witnessOrigin.base, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, srcProj, fieldProjection, unitStride, layout1]
  have htgtRange : tgtProj.range = { start := newOrigin.base, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, tgtProj, fieldProjection, unitStride, layout1]
  have hstoredProj : expectedPost.storage srcProj.address = some oldCell := by
    rw [hsrcAddr]
    exact hstoredExpected
  have hsourceObj : srcProj.TargetObject expectedPost oldCell.owner := by
    refine ⟨initialHeapObject witnessOrigin witnessToken, ?_, ?_, ?_, ?_, ?_⟩
    · simp [expectedPost, allocHeapPost, snap, copyWitnessSnap, copyWitnessPre, initialState]
    · simp [oldCell, copyWitnessCell, copyWitnessOwner, initialHeapObject,
        Object.identity, witnessOrigin, witnessToken]
    · simp [srcProj, fieldProjection, initialHeapObject, witnessOrigin]
    · simp [srcProj, fieldProjection, FieldProjection.address, fieldBytes,
        layout1, unitStride, initialHeapObject, witnessOrigin]
    · simp [srcProj, fieldProjection, FieldProjection.address, fieldBytes,
        layout1, unitStride, initialHeapObject, witnessOrigin]
  have htargetObj : tgtProj.TargetObject expectedPost
      (initialHeapObject newOrigin newToken).identity := by
    refine ⟨initialHeapObject newOrigin newToken, ?_, ?_, ?_, ?_, ?_⟩
    · simp [expectedPost, allocHeapPost]
    · rfl
    · simp [tgtProj, fieldProjection, newOrigin, blockOrigin, initialHeapObject]
    · simp [tgtProj, fieldProjection, newOrigin, blockOrigin,
        initialHeapObject, FieldProjection.address, fieldBytes, layout1, unitStride]
    · simp [tgtProj, fieldProjection, newOrigin, blockOrigin,
        initialHeapObject, FieldProjection.address, fieldBytes, layout1, unitStride,
        hrequested]
  let comp : CopyComponent :=
    { source := srcProj, target := tgtProj,
      destOwner := (initialHeapObject newOrigin newToken).identity, cell := oldCell }
  have hready : comp.Ready expectedPost 0 0 :=
    { stored := hstoredProj
      sourceWidth := by change (1 : Nat) = 1; rfl
      sourceKind := rfl
      compatible := ⟨rfl, rfl⟩
      sourceActive := rfl
      targetActive := rfl
      sourceAligned := Or.inl rfl
      sourceFit := by simp [comp, srcProj, fieldProjection, layout1, unitStride]
      sourceTarget := hsourceObj
      targetAligned := Or.inl rfl
      targetFit := by simp [comp, tgtProj, fieldProjection, layout1, unitStride]
      targetObject := htargetObj }
  let entry : CopyEntry :=
    { source := srcProj, target := tgtProj,
      destOwner := (initialHeapObject newOrigin newToken).identity }
  have hget : entry.component? expectedPost 0 0 = some comp := by
    apply entryComponent?_of_ready (snapshot := expectedPost) (sourceBranch := 0)
      (targetBranch := 0) (e := entry) (cell := oldCell)
    · simpa [entry, srcProj] using hstoredProj
    · simpa [entry, comp] using hready
  have hcopyBytesEq : reallocCopyBytes witnessView.bytes.extent
      (allocationBytes count stride) = 24 := by
    simp [reallocCopyBytes, witnessView, initialHeapView, initialView, View.bytes,
      witnessOrigin, count, stride, allocUnitStride, allocationBytes]
  have hentrySource : Within entry.source.range
      { start := View.absAddress witnessView,
        extent := reallocCopyBytes witnessView.bytes.extent
          (allocationBytes count stride) } := by
    rw [hcopyBytesEq, holdAbs, hsrcRange]
    simp [Within, ByteRange.stop, witnessOrigin]
  have hentryTarget : Within entry.target.range
      { start := View.absAddress newView,
        extent := reallocCopyBytes witnessView.bytes.extent
          (allocationBytes count stride) } := by
    rw [hcopyBytesEq, hnewAbs, htgtRange, hnewBase]
    simp [Within, ByteRange.stop]
  have hentryRelative : entry.target.address - View.absAddress newView =
      entry.source.address - View.absAddress witnessView := by
    change tgtProj.address - 16384 = srcProj.address - witnessView.absAddress
    rw [htgtAddr, hnewBase, hsrcAddr, holdAbs]
    omega
  have hentryStride : entry.source.stride.bytes = entry.target.stride.bytes := rfl
  have hentryCoverage : ∀ address cell,
      StoredSourceCell expectedPost witnessOrigin.base 24 address cell →
        entry.source.address = address ∧
          entry.source.byteCount = cell.content.width ∧
          entry.source.expected = cell.content.readKind := by
    intro address cell hq
    rcases hq with ⟨hstoredCell, _hpos, _hwithin⟩
    have hcell := hexpectedOnly address cell hstoredCell
    refine ⟨?_, ?_, ?_⟩
    · change srcProj.address = address
      rw [hcell.1, hsrcAddr]
    · change srcProj.byteCount = cell.content.width
      rw [hcell.2]
      rfl
    · change ReadKind.scalar = cell.content.readKind
      rw [hcell.2]
      rfl
  let ev : CopyLayoutEvidence expectedPost (View.absAddress witnessView)
      (View.absAddress newView)
      (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride))
      0 0 :=
    singleton_evidence (snapshot := expectedPost) entry hentrySource
      hentryTarget hentryRelative hentryStride hentryCoverage
  have hc : comp ∈ ev.components :=
    evidence_entry_collected (ev := ev) (e := entry) (c := comp)
      (by simp [ev, singleton_evidence]) (by simpa [ev, singleton_evidence] using hget)
  let copyPlan : ReallocCopyPlan witnessView count stride 0 0 := by
    classical
    intro post view
    by_cases h1 : post = expectedPost
    · subst post
      by_cases h2 : view = newView
      · subst view
        exact some ev
      · exact none
    · exact none
  have hplan : copyPlan expectedPost newView = some ev := by
    dsimp only [copyPlan]
    rw [dite_eq_left (show expectedPost = expectedPost from rfl)]
    rw [dite_eq_left (show newView = newView from rfl)]
  let copiedState : State :=
    memCopyApply expectedPost (View.absAddress newView)
      (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride))
      ev.components
  let finalState : State := releaseState copiedState witnessView heapAfterRelease
  have hcopiedLocks : copiedState.locks.heap = heapAfterAlloc := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    rfl
  have hrelease : release copiedState.locks.heap witnessToken = some heapAfterRelease := by
    rw [hcopiedLocks]
    unfold heapAfterAlloc release
    have hslot : (setSlot witnessHeap1 newSlot (.inUse witnessKey1)) witnessToken.slot =
        .inUse witnessKey1 := by
      simp [setSlot, newSlot, witnessSlot, witnessToken, witnessHeap1]
    rw [hslot]
    have hcond : (SlotState.inUse witnessKey1).key = witnessToken.key := rfl
    rw [ite_eq_left hcond]
    change (match advance witnessToken.key with
      | some next => some (setSlot (setSlot witnessHeap1 newSlot (.inUse witnessKey1))
          witnessToken.slot (.free next))
      | none => none) = some heapAfterRelease
    rw [show advance witnessToken.key = some witnessKey2 from witness_advance_key1]
    rfl
  have hreleaseAvail : pointerAvailable copiedState witnessView := by
    have hmemPre : Value.pointer witnessView ∈ pre.values :=
      List.mem_of_getElem? (by simpa using hvalPre)
    have hmem := hmemPre
    rw [show pre.values = snap.values from rfl] at hmem
    apply Or.inl
    dsimp only [copiedState]
    rw [memCopyApply_values]
    simp only [expectedPost, allocHeapPost]
    exact List.mem_cons_of_mem _ hmem
  have hcontract := reallocRun_published_contract
    (state := snap) (slot := newSlot) (oldView := witnessView)
    (anchor := witnessOrigin.base) (headers := fun _ => some 24)
    (count := count) (stride := stride) (block := block)
    (sourceBranch := 0) (targetBranch := 0) (copyPlan := copyPlan)
    (recorded := 24) (post := expectedPost) (allocEvents := allocEvents)
    (newView := newView) (ev := ev) (heapAfterAlloc := heapAfterAlloc)
    (heapAfterRelease := heapAfterRelease) (newToken := newToken) (oldToken := witnessToken)
    hinvSnap hwellSnap hfacts
    (Or.inl (by
      have hmemPre : Value.pointer witnessView ∈ pre.values :=
        List.mem_of_getElem? (by simpa using hvalPre)
      simpa [snap, copyWitnessSnap] using hmemPre))
    hsize hcap hissue hprecheck rfl hallocEq hview
    hplan witness_view_token hreleaseAvail hrelease
  dsimp only at hcontract
  obtain ⟨hpub, _, _, hfinalInv, hfinalWell, _hstep, _hstore, hdeadOld,
    _hactive, _hvalues, _hobjects, hliveNew, hrangeDisjoint, hcellResult, _hcoverage,
    _halias, _hself⟩ := hcontract
  have hcompAddr : comp.target.address = newView.origin.base := by
    change tgtProj.address = newView.origin.base
    rw [htgtAddr]
    rfl
  have hfinalStorage : finalState.storage newView.origin.base =
      some { owner := comp.destOwner, content := comp.cell.content } := by
    rw [← hcompAddr]
    exact hcellResult comp hc
  refine ⟨snap, newSlot, witnessView, newView, witnessOrigin.base,
    (fun _ => some 24), count, stride, block, copyPlan, finalState,
    [.rootChecked, .headerChecked 24, .allocated allocEvents newView,
     .copied (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride))
       copiedState,
     .rootRechecked, .lockReleased witnessView finalState,
     .poolReleased witnessOrigin.base, .published newView finalState],
    ?_, by simpa [finalState, copiedState, requested, count] using hfinalInv,
    by simpa [finalState, copiedState, requested, count] using hfinalWell,
    hdeadOld, hliveNew, ?_, ?_⟩
  · simpa [finalState, copiedState, requested, count] using hpub
  · simpa [requested, count] using hrangeDisjoint
  · refine ⟨{ owner := comp.destOwner, content := comp.cell.content }, ?_, ?_⟩
    · exact hfinalStorage
    · rfl



end YianSafety
