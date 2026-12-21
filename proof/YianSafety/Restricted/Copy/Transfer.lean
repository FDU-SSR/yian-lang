module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Copy.Layout

/-!
# Restricted copy restore and state preservation

Whole-range clear followed by fixed-layout component restore, outside/hole
preservation and payload retention.  All declarations are private.
-/

namespace YianSafety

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

private theorem applyCopyComponent_frame (state : State) (c : CopyComponent) :
    (applyCopyComponent state c).locks = state.locks ∧
      (applyCopyComponent state c).values = state.values :=
  ⟨rfl, rfl⟩

private theorem applyCopyComponents_frame (state : State)
    (components : List CopyComponent) :
    (applyCopyComponents state components).locks = state.locks ∧
      (applyCopyComponents state components).values = state.values := by
  induction components generalizing state with
  | nil => exact ⟨rfl, rfl⟩
  | cons c rest ih =>
      have htail := ih (state := applyCopyComponent state c)
      exact ⟨htail.1.trans (applyCopyComponent_frame state c).1,
        htail.2.trans (applyCopyComponent_frame state c).2⟩

private theorem memCopyApply_locks (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).locks = snapshot.locks := by
  unfold memCopyApply
  exact (applyCopyComponents_frame _ _).1

private theorem memCopyApply_values (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).values = snapshot.values := by
  unfold memCopyApply
  exact (applyCopyComponents_frame _ _).2

private theorem memCopyApply_objects (snapshot : State) (targetStart byteCount : Nat)
    (components : List CopyComponent) :
    (memCopyApply snapshot targetStart byteCount components).objects = snapshot.objects := by
  unfold memCopyApply
  exact (applyCopyComponents_objects _ _).trans rfl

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

end YianSafety
