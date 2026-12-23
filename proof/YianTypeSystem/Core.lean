module

/-!
# Core representation

The fixed vocabulary shared by the declarative type-inference rules: primitive
types, canonical nominal and aggregate type forms, source positions taken from
the input tree, expressions, declarations, local bindings, observable action
nodes and the accumulated constraints of one derivation.

The model starts from an already-resolved environment and alias-free canonical
types: alias expansion, name resolution and visibility facts are supplied by
the input environment, not recomputed here.  Local variable identities are
positions in the input or declaration instantiation, never fresh counters.
-/

namespace YianTypeSystem

/-- Identity of a declaration (function, struct, enum, trait, impl, constant). -/
private abbrev DeclId := Nat

/-- Identity of a field, variant, method or associated item within a declaration. -/
private abbrev NameId := Nat

/-- Identity of a local binding in the source expression. -/
private abbrev BindingId := Nat

/-- Structural position of a node in the input tree.

A position is a path from the root expression; each step selects a child by its
structural index.  Positions are canonical for one input, so observations do
not contain temporary identifiers. -/
private abbrev Pos := List Nat

/-- A primitive or built-in base type. -/
private inductive Prim where
  | i8 | i16 | i32 | i64
  | u8 | u16 | u32 | u64
  | f16 | f32 | f64
  | bool | char | unit | str
  deriving DecidableEq, Repr

/-- Pointer mode fixed by the environment. -/
private inductive PtrMode where
  | fat
  | raw
  deriving DecidableEq, Repr

/-- Integer signedness/width facts used by numeric typing and range checks. -/
private def Prim.isInt : Prim → Bool
  | .i8 | .i16 | .i32 | .i64 | .u8 | .u16 | .u32 | .u64 => true
  | _ => false

private def Prim.isFloat : Prim → Bool
  | .f16 | .f32 | .f64 => true
  | _ => false

private def Prim.isNumeric (p : Prim) : Bool := p.isInt || p.isFloat

private def Prim.signed : Prim → Bool
  | .i8 | .i16 | .i32 | .i64 => true
  | _ => false

private def Prim.width : Prim → Nat
  | .i8 | .u8 => 8
  | .i16 | .u16 | .f16 => 16
  | .i32 | .u32 | .f32 => 32
  | .i64 | .u64 | .f64 => 64
  | _ => 0

/-- Which declaration instantiation a local variable belongs to. -/
private inductive VarTag where
  | fn
  | method
  | impl
  | query
  | local
  deriving DecidableEq, Repr

/-- Canonical identity of a local type variable. -/
private inductive VarId where
  | mk (pos : Pos) (tag : VarTag) (depth : Nat) (idx : Nat)
  deriving DecidableEq, Repr

/-- Canonical identity of a local compile-time constant variable. -/
private inductive CVarId where
  | mk (pos : Pos) (tag : VarTag) (depth : Nat) (idx : Nat)
  deriving DecidableEq, Repr

/-- A compile-time constant: a natural length, a local constant variable, or a
declaration template parameter. -/
private inductive CTm where
  | lit (value : Nat)
  | var (id : CVarId)
  | param (decl : DeclId) (idx : Nat)

/-- Canonical types.  Aliases are already expanded; `proj` is an associated-type
projection that is resolved by a separate subjudgment; `self` is the template
receiver symbol replaced when a trait or impl method is instantiated. -/
private inductive Ty where
  | base (p : Prim)
  | rigid (decl : DeclId) (idx : Nat)
  | self
  | mvar (v : VarId)
  | array (elem : Ty) (len : CTm)
  | slice (elem : Ty)
  | ptr (elem : Ty)
  | ref (elem : Ty)
  | tuple (elems : List Ty)
  | func (params : List Ty) (result : Ty)
  | nominal (decl : DeclId) (args : List Ty) (consts : List CTm)
  | traitObj (traitDecl : DeclId) (args : List Ty) (bindings : List (NameId × Ty))
  | fnItem (decl : DeclId)
  | proj (recv : Ty) (traitDecl : DeclId) (item : NameId) (args : List Ty)
  | never

/-- Authorization level attached to a receiving target or target position.

`allowed`: a concrete or authorized receiving position; implicit conversion is
permitted at value positions.  `guided`: a bare variable determined by a
non-bare declaration shape; it may guide expressions that are still being
constructed, but does not authorize conversion of an existing value.
`strict`: a bare equality position; only strict equality is permitted. -/
private inductive Auth where
  | allowed
  | guided
  | strict
  deriving DecidableEq, Repr

/-- One target-projection step in an authorization path. -/
private inductive TargetStep where
  | arrayElem
  | tupleElem (index : Nat)
  | field (decl : DeclId) (fieldName : NameId)
  | variantField (decl : DeclId) (variant : NameId) (fieldName : NameId)
  | pointee
  | sliceElem
  | param (callPos : Pos) (callee : DeclId) (paramIdx : Nat)
  | returnPattern
  | syntax (tag : NameId)

/-- Root receiving origin of a target and the chain of projections leading to
one target position, used for authorization tracing. -/
private inductive Origin where
  | annotation (pos : Pos)
  | assignment (pos : Pos)
  | returnType (decl : DeclId) (pos : Pos)
  | fieldDecl (decl : DeclId) (fieldName : NameId)
  | param (callPos : Pos) (callee : DeclId) (paramIdx : Nat)
  | explicitArg (callPos : Pos) (callee : DeclId) (paramIdx : Nat)
  | syntaxReq (tag : NameId) (pos : Pos)
  | shape (parent : Origin) (callPos : Pos) (callee : DeclId) (paramIdx : Nat)
  | returnMatch (parent : Origin)
  | equality (parent : Origin)
  | projected (parent : Origin) (step : TargetStep)

/-- A real receiving root: annotation, assignment, return type, field, formal
parameter, explicit generic argument, or syntax requirement.  Shape, return
matching and projection wrap a parent path; equality can only reach a real
root (equality authority itself is `Auth.strict`, which can never carry a
conversion). -/
private def Origin.Rooted : Origin → Prop
  | .annotation _ => True
  | .assignment _ => True
  | .returnType _ _ => True
  | .fieldDecl _ _ => True
  | .param _ _ _ => True
  | .explicitArg _ _ _ => True
  | .syntaxReq _ _ => True
  | .shape parent _ _ _ => parent.Rooted
  | .returnMatch parent => parent.Rooted
  | .equality parent => parent.Rooted
  | .projected parent _ => parent.Rooted

private theorem Origin.rooted_all (o : Origin) : o.Rooted := by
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

/-- A receiving target: a type and the authorization available at that position. -/
private structure Target where
  ty : Ty
  auth : Auth
  origin : Origin

/-- A local binding read by the expression. -/
private structure Binding where
  id : BindingId
  ty : Ty

/-- Local bindings, most recent first. -/
private abbrev LocalEnv := List Binding

/-- Read a binding by identity. -/
private def LocalEnv.read : LocalEnv → BindingId → Option Ty
  | [], _ => none
  | b :: rest, id => if b.id = id then some b.ty else LocalEnv.read rest id

private def LocalEnv.extend (env : LocalEnv) (b : Binding) : LocalEnv := b :: env

/-- Builtin numeric operators handled by the same-type numeric rule. -/
private inductive NumOp where
  | add | sub | mul | neg
  deriving DecidableEq, Repr

/-- Other builtin or overloaded operators, checked through the declaration
signature rules. -/
private inductive BuiltinOp where
  | shiftLeft | shiftRight | eq | lt | gt | le | ge | custom (name : NameId)
  deriving DecidableEq, Repr

/-- Patterns used by match arms. -/
private inductive Pattern where
  | wild
  | bind (id : BindingId)
  | variant (decl : DeclId) (name : NameId) (fields : List (NameId × Pattern))
  | tuple (patterns : List Pattern)

/- Surface expression forms.  Constructors that share a target-propagation row
(`if`/`match`/`loop` exits, numeric literals and numeric builtins) still keep
their own tag so the action tree records branch and cleanup structure. -/
mutual
  /-- Surface expression forms. -/
  private inductive Expr where
    | var (pos : Pos) (binding : BindingId)
    | constRef (pos : Pos) (name : NameId)
    | numLit (pos : Pos) (value : Int) (suffix : Option Prim) (isFloat : Bool)
    | numOp (pos : Pos) (op : NumOp) (lhs : Expr) (rhs : Option Expr)
    | builtinOp (pos : Pos) (op : BuiltinOp) (args : List Expr)
    | paren (pos : Pos) (inner : Expr)
    | block (pos : Pos) (stmts : List Stmt) (tail : Option Expr)
    | ifE (pos : Pos) (cond : Expr) (thenB : Expr) (elseB : Option Expr)
    | matchE (pos : Pos) (scrutinee : Expr) (arms : List Arm)
    | loopE (pos : Pos) (label : Pos) (body : Expr)
    | breakE (pos : Pos) (label : Option Pos) (value : Option Expr)
    | arrayE (pos : Pos) (elems : List Expr)
    | repeatE (pos : Pos) (elem : Expr) (count : CTm)
    | tupleE (pos : Pos) (elems : List Expr)
    | structE (pos : Pos) (decl : DeclId) (typeArgs : List Ty)
        (fields : List FieldInit)
    | enumE (pos : Pos) (decl : DeclId) (variant : NameId) (typeArgs : List Ty)
        (fields : List FieldInit)
    | fieldE (pos : Pos) (recv : Expr) (name : NameId)
    | indexE (pos : Pos) (recv : Expr) (idx : Expr)
    | addrE (pos : Pos) (operand : Expr)
    | derefE (pos : Pos) (operand : Expr)
    | castE (pos : Pos) (operand : Expr) (target : Ty)
    | fnItem (pos : Pos) (decl : DeclId)
    | callE (pos : Pos) (callee : NameId) (typeArgs : List Ty) (args : List Expr)
    | methodE (pos : Pos) (recv : Expr) (name : NameId) (traitSel : Option DeclId)
        (typeArgs : List Ty) (args : List Expr)
    | closureE (pos : Pos) (params : List Ty) (result : Option Ty)
        (captures : List Capture) (body : Expr)
    | panicE (pos : Pos)

  /-- Statements of a block. -/
  private inductive Stmt where
    | letBind (pos : Pos) (id : BindingId) (annotation : Option Ty) (init : Expr)
    | assign (pos : Pos) (target : Expr) (value : Expr)
    | exprStmt (pos : Pos) (expr : Expr)
    | returnStmt (pos : Pos) (value : Option Expr)
    | deferStmt (pos : Pos) (expr : Expr)

  /-- One match arm. -/
  private inductive Arm where
    | mk (pattern : Pattern) (body : Expr)

  /-- One named field initializer in source evaluation order. -/
  private inductive FieldInit where
    | mk (name : NameId) (value : Expr)

  /-- One closure capture initializer. -/
  private inductive Capture where
    | mk (binding : BindingId) (value : Expr)
end

/-- Generic parameter with an optional declaration default (template). -/
private inductive GenericParam where
  | ty (name : NameId) (default : Option Ty)
  | const (name : NameId) (default : Option CTm)

/-- Value parameter of a function or method (template pattern). -/
private structure ValueParam where
  name : Option NameId
  pattern : Ty

/-- Struct field declaration (template pattern). -/
private structure FieldDecl where
  name : NameId
  pattern : Ty

/-- Enum variant declaration. -/
private structure VariantDecl where
  name : NameId
  fields : List FieldDecl

/-- Trait method signature (template patterns; `self` denotes the receiver). -/
private structure MethodSig where
  name : NameId
  generics : List GenericParam
  params : List ValueParam
  result : Ty

/-- Trait declaration. -/
private structure TraitDecl where
  id : DeclId
  name : NameId
  generics : List GenericParam
  assoc : List (NameId × Option Ty)
  methods : List MethodSig

/-- Trait bound or condition `target: trait<args>` with optional output bindings. -/
private structure TraitBound where
  target : Ty
  traitId : DeclId
  args : List Ty
  bindings : List (NameId × Ty)

/-- Implementation declaration, inherent when `traitId` is `none`. -/
private structure ImplDecl where
  id : DeclId
  generics : List GenericParam
  target : Ty
  traitId : Option DeclId
  traitArgs : List Ty
  conditions : List TraitBound
  assoc : List (NameId × Ty)
  methods : List MethodSig

/-- Function declaration. -/
private structure FunctionDecl where
  id : DeclId
  name : NameId
  generics : List GenericParam
  params : List ValueParam
  result : Ty

/-- Struct declaration. -/
private structure StructDecl where
  id : DeclId
  name : NameId
  generics : List GenericParam
  fields : List FieldDecl

/-- Enum declaration. -/
private structure EnumDecl where
  id : DeclId
  name : NameId
  generics : List GenericParam
  variants : List VariantDecl

/-- Typed constant declaration. -/
private structure ConstantDecl where
  id : DeclId
  name : NameId
  ty : Ty

/-- A declaration in the fixed environment. -/
private inductive Decl where
  | fn (d : FunctionDecl)
  | struct (d : StructDecl)
  | enum (d : EnumDecl)
  | trait (d : TraitDecl)
  | impl (d : ImplDecl)
  | constant (d : ConstantDecl)

/-- Declaration identity of any declaration form. -/
private def Decl.id : Decl → DeclId
  | .fn d => d.id
  | .struct d => d.id
  | .enum d => d.id
  | .trait d => d.id
  | .impl d => d.id
  | .constant d => d.id

/-- The fixed resolved environment: declarations, pointer mode, and visibility
facts.  Receiver relationships, trait legality and signatures are derived from
the declarations by the resolution rules. -/
private structure Env where
  decls : List Decl
  mode : PtrMode
  visible : DeclId → Bool

/-- Observable conversion kinds. -/
private inductive ConvKind where
  | identity
  | decay
  | arrayView
  | fatSlice
  | refFormation
  | traitObject
  | fnPointer
  | deref
  deriving DecidableEq, Repr

/-- Observable check kinds, ordered in the action tree. -/
private inductive CheckKind where
  | arrayRange
  | arrayValidity
  | referenceSpan
  | objectSafety
  | visibility
  | traitUnique
  | numericRange
  | functionSignature
  | derefPath
  | castCheck
  deriving DecidableEq, Repr

/-- Ordered checks and static length required by each conversion kind. -/
private def ConvChecks : ConvKind → List CheckKind → Option CTm → Prop
  | .identity, _, _ => True
  | .decay, cs, l => cs = [] ∧ l = none
  | .arrayView, cs, _ => cs = [] ∨ cs = [.arrayRange, .arrayValidity]
  | .fatSlice, cs, l => cs = [] ∧ l = none
  | .deref, cs, l => cs = [.derefPath] ∧ l = none
  | .refFormation, cs, l => cs = [.referenceSpan] ∧ l = none
  | .traitObject, cs, l =>
      cs = [.visibility, .objectSafety, .traitUnique] ∧ l = none
  | .fnPointer, cs, l => cs = [.functionSignature] ∧ l = none

/-- One conversion at a source position, with source and target types, static
length when known, its ordered checks, its receiving origin, and the
target-authorization evidence carried by construction.  The proof fields are
propositional and therefore not observable: two conversions with the same
observable fields agree. -/
private structure Conversion where
  pos : Pos
  source : Ty
  target : Ty
  kind : ConvKind
  staticLength : Option CTm
  checks : List CheckKind
  origin : Origin
  auth : Auth
  authAllowed : auth = .allowed
  originRooted : origin.Rooted
  checksOK : ConvChecks kind checks staticLength

/-- Receiver adjustment information for a method call action. -/
private structure ReceiverInfo where
  steps : Nat
  fromTy : Ty
  toTy : Ty

/-- Observable action-tree node kinds. -/
private inductive ActKind where
  | var | constRef | numLit | numOp | builtinOp
  | paren | block | ifE | matchE | loopE | breakE
  | arrayE | repeatE | tupleE | structE | enumE
  | fieldE | indexE | addrE | derefE | castE | fnItem
  | callE | methodE | closureE | panicE
  | letBind | assign | exprStmt | returnStmt | deferStmt
  deriving DecidableEq, Repr

/-- An observable action-tree node.

The tree records delivered types, declaration/impl/instance choices, literal
typings, receiver adjustments, conversions with their source/target types and
checks, branch structure, bindings of closed statements and cleanup positions.
Temporary variable identities are absent; conversion proof fields are
propositional and therefore unobservable. -/
private inductive ActNode where
  | mk (pos : Pos) (kind : ActKind)
      (synthTy : Option Ty) (resultTy : Ty)
      (conv : Option Conversion) (nodeChecks : List CheckKind)
      (decl : Option DeclId) (impl : Option DeclId)
      (typeArgs : List Ty) (constArgs : List CTm)
      (receiver : Option ReceiverInfo)
      (numericTy : Option Prim)
      (binding : Option (BindingId × Ty))
      (loopLabel : Option Pos)
      (round : Nat) (priorityDistance : Nat) (category : Nat)
      (ranks : List Nat)
      (children : List ActNode) (cleanups : List ActNode)

/-- Numeric literal constraint recorded by a derivation. -/
private inductive NumLit where
  | unsuffixed (v : VarId) (value : Int) (isFloat : Bool)
  | suffixed (p : Prim) (value : Int) (isFloat : Bool)

/-- One non-default equality generated by a derivation. -/
private inductive Eqn where
  | ty (a b : Ty)
  | ctm (a b : CTm)

/-- Generic binding of one declaration instantiation, used for declaration
defaults applied at closure.  Fixed parameters are baked into instantiated
patterns and are not recorded here. -/
private inductive GenBinding where
  | tyVar (idx : Nat) (varId : VarId) (default : Option Ty)
  | ctmVar (idx : Nat) (cvarId : CVarId) (default : Option CTm)

/-- One declaration instantiation whose whole type list was omitted: defaults
may be applied to still-undetermined parameters at closure. -/
private structure Inst where
  decl : DeclId
  pos : Pos
  tag : VarTag
  depth : Nat
  generics : List GenBinding

/-- The accumulated result of one typing judgment. -/
private inductive Step where
  | mk (ty : Ty) (act : ActNode)
      (eqs : List Eqn) (numLits : List NumLit)
      (insts : List Inst)
      (tyVars : List VarId) (cVars : List CVarId)
      (authEvents : List (VarId × Auth))

/-- A substitution of local type and constant variables by ground values. -/
private structure Eval where
  ty : VarId → Ty
  ctm : CVarId → Nat

/-- Apply a substitution to a compile-time constant. -/
private def Eval.applyCtm (E : Eval) : CTm → CTm
  | .lit n => .lit n
  | .var c => .lit (E.ctm c)
  | .param d i => .param d i

/-- Ground compile-time constants contain no unresolved local variable. -/
private def CTm.ground : CTm → Prop
  | .lit _ => True
  | .var _ => False
  | .param _ _ => False

mutual
  /-- Apply a substitution to a type. -/
  private def Eval.applyTy (E : Eval) : Ty → Ty
    | .base p => .base p
    | .rigid d i => .rigid d i
    | .self => .self
    | .mvar v => E.ty v
    | .array e l => .array (E.applyTy e) (E.applyCtm l)
    | .slice e => .slice (E.applyTy e)
    | .ptr e => .ptr (E.applyTy e)
    | .ref e => .ref (E.applyTy e)
    | .tuple es => .tuple (E.applyTys es)
    | .func ps r => .func (E.applyTys ps) (E.applyTy r)
    | .nominal d as cs => .nominal d (E.applyTys as) (E.applyCtms cs)
    | .traitObj d as bs =>
        .traitObj d (E.applyTys as) (E.applyBindings bs)
    | .fnItem d => .fnItem d
    | .proj recv t item as =>
        .proj (E.applyTy recv) t item (E.applyTys as)
    | .never => .never

  private def Eval.applyTys (E : Eval) : List Ty → List Ty
    | [] => []
    | t :: ts => E.applyTy t :: E.applyTys ts

  private def Eval.applyCtms (E : Eval) : List CTm → List CTm
    | [] => []
    | c :: cs => E.applyCtm c :: E.applyCtms cs

  private def Eval.applyBindings (E : Eval) :
      List (NameId × Ty) → List (NameId × Ty)
    | [] => []
    | (n, t) :: rest => (n, E.applyTy t) :: E.applyBindings rest
end

mutual
  /-- Ground types contain no unresolved local type variable. -/
  private def Ty.ground : Ty → Prop
    | .base _ => True
    | .rigid _ _ => True
    | .self => True
    | .mvar _ => False
    | .array e l => Ty.ground e ∧ CTm.ground l
    | .slice e => Ty.ground e
    | .ptr e => Ty.ground e
    | .ref e => Ty.ground e
    | .tuple es => Tys.ground es
    | .func ps r => Tys.ground ps ∧ Ty.ground r
    | .nominal _ as cs => Tys.ground as ∧ CTms.ground cs
    | .traitObj _ as bs => Tys.ground as ∧ Bindings.ground bs
    | .fnItem _ => True
    | .proj recv _ _ as => Ty.ground recv ∧ Tys.ground as
    | .never => True

  private def Tys.ground : List Ty → Prop
    | [] => True
    | t :: ts => Ty.ground t ∧ Tys.ground ts

  private def CTms.ground : List CTm → Prop
    | [] => True
    | c :: cs => CTm.ground c ∧ CTms.ground cs

  private def Bindings.ground : List (NameId × Ty) → Prop
    | [] => True
    | (_, t) :: rest => Ty.ground t ∧ Bindings.ground rest
end

/-- An evaluation is ground when it maps every local type variable to a ground
type. -/
private def Eval.Ground (E : Eval) : Prop := ∀ v, Ty.ground (E.ty v)

/-- Position of a child selected by index. -/
private def Pos.child (p : Pos) (i : Nat) : Pos := p ++ [i]

end YianTypeSystem
