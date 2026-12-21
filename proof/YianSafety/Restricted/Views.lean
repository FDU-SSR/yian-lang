module

import all YianSafety.Core.Safety
import all YianSafety.Provenance.Closure
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.SliceContracts

/-!
# Restricted view operations

Contracts for view construction (`FromParts`, `SliceRange`, `GetPtr`,
`GetLen`), reinterpretation (`BitCast`) and non-owning placeholders
(`Dangling`).  The slice checks and proofs are reused from
`YianSafety.Stdlib.SliceContracts`; all declarations here are private.
-/

namespace YianSafety

/-! ## Shared constants and byte stride -/

/-- Native literal constant-slot word (`FRAME_LOCK_SLOTS` in `runtime.an`). -/
private def LITERAL_WORD : Nat := FRAME_LOCK_SLOTS

/-- Native environment constant-slot word (`FRAME_LOCK_SLOTS + 1`). -/
private def ENV_WORD : Nat := FRAME_LOCK_SLOTS + 1

/-- Byte-element stride used by string views. -/
private def byteStride : Stride := ⟨1, by decide, by decide⟩

private theorem byteStride_bytes : byteStride.bytes = 1 := rfl

private theorem view_read_write_need_live {locks : Locks} {state : State} {view : View}
    (hlocks : state.locks = locks) (hnot : ¬ live locks view.token) :
    (∀ offset byteCount expected, ¬ ∃ state' effect,
      Step state (.read view offset byteCount expected) (.ok state' effect)) ∧
    (∀ offset byteCount value, ¬ ∃ state' effect,
      Step state (.write view offset byteCount value) (.ok state' effect)) := by
  constructor
  · intro offset byteCount expected h
    rcases h with ⟨state', effect, hstep⟩
    cases hstep with
    | read_ok _ haccess _ _ _ _ =>
        have hlive : live state.locks view.token := haccess.1
        rw [hlocks] at hlive
        exact hnot hlive
  · intro offset byteCount value h
    rcases h with ⟨state', effect, hstep⟩
    cases hstep with
    | write_ok _ _ _ _ haccess =>
        have hlive : live state.locks view.token := haccess.1
        rw [hlocks] at hlive
        exact hnot hlive

/-! ## FromParts / SliceRange / GetPtr / GetLen -/

/-- Restricted `@slice_from_parts(source, length)`. -/
private abbrev sliceFromParts (source : View) (length : Nat) (stride : Stride) :
    Except SliceFailure View :=
  sliceFromPartsChecked source length stride

/-- Restricted `@str_from_parts(source, byte_length)`.  Character encoding
validation is not part of this operation; it remains a separate obligation. -/
private abbrev strFromParts (source : View) (length : Nat) :
    Except SliceFailure View :=
  sliceFromPartsChecked source length byteStride

private theorem strFromParts_is_sliceFromParts_bytes (source : View) (length : Nat) :
    strFromParts source length = sliceFromParts source length byteStride := rfl

private theorem sliceFromParts_succeeds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hspan : offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset) (length * stride.bytes)) :
    ∃ v : View,
      sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
        length stride = .ok v ∧
      v = .slice origin token stride (dataAt + offset) length
        (pointer_slice_within authorized hspan.1) ∧
      v.origin = origin ∧ v.token = token ∧
      v.sliceLength? = some length ∧
      v.bytes = { start := dataAt + offset, extent := length * stride.bytes } ∧
      Within { start := dataAt + offset, extent := length * stride.bytes } origin.userRange := by
  let auth : Within { start := dataAt + offset, extent := length * stride.bytes }
      origin.userRange := pointer_slice_within authorized hspan.1
  refine ⟨.slice origin token stride (dataAt + offset) length auth, ?_, rfl, rfl, rfl,
    rfl, rfl, auth⟩
  simp only [sliceFromParts, sliceFromPartsChecked]
  rw [dite_eq_left hbyte, dite_eq_left hspan]

private theorem sliceFromParts_success_implies {source : View} {length : Nat}
    {stride : Stride} {v : View}
    (h : sliceFromParts source length stride = .ok v) :
    ∃ origin token dataAt offset extent fields authorized auth,
      source = .pointer origin token dataAt offset extent fields authorized ∧
      v = .slice origin token stride (dataAt + offset) length auth ∧
      length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes ∧
      offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset) (length * stride.bytes) ∧
      v.origin = origin ∧ v.token = token ∧ v.sliceLength? = some length ∧
      v.bytes = { start := dataAt + offset, extent := length * stride.bytes } := by
  obtain ⟨origin, token, dataAt, offset, extent, fields, authorized, auth,
    hp, hv, horig, htok, hlen, hspan, haddr⟩ :=
    sliceFromPartsChecked_result h
  have hfit : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
    have hle : length * stride.bytes ≤ extent := by
      have hpos := stride.positive
      have hle' : length * stride.bytes ≤ offset + length * stride.bytes :=
        Nat.le_add_left _ _
      omega
    exact Nat.le_trans hle fields.2
  have hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    (Nat.le_div_iff_mul_le stride.positive).2 hfit
  have hbytes : v.bytes = { start := dataAt + offset, extent := length * stride.bytes } := by
    rw [hv]
    rfl
  rw [hp] at horig htok
  refine ⟨origin, token, dataAt, offset, extent, fields, authorized, auth,
    hp, hv, hbyte, hspan, haddr, horig, htok, hlen, hbytes⟩

private theorem sliceFromParts_ok_iff {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride} :
    (∃ v, sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
        length stride = .ok v) ↔
      length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes ∧
      offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset) (length * stride.bytes) := by
  constructor
  · rintro ⟨v, hv⟩
    obtain ⟨o, t, d, off, ext, f, a, auth, hp, hslice, hbyte, hspan, haddr, _⟩ :=
      sliceFromParts_success_implies hv
    cases hp
    exact ⟨hbyte, hspan, haddr⟩
  · rintro ⟨hbyte, hspan, haddr⟩
    obtain ⟨v, hv, _⟩ := sliceFromParts_succeeds (origin := origin) (token := token)
      (dataAt := dataAt) (offset := offset) (extent := extent) (fields := fields)
      (authorized := authorized) (length := length) (stride := stride)
      hbyte ⟨hspan, haddr⟩
    exact ⟨v, hv⟩

private theorem sliceFromParts_error_no_result {source : View} {length : Nat}
    {stride : Stride} {failure : SliceFailure} {v : View}
    (h : sliceFromParts source length stride = .error failure) :
    sliceFromParts source length stride ≠ .ok v := by
  rw [h]
  simp

private theorem sliceFromParts_product_overflow_fails {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hover : FAT_MAX_EXTENT_BYTES < length * stride.bytes) :
    sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
      length stride = .error .parentExtent := by
  apply sliceFromPartsChecked_parentExtent_fails
  exact Nat.lt_of_not_le (fun hle =>
    (Nat.not_le.mpr hover) ((Nat.le_div_iff_mul_le stride.positive).1 hle))

private theorem sliceFromParts_zero_length_past_end_fails {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} (hover : extent < offset) :
    sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
      0 stride = .error .pointerSpan := by
  apply sliceFromPartsChecked_pointerSpan_fails (Nat.zero_le _)
  intro hspan
  have hle : offset + 0 * stride.bytes ≤ extent := hspan.1
  simp only [Nat.zero_mul, Nat.add_zero] at hle
  omega

private theorem sliceFromParts_stride_product_overflow_fails {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} (hover : FAT_MAX_EXTENT_BYTES < length) :
    sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
      length byteStride = .error .parentExtent := by
  apply sliceFromParts_product_overflow_fails
  simpa [byteStride] using hover

private theorem strFromParts_succeeds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES)
    (hspan : offset + length ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset) length) :
    ∃ v : View,
      strFromParts (.pointer origin token dataAt offset extent fields authorized) length =
        .ok v ∧
      v.origin = origin ∧ v.token = token ∧
      v.sliceLength? = some length ∧
      v.bytes = { start := dataAt + offset, extent := length } ∧
      Within { start := dataAt + offset, extent := length } origin.userRange := by
  have hbyte' : length ≤ FAT_MAX_EXTENT_BYTES / byteStride.bytes := by
    simpa [byteStride] using hbyte
  have hspan' : offset + length * byteStride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset) (length * byteStride.bytes) := by
    simpa [byteStride] using hspan
  have hs := sliceFromParts_succeeds (origin := origin) (token := token)
    (dataAt := dataAt) (offset := offset) (extent := extent) (fields := fields)
    (authorized := authorized) (length := length) (stride := byteStride) hbyte' hspan'
  obtain ⟨v, hv, hvEq, horig, htok, hlen, _, hauth⟩ := hs
  refine ⟨v, hv, horig, htok, hlen, ?_, ?_⟩
  · rw [hvEq]
    simp [View.bytes, byteStride]
  · simpa [byteStride] using hauth

private theorem strFromParts_zero_length_past_end_fails {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hover : extent < offset) :
    strFromParts (.pointer origin token dataAt offset extent fields authorized) 0 =
      .error .pointerSpan := by
  simpa [strFromParts] using
    sliceFromParts_zero_length_past_end_fails
      (origin := origin) (token := token) (dataAt := dataAt) (offset := offset)
      (extent := extent) (fields := fields) (authorized := authorized)
      (stride := byteStride) hover

/-- Construction and extraction never test liveness.  Access requires the
credential to be live; a revoked credential cannot be repaired by deriving a
child view. -/
private theorem derived_view_requires_live {locks : Locks} {state : State}
    {view : View} (hlocks : state.locks = locks) (hnot : ¬ live locks view.token) :
    (∀ offset byteCount expected, ¬ ∃ state' effect,
      Step state (.read view offset byteCount expected) (.ok state' effect)) ∧
    (∀ offset byteCount value, ¬ ∃ state' effect,
      Step state (.write view offset byteCount value) (.ok state' effect)) :=
  view_read_write_need_live hlocks hnot

private theorem sliceRange_checks {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape}
    (h : builtinSliceRange (.slice origin token stride start length authorized)
      lo hi = .ok shape) :
    lo ≤ hi ∧ hi ≤ length ∧
      addressFits64 (origin.base + start + hi * stride.bytes) ∧
      shape.origin = origin ∧ shape.token = token ∧ shape.stride = stride ∧
      shape.start = start + lo * stride.bytes ∧ shape.length = hi - lo :=
  builtinSliceRange_checks h

private theorem sliceRange_preserves_token_range {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape}
    (h : builtinSliceRange (.slice origin token stride start length authorized)
      lo hi = .ok shape) :
    ∃ auth,
      shape = { origin := origin, token := token, stride := stride, start := start + lo * stride.bytes, length := hi - lo } ∧
      (View.slice origin token stride (start + lo * stride.bytes) (hi - lo) auth) =
        .slice origin token stride (start + lo * stride.bytes) (hi - lo) auth ∧
      (View.slice origin token stride (start + lo * stride.bytes) (hi - lo) auth).token =
        token ∧
      (View.slice origin token stride (start + lo * stride.bytes) (hi - lo) auth).bytes =
        { start := start + lo * stride.bytes, extent := (hi - lo) * stride.bytes } := by
  obtain ⟨auth, hshape, htok⟩ := builtinSliceRange_view h
  refine ⟨auth, hshape, rfl, htok, rfl⟩

private theorem sliceGetLen_returns_length {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} :
    sliceGetLen (.slice origin token stride start length authorized) = some length :=
  sliceGetLen_on_slice

private theorem sliceGetPtr_preserves_source_and_extent {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {p : View}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .ok p) :
    ∃ fields auth,
      p = .pointer origin token start 0 (length * stride.bytes) fields auth ∧
      p.origin = origin ∧ p.token = token ∧
      p.bytes = { start := start, extent := length * stride.bytes } ∧
      p.rootOffset = start ∧
      length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES :=
  sliceGetPtr_succeeds h

private theorem sliceGetPtr_parentExtent_rejected {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceGetPtr (.slice origin token stride start length authorized) =
      .error .parentExtent :=
  sliceGetPtr_parentExtent_fails hover

private theorem empty_pointer_reference_fails {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hzero : extent = 0) (stride : Stride) :
    ∀ result : View,
      fullPointerToReference
        (.pointer origin token dataAt offset extent fields authorized) stride ≠ some result := by
  intro result h
  have hbounds := fullPointerToReference_bounds h
  have hspan := inBounds_span_le_extent hbounds
  have hpos := stride.positive
  omega

/-- Internal sub-slice composition: extract a pointer, optionally move it, form
a reference (which re-checks the full element span), and show that any later
read/write still requires the original credential to be live. -/
private theorem internal_child_pipeline {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hrange : lo ≤ hi ∧ hi ≤ length)
    (haddr : addressFits64 (origin.base + (start + hi * stride.bytes)))
    {locks : Locks} {state : State} (hlocks : state.locks = locks)
    (hnot : ¬ live locks token) :
    ∃ (child ptr : View) (auth : Within
        { start := start + lo * stride.bytes, extent := (hi - lo) * stride.bytes }
        origin.userRange),
      subSlice (.slice origin token stride start length authorized) lo hi = some child ∧
      child = .slice origin token stride (start + lo * stride.bytes) (hi - lo) auth ∧
      sliceGetPtr child = .ok ptr ∧
      ptr.origin = origin ∧ ptr.token = token ∧
      ptr.bytes = { start := start + lo * stride.bytes,
                    extent := (hi - lo) * stride.bytes } ∧
      ptr.rootOffset = start + lo * stride.bytes ∧
      (∀ offset byteCount expected, ¬ ∃ state' effect,
        Step state (.read child offset byteCount expected) (.ok state' effect)) ∧
      (∀ offset byteCount value, ¬ ∃ state' effect,
        Step state (.write child offset byteCount value) (.ok state' effect)) ∧
      (∀ offset byteCount expected, ¬ ∃ state' effect,
        Step state (.read ptr offset byteCount expected) (.ok state' effect)) ∧
      (∀ offset byteCount value, ¬ ∃ state' effect,
        Step state (.write ptr offset byteCount value) (.ok state' effect)) := by
  have haddr' : addressFits64 (origin.base + start + hi * stride.bytes) := by
    simpa only [Nat.add_assoc] using haddr
  obtain ⟨auth, hsub⟩ := subSlice_succeeds_of_range (authorized := authorized) hrange haddr'
  let child : View := .slice origin token stride (start + lo * stride.bytes) (hi - lo) auth
  have hchildLen : hi - lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    Nat.le_trans (Nat.le_trans (Nat.sub_le _ _) hrange.2) hparent
  obtain ⟨pfields, ptr, hgetOk, _, _, _, _, _⟩ :=
    sliceGetPtr_ok_of_le (origin := origin) (token := token)
      (stride := stride) (start := start + lo * stride.bytes) (length := hi - lo)
      (authorized := auth) hchildLen
  obtain ⟨pf, pauth, hpEq, horig, htok, hbytes, hroot, _⟩ :=
    sliceGetPtr_succeeds (origin := origin) (token := token) (stride := stride)
      (start := start + lo * stride.bytes) (length := hi - lo)
      (authorized := auth) hgetOk
  have hchildRW := view_read_write_need_live (locks := locks) (state := state)
    (view := child) hlocks (by change ¬ live locks token; exact hnot)
  have hptrRW := view_read_write_need_live (locks := locks) (state := state)
    (view := ptr) hlocks (by rw [htok]; exact hnot)
  refine ⟨child, ptr, auth, hsub, rfl, ?_, horig, htok, hbytes, hroot,
    hchildRW.1, hchildRW.2, hptrRW.1, hptrRW.2⟩
  change sliceGetPtr (.slice origin token stride (start + lo * stride.bytes)
    (hi - lo) auth) = .ok ptr
  exact hgetOk

/-- A zero-length slice still extracts a zero-extent pointer at its start.  It
cannot form a reference because every stride is positive, cannot access any
positive byte count, and every read/write still requires a live credential. -/
private theorem zero_length_slice_get_ptr {origin : Origin} {token : Token}
    {stride : Stride} {start sliceLength : Nat}
    {authorized : Within { start := start, extent := sliceLength * stride.bytes }
      origin.userRange}
    (hzero : sliceLength = 0)
    (haddr : addressFits64 (origin.base + start))
    {locks : Locks} {state : State} (hlocks : state.locks = locks)
    (hnot : ¬ live locks token) :
    ∃ (ptr : View) (fields : fullPointerFieldsFit32 0 (sliceLength * stride.bytes))
      (auth : Within { start := start, extent := sliceLength * stride.bytes }
        origin.userRange),
      sliceGetPtr (.slice origin token stride start sliceLength authorized) = .ok ptr ∧
      ptr = .pointer origin token start 0 (sliceLength * stride.bytes) fields auth ∧
      ptr.origin = origin ∧ ptr.token = token ∧
      ptr.bytes = { start := start, extent := 0 } ∧
      ptr.rootOffset = start ∧
      (∀ result : View, fullPointerToReference ptr stride ≠ some result) ∧
      (ptr.accessOK start 0) ∧
      (∀ byteCount, 0 < byteCount → ¬ ptr.accessOK start byteCount) ∧
      (∀ offset byteCount expected, ¬ ∃ state' effect,
        Step state (.read ptr offset byteCount expected) (.ok state' effect)) ∧
      (∀ offset byteCount value, ¬ ∃ state' effect,
        Step state (.write ptr offset byteCount value) (.ok state' effect)) := by
  have hle : sliceLength ≤ FAT_MAX_EXTENT_BYTES / stride.bytes := by
    rw [hzero]
    exact Nat.zero_le _
  obtain ⟨fields, ptr, hget, hptrEq, horig, htok, hbytes, hroot⟩ :=
    sliceGetPtr_ok_of_le (origin := origin) (token := token) (stride := stride)
      (start := start) (length := sliceLength) (authorized := authorized) hle
  have hbytesZero : ptr.bytes = { start := start, extent := 0 } := by
    rw [hbytes]
    simp [hzero]
  have hrefFail : ∀ result : View, fullPointerToReference ptr stride ≠ some result := by
    intro result h
    rw [hptrEq] at h
    have hb := fullPointerToReference_bounds h
    have hspan := inBounds_span_le_extent hb
    rw [hzero] at hspan
    simp only [Nat.zero_mul] at hspan
    have hpos := stride.positive
    omega
  have hbounds0 : inBounds (origin.base + start) 0 (sliceLength * stride.bytes) 0 := by
    rw [hzero]
    simp only [Nat.zero_mul]
    exact inBounds_at_extent_empty haddr
  have haccess0 : ptr.accessOK start 0 := by
    rw [hptrEq]
    unfold View.accessOK
    refine ⟨?_, hbounds0⟩
    change start + 0 = start
    omega
  have hnoPositive : ∀ byteCount, 0 < byteCount → ¬ ptr.accessOK start byteCount := by
    intro byteCount hpos hacc
    rw [hptrEq] at hacc
    unfold View.accessOK at hacc
    have hb := hacc.2
    rw [hzero] at hb
    simp only [Nat.zero_mul] at hb
    exact inBounds_at_extent_nonempty_fails (base := origin.base + start)
      (extent := 0) hpos hb
  have hptrRW := view_read_write_need_live (locks := locks) (state := state)
    (view := ptr) hlocks (by rw [htok]; exact hnot)
  exact ⟨ptr, fields, authorized, hget, hptrEq, horig, htok, hbytesZero,
    hroot, hrefFail, haccess0, hnoPositive, hptrRW.1, hptrRW.2⟩

/-- Tail empty range `[length, length)` of a parent slice derives a zero-length
child, extracts its zero-extent pointer, and cannot form a reference. -/
private theorem tail_empty_range_pipeline {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (haddr : addressFits64 (origin.base + start + length * stride.bytes))
    {locks : Locks} {state : State} (hlocks : state.locks = locks)
    (hnot : ¬ live locks token) :
    ∃ (child ptr : View)
      (auth : Within { start := start + length * stride.bytes, extent := (length - length) * stride.bytes } origin.userRange),
      subSlice (.slice origin token stride start length authorized) length length =
        some child ∧
      child = .slice origin token stride (start + length * stride.bytes) (length - length) auth ∧
      sliceGetPtr child = .ok ptr ∧
      ptr.bytes = { start := start + length * stride.bytes, extent := 0 } ∧
      (∀ result : View, fullPointerToReference ptr stride ≠ some result) ∧
      (∀ byteCount, 0 < byteCount →
        ¬ ptr.accessOK (start + length * stride.bytes) byteCount) := by
  obtain ⟨auth, hsub⟩ := subSlice_succeeds_of_range (authorized := authorized)
    (lo := length) (hi := length) ⟨Nat.le_refl _, Nat.le_refl _⟩ haddr
  have haddrChild : addressFits64 (origin.base +
      (start + length * stride.bytes)) := by
    simpa only [Nat.add_assoc] using haddr
  obtain ⟨ptr, fields, _, hget, hptrEq, _, _, hbytes, _, hrefFail, _, hnoPositive, _, _⟩ :=
    zero_length_slice_get_ptr (origin := origin) (token := token) (stride := stride)
      (start := start + length * stride.bytes) (sliceLength := length - length)
      (authorized := auth) (Nat.sub_self length) haddrChild hlocks hnot
  refine ⟨.slice origin token stride (start + length * stride.bytes)
      (length - length) auth, ptr, auth, hsub, rfl, hget, hbytes, hrefFail,
    hnoPositive⟩

private def byteLayout : FieldLayout :=
  { base := byteStride, fieldOffset := 0, field := byteStride,
    fits := by decide }

/-- Pointer movement may temporarily exceed the extent; while past the extent
no reference, field reference or (even empty) slice may be formed. -/
private theorem step_ok_then_fromParts_fails
    {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {moveStride : Stride} {elements : Int} {next : Nat} {child : View}
    (hmove : moveResult (.pointer origin token dataAt offset extent fields authorized)
      moveStride elements next child)
    (hover : extent < next) {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    ∃ (nextFields : fullPointerFieldsFit32 next extent)
      (auth : Within { start := dataAt, extent := extent } origin.userRange),
      child = .pointer origin token dataAt next extent nextFields auth ∧
      child.origin = origin ∧ child.token = token ∧
      child.bytes = { start := dataAt, extent := extent } ∧
      sliceFromParts child length stride = .error .pointerSpan ∧
      (∀ result, fullPointerToReference child stride ≠ some result) ∧
      (∀ result, fullPointerToSlice child stride ≠ some result) ∧
      (∀ layout baseOffset, ∀ result,
        fieldReference child layout baseOffset ≠ some result) := by
  rcases hmove with ⟨hstep, rfl⟩
  refine ⟨⟨stepOK_fitsOffset32 hstep, fields.2⟩, authorized, rfl, rfl, rfl, rfl, ?_,
    ?_, ?_, ?_⟩
  · apply sliceFromPartsChecked_pointerSpan_fails hbyte
    intro hspan
    have hle := hspan.1
    omega
  · intro result h
    have hb := fullPointerToReference_bounds h
    have hle := inBounds_offset_le_extent hb
    omega
  · intro result h
    have hb := fullPointerToSlice_bounds h
    have hle := inBounds_offset_le_extent hb
    omega
  · intro layout baseOffset result h
    have hbase := fieldReference_bounds h
    unfold View.accessOK at hbase
    rcases hbase with ⟨_, hb⟩
    have hle := inBounds_offset_le_extent hb
    omega

/-! ## BitCast -/

/-- Pointer-to-pointer conversion without array decay returns the same full
pointer, including any out-of-bounds offset. -/
private def bitCastPointerIdentity : View → Option View
  | .pointer origin token dataAt offset extent fields authorized =>
      some (.pointer origin token dataAt offset extent fields authorized)
  | _ => none

private theorem bitCastPointerIdentity_preserves_all_fields
    {origin : Origin} {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange} :
    bitCastPointerIdentity
        (.pointer origin token dataAt offset extent fields authorized) =
      some (.pointer origin token dataAt offset extent fields authorized) ∧
      (match bitCastPointerIdentity
          (.pointer origin token dataAt offset extent fields authorized) with
        | some result =>
            result.origin = origin ∧ result.token = token ∧
            result.bytes = { start := dataAt, extent := extent } ∧
            result.rootOffset = dataAt + offset
        | none => False) := by
  refine ⟨rfl, ?_⟩
  simp [bitCastPointerIdentity, View.origin, View.token, View.bytes, View.rootOffset]

private theorem bitCastPointerIdentity_result {source v : View}
    (h : bitCastPointerIdentity source = some v) :
    source = v ∧ v.origin = source.origin ∧ v.token = source.token ∧
      v.bytes = source.bytes ∧ v.rootOffset = source.rootOffset := by
  cases source with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [bitCastPointerIdentity, Option.some.injEq] at h
      subst v
      exact ⟨rfl, rfl, rfl, rfl, rfl⟩
  | slice _ _ _ _ _ _ => simp [bitCastPointerIdentity] at h
  | reference _ _ _ _ _ => simp [bitCastPointerIdentity] at h

private theorem bitCastPointerIdentity_only_pointer {source : View}
    (hnon : ∀ origin token dataAt offset extent fields authorized,
      source ≠ .pointer origin token dataAt offset extent fields authorized) :
    bitCastPointerIdentity source = none := by
  cases source with
  | pointer origin token dataAt offset extent fields authorized =>
      exact (hnon origin token dataAt offset extent fields authorized rfl).elim
  | slice _ _ _ _ _ _ => rfl
  | reference _ _ _ _ _ => rfl

/-- A reference-to-pointer conversion derives the pointer range from the
reference authorization; it performs no additional liveness or address check. -/
private def bitCastReferenceToPointer : View → Option View
  | .reference origin token stride offset authorized =>
      some (.pointer origin token offset 0 stride.bytes
        ⟨Nat.zero_le _, stride.fitsExtent⟩ authorized)
  | _ => none

private theorem bitCastReferenceToPointer_preserves_range
    {origin : Origin} {token : Token} {stride : Stride} {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange} :
    bitCastReferenceToPointer
        (.reference origin token stride offset authorized) =
      some (.pointer origin token offset 0 stride.bytes
        ⟨Nat.zero_le _, stride.fitsExtent⟩ authorized) ∧
      (match bitCastReferenceToPointer
          (.reference origin token stride offset authorized) with
        | some result =>
            result.origin = origin ∧ result.token = token ∧
            result.bytes = { start := offset, extent := stride.bytes } ∧
            result.rootOffset = offset
        | none => False) := by
  refine ⟨rfl, ?_⟩
  simp [bitCastReferenceToPointer, View.origin, View.token, View.bytes, View.rootOffset]

private theorem bitCastReferenceToPointer_result {source v : View}
    (h : bitCastReferenceToPointer source = some v) :
    ∃ origin token stride offset authorized,
      source = .reference origin token stride offset authorized ∧
      v = .pointer origin token offset 0 stride.bytes
        ⟨Nat.zero_le _, stride.fitsExtent⟩ authorized ∧
      v.bytes = source.bytes ∧ v.origin = source.origin ∧ v.token = source.token ∧
      v.rootOffset = source.rootOffset := by
  cases source with
  | pointer _ _ _ _ _ _ _ => simp [bitCastReferenceToPointer] at h
  | slice _ _ _ _ _ _ => simp [bitCastReferenceToPointer] at h
  | reference origin token stride offset authorized =>
      simp only [bitCastReferenceToPointer, Option.some.injEq] at h
      subst v
      exact ⟨origin, token, stride, offset, authorized, rfl, rfl, rfl, rfl, rfl, rfl⟩

private theorem bitCastReferenceToPointer_nonreference_fails {source : View}
    (hnot : ∀ origin token stride offset authorized,
      source ≠ .reference origin token stride offset authorized) :
    bitCastReferenceToPointer source = none := by
  cases source with
  | pointer _ _ _ _ _ _ _ => rfl
  | slice _ _ _ _ _ _ => rfl
  | reference origin token stride offset authorized =>
      exact (hnot origin token stride offset authorized rfl).elim

/-- Array pointer decay: checks the whole source array byte extent and source
access (live credential plus complete span), then builds a pointer at the
current address with local offset zero and that source extent. -/
private inductive DecayFailure where
  | notPointer
  | byteExtent
  | sourceAccess
  | deadToken

private def arrayPointerDecay (state : State) (source : View) (arrayBytes : Nat) :
    Except DecayFailure View :=
  match source with
  | .pointer origin token dataAt offset extent _fields authorized =>
      if hfit : arrayBytes ≤ FAT_MAX_EXTENT_BYTES then
        if hbounds : inBounds (origin.base + dataAt) offset extent arrayBytes then
          if _hlive : live state.locks token then
            .ok (.pointer origin token (dataAt + offset) 0 arrayBytes
              ⟨Nat.zero_le _, hfit⟩
              (by
                have hspan := hbounds.2.1
                simp only [Within, ByteRange.stop, Origin.userRange] at authorized ⊢
                omega))
          else
            .error .deadToken
        else
          .error .sourceAccess
      else
        .error .byteExtent
  | _ => .error .notPointer

private theorem arrayPointerDecay_succeeds {state : State} {origin : Origin}
    {token : Token} {dataAt offset extent arrayBytes : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hfit : arrayBytes ≤ FAT_MAX_EXTENT_BYTES)
    (hbounds : inBounds (origin.base + dataAt) offset extent arrayBytes)
    (hlive : live state.locks token) :
    ∃ result : View,
      arrayPointerDecay state
          (.pointer origin token dataAt offset extent fields authorized)
          arrayBytes = .ok result ∧
      result.origin = origin ∧ result.token = token ∧
      result.bytes = { start := dataAt + offset, extent := arrayBytes } ∧
      result.rootOffset = dataAt + offset ∧
      Within { start := dataAt + offset, extent := arrayBytes } origin.userRange := by
  have hauth : Within { start := dataAt + offset, extent := arrayBytes }
      origin.userRange := by
    have hspan := hbounds.2.1
    simp only [Within, ByteRange.stop, Origin.userRange] at authorized ⊢
    omega
  refine ⟨.pointer origin token (dataAt + offset) 0 arrayBytes
      ⟨Nat.zero_le _, hfit⟩ hauth, ?_, rfl, rfl, rfl, rfl, hauth⟩
  simp only [arrayPointerDecay]
  rw [dite_eq_left hfit, dite_eq_left hbounds, dite_eq_left hlive]

private theorem arrayPointerDecay_requires_source_access {state : State}
    {source : View} {arrayBytes : Nat} {result : View}
    (h : arrayPointerDecay state source arrayBytes = .ok result) :
    ∃ origin token dataAt offset extent fields authorized,
      source = .pointer origin token dataAt offset extent fields authorized ∧
      arrayBytes ≤ FAT_MAX_EXTENT_BYTES ∧
      inBounds (origin.base + dataAt) offset extent arrayBytes ∧
      live state.locks token ∧
      result.origin = origin ∧ result.token = token ∧
      result.bytes = { start := dataAt + offset, extent := arrayBytes } ∧
      result.rootOffset = dataAt + offset := by
  cases source with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [arrayPointerDecay] at h
      split at h
      · rename_i hfit
        split at h
        · rename_i hbounds
          split at h
          · rename_i hlive
            simp only [Except.ok.injEq] at h
            cases h
            exact ⟨origin, token, dataAt, offset, extent, fields, authorized,
              rfl, hfit, hbounds, hlive, rfl, rfl, rfl, rfl⟩
          · simp at h
        · simp at h
      · simp at h
  | slice _ _ _ _ _ _ => simp [arrayPointerDecay] at h
  | reference _ _ _ _ _ => simp [arrayPointerDecay] at h

private theorem arrayPointerDecay_rejects_insufficient_span
    {state : State} {origin : Origin} {token : Token}
    {dataAt offset extent arrayBytes : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hfit : arrayBytes ≤ FAT_MAX_EXTENT_BYTES)
    (hspan : extent < offset + arrayBytes) :
    arrayPointerDecay state
      (.pointer origin token dataAt offset extent fields authorized) arrayBytes =
        .error .sourceAccess := by
  simp only [arrayPointerDecay]
  rw [dite_eq_left hfit]
  have hbad : ¬ inBounds (origin.base + dataAt) offset extent arrayBytes := by
    intro hb
    have hle := inBounds_span_le_extent hb
    omega
  rw [dite_eq_right hbad]

private theorem arrayPointerDecay_rejects_dead_token
    {state : State} {origin : Origin} {token : Token}
    {dataAt offset extent arrayBytes : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hfit : arrayBytes ≤ FAT_MAX_EXTENT_BYTES)
    (hbounds : inBounds (origin.base + dataAt) offset extent arrayBytes)
    (hnot : ¬ live state.locks token) :
    arrayPointerDecay state
      (.pointer origin token dataAt offset extent fields authorized) arrayBytes =
        .error .deadToken := by
  simp only [arrayPointerDecay]
  rw [dite_eq_left hfit, dite_eq_left hbounds, dite_eq_right hnot]

private theorem arrayPointerDecay_rejects_not_pointer {state : State}
    {source : View} {arrayBytes : Nat}
    (hnot : ∀ origin token dataAt offset extent fields authorized,
      source ≠ .pointer origin token dataAt offset extent fields authorized) :
    arrayPointerDecay state source arrayBytes = .error .notPointer := by
  cases source with
  | pointer origin token dataAt offset extent fields authorized =>
      exact (hnot origin token dataAt offset extent fields authorized rfl).elim
  | slice _ _ _ _ _ _ => rfl
  | reference _ _ _ _ _ => rfl

/-- One-element source cannot hold the whole source array: rejection is forced
by the source span check. -/
private theorem arrayDecay_one_element_source_rejects
    {state : State} {origin : Origin} {token : Token}
    {dataAt extent _oneElementStride arrayBytes : Nat}
    {fields : fullPointerFieldsFit32 0 extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    (hfit : arrayBytes ≤ FAT_MAX_EXTENT_BYTES)
    (hbig : extent < 0 + arrayBytes) :
    arrayPointerDecay state
      (.pointer origin token dataAt 0 extent fields authorized) arrayBytes =
        .error .sourceAccess :=
  arrayPointerDecay_rejects_insufficient_span hfit hbig

/-! ## Placeholders: BitCast and Dangling -/

/-- Non-owning placeholder fields: data address, lock word, local offset and
byte extent.  A placeholder is a distinct structure, not a `View` constructor:
it carries no `Token`, `Object` identity or view form, so Core view operations
and release cannot consume it. -/
private structure Placeholder where
  data : Nat
  word : Nat
  offset : Nat
  extent : Nat

/-- Every `View` is one of the three Core forms; there is no placeholder form
accepted by view operations or release. -/
private theorem view_forms (v : View) :
    (∃ (origin : Origin) (token : Token) (dataAt offset extent : Nat)
      (fields : fullPointerFieldsFit32 offset extent)
      (auth : Within { start := dataAt, extent := extent } origin.userRange),
      v = .pointer origin token dataAt offset extent fields auth) ∨
    (∃ (origin : Origin) (token : Token) (stride : Stride) (start length : Nat)
      (auth : Within { start := start, extent := length * stride.bytes }
        origin.userRange),
      v = .slice origin token stride start length auth) ∨
    (∃ (origin : Origin) (token : Token) (stride : Stride) (offset : Nat)
      (auth : Within { start := offset, extent := stride.bytes } origin.userRange),
      v = .reference origin token stride offset auth) := by
  cases v with
  | pointer origin token dataAt offset extent fields auth =>
      exact Or.inl ⟨origin, token, dataAt, offset, extent, fields, auth, rfl⟩
  | slice origin token stride start length auth =>
      exact Or.inr (Or.inl ⟨origin, token, stride, start, length, auth, rfl⟩)
  | reference origin token stride offset auth =>
      exact Or.inr (Or.inr ⟨origin, token, stride, offset, auth, rfl⟩)

/-- A zero-extent placeholder cannot satisfy any positive-length in-bounds
range, for any base address. -/
private theorem placeholder_zero_range (p : Placeholder) (hExtent : p.extent = 0) :
    ∀ base byteCount, 0 < byteCount → ¬ inBounds base 0 p.extent byteCount := by
  intro base byteCount hpos hb
  have hle := inBounds_span_le_extent hb
  rw [hExtent] at hle
  omega

/-- Literal empty-array placeholder: data and word are `LITERAL_WORD`, offset
and extent are zero. -/
private def literalEmptyPlaceholder : Placeholder :=
  { data := LITERAL_WORD, word := LITERAL_WORD, offset := 0, extent := 0 }

/-- Dangling placeholder: aligned alignment value, `ENV_WORD`, zero offset and
zero extent. -/
private def danglingPlaceholder (alignment : Nat) : Placeholder :=
  { data := alignment, word := ENV_WORD, offset := 0, extent := 0 }

private theorem literalEmptyPlaceholder_fields :
    literalEmptyPlaceholder.data = LITERAL_WORD ∧
      literalEmptyPlaceholder.word = LITERAL_WORD ∧
      literalEmptyPlaceholder.offset = 0 ∧
      literalEmptyPlaceholder.extent = 0 := by
  exact ⟨rfl, rfl, rfl, rfl⟩

private theorem danglingPlaceholder_fields (alignment : Nat) :
    (danglingPlaceholder alignment).data = alignment ∧
      (danglingPlaceholder alignment).word = ENV_WORD ∧
      (danglingPlaceholder alignment).offset = 0 ∧
      (danglingPlaceholder alignment).extent = 0 := by
  exact ⟨rfl, rfl, rfl, rfl⟩

private theorem danglingPlaceholder_aligned {alignment : Nat} (hpos : 0 < alignment) :
    (danglingPlaceholder alignment).data = alignment ∧
      AlignedAddress alignment alignment := by
  refine ⟨rfl, Or.inr ⟨hpos, Nat.mod_self alignment⟩⟩

/-- Zero-sized target branch of BitCast returns the null value without a view
payload. -/
private inductive ZeroSizeBranch where
  | nullTarget
  | literalEmptyArray
  | nonemptyZstPanic

private def bitCastZeroSizeBranch (targetZeroSized sourceZeroSized emptyArray : Bool) :
    Option ZeroSizeBranch :=
  if targetZeroSized then
    some .nullTarget
  else if sourceZeroSized then
    if emptyArray then some .literalEmptyArray else some .nonemptyZstPanic
  else
    none

private theorem bitCast_target_zst_null (sourceZeroSized emptyArray : Bool) :
    bitCastZeroSizeBranch true sourceZeroSized emptyArray = some .nullTarget := by
  simp [bitCastZeroSizeBranch]

private theorem bitCast_empty_array_literal (emptyArray : Bool) (hEmpty : emptyArray = true) :
    bitCastZeroSizeBranch false true emptyArray = some .literalEmptyArray := by
  simp [bitCastZeroSizeBranch, hEmpty]

private theorem bitCast_nonempty_zst_panics (emptyArray : Bool) (hEmpty : emptyArray = false) :
    bitCastZeroSizeBranch false true emptyArray = some .nonemptyZstPanic := by
  simp [bitCastZeroSizeBranch, hEmpty]

private theorem bitCast_zero_branch_no_payload (branch : ZeroSizeBranch) :
    branch = .nullTarget ∨ branch = .literalEmptyArray ∨ branch = .nonemptyZstPanic := by
  cases branch <;> simp

private inductive DanglingOutcome where
  | zeroSized
  | placeholder (p : Placeholder)

private def danglingOutcome (typeZeroSized : Bool) (alignment : Nat) : DanglingOutcome :=
  if typeZeroSized then .zeroSized else .placeholder (danglingPlaceholder alignment)

private theorem dangling_zero_sized_no_payload :
    danglingOutcome true 0 = .zeroSized ∧
      (match danglingOutcome true 0 with
        | .zeroSized => True
        | .placeholder _ => False) := by
  refine ⟨rfl, trivial⟩

/-- Structural shape of every dangling result: zero-sized or a placeholder;
there is no outcome constructor carrying a `View`. -/
private theorem dangling_outcome_cases (outcome : DanglingOutcome) :
    outcome = .zeroSized ∨ ∃ p : Placeholder, outcome = .placeholder p := by
  cases outcome with
  | zeroSized => exact Or.inl rfl
  | placeholder p => exact Or.inr ⟨p, rfl⟩

private theorem dangling_positive_placeholder (alignment : Nat) :
    danglingOutcome false alignment = .placeholder (danglingPlaceholder alignment) ∧
      (danglingPlaceholder alignment).data = alignment ∧
      (danglingPlaceholder alignment).word = ENV_WORD ∧
      (danglingPlaceholder alignment).offset = 0 ∧
      (danglingPlaceholder alignment).extent = 0 := by
  refine ⟨rfl, ?_⟩
  exact danglingPlaceholder_fields alignment

private theorem dangling_placeholder_no_positive_access {alignment byteCount base : Nat}
    (hpos : 0 < byteCount) :
    ¬ inBounds base 0 (danglingPlaceholder alignment).extent byteCount :=
  placeholder_zero_range (danglingPlaceholder alignment) rfl base byteCount hpos

private theorem literal_placeholder_no_positive_access {byteCount base : Nat}
    (hpos : 0 < byteCount) :
    ¬ inBounds base 0 literalEmptyPlaceholder.extent byteCount :=
  placeholder_zero_range literalEmptyPlaceholder rfl base byteCount hpos

private def SliceFromPartsRule : Prop :=
  (∀ {origin : Origin} {token : Token} {dataAt offset extent : Nat}
      {fields : fullPointerFieldsFit32 offset extent}
      {authorized : Within { start := dataAt, extent := extent } origin.userRange}
      {length : Nat} {stride : Stride},
    (∃ v : View,
      sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
        length stride = .ok v) ↔
      length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes ∧
        offset + length * stride.bytes ≤ extent ∧
        addressSpanFits64 origin.base (dataAt + offset) (length * stride.bytes)) ∧
  (∀ {origin : Origin} {token : Token} {dataAt offset extent : Nat}
      {fields : fullPointerFieldsFit32 offset extent}
      {authorized : Within { start := dataAt, extent := extent } origin.userRange}
      {stride : Stride}, extent < offset →
    sliceFromParts (.pointer origin token dataAt offset extent fields authorized)
      0 stride = .error .pointerSpan)

private theorem slice_from_parts_rule : SliceFromPartsRule := by
  refine ⟨?_, ?_⟩
  · intro origin token dataAt offset extent fields authorized length stride
    exact sliceFromParts_ok_iff
  · intro origin token dataAt offset extent fields authorized stride hover
    exact sliceFromParts_zero_length_past_end_fails hover

private def StrFromPartsRule : Prop :=
  (∀ (source : View) (length : Nat),
    strFromParts source length = sliceFromParts source length byteStride) ∧
  (∀ {origin : Origin} {token : Token} {dataAt offset extent : Nat}
      {fields : fullPointerFieldsFit32 offset extent}
      {authorized : Within { start := dataAt, extent := extent } origin.userRange},
    extent < offset →
      strFromParts (.pointer origin token dataAt offset extent fields authorized) 0 =
        .error .pointerSpan)

private theorem str_from_parts_rule : StrFromPartsRule := by
  refine ⟨strFromParts_is_sliceFromParts_bytes, ?_⟩
  intro origin token dataAt offset extent fields authorized hover
  exact strFromParts_zero_length_past_end_fails hover

private def SliceRangeRule : Prop :=
  ∀ {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape},
    builtinSliceRange (.slice origin token stride start length authorized) lo hi =
      .ok shape →
    lo ≤ hi ∧ hi ≤ length ∧
      addressFits64 (origin.base + start + hi * stride.bytes) ∧
      shape.origin = origin ∧ shape.token = token ∧ shape.stride = stride ∧
      shape.start = start + lo * stride.bytes ∧ shape.length = hi - lo

private theorem slice_range_rule : SliceRangeRule := by
  intro origin token stride start length lo hi authorized shape h
  exact sliceRange_checks h

private def SliceGetPtrRule : Prop :=
  ∀ {origin : Origin} {token : Token} {stride : Stride}
    {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {p : View},
    sliceGetPtr (.slice origin token stride start length authorized) = .ok p →
    ∃ fields auth,
      p = .pointer origin token start 0 (length * stride.bytes) fields auth ∧
      p.origin = origin ∧ p.token = token ∧
      p.bytes = { start := start, extent := length * stride.bytes } ∧
      p.rootOffset = start ∧
      length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES

private theorem slice_get_ptr_rule : SliceGetPtrRule := by
  intro origin token stride start length authorized p h
  exact sliceGetPtr_preserves_source_and_extent h

private def SliceGetLenRule : Prop :=
  ∀ {origin : Origin} {token : Token} {stride : Stride}
    {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange},
    sliceGetLen (.slice origin token stride start length authorized) = some length

private theorem slice_get_len_rule : SliceGetLenRule := by
  intro origin token stride start length authorized
  exact sliceGetLen_returns_length

private def BitCastRule : Prop :=
  (∀ {source v : View}, bitCastPointerIdentity source = some v →
    source = v ∧ v.origin = source.origin ∧ v.token = source.token ∧
      v.bytes = source.bytes ∧ v.rootOffset = source.rootOffset) ∧
  (∀ {source v : View}, bitCastReferenceToPointer source = some v →
    ∃ origin token stride offset authorized,
      source = .reference origin token stride offset authorized ∧
      v = .pointer origin token offset 0 stride.bytes
        ⟨Nat.zero_le _, stride.fitsExtent⟩ authorized ∧
      v.bytes = source.bytes ∧ v.origin = source.origin ∧
      v.token = source.token ∧ v.rootOffset = source.rootOffset) ∧
  (∀ {state : State} {origin : Origin} {token : Token}
      {dataAt extent arrayBytes : Nat}
      {fields : fullPointerFieldsFit32 0 extent}
      {authorized : Within { start := dataAt, extent := extent } origin.userRange},
    arrayBytes ≤ FAT_MAX_EXTENT_BYTES → extent < 0 + arrayBytes →
      arrayPointerDecay state
          (.pointer origin token dataAt 0 extent fields authorized) arrayBytes =
        .error .sourceAccess)

private theorem bit_cast_rule : BitCastRule := by
  refine ⟨?_, ?_, ?_⟩
  · intro source v h
    exact bitCastPointerIdentity_result h
  · intro source v h
    exact bitCastReferenceToPointer_result h
  · intro state origin token dataAt extent arrayBytes fields authorized hfit hbig
    exact arrayPointerDecay_rejects_insufficient_span hfit hbig

private def DanglingRule : Prop :=
  (∀ alignment : Nat,
    danglingOutcome false alignment = .placeholder (danglingPlaceholder alignment) ∧
      (danglingPlaceholder alignment).data = alignment ∧
      (danglingPlaceholder alignment).word = ENV_WORD ∧
      (danglingPlaceholder alignment).offset = 0 ∧
      (danglingPlaceholder alignment).extent = 0) ∧
  (∀ {alignment base byteCount : Nat}, 0 < byteCount →
    ¬ inBounds base 0 (danglingPlaceholder alignment).extent byteCount) ∧
  (∀ outcome : DanglingOutcome,
    outcome = .zeroSized ∨ ∃ p : Placeholder, outcome = .placeholder p) ∧
  (∀ view : View,
    (∃ (origin : Origin) (token : Token) (dataAt offset extent : Nat)
      (fields : fullPointerFieldsFit32 offset extent)
      (auth : Within { start := dataAt, extent := extent } origin.userRange),
      view = .pointer origin token dataAt offset extent fields auth) ∨
    (∃ (origin : Origin) (token : Token) (stride : Stride)
      (start length : Nat)
      (auth : Within { start := start, extent := length * stride.bytes }
        origin.userRange),
      view = .slice origin token stride start length auth) ∨
    (∃ (origin : Origin) (token : Token) (stride : Stride) (offset : Nat)
      (auth : Within { start := offset, extent := stride.bytes } origin.userRange),
      view = .reference origin token stride offset auth))

private theorem dangling_rule : DanglingRule := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro alignment
    exact dangling_positive_placeholder alignment
  · intro alignment base byteCount hpos
    exact dangling_placeholder_no_positive_access hpos
  · intro outcome
    exact dangling_outcome_cases outcome
  · intro view
    exact view_forms view

end YianSafety
