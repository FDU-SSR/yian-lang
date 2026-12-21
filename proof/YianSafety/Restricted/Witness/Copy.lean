module

import all YianSafety.Core.Safety
import all YianSafety.Representation.Integrity
import all YianSafety.Stdlib.Initialization
import all YianSafety.Restricted.Address
import all YianSafety.Restricted.Copy.Layout
import all YianSafety.Restricted.Copy.Transfer
import all YianSafety.Restricted.Copy

/-!
# Restricted copy witnesses

Shared single-field layout construction, non-overlapping nonempty copy,
incompatible 24-byte pointer/slice layout and interval boundary witnesses.
All declarations are private.
-/

namespace YianSafety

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

private def copyWitnessOwner : ObjectId :=
  { origin := witnessOrigin, token := .heap witnessToken }

private def copyWitnessCell : Cell :=
  { owner := copyWitnessOwner, content := .scalar 1 8 }

private def copyWitnessPre : State :=
  { initialState with
      locks := { initialState.locks with heap := witnessHeap1 }
      objects := initialHeapObject witnessOrigin witnessToken :: initialState.objects
      activeObjects := initialHeapObject witnessOrigin witnessToken :: initialState.activeObjects
      values := Value.pointer witnessView :: initialState.values
      storage := clearStorageRange initialState.storage witnessOrigin.base witnessOrigin.requested }

private def copyWitnessSnap : State :=
  { copyWitnessPre with
      storage := setStorageAt copyWitnessPre.storage witnessOrigin.base copyWitnessCell }

private theorem copy_witness_setup :
    Reachable copyWitnessPre ∧ Inv copyWitnessPre ∧
      live copyWitnessPre.locks witnessView.token ∧
      copyWitnessPre.values[0]? = some (.pointer witnessView) ∧
      Step copyWitnessPre (.write witnessView 0 1 (.scalar 1 8))
          (.ok copyWitnessSnap (.write witnessView 0 1 (.scalar 1 8))) ∧
      Reachable copyWitnessSnap ∧ Inv copyWitnessSnap ∧
      StorageWellFormed copyWitnessSnap ∧
      copyWitnessSnap.storage witnessOrigin.base = some copyWitnessCell ∧
      copyWitnessPre.storage = emptyStorage ∧
      copyWitnessSnap.storage =
        setStorageAt emptyStorage witnessOrigin.base copyWitnessCell ∧
      live copyWitnessSnap.locks witnessView.token ∧
      (∀ address cell, copyWitnessSnap.storage address = some cell →
        address = witnessOrigin.base ∧ cell = copyWitnessCell) := by
  have hreachPre : Reachable copyWitnessPre :=
    Reachable.ok Reachable.initial
      (Step.allocHeap_ok witness_fit witness_fresh witness_issue_alloc)
  have hlivePre : live copyWitnessPre.locks witnessView.token := by
    have h : heapLive witnessHeap1 witnessToken := issue_live witness_issue_alloc
    simpa [copyWitnessPre, witnessView, initialHeapView, initialView, live,
      View.token, witness_view_token] using h
  have hvalPre : copyWitnessPre.values[0]? = some (.pointer witnessView) := by
    simp [copyWitnessPre]
  have havail : pointerAvailable copyWitnessPre witnessView :=
    Or.inl (List.mem_of_getElem? (by simpa using hvalPre))
  have haccess1 : accessOK copyWitnessPre witnessView 0 1 := by
    refine ⟨hlivePre, ?_⟩
    unfold witnessView initialHeapView initialView View.accessOK
    refine ⟨rfl, ?_⟩
    unfold inBounds
    refine ⟨by decide, by decide, ?_⟩
    unfold addressSpanFits64 addressFits64 U64_LIMIT
    simp [witnessOrigin]
  have hwrite : Step copyWitnessPre (.write witnessView 0 1 (.scalar 1 8))
      (.ok copyWitnessSnap (.write witnessView 0 1 (.scalar 1 8))) := by
    apply Step.write_ok (value := .scalar 1 8) (view := witnessView)
      (offset := 0) (byteCount := 1)
    · exact havail
    · trivial
    · rfl
    · decide
    · exact haccess1
  have hreachSnap : Reachable copyWitnessSnap := Reachable.ok hreachPre hwrite
  have hinvPre : Inv copyWitnessPre := reachable_inv hreachPre
  have hinvSnap : Inv copyWitnessSnap := write_preserves_inv hinvPre hwrite
  have hwellSnap : StorageWellFormed copyWitnessSnap :=
    reachable_storageWellFormed hreachSnap
  have hid : witnessView.identity = copyWitnessOwner := by
    simp [View.identity, witnessView, initialHeapView, initialView, copyWitnessOwner,
      View.origin, View.token]
  have hstoredSnap : copyWitnessSnap.storage witnessOrigin.base = some copyWitnessCell := by
    have h := write_stores_cell hwrite
    have hbase : witnessView.origin.base = witnessOrigin.base := rfl
    simpa [copyWitnessSnap, copyWitnessCell, copyWitnessOwner, hbase, hid] using h
  have hpreStorageEmpty : copyWitnessPre.storage = emptyStorage := by
    funext address
    simp [copyWitnessPre, initialState, clearStorageRange, emptyStorage]
  have hsnapStorage : copyWitnessSnap.storage =
      setStorageAt emptyStorage witnessOrigin.base copyWitnessCell := by
    funext address
    simp [copyWitnessSnap, hpreStorageEmpty]
  have hliveSnap : live copyWitnessSnap.locks witnessView.token := by
    simpa [copyWitnessSnap] using hlivePre
  have hsnapOnly : ∀ address cell, copyWitnessSnap.storage address = some cell →
      address = witnessOrigin.base ∧ cell = copyWitnessCell := by
    intro address cell h
    have hst : setStorageAt emptyStorage witnessOrigin.base copyWitnessCell address =
        some cell := by
      simpa [hsnapStorage] using h
    have hwidth : copyWitnessCell.content.width ≠ 0 := by
      simp [copyWitnessCell, Value.width]
    unfold setStorageAt at hst
    simp [hwidth] at hst
    by_cases ha : address = witnessOrigin.base
    · simp [ha] at hst
      exact ⟨ha, hst.symm⟩
    · simp [ha, emptyStorage] at hst
  exact ⟨hreachPre, hinvPre, hlivePre, hvalPre, hwrite, hreachSnap, hinvSnap,
    hwellSnap, hstoredSnap, hpreStorageEmpty, hsnapStorage, hliveSnap, hsnapOnly⟩

private def fieldProjection (base : Nat) (stride : Stride) (layout : FieldLayout)
    (index : Nat) (expected : ReadKind) : FieldProjection :=
  { base := base, stride := stride, layout := layout, baseOffset := 0,
    index := index, expected := expected, branch := 0, alignment := 0 }

private def singleton_evidence {snapshot : State}
    {sourceStart targetStart byteCount sourceBranch targetBranch : Nat}
    (entry : CopyEntry)
    (hsourceWithin : Within entry.source.range
      { start := sourceStart, extent := byteCount })
    (htargetWithin : Within entry.target.range
      { start := targetStart, extent := byteCount })
    (hrelative : entry.target.address - targetStart =
      entry.source.address - sourceStart)
    (hstride : entry.source.stride.bytes = entry.target.stride.bytes)
    (hcoverage : ∀ address cell,
      StoredSourceCell snapshot sourceStart byteCount address cell →
        entry.source.address = address ∧
          entry.source.byteCount = cell.content.width ∧
          entry.source.expected = cell.content.readKind) :
    CopyLayoutEvidence snapshot sourceStart targetStart byteCount
      sourceBranch targetBranch :=
  { entries := [entry]
    entriesNodup := by simp
    sourceWithin := by
      intro e he
      simp only [List.mem_singleton] at he
      subst e
      exact hsourceWithin
    targetWithin := by
      intro e he
      simp only [List.mem_singleton] at he
      subst e
      exact htargetWithin
    relative := by
      intro e he
      simp only [List.mem_singleton] at he
      subst e
      exact hrelative
    strideMatch := by
      intro e he
      simp only [List.mem_singleton] at he
      subst e
      exact hstride
    sourceCellCoverage := by
      intro address cell hq
      obtain ⟨haddr, hwidth, hkind⟩ := hcoverage address cell hq
      exact ⟨entry, by simp, haddr, hwidth, hkind⟩
    targetDisjoint := by
      intro a ha b hb hne
      simp only [List.mem_singleton] at ha hb
      subst a
      subst b
      exact (hne rfl).elim
    sourceDisjoint := by
      intro a ha b hb hne
      simp only [List.mem_singleton] at ha hb
      subst a
      subst b
      exact (hne rfl).elim }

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
  rcases copy_witness_setup with
    ⟨hreachPre, hinvPre, hlivePre, hvalPre, hwrite, hreachSnap, hinvSnap,
      hwellSnap, hstoredSnap, _hpreStorageEmpty, _hsnapStorage, hliveSnap, hsnapOnly⟩
  let pre := copyWitnessPre
  let snap := copyWitnessSnap
  let owner := copyWitnessOwner
  let writtenCell := copyWitnessCell
  let unitStride : Stride := ⟨1, by decide, by decide⟩
  let byteLayout : FieldLayout :=
    { base := unitStride, fieldOffset := 0, field := unitStride,
      fits := by decide }
  let value : Value := .scalar 1 8
  have havail : pointerAvailable pre witnessView :=
    Or.inl (List.mem_of_getElem? (by simpa [pre] using hvalPre))
  have hid : witnessView.identity = owner := by
    simp [View.identity, witnessView, initialHeapView, initialView, owner,
      copyWitnessOwner, View.origin, View.token]
  have hstoredSrc : snap.storage witnessOrigin.base = some writtenCell := hstoredSnap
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
      simpa [Object.identity, owner, copyWitnessOwner] using h
    refine ⟨object, by simpa [snap, copyWitnessSnap, pre] using hmem, hownerEq, ?_, ?_, ?_⟩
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
      simpa [Object.identity, owner, copyWitnessOwner] using h
    refine ⟨object, by simpa [snap, copyWitnessSnap, pre] using hmem, hownerEq, ?_, ?_, ?_⟩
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
  have hentrySource : Within entry.source.range
      { start := witnessOrigin.base, extent := 1 } := by
    change Within srcProj.range { start := witnessOrigin.base, extent := 1 }
    rw [hsrcRange]
    exact within_refl _
  have hentryTarget : Within entry.target.range
      { start := witnessOrigin.base + 1, extent := 1 } := by
    change Within tgtProj.range { start := witnessOrigin.base + 1, extent := 1 }
    rw [htgtRange]
    exact within_refl _
  have hentryRelative : entry.target.address - (witnessOrigin.base + 1) =
      entry.source.address - witnessOrigin.base := by
    change tgtProj.address - (witnessOrigin.base + 1) =
      srcProj.address - witnessOrigin.base
    rw [hsrcAddr, htgtAddr]
    omega
  have hentryStride : entry.source.stride.bytes = entry.target.stride.bytes := rfl
  have hentryCoverage : ∀ address cell,
      StoredSourceCell snap witnessOrigin.base 1 address cell →
        entry.source.address = address ∧
          entry.source.byteCount = cell.content.width ∧
          entry.source.expected = cell.content.readKind := by
    intro address cell hqual
    rcases hqual with ⟨hstoredCell, hposCell, hwithin⟩
    simp only [Within, ByteRange.stop] at hwithin
    obtain ⟨hbase, hcell⟩ := hsnapOnly address cell hstoredCell
    have hwidth : cell.content.width = 1 := by
      rw [hbase] at hwithin
      omega
    refine ⟨?_, ?_, ?_⟩
    · change srcProj.address = address
      rw [hsrcAddr, hbase]
    · change srcProj.byteCount = cell.content.width
      rw [hwidth]
      rfl
    · change ReadKind.scalar = cell.content.readKind
      rw [hcell]
      rfl
  let ev : CopyLayoutEvidence snap witnessOrigin.base (witnessOrigin.base + 1) 1 0 0 :=
    singleton_evidence (snapshot := snap) entry hentrySource hentryTarget
      hentryRelative hentryStride hentryCoverage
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
      (by simp [ev, singleton_evidence]) hget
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
      (post : State) (entry : CopyEntry) (sourceCell : Cell)
      (sourceOwner targetOwner : ObjectId),
      entry ∈ ev.entries ∧
      snapshot.storage entry.source.address = some sourceCell ∧
      sourceCell.content = .pointer src ∧
      sourceCell.content.width = 24 ∧
      0 < sourceCell.content.width ∧
      entry.source.address = src.absAddress ∧
      entry.target.address = dest.absAddress ∧
      entry.source.expected = .pointer ∧
      entry.target.expected = .slice entry.source.stride ∧
      entry.source.byteCount = 24 ∧
      entry.target.byteCount = 24 ∧
      entry.source.stride.bytes = entry.target.stride.bytes ∧
      entry.source.Aligned ∧ entry.target.Aligned ∧
      entry.source.TargetObject snapshot sourceOwner ∧
      entry.target.TargetObject snapshot targetOwner ∧
      entry.component? snapshot sourceBranch targetBranch = none ∧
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
    fieldProjection witnessOrigin.base word24 layout24 0 .pointer
  let tgtProj : FieldProjection :=
    fieldProjection targetOrigin.base word24 layout24 0 (.slice word24)
  have hsourceWidth : sourceCell.content.width = 24 := by
    simp [sourceCell, Value.width, View.storageWidth, witnessView,
      initialHeapView, initialView, POINTER_BYTES]
  have hsourcePos : 0 < sourceCell.content.width := by
    rw [hsourceWidth]
    decide
  have hsrcAddr : srcProj.address = witnessOrigin.base := rfl
  have hsrcRange : srcProj.range = { start := witnessOrigin.base, extent := 24 } := by
    simp [FieldProjection.range, fieldBytes, srcProj, fieldProjection, word24, layout24]
  have htgtAddr : tgtProj.address = targetOrigin.base := rfl
  have htgtRange : tgtProj.range = { start := targetOrigin.base, extent := 24 } := by
    simp [FieldProjection.range, fieldBytes, tgtProj, fieldProjection, word24, layout24]
  have hstoredProj : snap.storage srcProj.address = some sourceCell := by
    rw [hsrcAddr]
    simp [snap, setStorageAt, hsourceWidth]
  have hsourceObj : srcProj.TargetObject snap sourceOwner := by
    refine ⟨initialHeapObject witnessOrigin witnessToken, by simp [snap], rfl, ?_, ?_, ?_⟩
    · simp [srcProj, fieldProjection, witnessOrigin, initialHeapObject]
    · simp [hsrcAddr, witnessOrigin, initialHeapObject]
    · rw [hsrcAddr]
      change witnessOrigin.base + 24 ≤ witnessOrigin.base + witnessOrigin.requested
      simp [witnessOrigin]
  have htargetObj : tgtProj.TargetObject snap targetOwner := by
    refine ⟨targetObject, by simp [snap], rfl, ?_, ?_, ?_⟩
    · simp [tgtProj, fieldProjection, targetOrigin, targetObject]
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
  have hsrcStart : witnessView.absAddress = witnessOrigin.base := by
    simp [View.absAddress, witnessView, initialHeapView, initialView,
      View.rootOffset, View.origin, witnessOrigin]
  have htgtStart : dest.absAddress = targetOrigin.base := by
    simp [View.absAddress, View.rootOffset, View.origin, dest]
  have hsourceWithin : Within srcProj.range
      { start := witnessView.absAddress, extent := 24 } := by
    rw [hsrcRange, hsrcStart]
    exact within_refl _
  have htargetWithin : Within tgtProj.range
      { start := dest.absAddress, extent := 24 } := by
    rw [htgtRange, htgtStart]
    exact within_refl _
  have hrelative : tgtProj.address - dest.absAddress =
      srcProj.address - witnessView.absAddress := by
    rw [hsrcStart, htgtStart, hsrcAddr, htgtAddr]
    omega
  have hstride : srcProj.stride.bytes = tgtProj.stride.bytes := rfl
  have hcoverage : ∀ address cell,
      StoredSourceCell snap witnessView.absAddress 24 address cell →
        srcProj.address = address ∧
          srcProj.byteCount = cell.content.width ∧
          srcProj.expected = cell.content.readKind := by
    intro address cell hq
    rcases hq with ⟨hstoredCell, _hposCell, _hwithin⟩
    have hst : setStorageAt emptyStorage witnessOrigin.base sourceCell address =
        some cell := by
      simpa [snap] using hstoredCell
    unfold setStorageAt at hst
    have h24 : (24 : Nat) ≠ 0 := by decide
    simp only [hsourceWidth, h24, ite_false] at hst
    by_cases ha : address = witnessOrigin.base
    · simp only [ha, ite_true] at hst
      have hcell : cell = sourceCell := (Option.some.inj hst).symm
      refine ⟨?_, ?_, ?_⟩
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
    singleton_evidence (snapshot := snap) entry hsourceWithin htargetWithin
      hrelative hstride hcoverage
  have hcomponents : ev.components = [] := by
    simp [ev, singleton_evidence, CopyLayoutEvidence.components,
      collectCopyComponents, hgetNone]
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
  refine ⟨snap, dest, witnessView, 24, 0, 0, ev,
    memCopyApply snap dest.absAddress 24 ev.components,
    entry, sourceCell, sourceOwner, targetOwner, ?_⟩
  refine ⟨?_, hstoredProj, rfl, hsourceWidth, hsourcePos, ?_, ?_, rfl, rfl, rfl, rfl,
    hstride, Or.inl rfl, Or.inl rfl, hsourceObj, htargetObj, hgetNone, ?_, hcomponents,
    hrun, ?_⟩
  · simp [ev, singleton_evidence]
  · rw [hsrcAddr, hsrcStart]
  · rw [htgtAddr, htgtStart]
  · simp [ev, singleton_evidence]
  · simpa [hcomponents, hdestAbs] using hnone0

end YianSafety
