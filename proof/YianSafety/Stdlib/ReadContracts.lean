module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization

/-! Read callback events, finite-round reuse and callback boundary witnesses -/

namespace YianSafety

/-! ### Read callback model -/

private inductive ReadResult where
  | ok (n : Nat)
  | err

private inductive CallbackEvent where
  | read (i : Nat)
  | write (i : Nat) (v : Value)

private def wroteIn : List CallbackEvent → Nat → Prop
  | [], _ => False
  | .read _ :: rest, i => wroteIn rest i
  | .write j _ :: rest, i => j = i ∨ wroteIn rest i

private def readIn : List CallbackEvent → Nat → Prop
  | [], _ => False
  | .read j :: rest, i => j = i ∨ readIn rest i
  | .write _ _ :: rest, i => readIn rest i

private inductive TraceRuns : SlotMemory → List CallbackEvent → SlotMemory → Prop
  | nil (m : SlotMemory) : TraceRuns m [] m
  | read {m : SlotMemory} {rest : List CallbackEvent} {m' : SlotMemory} {i : Nat}
      (hr : m.readable i) (hrest : TraceRuns m rest m') :
      TraceRuns m (.read i :: rest) m'
  | write {m : SlotMemory} {rest : List CallbackEvent} {m' : SlotMemory}
      {i : Nat} {v : Value}
      (hcap : i < m.cap) (hwidth : v.width = m.stride)
      (hsrc : ValueSourced m.state v)
      (hrest : TraceRuns (writeSlot m i v) rest m') :
      TraceRuns m (.write i v :: rest) m'

private theorem traceRuns_preserves_cap : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → m'.cap = m.cap := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write i v =>
          cases h with
          | write _ _ _ hrest =>
              rw [ih hrest]
              rfl

private theorem traceRuns_preserves_readable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    m.readable k → m'.readable k := by
  intro m m' trace h k hr
  induction trace generalizing m m' with
  | nil =>
      cases h
      exact hr
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hr
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              by_cases hik : k = i
              · subst k
                exact ih hrest (writeSlot_readable_self m i v hcap hwidth hsrc)
              · have hne : k ≠ i := hik
                exact ih hrest ((writeSlot_readable_other_iff m i k v hne hwidth).mpr hr)

private theorem traceRuns_wrote_readable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    wroteIn trace k → m'.readable k := by
  intro m m' trace h k hw
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hw
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              rcases hw with hik | htail
              · subst hik
                exact traceRuns_preserves_readable hrest
                  (writeSlot_readable_self m i v hcap hwidth hsrc)
              · exact ih hrest htail

private theorem traceRuns_wrote_bound : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    wroteIn trace k → k < m.cap := by
  intro m m' trace h k hw
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hw
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              rcases hw with hik | htail
              · subst hik; exact hcap
              · have hbound := ih hrest htail
                simpa [writeSlot] using hbound

private theorem traceRuns_slotAddr : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    ∀ j, m'.slotAddr j = m.slotAddr j := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro j
      rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write i v =>
          cases h with
          | write _ _ _ hrest =>
              intro j
              rw [ih hrest j, writeSlot_slotAddr m i j v]

private theorem traceRuns_read_requires_prior : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ {k : Nat},
    readIn trace k → m.readable k ∨ wroteIn trace k := by
  intro m m' trace h k hr
  induction trace generalizing m m' with
  | nil =>
      cases h
      cases hr
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read hrhead hrest =>
              rcases hr with hik | htail
              · subst hik; exact Or.inl hrhead
              · rcases ih hrest htail with hm | hw
                · exact Or.inl hm
                · exact Or.inr hw
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              have htail : readIn tail k := hr
              rcases ih hrest htail with hm | hw
              · by_cases hik : k = i
                · subst k
                  exact Or.inr (Or.inl rfl)
                · have hne : k ≠ i := hik
                  refine Or.inl ?_
                  exact (writeSlot_readable_other_iff m i k v hne hwidth).mp hm
              · exact Or.inr (Or.inr hw)

private def lastWriteValue : List CallbackEvent → Nat → Option Value
  | [], _ => none
  | .read _ :: rest, i => lastWriteValue rest i
  | .write j v :: rest, i =>
      match lastWriteValue rest i with
      | some w => some w
      | none => if j = i then some v else none

private theorem wroteIn_of_lastWriteValue : ∀ {trace : List CallbackEvent} {i : Nat}
    {v : Value}, lastWriteValue trace i = some v → wroteIn trace i := by
  intro trace i v h
  induction trace generalizing i v with
  | nil => simp [lastWriteValue] at h
  | cons event rest ih =>
      cases event with
      | read _ => exact ih h
      | write j w =>
          unfold lastWriteValue at h
          cases hlast : lastWriteValue rest i with
          | some w' =>
              rw [hlast] at h
              exact Or.inr (ih hlast)
          | none =>
              rw [hlast] at h
              by_cases hji : j = i
              · simp [hji] at h
                exact Or.inl hji
              · simp [hji] at h

private theorem lastWriteValue_some_of_wroteIn {trace : List CallbackEvent} {i : Nat}
    (h : wroteIn trace i) : ∃ v, lastWriteValue trace i = some v := by
  induction trace with
  | nil => cases h
  | cons event rest ih =>
      cases event with
      | read _ => exact ih h
      | write j w =>
          by_cases hji : j = i
          · cases hlast : lastWriteValue rest i with
            | some w' => exact ⟨w', by simp [lastWriteValue, hlast]⟩
            | none => exact ⟨w, by simp [lastWriteValue, hlast, hji]⟩
          · have hrest : wroteIn rest i := by
              rcases h with hj | htail
              · exact absurd hj hji
              · exact htail
            obtain ⟨v, hv⟩ := ih hrest
            exact ⟨v, by simp [lastWriteValue, hv]⟩

private def traceWritesDisjoint (m : SlotMemory) :
    List CallbackEvent → Nat → Nat → Prop
  | [], _, _ => True
  | .read _ :: rest, addr, width => traceWritesDisjoint m rest addr width
  | .write j v :: rest, addr, width =>
      ByteRange.disjoint ⟨addr, width⟩ ⟨m.slotAddr j, v.width⟩ ∧
        traceWritesDisjoint m rest addr width

private theorem traceWritesDisjoint_writeSlot (m : SlotMemory) (j : Nat)
    (v : Value) (trace : List CallbackEvent) (addr width : Nat) :
    traceWritesDisjoint (writeSlot m j v) trace addr width ↔
      traceWritesDisjoint m trace addr width := by
  induction trace with
  | nil => rfl
  | cons event rest ih =>
      cases event with
      | read k => exact ih
      | write k w =>
          unfold traceWritesDisjoint
          have haddrEq : (writeSlot m j v).slotAddr k = m.slotAddr k := rfl
          simp [haddrEq, ih]

private theorem traceRuns_writesDisjoint_of_legal {m m' : SlotMemory}
    {trace : List CallbackEvent} (h : TraceRuns m trace m') {i width : Nat}
    (hwidth : width = m.stride) (hnone : lastWriteValue trace i = none) :
    traceWritesDisjoint m trace (m.slotAddr i) width := by
  induction trace generalizing m m' with
  | nil =>
      cases h
      trivial
  | cons event tail ih =>
      cases event with
      | read j =>
          cases h with
          | read _ hrest => exact ih hrest hwidth hnone
      | write j v =>
          cases h with
          | write hcap hwidthV hsrc hrest =>
              cases hlast : lastWriteValue tail i with
              | some w =>
                  unfold lastWriteValue at hnone
                  rw [hlast] at hnone
                  simp at hnone
              | none =>
                  have hji : j ≠ i := by
                    intro hji
                    unfold lastWriteValue at hnone
                    rw [hlast] at hnone
                    simp [hji] at hnone
                  unfold traceWritesDisjoint
                  constructor
                  · have hdisj := slotAddr_intervals_disjoint m hji
                    rw [hwidth, hwidthV]
                    exact (byteRange_disjoint_comm _ _).mpr hdisj
                  · have htail := ih (m := writeSlot m j v) (m' := m') hrest
                      (by simpa [writeSlot] using hwidth) hlast
                    exact (traceWritesDisjoint_writeSlot m j v tail
                      (m.slotAddr i) width).mp (by simpa using htail)

private theorem traceRuns_storage_lastWrite : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' → ∀ i,
      (∀ v, lastWriteValue trace i = some v →
        ∃ cell, m'.state.storage (m.slotAddr i) = some cell ∧
          cell.owner = m.owner ∧ cell.content = v) ∧
      (lastWriteValue trace i = none →
        (∀ old, m.state.storage (m.slotAddr i) = some old →
          traceWritesDisjoint m trace (m.slotAddr i) old.content.width) →
        m'.state.storage (m.slotAddr i) = m.state.storage (m.slotAddr i)) := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro i
      constructor
      · intro v hv
        simp [lastWriteValue] at hv
      · intro _ _; rfl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest => exact ih hrest
      | write j v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro i
              have hrec := ih hrest i
              constructor
              · intro w hw
                cases hlast : lastWriteValue tail i with
                | some w' =>
                    have hw' : w' = w := by
                      unfold lastWriteValue at hw
                      rw [hlast] at hw
                      injection hw
                    obtain ⟨cell, hcell, howner, hcontent⟩ := hrec.1 w' hlast
                    refine ⟨cell, ?_, ?_, ?_⟩
                    · simpa using hcell
                    · simpa using howner
                    · rw [hcontent, hw']
                | none =>
                    unfold lastWriteValue at hw
                    rw [hlast] at hw
                    have hji : j = i := by
                      by_cases h : j = i
                      · exact h
                      · exfalso
                        simp [h] at hw
                    have hwv : v = w := by
                      simpa [hji] using hw
                    have hfinal : m'.state.storage (m.slotAddr i) =
                        (writeSlot m j v).state.storage (m.slotAddr i) := by
                      have h2 := hrec.2 hlast
                      exact h2 (by
                        intro old hOld
                        have hpos : 0 < v.width := by
                          rw [hwidth]; exact m.stridePos
                        have hself' : (writeSlot m j v).state.storage (m.slotAddr i) =
                            some { owner := m.owner, content := v } := by
                          rw [show j = i from hji]
                          exact writeSlot_storage_self m i v hpos
                        have hsomeEq : some ({ owner := m.owner, content := v } : Cell) =
                            some old := hself'.symm.trans hOld
                        have hcellEq : old = { owner := m.owner, content := v } :=
                          (Option.some.inj hsomeEq).symm
                        have hwidthOld : old.content.width = (writeSlot m j v).stride := by
                          rw [hcellEq]
                          simpa [writeSlot] using hwidth
                        exact traceRuns_writesDisjoint_of_legal hrest hwidthOld hlast)
                    refine ⟨{ owner := m.owner, content := v }, ?_, rfl, hwv⟩
                    rw [hfinal]
                    rw [show j = i from hji]
                    have hpos : 0 < v.width := by
                      rw [hwidth]; exact m.stridePos
                    exact writeSlot_storage_self m i v hpos
              · intro hnone hdisjTrace
                cases hlast : lastWriteValue tail i with
                | some w' =>
                    unfold lastWriteValue at hnone
                    rw [hlast] at hnone
                    simp at hnone
                | none =>
                    have hji : ¬ j = i := by
                      intro hji
                      unfold lastWriteValue at hnone
                      rw [hlast] at hnone
                      simp [hji] at hnone
                    have haddrNe : m.slotAddr i ≠ m.slotAddr j := by
                      intro h
                      exact (slotAddr_ne m (i := i) (j := j) hji) h.symm
                    have hrecNone := hrec.2 hlast (by
                      intro old hOld
                      have hOld' : setStorageAt m.state.storage (m.slotAddr j)
                          { owner := m.owner, content := v } (m.slotAddr i) = some old := by
                        simpa [writeSlot, SlotMemory.slotAddr] using hOld
                      rcases setStorageAt_eq_some_cases hOld' with
                        ⟨_, hself, _⟩ | ⟨_, oldPre, hOldPre, _, hEq⟩ | ⟨hzero, _⟩
                      · exact (haddrNe hself).elim
                      · have hEq' : old = oldPre := hEq
                        subst old
                        have hTail := (hdisjTrace oldPre hOldPre).2
                        exact (traceWritesDisjoint_writeSlot m j v tail
                          (m.slotAddr i) oldPre.content.width).mpr hTail
                      · have hvzero : v.width = 0 := by simpa using hzero
                        rw [hwidth] at hvzero
                        exfalso
                        have hpos := m.stridePos
                        rw [hvzero] at hpos
                        exact Nat.lt_irrefl 0 hpos)
                    have hm1 : (writeSlot m j v).state.storage (m.slotAddr i) =
                        m.state.storage (m.slotAddr i) := by
                      change setStorageAt m.state.storage (m.slotAddr j)
                        { owner := m.owner, content := v } (m.slotAddr i) = _
                      cases hStore : m.state.storage (m.slotAddr i) with
                      | none =>
                          rw [setStorageAt_other_none haddrNe hStore]
                      | some old =>
                          have hdisjOld := (hdisjTrace old hStore).1
                          exact setStorageAt_other_some_disjoint
                            (cell := { owner := m.owner, content := v })
                            haddrNe hStore hdisjOld
                    rw [show (writeSlot m j v).slotAddr i = m.slotAddr i from rfl] at hrecNone
                    rw [hrecNone, hm1]

private theorem traceRuns_storage_lastWrite_legal {m m' : SlotMemory}
    {trace : List CallbackEvent} (h : TraceRuns m trace m') {i : Nat} {old : Cell}
    (hwidthOld : old.content.width = m.stride)
    (hstore : m.state.storage (m.slotAddr i) = some old)
    (hnone : lastWriteValue trace i = none) :
    m'.state.storage (m.slotAddr i) = m.state.storage (m.slotAddr i) :=
  (traceRuns_storage_lastWrite h i).2 hnone (fun old' hOld' => by
    have hOldEq : old' = old := by
      rw [hstore] at hOld'
      exact (Option.some.inj hOld').symm
    rw [hOldEq]
    exact traceRuns_writesDisjoint_of_legal (width := old.content.width)
      h hwidthOld hnone)

private structure CallbackRun where
  before : SlotMemory
  after : SlotMemory
  result : ReadResult
  trace : List CallbackEvent

private def CallbackRun.wrote (r : CallbackRun) (i : Nat) : Prop :=
  wroteIn r.trace i

private def CallbackRun.reads (r : CallbackRun) (i : Nat) : Prop :=
  readIn r.trace i

private structure CallbackValid (r : CallbackRun) : Prop where
  runs : TraceRuns r.before r.trace r.after

private theorem callback_valid_cap {r : CallbackRun} (h : CallbackValid r) :
    r.after.cap = r.before.cap :=
  traceRuns_preserves_cap h.runs

private theorem callback_valid_wrote_readable {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hw : r.wrote i) : r.after.readable i :=
  traceRuns_wrote_readable h.runs hw

private theorem callback_valid_old_readable {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hr : r.before.readable i) : r.after.readable i :=
  traceRuns_preserves_readable h.runs hr

private theorem callback_valid_wrote_bound {r : CallbackRun} (h : CallbackValid r)
    {i : Nat} (hw : r.wrote i) : i < r.before.cap :=
  traceRuns_wrote_bound h.runs hw

private theorem traceRuns_preserves_initReadable : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    (∀ j, m.initialized j → m.readable j) →
    ∀ j, m'.initialized j → m'.readable j := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro hinit j hj
      exact hinit j hj
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest =>
              intro hinit j hj
              exact ih hrest hinit j hj
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro hinit j hj
              have hinit1 := writeSlot_initialized_readable m i v hcap hwidth hsrc hinit
              exact ih hrest hinit1 j hj

private theorem traceRuns_preserves_bufferLayout : ∀ {m m' : SlotMemory}
    {trace : List CallbackEvent}, TraceRuns m trace m' →
    BufferLayout m → BufferLayout m' := by
  intro m m' trace h
  induction trace generalizing m m' with
  | nil =>
      cases h
      intro hl
      exact hl
  | cons event tail ih =>
      cases event with
      | read i =>
          cases h with
          | read _ hrest =>
              intro hl
              exact ih hrest hl
      | write i v =>
          cases h with
          | write hcap hwidth hsrc hrest =>
              intro hl
              exact ih hrest (writeSlot_bufferLayout m i v hcap hwidth hsrc hl)

private theorem callback_valid_bufferLayout {r : CallbackRun} (h : CallbackValid r)
    (hlayout : BufferLayout r.before) : BufferLayout r.after :=
  traceRuns_preserves_bufferLayout h.runs hlayout

private def CallbackRun.thisCallFresh (r : CallbackRun) (n : Nat) : Prop :=
  r.after.appendReady n ∧ ∀ i, i < n → r.wrote i

private inductive ReadFailure where
  | capacity
  deriving DecidableEq

private inductive LoopAction where
  | append (n : Nat)
  | finish
  | propagate
  | failed

private def sliceCheck (cap n : Nat) : Except ReadFailure Unit :=
  if n ≤ cap then .ok () else .error .capacity

private def readToBytesAction (cap : Nat) (result : ReadResult) :
    Except ReadFailure LoopAction :=
  match result with
  | .ok 0 => .ok .finish
  | .ok n =>
      match sliceCheck cap n with
      | .error code => .error code
      | .ok () => .ok (.append n)
  | .err => .ok .propagate

private theorem ok_zero_finishes (cap : Nat) :
    readToBytesAction cap (.ok 0) = .ok .finish := rfl

private theorem err_propagates (cap : Nat) :
    readToBytesAction cap .err = .ok .propagate := rfl

private theorem over_capacity_action_fails (cap n : Nat) (h : cap < n) :
    readToBytesAction cap (.ok n) = .error .capacity := by
  cases n with
  | zero => omega
  | succ k =>
      simp only [readToBytesAction, sliceCheck]
      rw [ite_eq_right (Nat.not_le.mpr h)]

private theorem within_capacity_appends (cap n : Nat) (hpos : 0 < n)
    (hle : n ≤ cap) :
    readToBytesAction cap (.ok n) = .ok (.append n) := by
  cases n with
  | zero => omega
  | succ k =>
      simp only [readToBytesAction]
      unfold sliceCheck
      rw [ite_eq_left hle]

private structure OutputQueue where
  size : Nat
  dropped : Bool

private def OutputQueue.appendBytes (o : OutputQueue) (n : Nat) : OutputQueue :=
  { o with size := o.size + n }

private def OutputQueue.drop (o : OutputQueue) : OutputQueue :=
  { o with dropped := true }

private def executeReadStep (r : CallbackRun) (out : OutputQueue) :
    LoopAction × SlotMemory × OutputQueue :=
  match r.result with
  | .ok 0 => (.finish, r.after, out)
  | .ok n =>
      match sliceCheck r.before.cap n with
      | .ok () => (.append n, r.after, out.appendBytes n)
      | .error _ => (.failed, r.after, out)
  | .err => (.propagate, r.after, out.drop)

/-- One iteration of the `read_to_bytes` loop: a callback run plus the number
of buffer bytes appended after it (zero for the finish/error rounds). -/
private structure ReadRound where
  run : CallbackRun
  appended : Nat

/-- Finite callback rounds reusing the same buffer memory between rounds. -/
private inductive ReadLoopRuns : SlotMemory → List ReadRound → SlotMemory → Prop
  | nil (m : SlotMemory) : ReadLoopRuns m [] m
  | append {m m' : SlotMemory} {r : CallbackRun} {n : Nat}
      {rest : List ReadRound}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .ok n) (hpos : 0 < n)
      (hfresh : r.thisCallFresh n)
      (hrest : ReadLoopRuns r.after rest m') :
      ReadLoopRuns m ({ run := r, appended := n } :: rest) m'
  | finish {m : SlotMemory} {r : CallbackRun}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .ok 0) :
      ReadLoopRuns m [{ run := r, appended := 0 }] r.after
  | error {m : SlotMemory} {r : CallbackRun}
      (hbefore : r.before = m) (hvalid : CallbackValid r)
      (hresult : r.result = .err) :
      ReadLoopRuns m [{ run := r, appended := 0 }] r.after

private theorem readLoopRuns_bufferLayout {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    (hlayout : BufferLayout m) : BufferLayout m' := by
  induction h with
  | nil => exact hlayout
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      exact ih (callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout))
  | finish hbefore hvalid hresult =>
      exact callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)
  | error hbefore hvalid hresult =>
      exact callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)

private theorem readLoopRuns_cap_same {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m') : m'.cap = m.cap := by
  induction h with
  | nil => rfl
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      rw [ih, callback_valid_cap hvalid, hbefore]
  | finish hbefore hvalid hresult =>
      rw [callback_valid_cap hvalid, hbefore]
  | error hbefore hvalid hresult =>
      rw [callback_valid_cap hvalid, hbefore]

private theorem readLoopRuns_rounds_bufferLayout {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    (hlayout : BufferLayout m) {item : ReadRound} (hmem : item ∈ rounds) :
    BufferLayout item.run.before ∧ BufferLayout item.run.after := by
  induction h with
  | nil => simp at hmem
  | append hbefore hvalid hresult hpos hfresh hrest ih =>
      simp only [List.mem_cons] at hmem
      rcases hmem with rfl | htail
      · refine ⟨?_, ?_⟩
        · rw [hbefore]
          exact hlayout
        · apply callback_valid_bufferLayout hvalid
          rw [hbefore]
          exact hlayout
      · exact ih (callback_valid_bufferLayout hvalid (by rw [hbefore]; exact hlayout)) htail
  | finish hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      refine ⟨?_, ?_⟩
      · rw [hbefore]
        exact hlayout
      · apply callback_valid_bufferLayout hvalid
        rw [hbefore]
        exact hlayout
  | error hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      refine ⟨?_, ?_⟩
      · rw [hbefore]
        exact hlayout
      · apply callback_valid_bufferLayout hvalid
        rw [hbefore]
        exact hlayout

private theorem readLoopRuns_round_facts {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    {item : ReadRound} (hmem : item ∈ rounds) (hpos : 0 < item.appended) :
    CallbackValid item.run ∧ item.run.thisCallFresh item.appended ∧
      item.run.result = .ok item.appended ∧
      ∀ j, j < item.appended → item.run.wrote j := by
  induction h with
  | nil => simp at hmem
  | append hbefore hvalid hresult hpos0 hfresh hrest ih =>
      simp only [List.mem_cons] at hmem
      rcases hmem with rfl | htail
      · exact ⟨hvalid, hfresh, hresult, fun j hj => hfresh.2 j hj⟩
      · exact ih htail
  | finish hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      simp at hpos
  | error hbefore hvalid hresult =>
      simp only [List.mem_singleton] at hmem
      subst item
      simp at hpos

private theorem readLoopRuns_appended_from_round {m m' : SlotMemory}
    {rounds : List ReadRound} (h : ReadLoopRuns m rounds m')
    {item : ReadRound} (hmem : item ∈ rounds) (hpos : 0 < item.appended)
    {j : Nat} (hj : j < item.appended) :
    ∃ cell v,
      item.run.after.state.storage (item.run.after.slotAddr j) = some cell ∧
      cell.content = v ∧
      lastWriteValue item.run.trace j = some v ∧
      item.run.wrote j := by
  obtain ⟨hvalid, _, _, hwrote⟩ := readLoopRuns_round_facts h hmem hpos
  have hw := hwrote j hj
  obtain ⟨v, hlast⟩ := lastWriteValue_some_of_wroteIn hw
  have hst := (traceRuns_storage_lastWrite hvalid.runs j).1 v hlast
  rcases hst with ⟨cell, hcell, _, hcontent⟩
  refine ⟨cell, v, ?_, hcontent, hlast, hw⟩
  rw [traceRuns_slotAddr hvalid.runs j]
  exact hcell

/-! ### Callback boundary theorems and two-slot examples -/

private def sameMemoryRun (m : SlotMemory) (result : ReadResult) : CallbackRun :=
  { before := m, after := m, result := result, trace := [] }

private theorem sameMemoryRun_valid (m : SlotMemory) (result : ReadResult) :
    CallbackValid (sameMemoryRun m result) :=
  ⟨TraceRuns.nil m⟩

private theorem callback_append_from_readability {r : CallbackRun} {n : Nat}
    (hcap : r.after.cap = r.before.cap) (hbound : n ≤ r.before.cap)
    (hread : ∀ i, i < n → r.after.readable i) :
    r.after.appendReady n := by
  exact ⟨by rw [hcap]; exact hbound, hread⟩

private theorem callback_fresh_from_writes {r : CallbackRun} {n : Nat}
    (hvalid : CallbackValid r) (hbound : n ≤ r.before.cap)
    (hwrote : ∀ i, i < n → r.wrote i) :
    r.thisCallFresh n := by
  refine ⟨⟨?_, ?_⟩, hwrote⟩
  · rw [callback_valid_cap hvalid]
    exact hbound
  · intro i hi
    exact callback_valid_wrote_readable hvalid (hwrote i hi)

private theorem read_before_write_rejected (m : SlotMemory) (i : Nat) (v : Value)
    (hnot : ¬ m.readable i) (after : SlotMemory) :
    ¬ TraceRuns m [.read i, .write i v] after := by
  intro h
  cases h with
  | read hr _ => exact hnot hr

private theorem write_then_read_executes (m : SlotMemory) (i : Nat) (v : Value)
    (hcap : i < m.cap) (hwidth : v.width = m.stride)
    (hsrc : ValueSourced m.state v) :
    TraceRuns m [.write i v, .read i] (writeSlot m i v) := by
  refine TraceRuns.write (m := m) (i := i) (v := v)
    (rest := [.read i]) (m' := writeSlot m i v)
    hcap hwidth hsrc ?_
  refine TraceRuns.read (m := writeSlot m i v) (i := i) ?_ (TraceRuns.nil _)
  exact writeSlot_readable_self m i v hcap hwidth hsrc

private theorem read_then_write_same_sets (i : Nat) (v : Value) :
    wroteIn [.read i, .write i v] i ∧ readIn [.read i, .write i v] i ∧
      wroteIn [.write i v, .read i] i ∧ readIn [.write i v, .read i] i := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact Or.inl rfl
  · exact Or.inl rfl
  · exact Or.inl rfl
  · exact Or.inl rfl

private theorem count_alone_not_readable {m : SlotMemory} {i : Nat}
    (hnot : ¬ m.readable i) :
    ∃ r : CallbackRun, r.result = .ok (i + 1) ∧ r.before = m ∧
      CallbackValid r ∧ ¬ r.after.appendReady (i + 1) := by
  let r := sameMemoryRun m (.ok (i + 1))
  have hvalid : CallbackValid r := sameMemoryRun_valid m (.ok (i + 1))
  refine ⟨r, rfl, rfl, hvalid, ?_⟩
  intro h
  have hri := h.2 i (Nat.lt_succ_self i)
  exact hnot (by simpa [r, sameMemoryRun] using hri)

private theorem count_alone_not_fresh {m : SlotMemory} (hcap : 0 < m.cap)
    (hread : m.readable 0) :
    ∃ r : CallbackRun, r.result = .ok 1 ∧ r.before = m ∧
      CallbackValid r ∧ r.after.appendReady 1 ∧ ¬ r.thisCallFresh 1 := by
  let r := sameMemoryRun m (.ok 1)
  have hvalid : CallbackValid r := sameMemoryRun_valid m (.ok 1)
  have hready : r.after.appendReady 1 := by
    refine ⟨by dsimp [r, sameMemoryRun]; omega, ?_⟩
    intro i hi
    have hi0 : i = 0 := by omega
    subst hi0
    dsimp [r, sameMemoryRun]
    exact hread
  refine ⟨r, rfl, rfl, hvalid, hready, ?_⟩
  intro hfresh
  have hw : r.wrote 0 := hfresh.2 0 (by decide)
  exact hw

private theorem callback_read_requires {r : CallbackRun} {i : Nat}
    (hvalid : CallbackValid r) (hread : r.reads i)
    (hnot : ¬ r.before.readable i) : r.wrote i := by
  rcases traceRuns_read_requires_prior hvalid.runs hread with hbefore | hwrote
  · exact absurd hbefore hnot
  · exact hwrote

private theorem callback_effect_survives_error {r : CallbackRun}
    (hres : r.result = .err) (out : OutputQueue) :
    executeReadStep r out = (.propagate, r.after, out.drop) := by
  unfold executeReadStep
  rw [hres]

private theorem over_capacity_step_keeps_callback_effects {r : CallbackRun}
    {n cap : Nat} (hres : r.result = .ok n) (hcap : r.before.cap = cap)
    (hover : cap < n) (out : OutputQueue) :
    executeReadStep r out = (.failed, r.after, out) := by
  cases n with
  | zero => omega
  | succ k =>
      unfold executeReadStep
      rw [hres]
      simp only [sliceCheck]
      rw [hcap]
      rw [ite_eq_right (Nat.not_le.mpr hover)]

end YianSafety
