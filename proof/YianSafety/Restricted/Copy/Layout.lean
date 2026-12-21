module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity

/-!
# Restricted copy layout evidence

Fixed-layout field qualification, collection and coverage for one-shot copy.
Reuses Core object/field projections, `CopyComponent.Ready` and `CopyPlanLegal`
from `YianSafety.Representation.Integrity`.  All declarations are private.
-/

namespace YianSafety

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

private structure EvidenceComponentFacts (snapshot : State)
    (sourceStart targetStart byteCount sourceBranch targetBranch : Nat)
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    (c : CopyComponent) where
  entry : CopyEntry
  entryMem : entry ∈ ev.entries
  entryGet : entry.component? snapshot sourceBranch targetBranch = some c
  ready : c.Ready snapshot sourceBranch targetBranch
  stored : snapshot.storage c.source.address = some c.cell
  sourceEq : c.source = entry.source
  targetEq : c.target = entry.target
  ownerEq : c.destOwner = entry.destOwner
  strideMatch : c.source.stride.bytes = c.target.stride.bytes
  sourceWithin : Within { start := c.source.address, extent := c.cell.content.width }
    { start := sourceStart, extent := byteCount }
  targetWithin : Within { start := c.target.address, extent := c.target.byteCount }
    { start := targetStart, extent := byteCount }
  relative : c.target.address - targetStart = c.source.address - sourceStart

private noncomputable def evidence_component_facts {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    EvidenceComponentFacts snapshot sourceStart targetStart byteCount sourceBranch targetBranch ev c := by
  classical
  let hmem := (evidence_components_mem ev).1 hc
  let e := Classical.choose hmem
  have hmemSpec := Classical.choose_spec hmem
  have he : e ∈ ev.entries := hmemSpec.1
  have hget : e.component? snapshot sourceBranch targetBranch = some c := hmemSpec.2
  have hsome := entryComponent?_some hget
  have hready : c.Ready snapshot sourceBranch targetBranch := hsome.1
  have hstored : snapshot.storage e.source.address = some c.cell := hsome.2.1
  have hsrcEq : e.source = c.source := hsome.2.2.1
  have htgtEq : e.target = c.target := hsome.2.2.2.1
  have hownEq : e.destOwner = c.destOwner := hsome.2.2.2.2
  have hstride : c.source.stride.bytes = c.target.stride.bytes := by
    rw [← hsrcEq, ← htgtEq]
    exact ev.strideMatch e he
  have hsw : Within { start := c.source.address, extent := c.cell.content.width }
      { start := sourceStart, extent := byteCount } := by
    have hsrcRange : e.source.range =
        { start := c.source.address, extent := c.cell.content.width } := by
      rw [hsrcEq]
      exact (source_interval_eq_range c hready.sourceWidth).symm
    have h := ev.sourceWithin e he
    rwa [hsrcRange] at h
  have htw : Within { start := c.target.address, extent := c.target.byteCount }
      { start := targetStart, extent := byteCount } := by
    have h := ev.targetWithin e he
    rw [htgtEq] at h
    rw [← fieldProjection_range_eq_destInterval c.target] at h
    exact h
  exact
    { entry := e
      entryMem := he
      entryGet := hget
      ready := hready
      stored := by rw [← hsrcEq]; exact hstored
      sourceEq := hsrcEq.symm
      targetEq := htgtEq.symm
      ownerEq := hownEq.symm
      strideMatch := hstride
      sourceWithin := hsw
      targetWithin := htw
      relative := by rw [← hsrcEq, ← htgtEq]; exact ev.relative e he }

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
  (evidence_component_facts ev h).ready

private theorem evidence_components_qualified {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    QualifiedField ev.entries snapshot sourceStart targetStart byteCount sourceBranch targetBranch c := by
  have f := evidence_component_facts ev hc
  exact ⟨f.entry, f.entryMem, f.sourceEq, f.targetEq, f.ownerEq, f.ready,
    f.strideMatch, f.sourceWithin, f.targetWithin, f.relative⟩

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
  have fa := evidence_component_facts ev ha
  have fb := evidence_component_facts ev hb
  have hneEntry : fa.entry ≠ fb.entry := by
    intro hEq
    apply hne
    have hbGet := fb.entryGet
    rw [← hEq] at hbGet
    exact Option.some.inj (fa.entryGet.symm.trans hbGet)
  have hdisj := ev.targetDisjoint fa.entry fa.entryMem fb.entry fb.entryMem hneEntry
  have haRange : a.destInterval = fa.entry.target.range := by
    rw [destInterval_eq_target_range a, fa.targetEq]
  have hbRange : b.destInterval = fb.entry.target.range := by
    rw [destInterval_eq_target_range b, fb.targetEq]
  rw [haRange, hbRange]
  exact hdisj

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
  have f := evidence_component_facts ev hc
  exact ⟨f.sourceWithin, f.targetWithin, f.relative, f.stored⟩

private theorem evidence_components_source_within {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.source.address, extent := c.cell.content.width }
      { start := sourceStart, extent := byteCount } :=
  (evidence_component_facts ev hc).sourceWithin

private theorem evidence_components_target_within {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    Within { start := c.target.address, extent := c.target.byteCount }
      { start := targetStart, extent := byteCount } :=
  (evidence_component_facts ev hc).targetWithin

private theorem evidence_components_relative {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    c.target.address - targetStart = c.source.address - sourceStart :=
  (evidence_component_facts ev hc).relative

private theorem evidence_components_stored {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (ev : CopyLayoutEvidence snapshot sourceStart targetStart byteCount sourceBranch targetBranch)
    {c : CopyComponent} (hc : c ∈ ev.components) :
    snapshot.storage c.source.address = some c.cell :=
  (evidence_component_facts ev hc).stored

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
  have fc := evidence_component_facts ev hc
  have fd := evidence_component_facts ev hd
  by_cases heq : fc.entry = fd.entry
  · have hdGet := fd.entryGet
    rw [← heq] at hdGet
    exact Option.some.inj (fc.entryGet.symm.trans hdGet)
  · exfalso
    have hdisj := ev.sourceDisjoint fc.entry fc.entryMem fd.entry fd.entryMem heq
    have hdisjR : ByteRange.disjoint c.source.range d.source.range := by
      have hcRange : c.source.range = fc.entry.source.range := by rw [fc.sourceEq]
      have hdRange : d.source.range = fd.entry.source.range := by rw [fd.sourceEq]
      simpa [hcRange, hdRange] using hdisj
    have hdisj' : ByteRange.disjoint
        { start := c.source.address, extent := c.source.byteCount }
        { start := d.source.address, extent := d.source.byteCount } := by
      simpa [fieldProjection_range_eq_destInterval c.source,
        fieldProjection_range_eq_destInterval d.source] using hdisjR
    have hposC : 0 < c.source.byteCount := by
      rw [← fc.ready.sourceWidth]
      exact CopyComponent.ready_positive fc.ready
    have hposD : 0 < d.source.byteCount := by
      rw [← fd.ready.sourceWidth]
      exact CopyComponent.ready_positive fd.ready
    rw [haddr] at hdisj'
    exact disjoint_same_start_positive hposC hposD hdisj'

end YianSafety
