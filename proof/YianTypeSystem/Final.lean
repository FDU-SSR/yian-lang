module

import all YianTypeSystem.Core
import all YianTypeSystem.Targets
import all YianTypeSystem.Typing
import all YianTypeSystem.Resolution
import all YianTypeSystem.Properties
import all YianTypeSystem.ConversionFacts
import all YianTypeSystem.AuthorizationFacts
import all YianTypeSystem.AuthorizationTree
import all YianTypeSystem.Candidates
import all YianTypeSystem.Verification

/-!
# Final acceptance aggregate

Collects the four target properties, the unconditional delivery uniqueness
result, local method-candidate feasibility, query-evidence preservation and the
explicit projection/method failure classifications into one checked summary.
-/

namespace YianTypeSystem

/-- R001/R002: accepted explanations of the same input have one observable
action tree and all observable fields agree. -/
private theorem final_R001_R002 :
    (∀ {sem : Sem} {input : Input} {a b : ActNode},
      AcceptedInput sem input a → AcceptedInput sem input b → a = b) ∧
    (∀ {sem : Sem} {input : Input} {a b : ActNode},
      AcceptedInput sem input a → AcceptedInput sem input b →
        (actRoot a).resultTy = (actRoot b).resultTy ∧
        (actRoot a).decl = (actRoot b).decl ∧
        (actRoot a).impl = (actRoot b).impl ∧
        (actRoot a).typeArgs = (actRoot b).typeArgs ∧
        (actRoot a).constArgs = (actRoot b).constArgs ∧
        (actRoot a).numericTy = (actRoot b).numericTy ∧
        (actRoot a).conv = (actRoot b).conv ∧
        (actRoot a).nodeChecks = (actRoot b).nodeChecks ∧
        actChildren a = actChildren b ∧ actCleanups a = actCleanups b) :=
  ⟨fun ha hb => accepted_action_tree_unique ha hb,
    fun ha hb => accepted_fields_equal ha hb⟩

/-- R003: every conversion in any action tree is target-authorized, rooted at a
real receiving position, and check/length-disciplined; strict authority cannot
carry a conversion; delivery is unambiguous without extra side conditions. -/
private theorem final_R003 :
    (∀ (a : ActNode) (c : Conversion), InActionTree a c →
      c.auth = .allowed ∧ c.origin.RootReal ∧
        ConvChecks c.kind c.checks c.staticLength) ∧
    (∀ (c : Conversion), c.origin.Rooted) ∧
    (∀ (c : Conversion), c.auth = .strict → False) ∧
    (∀ {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy}
      {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
      {c1 c2 : Option ConvInfo},
      DeliverValue ctx E source tgt d1 e1 v1 c1 →
      DeliverValue ctx E source tgt d2 e2 v2 c2 →
        d1 = d2 ∧ e1 = e2 ∧ v1 = v2 ∧ c1 = c2) :=
  ⟨R003_conversion_tree.1, R003_conversion_tree.2.1,
    R003_conversion_tree.2.2, fun h1 h2 => deliverValue_unique h1 h2⟩

/-- R004: acceptance, ambiguity and emptiness are exclusive where stated, and a
finite enumerated candidate set is either accepted or ambiguous. -/
private theorem final_R004 :
    (∀ {sem : Sem} {input : Input} {a : ActNode},
      AcceptedInput sem input a → ¬ AmbiguousInput sem input) ∧
    (∀ {sem : Sem} {input : Input} {a : ActNode},
      AcceptedInput sem input a → ¬ EmptyInput sem input) ∧
    (∀ {sem : Sem} {input : Input},
      AmbiguousInput sem input → ¬ ∃ b, AcceptedInput sem input b) ∧
    (∀ {sem : Sem} {input : Input},
      EmptyInput sem input → ¬ ∃ b, AcceptedInput sem input b) ∧
    (∀ {sem : Sem} {input : Input} {cands : List ActNode},
      (∀ a, CompleteAct sem input a ↔ a ∈ cands) → cands ≠ [] →
      (∃ a, AcceptedInput sem input a) ∨
        (AmbiguousInput sem input ∧ ¬ ∃ a, AcceptedInput sem input a)) :=
  ⟨fun ha => accepted_not_ambiguous_input ha,
    fun ha => accepted_not_empty_input ha,
    fun h => ambiguous_no_accepted_input h,
    fun h => empty_no_accepted_input h,
    fun hcomplete hne => finite_input_dichotomy hcomplete hne⟩

/-- Local method-candidate feasibility: every candidate has exactly one of the
four statuses, and every complete method derivation makes its candidate
satisfied. -/
private theorem final_candidates :
    (∀ {sem : Sem} {E : Eval} {va : VarId → Auth} {ctx : Ctx}
      {pos : Pos} {recv : Expr} {name : NameId} {traitSel : Option DeclId}
      {typeArgs : List Ty} {args : List Expr} {tgt : Option ATy}
      {c : MethodCandidate},
      methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .ineligible ∨
      methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .paramsFail ∨
      methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .resultFail ∨
      methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .satisfied) ∧
    (∀ {sem : Sem} {E : Eval} {va : VarId → Auth} {ctx : Ctx}
      {pos : Pos} {recv : Expr} {name : NameId} {traitSel : Option DeclId}
      {typeArgs : List Ty} {args : List Expr} {tgt : Option ATy} {out : Step},
      Judge sem E va ctx (.methodE pos recv name traitSel typeArgs args) tgt out →
      ∃ c : MethodCandidate,
        MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
        MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt ∧
        methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .satisfied) ∧
    (∀ c : MethodCandidate,
      (candidatePriority c).round = 0 ∧
        (candidatePriority c).distance = c.dist ∧
        (candidatePriority c).category = c.category) ∧
    (∀ {cNear cFar : MethodCandidate}, cNear.dist < cFar.dist →
      cNear.category = cFar.category →
      (candidatePriority cNear).LT (candidatePriority cFar)) :=
  by
    refine ⟨?_, ?_, ?_, ?_⟩
    · intro sem E va ctx pos recv name traitSel typeArgs args tgt c
      exact candidate_status_total
    · intro sem E va ctx pos recv name traitSel typeArgs args tgt out h
      exact method_judge_status_satisfied h
    · intro c
      exact candidate_priority_fields c
    · intro cNear cFar h hc
      exact nearer_candidate_dominates h hc

/-- Query evidence retained per call/query context (qualified, static,
dynamic, generated, information and zero-argument queries). -/
private theorem final_query_evidence :
    (∀ traitId : DeclId,
      (QueryKind.qualifiedCall traitId).authority.fixedTrait = some traitId) ∧
    (∀ decl : DeclId,
      (QueryKind.staticDispatch decl).authority.fixedDecl = some decl ∧
        (QueryKind.staticDispatch decl).authority.fixedTrait = none) ∧
    (∀ traitId : DeclId,
      (QueryKind.dynamicDispatch traitId).authority.fixedTrait = some traitId ∧
        (QueryKind.dynamicDispatch traitId).authority.fixedDecl = none) ∧
    (∀ (callee : DeclId) (operands : List Pos),
      (QueryKind.generatedCall callee operands).authority.generatedCallee = some callee ∧
        (QueryKind.generatedCall callee operands).authority.operands = operands) ∧
    (∀ item : NameId,
      (QueryKind.infoQuery item).authority.fixedTrait = none ∧
        (QueryKind.infoQuery item).authority.fixedDecl = none ∧
        (QueryKind.infoQuery item).authority.generatedCallee = none ∧
        (QueryKind.infoQuery item).authority.argumentInfo = false ∧
        (QueryKind.infoQuery item).authority.constructedExpr = false ∧
        (QueryKind.infoQuery item).authority.freshAddress = false) ∧
    (∀ (decl : DeclId) (item : NameId),
      (QueryKind.zeroArgCall decl).authority.argumentInfo = true ∧
        (QueryKind.infoQuery item).authority.argumentInfo = false) :=
  ⟨fun t => qualified_fixes_trait t,
    fun d => static_dispatch_fixes_decl d,
    fun t => dynamic_dispatch_fixes_trait t,
    fun c o => generated_call_retains_operands c o,
    fun i => info_query_no_authority i,
    fun d i => zero_arg_call_not_info_query d i⟩

/-- Every projection query has one explicit classified outcome: a unique
output, missing implementation, insufficient information, ambiguity, an active
cycle, or resource exhaustion. -/
private theorem final_projection_outcomes (o : ProjOutcome) :
    (∃ ty : Ty, o = .ok ty) ∨ o = .noImpl ∨ o = .insufficient ∨
      o = .ambiguous ∨ o = .cycle ∨ o = .exhausted := by
  cases o with
  | ok ty => exact Or.inl ⟨ty, rfl⟩
  | noImpl => exact Or.inr (Or.inl rfl)
  | insufficient => exact Or.inr (Or.inr (Or.inl rfl))
  | ambiguous => exact Or.inr (Or.inr (Or.inr (Or.inl rfl)))
  | cycle => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inl rfl))))
  | exhausted => exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr rfl))))

/-- An allowed target with no available delivery is the explicit illegal
conversion condition. -/
private def IllegalConversion (ctx : ConvCtx) (E : Eval) (source : Ty) (tgt : ATy) : Prop :=
  tgt.auth = .allowed ∧
    ∀ (delivered : Ty) (eqs : List Eqn) (evs : List (VarId × Auth))
      (conv : Option ConvInfo),
      ¬ DeliverValue ctx E source tgt delivered eqs evs conv

private theorem illegal_conversion_no_delivery {ctx : ConvCtx} {E : Eval}
    {source : Ty} {tgt : ATy} (h : IllegalConversion ctx E source tgt) :
    ∀ (delivered : Ty) (eqs : List Eqn) (evs : List (VarId × Auth))
      (conv : Option ConvInfo),
      ¬ DeliverValue ctx E source tgt delivered eqs evs conv :=
  h.2

/-- Final aggregate checked by the root entry. -/
private theorem final_all :
    (∀ {sem : Sem} {input : Input} {a b : ActNode},
      AcceptedInput sem input a → AcceptedInput sem input b → a = b) ∧
    (∀ (a : ActNode) (c : Conversion), InActionTree a c →
      c.auth = .allowed ∧ c.origin.RootReal ∧
        ConvChecks c.kind c.checks c.staticLength) ∧
    (∀ {ctx : ConvCtx} {E : Eval} {source : Ty} {tgt : ATy}
      {d1 d2 : Ty} {e1 e2 : List Eqn} {v1 v2 : List (VarId × Auth)}
      {c1 c2 : Option ConvInfo},
      DeliverValue ctx E source tgt d1 e1 v1 c1 →
      DeliverValue ctx E source tgt d2 e2 v2 c2 →
        d1 = d2 ∧ e1 = e2 ∧ v1 = v2 ∧ c1 = c2) ∧
    (∀ {sem : Sem} {input : Input} {a : ActNode},
      AcceptedInput sem input a → ¬ AmbiguousInput sem input) ∧
    (∀ {sem : Sem} {input : Input} {cands : List ActNode},
      (∀ a, CompleteAct sem input a ↔ a ∈ cands) → cands ≠ [] →
      (∃ a, AcceptedInput sem input a) ∨
        (AmbiguousInput sem input ∧ ¬ ∃ a, AcceptedInput sem input a)) ∧
    (∀ (o : ProjOutcome),
      (∃ ty : Ty, o = .ok ty) ∨ o = .noImpl ∨ o = .insufficient ∨
        o = .ambiguous ∨ o = .cycle ∨ o = .exhausted) :=
  ⟨fun ha hb => accepted_action_tree_unique ha hb,
    R003_conversion_tree.1,
    fun h1 h2 => deliverValue_unique h1 h2,
    fun ha => accepted_not_ambiguous_input ha,
    fun hc hn => finite_input_dichotomy hc hn,
    fun o => final_projection_outcomes o⟩

end YianTypeSystem
