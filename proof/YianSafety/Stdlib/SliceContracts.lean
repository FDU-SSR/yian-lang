module

public import YianSafety.Core.Safety
import all YianSafety.Core.Safety

/-!
# Slice construction contracts

Ordered checks for the two slice construction paths: the library
`Index<Range<u64>>` implementation (SliceGetPtr, pointer addition and
SliceFromParts) and the compiler `SliceRange` builtin.  Models use the Core
`View.pointer` full pointer with its object-relative `dataAt` position, so a
slice starting inside its parent object is not rebased onto the object root.

Failures are classified by which semantic check rejects the construction;
the correspondence with concrete error codes is documented in the library
README.  All declarations in this file are private.  Theorems relate the
success and failure boundary of each check sequence to `subSlice` and
`sliceToReference`.
-/

namespace YianSafety

/-! ## Check primitives and pointer model -/

/-- Semantic rejection stage of a slice construction check. -/
private inductive SliceFailure where
  | bounds
  | parentExtent
  | pointerSpan
  | addressSpan
  deriving DecidableEq

/-- `checked_byte_extent`: count must not exceed `limit / stride`, then the
byte product is returned. -/
private def checkedByteExtentWith (failure : SliceFailure) (limit length : Nat)
    (stride : Stride) : Except SliceFailure Nat :=
  if length ≤ limit / stride.bytes then
    .ok (length * stride.bytes)
  else
    .error failure

private theorem checkedByteExtentWith_ok {failure : SliceFailure} {limit length : Nat}
    {stride : Stride} {span : Nat}
    (h : checkedByteExtentWith failure limit length stride = .ok span) :
    span = length * stride.bytes ∧ span ≤ limit := by
  unfold checkedByteExtentWith at h
  split at h
  · rename_i hle
    simp only [Except.ok.injEq] at h
    subst h
    refine ⟨rfl, ?_⟩
    have hmul : length * stride.bytes ≤ (limit / stride.bytes) * stride.bytes :=
      Nat.mul_le_mul_right _ hle
    exact Nat.le_trans hmul (Nat.div_mul_le_self limit stride.bytes)
  · simp at h

private theorem checkedByteExtentWith_error_of_exceeds {failure : SliceFailure}
    {limit length : Nat} {stride : Stride} (h : limit / stride.bytes < length) :
    checkedByteExtentWith failure limit length stride = .error failure := by
  unfold checkedByteExtentWith
  rw [ite_eq_right (Nat.not_le.mpr h)]

private theorem pointer_slice_within {origin : Origin} {dataAt offset extent length : Nat}
    {stride : Stride}
    (authorized : Within { start := dataAt, extent := extent } origin.userRange)
    (hspan : offset + length * stride.bytes ≤ extent) :
    Within { start := dataAt + offset, extent := length * stride.bytes } origin.userRange := by
  simp only [Within, ByteRange.stop, Origin.userRange] at authorized ⊢
  omega

/-- `SliceGetLen` reads the length stored in a slice view. -/
private def sliceGetLen : View → Option Nat
  | .slice _ _ _ _ length _ => some length
  | _ => none

/-- `SliceGetPtr` on a slice: ByteExtent parent bound followed by a full
pointer at offset zero with the slice data position and span. -/
private def sliceGetPtr : View → Except SliceFailure View
  | .slice origin token stride start length authorized =>
      if hlen : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        have hspan : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
          have h1 : length * stride.bytes ≤
              (FAT_MAX_EXTENT_BYTES / stride.bytes) * stride.bytes :=
            Nat.mul_le_mul_right stride.bytes hlen
          exact Nat.le_trans h1 (Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride.bytes)
        .ok (.pointer origin token start 0 (length * stride.bytes)
          ⟨Nat.zero_le _, hspan⟩ authorized)
      else
        .error .parentExtent
  | _ => .error .pointerSpan

private theorem sliceGetPtr_succeeds {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    {p : View}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .ok p) :
    ∃ (fields : fullPointerFieldsFit32 0 (length * stride.bytes))
      (auth : Within { start := start, extent := length * stride.bytes }
        origin.userRange),
      p = .pointer origin token start 0 (length * stride.bytes) fields auth ∧
      p.origin = origin ∧ p.token = token ∧
      p.bytes = { start := start, extent := length * stride.bytes } ∧
      p.rootOffset = start ∧
      length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
  simp only [sliceGetPtr] at h
  split at h
  · rename_i hlen
    simp only [Except.ok.injEq] at h
    cases h
    have hspan : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
      have h1 : length * stride.bytes ≤
          (FAT_MAX_EXTENT_BYTES / stride.bytes) * stride.bytes :=
        Nat.mul_le_mul_right stride.bytes hlen
      exact Nat.le_trans h1 (Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride.bytes)
    refine ⟨⟨Nat.zero_le _, hspan⟩, authorized, rfl, rfl, rfl, rfl, rfl, hspan⟩
  · simp at h

private theorem sliceGetPtr_authorized {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    {p : View}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .ok p) :
    Within p.bytes p.origin.userRange := by
  obtain ⟨fields, auth, hp, _⟩ := sliceGetPtr_succeeds h
  cases hp
  exact View.authorized _

private theorem sliceGetPtr_authorized_any {source : View} {p : View}
    (h : sliceGetPtr source = .ok p) : Within p.bytes p.origin.userRange := by
  cases source with
  | slice origin token stride start length authorized =>
      exact sliceGetPtr_authorized h
  | pointer _ _ _ _ _ _ _ => simp [sliceGetPtr] at h
  | reference _ _ _ _ _ => simp [sliceGetPtr] at h

private theorem sliceGetPtr_parentExtent_fails {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceGetPtr (.slice origin token stride start length authorized) =
      .error .parentExtent := by
  simp only [sliceGetPtr]
  rw [dite_eq_right (Nat.not_le.mpr hover)]

/-- Pointer addition (nonnegative element count) keeps the library's stronger
premise: the resulting offset must stay within the extent, the extent fits the
32-bit field, and the destination address fits 64 bits. -/
private def pointerAdd (p : View) (stride : Stride) (elements : Nat) :
    Except SliceFailure View :=
  match p with
  | .pointer origin token dataAt offset extent fields authorized =>
      if elements ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        if hguard : offset ≤ extent ∧
            offset + elements * stride.bytes ≤ extent ∧
            addressFits64 (origin.base + dataAt +
              (offset + elements * stride.bytes)) then
          .ok (.pointer origin token dataAt
            (offset + elements * stride.bytes) extent
            ⟨Nat.le_trans hguard.2.1 fields.2, fields.2⟩ authorized)
        else
          .error .pointerSpan
      else
        .error .pointerSpan
  | _ => .error .pointerSpan

private theorem pointerAdd_pointer_succeeds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {elements : Nat} {q : View}
    (h : pointerAdd (.pointer origin token dataAt offset extent fields authorized)
      stride elements = .ok q) :
    ∃ nextFields : fullPointerFieldsFit32
        (offset + elements * stride.bytes) extent,
      q = .pointer origin token dataAt (offset + elements * stride.bytes)
        extent nextFields authorized ∧
      offset + elements * stride.bytes ≤ extent ∧
      extent ≤ FAT_MAX_EXTENT_BYTES ∧
      addressFits64 (origin.base + dataAt +
        (offset + elements * stride.bytes)) := by
  simp only [pointerAdd] at h
  split at h
  · split at h
    · rename_i hguard
      simp only [Except.ok.injEq] at h
      cases h
      refine ⟨⟨Nat.le_trans hguard.2.1 fields.2, fields.2⟩, rfl,
        hguard.2.1, fields.2, hguard.2.2⟩
    · simp at h
  · simp at h

private theorem pointerAdd_succeeds {p q : View} {stride : Stride}
    {elements : Nat}
    (h : pointerAdd p stride elements = .ok q) :
    ∃ origin token dataAt offset extent fields authorized nextFields,
      p = .pointer origin token dataAt offset extent fields authorized ∧
      q = .pointer origin token dataAt (offset + elements * stride.bytes)
        extent nextFields authorized ∧
      offset + elements * stride.bytes ≤ extent ∧
      extent ≤ FAT_MAX_EXTENT_BYTES ∧
      addressFits64 (origin.base + dataAt +
        (offset + elements * stride.bytes)) := by
  cases p with
  | pointer origin token dataAt offset extent fields authorized =>
      obtain ⟨nextFields, hq, hbound, hfit, haddr⟩ :=
        pointerAdd_pointer_succeeds h
      exact ⟨origin, token, dataAt, offset, extent, fields, authorized,
        nextFields, rfl, hq, hbound, hfit, haddr⟩
  | slice _ _ _ _ _ _ => simp [pointerAdd] at h
  | reference _ _ _ _ _ => simp [pointerAdd] at h

private theorem pointerAdd_authorized {p q : View} {stride : Stride}
    {elements : Nat} (h : pointerAdd p stride elements = .ok q)
    (hp : Within p.bytes p.origin.userRange) :
    Within q.bytes q.origin.userRange := by
  obtain ⟨origin, token, dataAt, offset, extent, fields, authorized,
    nextFields, hpEq, hqEq, _⟩ := pointerAdd_succeeds h
  rw [hqEq]
  rw [hpEq] at hp
  exact hp

private theorem pointerAdd_span_fails_of_delta_over {p : View} {stride : Stride}
    {elements : Nat} (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < elements) :
    pointerAdd p stride elements = .error .pointerSpan := by
  cases p with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [pointerAdd]
      rw [ite_eq_right (Nat.not_le.mpr hover)]
  | slice _ _ _ _ _ _ => rfl
  | reference _ _ _ _ _ => rfl

private theorem pointerAdd_error_pointerSpan {p : View} {stride : Stride}
    {elements : Nat} {e : SliceFailure}
    (h : pointerAdd p stride elements = .error e) : e = .pointerSpan := by
  cases p with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [pointerAdd] at h
      split at h
      · split at h
        · simp at h
        · cases h
          rfl
      · cases h
        rfl
  | slice _ _ _ _ _ _ =>
      simp [pointerAdd] at h
      exact h.symm
  | reference _ _ _ _ _ =>
      simp [pointerAdd] at h
      exact h.symm

/-- `SliceFromParts`: parent ByteExtent then ViewParts span and address. -/
private def sliceFromPartsChecked (p : View)
    (length : Nat) (stride : Stride) : Except SliceFailure View :=
  match p with
  | .pointer origin token dataAt offset extent _fields authorized =>
      if _hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        if hspan : offset + length * stride.bytes ≤ extent ∧
            addressSpanFits64 origin.base (dataAt + offset)
              (length * stride.bytes) then
          .ok (.slice origin token stride (dataAt + offset) length
            (pointer_slice_within authorized hspan.1))
        else
          .error .pointerSpan
      else
        .error .parentExtent
  | _ => .error .pointerSpan

private theorem sliceFromPartsChecked_result {p : View} {length : Nat}
    {stride : Stride} {v : View}
    (h : sliceFromPartsChecked p length stride = .ok v) :
    ∃ origin token dataAt offset extent fields authorized auth,
      p = .pointer origin token dataAt offset extent fields authorized ∧
      v = .slice origin token stride (dataAt + offset) length auth ∧
      v.origin = p.origin ∧ v.token = p.token ∧
      v.sliceLength? = some length ∧
      offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset)
        (length * stride.bytes) := by
  cases p with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [sliceFromPartsChecked] at h
      split at h
      · rename_i _hbyte
        split at h
        · rename_i hspan
          simp only [Except.ok.injEq] at h
          cases h
          let auth : Within { start := dataAt + offset, extent := length * stride.bytes } origin.userRange :=
            pointer_slice_within authorized hspan.1
          refine ⟨origin, token, dataAt, offset, extent, fields, authorized,
            auth, rfl, rfl, rfl, rfl, rfl, hspan.1, hspan.2⟩
        · simp at h
      · simp at h
  | slice _ _ _ _ _ _ => simp [sliceFromPartsChecked] at h
  | reference _ _ _ _ _ => simp [sliceFromPartsChecked] at h

private theorem sliceFromPartsChecked_succeeds {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hspan : offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset)
        (length * stride.bytes)) :
    ∃ v : View,
      sliceFromPartsChecked (.pointer origin token dataAt offset extent fields authorized)
        length stride = .ok v ∧
      v.sliceLength? = some length := by
  let auth : Within { start := dataAt + offset, extent := length * stride.bytes } origin.userRange :=
    pointer_slice_within authorized hspan.1
  refine ⟨View.slice origin token stride (dataAt + offset) length auth, ?_, rfl⟩
  simp only [sliceFromPartsChecked]
  rw [dite_eq_left hbyte, dite_eq_left hspan]

private theorem sliceFromPartsChecked_parentExtent_fails {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceFromPartsChecked (.pointer origin token dataAt offset extent fields authorized)
      length stride = .error .parentExtent := by
  simp only [sliceFromPartsChecked]
  rw [dite_eq_right (Nat.not_le.mpr hover)]

private theorem sliceFromPartsChecked_pointerSpan_fails {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hbad : ¬ (offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset)
        (length * stride.bytes))) :
    sliceFromPartsChecked (.pointer origin token dataAt offset extent fields authorized)
      length stride = .error .pointerSpan := by
  simp only [sliceFromPartsChecked]
  rw [dite_eq_left hbyte]
  rw [dite_eq_right hbad]

/-- Observable shape of a constructed slice, before attaching the
authorization proof required by `View`. -/
private structure SliceShape where
  origin : Origin
  token : Token
  stride : Stride
  start : Nat
  length : Nat

private def sliceFromPartsShape (p : View) (length : Nat) (stride : Stride) :
    Except SliceFailure SliceShape :=
  match p with
  | .pointer origin token dataAt offset extent _fields _authorized =>
      if length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        if offset + length * stride.bytes ≤ extent ∧
            addressSpanFits64 origin.base (dataAt + offset)
              (length * stride.bytes) then
          .ok { origin := origin, token := token, stride := stride,
                start := dataAt + offset, length := length }
        else
          .error .pointerSpan
      else
        .error .parentExtent
  | _ => .error .pointerSpan

/-- Semantic model of the library `Index<Range<u64>>` path. -/
private def sliceRangeShape (source : View) (lo hi : Nat) :
    Except SliceFailure SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error .bounds
      else
        match sliceGetPtr (.slice origin token stride start length _authorized) with
        | .error e => .error e
        | .ok ptr =>
            match pointerAdd ptr stride lo with
            | .error e => .error e
            | .ok moved => sliceFromPartsShape moved (hi - lo) stride
  | _ => .error .bounds

/-- Child slice authorization from a parent slice and a valid sub-range. -/
private theorem lo_mul_add_sub {lo hi s : Nat} (h : lo ≤ hi) :
    lo * s + (hi - lo) * s = hi * s := by
  rw [Nat.mul_sub_right_distrib]
  exact Nat.add_sub_of_le (Nat.mul_le_mul_right s h)

private theorem address_child_stop (base start lo hi bytes : Nat)
    (h : lo ≤ hi) :
    base + (start + lo * bytes) + (hi - lo) * bytes =
      base + (start + hi * bytes) := by
  rw [Nat.add_assoc]
  have h1 : (start + lo * bytes) + (hi - lo) * bytes =
      start + hi * bytes := by
    rw [Nat.add_assoc, lo_mul_add_sub h]
  rw [h1]

private theorem child_slice_stop {start length lo hi bytes : Nat}
    (hrange : lo ≤ hi ∧ hi ≤ length) :
    start + lo * bytes + (hi - lo) * bytes = start + hi * bytes := by
  rw [Nat.add_assoc, lo_mul_add_sub hrange.1]

private theorem child_slice_authorized {origin : Origin} {stride : Stride}
    {start length lo hi : Nat}
    (authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange)
    (hrange : lo ≤ hi ∧ hi ≤ length) :
    Within { start := start + lo * stride.bytes, extent := (hi - lo) * stride.bytes } origin.userRange := by
  have hsource : start + length * stride.bytes ≤ origin.requested := by
    simpa [Within, ByteRange.stop, Origin.userRange] using authorized.2
  unfold Within ByteRange.stop Origin.userRange
  simp only
  constructor
  · exact Nat.zero_le _
  · rw [child_slice_stop hrange]
    simpa using Nat.le_trans (Nat.add_le_add_left
      (Nat.mul_le_mul_right stride.bytes hrange.2) start) hsource

/-- Compiler `SliceRange` builtin: checks the element range in `S001` and the
64-bit address span in `S001`, and transfers the credential without a liveness
or view-span check. -/
private def builtinSliceRange (source : View) (lo hi : Nat) :
    Except SliceFailure SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo ≤ hi ∧ hi ≤ length then
        if hi ≤ (U64_LIMIT - 1) / stride.bytes ∧
            addressFits64 (origin.base + start + hi * stride.bytes) then
          .ok { origin := origin, token := token, stride := stride,
                start := start + lo * stride.bytes, length := hi - lo }
        else
          .error .addressSpan
      else
        .error .bounds
  | _ => .error .bounds

/-! ## Success and failure theorems -/

private theorem sliceGetLen_on_slice {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} :
    sliceGetLen (.slice origin token stride start length authorized) = some length := by
  rfl

private theorem sliceRangeShape_bounds_fails {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {lo hi : Nat}
    (hbad : lo > hi ∨ hi > length) :
    sliceRangeShape (.slice origin token stride start length authorized) lo hi =
      .error .bounds := by
  simp only [sliceRangeShape]
  rw [ite_eq_left hbad]

private theorem sliceRangeShape_parentExtent_fails {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {lo hi : Nat}
    (hrange : ¬ (lo > hi ∨ hi > length))
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceRangeShape (.slice origin token stride start length authorized) lo hi =
      .error .parentExtent := by
  simp only [sliceRangeShape]
  rw [ite_eq_right hrange]
  simp only [sliceGetPtr]
  rw [dite_eq_right (Nat.not_le.mpr hover)]

private theorem sliceRangeShape_ok {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape}
    (h : sliceRangeShape (.slice origin token stride start length authorized)
      lo hi = .ok shape) :
    lo ≤ hi ∧ hi ≤ length ∧
      length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes ∧
      shape.origin = origin ∧ shape.token = token ∧ shape.stride = stride ∧
      shape.start = start + lo * stride.bytes ∧ shape.length = hi - lo ∧
      addressSpanFits64 origin.base (start + lo * stride.bytes)
        ((hi - lo) * stride.bytes) := by
  simp only [sliceRangeShape] at h
  split at h
  · simp at h
  · rename_i hrange
    cases hget : sliceGetPtr (.slice origin token stride start length authorized) with
    | error e =>
        rw [hget] at h
        dsimp only at h
        simp at h
    | ok ptr =>
        rw [hget] at h
        dsimp only at h
        obtain ⟨pfields, pauth, hpEq, _, _, _, _, hpmul⟩ := sliceGetPtr_succeeds hget
        subst ptr
        cases hadd : pointerAdd
            (.pointer origin token start 0 (length * stride.bytes) pfields pauth)
            stride lo with
        | error e =>
            rw [hadd] at h
            dsimp only at h
            simp at h
        | ok moved =>
            rw [hadd] at h
            dsimp only at h
            obtain ⟨mfields, hmEq, _, _, _⟩ :=
              pointerAdd_pointer_succeeds hadd
            subst moved
            simp only [sliceFromPartsShape] at h
            split at h
            · rename_i hbyte
              split at h
              · rename_i hspan
                simp only [Except.ok.injEq] at h
                cases h
                have hlo : lo ≤ hi := Nat.le_of_not_gt (fun hgt => hrange (Or.inl hgt))
                have hhi : hi ≤ length := Nat.le_of_not_gt (fun hgt => hrange (Or.inr hgt))
                have hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
                  (Nat.le_div_iff_mul_le stride.positive).2 hpmul
                refine ⟨hlo, hhi, hparent, rfl, rfl, rfl, ?_, rfl, ?_⟩
                · simp only [Nat.zero_add]
                · simpa only [Nat.zero_add] using hspan.2
              · simp at h
            · simp at h

private theorem sliceRangeShape_error_not_ok {source : View} {lo hi : Nat}
    {failure : SliceFailure} {shape : SliceShape}
    (h : sliceRangeShape source lo hi = .error failure) :
    sliceRangeShape source lo hi ≠ .ok shape := by
  rw [h]
  simp

/-! ## Checked construction lemmas -/

private theorem sliceGetPtr_ok_of_le {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (h : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    ∃ (fields : fullPointerFieldsFit32 0 (length * stride.bytes)) (p : View),
      sliceGetPtr (.slice origin token stride start length authorized) = .ok p ∧
      p = .pointer origin token start 0 (length * stride.bytes) fields authorized ∧
      p.origin = origin ∧ p.token = token ∧
      p.bytes = { start := start, extent := length * stride.bytes } ∧
      p.rootOffset = start := by
  have hspan : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
    have h1 : length * stride.bytes ≤
        (FAT_MAX_EXTENT_BYTES / stride.bytes) * stride.bytes :=
      Nat.mul_le_mul_right stride.bytes h
    exact Nat.le_trans h1 (Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride.bytes)
  let fields : fullPointerFieldsFit32 0 (length * stride.bytes) :=
    ⟨Nat.zero_le _, hspan⟩
  refine ⟨fields,
    .pointer origin token start 0 (length * stride.bytes) fields authorized,
    ?_, rfl, rfl, rfl, rfl, rfl⟩
  simp only [sliceGetPtr]
  rw [dite_eq_left h]

private theorem pointerAdd_ok_of {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {stride : Stride} {elements : Nat}
    (helem : elements ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hgood : offset ≤ extent ∧
      offset + elements * stride.bytes ≤ extent ∧
      addressFits64 (origin.base + dataAt +
        (offset + elements * stride.bytes))) :
    ∃ (nextFields : fullPointerFieldsFit32
        (offset + elements * stride.bytes) extent) (q : View),
      pointerAdd (.pointer origin token dataAt offset extent fields authorized)
        stride elements = .ok q ∧
      q = .pointer origin token dataAt (offset + elements * stride.bytes)
        extent nextFields authorized ∧
      q.origin = origin ∧ q.token = token ∧
      q.bytes = { start := dataAt, extent := extent } ∧
      q.rootOffset = dataAt + offset + elements * stride.bytes := by
  let nextFields : fullPointerFieldsFit32 (offset + elements * stride.bytes) extent :=
    ⟨Nat.le_trans hgood.2.1 fields.2, fields.2⟩
  refine ⟨nextFields, .pointer origin token dataAt (offset + elements * stride.bytes)
    extent nextFields authorized, ?_, rfl, rfl, rfl, rfl, ?_⟩
  · simp only [pointerAdd]
    rw [ite_eq_left helem]
    rw [dite_eq_left hgood]
  · rw [Nat.add_assoc]
    rfl

private theorem sliceFromPartsShape_ok_of {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hspan : offset + length * stride.bytes ≤ extent ∧
      addressSpanFits64 origin.base (dataAt + offset)
        (length * stride.bytes)) :
    ∃ shape : SliceShape,
      sliceFromPartsShape (.pointer origin token dataAt offset extent
        fields authorized) length stride = .ok shape ∧
      shape.origin = origin ∧ shape.token = token ∧
      shape.stride = stride ∧ shape.start = dataAt + offset ∧
      shape.length = length := by
  refine ⟨{ origin := origin, token := token, stride := stride, start := dataAt + offset, length := length }, ?_, rfl, rfl, rfl, rfl, rfl⟩
  simp only [sliceFromPartsShape]
  rw [ite_eq_left hbyte]
  rw [ite_eq_left hspan]

private theorem sliceRangeShape_ok_of_subSlice {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hrange : lo ≤ hi ∧ hi ≤ length)
    (haddr : addressFits64 (origin.base + (start + hi * stride.bytes))) :
    ∃ shape : SliceShape,
      sliceRangeShape (.slice origin token stride start length authorized) lo hi =
        .ok shape ∧
      shape.origin = origin ∧ shape.token = token ∧ shape.stride = stride ∧
      shape.start = start + lo * stride.bytes ∧ shape.length = hi - lo := by
  have hnot : ¬ (lo > hi ∨ hi > length) := by
    rintro (h | h) <;> omega
  obtain ⟨pfields, p, hp, hpEq, _, _, _, _⟩ :=
    sliceGetPtr_ok_of_le (origin := origin) (token := token) (stride := stride)
      (start := start) (length := length) (authorized := authorized) hparent
  subst p
  have hloBound : lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    Nat.le_trans (Nat.le_trans hrange.1 hrange.2) hparent
  have haddStart : addressFits64 (origin.base + start +
      (0 + lo * stride.bytes)) := by
    simp only [Nat.zero_add]
    have hle : start + lo * stride.bytes ≤ start + hi * stride.bytes :=
      Nat.add_le_add_left (Nat.mul_le_mul_right stride.bytes hrange.1) start
    unfold addressFits64 at haddr ⊢
    omega
  have hgood : (0 : Nat) ≤ length * stride.bytes ∧
      0 + lo * stride.bytes ≤ length * stride.bytes ∧
      addressFits64 (origin.base + start +
        (0 + lo * stride.bytes)) := by
    refine ⟨Nat.zero_le _, ?_, haddStart⟩
    simp only [Nat.zero_add]
    exact Nat.mul_le_mul_right stride.bytes (Nat.le_trans hrange.1 hrange.2)
  obtain ⟨qfields, q, hq, hqEq, _, _, _, _⟩ :=
    pointerAdd_ok_of (origin := origin) (token := token)
      (dataAt := start) (offset := 0) (extent := length * stride.bytes)
      (fields := pfields) (authorized := authorized)
      (stride := stride) (elements := lo) hloBound hgood
  subst q
  have hchildBound : hi - lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    Nat.le_trans (Nat.le_trans (Nat.sub_le _ _) hrange.2) hparent
  have hspanQ : (0 + lo * stride.bytes) + (hi - lo) * stride.bytes ≤
      length * stride.bytes := by
    simp only [Nat.zero_add]
    rw [lo_mul_add_sub hrange.1]
    exact Nat.mul_le_mul_right stride.bytes hrange.2
  have haddrQ : addressSpanFits64 origin.base
      (start + (0 + lo * stride.bytes)) ((hi - lo) * stride.bytes) := by
    constructor
    · simp only [Nat.zero_add]
      have hle : start + lo * stride.bytes ≤ start + hi * stride.bytes :=
        Nat.add_le_add_left (Nat.mul_le_mul_right stride.bytes hrange.1) start
      unfold addressFits64 at haddr ⊢
      omega
    · simp only [Nat.zero_add]
      have hrew : origin.base + (start + lo * stride.bytes) +
          (hi - lo) * stride.bytes = origin.base + (start + hi * stride.bytes) :=
        address_child_stop origin.base start lo hi stride.bytes hrange.1
      rw [hrew]
      exact haddr
  obtain ⟨shape, hshape, sorig, stok, sstride, sstart, slen⟩ :=
    sliceFromPartsShape_ok_of (origin := origin) (token := token)
      (dataAt := start) (offset := 0 + lo * stride.bytes)
      (extent := length * stride.bytes) (fields := qfields)
      (authorized := authorized) (length := hi - lo) (stride := stride)
      hchildBound ⟨hspanQ, haddrQ⟩
  refine ⟨shape, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · simp only [sliceRangeShape]
    rw [ite_eq_right hnot]
    rw [hp]
    dsimp only
    rw [hq]
    dsimp only
    exact hshape
  · exact sorig
  · exact stok
  · exact sstride
  · rw [sstart]
    simp only [Nat.zero_add]
  · exact slen

private theorem subSlice_checks {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {result : View}
    (h : subSlice (.slice origin token stride start length authorized) lo hi =
      some result) :
    lo ≤ hi ∧ hi ≤ length ∧
      addressFits64 (origin.base + start + hi * stride.bytes) ∧
      ∃ auth, result = .slice origin token stride
        (start + lo * stride.bytes) (hi - lo) auth := by
  obtain ⟨h1, h2, auth, hshape⟩ := subSlice_result h
  refine ⟨h1, h2, ?_, auth, hshape⟩
  unfold subSlice at h
  split at h
  · rename_i hr
    split at h
    · rename_i ha
      exact ha
    · rename_i hna
      simp at h
  · rename_i hnr
    simp at h

private theorem sliceRangeShape_iff_subSlice {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    (∃ shape, sliceRangeShape (.slice origin token stride start length authorized)
        lo hi = .ok shape) ↔
      (∃ result, subSlice (.slice origin token stride start length authorized)
        lo hi = some result) := by
  constructor
  · rintro ⟨shape, hshape⟩
    have hs := sliceRangeShape_ok hshape
    obtain ⟨hlo, hhi, _, _, _, _, _, _, haddrSpan⟩ := hs
    have hendL : addressFits64 (origin.base + start + hi * stride.bytes) := by
      have h2 := haddrSpan.2
      have hrew : origin.base + (start + lo * stride.bytes) +
          (hi - lo) * stride.bytes = origin.base + (start + hi * stride.bytes) :=
        address_child_stop origin.base start lo hi stride.bytes hlo
      rw [hrew] at h2
      simpa only [Nat.add_assoc] using h2
    obtain ⟨auth, hsub⟩ := subSlice_succeeds_of_range (authorized := authorized)
      ⟨hlo, hhi⟩ hendL
    exact ⟨_, hsub⟩
  · rintro ⟨result, hsub⟩
    have hchecks := subSlice_checks hsub
    have haddrR : addressFits64 (origin.base + (start + hi * stride.bytes)) := by
      simpa only [Nat.add_assoc] using hchecks.2.2.1
    exact ⟨_, (sliceRangeShape_ok_of_subSlice (authorized := authorized)
      hparent ⟨hchecks.1, hchecks.2.1⟩ haddrR) |>.choose_spec.1⟩

private theorem builtinSliceRange_checks {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape}
    (h : builtinSliceRange (.slice origin token stride start length authorized)
      lo hi = .ok shape) :
    lo ≤ hi ∧ hi ≤ length ∧
      addressFits64 (origin.base + start + hi * stride.bytes) ∧
      shape.origin = origin ∧ shape.token = token ∧ shape.stride = stride ∧
      shape.start = start + lo * stride.bytes ∧ shape.length = hi - lo := by
  simp only [builtinSliceRange] at h
  split at h
  · rename_i hrange
    split at h
    · rename_i haddr
      cases h
      exact ⟨hrange.1, hrange.2, haddr.2, rfl, rfl, rfl, rfl, rfl⟩
    · cases h
  · cases h

private theorem builtinSliceRange_iff_subSlice {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} :
    (∃ shape, builtinSliceRange (.slice origin token stride start length authorized)
      lo hi = .ok shape) ↔
      (∃ result, subSlice (.slice origin token stride start length authorized)
        lo hi = some result) := by
  constructor
  · rintro ⟨shape, h⟩
    have hc := builtinSliceRange_checks h
    obtain ⟨auth, hsub⟩ := subSlice_succeeds_of_range (authorized := authorized)
      ⟨hc.1, hc.2.1⟩ hc.2.2.1
    exact ⟨_, hsub⟩
  · rintro ⟨result, hsub⟩
    have hc := subSlice_checks hsub
    have hrange : lo ≤ hi ∧ hi ≤ length := ⟨hc.1, hc.2.1⟩
    have hend : addressFits64 (origin.base + start + hi * stride.bytes) :=
      hc.2.2.1
    have hendR : addressFits64 (origin.base + (start + hi * stride.bytes)) := by
      simpa only [← Nat.add_assoc] using hend
    have hbound : hi ≤ (U64_LIMIT - 1) / stride.bytes := by
      have hlt : origin.base + (start + hi * stride.bytes) < U64_LIMIT := hendR
      have hle : hi * stride.bytes ≤ origin.base + (start + hi * stride.bytes) := by
        omega
      have hfit : hi * stride.bytes ≤ U64_LIMIT - 1 :=
        Nat.le_sub_one_of_lt (Nat.lt_of_le_of_lt hle hlt)
      exact (Nat.le_div_iff_mul_le stride.positive).2 hfit
    refine ⟨{ origin := origin, token := token, stride := stride, start := start + lo * stride.bytes, length := hi - lo }, ?_⟩
    simp only [builtinSliceRange]
    rw [ite_eq_left hrange]
    rw [ite_eq_left ⟨hbound, hend⟩]

private theorem builtinSliceRange_address_span_fails {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hrange : lo ≤ hi ∧ hi ≤ length)
    (hspan : ¬ (hi ≤ (U64_LIMIT - 1) / stride.bytes ∧
      addressFits64 (origin.base + start + hi * stride.bytes))) :
    builtinSliceRange (.slice origin token stride start length authorized) lo hi =
      .error .addressSpan := by
  simp only [builtinSliceRange]
  rw [ite_eq_left hrange]
  rw [ite_eq_right hspan]

private theorem sliceFromPartsShape_overflow_fails {origin : Origin} {token : Token}
    {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hover : ¬ addressSpanFits64 origin.base (dataAt + offset)
      (length * stride.bytes)) :
    sliceFromPartsShape (.pointer origin token dataAt offset extent
      fields authorized) length stride = .error .pointerSpan := by
  simp only [sliceFromPartsShape]
  rw [ite_eq_left hbyte]
  rw [ite_eq_right (fun h => hover h.2)]

private theorem address_span_overflow_exists :
    ∃ (base offset byteCount : Nat),
      addressFits64 (base + offset) ∧ ¬ addressFits64 (base + offset + byteCount) := by
  refine ⟨U64_LIMIT - 1, 0, 1, ?_, ?_⟩
  · unfold addressFits64
    have hpos : 1 ≤ U64_LIMIT := by unfold U64_LIMIT; decide
    rw [Nat.add_zero]
    exact Nat.sub_lt (by omega) (by decide)
  · intro h
    have h2 :
        U64_LIMIT - 1 + 0 + 1 < U64_LIMIT := h
    have hpos : 1 ≤ U64_LIMIT := by unfold U64_LIMIT; decide
    rw [Nat.sub_add_cancel hpos] at h2
    exact Nat.lt_irrefl _ h2

/-- The compiler builtin transfers the same origin, token, stride, start and
length as `subSlice`; a View with the child authorization exists whenever the
builtin succeeds. -/
private theorem builtinSliceRange_view {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {shape : SliceShape}
    (h : builtinSliceRange (.slice origin token stride start length authorized)
      lo hi = .ok shape) :
    ∃ auth, shape = {
        origin := origin, token := token, stride := stride,
        start := start + lo * stride.bytes, length := hi - lo } ∧
      (View.slice origin token stride (start + lo * stride.bytes) (hi - lo)
        auth).token = token := by
  have hc := builtinSliceRange_checks h
  refine ⟨child_slice_authorized (start := start) (length := length)
    authorized ⟨hc.1, hc.2.1⟩, ?_, rfl⟩
  rcases hc with ⟨_, _, _, horig, htok, hstride, hstart, hlen⟩
  cases shape
  simp_all

/-- Credentials are copied through every slice construction; none of the
derivation paths checks liveness.  The first liveness test on the derived
slice is in `sliceToReference`. -/
private theorem derived_slice_first_live_check {locks : Locks}
    {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {result : View}
    (hsub : subSlice (.slice origin token stride start length authorized) lo hi =
      some result)
    (hnot : ¬ live locks token) :
    ¬ live locks result.token ∧
      (0 < hi - lo → sliceToReference locks result = none) := by
  obtain ⟨hlo, hhi, _, auth, hresult⟩ := subSlice_checks hsub
  have htok : result.token = token := by
    rw [hresult]
    rfl
  constructor
  · intro hlive
    rw [htok] at hlive
    exact hnot hlive
  · intro hpos
    rw [hresult]
    exact sliceToReference_none_of_not_live (locks := locks) hpos hnot

private theorem derived_slice_read_needs_live {locks : Locks}
    {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {result : View}
    (hsub : subSlice (.slice origin token stride start length authorized) lo hi =
      some result)
    (hnot : ¬ live locks token) {state : State} (hlocks : state.locks = locks) :
    (∀ offset byteCount expected, ¬ ∃ state' effect,
      Step state (.read result offset byteCount expected) (.ok state' effect)) ∧
    (∀ offset byteCount value, ¬ ∃ state' effect,
      Step state (.write result offset byteCount value) (.ok state' effect)) := by
  have htok : result.token = token := by
    obtain ⟨_, _, _, _, hres⟩ := subSlice_checks hsub
    rw [hres]
    rfl
  constructor
  · intro offset byteCount expected h
    rcases h with ⟨state', effect, hstep⟩
    cases hstep with
    | read_ok _ haccess _ _ _ _ =>
        have hlive : live state.locks result.token := haccess.1
        rw [hlocks, htok] at hlive
        exact hnot hlive
  · intro offset byteCount value h
    rcases h with ⟨state', effect, hstep⟩
    cases hstep with
    | write_ok _ _ _ _ haccess =>
        have hlive : live state.locks result.token := haccess.1
        rw [hlocks, htok] at hlive
        exact hnot hlive

private theorem derived_slice_read_kind_mismatch_rejected {locks : Locks}
    {origin : Origin} {token : Token} {stride : Stride}
    {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {result : View}
    (_hsub : subSlice (.slice origin token stride start length authorized) lo hi =
      some result)
    {state : State} (_hlocks : state.locks = locks)
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hcell : state.storage (result.origin.base + offset) = some cell)
    (hkind : cell.content.readKind ≠ expected) :
    (∀ post effect,
      ¬ Step state (.read result offset byteCount expected) (.ok post effect)) ∧
      ∃ code,
        Step state (.read result offset byteCount expected) (.terminated code) := by
  have hnot : ¬ ReadCheck state result offset byteCount expected := by
    intro hcheck
    rcases hcheck with ⟨_, _, _, found, hfound, _, hfoundKind⟩
    rw [hcell] at hfound
    have hEq : cell = found := Option.some.inj hfound
    subst found
    exact hkind hfoundKind
  constructor
  · intro post effect hstep
    cases hstep with
    | read_ok havail haccess hcell' hwidth hkind' hpositive =>
        exact hnot ⟨havail, haccess, hpositive, _, hcell', hwidth, hkind'⟩
  · exact ⟨"read", Step.read_fail hnot⟩

/-! ## Redundancy of the child ByteExtent check (D002/T004) -/

private def sliceFromPartsShapeSkipByteExtent (p : View) (length : Nat)
    (stride : Stride) : Except SliceFailure SliceShape :=
  match p with
  | .pointer origin token dataAt offset extent _fields _authorized =>
      if offset + length * stride.bytes ≤ extent ∧
          addressSpanFits64 origin.base (dataAt + offset)
            (length * stride.bytes) then
        .ok { origin := origin, token := token, stride := stride,
              start := dataAt + offset, length := length }
      else
        .error .pointerSpan
  | _ => .error .pointerSpan

private theorem sliceFromPartsShape_skip_equiv {p : View} {length : Nat}
    {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    sliceFromPartsShape p length stride =
      sliceFromPartsShapeSkipByteExtent p length stride := by
  cases p with
  | pointer origin token dataAt offset extent fields authorized =>
      simp only [sliceFromPartsShape, sliceFromPartsShapeSkipByteExtent]
      rw [ite_eq_left hbyte]
  | slice _ _ _ _ _ _ => rfl
  | reference _ _ _ _ _ => rfl

private def sliceRangeShapeSkipChildByteExtent (source : View) (lo hi : Nat) :
    Except SliceFailure SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error .bounds
      else
        match sliceGetPtr (.slice origin token stride start length _authorized) with
        | .error e => .error e
        | .ok ptr =>
            match pointerAdd ptr stride lo with
            | .error e => .error e
            | .ok moved =>
                sliceFromPartsShapeSkipByteExtent moved (hi - lo) stride
  | _ => .error .bounds

private theorem sliceRangeShape_skip_child_equiv {origin : Origin} {token : Token}
    {stride : Stride} {start length lo hi : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    sliceRangeShape (.slice origin token stride start length authorized) lo hi =
      sliceRangeShapeSkipChildByteExtent
        (.slice origin token stride start length authorized) lo hi := by
  simp only [sliceRangeShape, sliceRangeShapeSkipChildByteExtent]
  by_cases hbad : lo > hi ∨ hi > length
  · rw [ite_eq_left hbad, ite_eq_left hbad]
  · rw [ite_eq_right hbad, ite_eq_right hbad]
    have hrange : lo ≤ hi ∧ hi ≤ length :=
      ⟨Nat.le_of_not_gt (fun h => hbad (Or.inl h)),
       Nat.le_of_not_gt (fun h => hbad (Or.inr h))⟩
    have hchild : hi - lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
      Nat.le_trans (Nat.le_trans (Nat.sub_le _ _) hrange.2) hparent
    cases hget : sliceGetPtr (.slice origin token stride start length authorized) with
    | error e => rfl
    | ok ptr =>
        dsimp only
        cases hadd : pointerAdd ptr stride lo with
        | error e => rfl
        | ok moved =>
            dsimp only
            exact sliceFromPartsShape_skip_equiv (p := moved)
              (length := hi - lo) (stride := stride) hchild

/-! ## Necessary parent range check and boundary witnesses -/

private def sliceRangeShapeSkipParent (source : View) (lo hi : Nat) :
    Except SliceFailure SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error .bounds
      else if lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        if lo * stride.bytes ≤ length * stride.bytes ∧
            length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES ∧
            addressFits64 (origin.base + start + lo * stride.bytes) then
          if hi - lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
            if lo * stride.bytes + (hi - lo) * stride.bytes ≤
                length * stride.bytes ∧
                addressSpanFits64 origin.base (start + lo * stride.bytes)
                  ((hi - lo) * stride.bytes) then
              .ok { origin := origin, token := token, stride := stride,
                    start := start + lo * stride.bytes, length := hi - lo }
            else
              .error .pointerSpan
          else
            .error .parentExtent
        else
          .error .pointerSpan
      else
        .error .pointerSpan
  | _ => .error .bounds

/-- For any positive stride, a slice whose length is one past the parent
byte-extent limit is rejected by the parent check, while dropping that check
reaches the pointer span guard.  Both branches reject; the failure categories
show why the parent check cannot be omitted. -/
private theorem parent_bound_check_must_remain (stride : Stride) :
    ∃ (origin : Origin) (token : Token) (length : Nat)
      (authorized : Within { start := 0, extent := length * stride.bytes }
        origin.userRange) (lo hi : Nat),
      sliceRangeShape (.slice origin token stride 0 length authorized) lo hi =
        .error .parentExtent ∧
      sliceRangeShapeSkipParent (.slice origin token stride 0 length authorized) lo hi =
        .error .pointerSpan := by
  let limitLen : Nat := FAT_MAX_EXTENT_BYTES / stride.bytes
  let token : Token := .static .literal firstKey
  let origin : Origin :=
    { base := 0, requested := (limitLen + 1) * stride.bytes,
      capacity := (limitLen + 1) * stride.bytes,
      requested_le_capacity := Nat.le_refl _ }
  have hauth : Within { start := 0, extent := (limitLen + 1) * stride.bytes }
      origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    simp only [origin]
    constructor
    · exact Nat.zero_le _
    · exact Nat.le_refl _
  refine ⟨origin, token, limitLen + 1, hauth, 0, 0, ?_, ?_⟩
  · apply sliceRangeShape_parentExtent_fails
    · simp [limitLen]
    · show FAT_MAX_EXTENT_BYTES / stride.bytes < FAT_MAX_EXTENT_BYTES / stride.bytes + 1
      exact Nat.lt_succ_self _
  · simp only [sliceRangeShapeSkipParent]
    have hnot : ¬ (0 > 0 ∨ 0 > limitLen + 1) := by simp
    rw [ite_eq_right hnot]
    have hover : (limitLen + 1) * stride.bytes > FAT_MAX_EXTENT_BYTES := by
      have hdecomp : FAT_MAX_EXTENT_BYTES =
          limitLen * stride.bytes + (FAT_MAX_EXTENT_BYTES % stride.bytes) := by
        unfold limitLen
        have h := (Nat.div_add_mod FAT_MAX_EXTENT_BYTES stride.bytes).symm
        rw [Nat.mul_comm stride.bytes (FAT_MAX_EXTENT_BYTES / stride.bytes)] at h
        exact h
      have hmod := Nat.mod_lt FAT_MAX_EXTENT_BYTES stride.positive
      have hsum : limitLen * stride.bytes + (FAT_MAX_EXTENT_BYTES % stride.bytes) <
          limitLen * stride.bytes + stride.bytes :=
        Nat.add_lt_add_left hmod _
      have hdist : limitLen * stride.bytes + stride.bytes =
          (limitLen + 1) * stride.bytes := (Nat.succ_mul limitLen stride.bytes).symm
      omega
    have hguard : ¬ (0 * stride.bytes ≤ (limitLen + 1) * stride.bytes ∧
        (limitLen + 1) * stride.bytes ≤ FAT_MAX_EXTENT_BYTES ∧
        addressFits64 (origin.base + 0 + 0 * stride.bytes)) := by
      intro hgood
      exact Nat.not_le_of_gt hover hgood.2.1
    rw [ite_eq_left (Nat.zero_le _)]
    rw [ite_eq_right hguard]

end YianSafety
