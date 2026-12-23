module

import all YianTypeSystem.Core

/-!
# Observable action trees: dominance, maximality and selection

An `ActNode` records the observable result of one derivation.  This module
proves the order and selection theory that the typing rules instantiate; it
does not import or assume any typing judgment.

* `actEq` is full structural equality of observable action trees: every root
  field, the ordered children and the ordered cleanups.
* `rootLT` compares roots by the lexicographic priority key
  `(round, priorityDistance, category)` (lower is better).  A strictly better
  priority dominates regardless of the remaining root fields or children.
  At equal priority, declaration and implementation must agree and shape ranks
  must be componentwise no worse; equal priority, identity and ranks compare
  the remaining observable root fields for root equivalence.  Roots that keep
  those fields equal but still differ observably, or roots with incomparable
  ranks, are incomparable rather than arbitrarily ordered.
* `actLE` descends into children and cleanups only when the roots are
  equivalent; otherwise it holds exactly when the root is strictly better.
  `actLT` is strict dominance.
* `Maximal`, `Accepted`, `Ambiguous` and `Empty` are defined for an arbitrary
  predicate `Complete` on action trees.  Selection never uses list position to
  break ties; maximality is order-theoretic and invariant under permutation.

All declarations are private to this module.
-/

namespace YianTypeSystem

open Classical

/-! ## Priority and shape ranks -/

/-- Lexicographic priority key, lower values better. -/
private structure Prio where
  round : Nat
  distance : Nat
  category : Nat

/-- Strict priority: lower is better. -/
private def Prio.LT (a b : Prio) : Prop :=
  a.round < b.round ∨
    (a.round = b.round ∧
      (a.distance < b.distance ∨
        (a.distance = b.distance ∧ a.category < b.category)))

private theorem Prio.LT_irrefl (a : Prio) : ¬ a.LT a := by
  unfold Prio.LT
  omega

private theorem Prio.LT_trans {a b c : Prio} (h1 : a.LT b) (h2 : b.LT c) :
    a.LT c := by
  unfold Prio.LT at *
  omega

/-- Componentwise shape-rank order: all positions present and no worse. -/
private def ranksLE : List Nat → List Nat → Prop
  | [], [] => True
  | a :: as, b :: bs => a ≤ b ∧ ranksLE as bs
  | _, _ => False

/-- Strict shape-rank order: no worse everywhere and strictly better somewhere. -/
private def ranksLT (xs ys : List Nat) : Prop := ranksLE xs ys ∧ ¬ ranksLE ys xs

private theorem ranksLE_refl (xs : List Nat) : ranksLE xs xs := by
  induction xs with
  | nil => trivial
  | cons a as ih => exact ⟨Nat.le_refl a, ih⟩

private theorem ranksLE_trans {xs ys zs : List Nat}
    (h1 : ranksLE xs ys) (h2 : ranksLE ys zs) : ranksLE xs zs := by
  induction xs generalizing ys zs with
  | nil =>
      cases ys with
      | nil =>
          cases zs with
          | nil => trivial
          | cons z zs => simp [ranksLE] at h2
      | cons y ys => simp [ranksLE] at h1
  | cons a as ih =>
      cases ys with
      | nil => simp [ranksLE] at h1
      | cons b bs =>
          cases zs with
          | nil => simp [ranksLE] at h2
          | cons c cs =>
              rcases h1 with ⟨hab, h1⟩
              rcases h2 with ⟨hbc, h2⟩
              exact ⟨Nat.le_trans hab hbc, ih h1 h2⟩

private theorem ranksLT_irrefl (xs : List Nat) : ¬ ranksLT xs xs :=
  fun h => h.2 (ranksLE_refl xs)

private theorem ranksLT_trans {xs ys zs : List Nat}
    (h1 : ranksLT xs ys) (h2 : ranksLT ys zs) : ranksLT xs zs :=
  ⟨ranksLE_trans h1.1 h2.1, fun h => h2.2 (ranksLE_trans h h1.1)⟩

/-! ## Root order of an observable action tree -/

/-- The observable root fields of an action node, without children or
cleanups. -/
private structure ActRoot where
  pos : Pos
  kind : ActKind
  synthTy : Option Ty
  resultTy : Ty
  conv : Option Conversion
  nodeChecks : List CheckKind
  decl : Option DeclId
  impl : Option DeclId
  typeArgs : List Ty
  constArgs : List CTm
  receiver : Option ReceiverInfo
  numericTy : Option Prim
  binding : Option (BindingId × Ty)
  loopLabel : Option Pos
  round : Nat
  priorityDistance : Nat
  category : Nat
  ranks : List Nat

private def actRoot : ActNode → ActRoot
  | .mk pos kind synthTy resultTy conv nodeChecks decl impl typeArgs constArgs
      receiver numericTy binding loopLabel round priorityDistance category ranks _ _ =>
    { pos := pos, kind := kind, synthTy := synthTy, resultTy := resultTy,
      conv := conv, nodeChecks := nodeChecks, decl := decl, impl := impl,
      typeArgs := typeArgs, constArgs := constArgs, receiver := receiver,
      numericTy := numericTy, binding := binding, loopLabel := loopLabel,
      round := round, priorityDistance := priorityDistance,
      category := category, ranks := ranks }

private def actChildren : ActNode → List ActNode
  | .mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs _ => chs

private def actCleanups : ActNode → List ActNode
  | .mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ cls => cls

/-- Priority of a root node. -/
private def rootPrio (a : ActNode) : Prio :=
  let r := actRoot a
  ⟨r.round, r.priorityDistance, r.category⟩

/-- Root equivalence: every observable root field is equal. -/
private def rootEq (a b : ActNode) : Prop := actRoot a = actRoot b

/-- Strict root dominance: strictly better priority, or equal priority with
identical declaration and implementation and strictly better shape ranks. -/
private def rootLT (a b : ActNode) : Prop :=
  (rootPrio a).LT (rootPrio b) ∨
    (rootPrio a = rootPrio b ∧
      (actRoot a).decl = (actRoot b).decl ∧
      (actRoot a).impl = (actRoot b).impl ∧
      ranksLT (actRoot a).ranks (actRoot b).ranks)

/-- Root dominance-or-equivalence. -/
private def rootLE (a b : ActNode) : Prop := rootLT a b ∨ rootEq a b

private theorem rootEq_refl (a : ActNode) : rootEq a a := rfl

private theorem rootEq_symm {a b : ActNode} (h : rootEq a b) : rootEq b a := h.symm

private theorem rootEq_trans {a b c : ActNode} (h1 : rootEq a b) (h2 : rootEq b c) :
    rootEq a c := h1.trans h2

private theorem rootEq_LT_congr_left {a b c : ActNode} (h : rootEq a b) :
    rootLT a c ↔ rootLT b c := by
  unfold rootEq at h
  unfold rootLT rootPrio
  rw [h]

private theorem rootEq_LT_congr_right {a b c : ActNode} (h : rootEq a b) :
    rootLT c a ↔ rootLT c b := by
  unfold rootEq at h
  unfold rootLT rootPrio
  rw [h]

private theorem rootLT_irrefl (a : ActNode) : ¬ rootLT a a := by
  intro h
  unfold rootLT at h
  rcases h with h | ⟨_, _, _, hr⟩
  · exact Prio.LT_irrefl _ h
  · exact ranksLT_irrefl _ hr

private theorem rootLT_not_rootEq {a b : ActNode} (h : rootLT a b) : ¬ rootEq a b := by
  intro heq
  exact rootLT_irrefl a ((rootEq_LT_congr_right (c := a) heq).mpr h)

private theorem rootLT_trans {a b c : ActNode}
    (h1 : rootLT a b) (h2 : rootLT b c) : rootLT a c := by
  unfold rootLT at *
  rcases h1 with h1p | ⟨hp1, hd1, hi1, hr1⟩
  · rcases h2 with h2p | ⟨hp2, _, _, _⟩
    · exact Or.inl (Prio.LT_trans h1p h2p)
    · rw [hp2] at h1p
      exact Or.inl h1p
  · rcases h2 with h2p | ⟨hp2, hd2, hi2, hr2⟩
    · rw [← hp1] at h2p
      exact Or.inl h2p
    · exact Or.inr ⟨hp1.trans hp2, hd1.trans hd2, hi1.trans hi2,
        ranksLT_trans hr1 hr2⟩

private theorem rootLT_asymm {a b : ActNode} (h1 : rootLT a b) (h2 : rootLT b a) : False :=
  rootLT_irrefl a (rootLT_trans h1 h2)

/-! ## Observable action-tree equivalence -/

mutual
  /-- Full structural equality of observable action trees. -/
  private def actEq : ActNode → ActNode → Prop
    | a@(.mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls),
      b@(.mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs' cls') =>
        rootEq a b ∧ actEqList chs chs' ∧ actEqList cls cls'
  private def actEqList : List ActNode → List ActNode → Prop
    | [], [] => True
    | x :: xs, y :: ys => actEq x y ∧ actEqList xs ys
    | _, _ => False
end

mutual
  private theorem actEq_refl (a : ActNode) : actEq a a := by
    cases a with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls =>
        unfold actEq
        exact ⟨rootEq_refl _, actEqList_refl chs, actEqList_refl cls⟩
  private theorem actEqList_refl (l : List ActNode) : actEqList l l := by
    cases l with
    | nil => trivial
    | cons x xs => exact ⟨actEq_refl x, actEqList_refl xs⟩
end

private theorem eq_of_root_children {a b : ActNode} (hroot : rootEq a b)
    (hch : actChildren a = actChildren b)
    (hcl : actCleanups a = actCleanups b) : a = b := by
  cases a with
  | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls =>
    cases b with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs' cls' =>
      simp only [actChildren, actCleanups] at hch hcl
      unfold rootEq at hroot
      unfold actRoot at hroot
      simp at hroot
      simp_all

mutual
  private theorem actEq_iff_eq {a b : ActNode} : actEq a b ↔ a = b := by
    constructor
    · intro h
      cases a with
      | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls =>
        cases b with
        | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs' cls' =>
          simp only [actEq] at h
          rcases h with ⟨hroot, hch, hcl⟩
          exact eq_of_root_children hroot ((actEqList_iff_eq).mp hch)
            ((actEqList_iff_eq).mp hcl)
    · intro h
      rw [h]
      exact actEq_refl b
  private theorem actEqList_iff_eq {xs ys : List ActNode} :
      actEqList xs ys ↔ xs = ys := by
    constructor
    · intro h
      cases xs with
      | nil =>
          cases ys with
          | nil => rfl
          | cons y ys => simp [actEqList] at h
      | cons x xs =>
          cases ys with
          | nil => simp [actEqList] at h
          | cons y ys =>
              simp only [actEqList] at h
              rcases h with ⟨hxy, hrest⟩
              rw [(actEq_iff_eq).mp hxy, (actEqList_iff_eq).mp hrest]
    · intro h
      subst h
      exact actEqList_refl xs
end

private theorem actEq_symm {a b : ActNode} (h : actEq a b) : actEq b a :=
  (actEq_iff_eq).mpr ((actEq_iff_eq).mp h).symm

private theorem actEq_trans {a b c : ActNode} (h1 : actEq a b) (h2 : actEq b c) :
    actEq a c :=
  (actEq_iff_eq).mpr (Eq.trans ((actEq_iff_eq).mp h1) ((actEq_iff_eq).mp h2))

private theorem rootEq_of_actEq {a b : ActNode} (h : actEq a b) : rootEq a b := by
  rw [actEq_iff_eq] at h
  subst h
  exact rootEq_refl _

/-! ## Action-tree dominance -/

mutual
  /-- Dominance-or-equivalence of action trees: a strictly better root dominates
  regardless of children; equivalent roots require all children and cleanups to
  be pairwise no worse (same length). -/
  private def actLE : ActNode → ActNode → Prop
    | a@(.mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls),
      b@(.mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs' cls') =>
        rootLE a b ∧ (rootEq a b → actLEList chs chs' ∧ actLEList cls cls')
  private def actLEList : List ActNode → List ActNode → Prop
    | [], [] => True
    | x :: xs, y :: ys => actLE x y ∧ actLEList xs ys
    | _, _ => False
end

/-- Strict dominance of action trees. -/
private def actLT (a b : ActNode) : Prop := actLE a b ∧ ¬ actEq a b

private theorem rootLE_and_imp_iff (a b : ActNode) (P : Prop) :
    (rootLE a b ∧ (rootEq a b → P)) ↔ rootLT a b ∨ (rootEq a b ∧ P) := by
  constructor
  · rintro ⟨hle, himp⟩
    rcases hle with hlt | heq
    · exact Or.inl hlt
    · exact Or.inr ⟨heq, himp heq⟩
  · intro h
    refine ⟨?_, ?_⟩
    · rcases h with hlt | ⟨heq, _⟩
      · exact Or.inl hlt
      · exact Or.inr heq
    · intro heq
      rcases h with hlt | ⟨_, hP⟩
      · exact absurd heq (rootLT_not_rootEq hlt)
      · exact hP

private theorem actLE_iff {a b : ActNode} :
    actLE a b ↔
      rootLT a b ∨
        (rootEq a b ∧
          actLEList (actChildren a) (actChildren b) ∧
          actLEList (actCleanups a) (actCleanups b)) := by
  cases a with
  | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls =>
    cases b with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs' cls' =>
      simp only [actLE, actChildren, actCleanups]
      exact rootLE_and_imp_iff _ _ _

mutual
  private theorem actLE_refl (a : ActNode) : actLE a a := by
    cases a with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chs cls =>
        rw [actLE_iff]
        simp only [actChildren, actCleanups]
        exact Or.inr ⟨rootEq_refl _, actLEList_refl chs, actLEList_refl cls⟩
  private theorem actLEList_refl (l : List ActNode) : actLEList l l := by
    cases l with
    | nil => trivial
    | cons x xs => exact ⟨actLE_refl x, actLEList_refl xs⟩
end

private theorem actLE_of_actEq {a b : ActNode} (h : actEq a b) : actLE a b := by
  have heq : a = b := actEq_iff_eq.mp h
  subst heq
  exact actLE_refl _

mutual
  private theorem actLE_trans {a b c : ActNode}
      (h1 : actLE a b) (h2 : actLE b c) : actLE a c := by
    cases a with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ cha cla =>
      cases b with
      | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chb clb =>
        cases c with
        | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chc clc =>
          rw [actLE_iff] at h1 h2 ⊢
          simp only [actChildren, actCleanups] at h1 h2 ⊢
          rcases h1 with hlt1 | ⟨heq1, hch1, hcl1⟩
          · rcases h2 with hlt2 | ⟨heq2, _, _⟩
            · exact Or.inl (rootLT_trans hlt1 hlt2)
            · exact Or.inl ((rootEq_LT_congr_right heq2).mp hlt1)
          · rcases h2 with hlt2 | ⟨heq2, hch2, hcl2⟩
            · exact Or.inl ((rootEq_LT_congr_left heq1).mpr hlt2)
            · exact Or.inr ⟨rootEq_trans heq1 heq2,
                actLEList_trans hch1 hch2, actLEList_trans hcl1 hcl2⟩
  private theorem actLEList_trans {xs ys zs : List ActNode}
      (h1 : actLEList xs ys) (h2 : actLEList ys zs) : actLEList xs zs := by
    cases xs with
    | nil =>
        cases ys with
        | nil =>
            cases zs with
            | nil => trivial
            | cons z zs => simp [actLEList] at h2
        | cons y ys => simp [actLEList] at h1
    | cons x xs =>
        cases ys with
        | nil => simp [actLEList] at h1
        | cons y ys =>
            cases zs with
            | nil => simp [actLEList] at h2
            | cons z zs =>
                simp only [actLEList] at h1 h2 ⊢
                exact ⟨actLE_trans h1.1 h2.1, actLEList_trans h1.2 h2.2⟩
end

mutual
  private theorem actLE_antisymm {a b : ActNode}
      (h1 : actLE a b) (h2 : actLE b a) : actEq a b := by
    cases a with
    | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ cha cla =>
      cases b with
      | mk _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ chb clb =>
        rw [actLE_iff] at h1 h2
        simp only [actChildren, actCleanups] at h1 h2
        rcases h1 with hlt1 | ⟨heq1, hch1, hcl1⟩
        · rcases h2 with hlt2 | ⟨heq2, _, _⟩
          · exact (rootLT_asymm hlt1 hlt2).elim
          · exact (rootLT_not_rootEq hlt1 (rootEq_symm heq2)).elim
        · rcases h2 with hlt2 | ⟨heq2, hch2, hcl2⟩
          · exact (rootLT_not_rootEq hlt2 (rootEq_symm heq1)).elim
          · rw [actEq_iff_eq]
            exact eq_of_root_children heq1
              (actEqList_iff_eq.mp (actLEList_antisymm hch1 hch2))
              (actEqList_iff_eq.mp (actLEList_antisymm hcl1 hcl2))
  private theorem actLEList_antisymm {xs ys : List ActNode}
      (h1 : actLEList xs ys) (h2 : actLEList ys xs) : actEqList xs ys := by
    cases xs with
    | nil =>
        cases ys with
        | nil => trivial
        | cons y ys => simp [actLEList] at h1
    | cons x xs =>
        cases ys with
        | nil => simp [actLEList] at h1
        | cons y ys =>
            simp only [actLEList] at h1 h2 ⊢
            exact ⟨actLE_antisymm h1.1 h2.1, actLEList_antisymm h1.2 h2.2⟩
end

private theorem actLE_both_iff_actEq {a b : ActNode} :
    actLE a b ∧ actLE b a ↔ actEq a b := by
  constructor
  · rintro ⟨h1, h2⟩
    exact actLE_antisymm h1 h2
  · intro h
    rw [actEq_iff_eq] at h
    subst h
    exact ⟨actLE_refl _, actLE_refl _⟩

private theorem actLE_iff_LT_or_Eq {a b : ActNode} :
    actLE a b ↔ actLT a b ∨ actEq a b := by
  constructor
  · intro h
    by_cases heq : actEq a b
    · exact Or.inr heq
    · exact Or.inl ⟨h, heq⟩
  · rintro (⟨hle, _⟩ | heq)
    · exact hle
    · exact actLE_of_actEq heq

private theorem actEq_congr_LE_left {a b c : ActNode} (h : actEq a b) (hle : actLE a c) :
    actLE b c := by
  have heq : a = b := actEq_iff_eq.mp h
  rw [← heq]
  exact hle

private theorem actEq_congr_LE_right {a b c : ActNode} (h : actEq a b) (hle : actLE c a) :
    actLE c b := by
  have heq : a = b := actEq_iff_eq.mp h
  rw [← heq]
  exact hle

private theorem actEq_congr_LT_left {a b c : ActNode} (h : actEq a b) (hlt : actLT a c) :
    actLT b c := by
  have heq : a = b := actEq_iff_eq.mp h
  rw [← heq]
  exact hlt

private theorem actEq_congr_LT_right {a b c : ActNode} (h : actEq a b) (hlt : actLT c a) :
    actLT c b := by
  have heq : a = b := actEq_iff_eq.mp h
  rw [← heq]
  exact hlt

private theorem actLT_irrefl (a : ActNode) : ¬ actLT a a := by
  rintro ⟨_, hne⟩
  exact hne (actEq_refl a)

private theorem actLT_asymm {a b : ActNode} (h1 : actLT a b) (h2 : actLT b a) : False :=
  h1.2 (actLE_antisymm h1.1 h2.1)

private theorem actLT_trans {a b c : ActNode}
    (h1 : actLT a b) (h2 : actLT b c) : actLT a c := by
  refine ⟨actLE_trans h1.1 h2.1, ?_⟩
  intro heq
  have hle_ca : actLE c a := actLE_of_actEq (actEq_symm heq)
  have hle_ba : actLE b a := actLE_trans h2.1 hle_ca
  exact h1.2 (actLE_antisymm h1.1 hle_ba)

private theorem actLE_of_rootLT {a b : ActNode} (h : rootLT a b) : actLE a b := by
  rw [actLE_iff]
  exact Or.inl h

private theorem actLT_of_rootLT {a b : ActNode} (h : rootLT a b) : actLT a b :=
  ⟨actLE_of_rootLT h, fun heq => rootLT_not_rootEq h (rootEq_of_actEq heq)⟩

private theorem not_actLE_of_same_priority_diff_identity {a b : ActNode}
    (hp : rootPrio a = rootPrio b)
    (hne : (actRoot a).decl ≠ (actRoot b).decl ∨
      (actRoot a).impl ≠ (actRoot b).impl) : ¬ actLE a b := by
  intro hle
  rcases (actLE_iff.mp hle) with hlt | ⟨heq, _⟩
  · unfold rootLT at hlt
    rcases hlt with hprio | ⟨_, hd, hi, _⟩
    · rw [hp] at hprio
      exact Prio.LT_irrefl _ hprio
    · rcases hne with hdne | hine
      · exact hdne hd
      · exact hine hi
  · unfold rootEq at heq
    rcases hne with hdne | hine
    · exact hdne (congrArg ActRoot.decl heq)
    · exact hine (congrArg ActRoot.impl heq)

private theorem incomparable_of_same_priority_diff_identity {a b : ActNode}
    (hp : rootPrio a = rootPrio b)
    (hne : (actRoot a).decl ≠ (actRoot b).decl ∨
      (actRoot a).impl ≠ (actRoot b).impl) :
    ¬ actLE a b ∧ ¬ actLE b a := by
  constructor
  · exact not_actLE_of_same_priority_diff_identity hp hne
  · apply not_actLE_of_same_priority_diff_identity hp.symm
    rcases hne with hd | hi
    · exact Or.inl (Ne.symm hd)
    · exact Or.inr (Ne.symm hi)

private theorem not_actLE_of_no_ranksLE {a b : ActNode}
    (hp : rootPrio a = rootPrio b)
    (h1 : ¬ ranksLE (actRoot a).ranks (actRoot b).ranks) : ¬ actLE a b := by
  intro hle
  rcases (actLE_iff.mp hle) with hlt | ⟨heq, _⟩
  · unfold rootLT at hlt
    rcases hlt with hprio | ⟨_, _, _, hr⟩
    · rw [hp] at hprio
      exact Prio.LT_irrefl _ hprio
    · exact h1 hr.1
  · unfold rootEq at heq
    have hr : (actRoot a).ranks = (actRoot b).ranks := congrArg ActRoot.ranks heq
    rw [hr] at h1
    exact h1 (ranksLE_refl _)

private theorem incomparable_of_incomparable_ranks {a b : ActNode}
    (hp : rootPrio a = rootPrio b)
    (h1 : ¬ ranksLE (actRoot a).ranks (actRoot b).ranks)
    (h2 : ¬ ranksLE (actRoot b).ranks (actRoot a).ranks) :
    ¬ actLE a b ∧ ¬ actLE b a :=
  ⟨not_actLE_of_no_ranksLE hp h1, not_actLE_of_no_ranksLE hp.symm h2⟩

private theorem incomparable_of_same_identity_diff_root {a b : ActNode}
    (hp : rootPrio a = rootPrio b)
    (hr : (actRoot a).ranks = (actRoot b).ranks)
    (hne : actRoot a ≠ actRoot b) :
    ¬ actLE a b ∧ ¬ actLE b a := by
  have one : ∀ {x y : ActNode}, rootPrio x = rootPrio y →
      (actRoot x).ranks = (actRoot y).ranks → actRoot x ≠ actRoot y → ¬ actLE x y := by
    intro x y hp' hr' hne' hle
    rcases (actLE_iff.mp hle) with hlt | ⟨heq, _⟩
    · unfold rootLT at hlt
      rcases hlt with hprio | ⟨_, _, _, hrlt⟩
      · rw [hp'] at hprio
        exact Prio.LT_irrefl _ hprio
      · rw [hr'] at hrlt
        exact hrlt.2 (ranksLE_refl _)
    · exact hne' heq
  exact ⟨one hp hr hne, one hp.symm hr.symm (Ne.symm hne)⟩

/-! ## Finite maximal elements -/

/-- A candidate is maximal in a finite list when it is present and no member of
the list strictly dominates it.  List position plays no role. -/
private def MaximalIn (a : ActNode) (l : List ActNode) : Prop :=
  a ∈ l ∧ ∀ b ∈ l, ¬ actLT b a

/-- Every nonempty finite list of action trees has a maximal element under
strict dominance.  The proof uses only irreflexivity and transitivity; it never
inspects list position to break ties. -/
private theorem maximalIn_exists {l : List ActNode} (hne : l ≠ []) :
    ∃ m, MaximalIn m l := by
  induction l with
  | nil => exact absurd rfl hne
  | cons x rest ih =>
      cases rest with
      | nil =>
          refine ⟨x, List.mem_cons_self, ?_⟩
          intro b hb
          rcases List.mem_cons.mp hb with hbx | hb_nil
          · subst hbx
            exact actLT_irrefl _
          · cases hb_nil
      | cons y ys =>
          have hne' : y :: ys ≠ [] := by simp
          obtain ⟨m, hm⟩ := ih hne'
          by_cases hxm : actLT x m
          · refine ⟨x, List.mem_cons_self, ?_⟩
            intro b hb hbx
            rcases List.mem_cons.mp hb with hbx' | hb_rest
            · subst hbx'
              exact actLT_irrefl _ hbx
            · exact hm.2 b hb_rest (actLT_trans hbx hxm)
          · refine ⟨m, List.mem_cons_of_mem x hm.1, ?_⟩
            intro b hb hbm
            rcases List.mem_cons.mp hb with hbx | hb_rest
            · subst hbx
              exact hxm hbm
            · exact hm.2 b hb_rest hbm

/-- Classical filter of a list by a predicate on action trees. -/
private noncomputable def filterP (p : ActNode → Prop) (l : List ActNode) : List ActNode :=
  l.filter (fun x => decide (p x))

private theorem mem_filterP {p : ActNode → Prop} (l : List ActNode) (a : ActNode) :
    a ∈ filterP p l ↔ a ∈ l ∧ p a := by
  unfold filterP
  rw [List.mem_filter]
  constructor
  · rintro ⟨h1, h2⟩
    exact ⟨h1, of_decide_eq_true h2⟩
  · rintro ⟨h1, h2⟩
    exact ⟨h1, decide_eq_true h2⟩

/-- Every element of a finite list is dominated by some maximal element of the
list.  This is the finite form of "every element lies below a maximal one". -/
private theorem exists_maximalIn_dominates {l : List ActNode} {a : ActNode}
    (ha : a ∈ l) :
    ∃ m, MaximalIn m l ∧ (actLT m a ∨ actEq m a) := by
  let p : ActNode → Prop := fun x => actLT x a ∨ actEq x a
  have ha_p : p a := Or.inr (actEq_refl a)
  have hne : filterP p l ≠ [] := by
    intro hnil
    have ha_fl : a ∈ filterP p l := (mem_filterP l a).mpr ⟨ha, ha_p⟩
    rw [hnil] at ha_fl
    cases ha_fl
  obtain ⟨m, hm⟩ := maximalIn_exists hne
  have hm_fl := (mem_filterP l m).mp hm.1
  refine ⟨m, ⟨hm_fl.1, ?_⟩, hm_fl.2⟩
  intro b hb hbm
  have hb_p : p b := by
    rcases hm_fl.2 with hlt | heq
    · exact Or.inl (actLT_trans hbm hlt)
    · exact Or.inl (actEq_congr_LT_right heq hbm)
  exact hm.2 b ((mem_filterP l b).mpr ⟨hb, hb_p⟩) hbm

/-- If every pair of list elements is equivalent, every element is maximal. -/
private theorem all_actEq_all_maximalIn {l : List ActNode}
    (h : ∀ a ∈ l, ∀ b ∈ l, actEq a b) : ∀ e ∈ l, MaximalIn e l := by
  intro e he
  refine ⟨he, ?_⟩
  intro b hb hlt
  exact hlt.2 (h b hb e he)

/-- If all list elements are equivalent to one member `e`, every element is
maximal. -/
private theorem all_actEq_to_mem_all_maximalIn {l : List ActNode} {e : ActNode}
    (_he : e ∈ l) (h : ∀ a ∈ l, actEq a e) : ∀ a ∈ l, MaximalIn a l := by
  intro a ha
  refine ⟨ha, ?_⟩
  intro b hb hlt
  exact (actEq_congr_LT_right (h a ha) hlt).2 (h b hb)

/-- Maximality is invariant under permutation of the candidate list. -/
private theorem maximalIn_perm {l l' : List ActNode} (h : l.Perm l') (a : ActNode) :
    MaximalIn a l ↔ MaximalIn a l' := by
  constructor
  · rintro ⟨hmem, hmax⟩
    exact ⟨h.mem_iff.mp hmem, fun b hb hlt => hmax b (h.mem_iff.mpr hb) hlt⟩
  · rintro ⟨hmem, hmax⟩
    exact ⟨h.mem_iff.mpr hmem, fun b hb hlt => hmax b (h.mem_iff.mp hb) hlt⟩

/-! ## Complete candidates and selection outcomes -/

/-- A candidate dominates-or-equals another when it is strictly better or
observably equivalent. -/
private def DomOrEq (a b : ActNode) : Prop := actLT a b ∨ actEq a b

private theorem domOrEq_iff_actLE {a b : ActNode} : DomOrEq a b ↔ actLE a b :=
  Iff.symm actLE_iff_LT_or_Eq

/-- Accepted: complete and dominating-or-equivalent to every complete
candidate.  No uniqueness or all-equal assumption is part of the definition. -/
private def Accepted (Complete : ActNode → Prop) (a : ActNode) : Prop :=
  Complete a ∧ ∀ b, Complete b → DomOrEq a b

/-- Maximal: complete and not strictly dominated by any complete candidate. -/
private def Maximal (Complete : ActNode → Prop) (a : ActNode) : Prop :=
  Complete a ∧ ∀ b, Complete b → ¬ actLT b a

/-- Ambiguity: two maximal complete candidates that are not equivalent. -/
private def Ambiguous (Complete : ActNode → Prop) : Prop :=
  ∃ a b, Maximal Complete a ∧ Maximal Complete b ∧ ¬ actEq a b

/-- No complete candidate exists. -/
private def Empty (Complete : ActNode → Prop) : Prop :=
  ∀ a, ¬ Complete a

private theorem accepted_unique_act {Complete : ActNode → Prop} {a b : ActNode}
    (ha : Accepted Complete a) (hb : Accepted Complete b) : actEq a b :=
  actLE_antisymm (domOrEq_iff_actLE.mp (ha.2 b hb.1))
    (domOrEq_iff_actLE.mp (hb.2 a ha.1))

private theorem accepted_maximal {Complete : ActNode → Prop} {a : ActNode}
    (ha : Accepted Complete a) : Maximal Complete a := by
  refine ⟨ha.1, ?_⟩
  intro b hb hlt
  have hle : actLE a b := domOrEq_iff_actLE.mp (ha.2 b hb)
  exact hlt.2 (actEq_symm (actLE_antisymm hle hlt.1))

private theorem accepted_not_ambiguous {Complete : ActNode → Prop} {a : ActNode}
    (ha : Accepted Complete a) : ¬ Ambiguous Complete := by
  rintro ⟨x, y, hx, hy, hne⟩
  have hx_eq : actEq a x := by
    by_cases hneq : actEq a x
    · exact hneq
    · exact (hx.2 a ha.1 ⟨domOrEq_iff_actLE.mp (ha.2 x hx.1), hneq⟩).elim
  have hy_eq : actEq a y := by
    by_cases hneq : actEq a y
    · exact hneq
    · exact (hy.2 a ha.1 ⟨domOrEq_iff_actLE.mp (ha.2 y hy.1), hneq⟩).elim
  exact hne (actEq_trans (actEq_symm hx_eq) hy_eq)

private theorem no_accepted_of_ambiguous {Complete : ActNode → Prop}
    (hamb : Ambiguous Complete) : ¬ ∃ a, Accepted Complete a := by
  rintro ⟨a, ha⟩
  exact accepted_not_ambiguous ha hamb

private theorem accepted_not_empty {Complete : ActNode → Prop} {a : ActNode}
    (ha : Accepted Complete a) : ¬ Empty Complete := by
  intro hempty
  exact hempty a ha.1

private theorem empty_no_accepted {Complete : ActNode → Prop}
    (hempty : Empty Complete) : ¬ ∃ a, Accepted Complete a := by
  rintro ⟨a, ha⟩
  exact hempty a ha.1

private theorem maximalIn_iff_maximal {Complete : ActNode → Prop} {l : List ActNode}
    (hcomplete : ∀ a, Complete a ↔ a ∈ l) (a : ActNode) :
    MaximalIn a l ↔ Maximal Complete a := by
  unfold MaximalIn Maximal
  constructor
  · rintro ⟨hmem, hmax⟩
    exact ⟨(hcomplete a).mpr hmem, fun b hb => hmax b ((hcomplete b).mp hb)⟩
  · rintro ⟨hca, hmax⟩
    exact ⟨(hcomplete a).mp hca, fun b hb => hmax b ((hcomplete b).mpr hb)⟩

private theorem maximal_exists_of_complete_list {Complete : ActNode → Prop}
    {l : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l) (hne : l ≠ []) :
    ∃ m ∈ l, Maximal Complete m := by
  obtain ⟨m, hm⟩ := maximalIn_exists hne
  exact ⟨m, hm.1, (maximalIn_iff_maximal hcomplete m).mp hm⟩

private theorem accepted_of_maximal_pairwise {Complete : ActNode → Prop}
    {l : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l)
    (hpair : ∀ x y, Maximal Complete x → Maximal Complete y → actEq x y)
    {m : ActNode} (hm : Maximal Complete m) : Accepted Complete m := by
  refine ⟨hm.1, ?_⟩
  intro b hb
  have hb_mem : b ∈ l := (hcomplete b).mp hb
  obtain ⟨M, hM_maxIn, hM_dom⟩ := exists_maximalIn_dominates hb_mem
  have hM_max : Maximal Complete M := (maximalIn_iff_maximal hcomplete M).mp hM_maxIn
  have heq_Mm : actEq M m := hpair M m hM_max hm
  rcases hM_dom with hlt | heq
  · exact Or.inl (actEq_congr_LT_left heq_Mm hlt)
  · exact Or.inr (actEq_trans (actEq_symm heq_Mm) heq)

private theorem ambiguous_and_no_accepted_of_two_maximal {Complete : ActNode → Prop}
    {x y : ActNode} (hx : Maximal Complete x) (hy : Maximal Complete y)
    (hne : ¬ actEq x y) :
    Ambiguous Complete ∧ ¬ ∃ a, Accepted Complete a := by
  have hamb : Ambiguous Complete := ⟨x, y, hx, hy, hne⟩
  exact ⟨hamb, no_accepted_of_ambiguous hamb⟩

private theorem two_maximal_in_complete_list {Complete : ActNode → Prop}
    {l : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l) {x y : ActNode}
    (hx : Maximal Complete x) (hy : Maximal Complete y) (hne : ¬ actEq x y) :
    x ∈ l ∧ y ∈ l ∧ Ambiguous Complete ∧ ¬ ∃ a, Accepted Complete a := by
  obtain ⟨hamb, hno⟩ := ambiguous_and_no_accepted_of_two_maximal hx hy hne
  exact ⟨(hcomplete x).mp hx.1, (hcomplete y).mp hy.1, hamb, hno⟩

private theorem complete_list_perm {Complete : ActNode → Prop} {l l' : List ActNode}
    (hcomplete : ∀ a, Complete a ↔ a ∈ l) (hperm : l.Perm l') :
    ∀ a, Complete a ↔ a ∈ l' := by
  intro a
  exact (hcomplete a).trans (hperm.mem_iff (a := a))

private theorem maximal_exists_of_complete_list_perm {Complete : ActNode → Prop}
    {l l' : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l)
    (hperm : l.Perm l') (hne : l ≠ []) :
    ∃ m ∈ l', Maximal Complete m := by
  have hne' : l' ≠ [] := by
    intro hnil
    rcases List.exists_mem_of_ne_nil l hne with ⟨x, hx⟩
    have hx' : x ∈ l' := hperm.mem_iff.mp hx
    rw [hnil] at hx'
    cases hx'
  exact maximal_exists_of_complete_list (complete_list_perm hcomplete hperm) hne'

private theorem accepted_of_maximal_pairwise_perm {Complete : ActNode → Prop}
    {l l' : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l) (hperm : l.Perm l')
    (hpair : ∀ x y, Maximal Complete x → Maximal Complete y → actEq x y)
    {m : ActNode} (hm : Maximal Complete m) : Accepted Complete m :=
  accepted_of_maximal_pairwise (complete_list_perm hcomplete hperm) hpair hm

private theorem two_maximal_in_complete_list_perm {Complete : ActNode → Prop}
    {l l' : List ActNode} (hperm : l.Perm l') {x y : ActNode}
    (hx : x ∈ l) (hy : y ∈ l) (hmx : Maximal Complete x) (hmy : Maximal Complete y)
    (hne : ¬ actEq x y) :
    x ∈ l' ∧ y ∈ l' ∧ Ambiguous Complete ∧ ¬ ∃ a, Accepted Complete a := by
  obtain ⟨hamb, hno⟩ := ambiguous_and_no_accepted_of_two_maximal hmx hmy hne
  exact ⟨hperm.mem_iff.mp hx, hperm.mem_iff.mp hy, hamb, hno⟩

/-- For a finite nonempty complete candidate set, either an accepted candidate
exists, or the set is ambiguous and has no accepted candidate. -/
private theorem finite_selection_dichotomy {Complete : ActNode → Prop}
    {l : List ActNode} (hcomplete : ∀ a, Complete a ↔ a ∈ l) (hne : l ≠ []) :
    (∃ a, Accepted Complete a) ∨
      (Ambiguous Complete ∧ ¬ ∃ a, Accepted Complete a) := by
  by_cases hpair : ∀ x y, Maximal Complete x → Maximal Complete y → actEq x y
  · left
    obtain ⟨m, _, hm⟩ := maximal_exists_of_complete_list hcomplete hne
    exact ⟨m, accepted_of_maximal_pairwise hcomplete hpair hm⟩
  · right
    rcases Classical.not_forall.mp hpair with ⟨x, hx⟩
    rcases Classical.not_forall.mp hx with ⟨y, hy⟩
    rcases Classical.not_imp.mp hy with ⟨hxmax, hy'⟩
    rcases Classical.not_imp.mp hy' with ⟨hymax, hne'⟩
    exact ambiguous_and_no_accepted_of_two_maximal hxmax hymax hne'

/-! ## Outcomes -/

/-- Outcome of judging a complete candidate set.  `other` covers rejections
outside this order theory, such as insufficient evidence, loops or resource
exhaustion; this module makes no claim about that outcome. -/
private inductive Outcome where
  | accept (act : ActNode)
  | ambiguous
  | empty
  | other

/-- Validity of an outcome relative to a completeness predicate. -/
private def Outcome.Valid (Complete : ActNode → Prop) : Outcome → Prop
  | .accept a => Accepted Complete a
  | .ambiguous => Ambiguous Complete
  | .empty => Empty Complete
  | .other => True

private theorem outcome_accept_unique {Complete : ActNode → Prop} {a b : ActNode}
    (ha : Outcome.Valid Complete (.accept a)) (hb : Outcome.Valid Complete (.accept b)) :
    actEq a b :=
  accepted_unique_act ha hb

private theorem outcome_accept_not_ambiguous {Complete : ActNode → Prop} {a : ActNode}
    (ha : Outcome.Valid Complete (.accept a)) (hamb : Outcome.Valid Complete .ambiguous) :
    False :=
  accepted_not_ambiguous ha hamb

private theorem outcome_accept_not_empty {Complete : ActNode → Prop} {a : ActNode}
    (ha : Outcome.Valid Complete (.accept a)) (hempty : Outcome.Valid Complete .empty) :
    False :=
  accepted_not_empty ha hempty

end YianTypeSystem
