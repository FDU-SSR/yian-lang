module

import all YianSafety.Provenance.Closure
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.ReadContracts

/-!
# Pointer representation integrity

Private contracts for complete-interval storage updates, typed reads, actual
write provenance, field layout, initialization and whole-value copying.
All declarations are private to this module.
-/

namespace YianSafety

/-! ## Core step and interval helpers -/

private theorem write_step_width {pre post : State} {effect : Effect}
    {view : View} {offset byteCount : Nat} {value : Value}
    (hstep : Step pre (.write view offset byteCount value) (.ok post effect)) :
    value.width = byteCount ∧ 0 < byteCount := by
  cases hstep with
  | write_ok havail hvalue hwidth hpositive haccess =>
      exact ⟨hwidth, hpositive⟩

private theorem write_overlap_breaks_preservation {step : HistoryStep}
    {view : View} {offset byteCount : Nat} {value : Value}
    {address width : Nat}
    (hop : step.op = .write view offset byteCount value)
    (hwidth : value.width ≠ 0)
    (hoverlap : ¬ ByteRange.disjoint ⟨address, width⟩
      ⟨view.origin.base + offset, value.width⟩) :
    ¬ step.PreservesCellAt address width := by
  intro hp
  unfold HistoryStep.PreservesCellAt at hp
  rw [hop] at hp
  rcases hp with hzero | ⟨_, hdisj⟩
  · exact hwidth hzero
  · exact hoverlap hdisj

private theorem allocHeap_overlap_breaks_preservation {step : HistoryStep}
    {slot : Slot} {origin : Origin} {address width : Nat}
    (hop : step.op = .allocHeap slot origin)
    (hnot : ¬ (¬ (origin.base ≤ address ∧
        address < origin.base + origin.requested) ∧
      ByteRange.disjoint ⟨address, width⟩ ⟨origin.base, origin.requested⟩)) :
    ¬ step.PreservesCellAt address width := by
  intro hp
  unfold HistoryStep.PreservesCellAt at hp
  rw [hop] at hp
  exact hnot hp

private theorem allocStack_overlap_breaks_preservation {step : HistoryStep}
    {origin : Origin} {address width : Nat}
    (hop : step.op = .allocStack origin)
    (hnot : ¬ (¬ (origin.base ≤ address ∧
        address < origin.base + origin.requested) ∧
      ByteRange.disjoint ⟨address, width⟩ ⟨origin.base, origin.requested⟩)) :
    ¬ step.PreservesCellAt address width := by
  intro hp
  unfold HistoryStep.PreservesCellAt at hp
  rw [hop] at hp
  exact hnot hp

private theorem preservesCellAt_keeps_storage {step : HistoryStep}
    (hvalid : step.Valid) (hpres : step.PreservesCellAt address width)
    {cell : Cell} (hcell : step.pre.storage address = some cell)
    (hwidth : cell.content.width = width) :
    step.post.storage address = some cell := by
  rcases step with ⟨pre, op, inputs, post, effect⟩
  rcases hvalid with ⟨hres, hstep⟩
  dsimp only at hstep hpres hcell ⊢
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
      rename_i slot origin heap' heapToken
      dsimp only at hpres
      exact clearStorageRange_outside_some_disjoint hpres.1 hcell
        (by rw [hwidth]; exact hpres.2)
  | allocStack_ok hfit hfresh hframes hlock =>
      rename_i origin frame rest frameToken stack
      exact clearStorageRange_outside_some_disjoint hpres.1 hcell
        (by rw [hwidth]; exact hpres.2)
  | release_ok havail htoken hdelete hrelease => exact hcell
  | enterFrame_ok => exact hcell
  | acquireFrame_ok hframes hacquire => exact hcell
  | exitFrame_ok hframes hexit => exact hcell
  | copy_ok havail => exact hcell
  | move_ok havail hmove => exact hcell
  | derive_ok havail hderive => exact hcell
  | read_ok havail haccess hcell' hwidth' hkind hpositive => exact hcell
  | write_ok havail hvalue hwidth' hpositive haccess =>
      rename_i view offset byteCount value
      unfold HistoryStep.PreservesCellAt at hpres
      rcases hpres with hzero | ⟨hne, hdisj⟩
      · have hzeroCell : ({ owner := view.identity, content := value } : Cell).content.width = 0 :=
          hzero
        rw [setStorageAt_of_width_zero hzeroCell]
        exact hcell
      · have hdisjCell : ByteRange.disjoint ⟨address, cell.content.width⟩
            ⟨view.origin.base + offset,
              ({ owner := view.identity, content := value } : Cell).content.width⟩ := by
          rw [hwidth]
          exact hdisj
        exact setStorageAt_other_some_disjoint hne.symm hcell hdisjCell

private theorem revTrace_preserves_cell {fromState toState : State}
    {steps : List HistoryStep} {address : Nat} {cell : Cell}
    (htrace : RevTrace fromState toState steps)
    (hstart : fromState.storage address = some cell)
    (hpres : ∀ item ∈ steps, item.PreservesCellAt address cell.content.width) :
    toState.storage address = some cell := by
  induction htrace with
  | nil => exact hstart
  | cons hprev hvalid hpre hpost ih =>
      rename_i prev post step older
      have hprevPres : ∀ item ∈ older,
          item.PreservesCellAt address cell.content.width := fun item hmem =>
        hpres item (List.mem_cons_of_mem step hmem)
      have hprevKeep := ih hprevPres
      have hstepKeep := preservesCellAt_keeps_storage hvalid
        (hpres step List.mem_cons_self) (by rw [hpre]; exact hprevKeep) rfl
      rw [← hpost]
      exact hstepKeep

private theorem cell_origin_decomposes {start : State}
    {grants : List StaticGrant} {state : State} {events : List HistoryStep}
    {address : Nat} {cell : Cell}
    (h : CellOrigin start grants state events address cell) :
    ∃ (suffix older : List HistoryStep) (writeStep : HistoryStep)
      (writePre writePost : State) (wview : View)
      (woffset wbyteCount : Nat) (wvalue : Value),
      events = suffix ++ writeStep :: older ∧
      writeStep.pre = writePre ∧ writeStep.post = writePost ∧
      writeStep.Valid ∧
      writeStep.op = .write wview woffset wbyteCount wvalue ∧
      address = wview.origin.base + woffset ∧
      wvalue = cell.content ∧
      wbyteCount = cell.content.width ∧
      RevTrace writePost state suffix ∧
      (∀ item ∈ suffix, item.PreservesCellAt address cell.content.width) :=
  match h with
  | @CellOrigin.writePointer _ _ prev _ step older _ view stored offset byteCount _ _
      hvalid hpre hpost hop _ haddress _ _ => by
      have hstep : Step step.pre (.write view offset byteCount (.pointer stored))
          (.ok step.post step.effect) := by
        simpa [hop] using hvalid.2
      have hwidth := (write_step_width hstep).1
      refine ⟨[], older, step, prev, state, view, offset, byteCount,
        .pointer stored, rfl, hpre, hpost, hvalid, hop, haddress, rfl, ?_,
        RevTrace.nil, ?_⟩
      · exact hwidth.symm
      · intro item hmem
        simp at hmem
  | @CellOrigin.writeScalar _ _ prev _ step older _ view offset byteCount width bits
      hvalid hpre hpost hop haddress _ => by
      have hstep : Step step.pre (.write view offset byteCount (.scalar width bits))
          (.ok step.post step.effect) := by
        simpa [hop] using hvalid.2
      have hwidth := (write_step_width hstep).1
      refine ⟨[], older, step, prev, state, view, offset, byteCount,
        .scalar width bits, rfl, hpre, hpost, hvalid, hop, haddress, rfl, ?_,
        RevTrace.nil, ?_⟩
      · exact hwidth.symm
      · intro item hmem
        simp at hmem
  | @CellOrigin.carry _ _ prev _ step older _ cellP hprev hvalid hpre hpost hpreserve _ => by
      rcases cell_origin_decomposes hprev with
        ⟨suffix0, older0, writeStep, writePre, writePost, wview, woffset,
          wbyteCount, wvalue, hEvents, hwpre, hwpost, hwvalid, hwop,
          hwaddr, hwvalue, hwwidth, htrace0, hpreserve0⟩
      refine ⟨step :: suffix0, older0, writeStep, writePre, writePost, wview,
        woffset, wbyteCount, wvalue, ?_, hwpre, hwpost, hwvalid, hwop, hwaddr,
        hwvalue, hwwidth, ?_, ?_⟩
      · rw [hEvents]
        simp [List.cons_append]
      · exact RevTrace.cons htrace0 hvalid hpre hpost
      · intro item hmem
        rcases List.mem_cons.mp hmem with rfl | htail
        · exact hpreserve
        · exact hpreserve0 item htail

private theorem read_step_has_complete_write_source
    {start : State} {grants : List StaticGrant} {pre post : State}
    {older : List HistoryStep} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hcat : CatalogInitial start grants)
    (hprefix : RevTrace start pre older)
    (hread : Step pre (.read view offset byteCount expected) (.ok post effect)) :
    ∃ (suffix olderWrite : List HistoryStep) (writeStep : HistoryStep)
      (writePre writePost : State) (wview : View)
      (woffset wbyteCount : Nat) (wvalue : Value) (address : Nat) (cell : Cell),
      writeStep ∈ older ∧
      writeStep.pre = writePre ∧ writeStep.post = writePost ∧
      writeStep.Valid ∧
      writeStep.op = .write wview woffset wbyteCount wvalue ∧
      address = wview.origin.base + woffset ∧
      address = view.origin.base + offset ∧
      wbyteCount = byteCount ∧
      wvalue.readKind = expected ∧
      wbyteCount = wvalue.width ∧
      wvalue = cell.content ∧
      effect = Effect.read view offset byteCount wvalue ∧
      pre.storage address = some cell ∧
      RevTrace writePost pre suffix ∧
      (∀ item ∈ suffix, item.PreservesCellAt address cell.content.width) ∧
      older = suffix ++ writeStep :: olderWrite := by
  cases hread with
  | read_ok havail haccess hcell hwidth hkind hpositive =>
      rename_i cell
      have hcellOrigin : CellOrigin start grants pre older
          (view.origin.base + offset) cell :=
        trace_storage_origin hcat hprefix hcell
      rcases cell_origin_decomposes hcellOrigin with
        ⟨suffix, olderWrite, writeStep, writePre, writePost, wview, woffset,
          wbyteCount, wvalue, hEvents, hpre, hpost, hvalid, hop, haddress,
          hcontent, hwidthWrite, htrace, hpreserve⟩
      refine ⟨suffix, olderWrite, writeStep, writePre, writePost, wview,
        woffset, wbyteCount, wvalue, view.origin.base + offset, cell, ?_, hpre,
        hpost, hvalid, hop, haddress, rfl, ?_, ?_, ?_, hcontent, ?_, hcell,
        htrace, hpreserve, hEvents⟩
      · rw [hEvents]
        simp
      · exact hwidthWrite.trans hwidth
      · rw [hcontent]
        exact hkind
      · rw [hcontent]
        exact hwidthWrite
      · rw [hcontent]

private theorem catalog_initial_storageWellFormed {start : State}
    {grants : List StaticGrant} (h : CatalogInitial start grants) :
    StorageWellFormed start :=
  storageWellFormed_of_storage_eq_empty h.storage

private theorem trace_storageWellFormed {start final : State}
    {grants : List StaticGrant} {events : List HistoryStep}
    (hcat : CatalogInitial start grants) (htrace : RevTrace start final events) :
    StorageWellFormed final := by
  induction htrace with
  | nil => exact catalog_initial_storageWellFormed hcat
  | cons hprev hvalid hpre hpost ih =>
      subst hpre
      subst hpost
      exact storageWellFormed_preserves_step ih hvalid.2

private theorem read_requires_matching_write
    {start : State} {grants : List StaticGrant} {pre post : State}
    {older : List HistoryStep} {view : View} {offset byteCount : Nat}
    {expected : ReadKind} {effect : Effect}
    (hcat : CatalogInitial start grants)
    (hprefix : RevTrace start pre older)
    (hread : Step pre (.read view offset byteCount expected) (.ok post effect)) :
    ∃ (writeStep : HistoryStep), writeStep ∈ older ∧
      ∃ (wview : View) (woffset : Nat) (wvalue : Value),
        writeStep.op = .write wview woffset byteCount wvalue ∧
          wvalue.width = byteCount ∧ wvalue.readKind = expected := by
  rcases read_step_has_complete_write_source hcat hprefix hread with
    ⟨suffix, olderWrite, writeStep, writePre, writePost, wview, woffset,
      wbyteCount, wvalue, address, cell, hmem, hpre, hpost, hvalid, hop,
      haddr, haddrRead, hbw, hkind, hwidth, hcontent, heffect, hcell,
      htrace, hpreserve, hEvents⟩
  refine ⟨writeStep, hmem, wview, woffset, wvalue, ?_, ?_, hkind⟩
  · rw [← hbw]
    exact hop
  · rw [← hbw]
    exact hwidth.symm

private theorem read_without_write_impossible
    {start : State} {grants : List StaticGrant} {pre post : State}
    {older : List HistoryStep} {view : View} {offset byteCount : Nat}
    {expected : ReadKind} {effect : Effect}
    (hcat : CatalogInitial start grants)
    (hprefix : RevTrace start pre older)
    (hnowrite : ∀ step ∈ older, ∀ wview woffset wbyteCount wvalue,
      step.op ≠ .write wview woffset wbyteCount wvalue)
    (hread : Step pre (.read view offset byteCount expected) (.ok post effect)) :
    False := by
  rcases read_requires_matching_write hcat hprefix hread with
    ⟨writeStep, hmem, wview, woffset, wvalue, hop, _, _⟩
  exact hnowrite writeStep hmem wview woffset byteCount wvalue hop

private theorem partial_or_wrong_kind_writes_cannot_satisfy_read
    {start : State} {grants : List StaticGrant} {pre post : State}
    {older : List HistoryStep} {view : View} {offset byteCount : Nat}
    {expected : ReadKind} {effect : Effect}
    (hcat : CatalogInitial start grants)
    (hprefix : RevTrace start pre older)
    (hnomatch : ∀ step ∈ older,
      ∀ (wview : View) (woffset wbyteCount : Nat) (wvalue : Value),
        step.op = .write wview woffset wbyteCount wvalue →
          wbyteCount ≠ byteCount ∨ wvalue.readKind ≠ expected)
    (hread : Step pre (.read view offset byteCount expected) (.ok post effect)) :
    False := by
  rcases read_requires_matching_write hcat hprefix hread with
    ⟨writeStep, hmem, wview, woffset, wvalue, hop, _, hkind⟩
  rcases hnomatch writeStep hmem wview woffset byteCount wvalue hop with hne | hne
  · exact hne rfl
  · exact hne hkind

private theorem cell_origin_head_write_source {start : State}
    {grants : List StaticGrant} {next : State} {step : HistoryStep}
    {older : List HistoryStep} {address : Nat} {cell : Cell}
    {view : View} {offset byteCount : Nat} {value : Value}
    (h : CellOrigin start grants next (step :: older) address cell)
    (hop : step.op = .write view offset byteCount value)
    (haddr : address = view.origin.base + offset)
    (hwidth : value.width = cell.content.width) :
    cell = { owner := view.identity, content := value } := by
  cases h with
  | writePointer hvalid hpre hpost hop' hinputs haddress hstorage hparent =>
      rw [hop] at hop'
      cases hop'
      rfl
  | writeScalar hvalid hpre hpost hop' haddress hstorage =>
      rw [hop] at hop'
      cases hop'
      rfl
  | carry hprev hvalid hpre hpost hpreserve hstorage =>
      have hstep : Step step.pre (.write view offset byteCount value)
          (.ok step.post step.effect) := by
        simpa [hop] using hvalid.2
      have hwne : value.width ≠ 0 := write_step_content_width_ne_zero hstep
      have hpos : 0 < cell.content.width := by
        rw [← hwidth]
        exact Nat.pos_of_ne_zero hwne
      have hoverlap : ¬ ByteRange.disjoint ⟨address, cell.content.width⟩
          ⟨view.origin.base + offset, value.width⟩ := by
        unfold ByteRange.disjoint ByteRange.stop
        dsimp only
        rw [haddr, ← hwidth]
        omega
      exact (write_overlap_breaks_preservation (step := step) hop hwne
        hoverlap hpreserve).elim

private theorem allocHeap_clears_overlapping_cell {pre post : State}
    {slot : Slot} {origin : Origin} {effect : Effect}
    {address : Nat} {cell : Cell}
    (hstep : Step pre (.allocHeap slot origin) (.ok post effect))
    (hcell : pre.storage address = some cell)
    (hoverlap : ¬ ByteRange.disjoint ⟨address, cell.content.width⟩
      ⟨origin.base, origin.requested⟩) :
    post.storage address = none := by
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
      dsimp only
      by_cases hinside : origin.base ≤ address ∧
          address < origin.base + origin.requested
      · exact clearStorageRange_inside hinside
      · exact clearStorageRange_outside_some_overlap hinside hcell hoverlap

private theorem allocStack_clears_overlapping_cell {pre post : State}
    {origin : Origin} {effect : Effect} {address : Nat} {cell : Cell}
    (hstep : Step pre (.allocStack origin) (.ok post effect))
    (hcell : pre.storage address = some cell)
    (hoverlap : ¬ ByteRange.disjoint ⟨address, cell.content.width⟩
      ⟨origin.base, origin.requested⟩) :
    post.storage address = none := by
  cases hstep with
  | allocStack_ok hfit hfresh hframes hlock =>
      dsimp only
      by_cases hinside : origin.base ≤ address ∧
          address < origin.base + origin.requested
      · exact clearStorageRange_inside hinside
      · exact clearStorageRange_outside_some_overlap hinside hcell hoverlap

private theorem write_keeps_values_and_independent_copy
    {state post : State} {view : View} {offset byteCount : Nat}
    {value : Value} {effect : Effect} {old : View}
    {copyAddr : Nat} {copyCell : Cell}
    (hwrite : Step state (.write view offset byteCount value) (.ok post effect))
    (hvalues : Value.pointer old ∈ state.values)
    (hcopy : state.storage copyAddr = some copyCell)
    (hcopyContent : copyCell.content = .pointer old)
    (hnot : copyAddr ≠ view.origin.base + offset)
    (hdisj : ByteRange.disjoint ⟨copyAddr, copyCell.content.width⟩
      ⟨view.origin.base + offset, byteCount⟩) :
    Value.pointer old ∈ post.values ∧ post.storage copyAddr = some copyCell ∧
      copyCell.content = .pointer old := by
  have hvals := (write_preserves_objects hwrite).2.2.2
  refine ⟨?_, ?_, hcopyContent⟩
  · rw [hvals]
    exact hvalues
  · have hother := write_storage_other hwrite hnot (by
      intro oldCell hOld
      have hEq : oldCell = copyCell := by
        rw [hcopy] at hOld
        exact (Option.some.inj hOld).symm
      rw [hEq]
      exact hdisj)
    rw [hother, hcopy]

private theorem overwrite_cannot_revive_dead_token {state post : State}
    {wview : View} {offset byteCount : Nat} {value : Value} {effect : Effect}
    {token : Token} (hdead : ¬ live state.locks token)
    (hwrite : Step state (.write wview offset byteCount value) (.ok post effect)) :
    ¬ live post.locks token := by
  rw [write_preserves_locks hwrite]
  exact hdead

private theorem write_suffix_preserves_storage
    {writePre writePost final : State} {wview : View} {woffset byteCount : Nat}
    {wvalue : Value} {weffect : Effect} {suffix : List HistoryStep}
    (hwrite : Step writePre (.write wview woffset byteCount wvalue)
      (.ok writePost weffect))
    (hsuffix : RevTrace writePost final suffix)
    (hpres : ∀ item ∈ suffix,
      item.PreservesCellAt (wview.origin.base + woffset) wvalue.width) :
    final.storage (wview.origin.base + woffset) =
      some { owner := wview.identity, content := wvalue } := by
  exact revTrace_preserves_cell hsuffix (write_stores_cell hwrite) hpres

private theorem preserved_write_read_succeeds
    {writePre writePost pre : State} {wview : View} {woffset byteCount : Nat}
    {wvalue : Value} {weffect : Effect} {suffix : List HistoryStep}
    {readView : View} {offset : Nat} {expected : ReadKind}
    (hwrite : Step writePre (.write wview woffset byteCount wvalue)
      (.ok writePost weffect))
    (hsuffix : RevTrace writePost pre suffix)
    (hpres : ∀ item ∈ suffix,
      item.PreservesCellAt (wview.origin.base + woffset) wvalue.width)
    (haddr : wview.origin.base + woffset = readView.origin.base + offset)
    (havail : pointerAvailable pre readView)
    (haccess : accessOK pre readView offset byteCount)
    (hpositive : 0 < byteCount)
    (hwidth : wvalue.width = byteCount)
    (hkind : wvalue.readKind = expected) :
    ∃ post' effect',
      Step pre (.read readView offset byteCount expected) (.ok post' effect') ∧
        effect' = Effect.read readView offset byteCount wvalue := by
  have hstored := write_suffix_preserves_storage hwrite hsuffix hpres
  have hcell : pre.storage (readView.origin.base + offset) =
      some { owner := wview.identity, content := wvalue } := by
    rw [← haddr]
    exact hstored
  refine ⟨_, _, Step.read_ok (cell := { owner := wview.identity, content := wvalue })
    havail haccess hcell ?_ ?_ hpositive, ?_⟩
  · exact hwidth
  · exact hkind
  · rfl


/-! ## Typed read checks -/

private theorem read_success_constraints {state post : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hstep : Step state (.read view offset byteCount expected) (.ok post effect)) :
    ∃ cell : Cell,
      effect = Effect.read view offset byteCount cell.content ∧
      state.storage (view.origin.base + offset) = some cell ∧
      cell.content.width = byteCount ∧
      cell.content.readKind = expected ∧
      0 < byteCount := by
  cases hstep with
  | read_ok havail haccess hcell hwidth hkind hpositive =>
      exact ⟨_, rfl, hcell, hwidth, hkind, hpositive⟩

private theorem read_rejected_of_not_check {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hnot : ¬ ReadCheck state view offset byteCount expected) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount expected) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount expected) (.terminated code) := by
  constructor
  · intro post effect hstep
    cases hstep with
    | read_ok havail haccess hcell hwidth hkind hpositive =>
        exact hnot ⟨havail, haccess, hpositive, _, hcell, hwidth, hkind⟩
  · exact ⟨"read", Step.read_fail hnot⟩

private theorem read_kind_mismatch_fails {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hkind : cell.content.readKind ≠ expected) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount expected) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount expected) (.terminated code) := by
  apply read_rejected_of_not_check
  intro hcheck
  rcases hcheck with ⟨_, _, _, found, hfound, _, hfoundKind⟩
  rw [hcell] at hfound
  have hEq : cell = found := Option.some.inj hfound
  subst found
  exact hkind hfoundKind

private theorem read_width_mismatch_fails {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hwidth : cell.content.width ≠ byteCount) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount expected) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount expected) (.terminated code) := by
  apply read_rejected_of_not_check
  intro hcheck
  rcases hcheck with ⟨_, _, _, found, hfound, hfoundWidth, _⟩
  rw [hcell] at hfound
  have hEq : cell = found := Option.some.inj hfound
  subst found
  exact hwidth hfoundWidth

private theorem read_missing_cell_fails {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hmissing : state.storage (view.origin.base + offset) = none) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount expected) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount expected) (.terminated code) := by
  apply read_rejected_of_not_check
  intro hcheck
  rcases hcheck with ⟨_, _, _, found, hfound, _, _⟩
  rw [hmissing] at hfound
  cases hfound

private theorem zero_width_read_no_success (state : State) (view : View)
    (offset : Nat) (expected : ReadKind) :
    (∀ post effect,
      ¬ Step state (.read view offset 0 expected) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset 0 expected) (.terminated code) :=
  read_rejected_of_not_check (by
    intro hcheck
    rcases hcheck with ⟨_, _, hpositive, _⟩
    omega)

private theorem read_expected_unique {state post1 post2 : State} {view : View}
    {offset byteCount : Nat} {expected1 expected2 : ReadKind}
    {effect1 effect2 : Effect}
    (h1 : Step state (.read view offset byteCount expected1) (.ok post1 effect1))
    (h2 : Step state (.read view offset byteCount expected2) (.ok post2 effect2)) :
    expected1 = expected2 ∧ effect1 = effect2 := by
  obtain ⟨cell1, he1, hcell1, _, hk1, _⟩ := read_success_constraints h1
  obtain ⟨cell2, he2, hcell2, _, hk2, _⟩ := read_success_constraints h2
  rw [hcell1] at hcell2
  have hcellEq : cell1 = cell2 := Option.some.inj hcell2
  subst cell2
  refine ⟨hk1.symm.trans hk2, ?_⟩
  rw [he1, he2]

private theorem read_succeeds_of_conditions {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (havailable : pointerAvailable state view)
    (haccess : accessOK state view offset byteCount)
    (hpositive : 0 < byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hwidth : cell.content.width = byteCount)
    (hkind : cell.content.readKind = expected) :
    ∃ post effect,
      Step state (.read view offset byteCount expected) (.ok post effect) ∧
        effect = Effect.read view offset byteCount cell.content ∧
        post = { state with values := cell.content :: state.values } :=
  ⟨_, _, Step.read_ok havailable haccess hcell hwidth hkind hpositive, rfl, rfl⟩

private theorem read_kind_slice_ne_of_bytes {s1 s2 : Stride}
    (h : s1.bytes ≠ s2.bytes) :
    ReadKind.slice s1 ≠ ReadKind.slice s2 := by
  intro heq
  have hs : s1 = s2 := by injection heq
  exact h (congrArg Stride.bytes hs)

private theorem read_kind_reference_ne_of_bytes {s1 s2 : Stride}
    (h : s1.bytes ≠ s2.bytes) :
    ReadKind.reference s1 ≠ ReadKind.reference s2 := by
  intro heq
  have hs : s1 = s2 := by injection heq
  exact h (congrArg Stride.bytes hs)

private theorem read_kind_distinct_shapes (stride : Stride) :
    ReadKind.scalar ≠ ReadKind.pointer ∧
      ReadKind.scalar ≠ ReadKind.slice stride ∧
      ReadKind.scalar ≠ ReadKind.reference stride ∧
      ReadKind.pointer ≠ ReadKind.scalar ∧
      ReadKind.pointer ≠ ReadKind.slice stride ∧
      ReadKind.pointer ≠ ReadKind.reference stride ∧
      ReadKind.slice stride ≠ ReadKind.scalar ∧
      ReadKind.slice stride ≠ ReadKind.pointer ∧
      ReadKind.slice stride ≠ ReadKind.reference stride ∧
      ReadKind.reference stride ≠ ReadKind.scalar ∧
      ReadKind.reference stride ≠ ReadKind.pointer ∧
      ReadKind.reference stride ≠ ReadKind.slice stride := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    intro heq <;> cases heq

private theorem read_kind_slice_ne_pointer (stride : Stride) :
    ReadKind.slice stride ≠ ReadKind.pointer := by
  intro heq
  cases heq

private theorem read_kind_pointer_ne_slice (stride : Stride) :
    ReadKind.pointer ≠ ReadKind.slice stride := by
  intro heq
  cases heq

private theorem stored_slice_rejects_pointer_request {state : State} {view : View}
    {offset byteCount : Nat} {stride : Stride} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hstoreKind : cell.content.readKind = .slice stride) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount .pointer) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount .pointer) (.terminated code) :=
  read_kind_mismatch_fails hcell (by
    rw [hstoreKind]
    exact read_kind_slice_ne_pointer stride)

private theorem stored_pointer_rejects_slice_request {state : State} {view : View}
    {offset byteCount : Nat} {stride : Stride} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hstoreKind : cell.content.readKind = .pointer) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount (.slice stride)) (.ok post effect)) ∧
      ∃ code,
        Step state (.read view offset byteCount (.slice stride)) (.terminated code) :=
  read_kind_mismatch_fails hcell (by
    rw [hstoreKind]
    exact read_kind_pointer_ne_slice stride)

private theorem stored_scalar_rejects_pointer_request {state : State} {view : View}
    {offset byteCount : Nat} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hstoreKind : cell.content.readKind = .scalar) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount .pointer) (.ok post effect)) ∧
      ∃ code, Step state (.read view offset byteCount .pointer) (.terminated code) :=
  read_kind_mismatch_fails hcell (by
    rw [hstoreKind]
    intro heq
    cases heq)

private theorem stored_slice_rejects_different_stride_request
    {state : State} {view : View} {offset byteCount : Nat}
    {storedStride requestedStride : Stride} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hbytes : storedStride.bytes ≠ requestedStride.bytes)
    (hstoreKind : cell.content.readKind = .slice storedStride) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount (.slice requestedStride))
        (.ok post effect)) ∧
      ∃ code,
        Step state (.read view offset byteCount (.slice requestedStride))
          (.terminated code) :=
  read_kind_mismatch_fails hcell (by
    rw [hstoreKind]
    exact read_kind_slice_ne_of_bytes hbytes)

private theorem stored_reference_rejects_different_stride_request
    {state : State} {view : View} {offset byteCount : Nat}
    {storedStride requestedStride : Stride} {cell : Cell}
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hbytes : storedStride.bytes ≠ requestedStride.bytes)
    (hstoreKind : cell.content.readKind = .reference storedStride) :
    (∀ post effect,
      ¬ Step state (.read view offset byteCount (.reference requestedStride))
        (.ok post effect)) ∧
      ∃ code,
        Step state (.read view offset byteCount (.reference requestedStride))
          (.terminated code) :=
  read_kind_mismatch_fails hcell (by
    rw [hstoreKind]
    exact read_kind_reference_ne_of_bytes hbytes)

private theorem scalar_write_read_roundtrip {state post : State} {view : View}
    {offset byteCount width bits : Nat} {effect : Effect}
    (hwrite : Step state (.write view offset byteCount (.scalar width bits))
      (.ok post effect))
    (havail : pointerAvailable post view)
    (haccess : accessOK post view offset byteCount) :
    ∃ post' effect',
      Step post (.read view offset byteCount .scalar) (.ok post' effect') ∧
        effect' = Effect.read view offset byteCount (.scalar width bits) := by
  simpa [Value.readKind] using read_after_write_succeeds hwrite havail haccess

private theorem pointer_write_read_roundtrip {state post : State} {dst : View}
    {offset byteCount : Nat} {origin : Origin} {token : Token}
    {dataAt pOffset extent : Nat} {fields : fullPointerFieldsFit32 pOffset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {effect : Effect}
    (hwrite : Step state (.write dst offset byteCount
      (.pointer (.pointer origin token dataAt pOffset extent fields authorized)))
      (.ok post effect))
    (havail : pointerAvailable post dst)
    (haccess : accessOK post dst offset byteCount) :
    ∃ post' effect',
      Step post (.read dst offset byteCount .pointer) (.ok post' effect') ∧
        effect' = Effect.read dst offset byteCount
          (.pointer (.pointer origin token dataAt pOffset extent fields authorized)) := by
  simpa [Value.readKind] using read_after_write_succeeds hwrite havail haccess

private theorem slice_write_read_roundtrip {state post : State} {dst : View}
    {offset byteCount : Nat} {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes } origin.userRange}
    {effect : Effect}
    (hwrite : Step state (.write dst offset byteCount
      (.pointer (.slice origin token stride start length authorized)))
      (.ok post effect))
    (havail : pointerAvailable post dst)
    (haccess : accessOK post dst offset byteCount) :
    ∃ post' effect',
      Step post (.read dst offset byteCount (.slice stride)) (.ok post' effect') ∧
        effect' = Effect.read dst offset byteCount
          (.pointer (.slice origin token stride start length authorized)) := by
  simpa [Value.readKind] using read_after_write_succeeds hwrite havail haccess

private theorem reference_write_read_roundtrip {state post : State} {dst : View}
    {offset byteCount : Nat} {origin : Origin} {token : Token}
    {stride : Stride} {refOffset : Nat}
    {authorized : Within { start := refOffset, extent := stride.bytes } origin.userRange}
    {effect : Effect}
    (hwrite : Step state (.write dst offset byteCount
      (.pointer (.reference origin token stride refOffset authorized)))
      (.ok post effect))
    (havail : pointerAvailable post dst)
    (haccess : accessOK post dst offset byteCount) :
    ∃ post' effect',
      Step post (.read dst offset byteCount (.reference stride)) (.ok post' effect') ∧
        effect' = Effect.read dst offset byteCount
          (.pointer (.reference origin token stride refOffset authorized)) := by
  simpa [Value.readKind] using read_after_write_succeeds hwrite havail haccess


/-! ## Legal allocation setup and partial-overwrite witness -/

private def witnessSlot : Slot := ⟨0, by decide⟩

private def witnessOrigin : Origin :=
  { base := 8192, requested := 24, capacity := 24,
    requested_le_capacity := by decide }

private theorem witness_fit : fitsExtent32 witnessOrigin.requested := by
  simp [witnessOrigin, fitsExtent32, FAT_MAX_EXTENT_BYTES]

private theorem witness_fresh : FreshOrigin initialState witnessOrigin := by
  intro object hmem
  simp [initialState] at hmem
  cases hmem
  constructor
  · intro heq
    have hbase : witnessOrigin.base = staticObject.origin.base :=
      congrArg Origin.base heq
    simp [witnessOrigin, staticObject, staticOrigin] at hbase
  · simp [OriginsDisjoint, witnessOrigin, staticObject, staticOrigin]

private def witnessKey1 : Key := ⟨1, by unfold KEY_LIMIT; decide⟩

private def witnessKey2 : Key := ⟨2, by unfold KEY_LIMIT; decide⟩

private def witnessHeap1 : HeapLocks :=
  setSlot initialHeapLocks witnessSlot (.inUse witnessKey1)

private def witnessHeap2 : HeapLocks :=
  setSlot witnessHeap1 witnessSlot (.free witnessKey2)

private def witnessToken : HeapToken :=
  { slot := witnessSlot, key := witnessKey1 }

private theorem witness_advance_first : advance firstKey = some witnessKey1 := by
  unfold advance firstKey witnessKey1
  rw [dite_eq_left (by unfold KEY_LIMIT; decide)]

private theorem witness_advance_key1 : advance witnessKey1 = some witnessKey2 := by
  unfold advance witnessKey1 witnessKey2
  rw [dite_eq_left (by unfold KEY_LIMIT; decide)]

private theorem witness_issue_alloc :
    issue initialState.locks.heap witnessSlot = some (witnessHeap1, witnessToken) := by
  unfold issue
  rw [show initialState.locks.heap = initialHeapLocks from rfl]
  dsimp only [initialHeapLocks]
  change (match advance firstKey with
    | some next => some (setSlot initialHeapLocks witnessSlot (.inUse next),
        { slot := witnessSlot, key := next })
    | none => none) = some (witnessHeap1, witnessToken)
  rw [witness_advance_first]
  rfl

private theorem witness_release_alloc :
    release witnessHeap1 witnessToken = some witnessHeap2 := by
  have hslot : witnessHeap1 witnessToken.slot = .inUse witnessKey1 := by
    simp [witnessHeap1, witnessToken, setSlot]
  unfold release
  rw [hslot]
  have hcond : (SlotState.inUse witnessKey1).key = witnessToken.key := rfl
  rw [ite_eq_left hcond]
  unfold witnessHeap2
  change (match advance witnessKey1 with
    | some next => some (setSlot witnessHeap1 witnessToken.slot (SlotState.free next))
    | none => none) = some (setSlot witnessHeap1 witnessSlot (.free witnessKey2))
  rw [witness_advance_key1]
  rfl

private theorem witnessFields : fullPointerFieldsFit32 0 24 :=
  ⟨Nat.zero_le _, witness_fit⟩

private theorem witnessAuthorized :
    Within { start := 0, extent := 24 } witnessOrigin.userRange :=
  within_refl _

private def witnessView : View :=
  initialHeapView witnessOrigin witnessToken witness_fit

private theorem witness_view_shape :
    witnessView = View.pointer witnessOrigin (.heap witnessToken) 0 0 24
      witnessFields witnessAuthorized := by
  unfold witnessView initialHeapView initialView witnessOrigin
  rfl

private theorem witness_view_token : witnessView.token = .heap witnessToken := rfl

private theorem witness_view_rootOffset : witnessView.rootOffset = 0 := rfl

private theorem witness_access24 : witnessView.accessOK 0 24 := by
  unfold witnessView initialHeapView initialView View.accessOK
  refine ⟨rfl, ?_⟩
  unfold inBounds
  refine ⟨by decide, by decide, ?_⟩
  unfold addressSpanFits64 addressFits64 U64_LIMIT
  simp [witnessOrigin]

private theorem witness_allocated_setup :
    ∃ (pre : State) (allocStep : HistoryStep),
      RevTrace initialState pre [allocStep] ∧ Reachable pre ∧
      pre.values[0]? = some (.pointer witnessView) ∧
      pre.locks.heap = witnessHeap1 ∧
      pre.locks = { initialState.locks with heap := witnessHeap1 } ∧
      live pre.locks witnessView.token ∧
      accessOK pre witnessView 0 24 := by
  let pre : State :=
    { initialState with
        locks := { initialState.locks with heap := witnessHeap1 }
        objects := initialHeapObject witnessOrigin witnessToken :: initialState.objects
        activeObjects := initialHeapObject witnessOrigin witnessToken :: initialState.activeObjects
        values := Value.pointer witnessView :: initialState.values
        storage := clearStorageRange initialState.storage witnessOrigin.base witnessOrigin.requested }
  let allocStep : HistoryStep :=
    { pre := initialState, op := .allocHeap witnessSlot witnessOrigin, inputs := [],
      post := pre, effect := .allocateHeap witnessOrigin (.heap witnessToken) }
  have halloc : Step initialState (.allocHeap witnessSlot witnessOrigin)
      (.ok pre (.allocateHeap witnessOrigin (.heap witnessToken))) :=
    Step.allocHeap_ok witness_fit witness_fresh witness_issue_alloc
  have hresAlloc : ResolvedOp initialState (.allocHeap witnessSlot witnessOrigin) [] :=
    ResolvedOp.allocHeap witnessSlot witnessOrigin
  have hvalidAlloc : allocStep.Valid := ⟨hresAlloc, halloc⟩
  have htraceAlloc : RevTrace initialState pre [allocStep] :=
    RevTrace.cons (RevTrace.nil) hvalidAlloc rfl rfl
  have hreachPre : Reachable pre := Reachable.ok Reachable.initial halloc
  have hval0 : pre.values[0]? = some (.pointer witnessView) := by
    simp [pre]
  have hlocks : pre.locks = { initialState.locks with heap := witnessHeap1 } := rfl
  have hheap : pre.locks.heap = witnessHeap1 := rfl
  have hlive : live pre.locks witnessView.token := by
    have h : heapLive witnessHeap1 witnessToken := issue_live witness_issue_alloc
    simpa [pre, witnessView, initialHeapView, initialView, live, View.token,
      witness_view_token] using h
  have haccess : accessOK pre witnessView 0 24 := ⟨hlive, witness_access24⟩
  exact ⟨pre, allocStep, htraceAlloc, hreachPre, hval0, hheap, hlocks, hlive, haccess⟩

/-- A concrete legal derivation from `initialState`: allocation, a successful
full pointer write and read, a one-byte write at internal offset 1 that
invalidates the old cell, rejection of the old read, then a fresh full write
and successful read. -/
private def witnessStride : Stride := ⟨1, by decide, by decide⟩

private theorem short_write_rejects_old_read_then_full_write_restores :
    ∃ (pre postFull1 postPartial postFull2 _final : State) (view : View)
      (events : List HistoryStep)
      (fullEff1 beforeReadEff partialEff fullEff2 readEff : Effect),
      events ≠ [] ∧ RevTrace initialState pre events ∧ Reachable pre ∧
      pre.values[0]? = some (.pointer view) ∧
      Step pre (.write view 0 24 (.pointer view)) (.ok postFull1 fullEff1) ∧
      (∃ beforeReadState,
        Step postFull1 (.read view 0 24 .pointer) (.ok beforeReadState beforeReadEff) ∧
          beforeReadEff = Effect.read view 0 24 (.pointer view)) ∧
      (∃ afterFullPost sliceView,
        sliceView.origin = view.origin ∧ sliceView.token = view.token ∧
        Step postFull1 (.derive view (.pointerToSlice witnessStride))
          (.ok afterFullPost (.derive view sliceView)) ∧
          Step afterFullPost (.write sliceView 1 1 (.scalar 1 0))
            (.ok postPartial partialEff)) ∧
      ¬ StepSucceeds postPartial (.read view 0 24 .pointer) ∧
      (∃ code, Step postPartial (.read view 0 24 .pointer) (.terminated code)) ∧
      Step postPartial (.write view 0 24 (.pointer view)) (.ok postFull2 fullEff2) ∧
      ∃ finalState,
        Step postFull2 (.read view 0 24 .pointer) (.ok finalState readEff) ∧
        readEff = Effect.read view 0 24 (.pointer view) := by
  rcases witness_allocated_setup with
    ⟨pre, allocStep, htrace, hreach, hval0, hheap, hlocks, hlive, haccess⟩
  let view : View := witnessView
  have havail : pointerAvailable pre view :=
    Or.inl (List.mem_of_getElem? (by simpa [view] using hval0))
  have hviewAccess24 : view.accessOK 0 24 := by simpa [view] using witness_access24
  have haccessPre : accessOK pre view 0 24 := ⟨hlive, hviewAccess24⟩
  let fullValue : Value := .pointer view
  have hfullWidth : fullValue.width = 24 := by
    simp [fullValue, view, witnessView, initialHeapView, initialView, Value.width,
      View.storageWidth, POINTER_BYTES]
  let fullCell : Cell := { owner := view.identity, content := fullValue }
  let postFull1 : State :=
    { pre with storage := setStorageAt pre.storage (view.origin.base + 0) fullCell }
  have hfullWrite1 : Step pre (.write view 0 24 fullValue)
      (.ok postFull1 (.write view 0 24 fullValue)) :=
    Step.write_ok havail havail hfullWidth (by decide) haccessPre
  have hvalsPostFull1 : postFull1.values = pre.values :=
    (write_preserves_objects hfullWrite1).2.2.2
  have havailPostFull1 : pointerAvailable postFull1 view :=
    Or.inl (by rw [hvalsPostFull1]; exact List.mem_of_getElem? (by simpa [view] using hval0))
  have hlivePostFull1 : live postFull1.locks view.token := by
    rw [write_preserves_locks hfullWrite1]
    simpa [view] using hlive
  have haccessPostFull1 : accessOK postFull1 view 0 24 :=
    ⟨hlivePostFull1, hviewAccess24⟩
  have hreadBefore :
      ∃ beforeReadState beforeReadEff,
        Step postFull1 (.read view 0 24 .pointer) (.ok beforeReadState beforeReadEff) ∧
          beforeReadEff = Effect.read view 0 24 (.pointer view) := by
    rcases read_after_write_succeeds hfullWrite1 havailPostFull1 haccessPostFull1 with
      ⟨state', effect', hstep, heffect⟩
    refine ⟨state', effect', ?_, ?_⟩
    · simpa [fullValue, view, witnessView, initialHeapView, initialView, Value.readKind] using hstep
    · simpa [fullValue] using heffect
  let stride1 : Stride := witnessStride
  have hbounds0 : inBounds (witnessOrigin.base + 0) 0 witnessOrigin.requested 0 := by
    unfold inBounds witnessOrigin
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    constructor <;> simp
  have hconvExists : ∃ sliceView : View, fullPointerToSlice witnessView stride1 = some sliceView := by
    unfold witnessView initialHeapView initialView fullPointerToSlice
    dsimp only
    rw [dite_eq_left hbounds0]
    exact ⟨_, rfl⟩
  rcases hconvExists with ⟨sliceView, hsliceConv⟩
  have hptr : witnessView = View.pointer witnessOrigin (.heap witnessToken) 0 0 24
      witnessFields witnessAuthorized := witness_view_shape
  rw [hptr] at hsliceConv
  rcases fullPointerToSlice_result hsliceConv with ⟨sAuth, hsliceEq⟩
  have hsliceToken : sliceView.token = view.token := by
    rw [hsliceEq]
    rw [show view = witnessView from rfl, witness_view_token]
    rfl
  have hsliceOrigin : sliceView.origin = witnessOrigin := by
    rw [hsliceEq]
    rfl
  have hsliceOriginEq : sliceView.origin = view.origin := by
    rw [hsliceOrigin]
    rw [show view = witnessView from rfl]
    rfl
  have hsliceOriginBase : sliceView.origin.base = view.origin.base := by
    rw [hsliceOriginEq]
  have hsliceAccess : sliceView.accessOK 1 1 := by
    rw [hsliceEq]
    unfold View.accessOK
    refine ⟨by decide, ?_⟩
    simp [stride1, witnessStride]
  have hsliceLiveDerived : live postFull1.locks sliceView.token := by
    rw [hsliceToken]
    exact hlivePostFull1
  have hderive : applyDerivation postFull1.locks view (.pointerToSlice stride1) = some sliceView := by
    simpa [applyDerivation, view, witness_view_shape] using hsliceConv
  let derivedState : State :=
    { postFull1 with values := .pointer sliceView :: postFull1.values }
  have hderiveStep : Step postFull1 (.derive view (.pointerToSlice stride1))
      (.ok derivedState (.derive view sliceView)) :=
    Step.derive_ok havailPostFull1 hderive
  have havailSliceDerived :
      pointerAvailable derivedState sliceView :=
    Or.inl (by simp [derivedState])
  have hliveSliceDerived :
      live derivedState.locks sliceView.token := by
    simpa [derivedState] using hsliceLiveDerived
  have haccessSliceDerived :
      accessOK derivedState sliceView 1 1 :=
    ⟨hliveSliceDerived, hsliceAccess⟩
  let newCell : Cell := { owner := sliceView.identity, content := .scalar 1 0 }
  let postPartial : State :=
    { derivedState with
        storage := setStorageAt derivedState.storage
          (sliceView.origin.base + 1) newCell }
  have hpartialWrite :
      Step derivedState (.write sliceView 1 1
        (.scalar 1 0)) (.ok postPartial (.write
          sliceView 1 1 (.scalar 1 0))) :=
    Step.write_ok havailSliceDerived trivial rfl (by decide) haccessSliceDerived
  have hfullCell : postFull1.storage (view.origin.base + 0) =
      some ({ owner := view.identity, content := fullValue } : Cell) :=
    write_stores_cell hfullWrite1
  have hderivedStorage : derivedState.storage (view.origin.base + 0) =
      some ({ owner := view.identity, content := fullValue } : Cell) := hfullCell
  have htargetNe : view.origin.base + 0 ≠
      sliceView.origin.base + 1 := by
    rw [hsliceOriginBase]
    omega
  have hfullCellWidth : ({ owner := view.identity, content := fullValue } : Cell).content.width = 24 := by
    simp [fullValue, view, witnessView, initialHeapView, initialView, Value.width,
      View.storageWidth, POINTER_BYTES]
  have hnewWidth : newCell.content.width ≠ 0 := by
    simp [newCell, Value.width]
  have hnewCellWidth : newCell.content.width = 1 := by
    simp [newCell, Value.width]
  have hoverlap :
      ¬ ByteRange.disjoint
        ⟨view.origin.base + 0, ({ owner := view.identity, content := fullValue } : Cell).content.width⟩
        ⟨sliceView.origin.base + 1, newCell.content.width⟩ := by
    rw [hfullCellWidth, hnewCellWidth, hsliceOriginBase]
    unfold ByteRange.disjoint ByteRange.stop
    dsimp only
    omega
  have hpartialOldNone : postPartial.storage (view.origin.base + 0) = none := by
    have h := setStorageAt_other_some_overlap (storage := derivedState.storage)
      (address := sliceView.origin.base + 1)
      (index := view.origin.base + 0) (cell := newCell)
      (old := { owner := view.identity, content := fullValue })
      hnewWidth htargetNe hderivedStorage hoverlap
    simpa [postPartial] using h
  have hnotRead : ¬ StepSucceeds postPartial (.read view 0 24 .pointer) := by
    have h := (read_missing_cell_fails (state := postPartial) (view := view)
      (offset := 0) (byteCount := 24) (expected := .pointer) hpartialOldNone).1
    intro hsucc
    rcases hsucc with ⟨st, ef, hs⟩
    exact h st ef hs
  have hterminated : ∃ code, Step postPartial (.read view 0 24 .pointer) (.terminated code) :=
    (read_missing_cell_fails (state := postPartial) (view := view)
      (offset := 0) (byteCount := 24) (expected := .pointer) hpartialOldNone).2
  have hmemPre : Value.pointer view ∈ pre.values :=
    List.mem_of_getElem? (by simpa [view] using hval0)
  have hmemPostFull1 : Value.pointer view ∈ postFull1.values := by
    rw [hvalsPostFull1]
    exact hmemPre
  have hmemPartial : Value.pointer view ∈ postPartial.values :=
    List.mem_cons_of_mem _ hmemPostFull1
  have havailPartial : pointerAvailable postPartial view := Or.inl hmemPartial
  have hlivePartial : live postPartial.locks view.token := by
    have hlocksEq : postPartial.locks = pre.locks := rfl
    rw [hlocksEq]
    simpa [view] using hlive
  have haccessPartial : accessOK postPartial view 0 24 :=
    ⟨hlivePartial, hviewAccess24⟩
  let postFull2 : State :=
    { postPartial with storage := setStorageAt postPartial.storage (view.origin.base + 0) fullCell }
  have hfullWrite2 : Step postPartial (.write view 0 24 fullValue)
      (.ok postFull2 (.write view 0 24 fullValue)) :=
    Step.write_ok havailPartial havailPartial hfullWidth (by decide) haccessPartial
  have hvalsPostFull2 : postFull2.values = postPartial.values :=
    (write_preserves_objects hfullWrite2).2.2.2
  have havailPostFull2 : pointerAvailable postFull2 view :=
    Or.inl (by rw [hvalsPostFull2]; exact hmemPartial)
  have hlivePostFull2 : live postFull2.locks view.token := by
    rw [write_preserves_locks hfullWrite2]
    exact hlivePartial
  have haccessPostFull2 : accessOK postFull2 view 0 24 :=
    ⟨hlivePostFull2, hviewAccess24⟩
  rcases read_after_write_succeeds hfullWrite2 havailPostFull2 haccessPostFull2 with
    ⟨finalState, readEff, hreadFinal, heffectFinal⟩
  rcases hreadBefore with ⟨beforeReadState, beforeReadEff, hreadStep, hreadEffect⟩
  refine ⟨pre, postFull1, postPartial, postFull2, finalState, view,
    [allocStep], .write view 0 24 fullValue, beforeReadEff,
    .write sliceView 1 1 (.scalar 1 0), .write view 0 24 fullValue, readEff,
    by simp, htrace, hreach, by simpa [view] using hval0, ?_, ?_, ?_, hnotRead,
    ?_, hfullWrite2, ⟨finalState, ?_, ?_⟩⟩
  · simpa [fullValue, view] using hfullWrite1
  · exact ⟨beforeReadState, hreadStep, hreadEffect⟩
  · exact ⟨derivedState, sliceView, hsliceOriginEq, hsliceToken,
      by simpa [stride1] using hderiveStep, hpartialWrite⟩
  · simpa [postPartial] using hterminated
  · simpa [fullValue, view, witnessView, initialHeapView, initialView, Value.readKind] using hreadFinal
  · simpa [fullValue] using heffectFinal

/-- A pointer read inherits the actual write input's root and full value; the
container cell owner is independent of the payload credential. -/
private theorem read_pointer_payload_root
    {start : State} {grants : List StaticGrant} {pre post : State}
    {older : List HistoryStep} {view : View} {result : View}
    {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
    (hcat : CatalogInitial start grants)
    (hprefix : RevTrace start pre older)
    (hread : Step pre (.read view offset byteCount expected) (.ok post effect))
    (heffect : effect = Effect.read view offset byteCount (.pointer result)) :
    ∃ (writeStep : HistoryStep) (wview : View) (woffset : Nat)
      (wvalue : Value) (root : View),
      writeStep ∈ older ∧
      writeStep.op = .write wview woffset byteCount wvalue ∧
      wvalue = .pointer result ∧
      wvalue.readKind = expected ∧
      RootOrigin grants root ∧ SameChain root result := by
  rcases read_step_has_complete_write_source hcat hprefix hread with
    ⟨suffix, olderWrite, writeStep, writePre, writePost, wview, woffset,
      wbyteCount, wvalue, address, cell, hmem, hpre, hpost, hvalid, hop,
      haddr, haddrRead, hbw, hkind, hwidth, hcontent, hreadEffect,
      hcell, htrace, hpreserve, hEvents⟩
  have hvalEq : wvalue = .pointer result := by
    have h1 : Effect.read view offset byteCount wvalue =
        Effect.read view offset byteCount (.pointer result) := by
      rw [← hreadEffect, heffect]
    cases h1
    rfl
  have hcellContent : cell.content = .pointer result := by
    rw [← hcontent, hvalEq]
  rcases trace_storage_pointer_root hcat hprefix hcell hcellContent with
    ⟨root, hroot, hsame⟩
  refine ⟨writeStep, wview, woffset, wvalue, root, hmem, ?_, hvalEq, hkind,
    hroot, hsame⟩
  rw [← hbw]
  exact hop

private theorem cell_owner_payload_token_independent :
    ∃ (_address : Nat) (cell : Cell) (payload : View),
      cell.owner ≠ payload.identity ∧ cell.content = .pointer payload := by
  let origin : Origin :=
    { base := 0, requested := 0, capacity := 0, requested_le_capacity := Nat.le_refl 0 }
  have hfields : fullPointerFieldsFit32 0 0 := by
    constructor
    · unfold fitsOffset32 FAT_MAX_EXTENT_BYTES; decide
    · unfold fitsExtent32 FAT_MAX_EXTENT_BYTES; decide
  have hauth : Within { start := 0, extent := 0 } origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    constructor <;> decide
  let payload : View := View.pointer origin (.static .env firstKey) 0 0 0 hfields hauth
  let container : View := View.pointer origin (.static .literal firstKey) 0 0 0 hfields hauth
  let cell : Cell := { owner := container.identity, content := .pointer payload }
  refine ⟨0, cell, payload, ?_, rfl⟩
  intro hEq
  have htok := congrArg ObjectId.token hEq
  simp [cell, container, payload, View.identity] at htok
  cases htok

/-! ## Field layout, initialization and whole-value copying -/

private def ByteRange.shift (offset : Nat) (range : ByteRange) : ByteRange :=
  { start := offset + range.start, extent := range.extent }

private theorem byteRange_within_shift {offset : Nat} {inner outer : ByteRange}
    (h : Within inner outer) :
    Within (inner.shift offset) (outer.shift offset) := by
  simp only [ByteRange.shift, Within, ByteRange.stop] at h ⊢
  omega

private theorem byteRange_disjoint_shift {offset : Nat} {a b : ByteRange}
    (h : a.disjoint b) : (a.shift offset).disjoint (b.shift offset) := by
  simp only [ByteRange.shift, ByteRange.disjoint, ByteRange.stop] at h ⊢
  omega

private theorem byteRange_disjoint_of_within {a A b B : ByteRange}
    (ha : Within a A) (hb : Within b B) (hd : A.disjoint B) :
    a.disjoint b := by
  simp only [ByteRange.disjoint, ByteRange.stop] at hd ⊢
  simp only [Within, ByteRange.stop] at ha hb
  rcases hd with hzero | hzero | hle | hle <;> omega

private def slotBytes (base : Nat) (stride : Stride) (index : Nat) : ByteRange :=
  { start := base + index * stride.bytes, extent := stride.bytes }

private theorem slotBytes_within_array (base : Nat) (stride : Stride) (count i : Nat)
    (hi : i < count) :
    Within (slotBytes base stride i) { start := base, extent := count * stride.bytes } := by
  unfold Within ByteRange.stop slotBytes
  dsimp only
  have hpos := stride.positive
  have hmul : i * stride.bytes < count * stride.bytes :=
    Nat.mul_lt_mul_of_pos_right hi hpos
  have hle : i * stride.bytes + stride.bytes ≤ count * stride.bytes := by
    have hsucc : (i + 1) * stride.bytes ≤ count * stride.bytes :=
      Nat.mul_le_mul_right stride.bytes (Nat.succ_le_of_lt hi)
    have hstep : (i + 1) * stride.bytes = i * stride.bytes + stride.bytes := by
      rw [Nat.succ_mul]
    rw [hstep] at hsucc
    exact hsucc
  constructor <;> omega

private def fieldBytes (base : Nat) (stride : Stride) (layout : FieldLayout)
    (baseOffset index : Nat) : ByteRange :=
  { start := base + index * stride.bytes + baseOffset + layout.fieldOffset,
    extent := layout.field.bytes }

private structure FieldProjection where
  base : Nat
  stride : Stride
  layout : FieldLayout
  baseOffset : Nat
  index : Nat
  expected : ReadKind
  branch : Nat
  alignment : Nat

private def FieldProjection.range (p : FieldProjection) : ByteRange :=
  fieldBytes p.base p.stride p.layout p.baseOffset p.index

private def FieldProjection.address (p : FieldProjection) : Nat :=
  (fieldBytes p.base p.stride p.layout p.baseOffset p.index).start

private def FieldProjection.byteCount (p : FieldProjection) : Nat :=
  p.layout.field.bytes

private def FieldProjection.Compatible (source target : FieldProjection) : Prop :=
  source.expected = target.expected ∧ source.byteCount = target.byteCount

private def AlignedAddress (address alignment : Nat) : Prop :=
  alignment = 0 ∨ (0 < alignment ∧ address % alignment = 0)

private def FieldProjection.Aligned (p : FieldProjection) : Prop :=
  AlignedAddress p.address p.alignment

abbrev FieldProjection.Active (currentBranch : Nat) (p : FieldProjection) : Prop :=
  p.branch = currentBranch

private def FieldProjection.TargetObject (snapshot : State) (owner : ObjectId)
    (p : FieldProjection) : Prop :=
  ∃ object ∈ snapshot.objects,
    object.identity = owner ∧
    object.origin.base = p.base ∧
    object.origin.base ≤ p.address ∧
    p.address + p.layout.field.bytes ≤
      object.origin.base + object.origin.requested

private theorem fieldBytes_disjoint_of_relative_disjoint {base : Nat}
    {stride : Stride} {baseOffset index : Nat} {layout1 layout2 : FieldLayout}
    (hd : ByteRange.disjoint
      { start := layout1.fieldOffset, extent := layout1.field.bytes }
      { start := layout2.fieldOffset, extent := layout2.field.bytes }) :
    (fieldBytes base stride layout1 baseOffset index).disjoint
      (fieldBytes base stride layout2 baseOffset index) := by
  simp only [ByteRange.disjoint, ByteRange.stop, fieldBytes] at hd ⊢
  rcases hd with hzero | hzero | hle | hle
  · exact Or.inl hzero
  · exact Or.inr (Or.inl hzero)
  · exact Or.inr (Or.inr (Or.inl (by omega)))
  · exact Or.inr (Or.inr (Or.inr (by omega)))

private theorem fieldBytes_width_le_stride (stride : Stride)
    (layout : FieldLayout) (baseOffset : Nat)
    (hfitSlot : baseOffset + layout.base.bytes ≤ stride.bytes) :
    layout.field.bytes ≤ stride.bytes := by
  have hfits := layout.fits
  omega

private theorem fieldProjection_ranges_disjoint {base : Nat} {stride : Stride}
    {baseOffset index : Nat} {p q : FieldProjection}
    (hp : p.base = base ∧ p.stride = stride ∧ p.baseOffset = baseOffset ∧
      p.index = index)
    (hq : q.base = base ∧ q.stride = stride ∧ q.baseOffset = baseOffset ∧
      q.index = index)
    (hd : ByteRange.disjoint
      { start := p.layout.fieldOffset, extent := p.layout.field.bytes }
      { start := q.layout.fieldOffset, extent := q.layout.field.bytes }) :
    p.range.disjoint q.range := by
  obtain ⟨hb1, hs1, ho1, hi1⟩ := hp
  obtain ⟨hb2, hs2, ho2, hi2⟩ := hq
  change (fieldBytes p.base p.stride p.layout p.baseOffset p.index).disjoint
    (fieldBytes q.base q.stride q.layout q.baseOffset q.index)
  rw [hb1, hs1, ho1, hi1, hb2, hs2, ho2, hi2]
  exact fieldBytes_disjoint_of_relative_disjoint hd

private theorem fieldBytes_within_slot (base : Nat) (stride : Stride)
    (layout : FieldLayout) (baseOffset index : Nat) :
    Within (fieldBytes base stride layout baseOffset index)
      { start := base + index * stride.bytes + baseOffset,
        extent := layout.base.bytes } := by
  unfold fieldBytes Within ByteRange.stop
  dsimp only
  have h := layout.fits
  constructor <;> omega

private theorem fieldBytes_within_slotBytes (base : Nat) (stride : Stride)
    (layout : FieldLayout) (baseOffset index : Nat)
    (hfitSlot : baseOffset + layout.base.bytes ≤ stride.bytes) :
    Within (fieldBytes base stride layout baseOffset index)
      (slotBytes base stride index) := by
  unfold fieldBytes slotBytes Within ByteRange.stop
  dsimp only
  have h := layout.fits
  constructor <;> omega

private theorem fieldBytes_within_outer (base : Nat) (stride : Stride)
    (layout : FieldLayout) (baseOffset count index : Nat)
    (hfitSlot : baseOffset + layout.base.bytes ≤ stride.bytes) (hi : index < count) :
    Within (fieldBytes base stride layout baseOffset index)
      { start := base, extent := count * stride.bytes } := by
  have h1 := fieldBytes_within_slotBytes base stride layout baseOffset index hfitSlot
  have h2 := slotBytes_within_array base stride count index hi
  exact within_trans h1 h2

private theorem fieldProjection_within_outer {p : FieldProjection} {count : Nat}
    (hfitSlot : p.baseOffset + p.layout.base.bytes ≤ p.stride.bytes)
    (hi : p.index < count) :
    Within p.range { start := p.base, extent := count * p.stride.bytes } :=
  fieldBytes_within_outer p.base p.stride p.layout p.baseOffset count
    p.index hfitSlot hi

private theorem fieldBytes_disjoint (base : Nat) (stride : Stride)
    (layout : FieldLayout) (baseOffset i j : Nat)
    (hfitSlot : baseOffset + layout.base.bytes ≤ stride.bytes)
    (hne : i ≠ j) :
    (fieldBytes base stride layout baseOffset i).disjoint
      (fieldBytes base stride layout baseOffset j) := by
  have hwi := fieldBytes_within_slotBytes base stride layout baseOffset i hfitSlot
  have hwj := fieldBytes_within_slotBytes base stride layout baseOffset j hfitSlot
  have hd := strideRange_disjoint base stride.bytes hne
  exact byteRange_disjoint_of_within hwi hwj hd

private theorem padding_not_field_source {base : Nat} {stride : Stride}
    {layout : FieldLayout} {baseOffset index p : Nat}
    (hpad : p < base + index * stride.bytes + baseOffset + layout.fieldOffset ∨
      base + index * stride.bytes + baseOffset + layout.fieldOffset +
          layout.field.bytes ≤ p) :
    ¬ (fieldBytes base stride layout baseOffset index).contains p := by
  intro hcontains
  unfold ByteRange.contains ByteRange.stop fieldBytes at hcontains
  dsimp only at hcontains
  rcases hcontains with ⟨hlo, hhi⟩
  rcases hpad with hlt | hle <;> omega

private theorem padding_write_remains_physical_cell {pre post : State}
    {view : View} {offset byteCount : Nat} {value : Value} {effect : Effect}
    {base : Nat} {stride : Stride} {layout : FieldLayout}
    {baseOffset index p : Nat}
    (hpad : p < base + index * stride.bytes + baseOffset + layout.fieldOffset ∨
      base + index * stride.bytes + baseOffset + layout.fieldOffset +
          layout.field.bytes ≤ p)
    (hstep : Step pre (.write view offset byteCount value) (.ok post effect))
    (haddr : view.origin.base + offset = p) :
    ¬ (fieldBytes base stride layout baseOffset index).contains p ∧
      post.storage p = some { owner := view.identity, content := value } := by
  refine ⟨padding_not_field_source hpad, ?_⟩
  have hstore := write_stores_cell hstep
  rwa [haddr] at hstore

private theorem assume_init_no_new_source {m : SlotMemory} {i : Nat}
    (hnone : m.state.storage (m.slotAddr i) = none) :
    (markAssumeInit m i).state.storage (m.slotAddr i) = none := by
  rw [markAssumeInit_no_write m i |>.1]
  exact hnone

private theorem declare_writable_no_new_source {m : SlotMemory} {i : Nat}
    (hnone : m.state.storage (m.slotAddr i) = none) :
    (declareWritable m i).state.storage (m.slotAddr i) = none := by
  rw [declareWritable_no_write m i |>.1]
  exact hnone

private theorem missing_cell_not_readable {m : SlotMemory} {i : Nat}
    (hcell : m.state.storage (m.slotAddr i) = none) : ¬ m.readable i := by
  intro hr
  unfold SlotMemory.readable at hr
  rcases hr with ⟨_, _, cell, hStore, _⟩
  rw [hcell] at hStore
  cases hStore

private theorem new_round_storage_same (m : SlotMemory) :
    (newRound m).state.storage = m.state.storage := rfl

private theorem new_round_missing_not_readable {m : SlotMemory} {i : Nat}
    (hcell : m.state.storage (m.slotAddr i) = none) :
    ¬ (newRound m).readable i := by
  apply missing_cell_not_readable
  rw [new_round_storage_same]
  exact hcell

private theorem writeSlot_establishes_source {m : SlotMemory} {i : Nat} {v : Value}
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsource : ValueSourced m.state v) :
    ∃ cell, (writeSlot m i v).state.storage (m.slotAddr i) = some cell ∧
      cell.content = v ∧ cell.content.width = m.stride ∧
      (writeSlot m i v).readable i := by
  have hpos : 0 < v.width := by rw [hwidth]; exact m.stridePos
  refine ⟨{ owner := m.owner, content := v }, ?_, rfl, hwidth, ?_⟩
  · simpa [writeSlot] using writeSlot_storage_self m i v hpos
  · exact writeSlot_readable_self m i v hcap hwidth hsource

private theorem count_alone_not_fresh_source {m : SlotMemory} (hcap : 0 < m.cap)
    (hread : m.readable 0) :
    ∃ r : CallbackRun, r.result = .ok 1 ∧ r.before = m ∧
      CallbackValid r ∧ r.after.appendReady 1 ∧ ¬ r.thisCallFresh 1 :=
  count_alone_not_fresh hcap hread

private theorem initialState_storage_empty (address : Nat) :
    initialState.storage address = none := rfl

private theorem capacity_declaration_previous_round_no_source :
    ∃ (m : SlotMemory) (i : Nat),
      i < m.cap ∧ m.state.storage (m.slotAddr i) = none ∧ ¬ m.readable i ∧
      (newRound m).state.storage = m.state.storage ∧
      (markAssumeInit m i).state.storage = m.state.storage ∧
      (declareWritable m i).state.storage = m.state.storage ∧
      ¬ (newRound m).readable i := by
  refine ⟨emptyTwoSlot, 0, by decide, rfl, ?_, ?_, ?_, ?_, ?_⟩
  · exact missing_cell_not_readable (m := emptyTwoSlot) (i := 0) rfl
  · exact new_round_storage_same emptyTwoSlot
  · exact (markAssumeInit_no_write emptyTwoSlot 0).1
  · exact (declareWritable_no_write emptyTwoSlot 0).1
  · exact new_round_missing_not_readable (m := emptyTwoSlot) (i := 0) rfl

private theorem prior_round_readable_not_current_write :
    ∃ m : SlotMemory, m.readable 0 ∧ ¬ m.written 0 := by
  let m0 : SlotMemory := writeSlot emptyTwoSlot 0 (.scalar 1 0)
  have hread0 : m0.readable 0 :=
    writeSlot_readable_self emptyTwoSlot 0 (.scalar 1 0) (by decide) rfl trivial
  refine ⟨newRound m0, ?_, ?_⟩
  · exact (newRound_readable_iff m0 0).2 hread0
  · simp [newRound]

private theorem claim_initialized_no_storage_update (m : SlotMemory) (i : Nat) :
    (markAssumeInit m i).state.storage = m.state.storage ∧
      (declareWritable m i).state.storage = m.state.storage :=
  ⟨(markAssumeInit_no_write m i).1, (declareWritable_no_write m i).1⟩

/-- One whole-value copy component resolved from a pre-copy snapshot.  Both
source and target projections carry their own layout, field width, expected
representation kind and active branch; `Ready` binds each projection to the
actual stored cell/object and active branch supplied by the caller. -/
private structure CopyComponent where
  source : FieldProjection
  target : FieldProjection
  destOwner : ObjectId
  cell : Cell

private def CopyComponent.destInterval (c : CopyComponent) : ByteRange :=
  { start := c.target.address, extent := c.target.byteCount }

/-- A component is ready for active source and target branches when the
snapshot contains the cell at the source projection address, the cell width and
kind match the source projection, source and target projections are
representation-compatible, each projection is aligned, fitted and bound to its
registered object (source object derived from the cell owner, target object
from `destOwner`), and each projection's branch matches its active branch.
Live/access checks of the involved views remain the caller's operation-level
obligations; copying only updates addressed cells. -/
private structure CopyComponent.Ready (snapshot : State)
    (sourceBranch targetBranch : Nat) (c : CopyComponent) : Prop where
  stored : snapshot.storage c.source.address = some c.cell
  sourceWidth : c.cell.content.width = c.source.byteCount
  sourceKind : c.cell.content.readKind = c.source.expected
  compatible : c.source.Compatible c.target
  sourceActive : c.source.branch = sourceBranch
  targetActive : c.target.branch = targetBranch
  sourceAligned : c.source.Aligned
  sourceFit : c.source.baseOffset + c.source.layout.base.bytes ≤ c.source.stride.bytes
  sourceTarget : c.source.TargetObject snapshot c.cell.owner
  targetAligned : c.target.Aligned
  targetFit : c.target.baseOffset + c.target.layout.base.bytes ≤ c.target.stride.bytes
  targetObject : c.target.TargetObject snapshot c.destOwner

private theorem CopyComponent.ready_width {snapshot : State} {sourceBranch targetBranch : Nat}
    {c : CopyComponent} (h : c.Ready snapshot sourceBranch targetBranch) :
    c.cell.content.width = c.target.byteCount := by
  rw [h.sourceWidth]
  exact h.compatible.2

private theorem CopyComponent.ready_positive {snapshot : State} {sourceBranch targetBranch : Nat}
    {c : CopyComponent} (h : c.Ready snapshot sourceBranch targetBranch) :
    0 < c.cell.content.width := by
  rw [h.sourceWidth]
  simpa [FieldProjection.byteCount] using c.source.layout.field.positive

private theorem CopyComponent.ready_target_kind {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent}
    (h : c.Ready snapshot sourceBranch targetBranch) :
    c.cell.content.readKind = c.target.expected :=
  h.sourceKind.trans h.compatible.1

private theorem CopyComponent.target_cell_valid {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent} (hinv : Inv snapshot)
    (hready : c.Ready snapshot sourceBranch targetBranch) :
    CellValid snapshot c.target.address
      ({ owner := c.destOwner, content := c.cell.content } : Cell) := by
  rcases hready.targetObject with ⟨object, hmem, hident, hbase, hlo, hhi⟩
  have hwithin : CellWithinObject snapshot c.target.address
      ({ owner := c.destOwner, content := c.cell.content } : Cell) :=
    ⟨object, hmem, hident, hlo, by rw [CopyComponent.ready_width hready]; exact hhi⟩
  have hsource := hinv.storage c.source.address c.cell hready.stored
  exact ⟨hwithin, hsource.2⟩

private theorem CopyComponent.source_cell_valid {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent} (hinv : Inv snapshot)
    (hready : c.Ready snapshot sourceBranch targetBranch) :
    CellValid snapshot c.source.address c.cell ∧
      c.source.Aligned ∧ c.source.branch = sourceBranch ∧
      c.source.TargetObject snapshot c.cell.owner := by
  have hvalid := hinv.storage c.source.address c.cell hready.stored
  exact ⟨hvalid, hready.sourceAligned, hready.sourceActive, hready.sourceTarget⟩

private def applyCopyComponent (state : State) (c : CopyComponent) : State :=
  { state with
      storage := setStorageAt state.storage c.target.address
        ({ owner := c.destOwner, content := c.cell.content } : Cell) }

private def applyCopyComponents (state : State) :
    List CopyComponent → State
  | [] => state
  | c :: rest => applyCopyComponents (applyCopyComponent state c) rest

private theorem applyCopyComponent_self {state : State} {c : CopyComponent}
    (hpos : 0 < c.cell.content.width) :
    (applyCopyComponent state c).storage c.target.address =
      some { owner := c.destOwner, content := c.cell.content } := by
  unfold applyCopyComponent
  have hne : c.cell.content.width ≠ 0 := by omega
  exact setStorageAt_self (by simpa using hne)

private theorem applyCopyComponent_preserves_inv {state : State}
    {c : CopyComponent}
    (hinv : Inv state)
    (hvalid : CellValid state c.target.address
      ({ owner := c.destOwner, content := c.cell.content } : Cell)) :
    Inv (applyCopyComponent state c) := by
  have h := storageAt_preserves_inv hinv hvalid
  simpa [applyCopyComponent] using h

private theorem applyCopyComponents_objects (state : State)
    (components : List CopyComponent) :
    (applyCopyComponents state components).objects = state.objects := by
  induction components generalizing state with
  | nil => rfl
  | cons c rest ih =>
      exact ih (state := applyCopyComponent state c)

private theorem applyCopyComponent_preserves_storageWellFormed {state : State}
    {c : CopyComponent} (hwell : StorageWellFormed state)
    (hpos : 0 < c.cell.content.width) :
    StorageWellFormed (applyCopyComponent state c) := by
  have hcell : ({ owner := c.destOwner, content := c.cell.content } : Cell).content.width =
      c.cell.content.width := rfl
  have hpos' : 0 < ({ owner := c.destOwner, content := c.cell.content } : Cell).content.width := hpos
  constructor
  · exact storagePositive_setStorageAt (state := state)
      (state' := applyCopyComponent state c) (address := c.target.address)
      (cell := { owner := c.destOwner, content := c.cell.content })
      hwell.1 hpos' rfl
  · exact storageCellsDisjoint_setStorageAt (state := state)
      (state' := applyCopyComponent state c) (address := c.target.address)
      (cell := { owner := c.destOwner, content := c.cell.content })
      hwell.2 hpos' rfl

private theorem applyCopyComponents_preserves_inv {snapshot state : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hsnapshot : Inv snapshot) (hstate : Inv state)
    (hobjs : state.objects = snapshot.objects)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    Inv (applyCopyComponents state components) := by
  induction components generalizing state with
  | nil => exact hstate
  | cons c rest ih =>
      have hcReady := hready c List.mem_cons_self
      have hcellSnapshot := CopyComponent.target_cell_valid hsnapshot hcReady
      have hcellState := cellValid_mono_objects
        (fun object hmem => by rw [hobjs]; exact hmem) hcellSnapshot
      have hstate1 := applyCopyComponent_preserves_inv hstate hcellState
      have hobjs1 : (applyCopyComponent state c).objects = snapshot.objects := by
        simpa [applyCopyComponent] using hobjs
      exact ih hstate1 hobjs1
        (fun d hd => hready d (List.mem_cons_of_mem c hd))

private theorem applyCopyComponents_preserves_storageWellFormed
    {snapshot state : State} {sourceBranch targetBranch : Nat}
    {components : List CopyComponent}
    (hwell : StorageWellFormed state)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    StorageWellFormed (applyCopyComponents state components) := by
  induction components generalizing state with
  | nil => exact hwell
  | cons c rest ih =>
      have hcReady := hready c List.mem_cons_self
      have hstep := applyCopyComponent_preserves_storageWellFormed hwell
        (CopyComponent.ready_positive hcReady)
      exact ih (state := applyCopyComponent state c) hstep
        (fun d hd => hready d (List.mem_cons_of_mem c hd))

private theorem copy_plan_preserves_invariants {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hinv : Inv snapshot) (hwell : StorageWellFormed snapshot)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    Inv (applyCopyComponents snapshot components) ∧
      StorageWellFormed (applyCopyComponents snapshot components) :=
  ⟨applyCopyComponents_preserves_inv hinv hinv rfl hready,
    applyCopyComponents_preserves_storageWellFormed hwell hready⟩

private theorem ne_of_disjoint_positive {addr1 addr2 w1 w2 : Nat}
    (hpos1 : 0 < w1) (hpos2 : 0 < w2)
    (hd : ByteRange.disjoint ⟨addr1, w1⟩ ⟨addr2, w2⟩) :
    addr1 ≠ addr2 := by
  intro heq
  subst addr2
  simp only [ByteRange.disjoint, ByteRange.stop] at hd
  rcases hd with hz | hz | hle | hle <;> omega

private theorem applyCopyComponent_preserves_some {state : State} {c : CopyComponent}
    {addr : Nat} {cell : Cell}
    (hne : addr ≠ c.target.address)
    (hcell : state.storage addr = some cell)
    (hdisj : ByteRange.disjoint ⟨addr, cell.content.width⟩
      ⟨c.target.address, c.cell.content.width⟩) :
    (applyCopyComponent state c).storage addr = some cell := by
  unfold applyCopyComponent
  exact setStorageAt_other_some_disjoint hne hcell (by simpa using hdisj)

private theorem applyCopyComponent_preserves_none {state : State} {c : CopyComponent}
    {addr : Nat} (hnone : state.storage addr = none)
    (hne : addr ≠ c.target.address) :
    (applyCopyComponent state c).storage addr = none := by
  unfold applyCopyComponent
  exact setStorageAt_other_none hne hnone

private theorem applyCopyComponents_preserves_some {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent} {state : State}
    {addr : Nat} {cell : Cell}
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch)
    (hnot : ∀ c ∈ components, addr ≠ c.target.address)
    (hcell : state.storage addr = some cell)
    (hdisj : ∀ c ∈ components,
      ByteRange.disjoint ⟨addr, cell.content.width⟩
        ⟨c.target.address, c.cell.content.width⟩) :
    (applyCopyComponents state components).storage addr = some cell := by
  induction components generalizing state with
  | nil => exact hcell
  | cons c rest ih =>
      have hstep := applyCopyComponent_preserves_some (state := state) (c := c)
        (hnot c List.mem_cons_self) hcell (hdisj c List.mem_cons_self)
      exact ih (state := applyCopyComponent state c)
        (fun d hd => hready d (List.mem_cons_of_mem c hd))
        (fun d hd => hnot d (List.mem_cons_of_mem c hd))
        hstep
        (fun d hd => hdisj d (List.mem_cons_of_mem c hd))

private theorem applyCopyComponents_preserves_none {components : List CopyComponent}
    {state : State} {addr : Nat}
    (hnone : state.storage addr = none)
    (hnot : ∀ c ∈ components, addr ≠ c.target.address) :
    (applyCopyComponents state components).storage addr = none := by
  induction components generalizing state with
  | nil => exact hnone
  | cons c rest ih =>
      have hstep := applyCopyComponent_preserves_none
        (state := state) (c := c) hnone (hnot c List.mem_cons_self)
      exact ih (state := applyCopyComponent state c)
        hstep (fun d hd => hnot d (List.mem_cons_of_mem c hd))

private theorem applyCopyComponents_targets {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch)
    (hnodup : components.Nodup)
    (hdisj : ∀ c ∈ components, ∀ d ∈ components, c ≠ d →
      ByteRange.disjoint c.destInterval d.destInterval)
    (state : State) :
    ∀ c ∈ components,
      (applyCopyComponents state components).storage c.target.address =
        some { owner := c.destOwner, content := c.cell.content } := by
  induction components generalizing state with
  | nil =>
      intro c hmem
      simp at hmem
  | cons c rest ih =>
      intro d hd
      have hnodupTail : rest.Nodup := (List.nodup_cons.mp hnodup).2
      have hnotMem : c ∉ rest := (List.nodup_cons.mp hnodup).1
      rcases List.mem_cons.mp hd with hdc | hdRest
      · subst d
        have hcReady := hready c List.mem_cons_self
        let state1 := applyCopyComponent state c
        have hcell1 : state1.storage c.target.address =
            some { owner := c.destOwner, content := c.cell.content } :=
          applyCopyComponent_self (state := state) (c := c)
            (CopyComponent.ready_positive (sourceBranch := sourceBranch) (targetBranch := targetBranch) hcReady)
        have hpres := applyCopyComponents_preserves_some
          (snapshot := snapshot) (sourceBranch := sourceBranch) (targetBranch := targetBranch)
          (components := rest) (state := state1) (addr := c.target.address)
          (cell := { owner := c.destOwner, content := c.cell.content })
          (fun r hr => hready r (List.mem_cons_of_mem c hr))
          (fun r hr => by
            have hne : c ≠ r := by
              intro h
              apply hnotMem
              simpa [h] using hr
            have hrReady := hready r (List.mem_cons_of_mem c hr)
            have hdCR := hdisj c List.mem_cons_self r
              (List.mem_cons_of_mem c hr) hne
            have hdSame : ByteRange.disjoint
                ⟨c.target.address, c.target.byteCount⟩ ⟨r.target.address, r.target.byteCount⟩ := by
              simpa [CopyComponent.destInterval] using hdCR
            intro hDest
            have hdisjSame : ByteRange.disjoint
                ⟨c.target.address, c.target.byteCount⟩ ⟨c.target.address, r.target.byteCount⟩ := by
              simpa [hDest] using hdSame
            have hcPos : 0 < c.target.byteCount := by
              rw [← CopyComponent.ready_width hcReady]
              exact CopyComponent.ready_positive hcReady
            have hrPos : 0 < r.target.byteCount := by
              rw [← CopyComponent.ready_width hrReady]
              exact CopyComponent.ready_positive hrReady
            exact ne_of_disjoint_positive hcPos hrPos hdisjSame rfl)
          hcell1
          (fun r hr => by
            have hne : c ≠ r := by
              intro h
              apply hnotMem
              simpa [h] using hr
            have hrReady := hready r (List.mem_cons_of_mem c hr)
            have hcWidth : ({ owner := c.destOwner, content := c.cell.content } : Cell).content.width =
                c.target.byteCount := CopyComponent.ready_width hcReady
            have hrWidth : r.cell.content.width = r.target.byteCount :=
              CopyComponent.ready_width hrReady
            have hdCR := hdisj c List.mem_cons_self r
              (List.mem_cons_of_mem c hr) hne
            have hdCRW : ByteRange.disjoint
                ⟨c.target.address, ({ owner := c.destOwner, content := c.cell.content } : Cell).content.width⟩
                ⟨r.target.address, r.cell.content.width⟩ := by
              rw [hcWidth, hrWidth]
              simpa [CopyComponent.destInterval] using hdCR
            exact hdCRW)
        exact hpres
      · exact ih
          (fun r hr => hready r (List.mem_cons_of_mem c hr))
          hnodupTail
          (fun r hr s hs hne =>
            hdisj r (List.mem_cons_of_mem c hr) s (List.mem_cons_of_mem c hs) hne)
          (applyCopyComponent state c) d hdRest

private theorem applyCopyComponents_outside {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent} {addr : Nat}
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch)
    (hnot : ∀ c ∈ components, addr ≠ c.target.address)
    (hdisj : ∀ c ∈ components, ∀ old, snapshot.storage addr = some old →
      ByteRange.disjoint ⟨addr, old.content.width⟩
        ⟨c.target.address, c.cell.content.width⟩) :
    (applyCopyComponents snapshot components).storage addr =
      snapshot.storage addr := by
  by_cases hnone : snapshot.storage addr = none
  · rw [applyCopyComponents_preserves_none hnone hnot, hnone]
  · cases hstore : snapshot.storage addr with
    | none => exact (hnone hstore).elim
    | some cell =>
        have hcell := applyCopyComponents_preserves_some
          (snapshot := snapshot) (sourceBranch := sourceBranch) (targetBranch := targetBranch) hready hnot hstore
          (fun c hc => hdisj c hc cell hstore)
        rw [hcell]

private theorem copy_zero_length_no_effect (state : State) :
    applyCopyComponents state [] = state := rfl

private theorem zero_length_copy_not_zero_width_step (state : State) (view : View)
    (offset : Nat) (expected : ReadKind) (value : Value) :
    applyCopyComponents state [] = state ∧
      (∀ post effect,
        ¬ Step state (.read view offset 0 expected) (.ok post effect)) ∧
      (∃ code, Step state (.read view offset 0 expected) (.terminated code)) ∧
      Step state (.write view offset 0 value) (.terminated "write") := by
  refine ⟨rfl, ?_, ?_, ?_⟩
  · exact (zero_width_read_no_success state view offset expected).1
  · exact (zero_width_read_no_success state view offset expected).2
  · exact zero_width_write_fails state view offset value

private theorem copy_view_preserves_all_fields {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    {c : CopyComponent} {view : View}
    (hready : ∀ item ∈ components, item.Ready snapshot sourceBranch targetBranch)
    (hnodup : components.Nodup)
    (hdisj : ∀ a ∈ components, ∀ b ∈ components, a ≠ b →
      ByteRange.disjoint a.destInterval b.destInterval)
    (hmem : c ∈ components) (hcontent : c.cell.content = .pointer view)
    (state : State) :
    ∃ cell, (applyCopyComponents state components).storage c.target.address = some cell ∧
      cell.content = .pointer view ∧ cell.owner = c.destOwner := by
  have htarget := applyCopyComponents_targets hready hnodup hdisj state c hmem
  refine ⟨{ owner := c.destOwner, content := c.cell.content }, htarget, ?_, rfl⟩
  rw [hcontent]

private theorem copy_view_preserves_origin_token_range {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent} {c : CopyComponent}
    {view : View}
    (hready : ∀ item ∈ components, item.Ready snapshot sourceBranch targetBranch)
    (hnodup : components.Nodup)
    (hdisj : ∀ a ∈ components, ∀ b ∈ components, a ≠ b →
      ByteRange.disjoint a.destInterval b.destInterval)
    (hmem : c ∈ components) (hcontent : c.cell.content = .pointer view)
    (state : State) :
    ∃ (cell : Cell) (copied : View),
      (applyCopyComponents state components).storage c.target.address = some cell ∧
        cell.owner = c.destOwner ∧ cell.content = .pointer copied ∧
        copied.origin = view.origin ∧ copied.token = view.token ∧
        copied.rootOffset = view.rootOffset ∧ copied.bytes = view.bytes := by
  obtain ⟨cell, hcell, hcontentCell, howner⟩ :=
    copy_view_preserves_all_fields hready hnodup hdisj hmem hcontent state
  exact ⟨cell, view, hcell, howner, hcontentCell, rfl, rfl, rfl, rfl⟩

private theorem view_value_width_and_kind (view : View) :
    (Value.pointer view).width = view.storageWidth ∧
      (Value.pointer view).readKind =
        match view with
        | .pointer .. => ReadKind.pointer
        | .slice _ _ stride .. => ReadKind.slice stride
        | .reference _ _ stride .. => ReadKind.reference stride := by
  cases view <;> exact ⟨rfl, rfl⟩

private theorem copy_preserves_pointer_width_and_kind {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent} {c : CopyComponent}
    {view : View}
    (hready : ∀ item ∈ components, item.Ready snapshot sourceBranch targetBranch)
    (hnodup : components.Nodup)
    (hdisj : ∀ a ∈ components, ∀ b ∈ components, a ≠ b →
      ByteRange.disjoint a.destInterval b.destInterval)
    (hmem : c ∈ components) (hcontent : c.cell.content = .pointer view)
    (state : State) :
    ∃ cell, (applyCopyComponents state components).storage c.target.address = some cell ∧
      cell.owner = c.destOwner ∧ cell.content = .pointer view ∧
      cell.content.width = (Value.pointer view).width ∧
      cell.content.readKind = (Value.pointer view).readKind := by
  obtain ⟨cell, hcell, hview, howner⟩ :=
    copy_view_preserves_all_fields hready hnodup hdisj hmem hcontent state
  refine ⟨cell, hcell, howner, hview, ?_, ?_⟩
  · rw [hview]
  · rw [hview]

private theorem copied_pointer_representation_does_not_imply_live :
    ∃ (state copyState : State) (view : View) (cell : Cell) (address : Nat),
      Reachable state ∧ state.storage address = some cell ∧
      cell.content = .pointer view ∧
      Step state (.copy view) (.ok copyState (.copy view)) ∧
      ¬ live state.locks view.token ∧
      ¬ accessOK state view 0 0 ∧ ¬ deleteOK state view := by
  rcases witness_allocated_setup with
    ⟨pre, allocStep, _htrace, hreach, hval0, hheap, _hlocks, hlive, _haccess⟩
  let view : View := witnessView
  have havailPre : pointerAvailable pre view :=
    Or.inl (List.mem_of_getElem? (by simpa [view] using hval0))
  have hviewAccess24 : view.accessOK 0 24 := by simpa [view] using witness_access24
  have haccessPre : accessOK pre view 0 24 := ⟨hlive, hviewAccess24⟩
  let fullValue : Value := .pointer view
  have hfullWidth : fullValue.width = 24 := by
    simp [fullValue, view, witnessView, initialHeapView, initialView, Value.width,
      View.storageWidth, POINTER_BYTES]
  let fullCell : Cell := { owner := view.identity, content := fullValue }
  let postFull : State :=
    { pre with storage := setStorageAt pre.storage (view.origin.base + 0) fullCell }
  have hfullWrite : Step pre (.write view 0 24 fullValue)
      (.ok postFull (.write view 0 24 fullValue)) :=
    Step.write_ok havailPre havailPre hfullWidth (by decide) haccessPre
  have hreachPostFull : Reachable postFull := Reachable.ok hreach hfullWrite
  have hvalsPostFull : postFull.values = pre.values :=
    (write_preserves_objects hfullWrite).2.2.2
  have hmemView : Value.pointer view ∈ pre.values :=
    List.mem_of_getElem? (by simpa [view] using hval0)
  have havailPostFull : pointerAvailable postFull view :=
    Or.inl (by rw [hvalsPostFull]; exact hmemView)
  have hlivePostFull : live postFull.locks view.token := by
    rw [write_preserves_locks hfullWrite]
    exact hlive
  have htoken : view.token = .heap witnessToken := by
    simpa [view] using witness_view_token
  have hroot : view.rootOffset = 0 := by
    simpa [view] using witness_view_rootOffset
  have hdelete : deleteOK postFull view :=
    ⟨hlivePostFull, hroot, witnessToken, htoken⟩
  have hheapPostFull : postFull.locks.heap = witnessHeap1 := by
    rw [write_preserves_locks hfullWrite]
    exact hheap
  have hreleaseHeap : release postFull.locks.heap witnessToken = some witnessHeap2 := by
    rw [hheapPostFull]
    exact witness_release_alloc
  let releasedState : State :=
    { postFull with
        locks := { postFull.locks with heap := witnessHeap2 }
        activeObjects := removeActiveObject postFull.activeObjects view.identity }
  have hreleaseStep : Step postFull (.release view)
      (.ok releasedState (.releaseHeap view)) :=
    Step.release_ok havailPostFull htoken hdelete hreleaseHeap
  have hreachReleased : Reachable releasedState :=
    Reachable.ok hreachPostFull hreleaseStep
  have hdead : ¬ live releasedState.locks view.token :=
    release_kills_view hreleaseStep
  have havailReleased : pointerAvailable releasedState view :=
    release_preserves_pointerAvailable hreleaseStep havailPostFull
  let copyState : State :=
    { releasedState with values := .pointer view :: releasedState.values }
  have hcopyStep : Step releasedState (.copy view) (.ok copyState (.copy view)) :=
    Step.copy_ok havailReleased
  have hstored : releasedState.storage (view.origin.base + 0) = some fullCell := by
    have hpres := release_preserves_storage hreleaseStep
    rw [hpres]
    exact write_stores_cell hfullWrite
  refine ⟨releasedState, copyState, view, fullCell, view.origin.base + 0,
    hreachReleased, hstored, rfl, hcopyStep, hdead, ?_, ?_⟩
  · intro h
    exact hdead h.1
  · intro h
    exact hdead h.1

private noncomputable def copyPrecheck (snapshot : State) (sourceBranch targetBranch : Nat)
    (components : List CopyComponent) : Option State := by
  classical
  exact if h : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch then
    some (applyCopyComponents snapshot components) else none

private theorem copy_precheck_none_of_not_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hfail : ¬ ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    copyPrecheck snapshot sourceBranch targetBranch components = none := by
  unfold copyPrecheck
  rw [dite_eq_right (by classical exact hfail)]

private theorem copy_precheck_some_of_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    copyPrecheck snapshot sourceBranch targetBranch components =
      some (applyCopyComponents snapshot components) := by
  unfold copyPrecheck
  rw [dite_eq_left hready]

private noncomputable def stepwiseCopy (snapshot : State) (sourceBranch targetBranch : Nat) :
    List CopyComponent → State → State
  | [], state => state
  | c :: rest, state => by
      classical
      exact if h : c.Ready snapshot sourceBranch targetBranch then
        stepwiseCopy snapshot sourceBranch targetBranch rest (applyCopyComponent state c)
      else state

private theorem stepwiseCopy_stops_on_failure {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent} {rest : List CopyComponent}
    {state : State} (hnot : ¬ c.Ready snapshot sourceBranch targetBranch) :
    stepwiseCopy snapshot sourceBranch targetBranch (c :: rest) state = state := by
  classical
  simp [stepwiseCopy, hnot]

private theorem stepwiseCopy_failure_keeps_prefix {snapshot : State}
    {sourceBranch targetBranch : Nat} {done rest : List CopyComponent}
    {c : CopyComponent} {state : State}
    (hnot : ¬ c.Ready snapshot sourceBranch targetBranch) :
    stepwiseCopy snapshot sourceBranch targetBranch (done ++ c :: rest) state =
      stepwiseCopy snapshot sourceBranch targetBranch done state := by
  induction done generalizing state with
  | nil =>
      simpa [stepwiseCopy] using
        stepwiseCopy_stops_on_failure (snapshot := snapshot)
          (sourceBranch := sourceBranch) (targetBranch := targetBranch) (c := c) (rest := rest)
          (state := state) hnot
  | cons d tail ih =>
      classical
      by_cases hd : d.Ready snapshot sourceBranch targetBranch
      · simp only [List.cons_append, stepwiseCopy, hd, dite_true]
        exact ih (state := applyCopyComponent state d)
      · simp only [List.cons_append, stepwiseCopy, hd, dite_false]

private theorem stepwiseCopy_complete {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent} {state : State}
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) :
    stepwiseCopy snapshot sourceBranch targetBranch components state =
      applyCopyComponents state components := by
  induction components generalizing state with
  | nil => rfl
  | cons c rest ih =>
      have hc := hready c List.mem_cons_self
      classical
      simp only [stepwiseCopy, hc, dite_true]
      exact ih (state := applyCopyComponent state c)
        (fun d hd => hready d (List.mem_cons_of_mem c hd))

private theorem stepwiseCopy_failure_applies_only_ready_prefix {snapshot : State}
    {sourceBranch targetBranch : Nat} {done rest : List CopyComponent}
    {c : CopyComponent} {state : State}
    (hprefix : ∀ d ∈ done, d.Ready snapshot sourceBranch targetBranch)
    (hnot : ¬ c.Ready snapshot sourceBranch targetBranch) :
    stepwiseCopy snapshot sourceBranch targetBranch (done ++ c :: rest) state =
      applyCopyComponents state done := by
  rw [stepwiseCopy_failure_keeps_prefix hnot]
  exact stepwiseCopy_complete hprefix

private theorem inactive_branch_component_not_ready {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent}
    (hne : c.source.branch ≠ sourceBranch ∨ c.target.branch ≠ targetBranch) :
    ¬ c.Ready snapshot sourceBranch targetBranch := by
  intro hready
  rcases hne with hne | hne
  · exact hne hready.sourceActive
  · exact hne hready.targetActive

private theorem source_branch_switch_disables_ready_without_storage_change
    {snapshot : State} {c : CopyComponent}
    {sourceBranch targetBranch newBranch : Nat}
    (hready : c.Ready snapshot sourceBranch targetBranch)
    (hne : c.source.branch ≠ newBranch) :
    snapshot.storage c.source.address = some c.cell ∧
      c.Ready snapshot sourceBranch targetBranch ∧
      ¬ c.Ready snapshot newBranch targetBranch :=
  ⟨hready.stored, hready,
    inactive_branch_component_not_ready (Or.inl hne)⟩

private theorem branch_switch_disables_ready_without_storage_change
    {snapshot : State} {c : CopyComponent}
    {sourceBranch targetBranch newBranch : Nat}
    (hready : c.Ready snapshot sourceBranch targetBranch)
    (hne : c.target.branch ≠ newBranch) :
    snapshot.storage c.source.address = some c.cell ∧
      c.Ready snapshot sourceBranch targetBranch ∧
      ¬ c.Ready snapshot sourceBranch newBranch :=
  ⟨hready.stored, hready,
    inactive_branch_component_not_ready (Or.inr hne)⟩

private theorem enum_inactive_branch_payload_rejected {snapshot : State}
    {sourceBranch targetBranch : Nat} {c : CopyComponent}
    (hne : c.source.branch ≠ sourceBranch ∨ c.target.branch ≠ targetBranch) :
    copyPrecheck snapshot sourceBranch targetBranch [c] = none := by
  apply copy_precheck_none_of_not_ready
  intro hready
  exact inactive_branch_component_not_ready hne (hready c (by simp))

private theorem field_projection_component_ready {snapshot : State}
    {sourceBranch targetBranch : Nat}
    {source target : FieldProjection} {destOwner : ObjectId} {cell : Cell}
    (hsourceActive : source.Active sourceBranch)
    (htargetActive : target.Active targetBranch)
    (hsourceAligned : source.Aligned)
    (hsourceFit : source.baseOffset + source.layout.base.bytes ≤ source.stride.bytes)
    (hsourceTarget : source.TargetObject snapshot cell.owner)
    (htargetAligned : target.Aligned)
    (htargetFit : target.baseOffset + target.layout.base.bytes ≤ target.stride.bytes)
    (htarget : target.TargetObject snapshot destOwner)
    (hstored : snapshot.storage source.address = some cell)
    (hsourceWidth : cell.content.width = source.byteCount)
    (hsourceKind : cell.content.readKind = source.expected)
    (hcompatible : source.Compatible target) :
    ∃ c : CopyComponent, c.Ready snapshot sourceBranch targetBranch ∧
      c.source = source ∧ c.target = target ∧
      c.destOwner = destOwner ∧ c.cell = cell := by
  let c : CopyComponent :=
    { source := source, target := target, destOwner := destOwner, cell := cell }
  refine ⟨c, ?_, rfl, rfl, rfl, rfl⟩
  exact { stored := hstored, sourceWidth := hsourceWidth, sourceKind := hsourceKind, compatible := hcompatible, sourceActive := hsourceActive, targetActive := htargetActive, sourceAligned := hsourceAligned, sourceFit := hsourceFit, sourceTarget := hsourceTarget, targetAligned := htargetAligned, targetFit := htargetFit, targetObject := htarget }

private def CopyPlanNoOverlap (snapshot : State) (sourceBranch targetBranch : Nat)
    (components : List CopyComponent) : Prop :=
  (∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) ∧
    components.Nodup ∧
    (∀ c ∈ components, ∀ d ∈ components, c ≠ d →
      ByteRange.disjoint c.destInterval d.destInterval) ∧
    (∀ c ∈ components, ∀ d ∈ components,
      ByteRange.disjoint ⟨c.source.address, c.cell.content.width⟩ d.destInterval)

private theorem overlapping_source_dest_not_nonoverlap_plan
    {snapshot : State} {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    {c d : CopyComponent}
    (hc : c ∈ components) (hd : d ∈ components)
    (hoverlap : ¬ ByteRange.disjoint ⟨c.source.address, c.cell.content.width⟩
      d.destInterval) :
    ¬ CopyPlanNoOverlap snapshot sourceBranch targetBranch components := by
  intro hplan
  exact hoverlap (hplan.2.2.2 c hc d hd)

private def CopyPlanLegal (snapshot : State) (sourceBranch targetBranch : Nat)
    (components : List CopyComponent) : Prop :=
  Inv snapshot ∧ StorageWellFormed snapshot ∧
    (∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch) ∧
    components.Nodup ∧
    (∀ c ∈ components, ∀ d ∈ components, c ≠ d →
      ByteRange.disjoint c.destInterval d.destInterval)

private theorem copy_plan_legal_preserves_invariants {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hplan : CopyPlanLegal snapshot sourceBranch targetBranch components) :
    Inv (applyCopyComponents snapshot components) ∧
      StorageWellFormed (applyCopyComponents snapshot components) :=
  copy_plan_preserves_invariants hplan.1 hplan.2.1 hplan.2.2.1

private theorem copy_plan_target_cells_valid {snapshot : State}
    {sourceBranch targetBranch : Nat} {components : List CopyComponent}
    (hinv : Inv snapshot)
    (hready : ∀ c ∈ components, c.Ready snapshot sourceBranch targetBranch)
    (hnodup : components.Nodup)
    (hdisj : ∀ c ∈ components, ∀ d ∈ components, c ≠ d →
      ByteRange.disjoint c.destInterval d.destInterval)
    {c : CopyComponent} (hmem : c ∈ components) :
    ∃ cell, (applyCopyComponents snapshot components).storage c.target.address = some cell ∧
      cell.owner = c.destOwner ∧ cell.content = c.cell.content ∧
      CellValid (applyCopyComponents snapshot components) c.target.address cell := by
  have htarget := applyCopyComponents_targets hready hnodup hdisj snapshot c hmem
  have hvalidSnapshot := CopyComponent.target_cell_valid hinv (hready c hmem)
  have hobjEq := applyCopyComponents_objects snapshot components
  have hvalidResult := cellValid_mono_objects
    (fun object hmemObj => by rw [hobjEq]; exact hmemObj) hvalidSnapshot
  exact ⟨{ owner := c.destOwner, content := c.cell.content },
    htarget, rfl, rfl, hvalidResult⟩

private theorem overlapping_copy_has_no_plan {c d : CopyComponent}
    (hne : c ≠ d)
    (hoverlap : ¬ ByteRange.disjoint c.destInterval d.destInterval) :
    ¬ (∀ a ∈ [c, d], ∀ b ∈ [c, d], a ≠ b →
      ByteRange.disjoint a.destInterval b.destInterval) := by
  intro hdisj
  exact hoverlap (hdisj c (by simp) d (by simp) hne)

private theorem view_authorized_fields {origin : Origin} {dataAt : Nat}
    {offset extent : Nat} {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange} :
    fullPointerFieldsFit32 offset extent ∧
      Within { start := dataAt, extent := extent } origin.userRange :=
  ⟨fields, authorized⟩

private theorem representation_widths :
    POINTER_BYTES = 24 ∧ SLICE_BYTES = 24 ∧ REFERENCE_BYTES = 16 ∧
      FAT_MAX_EXTENT_BYTES = 0xFFFFFFFF :=
  ⟨rfl, rfl, rfl, rfl⟩

private theorem fullPointer_fields_within_word_bounds {offset extent : Nat}
    (h : fullPointerFieldsFit32 offset extent) :
    offset ≤ FAT_MAX_EXTENT_BYTES ∧ extent ≤ FAT_MAX_EXTENT_BYTES :=
  ⟨h.1, h.2⟩

private theorem full_pointer_view_representation {origin : Origin} {token : Token}
    {dataAt pOffset extent : Nat} {fields : fullPointerFieldsFit32 pOffset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange} :
    (Value.pointer (View.pointer origin token dataAt pOffset extent fields authorized)).width =
        POINTER_BYTES ∧
      (View.pointer origin token dataAt pOffset extent fields authorized).bytes =
        (⟨dataAt, extent⟩ : ByteRange) ∧
      (View.pointer origin token dataAt pOffset extent fields authorized).rootOffset =
        dataAt + pOffset ∧
      (Value.pointer (View.pointer origin token dataAt pOffset extent fields authorized)).readKind =
        ReadKind.pointer ∧
      fullPointerFieldsFit32 pOffset extent ∧
      Within { start := dataAt, extent := extent } origin.userRange :=
  ⟨rfl, rfl, rfl, rfl, fields, authorized⟩

private theorem slice_view_representation {origin : Origin} {token : Token}
    {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} :
    (Value.pointer
        (View.slice origin token stride start length authorized)).width = SLICE_BYTES ∧
      (View.slice origin token stride start length authorized).bytes.extent =
        length * stride.bytes ∧
      (Value.pointer
        (View.slice origin token stride start length authorized)).readKind =
        ReadKind.slice stride :=
  ⟨rfl, rfl, rfl⟩

private theorem reference_view_representation {origin : Origin} {token : Token}
    {stride : Stride} {refOffset : Nat}
    {authorized : Within { start := refOffset, extent := stride.bytes }
      origin.userRange} :
    (Value.pointer
        (View.reference origin token stride refOffset authorized)).width =
        REFERENCE_BYTES ∧
      (View.reference origin token stride refOffset authorized).bytes =
        (⟨refOffset, stride.bytes⟩ : ByteRange) ∧
      (View.reference origin token stride refOffset authorized).rootOffset = refOffset ∧
      (Value.pointer
        (View.reference origin token stride refOffset authorized)).readKind =
        ReadKind.reference stride :=
  ⟨rfl, rfl, rfl, rfl⟩

private theorem pointer_offset_past_extent_roundtrip_exists :
    ∃ (pre movedState afterWrite finalState : State) (container moved : View)
      (moveEffect writeEffect readEffect : Effect),
      Reachable pre ∧ moved.rootOffset > moved.bytes.extent ∧
      Step pre (.move container witnessStride 32 32) (.ok movedState moveEffect) ∧
      Step movedState (.write container 0 24 (.pointer moved)) (.ok afterWrite writeEffect) ∧
      Step afterWrite (.read container 0 24 .pointer) (.ok finalState readEffect) ∧
      readEffect = Effect.read container 0 24 (.pointer moved) := by
  rcases witness_allocated_setup with
    ⟨pre, allocStep, _htrace, hreach, hval0, _hheap, _hlocks, hlive, _haccess⟩
  let container : View := witnessView
  have hmemContainerPre : Value.pointer container ∈ pre.values :=
    List.mem_of_getElem? (by simpa [container] using hval0)
  have havailPre : pointerAvailable pre container := Or.inl hmemContainerPre
  have hviewAccess24 : container.accessOK 0 24 := by
    simpa [container] using witness_access24
  have hlim : (32 : Int).natAbs * witnessStride.bytes ≤ FAT_MAX_EXTENT_BYTES := by
    unfold witnessStride FAT_MAX_EXTENT_BYTES
    decide
  have heq : (0 : Int) + (32 : Int) * (witnessStride.bytes : Int) = (32 : Int) := by
    simp [witnessStride]
  have hfit : fitsOffset32 32 := by
    unfold fitsOffset32 FAT_MAX_EXTENT_BYTES
    decide
  have haddr : addressFits64 (witnessOrigin.base + 0 + 32) := by
    unfold addressFits64 U64_LIMIT
    simp [witnessOrigin]
  have hmoveExists :
      ∃ child : View,
        moveResult (View.pointer witnessOrigin (.heap witnessToken) 0 0 24
          witnessFields witnessAuthorized) witnessStride 32 32 child ∧
          SameChain (View.pointer witnessOrigin (.heap witnessToken) 0 0 24
            witnessFields witnessAuthorized) child :=
    moveResult_exists_of_conditions (origin := witnessOrigin)
      (token := .heap witnessToken) (offset := 0) (extent := 24)
      (fields := witnessFields) (authorized := witnessAuthorized)
      (stride := witnessStride) (elements := 32) (next := 32)
      hlim heq hfit haddr
  rcases hmoveExists with ⟨movedChild, hmoveChild, _hchain⟩
  unfold moveResult at hmoveChild
  rcases hmoveChild with ⟨hmoveStepOK, hmoveEq⟩
  let moved : View := movedChild
  have hmovedEq : moved = View.pointer witnessOrigin (.heap witnessToken) 0 32 24
      ⟨stepOK_fitsOffset32 hmoveStepOK, witnessFields.2⟩ witnessAuthorized := hmoveEq
  have hcontainerEq : container = View.pointer witnessOrigin (.heap witnessToken) 0 0 24
      witnessFields witnessAuthorized := by
    simpa [container] using witness_view_shape
  have hmove : moveResult container witnessStride 32 32 moved := by
    rw [hcontainerEq, hmovedEq]
    exact ⟨hmoveStepOK, rfl⟩
  let movedState : State := { pre with values := .pointer moved :: pre.values }
  have hmoveStep : Step pre (.move container witnessStride 32 32)
      (.ok movedState (.move container moved)) :=
    Step.move_ok havailPre hmove
  have havailDestMoved : pointerAvailable movedState container :=
    Or.inl (List.mem_cons_of_mem _ hmemContainerPre)
  have hvalueMoved : valueAvailable movedState (.pointer moved) := by
    apply Or.inl
    change Value.pointer moved ∈ Value.pointer moved :: pre.values
    exact List.mem_cons_self
  have hmovedWidth : (Value.pointer moved).width = 24 := by
    rw [hmovedEq]
    rfl
  have haccessMoved : accessOK movedState container 0 24 :=
    ⟨hlive, hviewAccess24⟩
  let writeCell : Cell := { owner := container.identity, content := .pointer moved }
  let afterWrite : State :=
    { movedState with
        storage := setStorageAt movedState.storage (container.origin.base + 0) writeCell }
  have hwrite : Step movedState (.write container 0 24 (.pointer moved))
      (.ok afterWrite (.write container 0 24 (.pointer moved))) :=
    Step.write_ok havailDestMoved hvalueMoved hmovedWidth (by decide) haccessMoved
  have havailPost : pointerAvailable afterWrite container := by
    apply Or.inl
    rw [(write_preserves_objects hwrite).2.2.2]
    exact List.mem_cons_of_mem _ hmemContainerPre
  have hlivePost : live afterWrite.locks container.token := by
    rw [write_preserves_locks hwrite]
    exact hlive
  have haccessPost : accessOK afterWrite container 0 24 :=
    ⟨hlivePost, hviewAccess24⟩
  have hmovedRoot : moved.rootOffset > moved.bytes.extent := by
    rw [hmovedEq]
    simp [View.rootOffset, View.bytes]
  rcases read_after_write_succeeds hwrite havailPost haccessPost with
    ⟨finalState, readEffect, hread, heffect⟩
  refine ⟨pre, movedState, afterWrite, finalState, container, moved,
    .move container moved, .write container 0 24 (.pointer moved), readEffect,
    hreach, hmovedRoot, hmoveStep, hwrite, ?_, heffect⟩
  simpa [Value.readKind, hmovedEq] using hread

private theorem view_pointer_offset_past_extent_exists :
    ∃ (origin : Origin) (token : Token) (fields : fullPointerFieldsFit32 2 1)
      (authorized : Within { start := 0, extent := 1 } origin.userRange),
      (View.pointer origin token 0 2 1 fields authorized).rootOffset = 2 := by
  let origin : Origin :=
    { base := 0, requested := 2, capacity := 2, requested_le_capacity := by decide }
  let token : Token := .static .literal firstKey
  have hfields : fullPointerFieldsFit32 2 1 := by
    constructor
    · unfold fitsOffset32 FAT_MAX_EXTENT_BYTES; decide
    · unfold fitsExtent32 FAT_MAX_EXTENT_BYTES; decide
  have hauth : Within { start := 0, extent := 1 } origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    constructor <;> decide
  exact ⟨origin, token, hfields, hauth, rfl⟩

private theorem view_does_not_impose_address_fit :
    ∃ (origin : Origin) (_token : Token) (_fields : fullPointerFieldsFit32 0 1)
      (_authorized : Within { start := 0, extent := 1 } origin.userRange),
      ¬ addressFits64 (origin.base + 0) := by
  let origin : Origin :=
    { base := U64_LIMIT, requested := 1, capacity := 1,
      requested_le_capacity := by decide }
  let token : Token := .static .literal firstKey
  have hfields : fullPointerFieldsFit32 0 1 := by
    constructor
    · unfold fitsOffset32 FAT_MAX_EXTENT_BYTES; decide
    · unfold fitsExtent32 FAT_MAX_EXTENT_BYTES; decide
  have hauth : Within { start := 0, extent := 1 } origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    constructor <;> decide
  refine ⟨origin, token, hfields, hauth, ?_⟩
  unfold addressFits64
  simp [origin, U64_LIMIT]


end YianSafety
