module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.Vec.Basic
import all YianSafety.Stdlib.Vec.Allocation
import all YianSafety.Stdlib.Vec.Operations

/-! String push write ranges, UTF-8 length selection and spare composition -/

namespace YianSafety

/-! ## String.push and write/advance ordering (T010) -/

private def writeRange (v : VecState) (start : Nat) (count : Nat)
    (bytes : Nat → Value) : VecState :=
  match count with
  | 0 => v
  | k + 1 => writeVecSlot (writeRange v start k bytes) (start + k) (bytes k)

private structure WriteRangeShape (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (w : VecState) : Prop where
  len : w.len = v.len
  cap : w.mem.cap = v.mem.cap
  memStride : w.mem.stride = v.mem.stride
  owner : w.mem.owner = v.mem.owner
  base : w.mem.base = v.mem.base
  objects : w.mem.state.objects = v.mem.state.objects
  token : w.token = v.token
  stride : w.stride = v.stride
  live : w.live = v.live
  slotAddr : ∀ i, w.mem.slotAddr i = v.mem.slotAddr i
  written : ∀ j, j < count → w.mem.written (start + j)
  outside : ∀ addr,
    (∀ j, j < count →
      addr ≠ v.mem.slotAddr (start + j) ∧
        ∀ old, v.mem.state.storage addr = some old →
          ByteRange.disjoint ⟨addr, old.content.width⟩
            ⟨v.mem.slotAddr (start + j), (bytes j).width⟩) →
    w.mem.state.storage addr = v.mem.state.storage addr
  stored : ∀ j, j < count → w.mem.state.storage (w.mem.slotAddr (start + j)) =
    some { owner := v.mem.owner, content := bytes j }

private structure WriteRangeFacts (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (w : VecState) : Prop where
  shape : WriteRangeShape v start count bytes w
  inv : VecInv w
  readable : ∀ j, j < count → w.mem.readable (start + j)

private theorem writeRange_all {v : VecState} {start count : Nat}
    {bytes : Nat → Value}
    (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    WriteRangeShape v start count bytes (writeRange v start count bytes) ∧
      (VecInv v → start + count ≤ v.mem.cap →
        (∀ j, j < count → ValueSourced v.mem.state (bytes j)) →
        VecInv (writeRange v start count bytes) ∧
          (∀ j, j < count →
            (writeRange v start count bytes).mem.readable (start + j))) := by
  induction count with
  | zero =>
      refine ⟨?_, ?_⟩
      · refine
          { len := rfl
            cap := rfl
            memStride := rfl
            owner := rfl
            base := rfl
            objects := rfl
            token := rfl
            stride := rfl
            live := rfl
            slotAddr := fun _ => rfl
            written := by intro j hj; omega
            outside := by intro _ _; rfl
            stored := by intro j hj; omega }
      · intro hinv hcap hsource
        exact ⟨hinv, by intro j hj; omega⟩
  | succ k ih =>
      have hwidthPrev : ∀ j, j < k → (bytes j).width = v.mem.stride :=
        fun j hj => hwidth j (by omega)
      have hprev := ih hwidthPrev
      have hprevShape := hprev.1
      have hwidthK : (bytes k).width = v.mem.stride := hwidth k (by omega)
      unfold writeRange
      constructor
      · refine
          { len := hprevShape.len
            cap := by simpa [writeVecSlot, writeSlot] using hprevShape.cap
            memStride := by simpa [writeVecSlot, writeSlot] using hprevShape.memStride
            owner := by simpa [writeVecSlot, writeSlot] using hprevShape.owner
            base := by simpa [writeVecSlot, writeSlot] using hprevShape.base
            objects := by simpa [writeVecSlot, writeSlot] using hprevShape.objects
            token := by simpa [writeVecSlot] using hprevShape.token
            stride := by simpa [writeVecSlot] using hprevShape.stride
            live := by simpa [writeVecSlot] using hprevShape.live
            slotAddr := by
              intro i
              simpa [writeVecSlot, writeSlot, SlotMemory.slotAddr] using hprevShape.slotAddr i
            written := by
              intro j hj
              by_cases hjk : j < k
              · have h := hprevShape.written j hjk
                simp [writeVecSlot, writeSlot, h]
              · have hjeq : j = k := by omega
                subst j
                simp [writeVecSlot, writeSlot]
            outside := by
              intro addr hkeep
              have hprevOut := hprevShape.outside addr (fun j hj => hkeep j (by omega))
              have hne : (writeRange v start k bytes).mem.slotAddr (start + k) ≠ addr := by
                rw [hprevShape.slotAddr]
                exact (hkeep k (by omega)).1.symm
              have hdisj : ∀ old,
                  (writeRange v start k bytes).mem.state.storage addr = some old →
                    ByteRange.disjoint ⟨addr, old.content.width⟩
                      ⟨(writeRange v start k bytes).mem.slotAddr (start + k),
                        (bytes k).width⟩ := by
                intro old hOld
                have hOldV : v.mem.state.storage addr = some old := by
                  rw [← hprevOut]
                  exact hOld
                have hcond := (hkeep k (by omega)).2 old hOldV
                simpa [hprevShape.slotAddr] using hcond
              have hwrite := writeVecSlot_storage_other
                (v := writeRange v start k bytes) (i := start + k)
                (value := bytes k) (addr := addr) hne hdisj
              exact hwrite.trans hprevOut
            stored := by
              intro j hj
              by_cases hjk : j < k
              · have hwidthV : (bytes k).width =
                    (writeRange v start k bytes).mem.stride := by
                  rw [hwidthK, ← hprevShape.memStride]
                have hwidthOld : ∀ cell,
                    (writeRange v start k bytes).mem.state.storage
                        ((writeRange v start k bytes).mem.slotAddr (start + j)) =
                      some cell → cell.content.width =
                        (writeRange v start k bytes).mem.stride := by
                  intro cell hCell
                  have hOld := hprevShape.stored j hjk
                  rw [hOld] at hCell
                  have hEq : cell = { owner := v.mem.owner, content := bytes j } :=
                    (Option.some.inj hCell).symm
                  rw [hEq]
                  rw [hwidth j (by omega), ← hprevShape.memStride]
                have hstore := writeVecSlot_storage_other_slot
                  (v := writeRange v start k bytes) (i := start + k)
                  (j := start + j) (value := bytes k) (by omega)
                  hwidthV hwidthOld
                simpa [writeVecSlot, writeSlot, SlotMemory.slotAddr] using
                  hstore.trans (hprevShape.stored j hjk)
              · have hjeq : j = k := by omega
                subst j
                have hpos : 0 < (bytes k).width := by
                  rw [hwidthK]
                  exact v.mem.stridePos
                simpa [writeVecSlot, SlotMemory.slotAddr, hprevShape.owner] using
                  (writeVecSlot_storage_self (v := writeRange v start k bytes)
                    (i := start + k) (value := bytes k) hpos) }
      · intro hinv hcap hsource
        have hprevCond := hprev.2 hinv (by omega)
          (fun j hj => hsource j (by omega))
        have hindex : start + k < (writeRange v start k bytes).mem.cap := by
          rw [hprevShape.cap]; omega
        have hwidthk : (bytes k).width = (writeRange v start k bytes).stride.bytes := by
          rw [hprevShape.stride]
          exact hwidthK.trans hinv.strideEq
        have hwidthMem : (bytes k).width = (writeRange v start k bytes).mem.stride :=
          hwidthk.trans hprevCond.1.strideEq.symm
        have hsrcK : ValueSourced (writeRange v start k bytes).mem.state (bytes k) :=
          (valueSourced_objects_eq hprevShape.objects (bytes k)).mpr (hsource k (by omega))
        refine ⟨writeVecSlot_preserves_inv hprevCond.1 hindex hwidthk hsrcK, ?_⟩
        intro j hj
        by_cases hjk : j < k
        · exact writeVecSlot_readable_other (v := writeRange v start k bytes)
            (i := start + k) (j := start + j) (value := bytes k) (by omega)
            hwidthMem (hprevCond.2 j hjk)
        · have hjeq : j = k := by omega
          subst j
          exact writeVecSlot_readable_self hindex hwidthMem hsrcK

private theorem writeRange_shape {v : VecState} {start count : Nat}
    {bytes : Nat → Value}
    (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    WriteRangeShape v start count bytes (writeRange v start count bytes) :=
  (writeRange_all (v := v) (start := start) (count := count) (bytes := bytes) hwidth).1

private theorem writeRange_spec {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hinv : VecInv v) (hcap : start + count ≤ v.mem.cap)
    (hwidth : ∀ j, j < count → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced v.mem.state (bytes j)) :
    WriteRangeFacts v start count bytes (writeRange v start count bytes) := by
  have hwidthMem : ∀ j, j < count → (bytes j).width = v.mem.stride := by
    intro j hj
    rw [hwidth j hj, ← hinv.strideEq]
  have hall := writeRange_all (v := v) (start := start) (count := count)
    (bytes := bytes) hwidthMem
  obtain ⟨hinvOut, hreadOut⟩ := hall.2 hinv hcap hsource
  exact ⟨hall.1, hinvOut, hreadOut⟩

private theorem writeRange_objects (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    (writeRange v start count bytes).mem.state.objects = v.mem.state.objects :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).objects

private theorem writeRange_cap (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    (writeRange v start count bytes).mem.cap = v.mem.cap :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).cap

private theorem writeRange_stride_owner (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    (writeRange v start count bytes).mem.stride = v.mem.stride ∧
      (writeRange v start count bytes).mem.owner = v.mem.owner :=
  let h := writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth
  ⟨h.memStride, h.owner⟩

private theorem writeRange_preserves_inv {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hinv : VecInv v) (hcap : start + count ≤ v.mem.cap)
    (hwidth : ∀ j, j < count → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced v.mem.state (bytes j)) :
    VecInv (writeRange v start count bytes) :=
  (writeRange_spec hinv hcap hwidth hsource).inv

private theorem writeRange_written {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    ∀ j, j < count → (writeRange v start count bytes).mem.written (start + j) :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).written

private theorem writeRange_readable {v : VecState} {start count : Nat}
    {bytes : Nat → Value} (hinv : VecInv v) (hcap : start + count ≤ v.mem.cap)
    (hwidth : ∀ j, j < count → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < count → ValueSourced v.mem.state (bytes j)) :
    ∀ j, j < count → (writeRange v start count bytes).mem.readable (start + j) :=
  (writeRange_spec hinv hcap hwidth hsource).readable

private theorem writeRange_len (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    (writeRange v start count bytes).len = v.len :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).len

private theorem writeRange_base (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride) :
    (writeRange v start count bytes).mem.base = v.mem.base :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).base

private theorem writeRange_slotAddr (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride)
    (i : Nat) :
    (writeRange v start count bytes).mem.slotAddr i = v.mem.slotAddr i :=
  (writeRange_shape (v := v) (start := start) (count := count) (bytes := bytes) hwidth).slotAddr i

private theorem writeRange_storage_at (v : VecState) (start count : Nat)
    (bytes : Nat → Value) (hwidth : ∀ j, j < count → (bytes j).width = v.mem.stride)
    {j : Nat} (hj : j < count) :
    (writeRange v start count bytes).mem.state.storage (v.mem.slotAddr (start + j)) =
      some { owner := v.mem.owner, content := bytes j } := by
  have h := writeRange_shape (v := v) (start := start) (count := count)
    (bytes := bytes) hwidth
  rw [← h.slotAddr (start + j)]
  exact h.stored j hj

private def stringPushStep (v : VecState) (n : Nat) (bytes : Nat → Value) :
    Option VecState :=
  if _h : 1 ≤ n ∧ n ≤ 4 then
    some (advanceLen (writeRange v v.len n bytes) n)
  else
    none

private theorem string_push_spec {v : VecState} {n : Nat} {bytes : Nat → Value}
    (hinv : VecInv v) (hn1 : 1 ≤ n) (hn4 : n ≤ 4)
    (hcap : v.len + n ≤ v.mem.cap)
    (hwidth : ∀ j, j < n → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < n → ValueSourced v.mem.state (bytes j)) :
    ∃ result, stringPushStep v n bytes = some result ∧
      VecInv result ∧ result.len = v.len + n ∧
      (∀ i, i < v.len → result.mem.readable i) ∧
      (∀ j, j < n → result.mem.readable (v.len + j)) ∧
      (∀ j, j < n → (writeRange v v.len n bytes).mem.written (v.len + j)) := by
  have hw := writeRange_spec (v := v) (start := v.len) (count := n)
    (bytes := bytes) hinv hcap hwidth hsource
  have hcapResize : (writeRange v v.len n bytes).len + n ≤
      (writeRange v v.len n bytes).mem.cap := by
    rw [hw.shape.len, hw.shape.cap]
    exact hcap
  have hnew := advanceLen_preserves_inv (v := writeRange v v.len n bytes)
    (count := n) hw.inv hcapResize
    (by intro j hj; rw [hw.shape.len]; exact hw.readable j hj)
  refine ⟨advanceLen (writeRange v v.len n bytes) n, ?_, hnew, ?_, ?_, ?_, ?_⟩
  · unfold stringPushStep
    rw [dite_eq_left ⟨hn1, hn4⟩]
  · simp [advanceLen, hw.shape.len]
  · intro i hi
    simpa [advanceLen] using hw.inv.prefix i (by rw [hw.shape.len]; exact hi)
  · intro j hj
    simpa [advanceLen] using hw.readable j hj
  · intro j hj
    have hwidthMem : ∀ j, j < n → (bytes j).width = v.mem.stride := by
      intro j hj
      rw [hwidth j hj, ← hinv.strideEq]
    exact writeRange_written (v := v) (start := v.len) (count := n)
      (bytes := bytes) hwidthMem j hj

private theorem string_push_n_branch (n : Nat) (hn1 : 1 ≤ n) (hn4 : n ≤ 4) :
    n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by
  omega

private def stringPushLen (code : Nat) : Nat :=
  if code ≤ 0x7F then 1
  else if code ≤ 0x7FF then 2
  else if code ≤ 0xFFFF then 3
  else 4

private theorem string_push_code_range (code : Nat) :
    1 ≤ stringPushLen code ∧ stringPushLen code ≤ 4 := by
  unfold stringPushLen
  split
  · omega
  · split
    · omega
    · split <;> omega

private theorem string_push_from_code {v : VecState} {code : Nat}
    {bytes : Nat → Value} (hinv : VecInv v)
    (hcap : v.len + stringPushLen code ≤ v.mem.cap)
    (hwidth : ∀ j, j < stringPushLen code → (bytes j).width = v.stride.bytes)
    (hsource : ∀ j, j < stringPushLen code → ValueSourced v.mem.state (bytes j)) :
    let n := stringPushLen code
    ∃ result, stringPushStep v n bytes = some result ∧
      VecInv result ∧ result.len = v.len + n ∧
      (∀ i, i < v.len → result.mem.readable i) ∧
      (∀ j, j < n → result.mem.readable (v.len + j)) ∧
      (∀ j, j < n → (writeRange v v.len n bytes).mem.written (v.len + j)) := by
  have hr := string_push_code_range code
  exact string_push_spec (v := v) (n := stringPushLen code) (bytes := bytes)
    hinv hr.1 hr.2 hcap hwidth hsource

private theorem string_push_composed {before reserved : VecState} {code : Nat}
    {bytes : Nat → Value} (hbeforeInv : VecInv before)
    (hreserve : ReserveStep before reserved (stringPushLen code))
    (hwidth : ∀ j, j < stringPushLen code → (bytes j).width = reserved.stride.bytes)
    (hsource : ∀ j, j < stringPushLen code →
      ValueSourced reserved.mem.state (bytes j)) :
    ∃ sp : SpareResult before reserved (stringPushLen code),
      sp.pointerAddr = reserved.mem.slotAddr reserved.len ∧
      sp.pointerToken = reserved.token ∧
      ∃ out : VecState,
        stringPushStep reserved (stringPushLen code) bytes = some out ∧
          VecInv out ∧ out.len = before.len + stringPushLen code ∧
          (∀ i, i < before.len → out.mem.readable i) ∧
          (∀ j, j < stringPushLen code → out.mem.readable (before.len + j)) ∧
          (∀ j, j < stringPushLen code →
            (writeRange reserved reserved.len (stringPushLen code) bytes).mem.written
              (reserved.len + j)) ∧
          (∀ j, j < stringPushLen code →
            (writeRange reserved reserved.len (stringPushLen code) bytes).mem.state.storage
                (sp.pointerAddr + j * reserved.mem.stride) =
              some { owner := reserved.mem.owner, content := bytes j }) := by
  obtain ⟨sp, hptr, htok, _⟩ := spare_result_of_reserve hbeforeInv hreserve
  have hinv : VecInv reserved := spare_result_inv sp
  have hlenSame : reserved.len = before.len := spare_result_len_same sp
  have hcapacity : before.len + stringPushLen code ≤ reserved.mem.cap :=
    spare_result_capacity sp
  have hcap : reserved.len + stringPushLen code ≤ reserved.mem.cap := by
    rw [hlenSame]
    exact hcapacity
  have hrange := string_push_from_code (v := reserved) (code := code) (bytes := bytes)
    hinv hcap hwidth hsource
  obtain ⟨out, hstep, hinvOut, hlenOut, hold, hnew, hwritten⟩ := hrange
  refine ⟨sp, hptr, htok, out, hstep, hinvOut, ?_, ?_, ?_, ?_, ?_⟩
  · rw [hlenOut, hlenSame]
  · intro i hi
    have hi' : i < before.len := hi
    have hread := hold i (by rw [hlenSame]; exact hi')
    simpa [hlenSame] using hread
  · intro j hj
    have hread := hnew j hj
    simpa [hlenSame] using hread
  · intro j hj
    have hw := hwritten j hj
    simpa [hlenSame] using hw
  · intro j hj
    have hstore := (writeRange_spec (v := reserved) (start := reserved.len)
      (count := stringPushLen code) (bytes := bytes) hinv hcap hwidth hsource).shape.stored j hj
    have hbaseAddr : reserved.mem.slotAddr (reserved.len + j) =
        sp.pointerAddr + j * reserved.mem.stride := by
      unfold SlotMemory.slotAddr
      rw [hptr]
      unfold SlotMemory.slotAddr
      rw [Nat.add_mul, Nat.add_assoc]
    rw [(writeRange_spec (v := reserved) (start := reserved.len)
      (count := stringPushLen code) (bytes := bytes) hinv hcap hwidth hsource).shape.slotAddr
        (reserved.len + j), hbaseAddr] at hstore
    exact hstore

end YianSafety
