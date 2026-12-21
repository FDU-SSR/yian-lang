module

import all YianSafety.Core.Safety
import all YianSafety.Stdlib.SliceContracts
import all YianSafety.Restricted.Views

/-!
# Restricted external and termination boundaries

Contracts for `ArgBytes`, the four FFI builtins, `RuntimeFail` and `Panic`.
They export external values or diagnostics without creating language credentials;
termination has no normal return or successor state.  All declarations are
private.
-/

namespace YianSafety

/-! ## Process argument bytes -/

private structure ArgEnvironment where
  argc : Nat
  slot : Nat → Nat
  strlen : Nat → Nat

/-- Caller-provided environment contract: every in-range argv slot is readable
for the duration, and a non-null slot addresses a NUL-terminated byte range
whose length is `strlen`. -/
private def ArgEnvironment.WellFormed (env : ArgEnvironment) : Prop :=
  ∀ index, index < env.argc →
    env.slot index = 0 ∨
      (env.slot index ≠ 0 ∧ env.strlen (env.slot index) < U64_LIMIT ∧
        env.slot index + env.strlen (env.slot index) < U64_LIMIT)

private inductive ArgStage where
  | index
  | data

private inductive ArgEvent where
  | indexChecked (index : Nat)
  | slotLoaded (address : Nat)
  | strlenRun (address length : Nat)

private inductive ArgResult where
  | rejected (stage : ArgStage) (events : List ArgEvent)
  | ok (data word length : Nat) (events : List ArgEvent)

/-- Ordered ArgBytes path: check index before reading the argv slot, check the
loaded pointer for non-null before calling `strlen`, then build a view with
`ENV_WORD` and the measured byte length. -/
private noncomputable def argBytesRun (env : ArgEnvironment) (index : Nat) :
    ArgResult :=
  if index < env.argc then
    let address := env.slot index
    if address = 0 then
      .rejected .data [.indexChecked index, .slotLoaded address]
    else
      let length := env.strlen address
      .ok address ENV_WORD length
        [.indexChecked index, .slotLoaded address, .strlenRun address length]
  else
    .rejected .index []

private theorem argBytes_oob_stops_before_slot {env : ArgEnvironment} {index : Nat}
    (hoob : ¬ index < env.argc) :
    argBytesRun env index = .rejected .index [] := by
  simp [argBytesRun, hoob]

private theorem argBytes_null_slot_stops_before_strlen {env : ArgEnvironment}
    {index : Nat} (hin : index < env.argc) (hnull : env.slot index = 0) :
    argBytesRun env index =
      .rejected .data [.indexChecked index, .slotLoaded 0] := by
  simp [argBytesRun, hin, hnull]

private theorem argBytes_success_checks {env : ArgEnvironment} {index : Nat}
    {data word length : Nat} {events : List ArgEvent}
    (h : argBytesRun env index = .ok data word length events) :
    index < env.argc ∧ data = env.slot index ∧ data ≠ 0 ∧
      word = ENV_WORD ∧ length = env.strlen data ∧
      events = [.indexChecked index, .slotLoaded data, .strlenRun data length] := by
  unfold argBytesRun at h
  by_cases hin : index < env.argc
  · rw [ite_eq_left hin] at h
    dsimp only at h
    by_cases hzero : env.slot index = 0
    · simp [hzero] at h
    · simp only [hzero, ite_false, ArgResult.ok.injEq] at h
      rcases h with ⟨rfl, rfl, rfl, rfl⟩
      exact ⟨hin, rfl, hzero, rfl, rfl, rfl⟩
  · rw [ite_eq_right hin] at h
    simp at h

private theorem argBytes_view_excludes_terminator {data length : Nat}
    (_haddr : data + length < U64_LIMIT) :
    ¬ ({ start := data, extent := length } : ByteRange).contains (data + length) := by
  intro hc
  simp [ByteRange.contains, ByteRange.stop] at hc

private theorem argBytes_environment_range {env : ArgEnvironment} {index data length : Nat}
    (hwell : env.WellFormed) (hin : index < env.argc)
    (hdata : data = env.slot index) (hne : data ≠ 0)
    (hlen : length = env.strlen data) :
    data < U64_LIMIT ∧ length < U64_LIMIT ∧ data + length < U64_LIMIT ∧
      ¬ ({ start := data, extent := length } : ByteRange).contains (data + length) := by
  have hw := hwell index hin
  rcases hw with hzero | ⟨_, hlt, hsum⟩
  · exact (hne (by omega)).elim
  · rw [hdata] at hlen ⊢
    rw [hlen]
    refine ⟨?_, hlt, hsum, argBytes_view_excludes_terminator hsum⟩
    omega

/-- A later pointer extraction still checks the width bound even after a
successful ArgBytes view. -/
private theorem argBytes_subsequent_pointer_width_guard
    {origin : Origin} {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange}
    (hover : FAT_MAX_EXTENT_BYTES / stride.bytes < length) :
    sliceGetPtr (.slice origin token stride start length authorized) =
      .error .parentExtent :=
  sliceGetPtr_parentExtent_fails hover

/-! ## FFI exports: address, parts, null and raw pointer cast -/

private inductive FfiStage where
  | type
  | live
  | span
  | nonNull
  | address
  | heapRange

private inductive FfiExport where
  | address (address : Nat)
  | parts (address length : Nat)

private inductive FfiResult where
  | exported (value : FfiExport)
  | rejected (stage : FfiStage)

private def ffiAddressOf (view : View) : Nat :=
  view.origin.base + view.rootOffset

private def ffiAddrRun (state : State) (view : View) (elementBytes : Nat) :
    FfiResult :=
  match view with
  | .pointer _ _ _ _ _ _ _ =>
      if _hlive : live state.locks view.token then
        if _hspan : view.accessOK view.rootOffset elementBytes then
          .exported (.address (ffiAddressOf view))
        else
          .rejected .span
      else
        .rejected .live
  | .reference _ _ _ _ _ =>
      if _hlive : live state.locks view.token then
        .exported (.address (ffiAddressOf view))
      else
        .rejected .live
  | _ => .rejected .type

private def FfiHeapRangeOK (token : Token) (span start heapExtent : Nat) : Prop :=
  match token with
  | .heap _ => span = 0 ∨ start + span ≤ heapExtent
  | _ => True

private instance (token : Token) (span start heapExtent : Nat) :
    Decidable (FfiHeapRangeOK token span start heapExtent) := by
  unfold FfiHeapRangeOK
  cases token <;> dsimp only <;> infer_instance

/-- FFI view check following `check_view`: live credential, representable span,
non-null data for nonempty views, non-wrapping address span, and the conditional
heap extent check for nonempty heap views. -/
private def FfiViewCheck (state : State) (view : View) (heapExtent : Nat) : Prop :=
  match view with
  | .slice origin token stride start length _authorized =>
      let span := length * stride.bytes
      live state.locks token ∧
        span ≤ U64_LIMIT - 1 ∧
        (span = 0 ∨ origin.base + start ≠ 0) ∧
        addressSpanFits64 origin.base start span ∧
        FfiHeapRangeOK token span start heapExtent
  | _ => False

private noncomputable instance (state : State) (view : View) (heapExtent : Nat) :
    Decidable (FfiViewCheck state view heapExtent) :=
  Classical.propDecidable _

private noncomputable def ffiPartsRun (state : State) (view : View) (heapExtent : Nat) :
    FfiResult :=
  match view with
  | .slice origin token stride start length _authorized =>
      let span := length * stride.bytes
      if live state.locks token then
        if span ≤ U64_LIMIT - 1 then
          if span = 0 ∨ origin.base + start ≠ 0 then
            if addressSpanFits64 origin.base start span then
              if FfiHeapRangeOK token span start heapExtent then
                .exported (.parts (origin.base + start) length)
              else
                .rejected .heapRange
            else
              .rejected .address
          else
            .rejected .nonNull
        else
          .rejected .span
      else
        .rejected .live
  | _ => .rejected .type

private theorem ffiAddr_pointer_requires_live {state : State} {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {elementBytes : Nat} (hnot : ¬ live state.locks token) :
    ffiAddrRun state
      (.pointer origin token dataAt offset extent fields authorized) elementBytes =
        .rejected .live := by
  simp [ffiAddrRun, View.token, hnot]

private theorem ffiAddr_reference_requires_live {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange}
    (hnot : ¬ live state.locks token) :
    ffiAddrRun state (.reference origin token stride offset authorized) stride.bytes =
      .rejected .live := by
  simp [ffiAddrRun, View.token, hnot]

private theorem ffiAddr_pointer_requires_span {state : State} {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {elementBytes : Nat}
    (hlive : live state.locks token)
    (hspan : ¬ (View.pointer origin token dataAt offset extent fields authorized).accessOK
      (dataAt + offset) elementBytes) :
    ffiAddrRun state
      (.pointer origin token dataAt offset extent fields authorized) elementBytes =
        .rejected .span := by
  simp [ffiAddrRun, View.token, View.rootOffset, hlive, hspan]

private theorem ffiAddr_reference_exports_address {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {offset : Nat}
    {authorized : Within { start := offset, extent := stride.bytes } origin.userRange}
    (hlive : live state.locks token) :
    ffiAddrRun state (.reference origin token stride offset authorized) stride.bytes =
      .exported (.address (origin.base + offset)) := by
  simp [ffiAddrRun, View.token, View.origin, View.rootOffset, ffiAddressOf, hlive]

private theorem ffiAddr_pointer_export {state : State} {origin : Origin}
    {token : Token} {dataAt offset extent : Nat}
    {fields : fullPointerFieldsFit32 offset extent}
    {authorized : Within { start := dataAt, extent := extent } origin.userRange}
    {elementBytes : Nat}
    (hlive : live state.locks token)
    (hspan : (View.pointer origin token dataAt offset extent fields authorized).accessOK
      (dataAt + offset) elementBytes) :
    ffiAddrRun state
      (.pointer origin token dataAt offset extent fields authorized) elementBytes =
        .exported (.address (origin.base + (dataAt + offset))) := by
  simp [ffiAddrRun, View.token, View.origin, View.rootOffset, ffiAddressOf, hlive, hspan]

private theorem ffiAddr_rejected_no_export {state : State} {view : View}
    {elementBytes : Nat} {stage : FfiStage}
    (h : ffiAddrRun state view elementBytes = .rejected stage) :
    ∀ value, ffiAddrRun state view elementBytes ≠ .exported value := by
  rw [h]
  simp

private theorem ffiParts_requires_live {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {heapExtent : Nat}
    (hnot : ¬ live state.locks token) :
    ffiPartsRun state (.slice origin token stride start length authorized) heapExtent =
      .rejected .live := by
  simp [ffiPartsRun, hnot]

private theorem ffiParts_span_fails {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {heapExtent : Nat}
    (hlive : live state.locks token)
    (hover : U64_LIMIT - 1 < length * stride.bytes) :
    ffiPartsRun state (.slice origin token stride start length authorized) heapExtent =
      .rejected .span := by
  have hnot : ¬ length * stride.bytes ≤ U64_LIMIT - 1 := Nat.not_le.mpr hover
  simp [ffiPartsRun, hlive, hnot]

private theorem ffiParts_null_fails {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {heapExtent : Nat}
    (hlive : live state.locks token)
    (hspan : length * stride.bytes ≤ U64_LIMIT - 1)
    (hemptyFalse : length * stride.bytes ≠ 0)
    (hnull : origin.base + start = 0) :
    ffiPartsRun state (.slice origin token stride start length authorized) heapExtent =
      .rejected .nonNull := by
  simp [ffiPartsRun, hlive, hspan, hemptyFalse, hnull]

private theorem ffiParts_success_conditions {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {heapExtent : Nat} {value : FfiExport}
    (h : ffiPartsRun state (.slice origin token stride start length authorized)
      heapExtent = .exported value) :
    live state.locks token ∧
      length * stride.bytes ≤ U64_LIMIT - 1 ∧
      (length * stride.bytes = 0 ∨ origin.base + start ≠ 0) ∧
      addressSpanFits64 origin.base start (length * stride.bytes) ∧
      FfiHeapRangeOK token (length * stride.bytes) start heapExtent ∧
      value = .parts (origin.base + start) length := by
  simp only [ffiPartsRun] at h
  split at h
  · rename_i hlive
    split at h
    · rename_i hspan
      split at h
      · rename_i hnull
        split at h
        · rename_i haddr
          split at h
          · rename_i hheap
            simp only [FfiResult.exported.injEq] at h
            subst value
            exact ⟨hlive, hspan, hnull, haddr, hheap, rfl⟩
          · simp at h
        · simp at h
      · simp at h
    · simp at h
  · simp at h

private theorem ffiParts_page_checks_complete {state : State} {origin : Origin}
    {token : Token} {stride : Stride} {start length : Nat}
    {authorized : Within { start := start, extent := length * stride.bytes }
      origin.userRange} {heapExtent : Nat}
    (hlive : live state.locks token)
    (hspan : length * stride.bytes ≤ U64_LIMIT - 1)
    (hnull : length * stride.bytes = 0 ∨ origin.base + start ≠ 0)
    (haddr : addressSpanFits64 origin.base start (length * stride.bytes))
    (hheap : FfiHeapRangeOK token (length * stride.bytes) start heapExtent) :
    ffiPartsRun state (.slice origin token stride start length authorized) heapExtent =
      .exported (.parts (origin.base + start) length) := by
  simp only [ffiPartsRun]
  rw [ite_eq_left hlive, ite_eq_left hspan, ite_eq_left hnull,
    ite_eq_left haddr, ite_eq_left hheap]

private theorem ffiParts_rejected_no_export {state : State} {view : View}
    {heapExtent : Nat} {stage : FfiStage}
    (h : ffiPartsRun state view heapExtent = .rejected stage) :
    ∀ value, ffiPartsRun state view heapExtent ≠ .exported value := by
  rw [h]
  simp

/-- FFI operation transition relation: each pure export runs its actual check
and returns its result while its input and output Core states are related
explicitly.  The result type `FfiExport` carries only external addresses and
lengths; there is no `View`, `Token` or state payload to feed back into the
language. -/
private inductive FfiTransition : State → FfiResult → State → Prop
  | addr (state : State) (view : View) (elementBytes : Nat) :
      FfiTransition state (ffiAddrRun state view elementBytes) state
  | parts (state : State) (view : View) (heapExtent : Nat) :
      FfiTransition state (ffiPartsRun state view heapExtent) state
  | nullValue (state : State) :
      FfiTransition state (.exported (.address 0)) state
  | ptrCast (state : State) (externalAddress : Nat) :
      FfiTransition state (.exported (.address externalAddress)) state

/-- Every FFI transition keeps the language state fields unchanged; this is
proved from the operation's input and output binding, not from a fixed state. -/
private theorem ffi_transition_preserves_state {state : State}
    {result : FfiResult} {post : State} (h : FfiTransition state result post) :
    post.values = state.values ∧ post.locks = state.locks ∧
      post.storage = state.storage ∧ post.objects = state.objects := by
  cases h <;> exact ⟨rfl, rfl, rfl, rfl⟩

/-- Every exported FFI value is one of the two external-only constructors. -/
private theorem ffiExport_cases (value : FfiExport) :
    (∃ address : Nat, value = .address address) ∨
      (∃ address length : Nat, value = .parts address length) := by
  cases value with
  | address address => exact Or.inl ⟨address, rfl⟩
  | parts address length => exact Or.inr ⟨address, length, rfl⟩

/-- Every `FfiResult` is either an external-only export or a rejection; there
is no language view or state payload constructor. -/
private theorem ffiResult_cases (result : FfiResult) :
    (∃ value : FfiExport, result = .exported value ∧
      ((∃ address : Nat, value = .address address) ∨
       (∃ address length : Nat, value = .parts address length))) ∨
      (∃ stage : FfiStage, result = .rejected stage) := by
  cases result with
  | exported value =>
      rcases ffiExport_cases value with hcase | hcase
      · rcases hcase with ⟨address, rfl⟩
        exact Or.inl ⟨.address address, rfl, Or.inl ⟨address, rfl⟩⟩
      · rcases hcase with ⟨address, length, rfl⟩
        exact Or.inl ⟨.parts address length, rfl, Or.inr ⟨address, length, rfl⟩⟩
  | rejected stage => exact Or.inr ⟨stage, rfl⟩

private theorem ffiAddr_transition (state : State) (view : View)
    (elementBytes : Nat) :
    FfiTransition state (ffiAddrRun state view elementBytes) state :=
  FfiTransition.addr state view elementBytes

private theorem ffiParts_transition (state : State) (view : View)
    (heapExtent : Nat) :
    FfiTransition state (ffiPartsRun state view heapExtent) state :=
  FfiTransition.parts state view heapExtent

/-- Successful FfiAddr export is an address, never parts or a language view. -/
private theorem ffiAddr_exported_address {state : State} {view : View}
    {elementBytes : Nat} {value : FfiExport}
    (h : ffiAddrRun state view elementBytes = .exported value) :
    ∃ address : Nat, value = .address address := by
  cases value with
  | address address => exact ⟨address, rfl⟩
  | parts address length =>
      revert h
      cases view with
      | pointer origin token dataAt offset extent fields authorized =>
          intro h
          dsimp only [ffiAddrRun] at h
          split at h
          · split at h <;> simp at h
          · simp at h
      | slice origin token stride start length authorized =>
          intro h
          dsimp only [ffiAddrRun] at h
          simp at h
      | reference origin token stride offset authorized =>
          intro h
          dsimp only [ffiAddrRun] at h
          split at h <;> simp at h

/-! ## RuntimeFail and Panic termination -/

private def knownRuntimeCodes : List String :=
  ["S001", "S002", "S003", "S004", "S005", "S006", "S007",
   "R001", "R002", "R003"]

private theorem knownRuntimeCodes_length : knownRuntimeCodes.length = 10 := rfl

private inductive ExternalEffect where
  | diagnostic (text : String)
  | exit (status : Nat)

private inductive TerminationKind where
  | guardFailure (stage : String)
  | panic (message : String)
  | runtimeFailure (code : String)

private structure Termination (prior : List ExternalEffect) where
  kind : TerminationKind
  emitted : List ExternalEffect
  preservesPrior : ∃ suffix, emitted = prior ++ suffix

/-- Core outcome produced by a terminating operation: only `Outcome.terminated`,
with no `Outcome.ok` state or effect. -/
private def Termination.outcome (t : Termination prior) : Outcome :=
  match t.kind with
  | .guardFailure _ => .terminated "guard"
  | .panic _ => .terminated "panic"
  | .runtimeFailure _ => .terminated "exit"

private theorem termination_kind_cases (t : Termination prior) :
    (∃ stage : String, t.kind = .guardFailure stage) ∨
      (∃ message : String, t.kind = .panic message) ∨
      (∃ code : String, t.kind = .runtimeFailure code) := by
  cases t with
  | mk kind emitted preserves =>
      cases kind with
      | guardFailure stage => exact Or.inl ⟨stage, rfl⟩
      | panic message => exact Or.inr (Or.inl ⟨message, rfl⟩)
      | runtimeFailure code => exact Or.inr (Or.inr ⟨code, rfl⟩)

private theorem termination_no_normal_return_or_successor (t : Termination prior) :
    t.outcome.nextState? = none ∧ t.outcome.effect? = none := by
  cases t with
  | mk kind emitted preserves =>
      cases kind with
      | guardFailure stage =>
          exact ⟨terminated_has_no_next_state "guard",
            terminated_has_no_effect "guard"⟩
      | panic message =>
          exact ⟨terminated_has_no_next_state "panic",
            terminated_has_no_effect "panic"⟩
      | runtimeFailure code =>
          exact ⟨terminated_has_no_next_state "exit",
            terminated_has_no_effect "exit"⟩

private def guardTermination (prior : List ExternalEffect) (stage : String) :
    Termination prior :=
  { kind := .guardFailure stage, emitted := prior, preservesPrior := ⟨[], by simp⟩ }

private def panicTermination (prior : List ExternalEffect) (message : String) :
    Termination prior :=
  { kind := .panic message,
    emitted := prior ++ [.diagnostic ("yian: panic: " ++ message), .exit 1],
    preservesPrior := ⟨_, rfl⟩ }

private def runtimeFailureTermination (prior : List ExternalEffect) (code : String) :
    Termination prior :=
  { kind := .runtimeFailure code,
    emitted := prior ++ [.diagnostic ("yian: " ++ code), .exit 1],
    preservesPrior := ⟨_, rfl⟩ }

private theorem termination_preserves_prior (t : Termination prior) :
    ∃ suffix, t.emitted = prior ++ suffix :=
  t.preservesPrior

private theorem termination_shared_contract (t : Termination prior) :
    t.outcome.nextState? = none ∧ t.outcome.effect? = none ∧
      ∃ suffix, t.emitted = prior ++ suffix := by
  obtain ⟨hs, he⟩ := termination_no_normal_return_or_successor t
  obtain ⟨suffix, hsuffix⟩ := t.preservesPrior
  exact ⟨hs, he, suffix, hsuffix⟩

/-- Panic checks its message view before producing panic output. -/
private noncomputable def panicRun (prior : List ExternalEffect) (state : State)
    (messageView : View) (heapExtent : Nat) (messageText : String) :
    Termination prior :=
  if FfiViewCheck state messageView heapExtent then
    panicTermination prior messageText
  else
    guardTermination prior "S002"

private theorem panic_invalid_message_stops_before_output {prior : List ExternalEffect}
    {state : State} {messageView : View} {heapExtent : Nat} {messageText : String}
    (hbad : ¬ FfiViewCheck state messageView heapExtent) :
    panicRun prior state messageView heapExtent messageText =
        guardTermination prior "S002" ∧
      (panicRun prior state messageView heapExtent messageText).kind =
        .guardFailure "S002" ∧
      (panicRun prior state messageView heapExtent messageText).emitted = prior ∧
      (panicRun prior state messageView heapExtent messageText).outcome.nextState? = none ∧
      (panicRun prior state messageView heapExtent messageText).outcome.effect? = none := by
  have hrun : panicRun prior state messageView heapExtent messageText =
      guardTermination prior "S002" := by
    simp [panicRun, hbad]
  refine ⟨hrun, ?_, ?_, ?_, ?_⟩
  · rw [hrun]
    rfl
  · rw [hrun]
    rfl
  · rw [hrun]
    exact (termination_no_normal_return_or_successor _).1
  · rw [hrun]
    exact (termination_no_normal_return_or_successor _).2

private theorem panic_valid_message_terminates {prior : List ExternalEffect}
    {state : State} {messageView : View} {heapExtent : Nat} {messageText : String}
    (hgood : FfiViewCheck state messageView heapExtent) :
    panicRun prior state messageView heapExtent messageText =
        panicTermination prior messageText ∧
      (panicRun prior state messageView heapExtent messageText).emitted =
        prior ++ [.diagnostic ("yian: panic: " ++ messageText), .exit 1] ∧
      (panicRun prior state messageView heapExtent messageText).kind =
        .panic messageText ∧
      (panicRun prior state messageView heapExtent messageText).outcome.nextState? = none ∧
      (panicRun prior state messageView heapExtent messageText).outcome.effect? = none := by
  have hrun : panicRun prior state messageView heapExtent messageText =
      panicTermination prior messageText := by
    simp [panicRun, hgood]
  refine ⟨hrun, ?_, ?_, ?_, ?_⟩
  · rw [hrun]
    rfl
  · rw [hrun]
    rfl
  · rw [hrun]
    exact (termination_no_normal_return_or_successor _).1
  · rw [hrun]
    exact (termination_no_normal_return_or_successor _).2

/-- RuntimeFail accepts only the known literal code set; unknown codes are
rejected statically and emit nothing. -/
private noncomputable def runtimeFailRun (prior : List ExternalEffect) (code : String) :
    Except String (Termination prior) :=
  if code ∈ knownRuntimeCodes then
    .ok (runtimeFailureTermination prior code)
  else
    .error "runtime_fail requires a known runtime error code literal"

private theorem runtimeFail_accepted_terminates {prior : List ExternalEffect}
    {code : String} {t : Termination prior}
    (h : runtimeFailRun prior code = .ok t) :
    code ∈ knownRuntimeCodes ∧ t = runtimeFailureTermination prior code ∧
      t.kind = .runtimeFailure code ∧
      t.emitted = prior ++ [.diagnostic ("yian: " ++ code), .exit 1] ∧
      t.outcome.nextState? = none ∧ t.outcome.effect? = none := by
  unfold runtimeFailRun at h
  split at h
  · rename_i hmem
    simp only [Except.ok.injEq] at h
    subst t
    refine ⟨hmem, rfl, rfl, rfl, ?_, ?_⟩
    · exact (termination_no_normal_return_or_successor _).1
    · exact (termination_no_normal_return_or_successor _).2
  · simp at h

private theorem runtimeFail_unknown_rejected_statically {prior : List ExternalEffect}
    {code : String} (hbad : code ∉ knownRuntimeCodes) :
    runtimeFailRun prior code =
      .error "runtime_fail requires a known runtime error code literal" ∧
      ∀ t, runtimeFailRun prior code ≠ .ok t := by
  have heq : runtimeFailRun prior code =
      .error "runtime_fail requires a known runtime error code literal" := by
    simp [runtimeFailRun, hbad]
  refine ⟨heq, ?_⟩
  intro t
  rw [heq]
  simp

private theorem runtimeFail_has_no_successor {prior : List ExternalEffect} {code : String}
    {t : Termination prior} (h : runtimeFailRun prior code = .ok t) :
    (∃ suffix, t.emitted = prior ++ suffix) ∧
      t.outcome.nextState? = none ∧ t.outcome.effect? = none := by
  obtain ⟨_, ht, _, _, hret, heff⟩ := runtimeFail_accepted_terminates h
  refine ⟨?_, hret, heff⟩
  rw [ht]
  exact ⟨_, rfl⟩

private def RuntimeFailRule : Prop :=
  (∀ (prior : List ExternalEffect) (code : String) (t : Termination prior),
    runtimeFailRun prior code = .ok t →
      code ∈ knownRuntimeCodes ∧
        t.emitted = prior ++ [.diagnostic ("yian: " ++ code), .exit 1] ∧
        t.outcome.nextState? = none ∧ t.outcome.effect? = none) ∧
  (∀ (prior : List ExternalEffect) (code : String),
    code ∉ knownRuntimeCodes →
      runtimeFailRun prior code =
        .error "runtime_fail requires a known runtime error code literal")

private theorem runtime_fail_rule : RuntimeFailRule := by
  refine ⟨?_, ?_⟩
  · intro prior code t h
    obtain ⟨hcode, _, _, hem, hret, heff⟩ := runtimeFail_accepted_terminates h
    exact ⟨hcode, hem, hret, heff⟩
  · intro prior code hbad
    exact (runtimeFail_unknown_rejected_statically hbad).1

private def PanicRule : Prop :=
  (∀ (prior : List ExternalEffect) (state : State) (messageView : View)
      (heapExtent : Nat) (messageText : String),
    ¬ FfiViewCheck state messageView heapExtent →
      (panicRun prior state messageView heapExtent messageText).emitted = prior ∧
        (panicRun prior state messageView heapExtent messageText).outcome.nextState? =
          none ∧
        (panicRun prior state messageView heapExtent messageText).outcome.effect? =
          none) ∧
  (∀ (prior : List ExternalEffect) (state : State) (messageView : View)
      (heapExtent : Nat) (messageText : String),
    FfiViewCheck state messageView heapExtent →
      (panicRun prior state messageView heapExtent messageText).emitted =
          prior ++ [.diagnostic ("yian: panic: " ++ messageText), .exit 1] ∧
        (panicRun prior state messageView heapExtent messageText).outcome.nextState? =
          none ∧
        (panicRun prior state messageView heapExtent messageText).outcome.effect? =
          none)

private theorem panic_rule : PanicRule := by
  refine ⟨?_, ?_⟩
  · intro prior state messageView heapExtent messageText hbad
    obtain ⟨_, _, hem, hret, heff⟩ :=
      panic_invalid_message_stops_before_output hbad
    exact ⟨hem, hret, heff⟩
  · intro prior state messageView heapExtent messageText hgood
    obtain ⟨_, hem, _, hret, heff⟩ :=
      panic_valid_message_terminates hgood
    exact ⟨hem, hret, heff⟩

private def ArgBytesRule : Prop :=
  (∀ {env : ArgEnvironment} {index : Nat}, ¬ index < env.argc →
    argBytesRun env index = .rejected .index []) ∧
  (∀ {env : ArgEnvironment} {index : Nat}, index < env.argc →
    env.slot index = 0 →
      argBytesRun env index =
        .rejected .data [.indexChecked index, .slotLoaded 0]) ∧
  (∀ {env : ArgEnvironment} {index data word length : Nat}
      {events : List ArgEvent},
    argBytesRun env index = .ok data word length events →
      index < env.argc ∧ data = env.slot index ∧ data ≠ 0 ∧
        word = ENV_WORD ∧ length = env.strlen data ∧
        events = [.indexChecked index, .slotLoaded data,
          .strlenRun data length]) ∧
  (∀ {env : ArgEnvironment} {index data length : Nat},
    env.WellFormed → index < env.argc → data = env.slot index → data ≠ 0 →
    length = env.strlen data →
      data + length < U64_LIMIT ∧
        ¬ ({ start := data, extent := length } : ByteRange).contains
          (data + length))

private theorem arg_bytes_rule : ArgBytesRule := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro env index hoob
    exact argBytes_oob_stops_before_slot hoob
  · intro env index hin hnull
    exact argBytes_null_slot_stops_before_strlen hin hnull
  · intro env index data word length events h
    exact argBytes_success_checks h
  · intro env index data length hwell hin hdata hne hlen
    have h := argBytes_environment_range hwell hin hdata hne hlen
    exact ⟨h.2.2.1, h.2.2.2⟩

private def FfiRule : Prop :=
  (∀ value : FfiExport,
    (∃ address : Nat, value = .address address) ∨
      (∃ address length : Nat, value = .parts address length)) ∧
  (∀ {state : State} {view : View} {elementBytes : Nat} {value : FfiExport},
    ffiAddrRun state view elementBytes = .exported value →
      ∃ address : Nat, value = .address address) ∧
  (∀ {state : State} {view : View} {heapExtent : Nat} {value : FfiExport},
    ffiPartsRun state view heapExtent = .exported value →
      ∃ origin token stride start length authorized,
        view = .slice origin token stride start length authorized ∧
        live state.locks token ∧
        length * stride.bytes ≤ U64_LIMIT - 1 ∧
        (length * stride.bytes = 0 ∨ origin.base + start ≠ 0) ∧
        addressSpanFits64 origin.base start (length * stride.bytes) ∧
        FfiHeapRangeOK token (length * stride.bytes) start heapExtent ∧
        value = .parts (origin.base + start) length) ∧
  (∀ {state : State} {result : FfiResult} {post : State},
    FfiTransition state result post →
      post.values = state.values ∧ post.locks = state.locks ∧
        post.storage = state.storage ∧ post.objects = state.objects) ∧
  (∀ (state : State), FfiTransition state (.exported (.address 0)) state) ∧
  (∀ (state : State) (address : Nat),
    FfiTransition state (.exported (.address address)) state) ∧
  (∀ {state : State} {origin : Origin} {token : Token} {stride : Stride}
      {start length : Nat}
      {authorized : Within { start := start, extent := length * stride.bytes }
        origin.userRange} {heapExtent : Nat},
    ¬ live state.locks token →
      ffiPartsRun state (.slice origin token stride start length authorized)
        heapExtent = .rejected .live)

private theorem ffi_rule : FfiRule := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro value
    exact ffiExport_cases value
  · intro state view elementBytes value h
    exact ffiAddr_exported_address h
  · intro state view heapExtent value h
    cases view with
    | pointer _ _ _ _ _ _ _ => simp [ffiPartsRun] at h
    | slice origin token stride start length authorized =>
        obtain ⟨hlive, hspan, hnonNull, haddr, hheap, hvalue⟩ :=
          ffiParts_success_conditions h
        exact ⟨origin, token, stride, start, length, authorized, rfl, hlive,
          hspan, hnonNull, haddr, hheap, hvalue⟩
    | reference _ _ _ _ _ => simp [ffiPartsRun] at h
  · intro state result post h
    exact ffi_transition_preserves_state h
  · intro state
    exact FfiTransition.nullValue state
  · intro state address
    exact FfiTransition.ptrCast state address
  · intro state origin token stride start length authorized heapExtent hnot
    exact ffiParts_requires_live hnot

end YianSafety
