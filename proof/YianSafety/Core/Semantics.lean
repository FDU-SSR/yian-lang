module

public import YianSafety.Core.Lifetime
public import YianSafety.Core.View
import all YianSafety.Core.Lifetime
import all YianSafety.Core.View

@[expose] public section

/-!
# Core memory-safety operations

Initial state, operations, effects and outcomes for the single-threaded checked
memory model. Runtime checks use lock credentials, view ranges and addressed
storage; object records and value lists carry construction provenance.
-/

namespace YianSafety

/-- Storage class of an object. -/
inductive ObjectKind where
  | heap
  | stack
  | static
  deriving DecidableEq

/-- Allocation identity: source interval and lifecycle credential of an object. -/
structure ObjectId where
  origin : Origin
  token : Token
  deriving DecidableEq

/-- An allocated object record: source interval, credential and storage class. -/
structure Object where
  origin : Origin
  token : Token
  kind : ObjectKind
  deriving DecidableEq

def Object.identity (object : Object) : ObjectId :=
  { origin := object.origin, token := object.token }

/-- An active call frame and the local objects allocated in it. -/
structure Frame where
  objects : List Object

/-- Native fat ABI widths: full pointer and slice/view 24 bytes, reference 16 bytes. -/
def POINTER_BYTES : Nat := 24

def SLICE_BYTES : Nat := 24

def REFERENCE_BYTES : Nat := 16

/-- Stored value width of each view form. -/
def View.storageWidth : View → Nat
  | .pointer _ _ _ _ _ _ _ => POINTER_BYTES
  | .slice _ _ _ _ _ _ => SLICE_BYTES
  | .reference _ _ _ _ _ => REFERENCE_BYTES

/-- Expected stored representation for a typed read. -/
inductive ReadKind where
  | scalar
  | pointer
  | slice (stride : Stride)
  | reference (stride : Stride)

/-- A typed value stored in memory or carried in the temporary value list. -/
inductive Value where
  | scalar (width bits : Nat)
  | pointer (view : View)

def Value.width : Value → Nat
  | .scalar width _ => width
  | .pointer view => view.storageWidth

def Value.readKind : Value → ReadKind
  | .scalar _ _ => .scalar
  | .pointer (.pointer ..) => .pointer
  | .pointer (.slice _ _ stride ..) => .slice stride
  | .pointer (.reference _ _ stride ..) => .reference stride

theorem pointer_value_width (view : View) : (Value.pointer view).width = view.storageWidth :=
  rfl

theorem full_pointer_value_width {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange} :
    (Value.pointer (.pointer origin token dataAt offset extent fields authorized)).width = 24 :=
  rfl

theorem slice_value_width {origin : Origin} {token : Token} {stride : Stride}
    {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange} :
    (Value.pointer (.slice origin token stride start length authorized)).width = 24 :=
  rfl

theorem reference_value_width {origin : Origin} {token : Token} {stride : Stride}
    {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange} :
    (Value.pointer (.reference origin token stride offset authorized)).width = 16 :=
  rfl

/-- One storage cell: owning allocation identity and typed payload. -/
structure Cell where
  owner : ObjectId
  content : Value

/-- Addressed typed storage: absolute byte address to typed cell. -/
abbrev Storage := Nat → Option Cell

/-- Complete semantic state: locks, history objects, active records, frames, values and storage. -/
structure State where
  locks : Locks
  objects : List Object
  activeObjects : List Object
  frames : List Frame
  values : List Value
  storage : Storage

def emptyStorage : Storage := fun _ => none

def staticOrigin : Origin where
  base := 0x1000
  requested := 0
  capacity := 0
  requested_le_capacity := Nat.le_refl 0

def staticObject : Object where
  origin := staticOrigin
  token := .static .literal firstKey
  kind := .static

def initialState : State where
  locks := initialLocks
  objects := [staticObject]
  activeObjects := [staticObject]
  frames := []
  values := []
  storage := emptyStorage

/-- Legal initial state. -/
def Initial (state : State) : Prop :=
  state = initialState

/-- Disjoint source intervals; zero-length origins do not occupy addresses. -/
def OriginsDisjoint (a b : Origin) : Prop :=
  a.requested = 0 ∨ b.requested = 0 ∨
    a.base + a.requested ≤ b.base ∨ b.base + b.requested ≤ a.base

/-- New allocations use a source interval disjoint from every active object. -/
def FreshOrigin (state : State) (origin : Origin) : Prop :=
  ∀ object ∈ state.activeObjects,
    origin ≠ object.origin ∧ OriginsDisjoint origin object.origin

def ActiveId (state : State) (id : ObjectId) : Prop :=
  ∃ object ∈ state.activeObjects, object.identity = id

def removeActiveObject (active : List Object) (id : ObjectId) : List Object :=
  active.filter (fun object => decide (object.identity ≠ id))

def removeActiveObjects (active : List Object) (removed : List Object) : List Object :=
  match removed with
  | [] => active
  | object :: rest => removeActiveObject (removeActiveObjects active rest) object.identity

theorem mem_removeActiveObject_iff {active : List Object} {id : ObjectId}
    {object : Object} :
    object ∈ removeActiveObject active id ↔
      object ∈ active ∧ object.identity ≠ id := by
  unfold removeActiveObject
  simp [List.mem_filter]

theorem mem_removeActiveObjects_iff {active removed : List Object} {object : Object} :
    object ∈ removeActiveObjects active removed ↔
      object ∈ active ∧ ∀ item ∈ removed, item.identity ≠ object.identity := by
  induction removed generalizing active with
  | nil => simp [removeActiveObjects]
  | cons item rest ih =>
    simp only [removeActiveObjects, mem_removeActiveObject_iff, ih, List.mem_cons]
    constructor
    · rintro ⟨⟨hmem, hrest⟩, hitem⟩
      refine ⟨hmem, ?_⟩
      intro x hx
      rcases hx with rfl | hx
      · exact Ne.symm hitem
      · exact hrest x hx
    · rintro ⟨hmem, hall⟩
      refine ⟨⟨hmem, ?_⟩, Ne.symm (hall item (Or.inl rfl))⟩
      intro x hx
      exact hall x (Or.inr hx)

def addFrameObject (frames : List Frame) (object : Object) : List Frame :=
  match frames with
  | [] => []
  | frame :: rest => { frame with objects := object :: frame.objects } :: rest

def setStorageAt (storage : Storage) (address : Nat) (cell : Cell) : Storage :=
  fun index =>
    if cell.content.width = 0 then storage index
    else if index = address then some cell
    else match storage index with
      | none => none
      | some old =>
        if ByteRange.disjoint ⟨index, old.content.width⟩ ⟨address, cell.content.width⟩
        then some old else none

def clearStorageRange (storage : Storage) (base length : Nat) : Storage :=
  fun address =>
    if base ≤ address ∧ address < base + length then none
    else match storage address with
      | none => none
      | some old =>
        if ByteRange.disjoint ⟨address, old.content.width⟩ ⟨base, length⟩
        then some old else none

private theorem setStorageAt_of_width_zero {storage : Storage} {address : Nat}
    {cell : Cell} (hwidth : cell.content.width = 0) :
    setStorageAt storage address cell = storage := by
  funext index
  simp [setStorageAt, hwidth]

private theorem setStorageAt_self {storage : Storage} {address : Nat} {cell : Cell}
    (hwidth : cell.content.width ≠ 0) :
    setStorageAt storage address cell address = some cell := by
  unfold setStorageAt
  simp [hwidth]

private theorem setStorageAt_other_none {storage : Storage} {address index : Nat}
    {cell : Cell} (hne : index ≠ address) (hnone : storage index = none) :
    setStorageAt storage address cell index = none := by
  unfold setStorageAt
  by_cases hzero : cell.content.width = 0 <;> simp [hzero, hne, hnone]

private theorem setStorageAt_other_some_disjoint {storage : Storage} {address index : Nat}
    {cell old : Cell} (hne : index ≠ address) (hsome : storage index = some old)
    (hdisjoint : ByteRange.disjoint ⟨index, old.content.width⟩
      ⟨address, cell.content.width⟩) :
    setStorageAt storage address cell index = some old := by
  unfold setStorageAt
  by_cases hzero : cell.content.width = 0 <;> simp [hzero, hne, hsome, hdisjoint]

private theorem setStorageAt_other_some_overlap {storage : Storage} {address index : Nat}
    {cell old : Cell} (hwidth : cell.content.width ≠ 0)
    (hne : index ≠ address) (hsome : storage index = some old)
    (hoverlap : ¬ ByteRange.disjoint ⟨index, old.content.width⟩
      ⟨address, cell.content.width⟩) :
    setStorageAt storage address cell index = none := by
  unfold setStorageAt
  simp [hwidth, hne, hsome, hoverlap]

private theorem clearStorageRange_zero_length (storage : Storage) (base : Nat) :
    clearStorageRange storage base 0 = storage := by
  funext index
  unfold clearStorageRange
  have hnot : ¬ (base ≤ index ∧ index < base + 0) := by omega
  rw [ite_eq_right hnot]
  cases h : storage index with
  | none => rfl
  | some old =>
      simp [ByteRange.disjoint]

private theorem clearStorageRange_inside {storage : Storage} {base length index : Nat}
    (hinside : base ≤ index ∧ index < base + length) :
    clearStorageRange storage base length index = none := by
  unfold clearStorageRange
  simp [hinside]

private theorem clearStorageRange_outside_none {storage : Storage} {base length index : Nat}
    (hout : ¬ (base ≤ index ∧ index < base + length))
    (hnone : storage index = none) :
    clearStorageRange storage base length index = none := by
  unfold clearStorageRange
  simp [hout, hnone]

private theorem clearStorageRange_outside_some_disjoint {storage : Storage}
    {base length index : Nat} {old : Cell}
    (hout : ¬ (base ≤ index ∧ index < base + length))
    (hsome : storage index = some old)
    (hdisjoint : ByteRange.disjoint ⟨index, old.content.width⟩ ⟨base, length⟩) :
    clearStorageRange storage base length index = some old := by
  unfold clearStorageRange
  simp [hout, hsome, hdisjoint]

private theorem clearStorageRange_outside_some_overlap {storage : Storage}
    {base length index : Nat} {old : Cell}
    (hout : ¬ (base ≤ index ∧ index < base + length))
    (hsome : storage index = some old)
    (hoverlap : ¬ ByteRange.disjoint ⟨index, old.content.width⟩ ⟨base, length⟩) :
    clearStorageRange storage base length index = none := by
  unfold clearStorageRange
  simp [hout, hsome, hoverlap]

private theorem setStorageAt_eq_some_cases {storage : Storage} {address index : Nat}
    {cell newCell : Cell}
    (h : setStorageAt storage address cell index = some newCell) :
    (cell.content.width ≠ 0 ∧ index = address ∧ newCell = cell) ∨
    (index ≠ address ∧ ∃ old, storage index = some old ∧
      ByteRange.disjoint ⟨index, old.content.width⟩
        ⟨address, cell.content.width⟩ ∧ newCell = old) ∨
    (cell.content.width = 0 ∧ storage index = some newCell) := by
  by_cases hzero : cell.content.width = 0
  · rw [setStorageAt_of_width_zero hzero] at h
    exact Or.inr (Or.inr ⟨hzero, h⟩)
  · by_cases heq : index = address
    · subst index
      rw [setStorageAt_self hzero] at h
      have hEq := Option.some.inj h
      exact Or.inl ⟨hzero, rfl, hEq.symm⟩
    · by_cases hnone : storage index = none
      · rw [setStorageAt_other_none heq hnone] at h
        cases h
      · have hsomeEx : ∃ old, storage index = some old := by
          cases hst : storage index with
          | none => exact (hnone hst).elim
          | some old => exact ⟨old, rfl⟩
        rcases hsomeEx with ⟨old, hstore⟩
        by_cases hdisj : ByteRange.disjoint ⟨index, old.content.width⟩
            ⟨address, cell.content.width⟩
        · rw [setStorageAt_other_some_disjoint heq hstore hdisj] at h
          have hEq := Option.some.inj h
          exact Or.inr (Or.inl ⟨heq, old, hstore, hdisj, hEq.symm⟩)
        · rw [setStorageAt_other_some_overlap hzero heq hstore hdisj] at h
          cases h

private theorem clearStorageRange_eq_some_cases {storage : Storage}
    {base length index : Nat} {cell : Cell}
    (h : clearStorageRange storage base length index = some cell) :
    ¬ (base ≤ index ∧ index < base + length) ∧
      ∃ old, storage index = some old ∧
        ByteRange.disjoint ⟨index, old.content.width⟩ ⟨base, length⟩ ∧
          cell = old := by
  by_cases hinside : base ≤ index ∧ index < base + length
  · rw [clearStorageRange_inside hinside] at h
    cases h
  · by_cases hnone : storage index = none
    · rw [clearStorageRange_outside_none hinside hnone] at h
      cases h
    · have hsomeEx : ∃ old, storage index = some old := by
        cases hst : storage index with
        | none => exact (hnone hst).elim
        | some old => exact ⟨old, rfl⟩
      rcases hsomeEx with ⟨old, hstore⟩
      by_cases hdisj : ByteRange.disjoint ⟨index, old.content.width⟩
          ⟨base, length⟩
      · rw [clearStorageRange_outside_some_disjoint hinside hstore hdisj] at h
        have hEq := Option.some.inj h
        exact ⟨hinside, old, hstore, hdisj, hEq.symm⟩
      · rw [clearStorageRange_outside_some_overlap hinside hstore hdisj] at h
        cases h

/-- Byte offset from the object base at which a view starts. -/
def View.rootOffset : View → Nat
  | .pointer _ _ dataAt offset _ _ _ => dataAt + offset
  | .slice _ _ _ start _ _ => start
  | .reference _ _ _ offset _ => offset

def View.identity (view : View) : ObjectId :=
  { origin := view.origin, token := view.token }

/-- Active frames and lock frame stack entries agree on frame credentials. -/
def FramesMatch : List Frame → List (Option FrameToken) → Prop
  | [], [] => True
  | frame :: rest, entry :: tail =>
      (∀ object ∈ frame.objects, ∃ token, entry = some token ∧ object.token = .frame token) ∧
      FramesMatch rest tail
  | _, _ => False

/-- Access requires a live credential and a valid spatial span in the view. -/
def accessOK (state : State) (view : View) (accessOffset byteCount : Nat) : Prop :=
  live state.locks view.token ∧ view.accessOK accessOffset byteCount

/-- Runtime release check: heap credential, live lock and root offset zero. -/
def deleteOK (state : State) (view : View) : Prop :=
  live state.locks view.token ∧
  view.rootOffset = 0 ∧
  ∃ token : HeapToken, view.token = .heap token

/-- An active record's credential is live and its heap slot holds that live key. -/
def ObjectActive (state : State) (object : Object) : Prop :=
  live state.locks object.token ∧
  match object.token with
  | .heap token => state.locks.heap token.slot = .inUse token.key
  | .frame _ => True
  | .static _ _ => True

/-- A pointer view has construction provenance in temporaries or addressed storage. -/
def pointerAvailable (state : State) (view : View) : Prop :=
  Value.pointer view ∈ state.values ∨
  ∃ address cell, state.storage address = some cell ∧ cell.content = .pointer view

/-- Scalar operands are literals; pointer operands must have construction provenance. -/
def valueAvailable (state : State) : Value → Prop
  | .scalar _ _ => True
  | .pointer view => pointerAvailable state view

/-- A pointer value carries a source allocation identity present in object history. -/
def ViewSourced (state : State) (view : View) : Prop :=
  ∃ object ∈ state.objects, object.identity = view.identity

def ValueSourced (state : State) : Value → Prop
  | .scalar _ _ => True
  | .pointer view => ViewSourced state view

def CellWithinObject (state : State) (address : Nat) (cell : Cell) : Prop :=
  ∃ object ∈ state.objects,
    object.identity = cell.owner ∧
    object.origin.base ≤ address ∧
    address + cell.content.width ≤ object.origin.base + object.origin.requested

def CellValid (state : State) (address : Nat) (cell : Cell) : Prop :=
  CellWithinObject state address cell ∧ ValueSourced state cell.content

/-- One signed element movement of a full pointer. -/
def moveResult (view : View) (stride : Stride) (elements : Int) (next : Nat)
    (child : View) : Prop :=
  match view with
  | .pointer origin token dataAt offset extent fields authorized =>
      ∃ h : stepOK (origin.base + dataAt) offset stride elements next,
        child = .pointer origin token dataAt next extent
          ⟨stepOK_fitsOffset32 h, fields.2⟩
          authorized
  | _ => False

/-- Opposite successful moves restore the offset, origin, credential and extent. -/
private theorem moveResult_roundtrip {view child back : View} {stride : Stride}
    {elements : Int} {next finalOffset : Nat}
    (hforward : moveResult view stride elements next child)
    (hback : moveResult child stride (-elements) finalOffset back) :
    back.rootOffset = view.rootOffset ∧
      back.origin = view.origin ∧ back.token = view.token ∧
      back.bytes = view.bytes := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
    unfold moveResult at hforward
    rcases hforward with ⟨hforwardStep, rfl⟩
    unfold moveResult at hback
    rcases hback with ⟨hbackStep, rfl⟩
    have hforwardEq := stepOK_offset_eq hforwardStep
    have hbackEq := stepOK_offset_eq hbackStep
    rw [Int.neg_mul] at hbackEq
    have hfinal : finalOffset = offset := by omega
    refine ⟨?_, rfl, rfl, rfl⟩
    change dataAt + finalOffset = dataAt + offset
    omega
  | slice origin token stride start length authorized => simp [moveResult] at hforward
  | reference origin token stride offset authorized => simp [moveResult] at hforward

/-- A round trip preserves every legal access span of the original view. -/
private theorem moveResult_roundtrip_inBounds {view child back : View}
    {stride : Stride} {elements : Int} {next finalOffset : Nat}
    (hforward : moveResult view stride elements next child)
    (hback : moveResult child stride (-elements) finalOffset back) :
    ∀ offset byteCount,
      inBounds back.origin.base offset back.bytes.extent byteCount ↔
        inBounds view.origin.base offset view.bytes.extent byteCount := by
  have hrestore := moveResult_roundtrip hforward hback
  rw [hrestore.2.1, hrestore.2.2.2]
  exact fun _ _ => Iff.rfl

/-- Access through the moved view still requires the original credential to be live. -/
private theorem moveResult_access_requires_live {state : State} {view child : View}
    {stride : Stride} {elements : Int} {next offset byteCount : Nat}
    (hmove : moveResult view stride elements next child)
    (haccess : accessOK state child offset byteCount) :
    live state.locks view.token := by
  have htoken : child.token = view.token := by
    cases view with
    | pointer origin token dataAt offsetValue extent fields authorized =>
      unfold moveResult at hmove
      rcases hmove with ⟨_, rfl⟩
      rfl
    | slice origin token strideValue start length authorized => simp [moveResult] at hmove
    | reference origin token strideValue offsetValue authorized => simp [moveResult] at hmove
  have hlive : live state.locks child.token := haccess.1
  rwa [htoken] at hlive

/-- Initial full pointer for a freshly allocated object. -/
def initialView (origin : Origin) (token : Token)
    (hfit : fitsExtent32 origin.requested) : View :=
  .pointer origin token 0 0 origin.requested
    ⟨Nat.zero_le _, hfit⟩
    (within_refl { start := 0, extent := origin.requested })

def initialHeapObject (origin : Origin) (token : HeapToken) : Object :=
  { origin := origin, token := .heap token, kind := .heap }

def initialHeapView (origin : Origin) (token : HeapToken)
    (hfit : fitsExtent32 origin.requested) : View :=
  initialView origin (.heap token) hfit

def initialStackObject (origin : Origin) (token : FrameToken) : Object :=
  { origin := origin, token := .frame token, kind := .stack }

def initialStackView (origin : Origin) (token : FrameToken)
    (hfit : fitsExtent32 origin.requested) : View :=
  initialView origin (.frame token) hfit

/-- View derivation inputs. -/
inductive Derivation where
  | pointerToSlice (stride : Stride)
  | subSlice (lo hi : Nat)
  | pointerToReference (stride : Stride)
  | sliceToReference
  | field (layout : FieldLayout) (baseOffset : Nat)

def applyDerivation (locks : Locks) (view : View) : Derivation → Option View
  | .pointerToSlice stride => fullPointerToSlice view stride
  | .subSlice lo hi => subSlice view lo hi
  | .pointerToReference stride => fullPointerToReference view stride
  | .sliceToReference => sliceToReference locks view
  | .field layout baseOffset => fieldReference view layout baseOffset

/-- Operations accepted by the memory model. -/
inductive Op where
  | allocHeap (slot : Slot) (origin : Origin)
  | allocStack (origin : Origin)
  | release (view : View)
  | enterFrame
  | acquireFrame
  | exitFrame
  | copy (view : View)
  | move (view : View) (stride : Stride) (elements : Int) (next : Nat)
  | derive (view : View) (how : Derivation)
  | read (view : View) (offset byteCount : Nat) (expected : ReadKind)
  | write (view : View) (offset byteCount : Nat) (value : Value)

/-- User-visible effects produced by a successful operation. -/
inductive Effect where
  | allocateHeap (origin : Origin) (token : Token)
  | allocateStack (origin : Origin) (token : Token)
  | releaseHeap (view : View)
  | enterFrame
  | acquireFrame (token : FrameToken)
  | exitFrame (popped : Option FrameToken)
  | copy (view : View)
  | move (parent child : View)
  | derive (parent child : View)
  | read (view : View) (offset byteCount : Nat) (value : Value)
  | write (view : View) (offset byteCount : Nat) (value : Value)

/-- An operation either returns a new state with its effect, or terminates without effect. -/
inductive Outcome where
  | ok (state : State) (effect : Effect)
  | terminated (code : String)

def Outcome.nextState? : Outcome → Option State
  | .ok state _ => some state
  | .terminated _ => none

def Outcome.effect? : Outcome → Option Effect
  | .ok _ effect => some effect
  | .terminated _ => none

theorem terminated_has_no_next_state (code : String) :
    (Outcome.terminated code).nextState? = none :=
  rfl

theorem terminated_has_no_effect (code : String) :
    (Outcome.terminated code).effect? = none :=
  rfl

/-- Shared success conditions for operation rules and failure decisions. -/
abbrev AllocHeapCheck (state : State) (slot : Slot) (origin : Origin) : Prop :=
  fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
    ∃ result : HeapLocks × HeapToken, issue state.locks.heap slot = some result

abbrev AllocStackCheck (state : State) (origin : Origin) : Prop :=
  fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
    ∃ frame rest token stack,
      state.frames = frame :: rest ∧
        state.locks.frameStack = some token :: stack

abbrev ReleaseCheck (state : State) (view : View) : Prop :=
  pointerAvailable state view ∧ ∃ token heap',
    view.token = .heap token ∧ deleteOK state view ∧
      release state.locks.heap token = some heap'

abbrev AcquireFrameCheck (state : State) : Prop :=
  ∃ frame rest locks' token,
    state.frames = frame :: rest ∧
      acquireFrame state.locks = some (locks', token)

abbrev ExitFrameCheck (state : State) : Prop :=
  ∃ frame rest locks' popped,
    state.frames = frame :: rest ∧
      exitFrame state.locks = some (locks', popped)

abbrev MoveCheck (state : State) (view : View) (stride : Stride)
    (elements : Int) (next : Nat) : Prop :=
  pointerAvailable state view ∧
    ∃ child, moveResult view stride elements next child

abbrev DeriveCheck (state : State) (view : View) (how : Derivation) : Prop :=
  pointerAvailable state view ∧
    ∃ child, applyDerivation state.locks view how = some child

abbrev ReadCheck (state : State) (view : View) (offset byteCount : Nat)
    (expected : ReadKind) : Prop :=
  pointerAvailable state view ∧ accessOK state view offset byteCount ∧
    0 < byteCount ∧
    ∃ cell, state.storage (view.origin.base + offset) = some cell ∧
      cell.content.width = byteCount ∧ cell.content.readKind = expected

abbrev WriteCheck (state : State) (view : View) (offset byteCount : Nat)
    (value : Value) : Prop :=
  pointerAvailable state view ∧ valueAvailable state value ∧
    0 < byteCount ∧ value.width = byteCount ∧
      accessOK state view offset byteCount

/-- One checked operation step. -/
inductive Step : State → Op → Outcome → Prop
  | allocHeap_ok {state : State} {slot : Slot} {origin : Origin}
      {heap' : HeapLocks} {token : HeapToken}
      (hfit : fitsExtent32 origin.requested)
      (hfresh : FreshOrigin state origin)
      (hissue : issue state.locks.heap slot = some (heap', token)) :
      Step state (.allocHeap slot origin)
        (.ok
          { state with
            locks := { state.locks with heap := heap' }
            objects := initialHeapObject origin token :: state.objects
            activeObjects := initialHeapObject origin token :: state.activeObjects
            values := .pointer (initialHeapView origin token hfit) :: state.values
            storage := clearStorageRange state.storage origin.base origin.requested }
          (.allocateHeap origin (.heap token)))
  | allocHeap_fail {state : State} {slot : Slot} {origin : Origin}
      (hfails : ¬ AllocHeapCheck state slot origin) :
      Step state (.allocHeap slot origin) (.terminated "allocHeap")
  | allocStack_ok {state : State} {origin : Origin}
      {frame : Frame} {rest : List Frame} {token : FrameToken}
      {stack : List (Option FrameToken)}
      (hfit : fitsExtent32 origin.requested)
      (hfresh : FreshOrigin state origin)
      (hframes : state.frames = frame :: rest)
      (hlock : state.locks.frameStack = some token :: stack) :
      Step state (.allocStack origin)
        (.ok
          { state with
            objects := initialStackObject origin token :: state.objects
            activeObjects := initialStackObject origin token :: state.activeObjects
            frames := addFrameObject state.frames (initialStackObject origin token)
            values := .pointer (initialStackView origin token hfit) :: state.values
            storage := clearStorageRange state.storage origin.base origin.requested }
          (.allocateStack origin (.frame token)))
  | allocStack_fail {state : State} {origin : Origin}
      (hfails : ¬ AllocStackCheck state origin) :
      Step state (.allocStack origin) (.terminated "allocStack")
  | release_ok {state : State} {view : View}
      {token : HeapToken} {heap' : HeapLocks}
      (havailable : pointerAvailable state view)
      (htoken : view.token = .heap token)
      (hdelete : deleteOK state view)
      (hrelease : release state.locks.heap token = some heap') :
      Step state (.release view)
        (.ok ({ state with
                locks := { state.locks with heap := heap' }
                activeObjects := removeActiveObject state.activeObjects view.identity })
          (.releaseHeap view))
  | release_fail {state : State} {view : View}
      (hfails : ¬ ReleaseCheck state view) :
      Step state (.release view) (.terminated "release")
  | enterFrame_ok {state : State} :
      Step state .enterFrame
        (.ok
          { state with
            locks := enterFrame state.locks
            frames := { objects := [] } :: state.frames }
          .enterFrame)
  | acquireFrame_ok {state : State} {frame : Frame} {rest : List Frame}
      {locks' : Locks} {token : FrameToken}
      (hframes : state.frames = frame :: rest)
      (hacquire : acquireFrame state.locks = some (locks', token)) :
      Step state .acquireFrame
        (.ok ({ state with locks := locks' }) (.acquireFrame token))
  | acquireFrame_fail {state : State}
      (hfails : ¬ AcquireFrameCheck state) :
      Step state .acquireFrame (.terminated "acquireFrame")
  | exitFrame_ok {state : State} {frame : Frame} {rest : List Frame}
      {locks' : Locks} {popped : Option FrameToken}
      (hframes : state.frames = frame :: rest)
      (hexit : exitFrame state.locks = some (locks', popped)) :
      Step state .exitFrame
        (.ok ({ state with
                locks := locks'
                frames := rest
                activeObjects := removeActiveObjects state.activeObjects frame.objects })
          (.exitFrame popped))
  | exitFrame_fail {state : State}
      (hfails : ¬ ExitFrameCheck state) :
      Step state .exitFrame (.terminated "exitFrame")
  | copy_ok {state : State} {view : View}
      (havailable : pointerAvailable state view) :
      Step state (.copy view)
        (.ok ({ state with values := .pointer view :: state.values }) (.copy view))
  | copy_fail {state : State} {view : View}
      (hfail : ¬ pointerAvailable state view) :
      Step state (.copy view) (.terminated "copy")
  | move_ok {state : State} {view : View} {stride : Stride} {elements : Int}
      {next : Nat} {child : View}
      (havailable : pointerAvailable state view)
      (hmove : moveResult view stride elements next child) :
      Step state (.move view stride elements next)
        (.ok ({ state with values := .pointer child :: state.values })
          (.move view child))
  | move_fail {state : State} {view : View} {stride : Stride} {elements : Int}
      {next : Nat}
      (hfails : ¬ MoveCheck state view stride elements next) :
      Step state (.move view stride elements next) (.terminated "move")
  | derive_ok {state : State} {view : View} {how : Derivation} {child : View}
      (havailable : pointerAvailable state view)
      (hderive : applyDerivation state.locks view how = some child) :
      Step state (.derive view how)
        (.ok ({ state with values := .pointer child :: state.values })
          (.derive view child))
  | derive_fail {state : State} {view : View} {how : Derivation}
      (hfails : ¬ DeriveCheck state view how) :
      Step state (.derive view how) (.terminated "derive")
  | read_ok {state : State} {view : View} {offset byteCount : Nat}
      {expected : ReadKind} {cell : Cell}
      (havailable : pointerAvailable state view)
      (haccess : accessOK state view offset byteCount)
      (hcell : state.storage (view.origin.base + offset) = some cell)
      (hwidth : cell.content.width = byteCount)
      (hkind : cell.content.readKind = expected)
      (hpositive : 0 < byteCount) :
      Step state (.read view offset byteCount expected)
        (.ok ({ state with values := cell.content :: state.values })
          (.read view offset byteCount cell.content))
  | read_fail {state : State} {view : View} {offset byteCount : Nat}
      {expected : ReadKind}
      (hfails : ¬ ReadCheck state view offset byteCount expected) :
      Step state (.read view offset byteCount expected) (.terminated "read")
  | write_ok {state : State} {view : View} {offset byteCount : Nat} {value : Value}
      (havailable : pointerAvailable state view)
      (hvalue : valueAvailable state value)
      (hwidth : value.width = byteCount)
      (hpositive : 0 < byteCount)
      (haccess : accessOK state view offset byteCount) :
      Step state (.write view offset byteCount value)
        (.ok ({ state with
                storage := setStorageAt state.storage (view.origin.base + offset)
                  { owner := view.identity, content := value } })
          (.write view offset byteCount value))
  | write_fail {state : State} {view : View} {offset byteCount : Nat} {value : Value}
      (hfails : ¬ WriteCheck state view offset byteCount value) :
      Step state (.write view offset byteCount value) (.terminated "write")

/-- States reachable from the legal initial state through successful steps. -/
inductive Reachable : State → Prop
  | initial : Reachable initialState
  | ok {state : State} {op : Op} {state' : State} {effect : Effect} :
      Reachable state → Step state op (.ok state' effect) → Reachable state'

theorem initialState_reachable : Reachable initialState :=
  Reachable.initial

theorem initial_copy_fails (view : View) :
    Step initialState (.copy view) (.terminated "copy") := by
  apply Step.copy_fail
  intro h
  rcases h with hmem | ⟨address, cell, hcell, hcontent⟩
  · simp [initialState] at hmem
  · simp [initialState, emptyStorage] at hcell

theorem release_preserves_pointerAvailable {state state' : State}
    {released view : View} {effect : Effect}
    (hstep : Step state (.release released) (.ok state' effect))
    (havailable : pointerAvailable state view) :
    pointerAvailable state' view := by
  cases hstep with
  | release_ok => simpa [pointerAvailable] using havailable

theorem release_kills_view {state state' : State} {view : View} {effect : Effect}
    (hstep : Step state (.release view) (.ok state' effect)) :
    ¬ live state'.locks view.token := by
  cases hstep with
  | release_ok havail htoken hdelete hrelease =>
    rw [htoken]
    simpa [live] using release_old_not_live hrelease

theorem release_keeps_old_copy_available {state state' : State} {view : View}
    {effect : Effect}
    (havailable : pointerAvailable state view)
    (hstep : Step state (.release view) (.ok state' effect)) :
    ¬ live state'.locks view.token ∧
      ∃ state'', Step state' (.copy view) (.ok state'' (.copy view)) :=
  ⟨release_kills_view hstep,
    ⟨_, Step.copy_ok (release_preserves_pointerAvailable hstep havailable)⟩⟩

/-- An operation has a successful successor from this state. -/
def StepSucceeds (state : State) (op : Op) : Prop :=
  ∃ state' effect, Step state op (.ok state' effect)

theorem release_succeeds_ignores_objects (state : State) (view : View)
    (objects : List Object) :
    StepSucceeds state (.release view) ↔
      StepSucceeds { state with objects := objects } (.release view) := by
  constructor <;> rintro ⟨state', effect, h⟩
  · cases h with
    | release_ok havail htoken hdelete hrelease =>
      exact ⟨_, _, Step.release_ok havail htoken hdelete hrelease⟩
  · cases h with
    | release_ok havail htoken hdelete hrelease =>
      exact ⟨_, _, Step.release_ok havail htoken hdelete hrelease⟩

theorem read_succeeds_ignores_objects (state : State) (view : View)
    (offset byteCount : Nat) (expected : ReadKind) (objects : List Object) :
    StepSucceeds state (.read view offset byteCount expected) ↔
      StepSucceeds { state with objects := objects } (.read view offset byteCount expected) := by
  constructor <;> rintro ⟨state', effect, h⟩
  · cases h with
    | read_ok havail haccess hcell hwidth hkind hpositive =>
      exact ⟨_, _, Step.read_ok havail haccess hcell hwidth hkind hpositive⟩
  · cases h with
    | read_ok havail haccess hcell hwidth hkind hpositive =>
      exact ⟨_, _, Step.read_ok havail haccess hcell hwidth hkind hpositive⟩

theorem write_succeeds_ignores_objects (state : State) (view : View)
    (offset byteCount : Nat) (value : Value) (objects : List Object) :
    StepSucceeds state (.write view offset byteCount value) ↔
      StepSucceeds { state with objects := objects } (.write view offset byteCount value) := by
  constructor <;> rintro ⟨state', effect, h⟩
  · cases h with
    | write_ok havail hvalue hwidth hpositive haccess =>
      exact ⟨_, _, Step.write_ok havail hvalue hwidth hpositive haccess⟩
  · cases h with
    | write_ok havail hvalue hwidth hpositive haccess =>
      exact ⟨_, _, Step.write_ok havail hvalue hwidth hpositive haccess⟩

theorem write_ok_width {state state' : State} {view : View} {offset byteCount : Nat}
    {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    value.width = byteCount := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess => exact hwidth

theorem write_ok_positive_width {state state' : State} {view : View}
    {offset byteCount : Nat} {value : Value} {effect : Effect}
    (hstep : Step state (.write view offset byteCount value) (.ok state' effect)) :
    0 < byteCount := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess => exact hpositive

theorem zero_width_write_fails (state : State) (view : View) (offset : Nat)
    (value : Value) :
    Step state (.write view offset 0 value) (.terminated "write") := by
  apply Step.write_fail
  intro h
  rcases h with ⟨_, _, hpositive, _, _⟩
  exact Nat.lt_irrefl 0 hpositive

theorem zero_width_read_fails (state : State) (view : View) (offset : Nat)
    (expected : ReadKind) :
    Step state (.read view offset 0 expected) (.terminated "read") := by
  apply Step.read_fail
  intro h
  rcases h with ⟨_, _, hpositive, _⟩
  exact Nat.lt_irrefl 0 hpositive

theorem write_width_mismatch_fails {state : State} {view : View} {offset byteCount : Nat}
    {value : Value} (hwidth : value.width ≠ byteCount) :
    Step state (.write view offset byteCount value) (.terminated "write") := by
  apply Step.write_fail
  intro h
  rcases h with ⟨_, _, _, hsame, _⟩
  exact hwidth hsame

theorem view_write_width {state state' : State} {view valueView : View}
    {offset byteCount : Nat} {effect : Effect}
    (hstep : Step state (.write view offset byteCount (.pointer valueView)) (.ok state' effect)) :
    byteCount = valueView.storageWidth := by
  have hw := write_ok_width hstep
  exact hw.symm

theorem pointer_write_width {state state' : State} {view : View}
    {offset byteCount : Nat} {origin : Origin} {token : Token}
    {dataAt offsetValue extent : Nat}
    {fields : fullPointerFieldsFit32 offsetValue extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {effect : Effect}
    (hstep : Step state
      (.write view offset byteCount
        (.pointer (.pointer origin token dataAt offsetValue extent fields authorized)))
      (.ok state' effect)) :
    byteCount = POINTER_BYTES := by
  have hw := view_write_width hstep
  exact hw

theorem pointer_write_wrong_width_fails {state : State} {view valueView : View}
    {offset : Nat} :
    Step state (.write view offset 1 (.pointer valueView)) (.terminated "write") := by
  apply write_width_mismatch_fails
  cases valueView <;> simp only [Value.width, View.storageWidth] <;> decide

theorem reference_write_width {state state' : State} {view : View} {offset byteCount : Nat}
    {origin : Origin} {token : Token} {stride : Stride} {elementOffset : Nat}
    {authorized : Within { start := elementOffset, extent := stride.bytes } origin.userRange}
    {effect : Effect}
    (hstep : Step state
      (.write view offset byteCount
        (.pointer (.reference origin token stride elementOffset authorized)))
      (.ok state' effect)) :
    byteCount = REFERENCE_BYTES :=
  view_write_width hstep

theorem reference_write_wrong_width_fails {state : State} {view : View} {offset : Nat}
    {origin : Origin} {token : Token} {stride : Stride} {elementOffset : Nat}
    {authorized : Within { start := elementOffset, extent := stride.bytes } origin.userRange} :
    Step state
      (.write view offset 24
        (.pointer (.reference origin token stride elementOffset authorized)))
      (.terminated "write") := by
  apply write_width_mismatch_fails
  simp only [Value.width, View.storageWidth]
  decide

theorem slice_write_width {state state' : State} {view : View} {offset byteCount : Nat}
    {origin : Origin} {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {effect : Effect}
    (hstep : Step state
      (.write view offset byteCount
        (.pointer (.slice origin token stride start length authorized)))
      (.ok state' effect)) :
    byteCount = SLICE_BYTES :=
  view_write_width hstep

theorem read_ok_value_width {state state' : State} {view : View} {offset byteCount : Nat}
    {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    ∃ value, effect = Effect.read view offset byteCount value ∧ value.width = byteCount := by
  cases hstep with
  | read_ok havail haccess hcell hwidth hkind hpositive =>
    exact ⟨_, rfl, hwidth⟩

theorem read_ok_positive_width {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok state' effect)) :
    0 < byteCount := by
  cases hstep with
  | read_ok havail haccess hcell hwidth hkind hpositive => exact hpositive

theorem scalar_one_byte_write_width (bits : Nat) :
    (Value.scalar 1 bits).width = 1 :=
  rfl

theorem allocHeap_clears_storage {state state' : State} {slot : Slot}
    {origin : Origin} {effect : Effect}
    (hstep : Step state (.allocHeap slot origin) (.ok state' effect)) :
    ∀ address, origin.base ≤ address →
      address < origin.base + origin.requested → state'.storage address = none := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    intro address hbase hlt
    simp [clearStorageRange, hbase, hlt]

theorem issue_result {locks : HeapLocks} {slot : Slot} {locks' : HeapLocks}
    {token : HeapToken}
    (h : issue locks slot = some (locks', token)) :
    ∃ key, locks slot = .free key ∧ advance key = some token.key ∧
      token.slot = slot ∧ locks' = setSlot locks slot (.inUse token.key) := by
  unfold issue at h
  cases hstate : locks slot with
  | inUse key => simp [hstate] at h
  | free key =>
    cases hadv : advance key with
    | none => simp [hstate, hadv] at h
    | some next =>
      simp only [hstate, hadv] at h
      cases h
      exact ⟨key, rfl, hadv, rfl, rfl⟩

theorem release_result {locks : HeapLocks} {token : HeapToken} {locks' : HeapLocks}
    (h : release locks token = some locks') :
    (locks token.slot).key = token.key ∧
      ∃ next, advance (locks token.slot).key = some next ∧
        locks' = setSlot locks token.slot (.free next) := by
  unfold release at h
  by_cases hkey : (locks token.slot).key = token.key
  · rw [ite_eq_left hkey] at h
    cases hadv : advance (locks token.slot).key with
    | none => simp [hadv] at h
    | some next =>
      simp only [hadv] at h
      have hlocks' := (Option.some.inj h).symm
      refine ⟨hkey, ?_⟩
      refine Exists.intro next ?_
      exact And.intro rfl hlocks'
  · rw [ite_eq_right hkey] at h
    simp at h

end YianSafety
