import YianSafety.Core.Safety

/-!
# Slice construction contracts

Ordered checks for the two slice construction paths: the library
`Index<Range<u64>>` implementation (SliceGetPtr, pointer addition and
SliceFromParts) and the compiler `SliceRange` builtin.  Models use the View
and Origin notions from `YianSafety.Core.View`; the full pointer model carries the
raw data position separately so a slice starting inside its parent object is
not rebased onto the object root.

All declarations in this file are private.  Theorems relate the success and
failure boundary of each check sequence to `subSlice` and `sliceToReference`.
-/

namespace YianSafety

/-! ## Check primitives and pointer model -/

/-- `checked_byte_extent`: count must not exceed `limit / stride`, then the
byte product is returned.  The error code is chosen by the caller. -/
private def checkedByteExtentWith (code : String) (limit length : Nat)
    (stride : Stride) : Except String Nat :=
  if length ≤ limit / stride.bytes then
    .ok (length * stride.bytes)
  else
    .error code

private theorem checkedByteExtentWith_ok {code : String} {limit length : Nat}
    {stride : Stride} {span : Nat}
    (h : checkedByteExtentWith code limit length stride = .ok span) :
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

private theorem checkedByteExtentWith_error_of_exceeds {code : String} {limit length : Nat}
    {stride : Stride} (h : limit / stride.bytes < length) :
    checkedByteExtentWith code limit length stride = .error code := by
  unfold checkedByteExtentWith
  rw [ite_eq_right (Nat.not_le.mpr h)]

/-- Full pointer fields restricted to the checked runtime representation:
`dataAt` is the absolute offset of the raw data word from the origin base;
`offset` is the current pointer offset from that data word; `extent` is the
remaining byte extent from the data word. -/
private structure FatPtr where
  origin : Origin
  token : Token
  dataAt : Nat
  offset : Nat
  extent : Nat

private def FatPtr.fieldsOK (p : FatPtr) : Prop :=
  p.offset ≤ p.extent ∧ p.extent ≤ FAT_MAX_EXTENT_BYTES

private def FatPtr.authorized (p : FatPtr) : Prop :=
  p.dataAt + p.extent ≤ p.origin.requested

/-- `SliceGetLen` reads the length stored in a slice view. -/
private def sliceGetLen : View → Option Nat
  | .slice _ _ _ _ length _ => some length
  | _ => none

/-- `SliceGetPtr` on a slice: ByteExtent R001 followed by a full pointer at
offset zero with the slice data position and span. -/
private def sliceGetPtr : View → Except String FatPtr
  | .slice origin token stride start length _authorized =>
      if length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
        .ok { origin := origin, token := token, dataAt := start,
              offset := 0, extent := length * stride.bytes }
      else
        .error "R001"
  | _ => .error "S004"

private theorem sliceGetPtr_succeeds {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    {p : FatPtr}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .ok p) :
    p.origin = origin ∧ p.token = token ∧ p.dataAt = start ∧ p.offset = 0 ∧
      p.extent = length * stride.bytes ∧ p.extent ≤ FAT_MAX_EXTENT_BYTES ∧
      p.fieldsOK ∧ p.authorized := by
  simp only [sliceGetPtr] at h
  split at h
  · rename_i hle
    simp only [Except.ok.injEq] at h
    subst h
    have hmul : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
      have h1 : length * stride.bytes ≤ (FAT_MAX_EXTENT_BYTES / stride.bytes) *
          stride.bytes := Nat.mul_le_mul_right _ hle
      exact Nat.le_trans h1 (Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride.bytes)
    have hauth : start + length * stride.bytes ≤ origin.requested := by
      simpa [Within, ByteRange.stop, Origin.userRange] using authorized.2
    refine ⟨rfl, rfl, rfl, rfl, rfl, hmul, ?_, ?_⟩
    · unfold FatPtr.fieldsOK
      exact ⟨Nat.zero_le _, hmul⟩
    · unfold FatPtr.authorized
      omega
  · simp at h

private theorem sliceGetPtr_authorized {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    {p : FatPtr}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .ok p) :
    p.authorized :=
  (sliceGetPtr_succeeds h).2.2.2.2.2.2.2

private theorem sliceGetPtr_authorized_any {source : View} {p : FatPtr}
    (h : sliceGetPtr source = .ok p) : p.authorized := by
  cases source with
  | slice origin token stride start length authorized =>
      exact sliceGetPtr_authorized h
  | pointer _ _ _ _ _ _ => simp [sliceGetPtr] at h
  | reference _ _ _ _ _ => simp [sliceGetPtr] at h

private theorem sliceGetPtr_r001_fails {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceGetPtr (.slice origin token stride start length authorized) = .error "R001" := by
  simp only [sliceGetPtr]
  rw [ite_eq_right (Nat.not_le.mpr hover)]
private theorem sliceGetPtr_slice_error {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {e : String}
    (h : sliceGetPtr (.slice origin token stride start length authorized) = .error e) :
    e = "R001" := by
  simp only [sliceGetPtr] at h
  split at h
  · simp at h
  · cases h; rfl


/-- Pointer addition (nonnegative element count) uses checked_byte_extent with
code S004 and checks the resulting offset and 64-bit address. -/
private def pointerAdd (p : FatPtr) (stride : Stride) (elements : Nat) :
    Except String FatPtr :=
  if elements ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
    if _h : p.offset ≤ p.extent ∧
        p.offset + elements * stride.bytes ≤ p.extent ∧
        p.extent ≤ FAT_MAX_EXTENT_BYTES ∧
        addressFits64 (p.origin.base + (p.dataAt +
          (p.offset + elements * stride.bytes))) then
      .ok { p with offset := p.offset + elements * stride.bytes }
    else
      .error "S004"
  else
    .error "S004"

private theorem pointerAdd_succeeds {p q : FatPtr} {stride : Stride}
    {elements : Nat}
    (h : pointerAdd p stride elements = .ok q) :
    q.origin = p.origin ∧ q.token = p.token ∧ q.dataAt = p.dataAt ∧
      q.extent = p.extent ∧
      q.offset = p.offset + elements * stride.bytes ∧
      q.offset ≤ q.extent ∧ q.extent ≤ FAT_MAX_EXTENT_BYTES ∧
      addressFits64 (q.origin.base + (q.dataAt + q.offset)) := by
  unfold pointerAdd at h
  split at h
  · rename_i hle
    split at h
    · rename_i hguard
      simp only [Except.ok.injEq] at h
      subst h
      rcases hguard with ⟨_, hnext, hfit, haddr⟩
      exact ⟨rfl, rfl, rfl, rfl, rfl, hnext, hfit, haddr⟩
    · simp at h
  · simp at h

private theorem pointerAdd_authorized {p q : FatPtr} {stride : Stride}
    {elements : Nat} (h : pointerAdd p stride elements = .ok q)
    (hp : p.authorized) : q.authorized := by
  have hs := pointerAdd_succeeds h
  unfold FatPtr.authorized at hp ⊢
  rw [show q.dataAt = p.dataAt from hs.2.2.1,
      show q.extent = p.extent from hs.2.2.2.1,
      show q.origin = p.origin from hs.1]
  exact hp

private theorem pointerAdd_s004_fails_of_delta_over {p : FatPtr} {stride : Stride}
    {elements : Nat} (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < elements) :
    pointerAdd p stride elements = .error "S004" := by
  unfold pointerAdd
  rw [ite_eq_right (Nat.not_le.mpr hover)]

/-- `SliceFromParts`: ByteExtent R001 then ViewParts S004 (span and address). -/
private theorem pointerAdd_error_s004 {p : FatPtr} {stride : Stride}
    {elements : Nat} {e : String}
    (h : pointerAdd p stride elements = .error e) : e = "S004" := by
  unfold pointerAdd at h
  split at h
  · split at h
    · simp at h
    · cases h; rfl
  · cases h; rfl

private def sliceFromPartsChecked (p : FatPtr) (hpAuth : p.authorized)
    (length : Nat) (stride : Stride) : Except String View :=
  if _hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
    if hspan : p.offset + length * stride.bytes ≤ p.extent ∧
        addressSpanFits64 p.origin.base (p.dataAt + p.offset)
          (length * stride.bytes) then
      have hauthWithin :
          Within { start := p.dataAt + p.offset, extent := length * stride.bytes }
            p.origin.userRange := by
        unfold Within ByteRange.stop Origin.userRange
        simp only
        constructor
        · exact Nat.zero_le _
        · unfold FatPtr.authorized at hpAuth
          omega
      .ok (.slice p.origin p.token stride (p.dataAt + p.offset) length
        hauthWithin)
    else
      .error "S004"
  else
    .error "R001"

private theorem sliceFromPartsChecked_result {p : FatPtr} {hpAuth : p.authorized}
    {length : Nat} {stride : Stride} {v : View}
    (h : sliceFromPartsChecked p hpAuth length stride = .ok v) :
    ∃ auth,
      v = .slice p.origin p.token stride (p.dataAt + p.offset) length auth ∧
      v.origin = p.origin ∧ v.token = p.token ∧
      v.sliceLength? = some length ∧
      p.offset + length * stride.bytes ≤ p.extent ∧
      addressSpanFits64 p.origin.base (p.dataAt + p.offset) (length * stride.bytes) := by
  unfold sliceFromPartsChecked at h
  split at h
  · rename_i _hbyte
    split at h
    · rename_i hguard
      simp only [Except.ok.injEq] at h
      subst h
      exact ⟨_, rfl, rfl, rfl, rfl, hguard.1, hguard.2⟩
    · simp at h
  · simp at h

private theorem sliceFromPartsChecked_r001_fails {p : FatPtr} {hpAuth : p.authorized}
    {length : Nat} {stride : Stride}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceFromPartsChecked p hpAuth length stride = .error "R001" := by
  unfold sliceFromPartsChecked
  rw [dite_eq_right (Nat.not_le.mpr hover)]

private theorem sliceFromPartsChecked_s004_fails {p : FatPtr} {hpAuth : p.authorized}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hbad : ¬ (p.offset + length * stride.bytes ≤ p.extent ∧
      addressSpanFits64 p.origin.base (p.dataAt + p.offset)
        (length * stride.bytes))) :
    sliceFromPartsChecked p hpAuth length stride = .error "S004" := by
  unfold sliceFromPartsChecked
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

private def sliceFromPartsShape (p : FatPtr) (length : Nat) (stride : Stride) :
    Except String SliceShape :=
  if length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes then
    if p.offset + length * stride.bytes ≤ p.extent ∧
        addressSpanFits64 p.origin.base (p.dataAt + p.offset)
          (length * stride.bytes) then
      .ok { origin := p.origin, token := p.token, stride := stride,
            start := p.dataAt + p.offset, length := length }
    else
      .error "S004"
  else
    .error "R001"

/-- Semantic model of the library `Index<Range<u64>>` path. -/
private def sliceRangeShape (source : View) (lo hi : Nat) :
    Except String SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error "S001"
      else
        match sliceGetPtr (.slice origin token stride start length _authorized) with
        | .error e => .error e
        | .ok ptr =>
            match pointerAdd ptr stride lo with
            | .error e => .error e
            | .ok moved => sliceFromPartsShape moved (hi - lo) stride
  | _ => .error "S001"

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

/-- Compiler `SliceRange` builtin: range S001, 64-bit end computation S001,
and credential/word transfer without liveness or view-span checks.  Every
failure on this path reports S001; the combined guard lists the source checks
in order. -/
private def builtinSliceRange (source : View) (lo hi : Nat) :
    Except String SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo ≤ hi ∧ hi ≤ length ∧
          hi ≤ (U64_LIMIT - 1) / stride.bytes ∧
          addressFits64 (origin.base + start + hi * stride.bytes) then
        .ok { origin := origin, token := token, stride := stride,
              start := start + lo * stride.bytes, length := hi - lo }
      else
        .error "S001"
  | _ => .error "S001"

/-! ## Success and failure theorems -/

private theorem sliceGetLen_on_slice {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} :
    sliceGetLen (.slice origin token stride start length authorized) = some length := by
  rfl

private theorem sliceRangeShape_s001_first {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {lo hi : Nat}
    (hbad : lo > hi ∨ hi > length) :
    sliceRangeShape (.slice origin token stride start length authorized) lo hi =
      .error "S001" := by
  simp only [sliceRangeShape]
  rw [ite_eq_left hbad]

private theorem sliceRangeShape_r001_parent {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {lo hi : Nat}
    (hrange : ¬ (lo > hi ∨ hi > length))
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceRangeShape (.slice origin token stride start length authorized) lo hi =
      .error "R001" := by
  simp only [sliceRangeShape]
  rw [ite_eq_right hrange]
  simp only [sliceGetPtr]
  rw [ite_eq_right (Nat.not_le.mpr hover)]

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
        have hp := sliceGetPtr_succeeds hget
        cases hadd : pointerAdd ptr stride lo with
        | error e =>
            rw [hadd] at h
            dsimp only at h
            simp at h
        | ok moved =>
            rw [hadd] at h
            dsimp only at h
            have hm := pointerAdd_succeeds hadd
            unfold sliceFromPartsShape at h
            split at h
            · rename_i hbyte
              split at h
              · rename_i hspan
                simp only [Except.ok.injEq] at h
                subst h
                have hlo : lo ≤ hi := Nat.le_of_not_gt (fun hgt => hrange (Or.inl hgt))
                have hhi : hi ≤ length := Nat.le_of_not_gt (fun hgt => hrange (Or.inr hgt))
                have hparMul : length * stride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
                  rw [← hp.2.2.2.2.1]
                  exact hp.2.2.2.2.2.1
                have hparent : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
                  (Nat.le_div_iff_mul_le stride.positive).2 hparMul
                have hstart : moved.dataAt = start := by
                  rw [hm.2.2.1]
                  exact hp.2.2.1
                have hoff : moved.offset = lo * stride.bytes := by
                  rw [hm.2.2.2.2.1, hp.2.2.2.1]
                  exact Nat.zero_add _
                have haddr := hspan.2
                rw [hstart, hoff, hm.1, hp.1] at haddr
                refine ⟨hlo, hhi, hparent, ?_, ?_, ?_, ?_, ?_, ?_⟩
                · rw [hm.1, hp.1]
                · rw [hm.2.1, hp.2.1]
                · rfl
                · rw [hstart, hoff]
                · rfl
                · exact haddr
              · simp at h
            · simp at h

private theorem sliceRangeShape_failure_is_typed {source : View} {lo hi : Nat}
    {code : String} (h : sliceRangeShape source lo hi = .error code) :
    code = "S001" ∨ code = "R001" ∨ code = "S004" := by
  cases source with
  | slice origin token stride start length authorized =>
      simp only [sliceRangeShape] at h
      split at h
      · cases h; exact Or.inl rfl
      · rename_i hrange
        cases hget : sliceGetPtr (.slice origin token stride start length authorized) with
        | error e =>
            rw [hget] at h
            dsimp only at h
            cases h
            exact Or.inr (Or.inl (sliceGetPtr_slice_error hget))
        | ok ptr =>
            rw [hget] at h
            dsimp only at h
            cases hadd : pointerAdd ptr stride lo with
            | error e =>
                rw [hadd] at h
                dsimp only at h
                cases h
                exact Or.inr (Or.inr (pointerAdd_error_s004 hadd))
            | ok moved =>
                rw [hadd] at h
                dsimp only at h
                unfold sliceFromPartsShape at h
                split at h
                · rename_i hbyte
                  split at h
                  · simp at h
                  · cases h; exact Or.inr (Or.inr rfl)
                · cases h; exact Or.inr (Or.inl rfl)
  | pointer _ _ _ _ _ _ => simp [sliceRangeShape] at h; exact Or.inl h.symm
  | reference _ _ _ _ _ => simp [sliceRangeShape] at h; exact Or.inl h.symm

/-! ## Checked construction lemmas -/

private theorem sliceGetPtr_ok_of_le {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (h : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    ∃ p : FatPtr,
      sliceGetPtr (.slice origin token stride start length authorized) = .ok p ∧
      p.origin = origin ∧ p.token = token ∧ p.dataAt = start ∧
      p.offset = 0 ∧ p.extent = length * stride.bytes := by
  refine ⟨{ origin := origin, token := token, dataAt := start, offset := 0, extent := length * stride.bytes }, ?_, rfl, rfl, rfl, rfl, rfl⟩
  simp only [sliceGetPtr]
  rw [ite_eq_left h]

private theorem pointerAdd_ok_of {p : FatPtr} {stride : Stride} {elements : Nat}
    (helem : elements ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hgood : p.offset ≤ p.extent ∧
      p.offset + elements * stride.bytes ≤ p.extent ∧
      p.extent ≤ FAT_MAX_EXTENT_BYTES ∧
      addressFits64 (p.origin.base + (p.dataAt +
        (p.offset + elements * stride.bytes)))) :
    ∃ q : FatPtr,
      pointerAdd p stride elements = .ok q ∧
      q.origin = p.origin ∧ q.token = p.token ∧ q.dataAt = p.dataAt ∧
      q.extent = p.extent ∧
      q.offset = p.offset + elements * stride.bytes := by
  refine ⟨{ p with offset := p.offset + elements * stride.bytes }, ?_, rfl, rfl,
    rfl, rfl, rfl⟩
  unfold pointerAdd
  rw [ite_eq_left helem]
  rw [dite_eq_left hgood]

private theorem sliceFromPartsShape_ok_of {p : FatPtr} {length : Nat}
    {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hspan : p.offset + length * stride.bytes ≤ p.extent ∧
      addressSpanFits64 p.origin.base (p.dataAt + p.offset)
        (length * stride.bytes)) :
    ∃ shape : SliceShape,
      sliceFromPartsShape p length stride = .ok shape ∧
      shape.origin = p.origin ∧ shape.token = p.token ∧
      shape.stride = stride ∧ shape.start = p.dataAt + p.offset ∧
      shape.length = length := by
  refine ⟨{ origin := p.origin, token := p.token, stride := stride, start := p.dataAt + p.offset, length := length }, ?_, rfl, rfl, rfl, rfl, rfl⟩
  unfold sliceFromPartsShape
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
  obtain ⟨p, hp, horig, htok, hdata, hoff, hext⟩ :=
    sliceGetPtr_ok_of_le (origin := origin) (token := token) (stride := stride)
      (start := start) (length := length) (authorized := authorized) hparent
  have hpAuth : p.authorized := by
    unfold FatPtr.authorized
    rw [hdata, hext, horig]
    simpa [Within, ByteRange.stop, Origin.userRange] using authorized.2
  have hspanP : p.offset + length * stride.bytes ≤ p.extent := by
    rw [hoff, hext]
    simp
  have haddStart : addressFits64 (p.origin.base + (p.dataAt + (p.offset + lo * stride.bytes))) := by
    rw [horig, hdata, hoff]
    simp only [Nat.zero_add]
    have hle : start + lo * stride.bytes ≤ start + hi * stride.bytes :=
      Nat.add_le_add_left (Nat.mul_le_mul_right stride.bytes hrange.1) start
    exact Nat.lt_of_le_of_lt (Nat.add_le_add_left hle origin.base) haddr
  have hptrGood : p.offset + lo * stride.bytes ≤ p.extent := by
    rw [hoff, hext]
    simp only [Nat.zero_add]
    exact Nat.mul_le_mul_right stride.bytes (Nat.le_trans hrange.1 hrange.2)
  have hpfieldsFit : p.extent ≤ FAT_MAX_EXTENT_BYTES := by
    rw [hext]
    have h1 : length * stride.bytes ≤ (FAT_MAX_EXTENT_BYTES / stride.bytes) *
        stride.bytes := Nat.mul_le_mul_right _ hparent
    exact Nat.le_trans h1 (Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride.bytes)
  have hptrGoodFull : p.offset ≤ p.extent ∧
      p.offset + lo * stride.bytes ≤ p.extent ∧
      p.extent ≤ FAT_MAX_EXTENT_BYTES ∧
      addressFits64 (p.origin.base + (p.dataAt + (p.offset + lo * stride.bytes))) :=
    ⟨by rw [hoff]; exact Nat.zero_le _, hptrGood, hpfieldsFit, haddStart⟩
  have hloBound : lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    Nat.le_trans (Nat.le_trans hrange.1 hrange.2) hparent
  obtain ⟨q, hq, qorig, qtok, qdata, qext, qoff⟩ :=
    pointerAdd_ok_of (p := p) (stride := stride) (elements := lo) hloBound hptrGoodFull
  have hchildBound : hi - lo ≤ FAT_MAX_EXTENT_BYTES / stride.bytes :=
    Nat.le_trans (Nat.le_trans (Nat.sub_le _ _) hrange.2) hparent
  have hspanQ : q.offset + (hi - lo) * stride.bytes ≤ q.extent := by
    rw [qoff, qext, hext, hoff]
    simp only [Nat.zero_add]
    rw [lo_mul_add_sub hrange.1]
    exact Nat.mul_le_mul_right stride.bytes hrange.2
  have haddrQ : addressSpanFits64 q.origin.base (q.dataAt + q.offset)
      ((hi - lo) * stride.bytes) := by
    constructor
    · rw [qorig, horig, qdata, qoff, hdata, hoff]
      simp only [Nat.zero_add]
      have hle : start + lo * stride.bytes ≤ start + hi * stride.bytes :=
        Nat.add_le_add_left (Nat.mul_le_mul_right stride.bytes hrange.1) start
      exact Nat.lt_of_le_of_lt (Nat.add_le_add_left hle origin.base) haddr
    · rw [qorig, horig, qdata, qoff, hdata, hoff]
      simp only [Nat.zero_add]
      have hrew : origin.base + (start + lo * stride.bytes) +
          (hi - lo) * stride.bytes = origin.base + (start + hi * stride.bytes) :=
        address_child_stop origin.base start lo hi stride.bytes hrange.1
      rw [hrew]
      exact haddr
  obtain ⟨shape, hshape, sorig, stok, sstride, sstart, slen⟩ :=
    sliceFromPartsShape_ok_of (p := q) (length := hi - lo) (stride := stride)
      hchildBound ⟨hspanQ, haddrQ⟩
  refine ⟨shape, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · simp only [sliceRangeShape]
    rw [ite_eq_right hnot]
    rw [hp]
    dsimp only
    rw [hq]
    dsimp only
    exact hshape
  · rw [sorig, qorig, horig]
  · rw [stok, qtok, htok]
  · rw [sstride]
  · rw [sstart, qdata, qoff, hdata, hoff, Nat.zero_add]
  · rw [slen]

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
  · rename_i hcond
    cases h
    exact ⟨hcond.1, hcond.2.1, hcond.2.2.2, rfl, rfl, rfl, rfl, rfl⟩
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
    rw [ite_eq_left ⟨hrange.1, hrange.2, hbound, hend⟩]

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
    (∀ offset byteCount, ¬ ∃ state' effect,
      Step state (.read result offset byteCount) (.ok state' effect)) ∧
    (∀ offset byteCount value, ¬ ∃ state' effect,
      Step state (.write result offset byteCount value) (.ok state' effect)) := by
  have htok : result.token = token := by
    obtain ⟨_, _, _, _, hres⟩ := subSlice_checks hsub
    rw [hres]
    rfl
  constructor
  · intro offset byteCount h
    rcases h with ⟨state', effect, hstep⟩
    cases hstep with
    | read_ok _ haccess _ _ _ =>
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

/-! ## Redundancy of the child ByteExtent check (D002/T004) -/

private def sliceFromPartsShapeSkipByteExtent (p : FatPtr) (length : Nat)
    (stride : Stride) : Except String SliceShape :=
  if p.offset + length * stride.bytes ≤ p.extent ∧
      addressSpanFits64 p.origin.base (p.dataAt + p.offset)
        (length * stride.bytes) then
    .ok { origin := p.origin, token := p.token, stride := stride,
          start := p.dataAt + p.offset, length := length }
  else
    .error "S004"

private theorem sliceFromPartsShape_skip_equiv {p : FatPtr} {length : Nat}
    {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes) :
    sliceFromPartsShape p length stride =
      sliceFromPartsShapeSkipByteExtent p length stride := by
  unfold sliceFromPartsShape sliceFromPartsShapeSkipByteExtent
  rw [ite_eq_left hbyte]

private def sliceRangeShapeSkipChildByteExtent (source : View) (lo hi : Nat) :
    Except String SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error "S001"
      else
        match sliceGetPtr (.slice origin token stride start length _authorized) with
        | .error e => .error e
        | .ok ptr =>
            match pointerAdd ptr stride lo with
            | .error e => .error e
            | .ok moved =>
                sliceFromPartsShapeSkipByteExtent moved (hi - lo) stride
  | _ => .error "S001"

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

/-! ## Concrete checks and acceptance examples -/

private theorem sliceFromPartsChecked_succeeds {p : FatPtr} {hpAuth : p.authorized}
    {length : Nat} {stride : Stride}
    (hbyte : length ≤ FAT_MAX_EXTENT_BYTES / stride.bytes)
    (hspan : p.offset + length * stride.bytes ≤ p.extent ∧
      addressSpanFits64 p.origin.base (p.dataAt + p.offset)
        (length * stride.bytes)) :
    ∃ v : View, sliceFromPartsChecked p hpAuth length stride = .ok v ∧
      v.sliceLength? = some length := by
  have hauth : Within { start := p.dataAt + p.offset, extent := length * stride.bytes }
      p.origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    simp only
    constructor
    · exact Nat.zero_le _
    · unfold FatPtr.authorized at hpAuth
      omega
  refine ⟨View.slice p.origin p.token stride (p.dataAt + p.offset) length hauth, ?_, rfl⟩
  unfold sliceFromPartsChecked
  rw [dite_eq_left hbyte, dite_eq_left hspan]

private def stride1 : Stride := ⟨1, by decide, by decide⟩

private def origin12 : Origin :=
  { base := 0x1000, requested := 12, capacity := 12,
    requested_le_capacity := by decide }

private def tokenStatic : Token := .static .literal firstKey

private theorem origin12_userRange : origin12.userRange = { start := 0, extent := 12 } := rfl

private theorem sampleSlice3_auth : Within
    { start := 0, extent := 3 * stride4.bytes } origin12.userRange := by
  unfold Within ByteRange.stop Origin.userRange origin12
  decide

private def sampleSlice3 : View :=
  .slice origin12 tokenStatic stride4 0 3 sampleSlice3_auth

private def samplePtr12 : FatPtr :=
  { origin := origin12, token := tokenStatic, dataAt := 0, offset := 0, extent := 12 }

private theorem samplePtr12_authorized : samplePtr12.authorized := by
  unfold FatPtr.authorized samplePtr12 origin12
  decide

private theorem sampleSlice3_get_ptr :
    sliceGetPtr sampleSlice3 = .ok samplePtr12 := by
  simp only [sampleSlice3, sliceGetPtr]
  have h : (3 : Nat) ≤ FAT_MAX_EXTENT_BYTES / stride4.bytes := by decide
  rw [ite_eq_left h]
  rfl

private theorem sampleSlice3_length : sliceGetLen sampleSlice3 = some 3 :=
  sliceGetLen_on_slice

private theorem sample_rebuild3 :
    ∃ v : View, sliceFromPartsChecked samplePtr12 samplePtr12_authorized 3 stride4 =
      .ok v ∧ v.sliceLength? = some 3 := by
  apply sliceFromPartsChecked_succeeds
  · decide
  · constructor
    · unfold samplePtr12; decide
    · unfold addressSpanFits64 addressFits64 samplePtr12 origin12 stride4
      decide

private theorem sample_rebuild4_fails_s004 :
    sliceFromPartsChecked samplePtr12 samplePtr12_authorized 4 stride4 = .error "S004" := by
  apply sliceFromPartsChecked_s004_fails
  · decide
  · unfold samplePtr12 stride4
    decide

private theorem maxExtentLenPlusOne : FAT_MAX_EXTENT_BYTES / stride4.bytes <
    FAT_MAX_EXTENT_BYTES / stride4.bytes + 1 :=
  Nat.lt_succ_self _

private theorem max_extent_plus_one_r001_before_s004 :
    ∀ (token : Token) (start : Nat) (authorized : Within
      { start := start, extent := (FAT_MAX_EXTENT_BYTES / stride4.bytes + 1) * stride4.bytes }
      origin12.userRange),
      sliceGetPtr (.slice origin12 token stride4 start
        (FAT_MAX_EXTENT_BYTES / stride4.bytes + 1) authorized) = .error "R001" ∧
      ¬ sliceRangeShape (.slice origin12 token stride4 start
        (FAT_MAX_EXTENT_BYTES / stride4.bytes + 1) authorized) 0 0 =
          .ok (SliceShape.mk origin12 token stride4 0 0) := by
  intro token start authorized
  constructor
  · apply sliceGetPtr_r001_fails
    exact maxExtentLenPlusOne
  · intro h
    have hs := sliceRangeShape_ok h
    have hparent : FAT_MAX_EXTENT_BYTES / stride4.bytes + 1 ≤
        FAT_MAX_EXTENT_BYTES / stride4.bytes := hs.2.2.1
    omega

private def originWrap : Origin :=
  { base := U64_LIMIT - 1, requested := 4, capacity := 4,
    requested_le_capacity := by decide }

private theorem one_le_u64_limit : 1 ≤ U64_LIMIT := by
  unfold U64_LIMIT
  decide

private theorem originWrap_span_fails :
    ¬ addressSpanFits64 originWrap.base 0 1 := by
  intro h
  have h2 := h.2
  unfold addressSpanFits64 addressFits64 originWrap at h2
  simp only [Nat.add_zero] at h2
  rw [Nat.sub_add_cancel one_le_u64_limit] at h2
  exact Nat.lt_irrefl U64_LIMIT h2

private def wrapPtr : FatPtr :=
  { origin := originWrap, token := tokenStatic, dataAt := 0, offset := 0, extent := 4 }

private theorem wrapPtr_authorized : wrapPtr.authorized := by
  unfold FatPtr.authorized wrapPtr originWrap
  decide

private theorem wrap_s004_after_r001_passes :
    sliceFromPartsChecked wrapPtr wrapPtr_authorized 1 stride1 = .error "S004" := by
  apply sliceFromPartsChecked_s004_fails
  · decide
  · intro h
    have h2 : addressSpanFits64 originWrap.base 0 1 := by
      simpa [wrapPtr, stride1] using h.2
    exact originWrap_span_fails h2

private theorem sample_1_3_ok :
    ∃ shape : SliceShape,
      sliceRangeShape sampleSlice3 1 3 = .ok shape ∧
      shape.start = 4 ∧ shape.length = 2 := by
  have hparent : (3 : Nat) ≤ FAT_MAX_EXTENT_BYTES / stride4.bytes := by decide
  have haddr : addressFits64 (origin12.base + (0 + 3 * stride4.bytes)) := by
    unfold addressFits64 U64_LIMIT origin12 stride4
    decide
  obtain ⟨shape, hshape, horig, htok, hstride, hstart, hlen⟩ :=
    sliceRangeShape_ok_of_subSlice (origin := origin12) (token := tokenStatic)
      (stride := stride4) (start := 0) (length := 3) (lo := 1) (hi := 3)
      (authorized := sampleSlice3_auth) hparent (by decide) haddr
  refine ⟨shape, hshape, ?_, ?_⟩
  · simp [hstart, stride4]
  · simp [hlen]

private theorem sample_3_3_ok :
    ∃ shape : SliceShape,
      sliceRangeShape sampleSlice3 3 3 = .ok shape ∧
      shape.start = 12 ∧ shape.length = 0 := by
  have hparent : (3 : Nat) ≤ FAT_MAX_EXTENT_BYTES / stride4.bytes := by decide
  have haddr : addressFits64 (origin12.base + (0 + 3 * stride4.bytes)) := by
    unfold addressFits64 U64_LIMIT origin12 stride4
    decide
  obtain ⟨shape, hshape, _, _, _, hstart, hlen⟩ :=
    sliceRangeShape_ok_of_subSlice (origin := origin12) (token := tokenStatic)
      (stride := stride4) (start := 0) (length := 3) (lo := 3) (hi := 3)
      (authorized := sampleSlice3_auth) hparent (by decide) haddr
  refine ⟨shape, hshape, ?_, ?_⟩
  · simp [hstart, stride4]
  · simp [hlen]

private theorem sample_2_1_s001 :
    sliceRangeShape sampleSlice3 2 1 = .error "S001" := by
  apply sliceRangeShape_s001_first
  decide

private theorem sample_0_4_s001 :
    sliceRangeShape sampleSlice3 0 4 = .error "S001" := by
  apply sliceRangeShape_s001_first
  decide

private theorem sample_3_3_empty_not_reference (locks : Locks) :
    ∀ child : View,
      subSlice sampleSlice3 3 3 = some child →
        sliceToReference locks child = none := by
  intro child hchild
  obtain ⟨auth, hres0⟩ := subSlice_succeeds_of_range
    (origin := origin12) (token := tokenStatic) (stride := stride4)
    (start := 0) (length := 3) (authorized := sampleSlice3_auth)
    (lo := 3) (hi := 3) (by decide)
    (by unfold addressFits64 U64_LIMIT origin12 stride4; decide)
  have hres : subSlice sampleSlice3 3 3 =
      some (.slice origin12 tokenStatic stride4 12 0 auth) := by
    simpa [sampleSlice3, stride4] using hres0
  have hchildEq : child = .slice origin12 tokenStatic stride4 12 0 auth := by
    rw [hchild] at hres
    exact Option.some.inj hres
  rw [hchildEq]
  exact sliceToReference_empty_fails (locks := locks) rfl

private theorem sample_failure_path_no_effects {source : View} {lo hi : Nat}
    {code : String} (h : sliceRangeShape source lo hi = .error code) :
    ¬ ∃ shape, sliceRangeShape source lo hi = .ok shape := by
  rintro ⟨shape, hs⟩
  rw [h] at hs
  simp at hs

/-! ### Redundancy boundary examples (T004) -/

private def limitLen4 : Nat := FAT_MAX_EXTENT_BYTES / stride4.bytes

private theorem limitLen4_mul :
    limitLen4 * stride4.bytes ≤ FAT_MAX_EXTENT_BYTES := by
  unfold limitLen4
  exact Nat.div_mul_le_self FAT_MAX_EXTENT_BYTES stride4.bytes

private def originLimit : Origin :=
  { base := 0x1000, requested := limitLen4 * 4, capacity := limitLen4 * 4,
    requested_le_capacity := Nat.le_refl _ }

private theorem limit_slice_auth : Within
    { start := 0, extent := limitLen4 * stride4.bytes } originLimit.userRange := by
  unfold Within ByteRange.stop Origin.userRange originLimit
  simp only
  constructor
  · exact Nat.zero_le _
  · unfold limitLen4 stride4
    simp only
    omega

private def limitSlice (token : Token) : View :=
  .slice originLimit token stride4 0 limitLen4 limit_slice_auth

private theorem limit_slice_full_and_empty_equiv (token : Token) :
    sliceRangeShape (limitSlice token) 0 limitLen4 =
        sliceRangeShapeSkipChildByteExtent (limitSlice token) 0 limitLen4 ∧
      sliceRangeShape (limitSlice token) limitLen4 limitLen4 =
        sliceRangeShapeSkipChildByteExtent (limitSlice token) limitLen4 limitLen4 := by
  constructor
  · exact sliceRangeShape_skip_child_equiv (origin := originLimit) (token := token)
      (stride := stride4) (start := 0) (length := limitLen4)
      (authorized := limit_slice_auth) (Nat.le_refl limitLen4)
  · exact sliceRangeShape_skip_child_equiv (origin := originLimit) (token := token)
      (stride := stride4) (start := 0) (length := limitLen4)
      (authorized := limit_slice_auth) (Nat.le_refl limitLen4)

private theorem address_failure_stays_s004 :
    sliceFromPartsShape wrapPtr 1 stride1 = .error "S004" ∧
      sliceFromPartsShapeSkipByteExtent wrapPtr 1 stride1 = .error "S004" := by
  have hbyte : (1 : Nat) ≤ FAT_MAX_EXTENT_BYTES / stride1.bytes := by decide
  have hbad : ¬ (wrapPtr.offset + 1 * stride1.bytes ≤ wrapPtr.extent ∧
      addressSpanFits64 wrapPtr.origin.base (wrapPtr.dataAt + wrapPtr.offset)
        (1 * stride1.bytes)) := by
    intro h
    exact originWrap_span_fails h.2
  constructor
  · unfold sliceFromPartsShape
    rw [ite_eq_left hbyte]
    rw [ite_eq_right hbad]
  · unfold sliceFromPartsShapeSkipByteExtent
    rw [ite_eq_right hbad]

/-- Candidate that drops the parent `SliceGetPtr` upper-bound check: it
constructs the full pointer extent directly and performs the remaining checks.
On a parent length one past `limit / stride`, the source path reports R001
first while the candidate reaches the pointer span check and reports S004. -/
private def sliceRangeShapeSkipParent (source : View) (lo hi : Nat) :
    Except String SliceShape :=
  match source with
  | .slice origin token stride start length _authorized =>
      if lo > hi ∨ hi > length then
        .error "S001"
      else
        let ptr : FatPtr := { origin := origin, token := token, dataAt := start, offset := 0, extent := length * stride.bytes }
        match pointerAdd ptr stride lo with
        | .error e => .error e
        | .ok moved => sliceFromPartsShape moved (hi - lo) stride
  | _ => .error "S001"

private theorem parent_bound_check_must_remain :
    ∃ (source : View) (lo hi : Nat),
      sliceRangeShape source lo hi = .error "R001" ∧
      sliceRangeShapeSkipParent source lo hi ≠ .error "R001" := by
  -- Use the limit-length source extended by one element and a zero-width child.
  let token := tokenStatic
  let origin : Origin :=
    { base := 0, requested := (limitLen4 + 1) * stride4.bytes,
      capacity := (limitLen4 + 1) * stride4.bytes,
      requested_le_capacity := Nat.le_refl _ }
  have hauth : Within { start := 0, extent := (limitLen4 + 1) * stride4.bytes }
      origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    simp only [origin]
    constructor
    · exact Nat.zero_le _
    · exact Nat.le_refl _
  let source : View := .slice origin token stride4 0 (limitLen4 + 1) hauth
  refine ⟨source, 0, 0, ?_, ?_⟩
  · apply sliceRangeShape_r001_parent
    · simp [limitLen4]
    · have hpos : 0 < limitLen4 := by
        unfold limitLen4 stride4
        decide
      have hlt : limitLen4 < limitLen4 + 1 := Nat.lt_succ_self _
      -- the parent length exceeds limit / stride
      show FAT_MAX_EXTENT_BYTES / stride4.bytes < limitLen4 + 1
      unfold limitLen4
      exact Nat.lt_succ_self _
  · intro heq
    -- The candidate reaches pointerAdd, whose extent guard fails with S004.
    have hsource : sliceRangeShapeSkipParent source 0 0 = .error "S004" := by
      dsimp only [source]
      simp only [sliceRangeShapeSkipParent]
      have hnot : ¬ (0 > 0 ∨ 0 > limitLen4 + 1) := by omega
      rw [ite_eq_right hnot]
      have hover : (limitLen4 + 1) * stride4.bytes > FAT_MAX_EXTENT_BYTES := by
        have hdecomp : FAT_MAX_EXTENT_BYTES =
            limitLen4 * stride4.bytes + (FAT_MAX_EXTENT_BYTES % stride4.bytes) := by
          unfold limitLen4
          exact (Nat.div_add_mod FAT_MAX_EXTENT_BYTES stride4.bytes).symm
        have hmod := Nat.mod_lt FAT_MAX_EXTENT_BYTES stride4.positive
        have hsum : limitLen4 * stride4.bytes + (FAT_MAX_EXTENT_BYTES % stride4.bytes) <
            limitLen4 * stride4.bytes + stride4.bytes :=
          Nat.add_lt_add_left hmod _
        have hdist : limitLen4 * stride4.bytes + stride4.bytes =
            (limitLen4 + 1) * stride4.bytes := (Nat.succ_mul limitLen4 stride4.bytes).symm
        omega
      -- pointerAdd checks `p.extent ≤ FAT_MAX_EXTENT_BYTES` and fails S004.
      unfold pointerAdd
      rw [ite_eq_left (by decide : (0 : Nat) ≤ FAT_MAX_EXTENT_BYTES / stride4.bytes)]
      rw [dite_eq_right (by
        intro hgood
        exact Nat.not_le_of_gt hover hgood.2.2.1)]
    rw [heq] at hsource
    simp at hsource


end YianSafety
