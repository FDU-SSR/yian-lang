module

import all YianTypeSystem.Typing
import all YianTypeSystem.Targets
import all YianTypeSystem.Resolution

/-!
# Authorization provenance facts

Helper-level facts for R003/T202.  This module studies the authorization
metadata attached to receiving targets: how event folds join authorization
levels, which events shape matching emits, how construction and return matching
promote authorization, and how parameter/construction targets propagate it.
The conversion and receiving-root facts at the end restate the local boundary
properties established in `Verification` without depending on that module.

These are helper-level facts.  They establish the provenance of authorization
events and of parameter/construction targets, including the exact promotion
table (`authForMatch .guided = .allowed`, `authForMatch .strict = .strict`,
`promoteConstruct .strict = .strict`).  A derivation-wide induction over
`Judge` showing that every conversion node of an accepted explanation arises
from an allowed receiving path remains outside this file's helper layer.

All declarations are private to this file's module scope.
-/

namespace YianTypeSystem

open Classical

/-! ## Authorization joins and event folds -/

private theorem auth_join_strict_left (a : Auth) : Auth.join .strict a = a := by
  cases a <;> decide

private theorem auth_join_strict_right (a : Auth) : Auth.join a .strict = a := by
  cases a <;> decide

private theorem auth_join_allowed_left (a : Auth) : Auth.join .allowed a = .allowed := by
  cases a <;> decide

private theorem auth_join_allowed_right (a : Auth) : Auth.join a .allowed = .allowed := by
  cases a <;> decide

private theorem auth_join_eq_allowed_iff (a b : Auth) :
    Auth.join a b = .allowed ↔ a = .allowed ∨ b = .allowed := by
  cases a <;> cases b <;> decide

private theorem auth_join_eq_guided_iff (a b : Auth) :
    Auth.join a b = .guided ↔
      a ≠ .allowed ∧ b ≠ .allowed ∧ (a = .guided ∨ b = .guided) := by
  cases a <;> cases b <;> decide

private theorem auth_join_comm (a b : Auth) : Auth.join a b = Auth.join b a := by
  cases a <;> cases b <;> decide

private theorem auth_join_assoc (a b c : Auth) :
    Auth.join (Auth.join a b) c = Auth.join a (Auth.join b c) := by
  cases a <;> cases b <;> cases c <;> decide

private theorem auth_join_idem (a : Auth) : Auth.join a a = a := by
  cases a <;> decide

private def authFold (events : List (VarId × Auth)) (v : VarId) (acc : Auth) : Auth :=
  events.foldl (fun acc e => if e.1 = v then acc.join e.2 else acc) acc

private theorem authFold_nil (v : VarId) (acc : Auth) : authFold [] v acc = acc := rfl

private theorem authFold_cons (e : VarId × Auth) (es : List (VarId × Auth))
    (v : VarId) (acc : Auth) :
    authFold (e :: es) v acc =
      authFold es v (if e.1 = v then acc.join e.2 else acc) := by
  simp [authFold, List.foldl]

private theorem authFold_eq_allowed_iff (events : List (VarId × Auth))
    (v : VarId) (acc : Auth) :
    authFold events v acc = .allowed ↔
      acc = .allowed ∨ ∃ e ∈ events, e.1 = v ∧ e.2 = .allowed := by
  induction events generalizing acc with
  | nil => simp [authFold_nil]
  | cons e es ih =>
      rw [authFold_cons]
      by_cases h : e.1 = v
      · simp only [h, ite_true]
        rw [ih (acc.join e.2), auth_join_eq_allowed_iff]
        simp only [List.mem_cons]
        constructor
        · intro hlhs
          rcases hlhs with (hacc | hacc) | ⟨x, hxmem, hxv, hxa⟩
          · exact Or.inl hacc
          · exact Or.inr ⟨e, Or.inl rfl, h, hacc⟩
          · exact Or.inr ⟨x, Or.inr hxmem, hxv, hxa⟩
        · intro hrhs
          rcases hrhs with hacc | ⟨x, hxe | hxmem, hxv, hxa⟩
          · exact Or.inl (Or.inl hacc)
          · rw [hxe] at hxa
            exact Or.inl (Or.inr hxa)
          · exact Or.inr ⟨x, hxmem, hxv, hxa⟩
      · simp only [h, ite_false]
        rw [ih acc]
        simp only [List.mem_cons]
        constructor
        · intro hlhs
          rcases hlhs with hacc | ⟨x, hxmem, hxv, hxa⟩
          · exact Or.inl hacc
          · exact Or.inr ⟨x, Or.inr hxmem, hxv, hxa⟩
        · intro hrhs
          rcases hrhs with hacc | ⟨x, hxe | hxmem, hxv, hxa⟩
          · exact Or.inl hacc
          · rw [hxe] at hxv
            exact False.elim (h hxv)
          · exact Or.inr ⟨x, hxmem, hxv, hxa⟩

private theorem authOfEvents_eq_allowed_iff (events : List (VarId × Auth)) (v : VarId) :
    authOfEvents events v = .allowed ↔
      ∃ e ∈ events, e.1 = v ∧ e.2 = .allowed := by
  change authFold events v .strict = .allowed ↔ _
  rw [authFold_eq_allowed_iff]
  simp

private theorem authFold_join (events : List (VarId × Auth)) (v : VarId) (acc : Auth) :
    authFold events v acc = Auth.join acc (authFold events v .strict) := by
  induction events generalizing acc with
  | nil => simp [authFold_nil, auth_join_strict_right]
  | cons e es ih =>
      have hX := ih (if e.1 = v then Auth.join acc e.2 else acc)
      have hXs := ih (if e.1 = v then Auth.join .strict e.2 else .strict)
      rw [authFold_cons, hX, authFold_cons, hXs]
      by_cases h : e.1 = v
      · simp only [h, ite_true, auth_join_strict_left]
        exact auth_join_assoc acc e.2 _
      · simp only [h, ite_false, auth_join_strict_left]

private theorem authOfEvents_append (as bs : List (VarId × Auth)) (v : VarId) :
    authOfEvents (as ++ bs) v = Auth.join (authOfEvents as v) (authOfEvents bs v) := by
  unfold authOfEvents
  rw [List.foldl_append]
  exact authFold_join bs v (List.foldl (fun acc e => if e.1 = v then acc.join e.2 else acc) .strict as)

private theorem authFold_map_const (vs : List VarId) (b : Auth) (v : VarId) (acc : Auth) :
    authFold (vs.map (fun w => (w, b))) v acc =
      if v ∈ vs then Auth.join acc b else acc := by
  induction vs generalizing acc with
  | nil => simp [authFold_nil]
  | cons w ws ih =>
      rw [List.map_cons, authFold_cons]
      by_cases hw : w = v
      · subst hw
        simp only [ite_true]
        rw [ih]
        by_cases hmem : w ∈ ws
        · simp only [hmem, ite_true, List.mem_cons_self]
          rw [auth_join_assoc, auth_join_idem]
        · simp only [hmem, ite_false, List.mem_cons_self, ite_true]
      · simp only [hw, ite_false]
        rw [ih]
        by_cases hmem : v ∈ ws
        · have hmem' : v ∈ w :: ws := List.mem_cons_of_mem w hmem
          simp only [hmem, hmem', ite_true]
        · have hmem' : v ∉ w :: ws := by
            intro hmem'
            rcases List.mem_cons.mp hmem' with hEq | hmem''
            · exact hw hEq.symm
            · exact hmem hmem''
          simp only [hmem, hmem', ite_false]

private theorem authOfEvents_map_const (vs : List VarId) (b : Auth) (v : VarId) :
    authOfEvents (vs.map (fun w => (w, b))) v = if v ∈ vs then b else .strict := by
  change authFold (vs.map (fun w => (w, b))) v .strict = _
  rw [authFold_map_const]
  by_cases h : v ∈ vs
  · simp only [h, ite_true, auth_join_strict_left]
  · simp only [h, ite_false]

private theorem authOfEvents_nil (v : VarId) : authOfEvents [] v = .strict := rfl

private theorem authOfEvents_not_allowed_of_no_allowed
    (events : List (VarId × Auth)) (v : VarId)
    (h : ∀ e ∈ events, e.2 ≠ .allowed) :
    authOfEvents events v ≠ .allowed := by
  intro hallowed
  rw [authOfEvents_eq_allowed_iff] at hallowed
  rcases hallowed with ⟨e, he, _, ha⟩
  exact h e he ha

/-! ## Shape event provenance -/

private theorem shapeEventsFor_mem_iff (p : Ty) (arg : Expr) (e : VarId × Auth) :
    e ∈ shapeEventsFor p arg ↔
      e.2 = .guided ∧ isBarePattern p = false ∧ isValueLikeOrAddr arg ∧
        e.1 ∈ Ty.mvars p := by
  unfold shapeEventsFor
  by_cases hb : isBarePattern p = true
  · rw [ite_eq_left hb]
    constructor
    · intro he; cases he
    · rintro ⟨_, hb', _⟩
      have : isBarePattern p = true := hb
      rw [this] at hb'
      cases hb'
  · rw [ite_eq_right hb]
    have hbfalse : isBarePattern p = false := by
      cases h : isBarePattern p <;> simp_all
    by_cases hv : isValueLikeOrAddr arg
    · rw [ite_eq_left hv]
      constructor
      · intro he
        rcases List.mem_map.mp he with ⟨v, hvmem, hpair⟩
        subst hpair
        exact ⟨rfl, hbfalse, hv, hvmem⟩
      · rintro ⟨h2, _, _, hvmem⟩
        exact List.mem_map.mpr ⟨e.1, hvmem, Prod.ext rfl h2.symm⟩
    · rw [ite_eq_right hv]
      constructor
      · intro he; cases he
      · rintro ⟨_, _, hv', _⟩; exact False.elim (hv hv')

private theorem shapeEventsFor_guided (p : Ty) (arg : Expr) (e : VarId × Auth)
    (he : e ∈ shapeEventsFor p arg) : e.2 = .guided :=
  ((shapeEventsFor_mem_iff p arg e).mp he).1

private theorem shapeEventsFor_guided_iff (p : Ty) (arg : Expr) (v : VarId) :
    (v, .guided) ∈ shapeEventsFor p arg ↔
      isBarePattern p = false ∧ isValueLikeOrAddr arg ∧ v ∈ Ty.mvars p := by
  rw [shapeEventsFor_mem_iff]
  simp

private theorem authOfEvents_shapeEventsFor (p : Ty) (arg : Expr) (v : VarId) :
    authOfEvents (shapeEventsFor p arg) v =
      if isBarePattern p = true then .strict
      else if isValueLikeOrAddr arg then
        if v ∈ Ty.mvars p then .guided else .strict
      else .strict := by
  unfold shapeEventsFor
  by_cases hb : isBarePattern p = true
  · rw [ite_eq_left hb, ite_eq_left hb]
    simp [authOfEvents]
  · rw [ite_eq_right hb, ite_eq_right hb]
    by_cases hv : isValueLikeOrAddr arg
    · rw [ite_eq_left hv, ite_eq_left hv]
      rw [show (Ty.mvars p).map (fun v => (v, .guided)) =
          (Ty.mvars p).map (fun w => (w, Auth.guided)) from rfl]
      rw [authOfEvents_map_const]
    · rw [ite_eq_right hv, ite_eq_right hv]
      simp [authOfEvents]

private theorem shapeEventsOf_mem_iff (pairs : List (Ty × Expr × Origin)) (e : VarId × Auth) :
    e ∈ shapeEventsOf pairs ↔
      ∃ q ∈ pairs, e ∈ shapeEventsFor q.1 q.2.1 := by
  unfold shapeEventsOf
  induction pairs with
  | nil => simp
  | cons q qs ih =>
      simp only [List.map_cons, List.flatten_cons, List.mem_append]
      rw [ih]
      constructor
      · rintro (h | ⟨x, hx, hxq⟩)
        · exact ⟨q, List.mem_cons_self .., h⟩
        · exact ⟨x, List.mem_cons_of_mem _ hx, hxq⟩
      · rintro ⟨x, hxmem, hxq⟩
        rcases List.mem_cons.mp hxmem with hxq' | hx'
        · left
          rw [hxq'] at hxq
          exact hxq
        · right
          exact ⟨x, hx', hxq⟩

private theorem shapeEventsOf_guided (pairs : List (Ty × Expr × Origin))
    (e : VarId × Auth) (he : e ∈ shapeEventsOf pairs) : e.2 = .guided := by
  rw [shapeEventsOf_mem_iff] at he
  rcases he with ⟨q, _, hq⟩
  exact shapeEventsFor_guided q.1 q.2.1 e hq

private theorem authOfEvents_shapeEventsOf_not_allowed
    (pairs : List (Ty × Expr × Origin)) (v : VarId) :
    authOfEvents (shapeEventsOf pairs) v ≠ .allowed := by
  intro hallowed
  rw [authOfEvents_eq_allowed_iff] at hallowed
  rcases hallowed with ⟨e, he, _, ha⟩
  have hg := shapeEventsOf_guided pairs e he
  rw [hg] at ha
  cases ha

private theorem authFold_guided_all (events : List (VarId × Auth)) (v : VarId)
    (acc : Auth) (hhe : ∀ e ∈ events, e.2 = .guided)
    (hacc : acc = .strict ∨ acc = .guided) :
    authFold events v acc =
      if acc = .guided ∨ ∃ e ∈ events, e.1 = v then .guided else .strict := by
  induction events generalizing acc with
  | nil =>
      rcases hacc with rfl | rfl <;> simp [authFold_nil]
  | cons e es ih =>
      have he : e.2 = .guided := hhe e (List.mem_cons_self ..)
      have hrest : ∀ x ∈ es, x.2 = .guided :=
        fun x hx => hhe x (List.mem_cons_of_mem _ hx)
      rw [authFold_cons]
      by_cases hmatch : e.1 = v
      · have hacc' : (if e.1 = v then acc.join e.2 else acc) = .guided := by
          rw [ite_eq_left hmatch, he]
          rcases hacc with hacc | hacc
          · rw [hacc]
            decide
          · rw [hacc]
            decide
        rw [hacc']
        rw [ih .guided hrest (Or.inr rfl)]
        have hex : ∃ x ∈ e :: es, x.1 = v :=
          ⟨e, List.mem_cons_self .., hmatch⟩
        rw [ite_eq_left (Or.inl rfl), ite_eq_left (Or.inr hex)]
      · have hacc' : (if e.1 = v then acc.join e.2 else acc) = acc := by
          rw [ite_eq_right hmatch]
        rw [hacc', ih acc hrest hacc]
        have hcond : (acc = .guided ∨ ∃ x ∈ e :: es, x.1 = v) ↔
            (acc = .guided ∨ ∃ x ∈ es, x.1 = v) := by
          constructor
          · rintro (haccg | ⟨x, hxmem, hxv⟩)
            · exact Or.inl haccg
            · rcases List.mem_cons.mp hxmem with hxe | hxmem'
              · rw [hxe] at hxv
                exact False.elim (hmatch hxv)
              · exact Or.inr ⟨x, hxmem', hxv⟩
          · rintro (haccg | ⟨x, hxmem, hxv⟩)
            · exact Or.inl haccg
            · exact Or.inr ⟨x, List.mem_cons_of_mem _ hxmem, hxv⟩
        by_cases h : acc = .guided ∨ ∃ x ∈ es, x.1 = v
        · have h' : acc = .guided ∨ ∃ x ∈ e :: es, x.1 = v := hcond.mpr h
          rw [ite_eq_left h, ite_eq_left h']
        · have h' : ¬ (acc = .guided ∨ ∃ x ∈ e :: es, x.1 = v) :=
            fun hh => h (hcond.mp hh)
          rw [ite_eq_right h, ite_eq_right h']

private theorem authOfEvents_guided_all (events : List (VarId × Auth)) (v : VarId)
    (h : ∀ e ∈ events, e.2 = .guided) :
    authOfEvents events v =
      if ∃ e ∈ events, e.1 = v then .guided else .strict := by
  change authFold events v .strict = _
  have hfold := authFold_guided_all events v .strict h (Or.inl rfl)
  simpa using hfold

private theorem authOfEvents_shapeEventsOf (pairs : List (Ty × Expr × Origin))
    (v : VarId) :
    authOfEvents (shapeEventsOf pairs) v =
      if ∃ q ∈ pairs, isBarePattern q.1 = false ∧ isValueLikeOrAddr q.2.1 ∧
        v ∈ Ty.mvars q.1 then .guided else .strict := by
  rw [authOfEvents_guided_all (shapeEventsOf pairs) v (shapeEventsOf_guided pairs)]
  have hcond : (∃ e ∈ shapeEventsOf pairs, e.1 = v) ↔
      ∃ q ∈ pairs, isBarePattern q.1 = false ∧ isValueLikeOrAddr q.2.1 ∧
        v ∈ Ty.mvars q.1 := by
    constructor
    · rintro ⟨e, he, hfirst⟩
      rw [shapeEventsOf_mem_iff] at he
      rcases he with ⟨q, hqmem, hqe⟩
      have hm := (shapeEventsFor_mem_iff q.1 q.2.1 e).mp hqe
      exact ⟨q, hqmem, hm.2.1, hm.2.2.1, by
        rw [← hfirst]
        exact hm.2.2.2⟩
    · rintro ⟨q, hqmem, hbare, hval, hvm⟩
      have hmem : (v, .guided) ∈ shapeEventsFor q.1 q.2.1 :=
        (shapeEventsFor_guided_iff q.1 q.2.1 v).mpr ⟨hbare, hval, hvm⟩
      exact ⟨(v, .guided),
        (shapeEventsOf_mem_iff pairs (v, .guided)).mpr ⟨q, hqmem, hmem⟩, rfl⟩
  simp only [hcond]

private theorem authOfEvents_shapeEventsOf_guided_iff
    (pairs : List (Ty × Expr × Origin)) (v : VarId) :
    authOfEvents (shapeEventsOf pairs) v = .guided ↔
      ∃ q ∈ pairs, isBarePattern q.1 = false ∧ isValueLikeOrAddr q.2.1 ∧
        v ∈ Ty.mvars q.1 := by
  rw [authOfEvents_shapeEventsOf]
  by_cases h : ∃ q ∈ pairs, isBarePattern q.1 = false ∧ isValueLikeOrAddr q.2.1 ∧
      v ∈ Ty.mvars q.1
  · simp [h]
  · simp [h]

/-! ## Construction and return-match promotion -/

private theorem promoteConstruct_strict : promoteConstruct .strict = .strict := rfl

private theorem promoteConstruct_guided : promoteConstruct .guided = .allowed := rfl

private theorem promoteConstruct_allowed : promoteConstruct .allowed = .allowed := rfl

private theorem promoteConstruct_eq_strict_iff (a : Auth) :
    promoteConstruct a = .strict ↔ a = .strict := by
  cases a <;> decide

private theorem promoteConstruct_eq_allowed_iff (a : Auth) :
    promoteConstruct a = .allowed ↔ a ≠ .strict := by
  cases a <;> decide

private theorem promoteConstruct_idem (a : Auth) :
    promoteConstruct (promoteConstruct a) = promoteConstruct a := by
  cases a <;> decide

private theorem authForMatch_strict : authForMatch .strict = .strict := rfl

private theorem authForMatch_guided : authForMatch .guided = .allowed := rfl

private theorem authForMatch_allowed : authForMatch .allowed = .allowed := rfl

private theorem authForMatch_eq_strict_iff (a : Auth) :
    authForMatch a = .strict ↔ a = .strict := by
  cases a <;> decide

private theorem authForMatch_eq_allowed_iff (a : Auth) :
    authForMatch a = .allowed ↔ a ≠ .strict := by
  cases a <;> decide

/-! ## Target-node authorization predicates -/

mutual
  /-- All target nodes in a tree, including the root. -/
  private def ATy.nodes : ATy → List ATy
    | t@(.base _ _ _) => [t]
    | t@(.rigid _ _ _ _) => [t]
    | t@(.self _ _) => [t]
    | t@(.var _ _ _ _) => [t]
    | t@(.array e _ _ _) => t :: e.nodes
    | t@(.slice e _ _) => t :: e.nodes
    | t@(.ptr e _ _) => t :: e.nodes
    | t@(.ref e _ _) => t :: e.nodes
    | t@(.tuple es _ _) => t :: ATyList.nodes es
    | t@(.func ps r _ _) => t :: (ATyList.nodes ps ++ r.nodes)
    | t@(.nominal _ as _ _ _) => t :: ATyList.nodes as
    | t@(.traitObj _ as bs _ _) => t :: (ATyList.nodes as ++ ATyBindings.nodes bs)
    | t@(.fnItem _ _ _) => [t]
    | t@(.proj recv _ _ as _ _) => t :: (recv.nodes ++ ATyList.nodes as)
    | t@(.never _ _) => [t]

  private def ATyList.nodes : List ATy → List ATy
    | [] => []
    | t :: ts => t.nodes ++ ATyList.nodes ts

  private def ATyBindings.nodes : List (NameId × ATy) → List ATy
    | [] => []
    | (_, t) :: rest => t.nodes ++ ATyBindings.nodes rest
end

private theorem ATy.nodes_self (t : ATy) : t ∈ t.nodes := by
  cases t <;> simp [ATy.nodes]

/-- Every target node carries authorization `a`. -/
private def AllAuth (a : Auth) (t : ATy) : Prop :=
  ∀ u ∈ t.nodes, u.auth = a

private def AllAuthList (a : Auth) (ts : List ATy) : Prop :=
  ∀ u ∈ ATyList.nodes ts, u.auth = a

private def AllAuthBindings (a : Auth) (bs : List (NameId × ATy)) : Prop :=
  ∀ u ∈ ATyBindings.nodes bs, u.auth = a

/-- No target node carries `allowed` authorization, so no position of the tree
can authorize a conversion. -/
private def NoAllowedAuth (t : ATy) : Prop :=
  ∀ u ∈ t.nodes, u.auth ≠ .allowed

/-- Every variable target node receives its authorization from `va`. -/
private def AllVarAuth (va : VarId → Auth) (t : ATy) : Prop :=
  ∀ u ∈ t.nodes, ∀ v ty a o, u = .var v ty a o → a = va v

private def AllVarAuthList (va : VarId → Auth) (ts : List ATy) : Prop :=
  ∀ u ∈ ATyList.nodes ts, ∀ v ty a o, u = .var v ty a o → a = va v

private def AllVarAuthBindings (va : VarId → Auth)
    (bs : List (NameId × ATy)) : Prop :=
  ∀ u ∈ ATyBindings.nodes bs, ∀ v ty a o, u = .var v ty a o → a = va v

/-- No variable target node carries `allowed` authorization. -/
private def NoAllowedVar (t : ATy) : Prop :=
  ∀ u ∈ t.nodes, ∀ v ty a o, u = .var v ty a o → a ≠ .allowed

private theorem AllAuth_root {a : Auth} {t : ATy} (h : AllAuth a t) : t.auth = a :=
  h t (t.nodes_self)

private theorem AllAuth_noAllowedAuth {a : Auth} {t : ATy}
    (h : AllAuth a t) (ha : a ≠ .allowed) : NoAllowedAuth t :=
  fun u hu => by
    rw [h u hu]
    exact ha

private theorem AllVarAuth_noAllowedVar {va : VarId → Auth} {t : ATy}
    (h : AllVarAuth va t) (hva : ∀ v, va v ≠ .allowed) : NoAllowedVar t :=
  fun u hu v ty a o heq => by
    rw [h u hu v ty a o heq]
    exact hva v

/-! ## Concrete and pattern target authorization -/

mutual
  /-- A concrete target tree assigns `a` to every node. -/
  private theorem atConcrete_allAuth : (ty : Ty) → (a : Auth) → (o : Origin) →
      AllAuth a (atConcrete ty a o)
    | .base p, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .rigid d i, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .self, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .mvar v, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .array e l, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcrete_allAuth e a (.projected o .arrayElem) u hu
    | .slice e, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcrete_allAuth e a (.projected o .sliceElem) u hu
    | .ptr e, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcrete_allAuth e a (.projected o .pointee) u hu
    | .ref e, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcrete_allAuth e a (.projected o .pointee) u hu
    | .tuple es, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcreteList_allAuth es 0 a o u hu
    | .func ps r, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atConcreteList_allAuth ps 0 a o u hu
        · exact atConcrete_allAuth r a (.projected o .returnPattern) u hu
    | .nominal d as cs, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atConcreteList_allAuth as 0 a o u hu
    | .traitObj d as bs, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atConcreteList_allAuth as 0 a o u hu
        · exact atConcreteBindings_allAuth bs a o u hu
    | .fnItem d, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .proj recv d item as, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atConcrete_allAuth recv a (.projected o .pointee) u hu
        · exact atConcreteList_allAuth as 0 a o u hu
    | .never, a, o => by
        intro u hu
        simp only [atConcrete, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl

  private theorem atConcreteList_allAuth : (ts : List Ty) → (start : Nat) →
      (a : Auth) → (o : Origin) → AllAuthList a (atConcreteList ts start a o)
    | [], _, a, o => by
        intro u hu
        simp only [atConcreteList, ATyList.nodes] at hu
        cases hu
    | t :: rest, start, a, o => by
        intro u hu
        simp only [atConcreteList, ATyList.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atConcrete_allAuth t a (.projected o (.tupleElem start)) u hu
        · exact atConcreteList_allAuth rest (start + 1) a o u hu

  private theorem atConcreteBindings_allAuth : (bs : List (NameId × Ty)) →
      (a : Auth) → (o : Origin) → AllAuthBindings a (atConcreteBindings bs a o)
    | [], a, o => by
        intro u hu
        simp only [atConcreteBindings, ATyBindings.nodes] at hu
        cases hu
    | (n, t) :: rest, a, o => by
        intro u hu
        simp only [atConcreteBindings, ATyBindings.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atConcrete_allAuth t a (.projected o (.field 0 n)) u hu
        · exact atConcreteBindings_allAuth rest a o u hu
end

private theorem atConcrete_root_auth (ty : Ty) (a : Auth) (o : Origin) :
    (atConcrete ty a o).auth = a :=
  AllAuth_root (atConcrete_allAuth ty a o)

private theorem atConcrete_noAllowedAuth_of_strict (ty : Ty) (o : Origin) :
    NoAllowedAuth (atConcrete ty .strict o) :=
  AllAuth_noAllowedAuth (atConcrete_allAuth ty .strict o) (by decide)

private theorem atPattern_root_auth_mvar (tyVal : VarId → Ty) (va : VarId → Auth)
    (baseAuth : Auth) (o : Origin) (v : VarId) :
    (atPattern tyVal va baseAuth o (.mvar v)).auth =
      if baseAuth = .allowed then va v else baseAuth := by
  simp [atPattern, ATy.auth]

private theorem atPattern_root_auth_of_not_mvar (p : Ty)
    (h : ∀ v, p ≠ .mvar v) (tyVal : VarId → Ty) (va : VarId → Auth)
    (baseAuth : Auth) (o : Origin) :
    (atPattern tyVal va baseAuth o p).auth = baseAuth := by
  cases p <;> simp_all [atPattern, ATy.auth]

mutual
  private theorem atPattern_allVarAuth :
      (p : Ty) → (tyVal : VarId → Ty) → (va : VarId → Auth) → (baseAuth : Auth) →
        (o : Origin) →
        AllVarAuth (fun v => if baseAuth = .allowed then va v else baseAuth)
          (atPattern tyVal va baseAuth o p)
    | .base p, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq
    | .rigid d i, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq
    | .self, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq
    | .mvar v, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq
        rfl
    | .array e l, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPattern_allVarAuth e tyVal va baseAuth
            (.projected o .arrayElem) u hu v' ty' a' o' heq
    | .slice e, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPattern_allVarAuth e tyVal va baseAuth
            (.projected o .sliceElem) u hu v' ty' a' o' heq
    | .ptr e, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPattern_allVarAuth e tyVal va baseAuth
            (.projected o .pointee) u hu v' ty' a' o' heq
    | .ref e, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPattern_allVarAuth e tyVal va baseAuth
            (.projected o .pointee) u hu v' ty' a' o' heq
    | .tuple es, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPatternList_allVarAuth es tyVal va baseAuth o 0
            u hu v' ty' a' o' heq
    | .func ps r, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · cases heq
        · exact atPatternList_allVarAuth ps tyVal va baseAuth o 0
            u hu v' ty' a' o' heq
        · exact atPattern_allVarAuth r tyVal va baseAuth
            (.projected o .returnPattern) u hu v' ty' a' o' heq
    | .nominal d as cs, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · cases heq
        · exact atPatternList_allVarAuth as tyVal va baseAuth o 0
            u hu v' ty' a' o' heq
    | .traitObj d as bs, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · cases heq
        · exact atPatternList_allVarAuth as tyVal va baseAuth o 0
            u hu v' ty' a' o' heq
        · exact atPatternBindings_allVarAuth bs tyVal va baseAuth o
            u hu v' ty' a' o' heq
    | .fnItem d, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq
    | .proj recv d item as, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · cases heq
        · exact atPattern_allVarAuth recv tyVal va baseAuth
            (.projected o .pointee) u hu v' ty' a' o' heq
        · exact atPatternList_allVarAuth as tyVal va baseAuth o 0
            u hu v' ty' a' o' heq
    | .never, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        cases heq

  private theorem atPatternList_allVarAuth :
      (ts : List Ty) → (tyVal : VarId → Ty) → (va : VarId → Auth) → (baseAuth : Auth) →
        (o : Origin) → (start : Nat) →
        AllVarAuthList (fun v => if baseAuth = .allowed then va v else baseAuth)
          (atPatternList tyVal va baseAuth o start ts)
    | [], tyVal, va, baseAuth, o, start => by
        intro u hu v' ty' a' o' heq
        simp only [atPatternList, ATyList.nodes] at hu
        cases hu
    | t :: rest, tyVal, va, baseAuth, o, start => by
        intro u hu v' ty' a' o' heq
        simp only [atPatternList, ATyList.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atPattern_allVarAuth t tyVal va baseAuth
            (.projected o (.tupleElem start)) u hu v' ty' a' o' heq
        · exact atPatternList_allVarAuth rest tyVal va baseAuth o (start + 1)
            u hu v' ty' a' o' heq

  private theorem atPatternBindings_allVarAuth :
      (bs : List (NameId × Ty)) → (tyVal : VarId → Ty) → (va : VarId → Auth) →
        (baseAuth : Auth) → (o : Origin) →
        AllVarAuthBindings (fun v => if baseAuth = .allowed then va v else baseAuth)
          (atPatternBindings tyVal va baseAuth o bs)
    | [], tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPatternBindings, ATyBindings.nodes] at hu
        cases hu
    | (n, t) :: rest, tyVal, va, baseAuth, o => by
        intro u hu v' ty' a' o' heq
        simp only [atPatternBindings, ATyBindings.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atPattern_allVarAuth t tyVal va baseAuth
            (.projected o (.field 0 n)) u hu v' ty' a' o' heq
        · exact atPatternBindings_allVarAuth rest tyVal va baseAuth o
            u hu v' ty' a' o' heq
end

mutual
  private theorem atPattern_allAuth_of_ne_allowed :
      (p : Ty) → (tyVal : VarId → Ty) → (va : VarId → Auth) → (baseAuth : Auth) →
        baseAuth ≠ .allowed → (o : Origin) → AllAuth baseAuth (atPattern tyVal va baseAuth o p)
    | .base p, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .rigid d i, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .self, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .mvar v, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        simp only [ATy.auth]
        rw [ite_eq_right h]
    | .array e l, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPattern_allAuth_of_ne_allowed e tyVal va baseAuth h
            (.projected o .arrayElem) u hu
    | .slice e, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPattern_allAuth_of_ne_allowed e tyVal va baseAuth h
            (.projected o .sliceElem) u hu
    | .ptr e, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPattern_allAuth_of_ne_allowed e tyVal va baseAuth h
            (.projected o .pointee) u hu
    | .ref e, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPattern_allAuth_of_ne_allowed e tyVal va baseAuth h
            (.projected o .pointee) u hu
    | .tuple es, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPatternList_allAuth_of_ne_allowed es tyVal va baseAuth h o 0 u hu
    | .func ps r, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atPatternList_allAuth_of_ne_allowed ps tyVal va baseAuth h o 0 u hu
        · exact atPattern_allAuth_of_ne_allowed r tyVal va baseAuth h
            (.projected o .returnPattern) u hu
    | .nominal d as cs, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons] at hu
        rcases hu with rfl | hu
        · rfl
        · exact atPatternList_allAuth_of_ne_allowed as tyVal va baseAuth h o 0 u hu
    | .traitObj d as bs, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atPatternList_allAuth_of_ne_allowed as tyVal va baseAuth h o 0 u hu
        · exact atPatternBindings_allAuth_of_ne_allowed bs tyVal va baseAuth h o u hu
    | .fnItem d, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl
    | .proj recv d item as, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_cons, List.mem_append] at hu
        rcases hu with rfl | hu | hu
        · rfl
        · exact atPattern_allAuth_of_ne_allowed recv tyVal va baseAuth h
            (.projected o .pointee) u hu
        · exact atPatternList_allAuth_of_ne_allowed as tyVal va baseAuth h o 0 u hu
    | .never, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
        subst hu
        rfl

  private theorem atPatternList_allAuth_of_ne_allowed :
      (ts : List Ty) → (tyVal : VarId → Ty) → (va : VarId → Auth) → (baseAuth : Auth) →
        baseAuth ≠ .allowed → (o : Origin) → (start : Nat) →
        AllAuthList baseAuth (atPatternList tyVal va baseAuth o start ts)
    | [], tyVal, va, baseAuth, h, o, start => by
        intro u hu
        simp only [atPatternList, ATyList.nodes] at hu
        cases hu
    | t :: rest, tyVal, va, baseAuth, h, o, start => by
        intro u hu
        simp only [atPatternList, ATyList.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atPattern_allAuth_of_ne_allowed t tyVal va baseAuth h
            (.projected o (.tupleElem start)) u hu
        · exact atPatternList_allAuth_of_ne_allowed rest tyVal va baseAuth h o (start + 1) u hu

  private theorem atPatternBindings_allAuth_of_ne_allowed :
      (bs : List (NameId × Ty)) → (tyVal : VarId → Ty) → (va : VarId → Auth) →
        (baseAuth : Auth) → baseAuth ≠ .allowed → (o : Origin) →
        AllAuthBindings baseAuth (atPatternBindings tyVal va baseAuth o bs)
    | [], tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPatternBindings, ATyBindings.nodes] at hu
        cases hu
    | (n, t) :: rest, tyVal, va, baseAuth, h, o => by
        intro u hu
        simp only [atPatternBindings, ATyBindings.nodes, List.mem_append] at hu
        rcases hu with hu | hu
        · exact atPattern_allAuth_of_ne_allowed t tyVal va baseAuth h
            (.projected o (.field 0 n)) u hu
        · exact atPatternBindings_allAuth_of_ne_allowed rest tyVal va baseAuth h o u hu
end

/-! ## Parameter and construction targets -/

private theorem paramTarget_of_not_mvar (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) (h : ∀ v, p ≠ .mvar v) :
    paramTarget E origin p auth =
      atPattern (fun v => E.ty v) auth .allowed origin p := by
  cases p <;> simp_all [paramTarget]

private theorem paramTarget_root_auth_mvar (E : Eval) (origin : Origin)
    (v : VarId) (auth : VarId → Auth) :
    (paramTarget E origin (.mvar v) auth).auth = auth v := by
  simp [paramTarget, ATy.auth]

private theorem paramTarget_root_auth_of_not_mvar (E : Eval) (origin : Origin)
    (p : Ty) (auth : VarId → Auth) (h : ∀ v, p ≠ .mvar v) :
    (paramTarget E origin p auth).auth = .allowed := by
  rw [paramTarget_of_not_mvar E origin p auth h]
  exact atPattern_root_auth_of_not_mvar p h (fun v => E.ty v) auth .allowed origin

private theorem paramTarget_allVarAuth (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) :
    AllVarAuth auth (paramTarget E origin p auth) := by
  by_cases hp : ∃ v, p = .mvar v
  · rcases hp with ⟨v, rfl⟩
    intro u hu v' ty' a' o' heq
    simp only [paramTarget, ATy.nodes, List.mem_singleton] at hu
    subst hu
    cases heq
    rfl
  · have hnot : ∀ v, p ≠ .mvar v := by
      intro v hv
      exact hp ⟨v, hv⟩
    rw [paramTarget_of_not_mvar E origin p auth hnot]
    simpa using atPattern_allVarAuth p (fun v => E.ty v) auth .allowed origin

private theorem paramTarget_no_allowed_var (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) (h : ∀ v, auth v ≠ .allowed) :
    NoAllowedVar (paramTarget E origin p auth) :=
  AllVarAuth_noAllowedVar (paramTarget_allVarAuth E origin p auth) h

private theorem paramTarget_no_allowed_var_of_strict (E : Eval) (origin : Origin)
    (p : Ty) (auth : VarId → Auth) (h : ∀ v, auth v = .strict) :
    NoAllowedVar (paramTarget E origin p auth) :=
  paramTarget_no_allowed_var E origin p auth (fun v => by
    rw [h v]
    decide)

private theorem paramTarget_mvar_allAuth (E : Eval) (origin : Origin) (v : VarId)
    (auth : VarId → Auth) :
    AllAuth (auth v) (paramTarget E origin (.mvar v) auth) := by
  intro u hu
  simp only [paramTarget, ATy.nodes, List.mem_singleton] at hu
  subst hu
  rfl

private theorem constructTarget_nonvar (E : Eval) (tgt : ATy)
    (h : ∀ v ty a o, tgt ≠ .var v ty a o) :
    constructTarget E tgt = (tgt, none) := by
  cases tgt with
  | var v ty a o => exact False.elim (h v ty a o rfl)
  | _ => simp [constructTarget]

private theorem constructTarget_var (E : Eval) (v : VarId) (ty : Ty) (a : Auth)
    (o : Origin) :
    constructTarget E (.var v ty a o) =
      (atConcrete ty (promoteConstruct a) o, some v) := by
  simp [constructTarget]

private theorem constructTarget_var_root_auth (E : Eval) (v : VarId) (ty : Ty)
    (a : Auth) (o : Origin) :
    (constructTarget E (.var v ty a o)).1.auth = promoteConstruct a := by
  rw [constructTarget_var E v ty a o]
  exact atConcrete_root_auth ty (promoteConstruct a) o

private theorem constructTarget_var_allAuth (E : Eval) (v : VarId) (ty : Ty)
    (a : Auth) (o : Origin) :
    AllAuth (promoteConstruct a) (constructTarget E (.var v ty a o)).1 := by
  rw [constructTarget_var E v ty a o]
  exact atConcrete_allAuth ty (promoteConstruct a) o

private theorem constructTarget_var_noAllowedAuth_of_strict (E : Eval) (v : VarId)
    (ty : Ty) (a : Auth) (o : Origin) (h : a = .strict) :
    NoAllowedAuth (constructTarget E (.var v ty a o)).1 := by
  rw [constructTarget_var E v ty a o, h, promoteConstruct_strict]
  exact atConcrete_noAllowedAuth_of_strict ty o

private theorem constructTarget_nonvar_unchanged (E : Eval) (tgt : ATy)
    (h : ∀ v ty a o, tgt ≠ .var v ty a o) :
    (constructTarget E tgt).1 = tgt ∧ (constructTarget E tgt).2 = none := by
  rw [constructTarget_nonvar E tgt h]
  exact ⟨rfl, rfl⟩

private theorem constructTarget_nonvar_root_auth (E : Eval) (tgt : ATy)
    (h : ∀ v ty a o, tgt ≠ .var v ty a o) :
    (constructTarget E tgt).1.auth = tgt.auth := by
  rw [(constructTarget_nonvar_unchanged E tgt h).1]

private theorem constructTarget_nonvar_allAuth (E : Eval) (tgt : ATy)
    (h : ∀ v ty a o, tgt ≠ .var v ty a o) {a : Auth}
    (ha : AllAuth a tgt) :
    AllAuth a (constructTarget E tgt).1 := by
  rw [(constructTarget_nonvar_unchanged E tgt h).1]
  exact ha

/-! ## Receiving roots and conversion authorization -/

/-- A real receiving root, restating the receiving positions of R003: an
annotation, assignment, return type, field, formal parameter, explicit generic
argument or syntax requirement, wrapped only by projections or matched shape
paths. -/
private def RootReal : Origin → Prop
  | .annotation _ => True
  | .assignment _ => True
  | .returnType _ _ => True
  | .fieldDecl _ _ => True
  | .param _ _ _ => True
  | .explicitArg _ _ _ => True
  | .syntaxReq _ _ => True
  | .shape parent _ _ _ => RootReal parent
  | .returnMatch parent => RootReal parent
  | .equality parent => RootReal parent
  | .projected parent _ => RootReal parent

private theorem origin_rootReal (o : Origin) : RootReal o := by
  induction o with
  | annotation _ => trivial
  | assignment _ => trivial
  | returnType _ _ => trivial
  | fieldDecl _ _ => trivial
  | param _ _ _ => trivial
  | explicitArg _ _ _ => trivial
  | syntaxReq _ _ => trivial
  | shape parent _ _ _ ih => exact ih
  | returnMatch parent ih => exact ih
  | equality parent ih => exact ih
  | projected parent _ ih => exact ih

private theorem auth_conversion_origin_rooted (c : Conversion) : RootReal c.origin :=
  origin_rootReal c.origin

private theorem auth_deliverValue_conversion_allowed {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    tgt.auth = .allowed := by
  cases h with
  | row _ hauth _ _ => exact hauth
  | deref _ hauth _ _ _ _ => exact hauth

private theorem auth_deliverValue_conversion_origin_rooted {ctx : ConvCtx}
    {E : Eval} {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (_h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    RootReal tgt.origin :=
  origin_rootReal tgt.origin

private theorem auth_strict_target_no_conversion {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hstrict : tgt.auth = .strict)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False := by
  have ha := auth_deliverValue_conversion_allowed h
  rw [hstrict] at ha
  cases ha

private theorem auth_never_delivery_no_conversion {ctx : ConvCtx} {E : Eval}
    {tgt : ATy} {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    {ci : ConvInfo}
    (h : DeliverValue ctx E .never tgt delivered eqs evs (some ci)) : False := by
  cases h with
  | row hne _ _ _ => exact hne rfl
  | deref hne _ _ _ _ _ => exact hne rfl

/-! ## Authorization provenance -/

/-- Where an authorization level may come from: a real receiving root, a guided
shape at a non-bare pattern, or a bare equality position. -/
private inductive AuthSource where
  | receivingRoot (o : Origin)
  | guidedShape
  | bareEquality

/-- Legitimate authorization provenance.  `allowed` comes from a real receiving
root or from promoting a guided shape; bare equality supplies only `strict` and
is never a source of `allowed`. -/
private inductive AuthProvenance : Auth → AuthSource → Prop where
  | receivingRoot {o : Origin} (h : RootReal o) :
      AuthProvenance .allowed (.receivingRoot o)
  | guided : AuthProvenance .guided .guidedShape
  | allowedGuided : AuthProvenance .allowed .guidedShape
  | bare : AuthProvenance .strict .bareEquality

private theorem authProvenance_bare_strict {a : Auth} {s : AuthSource}
    (h : AuthProvenance a s) (hs : s = .bareEquality) : a = .strict := by
  subst hs
  cases h
  rfl

private theorem authProvenance_allowed_not_bare {s : AuthSource}
    (h : AuthProvenance .allowed s) : s ≠ .bareEquality := by
  cases h with
  | receivingRoot _ =>
      intro hc
      cases hc
  | allowedGuided =>
      intro hc
      cases hc

private theorem promoteConstruct_preserves_provenance {a : Auth} {s : AuthSource}
    (h : AuthProvenance a s) : AuthProvenance (promoteConstruct a) s := by
  cases h with
  | receivingRoot hroot =>
      simpa [promoteConstruct_allowed] using
        (AuthProvenance.receivingRoot hroot : AuthProvenance .allowed (.receivingRoot _))
  | guided =>
      simpa [promoteConstruct_guided] using
        (AuthProvenance.allowedGuided : AuthProvenance .allowed .guidedShape)
  | allowedGuided =>
      simpa [promoteConstruct_allowed] using
        (AuthProvenance.allowedGuided : AuthProvenance .allowed .guidedShape)
  | bare =>
      simpa [promoteConstruct_strict] using
        (AuthProvenance.bare : AuthProvenance .strict .bareEquality)

private theorem authForMatch_preserves_provenance {a : Auth} {s : AuthSource}
    (h : AuthProvenance a s) : AuthProvenance (authForMatch a) s := by
  cases h with
  | receivingRoot hroot =>
      simpa [authForMatch_allowed] using
        (AuthProvenance.receivingRoot hroot : AuthProvenance .allowed (.receivingRoot _))
  | guided =>
      simpa [authForMatch_guided] using
        (AuthProvenance.allowedGuided : AuthProvenance .allowed .guidedShape)
  | allowedGuided =>
      simpa [authForMatch_allowed] using
        (AuthProvenance.allowedGuided : AuthProvenance .allowed .guidedShape)
  | bare =>
      simpa [authForMatch_strict] using
        (AuthProvenance.bare : AuthProvenance .strict .bareEquality)

private theorem shapeEventsFor_provenance (p : Ty) (arg : Expr)
    (e : VarId × Auth) (he : e ∈ shapeEventsFor p arg) :
    AuthProvenance e.2 .guidedShape := by
  rw [shapeEventsFor_guided p arg e he]
  exact AuthProvenance.guided

private theorem atConcrete_root_origin (ty : Ty) (a : Auth) (o : Origin) :
    (atConcrete ty a o).origin = o := by
  cases ty <;> rfl

private theorem atPattern_root_origin (p : Ty) (tyVal : VarId → Ty) (va : VarId → Auth)
    (baseAuth : Auth) (o : Origin) :
    (atPattern tyVal va baseAuth o p).origin = o := by
  cases p <;> rfl

private theorem paramTarget_origin (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) :
    (paramTarget E origin p auth).origin = origin := by
  cases p <;> rfl

/-- The target-tree provenance invariant: the root origin is a real receiving
root, and a strict root contains no allowed node anywhere in the tree, so bare
equality is never promoted into conversion authority. -/
private def TargetProvenance (t : ATy) : Prop :=
  RootReal t.origin ∧ (t.auth = .strict → NoAllowedAuth t)

private theorem atConcrete_targetProvenance (ty : Ty) (a : Auth) (o : Origin) :
    TargetProvenance (atConcrete ty a o) := by
  refine ⟨?_, ?_⟩
  · rw [atConcrete_root_origin]
    exact origin_rootReal o
  · intro hstrict
    rw [atConcrete_root_auth] at hstrict
    rw [hstrict]
    exact atConcrete_noAllowedAuth_of_strict ty o

private theorem atPattern_targetProvenance (p : Ty) (tyVal : VarId → Ty)
    (va : VarId → Auth) (baseAuth : Auth) (o : Origin) :
    TargetProvenance (atPattern tyVal va baseAuth o p) := by
  refine ⟨?_, ?_⟩
  · rw [atPattern_root_origin]
    exact origin_rootReal o
  · intro hstrict
    by_cases hp : ∃ v, p = .mvar v
    · rcases hp with ⟨v, rfl⟩
      intro u hu
      simp only [atPattern, ATy.nodes, List.mem_singleton] at hu
      subst hu
      have hroot : (if baseAuth = .allowed then va v else baseAuth) = .strict := by
        simpa [atPattern, ATy.auth] using hstrict
      simp only [ATy.auth]
      rw [hroot]
      decide
    · have hnot : ∀ v, p ≠ .mvar v := by
        intro v hv
        exact hp ⟨v, hv⟩
      have hbase : baseAuth = .strict := by
        have hr := atPattern_root_auth_of_not_mvar p hnot tyVal va baseAuth o
        rw [hr] at hstrict
        exact hstrict
      rw [hbase]
      exact AllAuth_noAllowedAuth
        (atPattern_allAuth_of_ne_allowed p tyVal va .strict (by decide) o) (by decide)

private theorem paramTarget_targetProvenance (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) :
    TargetProvenance (paramTarget E origin p auth) := by
  refine ⟨?_, ?_⟩
  · rw [paramTarget_origin]
    exact origin_rootReal origin
  · intro hstrict
    by_cases hp : ∃ v, p = .mvar v
    · rcases hp with ⟨v, rfl⟩
      intro u hu
      simp only [paramTarget, ATy.nodes, List.mem_singleton] at hu
      subst hu
      have hval : auth v = .strict := by
        simpa [paramTarget, ATy.auth] using hstrict
      simp only [ATy.auth]
      rw [hval]
      decide
    · have hnot : ∀ v, p ≠ .mvar v := by
        intro v hv
        exact hp ⟨v, hv⟩
      rw [paramTarget_of_not_mvar E origin p auth hnot] at hstrict ⊢
      exact (atPattern_targetProvenance p (fun v => E.ty v) auth .allowed origin).2 hstrict

private theorem constructTarget_targetProvenance (E : Eval) (tgt : ATy)
    (h : TargetProvenance tgt) :
    TargetProvenance (constructTarget E tgt).1 := by
  by_cases hv : ∃ v ty a o, tgt = .var v ty a o
  · rcases hv with ⟨v, ty, a, o, rfl⟩
    rw [constructTarget_var]
    exact atConcrete_targetProvenance ty (promoteConstruct a) o
  · have hnot : ∀ v ty a o, tgt ≠ .var v ty a o := by
      intro v ty a o heq
      exact hv ⟨v, ty, a, o, heq⟩
    rw [(constructTarget_nonvar_unchanged E tgt hnot).1]
    exact h

private theorem paramTarget_allowed_var_auth (E : Eval) (origin : Origin) (p : Ty)
    (auth : VarId → Auth) :
    ∀ u ∈ (paramTarget E origin p auth).nodes, ∀ v ty a o,
      u = .var v ty a o → a = .allowed → auth v = .allowed := by
  intro u hu v ty a o heq ha
  exact (paramTarget_allVarAuth E origin p auth u hu v ty a o heq).symm.trans ha

/-! ## Return-match events on a bare variable target -/

private theorem events_map_authForMatch (vs : List VarId) (a : Auth) :
    ∀ e ∈ vs.map (fun v => (v, authForMatch a)), e.2 = authForMatch a := by
  intro e he
  rcases List.mem_map.mp he with ⟨v, _, rfl⟩
  rfl

/-- Return matching against a bare variable target preserves that target's
authorization through `authForMatch`: strict stays strict, allowed stays allowed,
and guided is promoted to allowed.  This is the exact promotion table; the
recursive cases of `returnMatchTy` on composite targets are not inducted here. -/
private theorem returnMatchTy_var_events (R : Ty) (w : VarId) (ty : Ty) (a : Auth)
    (o : Origin) (rm : RMRes)
    (h : returnMatchTy R (.var w ty a o) = some rm) :
    ∀ e ∈ rm.evs, e.2 = authForMatch a := by
  cases R with
  | never =>
      simp only [returnMatchTy.eq_def] at h
      cases h
  | mvar v =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      intro e he
      simp only [List.mem_singleton] at he
      subst he
      simp [ATy.auth]
  | base p =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      intro e he
      simp at he
  | rigid d i =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      intro e he
      simp at he
  | self =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      intro e he
      simp at he
  | fnItem d =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      intro e he
      simp at he
  | array e l =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | slice e =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | ptr e =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | ref e =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | tuple es =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | func ps r =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | nominal d as cs =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | traitObj d as bs =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a
  | proj recv d item as =>
      simp only [returnMatchTy.eq_def] at h
      injection h with hEq
      subst hEq
      exact events_map_authForMatch _ a

private theorem returnMatchTy_var_strict_events (R : Ty) (w : VarId) (ty : Ty)
    (o : Origin) (rm : RMRes)
    (h : returnMatchTy R (.var w ty .strict o) = some rm) :
    ∀ e ∈ rm.evs, e.2 = .strict := by
  simpa [authForMatch_strict] using returnMatchTy_var_events R w ty .strict o rm h

private theorem auth_deliverValue_var_strict_events {ctx : ConvCtx} {E : Eval}
    {source : Ty} {v : VarId} {ty : Ty} {a : Auth} {o : Origin}
    {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    {conv : Option ConvInfo} (ha : a = .strict)
    (h : DeliverValue ctx E source (.var v ty a o) delivered eqs evs conv) :
    ∀ e ∈ evs, e.2 = .strict := by
  cases h with
  | never =>
      intro e he
      simp at he
  | eqVar _ _ =>
      intro e he
      simp only [List.mem_singleton] at he
      subst he
      rfl
  | eqShape _ hnotvar _ =>
      exact False.elim (hnotvar trivial)
  | row _ hauth _ _ =>
      rw [ha] at hauth
      cases hauth
  | deref _ hauth _ _ _ _ =>
      rw [ha] at hauth
      cases hauth

/-! ## No conversion inside a tree without allowed authorization -/

private theorem auth_no_conversion_inside_of_noAllowedAuth {t : ATy}
    (h : NoAllowedAuth t) {u : ATy} (hu : u ∈ t.nodes)
    {ctx : ConvCtx} {E : Eval} {source delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hd : DeliverValue ctx E source u delivered eqs evs (some ci)) : False := by
  have ha := auth_deliverValue_conversion_allowed hd
  exact h u hu ha

private theorem atConcrete_strict_no_conversion_inside (ty : Ty) (o : Origin)
    {u : ATy} (hu : u ∈ (atConcrete ty .strict o).nodes)
    {ctx : ConvCtx} {E : Eval} {source delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hd : DeliverValue ctx E source u delivered eqs evs (some ci)) : False :=
  auth_no_conversion_inside_of_noAllowedAuth
    (atConcrete_noAllowedAuth_of_strict ty o) hu hd

private theorem atPattern_strict_no_conversion_inside (p : Ty)
    (tyVal : VarId → Ty) (va : VarId → Auth) (o : Origin)
    {u : ATy} (hu : u ∈ (atPattern tyVal va .strict o p).nodes)
    {ctx : ConvCtx} {E : Eval} {source delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hd : DeliverValue ctx E source u delivered eqs evs (some ci)) : False :=
  auth_no_conversion_inside_of_noAllowedAuth
    (AllAuth_noAllowedAuth
      (atPattern_allAuth_of_ne_allowed p tyVal va .strict (by decide) o)
      (by decide))
    hu hd

private theorem constructTarget_var_strict_no_conversion_inside (E : Eval)
    (v : VarId) (ty : Ty) (o : Origin)
    {u : ATy} (hu : u ∈ (constructTarget E (.var v ty .strict o)).1.nodes)
    {ctx : ConvCtx} {F : Eval} {source delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hd : DeliverValue ctx F source u delivered eqs evs (some ci)) : False :=
  auth_no_conversion_inside_of_noAllowedAuth
    (constructTarget_var_noAllowedAuth_of_strict E v ty .strict o rfl) hu hd

/-! ## Summaries -/

/-- Helper-level authorization provenance summary for T202/R003: conversions
only occur at allowed targets with real receiving roots, strict targets never
convert, shape events are guided and never allowed, and promotion to allowed is
possible only from a non-strict level. -/
private theorem authorization_provenance_summary :
    (∀ o : Origin, RootReal o) ∧
    (∀ {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy}
        {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
        {ci : ConvInfo},
        DeliverValue ctx E source tgt delivered eqs evs (some ci) →
          tgt.auth = .allowed) ∧
    (∀ {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy}
        {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
        {ci : ConvInfo},
        tgt.auth = .strict →
          DeliverValue ctx E source tgt delivered eqs evs (some ci) → False) ∧
    (∀ {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy}
        {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
        {ci : ConvInfo},
        DeliverValue ctx E source tgt delivered eqs evs (some ci) →
          RootReal tgt.origin) ∧
    (∀ (p : Ty) (arg : Expr) (e : VarId × Auth),
        e ∈ shapeEventsFor p arg → e.2 = .guided) ∧
    (∀ (pairs : List (Ty × Expr × Origin)) (e : VarId × Auth),
        e ∈ shapeEventsOf pairs → e.2 = .guided) ∧
    (∀ (pairs : List (Ty × Expr × Origin)) (v : VarId),
        authOfEvents (shapeEventsOf pairs) v ≠ .allowed) ∧
    (∀ (a : Auth), promoteConstruct a = .allowed ↔ a ≠ .strict) ∧
    (∀ (a : Auth), authForMatch a = .allowed ↔ a ≠ .strict) ∧
    (∀ (R : Ty) (w : VarId) (ty : Ty) (a : Auth) (o : Origin) (rm : RMRes),
        returnMatchTy R (.var w ty a o) = some rm →
          ∀ e ∈ rm.evs, e.2 = authForMatch a) ∧
    (∀ (R : Ty) (w : VarId) (ty : Ty) (o : Origin) (rm : RMRes),
        returnMatchTy R (.var w ty .strict o) = some rm →
          ∀ e ∈ rm.evs, e.2 = .strict) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro o; exact origin_rootReal o
  · intro ctx E source tgt delivered eqs evs ci hd
    exact auth_deliverValue_conversion_allowed hd
  · intro ctx E source tgt delivered eqs evs ci hstrict hd
    exact auth_strict_target_no_conversion hstrict hd
  · intro ctx E source tgt delivered eqs evs ci hd
    exact auth_deliverValue_conversion_origin_rooted hd
  · intro p arg e he; exact shapeEventsFor_guided p arg e he
  · intro pairs e he; exact shapeEventsOf_guided pairs e he
  · intro pairs v; exact authOfEvents_shapeEventsOf_not_allowed pairs v
  · intro a; exact promoteConstruct_eq_allowed_iff a
  · intro a; exact authForMatch_eq_allowed_iff a
  · intro R w ty a o rm hrm e he
    exact returnMatchTy_var_events R w ty a o rm hrm e he
  · intro R w ty o rm hrm e he
    exact returnMatchTy_var_strict_events R w ty o rm hrm e he

/-- Helper-level provenance summary for parameter and construction targets:
variable positions use the supplied authorization map, a strict authorization
map yields no allowed variable target, construction promotes only non-strict
roots, and a strict constructed tree contains no allowed node and admits no
conversion anywhere. -/
private theorem target_provenance_summary :
    (∀ (E : Eval) (origin : Origin) (p : Ty) (auth : VarId → Auth),
        AllVarAuth auth (paramTarget E origin p auth)) ∧
    (∀ (E : Eval) (origin : Origin) (p : Ty) (auth : VarId → Auth),
        (∀ v, auth v = .strict) → NoAllowedVar (paramTarget E origin p auth)) ∧
    (∀ (E : Eval) (origin : Origin) (p : Ty) (auth : VarId → Auth),
        TargetProvenance (paramTarget E origin p auth)) ∧
    (∀ (E : Eval) (v : VarId) (ty : Ty) (a : Auth) (o : Origin),
        (constructTarget E (.var v ty a o)).1.auth = promoteConstruct a) ∧
    (∀ (E : Eval) (v : VarId) (ty : Ty) (a : Auth) (o : Origin),
        AllAuth (promoteConstruct a) (constructTarget E (.var v ty a o)).1) ∧
    (∀ (E : Eval) (v : VarId) (ty : Ty) (a : Auth) (o : Origin),
        a = .strict → NoAllowedAuth (constructTarget E (.var v ty a o)).1) ∧
    (∀ (E : Eval) (tgt : ATy),
        (∀ v ty a o, tgt ≠ .var v ty a o) →
          (constructTarget E tgt).1 = tgt ∧ (constructTarget E tgt).2 = none) ∧
    (∀ (ty : Ty) (a : Auth) (o : Origin), TargetProvenance (atConcrete ty a o)) ∧
    (∀ (p : Ty) (tyVal : VarId → Ty) (va : VarId → Auth) (baseAuth : Auth)
        (o : Origin), TargetProvenance (atPattern tyVal va baseAuth o p)) ∧
    (∀ (E : Eval) (tgt : ATy), TargetProvenance tgt →
        TargetProvenance (constructTarget E tgt).1) ∧
    (∀ (t : ATy), NoAllowedAuth t → ∀ (u : ATy), u ∈ t.nodes →
        ∀ {ctx : ConvCtx} {E : Eval} {source delivered : Ty} {eqs : List Eqn}
          {evs : List (VarId × Auth)} {ci : ConvInfo},
          DeliverValue ctx E source u delivered eqs evs (some ci) → False) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro E origin p auth
    exact paramTarget_allVarAuth E origin p auth
  · intro E origin p auth h
    exact paramTarget_no_allowed_var_of_strict E origin p auth h
  · intro E origin p auth
    exact paramTarget_targetProvenance E origin p auth
  · intro E v ty a o
    exact constructTarget_var_root_auth E v ty a o
  · intro E v ty a o
    exact constructTarget_var_allAuth E v ty a o
  · intro E v ty a o ha
    exact constructTarget_var_noAllowedAuth_of_strict E v ty a o ha
  · intro E tgt h
    exact constructTarget_nonvar_unchanged E tgt h
  · intro ty a o
    exact atConcrete_targetProvenance ty a o
  · intro p tyVal va baseAuth o
    exact atPattern_targetProvenance p tyVal va baseAuth o
  · intro E tgt h
    exact constructTarget_targetProvenance E tgt h
  · intro t h u hu ctx E source delivered eqs evs ci hd
    exact auth_no_conversion_inside_of_noAllowedAuth h hu hd

end YianTypeSystem
