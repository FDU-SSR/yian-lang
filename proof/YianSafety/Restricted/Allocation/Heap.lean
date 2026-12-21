module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Restricted.Address

/-!
# Restricted allocation heap checks and results

Request size checks, pool-block facts, allocator events and `allocRun` plus its
success and failure consequences.  All declarations are private.
-/

namespace YianSafety

private def HEADER_BYTES : Nat := 8

private def HEAP_KEY_LIMIT : Nat := KEY_LIMIT

/-- Physical pool payload: zero-length requests reserve one physical byte while
their logical range remains zero. -/
private def payloadFor (bytes : Nat) : Nat :=
  if bytes = 0 then 1 else bytes

private theorem payloadFor_pos (bytes : Nat) : 1 ≤ payloadFor bytes := by
  unfold payloadFor
  split <;> omega

private theorem payloadFor_zero : payloadFor 0 = 1 := rfl

private def allocationBytes (count : Nat) (stride : Stride) : Nat :=
  count * stride.bytes

private theorem allocationBytes_eq (count : Nat) (stride : Stride) :
    allocationBytes count stride = count * stride.bytes := rfl

private theorem allocSizeCheck_iff (count : Nat) (stride : Stride) :
    count ≤ FAT_HEAP_MAX_BYTES / stride.bytes ↔
      allocationBytes count stride ≤ FAT_HEAP_MAX_BYTES := by
  exact Nat.le_div_iff_mul_le stride.positive

private theorem allocBytes_fitsExtent32 {bytes : Nat}
    (h : bytes ≤ FAT_HEAP_MAX_BYTES) : fitsExtent32 bytes := by
  unfold fitsExtent32
  have hheap : FAT_HEAP_MAX_BYTES ≤ FAT_MAX_EXTENT_BYTES := by
    unfold FAT_HEAP_MAX_BYTES FAT_MAX_EXTENT_BYTES
    decide
  exact Nat.le_trans h hheap

private theorem allocSizeCheck_fits_extent32 {count : Nat} {stride : Stride}
    (h : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes) :
    fitsExtent32 (allocationBytes count stride) :=
  allocBytes_fitsExtent32 ((allocSizeCheck_iff count stride).1 h)

private theorem allocSizeCheck_fails_reachable
    (stride : Stride) :
    ∃ count : Nat, ¬ count ≤ FAT_HEAP_MAX_BYTES / stride.bytes :=
  ⟨FAT_HEAP_MAX_BYTES / stride.bytes + 1, by omega⟩

/-! ## Pool blocks and external facts -/

/-- A pool block: compiler header at `base`, payload at `base + 8`, capacity and
alignment requirement. -/
private structure PoolBlock where
  base : Nat
  capacity : Nat
  alignment : Nat

private def PoolBlock.payload (block : PoolBlock) : Nat :=
  block.base + HEADER_BYTES

private def PoolBlock.aligned (block : PoolBlock) : Prop :=
  AlignedAddress block.payload block.alignment

private theorem PoolBlock.payload_pos (block : PoolBlock) : 0 < block.payload := by
  unfold PoolBlock.payload HEADER_BYTES
  omega

/-- External block facts checked independently of Core state: capacity covers
both the logical request and physical storage, payload alignment holds, and the
payload interval is fresh relative to every active object. -/
private structure PoolBlockFacts (state : State) (block : PoolBlock)
    (requested : Nat) : Prop where
  capacity : requested ≤ block.capacity
  physical : 1 ≤ block.capacity
  aligned : block.aligned
  fresh : ∀ object ∈ state.activeObjects,
    block.payload ≠ object.origin.base ∧
      (requested = 0 ∨ object.origin.requested = 0 ∨
        block.payload + requested ≤ object.origin.base ∨
        object.origin.base + object.origin.requested ≤ block.payload)

private def blockOrigin (block : PoolBlock) (requested : Nat)
    (h : requested ≤ block.capacity) : Origin :=
  { base := block.payload, requested := requested, capacity := block.capacity,
    requested_le_capacity := h }

private theorem blockOrigin_base (block : PoolBlock) (requested : Nat)
    (h : requested ≤ block.capacity) :
    (blockOrigin block requested h).base = block.payload := rfl

private theorem blockOrigin_requested (block : PoolBlock) (requested : Nat)
    (h : requested ≤ block.capacity) :
    (blockOrigin block requested h).requested = requested := rfl

private theorem blockOrigin_capacity (block : PoolBlock) (requested : Nat)
    (h : requested ≤ block.capacity) :
    (blockOrigin block requested h).capacity = block.capacity := rfl

private theorem blockFacts_freshOrigin {state : State} {block : PoolBlock}
    {requested : Nat} (hf : PoolBlockFacts state block requested) :
    FreshOrigin state (blockOrigin block requested hf.capacity) := by
  intro object hmem
  have hfr := hf.fresh object hmem
  constructor
  · intro hEq
    have hbase : (blockOrigin block requested hf.capacity).base = object.origin.base := by
      simpa using congrArg (fun origin : Origin => origin.base) hEq
    exact hfr.1 (by simpa [blockOrigin] using hbase)
  · unfold OriginsDisjoint
    simp only [blockOrigin]
    exact hfr.2

private def blockHeapView (block : PoolBlock) (token : HeapToken)
    (requested : Nat) (hcap : requested ≤ block.capacity)
    (hfit : fitsExtent32 requested) : View :=
  initialHeapView (blockOrigin block requested hcap) token hfit

private theorem blockHeapView_scope (block : PoolBlock) (token : HeapToken)
    (requested : Nat) (hcap : requested ≤ block.capacity)
    (hfit : fitsExtent32 requested) :
    (blockHeapView block token requested hcap hfit).origin =
        blockOrigin block requested hcap ∧
      (blockHeapView block token requested hcap hfit).token = .heap token ∧
      (blockHeapView block token requested hcap hfit).rootOffset = 0 ∧
      (blockHeapView block token requested hcap hfit).bytes =
        { start := 0, extent := requested } ∧
      Within { start := 0, extent := requested }
        (blockOrigin block requested hcap).userRange := by
  unfold blockHeapView initialHeapView initialView
  refine ⟨rfl, rfl, rfl, rfl, ?_⟩
  exact within_refl _

private theorem blockHeapView_zero_extent (block : PoolBlock) (token : HeapToken)
    (hcap : 0 ≤ block.capacity) (hfit : fitsExtent32 0) :
    (blockHeapView block token 0 hcap hfit).bytes =
      { start := 0, extent := 0 } :=
  (blockHeapView_scope block token 0 hcap hfit).2.2.2.1

private theorem blockHeapView_authorized {block : PoolBlock} {token : HeapToken}
    {requested : Nat} {hcap : requested ≤ block.capacity}
    {hfit : fitsExtent32 requested} :
    Within { start := 0, extent := requested }
      (blockOrigin block requested hcap).userRange :=
  (blockHeapView_scope block token requested hcap hfit).2.2.2.2

/-- Lock issue facts: the new credential is live in the updated heap and other
slots are unchanged. -/
private theorem issue_fresh_live {locks : Locks} {slot : Slot}
    {heap' : HeapLocks} {token : HeapToken}
    (hissue : issue locks.heap slot = some (heap', token)) :
    live { locks with heap := heap' } (.heap token) := by
  have h : heapLive heap' token := issue_live hissue
  simpa [live] using h

/-! ## Alloc request checks, events and result -/

private theorem alloc_bytes_zero_request (stride : Stride) :
    allocationBytes 0 stride = 0 := by
  simp [allocationBytes]

private theorem alloc_bytes_product_limit {count : Nat} {stride : Stride}
    (h : ¬ count ≤ FAT_HEAP_MAX_BYTES / stride.bytes) :
    FAT_HEAP_MAX_BYTES < allocationBytes count stride := by
  have h' : ¬ allocationBytes count stride ≤ FAT_HEAP_MAX_BYTES := by
    intro hle
    exact h ((allocSizeCheck_iff count stride).2 hle)
  exact Nat.lt_of_not_le h'

private inductive AllocEvent where
  | sizeChecked (bytes : Nat)
  | poolAcquired (blockBase capacity : Nat)
  | headerWritten (blockBase bytes : Nat)
  | lockIssued (slot : Slot) (token : HeapToken)
  | rootPublished (view : View)

private inductive AllocStage where
  | size
  | pool
  | metadata
  | lock

private inductive AllocResult where
  | zeroSized
  | stopped (stage : AllocStage) (events : List AllocEvent)
  | published (state : State) (events : List AllocEvent)

private def allocHeapPost (state : State) (origin : Origin)
    (heap' : HeapLocks) (token : HeapToken) (view : View) : State :=
  { state with
      locks := { state.locks with heap := heap' }
      objects := initialHeapObject origin token :: state.objects
      activeObjects := initialHeapObject origin token :: state.activeObjects
      values := .pointer view :: state.values
      storage := clearStorageRange state.storage origin.base origin.requested }

private noncomputable def allocRun (state : State) (slot : Slot) (count : Nat)
    (stride : Stride) (typeZeroSized : Bool) (pool : Option PoolBlock) :
    AllocResult :=
  if typeZeroSized then .zeroSized
  else
    let bytes := allocationBytes count stride
    if hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes then
      match pool with
      | none => .stopped .pool [.sizeChecked bytes]
      | some block =>
          if hcap : bytes ≤ block.capacity then
            match issue state.locks.heap slot with
            | none =>
                .stopped .lock
                  [.sizeChecked bytes, .poolAcquired block.base block.capacity]
            | some (heap', token) =>
                let hfit : fitsExtent32 bytes :=
                  allocSizeCheck_fits_extent32 (stride := stride) hsize
                let origin : Origin := blockOrigin block bytes hcap
                let view : View := blockHeapView block token bytes hcap hfit
                .published (allocHeapPost state origin heap' token view)
                  [.sizeChecked bytes,
                   .poolAcquired block.base block.capacity,
                   .lockIssued slot token,
                   .headerWritten block.base bytes,
                   .rootPublished view]
          else
            .stopped .metadata
              [.sizeChecked bytes, .poolAcquired block.base block.capacity]
    else
      .stopped .size []

private theorem allocRun_zero_sized {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock} :
    allocRun state slot count stride true pool = .zeroSized := by
  simp [allocRun]

private theorem allocRun_size_rejected {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {pool : Option PoolBlock}
    (hsize : ¬ count ≤ FAT_HEAP_MAX_BYTES / stride.bytes) :
    allocRun state slot count stride false pool = .stopped .size [] := by
  unfold allocRun
  simp only [Bool.false_eq_true, ite_false, hsize, dite_false]

private theorem allocRun_pool_exhausted {state : State} {slot : Slot} {count : Nat}
    {stride : Stride}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes) :
    allocRun state slot count stride false none =
      .stopped .pool [.sizeChecked (allocationBytes count stride)] := by
  unfold allocRun
  simp only [Bool.false_eq_true, ite_false, hsize, dite_true]

private theorem allocRun_metadata_stopped {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {block : PoolBlock}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : ¬ allocationBytes count stride ≤ block.capacity) :
    allocRun state slot count stride false (some block) =
      .stopped .metadata
        [.sizeChecked (allocationBytes count stride),
         .poolAcquired block.base block.capacity] := by
  unfold allocRun
  simp only [Bool.false_eq_true, ite_false, hsize, dite_true]
  rw [dite_eq_right hcap]

private theorem allocRun_lock_exhausted {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {block : PoolBlock}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = none) :
    allocRun state slot count stride false (some block) =
      .stopped .lock
        [.sizeChecked (allocationBytes count stride),
         .poolAcquired block.base block.capacity] := by
  unfold allocRun
  simp only [Bool.false_eq_true, ite_false, hsize, dite_true,
    hcap, dite_true, hissue]

private theorem allocRun_published {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {block : PoolBlock} {heap' : HeapLocks} {token : HeapToken}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token)) :
    let bytes := allocationBytes count stride
    let hfit : fitsExtent32 bytes := allocSizeCheck_fits_extent32 (stride := stride) hsize
    let origin := blockOrigin block bytes hcap
    let view := blockHeapView block token bytes hcap hfit
    allocRun state slot count stride false (some block) =
      .published (allocHeapPost state origin heap' token view)
        [.sizeChecked bytes,
         .poolAcquired block.base block.capacity,
         .lockIssued slot token,
         .headerWritten block.base bytes,
         .rootPublished view] := by
  intro bytes hfit origin view
  unfold allocRun
  simp only [Bool.false_eq_true, ite_false, hsize, dite_true,
    hcap, dite_true, hissue]
  rfl

/-! ## Allocation success consequences -/

private theorem allocRun_published_core_step {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ (origin : Origin) (view : View),
      origin = blockOrigin block (allocationBytes count stride) hcap ∧
      view = blockHeapView block token (allocationBytes count stride) hcap
        (allocSizeCheck_fits_extent32 (stride := stride) hsize) ∧
      post = allocHeapPost state origin heap' token view ∧
      Step state (.allocHeap slot origin) (.ok post (.allocateHeap origin (.heap token))) := by
  let bytes := allocationBytes count stride
  let hfit := allocSizeCheck_fits_extent32 (stride := stride) hsize
  let origin := blockOrigin block bytes hcap
  let view := blockHeapView block token bytes hcap hfit
  have hresEq := allocRun_published (state := state) (slot := slot)
    (count := count) (stride := stride) (block := block)
    (heap' := heap') (token := token) hsize hcap hissue
  have hpost : post = allocHeapPost state origin heap' token view := by
    have h1 := hresEq
    dsimp only at h1
    rw [hres] at h1
    simp only [AllocResult.published.injEq] at h1
    exact h1.1
  have hfresh : FreshOrigin state origin := by
    have hfr := blockFacts_freshOrigin hfacts
    simpa [origin, blockOrigin] using hfr
  have hstep : Step state (.allocHeap slot origin)
      (.ok post (.allocateHeap origin (.heap token))) := by
    have basic := Step.allocHeap_ok (state := state) (slot := slot)
      (origin := origin) (heap' := heap') (token := token)
      (by simpa [origin, blockOrigin] using hfit) hfresh hissue
    -- basic target state matches allocHeapPost
    have htarget : allocHeapPost state origin heap' token view =
        { state with
          locks := { state.locks with heap := heap' }
          objects := initialHeapObject origin token :: state.objects
          activeObjects := initialHeapObject origin token :: state.activeObjects
          values := .pointer (initialHeapView origin token
              (by simpa [origin, blockOrigin] using hfit)) :: state.values
          storage := clearStorageRange state.storage origin.base origin.requested } := rfl
    have hviewEq : initialHeapView origin token
        (by simpa [origin, blockOrigin] using hfit) = view := rfl
    rw [hpost]
    simpa [allocHeapPost, hviewEq] using basic
  exact ⟨origin, view, rfl, rfl, hpost, hstep⟩

private theorem allocRun_published_inv {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hinv : Inv state)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    Inv post := by
  obtain ⟨origin, view, _, _, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  rw [hpost] at hstep ⊢
  exact allocHeap_preserves_inv hinv hstep

private theorem allocRun_new_view_scope {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ view : View, Value.pointer view ∈ post.values := by
  obtain ⟨origin, view, _, hview, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  refine ⟨view, ?_⟩
  rw [hpost]
  simp [allocHeapPost]

private theorem blockHeapView_range (block : PoolBlock) (token : HeapToken)
    (requested : Nat) (hcap : requested ≤ block.capacity)
    (hfit : fitsExtent32 requested) :
    (blockHeapView block token requested hcap hfit).bytes =
        { start := 0, extent := requested } ∧
      Within { start := 0, extent := requested }
        (blockOrigin block requested hcap).userRange ∧
      (requested = 0 →
        (blockHeapView block token requested hcap hfit).bytes.extent = 0) := by
  have hscope := blockHeapView_scope block token requested hcap hfit
  refine ⟨hscope.2.2.2.1, hscope.2.2.2.2, ?_⟩
  intro hzero
  rw [hscope.2.2.2.1]
  exact hzero

private theorem allocRun_no_old_cell_inherited {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events)
    {addr : Nat} {cell : Cell}
    (hpostCell : post.storage addr = some cell) :
    ¬ (block.payload ≤ addr ∧
        addr < block.payload + allocationBytes count stride) := by
  obtain ⟨origin, view, horig, _, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  have horiginBase : origin.base = block.payload := by
    rw [horig]
    rfl
  have horiginReq : origin.requested = allocationBytes count stride := by
    rw [horig]
    rfl
  rw [hpost] at hpostCell
  unfold allocHeapPost at hpostCell
  rcases clearStorageRange_eq_some_cases hpostCell with ⟨hnotInside, _⟩
  intro hbad
  apply hnotInside
  constructor
  · rw [horiginBase]; exact hbad.1
  · rw [horiginBase, horiginReq]; exact hbad.2

private theorem allocRun_other_objects_preserved {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    (∀ object ∈ state.objects, object ∈ post.objects) ∧
      (∀ object ∈ state.activeObjects, object ∈ post.activeObjects) := by
  obtain ⟨origin, view, _, _, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  constructor
  · intro object hmem
    rw [hpost]
    exact List.mem_cons.mpr (Or.inr hmem)
  · intro object hmem
    rw [hpost]
    exact List.mem_cons.mpr (Or.inr hmem)


private theorem allocRun_fresh_identity {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hinv : Inv state)
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ (origin : Origin) (view : View),
      origin = blockOrigin block (allocationBytes count stride) hcap ∧
      view = blockHeapView block token (allocationBytes count stride) hcap
        (allocSizeCheck_fits_extent32 (stride := stride) hsize) ∧
      (∀ object ∈ state.objects,
        (initialHeapObject origin token).identity ≠ object.identity) ∧
      (∀ object ∈ state.activeObjects, object.token ≠ .heap token) := by
  obtain ⟨origin, view, horig, hview, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  refine ⟨origin, view, horig, hview, ?_, ?_⟩
  · intro object hmem
    rw [horig]
    exact new_heap_identity_distinct hissue hinv.heapHistory hmem
  · intro object hmem heq
    exact new_heap_not_same_token_active hissue hinv.activeLive hmem heq

private theorem allocRun_new_credential_live {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    live post.locks (.heap token) := by
  obtain ⟨origin, view, _, _, hpost, hstep⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue hres
  rw [hpost]
  unfold allocHeapPost
  exact issue_fresh_live hissue

private theorem allocRun_zero_request {state : State} {slot : Slot} {count : Nat}
    {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hzero : allocationBytes count stride = 0)
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ view : View,
      Value.pointer view ∈ post.values ∧ view.bytes.extent = 0 ∧
        1 ≤ block.capacity ∧
        block.payload =
          (blockOrigin block (allocationBytes count stride) hcap).base := by
  obtain ⟨origin, view, horig, hview, hpost, hstep⟩ :=
    allocRun_published_core_step (hfacts := hfacts) (hsize := hsize)
      (hcap := hcap) (hissue := hissue) (hres := hres)
  have hscope := blockHeapView_scope block token (allocationBytes count stride) hcap
    (allocSizeCheck_fits_extent32 (stride := stride) hsize)
  refine ⟨view, ?_, ?_, hfacts.physical, ?_⟩
  · rw [hpost]
    simp [allocHeapPost]
  · rw [hview]
    rw [hscope.2.2.2.1]
    exact hzero
  · exact (blockOrigin_base block (allocationBytes count stride) hcap).symm

private def allocRootView? : List AllocEvent → Option View
  | [] => none
  | .rootPublished view :: _ => some view
  | _ :: rest => allocRootView? rest

private theorem blockHeapView_absAddress (block : PoolBlock) (token : HeapToken)
    (requested : Nat) (hcap : requested ≤ block.capacity)
    (hfit : fitsExtent32 requested) :
    View.absAddress (blockHeapView block token requested hcap hfit) = block.payload := by
  have hscope := blockHeapView_scope block token requested hcap hfit
  unfold View.absAddress
  rw [hscope.1, hscope.2.2.1]
  simp only [Nat.add_zero]
  rfl

private theorem allocRun_published_rootView {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ view : View,
      allocRootView? events = some view ∧
      view = blockHeapView block token (allocationBytes count stride) hcap
        (allocSizeCheck_fits_extent32 (stride := stride) hsize) := by
  have heq := allocRun_published (state := state) (slot := slot) (count := count)
    (stride := stride) (block := block) (heap' := heap') (token := token)
    hsize hcap hissue
  dsimp only at heq
  rw [hres] at heq
  simp only [AllocResult.published.injEq] at heq
  obtain ⟨_, hevents⟩ := heq
  refine ⟨blockHeapView block token (allocationBytes count stride) hcap
      (allocSizeCheck_fits_extent32 (stride := stride) hsize), ?_, rfl⟩
  rw [hevents]
  rfl

private theorem allocRun_published_event_order {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    ∃ (origin : Origin) (view : View),
      origin = blockOrigin block (allocationBytes count stride) hcap ∧
      view = blockHeapView block token (allocationBytes count stride) hcap
        (allocSizeCheck_fits_extent32 (stride := stride) hsize) ∧
      events = [.sizeChecked (allocationBytes count stride),
                .poolAcquired block.base block.capacity,
                .lockIssued slot token,
                .headerWritten block.base (allocationBytes count stride),
                .rootPublished view] := by
  have heq := allocRun_published (state := state) (slot := slot) (count := count)
    (stride := stride) (block := block) (heap' := heap') (token := token)
    hsize hcap hissue
  dsimp only at heq
  rw [hres] at heq
  simp only [AllocResult.published.injEq] at heq
  obtain ⟨_, hevents⟩ := heq
  refine ⟨blockOrigin block (allocationBytes count stride) hcap,
    blockHeapView block token (allocationBytes count stride) hcap
      (allocSizeCheck_fits_extent32 (stride := stride) hsize), rfl, rfl, ?_⟩
  exact hevents

private theorem allocRun_published_rootView_eq {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    {newView : View}
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events)
    (hview : allocRootView? events = some newView) :
    newView = blockHeapView block token (allocationBytes count stride) hcap
      (allocSizeCheck_fits_extent32 (stride := stride) hsize) := by
  obtain ⟨view, hroot, hveq⟩ := allocRun_published_rootView hsize hcap hissue hres
  have hnv : newView = view := Option.some.inj (hview.symm.trans hroot)
  exact hnv.trans hveq

private def AllocPublishedContract (state : State) (slot : Slot) (count : Nat)
    (stride : Stride) (block : PoolBlock) (token : HeapToken)
    (post : State) (events : List AllocEvent) : Prop :=
  ∃ (origin : Origin) (view : View),
    Step state (.allocHeap slot origin)
        (.ok post (.allocateHeap origin (.heap token))) ∧
    events = [.sizeChecked (allocationBytes count stride),
              .poolAcquired block.base block.capacity,
              .lockIssued slot token,
              .headerWritten block.base (allocationBytes count stride),
              .rootPublished view] ∧
    view.origin = origin ∧ view.token = .heap token ∧
    view.bytes = { start := 0, extent := allocationBytes count stride }

private theorem allocRun_published_contract {state : State} {slot : Slot}
    {count : Nat} {stride : Stride} {block : PoolBlock}
    {heap' : HeapLocks} {token : HeapToken} {post : State} {events : List AllocEvent}
    (hfacts : PoolBlockFacts state block (allocationBytes count stride))
    (hsize : count ≤ FAT_HEAP_MAX_BYTES / stride.bytes)
    (hcap : allocationBytes count stride ≤ block.capacity)
    (hissue : issue state.locks.heap slot = some (heap', token))
    (hres : allocRun state slot count stride false (some block) =
      .published post events) :
    AllocPublishedContract state slot count stride block token post events := by
  obtain ⟨origin, view, horig, hview, hevents⟩ :=
    allocRun_published_event_order hsize hcap hissue hres
  have hstep : Step state (.allocHeap slot origin)
      (.ok post (.allocateHeap origin (.heap token))) := by
    obtain ⟨o2, _v2, ho2, _hv2, _hpost2, hstep2⟩ :=
      allocRun_published_core_step hfacts hsize hcap hissue hres
    have ho : o2 = origin := ho2.trans horig.symm
    subst o2
    rw [← horig] at hstep2
    exact hstep2
  refine ⟨origin, view, hstep, hevents, ?_, ?_, ?_⟩
  · rw [hview]
    exact (blockHeapView_scope block token (allocationBytes count stride)
      hcap (allocSizeCheck_fits_extent32 (stride := stride) hsize)).1.trans
      horig.symm
  · rw [hview]
    exact (blockHeapView_scope block token (allocationBytes count stride)
      hcap (allocSizeCheck_fits_extent32 (stride := stride) hsize)).2.1
  · rw [hview]
    exact (blockHeapView_scope block token (allocationBytes count stride)
      hcap (allocSizeCheck_fits_extent32 (stride := stride) hsize)).2.2.2.1

end YianSafety
