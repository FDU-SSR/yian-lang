module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Copy.Layout
import all YianSafety.Restricted.Copy.Transfer
import all YianSafety.Restricted.Allocation.Heap

/-!
# Restricted reallocation prechecks and execution

Root/header metadata checks, min copy length, copy consequences, single
`reallocRun` execution order and staged failure prefixes.  All declarations
are private.
-/

namespace YianSafety

/-! ## Reallocation prechecks, header metadata and the min copy -/

private abbrev PoolMeta := Nat → Option Nat

private def headerWrite (headers : PoolMeta) (anchor length : Nat) : PoolMeta :=
  fun address => if address = anchor then some length else headers address

private theorem headerWrite_self (headers : PoolMeta) (anchor length : Nat) :
    headerWrite headers anchor length anchor = some length := by
  simp [headerWrite]

private theorem headerWrite_other (headers : PoolMeta) (anchor length address : Nat)
    (hne : address ≠ anchor) :
    headerWrite headers anchor length address = headers address := by
  simp [headerWrite, hne]

/-- Root precheck shape: pointer view at data offset zero, local offset zero and
origin base equal to the heap anchor. -/
private def rootViewFacts (view : View) (anchor : Nat) : Prop :=
  match view with
  | .pointer origin _ dataAt offset _ _ _ =>
      dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor
  | _ => False

private theorem rootViewFacts_rootOffset_zero {view : View} {anchor : Nat}
    (h : rootViewFacts view anchor) : view.rootOffset = 0 := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [rootViewFacts] at h
      rcases h with ⟨hdata, hoff, _⟩
      simp [View.rootOffset, hdata, hoff]
  | slice _ _ _ _ _ _ => simp [rootViewFacts] at h
  | reference _ _ _ _ _ => simp [rootViewFacts] at h

private theorem rootViewFacts_origin_base {view : View} {anchor : Nat}
    (h : rootViewFacts view anchor) :
    ∃ origin token dataAt offset extent fields authorized,
      view = .pointer origin token dataAt offset extent fields authorized ∧
      origin.base = anchor ∧ dataAt = 0 ∧ offset = 0 := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [rootViewFacts] at h
      rcases h with ⟨hdata, hoff, hbase⟩
      exact ⟨origin, token, dataAt, offset, extent, fields, authorized,
        rfl, hbase, hdata, hoff⟩
  | slice _ _ _ _ _ _ => simp [rootViewFacts] at h
  | reference _ _ _ _ _ => simp [rootViewFacts] at h

private inductive ReallocStage where
  | root
  | header
  | allocation
  | copy
  | recheck
  | releaseLock
  deriving DecidableEq

private inductive ReallocEvent where
  | rootChecked
  | headerChecked (recorded : Nat)
  | allocationStopped (events : List AllocEvent)
  | allocated (events : List AllocEvent) (newView : View)
  | copied (bytes : Nat) (copyState : State)
  | copyPlanRejected (bytes : Nat)
  | rootRechecked
  | rootRecheckFailed
  | lockReleased (oldView : View) (releasedState : State)
  | lockReleaseFailed (oldView : View)
  | poolReleased (anchor : Nat)
  | published (newView : View) (finalState : State)

private inductive ReallocOutcome where
  | zeroSized
  | stopped (stage : ReallocStage) (state : State) (events : List ReallocEvent)
  | published (state : State) (newView : View) (events : List ReallocEvent)

/-- Root precheck shared by reallocation entry and post-copy recheck: the view
must be a heap-token pointer with zero data offset, zero local offset, origin
base equal to the anchor and a live credential. -/
private noncomputable def reallocRootCheck (state : State) (view : View) (anchor : Nat) :
    Except ReallocStage Unit :=
  match view with
  | .pointer origin token dataAt offset _extent _fields _authorized =>
      if dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor then
        if live state.locks token then
          match token with
          | .heap _ => .ok ()
          | _ => .error .root
        else .error .root
      else .error .root
  | _ => .error .root

/-- Reallocation root and header prechecks in runtime order: pointer shape and
zero root offset, live heap credential, then recorded header length covering
the old view extent. -/
private noncomputable def reallocPrecheck (state : State) (view : View) (anchor : Nat)
    (headers : PoolMeta) : Except ReallocStage Unit :=
  match reallocRootCheck state view anchor with
  | .error stage => .error stage
  | .ok () =>
      match headers anchor with
      | none => .error .header
      | some recorded =>
          if view.bytes.extent ≤ recorded then .ok () else .error .header

private theorem reallocRootCheck_ok_of_facts {state : State} {origin : Origin}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {anchor : Nat} {heapToken : HeapToken}
    (hdata : dataAt = 0) (hoff : offset = 0) (hbase : origin.base = anchor)
    (hlive : live state.locks (.heap heapToken)) :
    reallocRootCheck state
      (.pointer origin (.heap heapToken) dataAt offset extent fields authorized)
      anchor = .ok () := by
  have hshape : dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor := ⟨hdata, hoff, hbase⟩
  simp [reallocRootCheck, hshape, hlive]

private theorem realloc_precheck_nonroot_rejected {state : State} {view : View}
    {anchor : Nat} {headers : PoolMeta} (hroot : view.rootOffset ≠ 0) :
    reallocPrecheck state view anchor headers = .error .root := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
      have hshape : ¬ (dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor) := by
        intro hs
        apply hroot
        simp [View.rootOffset, hs.1, hs.2.1]
      have hrc : reallocRootCheck state
          (.pointer origin token dataAt offset extent fields authorized) anchor =
            .error .root := by
        simp [reallocRootCheck, hshape]
      simp [reallocPrecheck, hrc]
  | slice _ _ _ _ _ _ =>
      simp [reallocPrecheck, reallocRootCheck]
  | reference _ _ _ _ _ =>
      simp [reallocPrecheck, reallocRootCheck]

private theorem realloc_precheck_dead_rejected {state : State} {view : View}
    {anchor : Nat} {headers : PoolMeta}
    (hshape : rootViewFacts view anchor) (hdead : ¬ live state.locks view.token) :
    reallocPrecheck state view anchor headers = .error .root := by
  obtain ⟨origin, token, dataAt, offset, extent, fields, authorized,
    rfl, hbase, hdata, hoff⟩ := rootViewFacts_origin_base hshape
  have hcond : dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor :=
    ⟨hdata, hoff, hbase⟩
  have hdead' : ¬ live state.locks token := by simpa [View.token] using hdead
  have hrc : reallocRootCheck state
      (.pointer origin token dataAt offset extent fields authorized) anchor =
        .error .root := by
    cases token with
    | heap heapToken =>
        simp [reallocRootCheck, hcond, hdead']
    | frame frameToken =>
        simp [reallocRootCheck, hcond, hdead']
    | static slot key =>
        simp [reallocRootCheck, hcond, hdead']
  simp [reallocPrecheck, hrc]

private theorem realloc_precheck_short_root_passes
    {state : State} {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {anchor : Nat} {headers : PoolMeta} {recorded : Nat}
    (hdata : dataAt = 0) (hoff : offset = 0) (hbase : origin.base = anchor)
    (hlive : live state.locks token) (hheap : ∃ heapToken, token = .heap heapToken)
    (hmeta : headers anchor = some recorded)
    (hextent : extent ≤ recorded) :
    reallocPrecheck state
      (.pointer origin token dataAt offset extent fields authorized) anchor headers = .ok () := by
  rcases hheap with ⟨heapToken, rfl⟩
  have hrc := reallocRootCheck_ok_of_facts (state := state) (origin := origin)
    (dataAt := dataAt) (offset := offset)
    (extent := extent) (fields := fields) (authorized := authorized)
    (anchor := anchor) (heapToken := heapToken) hdata hoff hbase hlive
  have hbytes : (View.pointer origin (.heap heapToken) dataAt offset extent fields authorized).bytes.extent =
      extent := rfl
  simp [reallocPrecheck, hrc, hmeta, hbytes, hextent]

private theorem realloc_precheck_header_missing
    {state : State} {origin : Origin} {heapToken : HeapToken} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {anchor : Nat} {headers : PoolMeta}
    (hdata : dataAt = 0) (hoff : offset = 0) (hbase : origin.base = anchor)
    (hlive : live state.locks (.heap heapToken))
    (hmeta : headers anchor = none) :
    reallocPrecheck state
      (.pointer origin (.heap heapToken) dataAt offset extent fields authorized)
      anchor headers = .error .header := by
  have hrc := reallocRootCheck_ok_of_facts (state := state) (origin := origin)
    (dataAt := dataAt) (offset := offset)
    (extent := extent) (fields := fields) (authorized := authorized)
    (anchor := anchor) (heapToken := heapToken) hdata hoff hbase hlive
  simp [reallocPrecheck, hrc, hmeta]

private theorem realloc_precheck_header_too_short
    {state : State} {origin : Origin} {heapToken : HeapToken} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {anchor : Nat} {headers : PoolMeta} {recorded : Nat}
    (hdata : dataAt = 0) (hoff : offset = 0) (hbase : origin.base = anchor)
    (hlive : live state.locks (.heap heapToken))
    (hmeta : headers anchor = some recorded)
    (hover : recorded < extent) :
    reallocPrecheck state
      (.pointer origin (.heap heapToken) dataAt offset extent fields authorized)
      anchor headers = .error .header := by
  have hrc := reallocRootCheck_ok_of_facts (state := state) (origin := origin)
    (dataAt := dataAt) (offset := offset)
    (extent := extent) (fields := fields) (authorized := authorized)
    (anchor := anchor) (heapToken := heapToken) hdata hoff hbase hlive
  have hbytes : (View.pointer origin (.heap heapToken) dataAt offset extent fields authorized).bytes.extent =
      extent := rfl
  have hnot : ¬ extent ≤ recorded := by omega
  simp [reallocPrecheck, hrc, hmeta, hbytes, hnot]

private theorem reallocRootCheck_ok_facts {state : State} {view : View} {anchor : Nat}
    (h : reallocRootCheck state view anchor = .ok ()) :
    ∃ (origin : Origin) (heapToken : HeapToken) (dataAt offset extent : Nat)
      (fields : fullPointerFieldsFit32 offset extent)
      (authorized : Within { start := dataAt, extent := extent } origin.userRange),
      view = .pointer origin (.heap heapToken) dataAt offset extent fields authorized ∧
      dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor ∧
      live state.locks (.heap heapToken) := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
      by_cases hshape : dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor
      · by_cases hlive : live state.locks token
        · cases token with
          | heap heapToken =>
              exact ⟨origin, heapToken, dataAt, offset, extent, fields, authorized,
                rfl, hshape.1, hshape.2.1, hshape.2.2, hlive⟩
          | frame frameToken =>
              simp [reallocRootCheck, hshape, hlive] at h
          | static slot key =>
              simp [reallocRootCheck, hshape, hlive] at h
        · simp [reallocRootCheck, hshape, hlive] at h
      · simp [reallocRootCheck, hshape] at h
  | slice _ _ _ _ _ _ => simp [reallocRootCheck] at h
  | reference _ _ _ _ _ => simp [reallocRootCheck] at h

private theorem realloc_precheck_ok_facts {state : State} {view : View} {anchor : Nat}
    {headers : PoolMeta} (h : reallocPrecheck state view anchor headers = .ok ()) :
    ∃ (origin : Origin) (heapToken : HeapToken) (dataAt offset extent : Nat)
      (fields : fullPointerFieldsFit32 offset extent)
      (authorized : Within { start := dataAt, extent := extent } origin.userRange)
      (recorded : Nat),
      view = .pointer origin (.heap heapToken) dataAt offset extent fields authorized ∧
      dataAt = 0 ∧ offset = 0 ∧ origin.base = anchor ∧
      live state.locks (.heap heapToken) ∧
      headers anchor = some recorded ∧ extent ≤ recorded := by
  have hrc : reallocRootCheck state view anchor = .ok () := by
    cases hcheck : reallocRootCheck state view anchor with
    | error stage => simp [reallocPrecheck, hcheck] at h
    | ok u => rfl
  obtain ⟨origin, heapToken, dataAt, offset, extent, fields, authorized,
    hview, hdata, hoff, hbase, hlive⟩ := reallocRootCheck_ok_facts hrc
  subst hview
  have hmeta : ∃ recorded, headers anchor = some recorded ∧ extent ≤ recorded := by
    cases hsome : headers anchor with
    | none => simp [reallocPrecheck, hrc, hsome] at h
    | some recorded =>
        by_cases hext : extent ≤ recorded
        · exact ⟨recorded, rfl, hext⟩
        · have hbytes : (View.pointer origin (.heap heapToken) dataAt offset
              extent fields authorized).bytes.extent = extent := rfl
          simp [reallocPrecheck, hrc, hsome, hbytes, hext] at h
  obtain ⟨recorded, hmetaEq, hext⟩ := hmeta
  exact ⟨origin, heapToken, dataAt, offset, extent, fields, authorized, recorded,
    rfl, hdata, hoff, hbase, hlive, hmetaEq, hext⟩

/-- Reallocation copies the smaller of the old view extent and the new extent;
neither capacity nor the recorded header length substitutes for the old view
extent. -/
private def reallocCopyBytes (oldExtent newExtent : Nat) : Nat :=
  min oldExtent newExtent

private theorem reallocCopyBytes_le_old (oldExtent newExtent : Nat) :
    reallocCopyBytes oldExtent newExtent ≤ oldExtent :=
  Nat.min_le_left _ _

private theorem reallocCopyBytes_le_new (oldExtent newExtent : Nat) :
    reallocCopyBytes oldExtent newExtent ≤ newExtent :=
  Nat.min_le_right _ _

private theorem reallocCopyBytes_growth (oldExtent newExtent : Nat)
    (h : oldExtent ≤ newExtent) :
    reallocCopyBytes oldExtent newExtent = oldExtent :=
  Nat.min_eq_left h

private theorem reallocCopyBytes_shrink (oldExtent newExtent : Nat)
    (h : newExtent ≤ oldExtent) :
    reallocCopyBytes oldExtent newExtent = newExtent :=
  Nat.min_eq_right h

private theorem reallocCopyBytes_zero_left (newExtent : Nat) :
    reallocCopyBytes 0 newExtent = 0 := by
  simp [reallocCopyBytes]

private theorem reallocCopyBytes_zero_right (oldExtent : Nat) :
    reallocCopyBytes oldExtent 0 = 0 := by
  simp [reallocCopyBytes]


private theorem realloc_shrink_copy_within_new {snapshot : State}
    {oldStart newStart oldExtent newExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart newStart
      (reallocCopyBytes oldExtent newExtent) sourceBranch targetBranch)
    (hshrink : newExtent ≤ oldExtent) {c : CopyComponent}
    (hc : c ∈ ev.components) :
    Within { start := c.source.address, extent := c.cell.content.width }
        { start := oldStart, extent := newExtent } ∧
      Within { start := c.target.address, extent := c.target.byteCount }
        { start := newStart, extent := newExtent } := by
  have hmin := reallocCopyBytes_shrink oldExtent newExtent hshrink
  have hs := evidence_components_source_within ev hc
  have ht := evidence_components_target_within ev hc
  rw [hmin] at hs ht
  exact ⟨hs, ht⟩

private theorem realloc_growth_tail_uninitialized {snapshot : State}
    {oldStart newStart oldExtent newExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart newStart
      (reallocCopyBytes oldExtent newExtent) sourceBranch targetBranch)
    (hcleared : ∀ address, newStart ≤ address ∧
      address < newStart + newExtent → snapshot.storage address = none)
    (hgrowth : oldExtent ≤ newExtent)
    {address : Nat}
    (htail : newStart + reallocCopyBytes oldExtent newExtent ≤ address ∧
      address < newStart + newExtent) :
    (memCopyApply snapshot newStart (reallocCopyBytes oldExtent newExtent)
      ev.components).storage address = none := by
  have hmin := reallocCopyBytes_growth oldExtent newExtent hgrowth
  have hsnap : snapshot.storage address = none := by
    apply hcleared
    constructor <;> omega
  have hnoneBase : (clearedCopyBase snapshot newStart
      (reallocCopyBytes oldExtent newExtent)).storage address = none := by
    unfold clearedCopyBase
    apply clearStorageRange_outside_none
    · omega
    · exact hsnap
  have hnot : ∀ c ∈ ev.components, address ≠ c.target.address := by
    intro c hc heq
    have ht := evidence_components_target_within ev hc
    have hready := evidence_components_ready ev hc
    have hpos : 0 < c.target.byteCount := by
      rw [← CopyComponent.ready_width hready]
      exact CopyComponent.ready_positive hready
    have hstop : c.target.address + c.target.byteCount ≤
        newStart + reallocCopyBytes oldExtent newExtent := by
      simpa [Within, ByteRange.stop] using ht.2
    have hstart : newStart ≤ c.target.address := by
      simpa [Within] using ht.1
    omega
  unfold memCopyApply
  exact applyCopyComponents_preserves_none hnoneBase hnot

private theorem realloc_zero_copy_components_empty {snapshot : State}
    {oldStart newStart oldExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart newStart
      (reallocCopyBytes oldExtent 0) sourceBranch targetBranch)
    (hzero : reallocCopyBytes oldExtent 0 = 0) :
    ev.components = [] := by
  rw [List.eq_nil_iff_forall_not_mem]
  intro c hc
  have ht := evidence_components_target_within ev hc
  have hready := evidence_components_ready ev hc
  have hpos : 0 < c.target.byteCount := by
    rw [← CopyComponent.ready_width hready]
    exact CopyComponent.ready_positive hready
  have hstart : newStart ≤ c.target.address := by
    simpa [Within] using ht.1
  have hstop : c.target.address + c.target.byteCount ≤ newStart := by
    have h2 := ht.2
    simpa [Within, ByteRange.stop, hzero] using h2
  omega

private theorem realloc_zero_extent_identity {snapshot : State}
    {oldStart targetStart oldExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart targetStart
      (reallocCopyBytes oldExtent 0) sourceBranch targetBranch)
    (hzero : reallocCopyBytes oldExtent 0 = 0) :
    memCopyApply snapshot targetStart (reallocCopyBytes oldExtent 0) ev.components =
      snapshot := by
  have hempty := realloc_zero_copy_components_empty ev hzero
  unfold memCopyApply
  rw [hempty]
  have hbase : clearedCopyBase snapshot targetStart (reallocCopyBytes oldExtent 0) =
      snapshot := by
    unfold clearedCopyBase
    rw [hzero, clearStorageRange_zero_length]
  rw [hbase]
  exact copy_zero_length_no_effect snapshot


/-- Post-copy reallocation recheck: both the old root and the new replacement
root must still satisfy the root shape/live-credential check. -/
private noncomputable def reallocRecheck (state : State) (oldView newView : View)
    (anchor : Nat) : Except ReallocStage Unit :=
  match reallocRootCheck state oldView anchor with
  | .error _ => .error .recheck
  | .ok () =>
      match reallocRootCheck state newView newView.origin.base with
      | .error _ => .error .recheck
      | .ok () => .ok ()

private theorem reallocRecheck_ok {state : State} {oldView newView : View}
    {anchor : Nat}
    (hold : reallocRootCheck state oldView anchor = .ok ())
    (hnew : reallocRootCheck state newView newView.origin.base = .ok ()) :
    reallocRecheck state oldView newView anchor = .ok () := by
  simp [reallocRecheck, hold, hnew]

private def releaseState (state : State) (view : View) (heap' : HeapLocks) : State :=
  { state with
      locks := { state.locks with heap := heap' }
      activeObjects := removeActiveObject state.activeObjects view.identity }

private abbrev ReallocCopyPlan (oldView : View) (count : Nat) (stride : Stride)
    (sourceBranch targetBranch : Nat) :=
  ∀ (post : State) (newView : View),
    Option (CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch)

/-- Unified reallocation operation.  Each stage computes the next state from
the previous stage: allocation produces `post`/`newView`; copy applies the
actual `memCopyApply` over the old/new byte ranges using layout evidence bound
to those ranges; release applies the actual heap lock `release` and
`releaseState`; pool return and publication follow the computed released state.
No stage accepts an externally supplied replacement state. -/
private noncomputable def reallocRun (state : State) (slot : Slot) (oldView : View)
    (anchor : Nat) (headers : PoolMeta) (count : Nat) (stride : Stride)
    (typeZeroSized : Bool) (pool : Option PoolBlock)
    (sourceBranch targetBranch : Nat)
    (copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch) :
    ReallocOutcome :=
  if typeZeroSized then .zeroSized
  else
    match reallocPrecheck state oldView anchor headers with
    | .error stage =>
        if stage = .header then .stopped .header state [.rootChecked]
        else .stopped .root state []
    | .ok () =>
        match headers anchor with
        | none => .stopped .header state [.rootChecked]
        | some recorded =>
            match allocRun state slot count stride false pool with
            | .zeroSized => .zeroSized
            | .stopped _allocStage allocEvents =>
                .stopped .allocation state
                  [.rootChecked, .headerChecked recorded,
                   .allocationStopped allocEvents]
            | .published post allocEvents =>
                match allocRootView? allocEvents with
                | none =>
                    .stopped .allocation state
                      [.rootChecked, .headerChecked recorded,
                       .allocationStopped allocEvents]
                | some newView =>
                    let copyBytes := reallocCopyBytes oldView.bytes.extent
                      (allocationBytes count stride)
                    let baseEvents :=
                      [.rootChecked, .headerChecked recorded,
                       .allocated allocEvents newView]
                    match copyPlan post newView with
                    | none =>
                        .stopped .copy post
                          (baseEvents ++ [.copyPlanRejected copyBytes])
                    | some ev =>
                        let copiedState := memCopyApply post
                          (View.absAddress newView) copyBytes ev.components
                        let copiedEvents :=
                          baseEvents ++ [.copied copyBytes copiedState]
                        match reallocRecheck copiedState oldView newView anchor with
                        | .error _ =>
                            .stopped .recheck copiedState
                              (copiedEvents ++ [.rootRecheckFailed])
                        | .ok () =>
                            match oldView.token with
                            | .heap oldToken =>
                                match release copiedState.locks.heap oldToken with
                                | none =>
                                    .stopped .releaseLock copiedState
                                      (copiedEvents ++ [.rootRechecked,
                                        .lockReleaseFailed oldView])
                                | some heap' =>
                                    let releasedState :=
                                      releaseState copiedState oldView heap'
                                    let releaseEvents :=
                                      copiedEvents ++ [.rootRechecked,
                                        .lockReleased oldView releasedState]
                                    .published releasedState newView
                                      (releaseEvents ++ [.poolReleased anchor,
                                        .published newView releasedState])
                            | _ =>
                                .stopped .releaseLock copiedState
                                  (copiedEvents ++ [.rootRechecked,
                                    .lockReleaseFailed oldView])

private theorem reallocRun_zero_sized {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch} :
    reallocRun state slot oldView anchor headers count stride true pool
        sourceBranch targetBranch copyPlan =
      .zeroSized := by
  simp [reallocRun]

private theorem reallocRun_root_rejected {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    (hpre : reallocPrecheck state oldView anchor headers = .error .root) :
    reallocRun state slot oldView anchor headers count stride false pool
        sourceBranch targetBranch copyPlan =
      .stopped .root state [] := by
  unfold reallocRun
  simp only [Bool.false_eq_true, ite_false, hpre]
  rfl

private theorem reallocRun_header_rejected {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    (hpre : reallocPrecheck state oldView anchor headers = .error .header) :
    reallocRun state slot oldView anchor headers count stride false pool
        sourceBranch targetBranch copyPlan =
      .stopped .header state [.rootChecked] := by
  unfold reallocRun
  simp only [Bool.false_eq_true, ite_false, hpre]
  rfl

private theorem reallocRun_allocation_stopped {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {allocStage : AllocStage} {allocEvents : List AllocEvent}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false pool =
      .stopped allocStage allocEvents) :
    reallocRun state slot oldView anchor headers count stride false pool
        sourceBranch targetBranch copyPlan =
      .stopped .allocation state
        [.rootChecked, .headerChecked recorded, .allocationStopped allocEvents] := by
  unfold reallocRun
  simp only [Bool.false_eq_true, ite_false, hpre, hheader, halloc]

private abbrev ReallocPublishedOutcome
    (state : State) (slot : Slot) (oldView : View) (anchor : Nat)
    (headers : PoolMeta) (count : Nat) (stride : Stride) (block : PoolBlock)
    (sourceBranch targetBranch : Nat)
    (copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch)
    (recorded : Nat) (post : State) (allocEvents : List AllocEvent)
    (newView : View)
    (ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch)
    (heap' : HeapLocks) : Prop :=
  let copied := memCopyApply post (View.absAddress newView)
    (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
    ev.components
  let finalState := releaseState copied oldView heap'
  reallocRun state slot oldView anchor headers count stride false (some block)
      sourceBranch targetBranch copyPlan =
    .published finalState newView
      [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
       .copied (reallocCopyBytes oldView.bytes.extent
         (allocationBytes count stride)) copied,
       .rootRechecked, .lockReleased oldView finalState,
       .poolReleased anchor, .published newView finalState]

private abbrev ReallocLockFailureOutcome
    (state : State) (slot : Slot) (oldView : View) (anchor : Nat)
    (headers : PoolMeta) (count : Nat) (stride : Stride) (block : PoolBlock)
    (sourceBranch targetBranch : Nat)
    (copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch)
    (recorded : Nat) (post : State) (allocEvents : List AllocEvent)
    (newView : View)
    (ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch) : Prop :=
  (∀ (finalState : State) (view : View) (events : List ReallocEvent),
    reallocRun state slot oldView anchor headers count stride false (some block)
      sourceBranch targetBranch copyPlan ≠ .published finalState view events) ∧
  ∃ copied : State,
    copied = memCopyApply post (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      ev.components ∧
    reallocRun state slot oldView anchor headers count stride false (some block)
      sourceBranch targetBranch copyPlan =
      .stopped .releaseLock copied
        [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
         .copied (reallocCopyBytes oldView.bytes.extent
           (allocationBytes count stride)) copied,
         .rootRechecked, .lockReleaseFailed oldView]


private theorem reallocRun_published {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {block : PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent}
    {newView : View} {ev : CopyLayoutEvidence post (View.absAddress oldView)
      (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch}
    {heap' : HeapLocks} {oldToken : HeapToken}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = some ev)
    (hrecheck : reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok ())
    (htoken : oldView.token = .heap oldToken)
    (hrelease : release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = some heap') :
    ReallocPublishedOutcome state slot oldView anchor headers count stride block
      sourceBranch targetBranch copyPlan recorded post allocEvents newView ev heap' := by
  unfold ReallocPublishedOutcome
  unfold reallocRun
  simp [Bool.false_eq_true, hpre, hheader, halloc, hview,
    hplan, hrecheck, htoken, hrelease]

private theorem issue_preserves_active_heap_live {state : State} {slot : Slot}
    {heap' : HeapLocks} {issued : HeapToken}
    (hinv : Inv state) (hissue : issue state.locks.heap slot = some (heap', issued))
    {object : Object} (hactive : object ∈ state.activeObjects)
    {token : HeapToken} (hobj : object.token = .heap token) :
    heapLive heap' token := by
  have ha := hinv.activeLive object hactive
  unfold ObjectActive at ha
  rw [hobj] at ha
  rcases ha with ⟨hlive, hinuse⟩
  unfold live heapLive at hlive
  obtain ⟨key, hfree, hadv, hslot, hheap'⟩ := issue_result hissue
  have hne : token.slot ≠ slot := by
    intro heq
    have hbad : SlotState.inUse token.key = SlotState.free key := by
      rw [← hinuse, heq, hfree]
    cases hbad
  rw [hheap']
  unfold heapLive
  unfold setSlot
  simp [hne, hlive]

private theorem allocRun_published_old_token_live
    {state : State} {slot : Slot} {count : Nat} {stride : Stride}
    {block : PoolBlock} {heap' : HeapLocks} {newToken : HeapToken}
    {post : State} {events : List AllocEvent}
    {oldView : View} {oldToken : HeapToken}
    (hinv : Inv state) (havail : pointerAvailable state oldView)
    (htoken : oldView.token = .heap oldToken)
    (hlive : live state.locks (.heap oldToken))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', newToken))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    live post.locks (.heap oldToken) := by
  rcases inv_pointerAvailable_sourced hinv havail with ⟨object, hmem, hident⟩
  have hobjToken : object.token = .heap oldToken := by
    have h := congrArg (fun id : ObjectId => id.token) hident
    simpa [Object.identity, View.identity, htoken] using h
  have hkey : oldToken.key.val = (state.locks.heap oldToken.slot).key.val := by
    have h := hlive
    unfold live heapLive at h
    exact (congrArg (fun key : Key => key.val) h).symm
  have hactive : object ∈ state.activeObjects :=
    inv_heap_live_active hinv hmem hobjToken hkey
  have hnewLive : heapLive heap' oldToken :=
    issue_preserves_active_heap_live hinv hissue hactive hobjToken
  have heq := allocRun_published (state := state) (slot := slot) (count := count)
    (stride := stride) (block := block) (heap' := heap') (token := newToken)
    hsize hcap hissue
  dsimp only at heq
  rw [hres] at heq
  simp only [AllocResult.published.injEq] at heq
  obtain ⟨hpost, _⟩ := heq
  rw [hpost]
  unfold allocHeapPost
  simpa [live] using hnewLive

private theorem reallocRootCheck_blockHeapView {state : State} {block : PoolBlock}
    {token : HeapToken} {requested : Nat} {hcap : requested ≤ block.capacity}
    {hfit : fitsExtent32 requested}
    (hlive : live state.locks (.heap token)) :
    reallocRootCheck state (blockHeapView block token requested hcap hfit)
      (blockHeapView block token requested hcap hfit).origin.base = .ok () := by
  simp [reallocRootCheck, blockHeapView, initialHeapView, initialView,
    View.origin, hlive]

private theorem issue_new_slot_ne_of_live_active {state : State} {slot : Slot}
    {heap' : HeapLocks} {newToken : HeapToken}
    (hinv : Inv state) (hissue : issue state.locks.heap slot = some (heap', newToken))
    {object : Object} (hactive : object ∈ state.activeObjects)
    {oldToken : HeapToken} (hobj : object.token = .heap oldToken) :
    newToken.slot ≠ oldToken.slot := by
  have ha := hinv.activeLive object hactive
  unfold ObjectActive at ha
  rw [hobj] at ha
  rcases ha with ⟨_, hinuse⟩
  have hinuse' : state.locks.heap oldToken.slot = SlotState.inUse oldToken.key := by
    simpa using hinuse
  obtain ⟨key, hfree, hadv, hslotNew, hheap'⟩ := issue_result hissue
  intro heq
  have hslotEq : oldToken.slot = slot := heq.symm.trans hslotNew
  rw [hslotEq, hfree] at hinuse'
  cases hinuse'

private structure ReallocRecheckFacts (state post copiedState : State)
    (oldView newView : View) (anchor : Nat)
    (newToken : HeapToken) : Prop where
  result : reallocRecheck copiedState oldView newView anchor = .ok ()
  oldRoot : reallocRootCheck copiedState oldView anchor = .ok ()
  newRoot : reallocRootCheck copiedState newView newView.origin.base = .ok ()
  oldRootZero : oldView.rootOffset = 0
  postOldLive : live post.locks oldView.token
  copiedOldLive : live copiedState.locks oldView.token
  postNewLive : live post.locks (.heap newToken)
  copiedNewLive : live copiedState.locks (.heap newToken)
  newViewToken : newView.token = .heap newToken
  newSlotNeOld : ∀ {oldToken : HeapToken}, oldView.token = .heap oldToken →
    newToken.slot ≠ oldToken.slot

private theorem reallocRecheck_facts_after_copy
    {state : State} {slot : Slot} {oldView newView : View} {anchor : Nat}
    {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
    {sourceBranch targetBranch : Nat}
    {post : State} {allocEvents : List AllocEvent}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch}
    {heapAfterAlloc : HeapLocks} {newToken : HeapToken}
    (hinv : Inv state) (havail : pointerAvailable state oldView)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heapAfterAlloc, newToken))
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView) :
    ReallocRecheckFacts state post
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components)
      oldView newView anchor newToken := by
  let copyBytes := reallocCopyBytes oldView.bytes.extent (allocationBytes count stride)
  let copiedState := memCopyApply post (View.absAddress newView) copyBytes ev.components
  obtain ⟨origin, oldHeapToken, dataAt, offset, extent, fields, authorized, recorded,
    holdView, hdata, hoff, hbase, hliveOldTok, hmeta, hext⟩ :=
    realloc_precheck_ok_facts hpre
  have htokHeap : oldView.token = .heap oldHeapToken := by
    rw [holdView]
    rfl
  have hrootZero : oldView.rootOffset = 0 := by
    rw [holdView]
    simp [View.rootOffset, hdata, hoff]
  have hlivePostOld : live post.locks (.heap oldHeapToken) :=
    allocRun_published_old_token_live hinv havail htokHeap hliveOldTok
      hsize hcap hissue halloc
  have hlivePostOldView : live post.locks oldView.token := by
    rw [htokHeap]
    exact hlivePostOld
  have hliveCopiedOldHeap : live copiedState.locks (.heap oldHeapToken) := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    exact hlivePostOld
  have hliveCopiedOld : live copiedState.locks oldView.token := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    rw [htokHeap]
    exact hlivePostOld
  have holdRoot : reallocRootCheck copiedState oldView anchor = .ok () := by
    rw [holdView]
    exact reallocRootCheck_ok_of_facts (state := copiedState) (origin := origin)
      (dataAt := dataAt) (offset := offset) (extent := extent)
      (fields := fields) (authorized := authorized) (anchor := anchor)
      (heapToken := oldHeapToken) hdata hoff hbase hliveCopiedOldHeap
  have hlivePostNew : live post.locks (.heap newToken) :=
    allocRun_new_credential_live (hfacts := hfacts) hsize hcap hissue halloc
  have hliveCopiedNew : live copiedState.locks (.heap newToken) := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    exact hlivePostNew
  have hnewEq := allocRun_published_rootView_eq hsize hcap hissue halloc hview
  have hnewRoot : reallocRootCheck copiedState newView newView.origin.base = .ok () := by
    rw [hnewEq]
    exact reallocRootCheck_blockHeapView hliveCopiedNew
  have hnewTokenView : newView.token = .heap newToken := by
    rw [hnewEq]
    rfl
  have hresult := reallocRecheck_ok holdRoot hnewRoot
  rcases inv_pointerAvailable_sourced hinv havail with ⟨object, hmem, hident⟩
  have hobjToken : object.token = .heap oldHeapToken := by
    have h := congrArg (fun id : ObjectId => id.token) hident
    simpa [Object.identity, View.identity, htokHeap] using h
  have hkeyOld : oldHeapToken.key.val =
      (state.locks.heap oldHeapToken.slot).key.val := by
    have h := hliveOldTok
    unfold live heapLive at h
    exact (congrArg (fun key : Key => key.val) h).symm
  have hobjActive : object ∈ state.activeObjects :=
    inv_heap_live_active hinv hmem hobjToken hkeyOld
  have hneHeap : newToken.slot ≠ oldHeapToken.slot :=
    issue_new_slot_ne_of_live_active hinv hissue hobjActive hobjToken
  have hneAll : ∀ {oldToken : HeapToken}, oldView.token = .heap oldToken →
      newToken.slot ≠ oldToken.slot := by
    intro oldToken htoken
    have hEq : oldHeapToken = oldToken := by
      have h := htokHeap.symm.trans htoken
      injection h
    rw [← hEq]
    exact hneHeap
  exact
    { result := hresult
      oldRoot := holdRoot
      newRoot := hnewRoot
      oldRootZero := hrootZero
      postOldLive := hlivePostOldView
      copiedOldLive := hliveCopiedOld
      postNewLive := hlivePostNew
      copiedNewLive := hliveCopiedNew
      newViewToken := hnewTokenView
      newSlotNeOld := hneAll }

private theorem realloc_copy_state_facts
    {state : State} {slot : Slot} {oldView newView : View}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {sourceBranch targetBranch : Nat}
    {post : State} {allocEvents : List AllocEvent}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch}
    {heapAfterAlloc : HeapLocks} {newToken : HeapToken}
    (hinv : Inv state) (hwell : StorageWellFormed state)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heapAfterAlloc, newToken))
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents) :
    Inv post ∧ StorageWellFormed post ∧
      Inv (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) ∧
      StorageWellFormed (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) := by
  obtain ⟨_allocOrigin, _allocView, _horig, _hallocView, _hpostEq, hstepAlloc⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue halloc
  have hpostInv : Inv post :=
    allocRun_published_inv hinv hfacts hsize hcap hissue halloc
  have hpostWell : StorageWellFormed post :=
    storageWellFormed_preserves_step hwell hstepAlloc
  have hcopy := memCopyApply_preserves_plan ev hpostInv hpostWell
  exact ⟨hpostInv, hpostWell, hcopy.1, hcopy.2⟩

private theorem reallocRecheck_after_copy
    {state : State} {slot : Slot} {oldView newView : View} {anchor : Nat}
    {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
    {sourceBranch targetBranch : Nat}
    {post : State} {allocEvents : List AllocEvent}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch}
    {heap' : HeapLocks} {newToken : HeapToken}
    (hinv : Inv state) (havail : pointerAvailable state oldView)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', newToken))
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView) :
    reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok () :=
  (reallocRecheck_facts_after_copy hinv havail hfacts hsize hcap hissue hpre
    halloc hview).result

private theorem reallocRun_copy_rejected {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {block : PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent} {newView : View}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = none) :
    reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
      .stopped .copy post
        [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
         .copyPlanRejected
           (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))] := by
  unfold reallocRun
  simp [Bool.false_eq_true, hpre, hheader, halloc, hview, hplan]

private theorem reallocRun_recheck_rejected {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {block : PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent} {newView : View}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch} {stage : ReallocStage}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = some ev)
    (hrecheck : reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .error stage) :
    reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
      .stopped .recheck
        (memCopyApply post (View.absAddress newView)
          (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
          ev.components)
        [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
         .copied (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
           (memCopyApply post (View.absAddress newView)
             (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
             ev.components),
         .rootRecheckFailed] := by
  unfold reallocRun
  simp [Bool.false_eq_true, hpre, hheader, halloc, hview, hplan, hrecheck]

private theorem reallocRun_lock_release_failed {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {block : PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent} {newView : View}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch} {oldToken : HeapToken}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = some ev)
    (hrecheck : reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok ())
    (htoken : oldView.token = .heap oldToken)
    (hrelease : release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = none) :
    reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
      .stopped .releaseLock
        (memCopyApply post (View.absAddress newView)
          (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
          ev.components)
        [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
         .copied (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
           (memCopyApply post (View.absAddress newView)
             (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
             ev.components),
         .rootRechecked, .lockReleaseFailed oldView] := by
  unfold reallocRun
  simp [Bool.false_eq_true, hpre, hheader, halloc, hview, hplan, hrecheck,
    htoken, hrelease]

private theorem realloc_lock_failure_no_publish {state : State} {slot : Slot}
    {oldView : View} {anchor : Nat} {headers : PoolMeta} {count : Nat}
    {stride : Stride} {block : PoolBlock} {sourceBranch targetBranch : Nat}
    {copyPlan : ReallocCopyPlan oldView count stride sourceBranch targetBranch}
    {recorded : Nat} {post : State} {allocEvents : List AllocEvent} {newView : View}
    {ev : CopyLayoutEvidence post (View.absAddress oldView) (View.absAddress newView)
      (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
      sourceBranch targetBranch} {oldToken : HeapToken}
    (hpre : reallocPrecheck state oldView anchor headers = .ok ())
    (hheader : headers anchor = some recorded)
    (halloc : allocRun state slot count stride false (some block) =
      .published post allocEvents)
    (hview : allocRootView? allocEvents = some newView)
    (hplan : copyPlan post newView = some ev)
    (hrecheck : reallocRecheck
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components) oldView newView anchor = .ok ())
    (htoken : oldView.token = .heap oldToken)
    (hrelease : release
      (memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components).locks.heap oldToken = none) :
    ReallocLockFailureOutcome state slot oldView anchor headers count stride block
      sourceBranch targetBranch copyPlan recorded post allocEvents newView ev := by
  unfold ReallocLockFailureOutcome
  have hout := reallocRun_lock_release_failed hpre hheader halloc hview hplan
    hrecheck htoken hrelease
  refine ⟨?_, ?_⟩
  · intro finalState view events hpub
    rw [hout] at hpub
    cases hpub
  · exact ⟨_, rfl, hout⟩


end YianSafety
