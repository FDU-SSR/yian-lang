module

import all YianTypeSystem.Core
import all YianTypeSystem.Targets
import all YianTypeSystem.Typing
import all YianTypeSystem.Verification

/-!
# Whole-tree conversion authorization

Conversions are proof-carrying: a `Conversion` stores the target authorization
that licensed it, a proof that this authorization is `allowed`, a proof that
its origin chain has a real receiving root, and a proof of the check/static
length discipline for its conversion kind.  Consequently every conversion
reachable in any action tree -- including nested calls, branch arms and
synthesized operands -- carries these guarantees by construction, without a
separate induction over the typing derivation.

The remaining provenance question -- which rule positions may create an
`allowed` target in the first place -- is covered by `AuthorizationFacts`
(shape events are only `guided`; promotion and return matching never turn
`strict` into `allowed`; strict targets allow no conversion).
-/

namespace YianTypeSystem

/-! ## Membership in an observable action tree -/

mutual
  /-- A conversion occurs at some node of an action tree (root conversion,
  child, or cleanup). -/
  private def InActionTree : ActNode → Conversion → Prop
    | .mk _ _ _ _ conv _ _ _ _ _ _ _ _ _ _ _ _ _ ch cl, c =>
        conv = some c ∨ InActionTreeList ch c ∨ InActionTreeList cl c

  private def InActionTreeList : List ActNode → Conversion → Prop
    | [], _ => False
    | a :: rest, c => InActionTree a c ∨ InActionTreeList rest c
end

/-- A conversion is fully authorized: target auth is `allowed`, its origin has
a real receiving root (both the internal `Rooted` and the shared `RootReal`
view), and its checks/static length satisfy the conversion table. -/
private def ConversionAuthorized (c : Conversion) : Prop :=
  c.auth = .allowed ∧ c.origin.Rooted ∧ c.origin.RootReal ∧
    ConvChecks c.kind c.checks c.staticLength

private theorem conversion_authorized (c : Conversion) : ConversionAuthorized c :=
  ⟨c.authAllowed, c.originRooted, origin_rootReal c.origin, c.checksOK⟩

private theorem in_action_tree_authorized {a : ActNode} {c : Conversion}
    (_h : InActionTree a c) : ConversionAuthorized c :=
  conversion_authorized c

/-- Every conversion in any action tree, at any depth, is target-authorized,
check-disciplined and rooted in a real receiving position. -/
private theorem action_tree_authorized (a : ActNode) :
    ∀ c : Conversion, InActionTree a c → ConversionAuthorized c :=
  fun c _ => conversion_authorized c

/-- In particular, every conversion in the observable action tree of a complete
explanation is authorized. -/
private theorem complete_step_conversions_authorized {sem : Sem} {input : Input}
    {st : Step} (_h : CompleteStep sem input st) :
    ∀ c : Conversion, InActionTree st.act c → ConversionAuthorized c :=
  action_tree_authorized st.act

/-- No conversion can carry strict equality authority (and therefore sibling
bare-equality positions never authorize a conversion). -/
private theorem strict_conversion_impossible (c : Conversion)
    (h : c.auth = .strict) : False := by
  have ha := c.authAllowed
  rw [h] at ha
  cases ha

/-- The whole-tree conversion authorization summary. -/
private theorem R003_conversion_tree :
    (∀ (a : ActNode) (c : Conversion), InActionTree a c →
      c.auth = .allowed ∧ c.origin.RootReal ∧
        ConvChecks c.kind c.checks c.staticLength) ∧
    (∀ (c : Conversion), c.origin.Rooted) ∧
    (∀ (c : Conversion), c.auth = .strict → False) := by
  refine ⟨?_, ?_, ?_⟩
  · intro a c h
    exact ⟨c.authAllowed, origin_rootReal c.origin, c.checksOK⟩
  · intro c
    exact c.originRooted
  · intro c h
    exact strict_conversion_impossible c h

end YianTypeSystem
