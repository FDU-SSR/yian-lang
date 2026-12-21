module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.ReadContracts
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Copy.Layout
import all YianSafety.Restricted.Copy.Transfer

/-!
# Restricted initialization and interval copy

Contracts for `Undef`, `AssumeInit` and one-shot `MemCopy` checks and
execution.  Layout qualification and restore are shared with reallocation
through `Copy.Layout` and `Copy.Transfer`.  All declarations are private.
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
