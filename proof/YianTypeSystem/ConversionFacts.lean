module

import all YianTypeSystem.Targets

/-!
# Conversion facts

Targets-level facts for the conversion table, contextual dereference and
value delivery.  The module proves conversion-row uniqueness and per-row
classification (mode, static length, checks), functionality and ground-type
consistency of structural target matching, cycle-free multi-step path and
ordinary-path facts for contextual dereference, and the strongest true
uniqueness and authorization facts for value delivery.

Two conditions separate the general delivery relation from its unique-action
form: a conversion row must not connect a type to itself (`fnSignature` does
not map a function item to its own item type), and a target's raw ground type
must agree with the type its structural match consumes (no local constant
variable occurs in the target).  Both conditions are shown necessary by
explicit obstructions below.
-/

namespace YianTypeSystem

/-! ## Conversion rows: uniqueness, classification and checks -/

/-- For a fixed context, source and target, all conversion rows agree on the
conversion kind, required checks and static length.  The table's overlapping
cases are separated by their targets (`arrayView` reaches `T*` or `T[]` only
from an array pointer or array reference; `decay` starts at an array value;
`fatSlice` starts at a non-array pointer and reaches `U[]`; `ptrRef` and
`sliceRef` end in a reference; trait-object and function-pointer rows start at
their own source shapes).  No overlap remains once source and target are
fixed. -/
private theorem convRow_unique {ctx : ConvCtx} {source target : Ty}
    {k1 k2 : ConvKind} {c1 c2 : List CheckKind} {l1 l2 : Option CTm}
    (h1 : ConvRow ctx source target k1 c1 l1)
    (h2 : ConvRow ctx source target k2 c2 l2) :
    k1 = k2 ∧ c1 = c2 ∧ l1 = l2 := by
  cases h1 <;> cases h2 <;> simp_all

/-- Every row kind is one of the six table kinds; the table never produces an
identity conversion or a contextual-dereference conversion. -/
private theorem convRow_kind_cases {ctx : ConvCtx} {source target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target kind checks len) :
    kind = .decay ∨ kind = .arrayView ∨ kind = .fatSlice ∨
      kind = .refFormation ∨ kind = .traitObject ∨ kind = .fnPointer := by
  cases h <;> simp_all

/-- The static length and check discipline of every conversion row: array
views carry a static element count, every other row carries none; decay adds
no check, array pointer views carry `arrayViewChecks`, array reference views
add no check, fat slices require fat mode, references carry the span check,
trait objects carry visibility/object-safety/uniqueness, and function pointers
carry the signature check. -/
private theorem convRow_checks_sound {ctx : ConvCtx} {source target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target kind checks len) :
    (kind = .arrayView →
        (checks = arrayViewChecks ctx.mode ∨ checks = [])) ∧
      (kind = .decay → checks = [] ∧ len = none) ∧
      (kind = .fatSlice → ctx.mode = .fat ∧ checks = [] ∧ len = none) ∧
      (kind = .refFormation → checks = [.referenceSpan] ∧ len = none) ∧
      (kind = .traitObject →
        checks = [.visibility, .objectSafety, .traitUnique] ∧ len = none) ∧
      (kind = .fnPointer → checks = [.functionSignature] ∧ len = none) := by
  cases h <;> simp_all [arrayViewChecks]

/-- Only array views carry a static length; every other row has `len = none`. -/
private theorem convRow_staticLength_cases {ctx : ConvCtx} {source target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target kind checks len) :
    (kind = .arrayView ∧ ∃ l : CTm, len = some l) ∨
      (kind ≠ .arrayView ∧ len = none) := by
  cases h <;> simp_all

/-- 5-02: the array-pointer and array-reference views to `T*` and `T[]`.  The
pointer views carry `arrayViewChecks`, the reference views keep their original
check schedule, and every one of them has the static length of the complete
array. -/
private theorem convRow_arrayView_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .arrayView checks len) :
    (∃ e l, source = .ptr (.array e l) ∧ target = .ptr e ∧
      checks = arrayViewChecks ctx.mode ∧ len = some l) ∨
    (∃ e l, source = .ptr (.array e l) ∧ target = .slice e ∧
      checks = arrayViewChecks ctx.mode ∧ len = some l) ∨
    (∃ e l, source = .ref (.array e l) ∧ target = .ptr e ∧
      checks = [] ∧ len = some l) ∨
    (∃ e l, source = .ref (.array e l) ∧ target = .slice e ∧
      checks = [] ∧ len = some l) := by
  cases h <;> simp_all [arrayViewChecks]

/-- 5-01: an array value decays only to a pointer to its element type, adds no
check and keeps no static length. -/
private theorem convRow_decay_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .decay checks len) :
    ∃ e l, source = .array e l ∧ target = .ptr e ∧
      checks = [] ∧ len = none := by
  cases h <;> simp_all

/-- 5-03: the fat-slice row exists only in fat mode, adds no check and keeps
no static length. -/
private theorem convRow_fatSlice_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .fatSlice checks len) :
    ctx.mode = .fat ∧ ∃ e, source = .ptr e ∧ target = .slice e ∧
      checks = [] ∧ len = none := by
  cases h <;> simp_all

/-- 5-04: reference formation starts at a pointer or slice of the element type
and carries the reference-span check. -/
private theorem convRow_refFormation_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .refFormation checks len) :
    checks = [.referenceSpan] ∧ len = none ∧
      ((∃ e, source = .ptr e ∧ target = .ref e) ∨
       (∃ e, source = .slice e ∧ target = .ref e)) := by
  cases h <;> simp_all

/-- 5-05: trait-object rows start at a concrete pointer or reference and
require visibility, object safety and uniqueness. -/
private theorem convRow_traitObject_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .traitObject checks len) :
    checks = [.visibility, .objectSafety, .traitUnique] ∧ len = none ∧
      ((∃ inner d args bs, source = .ptr inner ∧
          target = .traitObj d args bs ∧
          ctx.traitObjectOK inner (.traitObj d args bs)) ∨
       (∃ inner d args bs, source = .ref inner ∧
          target = .traitObj d args bs ∧
          ctx.traitObjectOK inner (.traitObj d args bs))) := by
  cases h with
  | traitPtr hok =>
      exact ⟨rfl, rfl, Or.inl ⟨_, _, _, _, rfl, rfl, hok⟩⟩
  | traitRef hok =>
      exact ⟨rfl, rfl, Or.inr ⟨_, _, _, _, rfl, rfl, hok⟩⟩

/-- 5-06: a function item converts to the unique function-pointer signature
with the signature check. -/
private theorem convRow_fnPointer_facts {ctx : ConvCtx} {source target : Ty}
    {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target .fnPointer checks len) :
    checks = [.functionSignature] ∧ len = none ∧
      ∃ d sig, source = .fnItem d ∧ target = sig ∧ ctx.fnSignature d sig := by
  cases h <;> simp_all

/-- An array value has exactly one conversion row: decay to its pointer type. -/
private theorem convRow_array_source {ctx : ConvCtx} {e : Ty} {l : CTm}
    {target : Ty} {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.array e l) target kind checks len) :
    target = .ptr e ∧ kind = .decay ∧ checks = [] ∧ len = none := by
  cases h <;> simp_all

/-- A slice value has exactly one conversion row: reference formation for the
same element type.  A slice never implicitly becomes a pointer. -/
private theorem convRow_slice_source {ctx : ConvCtx} {e : Ty}
    {target : Ty} {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.slice e) target kind checks len) :
    target = .ref e ∧ kind = .refFormation ∧
      checks = [.referenceSpan] ∧ len = none := by
  cases h <;> simp_all

/-- A function item has exactly one conversion row: function-pointer
formation for its unique declared signature. -/
private theorem convRow_fnItem_source {ctx : ConvCtx} {d : DeclId}
    {target : Ty} {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.fnItem d) target kind checks len) :
    kind = .fnPointer ∧ checks = [.functionSignature] ∧ len = none ∧
      ctx.fnSignature d target := by
  cases h <;> simp_all

/-- Explicit resolution of the two pointer-to-slice rows: an ordinary pointer
`U*` reaches `U[]` by `fatSlice` only in fat mode (no static length); an array
pointer `T[N]*` reaches `T[]` by the array view in either mode, keeping static
length `N`.  The two rows never have the same source and target, because the
array-pointer view shrinks the array type while the fat slice keeps the whole
pointer type. -/
private theorem convRow_ptr_slice_cases {ctx : ConvCtx} {e f : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.ptr e) (.slice f) kind checks len) :
    (ctx.mode = .fat ∧ e = f ∧ kind = .fatSlice ∧ checks = [] ∧ len = none) ∨
      (∃ e0 l0, e = .array e0 l0 ∧ f = e0 ∧ kind = .arrayView ∧
        checks = arrayViewChecks ctx.mode ∧ len = some l0) := by
  cases h <;> simp_all

/-- A self conversion row exists only when the row is the function-pointer row
and `fnSignature` relates the item declaration to its own item type. -/
private theorem convRow_self_imp {ctx : ConvCtx} {source : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source source kind checks len) :
    ∃ d, source = .fnItem d ∧ ctx.fnSignature d (.fnItem d) ∧
      kind = .fnPointer ∧ checks = [.functionSignature] ∧ len = none := by
  cases h <;> simp_all

/-- A function signature never being the item type itself rules out every
self conversion row. -/
private theorem convRow_no_self_of_fnSignature {ctx : ConvCtx}
    (hfn : ∀ d, ¬ ctx.fnSignature d (.fnItem d))
    {source : Ty} {kind : ConvKind} {checks : List CheckKind}
    {len : Option CTm} (h : ConvRow ctx source source kind checks len) : False := by
  obtain ⟨d, rfl, hd, _⟩ := convRow_self_imp h
  exact hfn d hd

private theorem convRow_self_of_fnSignature {ctx : ConvCtx} {d : DeclId}
    (h : ctx.fnSignature d (.fnItem d)) :
    ConvRow ctx (.fnItem d) (.fnItem d) .fnPointer [.functionSignature] none :=
  ConvRow.fnPointer h

/-- Exact characterization of the self-row condition: the only conversion row
from a type to itself is the function-pointer row for a signature that is the
item type itself. -/
private theorem convRow_self_iff_fnSignature {ctx : ConvCtx} {source : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm} :
    ConvRow ctx source source kind checks len ↔
      ∃ d, source = .fnItem d ∧ ctx.fnSignature d (.fnItem d) ∧
        kind = .fnPointer ∧ checks = [.functionSignature] ∧ len = none := by
  constructor
  · exact convRow_self_imp
  · rintro ⟨d, rfl, hfn, rfl, rfl, rfl⟩
    exact ConvRow.fnPointer hfn

/-- An ordinary reference `U&` never converts implicitly to the pointer `U*`.
Even an array reference only forms the element/array views, which change the
array type rather than removing the reference. -/
private theorem convRow_ref_ptr_false {ctx : ConvCtx} {e : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm} :
    ¬ ConvRow ctx (.ref e) (.ptr e) kind checks len := by
  intro h; cases h <;> simp_all

/-- An array value has no row directly to a slice: it must first decay to its
pointer type and cannot continue through a second conversion in one step. -/
private theorem convRow_array_slice_false {ctx : ConvCtx} {e : Ty} {l : CTm}
    {f : Ty} {kind : ConvKind} {checks : List CheckKind} {len : Option CTm} :
    ¬ ConvRow ctx (.array e l) (.slice f) kind checks len := by
  intro h; cases h <;> simp_all

/-- Rows starting at a reference: either an array reference view keeps the
array's static length and adds no checks, or the reference forms a trait
object with visibility/object-safety/uniqueness checks. -/
private theorem convRow_ref_source {ctx : ConvCtx} {e target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.ref e) target kind checks len) :
    (∃ e0 l, e = .array e0 l ∧
      ((target = .ptr e0 ∧ kind = .arrayView ∧ checks = [] ∧ len = some l) ∨
       (target = .slice e0 ∧ kind = .arrayView ∧ checks = [] ∧ len = some l))) ∨
    (∃ d args bs, target = .traitObj d args bs ∧ kind = .traitObject ∧
      checks = [.visibility, .objectSafety, .traitUnique] ∧ len = none ∧
      ctx.traitObjectOK e (.traitObj d args bs)) := by
  cases h with
  | @arrayRefPtr e0 l =>
      exact Or.inl ⟨e0, l, rfl, Or.inl ⟨rfl, rfl, rfl, rfl⟩⟩
  | @arrayRefSlice e0 l =>
      exact Or.inl ⟨e0, l, rfl, Or.inr ⟨rfl, rfl, rfl, rfl⟩⟩
  | @traitRef _ d args bs hok =>
      exact Or.inr ⟨d, args, bs, rfl, rfl, rfl, rfl, hok⟩

/-- Rows starting at a pointer: array-pointer views, fat slice, reference
formation and trait-object formation, with their respective checks and static
lengths.  No ordinary pointer-to-pointer row exists outside the array view. -/
private theorem convRow_ptr_source {ctx : ConvCtx} {e target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx (.ptr e) target kind checks len) :
    (∃ e0 l, e = .array e0 l ∧ target = .ptr e0 ∧ kind = .arrayView ∧
      checks = arrayViewChecks ctx.mode ∧ len = some l) ∨
    (∃ e0 l, e = .array e0 l ∧ target = .slice e0 ∧ kind = .arrayView ∧
      checks = arrayViewChecks ctx.mode ∧ len = some l) ∨
    (target = .slice e ∧ ctx.mode = .fat ∧ kind = .fatSlice ∧
      checks = [] ∧ len = none) ∨
    (target = .ref e ∧ kind = .refFormation ∧ checks = [.referenceSpan] ∧ len = none) ∨
    (∃ d args bs, target = .traitObj d args bs ∧ kind = .traitObject ∧
      checks = [.visibility, .objectSafety, .traitUnique] ∧ len = none ∧
      ctx.traitObjectOK e (.traitObj d args bs)) := by
  cases h with
  | @arrayPtrPtr e0 l =>
      exact Or.inl ⟨e0, l, rfl, rfl, rfl, rfl, rfl⟩
  | @arrayPtrSlice e0 l =>
      exact Or.inr (Or.inl ⟨e0, l, rfl, rfl, rfl, rfl, rfl⟩)
  | @fatSlice _ hfat =>
      exact Or.inr (Or.inr (Or.inl ⟨rfl, hfat, rfl, rfl, rfl⟩))
  | @ptrRef =>
      exact Or.inr (Or.inr (Or.inr (Or.inl ⟨rfl, rfl, rfl, rfl⟩)))
  | @traitPtr _ d args bs hok =>
      exact Or.inr (Or.inr (Or.inr (Or.inr ⟨d, args, bs, rfl, rfl, rfl, rfl, hok⟩)))

/-! ## Target construction: root authorization and origin propagation -/

/-- A concrete target tree keeps the root authorization `a` at every position
and the root origin `o`; child positions are tagged with projected steps from
`o` by `atConcrete`. -/
private theorem atConcrete_origin (ty : Ty) (a : Auth) (o : Origin) :
    (atConcrete ty a o).origin = o := by
  cases ty <;> rfl

private theorem atConcrete_auth (ty : Ty) (a : Auth) (o : Origin) :
    (atConcrete ty a o).auth = a := by
  cases ty <;> rfl

/-- A pattern target tree always carries the root origin `o`.  Its root
authorization is `baseAuth` except at a bare variable root, which inherits
`va v` only when `baseAuth` is already `allowed`; shape guidance (`guided`)
and strict equality therefore never manufacture conversion authority. -/
private theorem atPattern_origin (tyVal : VarId → Ty) (va : VarId → Auth)
    (baseAuth : Auth) (o : Origin) (ty : Ty) :
    (atPattern tyVal va baseAuth o ty).origin = o := by
  cases ty <;> rfl

private theorem atPattern_mvar (v : VarId) (tyVal : VarId → Ty)
    (va : VarId → Auth) (baseAuth : Auth) (o : Origin) :
    atPattern tyVal va baseAuth o (.mvar v) =
      .var v (tyVal v)
        (if baseAuth = .allowed then va v else baseAuth) o := rfl

private theorem atPattern_auth_mvar (v : VarId) (tyVal : VarId → Ty)
    (va : VarId → Auth) (baseAuth : Auth) (o : Origin) :
    (atPattern tyVal va baseAuth o (.mvar v)).auth =
      (if baseAuth = .allowed then va v else baseAuth) := rfl

private theorem atPattern_auth_of_not_mvar (tyVal : VarId → Ty)
    (va : VarId → Auth) (baseAuth : Auth) (o : Origin) {ty : Ty}
    (h : ∀ v, ty ≠ .mvar v) :
    (atPattern tyVal va baseAuth o ty).auth = baseAuth := by
  cases ty with
  | mvar v => exact absurd rfl (h v)
  | _ => rfl

/- Structural rank of target trees, target lists and binding lists.  It is
used only to state the simultaneous induction for matching functionality;
each constructor child is strictly smaller, and a cons list has a separate
step so that both its head and its tail are strictly smaller. -/
mutual
private def atyRank : ATy → Nat
  | .array e _ _ _ => atyRank e + 1
  | .slice e _ _ => atyRank e + 1
  | .ptr e _ _ => atyRank e + 1
  | .ref e _ _ => atyRank e + 1
  | .tuple es _ _ => atyListRank es + 1
  | .func ps r _ _ => atyListRank ps + atyRank r + 1
  | .nominal _ as cs _ _ => atyListRank as + cs.length + 1
  | .traitObj _ as bs _ _ => atyListRank as + atyBindingsRank bs + 1
  | .proj recv _ _ as _ _ => atyRank recv + atyListRank as + 1
  | _ => 0

private def atyListRank : List ATy → Nat
  | [] => 0
  | t :: ts => atyRank t + atyListRank ts + 1

private def atyBindingsRank : List (NameId × ATy) → Nat
  | [] => 0
  | (_, t) :: rest => atyRank t + atyBindingsRank rest + 1
end

/-- Functional statement for all four matching relations at target rank at
most `N`. -/
private def FunctionalUpTo (N : Nat) : Prop :=
  (∀ {E : Eval} {allowShape : Bool} {tgt : ATy} {src1 src2 : Ty}
      {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)},
    atyRank tgt ≤ N →
    MatchEq E allowShape tgt src1 eqs1 evs1 →
    MatchEq E allowShape tgt src2 eqs2 evs2 →
    src1 = src2 ∧ eqs1 = eqs2 ∧ evs1 = evs2) ∧
  (∀ {E : Eval} {allowShape : Bool} {ts : List ATy} {es1 es2 : List Ty}
      {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)},
    atyListRank ts ≤ N →
    MatchEqs E allowShape ts es1 eqs1 evs1 →
    MatchEqs E allowShape ts es2 eqs2 evs2 →
    es1 = es2 ∧ eqs1 = eqs2 ∧ evs1 = evs2) ∧
  (∀ {E : Eval} {allowShape : Bool} {bs : List (NameId × ATy)}
      {s1 s2 : List (NameId × Ty)} {eqs1 eqs2 : List Eqn}
      {evs1 evs2 : List (VarId × Auth)},
    atyBindingsRank bs ≤ N →
    MatchEqBindings E allowShape bs s1 eqs1 evs1 →
    MatchEqBindings E allowShape bs s2 eqs2 evs2 →
    s1 = s2 ∧ eqs1 = eqs2 ∧ evs1 = evs2) ∧
  (∀ {E : Eval} {allowShape : Bool} {cs : List CTm} {s1 s2 : List CTm}
      {eqs1 eqs2 : List Eqn},
    cs.length ≤ N →
    MatchEqCtms E allowShape cs s1 eqs1 →
    MatchEqCtms E allowShape cs s2 eqs2 →
    s1 = s2 ∧ eqs1 = eqs2)

private theorem functionalUpTo_succ (N : Nat)
    (ih : ∀ m : Nat, m < N → FunctionalUpTo m) : FunctionalUpTo N := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro E allowShape tgt src1 src2 eqs1 eqs2 evs1 evs2 hle h1 h2
    cases h1 with
    | base => cases h2; exact ⟨rfl, rfl, rfl⟩
    | rigid => cases h2; exact ⟨rfl, rfl, rfl⟩
    | self => cases h2; exact ⟨rfl, rfl, rfl⟩
    | fnItem => cases h2; exact ⟨rfl, rfl, rfl⟩
    | never => cases h2; exact ⟨rfl, rfl, rfl⟩
    | @varGuided _ _ _ _ hallow1 =>
        cases h2 with
        | @varGuided _ _ _ _ _ => exact ⟨rfl, rfl, rfl⟩
        | @varStrict _ _ _ _ hstrict2 =>
            exact absurd (hallow1.symm.trans hstrict2) (by decide)
    | @varStrict _ _ _ _ hstrict1 =>
        cases h2 with
        | @varGuided _ _ _ _ hallow2 =>
            exact absurd (hallow2.symm.trans hstrict1) (by decide)
        | @varStrict _ _ _ _ _ => exact ⟨rfl, rfl, rfl⟩
    | @array elem len a o e1 l1 qe1 _ hlen1 hsub1 =>
        cases h2 with
        | @array _ _ _ _ e2 l2 qe2 _ hlen2 hsub2 =>
            have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
            obtain ⟨he, hqe, hve⟩ :=
              (ih (atyRank elem) hlt).1 (Nat.le_refl _) hsub1 hsub2
            have hl : l1 = l2 := hlen1.symm.trans hlen2
            subst he; subst hl; subst hqe; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @slice elem a o e1 qe1 _ hsub1 =>
        cases h2 with
        | @slice _ _ _ e2 qe2 _ hsub2 =>
            have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
            obtain ⟨he, hqe, hve⟩ :=
              (ih (atyRank elem) hlt).1 (Nat.le_refl _) hsub1 hsub2
            subst he; subst hqe; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @ptr elem a o e1 qe1 _ hsub1 =>
        cases h2 with
        | @ptr _ _ _ e2 qe2 _ hsub2 =>
            have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
            obtain ⟨he, hqe, hve⟩ :=
              (ih (atyRank elem) hlt).1 (Nat.le_refl _) hsub1 hsub2
            subst he; subst hqe; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @ref elem a o e1 qe1 _ hsub1 =>
        cases h2 with
        | @ref _ _ _ e2 qe2 _ hsub2 =>
            have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
            obtain ⟨he, hqe, hve⟩ :=
              (ih (atyRank elem) hlt).1 (Nat.le_refl _) hsub1 hsub2
            subst he; subst hqe; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @tuple ts a o es1 qe1 _ hsub1 =>
        cases h2 with
        | @tuple _ _ _ es2 qe2 _ hsub2 =>
            have hlt : atyListRank ts < N := by simp [atyRank] at hle; omega
            obtain ⟨hes, hqe, hve⟩ :=
              (ih (atyListRank ts) hlt).2.1 (Nat.le_refl _) hsub1 hsub2
            subst hes; subst hqe; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @func ps r a o sp1 sr1 qa1 qb1 va1 vb1 hp1 hr1 =>
        cases h2 with
        | @func _ _ _ _ sp2 sr2 qa2 qb2 va2 vb2 hp2 hr2 =>
            have hltp : atyListRank ps < N := by simp [atyRank] at hle; omega
            have hltr : atyRank r < N := by simp [atyRank] at hle; omega
            obtain ⟨hsp, hqa, hva⟩ :=
              (ih (atyListRank ps) hltp).2.1 (Nat.le_refl _) hp1 hp2
            obtain ⟨hsr, hqb, hvb⟩ :=
              (ih (atyRank r) hltr).1 (Nat.le_refl _) hr1 hr2
            subst hsp; subst hsr; subst hqa; subst hqb; subst hva; subst hvb
            exact ⟨rfl, rfl, rfl⟩
    | @nominal d as cs a o as1 cs1 qe1 ceq1 ve1 ha1 hc1 =>
        cases h2 with
        | @nominal _ _ _ _ _ as2 cs2 qe2 ceq2 ve2 ha2 hc2 =>
            have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
            have hltc : cs.length < N := by simp [atyRank] at hle; omega
            obtain ⟨has, hqe, hve⟩ :=
              (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) ha1 ha2
            obtain ⟨hcs, hceq⟩ :=
              (ih cs.length hltc).2.2.2 (Nat.le_refl _) hc1 hc2
            subst has; subst hcs; subst hqe; subst hceq; subst hve
            exact ⟨rfl, rfl, rfl⟩
    | @traitObj d as bs a o as1 bs1 qa1 qb1 va1 vb1 ha1 hb1 =>
        cases h2 with
        | @traitObj _ _ _ _ _ as2 bs2 qa2 qb2 va2 vb2 ha2 hb2 =>
            have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
            have hltb : atyBindingsRank bs < N := by simp [atyRank] at hle; omega
            obtain ⟨has, hqa, hva⟩ :=
              (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) ha1 ha2
            obtain ⟨hbs, hqb, hvb⟩ :=
              (ih (atyBindingsRank bs) hltb).2.2.1 (Nat.le_refl _) hb1 hb2
            subst has; subst hbs; subst hqa; subst hqb; subst hva; subst hvb
            exact ⟨rfl, rfl, rfl⟩
    | @proj recv d item as a o recv1 as1 qa1 qb1 va1 vb1 hr1 ha1 =>
        cases h2 with
        | @proj _ _ _ _ _ _ recv2 as2 qa2 qb2 va2 vb2 hr2 ha2 =>
            have hltr : atyRank recv < N := by simp [atyRank] at hle; omega
            have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
            obtain ⟨hr, hqa, hva⟩ :=
              (ih (atyRank recv) hltr).1 (Nat.le_refl _) hr1 hr2
            obtain ⟨has, hqb, hvb⟩ :=
              (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) ha1 ha2
            subst hr; subst has; subst hqa; subst hqb; subst hva; subst hvb
            exact ⟨rfl, rfl, rfl⟩
  · intro E allowShape ts es1 es2 eqs1 eqs2 evs1 evs2 hle h1 h2
    cases h1 with
    | nil => cases h2; exact ⟨rfl, rfl, rfl⟩
    | @cons t ts s ss qe1 qe2 ve1 ve2 h1head h1rest =>
        cases h2 with
        | @cons _ _ _ _ _ _ _ _ h2head h2rest =>
            have hlth : atyRank t < N := by simp [atyListRank] at hle; omega
            have hltt : atyListRank ts < N := by simp [atyListRank] at hle; omega
            obtain ⟨hs, hqe, hve⟩ :=
              (ih (atyRank t) hlth).1 (Nat.le_refl _) h1head h2head
            obtain ⟨hss, hqes, hves⟩ :=
              (ih (atyListRank ts) hltt).2.1 (Nat.le_refl _) h1rest h2rest
            subst hs; subst hss; subst hqe; subst hqes; subst hve; subst hves
            exact ⟨rfl, rfl, rfl⟩
  · intro E allowShape bs s1 s2 eqs1 eqs2 evs1 evs2 hle h1 h2
    cases h1 with
    | nil => cases h2; exact ⟨rfl, rfl, rfl⟩
    | @cons n t rest s srest qe1 qe2 ve1 ve2 h1head h1rest =>
        cases h2 with
        | @cons _ _ _ _ _ _ _ _ _ h2head h2rest =>
            have hlth : atyRank t < N := by simp [atyBindingsRank] at hle; omega
            have hltt : atyBindingsRank rest < N := by simp [atyBindingsRank] at hle; omega
            obtain ⟨hs, hqe, hve⟩ :=
              (ih (atyRank t) hlth).1 (Nat.le_refl _) h1head h2head
            obtain ⟨hss, hqes, hves⟩ :=
              (ih (atyBindingsRank rest) hltt).2.2.1 (Nat.le_refl _) h1rest h2rest
            subst hs; subst hss; subst hqe; subst hqes; subst hve; subst hves
            exact ⟨rfl, rfl, rfl⟩
  · intro E allowShape cs s1 s2 eqs1 eqs2 hle h1 h2
    cases h1 with
    | nil => cases h2; exact ⟨rfl, rfl⟩
    | @cons t ts s ss qe hval1 hrest1 =>
        cases h2 with
        | @cons _ _ _ _ _ hval2 hrest2 =>
            have hltt : ts.length < N := by simp at hle; omega
            obtain ⟨hss, hqes⟩ :=
              (ih ts.length hltt).2.2.2 (Nat.le_refl _) hrest1 hrest2
            have hs : _ = _ := hval1.symm.trans hval2
            subst hs; subst hss; subst hqes
            exact ⟨rfl, rfl⟩

private theorem functionalUpTo_all (N : Nat) : FunctionalUpTo N :=
  Nat.strongRecOn N (fun N ih => functionalUpTo_succ N ih)

/-! ## Structural matching: functionality and ground-type consistency -/

/-- Structural matching is functional: for a fixed evaluation, shape flag and
target tree, both the matched ground source type and the recorded strict
equations and shape events are determined. -/
private theorem matchEq_functional {E : Eval} {allowShape : Bool}
    {tgt : ATy} {src1 src2 : Ty} {eqs1 eqs2 : List Eqn}
    {evs1 evs2 : List (VarId × Auth)}
    (h1 : MatchEq E allowShape tgt src1 eqs1 evs1)
    (h2 : MatchEq E allowShape tgt src2 eqs2 evs2) :
    src1 = src2 ∧ eqs1 = eqs2 ∧ evs1 = evs2 :=
  (functionalUpTo_all (atyRank tgt)).1 (Nat.le_refl _) h1 h2

private theorem matchEqs_functional {E : Eval} {allowShape : Bool}
    {ts : List ATy} {es1 es2 : List Ty} {eqs1 eqs2 : List Eqn}
    {evs1 evs2 : List (VarId × Auth)}
    (h1 : MatchEqs E allowShape ts es1 eqs1 evs1)
    (h2 : MatchEqs E allowShape ts es2 eqs2 evs2) :
    es1 = es2 ∧ eqs1 = eqs2 ∧ evs1 = evs2 :=
  (functionalUpTo_all (atyListRank ts)).2.1 (Nat.le_refl _) h1 h2

private theorem matchEqBindings_functional {E : Eval} {allowShape : Bool}
    {bs : List (NameId × ATy)} {s1 s2 : List (NameId × Ty)}
    {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)}
    (h1 : MatchEqBindings E allowShape bs s1 eqs1 evs1)
    (h2 : MatchEqBindings E allowShape bs s2 eqs2 evs2) :
    s1 = s2 ∧ eqs1 = eqs2 ∧ evs1 = evs2 :=
  (functionalUpTo_all (atyBindingsRank bs)).2.2.1 (Nat.le_refl _) h1 h2

private theorem matchEqCtms_functional {E : Eval} {allowShape : Bool}
    {cs : List CTm} {s1 s2 : List CTm} {eqs1 eqs2 : List Eqn}
    (h1 : MatchEqCtms E allowShape cs s1 eqs1)
    (h2 : MatchEqCtms E allowShape cs s2 eqs2) :
    s1 = s2 ∧ eqs1 = eqs2 :=
  (functionalUpTo_all cs.length).2.2.2 (Nat.le_refl cs.length) h1 h2

/-- Matching a bare variable target fixes the matched source to the target's
recorded ground type and emits either guided shape evidence (`allowShape`) or
strict-only equations. -/
private theorem matchEq_var_imp {E : Eval} {allowShape : Bool}
    {v : VarId} {ty : Ty} {a : Auth} {o : Origin}
    {src : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    (h : MatchEq E allowShape (.var v ty a o) src eqs evs) :
    src = ty ∧ eqs = [.ty (.mvar v) ty] ∧
      ((allowShape = true ∧ evs = [(v, .guided)]) ∨
       (allowShape = false ∧ evs = [])) := by
  cases h with
  | varGuided hallow => exact ⟨rfl, rfl, Or.inl ⟨hallow, rfl⟩⟩
  | varStrict hstrict => exact ⟨rfl, rfl, Or.inr ⟨hstrict, rfl⟩⟩

private theorem applyCtm_of_noVar {E : Eval} : ∀ {c : CTm}, CTm.noVar c → E.applyCtm c = c
  | .lit _, _ => rfl
  | .var _, h => absurd h (by simp [CTm.noVar])
  | .param _ _, _ => rfl

private theorem applyCtms_of_noVar {E : Eval} : ∀ {cs : List CTm},
    CTmList.noVar cs → E.applyCtms cs = cs
  | [], _ => rfl
  | c :: cs, h => by
      obtain ⟨hc, hcs⟩ := h
      simp [Eval.applyCtms, applyCtm_of_noVar hc, applyCtms_of_noVar hcs]

/-- Ground-type consistency for all four matching relations at target rank at
most `N`. -/
private def GroundUpTo (N : Nat) : Prop :=
  (∀ {E : Eval} {allowShape : Bool} {tgt : ATy} {src : Ty}
      {eqs : List Eqn} {evs : List (VarId × Auth)},
    atyRank tgt ≤ N → ATy.CtmClosed tgt →
    MatchEq E allowShape tgt src eqs evs → ATy.groundTy tgt = src) ∧
  (∀ {E : Eval} {allowShape : Bool} {ts : List ATy} {es : List Ty}
      {eqs : List Eqn} {evs : List (VarId × Auth)},
    atyListRank ts ≤ N → ATyList.CtmClosed ts →
    MatchEqs E allowShape ts es eqs evs → ATyList.groundTy ts = es) ∧
  (∀ {E : Eval} {allowShape : Bool} {bs : List (NameId × ATy)}
      {s : List (NameId × Ty)} {eqs : List Eqn} {evs : List (VarId × Auth)},
    atyBindingsRank bs ≤ N → ATyBindings.CtmClosed bs →
    MatchEqBindings E allowShape bs s eqs evs → ATyBindings.groundTy bs = s) ∧
  (∀ {E : Eval} {allowShape : Bool} {cs : List CTm} {cs' : List CTm}
      {eqs : List Eqn},
    cs.length ≤ N → CTmList.noVar cs →
    MatchEqCtms E allowShape cs cs' eqs → E.applyCtms cs = cs')

private theorem groundUpTo_step (N : Nat)
    (ih : ∀ m : Nat, m < N → GroundUpTo m) : GroundUpTo N := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro E allowShape tgt src eqs evs hle hclosed h
    cases h with
    | base => rfl
    | rigid => rfl
    | self => rfl
    | fnItem => rfl
    | never => rfl
    | @varGuided _ _ _ _ _ => rfl
    | @varStrict _ _ _ _ _ => rfl
    | @array elem len a o e l qe ve hlen hsub =>
        have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
        have hcl := hclosed
        simp [ATy.CtmClosed] at hcl
        obtain ⟨hce, hclen⟩ := hcl
        have hl : l = len := by rw [← hlen, applyCtm_of_noVar hclen]
        have he : ATy.groundTy elem = e :=
          (ih (atyRank elem) hlt).1 (Nat.le_refl _) hce hsub
        simp [ATy.groundTy, he, hl]
    | @slice elem a o e qe ve hsub =>
        have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
        have hcl : ATy.CtmClosed elem := hclosed
        exact congrArg Ty.slice ((ih (atyRank elem) hlt).1 (Nat.le_refl _) hcl hsub)
    | @ptr elem a o e qe ve hsub =>
        have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
        have hcl : ATy.CtmClosed elem := hclosed
        exact congrArg Ty.ptr ((ih (atyRank elem) hlt).1 (Nat.le_refl _) hcl hsub)
    | @ref elem a o e qe ve hsub =>
        have hlt : atyRank elem < N := by simp [atyRank] at hle; omega
        have hcl : ATy.CtmClosed elem := hclosed
        exact congrArg Ty.ref ((ih (atyRank elem) hlt).1 (Nat.le_refl _) hcl hsub)
    | @tuple ts a o es qe ve hsub =>
        have hlt : atyListRank ts < N := by simp [atyRank] at hle; omega
        have hcl : ATyList.CtmClosed ts := hclosed
        exact congrArg Ty.tuple ((ih (atyListRank ts) hlt).2.1 (Nat.le_refl _) hcl hsub)
    | @func ps r a o sp sr qa qb va vb hp hr =>
        have hltp : atyListRank ps < N := by simp [atyRank] at hle; omega
        have hltr : atyRank r < N := by simp [atyRank] at hle; omega
        have hcl := hclosed
        simp [ATy.CtmClosed] at hcl
        obtain ⟨hclp, hclr⟩ := hcl
        have hp' : ATyList.groundTy ps = sp :=
          (ih (atyListRank ps) hltp).2.1 (Nat.le_refl _) hclp hp
        have hr' : ATy.groundTy r = sr :=
          (ih (atyRank r) hltr).1 (Nat.le_refl _) hclr hr
        simp [ATy.groundTy, hp', hr']
    | @nominal d as cs a o as' cs' qe ceq ve ha hc =>
        have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
        have hltc : cs.length < N := by simp [atyRank] at hle; omega
        have hcl := hclosed
        simp [ATy.CtmClosed] at hcl
        obtain ⟨hcla, hclc⟩ := hcl
        have ha' : ATyList.groundTy as = as' :=
          (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) hcla ha
        have hc' : E.applyCtms cs = cs' :=
          (ih cs.length hltc).2.2.2 (Nat.le_refl _) hclc hc
        have hraw : E.applyCtms cs = cs := applyCtms_of_noVar hclc
        have hcs : cs' = cs := hc'.symm.trans hraw
        simp [ATy.groundTy, ha', hcs]
    | @traitObj d as bs a o as' bs' qa qb va vb ha hb =>
        have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
        have hltb : atyBindingsRank bs < N := by simp [atyRank] at hle; omega
        have hcl := hclosed
        simp [ATy.CtmClosed] at hcl
        obtain ⟨hcla, hclb⟩ := hcl
        have ha' : ATyList.groundTy as = as' :=
          (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) hcla ha
        have hb' : ATyBindings.groundTy bs = bs' :=
          (ih (atyBindingsRank bs) hltb).2.2.1 (Nat.le_refl _) hclb hb
        simp [ATy.groundTy, ha', hb']
    | @proj recv d item as a o recv' as' qa qb va vb hr ha =>
        have hltr : atyRank recv < N := by simp [atyRank] at hle; omega
        have hlta : atyListRank as < N := by simp [atyRank] at hle; omega
        have hcl := hclosed
        simp [ATy.CtmClosed] at hcl
        obtain ⟨hclr, hcla⟩ := hcl
        have hr' : ATy.groundTy recv = recv' :=
          (ih (atyRank recv) hltr).1 (Nat.le_refl _) hclr hr
        have ha' : ATyList.groundTy as = as' :=
          (ih (atyListRank as) hlta).2.1 (Nat.le_refl _) hcla ha
        simp [ATy.groundTy, hr', ha']
  · intro E allowShape ts es eqs evs hle hclosed h
    cases h with
    | nil => rfl
    | @cons t ts s ss qe _ _ _ hhead hrest =>
        have hlth : atyRank t < N := by simp [atyListRank] at hle; omega
        have hltt : atyListRank ts < N := by simp [atyListRank] at hle; omega
        have hcl := hclosed
        simp [ATyList.CtmClosed] at hcl
        obtain ⟨hclt, hclts⟩ := hcl
        have ht' : ATy.groundTy t = s :=
          (ih (atyRank t) hlth).1 (Nat.le_refl _) hclt hhead
        have hts' : ATyList.groundTy ts = ss :=
          (ih (atyListRank ts) hltt).2.1 (Nat.le_refl _) hclts hrest
        simp [ATyList.groundTy, ht', hts']
  · intro E allowShape bs s eqs evs hle hclosed h
    cases h with
    | nil => rfl
    | @cons n t rest s' srest qe _ _ _ hhead hrest =>
        have hlth : atyRank t < N := by simp [atyBindingsRank] at hle; omega
        have hltt : atyBindingsRank rest < N := by simp [atyBindingsRank] at hle; omega
        have hcl := hclosed
        simp [ATyBindings.CtmClosed] at hcl
        obtain ⟨hclt, hclrest⟩ := hcl
        have ht' : ATy.groundTy t = s' :=
          (ih (atyRank t) hlth).1 (Nat.le_refl _) hclt hhead
        have hrest' : ATyBindings.groundTy rest = srest :=
          (ih (atyBindingsRank rest) hltt).2.2.1 (Nat.le_refl _) hclrest hrest
        simp [ATyBindings.groundTy, ht', hrest']
  · intro E allowShape cs cs' eqs hle hclosed h
    cases h with
    | nil => rfl
    | @cons t ts s ss qe hval hrest =>
        have hltt : ts.length < N := by simp at hle; omega
        have hcl := hclosed
        simp [CTmList.noVar] at hcl
        obtain ⟨hclt, hclts⟩ := hcl
        have ht' : E.applyCtm t = s := hval
        have hrest' : E.applyCtms ts = ss :=
          (ih ts.length hltt).2.2.2 (Nat.le_refl _) hclts hrest
        simp [Eval.applyCtms, ht', hrest']

private theorem groundUpTo_all (N : Nat) : GroundUpTo N :=
  Nat.strongRecOn N (fun N ih => groundUpTo_step N ih)

/-- A closed target matches a source exactly when its raw ground type is that
source. -/
private theorem matchEq_groundTy_of_ctmClosed {E : Eval} {allowShape : Bool}
    {tgt : ATy} {src : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    (hclosed : ATy.CtmClosed tgt) (h : MatchEq E allowShape tgt src eqs evs) :
    ATy.groundTy tgt = src :=
  (groundUpTo_all (atyRank tgt)).1 (Nat.le_refl _) hclosed h

private theorem matchEqs_groundTy_of_ctmClosed {E : Eval} {allowShape : Bool}
    {ts : List ATy} {es : List Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)}
    (hclosed : ATyList.CtmClosed ts) (h : MatchEqs E allowShape ts es eqs evs) :
    ATyList.groundTy ts = es :=
  (groundUpTo_all (atyListRank ts)).2.1 (Nat.le_refl _) hclosed h

private theorem matchEqBindings_groundTy_of_ctmClosed {E : Eval} {allowShape : Bool}
    {bs : List (NameId × ATy)} {s : List (NameId × Ty)} {eqs : List Eqn}
    {evs : List (VarId × Auth)}
    (hclosed : ATyBindings.CtmClosed bs)
    (h : MatchEqBindings E allowShape bs s eqs evs) :
    ATyBindings.groundTy bs = s :=
  (groundUpTo_all (atyBindingsRank bs)).2.2.1 (Nat.le_refl _) hclosed h

private theorem matchEqCtms_applyCtms_of_noVar {E : Eval} {allowShape : Bool}
    {cs cs' : List CTm} {eqs : List Eqn}
    (hclosed : CTmList.noVar cs) (h : MatchEqCtms E allowShape cs cs' eqs) :
    E.applyCtms cs = cs' :=
  (groundUpTo_all cs.length).2.2.2 (Nat.le_refl _) hclosed h

/-! ## Contextual dereference and ordinary paths -/

/-- A contextual dereference step has at most one target for a fixed source:
pointer and reference steps are built in and disjoint, and a trait step uses
the functional `Deref.Target` subjudgment. -/
private theorem derefStep_target_unique {ctx : ConvCtx} {s t1 t2 : Ty}
    (h1 : DerefStep ctx s t1) (h2 : DerefStep ctx s t2) : t1 = t2 := by
  cases h1 with
  | ptr e =>
      cases h2 with
      | ptr e2 => rfl
      | trait h hptr href => exact absurd rfl (hptr _)
  | ref e =>
      cases h2 with
      | ref e2 => rfl
      | trait h hptr href => exact absurd rfl (href _)
  | trait h1 hptr href =>
      cases h2 with
      | ptr e => exact absurd rfl (hptr _)
      | ref e => exact absurd rfl (href _)
      | trait h2 _ _ => exact ctx.derefUnique h1 h2

private theorem derefReach_nil_impossible {ctx : ConvCtx} {t : Ty}
    (h : DerefReach ctx [] t) : False := by
  cases h

/-- A reach from a single-element list is exactly one dereference step whose
source and target differ. -/
private theorem derefReach_singleton {ctx : ConvCtx} {s t : Ty}
    (h : DerefReach ctx [s] t) : DerefStep ctx s t ∧ s ≠ t := by
  cases h with
  | one hstep hne => exact ⟨hstep, hne⟩

private theorem derefReach_one_of_step {ctx : ConvCtx} {s t : Ty}
    (hstep : DerefStep ctx s t) (hne : s ≠ t) : DerefReach ctx [s] t :=
  DerefReach.one hstep hne

private theorem derefReach_one_iff {ctx : ConvCtx} {s t : Ty} :
    DerefReach ctx [s] t ↔ DerefStep ctx s t ∧ s ≠ t :=
  ⟨derefReach_singleton, fun h => derefReach_one_of_step h.1 h.2⟩

/-- The target of a cycle-free dereference path is not one of its visited
types. -/
private theorem derefReach_target_not_mem {ctx : ConvCtx} {l : List Ty} {t : Ty}
    (h : DerefReach ctx l t) : t ∉ l := by
  cases h with
  | one hstep hne =>
      intro hmem
      simp only [List.mem_singleton] at hmem
      exact hne hmem.symm
  | more hstep hne hnot hnotT hrest => exact hnotT

/-- A nonempty dereference path starts at a type different from its target. -/
private theorem derefReach_head_ne_target {ctx : ConvCtx} {s : Ty} {rest : List Ty}
    {t : Ty} (h : DerefReach ctx (s :: rest) t) : s ≠ t := by
  cases h with
  | one hstep hne => exact hne
  | more hstep hne hnot hnotT hrest =>
      intro hst
      exact hnotT (by simp [hst])

/-- A nonempty dereference path starts with a genuine, non-self dereference
step. -/
private theorem derefReach_cons_step {ctx : ConvCtx} {s : Ty} {rest : List Ty}
    {t : Ty} (h : DerefReach ctx (s :: rest) t) :
    ∃ u, DerefStep ctx s u ∧ s ≠ u := by
  cases h with
  | one hstep hne => exact ⟨t, hstep, hne⟩
  | more hstep hne hnot hnotT hrest => exact ⟨_, hstep, hne⟩

/-- Inversion of a multi-step path: its first step, all cycle-free side
conditions and the remaining suffix. -/
private theorem derefReach_cons_more_inv {ctx : ConvCtx} {s u : Ty}
    {rest : List Ty} {t : Ty} (h : DerefReach ctx (s :: u :: rest) t) :
    DerefStep ctx s u ∧ s ≠ u ∧ s ∉ u :: rest ∧ t ∉ s :: u :: rest ∧
      DerefReach ctx (u :: rest) t := by
  cases h with
  | more hstep hne hnot hnotT hrest => exact ⟨hstep, hne, hnot, hnotT, hrest⟩

/-- Endpoint uniqueness for a fixed visited list: a cycle-free path from the
same list has one final target.  Endpoint uniqueness across different path
lengths does not hold; delivery uniqueness instead uses `MatchEq`. -/
private theorem derefReach_target_functional {ctx : ConvCtx} :
    ∀ {l : List Ty} {t1 t2 : Ty},
      DerefReach ctx l t1 → DerefReach ctx l t2 → t1 = t2 := by
  intro l
  induction l with
  | nil =>
      intro t1 t2 h1 h2
      cases h1
  | cons s rest ih =>
      intro t1 t2 h1 h2
      cases rest with
      | nil =>
          cases h1 with
          | one hs1 hne1 =>
              cases h2 with
              | one hs2 hne2 => exact derefStep_target_unique hs1 hs2
      | cons u rest' =>
          cases h1 with
          | more hs1 hne1 hnot1 hnotT1 hrest1 =>
              cases h2 with
              | more hs2 hne2 hnot2 hnotT2 hrest2 =>
                  exact ih hrest1 hrest2

private theorem derefReach_ne_nil {ctx : ConvCtx} {l : List Ty} {t : Ty}
    (h : DerefReach ctx l t) : l ≠ [] := by
  intro hl
  subst hl
  exact derefReach_nil_impossible h

/-- The target of a dereference path never occurs among its later visited
nodes. -/
private theorem derefReach_target_not_mem_tail {ctx : ConvCtx} {l : List Ty} {t : Ty}
    (h : DerefReach ctx l t) : t ∉ l.drop 1 := by
  induction h with
  | one hstep hne => simp
  | more hstep hne hnot hnotT hrest ih =>
      intro hmem
      exact hnotT (List.mem_cons_of_mem _ hmem)

/-- A dereference path visits pairwise distinct types (no cycle among or at
the end of its nodes). -/
private theorem derefReach_nodup {ctx : ConvCtx} {l : List Ty} {t : Ty}
    (h : DerefReach ctx l t) : l.Nodup := by
  induction h with
  | one hstep hne => simp
  | more hstep hne hnot hnotT hrest ih =>
      simpa using And.intro hnot ih

private theorem directOrIdentity_refl (ctx : ConvCtx) (t : Ty) :
    DirectOrIdentity ctx t t := Or.inl rfl

private theorem directOrIdentity_of_row {ctx : ConvCtx} {s t : Ty}
    {k : ConvKind} {c : List CheckKind} {l : Option CTm}
    (h : ConvRow ctx s t k c l) : DirectOrIdentity ctx s t :=
  Or.inr ⟨k, c, l, h⟩

private theorem directOrIdentity_cases {ctx : ConvCtx} {s t : Ty}
    (h : DirectOrIdentity ctx s t) :
    s = t ∨ ∃ k c l, ConvRow ctx s t k c l := h

/-! ## Value delivery: authorization and source facts -/

private theorem deliverValue_conversion_allowed {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    tgt.auth = .allowed := by
  cases h with
  | row _ hauth _ _ => exact hauth
  | deref _ hauth _ _ _ _ => exact hauth

private theorem deliverValue_auth_ne_allowed_no_conversion {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hne : tgt.auth ≠ .allowed)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False :=
  hne (deliverValue_conversion_allowed h)

private theorem strict_target_no_conversion {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hstrict : tgt.auth = .strict)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False := by
  have ha := deliverValue_conversion_allowed h
  rw [hstrict] at ha
  cases ha

private theorem guided_target_no_conversion {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hguided : tgt.auth = .guided)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False := by
  have ha := deliverValue_conversion_allowed h
  rw [hguided] at ha
  cases ha

private theorem deliverValue_conversion_source_normal {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    source ≠ .never := by
  cases h with
  | row hne _ _ _ => exact hne
  | deref hne _ _ _ _ _ => exact hne

private theorem deliverValue_never_source {ctx : ConvCtx} {E : Eval}
    {tgt : ATy} {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    {conv : Option ConvInfo}
    (h : DeliverValue ctx E .never tgt delivered eqs evs conv) :
    delivered = .never ∧ eqs = [] ∧ evs = [] ∧ conv = none := by
  cases h with
  | never => exact ⟨rfl, rfl, rfl, rfl⟩
  | eqVar _ hne => exact absurd rfl hne
  | eqShape hne _ _ => exact absurd rfl hne
  | row hne _ _ _ => exact absurd rfl hne
  | deref hne _ _ _ _ _ => exact absurd rfl hne

private theorem deliverValue_never_any_target (ctx : ConvCtx) (E : Eval) (tgt : ATy) :
    DeliverValue ctx E .never tgt .never [] [] none :=
  DeliverValue.never

private theorem deliverValue_never_no_conversion {ctx : ConvCtx} {E : Eval}
    {tgt : ATy} {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    {conv : Option ConvInfo}
    (h : DeliverValue ctx E .never tgt delivered eqs evs conv) : conv = none :=
  (deliverValue_never_source h).2.2.2

private theorem deliverValue_conversion_target {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    ci.target = delivered := by
  cases h <;> rfl

private theorem deliverValue_conversion_origin {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    ci.origin = tgt.origin := by
  cases h <;> rfl

private theorem deliverValue_conversion_row_or_deref {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    (∃ k c l, ConvRow ctx source ci.target k c l ∧ ci.kind = k ∧
      ci.checks = c ∧ ci.staticLength = l) ∨
    (ci.kind = .deref ∧ ci.checks = [.derefPath] ∧ ci.staticLength = none) := by
  cases h with
  | @row _ _ _ trow kind checks len _ _ hne hauth hrow hm =>
      exact Or.inl ⟨kind, checks, len, hrow, rfl, rfl, rfl⟩
  | deref hne hauth _hclosed hno hpath hm =>
      exact Or.inr ⟨rfl, rfl, rfl⟩

private theorem deliverValue_conversion_not_identity {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    ci.kind ≠ .identity := by
  rcases deliverValue_conversion_row_or_deref h with
    ⟨k, c, l, hrow, hk, _, _⟩ | ⟨hk, _, _⟩
  · rw [hk]
    rcases convRow_kind_cases hrow with rfl | rfl | rfl | rfl | rfl | rfl <;> decide
  · rw [hk]; decide

private theorem deliverValue_conv_none_delivered {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {conv : Option ConvInfo}
    (hconv : conv = none)
    (h : DeliverValue ctx E source tgt delivered eqs evs conv) :
    delivered = source := by
  cases h with
  | never => rfl
  | eqVar _ _ => rfl
  | eqShape _ _ _ => rfl
  | row _ _ _ _ => exact absurd hconv (by simp)
  | deref _ _ _ _ _ _ => exact absurd hconv (by simp)

private theorem deliverValue_checks_sound {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    (ci.kind = .arrayView →
        (ci.checks = arrayViewChecks ctx.mode ∨ ci.checks = [])) ∧
      (ci.kind = .decay → ci.checks = [] ∧ ci.staticLength = none) ∧
      (ci.kind = .fatSlice → ctx.mode = .fat ∧ ci.checks = [] ∧ ci.staticLength = none) ∧
      (ci.kind = .refFormation → ci.checks = [.referenceSpan] ∧ ci.staticLength = none) ∧
      (ci.kind = .traitObject →
        ci.checks = [.visibility, .objectSafety, .traitUnique] ∧ ci.staticLength = none) ∧
      (ci.kind = .fnPointer → ci.checks = [.functionSignature] ∧ ci.staticLength = none) ∧
      (ci.kind = .deref → ci.checks = [.derefPath] ∧ ci.staticLength = none) := by
  rcases deliverValue_conversion_row_or_deref h with
    ⟨k, c, l, hrow, hk, hc, hl⟩ | ⟨hk, hc, hl⟩
  · have hcs := convRow_checks_sound hrow
    rw [hk, hc, hl]
    refine ⟨hcs.1, hcs.2.1, hcs.2.2.1, hcs.2.2.2.1, hcs.2.2.2.2.1, hcs.2.2.2.2.2, ?_⟩
    intro hderef
    rcases convRow_kind_cases hrow with rfl | rfl | rfl | rfl | rfl | rfl <;> cases hderef
  · refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> intro hk'
    · rw [hk] at hk'; cases hk'
    · rw [hk] at hk'; cases hk'
    · rw [hk] at hk'; cases hk'
    · rw [hk] at hk'; cases hk'
    · rw [hk] at hk'; cases hk'
    · rw [hk] at hk'; cases hk'
    · exact ⟨hc, hl⟩

/-- A contextual-dereference conversion delivers through a cycle-free path
starting at `source`, and therefore delivers a type different from `source`. -/
private theorem deliverValue_conversion_deref_path {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hkind : ci.kind = .deref)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    (∃ rest : List Ty, DerefReach ctx (source :: rest) delivered) ∧
      source ≠ delivered := by
  cases h with
  | row hne hauth hrow hm =>
      rcases convRow_kind_cases hrow with hk' | hk' | hk' | hk' | hk' | hk'
      all_goals (simp only at hkind; rw [hk'] at hkind; cases hkind)
  | deref hne hauth _hclosed hno hpath hm =>
      obtain ⟨rest, hreach⟩ := hpath
      exact ⟨⟨rest, hreach⟩, derefReach_head_ne_target hreach⟩

/-- A contextual-dereference delivery begins with a direct non-self
dereference step from `source`. -/
private theorem deliverValue_conversion_deref_first_step {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hkind : ci.kind = .deref)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    ∃ u, DerefStep ctx source u ∧ source ≠ u := by
  obtain ⟨⟨rest, hreach⟩, _⟩ := deliverValue_conversion_deref_path hkind h
  exact derefReach_cons_step hreach

private theorem deliverValue_conversion_deref_delivered_ne_source {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hkind : ci.kind = .deref)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    delivered ≠ source := by
  have hp := deliverValue_conversion_deref_path hkind h
  exact hp.2.symm

/-- Contextual dereference is selected only when no ordinary path (identity or
a direct table row) reaches the target's ground type. -/
private theorem deliverValue_deref_blocked_by_directOrIdentity
    {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy} {delivered : Ty}
    {eqs : List Eqn} {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hno : DirectOrIdentity ctx source tgt.groundTy)
    (hkind : ci.kind = .deref)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False := by
  cases h with
  | row hne hauth hrow hm =>
      rcases convRow_kind_cases hrow with hk | hk | hk | hk | hk | hk <;>
        (simp only at hkind; rw [hk] at hkind; cases hkind)
  | deref hne hauth _hclosed hno' hpath hm => exact hno' hno

/-- When the target's ground type is reached by a table row, contextual
dereference cannot also deliver that target. -/
private theorem deliverValue_deref_blocked_of_row {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (hrow : ConvRow ctx source tgt.groundTy kind checks len)
    (hkind : ci.kind = .deref)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False :=
  deliverValue_deref_blocked_by_directOrIdentity
    (directOrIdentity_of_row hrow) hkind h

private theorem deliverValue_conversion_staticLength_cases {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    (ci.kind = .arrayView ∧ ∃ l : CTm, ci.staticLength = some l) ∨
      (ci.kind ≠ .arrayView ∧ ci.staticLength = none) := by
  rcases deliverValue_conversion_row_or_deref h with
    ⟨k, c, l, hrow, hk, hc, hl⟩ | ⟨hk, hc, hl⟩
  · have hcases := convRow_staticLength_cases hrow
    rw [hk, hl]
    exact hcases
  · exact Or.inr ⟨by rw [hk]; decide, hl⟩

/-- Under the no-self-row condition every delivery conversion changes the
delivered type: a row to the source type would be a self row, and a contextual
dereference path is cycle-free and therefore cannot return to its start. -/
private theorem deliverValue_conversion_target_ne_source_of_noSelf
    {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy} {delivered : Ty}
    {eqs : List Eqn} {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hnoSelf : ∀ {s : Ty} {k : ConvKind} {c : List CheckKind} {l : Option CTm},
      ¬ ConvRow ctx s s k c l)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    delivered ≠ source := by
  rcases deliverValue_conversion_row_or_deref h with
    ⟨k, c, l, hrow, hk, hc, hl⟩ | ⟨hk, hc, hl⟩
  · intro hds
    have htarget : ci.target = source := by
      rw [deliverValue_conversion_target h, hds]
    rw [htarget] at hrow
    exact hnoSelf hrow
  · have hp := deliverValue_conversion_deref_path hk h
    exact fun hds => hp.2 hds.symm

/-- Under the no-self-row condition an identity result (`delivered = source`)
carries no conversion at all. -/
private theorem deliverValue_identity_no_conversion_of_noSelf
    {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy} {delivered : Ty}
    {eqs : List Eqn} {evs : List (VarId × Auth)} {conv : Option ConvInfo}
    (hnoSelf : ∀ {s : Ty} {k : ConvKind} {c : List CheckKind} {l : Option CTm},
      ¬ ConvRow ctx s s k c l)
    (hdel : delivered = source)
    (h : DeliverValue ctx E source tgt delivered eqs evs conv) : conv = none := by
  cases conv with
  | none => rfl
  | some ci =>
      exact absurd hdel (deliverValue_conversion_target_ne_source_of_noSelf hnoSelf h)

/-! ## Value delivery: uniqueness -/

private theorem deliverValue_noConv_unique {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy}
    {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
    (h1 : DeliverValue ctx E source tgt d1 e1 v1 none)
    (h2 : DeliverValue ctx E source tgt d2 e2 v2 none) :
    d1 = d2 ∧ e1 = e2 ∧ v1 = v2 := by
  cases h1 with
  | never =>
      obtain ⟨hd2, he2, hv2, _⟩ := deliverValue_never_source h2
      exact ⟨hd2.symm, he2.symm, hv2.symm⟩
  | eqVar hty hne =>
      cases h2 with
      | never => exact absurd rfl hne
      | eqVar hty2 hne2 => exact ⟨rfl, rfl, rfl⟩
      | eqShape hne2 hnotvar hm => exact absurd trivial hnotvar
  | eqShape hne hnotvar hm =>
      cases h2 with
      | never => exact absurd rfl hne
      | eqVar hty hne2 => exact absurd trivial hnotvar
      | eqShape hne2 hnotvar2 hm2 =>
          obtain ⟨hs, hqe, hve⟩ := matchEq_functional hm hm2
          exact ⟨rfl, hqe, hve⟩

private theorem deliverValue_conv_none_vs_some_false {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy}
    {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
    {ci : ConvInfo}
    (h1 : DeliverValue ctx E source tgt d1 e1 v1 none)
    (h2 : DeliverValue ctx E source tgt d2 e2 v2 (some ci)) : False := by
  cases h1 with
  | never =>
      cases h2 with
      | row hne _ _ _ => exact absurd rfl hne
      | deref hne _ _ _ _ _ => exact absurd rfl hne
  | eqVar hty hne =>
      cases h2 with
      | row hne2 hauth hrow hm =>
          have ht : _ = _ := (matchEq_var_imp hm).1
          rw [ht, hty] at hrow
          exact convRow_no_self_of_fnSignature ctx.fnSigNoSelf hrow
      | deref hne2 hauth hclosed hno hpath hm =>
          obtain ⟨rest, hreach⟩ := hpath
          have ht : d2 = _ := (matchEq_var_imp hm).1
          exact (derefReach_head_ne_target hreach) (ht.trans hty).symm
  | eqShape hne hnotvar hm1 =>
      cases h2 with
      | row hne2 hauth hrow hm2 =>
          have hm1' : MatchEq E true tgt source e1 v1 := by
            simpa [hauth] using hm1
          obtain ⟨hd, _, _⟩ := matchEq_functional hm1' hm2
          rw [← hd] at hrow
          exact convRow_no_self_of_fnSignature ctx.fnSigNoSelf hrow
      | deref hne2 hauth hclosed hno hpath hm2 =>
          have hm1' : MatchEq E true tgt source e1 v1 := by
            simpa [hauth] using hm1
          have hg := matchEq_groundTy_of_ctmClosed hclosed hm1'
          rw [hg] at hno
          exact hno (Or.inl rfl)

private theorem deliverValue_conversion_unique {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy}
    {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
    {ci1 ci2 : ConvInfo}
    (h1 : DeliverValue ctx E source tgt d1 e1 v1 (some ci1))
    (h2 : DeliverValue ctx E source tgt d2 e2 v2 (some ci2)) :
    d1 = d2 ∧ e1 = e2 ∧ v1 = v2 ∧ ci1 = ci2 := by
  cases h1 with
  | @row _ _ _ _ k1 ch1 l1 _ _ hne1 hauth1 hrow1 hm1 =>
      cases h2 with
      | @row _ _ _ _ k2 ch2 l2 _ _ hne2 hauth2 hrow2 hm2 =>
          obtain ⟨hd, he, hv⟩ := matchEq_functional hm1 hm2
          subst hd; subst he; subst hv
          obtain ⟨hk, hc, hl⟩ := convRow_unique hrow1 hrow2
          subst hk; subst hc; subst hl
          exact ⟨rfl, rfl, rfl, rfl⟩
      | deref hne2 hauth2 hclosed2 hno2 hpath2 hm2 =>
          have hdi := directOrIdentity_of_row hrow1
          have hg := matchEq_groundTy_of_ctmClosed hclosed2 hm1
          rw [hg] at hno2
          exact (hno2 hdi).elim
  | deref hne1 hauth1 hclosed1 hno1 hpath1 hm1 =>
      cases h2 with
      | @row _ _ _ _ k2 ch2 l2 _ _ hne2 hauth2 hrow2 hm2 =>
          have hdi := directOrIdentity_of_row hrow2
          have hg := matchEq_groundTy_of_ctmClosed hclosed1 hm2
          rw [hg] at hno1
          exact (hno1 hdi).elim
      | deref hne2 hauth2 hclosed2 hno2 hpath2 hm2 =>
          obtain ⟨hd, he, hv⟩ := matchEq_functional hm1 hm2
          subst hd; subst he; subst hv
          exact ⟨rfl, rfl, rfl, rfl⟩

/-- Away from `allowed` targets no conversion can be selected, so delivery is
unique without any no-self-row or target-closedness assumption. -/
private theorem deliverValue_unique_of_auth_ne_allowed {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy}
    (hauth : tgt.auth ≠ .allowed)
    {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
    {c1 c2 : Option ConvInfo}
    (h1 : DeliverValue ctx E source tgt d1 e1 v1 c1)
    (h2 : DeliverValue ctx E source tgt d2 e2 v2 c2) :
    d1 = d2 ∧ e1 = e2 ∧ v1 = v2 ∧ c1 = c2 := by
  have hc1 : c1 = none := by
    cases c1 with
    | none => rfl
    | some ci => exact absurd (deliverValue_conversion_allowed h1) hauth
  have hc2 : c2 = none := by
    cases c2 with
    | none => rfl
    | some ci => exact absurd (deliverValue_conversion_allowed h2) hauth
  subst hc1; subst hc2
  obtain ⟨hd, he, hv⟩ := deliverValue_noConv_unique h1 h2
  exact ⟨hd, he, hv, rfl⟩

/-- Value delivery is unambiguous on every legal conversion context: the
context's signature relation never maps a function item to itself, and every
contextual-dereference delivery carries a closed target, so identity, table
rows and dereference paths cannot overlap.  No extra no-self or target-closed
side condition is left on the delivered value, equations, events or
conversion. -/
private theorem deliverValue_unique {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy}
    {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
    {c1 c2 : Option ConvInfo}
    (h1 : DeliverValue ctx E source tgt d1 e1 v1 c1)
    (h2 : DeliverValue ctx E source tgt d2 e2 v2 c2) :
    d1 = d2 ∧ e1 = e2 ∧ v1 = v2 ∧ c1 = c2 := by
  cases c1 with
  | none =>
      cases c2 with
      | none =>
          obtain ⟨hd, he, hv⟩ := deliverValue_noConv_unique h1 h2
          exact ⟨hd, he, hv, rfl⟩
      | some ci2 =>
          exact (deliverValue_conv_none_vs_some_false h1 h2).elim
  | some ci1 =>
      cases c2 with
      | none =>
          exact (deliverValue_conv_none_vs_some_false h2 h1).elim
      | some ci2 =>
          obtain ⟨hd, he, hv, hci⟩ := deliverValue_conversion_unique h1 h2
          exact ⟨hd, he, hv, by rw [hci]⟩

end YianTypeSystem
