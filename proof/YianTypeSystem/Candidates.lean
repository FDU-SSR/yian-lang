module

import all YianTypeSystem.Core
import all YianTypeSystem.Targets
import all YianTypeSystem.Typing
import all YianTypeSystem.Resolution
import all YianTypeSystem.Verification

/-!
# Local method-candidate feasibility

A method candidate is a declaration implementation plus the local receiver
endpoint, method signature, impl substitution and method instantiation used to
check one call.  Its feasibility has four explicit outcomes:

* `ineligible`: the declaration/name/trait/header evidence or method
  instantiation does not fit the call;
* `paramsFail`: the header fits, but the impl conditions or argument checks
  cannot be satisfied;
* `resultFail`: the header and parameter obligations hold, but no complete
  method derivation (including return-target matching or final delivery)
  exists;
* `satisfied`: a complete method derivation exists.

The predicate is a mathematical relation, not an enumeration search.  A
satisfied candidate is exactly a complete `Judge` derivation; no second
typing semantics is introduced.  Method priority (round, distance, category)
is recorded in the candidate and compared with the shared `Priority` order.
-/

namespace YianTypeSystem

open Classical

private inductive CandidateStatus where
  | ineligible
  | paramsFail
  | resultFail
  | satisfied
  deriving DecidableEq, Repr

/-- One local method candidate attempt.  `s0` fixes impl generics from the
receiver endpoint; `bM` instantiates method type generics. -/
private structure MethodCandidate where
  impl : ImplDecl
  m : MethodSig
  endTy : Ty
  dist : Nat
  category : Nat
  fuel : Nat
  s0 : TSubst
  bM : InstInfo
  params : List ValueParam
  pairs : List (Ty × Expr × Origin)
  R : Ty

private def candidatePriority (c : MethodCandidate) : Priority :=
  methodPriority 0 c.dist c.category

/-- Header eligibility for one candidate attempt: visible impl and trait,
trait selection, method instantiation, receiver-endpoint match, method lookup
and parameter/result instantiation.  It does not check argument or target
obligations. -/
private def MethodHeadOK (sem : Sem) (_E : Eval) (_va : VarId → Auth) (_ctx : Ctx)
    (pos : Pos) (_recv : Expr) (name : NameId) (traitSel : Option DeclId)
    (typeArgs : List Ty) (args : List Expr) (c : MethodCandidate) : Prop :=
  ImplAt sem c.impl.id c.impl ∧
  TraitSelectOk traitSel c.impl ∧
  (∀ t, c.impl.traitId = some t → sem.env.visible t = true) ∧
  genericsAllType c.m.generics = true ∧
  TSubst.matchTy c.impl.id c.impl.target c.endTy TSubst.empty = some c.s0 ∧
  findMethodSig c.impl.methods name = some c.m ∧
  buildInstInfo c.impl.id pos .fn c.m.generics typeArgs = some c.bM ∧
  c.params = instMethodParams c.s0 c.bM c.endTy c.m ∧
  c.R = instMethodResult c.s0 c.bM c.endTy c.m ∧
  methodMvarsOK c.bM c.R c.params ∧
  paramPairs c.impl.id pos c.params args = some c.pairs

/-- Target-shape events used for method argument targets, depending on whether
the return target matches the open result. -/
private noncomputable def methodArgEvents (R : Ty) (tgt : Option ATy) :
    List (VarId × Auth) :=
  match tgt with
  | none => []
  | some t =>
      match returnMatchTy R t with
      | some rm => rm.evs
      | none => []

/-- Parameter obligations for a candidate: impl conditions resolve, and all
arguments check against the instantiated parameter shapes using exactly the
target-shape events of the return-target match. -/
private def MethodArgsOK (sem : Sem) (E : Eval) (va : VarId → Auth) (ctx : Ctx)
    (_recv : Expr) (_name : NameId) (_traitSel : Option DeclId)
    (_typeArgs : List Ty) (_args : List Expr) (tgt : Option ATy)
    (c : MethodCandidate) : Prop :=
  ConditionsResolveBindings sem.env c.fuel [] c.s0 c.impl ∧
  ∃ argSteps : List Step,
    ArgList sem E va ctx
      (pairTargets E (instPairs c.bM c.pairs)
        (fun v => authOfEvents
          (methodArgEvents c.R tgt ++ shapeEventsOf (instPairs c.bM c.pairs)) v))
      argSteps

/-- A complete method derivation for the candidate's call. -/
private def MethodSatisfied (sem : Sem) (E : Eval) (va : VarId → Auth) (ctx : Ctx)
    (pos : Pos) (recv : Expr) (name : NameId) (traitSel : Option DeclId)
    (typeArgs : List Ty) (args : List Expr) (tgt : Option ATy) : Prop :=
  ∃ out : Step,
    Judge sem E va ctx (.methodE pos recv name traitSel typeArgs args) tgt out

private noncomputable def methodStatus (sem : Sem) (E : Eval) (va : VarId → Auth)
    (ctx : Ctx) (pos : Pos) (recv : Expr) (name : NameId)
    (traitSel : Option DeclId) (typeArgs : List Ty) (args : List Expr)
    (tgt : Option ATy) (c : MethodCandidate) : CandidateStatus :=
  if _hhead : MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c then
    if _hargs : MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c then
      if _hsat : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt then
        .satisfied
      else .resultFail
    else .paramsFail
  else .ineligible

/-! ## Status characterization -/

private theorem methodStatus_cases {sem : Sem} {E : Eval} {va : VarId → Auth}
    {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {c : MethodCandidate} :
    (methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .ineligible ↔
      ¬ MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c) ∧
    (methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .paramsFail ↔
      MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        ¬ MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c) ∧
    (methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .resultFail ↔
      MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
          ¬ MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt) ∧
    (methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .satisfied ↔
      MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
          MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt) := by
  unfold methodStatus
  by_cases hh : MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c
  · by_cases ha : MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c
    · by_cases hs : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt
      · simp [hh, ha, hs]
      · simp [hh, ha, hs]
    · simp [hh, ha]
  · simp [hh]

/-- Every candidate has exactly one local status. -/
private theorem candidate_status_total {sem : Sem} {E : Eval} {va : VarId → Auth}
    {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {c : MethodCandidate} :
    methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .ineligible ∨
    methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .paramsFail ∨
    methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .resultFail ∨
    methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .satisfied := by
  unfold methodStatus
  by_cases hh : MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c
  · by_cases ha : MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c
    · by_cases hs : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt
      · simp [hh, ha, hs]
      · simp [hh, ha, hs]
    · simp [hh, ha]
  · simp [hh]

/-- Extract the checked argument list and the instantiated declaration
arguments from a `CallRun` derivation, using the same target-shape events as
the candidate. -/
private theorem callRun_argList {sem : Sem} {E : Eval} {va : VarId → Auth}
    {ctx : Ctx} {pos : Pos} {kind : ActKind} {decl : DeclId}
    {generics : List GenericParam} {typeArgs : List Ty}
    {pairs : List (Ty × Expr × Origin)} {order : List Nat}
    {preSteps : List Step} {R : Ty} {tgt : Option ATy}
    {implId : Option DeclId} {receiver : Option ReceiverInfo}
    {priorityDistance category : Nat} {out : Step}
    (h : CallRun sem E va ctx pos kind decl generics typeArgs pairs order preSteps
      R tgt implId receiver priorityDistance category out) :
    ∃ (b : InstInfo) (argSteps : List Step),
      buildInstInfo decl pos .fn generics typeArgs = some b ∧
      ArgList sem E va ctx
        (pairTargets E (instPairs b pairs)
          (fun v => authOfEvents
            (methodArgEvents R tgt ++ shapeEventsOf (instPairs b pairs)) v))
        argSteps := by
  cases h with
  | synth hb hargs =>
      exact ⟨_, _, hb, by simpa [methodArgEvents] using hargs⟩
  | matched hb hrm hargs =>
      exact ⟨_, _, hb, by simpa [methodArgEvents, hrm] using hargs⟩
  | fallback hb hrm hargs _ =>
      exact ⟨_, _, hb, by simpa [methodArgEvents, hrm] using hargs⟩

private theorem valueLike_methodE_false {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr} :
    ¬ ValueLike (Expr.methodE pos recv name traitSel typeArgs args) := by
  intro hv
  cases hv

/-- A complete method derivation makes its candidate satisfied.  The proof
inverts the method rule and extracts the argument list from the shared
`CallRun` relation. -/
private theorem method_judge_status_satisfied {sem : Sem} {E : Eval}
    {va : VarId → Auth} {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {out : Step}
    (h : Judge sem E va ctx (.methodE pos recv name traitSel typeArgs args) tgt out) :
    ∃ c : MethodCandidate,
      MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
      MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
      MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt ∧
      methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .satisfied := by
  have hsat0 : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt := ⟨out, h⟩
  cases h with
  | methodSynth hrecv hstart hground hgroundEnd hadapt himpl hsel hvisTrait
      hgentype hmatch hm hbM hparams hR hmvars hpairs hcond hrun =>
      rename_i rstep startTy endTy dist impl m params pairs R fuel s0 bM
      let c : MethodCandidate :=
        { impl := impl, m := m, endTy := endTy, dist := dist, category := implCategory impl,
          fuel := fuel, s0 := s0, bM := bM, params := params, pairs := pairs, R := R }
      have hhead : MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c :=
        ⟨himpl, hsel, hvisTrait, hgentype, hmatch, hm, hbM, hparams, hR, hmvars,
          hpairs⟩
      have hargs : MethodArgsOK sem E va ctx recv name traitSel typeArgs args none c :=
        ⟨hcond, by
          obtain ⟨b', argSteps, hb', hargl⟩ := callRun_argList hrun
          have hEq : b' = c.bM := by injection (hb'.symm.trans hbM)
          subst b'
          exact ⟨argSteps, by simpa [methodArgEvents] using hargl⟩⟩
      have hsat : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args none :=
        hsat0
      have hst : methodStatus sem E va ctx pos recv name traitSel typeArgs args none c = .satisfied :=
        (methodStatus_cases).2.2.2.mpr ⟨hhead, hargs, hsat⟩
      exact ⟨c, hhead, hargs, hsat, hst⟩
  | methodCheck hrecv hstart hground hgroundEnd hadapt himpl hsel hvisTrait
      hgentype hmatch hm hbM hparams hR hmvars hpairs hcond hrun =>
      rename_i tgtC rstep startTy endTy dist impl m params pairs R fuel s0 bM
      let c : MethodCandidate :=
        { impl := impl, m := m, endTy := endTy, dist := dist, category := implCategory impl,
          fuel := fuel, s0 := s0, bM := bM, params := params, pairs := pairs, R := R }
      have hhead : MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c :=
        ⟨himpl, hsel, hvisTrait, hgentype, hmatch, hm, hbM, hparams, hR, hmvars,
          hpairs⟩
      have hargs : MethodArgsOK sem E va ctx recv name traitSel typeArgs args (some tgtC) c :=
        ⟨hcond, by
          obtain ⟨b', argSteps, hb', hargl⟩ := callRun_argList hrun
          have hEq : b' = c.bM := by injection (hb'.symm.trans hbM)
          subst b'
          exact ⟨argSteps, by simpa [methodArgEvents] using hargl⟩⟩
      have hsat : MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args (some tgtC) :=
        hsat0
      have hst : methodStatus sem E va ctx pos recv name traitSel typeArgs args (some tgtC) c =
          .satisfied :=
        (methodStatus_cases).2.2.2.mpr ⟨hhead, hargs, hsat⟩
      exact ⟨c, hhead, hargs, hsat, hst⟩
  | _ => simp_all [valueLike_methodE_false]

/-! ## Method priority and failure dominance -/

/-- A result-failing nearer candidate is not a complete candidate and does not
participate in the priority comparison; a farther satisfied candidate can be
selected.  D004's near-result-mismatch case is exactly this shape. -/
private theorem result_fail_not_complete {sem : Sem} {E : Eval}
    {va : VarId → Auth} {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {c : MethodCandidate}
    (h : methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .resultFail) :
    ¬ MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt := by
  have hc := (methodStatus_cases).2.2.1.mp h
  exact hc.2.2

/-- Ineligible and parameter-failing candidates are not complete: the local
status excludes the conjunction of header, argument and derivation evidence. -/
private theorem ineligible_not_complete {sem : Sem} {E : Eval}
    {va : VarId → Auth} {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {c : MethodCandidate}
    (h : methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .ineligible) :
    ¬ (MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
        MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt) := by
  intro hc
  exact (methodStatus_cases).1.mp h hc.1

private theorem params_fail_not_complete {sem : Sem} {E : Eval}
    {va : VarId → Auth} {ctx : Ctx} {pos : Pos} {recv : Expr} {name : NameId}
    {traitSel : Option DeclId} {typeArgs : List Ty} {args : List Expr}
    {tgt : Option ATy} {c : MethodCandidate}
    (h : methodStatus sem E va ctx pos recv name traitSel typeArgs args tgt c = .paramsFail) :
    ¬ (MethodHeadOK sem E va ctx pos recv name traitSel typeArgs args c ∧
        MethodArgsOK sem E va ctx recv name traitSel typeArgs args tgt c ∧
        MethodSatisfied sem E va ctx pos recv name traitSel typeArgs args tgt) := by
  intro hc
  exact (methodStatus_cases).2.1.mp h |>.2 hc.2.1

/-- Candidate priority has the D004 method order: ordinary round `0`, distance,
then inherent (`0`) before trait (`1`). -/
private theorem candidate_priority_fields (c : MethodCandidate) :
    (candidatePriority c).round = 0 ∧
      (candidatePriority c).distance = c.dist ∧
      (candidatePriority c).category = c.category :=
  ⟨rfl, rfl, rfl⟩

/-- A strictly nearer candidate of the same round/category dominates a farther
one in the shared priority order. -/
private theorem nearer_candidate_dominates {cNear cFar : MethodCandidate}
    (h : cNear.dist < cFar.dist) (hc : cNear.category = cFar.category) :
    (candidatePriority cNear).LT (candidatePriority cFar) := by
  unfold candidatePriority
  rw [hc]
  exact nearer_receiver_dominates (round := 0) (category := cFar.category) h

/-- An inherent candidate at the same distance strictly dominates a trait
candidate. -/
private theorem inherent_candidate_dominates {cInh cTr : MethodCandidate}
    (hd : cInh.dist = cTr.dist) (hc : cInh.category = 0) (ht : cTr.category = 1) :
    (candidatePriority cInh).LT (candidatePriority cTr) := by
  unfold candidatePriority
  rw [hc, ht, hd]
  exact inherent_dominates_trait

end YianTypeSystem
