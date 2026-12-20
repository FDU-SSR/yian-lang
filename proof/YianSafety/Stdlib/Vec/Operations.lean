module

import YianSafety.Core.Safety
import all YianSafety.Stdlib.Initialization
import all YianSafety.Stdlib.Vec.Basic
import all YianSafety.Stdlib.Vec.Allocation

/-! Vec push, pop, slice view, advance length and spare contracts -/

namespace YianSafety

private theorem push_slot_preserves_inv {v : VecState} {value : Value}
    (hinv : VecInv v) (hspace : v.len < v.mem.cap)
    (hwidth : value.width = v.stride.bytes)
    (hsource : ValueSourced v.mem.state value) :
    VecInv { writeVecSlot v v.len value with len := v.len + 1 } := by
  have hwrite := writeVecSlot_preserves_inv (v := v) (i := v.len) (value := value)
    hinv hspace hwidth hsource
  have hread : (writeVecSlot v v.len value).mem.readable v.len :=
    writeVecSlot_readable_self hspace (by rw [hinv.strideEq]; exact hwidth) hsource
  exact lenSucc_preserves_inv hwrite hspace hread

private def popVec (v : VecState) : Option (Value × VecState) :=
  if _hzero : v.len = 0 then none
  else
    let last := v.len - 1
    let v' := { v with len := last }
    match readSlotValue v' last with
    | some value => some (value, v')
    | none => none

private theorem pop_empty_none (v : VecState) (hzero : v.len = 0) :
    popVec v = none := by
  unfold popVec
  rw [dite_eq_left hzero]

private theorem pop_nonempty_result {v : VecState} (hinv : VecInv v) (hpos : 0 < v.len) :
    ∃ value v', popVec v = some (value, v') ∧ v' = { v with len := v.len - 1 } ∧
      VecInv v' := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle,
    hprefix, hinit, hcap0, hcapPos⟩
  unfold popVec
  have hzero : ¬ v.len = 0 := by omega
  rw [dite_eq_right hzero]
  have hread : v.mem.readable (v.len - 1) := hprefix (v.len - 1) (by omega)
  have hval : ∃ value, readSlotValue { v with len := v.len - 1 } (v.len - 1) =
      some value := by
    apply readSlotValue_of_readable (v := { v with len := v.len - 1 })
    exact hread
  rcases hval with ⟨value, hvalue⟩
  refine ⟨value, { v with len := v.len - 1 }, ?_, rfl, ?_⟩
  · simp only [hvalue]
  · refine ⟨hstride, htok, hbase, hreq, hfitmax, haddr, ?_, ?_, hinit, ?_, ?_⟩
    · change v.len - 1 ≤ v.mem.cap
      omega
    · intro i hi
      change i < v.len - 1 at hi
      exact hprefix i (by omega)
    · intro hcapzero
      have h0 : v.mem.cap = 0 := by simpa using hcapzero
      have hz := hcap0 h0
      omega
    · exact hcapPos

/-! ## Push, as_slice and pop contracts (T009) -/

private inductive PushStep (v : VecState) (value : Value) : VecState → Prop
  | inPlace (hinv : VecInv v) (hspace : v.len < v.mem.cap)
      (hwidth : value.width = v.stride.bytes)
      (hsource : ValueSourced v.mem.state value) :
      PushStep v value { writeVecSlot v v.len value with len := v.len + 1 }
  | grown {new : VecState} {newCap : Nat} (hres : GrowResult v new newCap)
      (hspace : new.len < new.mem.cap)
      (hwidth : value.width = new.stride.bytes)
      (hsource : ValueSourced new.mem.state value) :
      PushStep v value { writeVecSlot new new.len value with len := new.len + 1 }

private theorem push_step_preserves_inv {v : VecState} {value : Value} {v' : VecState}
    (h : PushStep v value v') : VecInv v' := by
  cases h with
  | inPlace hinv hspace hwidth hsource =>
      exact push_slot_preserves_inv hinv hspace hwidth hsource
  | grown hres hspace hwidth hsource =>
      exact push_slot_preserves_inv (grow_result_inv hres) hspace hwidth hsource

private theorem push_step_len {v : VecState} {value : Value} : ∀ {v' : VecState},
    PushStep v value v' → v'.len = v.len + 1 := by
  intro v' h
  cases h with
  | inPlace _ _ _ _ => rfl
  | grown hres _ _ _ =>
      have hlen := grow_result_len hres
      rw [hlen]

private theorem as_slice_view_exists {v : VecState} (hinv : VecInv v) :
    ∃ auth, Within { start := 0, extent := v.len * v.stride.bytes }
        v.mem.owner.origin.userRange ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).origin =
        v.mem.owner.origin ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).token =
        v.token ∧
      (View.slice v.mem.owner.origin v.token v.stride 0 v.len auth).sliceLength? =
        some v.len := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfit, haddr, hlenle, hprefix, hinit,
    hcap0, hcapPos⟩
  have hwithin : Within { start := 0, extent := v.len * v.stride.bytes }
      v.mem.owner.origin.userRange := by
    unfold Within ByteRange.stop Origin.userRange
    simp only
    constructor
    · exact Nat.zero_le _
    · rw [hreq]
      simpa using Nat.mul_le_mul_right v.stride.bytes hlenle
  refine ⟨hwithin, hwithin, rfl, rfl, rfl⟩

private def SliceReadable (v : VecState) (w : View) : Prop :=
  match w with
  | .slice origin token stride start len _auth =>
      start = 0 ∧ stride = v.stride ∧ token = v.token ∧
        origin = v.mem.owner.origin ∧ ∀ i, i < len → v.mem.readable i
  | _ => False

private theorem pop_keeps_old_slice_readable {v : VecState} (hinv : VecInv v)
    (hpos : 0 < v.len) (w : View) (hs : SliceReadable v w) :
    ∃ value v', popVec v = some (value, v') ∧ SliceReadable v' w ∧
      v'.len = v.len - 1 := by
  obtain ⟨value, v', hpop, hv', hinv'⟩ := pop_nonempty_result hinv hpos
  refine ⟨value, v', hpop, ?_, ?_⟩
  · subst hv'
    cases w with
    | slice origin token stride start len auth =>
        simp only [SliceReadable] at hs ⊢
        exact ⟨hs.1, hs.2.1, hs.2.2.1, hs.2.2.2.1, hs.2.2.2.2⟩
    | _ => simp [SliceReadable] at hs
  · rw [hv']

private theorem pop_old_last_still_readable {v : VecState} (hinv : VecInv v)
    (hpos : 0 < v.len) :
    ∃ value v', popVec v = some (value, v') ∧
      v'.mem.readable (v.len - 1) := by
  obtain ⟨value, v', hpop, hv', hinv'⟩ := pop_nonempty_result hinv hpos
  refine ⟨value, v', hpop, ?_⟩
  subst hv'
  exact hinv.prefix (v.len - 1) (by omega)

private theorem pop_after_last_empty_none {v' : VecState}
    (hzero : v'.len = 0) :
    popVec v' = none :=
  pop_empty_none v' hzero

private def advanceLen (v : VecState) (count : Nat) : VecState :=
  { v with len := v.len + count }

private theorem advanceLen_preserves_inv {v : VecState} {count : Nat}
    (hinv : VecInv v) (hcap : v.len + count ≤ v.mem.cap)
    (hread : ∀ j, j < count → v.mem.readable (v.len + j)) :
    VecInv (advanceLen v count) := by
  rcases hinv with ⟨hstride, htok, hbase, hreq, hfitmax, haddr, hlenle, hprefix,
    hinit, hcap0, hcapPos⟩
  refine ⟨hstride, htok, hbase, hreq, hfitmax, haddr, ?_, ?_, hinit, ?_, ?_⟩
  · change v.len + count ≤ v.mem.cap
    exact hcap
  · intro i hi
    change i < v.len + count at hi
    by_cases hold : i < v.len
    · exact hprefix i hold
    · have hnew : ∃ j, j < count ∧ i = v.len + j := by
        refine ⟨i - v.len, ?_, ?_⟩ <;> omega
      rcases hnew with ⟨j, hj, rfl⟩
      exact hread j hj
  · intro hcapzero
    have h0 : v.mem.cap = 0 := by simpa [advanceLen] using hcapzero
    have hz := hcap0 h0
    constructor
    · change v.len + count = 0
      omega
    · simpa [advanceLen] using hz.2
  · intro hpos
    exact hcapPos (by simpa [advanceLen] using hpos)

private theorem advanceLen_inv_implies_capacity {v : VecState} {count : Nat}
    (h : VecInv (advanceLen v count)) : v.len + count ≤ v.mem.cap := by
  rcases h with ⟨_, _, _, _, _, _, hlenle, _, _, _, _⟩
  simpa [advanceLen] using hlenle

private theorem advance_without_write_breaks_inv :
    ¬ VecInv (advanceLen emptyVec 1) := by
  intro h
  have hcap := advanceLen_inv_implies_capacity (v := emptyVec) (count := 1) h
  simp [emptyVec, emptyVecMem] at hcap

/-- `spare(additional)` is derived from an actual `reserve` transition: the
pointer returned at `after.len` belongs to the post-reserve allocation and
uses its token/owner; on growth it points into the new allocation, on the
no-growth branch the reserve transition leaves the state unchanged. -/
private structure SpareResult (before after : VecState) (additional : Nat) where
  beforeInv : VecInv before
  reserveStep : ReserveStep before after additional
  pointerAddr : Nat
  pointerAddrEq : pointerAddr = after.mem.slotAddr after.len
  pointerToken : Token
  pointerTokenEq : pointerToken = after.token
  pointerOwner : ObjectId
  pointerOwnerEq : pointerOwner = after.mem.owner

private theorem spare_result_inv {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) : VecInv after :=
  reserve_step_inv h.beforeInv h.reserveStep

private theorem spare_result_len_same {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) : after.len = before.len :=
  reserve_step_len_same h.reserveStep

private theorem spare_result_capacity {before after : VecState} {additional : Nat}
    (h : SpareResult before after additional) :
    before.len + additional ≤ after.mem.cap :=
  reserve_step_capacity h.beforeInv h.reserveStep

private theorem spare_result_of_reserve {before after : VecState} {additional : Nat}
    (hinv : VecInv before) (h : ReserveStep before after additional) :
    ∃ sp : SpareResult before after additional,
      sp.pointerAddr = after.mem.slotAddr after.len ∧
      sp.pointerToken = after.token ∧
      sp.pointerOwner = after.mem.owner := by
  let sp : SpareResult before after additional :=
    { beforeInv := hinv, reserveStep := h,
      pointerAddr := after.mem.slotAddr after.len, pointerAddrEq := rfl,
      pointerToken := after.token, pointerTokenEq := rfl,
      pointerOwner := after.mem.owner, pointerOwnerEq := rfl }
  exact ⟨sp, rfl, rfl, rfl⟩

private theorem push_then_pop_lengths {v : VecState} {value : Value} {v1 : VecState}
    (hpush : PushStep v value v1) (_hinv1 : VecInv v1) :
    v1.len = v.len + 1 ∧ VecInv v1 ∧
      ∃ popped v2, popVec v1 = some (popped, v2) ∧ v2.len = v.len ∧ VecInv v2 := by
  have hlen := push_step_len hpush
  have hinv := push_step_preserves_inv hpush
  have hpos : 0 < v1.len := by omega
  obtain ⟨popped, v2, hpop, hv2, hinv2⟩ := pop_nonempty_result hinv hpos
  refine ⟨hlen, hinv, popped, v2, hpop, ?_, hinv2⟩
  rw [hv2]
  change v1.len - 1 = v.len
  omega

private theorem pop_two_reaches_empty {v : VecState} (hinv : VecInv v) (hlen : v.len = 2) :
    ∃ x1 v1 x2 v2,
      popVec v = some (x1, v1) ∧ popVec v1 = some (x2, v2) ∧
      v2.len = 0 ∧ popVec v2 = none := by
  have hpos1 : 0 < v.len := by omega
  obtain ⟨x1, v1, hp1, hv1, hinv1⟩ := pop_nonempty_result hinv hpos1
  have hvlen : v1.len = 1 := by rw [hv1, hlen]
  have hpos2 : 0 < v1.len := by omega
  obtain ⟨x2, v2, hp2, hv2, hinv2⟩ := pop_nonempty_result hinv1 hpos2
  have hlen0 : v2.len = 0 := by rw [hv2, hvlen]
  exact ⟨x1, v1, x2, v2, hp1, hp2, hlen0, pop_empty_none v2 hlen0⟩

private theorem push_two_then_pop_three {v0 v1 v2 : VecState} {a b : Value}
    (h1 : PushStep v0 a v1) (h2 : PushStep v1 b v2) (h0 : v0.len = 0) :
    v1.len = 1 ∧ v2.len = 2 ∧ VecInv v2 ∧
      ∃ x1 v3 x2 v4,
        popVec v2 = some (x1, v3) ∧ popVec v3 = some (x2, v4) ∧
        v4.len = 0 ∧ popVec v4 = none ∧ VecInv v3 ∧ VecInv v4 := by
  have hl1 : v1.len = v0.len + 1 := push_step_len h1
  have hl2 : v2.len = v1.len + 1 := push_step_len h2
  have hinv2 : VecInv v2 := push_step_preserves_inv h2
  have hlen2 : v2.len = 2 := by omega
  obtain ⟨x1, v3, hp1, hv3, hinv3⟩ := pop_nonempty_result hinv2 (by omega)
  have hlen3 : v3.len = 1 := by rw [hv3, hlen2]
  obtain ⟨x2, v4, hp2, hv4, hinv4⟩ := pop_nonempty_result hinv3 (by omega)
  have hlen4 : v4.len = 0 := by rw [hv4, hlen3]
  exact ⟨by omega, hlen2, hinv2, x1, v3, x2, v4, hp1, hp2, hlen4,
    pop_empty_none v4 hlen4, hinv3, hinv4⟩

private theorem pop_empty_is_none : popVec emptyVec = none :=
  pop_empty_none emptyVec rfl

end YianSafety
