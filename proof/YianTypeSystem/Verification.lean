module

import all YianTypeSystem.Core
import all YianTypeSystem.Targets
import all YianTypeSystem.Typing
import all YianTypeSystem.Resolution
import all YianTypeSystem.Properties

/-!
# Integrated properties

This module connects the declarative typing judgments (`CompleteAct`) to the
finite priority/dominance theory in `Properties` and the resolution facts in
`Resolution`.  It states the four target properties:
R001 determinism of accepted results, R002 consistency of the full action tree,
R003 authorization of conversions by allowed receiving positions, and R004
exclusivity/coverage of acceptance, ambiguity, rejection and resolution
outcomes.
-/

namespace YianTypeSystem

/-! ## Accepted explanations and determinism (R001, R002) -/

/-- Accepted candidate for the typing semantics: a complete explanation whose
action tree dominates or equals every complete explanation of the input. -/
private def AcceptedInput (sem : Sem) (input : Input) (a : ActNode) : Prop :=
  Accepted (CompleteAct sem input) a

private def AmbiguousInput (sem : Sem) (input : Input) : Prop :=
  Ambiguous (CompleteAct sem input)

private def EmptyInput (sem : Sem) (input : Input) : Prop :=
  Empty (CompleteAct sem input)

/-- R001/R002 (joint): any two accepted explanations for the same original
input have the same complete observable action tree, and therefore the same
result type, declaration, implementation, generic arguments, numeric typings,
conversion positions/effects, ordered checks, and branch/cleanup structure. -/
private theorem accepted_action_tree_unique {sem : Sem} {input : Input}
    {a b : ActNode} (ha : AcceptedInput sem input a)
    (hb : AcceptedInput sem input b) : a = b :=
  (actEq_iff_eq).mp (accepted_unique_act ha hb)

private theorem accepted_fields_equal {sem : Sem} {input : Input}
    {a b : ActNode} (ha : AcceptedInput sem input a)
    (hb : AcceptedInput sem input b) :
    (actRoot a).resultTy = (actRoot b).resultTy ∧
      (actRoot a).decl = (actRoot b).decl ∧
      (actRoot a).impl = (actRoot b).impl ∧
      (actRoot a).typeArgs = (actRoot b).typeArgs ∧
      (actRoot a).constArgs = (actRoot b).constArgs ∧
      (actRoot a).numericTy = (actRoot b).numericTy ∧
      (actRoot a).conv = (actRoot b).conv ∧
      (actRoot a).nodeChecks = (actRoot b).nodeChecks ∧
      actChildren a = actChildren b ∧ actCleanups a = actCleanups b := by
  have h := accepted_action_tree_unique ha hb
  subst h
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

private theorem accepted_conv_positions_equal {sem : Sem} {input : Input}
    {a b : ActNode} (ha : AcceptedInput sem input a)
    (hb : AcceptedInput sem input b) :
    (actRoot a).conv = (actRoot b).conv :=
  (accepted_fields_equal ha hb).2.2.2.2.2.2.1

private theorem accepted_checks_equal {sem : Sem} {input : Input}
    {a b : ActNode} (ha : AcceptedInput sem input a)
    (hb : AcceptedInput sem input b) :
    (actRoot a).nodeChecks = (actRoot b).nodeChecks :=
  (accepted_fields_equal ha hb).2.2.2.2.2.2.2.1

/-! ## Exclusivity, ambiguity, coverage (R004) -/

private theorem accepted_not_ambiguous_input {sem : Sem} {input : Input}
    {a : ActNode} (ha : AcceptedInput sem input a) :
    ¬ AmbiguousInput sem input :=
  accepted_not_ambiguous ha

private theorem ambiguous_no_accepted_input {sem : Sem} {input : Input}
    (hamb : AmbiguousInput sem input) : ¬ ∃ a, AcceptedInput sem input a :=
  no_accepted_of_ambiguous hamb

private theorem accepted_not_empty_input {sem : Sem} {input : Input}
    {a : ActNode} (ha : AcceptedInput sem input a) : ¬ EmptyInput sem input :=
  accepted_not_empty ha

private theorem empty_no_accepted_input {sem : Sem} {input : Input}
    (hemp : EmptyInput sem input) : ¬ ∃ a, AcceptedInput sem input a :=
  empty_no_accepted hemp

/-- Finite complete candidate sets have exactly one of the two decisive
outcomes: an accepted candidate, or ambiguity with no accepted candidate. -/
private theorem finite_input_dichotomy {sem : Sem} {input : Input}
    {cands : List ActNode}
    (hcomplete : ∀ a, CompleteAct sem input a ↔ a ∈ cands)
    (hne : cands ≠ []) :
    (∃ a, AcceptedInput sem input a) ∨
      (AmbiguousInput sem input ∧ ¬ ∃ a, AcceptedInput sem input a) :=
  finite_selection_dichotomy hcomplete hne

private theorem accepted_implies_maximal_input {sem : Sem} {input : Input}
    {a : ActNode} (ha : AcceptedInput sem input a) :
    Maximal (CompleteAct sem input) a :=
  accepted_maximal ha

/-! ## Conversion authorization (R003) -/

/-- A real receiving root: annotation, assignment, return type, field, formal
parameter, explicit generic argument, or syntax requirement.  Shape, return
matching and projection wrap a parent path.  The equality wrapper can only
reach a real root; a bare-equality target additionally carries `Auth.strict`,
which `DeliverValue` never converts. -/
private def Origin.RootReal : Origin → Prop
  | .annotation _ => True
  | .assignment _ => True
  | .returnType _ _ => True
  | .fieldDecl _ _ => True
  | .param _ _ _ => True
  | .explicitArg _ _ _ => True
  | .syntaxReq _ _ => True
  | .shape parent _ _ _ => parent.RootReal
  | .returnMatch parent => parent.RootReal
  | .equality parent => parent.RootReal
  | .projected parent _ => parent.RootReal

private theorem origin_rootReal (o : Origin) : o.RootReal := by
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

/-- A conversion is selected only at an `allowed` receiving target, never at a
strict equality target. -/
private theorem deliverValue_conversion_allowed {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) :
    tgt.auth = .allowed := by
  cases h with
  | row _ hauth _ _ => exact hauth
  | deref _ hauth _ _ _ _ => exact hauth

/-- A conversion at a strict target is impossible, in particular at a bare
equality position. -/
private theorem strict_target_no_conversion {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} {delivered : Ty} {eqs : List Eqn}
    {evs : List (VarId × Auth)} {ci : ConvInfo}
    (hstrict : tgt.auth = .strict)
    (h : DeliverValue ctx E source tgt delivered eqs evs (some ci)) : False := by
  have ha := deliverValue_conversion_allowed h
  rw [hstrict] at ha
  cases ha

/-- Never produces a conversion: `!` satisfies any result position without a
conversion or value evidence. -/
private theorem never_delivery_no_conversion {ctx : ConvCtx} {E : Eval}
    {tgt : ATy} {delivered : Ty} {eqs : List Eqn} {evs : List (VarId × Auth)}
    {ci : ConvInfo}
    (h : DeliverValue ctx E .never tgt delivered eqs evs (some ci)) : False := by
  cases h with
  | row hne _ _ _ => exact hne rfl
  | deref hne _ _ _ _ _ => exact hne rfl

/-- Every conversion records the target's origin path, whose root is a real
receiving position. -/
private theorem conversion_origin_rooted {c : Conversion} :
    c.origin.RootReal :=
  origin_rootReal c.origin

/-- The conversion checks required by the table: array pointer views require
range and validity in fat mode (none in raw mode), array reference views add no
check, decay adds none, reference formation carries the span check, trait
objects carry visibility/object-safety/uniqueness checks, and function pointers
carry the signature check; none of these rows has an ordinary-pointer static
length except array views. -/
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

/-! ## Resolution and method priority facts (D004) -/

/-- A repeated substituted projection on the current active chain always
yields a cycle. -/
private theorem projection_repeat_is_cycle {env : Env} {fuel : Nat}
    {chain : List ProjKey} {key : ProjKey} {out : ProjOutcome}
    (hin : key ∈ chain) (hout : ResolveProj env fuel chain key out) :
    out = .cycle :=
  ResolveProj_repeat_forces_cycle env fuel chain key out hin hout

private theorem projection_outcome_deterministic {env : Env} {fuel : Nat}
    {chain : List ProjKey} {key : ProjKey} {a b : ProjOutcome}
    (ha : ResolveProj env fuel chain key a)
    (hb : ResolveProj env fuel chain key b) : a = b :=
  ResolveProj_deterministic env fuel chain key ha hb

private theorem projection_cycle_not_exhaustion {env : Env} {fuel : Nat}
    {chain : List ProjKey} {key : ProjKey}
    (hc : ResolveProj env fuel chain key .cycle)
    (he : ResolveProj env fuel chain key .exhausted) : False :=
  ResolveProj_cycle_not_exhausted env fuel chain key hc he

/-- The same projection completed in a sibling branch is not a cycle and is
reusable when it is queried again from the same parent chain. -/
private theorem sibling_query_not_cycle {env : Env} {fuel : Nat}
    {parentChain : List ProjKey} {query : ProjKey} {ty : Ty} {out : ProjOutcome}
    (hfirst : ResolveProj env fuel parentChain query (.ok ty))
    (hsecond : ResolveProj env fuel parentChain query out) :
    out = .ok ty ∧ out ≠ .cycle :=
  sibling_completed_not_cycle hfirst hsecond

/-- A growing chain of distinct projections reaching the external limit while
a candidate branch can still change the conclusion is resource exhaustion. -/
private theorem growing_projection_chain_exhausted {env : Env}
    {chain : List ProjKey} {key : ProjKey} (hnotin : ¬ key ∈ chain)
    (hground : key.recv.ground)
    (hlive : ∃ c, c ∈ candidates env key ∧ CandidateLive env (key :: chain) c) :
    ResolveProj env 0 chain key .exhausted :=
  growing_chain_exhausted env chain key hnotin hground hlive

/-- Method priority order: ordinary argument matching dominates the fallback
argument-context-dereference round; nearer receiver positions dominate farther
ones; inherent methods dominate trait methods at the same position. -/
private theorem method_priority_order (dOrd cOrd dFall cFall dNear dFar round
    category : Nat) (hd : dNear < dFar) :
    (methodPriority 0 dOrd cOrd).LT (methodPriority 1 dFall cFall) ∧
      (methodPriority round dNear category).LT
        (methodPriority round dFar category) ∧
      (methodPriority round category 0).LT (methodPriority round category 1) :=
  ⟨ordinary_round_dominates_fallback dOrd cOrd dFall cFall,
    nearer_receiver_dominates hd, inherent_dominates_trait⟩

/-! ## Two-candidate acceptance and ambiguity bridges -/

/-- General two-candidate acceptance: if every complete candidate is one of
`a` or `b`, `a` is complete, and `a` dominates-or-equals `b`, then `a` is the
accepted explanation. -/
private theorem accepted_of_only_candidates {Complete : ActNode → Prop}
    {a b : ActNode} (ha : Complete a)
    (honly : ∀ x, Complete x → x = a ∨ x = b)
    (hdom : actLE a b) : Accepted Complete a := by
  refine ⟨ha, ?_⟩
  intro x hx
  rcases honly x hx with hxa | hxb
  · rw [hxa]; exact Or.inr (actEq_refl a)
  · rw [hxb]; exact domOrEq_iff_actLE.mpr hdom

/-- If `a` is the only complete candidate it is accepted. -/
private theorem accepted_of_unique_candidate {Complete : ActNode → Prop}
    {a : ActNode} (ha : Complete a)
    (honly : ∀ x, Complete x → x = a) : Accepted Complete a := by
  refine ⟨ha, ?_⟩
  intro x hx
  rw [honly x hx]
  exact Or.inr (actEq_refl a)

/-- Two complete candidates with incomparable action trees and no other
complete candidate yield ambiguity and no accepted explanation.  In
particular, same priority but different declarations/implementations are
incomparable; declaration order is never used to break the tie. -/
private theorem ambiguous_of_two_incomparable {Complete : ActNode → Prop}
    {a b : ActNode} (ha : Complete a) (hb : Complete b)
    (honly : ∀ x, Complete x → x = a ∨ x = b)
    (hne : ¬ actEq a b) (hinc : ¬ actLE a b ∧ ¬ actLE b a) :
    Ambiguous Complete ∧ ¬ ∃ x, Accepted Complete x := by
  have hmaxa : Maximal Complete a := by
    refine ⟨ha, ?_⟩
    intro x hx hlt
    rcases honly x hx with hxa | hxb
    · rw [hxa] at hlt; exact actLT_irrefl a hlt
    · rw [hxb] at hlt; exact hinc.2 hlt.1
  have hmaxb : Maximal Complete b := by
    refine ⟨hb, ?_⟩
    intro x hx hlt
    rcases honly x hx with hxa | hxb
    · rw [hxa] at hlt; exact hinc.1 hlt.1
    · rw [hxb] at hlt; exact actLT_irrefl b hlt
  have hamb : Ambiguous Complete := ⟨a, b, hmaxa, hmaxb, hne⟩
  exact ⟨hamb, no_accepted_of_ambiguous hamb⟩

private theorem acceptedInput_of_only_candidates {sem : Sem} {input : Input}
    {a b : ActNode} (ha : CompleteAct sem input a)
    (honly : ∀ x, CompleteAct sem input x → x = a ∨ x = b)
    (hdom : actLE a b) : AcceptedInput sem input a :=
  accepted_of_only_candidates ha honly hdom

private theorem acceptedInput_of_unique_candidate {sem : Sem} {input : Input}
    {a : ActNode} (ha : CompleteAct sem input a)
    (honly : ∀ x, CompleteAct sem input x → x = a) : AcceptedInput sem input a :=
  accepted_of_unique_candidate ha honly

/-- D004 near-method selection: if the near method's action tree dominates the
far method's (for example because its receiver distance is strictly smaller
and both are complete), and no other complete candidate exists, the near
method is accepted. -/
private theorem D004_near_method_accepted {sem : Sem} {input : Input}
    {near far : ActNode} (hnear : CompleteAct sem input near)
    (honly : ∀ x, CompleteAct sem input x → x = near ∨ x = far)
    (hroot : rootLT near far) : AcceptedInput sem input near :=
  acceptedInput_of_only_candidates hnear honly (actLE_of_rootLT hroot)

/-- D004 far-method selection: if the near method is incomplete (its result
cannot be delivered to the call target), the far method is complete, and every
complete candidate is either the far or the near method, the far method is
accepted. -/
private theorem D004_far_method_accepted {sem : Sem} {input : Input}
    {near far : ActNode} (hfar : CompleteAct sem input far)
    (honly : ∀ x, CompleteAct sem input x → x = far ∨ x = near)
    (hnear : ¬ CompleteAct sem input near) : AcceptedInput sem input far := by
  refine acceptedInput_of_unique_candidate hfar ?_
  intro x hx
  rcases honly x hx with hxf | hxn
  · exact hxf
  · exact False.elim (hnear (hxn ▸ hx))

/-- D004 same-level tie: two complete candidates at the same priority with
different declarations/implementations (or incomparable shape ranks) are
ambiguous; there is no accepted explanation and no list-order tie-breaking. -/
private theorem D004_same_level_ambiguous {sem : Sem} {input : Input}
    {a b : ActNode} (ha : CompleteAct sem input a)
    (hb : CompleteAct sem input b)
    (honly : ∀ x, CompleteAct sem input x → x = a ∨ x = b)
    (hne : ¬ actEq a b) (hinc : ¬ actLE a b ∧ ¬ actLE b a) :
    AmbiguousInput sem input ∧ ¬ ∃ x, AcceptedInput sem input x :=
  ambiguous_of_two_incomparable ha hb honly hne hinc

/-- Aggregate of the final results checked by the root entry. -/
private theorem all_final_properties :
    (∀ {sem : Sem} {input : Input} {a b : ActNode},
      AcceptedInput sem input a → AcceptedInput sem input b → a = b) ∧
    (∀ {sem : Sem} {input : Input} {a : ActNode},
      AcceptedInput sem input a → ¬ AmbiguousInput sem input) ∧
    (∀ {c : Conversion}, c.origin.RootReal) ∧
    (∀ {sem : Sem} {input : Input} {a : ActNode},
      AcceptedInput sem input a → Maximal (CompleteAct sem input) a) ∧
    (∀ {sem : Sem} {input : Input} {cands : List ActNode},
      (∀ a, CompleteAct sem input a ↔ a ∈ cands) → cands ≠ [] →
      (∃ a, AcceptedInput sem input a) ∨
        (AmbiguousInput sem input ∧ ¬ ∃ a, AcceptedInput sem input a)) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · intro sem input a b ha hb
    exact accepted_action_tree_unique ha hb
  · intro sem input a ha
    exact accepted_not_ambiguous_input ha
  · intro c
    exact conversion_origin_rooted
  · intro sem input a ha
    exact accepted_implies_maximal_input ha
  · intro sem input cands hcomplete hne
    exact finite_input_dichotomy hcomplete hne

end YianTypeSystem
