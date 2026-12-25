module

public import YianSafety.Core.Lifetime

@[expose] public section

/-!
# Pointer byte ranges

Half-open byte intervals, original object ranges, authorized views, element strides and
representability bounds for 32-bit pointer fields and 64-bit addresses.
-/

namespace YianSafety

/-- Maximum extent stored in a 32-bit pointer field; matches `FAT_MAX_EXTENT_BYTES`. -/
def FAT_MAX_EXTENT_BYTES : Nat := 0xFFFFFFFF

/-- Maximum native fat heap payload requested by user code; matches `FAT_HEAP_MAX_BYTES`. -/
def FAT_HEAP_MAX_BYTES : Nat := 0xFFFFFFB0

/-- Exclusive upper bound of a 64-bit address space. -/
def U64_LIMIT : Nat := 2 ^ 64

/-- A half-open byte interval `[start, start + extent)`. -/
structure ByteRange where
  start : Nat
  extent : Nat
  deriving DecidableEq

/-- Inclusive start and exclusive end of an interval. -/
def ByteRange.stop (range : ByteRange) : Nat :=
  range.start + range.extent

/-- `position` belongs to the half-open interval. -/
def ByteRange.contains (range : ByteRange) (position : Nat) : Prop :=
  range.start ≤ position ∧ position < range.stop

/-- Every byte of `inner` lies in `outer`; empty ranges may sit at `outer.stop`. -/
def Within (inner outer : ByteRange) : Prop :=
  outer.start ≤ inner.start ∧ inner.stop ≤ outer.stop

theorem within_refl (range : ByteRange) : Within range range :=
  ⟨Nat.le_refl _, Nat.le_refl _⟩

theorem within_trans {a b c : ByteRange} (hab : Within a b) (hbc : Within b c) :
    Within a c :=
  ⟨Nat.le_trans hbc.1 hab.1, Nat.le_trans hab.2 hbc.2⟩

theorem within_contains {inner outer : ByteRange} (h : Within inner outer)
    {position : Nat} (hpos : inner.contains position) : outer.contains position := by
  rcases h with ⟨hstart, hstop⟩
  rcases hpos with ⟨hposStart, hposStop⟩
  exact ⟨Nat.le_trans hstart hposStart, Nat.lt_of_lt_of_le hposStop hstop⟩

/-- Two half-open intervals do not share a byte; zero-extent intervals are
disjoint from every interval. -/
abbrev ByteRange.disjoint (a b : ByteRange) : Prop :=
  a.extent = 0 ∨ b.extent = 0 ∨ a.stop ≤ b.start ∨ b.stop ≤ a.start

private theorem byteRange_disjoint_comm (a b : ByteRange) :
    a.disjoint b ↔ b.disjoint a := by
  unfold ByteRange.disjoint
  constructor <;> intro h <;> omega

private theorem byteRange_not_disjoint_exists {a b : ByteRange} (h : ¬ a.disjoint b) :
    ∃ position, a.contains position ∧ b.contains position := by
  unfold ByteRange.disjoint at h
  simp only [not_or] at h
  rcases h with ⟨hae, hbe, h1, h2⟩
  have hapos : a.start < a.stop := by unfold ByteRange.stop; omega
  have hbpos : b.start < b.stop := by unfold ByteRange.stop; omega
  have h1' : b.start < a.stop := by omega
  have h2' : a.start < b.stop := by omega
  refine ⟨max a.start b.start, ?_, ?_⟩
  · unfold ByteRange.contains
    constructor
    · exact Nat.le_max_left _ _
    · rcases Nat.le_total a.start b.start with hle | hle
      · rw [Nat.max_eq_right hle]
        exact h1'
      · rw [Nat.max_eq_left hle]
        exact hapos
  · unfold ByteRange.contains
    constructor
    · exact Nat.le_max_right _ _
    · rcases Nat.le_total a.start b.start with hle | hle
      · rw [Nat.max_eq_right hle]
        exact hbpos
      · rw [Nat.max_eq_left hle]
        exact h2'

private theorem byteRange_disjoint_iff_contains (a b : ByteRange) :
    a.disjoint b ↔ ∀ position, ¬ (a.contains position ∧ b.contains position) := by
  constructor
  · intro hd position hp
    rcases hp with ⟨ha, hb⟩
    unfold ByteRange.contains at ha hb
    unfold ByteRange.disjoint at hd
    rcases ha with ⟨haStart, haStop⟩
    rcases hb with ⟨hbStart, hbStop⟩
    unfold ByteRange.stop at haStop hbStop hd
    rcases hd with hzero | hzero | hle | hle <;> omega
  · intro hno
    by_cases hd : a.disjoint b
    · exact hd
    · exfalso
      rcases byteRange_not_disjoint_exists hd with ⟨position, ha, hb⟩
      exact hno position ⟨ha, hb⟩

private theorem byteRange_disjoint_of_extent_zero_left {a b : ByteRange}
    (h : a.extent = 0) : a.disjoint b :=
  Or.inl h

private theorem byteRange_disjoint_of_extent_zero_right {a b : ByteRange}
    (h : b.extent = 0) : a.disjoint b :=
  Or.inr (Or.inl h)

private theorem byteRange_disjoint_of_stop_le_left {a b : ByteRange}
    (h : a.stop ≤ b.start) : a.disjoint b :=
  Or.inr (Or.inr (Or.inl h))

private theorem byteRange_disjoint_of_stop_le_right {a b : ByteRange}
    (h : b.stop ≤ a.start) : a.disjoint b :=
  Or.inr (Or.inr (Or.inr h))

private theorem strideRange_disjoint (base stride : Nat)
    {i j : Nat} (hij : i ≠ j) :
    ByteRange.disjoint { start := base + i * stride, extent := stride }
      { start := base + j * stride, extent := stride } := by
  have hdiff : i < j ∨ j < i := Nat.lt_or_gt_of_ne hij
  rcases hdiff with hlt | hgt
  · refine byteRange_disjoint_of_stop_le_left ?_
    unfold ByteRange.stop
    dsimp only
    have hle : (i + 1) * stride ≤ j * stride :=
      Nat.mul_le_mul_right stride (Nat.succ_le_of_lt hlt)
    have hstep : base + i * stride + stride = base + (i + 1) * stride := by
      rw [Nat.succ_mul]
      omega
    rw [hstep]
    omega
  · refine byteRange_disjoint_of_stop_le_right ?_
    unfold ByteRange.stop
    dsimp only
    have hle : (j + 1) * stride ≤ i * stride :=
      Nat.mul_le_mul_right stride (Nat.succ_le_of_lt hgt)
    have hstep : base + j * stride + stride = base + (j + 1) * stride := by
      rw [Nat.succ_mul]
      omega
    rw [hstep]
    omega

private theorem byteRange_disjoint_iff_stop_le_of_positive {a b : ByteRange}
    (ha : 0 < a.extent) (hb : 0 < b.extent) :
    a.disjoint b ↔ a.stop ≤ b.start ∨ b.stop ≤ a.start := by
  unfold ByteRange.disjoint
  constructor
  · intro h
    rcases h with hzero | hzero | hle | hle
    · omega
    · omega
    · exact Or.inl hle
    · exact Or.inr hle
  · intro h
    exact Or.inr (Or.inr h)

/-- Overlap classification for nonempty half-open intervals, including shared
endpoints and containment in both directions. -/
private inductive ByteRange.OverlapClass (a b : ByteRange) : Prop where
  | equal (hae : a.extent ≠ 0) (hs : a.start = b.start) (he : a.stop = b.stop)
  | insideLeft (hae : a.extent ≠ 0) (hs : b.start ≤ a.start)
      (he : a.stop ≤ b.stop) (hproper : a.start ≠ b.start ∨ a.stop ≠ b.stop)
  | insideRight (hbe : b.extent ≠ 0) (hs : a.start ≤ b.start)
      (he : b.stop ≤ a.stop) (hproper : a.start ≠ b.start ∨ a.stop ≠ b.stop)
  | crossLeft (h1 : a.start < b.start) (h2 : b.start < a.stop)
      (h3 : a.stop < b.stop)
  | crossRight (h1 : b.start < a.start) (h2 : a.start < b.stop)
      (h3 : b.stop < a.stop)

private theorem byteRange_overlap_classification {a b : ByteRange} (h : ¬ a.disjoint b) :
    a.OverlapClass b := by
  unfold ByteRange.disjoint at h
  simp only [not_or] at h
  rcases h with ⟨hae, hbe, h1, h2⟩
  have h1' : b.start < a.stop := by omega
  have h2' : a.start < b.stop := by omega
  rcases Nat.lt_trichotomy a.start b.start with hstartLt | hstartEq | hstartGt
  · rcases Nat.lt_trichotomy a.stop b.stop with hstopLt | hstopEq | hstopGt
    · exact ByteRange.OverlapClass.crossLeft hstartLt h1' hstopLt
    · exact ByteRange.OverlapClass.insideRight hbe (Nat.le_of_lt hstartLt)
        (Nat.le_of_eq hstopEq.symm) (Or.inl (by omega))
    · exact ByteRange.OverlapClass.insideRight hbe (Nat.le_of_lt hstartLt)
        (Nat.le_of_lt hstopGt) (Or.inl (by omega))
  · rcases Nat.lt_trichotomy a.stop b.stop with hstopLt | hstopEq | hstopGt
    · exact ByteRange.OverlapClass.insideLeft hae (Nat.le_of_eq hstartEq.symm)
        (Nat.le_of_lt hstopLt) (Or.inr (by omega))
    · exact ByteRange.OverlapClass.equal hae hstartEq hstopEq
    · exact ByteRange.OverlapClass.insideRight hbe (Nat.le_of_eq hstartEq)
        (Nat.le_of_lt hstopGt) (Or.inr (by omega))
  · rcases Nat.lt_trichotomy a.stop b.stop with hstopLt | hstopEq | hstopGt
    · exact ByteRange.OverlapClass.insideLeft hae (Nat.le_of_lt hstartGt)
        (Nat.le_of_lt hstopLt) (Or.inl (by omega))
    · exact ByteRange.OverlapClass.insideLeft hae (Nat.le_of_lt hstartGt)
        (Nat.le_of_eq hstopEq) (Or.inl (by omega))
    · exact ByteRange.OverlapClass.crossRight hstartGt h2' hstopGt

private theorem byteRange_overlapClass_not_disjoint {a b : ByteRange}
    (h : a.OverlapClass b) : ¬ a.disjoint b := by
  intro hd
  have hno := (byteRange_disjoint_iff_contains a b).mp hd
  cases h with
  | equal hae hs he =>
      have hapos : a.start < a.stop := by
        unfold ByteRange.stop
        have : 0 < a.extent := Nat.pos_of_ne_zero hae
        omega
      refine hno a.start ⟨?_, ?_⟩
      · exact ⟨Nat.le_refl _, hapos⟩
      · exact ⟨by rw [← hs]; exact Nat.le_refl _, by rw [← he]; exact hapos⟩
  | insideLeft hae hs he hproper =>
      have hapos : a.start < a.stop := by
        unfold ByteRange.stop
        have : 0 < a.extent := Nat.pos_of_ne_zero hae
        omega
      refine hno a.start ⟨?_, ?_⟩
      · exact ⟨Nat.le_refl _, hapos⟩
      · unfold ByteRange.contains
        simp only [ByteRange.stop] at hapos he
        unfold ByteRange.stop
        exact ⟨hs, by omega⟩
  | insideRight hbe hs he hproper =>
      have hbpos : b.start < b.stop := by
        unfold ByteRange.stop
        have : 0 < b.extent := Nat.pos_of_ne_zero hbe
        omega
      refine hno b.start ⟨?_, ?_⟩
      · unfold ByteRange.contains
        simp only [ByteRange.stop] at hbpos he
        unfold ByteRange.stop
        exact ⟨hs, by omega⟩
      · exact ⟨Nat.le_refl _, hbpos⟩
  | crossLeft h1 h2 h3 =>
      refine hno b.start ⟨⟨Nat.le_of_lt h1, h2⟩, ⟨Nat.le_refl _, ?_⟩⟩
      simp only [ByteRange.stop] at h1 h2 h3 ⊢
      omega
  | crossRight h1 h2 h3 =>
      refine hno a.start ⟨⟨Nat.le_refl _, ?_⟩, ⟨Nat.le_of_lt h1, h2⟩⟩
      simp only [ByteRange.stop] at h1 h2 h3 ⊢
      omega

private theorem byteRange_overlapClass_iff {a b : ByteRange} :
    a.OverlapClass b ↔ ¬ a.disjoint b :=
  ⟨byteRange_overlapClass_not_disjoint, byteRange_overlap_classification⟩

/-- Element stride of a positive-size element type. -/
structure Stride where
  bytes : Nat
  positive : 0 < bytes
  fitsExtent : bytes ≤ FAT_MAX_EXTENT_BYTES

/-- An original object: base address, user-requested byte length and allocator capacity. -/
structure Origin where
  base : Nat
  requested : Nat
  capacity : Nat
  requested_le_capacity : requested ≤ capacity
  deriving DecidableEq

/-- Original object-relative user interval `[0, requested)`. -/
def Origin.userRange (origin : Origin) : ByteRange :=
  { start := 0, extent := origin.requested }

/-- Original object's absolute user interval `[base, base + requested)`. -/
def Origin.addressRange (origin : Origin) : ByteRange :=
  { start := origin.base, extent := origin.requested }

/-- A byte view whose interval is authorized by its original object's requested range. -/
structure AuthorizedView where
  origin : Origin
  bytes : ByteRange
  authorized : Within bytes origin.userRange

/-- A 32-bit pointer offset field can store values in `[0, FAT_MAX_EXTENT_BYTES]`. -/
def fitsOffset32 (offset : Nat) : Prop :=
  offset ≤ FAT_MAX_EXTENT_BYTES

/-- A 32-bit pointer extent field can store values in `[0, FAT_MAX_EXTENT_BYTES]`. -/
def fitsExtent32 (extent : Nat) : Prop :=
  extent ≤ FAT_MAX_EXTENT_BYTES

/-- Stored pointer offset and extent fields are both representable in 32 bits. -/
def fullPointerFieldsFit32 (offset extent : Nat) : Prop :=
  fitsOffset32 offset ∧ fitsExtent32 extent

/-- A natural number is representable as an unsigned 64-bit address. -/
def addressFits64 (address : Nat) : Prop :=
  address < U64_LIMIT

/-- Forming `[base + offset, base + offset + byteCount)` does not overflow 64 bits. -/
def addressSpanFits64 (base offset byteCount : Nat) : Prop :=
  addressFits64 (base + offset) ∧ addressFits64 (base + offset + byteCount)

instance decidableAddressFits64 (address : Nat) : Decidable (addressFits64 address) := by
  unfold addressFits64 U64_LIMIT
  infer_instance

instance decidableAddressSpanFits64 (base offset byteCount : Nat) :
    Decidable (addressSpanFits64 base offset byteCount) := by
  unfold addressSpanFits64
  infer_instance

theorem authorizedView_stop_le_requested (view : AuthorizedView) :
    view.bytes.stop ≤ view.origin.requested := by
  simpa [Origin.userRange, ByteRange.stop] using view.authorized.2

theorem authorizedView_stop_le_capacity (view : AuthorizedView) :
    view.bytes.stop ≤ view.origin.capacity :=
  Nat.le_trans (authorizedView_stop_le_requested view) view.origin.requested_le_capacity

theorem authorizedView_not_in_padding (view : AuthorizedView) {position : Nat}
    (hpad : view.origin.requested ≤ position) : ¬ view.bytes.contains position := by
  intro hcontains
  have hstop := authorizedView_stop_le_requested view
  exact Nat.lt_irrefl position
    (Nat.lt_of_lt_of_le hcontains.2 (Nat.le_trans hstop hpad))

/-- Signed byte displacement for an element count; fails when its magnitude exceeds 32 bits. -/
def signedByteDelta (stride : Stride) (elements : Int) : Option Int :=
  if elements.natAbs * stride.bytes ≤ FAT_MAX_EXTENT_BYTES then
    some (elements * (stride.bytes : Int))
  else
    none

theorem signedByteDelta_spec {stride : Stride} {elements delta : Int}
    (h : signedByteDelta stride elements = some delta) :
    delta = elements * (stride.bytes : Int) ∧
      elements.natAbs * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
  unfold signedByteDelta at h
  by_cases hlim : elements.natAbs * stride.bytes ≤ FAT_MAX_EXTENT_BYTES
  · rw [ite_eq_left hlim] at h
    cases h
    exact ⟨rfl, hlim⟩
  · rw [ite_eq_right hlim] at h
    simp at h

/-- A signed element step succeeds at `next` when the result fits the offset field. -/
def stepOK (base offset : Nat) (stride : Stride) (elements : Int)
    (next : Nat) : Prop :=
  ∃ delta : Int,
    signedByteDelta stride elements = some delta ∧
    (offset : Int) + delta = (next : Int) ∧
    fitsOffset32 next ∧
    addressFits64 (base + next)

theorem stepOK_offset_eq {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (h : stepOK base offset stride elements next) :
    (offset : Int) + elements * (stride.bytes : Int) = (next : Int) := by
  rcases h with ⟨delta, hdelta, hnext, _⟩
  have hspec := (signedByteDelta_spec hdelta).1
  rw [hspec] at hnext
  exact hnext

theorem stepOK_address_fits {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (h : stepOK base offset stride elements next) :
    addressFits64 (base + next) := by
  rcases h with ⟨_, _, _, _, haddr⟩
  exact haddr

theorem stepOK_fitsOffset32 {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (h : stepOK base offset stride elements next) : fitsOffset32 next := by
  rcases h with ⟨_, _, _, hfit, _⟩
  exact hfit

theorem stepOK_displacement_too_large_fails {base offset : Nat}
    {stride : Stride} {elements : Int} {next : Nat}
    (hlim : FAT_MAX_EXTENT_BYTES < elements.natAbs * stride.bytes) :
    ¬ stepOK base offset stride elements next := by
  intro hstep
  rcases hstep with ⟨delta, hdelta, _⟩
  have hbound := (signedByteDelta_spec hdelta).2
  exact Nat.not_le_of_gt hlim hbound

theorem stepOK_negative_fails {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (hneg : (offset : Int) + elements * (stride.bytes : Int) < 0) :
    ¬ stepOK base offset stride elements next := by
  intro hstep
  have heq := stepOK_offset_eq hstep
  rw [heq] at hneg
  exact (Int.not_lt.mpr (Int.natCast_nonneg next)) hneg

theorem stepOK_address_overflow_fails {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (hover : ¬ addressFits64 (base + next)) :
    ¬ stepOK base offset stride elements next :=
  fun hstep => hover (stepOK_address_fits hstep)

theorem stepOK_to_extent_succeeds {base offset extent : Nat} {stride : Stride}
    {elements : Int}
    (hlim : elements.natAbs * stride.bytes ≤ FAT_MAX_EXTENT_BYTES)
    (heq : (offset : Int) + elements * (stride.bytes : Int) = (extent : Int))
    (hfit : fitsOffset32 extent)
    (haddr : addressFits64 (base + extent)) :
    stepOK base offset stride elements extent := by
  refine ⟨elements * (stride.bytes : Int), ?_, heq, hfit, haddr⟩
  simp [signedByteDelta, hlim]

theorem stepOK_of_conditions {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat}
    (hlim : elements.natAbs * stride.bytes ≤ FAT_MAX_EXTENT_BYTES)
    (heq : (offset : Int) + elements * (stride.bytes : Int) = (next : Int))
    (hle : fitsOffset32 next)
    (haddr : addressFits64 (base + next)) :
    stepOK base offset stride elements next := by
  refine ⟨elements * (stride.bytes : Int), ?_, heq, hle, haddr⟩
  simp [signedByteDelta, hlim]

/-- A result outside the 32-bit offset field cannot be stored. -/
private theorem stepOK_offset_too_large_fails {base offset : Nat} {stride : Stride}
    {elements : Int} {next : Nat} (hnext : FAT_MAX_EXTENT_BYTES < next) :
    ¬ stepOK base offset stride elements next := by
  intro hstep
  have hfit := stepOK_fitsOffset32 hstep
  unfold fitsOffset32 at hfit
  omega

/-- Complete access-span check at a full-pointer offset. -/
def inBounds (base offset extent byteCount : Nat) : Prop :=
  offset ≤ extent ∧
  offset + byteCount ≤ extent ∧
  addressSpanFits64 base offset byteCount

instance decidableInBounds (base offset extent byteCount : Nat) :
    Decidable (inBounds base offset extent byteCount) := by
  unfold inBounds
  infer_instance

theorem inBounds_offset_le_extent {base offset extent byteCount : Nat}
    (h : inBounds base offset extent byteCount) : offset ≤ extent :=
  h.1

theorem inBounds_span_le_extent {base offset extent byteCount : Nat}
    (h : inBounds base offset extent byteCount) : offset + byteCount ≤ extent :=
  h.2.1

theorem inBounds_address_span_fits64 {base offset extent byteCount : Nat}
    (h : inBounds base offset extent byteCount) :
    addressSpanFits64 base offset byteCount :=
  h.2.2

theorem inBounds_span_within {base offset extent byteCount : Nat}
    (h : inBounds base offset extent byteCount) :
    Within { start := offset, extent := byteCount } { start := 0, extent := extent } := by
  unfold Within ByteRange.stop
  refine ⟨Nat.zero_le offset, ?_⟩
  simpa using h.2.1

theorem inBounds_at_extent_empty {base extent : Nat}
    (haddr : addressFits64 (base + extent)) :
    inBounds base extent extent 0 := by
  refine ⟨Nat.le_refl _, Nat.le_refl _, ?_⟩
  exact ⟨haddr, haddr⟩

theorem inBounds_at_extent_nonempty_fails {base extent byteCount : Nat}
    (hpos : 0 < byteCount) : ¬ inBounds base extent extent byteCount := by
  intro h
  have hspan := inBounds_span_le_extent h
  have hgt : extent < extent + byteCount := Nat.lt_add_of_pos_right hpos
  exact Nat.not_le_of_gt hgt hspan

/-- Full pointer, slice or element reference sharing an origin and lifetime credential. -/
inductive View where
  | pointer (origin : Origin) (token : Token) (dataAt offset extent : Nat)
      (fields : fullPointerFieldsFit32 offset extent)
      (authorized : Within { start := dataAt, extent := extent } origin.userRange)
  | slice (origin : Origin) (token : Token) (stride : Stride)
      (start length : Nat)
      (authorized : Within { start := start, extent := length * stride.bytes } origin.userRange)
  | reference (origin : Origin) (token : Token) (stride : Stride) (offset : Nat)
      (authorized : Within { start := offset, extent := stride.bytes } origin.userRange)

def View.origin : View → Origin
  | .pointer origin _ _ _ _ _ _ => origin
  | .slice origin _ _ _ _ _ => origin
  | .reference origin _ _ _ _ => origin

def View.token : View → Token
  | .pointer _ token _ _ _ _ _ => token
  | .slice _ token _ _ _ _ => token
  | .reference _ token _ _ _ => token

def View.bytes : View → ByteRange
  | .pointer _ _ dataAt _ extent _ _ => { start := dataAt, extent := extent }
  | .slice _ _ stride start length _ => { start := start, extent := length * stride.bytes }
  | .reference _ _ stride offset _ => { start := offset, extent := stride.bytes }

theorem View.authorized (view : View) : Within view.bytes view.origin.userRange := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized => exact authorized
  | slice origin token stride start length authorized => exact authorized
  | reference origin token stride offset authorized => exact authorized

def View.sliceLength? : View → Option Nat
  | .slice _ _ _ _ length _ => some length
  | _ => none

theorem fullPointer_slice_within_range {offset extent : Nat}
    (stride : Stride) (hoff : offset ≤ extent) :
    Within { start := offset, extent := (extent - offset) / stride.bytes * stride.bytes }
      { start := 0, extent := extent } := by
  have hdiv : (extent - offset) / stride.bytes * stride.bytes ≤ extent - offset :=
    Nat.div_mul_le_self (extent - offset) stride.bytes
  have hsum : offset + (extent - offset) = extent := Nat.add_sub_of_le hoff
  have hstop : offset + ((extent - offset) / stride.bytes * stride.bytes) ≤ extent := by
    have h := Nat.add_le_add_left hdiv offset
    rwa [hsum] at h
  unfold Within ByteRange.stop
  exact ⟨Nat.zero_le offset, by simpa using hstop⟩

theorem fullPointer_slice_within {origin : Origin} {dataAt offset extent : Nat}
    (stride : Stride) (hoff : offset ≤ extent)
    (authorized : Within { start := dataAt, extent := extent } origin.userRange) :
    Within { start := dataAt + offset, extent := (extent - offset) / stride.bytes * stride.bytes }
      origin.userRange := by
  have hlocal := fullPointer_slice_within_range (offset := offset) (extent := extent) stride hoff
  simp only [Within, ByteRange.stop, Origin.userRange] at hlocal authorized ⊢
  constructor <;> omega

theorem subSlice_within_parent {stride : Stride} {start length lo hi : Nat}
    (hlo : lo ≤ hi) (hhi : hi ≤ length) :
    Within { start := start + lo * stride.bytes, extent := (hi - lo) * stride.bytes }
      { start := start, extent := length * stride.bytes } := by
  have hstopEq : start + lo * stride.bytes + (hi - lo) * stride.bytes =
      start + hi * stride.bytes := by
    rw [Nat.add_assoc, ← Nat.add_mul, Nat.add_sub_of_le hlo]
  have hmul : hi * stride.bytes ≤ length * stride.bytes :=
    Nat.mul_le_mul_right stride.bytes hhi
  have hstopLe : start + hi * stride.bytes ≤ start + length * stride.bytes :=
    Nat.add_le_add_left hmul start
  have hstop : start + lo * stride.bytes + (hi - lo) * stride.bytes ≤
      start + length * stride.bytes := by
    rw [hstopEq]
    exact hstopLe
  unfold Within ByteRange.stop
  exact ⟨Nat.le_add_right start (lo * stride.bytes), by simpa using hstop⟩

theorem subSlice_range_within {origin : Origin} {stride : Stride}
    {start length lo hi : Nat} (hlo : lo ≤ hi) (hhi : hi ≤ length)
    (authorized : Within { start := start, extent := length * stride.bytes } origin.userRange) :
    Within { start := start + lo * stride.bytes, extent := (hi - lo) * stride.bytes }
      origin.userRange :=
  within_trans (subSlice_within_parent (stride := stride) hlo hhi) authorized

theorem pointer_reference_within_parent {base offset extent : Nat} {stride : Stride}
    (hbounds : inBounds base offset extent stride.bytes) :
    Within { start := offset, extent := stride.bytes } { start := 0, extent := extent } := by
  unfold Within ByteRange.stop
  exact ⟨Nat.zero_le offset, by simpa using hbounds.2.1⟩

theorem pointer_reference_within {origin : Origin} {base dataAt offset extent : Nat}
    {stride : Stride}
    (authorized : Within { start := dataAt, extent := extent } origin.userRange)
    (hbounds : inBounds base offset extent stride.bytes) :
    Within { start := dataAt + offset, extent := stride.bytes } origin.userRange := by
  simp only [Within, ByteRange.stop, Origin.userRange] at authorized ⊢
  have hle := inBounds_span_le_extent hbounds
  constructor <;> omega

theorem slice_reference_within_parent {stride : Stride} {start length : Nat}
    (hnonempty : 0 < length) :
    Within { start := start, extent := stride.bytes }
      { start := start, extent := length * stride.bytes } := by
  have hle : 1 ≤ length := Nat.succ_le_of_lt hnonempty
  have hmul : stride.bytes ≤ length * stride.bytes := by
    have h := Nat.mul_le_mul_right stride.bytes hle
    simpa using h
  have hstop : start + stride.bytes ≤ start + length * stride.bytes :=
    Nat.add_le_add_left hmul start
  unfold Within ByteRange.stop
  exact ⟨Nat.le_refl start, by simpa using hstop⟩

theorem slice_reference_within {origin : Origin} {stride : Stride} {start length : Nat}
    (hnonempty : 0 < length)
    (authorized : Within { start := start, extent := length * stride.bytes } origin.userRange) :
    Within { start := start, extent := stride.bytes } origin.userRange :=
  within_trans (slice_reference_within_parent (stride := stride) hnonempty) authorized

/-- Convert a full pointer into a slice covering the remaining complete elements. -/
def fullPointerToSlice (view : View) (stride : Stride) : Option View :=
  match view with
  | .pointer origin token dataAt offset extent _fields authorized =>
      if hbounds : inBounds (origin.base + dataAt) offset extent 0 then
        some (.slice origin token stride (dataAt + offset)
          ((extent - offset) / stride.bytes)
          (fullPointer_slice_within stride (inBounds_offset_le_extent hbounds) authorized))
      else
        none
  | _ => none

/-- Shrink an existing slice to element range `[lo, hi)` without checking liveness. -/
def subSlice (view : View) (lo hi : Nat) : Option View :=
  match view with
  | .slice origin token stride start length authorized =>
      if hrange : lo ≤ hi ∧ hi ≤ length then
        if _haddr : addressFits64 (origin.base + start + hi * stride.bytes) then
          some (.slice origin token stride (start + lo * stride.bytes) (hi - lo)
            (subSlice_range_within hrange.1 hrange.2 authorized))
        else
          none
      else
        none
  | _ => none

/-- Form a reference from a full pointer after checking the complete element span. -/
def fullPointerToReference (view : View) (stride : Stride) : Option View :=
  match view with
  | .pointer origin token dataAt offset extent _fields authorized =>
      if hbounds : inBounds (origin.base + dataAt) offset extent stride.bytes then
        some (.reference origin token stride (dataAt + offset)
          (pointer_reference_within authorized hbounds))
      else
        none
  | _ => none

/-- Heap-object extent check for a full slice view; non-heap slots skip the extent check. -/
def sliceHeapRange (origin : Origin) (token : Token) (stride : Stride)
    (start length : Nat) : Prop :=
  match token with
  | .heap _ => length = 0 ∨ start + length * stride.bytes ≤ origin.requested
  | .frame _ => True
  | .static _ _ => True

/-- Checks for converting a slice to a reference: credential, non-null data, 64-bit span, heap extent. -/
def sliceViewCheck (locks : Locks) (origin : Origin) (token : Token)
    (stride : Stride) (start length : Nat) : Prop :=
  live locks token ∧
  (length = 0 ∨ origin.base + start ≠ 0) ∧
  addressSpanFits64 origin.base start (length * stride.bytes) ∧
  sliceHeapRange origin token stride start length

theorem sliceViewCheck_live {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    (h : sliceViewCheck locks origin token stride start length) :
    live locks token :=
  h.1

theorem sliceViewCheck_nonnull {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    (h : sliceViewCheck locks origin token stride start length) :
    length = 0 ∨ origin.base + start ≠ 0 :=
  h.2.1

theorem sliceViewCheck_nonzero_of_nonempty {locks : Locks} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    (h : sliceViewCheck locks origin token stride start length) (hnonempty : 0 < length) :
    origin.base + start ≠ 0 :=
  h.2.1.resolve_left (Nat.ne_of_gt hnonempty)

theorem sliceViewCheck_addressSpan {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    (h : sliceViewCheck locks origin token stride start length) :
    addressSpanFits64 origin.base start (length * stride.bytes) :=
  h.2.2.1

theorem sliceViewCheck_heapRange {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    (h : sliceViewCheck locks origin token stride start length) :
    sliceHeapRange origin token stride start length :=
  h.2.2.2

instance decidableLive (locks : Locks) (token : Token) : Decidable (live locks token) := by
  unfold live
  cases token with
  | heap token =>
    unfold heapLive
    infer_instance
  | frame token =>
    unfold frameLive
    infer_instance
  | static slot key =>
    unfold staticKey
    cases slot <;> infer_instance

instance decidableSliceHeapRange (origin : Origin) (token : Token) (stride : Stride)
    (start length : Nat) : Decidable (sliceHeapRange origin token stride start length) := by
  unfold sliceHeapRange
  cases token <;> dsimp only <;> infer_instance

instance decidableSliceViewCheck (locks : Locks) (origin : Origin) (token : Token)
    (stride : Stride) (start length : Nat) :
    Decidable (sliceViewCheck locks origin token stride start length) := by
  unfold sliceViewCheck
  infer_instance

/-- Form a reference at the start of a nonempty slice after the full view check. -/
def sliceToReference (locks : Locks) (view : View) : Option View :=
  match view with
  | .slice origin token stride start length authorized =>
      if hnonempty : 0 < length then
        if _hview : sliceViewCheck locks origin token stride start length then
          some (.reference origin token stride start
            (slice_reference_within hnonempty authorized))
        else
          none
      else
        none
  | _ => none

theorem fullPointerToSlice_result {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToSlice (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    ∃ auth, result = .slice origin token stride (dataAt + offset)
      ((extent - offset) / stride.bytes) auth := by
  unfold fullPointerToSlice at h
  dsimp only at h
  by_cases hbounds : inBounds (origin.base + dataAt) offset extent 0
  · rw [dite_eq_left hbounds] at h
    cases h
    exact ⟨_, rfl⟩
  · rw [dite_eq_right hbounds] at h
    simp at h

theorem fullPointerToSlice_bounds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToSlice (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    inBounds (origin.base + dataAt) offset extent 0 := by
  unfold fullPointerToSlice at h
  dsimp only at h
  by_cases hbounds : inBounds (origin.base + dataAt) offset extent 0
  · exact hbounds
  · rw [dite_eq_right hbounds] at h
    simp at h

theorem fullPointerToSlice_length {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToSlice (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    result.sliceLength? = some ((extent - offset) / stride.bytes) := by
  obtain ⟨auth, rfl⟩ := fullPointerToSlice_result h
  rfl

theorem fullPointerToSlice_bytes {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToSlice (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    result.bytes = { start := dataAt + offset, extent := ((extent - offset) / stride.bytes) * stride.bytes } := by
  obtain ⟨auth, rfl⟩ := fullPointerToSlice_result h
  rfl

theorem fullPointerToSlice_preserves {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToSlice (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    result.origin = origin ∧ result.token = token := by
  obtain ⟨auth, rfl⟩ := fullPointerToSlice_result h
  exact ⟨rfl, rfl⟩

theorem subSlice_result {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : subSlice (.slice origin token stride start length authorized) lo hi = some result) :
    lo ≤ hi ∧ hi ≤ length ∧
      ∃ auth, result = .slice origin token stride (start + lo * stride.bytes) (hi - lo) auth := by
  unfold subSlice at h
  dsimp only at h
  by_cases hrange : lo ≤ hi ∧ hi ≤ length
  · rw [dite_eq_left hrange] at h
    by_cases haddr : addressFits64 (origin.base + start + hi * stride.bytes)
    · rw [dite_eq_left haddr] at h
      cases h
      exact ⟨hrange.1, hrange.2, _, rfl⟩
    · rw [dite_eq_right haddr] at h
      simp at h
  · rw [dite_eq_right hrange] at h
    simp at h

theorem subSlice_token {view result : View} {lo hi : Nat}
    (h : subSlice view lo hi = some result) : result.token = view.token := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized => simp [subSlice] at h
  | reference origin token stride offset authorized => simp [subSlice] at h
  | slice origin token stride start length authorized =>
    obtain ⟨_, _, auth, rfl⟩ := subSlice_result h
    rfl

theorem subSlice_preserves {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : subSlice (.slice origin token stride start length authorized) lo hi = some result) :
    result.origin = origin ∧ result.token = token := by
  obtain ⟨_, _, auth, rfl⟩ := subSlice_result h
  exact ⟨rfl, rfl⟩

theorem subSlice_not_live {locks : Locks} {view result : View} {lo hi : Nat}
    (h : subSlice view lo hi = some result) (hnot : ¬ live locks view.token) :
    ¬ live locks result.token := by
  intro hlive
  rw [subSlice_token h] at hlive
  exact hnot hlive

theorem subSlice_live_iff {locks : Locks} {view result : View} {lo hi : Nat}
    (h : subSlice view lo hi = some result) :
    live locks result.token ↔ live locks view.token := by
  rw [subSlice_token h]

theorem subSlice_succeeds_of_range {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hrange : lo ≤ hi ∧ hi ≤ length)
    (haddr : addressFits64 (origin.base + start + hi * stride.bytes)) :
    ∃ auth, subSlice (.slice origin token stride start length authorized) lo hi =
      some (.slice origin token stride (start + lo * stride.bytes) (hi - lo) auth) := by
  unfold subSlice
  dsimp only
  rw [dite_eq_left hrange]
  rw [dite_eq_left haddr]
  exact ⟨_, rfl⟩

theorem subSlice_invalid_keeps_invalid {locks : Locks} {origin : Origin}
    {token : Token} {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hnot : ¬ live locks token)
    (hrange : lo ≤ hi ∧ hi ≤ length)
    (haddr : addressFits64 (origin.base + start + hi * stride.bytes)) :
    ∃ result, subSlice (.slice origin token stride start length authorized) lo hi = some result ∧
      ¬ live locks result.token := by
  obtain ⟨auth, hres⟩ := subSlice_succeeds_of_range hrange haddr
  refine ⟨.slice origin token stride (start + lo * stride.bytes) (hi - lo) auth, hres, ?_⟩
  change ¬ live locks token
  exact hnot

theorem fullPointerToReference_result {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToReference (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    ∃ auth, result = .reference origin token stride (dataAt + offset) auth := by
  unfold fullPointerToReference at h
  dsimp only at h
  by_cases hbounds : inBounds (origin.base + dataAt) offset extent stride.bytes
  · rw [dite_eq_left hbounds] at h
    cases h
    exact ⟨_, rfl⟩
  · rw [dite_eq_right hbounds] at h
    simp at h

theorem fullPointerToReference_bounds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToReference (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    inBounds (origin.base + dataAt) offset extent stride.bytes := by
  unfold fullPointerToReference at h
  dsimp only at h
  by_cases hbounds : inBounds (origin.base + dataAt) offset extent stride.bytes
  · exact hbounds
  · rw [dite_eq_right hbounds] at h
    simp at h

theorem fullPointerToReference_preserves {origin : Origin} {token : Token}
    {dataAt offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {result : View}
    (h : fullPointerToReference (.pointer origin token dataAt offset extent fields authorized) stride =
      some result) :
    result.origin = origin ∧ result.token = token := by
  obtain ⟨auth, rfl⟩ := fullPointerToReference_result h
  exact ⟨rfl, rfl⟩

theorem sliceToReference_result {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    0 < length ∧ sliceViewCheck locks origin token stride start length ∧
      ∃ auth, result = .reference origin token stride start auth := by
  unfold sliceToReference at h
  dsimp only at h
  by_cases hnonempty : 0 < length
  · rw [dite_eq_left hnonempty] at h
    by_cases hview : sliceViewCheck locks origin token stride start length
    · rw [dite_eq_left hview] at h
      cases h
      exact ⟨hnonempty, hview, _, rfl⟩
    · rw [dite_eq_right hview] at h
      simp at h
  · rw [dite_eq_right hnonempty] at h
    simp at h

theorem sliceToReference_check {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    sliceViewCheck locks origin token stride start length :=
  (sliceToReference_result h).2.1

theorem sliceToReference_live {locks : Locks} {view result : View}
    (h : sliceToReference locks view = some result) : live locks view.token := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized => simp [sliceToReference] at h
  | reference origin token stride offset authorized => simp [sliceToReference] at h
  | slice origin token stride start length authorized =>
    exact sliceViewCheck_live (sliceToReference_check h)

theorem sliceToReference_bounds {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    inBounds origin.base start (start + length * stride.bytes) (length * stride.bytes) := by
  have hcheck := sliceToReference_check h
  refine ⟨Nat.le_add_right start (length * stride.bytes), Nat.le_refl _, ?_⟩
  exact sliceViewCheck_addressSpan hcheck

theorem sliceToReference_preserves {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    result.origin = origin ∧ result.token = token := by
  obtain ⟨_, _, auth, rfl⟩ := sliceToReference_result h
  exact ⟨rfl, rfl⟩

theorem sliceToReference_requires_nonempty {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    0 < length :=
  (sliceToReference_result h).1

theorem sliceToReference_nonzero {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {result : View}
    (h : sliceToReference locks (.slice origin token stride start length authorized) = some result) :
    origin.base + start ≠ 0 :=
  sliceViewCheck_nonzero_of_nonempty (sliceToReference_check h) (sliceToReference_requires_nonempty h)

theorem sliceToReference_none_of_not_live {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hnonempty : 0 < length) (hnot : ¬ live locks token) :
    sliceToReference locks (.slice origin token stride start length authorized) = none := by
  unfold sliceToReference
  dsimp only
  rw [dite_eq_left hnonempty]
  have hcheck : ¬ sliceViewCheck locks origin token stride start length :=
    fun hview => hnot (sliceViewCheck_live hview)
  rw [dite_eq_right hcheck]

theorem sliceToReference_succeeds {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hnonempty : 0 < length) (hlive : live locks token)
    (hnonzero : origin.base + start ≠ 0)
    (haddr : addressSpanFits64 origin.base start (length * stride.bytes)) :
    ∃ auth, sliceToReference locks (.slice origin token stride start length authorized) =
      some (.reference origin token stride start auth) := by
  have hwithin : start + length * stride.bytes ≤ origin.requested := by
    simpa [Within, ByteRange.stop, Origin.userRange] using authorized.2
  have hcheck : sliceViewCheck locks origin token stride start length := by
    refine ⟨hlive, Or.inr hnonzero, haddr, ?_⟩
    cases token with
    | heap _ => exact Or.inr hwithin
    | frame _ => trivial
    | static _ _ => trivial
  unfold sliceToReference
  dsimp only
  rw [dite_eq_left hnonempty]
  rw [dite_eq_left hcheck]
  exact ⟨slice_reference_within hnonempty authorized, rfl⟩

theorem sliceToReference_empty_fails {locks : Locks} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    (hzero : length = 0) :
    sliceToReference locks (.slice origin token stride start length authorized) = none := by
  unfold sliceToReference
  dsimp only
  have hnot : ¬ 0 < length := by
    rw [hzero]
    exact Nat.lt_irrefl 0
  rw [dite_eq_right hnot]

/-- Static field layout evidence: a field range lies within its base element. -/
structure FieldLayout where
  base : Stride
  fieldOffset : Nat
  field : Stride
  fits : fieldOffset + field.bytes ≤ base.bytes

/-- Spatial access rule for a view's own form. -/
def View.accessOK (view : View) (accessOffset byteCount : Nat) : Prop :=
  match view with
  | .pointer origin _ dataAt offset extent _ _ =>
      accessOffset = dataAt + offset ∧ inBounds (origin.base + dataAt) offset extent byteCount
  | .slice _ _ stride start length _ =>
      start ≤ accessOffset ∧ accessOffset + byteCount ≤ start + length * stride.bytes
  | .reference _ _ stride offset _ =>
      accessOffset = offset ∧ byteCount = stride.bytes

instance decidableAccessOK (view : View) (accessOffset byteCount : Nat) :
    Decidable (view.accessOK accessOffset byteCount) := by
  unfold View.accessOK
  cases view <;> dsimp only <;> infer_instance

/-- Field base validity: the complete base element must be accessible, and slice starts must be element-aligned. -/
def View.fieldBaseOK (view : View) (layout : FieldLayout) (baseOffset : Nat) : Prop :=
  view.accessOK baseOffset layout.base.bytes ∧
  match view with
  | .slice _ _ stride start length _ =>
      layout.base.bytes = stride.bytes ∧
      start ≤ baseOffset ∧
      (baseOffset - start) % stride.bytes = 0 ∧
      (baseOffset - start) / stride.bytes < length
  | _ => True

instance decidableFieldBaseOK (view : View) (layout : FieldLayout) (baseOffset : Nat) :
    Decidable (view.fieldBaseOK layout baseOffset) := by
  unfold View.fieldBaseOK
  cases view <;> dsimp only <;> infer_instance

theorem access_within_view {view : View} {accessOffset byteCount : Nat}
    (h : view.accessOK accessOffset byteCount) :
    Within { start := accessOffset, extent := byteCount } view.bytes := by
  cases view with
  | pointer origin token dataAt offset extent fields authorized =>
    rcases h with ⟨haccessOffset, hbounds⟩
    rw [haccessOffset]
    change Within { start := dataAt + offset, extent := byteCount }
      { start := dataAt, extent := extent }
    unfold Within ByteRange.stop
    dsimp only
    have hspan := hbounds.2.1
    constructor <;> omega
  | slice origin token stride start length authorized =>
    rcases h with ⟨hstart, hstop⟩
    change Within { start := accessOffset, extent := byteCount }
      { start := start, extent := length * stride.bytes }
    unfold Within ByteRange.stop
    exact ⟨hstart, by simpa using hstop⟩
  | reference origin token stride offset authorized =>
    rcases h with ⟨haccessOffset, hbyteCount⟩
    rw [haccessOffset, hbyteCount]
    change Within { start := offset, extent := stride.bytes }
      { start := offset, extent := stride.bytes }
    exact within_refl _

theorem access_within_origin {view : View} {accessOffset byteCount : Nat}
    (h : view.accessOK accessOffset byteCount) :
    Within { start := accessOffset, extent := byteCount } view.origin.userRange :=
  within_trans (access_within_view h) (View.authorized view)

theorem field_range_within_base (layout : FieldLayout) (baseOffset : Nat) :
    Within { start := baseOffset + layout.fieldOffset, extent := layout.field.bytes }
      { start := baseOffset, extent := layout.base.bytes } := by
  unfold Within ByteRange.stop
  constructor
  · exact Nat.le_add_right baseOffset layout.fieldOffset
  · have h := Nat.add_le_add_left layout.fits baseOffset
    simpa [Nat.add_assoc] using h

/-- Form a reference to a field from an accessible complete base element. -/
def fieldReference (view : View) (layout : FieldLayout) (baseOffset : Nat) : Option View :=
  if hbase : view.fieldBaseOK layout baseOffset then
    some (.reference view.origin view.token layout.field
      (baseOffset + layout.fieldOffset)
      (within_trans (field_range_within_base layout baseOffset) (access_within_origin hbase.1)))
  else
    none

theorem fieldReference_result {view : View} {layout : FieldLayout} {baseOffset : Nat}
    {result : View}
    (h : fieldReference view layout baseOffset = some result) :
    ∃ auth, result = .reference view.origin view.token layout.field
      (baseOffset + layout.fieldOffset) auth := by
  unfold fieldReference at h
  by_cases hbase : view.fieldBaseOK layout baseOffset
  · rw [dite_eq_left hbase] at h
    cases h
    exact ⟨_, rfl⟩
  · rw [dite_eq_right hbase] at h
    simp at h

theorem fieldReference_fieldBaseOK {view : View} {layout : FieldLayout} {baseOffset : Nat}
    {result : View}
    (h : fieldReference view layout baseOffset = some result) :
    view.fieldBaseOK layout baseOffset := by
  unfold fieldReference at h
  by_cases hbase : view.fieldBaseOK layout baseOffset
  · exact hbase
  · rw [dite_eq_right hbase] at h
    simp at h

theorem fieldReference_bounds {view : View} {layout : FieldLayout} {baseOffset : Nat}
    {result : View}
    (h : fieldReference view layout baseOffset = some result) :
    view.accessOK baseOffset layout.base.bytes :=
  (fieldReference_fieldBaseOK h).1

theorem fieldReference_slice_element {origin : Origin} {token : Token} {stride : Stride}
    {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {layout : FieldLayout} {baseOffset : Nat} {result : View}
    (h : fieldReference (.slice origin token stride start length authorized) layout baseOffset =
      some result) :
    ∃ index : Nat,
      index < length ∧
      baseOffset = start + index * stride.bytes ∧
      layout.base.bytes = stride.bytes ∧
      Within { start := baseOffset + layout.fieldOffset, extent := layout.field.bytes }
        { start := start + index * stride.bytes, extent := stride.bytes } := by
  have hbase := fieldReference_fieldBaseOK h
  unfold View.fieldBaseOK at hbase
  dsimp only at hbase
  obtain ⟨_, hstride, hstart, hmod, hquot⟩ := hbase
  have hdiff : baseOffset - start =
      ((baseOffset - start) / stride.bytes) * stride.bytes := by
    have hdm := Nat.div_add_mod (baseOffset - start) stride.bytes
    rw [hmod, Nat.add_zero, Nat.mul_comm] at hdm
    exact hdm.symm
  have hoffset : baseOffset = start + ((baseOffset - start) / stride.bytes) * stride.bytes := by
    have hsum := Nat.add_sub_of_le hstart
    rw [hdiff] at hsum
    exact hsum.symm
  refine ⟨(baseOffset - start) / stride.bytes, hquot, hoffset, hstride, ?_⟩
  have hfield := field_range_within_base layout baseOffset
  have houter : ({ start := baseOffset, extent := layout.base.bytes } : ByteRange) =
      { start := start + ((baseOffset - start) / stride.bytes) * stride.bytes,
        extent := stride.bytes } := by
    rw [← hoffset, hstride]
  rwa [houter] at hfield

theorem fieldReference_preserves {view result : View} {layout : FieldLayout}
    {baseOffset : Nat}
    (h : fieldReference view layout baseOffset = some result) :
    result.origin = view.origin ∧ result.token = view.token := by
  obtain ⟨auth, rfl⟩ := fieldReference_result h
  exact ⟨rfl, rfl⟩

theorem fieldReference_within_origin {view result : View} {layout : FieldLayout}
    {baseOffset : Nat}
    (h : fieldReference view layout baseOffset = some result) :
    Within { start := baseOffset + layout.fieldOffset, extent := layout.field.bytes }
      view.origin.userRange := by
  obtain ⟨auth, rfl⟩ := fieldReference_result h
  exact auth

theorem reference_accessOK {origin : Origin} {token : Token} {stride : Stride}
    {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange} :
    (View.reference origin token stride offset authorized).accessOK offset stride.bytes :=
  ⟨rfl, rfl⟩

theorem reference_range_within_origin {origin : Origin} {token : Token}
    {stride : Stride} {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange} :
    Within (View.reference origin token stride offset authorized).bytes
      (View.reference origin token stride offset authorized).origin.userRange :=
  View.authorized (View.reference origin token stride offset authorized)

/-- One successful view derivation step. -/
inductive ViewStep : View → View → Prop
  | pointerSlice {view child : View} {stride : Stride}
      (h : fullPointerToSlice view stride = some child) : ViewStep view child
  | subSlice {view child : View} {lo hi : Nat}
      (h : subSlice view lo hi = some child) : ViewStep view child
  | pointerReference {view child : View} {stride : Stride}
      (h : fullPointerToReference view stride = some child) : ViewStep view child
  | sliceReference {locks : Locks} {view child : View}
      (h : sliceToReference locks view = some child) : ViewStep view child
  | field {view child : View} (layout : FieldLayout) (baseOffset : Nat)
      (h : fieldReference view layout baseOffset = some child) : ViewStep view child

theorem view_monotone {parent child : View} (h : ViewStep parent child) :
    child.origin = parent.origin ∧ child.token = parent.token ∧
      Within child.bytes parent.bytes := by
  cases h with
  | pointerSlice hconv =>
    rename_i stride
    cases parent with
    | pointer origin token dataAt offset extent fields authorized =>
      have hbounds := fullPointerToSlice_bounds hconv
      obtain ⟨auth, rfl⟩ := fullPointerToSlice_result hconv
      refine ⟨rfl, rfl, ?_⟩
      have hlocal := fullPointer_slice_within_range (offset := offset) (extent := extent)
        stride (inBounds_offset_le_extent hbounds)
      simp only [Within, ByteRange.stop, View.bytes] at hlocal ⊢
      have hspan := hbounds.2.1
      constructor <;> omega
    | slice origin token stride start length authorized => simp [fullPointerToSlice] at hconv
    | reference origin token stride offset authorized => simp [fullPointerToSlice] at hconv
  | subSlice hconv =>
    cases parent with
    | pointer origin token dataAt offset extent fields authorized => simp [subSlice] at hconv
    | slice origin token stride start length authorized =>
      obtain ⟨hlo, hhi, auth, rfl⟩ := subSlice_result hconv
      exact ⟨rfl, rfl, subSlice_within_parent (stride := stride) hlo hhi⟩
    | reference origin token stride offset authorized => simp [subSlice] at hconv
  | pointerReference hconv =>
    cases parent with
    | pointer origin token dataAt offset extent fields authorized =>
      obtain ⟨auth, rfl⟩ := fullPointerToReference_result hconv
      have hbounds := fullPointerToReference_bounds hconv
      refine ⟨rfl, rfl, ?_⟩
      simp only [Within, ByteRange.stop, View.bytes]
      have hspan := hbounds.2.1
      constructor <;> omega
    | slice origin token stride start length authorized => simp [fullPointerToReference] at hconv
    | reference origin token stride offset authorized => simp [fullPointerToReference] at hconv
  | sliceReference hconv =>
    cases parent with
    | pointer origin token dataAt offset extent fields authorized => simp [sliceToReference] at hconv
    | slice origin token stride start length authorized =>
      obtain ⟨hnonempty, hcheck, auth, rfl⟩ := sliceToReference_result hconv
      exact ⟨rfl, rfl, slice_reference_within_parent (stride := stride) hnonempty⟩
    | reference origin token stride offset authorized => simp [sliceToReference] at hconv
  | field layout baseOffset hconv =>
    obtain ⟨auth, rfl⟩ := fieldReference_result hconv
    have hbase := fieldReference_bounds hconv
    refine ⟨rfl, rfl, ?_⟩
    exact within_trans (field_range_within_base layout baseOffset) (access_within_view hbase)

/-- An offset past the extent rejects every access width. -/
private theorem inBounds_fails_of_offset_gt_extent {base offset extent byteCount : Nat}
    (hgt : extent < offset) : ¬ inBounds base offset extent byteCount := by
  intro h
  have hle := inBounds_offset_le_extent h
  omega

/-- An offset past the extent cannot form a reference. -/
private theorem fullPointer_reference_fails_of_offset_gt_extent
    {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hgt : extent < offset) (stride : Stride) :
    ∀ result, fullPointerToReference
      (.pointer origin token dataAt offset extent fields authorized) stride ≠ some result := by
  intro result h
  have hbounds := fullPointerToReference_bounds h
  have hle := inBounds_offset_le_extent hbounds
  omega

/-- An offset past the extent cannot form a field reference. -/
private theorem fullPointer_field_fails_of_offset_gt_extent
    {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hgt : extent < offset) (layout : FieldLayout) (baseOffset : Nat) :
    ∀ result, fieldReference
      (.pointer origin token dataAt offset extent fields authorized) layout baseOffset ≠ some result := by
  intro result h
  have hbase := fieldReference_bounds h
  unfold View.accessOK at hbase
  rcases hbase with ⟨_, hbounds⟩
  have hle := inBounds_offset_le_extent hbounds
  omega

/-- An offset past the extent cannot form even an empty slice. -/
private theorem fullPointer_empty_slice_fails_of_offset_gt_extent
    {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hgt : extent < offset) (stride : Stride) :
    ∀ result, fullPointerToSlice
      (.pointer origin token dataAt offset extent fields authorized) stride ≠ some result := by
  intro result h
  have hbounds := fullPointerToSlice_bounds h
  have hle := inBounds_offset_le_extent hbounds
  omega

/-- Zero or more view derivation steps. -/
inductive ViewSteps : View → View → Prop
  | refl (view : View) : ViewSteps view view
  | head {ancestor mid descendant : View} :
      ViewStep ancestor mid → ViewSteps mid descendant → ViewSteps ancestor descendant

theorem view_steps_monotone {ancestor descendant : View}
    (h : ViewSteps ancestor descendant) :
    descendant.origin = ancestor.origin ∧ descendant.token = ancestor.token ∧
      Within descendant.bytes ancestor.bytes := by
  induction h with
  | refl => exact ⟨rfl, rfl, within_refl _⟩
  | head hstep hrest ih =>
      have hm := view_monotone hstep
      exact ⟨ih.1.trans hm.1, ih.2.1.trans hm.2.1, within_trans ih.2.2 hm.2.2⟩

end YianSafety
