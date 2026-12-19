import YianSafety.Invariant

/-!
# Memory safety for finite execution traces

Effects are interpreted against the state before each step.  Successful steps
emit a safe effect, preserve the structural invariants and continue the trace;
terminated outcomes produce no effect and no successor state.
-/

namespace YianSafety

/-- A view whose source allocation identity is currently active. -/
def ViewActive (state : State) (view : View) : Prop :=
  ∃ object ∈ state.activeObjects, object.identity = view.identity

/-- A single emitted effect is safe relative to the pre-state. -/
def SafeEffect : State → Effect → Prop
  | state, .allocateHeap origin token =>
      fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
        match token with
        | .heap heapToken =>
            ∃ slot heap', issue state.locks.heap slot = some (heap', heapToken)
        | _ => False
  | state, .allocateStack origin token =>
      fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
        match token with
        | .frame frameToken =>
            ∃ frame rest stack, state.frames = frame :: rest ∧
              state.locks.frameStack = some frameToken :: stack
        | _ => False
  | state, .releaseHeap view =>
      pointerAvailable state view ∧ deleteOK state view ∧
        (∃ owner ∈ state.activeObjects,
          owner.identity = view.identity ∧ owner.kind = .heap) ∧
        ∀ alias : View, pointerAvailable state alias → deleteOK state alias →
          alias.token = view.token → alias.identity = view.identity
  | _, .enterFrame => True
  | state, .acquireFrame token =>
      ∃ frame rest locks', state.frames = frame :: rest ∧
        acquireFrame state.locks = some (locks', token)
  | state, .exitFrame popped =>
      ∃ frame rest locks', state.frames = frame :: rest ∧
        exitFrame state.locks = some (locks', popped)
  | state, .copy view => pointerAvailable state view
  | state, .move parent child =>
      pointerAvailable state parent ∧
        ∃ (stride : Stride) (elements : Int) (next : Nat),
          moveResult parent stride elements next child ∧
            child.origin = parent.origin ∧ child.token = parent.token ∧
            Within child.bytes parent.bytes
  | state, .derive parent child =>
      pointerAvailable state parent ∧
        ∃ how : Derivation,
          applyDerivation state.locks parent how = some child ∧
            child.origin = parent.origin ∧ child.token = parent.token ∧
            Within child.bytes parent.bytes
  | state, .read view offset byteCount value =>
      pointerAvailable state view ∧ ViewActive state view ∧
        accessOK state view offset byteCount ∧
        Within { start := offset, extent := byteCount } view.origin.userRange ∧
        0 < byteCount ∧
        ∃ cell : Cell, state.storage (view.origin.base + offset) = some cell ∧
          cell.content.toValue = value ∧ cell.content.width = byteCount ∧
          CellValid state (view.origin.base + offset) cell
  | state, .write view offset byteCount value =>
      pointerAvailable state view ∧ ViewActive state view ∧
        valueAvailable state value ∧ ValueSourced state value ∧
        value.width = byteCount ∧ 0 < byteCount ∧
        accessOK state view offset byteCount ∧
        Within { start := offset, extent := byteCount } view.origin.userRange

theorem moveResult_monotone {view child : View} {stride : Stride}
    {elements : Int} {next : Nat} (h : moveResult view stride elements next child) :
    child.origin = view.origin ∧ child.token = view.token ∧
      Within child.bytes view.bytes := by
  cases view with
  | pointer origin token offset extent fields authorized =>
    unfold moveResult at h
    rcases h with ⟨_, rfl⟩
    exact ⟨rfl, rfl, ⟨Nat.le_refl _, Nat.le_refl _⟩⟩
  | slice origin token stride start length authorized => simp [moveResult] at h
  | reference origin token stride offset authorized => simp [moveResult] at h

theorem applyDerivation_monotone {locks : Locks} {view child : View}
    {how : Derivation} (h : applyDerivation locks view how = some child) :
    child.origin = view.origin ∧ child.token = view.token ∧
      Within child.bytes view.bytes := by
  cases how with
  | pointerToSlice stride =>
    exact view_monotone (ViewStep.pointerSlice (by simpa [applyDerivation] using h))
  | subSlice lo hi =>
    exact view_monotone (ViewStep.subSlice (by simpa [applyDerivation] using h))
  | pointerToReference stride =>
    exact view_monotone (ViewStep.pointerReference (by simpa [applyDerivation] using h))
  | sliceToReference =>
    exact view_monotone (ViewStep.sliceReference (by simpa [applyDerivation] using h))
  | field layout baseOffset =>
    exact view_monotone
      (ViewStep.field layout baseOffset (by simpa [applyDerivation] using h))

theorem step_view_active {state : State} (hreach : Reachable state)
    {view : View} (havailable : pointerAvailable state view)
    (hlive : live state.locks view.token) :
    ViewActive state view := by
  have hinv := reachable_inv hreach
  rcases inv_pointerAvailable_sourced hinv havailable with ⟨object, hmem, hident⟩
  have htemplate : object.token = view.token :=
    congrArg ObjectId.token hident
  have hobjlive : live state.locks object.token := by
    rw [htemplate]
    exact hlive
  exact ⟨object, (live_iff_active hreach hmem).mp hobjlive, hident⟩

theorem safe_effect_of_step {state state' : State} {op : Op} {effect : Effect}
    (hreach : Reachable state)
    (hstep : Step state op (.ok state' effect)) :
    SafeEffect state effect := by
  have hinv := reachable_inv hreach
  cases hstep with
  | allocHeap_ok hfit hfresh hissue =>
    refine ⟨hfit, hfresh, ?_⟩
    exact ⟨_, _, hissue⟩
  | allocStack_ok hfit hfresh hframes hlock =>
    refine ⟨hfit, hfresh, ?_⟩
    exact ⟨_, _, _, hframes, hlock⟩
  | release_ok havail htoken hdelete hrelease =>
    rename_i view token heap'
    rcases step_view_active hreach havail (deleteOK_live hdelete) with
      ⟨owner, hactive, hident⟩
    have hownerToken : ∃ token : HeapToken, owner.token = .heap token := by
      rcases deleteOK_heapToken hdelete with ⟨token, htok⟩
      refine ⟨token, ?_⟩
      have htokOwner : owner.token = view.token := by
        simpa [Object.identity, View.identity] using congrArg ObjectId.token hident
      exact htokOwner.trans htok
    have hownerMem : owner ∈ state.objects :=
      inv_active_recorded hinv owner hactive
    have hkind : owner.kind = .heap := by
      rcases hownerToken with ⟨token, htokenOwner⟩
      exact reachable_heap_kind_of_heap_token hreach hownerMem htokenOwner
    refine ⟨havail, hdelete, ⟨owner, hactive, hident, hkind⟩, ?_⟩
    intro alias halias hdelAlias htokenEq
    have hunique := unique_delete_root hinv havail halias hdelete hdelAlias
      htokenEq.symm
    exact hunique.1.symm
  | enterFrame_ok => trivial
  | acquireFrame_ok hframes hacquire =>
    exact ⟨_, _, _, hframes, hacquire⟩
  | exitFrame_ok hframes hexit =>
    exact ⟨_, _, _, hframes, hexit⟩
  | copy_ok havail => exact havail
  | move_ok havail hmove =>
    have hrange := moveResult_monotone hmove
    exact ⟨havail, _, _, _, hmove, hrange.1, hrange.2.1, hrange.2.2⟩
  | derive_ok havail hderive =>
    have hrange := applyDerivation_monotone hderive
    exact ⟨havail, _, hderive, hrange.1, hrange.2.1, hrange.2.2⟩
  | read_ok havail haccess hcell hwidth hpositive =>
    rename_i view offset byteCount cell
    have hactive := step_view_active hreach havail haccess.1
    have hwithin := accessOK_within_origin haccess
    have hvalid := inv_storageTyped hinv (view.origin.base + offset) cell hcell
    exact ⟨havail, hactive, haccess, hwithin, hpositive, cell, hcell, rfl, hwidth, hvalid⟩
  | write_ok havail hvalue hwidth hpositive haccess =>
    rename_i view offset byteCount value
    have hactive := step_view_active hreach havail haccess.1
    have hwithin := accessOK_within_origin haccess
    have hsourced : ValueSourced state value := by
      cases value with
      | scalar width bits => trivial
      | pointer storedView =>
        have hp : pointerAvailable state storedView := by
          simpa [valueAvailable] using hvalue
        have hvs := inv_pointerAvailable_sourced hinv hp
        simpa [ValueSourced] using hvs
    exact ⟨havail, hactive, hvalue, hsourced, hwidth, hpositive, haccess, hwithin⟩

/-- Safety of a single outcome relative to the state before its step. -/
def SafeOutcome (state : State) : Outcome → Prop
  | .ok state' effect => SafeEffect state effect ∧ Inv state'
  | .terminated code =>
      (Outcome.terminated code).effect? = none ∧
        (Outcome.terminated code).nextState? = none

theorem step_safe {state : State} (hreach : Reachable state)
    {op : Op} {outcome : Outcome} (hstep : Step state op outcome) :
    SafeOutcome state outcome := by
  cases outcome with
  | ok state' effect =>
    exact ⟨safe_effect_of_step hreach hstep, preserve (reachable_inv hreach) hstep⟩
  | terminated code =>
    exact failed_step_no_effect hstep

/-- A finite execution trace: successful steps continue, termination ends it. -/
inductive Run : State → List (Op × Outcome) → Prop
  | nil {state : State} : Run state []
  | ok {state state' : State} {op : Op} {effect : Effect}
      {events : List (Op × Outcome)} :
      Step state op (.ok state' effect) →
      Run state' events →
      Run state ((op, .ok state' effect) :: events)
  | terminated {state : State} {op : Op} {code : String} :
      Step state op (.terminated code) →
      Run state [(op, .terminated code)]

/-- Every prefix of a trace preserves the invariant, and every emitted effect is
safe relative to the state before its step. -/
def TraceSafe (state : State) : List (Op × Outcome) → Prop
  | [] => Inv state
  | (_, outcome) :: rest =>
      Inv state ∧ SafeOutcome state outcome ∧
        match outcome with
        | .ok state' _ => TraceSafe state' rest
        | .terminated _ => rest = []

theorem run_traceSafe {state : State} {events : List (Op × Outcome)}
    (hrun : Run state events) : Reachable state → TraceSafe state events := by
  induction hrun with
  | nil =>
    intro hreach
    exact reachable_inv hreach
  | ok hstep hrest ih =>
    intro hreach
    have hinv := reachable_inv hreach
    refine ⟨hinv, ⟨safe_effect_of_step hreach hstep, preserve hinv hstep⟩, ?_⟩
    exact ih (Reachable.ok hreach hstep)
  | terminated hstep =>
    intro hreach
    exact ⟨reachable_inv hreach, failed_step_no_effect hstep, rfl⟩

/-- Every finite execution trace from the legal initial state is safe at each
prefix, every successful effect is safe relative to the pre-state, and every
failed operation stops without an effect or successor. -/
theorem memory_safety {state : State} (hinit : Initial state)
    {events : List (Op × Outcome)} (hrun : Run state events) :
    TraceSafe state events :=
  run_traceSafe hrun (by
    rw [hinit]
    exact Reachable.initial)

/-- Every operation from every state has either a successful step or a
terminating step; no reachable operation lacks a rule. -/
theorem step_total (state : State) (op : Op) :
    StepSucceeds state op ∨ ∃ code, Step state op (.terminated code) := by
  cases op with
  | allocHeap slot origin =>
    by_cases h : fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
        ∃ result : HeapLocks × HeapToken, issue state.locks.heap slot = some result
    · rcases h with ⟨hfit, hfresh, hp⟩
      rcases hp with ⟨⟨heap', token⟩, hissue⟩
      exact Or.inl ⟨_, _, Step.allocHeap_ok hfit hfresh hissue⟩
    · exact Or.inr ⟨"allocHeap", Step.allocHeap_fail h⟩
  | allocStack origin =>
    by_cases h : fitsExtent32 origin.requested ∧ FreshOrigin state origin ∧
        ∃ frame rest token stack,
          state.frames = frame :: rest ∧
            state.locks.frameStack = some token :: stack
    · rcases h with ⟨hfit, hfresh, hp⟩
      rcases hp with ⟨frame, rest, token, stack, hframes, hlock⟩
      exact Or.inl ⟨_, _, Step.allocStack_ok hfit hfresh hframes hlock⟩
    · exact Or.inr ⟨"allocStack", Step.allocStack_fail h⟩
  | release view =>
    by_cases h : pointerAvailable state view ∧ ∃ token heap',
        view.token = .heap token ∧ deleteOK state view ∧
          release state.locks.heap token = some heap'
    · rcases h with ⟨havail, hp⟩
      rcases hp with ⟨token, heap', htoken, hdelete, hrelease⟩
      exact Or.inl ⟨_, _, Step.release_ok havail htoken hdelete hrelease⟩
    · exact Or.inr ⟨"release", Step.release_fail h⟩
  | enterFrame =>
    exact Or.inl ⟨_, _, Step.enterFrame_ok (state := state)⟩
  | acquireFrame =>
    by_cases h : ∃ frame rest locks' token,
        state.frames = frame :: rest ∧
          acquireFrame state.locks = some (locks', token)
    · rcases h with ⟨frame, rest, locks', token, hframes, hacquire⟩
      exact Or.inl ⟨_, _, Step.acquireFrame_ok hframes hacquire⟩
    · exact Or.inr ⟨"acquireFrame", Step.acquireFrame_fail h⟩
  | exitFrame =>
    by_cases h : ∃ frame rest locks' popped,
        state.frames = frame :: rest ∧
          exitFrame state.locks = some (locks', popped)
    · rcases h with ⟨frame, rest, locks', popped, hframes, hexit⟩
      exact Or.inl ⟨_, _, Step.exitFrame_ok hframes hexit⟩
    · exact Or.inr ⟨"exitFrame", Step.exitFrame_fail h⟩
  | copy view =>
    by_cases h : pointerAvailable state view
    · exact Or.inl ⟨_, _, Step.copy_ok h⟩
    · exact Or.inr ⟨"copy", Step.copy_fail h⟩
  | move view stride elements next =>
    by_cases h : pointerAvailable state view ∧
        ∃ child, moveResult view stride elements next child
    · rcases h with ⟨havail, ⟨child, hmove⟩⟩
      exact Or.inl ⟨_, _, Step.move_ok havail hmove⟩
    · exact Or.inr ⟨"move", Step.move_fail h⟩
  | derive view how =>
    by_cases h : pointerAvailable state view ∧
        ∃ child, applyDerivation state.locks view how = some child
    · rcases h with ⟨havail, ⟨child, hderive⟩⟩
      exact Or.inl ⟨_, _, Step.derive_ok havail hderive⟩
    · exact Or.inr ⟨"derive", Step.derive_fail h⟩
  | read view offset byteCount =>
    by_cases h : pointerAvailable state view ∧
        accessOK state view offset byteCount ∧
        0 < byteCount ∧
        ∃ cell, state.storage (view.origin.base + offset) = some cell ∧
          cell.content.width = byteCount
    · rcases h with ⟨havail, haccess, hpositive, hp⟩
      rcases hp with ⟨cell, hcell, hwidth⟩
      exact Or.inl ⟨_, _, Step.read_ok havail haccess hcell hwidth hpositive⟩
    · exact Or.inr ⟨"read", Step.read_fail h⟩
  | write view offset byteCount value =>
    by_cases h : pointerAvailable state view ∧ valueAvailable state value ∧
        0 < byteCount ∧ value.width = byteCount ∧
        accessOK state view offset byteCount
    · rcases h with ⟨havail, hvalue, hpositive, hwidth, haccess⟩
      exact Or.inl ⟨_, _, Step.write_ok havail hvalue hwidth hpositive haccess⟩
    · exact Or.inr ⟨"write", Step.write_fail h⟩

theorem step_terminated_of_not_succeeds {state : State} {op : Op}
    (hnot : ¬ StepSucceeds state op) :
    ∃ code, Step state op (.terminated code) :=
  (step_total state op).resolve_left hnot

/-- There is a nonempty safe execution trace from the initial state. -/
theorem memory_safety_nonempty :
    ∃ events : List (Op × Outcome),
      events ≠ [] ∧ Run initialState events ∧ TraceSafe initialState events := by
  let slot : Slot := ⟨0, by decide⟩
  let origin : Origin :=
    { base := 8192, requested := 8, capacity := 8,
      requested_le_capacity := by decide }
  have hfit : fitsExtent32 origin.requested := by
    simp [origin, fitsExtent32, FAT_MAX_EXTENT_BYTES]
  have hfresh : FreshOrigin initialState origin := by
    intro object hmem
    simp [initialState] at hmem
    cases hmem
    constructor
    · intro heq
      have hbase : origin.base = staticObject.origin.base :=
        congrArg Origin.base heq
      simp [origin, staticObject, staticOrigin] at hbase
    · simp [OriginsDisjoint, origin, staticObject, staticOrigin]
  have hissue : ∃ heap' token,
      issue initialState.locks.heap slot = some (heap', token) := by
    simp [issue, initialState, initialLocks, initialHeapLocks, firstKey, advance,
      KEY_LIMIT, slot]
  rcases hissue with ⟨heap', token, hissue⟩
  obtain ⟨state', effect, hstep⟩ : ∃ state' effect,
      Step initialState (.allocHeap slot origin) (.ok state' effect) :=
    ⟨_, _, Step.allocHeap_ok (slot := slot) (origin := origin)
      (heap' := heap') (token := token) hfit hfresh hissue⟩
  let events : List (Op × Outcome) :=
    [(.allocHeap slot origin, .ok state' effect)]
  have hrun : Run initialState events := Run.ok hstep Run.nil
  refine ⟨events, ?_, hrun, memory_safety rfl hrun⟩
  simp [events]

end YianSafety
