module

import all YianTypeSystem.Core

/-!
# Targets, delivery and conversion

A target is an authorization-annotated view of a receiving type.  Pattern
targets keep the variable positions of a declaration pattern and record their
authorization; concrete targets are fully ground.  `MatchEq` structurally
matches a target against a ground source type, recording the strict equations
that bind pattern variables and the shape-evidence events.  `DeliverValue`
selects the canonical delivery for a value expression: strict equality, one
direct conversion row, or a contextual dereference path, in that order.
-/

namespace YianTypeSystem

/-- An authorization-annotated target tree.  Variable positions retain their
variable identity and ground value while shape and concrete positions carry
only types.  Every node records its auth level and the origin path of its
position. -/
private inductive ATy where
  | base (p : Prim) (a : Auth) (o : Origin)
  | rigid (d : DeclId) (i : Nat) (a : Auth) (o : Origin)
  | self (a : Auth) (o : Origin)
  | var (v : VarId) (ty : Ty) (a : Auth) (o : Origin)
  | array (elem : ATy) (len : CTm) (a : Auth) (o : Origin)
  | slice (elem : ATy) (a : Auth) (o : Origin)
  | ptr (elem : ATy) (a : Auth) (o : Origin)
  | ref (elem : ATy) (a : Auth) (o : Origin)
  | tuple (elems : List ATy) (a : Auth) (o : Origin)
  | func (params : List ATy) (result : ATy) (a : Auth) (o : Origin)
  | nominal (d : DeclId) (args : List ATy) (consts : List CTm)
      (a : Auth) (o : Origin)
  | traitObj (d : DeclId) (args : List ATy) (bindings : List (NameId × ATy))
      (a : Auth) (o : Origin)
  | fnItem (d : DeclId) (a : Auth) (o : Origin)
  | proj (recv : ATy) (d : DeclId) (item : NameId) (args : List ATy)
      (a : Auth) (o : Origin)
  | never (a : Auth) (o : Origin)

mutual
  /-- Ground type of a target tree. -/
  private def ATy.groundTy : ATy → Ty
    | .base p _ _ => .base p
    | .rigid d i _ _ => .rigid d i
    | .self _ _ => .self
    | .var _ ty _ _ => ty
    | .array e l _ _ => .array (ATy.groundTy e) l
    | .slice e _ _ => .slice (ATy.groundTy e)
    | .ptr e _ _ => .ptr (ATy.groundTy e)
    | .ref e _ _ => .ref (ATy.groundTy e)
    | .tuple es _ _ => .tuple (ATyList.groundTy es)
    | .func ps r _ _ => .func (ATyList.groundTy ps) (ATy.groundTy r)
    | .nominal d as cs _ _ => .nominal d (ATyList.groundTy as) cs
    | .traitObj d as bs _ _ =>
        .traitObj d (ATyList.groundTy as) (ATyBindings.groundTy bs)
    | .fnItem d _ _ => .fnItem d
    | .proj recv d item as _ _ =>
        .proj (ATy.groundTy recv) d item (ATyList.groundTy as)
    | .never _ _ => .never

  private def ATyList.groundTy : List ATy → List Ty
    | [] => []
    | t :: ts => ATy.groundTy t :: ATyList.groundTy ts

  private def ATyBindings.groundTy : List (NameId × ATy) → List (NameId × Ty)
    | [] => []
    | (n, t) :: rest => (n, ATy.groundTy t) :: ATyBindings.groundTy rest
end

mutual
  /-- Pattern form of a target tree: variable positions recover their variable
  identity. -/
  private def ATy.patTy : ATy → Ty
    | .base p _ _ => .base p
    | .rigid d i _ _ => .rigid d i
    | .self _ _ => .self
    | .var v _ _ _ => .mvar v
    | .array e l _ _ => .array (ATy.patTy e) l
    | .slice e _ _ => .slice (ATy.patTy e)
    | .ptr e _ _ => .ptr (ATy.patTy e)
    | .ref e _ _ => .ref (ATy.patTy e)
    | .tuple es _ _ => .tuple (ATyList.patTy es)
    | .func ps r _ _ => .func (ATyList.patTy ps) (ATy.patTy r)
    | .nominal d as cs _ _ => .nominal d (ATyList.patTy as) cs
    | .traitObj d as bs _ _ =>
        .traitObj d (ATyList.patTy as) (ATyBindings.patTy bs)
    | .fnItem d _ _ => .fnItem d
    | .proj recv d item as _ _ =>
        .proj (ATy.patTy recv) d item (ATyList.patTy as)
    | .never _ _ => .never

  private def ATyList.patTy : List ATy → List Ty
    | [] => []
    | t :: ts => ATy.patTy t :: ATyList.patTy ts

  private def ATyBindings.patTy : List (NameId × ATy) → List (NameId × Ty)
    | [] => []
    | (n, t) :: rest => (n, ATy.patTy t) :: ATyBindings.patTy rest
end

private def ATy.auth : ATy → Auth
  | .base _ a _ => a
  | .rigid _ _ a _ => a
  | .self a _ => a
  | .var _ _ a _ => a
  | .array _ _ a _ => a
  | .slice _ a _ => a
  | .ptr _ a _ => a
  | .ref _ a _ => a
  | .tuple _ a _ => a
  | .func _ _ a _ => a
  | .nominal _ _ _ a _ => a
  | .traitObj _ _ _ a _ => a
  | .fnItem _ a _ => a
  | .proj _ _ _ _ a _ => a
  | .never a _ => a

private def ATy.origin : ATy → Origin
  | .base _ _ o => o
  | .rigid _ _ _ o => o
  | .self _ o => o
  | .var _ _ _ o => o
  | .array _ _ _ o => o
  | .slice _ _ o => o
  | .ptr _ _ o => o
  | .ref _ _ o => o
  | .tuple _ _ o => o
  | .func _ _ _ o => o
  | .nominal _ _ _ _ o => o
  | .traitObj _ _ _ _ o => o
  | .fnItem _ _ o => o
  | .proj _ _ _ _ _ o => o
  | .never _ o => o

/- Build a concrete target tree whose positions all have auth `a` and whose
positions are projected from origin `o`. -/
mutual
  private def atConcrete (ty : Ty) (a : Auth) (o : Origin) : ATy :=
    match ty with
    | .base p => .base p a o
    | .rigid d i => .rigid d i a o
    | .self => .self a o
    | .mvar v => .var v ty a o
    | .array e l => .array (atConcrete e a (.projected o .arrayElem)) l a o
    | .slice e => .slice (atConcrete e a (.projected o .sliceElem)) a o
    | .ptr e => .ptr (atConcrete e a (.projected o .pointee)) a o
    | .ref e => .ref (atConcrete e a (.projected o .pointee)) a o
    | .tuple es => .tuple (atConcreteList es 0 a o) a o
    | .func ps r => .func (atConcreteList ps 0 a o)
        (atConcrete r a (.projected o .returnPattern)) a o
    | .nominal d as cs => .nominal d (atConcreteList as 0 a o) cs a o
    | .traitObj d as bs =>
        .traitObj d (atConcreteList as 0 a o) (atConcreteBindings bs a o) a o
    | .fnItem d => .fnItem d a o
    | .proj recv d item as =>
        .proj (atConcrete recv a (.projected o .pointee)) d item
          (atConcreteList as 0 a o) a o
    | .never => .never a o

  private def atConcreteList (ts : List Ty) (start : Nat) (a : Auth)
      (o : Origin) : List ATy :=
    match ts with
    | [] => []
    | t :: rest =>
        atConcrete t a (.projected o (.tupleElem start)) ::
          atConcreteList rest (start + 1) a o

  private def atConcreteBindings (bs : List (NameId × Ty)) (a : Auth)
      (o : Origin) : List (NameId × ATy) :=
    match bs with
    | [] => []
    | (n, t) :: rest =>
        (n, atConcrete t a (.projected o (.field 0 n))) ::
          atConcreteBindings rest a o
end

/- Build a target tree from a declaration pattern instantiated by `tyVal`,
with shape positions carrying `baseAuth`, variable positions inheriting their
authorization from `va`, and positions projected from origin `o`. -/
mutual
  private def atPattern (tyVal : VarId → Ty) (va : VarId → Auth)
      (baseAuth : Auth) (o : Origin) : Ty → ATy
    | .base p => .base p baseAuth o
    | .rigid d i => .rigid d i baseAuth o
    | .self => .self baseAuth o
    | .mvar v =>
        .var v (tyVal v)
          (if baseAuth = .allowed then va v else baseAuth) o
    | .array e l =>
        .array (atPattern tyVal va baseAuth (.projected o .arrayElem) e)
          l baseAuth o
    | .slice e =>
        .slice (atPattern tyVal va baseAuth (.projected o .sliceElem) e)
          baseAuth o
    | .ptr e =>
        .ptr (atPattern tyVal va baseAuth (.projected o .pointee) e)
          baseAuth o
    | .ref e =>
        .ref (atPattern tyVal va baseAuth (.projected o .pointee) e)
          baseAuth o
    | .tuple es =>
        .tuple (atPatternList tyVal va baseAuth o 0 es) baseAuth o
    | .func ps r =>
        .func (atPatternList tyVal va baseAuth o 0 ps)
          (atPattern tyVal va baseAuth (.projected o .returnPattern) r)
          baseAuth o
    | .nominal d as cs =>
        .nominal d (atPatternList tyVal va baseAuth o 0 as) cs
          baseAuth o
    | .traitObj d as bs =>
        .traitObj d (atPatternList tyVal va baseAuth o 0 as)
          (atPatternBindings tyVal va baseAuth o bs) baseAuth o
    | .fnItem d => .fnItem d baseAuth o
    | .proj recv d item as =>
        .proj (atPattern tyVal va baseAuth (.projected o .pointee) recv)
          d item (atPatternList tyVal va baseAuth o 0 as) baseAuth o
    | .never => .never baseAuth o

  private def atPatternList (tyVal : VarId → Ty) (va : VarId → Auth)
      (baseAuth : Auth) (o : Origin) (start : Nat) : List Ty → List ATy
    | [] => []
    | t :: rest =>
        atPattern tyVal va baseAuth (.projected o (.tupleElem start)) t ::
          atPatternList tyVal va baseAuth o (start + 1) rest

  private def atPatternBindings (tyVal : VarId → Ty) (va : VarId → Auth)
      (baseAuth : Auth) (o : Origin) :
      List (NameId × Ty) → List (NameId × ATy)
    | [] => []
    | (n, t) :: rest =>
        (n, atPattern tyVal va baseAuth (.projected o (.field 0 n)) t) ::
          atPatternBindings tyVal va baseAuth o rest
end

/-- A target rooted at a bare variable position. -/
private def atVariable (v : VarId) (ty : Ty) (a : Auth) (o : Origin) : ATy :=
  .var v ty a o

/-! ## Structural matching of targets -/

/- `MatchEq E allowShape tgt src eqs evs` matches the target tree `tgt`
against the ground source type `src`.  It records the strict equations that
bind target variables to the source subterms, and—when `allowShape` is true—the
shape evidence events that let a non-bare declaration pattern determine its
variables.  A target variable position is consistent only with its ground
value. -/
mutual
  private inductive MatchEq (E : Eval) (allowShape : Bool) :
      ATy → Ty → List Eqn → List (VarId × Auth) → Prop where
    | base {p : Prim} {a : Auth} {o : Origin} :
        MatchEq E allowShape (.base p a o) (.base p) [] []
    | rigid {d : DeclId} {i : Nat} {a : Auth} {o : Origin} :
        MatchEq E allowShape (.rigid d i a o) (.rigid d i) [] []
    | self {a : Auth} {o : Origin} :
        MatchEq E allowShape (.self a o) .self [] []
    | never {a : Auth} {o : Origin} :
        MatchEq E allowShape (.never a o) .never [] []
    | fnItem {d : DeclId} {a : Auth} {o : Origin} :
        MatchEq E allowShape (.fnItem d a o) (.fnItem d) [] []
    | varGuided {v : VarId} {ty : Ty} {a : Auth} {o : Origin}
        (hallow : allowShape = true) :
        MatchEq E allowShape (.var v ty a o) ty
          [.ty (.mvar v) ty] [(v, .guided)]
    | varStrict {v : VarId} {ty : Ty} {a : Auth} {o : Origin}
        (hstrict : allowShape = false) :
        MatchEq E allowShape (.var v ty a o) ty
          [.ty (.mvar v) ty] []
    | array {elem : ATy} {len : CTm} {a : Auth} {o : Origin}
        {e : Ty} {l : CTm} {eqs : List Eqn} {evs : List (VarId × Auth)}
        (hlen : E.applyCtm len = l)
        (h : MatchEq E allowShape elem e eqs evs) :
        MatchEq E allowShape (.array elem len a o) (.array e l)
          (.ctm len l :: eqs) evs
    | slice {elem : ATy} {a : Auth} {o : Origin} {e : Ty}
        {eqs : List Eqn} {evs : List (VarId × Auth)}
        (h : MatchEq E allowShape elem e eqs evs) :
        MatchEq E allowShape (.slice elem a o) (.slice e) eqs evs
    | ptr {elem : ATy} {a : Auth} {o : Origin} {e : Ty}
        {eqs : List Eqn} {evs : List (VarId × Auth)}
        (h : MatchEq E allowShape elem e eqs evs) :
        MatchEq E allowShape (.ptr elem a o) (.ptr e) eqs evs
    | ref {elem : ATy} {a : Auth} {o : Origin} {e : Ty}
        {eqs : List Eqn} {evs : List (VarId × Auth)}
        (h : MatchEq E allowShape elem e eqs evs) :
        MatchEq E allowShape (.ref elem a o) (.ref e) eqs evs
    | tuple {ts : List ATy} {a : Auth} {o : Origin} {es : List Ty}
        {eqs : List Eqn} {evs : List (VarId × Auth)}
        (h : MatchEqs E allowShape ts es eqs evs) :
        MatchEq E allowShape (.tuple ts a o) (.tuple es) eqs evs
    | func {ps : List ATy} {r : ATy} {a : Auth} {o : Origin}
        {sp : List Ty} {sr : Ty} {eqs1 eqs2 : List Eqn}
        {evs1 evs2 : List (VarId × Auth)}
        (hp : MatchEqs E allowShape ps sp eqs1 evs1)
        (hr : MatchEq E allowShape r sr eqs2 evs2) :
        MatchEq E allowShape (.func ps r a o) (.func sp sr)
          (eqs1 ++ eqs2) (evs1 ++ evs2)
    | nominal {d : DeclId} {as : List ATy} {cs : List CTm}
        {a : Auth} {o : Origin} {as' : List Ty} {cs' : List CTm}
        {eqs : List Eqn} {ceqs : List Eqn} {evs : List (VarId × Auth)}
        (ha : MatchEqs E allowShape as as' eqs evs)
        (hc : MatchEqCtms E allowShape cs cs' ceqs) :
        MatchEq E allowShape (.nominal d as cs a o) (.nominal d as' cs')
          (eqs ++ ceqs) evs
    | traitObj {d : DeclId} {as : List ATy} {bs : List (NameId × ATy)}
        {a : Auth} {o : Origin} {as' : List Ty} {bs' : List (NameId × Ty)}
        {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)}
        (ha : MatchEqs E allowShape as as' eqs1 evs1)
        (hb : MatchEqBindings E allowShape bs bs' eqs2 evs2) :
        MatchEq E allowShape (.traitObj d as bs a o) (.traitObj d as' bs')
          (eqs1 ++ eqs2) (evs1 ++ evs2)
    | proj {recv : ATy} {d : DeclId} {item : NameId} {as : List ATy}
        {a : Auth} {o : Origin} {recv' : Ty} {as' : List Ty}
        {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)}
        (hr : MatchEq E allowShape recv recv' eqs1 evs1)
        (ha : MatchEqs E allowShape as as' eqs2 evs2) :
        MatchEq E allowShape (.proj recv d item as a o)
          (.proj recv' d item as') (eqs1 ++ eqs2) (evs1 ++ evs2)

  private inductive MatchEqs (E : Eval) (allowShape : Bool) :
      List ATy → List Ty → List Eqn → List (VarId × Auth) → Prop where
    | nil : MatchEqs E allowShape [] [] [] []
    | cons {t : ATy} {ts : List ATy} {s : Ty} {ss : List Ty}
        {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)}
        (h : MatchEq E allowShape t s eqs1 evs1)
        (hrest : MatchEqs E allowShape ts ss eqs2 evs2) :
        MatchEqs E allowShape (t :: ts) (s :: ss)
          (eqs1 ++ eqs2) (evs1 ++ evs2)

  private inductive MatchEqBindings (E : Eval) (allowShape : Bool) :
      List (NameId × ATy) → List (NameId × Ty) →
        List Eqn → List (VarId × Auth) → Prop where
    | nil : MatchEqBindings E allowShape [] [] [] []
    | cons {n : NameId} {t : ATy} {rest : List (NameId × ATy)}
        {s : Ty} {srest : List (NameId × Ty)}
        {eqs1 eqs2 : List Eqn} {evs1 evs2 : List (VarId × Auth)}
        (h : MatchEq E allowShape t s eqs1 evs1)
        (hrest : MatchEqBindings E allowShape rest srest eqs2 evs2) :
        MatchEqBindings E allowShape ((n, t) :: rest) ((n, s) :: srest)
          (eqs1 ++ eqs2) (evs1 ++ evs2)

  private inductive MatchEqCtms (E : Eval) (allowShape : Bool) :
      List CTm → List CTm → List Eqn → Prop where
    | nil : MatchEqCtms E allowShape [] [] []
    | cons {t : CTm} {ts : List CTm} {s : CTm} {ss : List CTm}
        {eqs : List Eqn} (hval : E.applyCtm t = s)
        (hrest : MatchEqCtms E allowShape ts ss eqs) :
        MatchEqCtms E allowShape (t :: ts) (s :: ss) (.ctm t s :: eqs)
end

/-! ## Conversion rows and contextual dereference -/

/-- Fixed facts supplied to conversion checking.  The dereference target,
trait-object legality and function signature relations are subjudgments
discharged by the resolution rules in T204; this module proves the local
conversion rules conditional on their functional/unique behavior. -/
private structure ConvCtx where
  mode : PtrMode
  derefTarget : Ty → Ty → Prop
  traitObjectOK : Ty → Ty → Prop
  fnSignature : DeclId → Ty → Prop
  derefUnique : ∀ {source t1 t2 : Ty},
    derefTarget source t1 → derefTarget source t2 → t1 = t2
  fnSigUnique : ∀ {d : DeclId} {t1 t2 : Ty},
    fnSignature d t1 → fnSignature d t2 → t1 = t2
  /-- A legal function-signature relation never maps a function item to its
  own item type (such a signature would make the function-pointer row
  coincide with identity delivery). -/
  fnSigNoSelf : ∀ d : DeclId, ¬ fnSignature d (.fnItem d)

private def arrayViewChecks (mode : PtrMode) : List CheckKind :=
  match mode with
  | .fat => [.arrayRange, .arrayValidity]
  | .raw => []

/-- One direct conversion row of the conversion table. -/
private inductive ConvRow (ctx : ConvCtx) :
    Ty → Ty → ConvKind → List CheckKind → Option CTm → Prop where
  | decay (e : Ty) (l : CTm) :
      ConvRow ctx (.array e l) (.ptr e) .decay [] none
  | arrayPtrPtr (e : Ty) (l : CTm) :
      ConvRow ctx (.ptr (.array e l)) (.ptr e) .arrayView
        (arrayViewChecks ctx.mode) (some l)
  | arrayPtrSlice (e : Ty) (l : CTm) :
      ConvRow ctx (.ptr (.array e l)) (.slice e) .arrayView
        (arrayViewChecks ctx.mode) (some l)
  | arrayRefPtr (e : Ty) (l : CTm) :
      ConvRow ctx (.ref (.array e l)) (.ptr e) .arrayView [] (some l)
  | arrayRefSlice (e : Ty) (l : CTm) :
      ConvRow ctx (.ref (.array e l)) (.slice e) .arrayView [] (some l)
  | fatSlice {e : Ty} (hfat : ctx.mode = .fat) :
      ConvRow ctx (.ptr e) (.slice e) .fatSlice [] none
  | ptrRef (e : Ty) :
      ConvRow ctx (.ptr e) (.ref e) .refFormation [.referenceSpan] none
  | sliceRef (e : Ty) :
      ConvRow ctx (.slice e) (.ref e) .refFormation [.referenceSpan] none
  | traitPtr {inner : Ty} {d : DeclId} {args : List Ty}
      {bindings : List (NameId × Ty)}
      (h : ctx.traitObjectOK inner (.traitObj d args bindings)) :
      ConvRow ctx (.ptr inner) (.traitObj d args bindings) .traitObject
        [.visibility, .objectSafety, .traitUnique] none
  | traitRef {inner : Ty} {d : DeclId} {args : List Ty}
      {bindings : List (NameId × Ty)}
      (h : ctx.traitObjectOK inner (.traitObj d args bindings)) :
      ConvRow ctx (.ref inner) (.traitObj d args bindings) .traitObject
        [.visibility, .objectSafety, .traitUnique] none
  | fnPointer {d : DeclId} {sig : Ty}
      (h : ctx.fnSignature d sig) :
      ConvRow ctx (.fnItem d) sig .fnPointer [.functionSignature] none

/-- One contextual dereference step: a builtin pointer/reference dereference,
or a dereference through the unique `Deref.Target` output for a non-pointer,
non-reference type. -/
private inductive DerefStep (ctx : ConvCtx) : Ty → Ty → Prop where
  | ptr (e : Ty) : DerefStep ctx (.ptr e) e
  | ref (e : Ty) : DerefStep ctx (.ref e) e
  | trait {source target : Ty}
      (h : ctx.derefTarget source target)
      (hptr : ∀ e, source ≠ .ptr e)
      (href : ∀ e, source ≠ .ref e) :
      DerefStep ctx source target

/-- A cycle-free contextual dereference path from the first element of the
visited list to `target`. -/
private inductive DerefReach (ctx : ConvCtx) : List Ty → Ty → Prop where
  | one {s t : Ty} (h : DerefStep ctx s t) (hne : s ≠ t) :
      DerefReach ctx [s] t
  | more {s u t : Ty} {rest : List Ty}
      (h : DerefStep ctx s u) (hne : s ≠ u)
      (hnot : s ∉ u :: rest) (hnotT : t ∉ s :: u :: rest)
      (hrest : DerefReach ctx (u :: rest) t) :
      DerefReach ctx (s :: u :: rest) t

/-- Whether an ordinary path (identity or one direct row) exists. -/
private def DirectOrIdentity (ctx : ConvCtx) (source target : Ty) : Prop :=
  source = target ∨ ∃ kind checks len,
    ConvRow ctx source target kind checks len

/-- A conversion selected at a position, without the source position yet. -/
private def ATy.isVar : ATy → Prop
  | .var _ _ _ _ => True
  | _ => False

/-- A compile-time constant contains no local constant variable, so evaluation
leaves it unchanged. -/
private def CTm.noVar : CTm → Prop
  | .lit _ => True
  | .var _ => False
  | .param _ _ => True

private def CTmList.noVar : List CTm → Prop
  | [] => True
  | c :: cs => CTm.noVar c ∧ CTmList.noVar cs

/- A target carries no local constant variable in its constant positions.
Such a target's raw ground type agrees with the type its structural match
consumes. -/
mutual
private def ATy.CtmClosed : ATy → Prop
  | .base _ _ _ => True
  | .rigid _ _ _ _ => True
  | .self _ _ => True
  | .var _ _ _ _ => True
  | .array e len _ _ => ATy.CtmClosed e ∧ CTm.noVar len
  | .slice e _ _ => ATy.CtmClosed e
  | .ptr e _ _ => ATy.CtmClosed e
  | .ref e _ _ => ATy.CtmClosed e
  | .tuple es _ _ => ATyList.CtmClosed es
  | .func ps r _ _ => ATyList.CtmClosed ps ∧ ATy.CtmClosed r
  | .nominal _ as cs _ _ => ATyList.CtmClosed as ∧ CTmList.noVar cs
  | .traitObj _ as bs _ _ => ATyList.CtmClosed as ∧ ATyBindings.CtmClosed bs
  | .fnItem _ _ _ => True
  | .proj recv _ _ as _ _ => ATy.CtmClosed recv ∧ ATyList.CtmClosed as
  | .never _ _ => True

private def ATyList.CtmClosed : List ATy → Prop
  | [] => True
  | t :: ts => ATy.CtmClosed t ∧ ATyList.CtmClosed ts

private def ATyBindings.CtmClosed : List (NameId × ATy) → Prop
  | [] => True
  | (_, t) :: rest => ATy.CtmClosed t ∧ ATyBindings.CtmClosed rest
end

private theorem fnItem_ctmClosed (d : DeclId) (a : Auth) (o : Origin) :
    (ATy.fnItem d a o).CtmClosed := trivial

private structure ConvInfo where
  kind : ConvKind
  checks : List CheckKind
  staticLength : Option CTm
  target : Ty
  origin : Origin
  auth : Auth
  authAllowed : auth = .allowed
  originRooted : origin.Rooted
  checksOK : ConvChecks kind checks staticLength

private theorem convRow_checksOK {ctx : ConvCtx} {source target : Ty}
    {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
    (h : ConvRow ctx source target kind checks len) :
    ConvChecks kind checks len := by
  cases h with
  | decay e l => exact ⟨rfl, rfl⟩
  | arrayPtrPtr e l => cases ctx.mode <;> simp [ConvChecks, arrayViewChecks]
  | arrayPtrSlice e l => cases ctx.mode <;> simp [ConvChecks, arrayViewChecks]
  | arrayRefPtr e l => exact Or.inl rfl
  | arrayRefSlice e l => exact Or.inl rfl
  | fatSlice hfat => exact ⟨rfl, rfl⟩
  | ptrRef e => exact ⟨rfl, rfl⟩
  | sliceRef e => exact ⟨rfl, rfl⟩
  | traitPtr h => exact ⟨rfl, rfl⟩
  | traitRef h => exact ⟨rfl, rfl⟩
  | fnPointer h => exact ⟨rfl, rfl⟩

/-- Delivery of a ground value type to a target tree.

Strict equality is always available.  A direct row or a cycle-free contextual
dereference is available only at an `allowed` target.  Pattern variables are
bound through `MatchEq`; equality against a bare variable target is the strict
`eqVar` case and never emits shape authority. -/
private inductive DeliverValue (ctx : ConvCtx) (E : Eval) :
    Ty → ATy → Ty → List Eqn → List (VarId × Auth) →
      Option ConvInfo → Prop where
  | never {tgt : ATy} :
      DeliverValue ctx E .never tgt .never [] [] none
  | eqVar {source : Ty} {v : VarId} {ty : Ty} {a : Auth} {o : Origin}
      (h : ty = source) (hne : source ≠ .never) :
      DeliverValue ctx E source (.var v ty a o) source
        [.ty (.mvar v) source] [(v, .strict)] none
  | eqShape {source delivered : Ty} {tgt : ATy}
      {eqs : List Eqn} {evs : List (VarId × Auth)}
      (hne : source ≠ .never) (hnotvar : ¬ tgt.isVar)
      (h : MatchEq E (tgt.auth = .allowed) tgt source eqs evs) :
      DeliverValue ctx E source tgt source eqs evs none
  | row {source delivered : Ty} {tgt : ATy} {trow : Ty}
      {kind : ConvKind} {checks : List CheckKind} {len : Option CTm}
      {eqs : List Eqn} {evs : List (VarId × Auth)}
      (hne : source ≠ .never)
      (hauth : tgt.auth = .allowed)
      (hrow : ConvRow ctx source trow kind checks len)
      (hm : MatchEq E true tgt trow eqs evs) :
      DeliverValue ctx E source tgt trow eqs evs
        (some ⟨kind, checks, len, trow, tgt.origin, tgt.auth, hauth,
          Origin.rooted_all tgt.origin, convRow_checksOK hrow⟩)
  | deref {source delivered : Ty} {tgt : ATy} {trow : Ty}
      {eqs : List Eqn} {evs : List (VarId × Auth)}
      (hne : source ≠ .never)
      (hauth : tgt.auth = .allowed)
      (hclosed : tgt.CtmClosed)
      (hno : ¬ DirectOrIdentity ctx source tgt.groundTy)
      (hpath : ∃ rest : List Ty, DerefReach ctx (source :: rest) trow)
      (hm : MatchEq E true tgt trow eqs evs) :
      DeliverValue ctx E source tgt trow eqs evs
        (some ⟨.deref, [.derefPath], none, trow, tgt.origin, tgt.auth, hauth,
          Origin.rooted_all tgt.origin, ⟨rfl, rfl⟩⟩)

/-! ## Equations, numeric constraints and closure -/

open Classical

/-- Numeric representation check for the target primitive type.  Float types
accept every modeled numeric literal value; integer types check signedness and
width.  Element size has no role in conversion or numeric qualification. -/
private def Prim.represents (p : Prim) (value : Int) : Prop :=
  match p with
  | .f16 | .f32 | .f64 => True
  | .i8 | .i16 | .i32 | .i64 =>
      -((2 : Int) ^ (p.width - 1)) ≤ value ∧ value < (2 : Int) ^ (p.width - 1)
  | .u8 | .u16 | .u32 | .u64 =>
      0 ≤ value ∧ value < (2 : Int) ^ p.width
  | _ => False

/-- Whether a primitive type is allowed for an unsuffixed literal: an integer
literal may be typed as any legal integer or float type, a float literal only
as a float type. -/
private def Prim.allows (isFloat : Bool) (p : Prim) : Prop :=
  if isFloat then p.isFloat = true else p.isNumeric = true

/-- Satisfaction of one numeric literal constraint. -/
private def NumLit.holds (E : Eval) : NumLit → Prop
  | .unsuffixed v value isFloat =>
      ∃ p, E.ty v = .base p ∧ p.allows isFloat ∧ p.represents value
  | .suffixed p value isFloat =>
      p.allows isFloat ∧ p.represents value

/-- Satisfaction of one equation. -/
private def Eqn.holds (E : Eval) : Eqn → Prop
  | .ty a b => E.applyTy a = E.applyTy b
  | .ctm a b => E.applyCtm a = E.applyCtm b

private def Eqs.hold (E : Eval) (eqs : List Eqn) : Prop :=
  ∀ e ∈ eqs, e.holds E

private def Lits.hold (E : Eval) (lits : List NumLit) : Prop :=
  ∀ l ∈ lits, l.holds E

/-- Non-default evidence satisfaction: strict equations plus numeric literal
domain and range constraints. -/
private def Satisfies0 (E : Eval) (eqs : List Eqn) (lits : List NumLit) : Prop :=
  Eqs.hold E eqs ∧ Lits.hold E lits

/-- A type variable is forced to a ground type by a constraint set when every
ground substitution satisfying the constraints maps it to that type. -/
private def ForcedTy (eqs : List Eqn) (lits : List NumLit) (v : VarId) (t : Ty) : Prop :=
  ∀ F : Eval, F.Ground → Satisfies0 F eqs lits → F.ty v = t

private def ForcedCtm (eqs : List Eqn) (lits : List NumLit) (c : CVarId) (n : Nat) : Prop :=
  ∀ F : Eval, F.Ground → Satisfies0 F eqs lits → F.ctm c = n

/-- Value of a forced type variable, if it is forced by the non-default
constraints.  On unsatisfiable constraints the chosen value is irrelevant:
no ground substitution satisfies the derived closure. -/
private noncomputable def forcedTyValue (eqs : List Eqn) (lits : List NumLit)
    (v : VarId) : Option Ty :=
  if h : ∃ t, ForcedTy eqs lits v t then some (Classical.choose h) else none

private noncomputable def forcedCtmValue (eqs : List Eqn) (lits : List NumLit)
    (c : CVarId) : Option Nat :=
  if h : ∃ n, ForcedCtm eqs lits c n then some (Classical.choose h) else none

/-- Result of substituting a declaration default for one earlier generic
parameter. -/
private inductive ParamResult where
  | ty (t : Ty)
  | ctm (c : CTm)

private def atIndex {α : Type} : List α → Nat → Option α
  | [], _ => none
  | a :: _, 0 => some a
  | _ :: rest, n + 1 => atIndex rest n

private def substDefaultCtm (decl : DeclId) (prev : List ParamResult) : CTm → CTm
  | .lit n => .lit n
  | .var c => .var c
  | .param d i =>
      if d = decl then
        match atIndex prev i with
        | some (.ctm c) => c
        | _ => .param d i
      else .param d i

mutual
  private def substDefaultTy (decl : DeclId) (prev : List ParamResult) : Ty → Ty
    | .base p => .base p
    | .rigid d i =>
        if d = decl then
          match atIndex prev i with
          | some (.ty t) => t
          | _ => .rigid d i
        else .rigid d i
    | .self => .self
    | .mvar v => .mvar v
    | .array e l => .array (substDefaultTy decl prev e)
        (substDefaultCtm decl prev l)
    | .slice e => .slice (substDefaultTy decl prev e)
    | .ptr e => .ptr (substDefaultTy decl prev e)
    | .ref e => .ref (substDefaultTy decl prev e)
    | .tuple es => .tuple (substDefaultTys decl prev es)
    | .func ps r =>
        .func (substDefaultTys decl prev ps) (substDefaultTy decl prev r)
    | .nominal d as cs =>
        .nominal d (substDefaultTys decl prev as)
          (cs.map (substDefaultCtm decl prev))
    | .traitObj d as bs =>
        .traitObj d (substDefaultTys decl prev as)
          (substDefaultBindings decl prev bs)
    | .fnItem d => .fnItem d
    | .proj recv t item as =>
        .proj (substDefaultTy decl prev recv) t item
          (substDefaultTys decl prev as)
    | .never => .never

  private def substDefaultTys (decl : DeclId) (prev : List ParamResult) :
      List Ty → List Ty
    | [] => []
    | t :: ts =>
        substDefaultTy decl prev t :: substDefaultTys decl prev ts

  private def substDefaultBindings (decl : DeclId) (prev : List ParamResult) :
      List (NameId × Ty) → List (NameId × Ty)
    | [] => []
    | (n, t) :: rest =>
        (n, substDefaultTy decl prev t) ::
          substDefaultBindings decl prev rest
end

/-- Apply the declaration defaults of one whole-omitted instantiation,
left-to-right, substituting earlier parameter results.  Returns the default
equations and the result vector used to substitute later defaults. -/
private noncomputable def instDefaultStep (eqs : List Eqn) (lits : List NumLit)
    (decl : DeclId) :
    List GenBinding → List ParamResult → List Eqn →
      List Eqn × List ParamResult
  | [], prev, acc => (acc, prev)
  | b :: rest, prev, acc =>
      match b with
      | .tyVar _ v default =>
          match forcedTyValue eqs lits v with
          | some t =>
              instDefaultStep eqs lits decl rest
                (prev ++ [.ty t]) acc
          | none =>
              match default with
              | some d =>
                  let applied := substDefaultTy decl prev d
                  instDefaultStep eqs lits decl rest
                    (prev ++ [.ty applied])
                    (acc ++ [.ty (.mvar v) applied])
              | none =>
                  instDefaultStep eqs lits decl rest
                    (prev ++ [.ty (.mvar v)]) acc
      | .ctmVar _ c default =>
          match forcedCtmValue eqs lits c with
          | some n =>
              instDefaultStep eqs lits decl rest
                (prev ++ [.ctm (.lit n)]) acc
          | none =>
              match default with
              | some d =>
                  let applied := substDefaultCtm decl prev d
                  instDefaultStep eqs lits decl rest
                    (prev ++ [.ctm applied])
                    (acc ++ [.ctm (.var c) applied])
              | none =>
                  instDefaultStep eqs lits decl rest
                    (prev ++ [.ctm (.var c)]) acc

private noncomputable def instDefaultEqs (eqs : List Eqn) (lits : List NumLit)
    (inst : Inst) : List Eqn :=
  (instDefaultStep eqs lits inst.decl inst.generics [] []).1

private noncomputable def declDefaultEqs (eqs : List Eqn) (lits : List NumLit)
    (insts : List Inst) : List Eqn :=
  (insts.map (fun i => instDefaultEqs eqs lits i)).flatten

/-- Satisfaction of a constraint set containing equations and numeric literal
constraints (after declaration defaults have been added). -/
private def Satisfies1 (E : Eval) (eqs : List Eqn) (lits : List NumLit) : Prop :=
  Eqs.hold E eqs ∧ Lits.hold E lits

/-- Two numeric literal variables are linked when every ground solution gives
them the same type. -/
private def LinkedVar (eqs : List Eqn) (lits : List NumLit) (v m : VarId) : Prop :=
  ∀ F : Eval, F.Ground → Satisfies1 F eqs lits → F.ty v = F.ty m

private def IsFloatVar (lits : List NumLit) (m : VarId) : Prop :=
  ∃ value : Int, NumLit.unsuffixed m value true ∈ lits

private def GroupFloat (eqs : List Eqn) (lits : List NumLit) (v : VarId) : Prop :=
  ∃ m, IsFloatVar lits m ∧ LinkedVar eqs lits v m

/-- Numeric defaults applied to still-unforced numeric literal variables:
pure integer groups default to `i32`, groups containing a float literal to
`f64`.  Variables without numeric evidence and unknown lengths receive no
numeric default. -/
private noncomputable def numDefaultEqs (eqs : List Eqn) (lits : List NumLit) :
    List Eqn :=
  lits.filterMap fun l =>
    match l with
    | .unsuffixed v _ _ =>
        match forcedTyValue eqs lits v with
        | some _ => none
        | none =>
            let p : Prim :=
              if GroupFloat eqs lits v then .f64 else .i32
            some (.ty (.mvar v) (.base p))
    | .suffixed _ _ _ => none

/-- Field projections of the accumulated judgment. -/
private def Step.ty : Step → Ty
  | .mk ty _ _ _ _ _ _ _ => ty

private def Step.act : Step → ActNode
  | .mk _ act _ _ _ _ _ _ => act

private def Step.eqList : Step → List Eqn
  | .mk _ _ eqs _ _ _ _ _ => eqs

private def Step.numLitList : Step → List NumLit
  | .mk _ _ _ lits _ _ _ _ => lits

private def Step.instList : Step → List Inst
  | .mk _ _ _ _ insts _ _ _ => insts

private def Step.tyVarList : Step → List VarId
  | .mk _ _ _ _ _ vs _ _ => vs

private def Step.cVarList : Step → List CVarId
  | .mk _ _ _ _ _ _ cs _ => cs

private def Step.authEventList : Step → List (VarId × Auth)
  | .mk _ _ _ _ _ _ _ evs => evs

private noncomputable def Step.c1Eqs (st : Step) : List Eqn :=
  st.eqList ++ declDefaultEqs st.eqList st.numLitList st.instList

private noncomputable def Step.finalEqs (st : Step) : List Eqn :=
  st.c1Eqs ++ numDefaultEqs st.c1Eqs st.numLitList

/-- Satisfaction of a judgment's final constraint set. -/
private noncomputable def Step.SatisfiesFinal (E : Eval) (st : Step) : Prop :=
  Satisfies1 E st.finalEqs st.numLitList

/-- A judgment is locally closed when the assignment is ground, satisfies all
final equations and numeric constraints, and every local variable introduced by
the judgment is forced by those final constraints to the assignment's value. -/
private noncomputable def Step.Closed (E : Eval) (st : Step) : Prop :=
  E.Ground ∧ st.SatisfiesFinal E ∧
    (∀ v ∈ st.tyVarList,
      ∀ F : Eval, F.Ground → st.SatisfiesFinal F → F.ty v = E.ty v) ∧
    (∀ c ∈ st.cVarList,
      ∀ F : Eval, F.Ground → st.SatisfiesFinal F → F.ctm c = E.ctm c)

/-- Frozen final equations of a closed statement, to be added to the enclosing
block so later statements cannot change the closed types. -/
private noncomputable def Step.frozenEqs (st : Step) : List Eqn :=
  st.finalEqs

end YianTypeSystem
