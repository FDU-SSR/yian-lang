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

/-! ## Concrete ownership examples -/

/-- A small well-formed graph:
* 1 = user package U (no restricted/FFI permission), depending on std
* 2 = trusted std package S (both permissions)
* 3 = restricted-only package R
* 4 = FFI-only package F
Locations use symbolic integer keys: 101 is `user/lib/request.an` (still U),
102 `user/src/main.an`, 103 `user/src/alias.an`, 201/202 std modules, etc. -/
private def stdPackageName : PackageName := 90

private def preludeEntries : List (LocKey × Nat) :=
  [(511, 1), (512, 2), (513, 3), (514, 4), (515, 5), (516, 6), (517, 7),
   (518, 8), (518, 9), (518, 10), (518, 11), (519, 12), (520, 13)]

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

private theorem demoGraph_wellFormed : WellFormed demoGraph := by
  constructor
  · intro loc pid h
    change demoOwner loc = some pid at h
    unfold demoOwner at h
    split at h <;> simp at h
    all_goals
      rw [← h]
      exact ⟨_, rfl⟩
  · intro p q pkp pkq hp hq hname
    change demoPackage p = some pkp at hp
    change demoPackage q = some pkq at hq
    unfold demoPackage at hp hq
    split at hp <;> split at hq <;> simp_all
    all_goals
      rw [← hp, ← hq] at hname
      simp at hname

private theorem demo_permissions_examples :
    permissionsOfUnit demoGraph 0 = noPermissions ∧
    permissionsOfUnit demoGraph 1 = noPermissions ∧
    permissionsOfUnit demoGraph 2 = noPermissions ∧
    permissionsOfUnit demoGraph 3 = { restricted := true, ffi := true } ∧
    permissionsOfUnit demoGraph 4 = { restricted := true, ffi := true } ∧
    permissionsOfUnit demoGraph 5 = { restricted := true, ffi := false } ∧
    permissionsOfUnit demoGraph 6 = { restricted := false, ffi := true } ∧
    permissionsOfUnit demoGraph 7 = noPermissions ∧
    permissionsOfUnit demoGraph 8 = { restricted := true, ffi := true } := by
  decide

private def duplicatePackage : PackageId → Option Package
  | 5 => some { name := 77, allowsRestricted := false, allowsFfi := false,
                dependencies := [], entry := none }
  | 6 => some { name := 77, allowsRestricted := false, allowsFfi := false,
                dependencies := [], entry := none }
  | _ => none

private def duplicateOwner : LocKey → Option PackageId
  | 501 => some 5
  | 601 => some 6
  | _ => none

private def duplicateGraph : Graph := {
  package := duplicatePackage
  locationOwner := duplicateOwner
  unitLocation := fun _ => none }

private theorem duplicate_name_breaks_wellFormed : ¬ WellFormed duplicateGraph := by
  intro hwf
  have h5 : duplicateGraph.package 5 =
      some { name := 77, allowsRestricted := false, allowsFfi := false,
              dependencies := [], entry := none } := by rfl
  have h6 : duplicateGraph.package 6 =
      some { name := 77, allowsRestricted := false, allowsFfi := false,
              dependencies := [], entry := none } := by rfl
  have hsame : (5 : PackageId) = 6 := hwf.name_unique h5 h6 rfl
  exact (by decide : ¬ (5 : PackageId) = 6) hsame

private theorem demo_ownerless_import_lookup :
    importsAllowed demoGraph none 2 = true ∧
    permissionsOfUnit demoGraph 7 = noPermissions := by
  decide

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
   BuiltinKind.Panic, BuiltinKind.Append, BuiltinKind.Write,
   BuiltinKind.Print, BuiltinKind.Println, BuiltinKind.Eprint, BuiltinKind.Eprintln]

private def ffiKinds : List BuiltinKind :=
  [BuiltinKind.FfiAddr, BuiltinKind.FfiParts,
   BuiltinKind.FfiNull, BuiltinKind.FfiPtrCast]

private def restrictedKinds : List BuiltinKind :=
  [BuiltinKind.Undef, BuiltinKind.Dangling, BuiltinKind.BitCast,
   BuiltinKind.Alloc, BuiltinKind.Realloc, BuiltinKind.RuntimeFail,
   BuiltinKind.AssumeInit, BuiltinKind.MemCopy, BuiltinKind.SliceFromParts,
   BuiltinKind.SliceRange, BuiltinKind.SliceGetPtr, BuiltinKind.SliceGetLen,
   BuiltinKind.StrFromParts, BuiltinKind.StrGetPtr, BuiltinKind.StrGetLen,
   BuiltinKind.ArgBytes]

private def allBuiltinKinds : List BuiltinKind :=
  unrestrictedKinds ++ ffiKinds ++ restrictedKinds

private def BuiltinKind.isRestricted : BuiltinKind → Bool
  | .Undef | .Dangling | .BitCast | .Alloc | .Realloc | .RuntimeFail
  | .AssumeInit | .MemCopy | .SliceFromParts | .SliceRange
  | .SliceGetPtr | .SliceGetLen | .StrFromParts | .StrGetPtr
  | .StrGetLen | .ArgBytes => true
  | _ => false

private def BuiltinKind.isFfiBuiltin : BuiltinKind → Bool
  | .FfiAddr | .FfiParts | .FfiNull | .FfiPtrCast => true
  | _ => false

private def BuiltinKind.isUnrestricted : BuiltinKind → Bool
  | .SizeOf | .AlignOf | .Implements | .Panic | .Append | .Write
  | .Print | .Println | .Eprint | .Eprintln => true
  | _ => false

private theorem builtin_partition :
    unrestrictedKinds.length = 10 ∧
    ffiKinds.length = 4 ∧
    restrictedKinds.length = 16 ∧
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

private inductive CheckStage where
  | classify
  | restricted
  | resolve
  | typecheck
  | derive
  deriving DecidableEq

private inductive ErrorCode where
  | e304
  | e305
  | e307
  | e308
  | e309
  | e399
  | e499
  | e501
  deriving DecidableEq

private inductive Reason where
  | restrictedBuiltin (kind : BuiltinKind)
  | invalidDeclaration
  | declarationFfi
  | declarationSignature
  | missingPackage
  | missingUnit
  | missingDecl
  | dependency
  | entryModule
  | notPublic
  | importFfi
  | importPackageMismatch
  | preludeSource
  | missingBody
  | recipeDependency
  | derivationFailed
  | callRequiresFfi
  | callFfiOnly
  | invalidUse
  | internalError
  deriving DecidableEq

private structure Failure where
  stage : CheckStage
  code : ErrorCode
  unit : Option UnitId
  loc : Option Nat
  reason : Reason
  deriving DecidableEq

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
    Option Failure :=
  if allowed then
    none
  else
    match scanRestrictedExpr u e with
    | none => none
    | some occ =>
        some { stage := .restricted, code := .e501, unit := some u,
               loc := some occ.loc, reason := .restrictedBuiltin occ.kind }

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

/- Ordered preorder listing of all restricted occurrences in an expression. -/
mutual
  private def occurrenceListExpr (u : UnitId) (e : Expr) :
      List RawRestrictedOccurrence :=
    match e with
    | .leaf _ => []
    | .builtin loc kind args =>
        (if kind.isRestricted then
          [{ unit := u, loc := loc, kind := kind }]
         else []) ++ occurrenceListArgs u args
    | .access _ _ _ _ args => occurrenceListArgs u args
    | .condition _ _ _ cond thenBranch elseBranch =>
        occurrenceListExpr u cond ++
          (occurrenceListExpr u thenBranch ++ occurrenceListExpr u elseBranch)
    | .callableBody _ _ _ body => occurrenceListExpr u body
    | .seq nodes => occurrenceListArgs u nodes
    | .indexExpr _ _ _ receiver index =>
        occurrenceListExpr u receiver ++ occurrenceListExpr u index
    | .dynValue _ _ initial => occurrenceListExpr u initial
    | .dynBuffer _ _ count element =>
        occurrenceListExpr u count ++ occurrenceListExpr u element
    | .formatSite _ args => occurrenceListArgs u args
    | .sequencePattern _ _ subject => occurrenceListExpr u subject

  private def occurrenceListArgs (u : UnitId) (xs : List Expr) :
      List RawRestrictedOccurrence :=
    match xs with
    | [] => []
    | x :: rest => occurrenceListExpr u x ++ occurrenceListArgs u rest
end

mutual
  private theorem scanRestrictedExpr_eq_head (u : UnitId) (e : Expr) :
      scanRestrictedExpr u e = (occurrenceListExpr u e).head? := by
    cases e with
    | leaf loc => rfl
    | builtin loc kind args =>
        cases hk : kind.isRestricted with
        | true =>
            simp [scanRestrictedExpr, occurrenceListExpr, hk]
        | false =>
            simp [scanRestrictedExpr, occurrenceListExpr, hk,
              scanRestrictedList_eq_head u args]
    | access loc target use route args =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedList_eq_head u args]
    | condition loc comptime chosen cond thenBranch elseBranch =>
        simp only [scanRestrictedExpr, occurrenceListExpr, List.head?_append]
        rw [← scanRestrictedExpr_eq_head u cond,
            ← scanRestrictedExpr_eq_head u thenBranch,
            ← scanRestrictedExpr_eq_head u elseBranch]
        cases scanRestrictedExpr u cond <;> simp
        cases scanRestrictedExpr u thenBranch <;> simp
    | callableBody loc decl selected body =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedExpr_eq_head u body]
    | seq nodes =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedList_eq_head u nodes]
    | indexExpr loc receiverShape indexShape receiver index =>
        simp only [scanRestrictedExpr, occurrenceListExpr, List.head?_append]
        rw [← scanRestrictedExpr_eq_head u receiver,
            ← scanRestrictedExpr_eq_head u index]
        cases scanRestrictedExpr u receiver <;> simp
    | dynValue loc elementShape initial =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedExpr_eq_head u initial]
    | dynBuffer loc elementShape count element =>
        simp only [scanRestrictedExpr, occurrenceListExpr, List.head?_append]
        rw [← scanRestrictedExpr_eq_head u count,
            ← scanRestrictedExpr_eq_head u element]
        cases scanRestrictedExpr u count <;> simp
    | formatSite loc args =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedList_eq_head u args]
    | sequencePattern loc shape subject =>
        simp [scanRestrictedExpr, occurrenceListExpr, scanRestrictedExpr_eq_head u subject]

  private theorem scanRestrictedList_eq_head (u : UnitId) (xs : List Expr) :
      scanRestrictedList u xs = (occurrenceListArgs u xs).head? := by
    cases xs with
    | nil => rfl
    | cons x rest =>
        simp only [occurrenceListArgs, List.head?_append]
        rw [← scanRestrictedExpr_eq_head u x,
            ← scanRestrictedList_eq_head u rest]
        simp [scanRestrictedList]
        cases scanRestrictedExpr u x <;> simp
end

private def OccursRestrictedArgs (u : UnitId) (xs : List Expr)
    (occ : RawRestrictedOccurrence) : Prop :=
  ∃ x, x ∈ xs ∧ OccursRestricted u x occ

mutual
  private theorem occurs_iff_mem_occList (u : UnitId) (e : Expr)
      (occ : RawRestrictedOccurrence) :
      OccursRestricted u e occ ↔ occ ∈ occurrenceListExpr u e := by
    cases e with
    | leaf _ =>
        constructor
        · intro h; cases h
        · intro h; simp [occurrenceListExpr] at h
    | builtin loc kind args =>
        cases hk : kind.isRestricted with
        | true =>
            simp only [occurrenceListExpr, hk, ite_true, List.mem_append,
              List.mem_singleton]
            constructor
            · intro h
              cases h with
              | builtin _ => exact Or.inl rfl
              | builtinArg hm harg =>
                  exact Or.inr
                    ((occursArgs_iff_mem_occList u args occ).mp ⟨_, hm, harg⟩)
            · intro h
              rcases h with hself | hargs
              · rw [hself]; exact OccursRestricted.builtin hk
              · rcases (occursArgs_iff_mem_occList u args occ).mpr hargs with
                  ⟨x, hx, hocc⟩
                exact OccursRestricted.builtinArg hx hocc
        | false =>
            simp only [occurrenceListExpr, hk, Bool.false_eq_true, ite_false,
              List.nil_append]
            constructor
            · intro h
              cases h with
              | builtin hk' => simp [hk] at hk'
              | builtinArg hm harg =>
                  exact (occursArgs_iff_mem_occList u args occ).mp ⟨_, hm, harg⟩
            · intro hm
              rcases (occursArgs_iff_mem_occList u args occ).mpr hm with
                ⟨x, hx, hocc⟩
              exact OccursRestricted.builtinArg hx hocc
    | access _ _ _ _ args =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | accessArg hm harg =>
              exact (occursArgs_iff_mem_occList u args occ).mp ⟨_, hm, harg⟩
        · intro hm
          rcases (occursArgs_iff_mem_occList u args occ).mpr hm with
            ⟨x, hx, hocc⟩
          exact OccursRestricted.accessArg hx hocc
    | condition _ _ _ cond thenBranch elseBranch =>
        simp only [occurrenceListExpr, List.mem_append]
        constructor
        · intro h
          cases h with
          | cond h => exact Or.inl ((occurs_iff_mem_occList u cond occ).mp h)
          | thenBranch h =>
              exact Or.inr (Or.inl ((occurs_iff_mem_occList u thenBranch occ).mp h))
          | elseBranch h =>
              exact Or.inr (Or.inr ((occurs_iff_mem_occList u elseBranch occ).mp h))
        · intro h
          rcases h with h | h | h
          · exact OccursRestricted.cond ((occurs_iff_mem_occList u cond occ).mpr h)
          · exact OccursRestricted.thenBranch
              ((occurs_iff_mem_occList u thenBranch occ).mpr h)
          · exact OccursRestricted.elseBranch
              ((occurs_iff_mem_occList u elseBranch occ).mpr h)
    | callableBody _ _ _ body =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | callableBody h => exact (occurs_iff_mem_occList u body occ).mp h
        · intro hm
          exact OccursRestricted.callableBody
            ((occurs_iff_mem_occList u body occ).mpr hm)
    | seq nodes =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | seq hm h =>
              exact (occursArgs_iff_mem_occList u nodes occ).mp ⟨_, hm, h⟩
        · intro hm
          rcases (occursArgs_iff_mem_occList u nodes occ).mpr hm with
            ⟨x, hx, hocc⟩
          exact OccursRestricted.seq hx hocc
    | indexExpr _ _ _ receiver index =>
        simp only [occurrenceListExpr, List.mem_append]
        constructor
        · intro h
          cases h with
          | indexReceiver h =>
              exact Or.inl ((occurs_iff_mem_occList u receiver occ).mp h)
          | indexIndex h =>
              exact Or.inr ((occurs_iff_mem_occList u index occ).mp h)
        · intro h
          rcases h with h | h
          · exact OccursRestricted.indexReceiver
              ((occurs_iff_mem_occList u receiver occ).mpr h)
          · exact OccursRestricted.indexIndex
              ((occurs_iff_mem_occList u index occ).mpr h)
    | dynValue _ _ initial =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | dynValueArg h => exact (occurs_iff_mem_occList u initial occ).mp h
        · intro hm
          exact OccursRestricted.dynValueArg
            ((occurs_iff_mem_occList u initial occ).mpr hm)
    | dynBuffer _ _ count element =>
        simp only [occurrenceListExpr, List.mem_append]
        constructor
        · intro h
          cases h with
          | dynBufferCount h =>
              exact Or.inl ((occurs_iff_mem_occList u count occ).mp h)
          | dynBufferElement h =>
              exact Or.inr ((occurs_iff_mem_occList u element occ).mp h)
        · intro h
          rcases h with h | h
          · exact OccursRestricted.dynBufferCount
              ((occurs_iff_mem_occList u count occ).mpr h)
          · exact OccursRestricted.dynBufferElement
              ((occurs_iff_mem_occList u element occ).mpr h)
    | formatSite _ args =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | formatArg hm harg =>
              exact (occursArgs_iff_mem_occList u args occ).mp ⟨_, hm, harg⟩
        · intro hm
          rcases (occursArgs_iff_mem_occList u args occ).mpr hm with
            ⟨x, hx, hocc⟩
          exact OccursRestricted.formatArg hx hocc
    | sequencePattern _ _ subject =>
        simp only [occurrenceListExpr]
        constructor
        · intro h
          cases h with
          | sequenceSubject h =>
              exact (occurs_iff_mem_occList u subject occ).mp h
        · intro hm
          exact OccursRestricted.sequenceSubject
            ((occurs_iff_mem_occList u subject occ).mpr hm)

  private theorem occursArgs_iff_mem_occList (u : UnitId) (xs : List Expr)
      (occ : RawRestrictedOccurrence) :
      OccursRestrictedArgs u xs occ ↔ occ ∈ occurrenceListArgs u xs := by
    cases xs with
    | nil => simp [OccursRestrictedArgs, occurrenceListArgs]
    | cons x rest =>
        simp only [OccursRestrictedArgs, occurrenceListArgs, List.mem_append]
        constructor
        · intro h
          rcases h with ⟨y, hy, hocc⟩
          rcases List.mem_cons.mp hy with hyx | ht
          · subst y
            exact Or.inl ((occurs_iff_mem_occList u x occ).mp hocc)
          · exact Or.inr
              ((occursArgs_iff_mem_occList u rest occ).mp ⟨y, ht, hocc⟩)
        · intro h
          rcases h with hh | ht
          · exact ⟨x, List.mem_cons_self,
              (occurs_iff_mem_occList u x occ).mpr hh⟩
          · rcases (occursArgs_iff_mem_occList u rest occ).mpr ht with
              ⟨y, hy, hocc⟩
            exact ⟨y, List.mem_cons_of_mem x hy, hocc⟩
end

private theorem scanRestrictedExpr_spec (u : UnitId) (e : Expr) :
    (scanRestrictedExpr u e = none ↔ NoOccursRestricted u e) ∧
    (∀ occ, scanRestrictedExpr u e = some occ → OccursRestricted u e occ) := by
  constructor
  · rw [scanRestrictedExpr_eq_head]
    constructor
    · intro hn occ ho
      have hmem := (occurs_iff_mem_occList u e occ).mp ho
      have hnil : occurrenceListExpr u e = [] := List.head?_eq_none_iff.mp hn
      rw [hnil] at hmem
      exact List.not_mem_nil hmem
    · intro hno
      cases hlist : occurrenceListExpr u e with
      | nil => simp
      | cons x xs =>
          exact False.elim (hno x ((occurs_iff_mem_occList u e x).mpr (by simp [hlist])))
  · intro occ hscan
    rw [scanRestrictedExpr_eq_head] at hscan
    rcases List.head?_eq_some_iff.mp hscan with ⟨tail, hlist⟩
    exact (occurs_iff_mem_occList u e occ).mpr (by simp [hlist])

private theorem scanRestrictedList_spec (u : UnitId) (xs : List Expr) :
    (scanRestrictedList u xs = none ↔ NoOccursRestrictedList u xs) ∧
    (∀ occ, scanRestrictedList u xs = some occ →
      ∃ x, x ∈ xs ∧ OccursRestricted u x occ) := by
  induction xs with
  | nil =>
      refine ⟨?_, ?_⟩
      · simp [scanRestrictedList, NoOccursRestrictedList]
      · intro occ h; simp [scanRestrictedList] at h
  | cons x rest ih =>
      have hx := scanRestrictedExpr_spec u x
      refine ⟨?_, ?_⟩
      · cases hsx : scanRestrictedExpr u x with
        | some occ =>
            have hocc := hx.2 occ hsx
            have hnoX : ¬ NoOccursRestricted u x := fun h => h occ hocc
            simp [scanRestrictedList, hsx, noOccursList_cons, hnoX]
        | none =>
            have hnoX := hx.1.mp hsx
            simp only [scanRestrictedList, hsx]
            rw [ih.1, noOccursList_cons]
            constructor
            · intro hrestNo; exact ⟨hnoX, hrestNo⟩
            · intro h; exact h.2
      · intro occ hscan
        cases hsx : scanRestrictedExpr u x with
        | some xocc =>
            simp [scanRestrictedList, hsx] at hscan
            subst hscan
            exact ⟨x, List.mem_cons_self, hx.2 xocc hsx⟩
        | none =>
            simp [scanRestrictedList, hsx] at hscan
            rcases ih.2 occ hscan with ⟨y, hy, hyo⟩
            exact ⟨y, List.mem_cons_of_mem x hy, hyo⟩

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

private theorem occList_mem_unit {u : UnitId} {e : Expr}
    {occ : RawRestrictedOccurrence} (hmem : occ ∈ occurrenceListExpr u e) :
    occ.unit = u :=
  occurs_unit ((occurs_iff_mem_occList u e occ).mpr hmem)

private theorem check_false_none_no_occ {u : UnitId} {e : Expr}
    (h : checkRestrictedExpr false u e = none) : NoOccursRestricted u e := by
  unfold checkRestrictedExpr at h
  simp only [Bool.false_eq_true, ite_false] at h
  cases hs : scanRestrictedExpr u e with
  | none =>
      exact (scanRestrictedExpr_spec u e).1.mp hs
  | some occ => simp [hs] at h

private theorem checkRestrictedExpr_some_occ {allowed : Bool} {u : UnitId}
    {e : Expr} {f : Failure}
    (h : checkRestrictedExpr allowed u e = some f) :
    allowed = false ∧
      ∃ occ tail, occurrenceListExpr u e = occ :: tail ∧
        f = { stage := .restricted, code := .e501, unit := some u,
              loc := some occ.loc, reason := .restrictedBuiltin occ.kind } := by
  cases allowed with
  | true => simp [checkRestrictedExpr] at h
  | false =>
      unfold checkRestrictedExpr at h
      simp only [Bool.false_eq_true, ite_false] at h
      cases hs : scanRestrictedExpr u e with
      | none => simp [hs] at h
      | some occ =>
          simp only [hs, Option.some.injEq] at h
          have hhead : (occurrenceListExpr u e).head? = some occ := by
            rw [← scanRestrictedExpr_eq_head]
            exact hs
          rcases List.head?_eq_some_iff.mp hhead with ⟨tail, hlist⟩
          refine ⟨rfl, occ, tail, hlist, ?_⟩
          exact h.symm

private theorem checkRestrictedExpr_none_allowed {allowed : Bool} {u : UnitId}
    {e : Expr} (h : checkRestrictedExpr allowed u e = none) :
    ∀ occ, occ ∈ occurrenceListExpr u e → allowed = true := by
  cases allowed with
  | true => intro occ _; rfl
  | false =>
      intro occ hmem
      have hno := check_false_none_no_occ (by simpa using h)
      exact False.elim (hno occ ((occurs_iff_mem_occList u e occ).mpr hmem))

private theorem scan_first_denial {u : UnitId} {e : Expr} {f : Failure}
    (h : checkRestrictedExpr false u e = some f) :
    ∃ occ tail, occurrenceListExpr u e = occ :: tail ∧
      OccursRestricted u e occ ∧
      f = { stage := .restricted, code := .e501, unit := some u,
            loc := some occ.loc, reason := .restrictedBuiltin occ.kind } := by
  rcases checkRestrictedExpr_some_occ h with ⟨_, occ, tail, hlist, hf⟩
  refine ⟨occ, tail, hlist, ?_, hf⟩
  exact (occurs_iff_mem_occList u e occ).mpr (by simp [hlist])

private def treeOrdinary : Expr := .leaf 1

private theorem ordinary_leaf_passes :
    checkRestrictedExpr false 0 treeOrdinary = none := rfl

private def treeNestedAlloc : Expr :=
  .builtin 10 .SizeOf [.builtin 11 .Alloc [.leaf 12]]

private theorem nested_builtin_arg_rejected :
    checkRestrictedExpr false 0 treeNestedAlloc =
      some { stage := .restricted, code := .e501, unit := some 0,
             loc := some 11, reason := .restrictedBuiltin .Alloc } := rfl

private def treeUnselectedBranch : Expr :=
  .condition 20 true true (.leaf 21) (.leaf 22) (.builtin 23 .Alloc [.leaf 24])

private theorem unselected_branch_rejected :
    checkRestrictedExpr false 0 treeUnselectedBranch =
      some { stage := .restricted, code := .e501, unit := some 0,
             loc := some 23, reason := .restrictedBuiltin .Alloc } := rfl

private def treeTwoViolations : Expr :=
  .seq [.builtin 30 .Alloc [.leaf 31], .builtin 32 .BitCast [.leaf 33]]

private theorem first_violation_reported :
    checkRestrictedExpr false 0 treeTwoViolations =
      some { stage := .restricted, code := .e501, unit := some 0,
             loc := some 30, reason := .restrictedBuiltin .Alloc } := rfl

private def treeSliceGetLen : Expr :=
  .builtin 40 .SliceGetLen [.leaf 41]

private theorem trusted_package_allows_slice_get_len :
    checkRestrictedExpr (permissionsOfUnit demoGraph 3).restricted 3 treeSliceGetLen = none := rfl

private def treeBitCast : Expr :=
  .builtin 50 .BitCast [.leaf 51]

private theorem ffi_flag_does_not_allow_bitcast :
    checkRestrictedExpr (permissionsOfUnit demoGraph 6).restricted 6 treeBitCast =
      some { stage := .restricted, code := .e501, unit := some 6,
             loc := some 50, reason := .restrictedBuiltin .BitCast } := rfl

private def treeFfiBuiltins : Expr :=
  .seq [.builtin 60 .FfiAddr [.leaf 61],
        .builtin 62 .FfiParts [.leaf 63],
        .builtin 64 .FfiNull [.leaf 65],
        .builtin 66 .FfiPtrCast [.leaf 67]]

private theorem ffi_builtins_pass_restricted_scan :
    checkRestrictedExpr false 0 treeFfiBuiltins = none := rfl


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

private def mkFailure (stage : CheckStage) (code : ErrorCode)
    (unit : Option UnitId) (loc : Option Nat) (reason : Reason) : Failure :=
  { stage := stage, code := code, unit := unit, loc := loc, reason := reason }



private def firstFailureOf {α : Type} (f : α → Option Failure) :
    List α → Option Failure
  | [] => none
  | x :: xs =>
      match f x with
      | some failure => some failure
      | none => firstFailureOf f xs

private def firstFailureOpt (a b : Option Failure) : Option Failure :=
  match a with
  | some failure => some failure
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

private def signatureErrorCode (d : Decl) : ErrorCode :=
  if decide (d.kind = .method) || decide (d.kind = .traitMethod) ||
      decide (d.access = .pkg) then
    .e399
  else
    .e499

private def checkDecl (g : Graph) (d : Decl) : Option Failure :=
  match g.unitLocation d.unit with
  | none =>
      some (mkFailure .resolve .e399 (some d.unit) (some d.loc) .missingUnit)
  | some _ =>
      let perm := permissionsOfUnit g d.unit
      if needsFfiDeclaration d && !perm.ffi then
        some (mkFailure .resolve .e399 (some d.unit) (some d.loc) .declarationFfi)
      else if invalidDeclarationModifier d then
        some (mkFailure .resolve .e399 (some d.unit) (some d.loc) .invalidDeclaration)
      else if signatureInvalid d then
        some (mkFailure .resolve (signatureErrorCode d) (some d.unit) (some d.loc)
          .declarationSignature)
      else
        none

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

private def resolvedBodyUnit (p : Program) (decl : DeclId) (_site : UnitId) :
    Option UnitId :=
  match p.findDecl decl with
  | none => none
  | some d =>
      match findDefinitionBody p decl with
      | some (unit, _) => if unit = d.unit then some d.unit else none
      | none => none

private theorem resolvedBodyUnit_site_irrelevant {p : Program} {decl : DeclId}
    {d : Decl} {unit : UnitId} {body : Expr} {site : UnitId}
    (hd : p.findDecl decl = some d)
    (hb : findDefinitionBody p decl = some (unit, body)) (hu : unit = d.unit) :
    resolvedBodyUnit p decl site = some d.unit := by
  simp [resolvedBodyUnit, hd, hb, hu]

private def checkUnitRegistered (g : Graph) (u : UnitId) : Option Failure :=
  match g.unitLocation u with
  | some _ => none
  | none => some (mkFailure .resolve .e399 (some u) none .missingUnit)

private def checkDeclarations (g : Graph) (p : Program) : Option Failure :=
  firstFailureOf (fun id =>
    match p.decl id with
    | none => some (mkFailure .resolve .e399 none none .missingDecl)
    | some d => checkDecl g d) p.declIds

private def checkRegistration (g : Graph) (p : Program) : Option Failure :=
  let syntaxCheck := firstFailureOf (fun entry => checkUnitRegistered g entry.1) p.trees
  let declCheck := firstFailureOf (fun id =>
    match p.decl id with
    | none => some (mkFailure .resolve .e399 none none .missingDecl)
    | some d => checkUnitRegistered g d.unit) p.declIds
  let importCheck := firstFailureOf (fun site =>
    firstFailureOpt (checkUnitRegistered g site.useUnit)
      (checkUnitRegistered g site.targetUnit)) p.imports
  let deriveCheck := firstFailureOf (fun req => checkUnitRegistered g req.targetUnit)
    p.derives
  firstFailureOpt syntaxCheck <|
    firstFailureOpt declCheck <|
      firstFailureOpt importCheck deriveCheck

private def checkRestrictedUnits (g : Graph) (units : List (UnitId × Expr)) :
    Option Failure :=
  firstFailureOf (fun entry =>
    checkRestrictedExpr (permissionsOfUnit g entry.1).restricted entry.1 entry.2) units

private def checkOriginalRestricted (g : Graph) (p : Program) : Option Failure :=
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

private def checkCurrentFfi (p : Program) (u : UnitId) (cur : Option DeclId)
    (stage : CheckStage) (loc : Nat) (reason : Reason) : Option Failure :=
  match cur with
  | none => some (mkFailure stage .e499 (some u) (some loc) reason)
  | some id =>
      match p.findDecl id with
      | none => some (mkFailure stage .e399 (some u) (some loc) .missingDecl)
      | some d =>
          if d.unit = u then
            if d.isFfi then none
            else some (mkFailure stage .e499 (some u) (some loc) reason)
          else
            some (mkFailure stage .e399 (some u) (some loc) .missingDecl)

private def recipeFreeCheck (g : Graph) (stage : CheckStage) (u : UnitId)
    (d : Decl) (route : RefRoute) : Option Failure :=
  if route = .recipeFree then
    if d.ffiOnly && !(permissionsOfUnit g u).ffi then
      some (mkFailure stage .e399 (some u) none .importFfi)
    else
      match packageOfUnit g d.unit with
      | none => none
      | some targetPkg =>
          if importsAllowed g (packageOfUnit g u) targetPkg then none
          else some (mkFailure stage .e499 (some u) none .recipeDependency)
  else
    none

private def checkAccess (g : Graph) (p : Program) (stage : CheckStage)
    (u : UnitId) (cur : Option DeclId) (loc : Nat) (target : DeclId)
    (use : RefUse) (route : RefRoute) : Option Failure :=
  match p.findDecl target with
  | none => some (mkFailure stage .e399 (some u) (some loc) .missingDecl)
  | some d =>
      if !visibleFrom g d.access d.unit u then
        let code := if route = .recipeFree then .e305 else .e399
        some (mkFailure stage code (some u) (some loc) .notPublic)
      else if decide (d.kind = .externFn) && decide (use = .functionValue) then
        some (mkFailure stage .e399 (some u) (some loc) .invalidUse)
      else
        let recipe := recipeFreeCheck g stage u d route
        match recipe with
        | some failure =>
            some { failure with loc := some loc }
        | none =>
            if requiresCurrentFfi d use then
              let reason := if d.ffiOnly then .callFfiOnly else .callRequiresFfi
              checkCurrentFfi p u cur stage loc reason
            else
              none

private def checkGenericCallBody (p : Program) (u : UnitId) (loc : Nat)
    (target : DeclId) (use : RefUse) : Option Failure :=
  match p.findDecl target with
  | none => some (mkFailure .typecheck .e399 (some u) (some loc) .missingDecl)
  | some d =>
      if d.generic && isCallLikeUse use then
        match findDefinitionBody p target with
        | some (unit, _) =>
            if unit = d.unit then none
            else some (mkFailure .typecheck .e399 (some u) (some loc) .missingBody)
        | none => some (mkFailure .typecheck .e399 (some u) (some loc) .missingBody)
      else
        none

mutual
  private def walkSelected (g : Graph) (p : Program) (stage : CheckStage)
      (u : UnitId) (cur : Option DeclId) : Expr → Option Failure
    | .leaf _ => none
    | .builtin loc kind args =>
        let ffiCheck :=
          if kind.isFfiBuiltin then
            checkCurrentFfi p u cur stage loc .callRequiresFfi
          else
            none
        match ffiCheck with
        | some failure => some failure
        | none => walkSelectedList g p stage u cur args
    | .access loc target use route args =>
        match checkAccess g p stage u cur loc target use route with
        | some failure => some failure
        | none =>
            match checkGenericCallBody p u loc target use with
            | some failure => some failure
            | none => walkSelectedList g p stage u cur args
    | .condition _ comptime chosen cond thenBranch elseBranch =>
        match walkSelected g p stage u cur cond with
        | some failure => some failure
        | none =>
            if comptime then
              if chosen then walkSelected g p stage u cur thenBranch
              else walkSelected g p stage u cur elseBranch
            else
              match walkSelected g p stage u cur thenBranch with
              | some failure => some failure
              | none => walkSelected g p stage u cur elseBranch
    | .callableBody loc decl selected body =>
        if selected then
          match p.findDecl decl with
          | none => some (mkFailure stage .e399 (some u) (some loc) .missingDecl)
          | some d =>
              if d.unit = u then
                walkSelected g p stage u (some decl) body
              else
                some (mkFailure stage .e399 (some u) (some loc) .missingDecl)
        else
          none
    | .seq nodes => walkSelectedList g p stage u cur nodes
    | .indexExpr _ _ _ receiver index =>
        match walkSelected g p stage u cur receiver with
        | some failure => some failure
        | none => walkSelected g p stage u cur index
    | .dynValue _ _ initial => walkSelected g p stage u cur initial
    | .dynBuffer _ _ count element =>
        match walkSelected g p stage u cur count with
        | some failure => some failure
        | none => walkSelected g p stage u cur element
    | .formatSite _ args => walkSelectedList g p stage u cur args
    | .sequencePattern _ _ subject => walkSelected g p stage u cur subject

  private def walkSelectedList (g : Graph) (p : Program) (stage : CheckStage)
      (u : UnitId) (cur : Option DeclId) (xs : List Expr) : Option Failure :=
    match xs with
    | [] => none
    | x :: rest =>
        match walkSelected g p stage u cur x with
        | some failure => some failure
        | none => walkSelectedList g p stage u cur rest
end

private def checkImportAfterEntry (g : Graph) (p : Program)
    (site : ImportSite) : Option Failure :=
  match p.findDecl site.targetDecl with
  | none => some (mkFailure .resolve .e304 (some site.useUnit) (some site.loc) .missingDecl)
  | some d =>
      if d.unit ≠ site.targetUnit then
        some (mkFailure .resolve .e304 (some site.useUnit) (some site.loc) .missingDecl)
      else if packageOfUnit g d.unit ≠ some site.targetPkg then
        some (mkFailure .resolve .e399 (some site.useUnit) (some site.loc)
          .importPackageMismatch)
      else if !visibleFrom g d.access d.unit site.useUnit then
        some (mkFailure .resolve .e305 (some site.useUnit) (some site.loc) .notPublic)
      else if d.ffiOnly && !(permissionsOfUnit g site.useUnit).ffi then
        some (mkFailure .resolve .e399 (some site.useUnit) (some site.loc) .importFfi)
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

private def rejectPrelude (site : ImportSite) : Option Failure :=
  some (mkFailure .resolve .e399 (some site.useUnit) (some site.loc) .preludeSource)

private def checkPreludeSource (g : Graph) (p : Program)
    (site : ImportSite) : Option Failure :=
  match g.unitLocation site.targetUnit with
  | none => rejectPrelude site
  | some tloc =>
      match g.package site.targetPkg with
      | none => rejectPrelude site
      | some pkg =>
          if pkg.name = stdPackageName ∧
              g.locationOwner tloc = some site.targetPkg ∧
              isStdUnit g site.useUnit = false then
            match p.findDecl site.targetDecl with
            | none => rejectPrelude site
            | some d =>
                if d.unit = site.targetUnit ∧
                    decide ((tloc, d.symbolName) ∈ preludeEntries) then
                  none
                else
                  rejectPrelude site
          else
            rejectPrelude site

private theorem checkPreludeSource_none_valid {g : Graph} {p : Program}
    {site : ImportSite} (h : checkPreludeSource g p site = none) :
    PreludeSourceValid g p site := by
  unfold checkPreludeSource at h
  cases hloc : g.unitLocation site.targetUnit with
  | none => simp [hloc, rejectPrelude] at h
  | some tloc =>
      cases hpkg : g.package site.targetPkg with
      | none => simp [hloc, hpkg, rejectPrelude] at h
      | some pkg =>
          simp only [hloc, hpkg] at h
          by_cases hcond : pkg.name = stdPackageName ∧
              g.locationOwner tloc = some site.targetPkg ∧
              isStdUnit g site.useUnit = false
          · rw [ite_eq_left hcond] at h
            cases hd : p.findDecl site.targetDecl with
            | none =>
                rw [hd] at h
                simp [rejectPrelude] at h
            | some d =>
                simp only [hd] at h
                by_cases hdcond : d.unit = site.targetUnit ∧
                    decide ((tloc, d.symbolName) ∈ preludeEntries) = true
                · rw [ite_eq_left hdcond] at h
                  rcases hcond with ⟨hname, howner, hstd⟩
                  exact PreludeSourceValid.valid hloc hpkg hname howner hstd hd
                    hdcond.1 (of_decide_eq_true hdcond.2)
                · rw [ite_eq_right hdcond] at h
                  simp [rejectPrelude] at h
          · rw [ite_eq_right hcond] at h
            simp [rejectPrelude] at h

private def checkImport (g : Graph) (p : Program) (site : ImportSite) :
    Option Failure :=
  match g.package site.targetPkg with
  | none => some (mkFailure .resolve .e308 (some site.useUnit) (some site.loc) .missingPackage)
  | some _ =>
      match g.unitLocation site.targetUnit with
      | none => some (mkFailure .resolve .e304 (some site.useUnit) (some site.loc) .missingUnit)
      | some targetLoc =>
          if !importsAllowed g (packageOfUnit g site.useUnit) site.targetPkg then
            some (mkFailure .resolve .e309 (some site.useUnit) (some site.loc) .dependency)
          else if site.route = .prelude then
            match checkPreludeSource g p site with
            | some failure => some failure
            | none => checkImportAfterEntry g p site
          else if isEntryLocation g targetLoc then
            some (mkFailure .resolve .e307 (some site.useUnit) (some site.loc) .entryModule)
          else
            checkImportAfterEntry g p site

private def checkImports (g : Graph) (p : Program) : Option Failure :=
  firstFailureOf (checkImport g p) p.imports

private def checkDerive (g : Graph) (p : Program) (req : DeriveRequest) :
    Option Failure :=
  match req.result with
  | .failed loc =>
      some (mkFailure .resolve .e399 (some req.targetUnit) (some loc) .derivationFailed)
  | .expanded tree =>
      match checkRestrictedExpr (permissionsOfUnit g req.targetUnit).restricted
          req.targetUnit tree with
      | some failure => some failure
      | none =>
          match walkSelected g p .resolve req.targetUnit none tree with
          | some failure => some failure
          | none => none

private def checkDerives (g : Graph) (p : Program) : Option Failure :=
  firstFailureOf (checkDerive g p) p.derives

private def checkSelected (g : Graph) (p : Program) : Option Failure :=
  firstFailureOf (fun entry =>
    walkSelected g p .typecheck entry.1 none entry.2) p.trees

private inductive CheckOutcome where
  | accepted
  | rejected (failure : Failure)
  deriving DecidableEq

private def mkRejected (stage : CheckStage) (code : ErrorCode)
    (unit : Option UnitId) (loc : Option Nat) (reason : Reason) : CheckOutcome :=
  .rejected (mkFailure stage code unit loc reason)

private def checkProgram (g : Graph) (p : Program) : CheckOutcome :=
  match checkOriginalRestricted g p with
  | some failure => .rejected failure
  | none =>
      match checkRegistration g p with
      | some failure => .rejected failure
      | none =>
          match checkDeclarations g p with
          | some failure => .rejected failure
          | none =>
              match checkImports g p with
              | some failure => .rejected failure
              | none =>
                  match checkDerives g p with
                  | some failure => .rejected failure
                  | none =>
                      match checkSelected g p with
                      | some failure => .rejected failure
                      | none => .accepted


/-! ## Internal lowering events, references and FFI operations -/

private def concatMapList {α β : Type} (f : α → List β) (xs : List α) : List β :=
  match xs with
  | [] => []
  | x :: rest => f x ++ concatMapList f rest

private def occurrenceListUnits (units : List (UnitId × Expr)) :
    List RawRestrictedOccurrence :=
  concatMapList (fun entry => occurrenceListExpr entry.1 entry.2) units

private theorem checkRestrictedUnits_first {g : Graph}
    {units : List (UnitId × Expr)} {f : Failure}
    (h : checkRestrictedUnits g units = some f) :
    ∃ before occ after,
      occurrenceListUnits units = before ++ occ :: after ∧
      (∀ o, o ∈ before → (permissionsOfUnit g o.unit).restricted = true) ∧
      (permissionsOfUnit g occ.unit).restricted = false ∧
      f = { stage := .restricted, code := .e501, unit := some occ.unit,
            loc := some occ.loc, reason := .restrictedBuiltin occ.kind } := by
  induction units with
  | nil => simp [checkRestrictedUnits, firstFailureOf] at h
  | cons entry rest ih =>
      simp only [checkRestrictedUnits, firstFailureOf] at h
      cases hhead : checkRestrictedExpr (permissionsOfUnit g entry.1).restricted
          entry.1 entry.2 with
      | some fhead =>
          simp only [hhead, Option.some.injEq] at h
          have hsome := checkRestrictedExpr_some_occ hhead
          rcases hsome with ⟨hdenied, occ, tail, hlist, hf⟩
          have hmem : occ ∈ occurrenceListExpr entry.1 entry.2 := by
            simp [hlist]
          have hunit := occList_mem_unit hmem
          refine ⟨[], occ, tail ++ occurrenceListUnits rest, ?_, ?_, ?_, ?_⟩
          · simp [occurrenceListUnits, concatMapList, hlist]
          · intro o ho
            cases ho
          · rw [hunit]
            exact hdenied
          · rw [← h, hunit]
            exact hf
      | none =>
          simp only [hhead] at h
          have hrest : checkRestrictedUnits g rest = some f := by
            simpa [checkRestrictedUnits] using h
          rcases ih hrest with ⟨before, occ, after, hlist, hbefore, hocc, hf⟩
          have hheadAllowed : ∀ o, o ∈ occurrenceListExpr entry.1 entry.2 →
              (permissionsOfUnit g o.unit).restricted = true := by
            intro o ho
            have hmemUnit := occList_mem_unit ho
            rw [hmemUnit]
            exact checkRestrictedExpr_none_allowed hhead o ho
          refine ⟨occurrenceListExpr entry.1 entry.2 ++ before,
            occ, after, ?_, ?_, hocc, hf⟩
          · have hconcat : concatMapList
                (fun entry => occurrenceListExpr entry.1 entry.2) rest =
                before ++ occ :: after := by
              simpa [occurrenceListUnits] using hlist
            simp only [occurrenceListUnits, concatMapList, hconcat]
            rw [List.append_assoc]
          · intro o ho
            rw [List.mem_append] at ho
            rcases ho with hprefix | hbeforeMem
            · exact hheadAllowed o hprefix
            · exact hbefore o hbeforeMem

private theorem checkOriginalRestricted_first {g : Graph} {p : Program}
    {f : Failure} (h : checkOriginalRestricted g p = some f) :
    ∃ before occ after,
      occurrenceListUnits p.trees = before ++ occ :: after ∧
      (∀ o, o ∈ before → (permissionsOfUnit g o.unit).restricted = true) ∧
      (permissionsOfUnit g occ.unit).restricted = false ∧
      f = { stage := .restricted, code := .e501, unit := some occ.unit,
            loc := some occ.loc, reason := .restrictedBuiltin occ.kind } :=
  checkRestrictedUnits_first h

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

private def refsOfExprList (p : Program) (u : UnitId) (cur : Option DeclId)
    (xs : List Expr) : List RawReference :=
  (factsOfExprList p u cur xs).refs

private def ffiOpsExpr (p : Program) (u : UnitId) (cur : Option DeclId)
    (e : Expr) : List RawFfiOperation :=
  (factsOfExpr p u cur e).ffiOps

private def ffiOpsExprList (p : Program) (u : UnitId) (cur : Option DeclId)
    (xs : List Expr) : List RawFfiOperation :=
  (factsOfExprList p u cur xs).ffiOps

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

private theorem firstFailureOf_none {α : Type} {f : α → Option Failure}
    {xs : List α} (h : firstFailureOf f xs = none) {x : α} (hmem : x ∈ xs) :
    f x = none := by
  induction xs with
  | nil => cases hmem
  | cons y ys ih =>
      cases hy : f y with
      | some failure => simp [firstFailureOf, hy] at h
      | none =>
          simp [firstFailureOf, hy] at h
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
  have hf := firstFailureOf_none
    (f := fun id =>
      match p.decl id with
      | none => some (mkFailure .resolve .e399 none none .missingDecl)
      | some d => checkDecl g d)
    h hmem
  simp [hd] at hf
  exact checkDecl_none_authorized hf

private def CurrentFfiValid (p : Program) (u : UnitId) (cur : Option DeclId) : Prop :=
  ∃ id d, cur = some id ∧ p.findDecl id = some d ∧ d.unit = u ∧ d.isFfi = true

private theorem checkCurrentFfi_none {p : Program} {u : UnitId}
    {cur : Option DeclId} {stage : CheckStage} {loc : Nat} {reason : Reason}
    (h : checkCurrentFfi p u cur stage loc reason = none) :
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
  exact checkImport_none_authorized (firstFailureOf_none h hmem)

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
          cases hw : walkSelected g p .resolve req.targetUnit none tree with
          | some failure => simp [hr, hw] at h
          | none =>
              intro occ hmem
              exact restricted_none_implies_allowed hr hmem

private theorem checkDerives_none {g : Graph} {p : Program}
    (h : checkDerives g p = none) :
    ∀ req, req ∈ p.derives → DeriveAuthorized g p req := by
  intro req hmem
  exact checkDerive_none_authorized (firstFailureOf_none h hmem)

private theorem originalRestricted_none_authorized {g : Graph} {p : Program}
    (h : checkOriginalRestricted g p = none)
    {u : UnitId} {e : Expr} {occ : RawRestrictedOccurrence}
    (hmem : (u, e) ∈ p.trees) (ho : OccursRestricted u e occ) :
    (permissionsOfUnit g u).restricted = true := by
  unfold checkOriginalRestricted at h
  exact restricted_none_implies_allowed (firstFailureOf_none h hmem) ho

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

private theorem recipeFreeCheck_none {g : Graph} {stage : CheckStage}
    {u : UnitId} {d : Decl} {route : RefRoute}
    (h : recipeFreeCheck g stage u d route = none) :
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
    {stage : CheckStage} {u : UnitId} {cur : Option DeclId} {loc : Nat}
    {target : DeclId} {use : RefUse} {route : RefRoute}
    (h : checkAccess g p stage u cur loc target use route = none) :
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
    {stage : CheckStage} {u : UnitId} {cur : Option DeclId} {loc : Nat}
    {target : DeclId} {use : RefUse} {route : RefRoute}
    (hdecl : DeclarationsAuthorized g p)
    (h : checkAccess g p stage u cur loc target use route = none) :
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
      have hr : recipeFreeCheck g stage u d route = none := by
        cases hr0 : recipeFreeCheck g stage u d route with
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
              checkCurrentFfi p u cur stage loc
                (if d.ffiOnly = true then .callFfiOnly else .callRequiresFfi) = none := by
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
    {u : UnitId} {loc : Nat} {target : DeclId} {use : RefUse}
    (h : checkGenericCallBody p u loc target use = none) :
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
      {stage : CheckStage} {u : UnitId} {cur : Option DeclId} {e : Expr}
      (hdecl : DeclarationsAuthorized g p)
      (h : walkSelected g p stage u cur e = none) :
      FactsSafe g p (factsOfExpr p u cur e) := by
    cases e with
    | leaf loc =>
        constructor <;> intro x hx <;>
          simp [factsOfExpr, ExprFacts.empty] at hx
    | builtin loc kind args =>
        cases hkind : kind.isFfiBuiltin with
        | false =>
            have hargs : walkSelectedList g p stage u cur args = none := by
              simp [walkSelected, hkind] at h
              exact h
            have hself : FactsSafe g p
                { refs := [], ffiOps := [], internals := [] } := by
              constructor <;> intro x hx <;> simp at hx
            have hall := facts_append_safe hself
              (walkSelectedList_spec hdecl hargs)
            simpa [factsOfExpr, hkind, ExprFacts.append] using hall
        | true =>
            cases hcur : checkCurrentFfi p u cur stage loc .callRequiresFfi with
            | some failure => simp [walkSelected, hkind, hcur] at h
            | none =>
                have hargs : walkSelectedList g p stage u cur args = none := by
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
        cases hacc : checkAccess g p stage u cur loc target use route with
        | some failure => simp [walkSelected, hacc] at h
        | none =>
            cases hgen : checkGenericCallBody p u loc target use with
            | some failure => simp [walkSelected, hacc, hgen] at h
            | none =>
                have hargs : walkSelectedList g p stage u cur args = none := by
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
        cases hc : walkSelected g p stage u cur cond with
        | some failure => simp [walkSelected, hc] at h
        | none =>
            have hcondSpec := walkSelected_spec hdecl hc
            cases comptime with
            | true =>
                cases chosen with
                | true =>
                    have hbr : walkSelected g p stage u cur thenBranch = none := by
                      simp [walkSelected, hc] at h
                      exact h
                    have hall := facts_append_safe hcondSpec
                      (walkSelected_spec hdecl hbr)
                    simpa [factsOfExpr] using hall
                | false =>
                    have hbr : walkSelected g p stage u cur elseBranch = none := by
                      simp [walkSelected, hc] at h
                      exact h
                    have hall := facts_append_safe hcondSpec
                      (walkSelected_spec hdecl hbr)
                    simpa [factsOfExpr] using hall
            | false =>
                have hthen : walkSelected g p stage u cur thenBranch = none := by
                  cases ht : walkSelected g p stage u cur thenBranch with
                  | some failure => simp [walkSelected, hc, ht] at h
                  | none => rfl
                have helse : walkSelected g p stage u cur elseBranch = none := by
                  cases ht : walkSelected g p stage u cur thenBranch with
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
                · have hbody : walkSelected g p stage u (some decl) body = none := by
                    simp [walkSelected, hfind, hunit] at h
                    exact h
                  simpa [factsOfExpr] using
                    (walkSelected_spec hdecl hbody)
                · simp [walkSelected, hfind, hunit] at h
    | seq nodes =>
        have hnodes : walkSelectedList g p stage u cur nodes = none := by
          simp [walkSelected] at h
          exact h
        simpa [factsOfExpr] using walkSelectedList_spec hdecl hnodes
    | indexExpr loc receiverShape indexShape receiver index =>
        have hleft : walkSelected g p stage u cur receiver = none := by
          cases hx : walkSelected g p stage u cur receiver with
          | some failure => simp [walkSelected, hx] at h
          | none => rfl
        have hright : walkSelected g p stage u cur index = none := by
          cases hx : walkSelected g p stage u cur receiver with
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
        have hbody : walkSelected g p stage u cur initial = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelected_spec hdecl hbody)
    | dynBuffer loc elementShape count element =>
        have hleft : walkSelected g p stage u cur count = none := by
          cases hx : walkSelected g p stage u cur count with
          | some failure => simp [walkSelected, hx] at h
          | none => rfl
        have hright : walkSelected g p stage u cur element = none := by
          cases hx : walkSelected g p stage u cur count with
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
        have hargs : walkSelectedList g p stage u cur args = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelectedList_spec hdecl hargs)
    | sequencePattern loc shape subject =>
        have hsub : walkSelected g p stage u cur subject = none := by
          simp [walkSelected] at h
          exact h
        exact facts_update_internals_safe (walkSelected_spec hdecl hsub)

  private theorem walkSelectedList_spec {g : Graph} {p : Program}
      {stage : CheckStage} {u : UnitId} {cur : Option DeclId} {xs : List Expr}
      (hdecl : DeclarationsAuthorized g p)
      (h : walkSelectedList g p stage u cur xs = none) :
      FactsSafe g p (factsOfExprList p u cur xs) := by
    cases xs with
    | nil =>
        constructor <;> intro x hx <;>
          simp [factsOfExprList, ExprFacts.empty] at hx
    | cons x rest =>
        have hx : walkSelected g p stage u cur x = none := by
          cases hxx : walkSelected g p stage u cur x with
          | some failure => simp [walkSelectedList, hxx] at h
          | none => rfl
        have hrest : walkSelectedList g p stage u cur rest = none := by
          cases hxx : walkSelected g p stage u cur x with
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


private theorem firstFailureOf_tail {α : Type} {f : α → Option Failure}
    {x : α} {xs : List α} (h : firstFailureOf f (x :: xs) = none) :
    firstFailureOf f xs = none := by
  have hx := firstFailureOf_none h (List.mem_cons_self)
  simp [firstFailureOf, hx] at h
  exact h

private theorem checkDerive_none_walk {g : Graph} {p : Program}
    {req : DeriveRequest} {tree : Expr}
    (hres : req.result = .expanded tree) (h : checkDerive g p req = none) :
    walkSelected g p .resolve req.targetUnit none tree = none := by
  unfold checkDerive at h
  rw [hres] at h
  cases hr : checkRestrictedExpr (permissionsOfUnit g req.targetUnit).restricted
      req.targetUnit tree with
  | some failure => simp [hr] at h
  | none =>
      cases hw : walkSelected g p .resolve req.targetUnit none tree with
      | some failure => simp [hr, hw] at h
      | none => rfl

private theorem syntax_refs_safe {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {xs : List (UnitId × Expr)}
    (h : firstFailureOf (fun entry =>
      walkSelected g p .typecheck entry.1 none entry.2) xs = none)
    {r : RawReference}
    (hmem : r ∈ concatMapList (fun entry => refsOfExpr p entry.1 none entry.2) xs) :
    ReferenceSafe g p r := by
  induction xs with
  | nil => simp [concatMapList] at hmem
  | cons entry rest ih =>
      have hwalk := firstFailureOf_none h (List.mem_cons_self (a := entry))
      have hrest := firstFailureOf_tail h
      have hspec := (walkSelected_spec hdecl hwalk).1
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · exact hspec r (by simpa [refsOfExpr] using hhead)
      · exact ih hrest htail

private theorem syntax_ffi_authorized {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {xs : List (UnitId × Expr)}
    (h : firstFailureOf (fun entry =>
      walkSelected g p .typecheck entry.1 none entry.2) xs = none)
    {op : RawFfiOperation}
    (hmem : op ∈ concatMapList (fun entry => ffiOpsExpr p entry.1 none entry.2) xs) :
    FfiAuthorized g p op := by
  induction xs with
  | nil => simp [concatMapList] at hmem
  | cons entry rest ih =>
      have hwalk := firstFailureOf_none h (List.mem_cons_self (a := entry))
      have hrest := firstFailureOf_tail h
      have hspec := (walkSelected_spec hdecl hwalk).2
      simp [concatMapList] at hmem
      rcases hmem with hhead | htail
      · exact hspec op hhead
      · exact ih hrest htail

private theorem derives_refs_safe {g : Graph} {p : Program}
    (hdecl : DeclarationsAuthorized g p) {ds : List DeriveRequest}
    (h : firstFailureOf (checkDerive g p) ds = none)
    {r : RawReference}
    (hmem : r ∈ concatMapList (fun req =>
      match req.result with
      | .failed _ => []
      | .expanded tree => refsOfExpr p req.targetUnit none tree) ds) :
    ReferenceSafe g p r := by
  induction ds with
  | nil => simp [concatMapList] at hmem
  | cons req rest ih =>
      have hreq := firstFailureOf_none h (List.mem_cons_self (a := req))
      have hrest := firstFailureOf_tail h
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
    (h : firstFailureOf (checkDerive g p) ds = none)
    {op : RawFfiOperation}
    (hmem : op ∈ concatMapList (fun req =>
      match req.result with
      | .failed _ => []
      | .expanded tree => ffiOpsExpr p req.targetUnit none tree) ds) :
    FfiAuthorized g p op := by
  induction ds with
  | nil => simp [concatMapList] at hmem
  | cons req rest ih =>
      have hreq := firstFailureOf_none h (List.mem_cons_self (a := req))
      have hrest := firstFailureOf_tail h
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
    (h : firstFailureOf (checkImport g p) sites = none) {r : RawReference}
    (hmem : r ∈ concatMapList (fun site => [importReference site]) sites) :
    ReferenceSafe g p r := by
  induction sites with
  | nil => simp [concatMapList] at hmem
  | cons site rest ih =>
      have hsite := firstFailureOf_none h (List.mem_cons_self (a := site))
      have hrest := firstFailureOf_tail h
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
  have hsite := firstFailureOf_none h hsiteMem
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

private theorem instantiation_preserves_owner {p : Program} {decl : DeclId}
    {d : Decl} {unit : UnitId} {body : Expr} (hd : p.findDecl decl = some d)
    (hb : findDefinitionBody p decl = some (unit, body)) (hu : unit = d.unit)
    (site1 site2 : UnitId) :
    resolvedBodyUnit p decl site1 = some d.unit ∧
    resolvedBodyUnit p decl site2 = some d.unit := by
  simp [resolvedBodyUnit, hd, hb, hu]


private theorem scan_authorized {g : Graph} {p : Program}
    (hcheck : checkProgram g p = .accepted)
    {occ : RawRestrictedOccurrence} (ho : ProgramRestrictedOccurs p occ) :
    (permissionsOfUnit g occ.unit).restricted = true :=
  (accepted_authorized hcheck).restricted occ ho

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

private def importSite (loc : Nat) (useUnit targetUnit : UnitId)
    (targetDecl : DeclId) (targetPkg : PackageId)
    (route : ImportRoute := .explicit) (alias : Bool := false) : ImportSite :=
  { loc := loc, useUnit := useUnit, targetUnit := targetUnit,
    targetDecl := targetDecl, targetPkg := targetPkg, route := route, alias := alias }

private def declUPriv : Decl := mkDecl 2 1002 0 .function .priv
private def declUPkg : Decl := mkDecl 3 1003 0 .function .pkg
private def declWrapperS : Decl := mkDecl 9 1009 3 .function .pub false true false
private def declSecretFfi : Decl := mkDecl 8 1008 3 .function .pub true true false
private def declExternAbs : Decl := mkDecl 10 1010 3 .externFn .priv false true true
private def declPkgFfiBad : Decl := mkDecl 11 1011 3 .function .pkg true true true
private def declPkgFfiSafe : Decl := mkDecl 12 1012 3 .function .pkg false true false
private def declSpare : Decl := mkDecl 5 1005 3 .method .pkg
private def declAdvanceLen : Decl := mkDecl 6 1006 3 .method .pkg
private def declStringPush : Decl := mkDecl 7 1007 4 .method .pub
private def declFieldPkg : Decl := mkDecl 14 1014 3 .field .pkg
private def declFieldPub : Decl := mkDecl 15 1015 3 .field .pub
private def declTraitMethod : Decl := mkDecl 16 1016 3 .traitMethod .pub
private def declUCallback : Decl := mkDecl 17 1017 0 .function .pub
private def declMainU : Decl := mkDecl 21 1021 0 .function .pub
private def declOrdS : Decl := mkDecl 22 1022 3 .function .pub
private def declFfiBody : Decl := mkDecl 23 1023 3 .function .priv false true false
private def declBadFfiDecl : Decl := mkDecl 19 1019 0 .function .pub false true false
private def declRApi : Decl := mkDecl 30 1030 5 .function .pub
private def declSPrivate : Decl := mkDecl 31 1031 3 .function .priv
private def declSMethod : Decl := mkDecl 32 1032 4 .method .pub
private def declSField : Decl := mkDecl 33 1033 3 .field .pkg
private def declDefaultMethod : Decl := mkDecl 34 1034 3 .method .pub
private def declImplMethod : Decl := mkDecl 35 1035 0 .method .pub

private theorem demo_visibility_rules :
    visibleFrom demoGraph .priv 0 0 = true ∧
    visibleFrom demoGraph .priv 0 1 = false ∧
    visibleFrom demoGraph .pub 3 0 = true ∧
    visibleFrom demoGraph .pkg 3 4 = true ∧
    visibleFrom demoGraph .pkg 3 0 = false ∧
    visibleFrom demoGraph .pkg 7 8 = false := by
  decide

private theorem demo_visibility_conditions :
    VisibleCondition demoGraph .pkg 3 4 ∧
    VisibleCondition demoGraph .pub 3 0 ∧
    ¬ VisibleCondition demoGraph .pkg 3 0 := by
  refine ⟨?_, ?_, ?_⟩
  · exact visible_from_condition (by decide)
  · exact visible_from_condition (by decide)
  · intro h
    have hv := visible_condition_to_from h
    have hfalse : visibleFrom demoGraph .pkg 3 0 = false := by decide
    rw [hfalse] at hv
    cases hv


private def declSPublic : Decl :=
  mkDecl 40 1040 3 .function .pub (generic := true)

private def declStdOption : Decl :=
  mkDecl 60 1060 8 .typeAlias .pub (symbolName := 1)
private def declUMain : Decl := mkDecl 41 1041 0 .function .pub

private def okProgram : Program :=
  mkProgram
    [declStringPush, declSpare, declAdvanceLen, declWrapperS, declUCallback, declMainU]
    [ (4, .callableBody 2000 7 true
        (.seq [.access 2001 5 .methodInstance .direct [],
               .access 2002 6 .methodInstance .direct []])),
      (3, .callableBody 2010 9 true
        (.access 2011 17 .call .direct [])),
      (0, .callableBody 2020 21 true
        (.access 2021 9 .call .direct [])),
      (0, .callableBody 2030 17 true (.leaf 2031)) ]

private theorem okProgram_accepted :
    checkProgram demoGraph okProgram = .accepted := by
  decide

private theorem okProgram_authorized :
    Authorized demoGraph okProgram :=
  accepted_authorized okProgram_accepted

private def externalPackageMethodProgram : Program :=
  mkProgram [declSpare, declMainU]
    [(0, .callableBody 2100 21 true
      (.access 2101 5 .methodInstance .direct []))]

private theorem external_package_method_denied :
    checkProgram demoGraph externalPackageMethodProgram =
      mkRejected .typecheck .e399 (some 0) (some 2101) .notPublic := by
  decide

private def packageImportDeniedProgram : Program :=
  mkProgram [declSpare]
    []
    [importSite 2201 0 3 5 2 .explicit true]

private theorem cross_package_import_denied :
    checkProgram demoGraph packageImportDeniedProgram =
      mkRejected .resolve .e305 (some 0) (some 2201) .notPublic := by
  decide

private def nonDependencyImportProgram : Program :=
  mkProgram []
    []
    [importSite 2301 4 0 999 1 .explicit false]

private theorem non_dependency_import_denied :
    checkProgram demoGraph nonDependencyImportProgram =
      mkRejected .resolve .e309 (some 4) (some 2301) .dependency := by
  decide

private def entryImportProgram : Program :=
  mkProgram [declMainU]
    []
    [importSite 2401 1 0 21 1 .explicit false]

private theorem entry_import_denied :
    checkProgram demoGraph entryImportProgram =
      mkRejected .resolve .e307 (some 1) (some 2401) .entryModule := by
  decide

private def ffiImportDeniedProgram : Program :=
  mkProgram [declSecretFfi]
    []
    [importSite 2501 0 3 8 2 .explicit false]

private theorem ffi_import_denied :
    checkProgram demoGraph ffiImportDeniedProgram =
      mkRejected .resolve .e399 (some 0) (some 2501) .importFfi := by
  decide

private def ffiImportAllowedProgram : Program :=
  mkProgram [declSecretFfi]
    []
    [importSite 2502 4 3 8 2 .explicit false]

private theorem ffi_import_allowed :
    checkProgram demoGraph ffiImportAllowedProgram = .accepted := by
  decide

private def badFfiDeclProgram : Program :=
  mkProgram [declBadFfiDecl] []

private theorem ffi_declaration_denied :
    checkProgram demoGraph badFfiDeclProgram =
      mkRejected .resolve .e399 (some 0) (some 1019) .declarationFfi := by
  decide

private def ordinaryFfiBuiltinProgram : Program :=
  mkProgram [declOrdS]
    [(3, .callableBody 3000 22 true
      (.builtin 3001 .FfiParts [.leaf 3002]))]

private theorem ordinary_function_ffi_builtin_denied :
    checkProgram demoGraph ordinaryFfiBuiltinProgram =
      mkRejected .typecheck .e499 (some 3) (some 3001) .callRequiresFfi := by
  decide

private def ordinaryExternProgram : Program :=
  mkProgram [declOrdS, declExternAbs]
    [(3, .callableBody 3010 22 true
      (.access 3011 10 .externCall .direct []))]

private theorem ordinary_function_extern_denied :
    checkProgram demoGraph ordinaryExternProgram =
      mkRejected .typecheck .e499 (some 3) (some 3011) .callRequiresFfi := by
  decide

private def legalFfiProgram : Program :=
  mkProgram [declFfiBody, declExternAbs]
    [(3, .callableBody 3020 23 true
      (.seq [.builtin 3021 .FfiParts [.leaf 3022],
             .access 3023 10 .externCall .direct []]))]

private theorem legal_ffi_function_allowed :
    checkProgram demoGraph legalFfiProgram = .accepted := by
  decide

private def wrapperCallProgram : Program :=
  mkProgram [declWrapperS, declMainU]
    [(0, .callableBody 3030 21 true
      (.access 3031 9 .call .direct []))]

private theorem public_wrapper_call_allowed :
    checkProgram demoGraph wrapperCallProgram = .accepted := by
  decide

private theorem public_wrapper_keeps_caller_permissions :
    checkProgram demoGraph wrapperCallProgram = .accepted ∧
    permissionsOfUnit demoGraph 0 = noPermissions := by
  decide

private def packagePrivateFfiCallProgram : Program :=
  mkProgram [declPkgFfiSafe, declStringPush]
    [(4, .callableBody 3040 7 true
      (.access 3041 12 .call .direct []))]

private theorem package_ffi_safe_call_allowed :
    checkProgram demoGraph packagePrivateFfiCallProgram = .accepted := by
  decide

private def packagePrivateFfiBadSignatureProgram : Program :=
  mkProgram [declPkgFfiBad] []

private theorem package_ffi_bad_signature_denied :
    checkProgram demoGraph packagePrivateFfiBadSignatureProgram =
      mkRejected .resolve .e399 (some 3) (some 1011) .declarationSignature := by
  decide

private def unselectedFfiBranchProgram : Program :=
  mkProgram [declOrdS]
    [(3, .callableBody 3050 22 true
      (.condition 3051 true true (.leaf 3052) (.leaf 3053)
        (.builtin 3054 .FfiParts [.leaf 3055])))]

private theorem unselected_ffi_branch_not_checked :
    checkProgram demoGraph unselectedFfiBranchProgram = .accepted := by
  decide

private theorem unselected_restricted_branch_still_denied :
    checkRestrictedExpr false 0
      (.condition 3061 true true (.leaf 3062) (.leaf 3063)
        (.builtin 3064 .Alloc [.leaf 3065])) =
      some { stage := .restricted, code := .e501, unit := some 0,
             loc := some 3064, reason := .restrictedBuiltin .Alloc } := by
  decide


private def recipePrivateDeniedProgram : Program :=
  mkProgram [declSPrivate] [] [] [
    { loc := 2601, targetUnit := 0, traitUnit := 3,
      result := .expanded (.access 2602 31 .constantUse .recipeFree []) } ]

private theorem recipe_private_name_denied :
    checkProgram demoGraph recipePrivateDeniedProgram =
      mkRejected .resolve .e305 (some 0) (some 2602) .notPublic := by
  decide

private def recipeDependencyDeniedProgram : Program :=
  mkProgram [declRApi] [] [] [
    { loc := 2611, targetUnit := 0, traitUnit := 3,
      result := .expanded (.access 2612 30 .constantUse .recipeFree []) } ]

private theorem recipe_missing_dependency_denied :
    checkProgram demoGraph recipeDependencyDeniedProgram =
      mkRejected .resolve .e499 (some 0) (some 2612) .recipeDependency := by
  decide

private def deriveDeniedProgram : Program :=
  mkProgram [] [] [] [
    { loc := 4000, targetUnit := 0, traitUnit := 3,
      result := .expanded (.builtin 4001 .Alloc [.leaf 4002]) } ]

private theorem generated_tree_target_unit_rechecked :
    checkProgram demoGraph deriveDeniedProgram =
      mkRejected .restricted .e501 (some 0) (some 4001)
        (.restrictedBuiltin .Alloc) := by
  decide

private theorem generated_restricted_allowed_for_trusted_target :
    checkProgram demoGraph
      (mkProgram [] [] [] [
        { loc := 4000, targetUnit := 3, traitUnit := 3,
          result := .expanded (.builtin 4001 .Alloc [.leaf 4002]) } ]) =
      .accepted := by
  decide

private theorem generated_rechecked_applies :
    ∀ occ, OccursRestricted 3
        (.builtin 4001 .Alloc [.leaf 4002]) occ →
      (permissionsOfUnit demoGraph 3).restricted = true := by
  intro occ hocc
  have hacc : checkProgram demoGraph
      (mkProgram [] [] [] [
        { loc := 4000, targetUnit := 3, traitUnit := 3,
          result := .expanded (.builtin 4001 .Alloc [.leaf 4002]) } ]) =
      .accepted := by decide
  exact generated_rechecked hacc (by simp [mkProgram])
    (req := { loc := 4000, targetUnit := 3, traitUnit := 3,
              result := .expanded (.builtin 4001 .Alloc [.leaf 4002]) }) rfl occ hocc

private def deriveFailedProgram : Program :=
  mkProgram [] [] [] [
    { loc := 4010, targetUnit := 0, traitUnit := 3,
      result := .failed 4010 } ]

private theorem failed_derivation_rejected :
    checkProgram demoGraph deriveFailedProgram =
      mkRejected .resolve .e399 (some 0) (some 4010) .derivationFailed := by
  decide

private def mixedPublicBody : Expr :=
  .seq [.builtin 4101 .SliceGetLen [.leaf 4102],
        .access 4103 17 .call .direct []]

private def mixedPublicTree : Expr :=
  .callableBody 4100 40 true mixedPublicBody

private def mixedProgram : Program :=
  mkProgram
    [declSPublic, declUMain, declUCallback]
    [ (3, mixedPublicTree),
      (0, .callableBody 4110 41 true
        (.seq [.access 4111 40 .call .direct [],
               .indexExpr 4120 .slice .u64Range (.leaf 4121) (.leaf 4122)])),
      (0, .callableBody 4140 17 true (.leaf 4141)) ]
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
  unfold mixedPublicTree mixedPublicBody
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

private theorem mixed_program_caller_has_no_restricted_permission :
    permissionsOfUnit demoGraph 0 = noPermissions := by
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

private def mixedProgramChangedOwner : Program :=
  mkProgram [declUMain]
    [(0, .callableBody 4200 41 true
      (.builtin 4201 .SliceGetLen [.leaf 4202]))]

private theorem changed_owner_is_denied :
    checkProgram demoGraph mixedProgramChangedOwner =
      mkRejected .restricted .e501 (some 0) (some 4201)
        (.restrictedBuiltin .SliceGetLen) := by
  decide

private def revokedRestrictedGraph : Graph :=
  { demoGraph with
    package := fun id =>
      match id with
      | 2 => some { name := 20, allowsRestricted := false, allowsFfi := true,
                    dependencies := [], entry := none }
      | _ => demoGraph.package id }

private theorem revoked_package_permission_is_denied :
    checkProgram revokedRestrictedGraph mixedProgram =
      mkRejected .restricted .e501 (some 3) (some 4101)
        (.restrictedBuiltin .SliceGetLen) := by
  decide

private def sliceRangeShapeExpr : Expr :=
  .indexExpr 5000 .slice .u64Range (.leaf 5001) (.leaf 5002)

private def pointerRangeShapeExpr : Expr :=
  .indexExpr 5010 .pointer .u64Range (.leaf 5011) (.leaf 5012)

private def sliceIntegerShapeExpr : Expr :=
  .indexExpr 5020 .slice .integer (.leaf 5021) (.leaf 5022)

private def pointerIntegerShapeExpr : Expr :=
  .indexExpr 5030 .pointer .integer (.leaf 5031) (.leaf 5032)

private theorem internal_shape_examples :
    internalEventsExpr 0 sliceRangeShapeExpr =
      [{ unit := 0, loc := 5000, op := .sliceRange,
         origin := .sliceRangeSyntax .slice .u64Range }] ∧
    internalEventsExpr 0 pointerRangeShapeExpr = [] ∧
    internalEventsExpr 0 sliceIntegerShapeExpr =
      [{ unit := 0, loc := 5020, op := .sliceGetPtr,
         origin := .sliceIntegerIndex .slice .integer },
       { unit := 0, loc := 5020, op := .sliceGetLen,
         origin := .sliceIntegerIndex .slice .integer }] ∧
    internalEventsExpr 0 pointerIntegerShapeExpr = [] := by
  decide

private theorem direct_slice_range_is_restricted :
    checkRestrictedExpr false 0 (.builtin 5100 .SliceRange [.leaf 5101]) =
      some { stage := .restricted, code := .e501, unit := some 0,
             loc := some 5100, reason := .restrictedBuiltin .SliceRange } := by
  decide

private def defaultMethodProgram : Program :=
  mkProgram [declDefaultMethod]
    [(3, .callableBody 6000 34 true
      (.builtin 6001 .Alloc [.leaf 6002]))]

private theorem trait_default_body_uses_trait_unit :
    checkProgram demoGraph defaultMethodProgram = .accepted := by
  decide

private def explicitImplProgram : Program :=
  mkProgram [declImplMethod]
    [(0, .callableBody 6010 35 true
      (.builtin 6011 .Alloc [.leaf 6012]))]

private theorem explicit_impl_body_uses_impl_unit :
    checkProgram demoGraph explicitImplProgram =
      mkRejected .restricted .e501 (some 0) (some 6011)
        (.restrictedBuiltin .Alloc) := by
  decide

private theorem instantiation_keeps_definition_unit :
    resolvedBodyUnit mixedProgram 40 0 = some 3 ∧
    resolvedBodyUnit mixedProgram 40 3 = some 3 := by
  decide

private theorem permissions_ignore_dependency_change_demo :
    permissionsOfUnit (demoGraph.setPackageDependencies 1 [3]) 0 =
      permissionsOfUnit demoGraph 0 ∧
    permissionsOfUnit (demoGraph.setPackageDependencies 2 []) 3 =
      permissionsOfUnit demoGraph 3 := by
  decide


private def declTraitMethodBad : Decl :=
  mkDecl 50 1050 3 .traitMethod .pkg

private def declExternPkgBad : Decl :=
  mkDecl 51 1051 3 .externFn .pkg true true false

private theorem trait_method_visibility_modifier_denied :
    checkProgram demoGraph (mkProgram [declTraitMethodBad] []) =
      mkRejected .resolve .e399 (some 3) (some 1050) .invalidDeclaration := by
  decide

private theorem extern_package_modifier_denied :
    checkProgram demoGraph (mkProgram [declExternPkgBad] []) =
      mkRejected .resolve .e399 (some 3) (some 1051) .invalidDeclaration := by
  decide

private theorem second_unit_restricted_location :
    checkProgram demoGraph
      (mkProgram []
        [(3, .builtin 7000 .SliceGetLen [.leaf 7001]),
         (0, .builtin 7002 .Alloc [.leaf 7003])]) =
      mkRejected .restricted .e501 (some 0) (some 7002)
        (.restrictedBuiltin .Alloc) := by
  decide

private theorem prelude_std_source_allowed :
    checkProgram demoGraph
      (mkProgram [declStdOption] []
        [importSite 6801 1 8 60 5 .prelude false]) =
      .accepted := by
  decide

private theorem prelude_entry_spoof_denied :
    checkProgram demoGraph
      (mkProgram [declMainU] []
        [importSite 6802 1 0 21 1 .prelude false]) =
      mkRejected .resolve .e399 (some 1) (some 6802) .preludeSource := by
  decide

private theorem prelude_not_injected_into_std_unit :
    checkProgram demoGraph
      (mkProgram [declStdOption] []
        [importSite 6805 8 8 60 5 .prelude false]) =
      mkRejected .resolve .e399 (some 8) (some 6805) .preludeSource := by
  decide

private theorem explicit_entry_import_still_denied :
    checkProgram demoGraph
      (mkProgram [declMainU] []
        [importSite 6803 1 0 21 1 .explicit false]) =
      mkRejected .resolve .e307 (some 1) (some 6803) .entryModule := by
  decide

private theorem alias_import_does_not_bypass_visibility :
    checkProgram demoGraph packageImportDeniedProgram =
      mkRejected .resolve .e305 (some 0) (some 2201) .notPublic :=
  cross_package_import_denied

private theorem external_impl_field_denied :
    checkProgram demoGraph
      (mkProgram [declFieldPkg, declImplMethod]
        [(0, .callableBody 6700 35 true
          (.access 6701 14 .fieldRead .direct []))]) =
      mkRejected .typecheck .e399 (some 0) (some 6701) .notPublic := by
  decide

private theorem extern_function_value_denied :
    checkProgram demoGraph
      (mkProgram [declFfiBody, declExternAbs]
        [(3, .callableBody 6600 23 true
          (.access 6601 10 .functionValue .functionValuePath []))]) =
      mkRejected .typecheck .e399 (some 3) (some 6601) .invalidUse := by
  decide

private theorem recipe_package_name_same_package_allowed :
    checkProgram demoGraph
      (mkProgram [declSpare] [] []
        [{ loc := 6900, targetUnit := 4, traitUnit := 3,
           result := .expanded (.access 6901 5 .constantUse .recipeFree []) }]) =
      .accepted := by
  decide

private theorem recipe_package_name_external_denied :
    checkProgram demoGraph
      (mkProgram [declSpare] [] []
        [{ loc := 6910, targetUnit := 0, traitUnit := 3,
           result := .expanded (.access 6911 5 .constantUse .recipeFree []) }]) =
      mkRejected .resolve .e305 (some 0) (some 6911) .notPublic := by
  decide

private theorem same_package_visibility_symmetric :
    visibleFrom demoGraph .pkg 3 4 = true ∧
    visibleFrom demoGraph .pkg 4 3 = true := by
  decide

private theorem field_method_and_constant_use_same_visibility_condition :
    VisibleCondition demoGraph .pkg 3 4 ∧
    VisibleCondition demoGraph .pkg 4 3 := by
  constructor <;> exact visible_from_condition (by decide)



private theorem method_visibility_applies_to_static_and_instance_uses :
    checkProgram demoGraph
      (mkProgram [declSpare, declStringPush]
        [(4, .callableBody 7200 7 true
          (.access 7201 5 .methodStatic .direct []))]) = .accepted ∧
    checkProgram demoGraph
      (mkProgram [declSpare, declStringPush]
        [(4, .callableBody 7202 7 true
          (.access 7203 5 .methodInstance .direct []))]) = .accepted := by
  constructor <;> decide

private theorem trait_method_public_cross_package_allowed :
    checkProgram demoGraph
      (mkProgram [declTraitMethod, declMainU]
        [(0, .callableBody 7100 21 true
          (.access 7101 16 .methodInstance .direct []))]) =
      .accepted := by
  decide

private theorem field_write_and_construct_follow_type_visibility :
    checkProgram demoGraph
      (mkProgram [declFieldPkg, declMainU]
        [(0, .callableBody 7300 21 true
          (.access 7301 14 .fieldWrite .direct []))]) =
      mkRejected .typecheck .e399 (some 0) (some 7301) .notPublic ∧
    checkProgram demoGraph
      (mkProgram [declFieldPkg, declMainU]
        [(0, .callableBody 7310 21 true
          (.access 7311 14 .fieldConstruct .direct []))]) =
      mkRejected .typecheck .e399 (some 0) (some 7311) .notPublic := by
  constructor <;> decide

private def spoofGraph : Graph where
  package := fun id =>
    match id with
    | 1 => some { name := 10, allowsRestricted := false, allowsFfi := false,
                  dependencies := [2], entry := none }
    | 2 => some { name := 20, allowsRestricted := false, allowsFfi := false,
                  dependencies := [], entry := none }
    | 3 => some { name := 30, allowsRestricted := false, allowsFfi := false,
                  dependencies := [], entry := none }
    | _ => none
  locationOwner := fun loc =>
    match loc with
    | 801 => some 1
    | 802 => some 2
    | 803 => some 3
    | _ => none
  unitLocation := fun u =>
    match u with
    | 0 => some 801
    | 1 => some 802
    | 2 => some 803
    | _ => none

private def spoofDeclC : Decl := mkDecl 900 9000 2 .function .pub

private theorem import_target_package_must_match_owner :
    checkProgram spoofGraph
      (mkProgram [spoofDeclC] [] [importSite 9100 0 2 900 2 .explicit false]) =
      mkRejected .resolve .e399 (some 0) (some 9100) .importPackageMismatch := by
  decide

private theorem actual_target_package_checks_dependency :
    checkProgram spoofGraph
      (mkProgram [spoofDeclC] [] [importSite 9101 0 2 900 3 .explicit false]) =
      mkRejected .resolve .e309 (some 0) (some 9101) .dependency := by
  decide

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

private def declGenericPrivate : Decl :=
  mkDecl 70 1070 3 .function .priv (generic := true)

private def declGenericU : Decl :=
  mkDecl 71 1071 0 .function .pub (generic := true)

private def missingGenericBodyProgram : Program :=
  mkProgram [declSPublic, declUMain]
    [(0, .callableBody 4300 41 true
      (.access 4301 40 .call .direct []))]

private theorem generic_call_without_definition_body_denied :
    checkProgram demoGraph missingGenericBodyProgram =
      mkRejected .typecheck .e399 (some 0) (some 4301) .missingBody := by
  decide

private def invisibleGenericCallProgram : Program :=
  mkProgram [declGenericPrivate, declMainU]
    [(3, .callableBody 4400 70 true (.leaf 4401)),
     (0, .callableBody 4410 21 true
       (.access 4411 70 .call .direct []))]

private theorem generic_call_requires_visible_site :
    checkProgram demoGraph invisibleGenericCallProgram =
      mkRejected .typecheck .e399 (some 0) (some 4411) .notPublic := by
  decide

private def untrustedGenericDefinitionProgram : Program :=
  mkProgram [declGenericU, declOrdS]
    [(0, .callableBody 4500 71 true (.builtin 4501 .Alloc [.leaf 4502])),
     (3, .callableBody 4510 22 true
       (.access 4511 71 .call .direct []))]

private theorem generic_body_checked_at_definition_unit :
    checkProgram demoGraph untrustedGenericDefinitionProgram =
      mkRejected .restricted .e501 (some 0) (some 4501)
        (.restrictedBuiltin .Alloc) := by
  decide

private def slicePatternShapeExpr : Expr :=
  .sequencePattern 5040 .slice (.leaf 5041)

private theorem slice_pattern_internal_events :
    internalEventsExpr 0 slicePatternShapeExpr =
      [{ unit := 0, loc := 5040, op := .sliceGetLen,
         origin := .slicePattern .slice },
       { unit := 0, loc := 5040, op := .sliceGetPtr,
         origin := .slicePattern .slice }] ∧
    internalEventsExpr 0 (.sequencePattern 5040 .pointer (.leaf 5041)) = [] := by
  decide

private theorem slice_pattern_internal_events_valid :
    ∀ ev, ev ∈ internalEventsExpr 0 slicePatternShapeExpr →
      InternalEventValid ev := by
  intro ev hev
  exact internalEventsExpr_valid hev

end YianSafety
