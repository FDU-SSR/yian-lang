module

/-!
# Frontend permission boundary

Model of package ownership, restricted-operation scanning, declaration
visibility, FFI contexts, derivations and internal lowering events for the
native `yianc` frontend.

Identifiers in the model are abstract codes: `PackageName`, `LocKey` and the
unit/declaration identifiers distinguish package identity from source paths.
All declarations in this module are private.
-/

namespace YianSafety

/-! ## Graph ownership and source permissions -/

private abbrev PackageId := Nat
private abbrev PackageName := Nat
private abbrev LocKey := Nat
private abbrev UnitId := Nat
private abbrev DeclId := Nat

private structure Permissions where
  restricted : Bool
  ffi : Bool
  deriving DecidableEq

private def noPermissions : Permissions :=
  { restricted := false, ffi := false }

private structure Package where
  name : PackageName
  allowsRestricted : Bool
  allowsFfi : Bool
  dependencies : List PackageId
  entry : Option LocKey
  deriving DecidableEq

private structure Graph where
  package : PackageId → Option Package
  locationOwner : LocKey → Option PackageId
  unitLocation : UnitId → Option LocKey

private structure WellFormed (g : Graph) : Prop where
  owner_exists : ∀ {loc pid}, g.locationOwner loc = some pid →
    ∃ p, g.package pid = some p
  name_unique : ∀ {p q pkp pkq},
    g.package p = some pkp → g.package q = some pkq →
    pkp.name = pkq.name → p = q

private def packagePermissions (p : Package) : Permissions :=
  { restricted := p.allowsRestricted, ffi := p.allowsFfi }

private def permissionsAtLocation (g : Graph) (loc : LocKey) : Permissions :=
  match g.locationOwner loc with
  | none => noPermissions
  | some pid =>
      match g.package pid with
      | none => noPermissions
      | some p => packagePermissions p

private def permissionsOfUnit (g : Graph) (u : UnitId) : Permissions :=
  match g.unitLocation u with
  | none => noPermissions
  | some loc => permissionsAtLocation g loc

private def packageOfUnit (g : Graph) (u : UnitId) : Option PackageId :=
  match g.unitLocation u with
  | none => none
  | some loc => g.locationOwner loc

private theorem owner_unique {g : Graph} {loc : LocKey} {p q : PackageId}
    (hp : g.locationOwner loc = some p) (hq : g.locationOwner loc = some q) :
    p = q := by
  rw [hp] at hq
  exact Option.some.inj hq

private theorem owner_exists_of_owned (hg : WellFormed g) {loc : LocKey}
    {pid : PackageId} (h : g.locationOwner loc = some pid) :
    ∃ p, g.package pid = some p :=
  hg.owner_exists h

private theorem no_owner_permissions {g : Graph} {loc : LocKey}
    (h : g.locationOwner loc = none) :
    permissionsAtLocation g loc = noPermissions := by
  simp [permissionsAtLocation, h, noPermissions]

private theorem unregistered_unit_permissions {g : Graph} {u : UnitId}
    (h : g.unitLocation u = none) :
    permissionsOfUnit g u = noPermissions := by
  simp [permissionsOfUnit, h, noPermissions]

private theorem unit_owner_none_permissions {g : Graph} {u : UnitId} {loc : LocKey}
    (hu : g.unitLocation u = some loc) (ho : g.locationOwner loc = none) :
    permissionsOfUnit g u = noPermissions := by
  simp [permissionsOfUnit, hu, permissionsAtLocation, ho, noPermissions]

private theorem unit_permissions_owner {g : Graph} {u : UnitId} {loc : LocKey}
    {pid : PackageId} {p : Package}
    (hu : g.unitLocation u = some loc)
    (ho : g.locationOwner loc = some pid)
    (hp : g.package pid = some p) :
    permissionsOfUnit g u = packagePermissions p := by
  simp [permissionsOfUnit, hu, permissionsAtLocation, ho, hp, packagePermissions]

private theorem permissions_owner_consistent {g : Graph} {u : UnitId} {loc : LocKey}
    {pid : PackageId} {p : Package}
    (hu : g.unitLocation u = some loc)
    (ho : g.locationOwner loc = some pid)
    (hp : g.package pid = some p) :
    permissionsOfUnit g u =
      { restricted := p.allowsRestricted, ffi := p.allowsFfi } := by
  simpa [packagePermissions] using unit_permissions_owner hu ho hp

private theorem same_name_owner_same_package (hg : WellFormed g)
    {l1 l2 : LocKey} {p1 p2 : PackageId} {pk1 pk2 : Package}
    (_h1 : g.locationOwner l1 = some p1)
    (_h2 : g.locationOwner l2 = some p2)
    (hp1 : g.package p1 = some pk1)
    (hp2 : g.package p2 = some pk2)
    (hname : pk1.name = pk2.name) :
    p1 = p2 :=
  hg.name_unique hp1 hp2 hname

/-- Unit permissions come only from the current owner package's two flags. -/
private theorem permissions_local {g g' : Graph} {u : UnitId} {loc : LocKey}
    {pid : PackageId} {p p' : Package}
    (hu : g.unitLocation u = some loc)
    (hu' : g'.unitLocation u = some loc)
    (ho : g.locationOwner loc = some pid)
    (ho' : g'.locationOwner loc = some pid)
    (hp : g.package pid = some p)
    (hp' : g'.package pid = some p')
    (hrestricted : p'.allowsRestricted = p.allowsRestricted)
    (hffi : p'.allowsFfi = p.allowsFfi) :
    permissionsOfUnit g u = permissionsOfUnit g' u := by
  have h1 := permissions_owner_consistent hu ho hp
  have h2 := permissions_owner_consistent hu' ho' hp'
  rw [h1, h2, hrestricted, hffi]

private def Graph.setPackageDependencies (g : Graph) (pid : PackageId)
    (deps : List PackageId) : Graph :=
  { g with
    package := fun i =>
      if i = pid then
        match g.package i with
        | none => none
        | some p => some { p with dependencies := deps }
      else
        g.package i }

private theorem setPackageDependencies_owner (g : Graph) (pid : PackageId)
    (deps : List PackageId) :
    (g.setPackageDependencies pid deps).locationOwner = g.locationOwner := rfl

private theorem setPackageDependencies_unitLocation (g : Graph) (pid : PackageId)
    (deps : List PackageId) :
    (g.setPackageDependencies pid deps).unitLocation = g.unitLocation := rfl

private theorem setPackageDependencies_package_self {g : Graph} {pid : PackageId}
    {p : Package} (hp : g.package pid = some p) (deps : List PackageId) :
    (g.setPackageDependencies pid deps).package pid =
      some { p with dependencies := deps } := by
  simp [Graph.setPackageDependencies, hp]

private theorem permissions_ignore_dependency_change {g : Graph}
    {u : UnitId} {loc : LocKey} {pid : PackageId} {p : Package}
    (hu : g.unitLocation u = some loc)
    (ho : g.locationOwner loc = some pid)
    (hp : g.package pid = some p)
    (deps : List PackageId) :
    permissionsOfUnit (g.setPackageDependencies pid deps) u =
      permissionsOfUnit g u := by
  have howner := setPackageDependencies_owner g pid deps
  have hunit := setPackageDependencies_unitLocation g pid deps
  have hp' := setPackageDependencies_package_self hp deps
  have h := permissions_local (g := g.setPackageDependencies pid deps) (g' := g)
    (u := u) (loc := loc) (pid := pid) (p := { p with dependencies := deps }) (p' := p)
    (by simpa [hunit] using hu) hu
    (by simpa [howner] using ho) ho
    hp' hp rfl rfl
  exact h

/-- Dependency edges gate package lookups; the ownerless lookup branch still
does not grant source permissions. -/
private def importsAllowed (g : Graph) (importer : Option PackageId)
    (targetPkg : PackageId) : Bool :=
  match importer with
  | none => (g.package targetPkg).isSome
  | some pid =>
      match g.package pid with
      | none => false
      | some p => decide (pid = targetPkg ∨ targetPkg ∈ p.dependencies)

private inductive DependencyAllowed (g : Graph) : Option PackageId → PackageId → Prop where
  | ownerless {targetPkg} : (∃ p, g.package targetPkg = some p) →
      DependencyAllowed g none targetPkg
  | same {pid p} : g.package pid = some p →
      DependencyAllowed g (some pid) pid
  | dependency {pid p targetPkg} : g.package pid = some p →
      targetPkg ∈ p.dependencies →
      DependencyAllowed g (some pid) targetPkg

private theorem importsAllowed_sound {g : Graph} {importer : Option PackageId}
    {targetPkg : PackageId} (h : importsAllowed g importer targetPkg = true) :
    DependencyAllowed g importer targetPkg := by
  cases importer with
  | none =>
      simp [importsAllowed] at h
      cases hpk : g.package targetPkg with
      | none => simp [hpk] at h
      | some p => exact DependencyAllowed.ownerless ⟨p, hpk⟩
  | some pid =>
      cases hpk : g.package pid with
      | none => simp [importsAllowed, hpk] at h
      | some p =>
          simp [importsAllowed, hpk] at h
          rcases h with hsame | hmem
          · subst hsame
            exact DependencyAllowed.same hpk
          · exact DependencyAllowed.dependency hpk hmem

private theorem ownerless_import_lookup_no_permission {g : Graph} {u : UnitId}
    {loc : LocKey} {targetPkg : PackageId} {p : Package}
    (hu : g.unitLocation u = some loc)
    (ho : g.locationOwner loc = none)
    (hp : g.package targetPkg = some p) :
    importsAllowed g none targetPkg = true ∧ permissionsOfUnit g u = noPermissions := by
  constructor
  · simp [importsAllowed, hp]
  · exact unit_owner_none_permissions hu ho

/-! ## Abstract identities, prelude table and witness graph -/

/-- Witness graph used by the accepted program:
* 1 = user package U (no restricted/FFI permission), entry location 102,
  depending on packages 2 and 5
* 2 = trusted package T (both permissions)
* 3 = restricted-only package R
* 4 = FFI-only package F
* 5 = standard package std (name 90, both permissions); unit 8 maps to
  location 511 owned by package 5
Locations use symbolic integer keys: 101 `user/lib/request.an` (U),
102 `user/src/main.an` (U), 103 `user/src/alias.an` (U), 201/202 locations of
trusted package T, 301 restricted-only R, 401 FFI-only F, 511 std. -/
private def stdPackageName : PackageName := 90

/-- Static counterpart of the thirteen `(module, symbol)` entries in
`yianc/src/analysis/resolution/imports.an` `inject_prelude`: `Option`, `Result`,
`Vec`, `String`, `Range`, `Ordering`, `Clone`, `Ptr`, `Slice`, `Array`,
`Never`, `Drop`, `exit`.  Module locations and symbol keys are named for the
source module and symbol; only equality of the abstract keys is observed. -/
private def preludeCoreOption : LocKey := 511
private def preludeCoreResult : LocKey := 512
private def preludeCoreVec : LocKey := 513
private def preludeCoreString : LocKey := 514
private def preludeCoreRange : LocKey := 515
private def preludeCoreOps : LocKey := 516
private def preludeCoreClone : LocKey := 517
private def preludeCoreBuiltinTypes : LocKey := 518
private def preludeCoreDrop : LocKey := 519
private def preludeCoreEnv : LocKey := 520

private def preludeSymOption : Nat := 1
private def preludeSymResult : Nat := 2
private def preludeSymVec : Nat := 3
private def preludeSymString : Nat := 4
private def preludeSymRange : Nat := 5
private def preludeSymOrdering : Nat := 6
private def preludeSymClone : Nat := 7
private def preludeSymPtr : Nat := 8
private def preludeSymSlice : Nat := 9
private def preludeSymArray : Nat := 10
private def preludeSymNever : Nat := 11
private def preludeSymDrop : Nat := 12
private def preludeSymExit : Nat := 13

private def preludeEntries : List (LocKey × Nat) :=
  [(preludeCoreOption, preludeSymOption),
   (preludeCoreResult, preludeSymResult),
   (preludeCoreVec, preludeSymVec),
   (preludeCoreString, preludeSymString),
   (preludeCoreRange, preludeSymRange),
   (preludeCoreOps, preludeSymOrdering),
   (preludeCoreClone, preludeSymClone),
   (preludeCoreBuiltinTypes, preludeSymPtr),
   (preludeCoreBuiltinTypes, preludeSymSlice),
   (preludeCoreBuiltinTypes, preludeSymArray),
   (preludeCoreBuiltinTypes, preludeSymNever),
   (preludeCoreDrop, preludeSymDrop),
   (preludeCoreEnv, preludeSymExit)]

private def demoPackage : PackageId → Option Package
  | 1 => some { name := 10, allowsRestricted := false, allowsFfi := false,
                dependencies := [2, 5], entry := some 102 }
  | 2 => some { name := 20, allowsRestricted := true, allowsFfi := true,
                dependencies := [], entry := none }
  | 3 => some { name := 30, allowsRestricted := true, allowsFfi := false,
                dependencies := [], entry := none }
  | 4 => some { name := 40, allowsRestricted := false, allowsFfi := true,
                dependencies := [], entry := none }
  | 5 => some { name := 90, allowsRestricted := true, allowsFfi := true,
                dependencies := [], entry := none }
  | _ => none

private def demoOwner : LocKey → Option PackageId
  | 101 => some 1
  | 102 => some 1
  | 103 => some 1
  | 201 => some 2
  | 202 => some 2
  | 301 => some 3
  | 401 => some 4
  | 511 => some 5
  | _ => none

private def demoUnitLocation : UnitId → Option LocKey
  | 0 => some 102
  | 1 => some 101
  | 2 => some 103
  | 3 => some 201
  | 4 => some 202
  | 5 => some 301
  | 6 => some 401
  | 7 => some 900
  | 8 => some 511
  | _ => none

private def demoGraph : Graph := {
  package := demoPackage
  locationOwner := demoOwner
  unitLocation := demoUnitLocation }

/-! ## Restricted builtin classification -/

private inductive BuiltinKind where
  | SizeOf | AlignOf | Implements
  | Undef | Dangling | BitCast | Alloc | Realloc
  | Panic | RuntimeFail | AssumeInit | MemCopy
  | SliceFromParts | SliceRange | SliceGetPtr | SliceGetLen
  | StrFromParts | StrGetPtr | StrGetLen | ArgBytes
  | FfiAddr | FfiParts | FfiNull | FfiPtrCast
  | Append | Write | Print | Println | Eprint | Eprintln
  deriving DecidableEq

private def unrestrictedKinds : List BuiltinKind :=
  [BuiltinKind.SizeOf, BuiltinKind.AlignOf, BuiltinKind.Implements,
   BuiltinKind.Panic, BuiltinKind.RuntimeFail, BuiltinKind.Append,
   BuiltinKind.Write, BuiltinKind.Print, BuiltinKind.Println,
   BuiltinKind.Eprint, BuiltinKind.Eprintln]

private def ffiKinds : List BuiltinKind :=
  [BuiltinKind.FfiAddr, BuiltinKind.FfiParts,
   BuiltinKind.FfiNull, BuiltinKind.FfiPtrCast]

private def restrictedKinds : List BuiltinKind :=
  [BuiltinKind.Undef, BuiltinKind.Dangling, BuiltinKind.BitCast,
   BuiltinKind.Alloc, BuiltinKind.Realloc,
   BuiltinKind.AssumeInit, BuiltinKind.MemCopy, BuiltinKind.SliceFromParts,
   BuiltinKind.SliceRange, BuiltinKind.SliceGetPtr, BuiltinKind.SliceGetLen,
   BuiltinKind.StrFromParts, BuiltinKind.StrGetPtr, BuiltinKind.StrGetLen,
   BuiltinKind.ArgBytes]

private def allBuiltinKinds : List BuiltinKind :=
  unrestrictedKinds ++ ffiKinds ++ restrictedKinds

private def BuiltinKind.isRestricted : BuiltinKind → Bool
  | .Undef | .Dangling | .BitCast | .Alloc | .Realloc
  | .AssumeInit | .MemCopy | .SliceFromParts | .SliceRange
  | .SliceGetPtr | .SliceGetLen | .StrFromParts | .StrGetPtr
  | .StrGetLen | .ArgBytes => true
  | _ => false

private def BuiltinKind.isFfiBuiltin : BuiltinKind → Bool
  | .FfiAddr | .FfiParts | .FfiNull | .FfiPtrCast => true
  | _ => false

private def BuiltinKind.isUnrestricted : BuiltinKind → Bool
  | .SizeOf | .AlignOf | .Implements | .Panic | .RuntimeFail | .Append
  | .Write | .Print | .Println | .Eprint | .Eprintln => true
  | _ => false

private theorem builtin_partition :
    unrestrictedKinds.length = 11 ∧
    ffiKinds.length = 4 ∧
    restrictedKinds.length = 15 ∧
    allBuiltinKinds.length = 30 ∧
    (∀ k : BuiltinKind, k ∈ allBuiltinKinds) ∧
    (∀ k : BuiltinKind,
      (k.isRestricted = true ↔ k ∈ restrictedKinds) ∧
      (k.isFfiBuiltin = true ↔ k ∈ ffiKinds) ∧
      (k.isUnrestricted = true ↔ k ∈ unrestrictedKinds)) ∧
    (∀ k : BuiltinKind,
      (k ∈ unrestrictedKinds ∨ k ∈ ffiKinds ∨ k ∈ restrictedKinds) ∧
      ¬ (k ∈ unrestrictedKinds ∧ k ∈ ffiKinds) ∧
      ¬ (k ∈ unrestrictedKinds ∧ k ∈ restrictedKinds) ∧
      ¬ (k ∈ ffiKinds ∧ k ∈ restrictedKinds)) := by
  refine ⟨rfl, rfl, rfl, rfl, ?_, ?_, ?_⟩
  · intro k
    cases k <;> simp [allBuiltinKinds, unrestrictedKinds, ffiKinds, restrictedKinds]
  · intro k
    cases k <;> simp [BuiltinKind.isRestricted, BuiltinKind.isFfiBuiltin,
      BuiltinKind.isUnrestricted, unrestrictedKinds, ffiKinds, restrictedKinds]
  · intro k
    cases k <;> simp [unrestrictedKinds, ffiKinds, restrictedKinds]

/-! ## Expressions, restrictions and first rejection -/

private inductive AccessMode where
  | pub
  | priv
  | pkg
  deriving DecidableEq

private inductive DeclKind where
  | function
  | constant
  | typeAlias
  | structType
  | enumType
  | traitDecl
  | field
  | method
  | traitMethod
  | externFn
  | opaqueType
  deriving DecidableEq

private structure Decl where
  id : DeclId
  loc : Nat
  unit : UnitId
  symbolName : Nat
  kind : DeclKind
  access : AccessMode
  generic : Bool
  ffiOnly : Bool
  isFfi : Bool
  exposesCAbi : Bool
  deriving DecidableEq

private inductive RefUse where
  | value
  | call
  | methodStatic
  | methodInstance
  | fieldRead
  | fieldWrite
  | fieldConstruct
  | typeUse
  | constantUse
  | externCall
  | functionValue
  | importSymbol
  deriving DecidableEq

private inductive RefRoute where
  | direct
  | explicitImport
  | aliasImport
  | prelude
  | propagation
  | recipeFree
  | functionValuePath
  deriving DecidableEq

private inductive ValueShape where
  | slice
  | pointer
  | integer
  | u64Range
  | other
  deriving DecidableEq

private inductive Expr where
  | leaf (loc : Nat) : Expr
  | builtin (loc : Nat) (kind : BuiltinKind) (args : List Expr) : Expr
  | access (loc : Nat) (target : DeclId) (use : RefUse) (route : RefRoute)
      (args : List Expr) : Expr
  | condition (loc : Nat) (comptime : Bool) (chosen : Bool)
      (cond thenBranch elseBranch : Expr) : Expr
  | callableBody (loc : Nat) (decl : DeclId) (selected : Bool) (body : Expr) : Expr
  | seq (nodes : List Expr) : Expr
  | indexExpr (loc : Nat) (receiverShape indexShape : ValueShape)
      (receiver index : Expr) : Expr
  | dynValue (loc : Nat) (elementShape : ValueShape) (initial : Expr) : Expr
  | dynBuffer (loc : Nat) (elementShape : ValueShape) (count : Expr) (element : Expr) : Expr
  | formatSite (loc : Nat) (args : List Expr) : Expr
  | sequencePattern (loc : Nat) (shape : ValueShape) (subject : Expr) : Expr

private abbrev CheckResult := Option Unit

private structure RawRestrictedOccurrence where
  unit : UnitId
  loc : Nat
  kind : BuiltinKind
  deriving DecidableEq

/-- Independent declarative occurrence relation for restricted builtins.  Every
expression constructor has an explicit rule; it does not reuse the executable
scanner's traversal or list construction. -/
private inductive OccursRestricted (u : UnitId) :
    Expr → RawRestrictedOccurrence → Prop where
  | builtin {loc kind args} (h : kind.isRestricted = true) :
      OccursRestricted u (.builtin loc kind args)
        { unit := u, loc := loc, kind := kind }
  | builtinArg {loc kind args arg occ} (hmem : arg ∈ args)
      (ho : OccursRestricted u arg occ) :
      OccursRestricted u (.builtin loc kind args) occ
  | accessArg {loc target use route args arg occ} (hmem : arg ∈ args)
      (ho : OccursRestricted u arg occ) :
      OccursRestricted u (.access loc target use route args) occ
  | cond {loc comptime chosen cond thenBranch elseBranch occ}
      (ho : OccursRestricted u cond occ) :
      OccursRestricted u (.condition loc comptime chosen cond thenBranch elseBranch) occ
  | thenBranch {loc comptime chosen cond thenBranch elseBranch occ}
      (ho : OccursRestricted u thenBranch occ) :
      OccursRestricted u (.condition loc comptime chosen cond thenBranch elseBranch) occ
  | elseBranch {loc comptime chosen cond thenBranch elseBranch occ}
      (ho : OccursRestricted u elseBranch occ) :
      OccursRestricted u (.condition loc comptime chosen cond thenBranch elseBranch) occ
  | callableBody {loc decl selected body occ}
      (ho : OccursRestricted u body occ) :
      OccursRestricted u (.callableBody loc decl selected body) occ
  | seq {nodes arg occ} (hmem : arg ∈ nodes)
      (ho : OccursRestricted u arg occ) :
      OccursRestricted u (.seq nodes) occ
  | indexReceiver {loc receiverShape indexShape receiver index occ}
      (ho : OccursRestricted u receiver occ) :
      OccursRestricted u (.indexExpr loc receiverShape indexShape receiver index) occ
  | indexIndex {loc receiverShape indexShape receiver index occ}
      (ho : OccursRestricted u index occ) :
      OccursRestricted u (.indexExpr loc receiverShape indexShape receiver index) occ
  | dynValueArg {loc elementShape initial occ}
      (ho : OccursRestricted u initial occ) :
      OccursRestricted u (.dynValue loc elementShape initial) occ
  | dynBufferCount {loc elementShape count element occ}
      (ho : OccursRestricted u count occ) :
      OccursRestricted u (.dynBuffer loc elementShape count element) occ
  | dynBufferElement {loc elementShape count element occ}
      (ho : OccursRestricted u element occ) :
      OccursRestricted u (.dynBuffer loc elementShape count element) occ
  | formatArg {loc args arg occ} (hmem : arg ∈ args)
      (ho : OccursRestricted u arg occ) :
      OccursRestricted u (.formatSite loc args) occ
  | sequenceSubject {loc shape subject occ}
      (ho : OccursRestricted u subject occ) :
      OccursRestricted u (.sequencePattern loc shape subject) occ

private def NoOccursRestricted (u : UnitId) (e : Expr) : Prop :=
  ∀ occ, ¬ OccursRestricted u e occ

private def NoOccursRestrictedList (u : UnitId) (xs : List Expr) : Prop :=
  ∀ x, x ∈ xs → NoOccursRestricted u x

mutual
  private def scanRestrictedExpr (u : UnitId) (e : Expr) :
      Option RawRestrictedOccurrence :=
    match e with
    | .leaf _ => none
    | .builtin loc kind args =>
        if kind.isRestricted then
          some { unit := u, loc := loc, kind := kind }
        else
          scanRestrictedList u args
    | .access _ _ _ _ args => scanRestrictedList u args
    | .condition _ _ _ cond thenBranch elseBranch =>
        match scanRestrictedExpr u cond with
        | some occ => some occ
        | none =>
            match scanRestrictedExpr u thenBranch with
            | some occ => some occ
            | none => scanRestrictedExpr u elseBranch
    | .callableBody _ _ _ body => scanRestrictedExpr u body
    | .seq nodes => scanRestrictedList u nodes
    | .indexExpr _ _ _ receiver index =>
        match scanRestrictedExpr u receiver with
        | some occ => some occ
        | none => scanRestrictedExpr u index
    | .dynValue _ _ initial => scanRestrictedExpr u initial
    | .dynBuffer _ _ count element =>
        match scanRestrictedExpr u count with
        | some occ => some occ
        | none => scanRestrictedExpr u element
    | .formatSite _ args => scanRestrictedList u args
    | .sequencePattern _ _ subject => scanRestrictedExpr u subject

  private def scanRestrictedList (u : UnitId) (xs : List Expr) :
      Option RawRestrictedOccurrence :=
    match xs with
    | [] => none
    | x :: rest =>
        match scanRestrictedExpr u x with
        | some occ => some occ
        | none => scanRestrictedList u rest
end

private def checkRestrictedExpr (allowed : Bool) (u : UnitId) (e : Expr) :
    CheckResult :=
  if allowed then
    none
  else
    match scanRestrictedExpr u e with
    | none => none
    | some _ => some ()

private theorem noOccursList_cons {u : UnitId} {x : Expr} {xs : List Expr} :
    NoOccursRestrictedList u (x :: xs) ↔
      NoOccursRestricted u x ∧ NoOccursRestrictedList u xs := by
  constructor
  · intro h
    refine ⟨?_, ?_⟩
    · intro occ ho
      exact h x List.mem_cons_self occ ho
    · intro y hy occ ho
      exact h y (List.mem_cons_of_mem x hy) occ ho
  · intro h y hy occ ho
    rcases List.mem_cons.mp hy with rfl | htail
    · exact h.1 occ ho
    · exact h.2 y htail occ ho

mutual
  /-- Without permission, the executable scanner succeeds exactly when no
  restricted builtin occurs anywhere in the expression, covering every
  constructor including unselected branches and nested arguments. -/
  private theorem scanRestrictedExpr_none_iff (u : UnitId) (e : Expr) :
      scanRestrictedExpr u e = none ↔ NoOccursRestricted u e := by
    cases e with
    | leaf loc =>
        constructor
        · intro _ occ ho; cases ho
        · intro _; rfl
    | builtin loc kind args =>
        cases hk : kind.isRestricted with
        | true =>
            constructor
            · intro h
              simp [scanRestrictedExpr, hk] at h
            · intro hno
              exact (hno { unit := u, loc := loc, kind := kind }
                (OccursRestricted.builtin hk)).elim
        | false =>
            have hstep : scanRestrictedExpr u (.builtin loc kind args) =
                scanRestrictedList u args := by
              simp [scanRestrictedExpr, hk]
            rw [hstep, scanRestrictedList_none_iff u args]
            constructor
            · intro hlist occ ho
              cases ho with
              | builtin h => simp [hk] at h
              | builtinArg hmem harg => exact hlist _ hmem occ harg
            · intro hno x hx occ hocc
              exact hno occ (OccursRestricted.builtinArg hx hocc)
    | access loc target use route args =>
        have hstep : scanRestrictedExpr u (.access loc target use route args) =
            scanRestrictedList u args := rfl
        rw [hstep, scanRestrictedList_none_iff u args]
        constructor
        · intro hlist occ ho
          cases ho with
          | accessArg hmem harg => exact hlist _ hmem occ harg
        · intro hno x hx occ hocc
          exact hno occ (OccursRestricted.accessArg hx hocc)
    | condition loc comptime chosen cond thenBranch elseBranch =>
        have hstep : scanRestrictedExpr u
            (.condition loc comptime chosen cond thenBranch elseBranch) =
            match scanRestrictedExpr u cond with
            | some occ => some occ
            | none =>
                match scanRestrictedExpr u thenBranch with
                | some occ => some occ
                | none => scanRestrictedExpr u elseBranch := rfl
        rw [hstep]
        cases hc : scanRestrictedExpr u cond with
        | some occ =>
            constructor
            · intro h; cases h
            · intro hno
              exfalso
              have hnc : ¬ NoOccursRestricted u cond := by
                intro h; rw [(scanRestrictedExpr_none_iff u cond).mpr h] at hc; cases hc
              apply hnc
              intro c hco
              exact hno c (OccursRestricted.cond hco)
        | none =>
            cases ht : scanRestrictedExpr u thenBranch with
            | some occ =>
                constructor
                · intro h; cases h
                · intro hno
                  exfalso
                  have hnt : ¬ NoOccursRestricted u thenBranch := by
                    intro h; rw [(scanRestrictedExpr_none_iff u thenBranch).mpr h] at ht; cases ht
                  apply hnt
                  intro t hto
                  exact hno t (OccursRestricted.thenBranch hto)
            | none =>
                have hnCond : NoOccursRestricted u cond :=
                  (scanRestrictedExpr_none_iff u cond).mp hc
                have hnThen : NoOccursRestricted u thenBranch :=
                  (scanRestrictedExpr_none_iff u thenBranch).mp ht
                rw [scanRestrictedExpr_none_iff u elseBranch]
                constructor
                · intro hnElse occ ho
                  cases ho with
                  | cond h => exact hnCond occ h
                  | thenBranch h => exact hnThen occ h
                  | elseBranch h => exact hnElse occ h
                · intro hno
                  intro occ ho
                  exact hno occ (OccursRestricted.elseBranch ho)
    | callableBody loc decl selected body =>
        have hstep : scanRestrictedExpr u (.callableBody loc decl selected body) =
            scanRestrictedExpr u body := rfl
        rw [hstep, scanRestrictedExpr_none_iff u body]
        constructor
        · intro hno occ ho
          cases ho with
          | callableBody h => exact hno occ h
        · intro hno occ ho
          exact hno occ (OccursRestricted.callableBody ho)
    | seq nodes =>
        have hstep : scanRestrictedExpr u (.seq nodes) =
            scanRestrictedList u nodes := rfl
        rw [hstep, scanRestrictedList_none_iff u nodes]
        constructor
        · intro hlist occ ho
          cases ho with
          | seq hmem harg => exact hlist _ hmem occ harg
        · intro hno x hx occ hocc
          exact hno occ (OccursRestricted.seq hx hocc)
    | indexExpr loc receiverShape indexShape receiver index =>
        have hstep : scanRestrictedExpr u
            (.indexExpr loc receiverShape indexShape receiver index) =
            match scanRestrictedExpr u receiver with
            | some occ => some occ
            | none => scanRestrictedExpr u index := rfl
        rw [hstep]
        cases hr : scanRestrictedExpr u receiver with
        | some occ =>
            constructor
            · intro h; cases h
            · intro hno
              exfalso
              have hnr : ¬ NoOccursRestricted u receiver := by
                intro h; rw [(scanRestrictedExpr_none_iff u receiver).mpr h] at hr; cases hr
              apply hnr
              intro r hro
              exact hno r (OccursRestricted.indexReceiver hro)
        | none =>
            have hnR : NoOccursRestricted u receiver :=
              (scanRestrictedExpr_none_iff u receiver).mp hr
            rw [scanRestrictedExpr_none_iff u index]
            constructor
            · intro hnI occ ho
              cases ho with
              | indexReceiver h => exact hnR occ h
              | indexIndex h => exact hnI occ h
            · intro hno
              intro occ ho
              exact hno occ (OccursRestricted.indexIndex ho)
    | dynValue loc elementShape initial =>
        have hstep : scanRestrictedExpr u (.dynValue loc elementShape initial) =
            scanRestrictedExpr u initial := rfl
        rw [hstep, scanRestrictedExpr_none_iff u initial]
        constructor
        · intro hno occ ho
          cases ho with
          | dynValueArg h => exact hno occ h
        · intro hno occ ho
          exact hno occ (OccursRestricted.dynValueArg ho)
    | dynBuffer loc elementShape count element =>
        have hstep : scanRestrictedExpr u (.dynBuffer loc elementShape count element) =
            match scanRestrictedExpr u count with
            | some occ => some occ
            | none => scanRestrictedExpr u element := rfl
        rw [hstep]
        cases hc : scanRestrictedExpr u count with
        | some occ =>
            constructor
            · intro h; cases h
            · intro hno
              exfalso
              have hnc : ¬ NoOccursRestricted u count := by
                intro h; rw [(scanRestrictedExpr_none_iff u count).mpr h] at hc; cases hc
              apply hnc
              intro c hco
              exact hno c (OccursRestricted.dynBufferCount hco)
        | none =>
            have hnC : NoOccursRestricted u count :=
              (scanRestrictedExpr_none_iff u count).mp hc
            rw [scanRestrictedExpr_none_iff u element]
            constructor
            · intro hnE occ ho
              cases ho with
              | dynBufferCount h => exact hnC occ h
              | dynBufferElement h => exact hnE occ h
            · intro hno
              intro occ ho
              exact hno occ (OccursRestricted.dynBufferElement ho)
    | formatSite loc args =>
        have hstep : scanRestrictedExpr u (.formatSite loc args) =
            scanRestrictedList u args := rfl
        rw [hstep, scanRestrictedList_none_iff u args]
        constructor
        · intro hlist occ ho
          cases ho with
          | formatArg hmem harg => exact hlist _ hmem occ harg
        · intro hno x hx occ hocc
          exact hno occ (OccursRestricted.formatArg hx hocc)
    | sequencePattern loc shape subject =>
        have hstep : scanRestrictedExpr u (.sequencePattern loc shape subject) =
            scanRestrictedExpr u subject := rfl
        rw [hstep, scanRestrictedExpr_none_iff u subject]
        constructor
        · intro hno occ ho
          cases ho with
          | sequenceSubject h => exact hno occ h
        · intro hno occ ho
          exact hno occ (OccursRestricted.sequenceSubject ho)

  private theorem scanRestrictedList_none_iff (u : UnitId) (xs : List Expr) :
      scanRestrictedList u xs = none ↔ NoOccursRestrictedList u xs := by
    cases xs with
    | nil => simp [scanRestrictedList, NoOccursRestrictedList]
    | cons x rest =>
        have hstep : scanRestrictedList u (x :: rest) =
            match scanRestrictedExpr u x with
            | some occ => some occ
            | none => scanRestrictedList u rest := rfl
        rw [hstep]
        rw [noOccursList_cons]
        cases hx : scanRestrictedExpr u x with
        | some occ =>
            constructor
            · intro h; cases h
            · intro hno
              exfalso
              have hxnone : scanRestrictedExpr u x = none :=
                (scanRestrictedExpr_none_iff u x).mpr hno.1
              rw [hx] at hxnone
              cases hxnone
        | none =>
            constructor
            · intro hrest
              exact ⟨(scanRestrictedExpr_none_iff u x).mp hx,
                (scanRestrictedList_none_iff u rest).mp hrest⟩
            · intro h
              exact (scanRestrictedList_none_iff u rest).mpr h.2
end

private theorem checkRestrictedExpr_none_iff {allowed : Bool} {u : UnitId}
    {e : Expr} :
    checkRestrictedExpr allowed u e = none ↔
      allowed = true ∨ NoOccursRestricted u e := by
  cases allowed with
  | true => simp [checkRestrictedExpr]
  | false =>
      have hc : checkRestrictedExpr false u e = none ↔
          scanRestrictedExpr u e = none := by
        unfold checkRestrictedExpr
        cases scanRestrictedExpr u e with
        | none => simp
        | some occ => simp
      rw [hc, scanRestrictedExpr_none_iff]
      simp

private theorem check_false_none_no_occ {u : UnitId} {e : Expr}
    (h : checkRestrictedExpr false u e = none) : NoOccursRestricted u e := by
  rcases (checkRestrictedExpr_none_iff).mp h with htrue | hno
  · simp at htrue
  · exact hno

private theorem occurs_unit {u : UnitId} {e : Expr}
    {occ : RawRestrictedOccurrence} (h : OccursRestricted u e occ) :
    occ.unit = u := by
  induction h with
  | builtin _ => rfl
  | builtinArg _ _ ih => exact ih
  | accessArg _ _ ih => exact ih
  | cond _ ih => exact ih
  | thenBranch _ ih => exact ih
  | elseBranch _ ih => exact ih
  | callableBody _ ih => exact ih
  | seq _ _ ih => exact ih
  | indexReceiver _ ih => exact ih
  | indexIndex _ ih => exact ih
  | dynValueArg _ ih => exact ih
  | dynBufferCount _ ih => exact ih
  | dynBufferElement _ ih => exact ih
  | formatArg _ _ ih => exact ih
  | sequenceSubject _ ih => exact ih

/-! ## Visibility, declarations, imports and programs -/

private def isEntryLocation (g : Graph) (loc : LocKey) : Bool :=
  match g.locationOwner loc with
  | none => false
  | some pid =>
      match g.package pid with
      | none => false
      | some p =>
          match p.entry with
          | none => false
          | some entry => decide (entry = loc)

private def visibleFrom (g : Graph) (access : AccessMode)
    (defined used : UnitId) : Bool :=
  if defined = used then
    true
  else
    match access with
    | .pub => true
    | .priv => false
    | .pkg =>
        match g.unitLocation defined, g.unitLocation used with
        | some l1, some l2 =>
            match g.locationOwner l1, g.locationOwner l2 with
            | some p1, some p2 =>
                match g.package p1, g.package p2 with
                | some pk1, some pk2 => decide (pk1.name = pk2.name)
                | _, _ => false
            | _, _ => false
        | _, _ => false

private inductive VisibleCondition (g : Graph) : AccessMode → UnitId → UnitId → Prop where
  | sameUnit {access defined used} : defined = used →
      VisibleCondition g access defined used
  | pubRule {defined used} : VisibleCondition g .pub defined used
  | samePackage {defined used l1 l2 p1 p2 pk1 pk2} :
      g.unitLocation defined = some l1 →
      g.unitLocation used = some l2 →
      g.locationOwner l1 = some p1 →
      g.locationOwner l2 = some p2 →
      g.package p1 = some pk1 →
      g.package p2 = some pk2 →
      pk1.name = pk2.name →
      VisibleCondition g .pkg defined used

private theorem visible_from_condition {g : Graph} {access : AccessMode}
    {defined used : UnitId}
    (h : visibleFrom g access defined used = true) :
    VisibleCondition g access defined used := by
  unfold visibleFrom at h
  by_cases hsame : defined = used
  · exact VisibleCondition.sameUnit hsame
  · simp [hsame] at h
    cases access with
    | pub => exact VisibleCondition.pubRule
    | priv => simp at h
    | pkg =>
        simp only at h
        cases hu1 : g.unitLocation defined with
        | none => simp [hu1] at h
        | some l1 =>
            cases hu2 : g.unitLocation used with
            | none => simp [hu1, hu2] at h
            | some l2 =>
                cases ho1 : g.locationOwner l1 with
                | none => simp [hu1, hu2, ho1] at h
                | some p1 =>
                    cases ho2 : g.locationOwner l2 with
                    | none => simp [hu1, hu2, ho1, ho2] at h
                    | some p2 =>
                        cases hp1 : g.package p1 with
                        | none => simp [hu1, hu2, ho1, ho2, hp1] at h
                        | some pk1 =>
                            cases hp2 : g.package p2 with
                            | none => simp [hu1, hu2, ho1, ho2, hp1, hp2] at h
                            | some pk2 =>
                                simp [hu1, hu2, ho1, ho2, hp1, hp2] at h
                                exact VisibleCondition.samePackage hu1 hu2 ho1 ho2 hp1 hp2 h

private theorem visible_condition_to_from {g : Graph} {access : AccessMode}
    {defined used : UnitId} (h : VisibleCondition g access defined used) :
    visibleFrom g access defined used = true := by
  cases h with
  | sameUnit h =>
      simp [visibleFrom, h]
  | pubRule =>
      unfold visibleFrom
      by_cases hsame : defined = used <;> simp [hsame]
  | samePackage h1 h2 ho1 ho2 hp1 hp2 hname =>
      unfold visibleFrom
      by_cases hsame : defined = used
      · simp [hsame]
      · simp [hsame, h1, h2, ho1, ho2, hp1, hp2, hname]

private theorem same_package_visibility_requires_owner {g : Graph} {a b : UnitId}
    (h : visibleFrom g .pkg a b = true) (hne : a ≠ b) :
    ∃ (l1 l2 : LocKey) (p1 p2 : PackageId) (pk1 pk2 : Package),
      g.unitLocation a = some l1 ∧ g.unitLocation b = some l2 ∧
      g.locationOwner l1 = some p1 ∧ g.locationOwner l2 = some p2 ∧
      g.package p1 = some pk1 ∧ g.package p2 = some pk2 ∧
      pk1.name = pk2.name := by
  have hvc := visible_from_condition h
  cases hvc with
  | sameUnit heq => exact absurd heq hne
  | samePackage h1 h2 ho1 ho2 hp1 hp2 hname =>
      exact ⟨_, _, _, _, _, _, h1, h2, ho1, ho2, hp1, hp2, hname⟩

private def checksInOrder {α : Type} (f : α → CheckResult) :
    List α → CheckResult
  | [] => none
  | x :: xs =>
      match f x with
      | some () => some ()
      | none => checksInOrder f xs

private def checksThen (a b : CheckResult) : CheckResult :=
  match a with
  | some () => some ()
  | none => b

private def needsFfiDeclaration (d : Decl) : Bool :=
  d.isFfi || d.ffiOnly || decide (d.kind = .externFn) || decide (d.kind = .opaqueType)

private def invalidDeclarationModifier (d : Decl) : Bool :=
  (decide (d.kind = .traitMethod) && (decide (d.access ≠ .pub) || d.isFfi || d.ffiOnly)) ||
  (decide (d.kind = .externFn) || decide (d.kind = .opaqueType)) &&
    (decide (d.access = .pkg) || (decide (d.access = .pub) && !d.ffiOnly)) ||
  (decide (d.kind = .function || d.kind = .method) && d.ffiOnly && !d.isFfi) ||
  (!(decide (d.kind = .function) || decide (d.kind = .method) ||
     decide (d.kind = .externFn) || decide (d.kind = .opaqueType)) &&
    (d.isFfi || d.ffiOnly))

private def signatureInvalid (d : Decl) : Bool :=
  d.exposesCAbi &&
    (decide (d.kind = .function) || decide (d.kind = .method) ||
      decide (d.kind = .traitMethod)) &&
    (decide (d.access = .pkg) ||
      (decide (d.access = .pub) && !d.ffiOnly))

private def checkDecl (g : Graph) (d : Decl) : CheckResult :=
  match g.unitLocation d.unit with
  | none => some ()
  | some _ =>
      let perm := permissionsOfUnit g d.unit
      if needsFfiDeclaration d && !perm.ffi then
        some ()
      else if invalidDeclarationModifier d then
        some ()
      else if signatureInvalid d then
        some ()
      else none

private def DeclAuthorized (g : Graph) (d : Decl) : Prop :=
  (needsFfiDeclaration d = true → (permissionsOfUnit g d.unit).ffi = true) ∧
    invalidDeclarationModifier d = false ∧
    signatureInvalid d = false

private inductive ImportRoute where
  | explicit
  | prelude
  | propagation
  deriving DecidableEq

private structure ImportSite where
  loc : Nat
  useUnit : UnitId
  targetUnit : UnitId
  targetDecl : DeclId
  targetPkg : PackageId
  route : ImportRoute
  alias : Bool
  deriving DecidableEq

private inductive DeriveResult where
  | failed (loc : Nat)
  | expanded (tree : Expr)

private structure DeriveRequest where
  loc : Nat
  targetUnit : UnitId
  traitUnit : UnitId
  result : DeriveResult

private structure Program where
  decl : DeclId → Option Decl
  declIds : List DeclId
  trees : List (UnitId × Expr)
  imports : List ImportSite
  derives : List DeriveRequest

private inductive DefinitionBody (p : Program) :
    DeclId → UnitId → Expr → Prop where
  | root (loc : Nat) {decl : DeclId} {unit : UnitId} {body : Expr} :
      (unit, .callableBody loc decl true body) ∈ p.trees →
      DefinitionBody p decl unit body

private def rootBody : Expr → Option (DeclId × Expr)
  | .callableBody _ d true body => some (d, body)
  | _ => none

private def findBodyInTrees : List (UnitId × Expr) → DeclId →
    Option (UnitId × Expr)
  | [], _ => none
  | (unit, e) :: rest, decl =>
      match rootBody e with
      | some (d, body) =>
          if d = decl then some (unit, body) else findBodyInTrees rest decl
      | none => findBodyInTrees rest decl

private def findDefinitionBody (p : Program) (decl : DeclId) :
    Option (UnitId × Expr) :=
  findBodyInTrees p.trees decl

private theorem rootBody_some {e : Expr} {d : DeclId} {body : Expr}
    (h : rootBody e = some (d, body)) :
    ∃ loc, e = .callableBody loc d true body := by
  cases e <;> simp [rootBody] at h
  case callableBody loc d' selected b =>
      cases selected <;> simp at h
      rcases h with ⟨rfl, rfl⟩
      exact ⟨loc, rfl⟩

private theorem findBodyInTrees_some {trees : List (UnitId × Expr)}
    {decl : DeclId} {unit : UnitId} {body : Expr}
    (h : findBodyInTrees trees decl = some (unit, body)) :
    ∃ loc, (unit, .callableBody loc decl true body) ∈ trees := by
  induction trees with
  | nil => simp [findBodyInTrees] at h
  | cons entry rest ih =>
      rcases entry with ⟨u, e⟩
      cases hr : rootBody e with
      | none =>
          simp only [findBodyInTrees, hr] at h
          rcases ih h with ⟨loc, hm⟩
          exact ⟨loc, List.mem_cons_of_mem _ hm⟩
      | some pair =>
          rcases pair with ⟨d, body'⟩
          simp only [findBodyInTrees, hr] at h
          by_cases hd : d = decl
          · rw [ite_eq_left hd] at h
            simp only [Option.some.injEq, Prod.mk.injEq] at h
            rcases h with ⟨rfl, rfl⟩
            subst hd
            rcases rootBody_some hr with ⟨loc, he⟩
            exact ⟨loc, by simp [he]⟩
          · rw [ite_eq_right hd] at h
            rcases ih h with ⟨loc, hm⟩
            exact ⟨loc, List.mem_cons_of_mem _ hm⟩

private theorem findDefinitionBody_some {p : Program} {decl : DeclId}
    {unit : UnitId} {body : Expr}
    (h : findDefinitionBody p decl = some (unit, body)) :
    DefinitionBody p decl unit body := by
  unfold findDefinitionBody at h
  rcases findBodyInTrees_some h with ⟨loc, hmem⟩
  exact DefinitionBody.root loc hmem

private def Program.findDecl (p : Program) (id : DeclId) : Option Decl :=
  if id ∈ p.declIds then p.decl id else none

private theorem findDecl_some_mem {p : Program} {id : DeclId} {d : Decl}
    (h : p.findDecl id = some d) : id ∈ p.declIds ∧ p.decl id = some d := by
  unfold Program.findDecl at h
  split at h
  · rename_i hmem
    exact ⟨hmem, h⟩
  · simp at h

private def checkUnitRegistered (g : Graph) (u : UnitId) : CheckResult :=
  match g.unitLocation u with
  | some _ => none
  | none => some ()

private def checkDeclarations (g : Graph) (p : Program) : CheckResult :=
  checksInOrder (fun id =>
    match p.decl id with
    | none => some ()
    | some d => checkDecl g d) p.declIds

private def checkRegistration (g : Graph) (p : Program) : CheckResult :=
  let syntaxCheck := checksInOrder (fun entry => checkUnitRegistered g entry.1) p.trees
  let declCheck := checksInOrder (fun id =>
    match p.decl id with
    | none => some ()
    | some d => checkUnitRegistered g d.unit) p.declIds
  let importCheck := checksInOrder (fun site =>
    checksThen (checkUnitRegistered g site.useUnit)
      (checkUnitRegistered g site.targetUnit)) p.imports
  let deriveCheck := checksInOrder (fun req => checkUnitRegistered g req.targetUnit)
    p.derives
  checksThen syntaxCheck <|
    checksThen declCheck <|
      checksThen importCheck deriveCheck

private def checkRestrictedUnits (g : Graph) (units : List (UnitId × Expr)) :
    CheckResult :=
  checksInOrder (fun entry =>
    checkRestrictedExpr (permissionsOfUnit g entry.1).restricted entry.1 entry.2) units

private def checkOriginalRestricted (g : Graph) (p : Program) : CheckResult :=
  checkRestrictedUnits g p.trees

private def isCallLikeUse : RefUse → Bool
  | .call => true
  | .methodStatic => true
  | .methodInstance => true
  | .externCall => true
  | .functionValue => true
  | _ => false

private def requiresCurrentFfi (d : Decl) (use : RefUse) : Bool :=
  d.ffiOnly || decide (d.kind = .externFn) ||
    (d.exposesCAbi && isCallLikeUse use)

private def checkCurrentFfi (p : Program) (u : UnitId) (cur : Option DeclId) :
    CheckResult :=
  match cur with
  | none => some ()
  | some id =>
      match p.findDecl id with
      | none => some ()
      | some d =>
          if d.unit = u then
            if d.isFfi then none
            else some ()
          else
            some ()

private def recipeFreeCheck (g : Graph) (u : UnitId)
    (d : Decl) (route : RefRoute) : CheckResult :=
  if route = .recipeFree then
    if d.ffiOnly && !(permissionsOfUnit g u).ffi then
      some ()
    else
      match packageOfUnit g d.unit with
      | none => none
      | some targetPkg =>
          if importsAllowed g (packageOfUnit g u) targetPkg then none
          else some ()
  else
    none

private def checkAccess (g : Graph) (p : Program)
    (u : UnitId) (cur : Option DeclId)
    (target : DeclId) (use : RefUse) (route : RefRoute) : CheckResult :=
  match p.findDecl target with
  | none => some ()
  | some d =>
      if !visibleFrom g d.access d.unit u then
        some ()
      else if decide (d.kind = .externFn) && decide (use = .functionValue) then
        some ()
      else
        match recipeFreeCheck g u d route with
        | some () => some ()
        | none =>
            if requiresCurrentFfi d use then
              checkCurrentFfi p u cur
            else
              none

private def checkGenericCallBody (p : Program)
    (target : DeclId) (use : RefUse) : CheckResult :=
  match p.findDecl target with
  | none => some ()
  | some d =>
      if d.generic && isCallLikeUse use then
        match findDefinitionBody p target with
        | some (unit, _) =>
            if unit = d.unit then none
            else some ()
        | none => some ()
      else
        none

mutual
  private def walkSelected (g : Graph) (p : Program)
      (u : UnitId) (cur : Option DeclId) : Expr → CheckResult
    | .leaf _ => none
    | .builtin _loc kind args =>
        let ffiCheck :=
          if kind.isFfiBuiltin then
            checkCurrentFfi p u cur
          else
            none
        match ffiCheck with
        | some () => some ()
        | none => walkSelectedList g p u cur args
    | .access _loc target use route args =>
        match checkAccess g p u cur target use route with
        | some () => some ()
        | none =>
            match checkGenericCallBody p target use with
            | some () => some ()
            | none => walkSelectedList g p u cur args
    | .condition _loc comptime chosen cond thenBranch elseBranch =>
        match walkSelected g p u cur cond with
        | some () => some ()
        | none =>
            if comptime then
              if chosen then walkSelected g p u cur thenBranch
              else walkSelected g p u cur elseBranch
            else
              match walkSelected g p u cur thenBranch with
              | some () => some ()
              | none => walkSelected g p u cur elseBranch
    | .callableBody _loc decl selected body =>
        if selected then
          match p.findDecl decl with
          | none => some ()
          | some d =>
              if d.unit = u then
                walkSelected g p u (some decl) body
              else
                some ()
        else
          none
    | .seq nodes => walkSelectedList g p u cur nodes
    | .indexExpr _loc _ _ receiver index =>
        match walkSelected g p u cur receiver with
        | some () => some ()
        | none => walkSelected g p u cur index
    | .dynValue _loc _ initial => walkSelected g p u cur initial
    | .dynBuffer _loc _ count element =>
        match walkSelected g p u cur count with
        | some () => some ()
        | none => walkSelected g p u cur element
    | .formatSite _loc args => walkSelectedList g p u cur args
    | .sequencePattern _loc _ subject => walkSelected g p u cur subject

  private def walkSelectedList (g : Graph) (p : Program)
      (u : UnitId) (cur : Option DeclId) (xs : List Expr) : CheckResult :=
    match xs with
    | [] => none
    | x :: rest =>
        match walkSelected g p u cur x with
        | some () => some ()
        | none => walkSelectedList g p u cur rest
end

private def checkImportAfterEntry (g : Graph) (p : Program)
    (site : ImportSite) : CheckResult :=
  match p.findDecl site.targetDecl with
  | none => some ()
  | some d =>
      if d.unit ≠ site.targetUnit then
        some ()
      else if packageOfUnit g d.unit ≠ some site.targetPkg then
        some ()
      else if !visibleFrom g d.access d.unit site.useUnit then
        some ()
      else if d.ffiOnly && !(permissionsOfUnit g site.useUnit).ffi then
        some ()
      else
        none

private def isStdUnit (g : Graph) (u : UnitId) : Bool :=
  match packageOfUnit g u with
  | none => false
  | some pid =>
      match g.package pid with
      | none => false
      | some pkg => decide (pkg.name = stdPackageName)

private inductive PreludeSourceValid (g : Graph) (p : Program)
    (site : ImportSite) : Prop where
  | valid {tloc pkg d} :
      g.unitLocation site.targetUnit = some tloc →
      g.package site.targetPkg = some pkg →
      pkg.name = stdPackageName →
      g.locationOwner tloc = some site.targetPkg →
      isStdUnit g site.useUnit = false →
      p.findDecl site.targetDecl = some d →
      d.unit = site.targetUnit →
      (tloc, d.symbolName) ∈ preludeEntries →
      PreludeSourceValid g p site

private def checkPreludeSource (g : Graph) (p : Program)
    (site : ImportSite) : CheckResult :=
  match g.unitLocation site.targetUnit with
  | none => some ()
  | some tloc =>
      match g.package site.targetPkg with
      | none => some ()
      | some pkg =>
          if pkg.name = stdPackageName ∧
              g.locationOwner tloc = some site.targetPkg ∧
              isStdUnit g site.useUnit = false then
            match p.findDecl site.targetDecl with
            | none => some ()
            | some d =>
                if d.unit = site.targetUnit ∧
                    decide ((tloc, d.symbolName) ∈ preludeEntries) then
                  none
                else
                  some ()
          else
            some ()

private theorem checkPreludeSource_none_valid {g : Graph} {p : Program}
    {site : ImportSite} (h : checkPreludeSource g p site = none) :
    PreludeSourceValid g p site := by
  unfold checkPreludeSource at h
  cases hloc : g.unitLocation site.targetUnit with
  | none => simp [hloc] at h
  | some tloc =>
      cases hpkg : g.package site.targetPkg with
      | none => simp [hloc, hpkg] at h
      | some pkg =>
          simp only [hloc, hpkg] at h
          by_cases hcond : pkg.name = stdPackageName ∧
              g.locationOwner tloc = some site.targetPkg ∧
              isStdUnit g site.useUnit = false
          · rw [ite_eq_left hcond] at h
            cases hd : p.findDecl site.targetDecl with
            | none =>
                rw [hd] at h
                simp at h
            | some d =>
                simp only [hd] at h
                by_cases hdcond : d.unit = site.targetUnit ∧
                    decide ((tloc, d.symbolName) ∈ preludeEntries) = true
                · rw [ite_eq_left hdcond] at h
                  rcases hcond with ⟨hname, howner, hstd⟩
                  exact PreludeSourceValid.valid hloc hpkg hname howner hstd hd
                    hdcond.1 (of_decide_eq_true hdcond.2)
                · rw [ite_eq_right hdcond] at h
                  simp at h
          · rw [ite_eq_right hcond] at h
            simp at h

private def checkImport (g : Graph) (p : Program) (site : ImportSite) :
    CheckResult :=
  match g.package site.targetPkg with
  | none => some ()
  | some _ =>
      match g.unitLocation site.targetUnit with
      | none => some ()
      | some targetLoc =>
          if !importsAllowed g (packageOfUnit g site.useUnit) site.targetPkg then
            some ()
          else if site.route = .prelude then
            match checkPreludeSource g p site with
            | some () => some ()
            | none => checkImportAfterEntry g p site
          else if isEntryLocation g targetLoc then
            some ()
          else
            checkImportAfterEntry g p site

private def checkImports (g : Graph) (p : Program) : CheckResult :=
  checksInOrder (checkImport g p) p.imports

private def checkDerive (g : Graph) (p : Program) (req : DeriveRequest) :
    CheckResult :=
  match req.result with
  | .failed _ => some ()
  | .expanded tree =>
      match checkRestrictedExpr (permissionsOfUnit g req.targetUnit).restricted
          req.targetUnit tree with
      | some () => some ()
      | none =>
          match walkSelected g p req.targetUnit none tree with
          | some () => some ()
          | none => none

private def checkDerives (g : Graph) (p : Program) : CheckResult :=
  checksInOrder (checkDerive g p) p.derives

private def checkSelected (g : Graph) (p : Program) : CheckResult :=
  checksInOrder (fun entry =>
    walkSelected g p entry.1 none entry.2) p.trees

private inductive CheckOutcome where
  | accepted
  | rejected
  deriving DecidableEq

private def checkProgram (g : Graph) (p : Program) : CheckOutcome :=
  match checkOriginalRestricted g p with
  | some () => .rejected
  | none =>
      match checkRegistration g p with
      | some () => .rejected
      | none =>
          match checkDeclarations g p with
          | some () => .rejected
          | none =>
              match checkImports g p with
              | some () => .rejected
              | none =>
                  match checkDerives g p with
                  | some () => .rejected
                  | none =>
                      match checkSelected g p with
                      | some () => .rejected
                      | none => .accepted

/-! ## Internal lowering events, references and FFI operations -/

private def concatMapList {α β : Type} (f : α → List β) (xs : List α) : List β :=
  match xs with
  | [] => []
  | x :: rest => f x ++ concatMapList f rest

private theorem mem_concatMapList {α β : Type} {f : α → List β}
    {xs : List α} {y : β} (h : y ∈ concatMapList f xs) :
    ∃ x, x ∈ xs ∧ y ∈ f x := by
  induction xs with
  | nil => simp [concatMapList] at h
  | cons x rest ih =>
      simp [concatMapList] at h
      rcases h with hhead | htail
      · exact ⟨x, List.mem_cons_self, hhead⟩
      · rcases ih htail with ⟨y0, hy0, hmem⟩
        exact ⟨y0, List.mem_cons_of_mem x hy0, hmem⟩

private inductive InternalOp where
  | sliceRange
  | alloc
  | sliceGetPtr
  | sliceGetLen
  | panic
  deriving DecidableEq

private inductive InternalOrigin where
  | sliceRangeSyntax (receiverShape indexShape : ValueShape)
  | sliceIntegerIndex (receiverShape indexShape : ValueShape)
  | slicePattern (shape : ValueShape)
  | dynAllocation (elementShape : ValueShape)
  | formatPanic
  deriving DecidableEq

private structure InternalEvent where
  unit : UnitId
  loc : Nat
  op : InternalOp
  origin : InternalOrigin
  deriving DecidableEq

private def InternalEventValid (e : InternalEvent) : Prop :=
  match e.op, e.origin with
  | .sliceRange, .sliceRangeSyntax receiverShape indexShape =>
      receiverShape = .slice ∧ indexShape = .u64Range
  | .sliceGetPtr, .sliceIntegerIndex receiverShape indexShape =>
      receiverShape = .slice ∧ indexShape = .integer
  | .sliceGetLen, .sliceIntegerIndex receiverShape indexShape =>
      receiverShape = .slice ∧ indexShape = .integer
  | .sliceGetPtr, .slicePattern shape => shape = .slice
  | .sliceGetLen, .slicePattern shape => shape = .slice
  | .alloc, .dynAllocation _ => True
  | .panic, .formatPanic => True
  | _, _ => False

private def indexInternalEvents (u : UnitId) (loc : Nat)
    (receiverShape indexShape : ValueShape) : List InternalEvent :=
  match receiverShape, indexShape with
  | .slice, .u64Range =>
      [{ unit := u, loc := loc, op := .sliceRange,
         origin := .sliceRangeSyntax receiverShape indexShape }]
  | .slice, .integer =>
      [{ unit := u, loc := loc, op := .sliceGetPtr,
         origin := .sliceIntegerIndex receiverShape indexShape },
       { unit := u, loc := loc, op := .sliceGetLen,
         origin := .sliceIntegerIndex receiverShape indexShape }]
  | _, _ => []

private def patternInternalEvents (u : UnitId) (loc : Nat)
    (shape : ValueShape) : List InternalEvent :=
  match shape with
  | .slice =>
      [{ unit := u, loc := loc, op := .sliceGetLen,
         origin := .slicePattern shape },
       { unit := u, loc := loc, op := .sliceGetPtr,
         origin := .slicePattern shape }]
  | _ => []

private structure RawReference where
  unit : UnitId
  loc : Nat
  target : DeclId
  use : RefUse
  route : RefRoute
  current : Option DeclId
  deriving DecidableEq

private inductive FfiOpKind where
  | builtin (kind : BuiltinKind)
  | reference (target : DeclId) (use : RefUse) (route : RefRoute)
  | importDecl (target : DeclId)
  deriving DecidableEq

private structure RawFfiOperation where
  unit : UnitId
  loc : Nat
  current : Option DeclId
  kind : FfiOpKind
  deriving DecidableEq

private structure ExprFacts where
  refs : List RawReference
  ffiOps : List RawFfiOperation
  internals : List InternalEvent

private def ExprFacts.empty : ExprFacts :=
  { refs := [], ffiOps := [], internals := [] }

private def ExprFacts.append (left right : ExprFacts) : ExprFacts :=
  { refs := left.refs ++ right.refs
    ffiOps := left.ffiOps ++ right.ffiOps
    internals := left.internals ++ right.internals }

private def emptyProgram : Program :=
  { decl := fun _ => none, declIds := [],
    trees := [], imports := [], derives := [] }

mutual
  private def factsOfExpr (p : Program) (u : UnitId) (cur : Option DeclId)
      (e : Expr) : ExprFacts :=
    match e with
    | .leaf _ => ExprFacts.empty
    | .builtin loc kind args =>
        let self : ExprFacts :=
          { refs := []
            ffiOps := (if kind.isFfiBuiltin then
              [{ unit := u, loc := loc, current := cur, kind := .builtin kind }]
              else [])
            internals := [] }
        self.append (factsOfExprList p u cur args)
    | .access loc target use route args =>
        let selfRefs : List RawReference :=
          [{ unit := u, loc := loc, target := target, use := use,
             route := route, current := cur }]
        let selfFfi : List RawFfiOperation :=
          match p.findDecl target with
          | none => []
          | some d =>
              if requiresCurrentFfi d use then
                [{ unit := u, loc := loc, current := cur,
                   kind := .reference target use route }]
              else []
        let self : ExprFacts :=
          { refs := selfRefs, ffiOps := selfFfi, internals := [] }
        self.append (factsOfExprList p u cur args)
    | .condition _ comptime chosen cond thenBranch elseBranch =>
        let condFacts := factsOfExpr p u cur cond
        let branchFacts :=
          if comptime then
            (if chosen then factsOfExpr p u cur thenBranch
             else factsOfExpr p u cur elseBranch)
          else
            (factsOfExpr p u cur thenBranch).append
              (factsOfExpr p u cur elseBranch)
        condFacts.append branchFacts
    | .callableBody _ decl selected body =>
        if selected then factsOfExpr p u (some decl) body else ExprFacts.empty
    | .seq nodes => factsOfExprList p u cur nodes
    | .indexExpr loc receiverShape indexShape receiver index =>
        let child := (factsOfExpr p u cur receiver).append
          (factsOfExpr p u cur index)
        { child with
          internals := child.internals ++
            indexInternalEvents u loc receiverShape indexShape }
    | .dynValue loc elementShape initial =>
        let child := factsOfExpr p u cur initial
        { child with
          internals := child.internals ++
            [{ unit := u, loc := loc, op := .alloc,
               origin := .dynAllocation elementShape }] }
    | .dynBuffer loc elementShape count element =>
        let child := (factsOfExpr p u cur count).append
          (factsOfExpr p u cur element)
        { child with
          internals := child.internals ++
            [{ unit := u, loc := loc, op := .alloc,
               origin := .dynAllocation elementShape }] }
    | .formatSite loc args =>
        let child := factsOfExprList p u cur args
        { child with
          internals := child.internals ++
            [{ unit := u, loc := loc, op := .panic, origin := .formatPanic }] }
    | .sequencePattern loc shape subject =>
        let child := factsOfExpr p u cur subject
        { child with
          internals := child.internals ++ patternInternalEvents u loc shape }

  private def factsOfExprList (p : Program) (u : UnitId) (cur : Option DeclId)
      (xs : List Expr) : ExprFacts :=
    match xs with
    | [] => ExprFacts.empty
    | x :: rest =>
        (factsOfExpr p u cur x).append (factsOfExprList p u cur rest)
end

private def refsOfExpr (p : Program) (u : UnitId) (cur : Option DeclId)
    (e : Expr) : List RawReference :=
  (factsOfExpr p u cur e).refs

private def ffiOpsExpr (p : Program) (u : UnitId) (cur : Option DeclId)
    (e : Expr) : List RawFfiOperation :=
  (factsOfExpr p u cur e).ffiOps

private def internalEventsExpr (u : UnitId) (e : Expr) : List InternalEvent :=
  (factsOfExpr emptyProgram u none e).internals

private def internalEventsList (u : UnitId) (xs : List Expr) : List InternalEvent :=
  (factsOfExprList emptyProgram u none xs).internals

private def importRefRoute : ImportRoute → RefRoute
  | .explicit => .explicitImport
  | .prelude => .prelude
  | .propagation => .propagation

private def importReference (site : ImportSite) : RawReference :=
  { unit := site.useUnit, loc := site.loc, target := site.targetDecl,
    use := .importSymbol, route := importRefRoute site.route, current := none }

private def refsOfSyntax (p : Program) (xs : List (UnitId × Expr)) :
    List RawReference :=
  concatMapList (fun entry => refsOfExpr p entry.1 none entry.2) xs

private def refsOfDerives (p : Program) (ds : List DeriveRequest) :
    List RawReference :=
  concatMapList (fun req =>
    match req.result with
    | .failed _ => []
    | .expanded tree => refsOfExpr p req.targetUnit none tree) ds

private def programReferences (p : Program) : List RawReference :=
  refsOfSyntax p p.trees ++
    (concatMapList (fun site => [importReference site]) p.imports ++
      refsOfDerives p p.derives)

private def VisibleAuthorized (g : Graph) (p : Program)
    (r : RawReference) : Prop :=
  ∃ d, p.findDecl r.target = some d ∧
    VisibleCondition g d.access d.unit r.unit

private def ReferenceHasBodyFor (p : Program) (target : DeclId)
    (use : RefUse) : Prop :=
  match p.findDecl target with
  | none => True
  | some d =>
      if d.generic = true ∧ isCallLikeUse use = true then
        ∃ unit body, unit = d.unit ∧ DefinitionBody p target unit body
      else True

private def ReferenceHasBody (p : Program) (r : RawReference) : Prop :=
  ReferenceHasBodyFor p r.target r.use

private def ReferenceSafe (g : Graph) (p : Program) (r : RawReference) : Prop :=
  VisibleAuthorized g p r ∧ ReferenceHasBody p r

private def ReferenceGenericAuthorized (g : Graph) (p : Program)
    (r : RawReference) : Prop :=
  match p.findDecl r.target with
  | none => True
  | some d =>
      if d.generic = true ∧ isCallLikeUse r.use = true then
        ∃ unit body, unit = d.unit ∧ DefinitionBody p r.target unit body ∧
          (∀ occ, OccursRestricted d.unit body occ →
            (permissionsOfUnit g d.unit).restricted = true)
      else True

private def ffiOpsSyntax (p : Program) : List RawFfiOperation :=
  concatMapList (fun entry => ffiOpsExpr p entry.1 none entry.2) p.trees

private def ffiOpsDerives (p : Program) : List RawFfiOperation :=
  concatMapList (fun req =>
    match req.result with
    | .failed _ => []
    | .expanded tree => ffiOpsExpr p req.targetUnit none tree) p.derives

private def importFfiOps (p : Program) : List RawFfiOperation :=
  p.imports.map (fun site =>
    { unit := site.useUnit, loc := site.loc, current := none,
      kind := .importDecl site.targetDecl })

private def programFfiOperations (p : Program) : List RawFfiOperation :=
  ffiOpsSyntax p ++ (ffiOpsDerives p ++ importFfiOps p)

private def FunctionFfiAuthorized (g : Graph) (p : Program)
    (unit : UnitId) (cur : Option DeclId) : Prop :=
  ∃ id d, cur = some id ∧ p.findDecl id = some d ∧ d.unit = unit ∧
    d.isFfi = true ∧ (permissionsOfUnit g unit).ffi = true

private def ReferenceFfiAuthorized (g : Graph) (p : Program)
    (unit : UnitId) (cur : Option DeclId) (target : DeclId)
    (use : RefUse) (route : RefRoute) : Prop :=
  match p.findDecl target with
  | none => False
  | some d =>
      if decide (d.kind = .externFn) && decide (use = .functionValue) then
        False
      else if requiresCurrentFfi d use then
        FunctionFfiAuthorized g p unit cur ∧
          (d.ffiOnly = true → (permissionsOfUnit g unit).ffi = true) ∧
          (route = .recipeFree →
            match packageOfUnit g d.unit with
            | none => True
            | some targetPkg =>
                DependencyAllowed g (packageOfUnit g unit) targetPkg)
      else
        (route = .recipeFree →
          match packageOfUnit g d.unit with
          | none => True
          | some targetPkg =>
              DependencyAllowed g (packageOfUnit g unit) targetPkg)

private def FfiAuthorized (g : Graph) (p : Program)
    (op : RawFfiOperation) : Prop :=
  match op.kind with
  | .builtin _ => FunctionFfiAuthorized g p op.unit op.current
  | .reference target use route =>
      ReferenceFfiAuthorized g p op.unit op.current target use route
  | .importDecl target =>
      match p.findDecl target with
      | none => False
      | some d => (d.ffiOnly = true → (permissionsOfUnit g op.unit).ffi = true)

private inductive ProgramRestrictedOccurs (p : Program) :
    RawRestrictedOccurrence → Prop where
  | sourceTree {u e occ} (hmem : (u, e) ∈ p.trees)
      (ho : OccursRestricted u e occ) :
      ProgramRestrictedOccurs p occ
  | derive {req tree occ} (hmem : req ∈ p.derives)
      (hres : req.result = .expanded tree)
      (ho : OccursRestricted req.targetUnit tree occ) :
      ProgramRestrictedOccurs p occ

private def internalEventsTrees (xs : List (UnitId × Expr)) : List InternalEvent :=
  concatMapList (fun entry => internalEventsExpr entry.1 entry.2) xs

private def internalEventsDerives (ds : List DeriveRequest) : List InternalEvent :=
  concatMapList (fun req =>
    match req.result with
    | .failed _ => []
    | .expanded tree => internalEventsExpr req.targetUnit tree) ds

private def programInternalEvents (p : Program) : List InternalEvent :=
  internalEventsTrees p.trees ++ internalEventsDerives p.derives

private abbrev VisibleReference (p : Program) :=
  { ref : RawReference // ref ∈ programReferences p }

private abbrev FfiOperation (p : Program) :=
  { op : RawFfiOperation // op ∈ programFfiOperations p }

private abbrev InternalOccurrence (p : Program) :=
  { ev : InternalEvent // ev ∈ programInternalEvents p }

private def DeclarationsAuthorized (g : Graph) (p : Program) : Prop :=
  ∀ id, id ∈ p.declIds → ∀ d, p.decl id = some d → DeclAuthorized g d

private def ImportAuthorized (g : Graph) (p : Program)
    (site : ImportSite) : Prop :=
  ∃ pkg, g.package site.targetPkg = some pkg ∧
    ∃ tloc, g.unitLocation site.targetUnit = some tloc ∧
      DependencyAllowed g (packageOfUnit g site.useUnit) site.targetPkg ∧
      (site.route = .prelude → PreludeSourceValid g p site) ∧
      (site.route = .prelude ∨ isEntryLocation g tloc = false) ∧
      ∃ d, p.findDecl site.targetDecl = some d ∧ d.unit = site.targetUnit ∧
        packageOfUnit g d.unit = some site.targetPkg ∧
        VisibleCondition g d.access d.unit site.useUnit ∧
        (d.ffiOnly = true → (permissionsOfUnit g site.useUnit).ffi = true)

private def DeriveAuthorized (g : Graph) (_p : Program)
    (req : DeriveRequest) : Prop :=
  match req.result with
  | .failed _ => False
  | .expanded tree =>
      ∀ occ, OccursRestricted req.targetUnit tree occ →
        (permissionsOfUnit g req.targetUnit).restricted = true

private structure Authorized (g : Graph) (p : Program) : Prop where
  restricted : ∀ (occ : RawRestrictedOccurrence), ProgramRestrictedOccurs p occ →
    (permissionsOfUnit g occ.unit).restricted = true
  visible : ∀ ref : VisibleReference p, VisibleAuthorized g p ref.val
  ffi : ∀ op : FfiOperation p, FfiAuthorized g p op.val
  declarations : DeclarationsAuthorized g p
  imports : ∀ site, site ∈ p.imports → ImportAuthorized g p site
  generated : ∀ req, req ∈ p.derives → DeriveAuthorized g p req
  generic : ∀ ref : VisibleReference p, ReferenceGenericAuthorized g p ref.val
  internal : ∀ ev : InternalOccurrence p, InternalEventValid ev.val


/-! ## Soundness lemmas for the executable checks -/

private theorem bool_eq_false_of_ne_true {b : Bool} (h : ¬ b = true) : b = false := by
  cases b <;> simp_all

private theorem checksInOrder_none {α : Type} {f : α → CheckResult}
    {xs : List α} (h : checksInOrder f xs = none) {x : α} (hmem : x ∈ xs) :
    f x = none := by
  induction xs with
  | nil => cases hmem
  | cons y ys ih =>
      cases hy : f y with
      | some failure => simp [checksInOrder, hy] at h
      | none =>
          simp [checksInOrder, hy] at h
          rcases List.mem_cons.mp hmem with rfl | hrest
          · exact hy
          · exact ih h hrest

private theorem checkProgram_accepted_parts {g : Graph} {p : Program}
    (h : checkProgram g p = .accepted) :
    checkOriginalRestricted g p = none ∧
    checkRegistration g p = none ∧
    checkDeclarations g p = none ∧
    checkImports g p = none ∧
    checkDerives g p = none ∧
    checkSelected g p = none := by
  unfold checkProgram at h
  cases h1 : checkOriginalRestricted g p with
  | some failure =>
      rw [h1] at h
      cases h
  | none =>
      cases h2 : checkRegistration g p with
      | some failure =>
          rw [h1, h2] at h
          cases h
      | none =>
          cases h3 : checkDeclarations g p with
          | some failure =>
              rw [h1, h2, h3] at h
              cases h
          | none =>
              cases h4 : checkImports g p with
              | some failure =>
                  rw [h1, h2, h3, h4] at h
                  cases h
              | none =>
                  cases h5 : checkDerives g p with
                  | some failure =>
                      rw [h1, h2, h3, h4, h5] at h
                      cases h
                  | none =>
                      cases h6 : checkSelected g p with
                      | some failure =>
                          rw [h1, h2, h3, h4, h5, h6] at h
                          cases h
                      | none =>
                          exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

private theorem restricted_none_implies_allowed {perm : Permissions}
    {u : UnitId} {e : Expr}
    (h : checkRestrictedExpr perm.restricted u e = none)
    {occ : RawRestrictedOccurrence} (ho : OccursRestricted u e occ) :
    perm.restricted = true := by
  cases hp : perm.restricted with
  | true => rfl
  | false =>
      have hnone : checkRestrictedExpr false u e = none := by
        simpa [hp] using h
      have hno := check_false_none_no_occ hnone
      exact False.elim (hno occ ho)

private theorem checkDecl_none_authorized {g : Graph} {d : Decl}
    (h : checkDecl g d = none) : DeclAuthorized g d := by
  unfold checkDecl at h
  split at h
  · simp at h
  · rename_i _hloc
    cases hc1 : (needsFfiDeclaration d && !(permissionsOfUnit g d.unit).ffi) with
    | true =>
        simp [hc1] at h
    | false =>
        cases hc2 : invalidDeclarationModifier d with
        | true =>
            simp [hc1, hc2] at h
        | false =>
            cases hc3 : signatureInvalid d with
            | true =>
                simp [hc1, hc2, hc3] at h
            | false =>
                refine ⟨?_, hc2, hc3⟩
                intro hneed
                cases hperm : (permissionsOfUnit g d.unit).ffi with
                | true => rfl
                | false =>
                    have hbad : (needsFfiDeclaration d && !(permissionsOfUnit g d.unit).ffi) = true := by
                      simp [hneed, hperm]
                    rw [hc1] at hbad
                    simp at hbad

private theorem checkDeclarations_none {g : Graph} {p : Program}
    (h : checkDeclarations g p = none) : DeclarationsAuthorized g p := by
  intro id hmem d hd
  have hf := checksInOrder_none
    (f := fun id =>
      match p.decl id with
      | none => some ()
      | some d => checkDecl g d)
    h hmem
  simp [hd] at hf
  exact checkDecl_none_authorized hf

private def CurrentFfiValid (p : Program) (u : UnitId) (cur : Option DeclId) : Prop :=
  ∃ id d, cur = some id ∧ p.findDecl id = some d ∧ d.unit = u ∧ d.isFfi = true

private theorem checkCurrentFfi_none {p : Program} {u : UnitId}
    {cur : Option DeclId}
    (h : checkCurrentFfi p u cur = none) :
    CurrentFfiValid p u cur := by
  unfold checkCurrentFfi at h
  cases cur with
  | none => simp at h
  | some id =>
      cases hfind : p.findDecl id with
      | none => simp [hfind] at h
      | some d =>
          simp [hfind] at h
          by_cases hunit : d.unit = u
          · cases hffi : d.isFfi with
            | true => exact ⟨id, d, rfl, hfind, hunit, hffi⟩
            | false =>
                simp [hunit, hffi] at h
          · simp [hunit] at h

private theorem functionFfiAuthorized_of_current {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {u : UnitId} {cur : Option DeclId}
    (hcur : CurrentFfiValid p u cur) :
    FunctionFfiAuthorized g p u cur := by
  rcases hcur with ⟨id, d, hid, hfind, hunit, hffi⟩
  have hmem := findDecl_some_mem hfind
  have hdAuth := hdecl id hmem.1 d hmem.2
  have hneed : needsFfiDeclaration d = true := by
    simp [needsFfiDeclaration, hffi]
  have hperm := hdAuth.1 hneed
  rw [hunit] at hperm
  exact ⟨id, d, hid, hfind, hunit, hffi, hperm⟩

private theorem checkImportAfterEntry_none {g : Graph} {p : Program} {site : ImportSite}
    (h : checkImportAfterEntry g p site = none) :
    ∃ d, p.findDecl site.targetDecl = some d ∧ d.unit = site.targetUnit ∧
      packageOfUnit g d.unit = some site.targetPkg ∧
      VisibleCondition g d.access d.unit site.useUnit ∧
      (d.ffiOnly = true → (permissionsOfUnit g site.useUnit).ffi = true) := by
  unfold checkImportAfterEntry at h
  cases hfind : p.findDecl site.targetDecl with
  | none => simp [hfind] at h
  | some d =>
      simp [hfind] at h
      by_cases hunit : d.unit = site.targetUnit
      · by_cases hpkg : packageOfUnit g d.unit = some site.targetPkg
        · by_cases hvis : visibleFrom g d.access d.unit site.useUnit = true
          · cases hffi : d.ffiOnly with
            | false =>
                refine ⟨d, rfl, hunit, hpkg, visible_from_condition hvis, ?_⟩
                intro hbad
                rw [hffi] at hbad
                cases hbad
            | true =>
                have hpkg' : packageOfUnit g site.targetUnit = some site.targetPkg := by
                  rw [← hunit]
                  exact hpkg
                have hvis' : visibleFrom g d.access site.targetUnit site.useUnit = true := by
                  rw [← hunit]
                  exact hvis
                have hperm : (permissionsOfUnit g site.useUnit).ffi = true := by
                  cases hpf : (permissionsOfUnit g site.useUnit).ffi with
                  | true => rfl
                  | false =>
                      simp [hunit, hpkg', hvis', hffi, hpf] at h
                refine ⟨d, rfl, hunit, hpkg, visible_from_condition hvis, ?_⟩
                intro _h
                exact hperm
          · have hvf : visibleFrom g d.access d.unit site.useUnit = false :=
              bool_eq_false_of_ne_true hvis
            have hpkg' : packageOfUnit g site.targetUnit = some site.targetPkg := by
              rw [← hunit]
              exact hpkg
            have hvf' : visibleFrom g d.access site.targetUnit site.useUnit = false := by
              rw [← hunit]
              exact hvf
            simp [hunit, hpkg', hvf'] at h
        · have hpkgFalse : packageOfUnit g site.targetUnit ≠ some site.targetPkg := by
            intro heq
            apply hpkg
            rw [hunit]
            exact heq
          simp [hunit, hpkgFalse] at h
      · simp [hunit] at h

private theorem checkImport_none_authorized {g : Graph} {p : Program}
    {site : ImportSite} (h : checkImport g p site = none) :
    ImportAuthorized g p site := by
  unfold checkImport at h
  cases hpkg : g.package site.targetPkg with
  | none => simp [hpkg] at h
  | some pkg =>
      cases hloc : g.unitLocation site.targetUnit with
      | none => simp [hpkg, hloc] at h
      | some tloc =>
          by_cases hdep : importsAllowed g (packageOfUnit g site.useUnit) site.targetPkg = true
          · by_cases hr : site.route = .prelude
            · have hps : checkPreludeSource g p site = none := by
                cases hp : checkPreludeSource g p site with
                | none => rfl
                | some failure => simp [hpkg, hloc, hdep, hr, hp] at h
              have hdecls := checkImportAfterEntry_none (by
                simpa [hpkg, hloc, hdep, hr, hps] using h)
              rcases hdecls with ⟨d, hfind, hunit, hunitPkg, hvis, hffi⟩
              exact ⟨pkg, hpkg, tloc, hloc, importsAllowed_sound hdep,
                (fun _ => checkPreludeSource_none_valid hps),
                Or.inl hr, d, hfind, hunit, hunitPkg, hvis, hffi⟩
            · by_cases he : isEntryLocation g tloc = true
              · simp [hpkg, hloc, hdep, hr, he] at h
              · have hefalse : isEntryLocation g tloc = false :=
                  bool_eq_false_of_ne_true (by intro hh; exact he hh)
                have hdecls := checkImportAfterEntry_none (by
                  simpa [hpkg, hloc, hdep, hr, hefalse] using h)
                rcases hdecls with ⟨d, hfind, hunit, hunitPkg, hvis, hffi⟩
                exact ⟨pkg, hpkg, tloc, hloc, importsAllowed_sound hdep,
                  (fun hpre => False.elim (hr hpre)),
                  Or.inr hefalse, d, hfind, hunit, hunitPkg, hvis, hffi⟩
          · have hdepfalse : importsAllowed g (packageOfUnit g site.useUnit) site.targetPkg = false :=
              bool_eq_false_of_ne_true hdep
            simp [hpkg, hloc, hdepfalse] at h

private theorem checkImports_none {g : Graph} {p : Program}
    (h : checkImports g p = none) :
    ∀ site, site ∈ p.imports → ImportAuthorized g p site := by
  intro site hmem
  exact checkImport_none_authorized (checksInOrder_none h hmem)

private theorem checkDerive_none_authorized {g : Graph} {p : Program}
    {req : DeriveRequest} (h : checkDerive g p req = none) :
    DeriveAuthorized g p req := by
  unfold checkDerive at h
  cases hres : req.result with
  | failed loc => simp [hres] at h
  | expanded tree =>
      simp [hres] at h
      unfold DeriveAuthorized
      rw [hres]
      cases hr : checkRestrictedExpr (permissionsOfUnit g req.targetUnit).restricted
          req.targetUnit tree with
      | some failure => simp [hr] at h
      | none =>
          cases hw : walkSelected g p req.targetUnit none tree with
          | some failure => simp [hr, hw] at h
          | none =>
              intro occ hmem
              exact restricted_none_implies_allowed hr hmem

private theorem checkDerives_none {g : Graph} {p : Program}
    (h : checkDerives g p = none) :
    ∀ req, req ∈ p.derives → DeriveAuthorized g p req := by
  intro req hmem
  exact checkDerive_none_authorized (checksInOrder_none h hmem)

private theorem originalRestricted_none_authorized {g : Graph} {p : Program}
    (h : checkOriginalRestricted g p = none)
    {u : UnitId} {e : Expr} {occ : RawRestrictedOccurrence}
    (hmem : (u, e) ∈ p.trees) (ho : OccursRestricted u e occ) :
    (permissionsOfUnit g u).restricted = true := by
  unfold checkOriginalRestricted at h
  exact restricted_none_implies_allowed (checksInOrder_none h hmem) ho

private theorem deriveRestricted_none_authorized {g : Graph} {p : Program}
    {req : DeriveRequest} {tree : Expr} {occ : RawRestrictedOccurrence}
    (h : checkDerives g p = none) (hmem : req ∈ p.derives)
    (hres : req.result = .expanded tree)
    (ho : OccursRestricted req.targetUnit tree occ) :
    (permissionsOfUnit g req.targetUnit).restricted = true := by
  have hauth := checkDerives_none h req hmem
  unfold DeriveAuthorized at hauth
  rw [hres] at hauth
  exact hauth occ ho

private theorem recipeFreeCheck_none {g : Graph}
    {u : UnitId} {d : Decl} {route : RefRoute}
    (h : recipeFreeCheck g u d route = none) :
    (route = .recipeFree →
      match packageOfUnit g d.unit with
      | none => True
      | some targetPkg => DependencyAllowed g (packageOfUnit g u) targetPkg) := by
  intro hr
  unfold recipeFreeCheck at h
  simp [hr] at h
  by_cases hcond : d.ffiOnly = true ∧ (permissionsOfUnit g u).ffi = false
  · simp [hcond] at h
  · simp [hcond] at h
    cases hpkg : packageOfUnit g d.unit with
    | none => trivial
    | some targetPkg =>
        have himp : importsAllowed g (packageOfUnit g u) targetPkg = true := by
          cases hi : importsAllowed g (packageOfUnit g u) targetPkg with
          | true => rfl
          | false => simp [hpkg, hi] at h
        exact importsAllowed_sound himp

private theorem checkAccess_none_visibility {g : Graph} {p : Program}
    {u : UnitId} {cur : Option DeclId}
    {target : DeclId} {use : RefUse} {route : RefRoute}
    (h : checkAccess g p u cur target use route = none) :
    ∃ d, p.findDecl target = some d ∧ VisibleCondition g d.access d.unit u := by
  unfold checkAccess at h
  cases hfind : p.findDecl target with
  | none => simp [hfind] at h
  | some d =>
      have hvis : visibleFrom g d.access d.unit u = true := by
        cases hv : visibleFrom g d.access d.unit u with
        | true => rfl
        | false => simp [hfind, hv] at h
      exact ⟨d, rfl, visible_from_condition hvis⟩

private theorem checkAccess_none_reference_ffi {g : Graph} {p : Program}
    {u : UnitId} {cur : Option DeclId}
    {target : DeclId} {use : RefUse} {route : RefRoute}
    (hdecl : DeclarationsAuthorized g p)
    (h : checkAccess g p u cur target use route = none) :
    ReferenceFfiAuthorized g p u cur target use route := by
  unfold checkAccess at h
  cases hfind : p.findDecl target with
  | none => simp [hfind] at h
  | some d =>
      have hvis : visibleFrom g d.access d.unit u = true := by
        cases hv : visibleFrom g d.access d.unit u with
        | true => rfl
        | false => simp [hfind, hv] at h
      have hbadFalse :
          (decide (d.kind = .externFn) && decide (use = .functionValue)) = false := by
        cases hb : (decide (d.kind = .externFn) && decide (use = .functionValue)) with
        | false => rfl
        | true => simp [hfind, hvis, hb] at h
      have hr : recipeFreeCheck g u d route = none := by
        cases hr0 : recipeFreeCheck g u d route with
        | none => rfl
        | some failure => simp [hfind, hvis, hbadFalse, hr0] at h
      have hrecipe := recipeFreeCheck_none hr
      cases hreq : requiresCurrentFfi d use with
      | false =>
          unfold ReferenceFfiAuthorized
          rw [hfind]
          simp [hbadFalse, hreq]
          exact hrecipe
      | true =>
          have hcurCheck :
              checkCurrentFfi p u cur = none := by
            simp [hfind, hvis, hbadFalse, hr, hreq] at h
            exact h
          have hcurValid := checkCurrentFfi_none hcurCheck
          have hfun := functionFfiAuthorized_of_current hdecl hcurValid
          have hperm : (permissionsOfUnit g u).ffi = true := by
            rcases hfun with ⟨id, d2, hid, hfind2, hunit, hffi, hpf⟩
            exact hpf
          unfold ReferenceFfiAuthorized
          rw [hfind]
          have hffiImpl : d.ffiOnly = true → (permissionsOfUnit g u).ffi = true := by
            intro _; exact hperm
          simp [hbadFalse, hreq, hfun]
          exact ⟨hffiImpl, hrecipe⟩


private def FactsSafe (g : Graph) (p : Program) (f : ExprFacts) : Prop :=
  (∀ r, r ∈ f.refs → ReferenceSafe g p r) ∧
  (∀ op, op ∈ f.ffiOps → FfiAuthorized g p op)

private theorem facts_update_internals_safe {g : Graph} {p : Program}
    {f : ExprFacts} {extra : List InternalEvent} (h : FactsSafe g p f) :
    FactsSafe g p { f with internals := f.internals ++ extra } := h

private theorem facts_append_safe {g : Graph} {p : Program}
    {a b : ExprFacts} (ha : FactsSafe g p a) (hb : FactsSafe g p b) :
    FactsSafe g p (a.append b) := by
  constructor
  · intro r hr
    simp only [ExprFacts.append, List.mem_append] at hr
    rcases hr with hr | hr
    · exact ha.1 r hr
    · exact hb.1 r hr
  · intro op hop
    simp only [ExprFacts.append, List.mem_append] at hop
    rcases hop with hop | hop
    · exact ha.2 op hop
    · exact hb.2 op hop

private theorem checkGenericCallBody_none_hasBody {p : Program}
    {target : DeclId} {use : RefUse}
    (h : checkGenericCallBody p target use = none) :
    ReferenceHasBodyFor p target use := by
  unfold checkGenericCallBody at h
  cases hfind : p.findDecl target with
  | none => simp [ReferenceHasBodyFor, hfind]
  | some d =>
      simp only [hfind] at h
      by_cases hgc : d.generic = true ∧ isCallLikeUse use = true
      · simp only [hgc] at h
        cases hb : findDefinitionBody p target with
        | none => simp [hb] at h
        | some pair =>
            rcases pair with ⟨unit, body⟩
            simp only [hb] at h
            by_cases hu : unit = d.unit
            · simp only [hu] at h
              have hdef := findDefinitionBody_some hb
              unfold ReferenceHasBodyFor
              rw [hfind]
              simp only [hgc]
              exact ⟨unit, body, hu, hdef⟩
            · simp [hu] at h
      · simp [ReferenceHasBodyFor, hfind, hgc]

mutual
  private theorem walkSelected_spec {g : Graph} {p : Program}
      {u : UnitId} {cur : Option DeclId} {e : Expr}
      (hdecl : DeclarationsAuthorized g p)
      (h : walkSelected g p u cur e = none) :
      FactsSafe g p (factsOfExpr p u cur e) := by
    cases e with
    | leaf loc =>
        constructor <;> intro x hx <;>
          simp [factsOfExpr, ExprFacts.empty] at hx
    | builtin loc kind args =>
        cases hkind : kind.isFfiBuiltin with
        | false =>
            have hargs : walkSelectedList g p u cur args = none := by
              simp [walkSelected, hkind] at h
              exact h
            have hself : FactsSafe g p
                { refs := [], ffiOps := [], internals := [] } := by
              constructor <;> intro x hx <;> simp at hx
            have hall := facts_append_safe hself
              (walkSelectedList_spec hdecl hargs)
            simpa [factsOfExpr, hkind, ExprFacts.append] using hall
        | true =>
            cases hcur : checkCurrentFfi p u cur with
            | some failure => simp [walkSelected, hkind, hcur] at h
            | none =>
                have hargs : walkSelectedList g p u cur args = none := by
                  simp [walkSelected, hkind, hcur] at h
                  exact h
                have hfun := functionFfiAuthorized_of_current hdecl
                  (checkCurrentFfi_none hcur)
                have hself : FactsSafe g p
                    { refs := [],
                      ffiOps := [{ unit := u, loc := loc, current := cur,
                                   kind := .builtin kind }],
                      internals := [] } := by
                  constructor
                  · intro r hr; simp at hr
                  · intro op hop
                    simp only [List.mem_singleton] at hop
                    subst op
                    simpa [FfiAuthorized] using hfun
                have hall := facts_append_safe hself
                  (walkSelectedList_spec hdecl hargs)
                simpa [factsOfExpr, hkind, ExprFacts.append] using hall
    | access loc target use route args =>
        cases hacc : checkAccess g p u cur target use route with
        | some failure => simp [walkSelected, hacc] at h
        | none =>
            cases hgen : checkGenericCallBody p target use with
            | some failure => simp [walkSelected, hacc, hgen] at h
            | none =>
                have hargs : walkSelectedList g p u cur args = none := by
                  simp [walkSelected, hacc, hgen] at h
                  exact h
                have hvis := checkAccess_none_visibility hacc
                have hbody := checkGenericCallBody_none_hasBody hgen
                have hrefFfi := checkAccess_none_reference_ffi hdecl hacc
                have hself : FactsSafe g p
                    { refs := [{ unit := u, loc := loc, target := target,
                                 use := use, route := route, current := cur }],
                      ffiOps := (match p.findDecl target with
                        | none => []
                        | some d =>
                            if requiresCurrentFfi d use then
                              [{ unit := u, loc := loc, current := cur,
                                 kind := .reference target use route }]
                            else []),
                      internals := [] } := by
                  constructor
                  · intro r hr
                    simp only [List.mem_singleton] at hr
                    subst r
                    exact ⟨hvis, hbody⟩
                  · intro op hop
                    cases hfind : p.findDecl target with
                    | none => simp [hfind] at hop
                    | some d =>
                        by_cases hreq : requiresCurrentFfi d use = true
                        · simp [hfind, hreq] at hop
                          subst op
                          simpa [FfiAuthorized] using hrefFfi
                        · have hreqFalse : requiresCurrentFfi d use = false :=
                            bool_eq_false_of_ne_true hreq
                          simp [hfind, hreqFalse] at hop
                have hall := facts_append_safe hself
                  (walkSelectedList_spec hdecl hargs)
                simpa [factsOfExpr, ExprFacts.append] using hall
    | condition loc comptime chosen cond thenBranch elseBranch =>
        cases hc : walkSelected g p u cur cond with
        | some failure => simp [walkSelected, hc] at h
        | none =>
            have hcondSpec := walkSelected_spec hdecl hc
            cases comptime with
            | true =>
                cases chosen with
                | true =>
                    have hbr : walkSelected g p u cur thenBranch = none := by
                      simp [walkSelected, hc] at h
                      exact h
                    have hall := facts_append_safe hcondSpec
                      (walkSelected_spec hdecl hbr)
                    simpa [factsOfExpr] using hall
                | false =>
                    have hbr : walkSelected g p u cur elseBranch = none := by
                      simp [walkSelected, hc] at h
                      exact h
                    have hall := facts_append_safe hcondSpec
                      (walkSelected_spec hdecl hbr)
                    simpa [factsOfExpr] using hall
            | false =>
                have hthen : walkSelected g p u cur thenBranch = none := by
                  cases ht : walkSelected g p u cur thenBranch with
                  | some failure => simp [walkSelected, hc, ht] at h
                  | none => rfl
                have helse : walkSelected g p u cur elseBranch = none := by
                  cases ht : walkSelected g p u cur thenBranch with
                  | some failure => simp [walkSelected, hc, ht] at h
                  | none =>
                      simp [walkSelected, hc, ht] at h
                      exact h
                have hboth := facts_append_safe
                  (walkSelected_spec hdecl hthen)
                  (walkSelected_spec hdecl helse)
                have hall := facts_append_safe hcondSpec hboth
                simpa [factsOfExpr] using hall
    | callableBody loc decl selected body =>
        cases selected with
        | false =>
            constructor <;> intro x hx <;>
              simp [factsOfExpr, ExprFacts.empty] at hx
        | true =>
            cases hfind : p.findDecl decl with
            | none => simp [walkSelected, hfind] at h
            | some d =>
                by_cases hunit : d.unit = u
                · have hbody : walkSelected g p u (some decl) body = none := by
                    simp [walkSelected, hfind, hunit] at h
                    exact h
                  simpa [factsOfExpr] using
                    (walkSelected_spec hdecl hbody)
                · simp [walkSelected, hfind, hunit] at h
    | seq nodes =>
        have hnodes : walkSelectedList g p u cur nodes = none := by
          simp [walkSelected] at h
          exact h
        simpa [factsOfExpr] using walkSelectedList_spec hdecl hnodes
    | indexExpr loc receiverShape indexShape receiver index =>
        have hleft : walkSelected g p u cur receiver = none := by
          cases hx : walkSelected g p u cur receiver with
          | some failure => simp [walkSelected, hx] at h
          | none => rfl
        have hright : walkSelected g p u cur index = none := by
          cases hx : walkSelected g p u cur receiver with
          | some failure => simp [walkSelected, hx] at h
          | none =>
              simp [walkSelected, hx] at h
              exact h
        have hall := facts_append_safe
          (walkSelected_spec hdecl hleft)
          (walkSelected_spec hdecl hright)
        simpa [factsOfExpr, ExprFacts.append]
          using facts_update_internals_safe hall
    | dynValue loc elementShape initial =>
        have hbody : walkSelected g p u cur initial = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelected_spec hdecl hbody)
    | dynBuffer loc elementShape count element =>
        have hleft : walkSelected g p u cur count = none := by
          cases hx : walkSelected g p u cur count with
          | some failure => simp [walkSelected, hx] at h
          | none => rfl
        have hright : walkSelected g p u cur element = none := by
          cases hx : walkSelected g p u cur count with
          | some failure => simp [walkSelected, hx] at h
          | none =>
              simp [walkSelected, hx] at h
              exact h
        have hall := facts_append_safe
          (walkSelected_spec hdecl hleft)
          (walkSelected_spec hdecl hright)
        simpa [factsOfExpr, ExprFacts.append]
          using facts_update_internals_safe hall
    | formatSite loc args =>
        have hargs : walkSelectedList g p u cur args = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelectedList_spec hdecl hargs)
    | sequencePattern loc shape subject =>
        have hsub : walkSelected g p u cur subject = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelected_spec hdecl hsub)

  private theorem walkSelectedList_spec {g : Graph} {p : Program}
      {u : UnitId} {cur : Option DeclId} {xs : List Expr}
      (hdecl : DeclarationsAuthorized g p)
      (h : walkSelectedList g p u cur xs = none) :
      FactsSafe g p (factsOfExprList p u cur xs) := by
    cases xs with
    | nil =>
        constructor <;> intro x hx <;>
          simp [factsOfExprList, ExprFacts.empty] at hx
    | cons x rest =>
        have hx : walkSelected g p u cur x = none := by
          cases hxx : walkSelected g p u cur x with
          | some failure => simp [walkSelectedList, hxx] at h
          | none => rfl
        have hrest : walkSelectedList g p u cur rest = none := by
          cases hxx : walkSelected g p u cur x with
          | some failure => simp [walkSelectedList, hxx] at h
          | none =>
              simp [walkSelectedList, hxx] at h
              exact h
        have hall := facts_append_safe
          (walkSelected_spec hdecl hx)
          (walkSelectedList_spec hdecl hrest)
        simpa [factsOfExprList, ExprFacts.append] using hall
end

private theorem indexInternalEvents_valid {u : UnitId} {loc : Nat}
    {receiverShape indexShape : ValueShape} {ev : InternalEvent}
    (h : ev ∈ indexInternalEvents u loc receiverShape indexShape) :
    InternalEventValid ev := by
  cases receiverShape with
  | slice =>
      cases indexShape with
      | u64Range =>
          simp [indexInternalEvents] at h
          rw [h]
          exact ⟨rfl, rfl⟩
      | integer =>
          simp [indexInternalEvents] at h
          rcases h with h1 | h2
          · rw [h1]
            exact ⟨rfl, rfl⟩
          · rw [h2]
            exact ⟨rfl, rfl⟩
      | slice => simp [indexInternalEvents] at h
      | pointer => simp [indexInternalEvents] at h
      | other => simp [indexInternalEvents] at h
  | pointer => cases indexShape <;> simp [indexInternalEvents] at h
  | integer => cases indexShape <;> simp [indexInternalEvents] at h
  | u64Range => cases indexShape <;> simp [indexInternalEvents] at h
  | other => cases indexShape <;> simp [indexInternalEvents] at h

private theorem patternInternalEvents_valid {u : UnitId} {loc : Nat}
    {shape : ValueShape} {ev : InternalEvent}
    (h : ev ∈ patternInternalEvents u loc shape) : InternalEventValid ev := by
  unfold patternInternalEvents at h
  cases shape with
  | slice =>
      simp at h
      rcases h with rfl | rfl
      · rfl
      · rfl
  | pointer => simp at h
  | integer => simp at h
  | u64Range => simp at h
  | other => simp at h

mutual
  private theorem factsInternalsExpr_valid {p : Program} {u : UnitId}
      {cur : Option DeclId} {e : Expr} {ev : InternalEvent}
      (h : ev ∈ (factsOfExpr p u cur e).internals) :
      InternalEventValid ev := by
    cases e with
    | leaf _ => simp [factsOfExpr, ExprFacts.empty] at h
    | builtin _ _ args =>
        simp [factsOfExpr, ExprFacts.append] at h
        exact factsInternalsList_valid h
    | access _ _ _ _ args =>
        simp [factsOfExpr, ExprFacts.append] at h
        exact factsInternalsList_valid h
    | condition _ comptime chosen cond thenBranch elseBranch =>
        simp [factsOfExpr, ExprFacts.append, List.mem_append] at h
        cases comptime with
        | true =>
            cases chosen with
            | true =>
                rcases h with hc | hb
                · exact factsInternalsExpr_valid hc
                · exact factsInternalsExpr_valid hb
            | false =>
                rcases h with hc | hb
                · exact factsInternalsExpr_valid hc
                · exact factsInternalsExpr_valid hb
        | false =>
            simp [List.mem_append] at h
            rcases h with hc | ht | he
            · exact factsInternalsExpr_valid hc
            · exact factsInternalsExpr_valid ht
            · exact factsInternalsExpr_valid he
    | callableBody _ _ selected body =>
        cases selected with
        | false => simp [factsOfExpr, ExprFacts.empty] at h
        | true =>
            simp [factsOfExpr] at h
            exact factsInternalsExpr_valid h
    | seq nodes =>
        simp [factsOfExpr] at h
        exact factsInternalsList_valid h
    | indexExpr _ _ _ receiver index =>
        simp [factsOfExpr, ExprFacts.append, List.mem_append] at h
        rcases h with hl | hr | hev
        · exact factsInternalsExpr_valid hl
        · exact factsInternalsExpr_valid hr
        · exact indexInternalEvents_valid hev
    | dynValue _ _ initial =>
        simp [factsOfExpr, List.mem_append] at h
        rcases h with hi | hev
        · exact factsInternalsExpr_valid hi
        · rcases hev with rfl; trivial
    | dynBuffer _ _ count element =>
        simp [factsOfExpr, ExprFacts.append, List.mem_append] at h
        rcases h with hc | he | hev
        · exact factsInternalsExpr_valid hc
        · exact factsInternalsExpr_valid he
        · rcases hev with rfl; trivial
    | formatSite _ args =>
        simp [factsOfExpr, List.mem_append] at h
        rcases h with hargs | hev
        · exact factsInternalsList_valid hargs
        · rcases hev with rfl; trivial
    | sequencePattern _ _ subject =>
        simp [factsOfExpr, List.mem_append] at h
        rcases h with hsub | hev
        · exact factsInternalsExpr_valid hsub
        · exact patternInternalEvents_valid hev

  private theorem factsInternalsList_valid {p : Program} {u : UnitId}
      {cur : Option DeclId} {xs : List Expr} {ev : InternalEvent}
      (h : ev ∈ (factsOfExprList p u cur xs).internals) :
      InternalEventValid ev := by
    cases xs with
    | nil => simp [factsOfExprList, ExprFacts.empty] at h
    | cons x rest =>
        simp [factsOfExprList, ExprFacts.append, List.mem_append] at h
        rcases h with hx | hrest
        · exact factsInternalsExpr_valid hx
        · exact factsInternalsList_valid hrest
end

private theorem internalEventsExpr_valid {u : UnitId} {e : Expr}
    {ev : InternalEvent} (h : ev ∈ internalEventsExpr u e) :
    InternalEventValid ev := by
  unfold internalEventsExpr at h
  exact factsInternalsExpr_valid h

private theorem internalEventsList_valid {u : UnitId} {xs : List Expr}
    {ev : InternalEvent} (h : ev ∈ internalEventsList u xs) :
    InternalEventValid ev := by
  unfold internalEventsList at h
  exact factsInternalsList_valid h

private theorem internalEventsSyntax_valid {xs : List (UnitId × Expr)}
    {ev : InternalEvent} (h : ev ∈ internalEventsTrees xs) :
    InternalEventValid ev := by
  induction xs with
  | nil => simp [internalEventsTrees, concatMapList] at h
  | cons entry rest ih =>
      simp [internalEventsTrees, concatMapList] at h
      rcases h with hhead | htail
      · exact internalEventsExpr_valid hhead
      · exact ih htail

private theorem internalEventsDerives_valid {ds : List DeriveRequest}
    {ev : InternalEvent} (h : ev ∈ internalEventsDerives ds) :
    InternalEventValid ev := by
  induction ds with
  | nil => simp [internalEventsDerives, concatMapList] at h
  | cons req rest ih =>
      simp [internalEventsDerives, concatMapList] at h
      rcases h with hhead | htail
      · cases hres : req.result with
        | failed loc =>
            rw [hres] at hhead
            simp at hhead
        | expanded tree =>
            simp [hres] at hhead
            exact internalEventsExpr_valid hhead
      · exact ih htail

private theorem internal_origin {p : Program} {ev : InternalEvent}
    (h : ev ∈ programInternalEvents p) : InternalEventValid ev := by
  unfold programInternalEvents at h
  rcases List.mem_append.mp h with htree | hderive
  · exact internalEventsSyntax_valid htree
  · exact internalEventsDerives_valid hderive


private theorem checksInOrder_tail {α : Type} {f : α → CheckResult}
    {x : α} {xs : List α} (h : checksInOrder f (x :: xs) = none) :
    checksInOrder f xs = none := by
  have hx := checksInOrder_none h (List.mem_cons_self)
  simp [checksInOrder, hx] at h
  exact h

private theorem checkDerive_none_walk {g : Graph} {p : Program}
    {req : DeriveRequest} {tree : Expr}
    (hres : req.result = .expanded tree) (h : checkDerive g p req = none) :
    walkSelected g p req.targetUnit none tree = none := by
  unfold checkDerive at h
  rw [hres] at h
  cases hr : checkRestrictedExpr (permissionsOfUnit g req.targetUnit).restricted
      req.targetUnit tree with
  | some failure => simp [hr] at h
  | none =>
      cases hw : walkSelected g p req.targetUnit none tree with
      | some failure => simp [hr, hw] at h
      | none => rfl

private theorem syntax_refs_safe {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {xs : List (UnitId × Expr)}
    (h : checksInOrder (fun entry =>
      walkSelected g p entry.1 none entry.2) xs = none)
    {r : RawReference}
    (hmem : r ∈ concatMapList (fun entry => refsOfExpr p entry.1 none entry.2) xs) :
    ReferenceSafe g p r := by
  induction xs with
  | nil => simp [concatMapList] at hmem
  | cons entry rest ih =>
      have hwalk := checksInOrder_none h (List.mem_cons_self (a := entry))
      have hrest := checksInOrder_tail h
      have hspec := (walkSelected_spec hdecl hwalk).1
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · exact hspec r (by simpa [refsOfExpr] using hhead)
      · exact ih hrest htail

private theorem syntax_ffi_authorized {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {xs : List (UnitId × Expr)}
    (h : checksInOrder (fun entry =>
      walkSelected g p entry.1 none entry.2) xs = none)
    {op : RawFfiOperation}
    (hmem : op ∈ concatMapList (fun entry => ffiOpsExpr p entry.1 none entry.2) xs) :
    FfiAuthorized g p op := by
  induction xs with
  | nil => simp [concatMapList] at hmem
  | cons entry rest ih =>
      have hwalk := checksInOrder_none h (List.mem_cons_self (a := entry))
      have hrest := checksInOrder_tail h
      have hspec := (walkSelected_spec hdecl hwalk).2
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · exact hspec op hhead
      · exact ih hrest htail

private theorem derives_refs_safe {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {ds : List DeriveRequest}
    (h : checksInOrder (checkDerive g p) ds = none)
    {r : RawReference}
    (hmem : r ∈ concatMapList (fun req =>
      match req.result with
      | .failed _ => []
      | .expanded tree => refsOfExpr p req.targetUnit none tree) ds) :
    ReferenceSafe g p r := by
  induction ds with
  | nil => simp [concatMapList] at hmem
  | cons req rest ih =>
      have hreq := checksInOrder_none h (List.mem_cons_self (a := req))
      have hrest := checksInOrder_tail h
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · cases hres : req.result with
        | failed loc =>
            rw [hres] at hhead
            simp at hhead
        | expanded tree =>
            rw [hres] at hhead
            have hwalk := checkDerive_none_walk hres hreq
            have hspec := (walkSelected_spec hdecl hwalk).1
            exact hspec r (by simpa [refsOfExpr] using hhead)
      · exact ih hrest htail

private theorem derives_ffi_authorized {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {ds : List DeriveRequest}
    (h : checksInOrder (checkDerive g p) ds = none)
    {op : RawFfiOperation}
    (hmem : op ∈ concatMapList (fun req =>
      match req.result with
      | .failed _ => []
      | .expanded tree => ffiOpsExpr p req.targetUnit none tree) ds) :
    FfiAuthorized g p op := by
  induction ds with
  | nil => simp [concatMapList] at hmem
  | cons req rest ih =>
      have hreq := checksInOrder_none h (List.mem_cons_self (a := req))
      have hrest := checksInOrder_tail h
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · cases hres : req.result with
        | failed loc =>
            rw [hres] at hhead
            simp at hhead
        | expanded tree =>
            rw [hres] at hhead
            have hwalk := checkDerive_none_walk hres hreq
            have hspec := (walkSelected_spec hdecl hwalk).2
            exact hspec op hhead
      · exact ih hrest htail

private theorem importReference_hasBody {p : Program} {site : ImportSite} :
    ReferenceHasBody p (importReference site) := by
  dsimp [ReferenceHasBody, ReferenceHasBodyFor, importReference]
  cases hfind : p.findDecl site.targetDecl with
  | none => trivial
  | some d =>
      have huse : isCallLikeUse RefUse.importSymbol = false := rfl
      simp [huse]

private theorem imports_list_refs_safe {g : Graph} {p : Program}
    {sites : List ImportSite}
    (h : checksInOrder (checkImport g p) sites = none) {r : RawReference}
    (hmem : r ∈ concatMapList (fun site => [importReference site]) sites) :
    ReferenceSafe g p r := by
  induction sites with
  | nil => simp [concatMapList] at hmem
  | cons site rest ih =>
      have hsite := checksInOrder_none h (List.mem_cons_self (a := site))
      have hrest := checksInOrder_tail h
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · rw [hhead]
        have hauth := checkImport_none_authorized hsite
        rcases hauth with ⟨_pkg, _hpkg, _tloc, _hloc, _hdep, _hpre, _hentry,
          d, hfind, _hunit, _hpkgDecl, hvis, _hffi⟩
        exact ⟨⟨d, hfind, hvis⟩, importReference_hasBody⟩
      · exact ih hrest htail

private theorem imports_refs_safe {g : Graph} {p : Program}
    (h : checkImports g p = none) {r : RawReference}
    (hmem : r ∈ concatMapList (fun site => [importReference site]) p.imports) :
    ReferenceSafe g p r := by
  unfold checkImports at h
  exact imports_list_refs_safe h hmem

private theorem imports_ffi_authorized {g : Graph} {p : Program}
    (h : checkImports g p = none) {op : RawFfiOperation}
    (hmem : op ∈ importFfiOps p) : FfiAuthorized g p op := by
  unfold importFfiOps at hmem
  rcases List.mem_map.mp hmem with ⟨site, hsiteMem, rfl⟩
  unfold checkImports at h
  have hsite := checksInOrder_none h hsiteMem
  have hauth := checkImport_none_authorized hsite
  rcases hauth with ⟨_pkg, _hpkg, _tloc, _hloc, _hdep, _hpre, _hentry,
    d, hfind, _hunit, _hpkgDecl, _hvis, hffi⟩
  unfold FfiAuthorized
  simp [hfind]
  exact hffi

private theorem program_refs_safe {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) {r : RawReference}
    (hmem : r ∈ programReferences p) : ReferenceSafe g p r := by
  have parts := checkProgram_accepted_parts hcheck
  have hdecl := checkDeclarations_none parts.2.2.1
  rw [programReferences] at hmem
  rcases List.mem_append.mp hmem with htree | hrest
  · have hs := parts.2.2.2.2.2
    unfold checkSelected at hs
    exact syntax_refs_safe hdecl hs htree
  · rcases List.mem_append.mp hrest with himp | hder
    · exact imports_refs_safe parts.2.2.2.1 himp
    · have hd := parts.2.2.2.2.1
      unfold checkDerives at hd
      exact derives_refs_safe hdecl hd hder

private theorem visible_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) {r : RawReference}
    (hmem : r ∈ programReferences p) : VisibleAuthorized g p r :=
  (program_refs_safe hcheck hmem).1

private theorem generic_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) {r : RawReference}
    (hmem : r ∈ programReferences p) : ReferenceGenericAuthorized g p r := by
  have parts := checkProgram_accepted_parts hcheck
  have hbody := (program_refs_safe hcheck hmem).2
  unfold ReferenceGenericAuthorized
  cases hfind : p.findDecl r.target with
  | none => simp
  | some d =>
      by_cases hgc : d.generic = true ∧ isCallLikeUse r.use = true
      · simp only [hgc]
        unfold ReferenceHasBody at hbody
        unfold ReferenceHasBodyFor at hbody
        rw [hfind] at hbody
        simp only [hgc] at hbody
        rcases hbody with ⟨unit, body, hunit, hdef⟩
        cases hdef with
        | root loc hmemTree =>
            refine ⟨unit, body, hunit, DefinitionBody.root loc hmemTree, ?_⟩
            intro occ hocc
            have hoccU : OccursRestricted unit body occ := by
              rw [hunit]
              exact hocc
            have hcall : OccursRestricted unit
                (.callableBody loc r.target true body) occ :=
              OccursRestricted.callableBody hoccU
            have hperm := originalRestricted_none_authorized parts.1 hmemTree hcall
            rw [← hunit]
            exact hperm
      · simp only [hgc]
        trivial

private theorem ffi_use_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) {op : RawFfiOperation}
    (hmem : op ∈ programFfiOperations p) : FfiAuthorized g p op := by
  have parts := checkProgram_accepted_parts hcheck
  have hdecl := checkDeclarations_none parts.2.2.1
  unfold programFfiOperations at hmem
  rcases List.mem_append.mp hmem with htree | hrest
  · have hs := parts.2.2.2.2.2
    unfold checkSelected at hs
    exact syntax_ffi_authorized hdecl hs htree
  · rcases List.mem_append.mp hrest with hder | himp
    · have hd := parts.2.2.2.2.1
      unfold checkDerives at hd
      exact derives_ffi_authorized hdecl hd hder
    · exact imports_ffi_authorized parts.2.2.2.1 himp

private theorem generated_rechecked {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) {req : DeriveRequest}
    (hmem : req ∈ p.derives) {tree : Expr} (hres : req.result = .expanded tree) :
    ∀ occ, OccursRestricted req.targetUnit tree occ →
      (permissionsOfUnit g req.targetUnit).restricted = true := by
  have parts := checkProgram_accepted_parts hcheck
  have hd := checkDerives_none parts.2.2.2.2.1
  have hreq := hd req hmem
  unfold DeriveAuthorized at hreq
  rw [hres] at hreq
  exact hreq

private theorem accepted_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted) : Authorized g p := by
  have parts := checkProgram_accepted_parts hcheck
  have hdecl := checkDeclarations_none parts.2.2.1
  refine {
    restricted := ?_
    visible := ?_
    ffi := ?_
    declarations := hdecl
    imports := ?_
    generated := ?_
    generic := ?_
    internal := ?_
  }
  · intro occ ho
    cases ho with
    | sourceTree hmem hocc =>
        have hunit := occurs_unit hocc
        rw [hunit]
        exact originalRestricted_none_authorized parts.1 hmem hocc
    | derive hmem hres hocc =>
        have hunit := occurs_unit hocc
        rw [hunit]
        have hd := parts.2.2.2.2.1
        unfold checkDerives at hd
        exact deriveRestricted_none_authorized hd hmem hres hocc
  · intro ref
    exact visible_authorized hcheck ref.property
  · intro op
    exact ffi_use_authorized hcheck op.property
  · intro site hmem
    exact checkImports_none parts.2.2.2.1 site hmem
  · intro req hmem
    exact checkDerives_none parts.2.2.2.2.1 req hmem
  · intro ref
    exact generic_authorized hcheck ref.property
  · intro ev
    exact internal_origin ev.property

private theorem scan_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted)
    {occ : RawRestrictedOccurrence} (ho : ProgramRestrictedOccurs p occ) :
    (permissionsOfUnit g occ.unit).restricted = true :=
  (accepted_authorized hcheck).restricted occ ho

private theorem restricted_occurrence_without_permission_rejected {g : Graph}
    {p : Program} {occ : RawRestrictedOccurrence}
    (ho : ProgramRestrictedOccurs p occ)
    (hno : (permissionsOfUnit g occ.unit).restricted ≠ true) :
    checkProgram g p ≠ .accepted := by
  intro hacc
  exact hno (scan_authorized hacc ho)

private theorem generated_occurrence_without_permission_rejected {g : Graph}
    {p : Program} {req : DeriveRequest} {tree : Expr}
    {occ : RawRestrictedOccurrence}
    (hmem : req ∈ p.derives) (hres : req.result = .expanded tree)
    (ho : OccursRestricted req.targetUnit tree occ)
    (hno : (permissionsOfUnit g req.targetUnit).restricted ≠ true) :
    checkProgram g p ≠ .accepted := by
  intro hacc
  exact hno (generated_rechecked hacc hmem hres occ ho)

private theorem invisible_reference_rejected {g : Graph} {p : Program}
    {r : RawReference} (hmem : r ∈ programReferences p)
    (hno : ¬ VisibleAuthorized g p r) :
    checkProgram g p ≠ .accepted := by
  intro hacc
  exact hno (visible_authorized hacc hmem)

private theorem accepted_generic_call_has_definition_body {g : Graph} {p : Program}
    {r : RawReference} {d : Decl}
    (hacc : checkProgram g p = .accepted)
    (hmem : r ∈ programReferences p)
    (hfind : p.findDecl r.target = some d)
    (hgeneric : d.generic = true) (huse : isCallLikeUse r.use = true) :
    ∃ unit body, unit = d.unit ∧ DefinitionBody p r.target unit body := by
  have hg := generic_authorized hacc hmem
  unfold ReferenceGenericAuthorized at hg
  simp only [hfind] at hg
  have hcond : d.generic = true ∧ isCallLikeUse r.use = true := ⟨hgeneric, huse⟩
  rw [ite_eq_left hcond] at hg
  rcases hg with ⟨unit, body, hunit, hbody, _⟩
  exact ⟨unit, body, hunit, hbody⟩

private theorem generic_call_without_body_rejected {g : Graph} {p : Program}
    {r : RawReference} {d : Decl}
    (hmem : r ∈ programReferences p)
    (hfind : p.findDecl r.target = some d)
    (hgeneric : d.generic = true) (huse : isCallLikeUse r.use = true)
    (hno : ¬ ∃ unit body, unit = d.unit ∧ DefinitionBody p r.target unit body) :
    checkProgram g p ≠ .accepted := by
  intro hacc
  exact hno (accepted_generic_call_has_definition_body hacc hmem hfind hgeneric huse)

private theorem accepted_import_authorized {g : Graph} {p : Program}
    (hacc : checkProgram g p = .accepted) {site : ImportSite}
    (hmem : site ∈ p.imports) :
    ImportAuthorized g p site :=
  (accepted_authorized hacc).imports site hmem

private theorem import_package_mismatch_rejected {g : Graph} {p : Program}
    {site : ImportSite} {d : Decl}
    (hmem : site ∈ p.imports)
    (hfind : p.findDecl site.targetDecl = some d)
    (hmis : packageOfUnit g d.unit ≠ some site.targetPkg) :
    checkProgram g p ≠ .accepted := by
  intro hacc
  have hauth := accepted_import_authorized hacc hmem
  rcases hauth with ⟨_pkg, _hpkg, _tloc, _hloc, _hdep, _hpre, _hentry,
    d', hfind', _hunit, hpkg, _hvis, _hffi⟩
  rw [hfind] at hfind'
  cases hfind'
  exact hmis hpkg

private theorem no_function_ffi_authorized_none {g : Graph} {p : Program}
    {u : UnitId} : ¬ FunctionFfiAuthorized g p u none := by
  rintro ⟨id, d, hid, _, _, _⟩
  cases hid


/-! ## Minimal mathematical witnesses -/

private def mkDecl (id : DeclId) (loc : Nat) (unit : UnitId)
    (kind : DeclKind) (access : AccessMode)
    (ffiOnly : Bool := false) (isFfi : Bool := false)
    (exposesCAbi : Bool := false) (generic : Bool := false)
    (symbolName : Nat := 0) : Decl :=
  { id := id, loc := loc, unit := unit, symbolName := symbolName,
    kind := kind, access := access, generic := generic,
    ffiOnly := ffiOnly, isFfi := isFfi, exposesCAbi := exposesCAbi }

private def lookupDeclList (ds : List Decl) (id : DeclId) : Option Decl :=
  match ds with
  | [] => none
  | d :: rest => if d.id = id then some d else lookupDeclList rest id

private def mkProgram (ds : List Decl) (trees : List (UnitId × Expr))
    (imports : List ImportSite := []) (derives : List DeriveRequest := []) :
    Program :=
  { decl := lookupDeclList ds
    declIds := ds.map (fun d => d.id)
    trees := trees
    imports := imports
    derives := derives }

private def declSPublic : Decl :=
  mkDecl 40 1040 3 .function .pub (generic := true)

private def declUMain : Decl := mkDecl 41 1041 0 .function .pub

private def declUCallback : Decl := mkDecl 17 1017 0 .function .pub

/-- Any occurrence in either branch of a condition is rejected by the
permission-free restricted scan, whether or not the branch is selected. -/
private theorem restricted_branch_occurrence_rejected {u : UnitId}
    {loc : Nat} {comptime chosen : Bool} {cond thenBranch elseBranch : Expr}
    {occ : RawRestrictedOccurrence}
    (ho : OccursRestricted u thenBranch occ ∨
      OccursRestricted u elseBranch occ) :
    checkRestrictedExpr false u
      (.condition loc comptime chosen cond thenBranch elseBranch) = some () := by
  cases h : checkRestrictedExpr false u
      (.condition loc comptime chosen cond thenBranch elseBranch) with
  | none =>
      have hno := check_false_none_no_occ h
      rcases ho with hb | hb
      · exact (hno occ (OccursRestricted.thenBranch hb)).elim
      · exact (hno occ (OccursRestricted.elseBranch hb)).elim
  | some _ => rfl

/-- Refutes that a restricted occurrence can pass without permission. -/
private theorem restricted_occurrence_rejected {u : UnitId} {e : Expr}
    {occ : RawRestrictedOccurrence} (ho : OccursRestricted u e occ) :
    checkRestrictedExpr false u e = some () := by
  cases h : checkRestrictedExpr false u e with
  | none => exact (check_false_none_no_occ h occ ho).elim
  | some _ => rfl

/-- FFI permission does not grant permission for a restricted builtin. -/
private theorem ffi_permission_does_not_allow_restricted (perm : Permissions)
    {u : UnitId} {loc : Nat} {kind : BuiltinKind} {args : List Expr}
    (hffi : perm.ffi = true) (hrestricted : perm.restricted = false)
    (hk : kind.isRestricted = true) :
    checkRestrictedExpr perm.restricted u (.builtin loc kind args) = some () := by
  rw [hrestricted]
  have _h := hffi
  exact restricted_occurrence_rejected
    (OccursRestricted.builtin (u := u) (loc := loc) (kind := kind)
      (args := args) hk)

/-- Refutes substituting package FFI permission for a current FFI function:
a non-FFI declaration fails the current-FFI check. -/
private theorem checkCurrentFfi_rejects_non_ffi {p : Program} {u : UnitId}
    {id : DeclId} {d : Decl} (hfind : p.findDecl id = some d)
    (hunit : d.unit = u) (hffi : d.isFfi = false) :
    checkCurrentFfi p u (some id) = some () := by
  simp [checkCurrentFfi, hfind, hunit, hffi]

/-- Refutes skipping the current-FFI check for an FFI builtin on the selected
branch. -/
private theorem selected_ffi_builtin_rejected_without_ffi_function {g : Graph}
    {p : Program} {u : UnitId} {cur : Option DeclId} {loc : Nat}
    {kind : BuiltinKind} {args : List Expr}
    (hk : kind.isFfiBuiltin = true)
    (hcur : checkCurrentFfi p u cur = some ()) :
    walkSelected g p u cur (.builtin loc kind args) = some () := by
  simp [walkSelected, hk, hcur]

/-- `walkSelected` descends only into the selected branch of a condition. -/
private theorem condition_walks_only_selected_branch {g : Graph} {p : Program}
    {u : UnitId} {cur : Option DeclId} {loc : Nat}
    {cond thenBranch elseBranch : Expr}
    (hcond : walkSelected g p u cur cond = none) :
    walkSelected g p u cur
        (.condition loc true true cond thenBranch elseBranch) =
      walkSelected g p u cur thenBranch ∧
    walkSelected g p u cur
        (.condition loc true false cond thenBranch elseBranch) =
      walkSelected g p u cur elseBranch := by
  simp [walkSelected, hcond]

/-- From the total theorem: an accepted FFI builtin operation is issued by an
FFI function in a unit with FFI permission. -/
private theorem accepted_ffi_builtin_requires_function_ffi {g : Graph}
    {p : Program} {op : RawFfiOperation}
    (hacc : checkProgram g p = .accepted)
    (hmem : op ∈ programFfiOperations p) {kind : BuiltinKind}
    (hkind : op.kind = .builtin kind) :
    ∃ id d, op.current = some id ∧ p.findDecl id = some d ∧
      d.unit = op.unit ∧ d.isFfi = true ∧
      (permissionsOfUnit g op.unit).ffi = true := by
  have hfun : FunctionFfiAuthorized g p op.unit op.current := by
    simpa only [FfiAuthorized, hkind] using
      (accepted_authorized hacc).ffi ⟨op, hmem⟩
  simpa only [FunctionFfiAuthorized] using hfun

/-- From the total theorem: an accepted FFI-needing declaration requires its
package's FFI permission. -/
private theorem accepted_declaration_requires_package_ffi {g : Graph}
    {p : Program} {id : DeclId} {d : Decl}
    (hacc : checkProgram g p = .accepted) (hid : id ∈ p.declIds)
    (hdecl : p.decl id = some d) (hneed : needsFfiDeclaration d = true) :
    (permissionsOfUnit g d.unit).ffi = true :=
  (accepted_authorized hacc).declarations id hid d hdecl |>.1 hneed

/-- From the total theorem: an accepted prelude import satisfies the fixed
standard source relation. -/
private theorem accepted_prelude_import_source_valid {g : Graph}
    {p : Program} {site : ImportSite}
    (hacc : checkProgram g p = .accepted) (hmem : site ∈ p.imports)
    (hroute : site.route = .prelude) :
    PreludeSourceValid g p site := by
  have hauth := (accepted_authorized hacc).imports site hmem
  rcases hauth with ⟨_pkg, _hpkg, _tloc, _hloc, _hdep, hpre, _hentry,
    _d, _hfind, _hunit, _hpkgd, _hvis, _hffi⟩
  exact hpre hroute

/-- From the total theorem: an accepted extern reference call requires an FFI
current function and its unit's FFI permission. -/
private theorem accepted_extern_reference_requires_function_ffi {g : Graph}
    {p : Program} {op : RawFfiOperation}
    (hacc : checkProgram g p = .accepted)
    (hmem : op ∈ programFfiOperations p) {target : DeclId} {use : RefUse}
    {route : RefRoute} {d : Decl}
    (hkind : op.kind = .reference target use route)
    (hfind : p.findDecl target = some d) (hextern : d.kind = .externFn) :
    ∃ id df, op.current = some id ∧ p.findDecl id = some df ∧
      df.unit = op.unit ∧ df.isFfi = true ∧
      (permissionsOfUnit g op.unit).ffi = true := by
  have hffi : ReferenceFfiAuthorized g p op.unit op.current target use route := by
    simpa only [FfiAuthorized, hkind] using
      (accepted_authorized hacc).ffi ⟨op, hmem⟩
  unfold ReferenceFfiAuthorized at hffi
  rw [hfind] at hffi
  have hreq : requiresCurrentFfi d use = true := by
    unfold requiresCurrentFfi
    simp [hextern]
  cases hb : (decide (d.kind = .externFn) && decide (use = .functionValue)) with
  | true => simp [hb] at hffi
  | false =>
      simp only [hb, Bool.false_eq_true, ite_false, hreq, ite_true] at hffi
      rcases hffi with ⟨hfun, _, _⟩
      have hfun' := (by simpa only [FunctionFfiAuthorized] using hfun :
        ∃ id df, op.current = some id ∧ p.findDecl id = some df ∧
          df.unit = op.unit ∧ df.isFfi = true ∧
          (permissionsOfUnit g op.unit).ffi = true)
      exact hfun'

/-- Pattern matching on a slice receiver emits the two internal slice events
for every unit and source location; their origin records the pattern shape. -/
private theorem sequence_pattern_internal_events (u : UnitId) (loc leafLoc : Nat) :
    internalEventsExpr u (.sequencePattern loc .slice (.leaf leafLoc)) =
      [{ unit := u, loc := loc, op := .sliceGetLen,
         origin := .slicePattern .slice },
       { unit := u, loc := loc, op := .sliceGetPtr,
         origin := .slicePattern .slice }] ∧
    ∀ ev, ev ∈ internalEventsExpr u (.sequencePattern loc .slice (.leaf leafLoc)) →
      InternalEventValid ev := by
  constructor
  · simp [internalEventsExpr, factsOfExpr, ExprFacts.empty, patternInternalEvents]
  · intro ev hev
    exact internalEventsExpr_valid hev

private def mixedPublicBody : Expr :=
  .seq [.builtin 4101 .SliceGetLen [.leaf 4102],
        .access 4103 17 .call .direct []]

private def mixedPublicTree : Expr :=
  .callableBody 4100 40 true mixedPublicBody

private def mixedProgram : Program :=
  mkProgram
    [declSPublic, declUMain, declUCallback]
    [(3, mixedPublicTree),
      (0, .callableBody 4110 41 true
        (.seq [.access 4111 40 .call .direct [],
               .indexExpr 4120 .slice .u64Range (.leaf 4121) (.leaf 4122)])),
      (0, .callableBody 4140 17 true (.leaf 4141))]
    []
    [ { loc := 4130, targetUnit := 0, traitUnit := 3,
        result := .expanded
          (.indexExpr 4131 .slice .u64Range (.leaf 4132) (.leaf 4133)) } ]

private theorem mixed_program_accepted :
    checkProgram demoGraph mixedProgram = .accepted := by
  decide

private theorem mixed_program_authorized :
    Authorized demoGraph mixedProgram :=
  accepted_authorized mixed_program_accepted

private def mixedRestrictedOccurrence : RawRestrictedOccurrence :=
  { unit := 3, loc := 4101, kind := .SliceGetLen }

private theorem mixed_public_tree_mem : (3, mixedPublicTree) ∈ mixedProgram.trees := by
  simp [mixedProgram, mkProgram, mixedPublicTree]

private theorem mixed_restricted_occurs :
    OccursRestricted 3 mixedPublicTree mixedRestrictedOccurrence := by
  unfold mixedPublicTree mixedPublicBody mixedRestrictedOccurrence
  apply OccursRestricted.callableBody
  apply OccursRestricted.seq
  · exact List.mem_cons_self
  · exact OccursRestricted.builtin (by decide)

private theorem mixed_program_restricted_occurs :
    ProgramRestrictedOccurs mixedProgram mixedRestrictedOccurrence :=
  ProgramRestrictedOccurs.sourceTree mixed_public_tree_mem mixed_restricted_occurs

private theorem mixed_program_restricted_occurrence_authorized :
    ProgramRestrictedOccurs mixedProgram mixedRestrictedOccurrence ∧
      (permissionsOfUnit demoGraph mixedRestrictedOccurrence.unit).restricted = true := by
  constructor
  · exact mixed_program_restricted_occurs
  · exact (accepted_authorized mixed_program_accepted).restricted
      mixedRestrictedOccurrence mixed_program_restricted_occurs

private def mixedCallRef : RawReference :=
  { unit := 0, loc := 4111, target := 40, use := .call, route := .direct,
    current := some 41 }

private theorem mixed_call_ref_mem : mixedCallRef ∈ programReferences mixedProgram := by
  decide

private theorem mixed_public_body_defined :
    DefinitionBody mixedProgram 40 3 mixedPublicBody := by
  apply DefinitionBody.root 4100
  simp [mixedProgram, mkProgram, mixedPublicTree]

private theorem mixed_generic_call_authorized :
    ReferenceGenericAuthorized demoGraph mixedProgram mixedCallRef :=
  generic_authorized mixed_program_accepted mixed_call_ref_mem

private theorem mixed_generic_body_restricted_permission :
    ∀ occ, OccursRestricted 3 mixedPublicBody occ →
      (permissionsOfUnit demoGraph 3).restricted = true := by
  intro occ hocc
  have hu : occ.unit = 3 := occurs_unit hocc
  rw [← hu]
  exact (accepted_authorized mixed_program_accepted).restricted occ
    (ProgramRestrictedOccurs.sourceTree mixed_public_tree_mem
      (OccursRestricted.callableBody hocc))

private theorem mixed_generic_call_site_has_no_rights :
    permissionsOfUnit demoGraph mixedCallRef.unit = noPermissions := by
  decide

private theorem mixed_generic_definition_unit_is_trusted :
    3 = declSPublic.unit ∧ (permissionsOfUnit demoGraph 3).restricted = true := by
  decide

private theorem mixed_program_internal_event_nonempty :
    ∃ ev, ev ∈ programInternalEvents mixedProgram := by
  refine ⟨{ unit := 0, loc := 4120, op := .sliceRange,
            origin := .sliceRangeSyntax .slice .u64Range }, ?_⟩
  decide

private theorem mixed_program_internal_events_valid :
    ∀ ev, ev ∈ programInternalEvents mixedProgram → InternalEventValid ev := by
  intro ev hmem
  exact internal_origin hmem

/-- One nonempty accepted program supplies an ordinary call, a restricted
occurrence inside a trusted generic body and a successful whole-program check. -/
private theorem accepted_nonempty_witness :
    mixedProgram.trees ≠ [] ∧ mixedProgram.declIds ≠ [] ∧
      mixedProgram.derives ≠ [] ∧
      mixedCallRef ∈ programReferences mixedProgram ∧
      ProgramRestrictedOccurs mixedProgram mixedRestrictedOccurrence ∧
      checkProgram demoGraph mixedProgram = .accepted := by
  refine ⟨?_, ?_, ?_, mixed_call_ref_mem, mixed_program_restricted_occurs,
    mixed_program_accepted⟩
  · decide
  · decide
  · decide

end YianSafety
