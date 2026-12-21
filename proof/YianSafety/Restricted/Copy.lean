module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.ReadContracts

/-!
# Restricted initialization and interval copy

Contracts for `Undef`, `AssumeInit` and one-shot `MemCopy`.  Copy transfer
reuses the field projections, `CopyComponent.Ready`, `CopyPlanLegal` and
`applyCopyComponents` from `YianSafety.Representation.Integrity`.  All
declarations here are private.
-/

namespace YianSafety

/-! ## Undef and AssumeInit -/

/-- Undef produces no value; it cannot be read or supply a credential. -/
private def undefValue : Option Value := none

private theorem undef_no_value : undefValue = none := rfl

private theorem undef_not_readable (state : State) :
    ¬ (match undefValue with
        | none => False
        | some v => ValueSourced state v) := by
  exact fun h => h

private theorem undef_no_credential :
    (match undefValue with
      | some (.pointer _) => True
      | _ => False) = False := rfl

/-- `@assume_init(x)` returns its operand unchanged and performs no write. -/
private def assumeInit (value : Option Value) : Option Value := value

private theorem assume_init_returns_operand (value : Option Value) :
    assumeInit value = value := rfl

private theorem assume_init_slot_no_write {m : SlotMemory} {i : Nat} :
    (markAssumeInit m i).state.storage = m.state.storage ∧
      (markAssumeInit m i).initialized = m.initialized ∧
      (markAssumeInit m i).written = m.written :=
  markAssumeInit_no_write m i

private theorem assume_init_no_source {m : SlotMemory} {i : Nat}
    (hnone : m.state.storage (m.slotAddr i) = none) :
    (markAssumeInit m i).state.storage (m.slotAddr i) = none :=
  assume_init_no_new_source (m := m) (i := i) hnone

private theorem declare_writable_slot_no_write {m : SlotMemory} {i : Nat} :
    (declareWritable m i).state.storage = m.state.storage ∧
      (declareWritable m i).initialized = m.initialized :=
  declareWritable_no_write m i

/-- Arbitrary slot readability across unwritten, declaration, write and a new
round.  Declaration leaves storage unchanged, a positive-width write establishes
a readable sourced cell, and a new round preserves readability. -/
private theorem slot_lifecycle_readability (m : SlotMemory) (i : Nat) :
    (m.state.storage (m.slotAddr i) = none → ¬ m.readable i) ∧
    ((markAssumeInit m i).state.storage (m.slotAddr i) = none →
      ¬ (markAssumeInit m i).readable i) ∧
    ((declareWritable m i).state.storage (m.slotAddr i) = none →
      ¬ (declareWritable m i).readable i) ∧
    ((newRound m).state.storage (m.slotAddr i) = none →
      ¬ (newRound m).readable i) ∧
    ((newRound m).readable i ↔ m.readable i) := by
  refine ⟨missing_cell_not_readable, ?_, ?_, ?_, newRound_readable_iff m i⟩
  · intro hnone
    apply missing_cell_not_readable
    rw [(markAssumeInit_no_write m i).1]
    exact hnone
  · intro hnone
    apply missing_cell_not_readable
    rw [(declareWritable_no_write m i).1]
    exact hnone
  · intro hnone
    apply new_round_missing_not_readable
    rwa [new_round_storage_same m] at hnone

private theorem write_slot_readable {m : SlotMemory} {i : Nat} {v : Value}
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsource : ValueSourced m.state v) :
    (writeSlot m i v).readable i ∧
      ∃ cell, (writeSlot m i v).state.storage (m.slotAddr i) = some cell ∧
        cell.content = v := by
  obtain ⟨cell, hstore, hcontent, _, hread⟩ :=
    writeSlot_establishes_source (m := m) (i := i) (v := v) hcap hwidth hsource
  exact ⟨hread, cell, hstore, hcontent⟩

/-! ## MemCopy range and ordered checks -/

/-- Absolute address of the current position of a view. -/
private def View.absAddress (view : View) : Nat :=
  view.origin.base + view.rootOffset

/-- Byte interval touched by copying `byteCount` bytes at the view's current
absolute address. -/
private def memCopyRange (view : View) (byteCount : Nat) : ByteRange :=
  { start := view.absAddress, extent := byteCount }

/-- A range contained in one region and a range contained in a disjoint region
are disjoint; used to connect source/target origin separation to copy ranges. -/
private theorem memCopyRange_disjoint_of_within_disjoint
    {oldView newView : View} {copyBytes : Nat}
    {oldRegion newRegion : ByteRange}
    (hold : Within (memCopyRange oldView copyBytes) oldRegion)
    (hnew : Within (memCopyRange newView copyBytes) newRegion)
    (hdisj : ByteRange.disjoint oldRegion newRegion) :
    ByteRange.disjoint (memCopyRange oldView copyBytes)
      (memCopyRange newView copyBytes) :=
  byteRange_disjoint_of_within hold hnew hdisj

private inductive CopyFailure where
  | destinationLive
  | sourceLive
  | destinationSpan
  | sourceSpan
  | plan

/-- Ordered checks for a nonempty copy: destination live, source live,
destination span, source span. -/
private def memCopyChecks (state : State) (dest source : View) (byteCount : Nat) :
    Except CopyFailure Unit :=
  if _hdl : live state.locks dest.token then
    if _hsl : live state.locks source.token then
      if _hda : dest.accessOK dest.rootOffset byteCount then
        if _hsa : source.accessOK source.rootOffset byteCount then
          .ok ()
        else
          .error .sourceSpan
      else
        .error .destinationSpan
    else
      .error .sourceLive
  else
    .error .destinationLive

private theorem memCopyChecks_ok_iff {state : State} {dest source : View}
    {byteCount : Nat} :
    memCopyChecks state dest source byteCount = .ok () ↔
      live state.locks dest.token ∧ live state.locks source.token ∧
      dest.accessOK dest.rootOffset byteCount ∧
      source.accessOK source.rootOffset byteCount := by
  unfold memCopyChecks
  by_cases hdl : live state.locks dest.token <;>
    by_cases hsl : live state.locks source.token <;>
    by_cases hda : dest.accessOK dest.rootOffset byteCount <;>
    by_cases hsa : source.accessOK source.rootOffset byteCount <;>
    simp [hdl, hsl, hda, hsa]

private theorem memCopyChecks_error_of_dest_not_live {state : State}
    {dest source : View} {byteCount : Nat}
    (h : ¬ live state.locks dest.token) :
    memCopyChecks state dest source byteCount = .error .destinationLive := by
  simp [memCopyChecks, h]

private theorem memCopyChecks_error_of_source_not_live {state : State}
    {dest source : View} {byteCount : Nat}
    (hl : live state.locks dest.token) (h : ¬ live state.locks source.token) :
    memCopyChecks state dest source byteCount = .error .sourceLive := by
  simp [memCopyChecks, hl, h]

private theorem memCopyChecks_error_of_dest_span {state : State}
    {dest source : View} {byteCount : Nat}
    (hl : live state.locks dest.token) (hsl : live state.locks source.token)
    (h : ¬ dest.accessOK dest.rootOffset byteCount) :
    memCopyChecks state dest source byteCount = .error .destinationSpan := by
  simp [memCopyChecks, hl, hsl, h]

private theorem memCopyChecks_error_of_source_span {state : State}
    {dest source : View} {byteCount : Nat}
    (hl : live state.locks dest.token) (hsl : live state.locks source.token)
    (hda : dest.accessOK dest.rootOffset byteCount)
    (h : ¬ source.accessOK source.rootOffset byteCount) :
    memCopyChecks state dest source byteCount = .error .sourceSpan := by
  simp [memCopyChecks, hl, hsl, hda, h]

/-! ## Copy layout evidence and projection collection -/

/-- One layout field pair resolved against snapshot storage. -/
private structure CopyEntry where
  source : FieldProjection
  target : FieldProjection
  destOwner : ObjectId

private noncomputable def CopyEntry.component? (snapshot : State)
    (sourceBranch targetBranch : Nat) (e : CopyEntry) : Option CopyComponent := by
  classical
  exact match snapshot.storage e.source.address with
  | none => none
  | some cell =>
      if h : ({ source := e.source, target := e.target, destOwner := e.destOwner, cell := cell } : CopyComponent).Ready snapshot sourceBranch targetBranch then
        some { source := e.source, target := e.target, destOwner := e.destOwner, cell := cell }
      else
        none

private theorem entryComponent?_some {snapshot : State} {sourceBranch targetBranch : Nat}
    {e : CopyEntry} {c : CopyComponent}
    (h : e.component? snapshot sourceBranch targetBranch = some c) :
    c.Ready snapshot sourceBranch targetBranch ∧
      snapshot.storage e.source.address = some c.cell ∧
      e.source = c.source ∧ e.target = c.target ∧ e.destOwner = c.destOwner := by
  unfold CopyEntry.component? at h
  classical
  split at h
  · simp at h
  · rename_i cell hstored
    split at h
    · rename_i hready
      simp only [Option.some.injEq] at h
      cases h
      exact ⟨hready, hstored, rfl, rfl, rfl⟩
    · simp at h

private theorem entryComponent?_of_ready {snapshot : State} {sourceBranch targetBranch : Nat}
    {e : CopyEntry} {cell : Cell}
    (hstored : snapshot.storage e.source.address = some cell)
    (hready : ({ source := e.source, target := e.target, destOwner := e.destOwner, cell := cell } : CopyComponent).Ready snapshot sourceBranch targetBranch) :
    e.component? snapshot sourceBranch targetBranch =
      some { source := e.source, target := e.target, destOwner := e.destOwner, cell := cell } := by
  unfold CopyEntry.component?
  classical
  rw [hstored]
  dsimp only
  rw [dite_eq_left hready]

private theorem entryComponent?_none_of_not_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {e : CopyEntry}
    (hnot : ∀ cell, snapshot.storage e.source.address = some cell →
      ¬ ({ source := e.source, target := e.target, destOwner := e.destOwner, cell := cell } : CopyComponent).Ready snapshot sourceBranch targetBranch) :
    e.component? snapshot sourceBranch targetBranch = none := by
  unfold CopyEntry.component?
  classical
  split
  · rfl
  · rename_i cell hstored
    rw [dite_eq_right (hnot cell hstored)]

private noncomputable def collectCopyComponents (snapshot : State) (sourceBranch targetBranch : Nat) :
    List CopyEntry → List CopyComponent
  | [] => []
  | e :: rest =>
      match e.component? snapshot sourceBranch targetBranch with
      | some c => c :: collectCopyComponents snapshot sourceBranch targetBranch rest
      | none => collectCopyComponents snapshot sourceBranch targetBranch rest

private theorem collectCopyComponents_mem {snapshot : State} {sourceBranch targetBranch : Nat}
    {entries : List CopyEntry} {c : CopyComponent} :
    c ∈ collectCopyComponents snapshot sourceBranch targetBranch entries ↔
      ∃ e ∈ entries, e.component? snapshot sourceBranch targetBranch = some c := by
  induction entries with
  | nil => simp [collectCopyComponents]
  | cons e rest ih =>
      simp only [collectCopyComponents]
      split
      · rename_i c0 hget
        simp only [List.mem_cons, ih]
        constructor
        · rintro (rfl | ⟨x, hx, hxget⟩)
          · exact ⟨e, Or.inl rfl, hget⟩
          · exact ⟨x, Or.inr hx, hxget⟩
        · rintro ⟨x, rfl | hx, hxget⟩
          · left
            have hEq := Option.some.inj (hget.symm.trans hxget)
            exact hEq.symm
          · exact Or.inr ⟨x, hx, hxget⟩
      · rename_i hnone
        simp only [List.mem_cons, ih]
        constructor
        · rintro ⟨x, hx, hxget⟩
          exact ⟨x, Or.inr hx, hxget⟩
        · rintro ⟨x, rfl | hx, hxget⟩
          · rw [hnone] at hxget
            simp at hxget
          · exact ⟨x, hx, hxget⟩

private theorem collectCopyComponents_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {entries : List CopyEntry} {c : CopyComponent}
    (h : c ∈ collectCopyComponents snapshot sourceBranch targetBranch entries) :
    c.Ready snapshot sourceBranch targetBranch := by
  rw [collectCopyComponents_mem] at h
  obtain ⟨e, _, hget⟩ := h
  exact (entryComponent?_some hget).1

private theorem collectCopyComponents_nodup {snapshot : State}
    {sourceBranch targetBranch : Nat} {entries : List CopyEntry}
    (hnodup : entries.Nodup) :
    (collectCopyComponents snapshot sourceBranch targetBranch entries).Nodup := by
  induction entries with
  | nil => simp [collectCopyComponents]
  | cons e rest ih =>
      have hnotmem : e ∉ rest := (List.nodup_cons.mp hnodup).1
      have hrest : rest.Nodup := (List.nodup_cons.mp hnodup).2
      simp only [collectCopyComponents]
      split
      · rename_i c hget
        have ih' := ih hrest
        simp only [List.nodup_cons]
        refine ⟨?_, ih'⟩
        intro hmem
        rw [collectCopyComponents_mem] at hmem
        obtain ⟨x, hx, hxget⟩ := hmem
        have he := (entryComponent?_some hget)
        have hxE := (entryComponent?_some hxget)
        have heq : e = x := by
          rcases e with ⟨es, et, eo⟩
          rcases x with ⟨xs, xt, xo⟩
          simp only [CopyEntry.mk.injEq]
          exact ⟨he.2.2.1.trans hxE.2.2.1.symm,
            he.2.2.2.1.trans hxE.2.2.2.1.symm,
            he.2.2.2.2.trans hxE.2.2.2.2.symm⟩
        exact hnotmem (heq ▸ hx)
      · exact ih hrest

private theorem collectCopyComponents_target_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {entries : List CopyEntry} {c : CopyComponent}
    (h : c ∈ collectCopyComponents snapshot sourceBranch targetBranch entries) :
    ∃ e ∈ entries, e.source = c.source ∧ e.target = c.target ∧
      e.destOwner = c.destOwner ∧ snapshot.storage e.source.address = some c.cell := by
  rw [collectCopyComponents_mem] at h
  obtain ⟨e, hmem, hget⟩ := h
  obtain ⟨_, hstored, hsrc, htgt, hown⟩ := entryComponent?_some hget
  exact ⟨e, hmem, hsrc, htgt, hown, hstored⟩

private theorem fieldProjection_range_eq_destInterval (p : FieldProjection) :
    { start := p.address, extent := p.byteCount } = p.range := by
  unfold FieldProjection.address FieldProjection.byteCount FieldProjection.range fieldBytes
  rfl

private theorem destInterval_eq_target_range (c : CopyComponent) :
    c.destInterval = c.target.range := by
  unfold CopyComponent.destInterval
  exact fieldProjection_range_eq_destInterval c.target

private theorem source_interval_eq_range (c : CopyComponent)
    (hwidth : c.cell.content.width = c.source.byteCount) :
    { start := c.source.address, extent := c.cell.content.width } = c.source.range := by
  rw [hwidth]
  exact fieldProjection_range_eq_destInterval c.source

/-- Independently defined qualified copy field under a fixed layout: one of the
layout's source/target projection pairs whose source storage resolves to a
`Ready` component, with matching stride, complete containment in both copy
ranges and the same relative offset.  Binding the predicate to the concrete
layout `layout` keeps qualification from ranging over unrelated layouts that
cannot be restored by this copy. -/
private def QualifiedField (layout : List CopyEntry) (snapshot : State)
    (sourceStart targetStart byteCount : Nat)
    (sourceBranch targetBranch : Nat) (c : CopyComponent) : Prop :=
  ∃ e ∈ layout,
    c.source = e.source ∧ c.target = e.target ∧ c.destOwner = e.destOwner ∧
    c.Ready snapshot sourceBranch targetBranch ∧
    c.source.stride.bytes = c.target.stride.bytes ∧
    Within { start := c.source.address, extent := c.cell.content.width }
      { start := sourceStart, extent := byteCount } ∧
    Within { start := c.target.address, extent := c.target.byteCount }
      { start := targetStart, extent := byteCount } ∧
    c.target.address - targetStart = c.source.address - sourceStart

/-- Layout-coverage observation for a stored source cell: the source cell
exists with positive width and lies completely in the source range.  This does
not require target layout compatibility; an entry with an incompatible target
projection must still cover the source cell but will not collect a component. -/
private def StoredSourceCell (snapshot : State) (sourceStart byteCount : Nat)
    (address : Nat) (cell : Cell) : Prop :=
  snapshot.storage address = some cell ∧
    0 < cell.content.width ∧
    Within { start := address, extent := cell.content.width }
      { start := sourceStart, extent := byteCount }

/-- Caller-supplied layout evidence for a copy between two ranges of the same
byte length.  Entries are bounded by both ranges, start at matching relative
offsets, have stride-compatible source/target projections, disjoint
target/source projections and are nodup.  Every stored source cell must be
covered by a layout entry whose source projection matches that cell; this
prevents an empty list from skipping source fields.  Target compatibility is
not required by coverage: an incompatible entry remains uncollected and the
copy may proceed without restoring any legal typed target cell. -/
private structure CopyLayoutEvidence (snapshot : State) (sourceStart targetStart byteCount : Nat)
    (sourceBranch targetBranch : Nat) where
  entries : List CopyEntry
  entriesNodup : entries.Nodup
  sourceWithin : ∀ e ∈ entries,
    Within e.source.range { start := sourceStart, extent := byteCount }
  targetWithin : ∀ e ∈ entries,
    Within e.target.range { start := targetStart, extent := byteCount }
  relative : ∀ e ∈ entries,
    e.target.address - targetStart = e.source.address - sourceStart
  strideMatch : ∀ e ∈ entries, e.source.stride.bytes = e.target.stride.bytes
  sourceCellCoverage : ∀ address cell,
    StoredSourceCell snapshot sourceStart byteCount address cell →
    ∃ e ∈ entries,
      e.source.address = address ∧
      e.source.byteCount = cell.content.width ∧
      e.source.expected = cell.content.readKind
  targetDisjoint : ∀ a ∈ entries, ∀ b ∈ entries, a ≠ b →
    ByteRange.disjoint a.target.range b.target.range
  sourceDisjoint : ∀ a ∈ entries, ∀ b ∈ entries, a ≠ b →
    ByteRange.disjoint a.source.range b.source.range

private noncomputable def CopyLayoutEvidence.components {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch) :
    List CopyComponent :=
  collectCopyComponents snapshot sourceBranch targetBranch ev.entries

private theorem evidence_components_mem {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} :
    c ∈ ev.components ↔
      ∃ e ∈ ev.entries, e.component? snapshot sourceBranch targetBranch = some c :=
  collectCopyComponents_mem

private theorem evidence_entry_collected {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {e : CopyEntry} {c : CopyComponent} (hmem : e ∈ ev.entries)
    (hget : e.component? snapshot sourceBranch targetBranch = some c) :
    c ∈ ev.components := by
  rw [evidence_components_mem ev]
  exact ⟨e, hmem, hget⟩


private theorem evidence_components_ready {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (h : c ∈ ev.components) :
    c.Ready snapshot sourceBranch targetBranch :=
  collectCopyComponents_ready h

private theorem evidence_components_qualified {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    QualifiedField ev.entries snapshot sourceStart targetStart byteCount sourceBranch targetBranch c := by
  rw [evidence_components_mem ev] at hc
  obtain ⟨e, he, hget⟩ := hc
  obtain ⟨hready, hstored, hsrcEq, htgtEq, hownEq⟩ := entryComponent?_some hget
  refine ⟨e, he, hsrcEq.symm, htgtEq.symm, hownEq.symm, hready, ?_, ?_, ?_, ?_⟩
  · rw [← hsrcEq, ← htgtEq]
    exact ev.strideMatch e he
  · have hsrcRange : e.source.range =
        { start := c.source.address, extent := c.cell.content.width } := by
      rw [hsrcEq]
      exact (source_interval_eq_range c hready.sourceWidth).symm
    have hsw := ev.sourceWithin e he
    rwa [hsrcRange] at hsw
  · have htarget := ev.targetWithin e he
    rw [htgtEq] at htarget
    rw [← fieldProjection_range_eq_destInterval c.target] at htarget
    exact htarget
  · rw [← hsrcEq, ← htgtEq]
    exact ev.relative e he

private theorem qualified_field_ready {layout : List CopyEntry} {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    {c : CopyComponent}
    (hq : QualifiedField layout snapshot sourceStart targetStart byteCount sourceBranch targetBranch c) :
    c.Ready snapshot sourceBranch targetBranch := by
  obtain ⟨_, _, _, _, _, hready, _, _, _, _⟩ := hq
  exact hready

private theorem qualified_field_stored_source {layout : List CopyEntry} {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    {c : CopyComponent}
    (hq : QualifiedField layout snapshot sourceStart targetStart byteCount sourceBranch targetBranch c) :
    snapshot.storage c.source.address = some c.cell :=
  (qualified_field_ready hq).stored

private theorem qualified_field_source_stored {layout : List CopyEntry} {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    {c : CopyComponent}
    (hq : QualifiedField layout snapshot sourceStart targetStart byteCount sourceBranch targetBranch c) :
    StoredSourceCell snapshot sourceStart byteCount c.source.address c.cell := by
  obtain ⟨_, _, _, _, _, hready, _, hsrc, _, _⟩ := hq
  exact ⟨hready.stored, CopyComponent.ready_positive hready, hsrc⟩

private theorem evidence_components_source_stored {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    StoredSourceCell snapshot sourceStart byteCount c.source.address c.cell :=
  qualified_field_source_stored (layout := ev.entries) (evidence_components_qualified ev hc)

private theorem evidence_entries_nonempty_of_stored_cell {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {address : Nat} {cell : Cell}
    (hq : StoredSourceCell snapshot sourceStart byteCount address cell) :
    ev.entries ≠ [] := by
  obtain ⟨e, he, _⟩ := ev.sourceCellCoverage address cell hq
  intro hempty
  rw [hempty] at he
  simp at he

private theorem evidence_components_nodup {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch) :
    ev.components.Nodup :=
  collectCopyComponents_nodup ev.entriesNodup

private theorem evidence_components_dest_disjoint {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {a b : CopyComponent} (ha : a ∈ ev.components) (hb : b ∈ ev.components)
    (hne : a ≠ b) :
    ByteRange.disjoint a.destInterval b.destInterval := by
  rw [evidence_components_mem ev] at ha hb
  obtain ⟨ea, hea, hga⟩ := ha
  obtain ⟨eb, heb, hgb⟩ := hb
  have hneEntry : ea ≠ eb := by
    intro hEq
    apply hne
    rw [hEq] at hga
    rw [hga] at hgb
    exact Option.some.inj hgb
  have hdisj := ev.targetDisjoint ea hea eb heb hneEntry
  have hdestA := (entryComponent?_some hga).2.2.2.1
  have hdestB := (entryComponent?_some hgb).2.2.2.1
  -- destInterval equals target.range
  have haRange : a.destInterval = a.target.range := destInterval_eq_target_range a
  have hbRange : b.destInterval = b.target.range := destInterval_eq_target_range b
  rw [haRange, hbRange]
  obtain ⟨_, _, hsrcA, htgtA, _⟩ := entryComponent?_some hga
  obtain ⟨_, _, _, htgtB, _⟩ := entryComponent?_some hgb
  simpa [htgtA, htgtB] using hdisj

private theorem evidence_components_source_target_within {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.source.address, extent := c.cell.content.width }
        { start := sourceStart, extent := byteCount } ∧
      Within { start := c.target.address, extent := c.target.byteCount }
        { start := targetStart, extent := byteCount } ∧
      c.target.address - targetStart = c.source.address - sourceStart ∧
      snapshot.storage c.source.address = some c.cell := by
  rw [evidence_components_mem ev] at hc
  obtain ⟨e, hmem, hget⟩ := hc
  obtain ⟨hready, hstored, hsrcEq, htgtEq, _⟩ := entryComponent?_some hget
  have hsw := ev.sourceWithin e hmem
  have htw := ev.targetWithin e hmem
  have hrel := ev.relative e hmem
  have hwidth : c.cell.content.width = c.source.byteCount := hready.sourceWidth
  have hdestEq : { start := c.source.address, extent := c.cell.content.width } =
      c.source.range := source_interval_eq_range c hwidth
  have htargetEq : c.target.range =
      { start := c.target.address, extent := c.target.byteCount } :=
    (fieldProjection_range_eq_destInterval c.target).symm
  rw [hsrcEq] at hsw hstored hrel
  rw [htgtEq] at htw hrel
  refine ⟨?_, ?_, ?_, ?_⟩
  · rw [hdestEq]
    exact hsw
  · rw [htargetEq] at htw
    exact htw
  · exact hrel
  · exact hstored

private theorem evidence_components_source_within {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.source.address, extent := c.cell.content.width }
      { start := sourceStart, extent := byteCount } :=
  (evidence_components_source_target_within ev hc).1

private theorem evidence_components_target_within {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.target.address, extent := c.target.byteCount }
      { start := targetStart, extent := byteCount } :=
  (evidence_components_source_target_within ev hc).2.1

private theorem evidence_components_relative {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    c.target.address - targetStart = c.source.address - sourceStart :=
  (evidence_components_source_target_within ev hc).2.2.1

private theorem evidence_components_stored {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    snapshot.storage c.source.address = some c.cell :=
  (evidence_components_source_target_within ev hc).2.2.2

private theorem evidence_plan_legal {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot) :
    CopyPlanLegal snapshot sourceBranch targetBranch ev.components := by
  refine ⟨hinv, hwell, ?_, evidence_components_nodup ev, ?_⟩
  · intro c hc
    exact evidence_components_ready ev hc
  · intro a ha b hb hne
    exact evidence_components_dest_disjoint ev ha hb hne

private theorem span_disjoint_implies_components_disjoint {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hspan : ByteRange.disjoint { start := sourceStart, extent := byteCount }
      { start := targetStart, extent := byteCount }) :
    CopyPlanNoOverlap snapshot sourceBranch targetBranch ev.components := by
  refine ⟨?_, evidence_components_nodup ev, ?_, ?_⟩
  · intro c hc
    exact evidence_components_ready ev hc
  · intro a ha b hb hne
    exact evidence_components_dest_disjoint ev ha hb hne
  · intro c hc d hd
    have hcw := evidence_components_source_within ev hc
    have hdw := evidence_components_target_within ev hd
    have hdw' : Within d.destInterval { start := targetStart, extent := byteCount } := by
      rw [destInterval_eq_target_range d]
      exact hdw
    have hsrc : { start := c.source.address, extent := c.cell.content.width } =
        c.source.range :=
      source_interval_eq_range c (evidence_components_ready ev hc).sourceWidth
    have hcw' : Within { start := c.source.address, extent := c.cell.content.width }
        { start := sourceStart, extent := byteCount } := hcw
    exact byteRange_disjoint_of_within hcw' hdw' hspan

private theorem span_disjoint_implies_source_dest_disjoint {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hspan : ByteRange.disjoint { start := sourceStart, extent := byteCount }
      { start := targetStart, extent := byteCount }) :
    ∀ c ∈ ev.components, ∀ d ∈ ev.components,
      ByteRange.disjoint
        { start := c.source.address, extent := c.cell.content.width }
        d.destInterval := by
  intro c hc d hd
  have hcw := evidence_components_source_within ev hc
  have hdw := evidence_components_target_within ev hd
  have hdw' : Within d.destInterval { start := targetStart, extent := byteCount } := by
    rw [destInterval_eq_target_range d]
    exact hdw
  exact byteRange_disjoint_of_within hcw hdw' hspan

/-! ## Whole-span clear then restore -/

private def clearedCopyBase (snapshot : State) (targetStart byteCount : Nat) : State :=
  { snapshot with storage := clearStorageRange snapshot.storage targetStart byteCount }

private theorem clearedCopyBase_objects (snapshot : State) (targetStart byteCount : Nat) :
    (clearedCopyBase snapshot targetStart byteCount).objects = snapshot.objects := rfl

private theorem clearedCopyBase_inv {snapshot : State} {targetStart byteCount : Nat}
    (hinv : Inv snapshot) :
    Inv (clearedCopyBase snapshot targetStart byteCount) := by
  refine { hinv with storage := ?_ }
  exact storageTyped_clearRange hinv.storage (fun object hmem => hmem) rfl

private theorem clearedCopyBase_storageWellFormed {snapshot : State}
    {targetStart byteCount : Nat} (hwell : StorageWellFormed snapshot) :
    StorageWellFormed (clearedCopyBase snapshot targetStart byteCount) := by
  refine ⟨?_, ?_⟩
  · exact storagePositive_clearRange hwell.1 rfl
  · exact storageCellsDisjoint_clearRange hwell.2 rfl

private def memCopyApply (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) : State :=
  applyCopyComponents (clearedCopyBase snapshot targetStart byteCount) components

private theorem memCopyApply_preserves_inv {snapshot : State} {targetStart byteCount : Nat}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hinv : Inv snapshot)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    Inv (memCopyApply snapshot targetStart byteCount components) := by
  unfold memCopyApply
  exact applyCopyComponents_preserves_inv hinv
    (clearedCopyBase_inv hinv) rfl
    (by intro c hc; exact hready c hc)

private theorem memCopyApply_preserves_storageWellFormed {snapshot : State}
    {targetStart byteCount : Nat} {sourceBranch targetBranch : Nat}
    {components : List CopyComponent}
    (hwell : StorageWellFormed snapshot)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    StorageWellFormed (memCopyApply snapshot targetStart byteCount components) := by
  unfold memCopyApply
  exact applyCopyComponents_preserves_storageWellFormed
    (clearedCopyBase_storageWellFormed hwell)
    (by intro c hc; exact hready c hc)

private theorem memCopyApply_preserves_plan {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot) :
    Inv (memCopyApply snapshot targetStart byteCount ev.components) ∧
      StorageWellFormed (memCopyApply snapshot targetStart byteCount ev.components) := by
  refine ⟨?_, ?_⟩
  · exact memCopyApply_preserves_inv hinv (fun c hc =>
      evidence_components_ready ev hc)
  · exact memCopyApply_preserves_storageWellFormed hwell (fun c hc =>
      evidence_components_ready ev hc)

private theorem memCopyApply_targets {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    (memCopyApply snapshot targetStart byteCount ev.components).storage c.target.address =
      some { owner := c.destOwner, content := c.cell.content } ∧
    snapshot.storage c.source.address = some c.cell ∧
    c.target.address - targetStart = c.source.address - sourceStart ∧
    (∀ view, c.cell.content = .pointer view →
      ({ owner := c.destOwner, content := c.cell.content } : Cell).content = .pointer view ∧
        c.cell.content.width = (Value.pointer view).width ∧
        c.cell.content.readKind = (Value.pointer view).readKind) := by
  have hplan := evidence_plan_legal ev hinv hwell
  have htarget := applyCopyComponents_targets
    (snapshot := snapshot) (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (components := ev.components)
    (fun d hd => evidence_components_ready ev hd)
    hplan.2.2.2.1 hplan.2.2.2.2 (clearedCopyBase snapshot targetStart byteCount) c hc
  refine ⟨htarget, evidence_components_stored ev hc, evidence_components_relative ev hc, ?_⟩
  intro view hview
  exact ⟨by rw [hview], by rw [hview], by rw [hview]⟩

private theorem memCopyApply_qualified_field {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    (memCopyApply snapshot targetStart byteCount ev.components).storage c.target.address =
      some { owner := c.destOwner, content := c.cell.content } :=
  (memCopyApply_targets ev hinv hwell hc).1

private theorem evidence_entries_covered_source_cells {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch) :
    ∀ {address : Nat} {cell : Cell},
      StoredSourceCell snapshot sourceStart byteCount address cell →
      ∃ e ∈ ev.entries,
        e.source.address = address ∧
        e.source.byteCount = cell.content.width ∧
        e.source.expected = cell.content.readKind :=
  fun hq => ev.sourceCellCoverage _ _ hq

private theorem clearedCopyBase_outside {snapshot : State}
    {targetStart targetBytes addr : Nat} {cell : Cell}
    (hpos : 0 < cell.content.width)
    (hstored : snapshot.storage addr = some cell)
    (hdisj : ByteRange.disjoint ⟨addr, cell.content.width⟩
      { start := targetStart, extent := targetBytes }) :
    (clearedCopyBase snapshot targetStart targetBytes).storage addr = some cell := by
  have hout : ¬ (targetStart ≤ addr ∧ addr < targetStart + targetBytes) := by
    intro hinside
    simp only [ByteRange.disjoint, ByteRange.stop] at hdisj
    rcases hdisj with hz | hz | hle | hle <;> omega
  unfold clearedCopyBase
  exact clearStorageRange_outside_some_disjoint hout hstored hdisj

private theorem memCopyApply_outside_disjoint {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hwell : StorageWellFormed snapshot)
    {addr : Nat} {cell : Cell}
    (hstored : snapshot.storage addr = some cell)
    (hdisj : ByteRange.disjoint ⟨addr, cell.content.width⟩
      { start := targetStart, extent := byteCount }) :
    (memCopyApply snapshot targetStart byteCount ev.components).storage addr = some cell := by
  have hpos : 0 < cell.content.width := hwell.1 addr cell hstored
  have hbase := clearedCopyBase_outside hpos hstored hdisj
  have hnot : ∀ c ∈ ev.components, addr ≠ c.target.address := by
    intro c hc
    have hcReady := evidence_components_ready ev hc
    have hwidthC : c.cell.content.width = c.target.byteCount :=
      CopyComponent.ready_width hcReady
    have hdestPos : 0 < c.target.byteCount := by
      rw [← hwidthC]
      exact CopyComponent.ready_positive hcReady
    have hcw := evidence_components_target_within ev hc
    have hdisjC : ByteRange.disjoint ⟨addr, cell.content.width⟩
        { start := c.target.address, extent := c.target.byteCount } :=
      byteRange_disjoint_of_within (within_refl ⟨addr, cell.content.width⟩) hcw hdisj
    exact ne_of_disjoint_positive hpos hdestPos hdisjC
  have hdisjC : ∀ c ∈ ev.components,
      ByteRange.disjoint ⟨addr, cell.content.width⟩
        ⟨c.target.address, c.cell.content.width⟩ := by
    intro c hc
    have hcReady := evidence_components_ready ev hc
    have hwidthC : c.cell.content.width = c.target.byteCount :=
      CopyComponent.ready_width hcReady
    have hcw := evidence_components_target_within ev hc
    rw [hwidthC]
    exact byteRange_disjoint_of_within (within_refl ⟨addr, cell.content.width⟩) hcw hdisj
  have hres := applyCopyComponents_preserves_some
    (snapshot := snapshot) (sourceBranch := sourceBranch) (targetBranch := targetBranch)
    (components := ev.components)
    (state := clearedCopyBase snapshot targetStart byteCount)
    (addr := addr) (cell := cell)
    (fun c hc => evidence_components_ready ev hc)
    hnot
    hbase
    hdisjC
  unfold memCopyApply
  exact hres


/-! ## One-shot MemCopy execution -/

private inductive MemCopyResult where
  | skipped
  | stopped (failure : CopyFailure)
  | copied (state : State)

/-- Copy request: skipped paths carry no layout; a real nonempty copy must carry
complete layout evidence for the actual source/destination ranges. -/
private inductive MemCopyPlan (snapshot : State) (dest source : View) (byteCount : Nat)
    (sourceBranch targetBranch : Nat) where
  | skipped
  | withLayout (ev : CopyLayoutEvidence snapshot source.absAddress dest.absAddress byteCount
      sourceBranch targetBranch)

private noncomputable def memCopyRun (snapshot : State) (dest source : View)
    (byteCount : Nat) (zstSkip : Bool) (sourceBranch targetBranch : Nat)
    (plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch) :
    MemCopyResult :=
  if zstSkip then .skipped
  else if byteCount = 0 then .skipped
  else
    match memCopyChecks snapshot dest source byteCount with
    | .error failure => .stopped failure
    | .ok () =>
        match plan with
        | .skipped => .stopped .plan
        | .withLayout ev =>
            .copied (memCopyApply snapshot dest.absAddress byteCount ev.components)

private theorem memCopyRun_zst_skipped {snapshot : State} {dest source : View}
    {byteCount sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch} :
    memCopyRun snapshot dest source byteCount true sourceBranch targetBranch plan =
      .skipped := by
  simp [memCopyRun]

private theorem memCopyRun_zero_bytes_skipped {snapshot : State} {dest source : View}
    {zstSkip : Bool} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source 0 sourceBranch targetBranch} :
    memCopyRun snapshot dest source 0 zstSkip sourceBranch targetBranch plan =
      .skipped := by
  unfold memCopyRun
  by_cases hz : zstSkip = true <;> simp [hz]

private theorem memCopyRun_zero_bytes_no_effect {snapshot : State} {dest source : View}
    {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source 0 sourceBranch targetBranch} :
    memCopyRun snapshot dest source 0 false sourceBranch targetBranch plan = .skipped ∧
      applyCopyComponents snapshot [] = snapshot := by
  refine ⟨?_, copy_zero_length_no_effect snapshot⟩
  unfold memCopyRun
  simp

private theorem memCopyRun_copied_of_checks {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {ev : CopyLayoutEvidence snapshot source.absAddress dest.absAddress byteCount
      sourceBranch targetBranch}
    (hpos : byteCount ≠ 0)
    (hdl : live snapshot.locks dest.token)
    (hsl : live snapshot.locks source.token)
    (hda : dest.accessOK dest.rootOffset byteCount)
    (hsa : source.accessOK source.rootOffset byteCount) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch
        (.withLayout ev) =
      .copied (memCopyApply snapshot dest.absAddress byteCount ev.components) := by
  have hchk : memCopyChecks snapshot dest source byteCount = .ok () :=
    memCopyChecks_ok_iff.2 ⟨hdl, hsl, hda, hsa⟩
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hchk]

private theorem memCopyRun_plan_skipped {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    (hpos : byteCount ≠ 0)
    (hchk : memCopyChecks snapshot dest source byteCount = .ok ()) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch
        .skipped = .stopped .plan := by
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hchk]

private theorem memCopyRun_destinationLive_stops {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    (hpos : byteCount ≠ 0) (h : ¬ live snapshot.locks dest.token) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .stopped .destinationLive := by
  have hc := memCopyChecks_error_of_dest_not_live (dest := dest) (source := source) (byteCount := byteCount) h
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hc]

private theorem memCopyRun_sourceLive_stops {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    (hpos : byteCount ≠ 0) (hdl : live snapshot.locks dest.token)
    (h : ¬ live snapshot.locks source.token) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .stopped .sourceLive := by
  have hc := memCopyChecks_error_of_source_not_live (dest := dest) (source := source) (byteCount := byteCount) hdl h
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hc]

private theorem memCopyRun_destinationSpan_stops {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    (hpos : byteCount ≠ 0) (hdl : live snapshot.locks dest.token)
    (hsl : live snapshot.locks source.token)
    (h : ¬ dest.accessOK dest.rootOffset byteCount) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .stopped .destinationSpan := by
  have hc := memCopyChecks_error_of_dest_span (dest := dest) (source := source) (byteCount := byteCount) hdl hsl h
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hc]

private theorem memCopyRun_sourceSpan_stops {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    (hpos : byteCount ≠ 0) (hdl : live snapshot.locks dest.token)
    (hsl : live snapshot.locks source.token)
    (hda : dest.accessOK dest.rootOffset byteCount)
    (h : ¬ source.accessOK source.rootOffset byteCount) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .stopped .sourceSpan := by
  have hc := memCopyChecks_error_of_source_span
    (dest := dest) (source := source) (byteCount := byteCount) hdl hsl hda h
  unfold memCopyRun
  simp only [Bool.false_eq_true, ite_false]
  rw [ite_eq_right hpos]
  rw [hc]

private theorem memCopyRun_copied_implies_checks {snapshot : State} {dest source : View}
    {byteCount : Nat} {zstSkip : Bool} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    {post : State}
    (h : memCopyRun snapshot dest source byteCount zstSkip sourceBranch targetBranch plan =
      .copied post) :
    zstSkip = false ∧ byteCount ≠ 0 ∧
      ∃ (ev : CopyLayoutEvidence snapshot source.absAddress dest.absAddress byteCount
          sourceBranch targetBranch),
        plan = .withLayout ev ∧
        live snapshot.locks dest.token ∧ live snapshot.locks source.token ∧
        dest.accessOK dest.rootOffset byteCount ∧
        source.accessOK source.rootOffset byteCount ∧
        post = memCopyApply snapshot dest.absAddress byteCount ev.components := by
  unfold memCopyRun at h
  by_cases hz : zstSkip = true
  · simp [hz] at h
  · have hzf : zstSkip = false := by cases zstSkip <;> simp_all
    by_cases hb : byteCount = 0
    · simp [hzf, hb] at h
    · simp only [hzf, Bool.false_eq_true, hb, ite_false] at h
      cases hc : memCopyChecks snapshot dest source byteCount with
      | error failure =>
          rw [hc] at h
          simp at h
      | ok u =>
          rw [hc] at h
          cases plan with
          | skipped => simp at h
          | withLayout ev =>
              cases h
              have hchk := memCopyChecks_ok_iff.1 hc
              exact ⟨hzf, hb, ev, rfl, hchk.1, hchk.2.1,
                hchk.2.2.1, hchk.2.2.2, rfl⟩

private theorem evidence_components_complete_bijection {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch) :
    (∀ c, c ∈ ev.components ↔
      QualifiedField ev.entries snapshot sourceStart targetStart byteCount
        sourceBranch targetBranch c) ∧
    (∀ c ∈ ev.components, ∃ e ∈ ev.entries,
      e.component? snapshot sourceBranch targetBranch = some c ∧
      QualifiedField ev.entries snapshot sourceStart targetStart byteCount
        sourceBranch targetBranch c) ∧
    (∀ e ∈ ev.entries, ∀ c, e.component? snapshot sourceBranch targetBranch = some c →
      c ∈ ev.components ∧
      QualifiedField ev.entries snapshot sourceStart targetStart byteCount
        sourceBranch targetBranch c) ∧
    (∀ {address : Nat} {cell : Cell},
      StoredSourceCell snapshot sourceStart byteCount address cell →
      ∃ e ∈ ev.entries,
        e.source.address = address ∧
        e.source.byteCount = cell.content.width ∧
        e.source.expected = cell.content.readKind) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro c
    constructor
    · intro hc
      exact evidence_components_qualified ev hc
    · intro hq
      obtain ⟨e, hmem, hsrc, htgt, hown, hready, _, _, _, _⟩ := hq
      have hstored : snapshot.storage e.source.address = some c.cell := by
        rw [← hsrc]
        exact hready.stored
      have heq : ({ source := e.source, target := e.target, destOwner := e.destOwner, cell := c.cell } : CopyComponent) = c := by
        cases c with
        | mk source target destOwner cell =>
            simp [hsrc.symm, htgt.symm, hown.symm]
      have hget : e.component? snapshot sourceBranch targetBranch = some c := by
        rw [← heq]
        exact entryComponent?_of_ready (snapshot := snapshot)
          (sourceBranch := sourceBranch) (targetBranch := targetBranch)
          (e := e) (cell := c.cell) hstored (by simpa [heq] using hready)
      exact evidence_entry_collected ev hmem hget
  · intro c hc
    have hcm := hc
    rw [evidence_components_mem ev] at hc
    obtain ⟨e, hmem, hget⟩ := hc
    exact ⟨e, hmem, hget, evidence_components_qualified ev hcm⟩
  · intro e hmem c hget
    have hmemC := evidence_entry_collected ev hmem hget
    exact ⟨hmemC, evidence_components_qualified ev hmemC⟩
  · intro address cell hq
    exact ev.sourceCellCoverage address cell hq


private theorem memCopyRun_copied_qualified_bijection {snapshot : State}
    {dest source : View} {byteCount sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    {post : State}
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    (h : memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .copied post) :
    ∃ ev : CopyLayoutEvidence snapshot source.absAddress dest.absAddress byteCount
        sourceBranch targetBranch,
      plan = .withLayout ev ∧
      post = memCopyApply snapshot dest.absAddress byteCount ev.components ∧
      (∀ c, c ∈ ev.components ↔
        QualifiedField ev.entries snapshot source.absAddress dest.absAddress byteCount
          sourceBranch targetBranch c) ∧
      (∀ {address : Nat} {cell : Cell},
        StoredSourceCell snapshot source.absAddress byteCount address cell →
        ∃ e ∈ ev.entries,
          e.source.address = address ∧
          e.source.byteCount = cell.content.width ∧
          e.source.expected = cell.content.readKind) ∧
      (∀ c ∈ ev.components, post.storage c.target.address =
        some { owner := c.destOwner, content := c.cell.content }) := by
  obtain ⟨_, _, ev, hplan, _, _, _, _, hpost⟩ :=
    memCopyRun_copied_implies_checks h
  have hbij := evidence_components_complete_bijection ev
  refine ⟨ev, hplan, hpost, hbij.1, ?_, ?_⟩
  · intro address cell hq
    exact ev.sourceCellCoverage address cell hq
  · intro c hc
    have hstore := memCopyApply_qualified_field ev hinv hwell hc
    rw [← hpost] at hstore
    exact hstore

private theorem memCopyRun_rejected_no_copied {snapshot : State} {dest source : View}
    {byteCount : Nat} {sourceBranch targetBranch : Nat}
    {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
    {failure : CopyFailure} {post : State}
    (h : memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .stopped failure) :
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan ≠
      .copied post := by
  rw [h]
  simp

/-! ## Copy constraints: old cells, holes and layout mismatches -/

private theorem memCopyApply_target_none {snapshot : State} {targetStart byteCount : Nat}
    {components : List CopyComponent} {address : Nat}
    (hinside : targetStart ≤ address ∧ address < targetStart + byteCount)
    (hnot : ∀ c ∈ components, address ≠ c.target.address) :
    (memCopyApply snapshot targetStart byteCount components).storage address = none := by
  have hbase : (clearedCopyBase snapshot targetStart byteCount).storage address = none := by
    unfold clearedCopyBase
    exact clearStorageRange_inside hinside
  unfold memCopyApply
  exact applyCopyComponents_preserves_none hbase hnot

private theorem memCopyApply_hole_not_readable {snapshot : State} {sourceStart targetStart byteCount : Nat}
    {sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {address : Nat}
    (hinside : targetStart ≤ address ∧ address < targetStart + byteCount)
    (hnot : ∀ c ∈ ev.components, address ≠ c.target.address)
    {view : View} {offset viewBytes : Nat} {expected : ReadKind}
    (haddr : view.origin.base + offset = address) :
    ¬ ∃ post effect,
      Step (memCopyApply snapshot targetStart byteCount ev.components)
        (.read view offset viewBytes expected) (.ok post effect) := by
  intro hex
  rcases hex with ⟨post, effect, hstep⟩
  have hnone := memCopyApply_target_none (snapshot := snapshot) hinside hnot
  cases hstep with
  | read_ok _ _ hcell _ _ _ =>
      rw [haddr] at hcell
      rw [hnone] at hcell
      cases hcell

private theorem memCopyApply_overlapping_cell_removed {snapshot : State}
    {targetStart targetBytes : Nat} {components : List CopyComponent}
    {addr : Nat} {old : Cell}
    (hstored : snapshot.storage addr = some old)
    (hoverlap : ¬ ByteRange.disjoint ⟨addr, old.content.width⟩
      { start := targetStart, extent := targetBytes })
    (hnot : ∀ c ∈ components, addr ≠ c.target.address) :
    (memCopyApply snapshot targetStart targetBytes components).storage addr = none := by
  have hcleared : (clearedCopyBase snapshot targetStart targetBytes).storage addr = none := by
    by_cases hinside : targetStart ≤ addr ∧ addr < targetStart + targetBytes
    · unfold clearedCopyBase
      exact clearStorageRange_inside hinside
    · unfold clearedCopyBase
      exact clearStorageRange_outside_some_overlap hinside hstored hoverlap
  unfold memCopyApply
  exact applyCopyComponents_preserves_none hcleared hnot

private theorem evidence_component_ready_facts {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    c.source.Active sourceBranch ∧ c.target.Active targetBranch ∧
      c.source.Aligned ∧ c.target.Aligned ∧
      c.source.Compatible c.target ∧
      c.cell.content.readKind = c.source.expected ∧
      c.cell.content.width = c.source.byteCount ∧
      c.source.TargetObject snapshot c.cell.owner ∧
      c.target.TargetObject snapshot c.destOwner := by
  have hr := evidence_components_ready ev hc
  exact ⟨hr.sourceActive, hr.targetActive, hr.sourceAligned, hr.targetAligned,
    hr.compatible, hr.sourceKind, hr.sourceWidth, hr.sourceTarget, hr.targetObject⟩

private theorem evidence_inactive_branch_entry_absent {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    {ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch}
    {e : CopyEntry} (_hmem : e ∈ ev.entries)
    (hne : e.source.branch ≠ sourceBranch ∨ e.target.branch ≠ targetBranch) :
    e.component? snapshot sourceBranch targetBranch = none := by
  apply entryComponent?_none_of_not_ready
  intro cell hstored hready
  exact inactive_branch_component_not_ready hne hready

private theorem evidence_noncompatible_entry_absent {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    {ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch}
    {e : CopyEntry} (_hmem : e ∈ ev.entries)
    (hbad : ¬ e.source.Compatible e.target) :
    e.component? snapshot sourceBranch targetBranch = none := by
  apply entryComponent?_none_of_not_ready
  intro cell hstored hready
  exact hbad hready.compatible

private theorem evidence_components_empty_iff {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch) :
    ev.components = [] ↔
      ∀ e ∈ ev.entries, e.component? snapshot sourceBranch targetBranch = none := by
  constructor
  · intro hempty e hmem
    cases hget : e.component? snapshot sourceBranch targetBranch with
    | none => rfl
    | some c =>
        have hmemC : c ∈ ev.components := by
          rw [evidence_components_mem ev]
          exact ⟨e, hmem, hget⟩
        rw [hempty] at hmemC
        simp at hmemC
  · intro hall
    by_cases hnil : ev.components = []
    · exact hnil
    · exfalso
      cases hcomp : ev.components with
      | nil => exact hnil hcomp
      | cons c rest =>
          have hc : c ∈ ev.components := by simp [hcomp]
          rw [evidence_components_mem ev] at hc
          obtain ⟨e, hmem, hget⟩ := hc
          rw [hall e hmem] at hget
          simp at hget

private theorem evidence_oversized_source_cell_not_collected {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {addr : Nat} {cell : Cell}
    (hstored : snapshot.storage addr = some cell)
    (haddr : addr = sourceStart)
    (hover : byteCount < cell.content.width) :
    ∀ c ∈ ev.components, c.source.address ≠ addr := by
  intro c hc hEq
  have hsw := evidence_components_source_within ev hc
  have hstoredC := evidence_components_stored ev hc
  rw [hEq] at hstoredC hsw
  rw [haddr] at hsw
  have hcellEq : cell = c.cell := Option.some.inj (hstored.symm.trans hstoredC)
  rw [hcellEq] at hover
  have hstop : sourceStart + c.cell.content.width ≤ sourceStart + byteCount := by
    simpa [Within, ByteRange.stop] using hsw.2
  omega

private theorem memCopyApply_pointer_payload_unchanged {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    {c : CopyComponent} (hc : c ∈ ev.components) {view : View}
    (hptr : c.cell.content = .pointer view) :
    (memCopyApply snapshot targetStart byteCount ev.components).storage c.target.address =
        some { owner := c.destOwner, content := .pointer view } ∧
      c.cell.content = .pointer view ∧
      snapshot.storage c.source.address = some c.cell := by
  have htargets := memCopyApply_targets ev hinv hwell hc
  have h := htargets.1
  rw [hptr] at h
  exact ⟨h, hptr, htargets.2.1⟩

private theorem disjoint_same_start_positive {a w1 w2 : Nat}
    (h1 : 0 < w1) (h2 : 0 < w2) :
    ¬ ByteRange.disjoint ⟨a, w1⟩ ⟨a, w2⟩ := by
  unfold ByteRange.disjoint ByteRange.stop
  simp only
  omega

private theorem evidence_components_unique_source {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c d : CopyComponent} (hc : c ∈ ev.components) (hd : d ∈ ev.components)
    (haddr : c.source.address = d.source.address) : c = d := by
  rw [evidence_components_mem ev] at hc hd
  obtain ⟨ec, hec, hgc⟩ := hc
  obtain ⟨ed, hed, hgd⟩ := hd
  by_cases heq : ec = ed
  · subst ed
    rw [hgc] at hgd
    exact Option.some.inj hgd
  · exfalso
    have hdisj := ev.sourceDisjoint ec hec ed hed heq
    have hcSrc := (entryComponent?_some hgc).2.2.1
    have hdSrc := (entryComponent?_some hgd).2.2.1
    have hcReady := (entryComponent?_some hgc).1
    have hdReady := (entryComponent?_some hgd).1
    have hdisj' : ByteRange.disjoint
        { start := c.source.address, extent := c.source.byteCount }
        { start := d.source.address, extent := d.source.byteCount } := by
      have h1 : ByteRange.disjoint c.source.range d.source.range := by
        simpa [hcSrc, hdSrc] using hdisj
      simpa [fieldProjection_range_eq_destInterval c.source,
        fieldProjection_range_eq_destInterval d.source] using h1
    have hposC : 0 < c.source.byteCount := by
      rw [← hcReady.sourceWidth]
      exact CopyComponent.ready_positive hcReady
    have hposD : 0 < d.source.byteCount := by
      rw [← hdReady.sourceWidth]
      exact CopyComponent.ready_positive hdReady
    rw [haddr] at hdisj'
    exact disjoint_same_start_positive hposC hposD hdisj'

private def copyDemoOrigin (requested : Nat) : Origin :=
  { base := 0, requested := requested, capacity := requested,
    requested_le_capacity := Nat.le_refl requested }

private theorem copyDemoAuth (requested : Nat) :
    Within { start := 0, extent := requested } (copyDemoOrigin requested).userRange := by
  simp [Within, ByteRange.stop, Origin.userRange, copyDemoOrigin]

private theorem copyDemoFields0 (extent : Nat) (h : extent ≤ FAT_MAX_EXTENT_BYTES) :
    fullPointerFieldsFit32 0 extent :=
  ⟨Nat.zero_le _, h⟩

private theorem copyDemoFields1 (extent : Nat) (h : extent ≤ FAT_MAX_EXTENT_BYTES) :
    fullPointerFieldsFit32 1 extent :=
  ⟨by unfold fitsOffset32 FAT_MAX_EXTENT_BYTES; decide, h⟩

private theorem overlap_witness_guards_pass_but_ranges_overlap :
    ∃ (state : State) (dest src : View) (byteCount : Nat),
      0 < byteCount ∧
      live state.locks dest.token ∧ live state.locks src.token ∧
      dest.accessOK dest.rootOffset byteCount ∧
      src.accessOK src.rootOffset byteCount ∧
      ¬ ByteRange.disjoint (memCopyRange dest byteCount) (memCopyRange src byteCount) := by
  let origin := copyDemoOrigin 3
  let token : Token := .static .literal firstKey
  have h3 : (3 : Nat) ≤ FAT_MAX_EXTENT_BYTES := by
    unfold FAT_MAX_EXTENT_BYTES; decide
  let fields0 : fullPointerFieldsFit32 0 3 := copyDemoFields0 3 h3
  let fields1 : fullPointerFieldsFit32 1 3 := copyDemoFields1 3 h3
  let dest : View := .pointer origin token 0 0 3 fields0 (copyDemoAuth 3)
  let src : View := .pointer origin token 0 1 3 fields1 (copyDemoAuth 3)
  have haddr0 : addressSpanFits64 origin.base 0 2 := by
    unfold addressSpanFits64 addressFits64 U64_LIMIT origin copyDemoOrigin
    decide
  have haddr1 : addressSpanFits64 origin.base 1 2 := by
    unfold addressSpanFits64 addressFits64 U64_LIMIT origin copyDemoOrigin
    decide
  have haccessDest : dest.accessOK dest.rootOffset 2 := by
    unfold dest View.rootOffset
    unfold View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    exact haddr0
  have haccessSrc : src.accessOK src.rootOffset 2 := by
    unfold src View.rootOffset
    unfold View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    exact haddr1
  refine ⟨initialState, dest, src, 2, by decide, ?_, ?_, haccessDest, haccessSrc, ?_⟩
  · change live initialLocks (.static .literal firstKey)
    rfl
  · change live initialLocks (.static .literal firstKey)
    rfl
  · simp [memCopyRange, View.absAddress, View.rootOffset, View.origin, dest, src, origin, copyDemoOrigin,
      ByteRange.disjoint, ByteRange.stop] <;> omega

private theorem adjacent_same_object_ranges_disjoint :
    ∃ (state : State) (dest src : View) (byteCount : Nat),
      0 < byteCount ∧
      live state.locks dest.token ∧ live state.locks src.token ∧
      dest.accessOK dest.rootOffset byteCount ∧
      src.accessOK src.rootOffset byteCount ∧
      ByteRange.disjoint (memCopyRange dest byteCount) (memCopyRange src byteCount) := by
  let origin := copyDemoOrigin 2
  let token : Token := .static .literal firstKey
  have h2 : (2 : Nat) ≤ FAT_MAX_EXTENT_BYTES := by
    unfold FAT_MAX_EXTENT_BYTES; decide
  let fields0 : fullPointerFieldsFit32 0 2 := copyDemoFields0 2 h2
  let fields1 : fullPointerFieldsFit32 1 2 := copyDemoFields1 2 h2
  let dest : View := .pointer origin token 0 0 2 fields0 (copyDemoAuth 2)
  let src : View := .pointer origin token 0 1 2 fields1 (copyDemoAuth 2)
  have haddr0 : addressSpanFits64 origin.base 0 1 := by
    unfold addressSpanFits64 addressFits64 U64_LIMIT origin copyDemoOrigin
    decide
  have haddr1 : addressSpanFits64 origin.base 1 1 := by
    unfold addressSpanFits64 addressFits64 U64_LIMIT origin copyDemoOrigin
    decide
  have haccessDest : dest.accessOK dest.rootOffset 1 := by
    unfold dest View.rootOffset
    unfold View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    exact haddr0
  have haccessSrc : src.accessOK src.rootOffset 1 := by
    unfold src View.rootOffset
    unfold View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    exact haddr1
  refine ⟨initialState, dest, src, 1, by decide, ?_, ?_, haccessDest, haccessSrc, ?_⟩
  · change live initialLocks (.static .literal firstKey)
    rfl
  · change live initialLocks (.static .literal firstKey)
    rfl
  · simp [memCopyRange, View.absAddress, View.rootOffset, View.origin, dest, src, origin, copyDemoOrigin,
      ByteRange.disjoint, ByteRange.stop] <;> omega

private theorem component_disjoint_not_whole_span_disjoint :
    ∃ (source target : FieldProjection) (sourceStart targetStart byteCount : Nat),
      ByteRange.disjoint
          { start := source.address, extent := source.byteCount }
          { start := target.address, extent := target.byteCount } ∧
        ¬ ByteRange.disjoint { start := sourceStart, extent := byteCount }
          { start := targetStart, extent := byteCount } := by
  let stride : Stride := ⟨1, by decide, by decide⟩
  let layout : FieldLayout := { base := stride, fieldOffset := 0, field := stride, fits := by decide }
  let source : FieldProjection :=
    { base := 0, stride := stride, layout := layout, baseOffset := 0, index := 2,
      expected := .scalar, branch := 0, alignment := 0 }
  let target : FieldProjection :=
    { base := 1, stride := stride, layout := layout, baseOffset := 0, index := 2,
      expected := .scalar, branch := 0, alignment := 0 }
  refine ⟨source, target, 0, 1, 3, ?_, ?_⟩
  · simp [FieldProjection.address, FieldProjection.byteCount,
      fieldBytes, source, target, layout, stride, ByteRange.disjoint, ByteRange.stop]
  · unfold ByteRange.disjoint ByteRange.stop
    simp only
    omega


/-- Nonempty legal transfer witness: two disjoint ranges in the same object
(`[base, base+1)` to `[base+1, base+2)`), a reachable snapshot with one stored
cell, a nonempty layout plan, and an actual successful `memCopyRun`. -/
private theorem memCopy_nonempty_layout_witness :
    ∃ (snapshot : State) (dest src : View) (byteCount sourceBranch targetBranch : Nat)
      (ev : CopyLayoutEvidence snapshot src.absAddress dest.absAddress byteCount
        sourceBranch targetBranch)
      (plan : MemCopyPlan snapshot dest src byteCount sourceBranch targetBranch)
      (post : State) (c : CopyComponent),
      Inv snapshot ∧ StorageWellFormed snapshot ∧
      ByteRange.disjoint (memCopyRange dest byteCount) (memCopyRange src byteCount) ∧
      plan = .withLayout ev ∧
      memCopyRun snapshot dest src byteCount false sourceBranch targetBranch plan =
        .copied post ∧
      c ∈ ev.components ∧ ev.components ≠ [] ∧
      (∃ cell, post.storage c.target.address = some cell ∧
        cell.owner = c.destOwner ∧ cell.content = c.cell.content) := by
  rcases witness_allocated_setup with
    ⟨pre, _allocStep, _htrace, hreach, hval, _hheap, _hlocks, hlivePre, _haccess⟩
  have hinvPre := reachable_inv hreach
  have havail : pointerAvailable pre witnessView :=
    Or.inl (List.mem_of_getElem? (by simpa using hval))
  have haccess1 : accessOK pre witnessView 0 1 := by
    rcases _haccess with ⟨hlive0, ha⟩
    refine ⟨hlive0, ?_⟩
    unfold View.accessOK at ha ⊢
    rcases ha with ⟨heq, hb⟩
    rcases hb with ⟨h1, h2, h3⟩
    refine ⟨heq, ?_⟩
    refine ⟨h1, ?_, ?_⟩
    · omega
    · rcases h3 with ⟨ha1, ha2⟩
      refine ⟨ha1, ?_⟩
      unfold addressFits64 at ha2 ⊢
      omega
  let unitStride : Stride := ⟨1, by decide, by decide⟩
  let byteLayout : FieldLayout :=
    { base := unitStride, fieldOffset := 0, field := unitStride,
      fits := by decide }
  let owner : ObjectId := { origin := witnessOrigin, token := .heap witnessToken }
  let value : Value := .scalar 1 8
  let writtenCell : Cell := { owner := owner, content := value }
  let snap : State :=
    { pre with storage := setStorageAt pre.storage (witnessView.origin.base + 0) writtenCell }
  have hwrite : Step pre (.write witnessView 0 1 value)
      (.ok snap (.write witnessView 0 1 value)) := by
    apply Step.write_ok (value := value) (view := witnessView)
      (offset := 0) (byteCount := 1)
    · exact havail
    · trivial
    · rfl
    · decide
    · exact haccess1
  have hreachSnap : Reachable snap := Reachable.ok hreach hwrite
  have hinvSnap : Inv snap := write_preserves_inv hinvPre hwrite
  have hwellSnap : StorageWellFormed snap := reachable_storageWellFormed hreachSnap
  have hid : witnessView.identity = owner := by
    simp [View.identity, witnessView, initialHeapView, initialView, owner,
      View.origin, View.token]
  have hstored : snap.storage (witnessOrigin.base + 0) = some writtenCell := by
    have h := write_stores_cell hwrite
    have hbase : witnessView.origin.base = witnessOrigin.base := rfl
    simpa [snap, writtenCell, owner, value, hbase, hid] using h
  have hstoredSrc : snap.storage witnessOrigin.base = some writtenCell := by
    simpa using hstored
  have hliveSnap : live snap.locks witnessView.token := by
    simpa [snap] using hlivePre
  -- Destination view starts at the adjacent, disjoint range [base+1, base+2).
  let destFields : fullPointerFieldsFit32 0 23 := by
    refine ⟨Nat.zero_le _, ?_⟩
    unfold fitsExtent32 FAT_MAX_EXTENT_BYTES
    decide
  let destAuth : Within { start := 1, extent := 23 } witnessOrigin.userRange := by
    simp [Within, ByteRange.stop, Origin.userRange, witnessOrigin]
  let dest : View :=
    .pointer witnessOrigin (.heap witnessToken) 1 0 23 destFields destAuth
  have hdestAccess : dest.accessOK dest.rootOffset 1 := by
    unfold dest View.rootOffset View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    simp [witnessOrigin]
  have hsrcAccess : witnessView.accessOK witnessView.rootOffset 1 := by
    unfold witnessView initialHeapView initialView View.rootOffset View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    simp [witnessOrigin]
  have hsrcAbs : witnessView.absAddress = witnessOrigin.base := rfl
  have hdestAbs : dest.absAddress = witnessOrigin.base + 1 := by
    simp [View.absAddress, View.rootOffset, View.origin, dest, witnessOrigin]
  let srcProj : FieldProjection :=
    { base := witnessOrigin.base, stride := unitStride, layout := byteLayout,
      baseOffset := 0, index := 0, expected := .scalar, branch := 0,
      alignment := 0 }
  let tgtProj : FieldProjection :=
    { base := witnessOrigin.base, stride := unitStride, layout := byteLayout,
      baseOffset := 0, index := 1, expected := .scalar, branch := 0,
      alignment := 0 }
  have hsrcAddr : srcProj.address = witnessOrigin.base := rfl
  have htgtAddr : tgtProj.address = witnessOrigin.base + 1 := by
    simp [FieldProjection.address, fieldBytes, tgtProj, witnessOrigin,
      unitStride, byteLayout]
  have hsrcRange : srcProj.range = { start := witnessOrigin.base, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, srcProj, unitStride, byteLayout]
  have htgtRange : tgtProj.range = { start := witnessOrigin.base + 1, extent := 1 } := by
    simp [FieldProjection.range, fieldBytes, tgtProj, witnessOrigin,
      unitStride, byteLayout]
  have hstoredProj : snap.storage srcProj.address = some writtenCell := by
    rw [hsrcAddr]
    exact hstoredSrc
  have hsourceObj : srcProj.TargetObject snap owner := by
    rcases inv_pointerAvailable_sourced hinvPre havail with ⟨object, hmem, hident⟩
    have hownerEq : object.identity = owner := hident.trans hid
    have horig : object.origin = witnessOrigin := by
      have h := congrArg ObjectId.origin hownerEq
      simpa [Object.identity, owner] using h
    refine ⟨object, by simpa [snap] using hmem, hownerEq, ?_, ?_, ?_⟩
    · simp [horig, srcProj]
    · simp [horig, hsrcAddr]
    · rw [horig, hsrcAddr]
      change witnessOrigin.base + 1 ≤ witnessOrigin.base + witnessOrigin.requested
      simp [witnessOrigin]
  have htargetObj : tgtProj.TargetObject snap owner := by
    rcases inv_pointerAvailable_sourced hinvPre havail with ⟨object, hmem, hident⟩
    have hownerEq : object.identity = owner := hident.trans hid
    have horig : object.origin = witnessOrigin := by
      have h := congrArg ObjectId.origin hownerEq
      simpa [Object.identity, owner] using h
    refine ⟨object, by simpa [snap] using hmem, hownerEq, ?_, ?_, ?_⟩
    · simp [horig, tgtProj]
    · simp [horig, htgtAddr, witnessOrigin]
    · rw [horig, htgtAddr]
      change witnessOrigin.base + 1 + 1 ≤ witnessOrigin.base + witnessOrigin.requested
      simp [witnessOrigin]
  let comp : CopyComponent :=
    { source := srcProj, target := tgtProj, destOwner := owner, cell := writtenCell }
  have hready : comp.Ready snap 0 0 :=
    { stored := hstoredProj
      sourceWidth := by change (1 : Nat) = 1; rfl
      sourceKind := rfl
      compatible := ⟨rfl, rfl⟩
      sourceActive := rfl
      targetActive := rfl
      sourceAligned := Or.inl rfl
      sourceFit := by decide
      sourceTarget := hsourceObj
      targetAligned := Or.inl rfl
      targetFit := by decide
      targetObject := htargetObj }
  let entry : CopyEntry := { source := srcProj, target := tgtProj, destOwner := owner }
  have hget : entry.component? snap 0 0 = some comp := by
    apply entryComponent?_of_ready (snapshot := snap) (sourceBranch := 0)
      (targetBranch := 0) (e := entry) (cell := writtenCell)
    · simpa [entry, srcProj] using hstoredProj
    · simpa [entry, comp] using hready
  have hentrySource : ∀ e ∈ [entry],
      Within e.source.range { start := witnessOrigin.base, extent := 1 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    simpa [entry, hsrcRange] using (within_refl { start := witnessOrigin.base, extent := 1 })
  have hentryTarget : ∀ e ∈ [entry],
      Within e.target.range { start := witnessOrigin.base + 1, extent := 1 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    simpa [entry, htgtRange] using
      (within_refl { start := witnessOrigin.base + 1, extent := 1 })
  have hentryRelative : ∀ e ∈ [entry],
      e.target.address - (witnessOrigin.base + 1) =
        e.source.address - witnessOrigin.base := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    simp [entry, srcProj, tgtProj, witnessOrigin, FieldProjection.address,
      fieldBytes, unitStride, byteLayout]
  have hentryDisjoint : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.target.range b.target.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a
    subst b
    exact (hne rfl).elim
  have hentrySourceDisjoint : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.source.range b.source.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a
    subst b
    exact (hne rfl).elim
  have hentryStride : ∀ e ∈ [entry],
      e.source.stride.bytes = e.target.stride.bytes := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    rfl
  have hentryCoverage : ∀ address cell,
      StoredSourceCell snap witnessOrigin.base 1 address cell →
      ∃ e ∈ [entry],
        e.source.address = address ∧
        e.source.byteCount = cell.content.width ∧
        e.source.expected = cell.content.readKind := by
    intro address cell hqual
    rcases hqual with ⟨hstoredCell, hposCell, hwithin⟩
    simp only [Within, ByteRange.stop] at hwithin
    have hbase : address = witnessOrigin.base := by omega
    have hwidth : cell.content.width = 1 := by omega
    have hcell : cell = writtenCell := by
      have h1 : snap.storage address = some writtenCell := by
        rw [hbase]
        exact hstoredSrc
      exact Option.some.inj (hstoredCell.symm.trans h1)
    refine ⟨entry, by simp, ?_, ?_, ?_⟩
    · change srcProj.address = address
      rw [hbase]
      exact hsrcAddr
    · change srcProj.byteCount = cell.content.width
      rw [hwidth]
      rfl
    · change ReadKind.scalar = cell.content.readKind
      rw [hcell]
      rfl
  let ev : CopyLayoutEvidence snap witnessOrigin.base (witnessOrigin.base + 1) 1 0 0 :=
    { entries := [entry], entriesNodup := by simp,
      sourceWithin := hentrySource, targetWithin := hentryTarget,
      relative := hentryRelative, strideMatch := hentryStride,
      sourceCellCoverage := hentryCoverage,
      targetDisjoint := hentryDisjoint,
      sourceDisjoint := hentrySourceDisjoint }
  have hevTarget : ev = ev := rfl
  have hsrcStartEq : witnessView.absAddress = witnessOrigin.base := hsrcAbs
  have htargetStartEq : dest.absAddress = witnessOrigin.base + 1 := hdestAbs
  let plan : MemCopyPlan snap dest witnessView 1 0 0 := .withLayout ev
  have hdl : live snap.locks dest.token := by
    have htok : witnessView.token = .heap witnessToken := rfl
    have hdst : dest.token = .heap witnessToken := rfl
    have hlive' := hliveSnap
    rw [htok] at hlive'
    rw [hdst]
    exact hlive'
  have hsl : live snap.locks witnessView.token := hliveSnap
  have hdecompDisjoint :
      ByteRange.disjoint (memCopyRange dest 1) (memCopyRange witnessView 1) := by
    simp [memCopyRange, View.absAddress, View.rootOffset, View.origin, dest,
      witnessView, initialHeapView, initialView, witnessOrigin,
      ByteRange.disjoint, ByteRange.stop]
  have hrun : memCopyRun snap dest witnessView 1 false 0 0 plan =
      .copied (memCopyApply snap dest.absAddress 1 ev.components) := by
    apply memCopyRun_copied_of_checks (snapshot := snap) (dest := dest)
      (source := witnessView) (byteCount := 1)
      (sourceBranch := 0) (targetBranch := 0) (ev := ev)
    · decide
    · exact hdl
    · exact hsl
    · exact hdestAccess
    · exact hsrcAccess
  have hc : comp ∈ ev.components :=
    evidence_entry_collected (ev := ev) (e := entry) (c := comp)
      (by simp [ev]) hget
  have hne : ev.components ≠ [] := by
    intro hempty
    rw [hempty] at hc
    simp at hc
  have htargetCells := memCopyApply_targets ev hinvSnap hwellSnap hc
  refine ⟨snap, dest, witnessView, 1, 0, 0, ev, plan,
    memCopyApply snap dest.absAddress 1 ev.components, comp,
    hinvSnap, hwellSnap, hdecompDisjoint, rfl, hrun, hc, hne, ?_⟩
  refine ⟨{ owner := comp.destOwner, content := comp.cell.content }, ?_, ?_, ?_⟩
  · exact htargetCells.1
  · rfl
  · rfl

/-- Incompatible equal-width target layout is accepted by layout evidence:
the source cell and its source/target projections are real 24-byte full-pointer
and slice representations (same width, different `ReadKind`), no component is
collected, and the copy still executes to a state with no legal typed cell at
the target range. -/
private theorem memCopy_incompatible_layout_witness :
    ∃ (snapshot : State) (dest src : View) (byteCount sourceBranch targetBranch : Nat)
      (ev : CopyLayoutEvidence snapshot src.absAddress dest.absAddress byteCount
        sourceBranch targetBranch)
      (post : State),
      ev.entries ≠ [] ∧ ev.components = [] ∧
      memCopyRun snapshot dest src byteCount false sourceBranch targetBranch
          (.withLayout ev) = .copied post ∧
      post.storage dest.absAddress = none := by
  rcases witness_allocated_setup with
    ⟨pre, _allocStep, _htrace, _hreach, _hval, _hheap, _hlocks, hlivePre, _haccess⟩
  let word24 : Stride := ⟨24, by decide, by decide⟩
  let layout24 : FieldLayout :=
    { base := word24, fieldOffset := 0, field := word24, fits := by decide }
  let targetOrigin : Origin :=
    { base := 8224, requested := 24, capacity := 24,
      requested_le_capacity := by decide }
  let targetToken : Token := .static .literal firstKey
  let targetOwner : ObjectId := { origin := targetOrigin, token := targetToken }
  let targetObject : Object :=
    { origin := targetOrigin, token := targetToken, kind := .static }
  let sourceOwner : ObjectId :=
    (initialHeapObject witnessOrigin witnessToken).identity
  let sourceCell : Cell :=
    { owner := sourceOwner, content := .pointer witnessView }
  let snap : State :=
    { pre with
        objects := targetObject :: initialHeapObject witnessOrigin witnessToken :: pre.objects
        storage := setStorageAt emptyStorage witnessOrigin.base sourceCell }
  have hliveSrc : live snap.locks witnessView.token := by
    simpa [snap] using hlivePre
  have hliveDest : live snap.locks targetToken := rfl
  let dest : View :=
    .pointer targetOrigin targetToken 0 0 24 witnessFields
      (within_refl { start := 0, extent := 24 })
  have hsrcAccess : witnessView.accessOK witnessView.rootOffset 24 := by
    simpa [witness_view_rootOffset] using witness_access24
  have hdestAccess : dest.accessOK dest.rootOffset 24 := by
    unfold dest View.rootOffset View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    simp [targetOrigin]
  let srcProj : FieldProjection :=
    { base := witnessOrigin.base, stride := word24, layout := layout24,
      baseOffset := 0, index := 0, expected := .pointer, branch := 0,
      alignment := 0 }
  let tgtProj : FieldProjection :=
    { base := targetOrigin.base, stride := word24, layout := layout24,
      baseOffset := 0, index := 0, expected := .slice word24, branch := 0,
      alignment := 0 }
  have hsrcAddr : srcProj.address = witnessOrigin.base := rfl
  have hsrcRange : srcProj.range = { start := witnessOrigin.base, extent := 24 } := by
    simp [FieldProjection.range, fieldBytes, srcProj, word24, layout24]
  have htgtAddr : tgtProj.address = targetOrigin.base := rfl
  have htgtRange : tgtProj.range = { start := targetOrigin.base, extent := 24 } := by
    simp [FieldProjection.range, fieldBytes, tgtProj, word24, layout24]
  have hstoredProj : snap.storage srcProj.address = some sourceCell := by
    rw [hsrcAddr]
    have hwidth : sourceCell.content.width ≠ 0 := by
      have hw : sourceCell.content.width = 24 := by
        simp [sourceCell, Value.width, View.storageWidth, witnessView,
          initialHeapView, initialView, POINTER_BYTES]
      rw [hw]
      decide
    simp [snap, setStorageAt, hwidth]
  have hsourceObj : srcProj.TargetObject snap sourceOwner := by
    refine ⟨initialHeapObject witnessOrigin witnessToken, by simp [snap], rfl, ?_, ?_, ?_⟩
    · simp [srcProj, witnessOrigin, initialHeapObject]
    · simp [hsrcAddr, witnessOrigin, initialHeapObject]
    · rw [hsrcAddr]
      change witnessOrigin.base + 24 ≤ witnessOrigin.base + witnessOrigin.requested
      simp [witnessOrigin]
  have htargetObj : tgtProj.TargetObject snap targetOwner := by
    refine ⟨targetObject, by simp [snap], rfl, ?_, ?_, ?_⟩
    · simp [tgtProj, targetOrigin, targetObject]
    · simp [htgtAddr, targetOrigin, targetObject]
    · rw [htgtAddr]
      change targetOrigin.base + 24 ≤ targetOrigin.base + targetOrigin.requested
      simp [targetOrigin]
  let entry : CopyEntry :=
    { source := srcProj, target := tgtProj, destOwner := targetOwner }
  have hgetNone : entry.component? snap 0 0 = none := by
    apply entryComponent?_none_of_not_ready
    intro cell hstored hready
    exact read_kind_pointer_ne_slice word24 hready.compatible.1
  have hsourceWithin : ∀ e ∈ [entry],
      Within e.source.range { start := witnessView.absAddress, extent := 24 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    have hstart : witnessView.absAddress = witnessOrigin.base := by
      simp [View.absAddress, witnessView, initialHeapView, initialView,
        View.rootOffset, View.origin, witnessOrigin]
    change Within srcProj.range { start := witnessView.absAddress, extent := 24 }
    rw [hsrcRange, hstart]
    exact within_refl _
  have htargetWithin : ∀ e ∈ [entry],
      Within e.target.range { start := dest.absAddress, extent := 24 } := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    have hstart : dest.absAddress = targetOrigin.base := by
      simp [View.absAddress, View.rootOffset, View.origin, dest]
    change Within tgtProj.range { start := dest.absAddress, extent := 24 }
    rw [htgtRange, hstart]
    exact within_refl _
  have hrelative : ∀ e ∈ [entry],
      e.target.address - dest.absAddress =
        e.source.address - witnessView.absAddress := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    have hsrcStart : witnessView.absAddress = witnessOrigin.base := by
      simp [View.absAddress, witnessView, initialHeapView, initialView,
        View.rootOffset, View.origin, witnessOrigin]
    have htgtStart : dest.absAddress = targetOrigin.base := by
      simp [View.absAddress, View.rootOffset, View.origin, dest]
    rw [hsrcStart, htgtStart]
    simp [entry, srcProj, tgtProj, hsrcAddr, htgtAddr]
  have hstride : ∀ e ∈ [entry],
      e.source.stride.bytes = e.target.stride.bytes := by
    intro e he
    simp only [List.mem_singleton] at he
    subst e
    rfl
  have hdisjT : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.target.range b.target.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a; subst b
    exact (hne rfl).elim
  have hdisjS : ∀ a ∈ [entry], ∀ b ∈ [entry], a ≠ b →
      ByteRange.disjoint a.source.range b.source.range := by
    intro a ha b hb hne
    simp only [List.mem_singleton] at ha hb
    subst a; subst b
    exact (hne rfl).elim
  have hcoverage : ∀ address cell,
      StoredSourceCell snap witnessView.absAddress 24 address cell →
      ∃ e ∈ [entry],
        e.source.address = address ∧
        e.source.byteCount = cell.content.width ∧
        e.source.expected = cell.content.readKind := by
    intro address cell hq
    rcases hq with ⟨hstoredCell, hposCell, hwithin⟩
    have hst : setStorageAt emptyStorage witnessOrigin.base sourceCell address = some cell := by
      simpa [snap] using hstoredCell
    have hwidth : sourceCell.content.width ≠ 0 := by
      have hw : sourceCell.content.width = 24 := by
        simp [sourceCell, Value.width, View.storageWidth, witnessView,
          initialHeapView, initialView, POINTER_BYTES]
      rw [hw]
      decide
    unfold setStorageAt at hst
    simp only [hwidth, ite_false] at hst
    by_cases ha : address = witnessOrigin.base
    · simp only [ha, ite_true] at hst
      have hcell : cell = sourceCell := (Option.some.inj hst).symm
      have hsrcStart : witnessView.absAddress = witnessOrigin.base := by
        simp [View.absAddress, witnessView, initialHeapView, initialView,
          View.rootOffset, View.origin, witnessOrigin]
      refine ⟨entry, by simp, ?_, ?_, ?_⟩
      · rw [hsrcAddr, ← ha]
      · change srcProj.byteCount = cell.content.width
        rw [hcell]
        rfl
      · change ReadKind.pointer = cell.content.readKind
        rw [hcell]
        rfl
    · simp only [ha, ite_false, emptyStorage] at hst
      cases hst
  let ev : CopyLayoutEvidence snap witnessView.absAddress dest.absAddress 24 0 0 :=
    { entries := [entry], entriesNodup := by simp,
      sourceWithin := hsourceWithin, targetWithin := htargetWithin,
      relative := hrelative, strideMatch := hstride,
      sourceCellCoverage := hcoverage,
      targetDisjoint := hdisjT, sourceDisjoint := hdisjS }
  have hcomponents : ev.components = [] := by
    simp [ev, CopyLayoutEvidence.components, collectCopyComponents, hgetNone]
  refine ⟨snap, dest, witnessView, 24, 0, 0, ev,
    memCopyApply snap dest.absAddress 24 ev.components, ?_⟩
  have hrun : memCopyRun snap dest witnessView 24 false 0 0 (.withLayout ev) =
      .copied (memCopyApply snap dest.absAddress 24 ev.components) := by
    apply memCopyRun_copied_of_checks (snapshot := snap) (dest := dest)
      (source := witnessView) (byteCount := 24)
      (sourceBranch := 0) (targetBranch := 0) (ev := ev)
    · decide
    · exact hliveDest
    · exact hliveSrc
    · exact hdestAccess
    · exact hsrcAccess
  have hdestAbs : dest.absAddress = targetOrigin.base := by
    simp [View.absAddress, View.rootOffset, View.origin, dest]
  have hnone0 : (memCopyApply snap targetOrigin.base 24 []).storage
      targetOrigin.base = none := by
    have hinside : targetOrigin.base ≤ targetOrigin.base ∧
        targetOrigin.base < targetOrigin.base + 24 := by omega
    simp [memCopyApply, clearedCopyBase, applyCopyComponents, clearStorageRange,
      hinside]
  refine ⟨by simp [ev], hcomponents, hrun, ?_⟩
  simpa [hcomponents, hdestAbs] using hnone0

private def UndefRule : Prop :=
  undefValue = none ∧
    ∀ state : State,
      ¬ (match undefValue with
        | none => False
        | some value => ValueSourced state value)

private theorem undef_rule : UndefRule :=
  ⟨undef_no_value, undef_not_readable⟩

private def AssumeInitRule : Prop :=
  (∀ value : Option Value, assumeInit value = value) ∧
    (∀ (m : SlotMemory) (i : Nat),
      (markAssumeInit m i).state.storage = m.state.storage)

private theorem assume_init_rule : AssumeInitRule :=
  ⟨assume_init_returns_operand,
    fun m i => (assume_init_slot_no_write (m := m) (i := i)).1⟩

private def MemCopyRule : Prop :=
  (∀ (snapshot : State) (dest source : View) (byteCount : Nat)
      (sourceBranch targetBranch : Nat)
      (plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch),
    memCopyRun snapshot dest source byteCount true sourceBranch targetBranch plan =
      .skipped) ∧
  (∀ (snapshot : State) (dest source : View) (sourceBranch targetBranch : Nat)
      (plan : MemCopyPlan snapshot dest source 0 sourceBranch targetBranch),
    memCopyRun snapshot dest source 0 false sourceBranch targetBranch plan =
      .skipped) ∧
  (∀ {snapshot : State} {dest source : View} {byteCount : Nat}
      {sourceBranch targetBranch : Nat}
      {plan : MemCopyPlan snapshot dest source byteCount sourceBranch targetBranch}
      {post : State},
    memCopyRun snapshot dest source byteCount false sourceBranch targetBranch plan =
      .copied post →
      ∃ ev : CopyLayoutEvidence snapshot source.absAddress dest.absAddress byteCount
          sourceBranch targetBranch,
        plan = .withLayout ev ∧
        post = memCopyApply snapshot dest.absAddress byteCount ev.components ∧
        live snapshot.locks dest.token ∧ live snapshot.locks source.token ∧
        dest.accessOK dest.rootOffset byteCount ∧
        source.accessOK source.rootOffset byteCount ∧
        (∀ c, c ∈ ev.components ↔
          QualifiedField ev.entries snapshot source.absAddress dest.absAddress byteCount
            sourceBranch targetBranch c) ∧
        (∀ {address : Nat} {cell : Cell},
          StoredSourceCell snapshot source.absAddress byteCount address cell →
          ∃ e ∈ ev.entries,
            e.source.address = address ∧
            e.source.byteCount = cell.content.width ∧
            e.source.expected = cell.content.readKind) ∧
        (∀ {c : CopyComponent}, c ∈ ev.components →
          Inv snapshot → StorageWellFormed snapshot →
          post.storage c.target.address =
            some { owner := c.destOwner, content := c.cell.content })) ∧
  (∀ {snapshot : State} {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
      (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
      (_hinv : Inv snapshot) (_hwell : StorageWellFormed snapshot),
    Inv (memCopyApply snapshot targetStart byteCount ev.components) ∧
      StorageWellFormed (memCopyApply snapshot targetStart byteCount ev.components))

private theorem mem_copy_rule : MemCopyRule := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro snapshot dest source byteCount sourceBranch targetBranch plan
    exact memCopyRun_zst_skipped
  · intro snapshot dest source sourceBranch targetBranch plan
    exact memCopyRun_zero_bytes_skipped
  · intro snapshot dest source byteCount sourceBranch targetBranch plan post h
    obtain ⟨_, _, ev, hplan, hdl, hsl, hda, hsa, hpost⟩ :=
      memCopyRun_copied_implies_checks h
    have hbij := evidence_components_complete_bijection ev
    refine ⟨ev, hplan, hpost, hdl, hsl, hda, hsa, hbij.1, ?_, ?_⟩
    · intro address cell hq
      exact ev.sourceCellCoverage address cell hq
    · intro c hc hinv hwell
      have hstore := memCopyApply_qualified_field ev hinv hwell hc
      rw [hpost]
      exact hstore
  · intro snapshot sourceStart targetStart byteCount sourceBranch targetBranch ev
      _hinv _hwell
    exact memCopyApply_preserves_plan ev _hinv _hwell

end YianSafety
