import YianSafety.Core.Safety

/-!
# Live-check reuse contracts

Local model of the CFG live-check elimination in
`yianc/src/codegen/cfg/passes/eliminate.an`: symbolic words, retained
witnesses, must-intersection at joins, effect invalidation and the local
read/write interpretation used to compare retained and omitted checks.

All declarations are private.  Theorems use the existing lock-preservation
lemmas `read_live_iff` and `write_live_iff`; no LLVM or full CFG fixed-point
correctness is asserted here.
-/

namespace YianSafety

/-! ## Symbolic words, facts and effects -/

private inductive LiveWord where
  | value (id : Nat)
  | frame (scope : Nat)
  | load (address : Nat)
  deriving DecidableEq

private structure CheckLoc where
  block : Nat
  instruction : Nat
  check : Nat
  deriving DecidableEq

/-- Must-fact table: each symbolic word maps to its dominating retained
check location, if any. -/
private abbrev FactState := LiveWord → Option CheckLoc

private def emptyFacts : FactState := fun _ => none

private def FactState.retain (state : FactState) (word : LiveWord)
    (location : CheckLoc) : FactState :=
  fun w => if w = word then some location else state w

private def intersectFacts (left right : FactState) : FactState :=
  fun word =>
    match left word, right word with
    | some a, some b => if a = b then some a else none
    | _, _ => none

private theorem intersectFacts_some_iff {left right : FactState}
    {word : LiveWord} {witness : CheckLoc} :
    intersectFacts left right word = some witness ↔
      left word = some witness ∧ right word = some witness := by
  unfold intersectFacts
  cases hl : left word with
  | none => simp
  | some a =>
      cases hr : right word with
      | none => simp
      | some b =>
          simp only
          by_cases hab : a = b
          · subst b
            simp
          · have hnone : (if a = b then some a else none) = none := by
              rw [ite_eq_right hab]
            rw [hnone]
            constructor
            · intro h
              cases h
            · rintro ⟨ha, hb⟩
              exact absurd (Option.some.inj (ha.trans hb.symm)) hab

/-- Operations that can affect liveness facts.  `knownCall false` represents a
call whose summary is trusted not to invalidate a fact; that trust is a
separate premise and the first theorem set does not reuse across calls. -/
private inductive FactEffect where
  | read
  | write
  | delete
  | realloc
  | unknownCall
  | dynamicCall
  | knownCall (kills : Bool)
  | scopeExit (scope : Nat)
  deriving DecidableEq

private def applyFactEffect (effect : FactEffect) (state : FactState) :
    FactState :=
  match effect with
  | .read => state
  | .write => state
  | .delete => emptyFacts
  | .realloc => emptyFacts
  | .unknownCall => emptyFacts
  | .dynamicCall => emptyFacts
  | .knownCall true => emptyFacts
  | .knownCall false => state
  | .scopeExit scope => fun word =>
      match word with
      | .frame exited => if exited = scope then none else state word
      | _ => state word

private theorem apply_delete_clears (state : FactState) (word : LiveWord) :
    applyFactEffect .delete state word = none := rfl

private theorem apply_realloc_clears (state : FactState) (word : LiveWord) :
    applyFactEffect .realloc state word = none := rfl

private theorem apply_unknown_call_clears (state : FactState) (word : LiveWord) :
    applyFactEffect .unknownCall state word = none := rfl

private theorem apply_dynamic_call_clears (state : FactState) (word : LiveWord) :
    applyFactEffect .dynamicCall state word = none := rfl

private theorem apply_scope_exit_removes_frame (state : FactState) (scope : Nat)
    (word : LiveWord) (hword : word ≠ .frame scope) :
    applyFactEffect (.scopeExit scope) state word = state word := by
  cases word with
  | value id => rfl
  | load address => rfl
  | frame exited =>
      simp only [applyFactEffect]
      by_cases h : exited = scope
      · exfalso
        apply hword
        rw [h]
      · simp [h]

private theorem apply_read_preserves (state : FactState) :
    applyFactEffect .read state = state := rfl

private theorem apply_write_preserves (state : FactState) :
    applyFactEffect .write state = state := rfl

/-! ## Witness dominance and decision model -/

/-- Same-block instruction order; cross-block dominance is supplied by the
caller's block-dominator bool relation. -/
private def witnessDominates (blockDominates : Nat → Nat → Bool)
    (witness use : CheckLoc) : Bool :=
  if witness.block = use.block then
    decide (witness.instruction < use.instruction ∨
      (witness.instruction = use.instruction ∧ witness.check < use.check))
  else
    blockDominates witness.block use.block

/-- Local result of a read/write access with an optional omitted live check. -/
private inductive AccessFailure where
  | notLive
  | spatial
  deriving DecidableEq

private inductive AccessResult where
  | ok (state : State) (value : Value)
  | fail (failure : AccessFailure)

private noncomputable instance readKindDecidableEq : DecidableEq ReadKind := by
  classical
  infer_instance

/-- Local interpretation of one read access.  Spatial, storage and
value-width checks stay in place; only the liveness guard is removed by the
omitted variant.  `pointerAvailable` is an independent read precondition and
is not part of this local decision. -/
private noncomputable def readBody (state : State) (view : View) (offset byteCount : Nat)
    (expected : ReadKind) : AccessResult :=
  if _hspace : view.accessOK offset byteCount then
    match state.storage (view.origin.base + offset) with
    | some cell =>
        if _hwidth : cell.content.width = byteCount ∧ 0 < byteCount ∧
            cell.content.readKind = expected then
          .ok { state with values := cell.content :: state.values } cell.content
        else
          .fail (AccessFailure.spatial)
    | none => .fail (AccessFailure.spatial)
  else
    .fail (AccessFailure.spatial)

private noncomputable def readRetained (state : State) (view : View) (offset byteCount : Nat)
    (expected : ReadKind) : AccessResult :=
  if _hlive : live state.locks view.token then
    readBody state view offset byteCount expected
  else
    .fail (AccessFailure.notLive)

private noncomputable def readSkipped (state : State) (view : View) (offset byteCount : Nat)
    (expected : ReadKind) : AccessResult :=
  readBody state view offset byteCount expected

private theorem read_skip_equiv_of_live {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hlive : live state.locks view.token) :
    readRetained state view offset byteCount expected =
      readSkipped state view offset byteCount expected := by
  unfold readRetained readSkipped
  rw [dite_eq_left hlive]

private theorem read_retained_fails_without_live {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hnot : ¬ live state.locks view.token) :
    readRetained state view offset byteCount expected =
      .fail (AccessFailure.notLive) := by
  unfold readRetained
  rw [dite_eq_right hnot]

private theorem read_success_preserves_locks {state state' : State}
    {view : View} {offset byteCount : Nat} {expected : ReadKind} {value : Value}
    (h : readRetained state view offset byteCount expected = .ok state' value) :
    state'.locks = state.locks := by
  unfold readRetained at h
  by_cases hlive : live state.locks view.token
  · rw [dite_eq_left hlive] at h
    unfold readBody at h
    by_cases hspace : view.accessOK offset byteCount
    · rw [dite_eq_left hspace] at h
      cases hstore : state.storage (view.origin.base + offset) with
      | none =>
          simp only [hstore] at h
          cases h
      | some cell =>
          simp only [hstore] at h
          by_cases hwidth : cell.content.width = byteCount ∧ 0 < byteCount ∧
              cell.content.readKind = expected
          · rw [dite_eq_left hwidth] at h
            cases h
            rfl
          · rw [dite_eq_right hwidth] at h
            cases h
    · rw [dite_eq_right hspace] at h
      cases h
  · rw [dite_eq_right hlive] at h
    cases h

private theorem read_success_live {state state' : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {value : Value}
    (h : readRetained state view offset byteCount expected = .ok state' value) :
    live state.locks view.token := by
  by_cases hlive : live state.locks view.token
  · exact hlive
  · unfold readRetained at h
    rw [dite_eq_right hlive] at h
    cases h

private theorem read_second_same_credential_ok {state state' : State}
    {view : View} {offset byteCount : Nat} {expected : ReadKind} {value : Value}
    (hfirst : readRetained state view offset byteCount expected = .ok state' value) :
    readSkipped state' view offset byteCount expected =
      readRetained state' view offset byteCount expected := by
  symm
  apply read_skip_equiv_of_live
  rw [read_success_preserves_locks hfirst]
  exact read_success_live hfirst

private theorem read_spatial_failure_survives {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (_hlive : live state.locks view.token)
    (hfail : ¬ view.accessOK offset byteCount) :
    readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  unfold readSkipped readBody
  rw [dite_eq_right hfail]

private theorem read_storage_missing_survives {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hspace : view.accessOK offset byteCount)
    (hmissing : state.storage (view.origin.base + offset) = none) :
    readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  unfold readSkipped readBody
  rw [dite_eq_left hspace]
  simp only [hmissing]

private theorem read_kind_mismatch_survives {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hspace : view.accessOK offset byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hkind : cell.content.readKind ≠ expected) :
    readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  unfold readSkipped readBody
  rw [dite_eq_left hspace]
  simp only [hcell]
  have hfail : ¬ (cell.content.width = byteCount ∧ 0 < byteCount ∧
      cell.content.readKind = expected) := by
    intro h
    exact hkind h.2.2
  rw [dite_eq_right hfail]

private theorem read_kind_mismatch_both_paths {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hlive : live state.locks view.token)
    (hspace : view.accessOK offset byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hkind : cell.content.readKind ≠ expected) :
    readRetained state view offset byteCount expected = .fail (AccessFailure.spatial) ∧
      readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  constructor
  · unfold readRetained
    rw [dite_eq_left hlive]
    exact read_kind_mismatch_survives hspace hcell hkind
  · exact read_kind_mismatch_survives hspace hcell hkind

private theorem read_width_mismatch_survives {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hspace : view.accessOK offset byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hwidth : cell.content.width ≠ byteCount) :
    readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  unfold readSkipped readBody
  rw [dite_eq_left hspace]
  simp only [hcell]
  have hfail : ¬ (cell.content.width = byteCount ∧ 0 < byteCount ∧
      cell.content.readKind = expected) := by
    intro h
    exact hwidth h.1
  rw [dite_eq_right hfail]

private theorem read_width_mismatch_both_paths {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hlive : live state.locks view.token)
    (hspace : view.accessOK offset byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hwidth : cell.content.width ≠ byteCount) :
    readRetained state view offset byteCount expected = .fail (AccessFailure.spatial) ∧
      readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  constructor
  · unfold readRetained
    rw [dite_eq_left hlive]
    exact read_width_mismatch_survives hspace hcell hwidth
  · exact read_width_mismatch_survives hspace hcell hwidth

/-! ## Credential equality is distinct from address equality -/

private structure CredentialEnv where
  locks : Locks
  storage : Nat → Option Token

private def CredentialEnv.load (env : CredentialEnv) (address : Nat) :
    Option Token :=
  env.storage address

private def CredentialEnv.store (env : CredentialEnv) (address : Nat)
    (token : Token) : CredentialEnv :=
  { env with storage := fun a => if a = address then some token else env.storage a }

private theorem same_address_reload_differs :
    ∃ (env : CredentialEnv) (address : Nat) (old fresh : Token),
      env.load address = some old ∧ env.locks = initialLocks ∧
      live env.locks old ∧ ¬ live env.locks fresh ∧ old ≠ fresh ∧
      (env.store address fresh).load address = some fresh := by
  let old : Token := .static .literal firstKey
  let fresh : Token := .static .literal limitKey
  have hold : live initialLocks old := rfl
  have hfresh : ¬ live initialLocks fresh := by
    intro h
    unfold live staticKey at h
    have hv : firstKey = limitKey := h
    have hv' := congrArg Fin.val hv
    have h0 : firstKey.val = 0 := rfl
    have h1 : limitKey.val = KEY_LIMIT := rfl
    rw [h0, h1] at hv'
    exact absurd hv' (by unfold KEY_LIMIT; decide)
  have hne : old ≠ fresh := by
    intro h
    exact hfresh (h ▸ hold)
  let env : CredentialEnv := { locks := initialLocks, storage := fun _ => some old }
  refine ⟨env, 0, old, fresh, rfl, rfl, hold, hfresh, hne, ?_⟩
  simp [CredentialEnv.store, CredentialEnv.load]

/-! ## Read/write traces preserve the lock table -/

/-- Direct inductive run of ordinary read/write steps. -/
private inductive RWSeq : State → State → Prop
  | nil (state : State) : RWSeq state state
  | read {state mid final : State} {view : View}
      {offset byteCount : Nat} {expected : ReadKind} {effect : Effect}
      (hstep : Step state (.read view offset byteCount expected) (.ok mid effect))
      (hrest : RWSeq mid final) : RWSeq state final
  | write {state mid final : State} {view : View}
      {offset byteCount : Nat} {value : Value} {effect : Effect}
      (hstep : Step state (.write view offset byteCount value) (.ok mid effect))
      (hrest : RWSeq mid final) : RWSeq state final

private theorem rwSeq_preserves_live {state final : State}
    (hseq : RWSeq state final) (token : Token) :
    live final.locks token ↔ live state.locks token := by
  induction hseq with
  | nil => exact Iff.rfl
  | read hstep hrest ih =>
      exact ih.trans (read_live_iff hstep token)
  | write hstep hrest ih =>
      exact ih.trans (write_live_iff hstep token)

private theorem rwSeq_live_of_live {state final : State}
    (hseq : RWSeq state final) {token : Token}
    (hlive : live state.locks token) : live final.locks token :=
  (rwSeq_preserves_live hseq token).mpr hlive

/-! ## Branch merge and invalidation -/

/-- Two predecessor fact states join at a control-flow merge.  A fact survives
only when both predecessors contain the same witness. -/
private def joinTwo (left right : FactState) : FactState :=
  intersectFacts left right

private theorem joinTwo_has_same_witness {left right : FactState}
    {word : LiveWord} {witness : CheckLoc}
    (hl : left word = some witness) (hr : right word = some witness) :
    joinTwo left right word = some witness :=
  (intersectFacts_some_iff).2 ⟨hl, hr⟩

private theorem joinTwo_drops_single_witness {left right : FactState}
    {word : LiveWord} {witness : CheckLoc}
    (hl : left word = some witness) (hr : right word = none) :
    joinTwo left right word = none := by
  unfold joinTwo intersectFacts
  simp [hl, hr]

private theorem joinTwo_drops_different_witness {left right : FactState}
    {word : LiveWord} {first second : CheckLoc}
    (hl : left word = some first) (hr : right word = some second)
    (hne : first ≠ second) :
    joinTwo left right word = none := by
  unfold joinTwo intersectFacts
  simp [hl, hr, hne]

/-- A fact table is semantically sound when every recorded symbolic word
resolves to a credential that is live in the current lock state. -/
private def FactSound (resolve : LiveWord → Token) (locks : Locks)
    (state : FactState) : Prop :=
  ∀ word witness, state word = some witness → live locks (resolve word)

private theorem emptyFacts_sound (resolve : LiveWord → Token) (locks : Locks) :
    FactSound resolve locks emptyFacts := by
  intro word witness h
  simp [emptyFacts] at h

private theorem apply_read_write_sound {resolve : LiveWord → Token} {locks : Locks}
    {state : FactState} (hsound : FactSound resolve locks state) :
    FactSound resolve locks (applyFactEffect .read state) ∧
      FactSound resolve locks (applyFactEffect .write state) := by
  constructor <;> simpa [applyFactEffect] using hsound

private theorem apply_killing_effect_sound {resolve : LiveWord → Token}
    {locks : Locks} {effect : FactEffect} {state : FactState}
    (hkills : effect = .delete ∨ effect = .realloc ∨ effect = .unknownCall ∨
      effect = .dynamicCall ∨ effect = .knownCall true) :
    FactSound resolve locks (applyFactEffect effect state) := by
  rcases hkills with rfl | rfl | rfl | rfl | rfl <;>
    exact emptyFacts_sound resolve locks

private theorem apply_scope_exit_sound {resolve : LiveWord → Token} {locks : Locks}
    {state : FactState} {scope : Nat}
    (hsound : FactSound resolve locks state) :
    FactSound resolve locks (applyFactEffect (.scopeExit scope) state) := by
  intro word witness h
  unfold applyFactEffect at h
  cases word with
  | value id => exact hsound _ _ h
  | load address => exact hsound _ _ h
  | frame exited =>
      simp only at h
      split at h
      · rename_i heq
        simp at h
      · exact hsound _ _ h

private theorem join_sound {resolve : LiveWord → Token} {locks : Locks}
    {left right : FactState}
    (hleft : FactSound resolve locks left)
    (_hright : FactSound resolve locks right) :
    FactSound resolve locks (joinTwo left right) := by
  intro word witness hjoin
  have hboth := (intersectFacts_some_iff).1 (by simpa [joinTwo] using hjoin)
  exact hleft word witness hboth.1
private theorem rwSeq_factSound {state final : State} (hseq : RWSeq state final)
    {resolve : LiveWord → Token} {facts : FactState}
    (hsound : FactSound resolve state.locks facts) :
    FactSound resolve final.locks facts := by
  intro word witness hw
  have hlive := hsound word witness hw
  exact (rwSeq_preserves_live hseq (resolve word)).mpr hlive

private theorem retain_fact_sound {resolve : LiveWord → Token} {locks : Locks}
    {state : FactState} {word : LiveWord} {location : CheckLoc}
    (hsound : FactSound resolve locks state)
    (hlive : live locks (resolve word)) :
    FactSound resolve locks (state.retain word location) := by
  intro w witness hw
  unfold FactState.retain at hw
  by_cases hweq : w = word
  · subst hweq
    rw [ite_eq_left rfl] at hw
    cases hw
    exact hlive
  · rw [ite_eq_right hweq] at hw
    exact hsound w witness hw

/-- Diamond soundness derived from the entry retained check, two read/write
branches and the fact tables inherited from that entry table.  No branch
assumes its final `FactSound` directly. -/
private theorem diamond_joined_fact_sound {entry leftFinal rightFinal : State}
    (hLeft : RWSeq entry leftFinal) (hRight : RWSeq entry rightFinal)
    {resolve : LiveWord → Token} {entryFacts leftFacts rightFacts : FactState}
    (hentry : FactSound resolve entry.locks entryFacts)
    (hleftSubset : ∀ word witness, leftFacts word = some witness →
      entryFacts word = some witness)
    (_hrightSubset : ∀ word witness, rightFacts word = some witness →
      entryFacts word = some witness)
    {word : LiveWord} {witness : CheckLoc}
    (hjoin : joinTwo leftFacts rightFacts word = some witness) :
    live leftFinal.locks (resolve word) ∧
      live rightFinal.locks (resolve word) := by
  have hboth := (intersectFacts_some_iff).1 (by simpa [joinTwo] using hjoin)
  have hentryLive := hentry word witness (hleftSubset word witness hboth.1)
  refine ⟨?_, ?_⟩
  · exact (rwSeq_preserves_live hLeft (resolve word)).mpr hentryLive
  · exact (rwSeq_preserves_live hRight (resolve word)).mpr hentryLive

private theorem exit_frame_kills_credential {locks locks' : Locks}
    {token : FrameToken} (hexit : exitFrame locks = some (locks', some token)) :
    ¬ frameLive locks' token :=
  exitFrame_old_not_live hexit

private theorem scope_exit_removes_witness {state : FactState} {scope : Nat} :
    applyFactEffect (.scopeExit scope) state (.frame scope) = none := by
  simp [applyFactEffect]


/-- A witness selected by the local decision is a retained fact in the current
table and dominates the use only when the caller supplies the dominance
condition. -/
private def decideCheck (blockDominates : Nat → Nat → Bool)
    (state : FactState) (use : CheckLoc) (word : LiveWord) :
    FactState × Bool × Option CheckLoc :=
  match state word with
  | some witness =>
      if witnessDominates blockDominates witness use = true then
        (state, true, some witness)
      else
        (state.retain word use, false, none)
  | none => (state.retain word use, false, none)

private theorem decide_omitted_has_sound_witness {blockDominates : Nat → Nat → Bool}
    {resolve : LiveWord → Token} {locks : Locks} {state : FactState}
    {use : CheckLoc} {word : LiveWord}
    (hsound : FactSound resolve locks state)
    {next : FactState} {omitted : Bool} {witness : Option CheckLoc}
    (hdec : decideCheck blockDominates state use word = (next, omitted, witness)) :
    omitted = true → ∃ retained, state word = some retained ∧
      witness = some retained ∧ witnessDominates blockDominates retained use = true ∧
      live locks (resolve word) := by
  intro homitted
  unfold decideCheck at hdec
  split at hdec
  · rename_i retained hstate
    split at hdec
    · rename_i hdom
      simp only [Prod.mk.injEq] at hdec
      rcases hdec with ⟨_, _, hwit⟩
      refine ⟨retained, hstate, hwit.symm, hdom, hsound word retained hstate⟩
    · rename_i hn
      simp only [Prod.mk.injEq] at hdec
      rcases hdec with ⟨_, hom, _⟩
      rw [homitted] at hom
      cases hom
  · simp only [Prod.mk.injEq] at hdec
    rcases hdec with ⟨_, hom, _⟩
    rw [homitted] at hom
    cases hom

private theorem decide_kept_without_witness {blockDominates : Nat → Nat → Bool}
    {state : FactState} {use : CheckLoc} {word : LiveWord}
    {next : FactState} {omitted : Bool} {witness : Option CheckLoc}
    (hdec : decideCheck blockDominates state use word = (next, omitted, witness))
    (hom : omitted = false) :
    witness = none := by
  unfold decideCheck at hdec
  split at hdec
  · rename_i retained hstate
    split at hdec
    · rename_i hdom
      simp only [Prod.mk.injEq] at hdec
      rcases hdec with ⟨_, hom', _⟩
      rw [hom] at hom'
      cases hom'
    · rename_i hndom
      simp only [Prod.mk.injEq] at hdec
      rcases hdec with ⟨_, _, hwit⟩
      exact hwit.symm
  · simp only [Prod.mk.injEq] at hdec
    rcases hdec with ⟨_, _, hwit⟩
    exact hwit.symm

/-! ## Acceptance cases for the local model -/

private theorem first_check_failure_is_retained {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hnot : ¬ live state.locks view.token) :
    readRetained state view offset byteCount expected = .fail (AccessFailure.notLive) ∧
      readSkipped state view offset byteCount expected =
        readBody state view offset byteCount expected := by
  exact ⟨read_retained_fails_without_live hnot, rfl⟩

private theorem skipped_read_still_checks_space {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind}
    (hspace : ¬ view.accessOK offset byteCount)
    (hlive : live state.locks view.token) :
    readRetained state view offset byteCount expected = .fail (AccessFailure.spatial) ∧
      readSkipped state view offset byteCount expected = .fail (AccessFailure.spatial) := by
  constructor
  · have hliveEq : readRetained state view offset byteCount expected =
        readSkipped state view offset byteCount expected :=
      read_skip_equiv_of_live (offset := offset) (byteCount := byteCount)
        (expected := expected) hlive
    rw [hliveEq]
    exact read_spatial_failure_survives hlive hspace
  · exact read_spatial_failure_survives hlive hspace

private theorem skipped_read_still_checks_kind {state : State} {view : View}
    {offset byteCount : Nat} {expected : ReadKind} {cell : Cell}
    (hspace : view.accessOK offset byteCount)
    (hcell : state.storage (view.origin.base + offset) = some cell)
    (hkind : cell.content.readKind ≠ expected)
    (hlive : live state.locks view.token) :
    readRetained state view offset byteCount expected = .fail (AccessFailure.spatial) ∧
      readSkipped state view offset byteCount expected =
        .fail (AccessFailure.spatial) := by
  constructor
  · have hliveEq : readRetained state view offset byteCount expected =
        readSkipped state view offset byteCount expected :=
      read_skip_equiv_of_live (offset := offset) (byteCount := byteCount)
        (expected := expected) hlive
    rw [hliveEq]
    exact read_kind_mismatch_survives hspace hcell hkind
  · exact read_kind_mismatch_survives hspace hcell hkind

private theorem invalidation_transitions (state : FactState) (scope : Nat) :
    applyFactEffect .delete state = emptyFacts ∧
      applyFactEffect .realloc state = emptyFacts ∧
      applyFactEffect .unknownCall state = emptyFacts ∧
      applyFactEffect .dynamicCall state = emptyFacts ∧
      applyFactEffect (.scopeExit scope) state (.frame scope) = none ∧
      applyFactEffect (.scopeExit scope) state (.frame (scope + 1)) =
        state (.frame (scope + 1)) := by
  refine ⟨rfl, rfl, rfl, rfl, ?_, ?_⟩
  · simp [applyFactEffect]
  · apply apply_scope_exit_removes_frame
    simp


end YianSafety
