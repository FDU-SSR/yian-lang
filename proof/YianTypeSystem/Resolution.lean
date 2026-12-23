module

import all YianTypeSystem.Core

/-!
# Candidate priority, dominance and projection resolution

* **Competing complete explanations.**  `Priority` is the lexicographic
  method/impl key `(round, distance, category)` with lower values better.
  `SiteChoice` records the priority, selected declaration, optional
  implementation and per-position shape-preference ranks.  Layers are compared
  componentwise (all sites not worse and at least one strictly better).  An
  explanation is a list of layers compared lexicographically from the outermost
  layer inward; at a layer, mutually better sites or different
  declarations/implementations are incomparable.  Strict dominance is proved
  irreflexive, asymmetric and transitive.  Maximality is defined by absence of a
  strictly dominating candidate, never by list position, and is invariant under
  permutation.  Acceptance is equivalent to one candidate dominating-or-equalling
  every candidate while no non-equivalent candidate dominates-or-equals it; it
  never assumes that all candidates are equal or that a complete solution is
  unique.

* **Projection resolution.**  `ProjKey` is the substituted projection identity
  (normalized receiver type, trait, associated item, type and constant
  arguments).  `ResolveProj` relates an environment, an explicit external fuel,
  the active projection chain and a key to an outcome.  A repeated key on the
  active chain is a cycle even at fuel zero.  A non-ground receiver is
  insufficient evidence.  Implementations are matched structurally against the
  query header; conditions recurse from the shared parent chain with fuel
  decremented, so a sibling's completed query is not visible on another sibling's
  chain.  At fuel zero an undecided condition branch is resource exhaustion.  No
  budget function, layer count or termination proof is introduced: fuel is an
  input and its choice belongs to the caller.

No concrete example from the specification is baked in; reachability lemmas are
parameterized so witnesses can be checked separately.
-/

namespace YianTypeSystem

open Classical

/-! ## Priority order -/

/-- Lexicographic priority key, lower values better.  `round` distinguishes the
ordinary round (`0`) from the argument-context-dereference fallback (`1`);
`distance` is the receiver-chain distance (smaller is nearer); `category`
distinguishes inherent and trait declarations (`0` inherent, `1` trait). -/
private structure Priority where
  round : Nat
  distance : Nat
  category : Nat
  deriving DecidableEq, Repr

/-- Strict priority: lower is better. -/
private def Priority.LT (a b : Priority) : Prop :=
  a.round < b.round ∨
    (a.round = b.round ∧
      (a.distance < b.distance ∨
        (a.distance = b.distance ∧ a.category < b.category)))

/-- Non-strict priority: lower or equal. -/
private def Priority.LE (a b : Priority) : Prop := a.LT b ∨ a = b

private theorem Priority.LT_irrefl (a : Priority) : ¬ a.LT a := by
  unfold Priority.LT
  omega

private theorem Priority.LT_trans {a b c : Priority} (h1 : a.LT b) (h2 : b.LT c) :
    a.LT c := by
  unfold Priority.LT at *
  omega

private theorem Priority.LE_refl (a : Priority) : a.LE a := Or.inr rfl

private theorem Priority.LE_trans {a b c : Priority} (h1 : a.LE b) (h2 : b.LE c) :
    a.LE c := by
  rcases h1 with h1 | rfl
  · rcases h2 with h2 | rfl
    · exact Or.inl (Priority.LT_trans h1 h2)
    · exact Or.inl h1
  · exact h2

private theorem Priority.LE_antisymm {a b : Priority} (h1 : a.LE b) (h2 : b.LE a) :
    a = b := by
  rcases h1 with h1 | heq
  · rcases h2 with h2 | heq2
    · exact absurd (Priority.LT_trans h1 h2) (Priority.LT_irrefl a)
    · rw [heq2] at h1
      exact absurd h1 (Priority.LT_irrefl a)
  · exact heq

/-! ## Generic componentwise list orders -/

/-- Pointwise extension of a binary relation to lists of equal length. -/
private def AllLE {α : Type} (R : α → α → Prop) : List α → List α → Prop
  | [], [] => True
  | a :: as, b :: bs => R a b ∧ AllLE R as bs
  | _, _ => False

/-- Strict pointwise order: not worse everywhere and not worse-or-equal in the
other direction.  For partial orders this is "all not worse and one strictly
better". -/
private def AllLT {α : Type} (R : α → α → Prop) (xs ys : List α) : Prop :=
  AllLE R xs ys ∧ ¬ AllLE R ys xs

private theorem AllLE_refl {α : Type} (R : α → α → Prop) (hr : ∀ x, R x x)
    (xs : List α) : AllLE R xs xs := by
  induction xs with
  | nil => exact trivial
  | cons a as ih => exact ⟨hr a, ih⟩

private theorem AllLE_trans {α : Type} (R : α → α → Prop)
    (ht : ∀ a b c, R a b → R b c → R a c) {xs ys zs : List α}
    (h1 : AllLE R xs ys) (h2 : AllLE R ys zs) : AllLE R xs zs := by
  induction xs generalizing ys zs with
  | nil =>
      cases ys with
      | nil =>
          cases zs with
          | nil => exact trivial
          | cons c cs => simp [AllLE] at h2
      | cons b bs => simp [AllLE] at h1
  | cons a as ih =>
      cases ys with
      | nil => simp [AllLE] at h1
      | cons b bs =>
          cases zs with
          | nil => simp [AllLE] at h2
          | cons c cs => exact ⟨ht _ _ _ h1.1 h2.1, ih h1.2 h2.2⟩

private theorem AllLE_antisymm {α : Type} (R : α → α → Prop)
    (ha : ∀ a b, R a b → R b a → a = b) {xs ys : List α}
    (h1 : AllLE R xs ys) (h2 : AllLE R ys xs) : xs = ys := by
  induction xs generalizing ys with
  | nil =>
      cases ys with
      | nil => rfl
      | cons b bs => simp [AllLE] at h2
  | cons a as ih =>
      cases ys with
      | nil => simp [AllLE] at h1
      | cons b bs =>
          rw [ha _ _ h1.1 h2.1, ih h1.2 h2.2]

private theorem AllLT_asymm {α : Type} (R : α → α → Prop) {xs ys : List α}
    (h1 : AllLT R xs ys) (h2 : AllLT R ys xs) : False := h1.2 h2.1

private theorem AllLT_trans {α : Type} (R : α → α → Prop)
    (ht : ∀ a b c, R a b → R b c → R a c) {xs ys zs : List α}
    (h1 : AllLT R xs ys) (h2 : AllLT R ys zs) : AllLT R xs zs := by
  refine ⟨AllLE_trans R ht h1.1 h2.1, ?_⟩
  intro h
  exact h2.2 (AllLE_trans R ht h h1.1)

private abbrev RanksLE : List Nat → List Nat → Prop := AllLE (fun a b : Nat => a ≤ b)

private theorem RanksLE_refl (xs : List Nat) : RanksLE xs xs :=
  AllLE_refl (fun a b : Nat => a ≤ b) (fun _ => Nat.le_refl _) xs

private theorem RanksLE_trans {xs ys zs : List Nat} (h1 : RanksLE xs ys)
    (h2 : RanksLE ys zs) : RanksLE xs zs :=
  AllLE_trans (fun a b : Nat => a ≤ b) (fun _ _ _ => Nat.le_trans) h1 h2

private theorem RanksLE_antisymm {xs ys : List Nat} (h1 : RanksLE xs ys)
    (h2 : RanksLE ys xs) : xs = ys :=
  AllLE_antisymm (fun a b : Nat => a ≤ b) (fun _ _ => Nat.le_antisymm) h1 h2

/-! ## Sites and layers -/

/-- One choice at a single resolution site: priority, selected declaration,
optional implementation and the shape-preference ranks of every position. -/
private structure SiteChoice where
  priority : Priority
  decl : DeclId
  impl : Option DeclId
  ranks : List Nat

/-- Dominance-or-equivalence of site choices: a strictly better priority always
dominates; at equal priority, declaration, implementation and all position ranks
must agree or improve. -/
private def SiteLE (a b : SiteChoice) : Prop :=
  a.priority.LT b.priority ∨
    (a.priority = b.priority ∧ a.decl = b.decl ∧ a.impl = b.impl ∧
      RanksLE a.ranks b.ranks)

/-- Strict site dominance: dominance-or-equivalence with no reverse
dominance-or-equivalence.  Equivalently, better priority or identical
declaration/implementation with strictly better shape ranks. -/
private def SiteLT (a b : SiteChoice) : Prop := SiteLE a b ∧ ¬ SiteLE b a

/-- Equivalence of site choices: same priority, declaration, implementation and
ranks. -/
private def SiteEq (a b : SiteChoice) : Prop :=
  a.priority = b.priority ∧ a.decl = b.decl ∧ a.impl = b.impl ∧ a.ranks = b.ranks

private theorem SiteChoice.ext {a b : SiteChoice} (hp : a.priority = b.priority)
    (hd : a.decl = b.decl) (hi : a.impl = b.impl) (hr : a.ranks = b.ranks) : a = b := by
  cases a
  cases b
  simp_all

private theorem SiteEq_iff_eq {a b : SiteChoice} : SiteEq a b ↔ a = b := by
  constructor
  · intro h
    exact SiteChoice.ext h.1 h.2.1 h.2.2.1 h.2.2.2
  · intro h
    subst h
    exact ⟨rfl, rfl, rfl, rfl⟩

private theorem SiteLE_refl (a : SiteChoice) : SiteLE a a :=
  Or.inr ⟨rfl, rfl, rfl, RanksLE_refl a.ranks⟩

private theorem SiteLE_trans {a b c : SiteChoice} (h1 : SiteLE a b)
    (h2 : SiteLE b c) : SiteLE a c := by
  rcases h1 with hlt1 | ⟨hp1, hd1, hi1, hr1⟩
  · rcases h2 with hlt2 | ⟨hp2, _, _, _⟩
    · exact Or.inl (Priority.LT_trans hlt1 hlt2)
    · rw [hp2] at hlt1
      exact Or.inl hlt1
  · rcases h2 with hlt2 | ⟨hp2, hd2, hi2, hr2⟩
    · rw [← hp1] at hlt2
      exact Or.inl hlt2
    · exact Or.inr ⟨hp1.trans hp2, hd1.trans hd2, hi1.trans hi2,
        RanksLE_trans hr1 hr2⟩

private theorem SiteLE_antisymm {a b : SiteChoice} (h1 : SiteLE a b)
    (h2 : SiteLE b a) : SiteEq a b := by
  rcases h1 with hlt1 | ⟨hp1, hd1, hi1, hr1⟩
  · rcases h2 with hlt2 | ⟨hp2, _, _, _⟩
    · exact absurd (Priority.LT_trans hlt1 hlt2) (Priority.LT_irrefl a.priority)
    · rw [hp2] at hlt1
      exact absurd hlt1 (Priority.LT_irrefl _)
  · rcases h2 with hlt2 | ⟨_, _, _, hr2⟩
    · rw [← hp1] at hlt2
      exact absurd hlt2 (Priority.LT_irrefl _)
    · exact ⟨hp1, hd1, hi1, RanksLE_antisymm hr1 hr2⟩

private theorem SiteLE_iff_LT_or_Eq {a b : SiteChoice} :
    SiteLE a b ↔ SiteLT a b ∨ SiteEq a b := by
  constructor
  · intro h
    by_cases hrev : SiteLE b a
    · exact Or.inr (SiteLE_antisymm h hrev)
    · exact Or.inl ⟨h, hrev⟩
  · rintro (h | h)
    · exact h.1
    · rw [SiteEq_iff_eq.mp h]
      exact SiteLE_refl b

private theorem SiteLT_irrefl (a : SiteChoice) : ¬ SiteLT a a :=
  fun h => h.2 (SiteLE_refl a)

private theorem SiteLT_asymm {a b : SiteChoice} (h1 : SiteLT a b)
    (h2 : SiteLT b a) : False := h1.2 h2.1

private theorem SiteLT_trans {a b c : SiteChoice} (h1 : SiteLT a b)
    (h2 : SiteLT b c) : SiteLT a c := by
  refine ⟨SiteLE_trans h1.1 h2.1, ?_⟩
  intro h
  exact h2.2 (SiteLE_trans h h1.1)

private theorem SiteEq_congr_left {a b c : SiteChoice} (h : SiteEq a b)
    (hle : SiteLE a c) : SiteLE b c := by
  rw [SiteEq_iff_eq] at h; subst h; exact hle

private theorem SiteEq_congr_right {a b c : SiteChoice} (h : SiteEq a b)
    (hle : SiteLE c a) : SiteLE c b := by
  rw [SiteEq_iff_eq] at h; subst h; exact hle

private theorem SiteEq_congr_LT_left {a b c : SiteChoice} (h : SiteEq a b)
    (hlt : SiteLT a c) : SiteLT b c := by
  rw [SiteEq_iff_eq] at h; subst h; exact hlt

private theorem SiteEq_congr_LT_right {a b c : SiteChoice} (h : SiteEq a b)
    (hlt : SiteLT c a) : SiteLT c b := by
  rw [SiteEq_iff_eq] at h; subst h; exact hlt

/-- Two candidates of the same priority but different declaration or
implementation are incomparable: neither dominates the other. -/
private theorem same_priority_diff_identity_incomparable {a b : SiteChoice}
    (hp : a.priority = b.priority) (hne : a.decl ≠ b.decl ∨ a.impl ≠ b.impl) :
    ¬ SiteLE a b ∧ ¬ SiteLE b a := by
  constructor
  · intro h
    rcases h with hlt | ⟨_, hd, hi, _⟩
    · rw [hp] at hlt
      exact Priority.LT_irrefl _ hlt
    · rcases hne with hdne | hine
      · exact hdne hd
      · exact hine hi
  · intro h
    rcases h with hlt | ⟨_, hd, hi, _⟩
    · rw [← hp] at hlt
      exact Priority.LT_irrefl _ hlt
    · rcases hne with hdne | hine
      · exact hdne hd.symm
      · exact hine hi.symm

/-! ## Method priority construction and query evidence -/

/-- Priority of a method/impl site: round `0` ordinary, round `1`
argument-context dereference fallback; category `0` inherent, `1` trait. -/
private def methodPriority (round distance category : Nat) : Priority :=
  ⟨round, distance, category⟩

private def methodSite (round distance category : Nat) (decl : DeclId)
    (impl : Option DeclId) (ranks : List Nat) : SiteChoice :=
  { priority := methodPriority round distance category
    decl := decl
    impl := impl
    ranks := ranks }

/-- The ordinary round strictly dominates the argument-dereference fallback
round, regardless of distance, category or shape ranks. -/
private theorem ordinary_round_dominates_fallback (dOrd cOrd dFall cFall : Nat) :
    (methodPriority 0 dOrd cOrd).LT (methodPriority 1 dFall cFall) := by
  simp [methodPriority, Priority.LT]

/-- At the same round and category, a nearer receiver strictly dominates a
farther one. -/
private theorem nearer_receiver_dominates {round dNear dFar category : Nat}
    (h : dNear < dFar) :
    (methodPriority round dNear category).LT (methodPriority round dFar category) := by
  simp [methodPriority, Priority.LT]
  exact h

/-- At the same round and distance, an inherent candidate (category `0`)
strictly dominates a trait candidate (category `1`). -/
private theorem inherent_dominates_trait {round distance : Nat} :
    (methodPriority round distance 0).LT (methodPriority round distance 1) := by
  simp [methodPriority, Priority.LT]

/-- Any strictly better priority yields strict site dominance, independent of
the shape ranks: a better complete candidate dominates lower-priority ties. -/
private theorem better_priority_dominates_site {a b : SiteChoice}
    (h : a.priority.LT b.priority) : SiteLT a b := by
  refine ⟨Or.inl h, ?_⟩
  intro hba
  rcases hba with hba | ⟨hp, _, _, _⟩
  · exact Priority.LT_irrefl _ (Priority.LT_trans h hba)
  · rw [hp] at h
    exact Priority.LT_irrefl _ h

/-- The fallback round can only be selected when the ordinary round has no
complete candidate: an ordinary-round site strictly dominates every
fallback-round site at the same resolution site. -/
private theorem fallback_round_dominated_by_ordinary {a b : SiteChoice}
    (ha : a.priority.round = 0) (hb : b.priority.round = 1) : SiteLT a b := by
  refine ⟨Or.inl (Or.inl ?_), ?_⟩
  · rw [ha, hb]
    exact Nat.zero_lt_one
  intro hba
  rcases hba with hlt | ⟨heq, _, _, _⟩
  · unfold Priority.LT at hlt
    rw [hb, ha] at hlt
    omega
  · have hround : b.priority.round = a.priority.round := congrArg Priority.round heq
    rw [hb, ha] at hround
    omega

/-- Query contexts retain their own evidence.  A qualified call fixes its trait;
other contexts do not.  `argumentInfo` records whether call-site argument
evidence (possibly an empty list) is retained; `constructedExpr` and
`freshAddress` record whether the query may create constructed expressions or
fresh addresses; `operands` keeps the original operand positions of a
compiler-generated call. -/
private inductive QueryKind where
  | qualifiedCall (traitId : DeclId)
  | staticDispatch (decl : DeclId)
  | dynamicDispatch (traitId : DeclId)
  | generatedCall (callee : DeclId) (operands : List Pos)
  | infoQuery (item : NameId)
  | zeroArgCall (decl : DeclId)
  deriving DecidableEq, Repr

private structure QueryAuthority where
  fixedTrait : Option DeclId
  /-- Static dispatch input evidence: the statically named receiver declaration. -/
  fixedDecl : Option DeclId
  /-- Compiler-generated call evidence: the callee declaration. -/
  generatedCallee : Option DeclId
  argumentInfo : Bool
  constructedExpr : Bool
  freshAddress : Bool
  operands : List Pos

private def QueryKind.authority : QueryKind → QueryAuthority
  | .qualifiedCall t =>
      { fixedTrait := some t, fixedDecl := none, generatedCallee := none,
        argumentInfo := true, constructedExpr := true,
        freshAddress := true, operands := [] }
  | .staticDispatch d =>
      { fixedTrait := none, fixedDecl := some d, generatedCallee := none,
        argumentInfo := true, constructedExpr := true,
        freshAddress := true, operands := [] }
  | .dynamicDispatch t =>
      { fixedTrait := some t, fixedDecl := none, generatedCallee := none,
        argumentInfo := true, constructedExpr := true,
        freshAddress := true, operands := [] }
  | .generatedCall callee ops =>
      { fixedTrait := none, fixedDecl := none, generatedCallee := some callee,
        argumentInfo := true, constructedExpr := true,
        freshAddress := true, operands := ops }
  | .infoQuery _ =>
      { fixedTrait := none, fixedDecl := none, generatedCallee := none,
        argumentInfo := false, constructedExpr := false,
        freshAddress := false, operands := [] }
  | .zeroArgCall _ =>
      { fixedTrait := none, fixedDecl := none, generatedCallee := none,
        argumentInfo := true, constructedExpr := true,
        freshAddress := true, operands := [] }

private theorem qualified_fixes_trait (traitId : DeclId) :
    (QueryKind.qualifiedCall traitId).authority.fixedTrait = some traitId := rfl

/-- Static dispatch retains the statically selected receiver declaration. -/
private theorem static_dispatch_fixes_decl (decl : DeclId) :
    (QueryKind.staticDispatch decl).authority.fixedDecl = some decl ∧
      (QueryKind.staticDispatch decl).authority.fixedTrait = none :=
  ⟨rfl, rfl⟩

/-- Dynamic dispatch retains the trait object's trait as input evidence. -/
private theorem dynamic_dispatch_fixes_trait (traitId : DeclId) :
    (QueryKind.dynamicDispatch traitId).authority.fixedTrait = some traitId ∧
      (QueryKind.dynamicDispatch traitId).authority.fixedDecl = none :=
  ⟨rfl, rfl⟩

/-- An information query carries no constructed-expression or fresh-address
authority, no fixed trait or declaration and no argument evidence. -/
private theorem info_query_no_authority (item : NameId) :
    (QueryKind.infoQuery item).authority.fixedTrait = none ∧
      (QueryKind.infoQuery item).authority.fixedDecl = none ∧
      (QueryKind.infoQuery item).authority.generatedCallee = none ∧
      (QueryKind.infoQuery item).authority.argumentInfo = false ∧
      (QueryKind.infoQuery item).authority.constructedExpr = false ∧
      (QueryKind.infoQuery item).authority.freshAddress = false :=
  ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

/-- A compiler-generated call retains its callee and original operand
positions. -/
private theorem generated_call_retains_operands (callee : DeclId) (operands : List Pos) :
    (QueryKind.generatedCall callee operands).authority.generatedCallee = some callee ∧
      (QueryKind.generatedCall callee operands).authority.operands = operands :=
  ⟨rfl, rfl⟩

/-- A zero-argument call retains argument evidence and is therefore not the same
context as an information query without argument information. -/
private theorem zero_arg_call_not_info_query (decl : DeclId) (item : NameId) :
    (QueryKind.zeroArgCall decl).authority.argumentInfo = true ∧
      (QueryKind.infoQuery item).authority.argumentInfo = false := ⟨rfl, rfl⟩

/-! ## Layered explanation order -/

/-- One nesting layer: the list of sites resolved at that depth or level. -/
private abbrev Layer := List SiteChoice

/-- An explanation's choice profile: outer nesting layers first, each layer
listing the sites resolved at that depth. -/
private abbrev ExplProfile := List Layer

private abbrev LayerLE : Layer → Layer → Prop := AllLE SiteLE

private abbrev LayerLT (xs ys : Layer) : Prop := AllLT SiteLE xs ys

private theorem LayerLE_refl (xs : Layer) : LayerLE xs xs :=
  AllLE_refl SiteLE SiteLE_refl xs

private theorem LayerLT_trans {xs ys zs : Layer} (h1 : LayerLT xs ys)
    (h2 : LayerLT ys zs) : LayerLT xs zs :=
  AllLT_trans SiteLE (fun _ _ _ => SiteLE_trans) h1 h2

private theorem LayerLT_asymm {xs ys : Layer} (h1 : LayerLT xs ys)
    (h2 : LayerLT ys xs) : False := AllLT_asymm SiteLE h1 h2

/-- Layered lexicographic dominance-or-equivalence: a strictly dominating
outermost differing layer decides; equal layers defer to later layers.
Mutually better sites at one layer, or different declarations/implementations
at equal priority, make the pair incomparable. -/
private def ExplLE : ExplProfile → ExplProfile → Prop
  | [], [] => True
  | x :: xs, y :: ys => LayerLT x y ∨ (x = y ∧ ExplLE xs ys)
  | _, _ => False

/-- Strict explanation dominance: dominance-or-equivalence with no reverse
dominance-or-equivalence, i.e. a first non-equal layer where it strictly
dominates. -/
private def ExplLT (a b : ExplProfile) : Prop := ExplLE a b ∧ ¬ ExplLE b a

/-- Equivalence of explanation profiles.  It is equality of concrete choice
profiles: same layers and componentwise the same priority, declaration,
implementation and ranks (`SiteEq`). -/
private def ExplEq (a b : ExplProfile) : Prop := a = b

private theorem ExplLE_refl (a : ExplProfile) : ExplLE a a := by
  induction a with
  | nil => exact trivial
  | cons x xs ih => exact Or.inr ⟨rfl, ih⟩

private theorem ExplLE_trans {a b c : ExplProfile} (h1 : ExplLE a b)
    (h2 : ExplLE b c) : ExplLE a c := by
  induction a generalizing b c with
  | nil =>
      cases b with
      | nil =>
          cases c with
          | nil => exact trivial
          | cons z zs => simp [ExplLE] at h2
      | cons y ys => simp [ExplLE] at h1
  | cons x xs ih =>
      cases b with
      | nil => simp [ExplLE] at h1
      | cons y ys =>
          cases c with
          | nil => simp [ExplLE] at h2
          | cons z zs =>
              rcases h1 with hlt1 | ⟨hxy, hle1⟩
              · rcases h2 with hlt2 | ⟨hyz, _⟩
                · exact Or.inl (LayerLT_trans hlt1 hlt2)
                · rw [← hyz]
                  exact Or.inl hlt1
              · rcases h2 with hlt2 | ⟨hyz, hle2⟩
                · rw [hxy]
                  exact Or.inl hlt2
                · exact Or.inr ⟨by rw [hxy, hyz], ih hle1 hle2⟩

private theorem ExplLE_antisymm {a b : ExplProfile} (h1 : ExplLE a b)
    (h2 : ExplLE b a) : a = b := by
  induction a generalizing b with
  | nil =>
      cases b with
      | nil => rfl
      | cons y ys => simp [ExplLE] at h2
  | cons x xs ih =>
      cases b with
      | nil => simp [ExplLE] at h1
      | cons y ys =>
          rcases h1 with hlt1 | ⟨hxy, hle1⟩
          · rcases h2 with hlt2 | ⟨hyx, _⟩
            · exact absurd hlt2 (LayerLT_asymm hlt1)
            · have : LayerLE y x := by rw [hyx]; exact LayerLE_refl x
              exact absurd this hlt1.2
          · rcases h2 with hlt2 | ⟨hyx, hle2⟩
            · have : LayerLE x y := by rw [hxy]; exact LayerLE_refl y
              exact absurd this hlt2.2
            · rw [hxy, ih hle1 hle2]

private theorem ExplLE_iff_LT_or_eq {a b : ExplProfile} :
    ExplLE a b ↔ ExplLT a b ∨ a = b := by
  constructor
  · intro h
    by_cases hrev : ExplLE b a
    · exact Or.inr (ExplLE_antisymm h hrev)
    · exact Or.inl ⟨h, hrev⟩
  · rintro (h | rfl)
    · exact h.1
    · exact ExplLE_refl a

private theorem ExplLT_irrefl (a : ExplProfile) : ¬ ExplLT a a :=
  fun h => h.2 (ExplLE_refl a)

private theorem ExplLT_asymm {a b : ExplProfile} (h1 : ExplLT a b)
    (h2 : ExplLT b a) : False := h1.2 h2.1

private theorem ExplLT_trans {a b c : ExplProfile} (h1 : ExplLT a b)
    (h2 : ExplLT b c) : ExplLT a c := by
  refine ⟨ExplLE_trans h1.1 h2.1, ?_⟩
  intro h
  exact h2.2 (ExplLE_trans h h1.1)

private theorem ExplEq_LE {a b : ExplProfile} (h : ExplEq a b) : ExplLE a b := by
  unfold ExplEq at h
  rw [h]
  exact ExplLE_refl b

private theorem ExplEq_iff_LE_both {a b : ExplProfile} :
    ExplEq a b ↔ ExplLE a b ∧ ExplLE b a := by
  constructor
  · intro h
    exact ⟨ExplEq_LE h, ExplEq_LE h.symm⟩
  · intro h
    exact ExplLE_antisymm h.1 h.2

private theorem ExplEq_congr_left {a b c : ExplProfile} (h : ExplEq a b)
    (hle : ExplLE a c) : ExplLE b c := by
  unfold ExplEq at h
  subst h
  exact hle

private theorem ExplEq_congr_right {a b c : ExplProfile} (h : ExplEq a b)
    (hle : ExplLE c a) : ExplLE c b := by
  unfold ExplEq at h
  subst h
  exact hle

private theorem ExplEq_congr_LT_left {a b c : ExplProfile} (h : ExplEq a b)
    (hlt : ExplLT a c) : ExplLT b c := by
  unfold ExplEq at h
  subst h
  exact hlt

private theorem ExplEq_congr_LT_right {a b c : ExplProfile} (h : ExplEq a b)
    (hlt : ExplLT c a) : ExplLT c b := by
  unfold ExplEq at h
  subst h
  exact hlt

/-- Two explanations are incomparable when neither dominates-or-equals the
other. -/
private def ExplIncomparable (a b : ExplProfile) : Prop :=
  ¬ ExplLE a b ∧ ¬ ExplLE b a

private theorem ExplIncomparable_imp_not_eq {a b : ExplProfile}
    (h : ExplIncomparable a b) : ¬ ExplEq a b := by
  intro heq
  exact h.1 (ExplEq_LE heq)

/-! ## Maximal candidates and selection outcomes -/

/-- A candidate is maximal in a finite list when it is present and no candidate
of the list strictly dominates it.  This never inspects list position. -/
private def ExplMaximal (L : List ExplProfile) (e : ExplProfile) : Prop :=
  e ∈ L ∧ ∀ d ∈ L, ¬ ExplLT d e

/-- A candidate dominates-or-equals every candidate of the list. -/
private def ExplSelected (L : List ExplProfile) (e : ExplProfile) : Prop :=
  e ∈ L ∧ ∀ c ∈ L, ExplLE e c

/-- Acceptance: a candidate dominates-or-equals every candidate and is maximal.
No assumption that all candidates are equivalent is made. -/
private def ExplAccepted (L : List ExplProfile) (e : ExplProfile) : Prop :=
  ExplSelected L e ∧ ExplMaximal L e

/-- Ambiguity: two maximal, non-equivalent candidates are both retained. -/
private def ExplAmbiguous (L : List ExplProfile) (a b : ExplProfile) : Prop :=
  a ∈ L ∧ b ∈ L ∧ ExplMaximal L a ∧ ExplMaximal L b ∧ ¬ ExplEq a b

/-- No complete candidates at all. -/
private def ExplEmpty (L : List ExplProfile) : Prop := L = []

/-- Every pair of candidates in the list is equivalent.  Used only to state
corollaries; `ExplAccepted` never assumes it. -/
private def AllExplEquiv (L : List ExplProfile) : Prop :=
  ∀ a ∈ L, ∀ b ∈ L, ExplEq a b

private theorem ExplLT_not_Eq {a b : ExplProfile} (h : ExplLT a b) : ¬ ExplEq a b := by
  intro heq
  unfold ExplEq at heq
  apply h.2
  rw [heq]
  exact ExplLE_refl b

private theorem maximal_iff_no_better (L : List ExplProfile) (e : ExplProfile) :
    ExplMaximal L e ↔ e ∈ L ∧ ∀ d ∈ L, ExplLE d e → ExplEq d e := by
  constructor
  · rintro ⟨hmem, hmax⟩
    refine ⟨hmem, ?_⟩
    intro d hd hle
    rcases ExplLE_iff_LT_or_eq.mp hle with hlt | heq
    · exact absurd hlt (hmax d hd)
    · exact heq
  · rintro ⟨hmem, hno⟩
    refine ⟨hmem, ?_⟩
    intro d hd hlt
    exact ExplLT_not_Eq hlt (hno d hd hlt.1)

/-- Acceptance is equivalent to dominating-or-equalling every candidate while
no non-equivalent candidate dominates-or-equals it.  The assumption that all
candidates are equal is not used anywhere in this definition. -/
private theorem accepted_iff_selected_no_better (L : List ExplProfile) (e : ExplProfile) :
    ExplAccepted L e ↔
      (e ∈ L ∧ ∀ c ∈ L, ExplLE e c) ∧ (∀ d ∈ L, ExplLE d e → ExplEq d e) := by
  unfold ExplAccepted ExplSelected
  rw [maximal_iff_no_better]
  constructor
  · rintro ⟨hsel, _, hno⟩
    exact ⟨hsel, hno⟩
  · rintro ⟨hsel, hno⟩
    exact ⟨hsel, hsel.1, hno⟩

/-- Existential form: an accepted outcome exists exactly when some candidate
dominates-or-equals every candidate and no non-equivalent candidate
dominates-or-equals it. -/
private theorem accepted_exists_iff_selected_no_better (L : List ExplProfile) :
    (∃ e, ExplAccepted L e) ↔
      ∃ e, e ∈ L ∧ (∀ c ∈ L, ExplLE e c) ∧
        (∀ d ∈ L, ExplLE d e → ExplEq d e) := by
  constructor
  · rintro ⟨e, he⟩
    rcases (accepted_iff_selected_no_better L e).mp he with ⟨⟨hemem, hdom⟩, hno⟩
    exact ⟨e, hemem, hdom, hno⟩
  · rintro ⟨e, hemem, hdom, hno⟩
    exact ⟨e, (accepted_iff_selected_no_better L e).mpr ⟨⟨hemem, hdom⟩, hno⟩⟩

/-- Any two accepted candidates are equivalent: the accepted outcome is a
unique equivalence class. -/
private theorem accepted_unique {L : List ExplProfile} {a b : ExplProfile}
    (ha : ExplAccepted L a) (hb : ExplAccepted L b) : ExplEq a b :=
  ExplLE_antisymm (ha.1.2 b hb.1.1) (hb.1.2 a ha.1.1)

/-- Accepted and ambiguous outcomes cannot coexist. -/
private theorem accepted_disjoint_ambiguous {L : List ExplProfile} {e a b : ExplProfile}
    (he : ExplAccepted L e) (hab : ExplAmbiguous L a b) : False := by
  rcases hab with ⟨ha, hb, hmaxa, hmaxb, hne⟩
  have hea : ExplEq e a := by
    rcases ExplLE_iff_LT_or_eq.mp (he.1.2 a ha) with hlt | heq
    · exact absurd hlt (hmaxa.2 e he.1.1)
    · exact heq
  have heb : ExplEq e b := by
    rcases ExplLE_iff_LT_or_eq.mp (he.1.2 b hb) with hlt | heq
    · exact absurd hlt (hmaxb.2 e he.1.1)
    · exact heq
  unfold ExplEq at hea heb
  exact hne (hea.symm.trans heb)

/-- Incomparable candidates, when neither is strictly dominated, are both
retained as a witness of ambiguity. -/
private theorem incomparable_both_maximal_ambiguous {L : List ExplProfile}
    {a b : ExplProfile} (ha : a ∈ L) (hb : b ∈ L)
    (hmaxa : ExplMaximal L a) (hmaxb : ExplMaximal L b)
    (hinc : ExplIncomparable a b) : ExplAmbiguous L a b :=
  ⟨ha, hb, hmaxa, hmaxb, ExplIncomparable_imp_not_eq hinc⟩

/-- Every finite nonempty list of explanations has a maximal element.  The
proof uses only transitivity and irreflexivity of strict dominance; no list
position breaks ties, so mutually incomparable or equivalent candidates are all
retained. -/
private theorem finite_maximal_exists (L : List ExplProfile) (hne : L ≠ []) :
    ∃ e, ExplMaximal L e := by
  revert hne
  induction L with
  | nil => intro hne; exact absurd rfl hne
  | cons a rest ih =>
      intro _
      cases rest with
      | nil =>
          refine ⟨a, List.mem_cons.mpr (Or.inl rfl), ?_⟩
          intro d hd hlt
          rcases List.mem_cons.mp hd with hda | hd_nil
          · cases hda
            exact ExplLT_irrefl _ hlt
          · simp at hd_nil
      | cons b bs =>
          have hrest : b :: bs ≠ [] := by simp
          rcases ih hrest with ⟨m, hmem, hmax⟩
          by_cases hlt : ExplLT a m
          · refine ⟨a, List.mem_cons.mpr (Or.inl rfl), ?_⟩
            intro d hd hlt_da
            rcases List.mem_cons.mp hd with hda | hd_rest
            · cases hda
              exact ExplLT_irrefl _ hlt_da
            · exact hmax d hd_rest (ExplLT_trans hlt_da hlt)
          · refine ⟨m, List.mem_cons.mpr (Or.inr hmem), ?_⟩
            intro d hd hlt_dm
            rcases List.mem_cons.mp hd with hda | hd_rest
            · cases hda
              exact hlt hlt_dm
            · exact hmax d hd_rest hlt_dm

/-- Maximality is invariant under permutation of the candidate list. -/
private theorem maximal_perm_invariant {L L' : List ExplProfile} (h : L.Perm L')
    (e : ExplProfile) : ExplMaximal L e ↔ ExplMaximal L' e := by
  constructor
  · rintro ⟨hmem, hmax⟩
    refine ⟨h.mem_iff.mp hmem, ?_⟩
    intro d hd hlt
    exact hmax d (h.mem_iff.mpr hd) hlt
  · rintro ⟨hmem, hmax⟩
    refine ⟨h.mem_iff.mpr hmem, ?_⟩
    intro d hd hlt
    exact hmax d (h.mem_iff.mp hd) hlt

/-- If all candidates are equivalent, every candidate is maximal. -/
private theorem all_equiv_every_maximal {L : List ExplProfile}
    (h : AllExplEquiv L) : ∀ e ∈ L, ExplMaximal L e := by
  intro e he
  refine ⟨he, ?_⟩
  intro d hd hlt
  have hde : ExplEq d e := h d hd e he
  exact hlt.2 (ExplEq_LE hde.symm)

/-- If all candidates are equivalent, every candidate dominates-or-equals every
candidate. -/
private theorem all_equiv_dominates {L : List ExplProfile} (h : AllExplEquiv L) :
    ∀ a ∈ L, ∀ b ∈ L, ExplLE a b := by
  intro a ha b hb
  exact ExplEq_LE (h a ha b hb)

/-! ## Projection keys and outcomes -/

/-- Reserved item identity for trait obligations: an obligation
`target : Trait<args>` is a projection query with this item.  Declared
associated item identities are assumed distinct from it. -/
private abbrev obligationItem : NameId := 0

/-- Substituted projection identity: normalized receiver type, trait, associated
item, type arguments and constant arguments.  `constArgs` is part of the key
identity used for cycle detection; `ImplDecl` carries no separate trait constant
argument list, so header matching uses the instantiated target and trait type
arguments (constant values embedded in those types are matched there). -/
private structure ProjKey where
  recv : Ty
  traitId : DeclId
  item : NameId
  tyArgs : List Ty
  constArgs : List CTm

/-- Outcome of a projection query.  `ok ty` is a unique resolved output;
`noImpl`, `insufficient`, `ambiguous`, `cycle` and `exhausted` are the distinct
failure classifications required by the specification. -/
private inductive ProjOutcome where
  | ok (ty : Ty)
  | noImpl
  | insufficient
  | ambiguous
  | cycle
  | exhausted

/-- Partial substitution for implementation generics: type variables, local
constant variables and constant template parameters owned by a declaration. -/
private structure TSubst where
  tyVal : VarId → Option Ty
  ctmVarVal : CVarId → Option Nat
  ctmParamVal : DeclId → Nat → Option Nat

private def TSubst.empty : TSubst where
  tyVal := fun _ => none
  ctmVarVal := fun _ => none
  ctmParamVal := fun _ _ => none

private noncomputable def TSubst.bindTy (s : TSubst) (v : VarId) (t : Ty) :
    Option TSubst :=
  match s.tyVal v with
  | some t' => if t' = t then some s else none
  | none => some { s with tyVal := fun w => if w = v then some t else s.tyVal w }

private noncomputable def TSubst.bindCtmVar (s : TSubst) (c : CVarId) (n : Nat) :
    Option TSubst :=
  match s.ctmVarVal c with
  | some m => if m = n then some s else none
  | none => some { s with ctmVarVal := fun c' => if c' = c then some n else s.ctmVarVal c' }

private noncomputable def TSubst.bindCtmParam (s : TSubst) (d : DeclId) (i n : Nat) :
    Option TSubst :=
  match s.ctmParamVal d i with
  | some m => if m = n then some s else none
  | none => some { s with ctmParamVal :=
      fun d' i' => if d' = d ∧ i' = i then some n else s.ctmParamVal d' i' }

mutual
/-- Apply a substitution to a compile-time constant. -/
private def TSubst.applyCtm (s : TSubst) : CTm → CTm
  | .lit n => .lit n
  | .var c => match s.ctmVarVal c with | some n => .lit n | none => .var c
  | .param d i => match s.ctmParamVal d i with | some n => .lit n | none => .param d i

/-- Apply a substitution to a type.  Unbound placeholders stay in place so
conditions and unique outputs may still contain local variables. -/
private def TSubst.applyTy (s : TSubst) : Ty → Ty
  | .base p => .base p
  | .rigid d i => .rigid d i
  | .self => .self
  | .mvar v => match s.tyVal v with | some t => t | none => .mvar v
  | .array e l => .array (s.applyTy e) (s.applyCtm l)
  | .slice e => .slice (s.applyTy e)
  | .ptr e => .ptr (s.applyTy e)
  | .ref e => .ref (s.applyTy e)
  | .tuple es => .tuple (s.applyTys es)
  | .func ps r => .func (s.applyTys ps) (s.applyTy r)
  | .nominal d as cs => .nominal d (s.applyTys as) (s.applyCtms cs)
  | .traitObj d as bs => .traitObj d (s.applyTys as) (s.applyBindings bs)
  | .fnItem d => .fnItem d
  | .proj recv d item as => .proj (s.applyTy recv) d item (s.applyTys as)
  | .never => .never

private def TSubst.applyTys (s : TSubst) : List Ty → List Ty
  | [] => []
  | t :: ts => s.applyTy t :: s.applyTys ts

private def TSubst.applyCtms (s : TSubst) : List CTm → List CTm
  | [] => []
  | c :: cs => s.applyCtm c :: s.applyCtms cs

private def TSubst.applyBindings (s : TSubst) :
    List (NameId × Ty) → List (NameId × Ty)
  | [] => []
  | (n, t) :: rest => (n, s.applyTy t) :: s.applyBindings rest
end

private def TSubst.applyBound (s : TSubst) (b : TraitBound) : TraitBound :=
  { target := s.applyTy b.target, traitId := b.traitId, args := s.applyTys b.args,
    bindings := s.applyBindings b.bindings }

mutual
/-- Structural matching of an implementation header template against a query.
Type-generic positions of the implementation are `.mvar` placeholders and
constant parameters owned by the implementation are `.param impl.id idx`.
`.rigid` positions are outer rigid parameters and match strictly. -/
private noncomputable def TSubst.matchTy (owner : DeclId) (pat val : Ty) (s : TSubst) :
    Option TSubst :=
  match pat, val with
  | .mvar v, t => s.bindTy v t
  | .base p, .base q => if p = q then some s else none
  | .rigid d i, .rigid d' i' => if d = d' ∧ i = i' then some s else none
  | .self, .self => some s
  | .never, .never => some s
  | .fnItem d, .fnItem d' => if d = d' then some s else none
  | .slice a, .slice b => s.matchTy owner a b
  | .ptr a, .ptr b => s.matchTy owner a b
  | .ref a, .ref b => s.matchTy owner a b
  | .array a l, .array b m => s.matchTy owner a b >>= fun s' => s'.matchCtm owner l m
  | .tuple as, .tuple bs => s.matchTys owner as bs
  | .func ps r, .func qs t => s.matchTys owner ps qs >>= fun s' => s'.matchTy owner r t
  | .nominal d as cs, .nominal d' bs ds =>
      if d = d' then s.matchTys owner as bs >>= fun s' => s'.matchCtms owner cs ds
      else none
  | .traitObj d as bs, .traitObj d' as' bs' =>
      if d = d' then s.matchTys owner as as' >>= fun s' => s'.matchBindings owner bs bs'
      else none
  | .proj r d i as, .proj r' d' i' as' =>
      if d = d' ∧ i = i' then
        s.matchTy owner r r' >>= fun s' => s'.matchTys owner as as'
      else none
  | _, _ => none

private noncomputable def TSubst.matchTys (owner : DeclId) :
    List Ty → List Ty → TSubst → Option TSubst
  | [], [], s => some s
  | p :: ps, v :: vs, s => s.matchTy owner p v >>= fun s' => s'.matchTys owner ps vs
  | _, _, _ => none

private noncomputable def TSubst.matchCtm (owner : DeclId) (pat val : CTm) (s : TSubst) :
    Option TSubst :=
  match pat, val with
  | .lit n, .lit m => if n = m then some s else none
  | .var c, .lit m => s.bindCtmVar c m
  | .var c, .var c' => if c = c' then some s else none
  | .param d i, .lit m => if d = owner then s.bindCtmParam d i m else none
  | .param d i, .param d' i' => if d = d' ∧ i = i' then some s else none
  | _, _ => none

private noncomputable def TSubst.matchCtms (owner : DeclId) :
    List CTm → List CTm → TSubst → Option TSubst
  | [], [], s => some s
  | p :: ps, v :: vs, s => s.matchCtm owner p v >>= fun s' => s'.matchCtms owner ps vs
  | _, _, _ => none

private noncomputable def TSubst.matchBindings (owner : DeclId) :
    List (NameId × Ty) → List (NameId × Ty) → TSubst → Option TSubst
  | [], [], s => some s
  | (n, p) :: ps, (m, v) :: vs, s =>
      if n = m then s.matchTy owner p v >>= fun s' => s'.matchBindings owner ps vs
      else none
  | _, _, _ => none
end

private noncomputable def TSubst.matchHeader (impl : ImplDecl) (key : ProjKey) :
    Option TSubst :=
  TSubst.matchTy impl.id impl.target key.recv TSubst.empty >>= fun s =>
    s.matchTys impl.id impl.traitArgs key.tyArgs

private structure ProjCandidate where
  impl : ImplDecl
  subst : TSubst

private def assocContains (assoc : List (NameId × Ty)) (item : NameId) : Bool :=
  match assoc with
  | [] => false
  | (n, _) :: rest => if n = item then true else assocContains rest item

private def assocLookup (assoc : List (NameId × Ty)) (item : NameId) : Option Ty :=
  match assoc with
  | [] => none
  | (n, t) :: rest => if n = item then some t else assocLookup rest item

private def implProvides (impl : ImplDecl) (key : ProjKey) : Bool :=
  if key.item = obligationItem then true else assocContains impl.assoc key.item

/-- Instance candidates for a key: implementations whose trait, header target
and trait arguments match, and which provide the queried associated item (any
matching implementation suffices for an obligation query). -/
private noncomputable def candidates (env : Env) (key : ProjKey) : List ProjCandidate :=
  env.decls.filterMap (fun d =>
    match d with
    | .impl impl =>
        if env.visible impl.id = true then
          if impl.traitId = some key.traitId then
            if implProvides impl key then
              match TSubst.matchHeader impl key with
              | some s => some { impl := impl, subst := s }
              | none => none
            else none
          else none
        else none
    | _ => none)

/-- Projection key of a trait obligation.  Associated output bindings carried
by the bound are not part of this key; the caller checks them by strict
equality. -/
private def boundKey (b : TraitBound) : ProjKey :=
  { recv := b.target, traitId := b.traitId, item := obligationItem,
    tyArgs := b.args, constArgs := [] }

private def ProjCandidate.conditionKeys (cand : ProjCandidate) : List ProjKey :=
  (cand.impl.conditions.map (TSubst.applyBound cand.subst)).map boundKey

/-- Output of an implementation candidate.  Obligation queries have no output;
their `ok` value is the receiver.  Other outputs are the instantiated associated
item and may still contain local variables; binding them is outside this
relation. -/
private def ProjCandidate.output (cand : ProjCandidate) (key : ProjKey) : Ty :=
  if key.item = obligationItem then key.recv
  else
    match assocLookup cand.impl.assoc key.item with
    | some t => cand.subst.applyTy t
    | none => .never

private def ProjOutcome.isExhausted : ProjOutcome → Bool
  | .exhausted => true
  | _ => false

private def ProjOutcome.isAmbiguous : ProjOutcome → Bool
  | .ambiguous => true
  | _ => false

private def ProjOutcome.isCycle : ProjOutcome → Bool
  | .cycle => true
  | _ => false

private def ProjOutcome.isInsufficient : ProjOutcome → Bool
  | .insufficient => true
  | _ => false

private def ProjOutcome.isNoImpl : ProjOutcome → Bool
  | .noImpl => true
  | _ => false

private def okOutputs : List ProjOutcome → List Ty
  | [] => []
  | .ok t :: rest => t :: okOutputs rest
  | _ :: rest => okOutputs rest

/-- Conjunction of condition outcomes for one candidate.  Exhaustion dominates
because an unresolved branch may still change the conclusion; a non-ok result
otherwise fails the candidate. -/
private def combineConditions (outs : List ProjOutcome) (out : Ty) : ProjOutcome :=
  if outs.any ProjOutcome.isExhausted then .exhausted
  else if outs.any ProjOutcome.isAmbiguous then .ambiguous
  else if outs.any ProjOutcome.isCycle then .cycle
  else if outs.any ProjOutcome.isInsufficient then .insufficient
  else if outs.any ProjOutcome.isNoImpl then .noImpl
  else .ok out

/-- Combination of candidate outcomes.  An exhausted branch prevents claiming a
conclusion; two resolved outputs are ambiguous; a unique resolved output wins. -/
private def combineCandidates (outs : List ProjOutcome) : ProjOutcome :=
  if outs.any ProjOutcome.isExhausted then .exhausted
  else
    match okOutputs outs with
    | [] =>
        if outs.any ProjOutcome.isAmbiguous then .ambiguous
        else if outs.any ProjOutcome.isCycle then .cycle
        else if outs.any ProjOutcome.isInsufficient then .insufficient
        else .noImpl
    | [t] =>
        if outs.any ProjOutcome.isAmbiguous then .ambiguous
        else .ok t
    | _ => .ambiguous

/-- Status of one condition at fuel zero.  A condition can be decided locally
when its key is already on the chain, its receiver is non-ground, it has no
candidate, or every candidate is condition-free; otherwise it is undecided. -/
private inductive CondStatus where
  | ok (ty : Ty)
  | fatal (out : ProjOutcome)
  | pending

private def CondStatus.isFatal : CondStatus → Bool
  | .fatal _ => true
  | _ => false

private def CondStatus.isPending : CondStatus → Bool
  | .pending => true
  | _ => false

private noncomputable def resolveConditionAtZero (env : Env) (chain : List ProjKey)
    (ck : ProjKey) : CondStatus :=
  if ck ∈ chain then .fatal .cycle
  else if ck.recv.ground then
    let cands := candidates env ck
    if cands.isEmpty then .fatal .noImpl
    else if cands.any (fun c => decide (0 < c.conditionKeys.length)) then .pending
    else
      match combineCandidates (cands.map (fun c => ProjOutcome.ok (c.output ck))) with
      | .ok t => .ok t
      | o => .fatal o
  else .fatal .insufficient

/-- Status of one implementation candidate at fuel zero.  A determined failing
condition makes the candidate invalid regardless of any undecided sibling; if no
condition fails and none is undecided the candidate is resolved; otherwise it is
pending and may still change the conclusion. -/
private inductive CandZeroStatus where
  | resolved (out : ProjOutcome)
  | pending

private def CandZeroStatus.isPending : CandZeroStatus → Bool
  | .pending => true
  | _ => false

private noncomputable def candidateAtZero (env : Env) (parentChain : List ProjKey)
    (key : ProjKey) (cand : ProjCandidate) : CandZeroStatus :=
  let statuses := cand.conditionKeys.map (fun ck => resolveConditionAtZero env parentChain ck)
  if statuses.any CondStatus.isFatal then
    let fatals := statuses.filterMap (fun st =>
      match st with
      | .fatal o => some o
      | _ => none)
    .resolved (combineCandidates fatals)
  else if statuses.any CondStatus.isPending then .pending
  else .resolved (.ok (cand.output key))

/-- A condition branch is live at fuel zero when it is not already on the active
chain, has a ground receiver, and at least one matching implementation has
conditions.  Such a branch cannot be decided without further queries. -/
private def ConditionLive (env : Env) (chain : List ProjKey) (ck : ProjKey) : Prop :=
  ck ∉ chain ∧ ck.recv.ground ∧ ∃ c ∈ candidates env ck, 0 < c.conditionKeys.length

/-- All conditions of a candidate are live and there is at least one. -/
private def CandidateLive (env : Env) (parentChain : List ProjKey)
    (cand : ProjCandidate) : Prop :=
  cand.conditionKeys ≠ [] ∧ ∀ ck ∈ cand.conditionKeys, ConditionLive env parentChain ck

/-- Specification of projection resolution.  It has no search state: `fuel` is
the only resource bound and the active chain is an immutable list.  At fuel zero
conditions that can be decided without further queries are evaluated locally;
if any candidate is still undecided the whole query reports exhaustion. -/
private noncomputable def resolveProj (env : Env) : Nat → List ProjKey → ProjKey → ProjOutcome
  | 0, chain, key =>
      if key ∈ chain then .cycle
      else if key.recv.ground then
        let statuses := (candidates env key).map (fun c => candidateAtZero env (key :: chain) key c)
        if statuses.any CandZeroStatus.isPending then .exhausted
        else combineCandidates (statuses.filterMap (fun st =>
          match st with
          | .resolved o => some o
          | _ => none))
      else .insufficient
  | fuel + 1, chain, key =>
      if key ∈ chain then .cycle
      else if key.recv.ground then
        let cands := candidates env key
        combineCandidates (cands.map fun c =>
          let outs := c.conditionKeys.map (fun ck => resolveProj env fuel (key :: chain) ck)
          combineConditions outs (c.output key))
      else .insufficient

/-- `ResolveProj env fuel chain key out` relates resolution inputs to an
outcome.  It is the graph of `resolveProj`, hence deterministic. -/
private def ResolveProj (env : Env) (fuel : Nat) (chain : List ProjKey)
    (key : ProjKey) (out : ProjOutcome) : Prop :=
  resolveProj env fuel chain key = out

/-! ## Projection resolution facts -/

private theorem resolveProj_zero (env : Env) (chain : List ProjKey) (key : ProjKey) :
    resolveProj env 0 chain key =
      if key ∈ chain then .cycle
      else if key.recv.ground then
        let statuses := (candidates env key).map (fun c => candidateAtZero env (key :: chain) key c)
        if statuses.any CandZeroStatus.isPending then .exhausted
        else combineCandidates (statuses.filterMap (fun st =>
          match st with
          | .resolved o => some o
          | _ => none))
      else .insufficient := rfl

private theorem resolveProj_succ (env : Env) (fuel : Nat) (chain : List ProjKey)
    (key : ProjKey) :
    resolveProj env (fuel + 1) chain key =
      if key ∈ chain then .cycle
      else if key.recv.ground then
        let cands := candidates env key
        combineCandidates (cands.map fun c =>
          let outs := c.conditionKeys.map (fun ck => resolveProj env fuel (key :: chain) ck)
          combineConditions outs (c.output key))
      else .insufficient := rfl

/-- A repeated active-chain key always yields cycle, even at fuel zero. -/
private theorem ResolveProj_cycle (env : Env) (fuel : Nat) (chain : List ProjKey)
    (key : ProjKey) (h : key ∈ chain) : ResolveProj env fuel chain key .cycle := by
  unfold ResolveProj
  cases fuel with
  | zero =>
      rw [resolveProj_zero]
      simp [h]
  | succ f =>
      rw [resolveProj_succ]
      simp [h]

/-- If a key is on the active chain, the only outcome of resolving it is a
cycle: confirmed repetition is never reported as exhaustion. -/
private theorem ResolveProj_repeat_forces_cycle (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) (out : ProjOutcome) (h : key ∈ chain)
    (hout : ResolveProj env fuel chain key out) : out = .cycle := by
  unfold ResolveProj at hout
  rw [ResolveProj_cycle env fuel chain key h] at hout
  exact hout.symm

/-- A non-ground receiver is insufficient evidence: resolution never guesses a
receiver from the output. -/
private theorem ResolveProj_insufficient (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) (hnotin : key ∉ chain)
    (hng : ¬ key.recv.ground) :
    ResolveProj env fuel chain key .insufficient := by
  unfold ResolveProj
  cases fuel with
  | zero =>
      rw [resolveProj_zero]
      simp [hnotin, hng]
  | succ f =>
      rw [resolveProj_succ]
      simp [hnotin, hng]

/-- Resolution is deterministic: fixed environment, fuel, chain and key have
at most one outcome. -/
private theorem ResolveProj_deterministic (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) {a b : ProjOutcome}
    (ha : ResolveProj env fuel chain key a) (hb : ResolveProj env fuel chain key b) :
    a = b := by
  unfold ResolveProj at ha hb
  rw [ha] at hb
  exact hb

/-- A cycle and exhaustion are mutually exclusive outcomes for the same
resolution input. -/
private theorem ResolveProj_cycle_not_exhausted (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey)
    (hcycle : ResolveProj env fuel chain key .cycle)
    (hexh : ResolveProj env fuel chain key .exhausted) : False := by
  have h := ResolveProj_deterministic env fuel chain key hcycle hexh
  cases h

/-- With no matching candidate and a ground, non-repeated key, resolution reports
`noImpl` (not exhaustion or ambiguity). -/
private theorem ResolveProj_noImpl_of_no_candidates (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) (hnotin : key ∉ chain)
    (hground : key.recv.ground) (hnone : candidates env key = []) :
    ResolveProj env fuel chain key .noImpl := by
  unfold ResolveProj
  cases fuel with
  | zero =>
      rw [resolveProj_zero]
      simp [hnotin, hground, hnone, combineCandidates, okOutputs]
  | succ f =>
      rw [resolveProj_succ]
      simp [hnotin, hground, hnone, combineCandidates, okOutputs]

/-- A live condition is undecided at fuel zero. -/
private theorem conditionAtZero_pending_of_live {env : Env} {chain : List ProjKey}
    {ck : ProjKey} (h : ConditionLive env chain ck) :
    resolveConditionAtZero env chain ck = .pending := by
  rcases h with ⟨hnotin, hground, c, hc, hlen⟩
  have hne : candidates env ck ≠ [] := by
    intro hnil
    rw [hnil] at hc
    exact List.not_mem_nil hc
  have hnotEmpty : (candidates env ck).isEmpty = false := List.isEmpty_eq_false_iff.mpr hne
  have hany : (candidates env ck).any (fun c => decide (0 < c.conditionKeys.length)) = true := by
    rw [List.any_eq_true]
    exact ⟨c, hc, decide_eq_true_iff.mpr hlen⟩
  unfold resolveConditionAtZero
  simp [hnotin, hground, hnotEmpty, hany]

/-- A candidate all of whose conditions are live is pending at fuel zero. -/
private theorem candidateAtZero_pending_of_live {env : Env} {parentChain : List ProjKey}
    {key : ProjKey} {cand : ProjCandidate}
    (h : CandidateLive env parentChain cand) :
    candidateAtZero env parentChain key cand = .pending := by
  rcases h with ⟨hne, hlive⟩
  have hpend : ∀ ck ∈ cand.conditionKeys,
      resolveConditionAtZero env parentChain ck = .pending :=
    fun ck hc => conditionAtZero_pending_of_live (hlive ck hc)
  have hnotFatal : (cand.conditionKeys.map
      (fun ck => resolveConditionAtZero env parentChain ck)).any CondStatus.isFatal = false := by
    rw [List.any_eq_false]
    intro st hst
    rw [List.mem_map] at hst
    rcases hst with ⟨ck, hc, rfl⟩
    simp [CondStatus.isFatal, hpend ck hc]
  have hPending : (cand.conditionKeys.map
      (fun ck => resolveConditionAtZero env parentChain ck)).any CondStatus.isPending = true := by
    rw [List.any_eq_true]
    rcases List.exists_mem_of_ne_nil cand.conditionKeys hne with ⟨ck, hc⟩
    exact ⟨resolveConditionAtZero env parentChain ck,
      List.mem_map.mpr ⟨ck, hc, rfl⟩,
      by simp [CondStatus.isPending, hpend ck hc]⟩
  unfold candidateAtZero
  simp [hnotFatal, hPending]

/-- At fuel zero, a candidate that is pending after local condition evaluation
prevents a definitive conclusion: resolution reports exhaustion. -/
private theorem ResolveProj_exhausted_of_pending_candidate (env : Env)
    (chain : List ProjKey) (key : ProjKey) (hnotin : key ∉ chain)
    (hground : key.recv.ground)
    (hlive : ∃ c ∈ candidates env key,
      candidateAtZero env (key :: chain) key c = .pending) :
    ResolveProj env 0 chain key .exhausted := by
  unfold ResolveProj
  rw [resolveProj_zero]
  rcases hlive with ⟨c, hc, hcpend⟩
  have hany : ((candidates env key).map
      (fun c => candidateAtZero env (key :: chain) key c)).any
      CandZeroStatus.isPending = true := by
    rw [List.any_eq_true]
    exact ⟨candidateAtZero env (key :: chain) key c,
      List.mem_map.mpr ⟨c, hc, rfl⟩,
      by simp [CandZeroStatus.isPending, hcpend]⟩
  simp [hnotin, hground, hany]

/-- At fuel zero, a growing chain (the queried key is not already active) with
a live candidate condition branch is resource exhaustion.  No search termination
or layer count is asserted; fuel is external. -/
private theorem growing_chain_exhausted (env : Env) (chain : List ProjKey)
    (key : ProjKey) (hnotin : key ∉ chain) (hground : key.recv.ground)
    (hlive : ∃ c ∈ candidates env key, CandidateLive env (key :: chain) c) :
    ResolveProj env 0 chain key .exhausted := by
  rcases hlive with ⟨c, hc, hlivec⟩
  exact ResolveProj_exhausted_of_pending_candidate env chain key hnotin hground
    ⟨c, hc, candidateAtZero_pending_of_live (key := key) hlivec⟩

/-- When the only candidate has no conditions, its output is already determined
without further queries, at any fuel (in particular at fuel zero). -/
private theorem resolveProj_determined_unique_ok (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) (cand : ProjCandidate)
    (hnotin : key ∉ chain) (hground : key.recv.ground)
    (hunique : candidates env key = [cand]) (hnoCond : cand.conditionKeys = []) :
    ResolveProj env fuel chain key (.ok (cand.output key)) := by
  unfold ResolveProj
  cases fuel with
  | zero =>
      rw [resolveProj_zero]
      simp [hnotin, hground, hunique, hnoCond, candidateAtZero, CondStatus.isFatal,
        CondStatus.isPending, CandZeroStatus.isPending, combineCandidates, okOutputs,
        ProjOutcome.isExhausted, ProjOutcome.isAmbiguous]
  | succ f =>
      rw [resolveProj_succ]
      simp [hnotin, hground, hunique, hnoCond, combineConditions, combineCandidates,
        okOutputs, ProjOutcome.isExhausted, ProjOutcome.isAmbiguous]

/-- When two condition-free candidates remain, resolution reports ambiguity at
any fuel (in particular at fuel zero): two distinct implementations are two
complete explanations. -/
private theorem resolveProj_determined_ambiguous (env : Env) (fuel : Nat)
    (chain : List ProjKey) (key : ProjKey) (c1 c2 : ProjCandidate)
    (hnotin : key ∉ chain) (hground : key.recv.ground)
    (hcands : candidates env key = [c1, c2])
    (h1 : c1.conditionKeys = []) (h2 : c2.conditionKeys = []) :
    ResolveProj env fuel chain key .ambiguous := by
  unfold ResolveProj
  cases fuel with
  | zero =>
      rw [resolveProj_zero]
      simp [hnotin, hground, hcands, h1, h2, candidateAtZero, CondStatus.isFatal,
        CondStatus.isPending, CandZeroStatus.isPending, combineCandidates, okOutputs,
        ProjOutcome.isExhausted]
  | succ f =>
      rw [resolveProj_succ]
      simp [hnotin, hground, hcands, h1, h2, combineConditions, combineCandidates,
        okOutputs, ProjOutcome.isExhausted]

/-- Conjunction of condition resolutions for one sibling group: every condition
key is resolved from the same parent chain, and each completed branch must be
`ok`. -/
private def ConditionsResolve (env : Env) (fuel : Nat) (parentChain : List ProjKey)
    (condKeys : List ProjKey) : Prop :=
  ∀ ck ∈ condKeys, ∃ t, ResolveProj env fuel parentChain ck (.ok t)

/-- Every condition of a resolved sibling group is off the shared parent chain
and resolves to `ok` from that same chain. -/
private theorem conditions_resolve_shared_chain {env : Env} {fuel : Nat}
    {parentChain : List ProjKey} {condKeys : List ProjKey} {ck : ProjKey}
    (h : ConditionsResolve env fuel parentChain condKeys) (hc : ck ∈ condKeys) :
    ck ∉ parentChain ∧ ∃ t, ResolveProj env fuel parentChain ck (.ok t) := by
  refine ⟨?_, h ck hc⟩
  intro hmem
  rcases h ck hc with ⟨t, ht⟩
  have hcy := ResolveProj_cycle env fuel parentChain ck hmem
  have heq := ResolveProj_deterministic env fuel parentChain ck hcy ht
  cases heq

/-- Sibling conditions of one implementation start from the same parent chain:
a query completed as `ok` in one sibling branch resolves to the same `ok` (never
cycle) in another sibling branch, because the completed result is not added to
the shared chain. -/
private theorem sibling_completed_not_cycle {env : Env} {fuel : Nat}
    {parentChain : List ProjKey} {ck : ProjKey} {t : Ty} {out : ProjOutcome}
    (hfirst : ResolveProj env fuel parentChain ck (.ok t))
    (hsecond : ResolveProj env fuel parentChain ck out) :
    out = .ok t ∧ out ≠ .cycle := by
  have h := ResolveProj_deterministic env fuel parentChain ck hfirst hsecond
  exact ⟨h.symm, by rw [h.symm]; intro hc; cases hc⟩

/-- All conditions of one implementation candidate use the parent chain extended
by the parent key only; completed sibling results are not present on it. -/
private theorem sibling_conditions_parent_chain (env : Env) (fuel : Nat)
    (parentKey : ProjKey) (chain : List ProjKey) (cand : ProjCandidate)
    (h : ConditionsResolve env fuel (parentKey :: chain) cand.conditionKeys) :
    ∀ ck ∈ cand.conditionKeys, ck ∉ parentKey :: chain ∧
      ∃ t, ResolveProj env fuel (parentKey :: chain) ck (.ok t) :=
  fun _ hc => conditions_resolve_shared_chain h hc

end YianTypeSystem
