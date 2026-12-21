module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Views
import all YianSafety.Restricted.Copy.Layout
import all YianSafety.Restricted.Copy.Transfer
import all YianSafety.Restricted.Copy
import all YianSafety.Restricted.Allocation.Heap
import all YianSafety.Restricted.Allocation.Realloc

/-!
# Restricted reallocation release, contract and rules

Copy/release separation, credential revocation, the main published contract
and the `Alloc`/`Realloc` rule propositions.  All declarations are private.
-/

namespace YianSafety

/-- Copy happens before releasing the old view; release keeps copied storage and
kills the old credential. -/
private theorem realloc_copy_then_release {copiedState releasedState : State}
    {oldView : View} {effect : Effect}
    (hrelease : Step copiedState (.release oldView) (.ok releasedState effect)) :
    releasedState.storage = copiedState.storage ∧
      ¬ live releasedState.locks oldView.token :=
  ⟨release_preserves_storage hrelease, release_kills_view hrelease⟩

/-- A published reallocation has a release step whose lock release precedes
pool return and publication; release keeps copied storage, removes the old
object from active records and kills the old credential while preserving the
new object and temporary values. -/
private theorem realloc_publish_obtains_release {copiedState : State}
    {oldView : View} {oldToken : HeapToken} {heap' : HeapLocks}
    (havail : pointerAvailable copiedState oldView)
    (hroot : oldView.rootOffset = 0)
    (hlive : live copiedState.locks oldView.token)
    (htoken : oldView.token = .heap oldToken)
    (hrelease : release copiedState.locks.heap oldToken = some heap') :
    Step copiedState (.release oldView)
        (.ok (releaseState copiedState oldView heap') (.releaseHeap oldView)) ∧
      (releaseState copiedState oldView heap').storage = copiedState.storage ∧
      ¬ live (releaseState copiedState oldView heap').locks oldView.token ∧
      (releaseState copiedState oldView heap').activeObjects =
        removeActiveObject copiedState.activeObjects oldView.identity ∧
      (releaseState copiedState oldView heap').values = copiedState.values ∧
      (releaseState copiedState oldView heap').objects = copiedState.objects := by
  have hdelete : deleteOK copiedState oldView := ⟨hlive, hroot, oldToken, htoken⟩
  have hstep : Step copiedState (.release oldView)
      (.ok (releaseState copiedState oldView heap') (.releaseHeap oldView)) :=
    Step.release_ok havail htoken hdelete hrelease
  exact ⟨hstep, release_preserves_storage hstep, release_kills_view hstep,
    rfl, rfl, rfl⟩

/-- Old aliases sharing the released credential cannot read, write or release
after the old object is revoked. -/
private theorem realloc_old_alias_invalid {copiedState releasedState : State}
    {oldView alias : View} {effect : Effect}
    (hrelease : Step copiedState (.release oldView) (.ok releasedState effect))
    (htoken : alias.token = oldView.token) :
    ¬ live releasedState.locks alias.token ∧
      Step releasedState (.release alias) (.terminated "release") ∧
      (∀ offset byteCount expected, ¬ ∃ post effect',
        Step releasedState (.read alias offset byteCount expected) (.ok post effect')) ∧
      (∀ offset byteCount value, ¬ ∃ post effect',
        Step releasedState (.write alias offset byteCount value) (.ok post effect')) := by
  have hdead : ¬ live releasedState.locks alias.token := by
    rw [htoken]
    exact release_kills_view hrelease
  have hreleaseFail := release_after_release_fails hrelease htoken
  have hrw := view_read_write_need_live (locks := releasedState.locks)
    (state := releasedState) (view := alias) rfl hdead
  exact ⟨hdead, hreleaseFail, hrw.1, hrw.2⟩

/-- A copied pointer payload that still names the released old object is not
retargeted by reallocation; reading or writing through it fails after release. -/
private theorem realloc_copied_self_pointer_remains_dead {snapshot : State}
    {oldStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    {c : CopyComponent} (hc : c ∈ ev.components) {oldPointer : View}
    (hptr : c.cell.content = .pointer oldPointer)
    {releasedState : State} {oldView : View} {effect : Effect}
    (hrelease : Step
      (memCopyApply snapshot targetStart byteCount ev.components)
      (.release oldView) (.ok releasedState effect))
    (htoken : oldPointer.token = oldView.token) :
    ∃ cell,
      (memCopyApply snapshot targetStart byteCount ev.components).storage
          c.target.address = some cell ∧
      cell.owner = c.destOwner ∧ cell.content = .pointer oldPointer ∧
      ¬ live releasedState.locks oldPointer.token ∧
      (∀ offset byteCount' expected, ¬ ∃ post effect',
        Step releasedState (.read oldPointer offset byteCount' expected)
          (.ok post effect')) ∧
      (∀ offset byteCount' value, ¬ ∃ post effect',
        Step releasedState (.write oldPointer offset byteCount' value)
          (.ok post effect')) := by
  have htarget := memCopyApply_pointer_payload_unchanged ev hinv hwell hc hptr
  refine ⟨{ owner := c.destOwner, content := .pointer oldPointer },
    htarget.1, rfl, rfl, ?_, ?_, ?_⟩
  · intro hlive
    rw [htoken] at hlive
    exact release_kills_view hrelease hlive
  · exact (view_read_write_need_live (locks := releasedState.locks)
      (state := releasedState) (view := oldPointer) rfl (by
        intro hlive
        rw [htoken] at hlive
        exact release_kills_view hrelease hlive)).1
  · exact (view_read_write_need_live (locks := releasedState.locks)
      (state := releasedState) (view := oldPointer) rfl (by
        intro hlive
        rw [htoken] at hlive
        exact release_kills_view hrelease hlive)).2

private theorem release_preserves_other_live {state : State} {oldView : View}
    {heap' : HeapLocks} {oldToken otherToken : HeapToken}
    (hrelease : release state.locks.heap oldToken = some heap')
    (hne : otherToken.slot ≠ oldToken.slot)
    (hlive : live state.locks (.heap otherToken)) :
    live (releaseState state oldView heap').locks (.heap otherToken) := by
  have hother := release_other_unchanged hrelease hne
  have hkey : (heap' otherToken.slot).key =
      (state.locks.heap otherToken.slot).key := by
    exact congrArg SlotState.key hother
  unfold live heapLive at hlive ⊢
  change (heap' otherToken.slot).key = otherToken.key
  rw [hkey]
  exact hlive

/-- Active old object ranges are disjoint from a fresh pool payload interval. -/
private theorem addressRange_disjoint_of_fresh
    {state : State} {block : PoolBlock} {requested : Nat}
    {origin : Origin} {object : Object}
    (hfacts : PoolBlockFacts state block requested)
    (hactive : object ∈ state.activeObjects)
    (horig : object.origin = origin) :
    ByteRange.disjoint origin.addressRange
      { start := block.payload, extent := requested } := by
  have hfr := hfacts.fresh object hactive
  rw [horig] at hfr
  unfold ByteRange.disjoint ByteRange.stop Origin.addressRange
  rcases hfr.2 with hz | hz | hle | hle
  · exact Or.inr (Or.inl hz)
  · exact Or.inl hz
  · exact Or.inr (Or.inr (Or.inr hle))
  · exact Or.inr (Or.inr (Or.inl hle))

/-- Source and target copy ranges of a reallocation are disjoint: the old
object is still active, the fresh pool payload is disjoint from its requested
range, the copy length is bounded by both old and new extents, and both copy
ranges lie in their respective requested intervals. -/
private theorem realloc_copy_ranges_disjoint
    {state : State} {slot : Slot} {oldView newView : View} {anchor : Nat}
    {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
    {heapAfterAlloc : HeapLocks} {newToken : HeapToken}
    {post : State} {allocEvents : List AllocEvent}
    (hinv : Inv state) (havail : pointerAvailable state oldView)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heapAfterAlloc, newToken))
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView) :
    ByteRange.disjoint
      (memCopyRange oldView
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride)))
      (memCopyRange newView
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))) := by
  let requested := allocationBytes count stride
  let copyBytes := reallocCopyBytes oldView.bytes.extent requested
  obtain ⟨origin, oldHeapToken, dataAt, offset, extent, fields, authorized,
    recorded, holdView, hdata, hoff, hbase, hliveOldTok, hmeta, hext⟩ :=
    realloc_precheck_ok_facts hpre
  rcases inv_pointerAvailable_sourced hinv havail with ⟨object, hmem, hident⟩
  have hobjToken : object.token = .heap oldHeapToken := by
    have h := congrArg (fun id : ObjectId => id.token) hident
    have htok : oldView.token = .heap oldHeapToken := by
      rw [holdView]
      rfl
    simpa [Object.identity, View.identity, htok] using h
  have hkeyOld : oldHeapToken.key.val =
      (state.locks.heap oldHeapToken.slot).key.val := by
    have h := hliveOldTok
    unfold live heapLive at h
    exact (congrArg (fun key : Key => key.val) h).symm
  have hobjActive : object ∈ state.activeObjects :=
    inv_heap_live_active hinv hmem hobjToken hkeyOld
  have hobjOrigin : object.origin = origin := by
    have h := congrArg ObjectId.origin hident
    have horig : oldView.origin = origin := by
      rw [holdView]
      rfl
    simpa [Object.identity, View.identity, horig] using h
  have horiginDisj : ByteRange.disjoint origin.addressRange
      { start := block.payload, extent := requested } :=
    addressRange_disjoint_of_fresh (block := block) (requested := requested)
      hfacts hobjActive hobjOrigin
  have hOldAbs : oldView.absAddress = origin.base := by
    rw [holdView]
    simp [View.absAddress, View.rootOffset, View.origin, hdata, hoff]
  have hOldExtent : oldView.bytes.extent = extent := by
    rw [holdView]
    rfl
  have hOldBound : extent ≤ origin.requested := by
    have h := authorized.2
    change dataAt + extent ≤ 0 + origin.requested at h
    rw [hdata] at h
    omega
  have hOldWithin : Within (memCopyRange oldView copyBytes)
      origin.addressRange := by
    unfold memCopyRange Within ByteRange.stop Origin.addressRange
    dsimp only
    rw [hOldAbs]
    constructor
    · exact Nat.le_refl _
    · have hcopy : copyBytes ≤ extent := by
        dsimp only [copyBytes]
        rw [hOldExtent]
        exact reallocCopyBytes_le_old extent requested
      omega
  have hnewEq := allocRun_published_rootView_eq hsize hcap hissue halloc hview
  have hnewScope := blockHeapView_scope block newToken requested hcap
    (allocSizeCheck_fits_extent32 (stride := stride) hsize)
  have hNewAbs : newView.absAddress = block.payload := by
    rw [hnewEq]
    unfold View.absAddress
    rw [hnewScope.1, hnewScope.2.2.1]
    rfl
  have hNewWithin : Within (memCopyRange newView copyBytes)
      { start := block.payload, extent := requested } := by
    unfold memCopyRange Within ByteRange.stop
    simp only
    rw [hNewAbs]
    constructor
    · exact Nat.le_refl _
    · have hcopy : copyBytes ≤ requested := by
        dsimp only [copyBytes]
        exact reallocCopyBytes_le_new _ _
      omega
  exact memCopyRange_disjoint_of_within_disjoint hOldWithin hNewWithin
    horiginDisj

private theorem reallocRun_published_contract
    {state : State} {slot : Slot} {oldView : View} {anchor : Nat}
    {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
    {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent} {newView : View}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch}
    {heapAfterAlloc heapAfterRelease : HeapLocks} {newToken oldToken : HeapToken}
    (hinv : Inv state) (hwell : StorageWellFormed state)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (havail : pointerAvailable state oldView)
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heapAfterAlloc, newToken))
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = some ev)
    (htoken : oldView.token = .heap oldToken)
    (hreleaseAvail : pointerAvailable
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView)
    (hrelease : release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = some heapAfterRelease) :
    let copyBytes := reallocCopyBytes oldView.bytes.extent
      (allocationBytes count stride)
    let copiedState := memCopyApply post (View.absAddress newView)
      copyBytes ev.components
    let finalState := releaseState copiedState oldView heapAfterRelease
    reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
      .published finalState newView
        [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
         .copied copyBytes copiedState, .rootRechecked,
         .lockReleased oldView finalState, .poolReleased anchor,
         .published newView finalState] ∧
    Inv copiedState ∧ StorageWellFormed copiedState ∧
    Inv finalState ∧ StorageWellFormed finalState ∧
    Step copiedState (.release oldView) (.ok finalState (.releaseHeap oldView)) ∧
    finalState.storage = copiedState.storage ∧
    ¬ live finalState.locks oldView.token ∧
    finalState.activeObjects =
      removeActiveObject copiedState.activeObjects oldView.identity ∧
    finalState.values = copiedState.values ∧
    finalState.objects = copiedState.objects ∧
    live finalState.locks newView.token ∧
    ByteRange.disjoint (memCopyRange oldView copyBytes)
      (memCopyRange newView copyBytes) ∧
    (∀ c ∈ ev.components,
      finalState.storage c.target.address =
        some { owner := c.destOwner, content := c.cell.content }) ∧
    (∀ {address : Nat} {cell : Cell},
      StoredSourceCell post (View.absAddress oldView) copyBytes address cell →
        ∃ e ∈ ev.entries,
          e.source.address = address ∧
          e.source.byteCount = cell.content.width ∧
          e.source.expected = cell.content.readKind) ∧
    (∀ alias : View, alias.token = oldView.token →
      ¬ live finalState.locks alias.token ∧
        Step finalState (.release alias) (.terminated "release") ∧
        (∀ offset byteCount expected, ¬ ∃ post effect,
          Step finalState (.read alias offset byteCount expected) (.ok post effect)) ∧
        (∀ offset byteCount value, ¬ ∃ post effect,
          Step finalState (.write alias offset byteCount value) (.ok post effect))) ∧
    (∀ c ∈ ev.components, ∀ oldPointer : View,
      c.cell.content = .pointer oldPointer →
      oldPointer.token = oldView.token →
        ∃ cell, copiedState.storage c.target.address = some cell ∧
          cell.owner = c.destOwner ∧ cell.content = .pointer oldPointer ∧
          ¬ live finalState.locks oldPointer.token ∧
          (∀ offset byteCount expected, ¬ ∃ post effect,
            Step finalState (.read oldPointer offset byteCount expected)
              (.ok post effect)) ∧
          (∀ offset byteCount value, ¬ ∃ post effect,
            Step finalState (.write oldPointer offset byteCount value)
              (.ok post effect))) := by
  intro copyBytes copiedState finalState
  have hrecheckFacts := reallocRecheck_facts_after_copy (state := state)
    (slot := slot) (oldView := oldView) (newView := newView) (anchor := anchor)
    (headers := headers) (count := count) (stride := stride) (block := block)
    (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (post := post) (allocEvents := allocEvents)
    (ev := ev) (heapAfterAlloc := heapAfterAlloc) (newToken := newToken)
    hinv havail hfacts hsize hcap hissue hpre halloc hview
  have hrecheck : reallocRecheck copiedState oldView newView anchor = .ok () :=
    hrecheckFacts.result
  have hstateFacts := realloc_copy_state_facts (state := state) (slot := slot)
    (oldView := oldView) (newView := newView) (count := count) (stride := stride)
    (block := block) (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (post := post) (allocEvents := allocEvents) (ev := ev)
    (heapAfterAlloc := heapAfterAlloc) (newToken := newToken)
    hinv hwell hfacts hsize hcap hissue halloc
  obtain ⟨hpostInv, hpostWell, hcopiedInv, hcopiedWell⟩ := hstateFacts
  have hpub := reallocRun_published (state := state) (slot := slot)
    (oldView := oldView) (anchor := anchor) (headers := headers)
    (count := count) (stride := stride) (block := block)
    (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (copyPlan := copyPlan) (recorded := recorded) (post := post)
    (allocEvents := allocEvents) (newView := newView) (ev := ev)
    (heap' := heapAfterRelease) (oldToken := oldToken)
    hpre hheader halloc hview hplan hrecheck htoken hrelease
  have hreleaseInfo := realloc_publish_obtains_release
    (copiedState := copiedState) (oldView := oldView) (oldToken := oldToken)
    (heap' := heapAfterRelease) hreleaseAvail hrecheckFacts.oldRootZero
    hrecheckFacts.copiedOldLive htoken hrelease
  obtain ⟨hstepRelease, hstoreEq, hdeadOld, hactiveEq, hvaluesEq, hobjectsEq⟩ :=
    hreleaseInfo
  have hfinalInv : Inv finalState :=
    release_preserves_inv hcopiedInv hstepRelease
  have hfinalWell : StorageWellFormed finalState :=
    storageWellFormed_preserves_step hcopiedWell hstepRelease
  have hfinalNewLive : live finalState.locks (.heap newToken) := by
    dsimp only [finalState]
    exact release_preserves_other_live (oldView := oldView) hrelease
      (hrecheckFacts.newSlotNeOld htoken) hrecheckFacts.copiedNewLive
  have hfinalNewLiveView : live finalState.locks newView.token := by
    rw [hrecheckFacts.newViewToken]
    exact hfinalNewLive
  have hcopyDisjoint : ByteRange.disjoint (memCopyRange oldView copyBytes)
      (memCopyRange newView copyBytes) :=
    realloc_copy_ranges_disjoint (state := state) (slot := slot)
      (oldView := oldView) (newView := newView) (anchor := anchor)
      (headers := headers) (count := count) (stride := stride) (block := block)
      (heapAfterAlloc := heapAfterAlloc) (newToken := newToken)
      (post := post) (allocEvents := allocEvents)
      hinv havail hfacts hsize hcap hissue hpre halloc hview
  have hcellResult : ∀ c ∈ ev.components,
      finalState.storage c.target.address =
        some { owner := c.destOwner, content := c.cell.content } := by
    intro c hc
    have hstore := memCopyApply_qualified_field ev hpostInv hpostWell hc
    rw [hstoreEq]
    exact hstore
  have hsourceCoverage : ∀ {address : Nat} {cell : Cell},
      StoredSourceCell post (View.absAddress oldView) copyBytes address cell →
        ∃ e ∈ ev.entries,
          e.source.address = address ∧
          e.source.byteCount = cell.content.width ∧
          e.source.expected = cell.content.readKind := by
    intro address cell hq
    exact ev.sourceCellCoverage address cell hq
  have haliasResult : ∀ alias : View, alias.token = oldView.token →
      ¬ live finalState.locks alias.token ∧
        Step finalState (.release alias) (.terminated "release") ∧
        (∀ offset byteCount expected, ¬ ∃ post effect,
          Step finalState (.read alias offset byteCount expected) (.ok post effect)) ∧
        (∀ offset byteCount value, ¬ ∃ post effect,
          Step finalState (.write alias offset byteCount value) (.ok post effect)) := by
    intro alias htok
    have hres := realloc_old_alias_invalid (copiedState := copiedState)
      (releasedState := finalState) (oldView := oldView) (alias := alias)
      hstepRelease htok
    exact hres
  have hselfResult : ∀ c ∈ ev.components, ∀ oldPointer : View,
      c.cell.content = .pointer oldPointer →
      oldPointer.token = oldView.token →
        ∃ cell, copiedState.storage c.target.address = some cell ∧
          cell.owner = c.destOwner ∧ cell.content = .pointer oldPointer ∧
          ¬ live finalState.locks oldPointer.token ∧
          (∀ offset byteCount expected, ¬ ∃ post effect,
            Step finalState (.read oldPointer offset byteCount expected)
              (.ok post effect)) ∧
          (∀ offset byteCount value, ¬ ∃ post effect,
            Step finalState (.write oldPointer offset byteCount value)
              (.ok post effect)) := by
    intro c hc oldPointer hptr htok
    have hres := realloc_copied_self_pointer_remains_dead ev hpostInv hpostWell
      hc hptr (releasedState := finalState) (oldView := oldView)
      (effect := .releaseHeap oldView) hstepRelease htok
    exact hres
  refine ⟨?_, hcopiedInv, hcopiedWell, hfinalInv, hfinalWell, hstepRelease,
    hstoreEq, hdeadOld, hactiveEq, hvaluesEq, hobjectsEq, hfinalNewLiveView,
    hcopyDisjoint, hcellResult, hsourceCoverage, haliasResult, hselfResult⟩
  simpa [copyBytes, copiedState, finalState] using hpub

private theorem realloc_zero_sized_no_allocation {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch} :
    reallocRun state slot oldView anchor headers count stride true pool
        sourceBranch targetBranch copyPlan = .zeroSized ∧
      (∀ state' newView events,
        reallocRun state slot oldView anchor headers count stride true pool
          sourceBranch targetBranch copyPlan ≠ .published state' newView events) := by
  constructor
  · exact reallocRun_zero_sized
  · intro state' newView events
    rw [reallocRun_zero_sized]
    intro h
    cases h

private def AllocRule : Prop :=
  (∀ (state : State) (slot : Slot) (count : Nat) (stride : Stride)
      (pool : Option PoolBlock),
    allocRun state slot count stride true pool = .zeroSized) ∧
  (∀ (state : State) (slot : Slot) (count : Nat) (stride : Stride)
      (pool : Option PoolBlock),
    ¬ count ≤ FAT_HEAP_MAX_BYTES / stride.bytes →
      allocRun state slot count stride false pool = .stopped .size []) ∧
  (∀ {state : State} {slot : Slot} {count : Nat} {stride : Stride}
      {block : PoolBlock} {heap' : HeapLocks} {token : HeapToken}
      {post : State} {events : List AllocEvent},
    PoolBlockFacts state block (allocationBytes count stride) →
    count ≤ FAT_HEAP_MAX_BYTES / stride.bytes →
    allocationBytes count stride ≤ block.capacity →
    issue state.locks.heap slot = some (heap', token) →
    allocRun state slot count stride false (some block) = .published post events →
    AllocPublishedContract state slot count stride block token post events)

private theorem alloc_rule : AllocRule := by
  refine ⟨?_, ?_, ?_⟩
  · intro state slot count stride pool
    exact allocRun_zero_sized
  · intro state slot count stride pool hsize
    exact allocRun_size_rejected hsize
  · intro state slot count stride block heap' token post events
      hfacts hsize hcap hissue hres
    exact allocRun_published_contract hfacts hsize hcap hissue hres

private def ReallocRule : Prop :=
  (∀ {state : State} {view : View} {anchor : Nat} {headers : PoolMeta},
    view.rootOffset ≠ 0 →
      reallocPrecheck state view anchor headers = .error .root) ∧
  (∀ {state : State} {view : View} {anchor : Nat} {headers : PoolMeta},
    rootViewFacts view anchor → ¬ live state.locks view.token →
      reallocPrecheck state view anchor headers = .error .root) ∧
  (∀ {state : State} {origin : Origin} {heapToken : HeapToken}
      {dataAt offset extent : Nat}
      {fields : fullPointerFieldsFit32 offset extent}
      {authorized : Within { start := dataAt, extent := extent } origin.userRange}
      {anchor : Nat} {headers : PoolMeta} {recorded : Nat},
    dataAt = 0 → offset = 0 → origin.base = anchor →
    live state.locks (.heap heapToken) →
    headers anchor = some recorded → extent ≤ recorded →
    reallocPrecheck state
      (.pointer origin (.heap heapToken) dataAt offset extent fields authorized)
      anchor headers = .ok ()) ∧
  (∀ oldExtent newExtent : Nat,
    reallocCopyBytes oldExtent newExtent = min oldExtent newExtent ∧
      reallocCopyBytes oldExtent newExtent ≤ oldExtent ∧
      reallocCopyBytes oldExtent newExtent ≤ newExtent) ∧
  (∀ {state : State} {slot : Slot} {oldView : View} {anchor : Nat}
      {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
      {sourceBranch targetBranch : Nat}
      {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
      {recorded : Nat} {post : State} {allocEvents : List AllocEvent}
      {newView : View}
      {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        sourceBranch targetBranch}
      {heap' : HeapLocks} {oldToken : HeapToken},
    reallocPrecheck state oldView anchor headers = .ok () →
    headers anchor = some recorded →
    allocRun state slot count stride false (some block) = .published post allocEvents →
    allocRootView? allocEvents = some newView →
    copyPlan post newView = some ev →
    reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok () →
    oldView.token = .heap oldToken →
    release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = some heap' →
      ReallocPublishedOutcome state slot oldView anchor headers count stride block
        sourceBranch targetBranch copyPlan recorded post allocEvents newView ev heap') ∧
  (∀ {state : State} {slot : Slot} {oldView : View} {anchor : Nat}
      {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
      {sourceBranch targetBranch : Nat}
      {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
      {recorded : Nat} {post : State} {allocEvents : List AllocEvent}
      {newView : View}
      {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        sourceBranch targetBranch} {oldToken : HeapToken},
    reallocPrecheck state oldView anchor headers = .ok () →
    headers anchor = some recorded →
    allocRun state slot count stride false (some block) = .published post allocEvents →
    allocRootView? allocEvents = some newView →
    copyPlan post newView = some ev →
    reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok () →
    oldView.token = .heap oldToken →
    release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = none →
      ReallocLockFailureOutcome state slot oldView anchor headers count stride block
        sourceBranch targetBranch copyPlan recorded post allocEvents newView ev) ∧
  (∀ {copiedState releasedState : State} {oldView alias : View} {effect : Effect},
    Step copiedState (.release oldView) (.ok releasedState effect) →
    alias.token = oldView.token →
    ¬ live releasedState.locks alias.token ∧
      Step releasedState (.release alias) (.terminated "release") ∧
      (∀ offset byteCount expected, ¬ ∃ post effect',
        Step releasedState (.read alias offset byteCount expected)
          (.ok post effect')) ∧
      (∀ offset byteCount value, ¬ ∃ post effect',
        Step releasedState (.write alias offset byteCount value)
          (.ok post effect'))) ∧
  (∀ {snapshot : State} {oldStart targetStart byteCount sourceBranch targetBranch : Nat}
      (ev : CopyLayoutEvidence snapshot oldStart targetStart byteCount sourceBranch targetBranch)
      (_hinv : Inv snapshot) (_hwell : StorageWellFormed snapshot)
      {c : CopyComponent} (_hc : c ∈ ev.components) {oldPointer : View}
      (_hptr : c.cell.content = .pointer oldPointer)
      {releasedState : State} {oldView : View} {effect : Effect}
      (_hrelease : Step (memCopyApply snapshot targetStart byteCount ev.components)
        (.release oldView) (.ok releasedState effect))
      (_htoken : oldPointer.token = oldView.token),
    ∃ cell,
      (memCopyApply snapshot targetStart byteCount ev.components).storage
          c.target.address = some cell ∧
        cell.owner = c.destOwner ∧ cell.content = .pointer oldPointer ∧
        ¬ live releasedState.locks oldPointer.token)

private theorem realloc_rule : ReallocRule := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro state view anchor headers hroot
    exact realloc_precheck_nonroot_rejected hroot
  · intro state view anchor headers hshape hdead
    exact realloc_precheck_dead_rejected hshape hdead
  · intro state origin heapToken dataAt offset extent fields authorized
      anchor headers recorded hdata hoff hbase hlive hmeta hext
    exact realloc_precheck_short_root_passes hdata hoff hbase hlive
      ⟨heapToken, rfl⟩ hmeta hext
  · intro oldExtent newExtent
    exact ⟨rfl, reallocCopyBytes_le_old oldExtent newExtent,
      reallocCopyBytes_le_new oldExtent newExtent⟩
  · intro state slot oldView anchor headers count stride block sourceBranch
      targetBranch copyPlan recorded post allocEvents newView ev heap' oldToken
      hpre hheader halloc hview hplan hrecheck htoken hrelease
    have h := reallocRun_published (state := state) (slot := slot)
      (oldView := oldView) (anchor := anchor) (headers := headers)
      (count := count) (stride := stride) (block := block)
      (sourceBranch := sourceBranch) (targetBranch := targetBranch)
      (copyPlan := copyPlan) (recorded := recorded) (post := post)
      (allocEvents := allocEvents) (newView := newView) (ev := ev)
      (heap' := heap') (oldToken := oldToken)
      hpre hheader halloc hview hplan hrecheck htoken hrelease
    simpa using h
  · intro state slot oldView anchor headers count stride block sourceBranch
      targetBranch copyPlan recorded post allocEvents newView ev oldToken
      hpre hheader halloc hview hplan hrecheck htoken hrelease
    exact realloc_lock_failure_no_publish hpre hheader halloc hview hplan
      hrecheck htoken hrelease
  · intro copiedState releasedState oldView alias effect hrelease htoken
    exact realloc_old_alias_invalid hrelease htoken
  · intro snapshot oldStart targetStart byteCount sourceBranch targetBranch
      ev _hinv _hwell c _hc oldPointer _hptr releasedState oldView effect
      _hrelease _htoken
    obtain ⟨cell, hstore, howner, hcontent, hdead, _, _⟩ :=
      realloc_copied_self_pointer_remains_dead ev _hinv _hwell _hc _hptr
        _hrelease _htoken
    exact ⟨cell, hstore, howner, hcontent, hdead⟩

end YianSafety
