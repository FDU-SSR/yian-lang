module

import all YianSafety.Core.Safety
import all YianSafety.Provenance.Closure
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.Initialization
import all YianSafety.Restricted.Copy
import all YianSafety.Restricted.Views

/-!
# Restricted allocation and reallocation contracts

Allocation checks, pool-block facts, header metadata and staged failure
prefixes for `Alloc` and `Realloc`.  The lean model derives the checked core
`Step.allocHeap`/`Step.release` relations from block, lock and metadata facts.
All declarations are private.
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


/-! ## Reallocation copy transfer and staged outcomes -/

private theorem applyCopyComponent_locks (state : State) (c : CopyComponent) :
    (applyCopyComponent state c).locks = state.locks := rfl

private theorem applyCopyComponent_values (state : State) (c : CopyComponent) :
    (applyCopyComponent state c).values = state.values := rfl

private theorem applyCopyComponents_locks (state : State)
    (components : List CopyComponent) :
    (applyCopyComponents state components).locks = state.locks := by
  induction components generalizing state with
  | nil => rfl
  | cons c rest ih =>
      exact (ih (state := applyCopyComponent state c)).trans rfl

private theorem applyCopyComponents_values (state : State)
    (components : List CopyComponent) :
    (applyCopyComponents state components).values = state.values := by
  induction components generalizing state with
  | nil => rfl
  | cons c rest ih =>
      exact (ih (state := applyCopyComponent state c)).trans rfl

private theorem memCopyApply_locks (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).locks = snapshot.locks := by
  unfold memCopyApply
  exact (applyCopyComponents_locks _ _).trans rfl

private theorem memCopyApply_values (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).values = snapshot.values := by
  unfold memCopyApply
  exact (applyCopyComponents_values _ _).trans rfl

private theorem memCopyApply_objects (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).objects = snapshot.objects := by
  unfold memCopyApply
  exact (applyCopyComponents_objects _ _).trans rfl

private theorem realloc_copy_preserves_inv_and_well {snapshot : State}
    {oldStart newStart oldExtent newExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart newStart
      (reallocCopyBytes oldExtent newExtent) sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot) :
    Inv (memCopyApply snapshot newStart (reallocCopyBytes oldExtent newExtent)
        ev.components) ∧
      StorageWellFormed (memCopyApply snapshot newStart
        (reallocCopyBytes oldExtent newExtent) ev.components) :=
  memCopyApply_preserves_plan ev hinv hwell

private theorem realloc_copy_source_and_target_bounded {snapshot : State}
    {oldStart newStart oldExtent newExtent sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot oldStart newStart
      (reallocCopyBytes oldExtent newExtent) sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.source.address, extent := c.cell.content.width }
        { start := oldStart, extent := reallocCopyBytes oldExtent newExtent } ∧
      Within { start := c.target.address, extent := c.target.byteCount }
        { start := newStart, extent := reallocCopyBytes oldExtent newExtent } :=
  ⟨evidence_components_source_within ev hc, evidence_components_target_within ev hc⟩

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
    let copyBytes := reallocCopyBytes oldView.bytes.extent
      (allocationBytes count stride)
    let copiedState := memCopyApply post (View.absAddress newView)
      copyBytes ev.components
    let releasedState := releaseState copiedState oldView heap'
    reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
      .published releasedState newView
        [.rootChecked, .headerChecked recorded,
         .allocated allocEvents newView,
         .copied copyBytes copiedState,
         .rootRechecked,
         .lockReleased oldView releasedState,
         .poolReleased anchor,
         .published newView releasedState] := by
  intro copyBytes copiedState releasedState
  unfold reallocRun
  simp [Bool.false_eq_true, hpre, hheader, halloc, hview,
    hplan, hrecheck, htoken, hrelease]
  exact ⟨rfl, ⟨⟨rfl, rfl⟩, rfl⟩⟩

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

private theorem reallocRecheck_after_copy
    {state : State} {slot : Slot} {oldView : View} {anchor : Nat}
    {headers : PoolMeta} {count : Nat} {stride : Stride} {block : PoolBlock}
    {sourceBranch targetBranch : Nat}
    {post : State} {allocEvents : List AllocEvent} {newView : View}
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
        ev.components) oldView newView anchor = .ok () := by
  let copyBytes := reallocCopyBytes oldView.bytes.extent (allocationBytes count stride)
  let copiedState := memCopyApply post (View.absAddress newView) copyBytes ev.components
  obtain ⟨origin, oldHeapToken, dataAt, offset, extent, fields, authorized, recorded,
    holdView, hdata, hoff, hbase, hliveOld, hmeta, hext⟩ :=
    realloc_precheck_ok_facts hpre
  have htokOld : oldView.token = .heap oldHeapToken := by
    rw [holdView]
    rfl
  have hlivePostOld : live post.locks (.heap oldHeapToken) :=
    allocRun_published_old_token_live hinv havail htokOld
      (by simpa [htokOld] using hliveOld) hsize hcap hissue halloc
  have hliveCopiedOld : live copiedState.locks (.heap oldHeapToken) := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    exact hlivePostOld
  have holdRoot : reallocRootCheck copiedState oldView anchor = .ok () := by
    rw [holdView]
    exact reallocRootCheck_ok_of_facts (state := copiedState) (origin := origin)
      (dataAt := dataAt) (offset := offset) (extent := extent)
      (fields := fields) (authorized := authorized) (anchor := anchor)
      (heapToken := oldHeapToken) hdata hoff hbase hliveCopiedOld
  have hnewEq := allocRun_published_rootView_eq hsize hcap hissue halloc hview
  have hlivePostNew : live post.locks (.heap newToken) :=
    allocRun_new_credential_live (hfacts := hfacts) hsize hcap hissue halloc
  have hliveCopiedNew : live copiedState.locks (.heap newToken) := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    exact hlivePostNew
  have hnewRoot : reallocRootCheck copiedState newView newView.origin.base = .ok () := by
    rw [hnewEq]
    exact reallocRootCheck_blockHeapView hliveCopiedNew
  exact reallocRecheck_ok holdRoot hnewRoot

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
    (∀ (finalState : State) (view : View) (events : List ReallocEvent),
      reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan ≠ .published finalState view events) ∧
    (∃ copied : State,
      copied = memCopyApply post (View.absAddress newView)
        (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
        ev.components ∧
      reallocRun state slot oldView anchor headers count stride false (some block)
        sourceBranch targetBranch copyPlan =
        .stopped .releaseLock copied
          [.rootChecked, .headerChecked recorded, .allocated allocEvents newView,
           .copied (reallocCopyBytes oldView.bytes.extent (allocationBytes count stride))
             copied, .rootRechecked, .lockReleaseFailed oldView]) := by
  have hout := reallocRun_lock_release_failed hpre hheader halloc hview hplan
    hrecheck htoken hrelease
  refine ⟨?_, ?_⟩
  · intro finalState view events hpub
    rw [hout] at hpub
    cases hpub
  · exact ⟨_, rfl, hout⟩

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
  have hrecheck := reallocRecheck_after_copy (state := state) (slot := slot)
    (oldView := oldView) (anchor := anchor) (headers := headers)
    (count := count) (stride := stride) (block := block)
    (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (post := post) (allocEvents := allocEvents) (newView := newView)
    (ev := ev) (heap' := heapAfterAlloc) (newToken := newToken)
    hinv havail hfacts hsize hcap hissue hpre halloc hview
  have hpub := reallocRun_published (state := state) (slot := slot)
    (oldView := oldView) (anchor := anchor) (headers := headers)
    (count := count) (stride := stride) (block := block)
    (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (copyPlan := copyPlan) (recorded := recorded) (post := post)
    (allocEvents := allocEvents) (newView := newView) (ev := ev)
    (heap' := heapAfterRelease) (oldToken := oldToken)
    hpre hheader halloc hview hplan hrecheck htoken hrelease
  obtain ⟨allocOrigin, allocView, _horig, _hallocView, hpostEq, hstepAlloc⟩ :=
    allocRun_published_core_step hfacts hsize hcap hissue halloc
  have hpostInv : Inv post :=
    allocRun_published_inv hinv hfacts hsize hcap hissue halloc
  have hpostWell : StorageWellFormed post :=
    storageWellFormed_preserves_step hwell hstepAlloc
  have hcopy := realloc_copy_preserves_inv_and_well ev hpostInv hpostWell
  have hcopiedInv : Inv copiedState := hcopy.1
  have hcopiedWell : StorageWellFormed copiedState := hcopy.2
  obtain ⟨origin, oldHeapToken, dataAt, offset, extent, fields, authorized,
    recorded', holdView, hdata, hoff, hbase, hliveOldTok, hmeta', hext'⟩ :=
    realloc_precheck_ok_facts hpre
  have hliveOldView : live state.locks oldView.token := by
    rw [holdView]
    exact hliveOldTok
  have hliveHeapOld : live state.locks (.heap oldToken) := by
    rw [← htoken]
    exact hliveOldView
  have hlivePostOld : live post.locks (.heap oldToken) :=
    allocRun_published_old_token_live hinv havail htoken hliveHeapOld
      hsize hcap hissue halloc
  have hliveCopiedOld : live copiedState.locks oldView.token := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    rw [htoken]
    exact hlivePostOld
  have hroot0 : oldView.rootOffset = 0 := by
    rw [holdView]
    simp [View.rootOffset, hdata, hoff]
  have hreleaseInfo := realloc_publish_obtains_release
    (copiedState := copiedState) (oldView := oldView) (oldToken := oldToken)
    (heap' := heapAfterRelease) hreleaseAvail hroot0 hliveCopiedOld htoken hrelease
  obtain ⟨hstepRelease, hstoreEq, hdeadOld, hactiveEq, hvaluesEq, hobjectsEq⟩ :=
    hreleaseInfo
  have hfinalInv : Inv finalState :=
    release_preserves_inv hcopiedInv hstepRelease
  have hfinalWell : StorageWellFormed finalState :=
    storageWellFormed_preserves_step hcopiedWell hstepRelease
  have hlivePostNew : live post.locks (.heap newToken) :=
    allocRun_new_credential_live (hfacts := hfacts) hsize hcap hissue halloc
  have hliveCopiedNew : live copiedState.locks (.heap newToken) := by
    dsimp only [copiedState]
    rw [memCopyApply_locks]
    exact hlivePostNew
  rcases inv_pointerAvailable_sourced hinv havail with ⟨object, hmem, hident⟩
  have hobjToken : object.token = .heap oldToken := by
    have h := congrArg (fun id : ObjectId => id.token) hident
    simpa [Object.identity, View.identity, htoken] using h
  have hkeyOld : oldToken.key.val =
      (state.locks.heap oldToken.slot).key.val := by
    have h := hliveHeapOld
    unfold live heapLive at h
    exact (congrArg (fun key : Key => key.val) h).symm
  have hobjActive : object ∈ state.activeObjects :=
    inv_heap_live_active hinv hmem hobjToken hkeyOld
  have hneSlot : newToken.slot ≠ oldToken.slot :=
    issue_new_slot_ne_of_live_active hinv hissue hobjActive hobjToken
  have hfinalNewLive : live finalState.locks (.heap newToken) := by
    dsimp only [finalState]
    exact release_preserves_other_live (oldView := oldView) hrelease hneSlot
      hliveCopiedNew
  have hnewTokenView : newView.token = .heap newToken := by
    rw [allocRun_published_rootView_eq hsize hcap hissue halloc hview]
    rfl
  have hfinalNewLiveView : live finalState.locks newView.token := by
    rw [hnewTokenView]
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
    ∃ (origin : Origin) (view : View),
      Step state (.allocHeap slot origin)
          (.ok post (.allocateHeap origin (.heap token))) ∧
      events = [.sizeChecked (allocationBytes count stride),
                .poolAcquired block.base block.capacity,
                .lockIssued slot token,
                .headerWritten block.base (allocationBytes count stride),
                .rootPublished view] ∧
      view.origin = origin ∧ view.token = .heap token ∧
      view.bytes = { start := 0, extent := allocationBytes count stride })

private theorem alloc_rule : AllocRule := by
  refine ⟨?_, ?_, ?_⟩
  · intro state slot count stride pool
    exact allocRun_zero_sized
  · intro state slot count stride pool hsize
    exact allocRun_size_rejected hsize
  · intro state slot count stride block heap' token post events
      hfacts hsize hcap hissue hres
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
           .poolReleased anchor, .published newView finalState]) ∧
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
             .rootRechecked, .lockReleaseFailed oldView]) ∧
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
  let pre : State :=
    { initialState with
        locks := { initialState.locks with heap := witnessHeap1 }
        objects := initialHeapObject witnessOrigin witnessToken :: initialState.objects
        activeObjects := initialHeapObject witnessOrigin witnessToken :: initialState.activeObjects
        values := Value.pointer witnessView :: initialState.values
        storage := clearStorageRange initialState.storage witnessOrigin.base witnessOrigin.requested }
  have hreachPre : Reachable pre :=
    Reachable.ok Reachable.initial
      (Step.allocHeap_ok witness_fit witness_fresh witness_issue_alloc)
  have hlivePre : live pre.locks witnessView.token := by
    have h : heapLive witnessHeap1 witnessToken := issue_live witness_issue_alloc
    simpa [pre, witnessView, initialHeapView, initialView, live, View.token,
      witness_view_token] using h
  have hvalPre : pre.values[0]? = some (.pointer witnessView) := by simp [pre]
  have havailPre : pointerAvailable pre witnessView :=
    Or.inl (List.mem_of_getElem? (by simpa using hvalPre))
  have haccessPre1 : accessOK pre witnessView 0 1 := by
    refine ⟨hlivePre, ?_⟩
    unfold witnessView initialHeapView initialView View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    simp [witnessOrigin]
  let unitStride : Stride := ⟨1, by decide, by decide⟩
  let layout1 : FieldLayout :=
    { base := unitStride, fieldOffset := 0, field := unitStride, fits := by decide }
  let oldOwner : ObjectId := { origin := witnessOrigin, token := .heap witnessToken }
  let oldCell : Cell := { owner := oldOwner, content := .scalar 1 8 }
  let snap : State :=
    { pre with storage := setStorageAt pre.storage (witnessView.origin.base + 0) oldCell }
  have hwrite : Step pre (.write witnessView 0 1 (.scalar 1 8))
      (.ok snap (.write witnessView 0 1 (.scalar 1 8))) := by
    apply Step.write_ok (value := .scalar 1 8) (view := witnessView)
      (offset := 0) (byteCount := 1)
    · exact havailPre
    · trivial
    · rfl
    · decide
    · exact haccessPre1
  have hreachSnap : Reachable snap := Reachable.ok hreachPre hwrite
  have hinvPre : Inv pre := reachable_inv hreachPre
  have hinvSnap : Inv snap := write_preserves_inv hinvPre hwrite
  have hwellSnap : StorageWellFormed snap := reachable_storageWellFormed hreachSnap
  have hidView : witnessView.identity = oldOwner := by
    simp [View.identity, witnessView, initialHeapView, initialView, oldOwner,
      View.origin, View.token]
  have hstoredSnap : snap.storage witnessOrigin.base = some oldCell := by
    have h := write_stores_cell hwrite
    have hbase : witnessView.origin.base = witnessOrigin.base := rfl
    simpa [snap, oldCell, oldOwner, hbase, hidView] using h
  have hpreStorageEmpty : pre.storage = emptyStorage := by
    funext address
    simp [pre, initialState, clearStorageRange, emptyStorage]
  have hsnapStorage : snap.storage =
      setStorageAt emptyStorage witnessOrigin.base oldCell := by
    have hbase : witnessView.origin.base = witnessOrigin.base := rfl
    funext address
    simp [snap, hpreStorageEmpty, hbase]
  have hsnapOnly : ∀ address cell, snap.storage address = some cell →
      address = witnessOrigin.base ∧ cell = oldCell := by
    intro address cell h
    have hst : setStorageAt emptyStorage witnessOrigin.base oldCell address = some cell := by
      simpa [hsnapStorage] using h
    have hwidth : oldCell.content.width ≠ 0 := by
      simp [oldCell, Value.width]
    unfold setStorageAt at hst
    simp [hwidth] at hst
    by_cases ha : address = witnessOrigin.base
    · simp [ha] at hst
      exact ⟨ha, hst.symm⟩
    · simp [ha, emptyStorage] at hst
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
      simp only [snap, pre, initialState, List.mem_cons] at hmem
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
      simp [oldCell, Value.width, witnessOrigin, ByteRange.disjoint,
        ByteRange.stop]
    have h := clearStorageRange_outside_some_disjoint (storage := snap.storage)
      (base := newOrigin.base) (length := newOrigin.requested)
      (index := witnessOrigin.base) (old := oldCell) hout hstoredSnap hdisj
    simpa [expectedPost, allocHeapPost, newOrigin] using h
  let srcProj : FieldProjection :=
    { base := witnessOrigin.base, stride := unitStride, layout := layout1,
      baseOffset := 0, index := 0, expected := .scalar, branch := 0,
      alignment := 0 }
  let tgtProj : FieldProjection :=
    { base := newOrigin.base, stride := unitStride, layout := layout1,
      baseOffset := 0, index := 0, expected := .scalar, branch := 0,
      alignment := 0 }
  have hsrcAddr : srcProj.address = witnessOrigin.base := rfl
  have htgtAddr : tgtProj.address = newOrigin.base := rfl
  have hsrcRange : srcProj.range = { start := witnessOrigin.base, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, srcProj, unitStride, layout1]
  have htgtRange : tgtProj.range = { start := newOrigin.base, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, tgtProj, unitStride, layout1]
  have hstoredProj : expectedPost.storage srcProj.address = some oldCell := by
    rw [hsrcAddr]
    exact hstoredExpected
  have hsourceObj : srcProj.TargetObject expectedPost oldCell.owner := by
    refine ⟨initialHeapObject witnessOrigin witnessToken, ?_, ?_, ?_, ?_, ?_⟩
    · simp [expectedPost, allocHeapPost, snap, pre, initialState]
    · simp [oldCell, oldOwner, initialHeapObject, Object.identity,
        witnessOrigin, witnessToken]
    · simp [srcProj, initialHeapObject, witnessOrigin]
    · simp [srcProj, FieldProjection.address, fieldBytes, layout1, unitStride,
        initialHeapObject, witnessOrigin]
    · simp [srcProj, FieldProjection.address, fieldBytes, layout1, unitStride,
        initialHeapObject, witnessOrigin]
  have htargetObj : tgtProj.TargetObject expectedPost
      (initialHeapObject newOrigin newToken).identity := by
    refine ⟨initialHeapObject newOrigin newToken, ?_, ?_, ?_, ?_, ?_⟩
    · simp [expectedPost, allocHeapPost]
    · rfl
    · simp [tgtProj, newOrigin, blockOrigin, initialHeapObject]
    · simp [tgtProj, newOrigin, blockOrigin, initialHeapObject,
        FieldProjection.address, fieldBytes, layout1, unitStride]
    · simp [tgtProj, newOrigin, blockOrigin, initialHeapObject,
        FieldProjection.address, fieldBytes, layout1, unitStride, hrequested]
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
      sourceFit := by simp [comp, srcProj, layout1, unitStride]
      sourceTarget := hsourceObj
      targetAligned := Or.inl rfl
      targetFit := by simp [comp, tgtProj, layout1, unitStride]
      targetObject := htargetObj }
  let entry : CopyEntry :=
    { source := srcProj, target := tgtProj,
      destOwner := (initialHeapObject newOrigin newToken).identity }
  have hget : entry.component? expectedPost 0 0 = some comp := by
    apply entryComponent?_of_ready (snapshot := expectedPost) (sourceBranch := 0)
      (targetBranch := 0) (e := entry) (cell := oldCell)
    · simpa [entry, srcProj] using hstoredProj
    · simpa [entry, comp] using hready
  have hentrySource : ∀ e ∈ [entry],
      Within e.source.range { start := witnessOrigin.base, extent := 24 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    rw [hsrcRange]
    unfold Within ByteRange.stop
    simp [witnessOrigin]
  have hentryTarget : ∀ e ∈ [entry],
      Within e.target.range { start := newOrigin.base, extent := 24 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    rw [htgtRange]
    unfold Within ByteRange.stop
    simp [newOrigin, blockOrigin, block, PoolBlock.payload, HEADER_BYTES]
  have hentryRelative : ∀ e ∈ [entry],
      e.target.address - newOrigin.base =
        e.source.address - witnessOrigin.base := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    simp [entry, srcProj, tgtProj, hsrcAddr, htgtAddr]
  have hentryStride : ∀ e ∈ [entry],
      e.source.stride.bytes = e.target.stride.bytes := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    rfl
  have hentryCoverage : ∀ address cell,
      StoredSourceCell expectedPost witnessOrigin.base 24 address cell →
      ∃ e ∈ [entry],
        e.source.address = address ∧
        e.source.byteCount = cell.content.width ∧
        e.source.expected = cell.content.readKind := by
    intro address cell hq
    rcases hq with ⟨hstoredCell, _hpos, _hwithin⟩
    have hcell := hexpectedOnly address cell hstoredCell
    refine ⟨entry, by simp, ?_, ?_, ?_⟩
    · change srcProj.address = address
      rw [hcell.1, hsrcAddr]
    · change srcProj.byteCount = cell.content.width
      rw [hcell.2]
      rfl
    · change ReadKind.scalar = cell.content.readKind
      rw [hcell.2]
      rfl
  have hentryDisjoint : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.target.range b.target.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a; subst b
    exact (hne rfl).elim
  have hentrySourceDisjoint : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.source.range b.source.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a; subst b
    exact (hne rfl).elim
  have hcopyBytesEq : reallocCopyBytes witnessView.bytes.extent
      (allocationBytes count stride) = 24 := by
    simp [reallocCopyBytes, witnessView, initialHeapView, initialView, View.bytes,
      witnessOrigin, count, stride, allocUnitStride, allocationBytes]
  let ev : CopyLayoutEvidence expectedPost (View.absAddress witnessView)
      (View.absAddress newView)
      (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride))
      0 0 :=
    { entries := [entry], entriesNodup := by simp,
      sourceWithin := by
        intro e he
        have h := hentrySource e he
        have hstart : witnessOrigin.base = View.absAddress witnessView := holdAbs.symm
        rw [← hstart, hcopyBytesEq]
        exact h
      targetWithin := by
        intro e he
        have h := hentryTarget e he
        have hstart : newOrigin.base = View.absAddress newView := by
          rw [hnewAbs, hnewBase]
        rw [← hstart, hcopyBytesEq]
        exact h
      relative := by
        intro e he
        have h := hentryRelative e he
        have hs : witnessOrigin.base = View.absAddress witnessView := holdAbs.symm
        have ht : newOrigin.base = View.absAddress newView := by
          rw [hnewAbs, hnewBase]
        rw [← hs, ← ht]
        exact h
      strideMatch := hentryStride,
      sourceCellCoverage := hentryCoverage,
      targetDisjoint := hentryDisjoint,
      sourceDisjoint := hentrySourceDisjoint }
  have hc : comp ∈ ev.components :=
    evidence_entry_collected (ev := ev) (e := entry) (c := comp)
      (by simp [ev]) (by simpa [ev] using hget)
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
  have hliveCopiedOld : live copiedState.locks witnessView.token := by
    have htok : witnessView.token = .heap witnessToken := witness_view_token
    rw [htok]
    unfold live heapLive
    rw [hcopiedLocks]
    simp [heapAfterAlloc, setSlot, witnessHeap1, witnessToken, newSlot,
      witnessSlot, SlotState.key]
  have hliveCopiedNew : live copiedState.locks (.heap newToken) := by
    unfold live heapLive
    rw [hcopiedLocks]
    simp [heapAfterAlloc, newToken, setSlot, witnessHeap1, newSlot, witnessSlot,
      SlotState.key]
  have holdRoot : reallocRootCheck copiedState witnessView witnessOrigin.base = .ok () := by
    rw [witness_view_shape]
    exact reallocRootCheck_ok_of_facts (state := copiedState)
      (origin := witnessOrigin) (dataAt := 0) (offset := 0) (extent := 24)
      (fields := witnessFields) (authorized := witnessAuthorized)
      (anchor := witnessOrigin.base) (heapToken := witnessToken)
      rfl rfl rfl hliveCopiedOld
  have hnewRoot : reallocRootCheck copiedState newView newView.origin.base = .ok () := by
    rw [hnewViewShape]
    simp [reallocRootCheck, View.origin, hliveCopiedNew]
  have hrecheck : reallocRecheck copiedState witnessView newView witnessOrigin.base = .ok () := by
    simp [reallocRecheck, holdRoot, hnewRoot]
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
      simpa [snap] using hmemPre))
    hsize hcap hissue hprecheck rfl hallocEq hview
    hplan witness_view_token hreleaseAvail hrelease
  dsimp only at hcontract
  obtain ⟨_hpubContract, _, _, hfinalInv, hfinalWell, _hstep, _hstore, _hdead,
    _hactive, _hvalues, _hobjects, _hnewlive, hrangeDisjoint, _hcell, _hcoverage,
    _halias, _hself⟩ := hcontract
  have hpub := reallocRun_published (state := snap) (slot := newSlot)
    (oldView := witnessView) (anchor := witnessOrigin.base)
    (headers := fun _ => some 24) (count := count) (stride := stride)
    (block := block) (sourceBranch := 0) (targetBranch := 0)
    (copyPlan := copyPlan) (recorded := 24) (post := expectedPost)
    (allocEvents := allocEvents) (newView := newView) (ev := ev)
    (heap' := heapAfterRelease) (oldToken := witnessToken)
    hprecheck rfl hallocEq hview hplan hrecheck witness_view_token hrelease
  have hevComps : ev.components = [comp] := by
    simp [CopyLayoutEvidence.components, ev, collectCopyComponents, hget]
  have hcopiedTarget : copiedState.storage (View.absAddress newView) =
      some { owner := comp.destOwner, content := comp.cell.content } := by
    dsimp only [copiedState]
    rw [hevComps]
    have hpos : 0 < comp.cell.content.width := CopyComponent.ready_positive hready
    have haddr : comp.target.address = View.absAddress newView := by
      change tgtProj.address = View.absAddress newView
      rw [htgtAddr, hnewAbs, hnewBase]
    change (applyCopyComponents (clearedCopyBase expectedPost
      (View.absAddress newView)
      (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride)))
      [comp]).storage (View.absAddress newView) = _
    simp only [applyCopyComponents]
    rw [← haddr]
    exact applyCopyComponent_self
      (state := clearedCopyBase expectedPost (View.absAddress newView)
        (reallocCopyBytes witnessView.bytes.extent (allocationBytes count stride)))
      (c := comp) hpos
  have hfinalStorage : finalState.storage newView.origin.base =
      some { owner := comp.destOwner, content := comp.cell.content } := by
    have hbase : newView.origin.base = View.absAddress newView := by
      rw [hnewAbs, show newView.origin.base = newOrigin.base from rfl, hnewBase]
    dsimp only [finalState]
    rw [hbase]
    exact hcopiedTarget
  have hdeadOld : ¬ live finalState.locks witnessView.token := by
    have htok : witnessView.token = .heap witnessToken := witness_view_token
    rw [htok]
    unfold finalState releaseState live heapLive
    simp [heapAfterRelease, heapAfterAlloc, setSlot, witnessSlot, witnessToken,
      witnessHeap1, newSlot, witnessKey1, witnessKey2, SlotState.key]
  have hliveNew : live finalState.locks newView.token := by
    have htok : newView.token = .heap newToken := rfl
    rw [htok]
    unfold finalState releaseState live heapLive
    simp [heapAfterRelease, heapAfterAlloc, newToken, setSlot, witnessSlot,
      witnessHeap1, newSlot, SlotState.key, witnessKey1]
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
