module

@[expose] public section
/-!
# Lock keys

Bounded lock keys and the increment step shared by heap lock-entry allocation and release.
-/

namespace YianSafety

/-- Largest lock key the runtime issues; matches `YIAN_HEAP_KEY_LIMIT` in `runtime/include/yian_rt.h`. -/
def KEY_LIMIT : Nat := 0xFFFFFFFE

/-- A lock key in `[0, KEY_LIMIT]`. -/
abbrev Key := Fin (KEY_LIMIT + 1)

/-- The key recorded after advancing `key`, or `none` when the key is already at the limit. -/
def advance (key : Key) : Option Key :=
  if h : key.val < KEY_LIMIT then
    some ⟨key.val + 1, Nat.succ_lt_succ h⟩
  else
    none

theorem advance_increases {key next : Key} (h : advance key = some next) :
    key.val < next.val := by
  by_cases hlt : key.val < KEY_LIMIT
  · simp only [advance, hlt, dite_true, Option.some.injEq] at h
    subst h
    exact Nat.lt_succ_self _
  · simp [advance, hlt] at h

theorem advance_eq_none_iff (key : Key) :
    advance key = none ↔ key.val = KEY_LIMIT := by
  by_cases hlt : key.val < KEY_LIMIT
  · simp only [advance, hlt, dite_true, Option.some_ne_none, false_iff]
    omega
  · have hle : key.val ≤ KEY_LIMIT := Nat.le_of_lt_succ key.isLt
    have hlim : key.val = KEY_LIMIT := by omega
    simp [advance, hlim]

/-- The key at the upper bound. -/
def limitKey : Key := ⟨KEY_LIMIT, by omega⟩

/-- The key immediately below the upper bound. -/
def predLimitKey : Key := ⟨KEY_LIMIT - 1, by omega⟩

theorem advance_pred_limit :
    advance predLimitKey = some limitKey := by
  have hlt : predLimitKey.val < KEY_LIMIT := by
    unfold predLimitKey
    exact Nat.sub_one_lt (by unfold KEY_LIMIT; decide)
  unfold advance
  rw [dite_eq_left hlt]
  congr 1

theorem advance_limit_none : advance limitKey = none := by
  unfold advance limitKey
  have hnot : ¬ KEY_LIMIT < KEY_LIMIT := by omega
  simp [hnot]

/-- Number of lock-table slots; matches `YIAN_LOCK_TABLE_SLOTS`. -/
def LOCK_TABLE_SLOTS : Nat := 2 ^ 26

/-- First heap lock-table slot index; matches `YIAN_HEAP_LOCK_BASE`. -/
def HEAP_LOCK_BASE : Nat := 2 ^ 20 + 2

/-- Number of heap lock-table slots. -/
def HEAP_SLOT_COUNT : Nat := LOCK_TABLE_SLOTS - HEAP_LOCK_BASE

/-- A heap lock-table slot index. -/
abbrev Slot := Fin HEAP_SLOT_COUNT

/-- Stored key of a heap slot and whether a live object currently owns it. -/
inductive SlotState where
  | free (key : Key)
  | inUse (key : Key)
  deriving DecidableEq

/-- Key currently stored in a heap slot. -/
def SlotState.key : SlotState → Key
  | .free key => key
  | .inUse key => key

/-- Credential carried by a pointer: a heap slot and the key issued for it. -/
structure HeapToken where
  slot : Slot
  key : Key
  deriving DecidableEq

/-- Heap lock-table state. -/
abbrev HeapLocks := Slot → SlotState

/-- Key stored in a never-issued heap slot, matching zero-initialized entries. -/
def firstKey : Key := ⟨0, Nat.succ_pos KEY_LIMIT⟩

/-- Initial heap lock state: every heap slot is free with key zero. -/
def initialHeapLocks : HeapLocks := fun _ => .free firstKey

/-- A credential is live when its slot's stored key equals the credential key. -/
def heapLive (locks : HeapLocks) (token : HeapToken) : Prop :=
  (locks token.slot).key = token.key

/-- Replace one heap slot's state, leaving every other slot unchanged. -/
def setSlot (locks : HeapLocks) (slot : Slot) (state : SlotState) : HeapLocks :=
  fun index => if index = slot then state else locks index

/-- Issue a credential for a free heap slot by advancing its stored key. -/
def issue (locks : HeapLocks) (slot : Slot) : Option (HeapLocks × HeapToken) :=
  match locks slot with
  | .free key =>
      match advance key with
      | some next =>
          some (setSlot locks slot (.inUse next), { slot := slot, key := next })
      | none => none
  | .inUse _ => none

/-- Retire a credential whose key matches the slot by advancing the slot key and freeing it. -/
def release (locks : HeapLocks) (token : HeapToken) : Option HeapLocks :=
  if (locks token.slot).key = token.key then
    match advance (locks token.slot).key with
    | some next => some (setSlot locks token.slot (.free next))
    | none => none
  else
    none

theorem issue_live {locks locks' : HeapLocks} {slot : Slot} {token : HeapToken}
    (h : issue locks slot = some (locks', token)) : heapLive locks' token := by
  cases hstate : locks slot with
  | free key =>
    cases hadv : advance key with
    | none => simp [issue, hstate, hadv] at h
    | some next =>
      simp only [issue, hstate, hadv] at h
      cases h
      simp [heapLive, SlotState.key, setSlot]
  | inUse key => simp [issue, hstate] at h

theorem issue_slot_key_gt {locks locks' : HeapLocks} {slot : Slot} {token : HeapToken}
    (h : issue locks slot = some (locks', token)) :
    (locks slot).key.val < (locks' slot).key.val := by
  cases hstate : locks slot with
  | free key =>
    cases hadv : advance key with
    | none => simp [issue, hstate, hadv] at h
    | some next =>
      simp only [issue, hstate, hadv] at h
      cases h
      simp only [SlotState.key, setSlot]
      exact advance_increases hadv
  | inUse key => simp [issue, hstate] at h

theorem issue_other_unchanged {locks locks' : HeapLocks} {slot other : Slot} {token : HeapToken}
    (h : issue locks slot = some (locks', token)) (hne : other ≠ slot) :
    locks' other = locks other := by
  cases hstate : locks slot with
  | free key =>
    cases hadv : advance key with
    | none => simp [issue, hstate, hadv] at h
    | some next =>
      simp only [issue, hstate, hadv] at h
      cases h
      simp [setSlot, hne]
  | inUse key => simp [issue, hstate] at h

theorem release_live {locks locks' : HeapLocks} {token : HeapToken}
    (h : release locks token = some locks') : heapLive locks token := by
  unfold release at h
  by_cases hkey : (locks token.slot).key = token.key
  · exact hkey
  · simp [hkey] at h

theorem release_slot_key_gt {locks locks' : HeapLocks} {token : HeapToken}
    (h : release locks token = some locks') :
    token.key.val < (locks' token.slot).key.val := by
  unfold release at h
  by_cases hkey : (locks token.slot).key = token.key
  · rw [ite_eq_left hkey] at h
    rw [hkey] at h
    cases hadv : advance token.key with
    | none => simp [hadv] at h
    | some next =>
      simp only [hadv] at h
      cases h
      simp only [SlotState.key, setSlot]
      exact advance_increases hadv
  · rw [ite_eq_right hkey] at h
    simp at h

theorem release_slot_key_increases {locks locks' : HeapLocks} {token : HeapToken}
    (h : release locks token = some locks') :
    (locks token.slot).key.val < (locks' token.slot).key.val := by
  have hlive := release_live h
  have hgt := release_slot_key_gt h
  rw [hlive]
  exact hgt

theorem release_old_not_live {locks locks' : HeapLocks} {token : HeapToken}
    (h : release locks token = some locks') : ¬ heapLive locks' token := by
  intro hlive
  have hval : (locks' token.slot).key.val = token.key.val := congrArg Fin.val hlive
  have hgt : token.key.val < (locks' token.slot).key.val := release_slot_key_gt h
  omega

theorem release_other_unchanged {locks locks' : HeapLocks} {token : HeapToken} {other : Slot}
    (h : release locks token = some locks') (hne : other ≠ token.slot) :
    locks' other = locks other := by
  unfold release at h
  by_cases hkey : (locks token.slot).key = token.key
  · rw [ite_eq_left hkey] at h
    cases hadv : advance (locks token.slot).key with
    | none => simp [hadv] at h
    | some next =>
      simp only [hadv] at h
      cases h
      simp [setSlot, hne]
  · rw [ite_eq_right hkey] at h
    simp at h

theorem issue_none_of_key_limit {locks : HeapLocks} {slot : Slot} {key : Key}
    (hslot : locks slot = .free key) (hlim : key.val = KEY_LIMIT) :
    issue locks slot = none := by
  have hadv : advance key = none := (advance_eq_none_iff key).2 hlim
  simp [issue, hslot, hadv]

theorem issue_none_of_no_free {locks : HeapLocks}
    (hbusy : ∀ slot, ∃ key, locks slot = .inUse key) :
    ∀ slot, issue locks slot = none := by
  intro slot
  obtain ⟨key, hkey⟩ := hbusy slot
  simp [issue, hkey]

/-- One successful heap lock-table step: issue at a slot or release a token. -/
def HeapStep (locks locks' : HeapLocks) : Prop :=
  (∃ slot token, issue locks slot = some (locks', token)) ∨
  (∃ token, release locks token = some locks')

/-- Zero or more successful heap lock-table steps. -/
inductive HeapSteps : HeapLocks → HeapLocks → Prop
  | refl (locks : HeapLocks) : HeapSteps locks locks
  | head {locks mid locks' : HeapLocks} :
      HeapStep locks mid → HeapSteps mid locks' → HeapSteps locks locks'

theorem heapStep_key_le {locks locks' : HeapLocks} (h : HeapStep locks locks') (slot : Slot) :
    (locks slot).key.val ≤ (locks' slot).key.val := by
  unfold HeapStep at h
  cases h with
  | inl hex =>
    obtain ⟨target, token, hissue⟩ := hex
    by_cases hslot : slot = target
    · subst hslot
      exact Nat.le_of_lt (issue_slot_key_gt hissue)
    · rw [issue_other_unchanged hissue hslot]
      exact Nat.le_refl _
  | inr hex =>
    obtain ⟨token, hrelease⟩ := hex
    by_cases hslot : slot = token.slot
    · subst hslot
      exact Nat.le_of_lt (release_slot_key_increases hrelease)
    · rw [release_other_unchanged hrelease hslot]
      exact Nat.le_refl _

theorem heapSteps_key_le {locks locks' : HeapLocks} (h : HeapSteps locks locks') (slot : Slot) :
    (locks slot).key.val ≤ (locks' slot).key.val := by
  induction h with
  | refl => exact Nat.le_refl _
  | head hstep hrest ih =>
      exact Nat.le_trans (heapStep_key_le hstep slot) ih

theorem retired_never_live {locks locks' : HeapLocks} {token : HeapToken}
    (hrel : release locks token = some locks')
    {locks'' : HeapLocks} (hsteps : HeapSteps locks' locks'') :
    ¬ heapLive locks'' token := by
  intro hlive
  have hgt : token.key.val < (locks' token.slot).key.val := release_slot_key_gt hrel
  have hmono : (locks' token.slot).key.val ≤ (locks'' token.slot).key.val :=
    heapSteps_key_le hsteps token.slot
  have heq : (locks'' token.slot).key.val = token.key.val := congrArg Fin.val hlive
  have hlt : token.key.val < token.key.val := by
    calc
      token.key.val < (locks' token.slot).key.val := hgt
      _ ≤ (locks'' token.slot).key.val := hmono
      _ = token.key.val := heq
  exact Nat.lt_irrefl _ hlt

/-- Number of frame lock slots; matches `YIAN_FRAME_LOCK_SLOTS`. -/
def FRAME_LOCK_SLOTS : Nat := 2 ^ 20

/-- A frame lock-slot index, equal to the frame depth when acquired. -/
abbrev FrameSlot := Fin FRAME_LOCK_SLOTS

/-- Number of currently allocated frame lock slots, in `[0, FRAME_LOCK_SLOTS]`. -/
abbrev FrameDepth := Fin (FRAME_LOCK_SLOTS + 1)

/-- Key stored in a frame lock slot, or the exit sentinel. -/
inductive FrameSlotState where
  | key (value : Key)
  | sentinel
  deriving DecidableEq

/-- Credential shared by all local addresses in one active frame. -/
structure FrameToken where
  depth : FrameSlot
  key : Key
  deriving DecidableEq

/-- Static constant lock slots. -/
inductive StaticSlot where
  | literal
  | env
  deriving DecidableEq

/-- Pointer credential over a heap, frame or static lock slot. -/
inductive Token where
  | heap (token : HeapToken)
  | frame (token : FrameToken)
  | static (slot : StaticSlot) (key : Key)
  deriving DecidableEq

/-- Complete lock state: heap slots, frame slots, active frame stack and frame key counter. -/
structure Locks where
  heap : HeapLocks
  frameSlots : FrameSlot → FrameSlotState
  frameStack : List (Option FrameToken)
  frameDepth : FrameDepth
  frameCounter : Key

/-- Static slots hold key zero permanently. -/
def staticKey : StaticSlot → Key
  | .literal => firstKey
  | .env => firstKey

/-- Initial lock state: free heap slots, zero-initialized frame slots, no active frames. -/
def initialLocks : Locks where
  heap := initialHeapLocks
  frameSlots := fun _ => .key firstKey
  frameStack := []
  frameDepth := ⟨0, Nat.succ_pos FRAME_LOCK_SLOTS⟩
  frameCounter := firstKey

/-- A frame credential is live when its word is nonzero and its depth slot stores its key. -/
def frameLive (locks : Locks) (token : FrameToken) : Prop :=
  (token.key.val ≠ 0 ∨ token.depth.val ≠ 0) ∧
    locks.frameSlots token.depth = .key token.key

/-- Replace one frame slot's state, leaving other depths unchanged. -/
def setFrameSlot (slots : FrameSlot → FrameSlotState) (depth : FrameSlot)
    (state : FrameSlotState) : FrameSlot → FrameSlotState :=
  fun index => if index = depth then state else slots index

/-- Active frame slots have distinct depths counting down to zero and hold live nonzero keys. -/
def FrameStackValid (slots : FrameSlot → FrameSlotState)
    (stack : List (Option FrameToken)) (depth : Nat) : Prop :=
  match stack with
  | [] => depth = 0
  | none :: rest => FrameStackValid slots rest depth
  | some token :: rest =>
      token.depth.val + 1 = depth ∧
      slots token.depth = .key token.key ∧
      0 < token.key.val ∧
      FrameStackValid slots rest token.depth.val

/-- The frame stack satisfies the depth, liveness and key-origin invariants. -/
def FrameStackInv (locks : Locks) : Prop :=
  FrameStackValid locks.frameSlots locks.frameStack locks.frameDepth.val

theorem frameStackValid_mem {slots : FrameSlot → FrameSlotState}
    {stack : List (Option FrameToken)} {depth : Nat} {token : FrameToken}
    (h : FrameStackValid slots stack depth) (hmem : some token ∈ stack) :
    slots token.depth = .key token.key ∧ 0 < token.key.val ∧
      token.depth.val < depth := by
  induction stack generalizing depth with
  | nil => simp at hmem
  | cons entry rest ih =>
    cases entry with
    | none =>
      simp only [FrameStackValid] at h
      simp only [List.mem_cons, Option.some_ne_none, false_or] at hmem
      exact ih h hmem
    | some entryToken =>
      simp only [FrameStackValid] at h
      rcases h with ⟨hdepth, hslot, hpos, hrest⟩
      rcases List.mem_cons.mp hmem with htop | htail
      · have htok : token = entryToken := Option.some.inj htop
        subst htok
        refine ⟨hslot, hpos, ?_⟩
        rw [← hdepth]
        exact Nat.lt_succ_self _
      · have hrec := ih hrest htail
        refine ⟨hrec.1, hrec.2.1, ?_⟩
        have hlt : token.depth.val < entryToken.depth.val := hrec.2.2
        omega

theorem frameStackValid_mem_frameLive {locks : Locks}
    (h : FrameStackInv locks) {token : FrameToken}
    (hmem : some token ∈ locks.frameStack) :
    frameLive locks token := by
  unfold FrameStackInv at h
  have hm := frameStackValid_mem h hmem
  unfold frameLive
  exact ⟨Or.inl (Nat.ne_of_gt hm.2.1), hm.1⟩

theorem frameStackValid_depth_unique {slots : FrameSlot → FrameSlotState}
    {stack : List (Option FrameToken)} {depth : Nat}
    (h : FrameStackValid slots stack depth) :
    ∀ {t1 t2 : FrameToken}, some t1 ∈ stack → some t2 ∈ stack →
      t1.depth.val = t2.depth.val → t1 = t2 := by
  induction stack generalizing depth with
  | nil => intro t1 t2 hm1 hm2; simp at hm1
  | cons entry rest ih =>
    cases entry with
    | none =>
      simp only [FrameStackValid] at h
      intro t1 t2 hm1 hm2 hd
      simp only [List.mem_cons, Option.some_ne_none, false_or] at hm1 hm2
      exact ih h hm1 hm2 hd
    | some entryToken =>
      simp only [FrameStackValid] at h
      rcases h with ⟨hdepth, hslot, hpos, hrest⟩
      intro t1 t2 hm1 hm2 hd
      rcases List.mem_cons.mp hm1 with h1 | h1
      · have ht1 : t1 = entryToken := Option.some.inj h1
        rcases List.mem_cons.mp hm2 with h2 | h2
        · have ht2 : t2 = entryToken := Option.some.inj h2
          exact ht1.trans ht2.symm
        · exfalso
          have hrec := frameStackValid_mem hrest h2
          have hlt : t2.depth.val < entryToken.depth.val := hrec.2.2
          rw [ht1] at hd
          omega
      · rcases List.mem_cons.mp hm2 with h2 | h2
        · exfalso
          have hrec := frameStackValid_mem hrest h1
          have hlt : t1.depth.val < entryToken.depth.val := hrec.2.2
          have ht2 : t2 = entryToken := Option.some.inj h2
          rw [ht2] at hd
          omega
        · exact ih hrest h1 h2 hd

theorem frameStackValid_setFrameSlot {slots : FrameSlot → FrameSlotState}
    {stack : List (Option FrameToken)} {depth : Nat}
    (h : FrameStackValid slots stack depth)
    (target : FrameSlot) (state : FrameSlotState) (htarget : depth ≤ target.val) :
    FrameStackValid (setFrameSlot slots target state) stack depth := by
  induction stack generalizing depth with
  | nil =>
    simp only [FrameStackValid] at h ⊢
    exact h
  | cons entry rest ih =>
    cases entry with
    | none =>
      simp only [FrameStackValid] at h ⊢
      exact ih h htarget
    | some token =>
      simp only [FrameStackValid] at h ⊢
      rcases h with ⟨hdepth, hslot, hpos, hrest⟩
      refine ⟨hdepth, ?_, hpos, ?_⟩
      · have hneVal : token.depth.val ≠ target.val := by omega
        have hne : token.depth ≠ target := fun he => hneVal (congrArg Fin.val he)
        simp [setFrameSlot, hne, hslot]
      · apply ih hrest
        omega

/-- A credential is live when its slot's stored key equals the credential key. -/
def live (locks : Locks) (token : Token) : Prop :=
  match token with
  | .heap token => heapLive locks.heap token
  | .frame token => frameLive locks token
  | .static slot key => staticKey slot = key

/-- Enter a new call frame; its frame lock is acquired on the first local address. -/
def enterFrame (locks : Locks) : Locks :=
  { locks with frameStack := none :: locks.frameStack }

/-- Acquire the current frame's shared credential, or reuse it after its first local address. -/
def acquireFrame (locks : Locks) : Option (Locks × FrameToken) :=
  match locks.frameStack with
  | [] => none
  | some token :: _ => some (locks, token)
  | none :: rest =>
      if hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS then
        match advance locks.frameCounter with
        | some next =>
            let depth : FrameSlot := ⟨locks.frameDepth.val, hdepth⟩
            let nextDepth : FrameDepth :=
              ⟨locks.frameDepth.val + 1, Nat.succ_lt_succ hdepth⟩
            let token : FrameToken := { depth := depth, key := next }
            let updated : Locks := {
              locks with
              frameSlots := setFrameSlot locks.frameSlots depth (.key next)
              frameStack := some token :: rest
              frameDepth := nextDepth
              frameCounter := next }
            some (updated, token)
        | none => none
      else
        none

/-- Exit the current frame, invalidating its shared frame slot with the sentinel. -/
def exitFrame (locks : Locks) : Option (Locks × Option FrameToken) :=
  match locks.frameStack with
  | [] => none
  | none :: rest => some ({ locks with frameStack := rest }, none)
  | some token :: rest =>
      let poppedDepth : FrameDepth :=
        ⟨token.depth.val, Nat.lt_trans token.depth.isLt (Nat.lt_succ_self FRAME_LOCK_SLOTS)⟩
      let updated : Locks := {
        locks with
        frameSlots := setFrameSlot locks.frameSlots token.depth .sentinel
        frameStack := rest
        frameDepth := poppedDepth }
      some (updated, some token)

theorem exitFrame_old_not_live {locks locks' : Locks} {token : FrameToken}
    (h : exitFrame locks = some (locks', some token)) : ¬ frameLive locks' token := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none => simp [hstack] at h
    | some popped =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      simp [frameLive, setFrameSlot]

theorem exitFrame_other_slot_unchanged {locks locks' : Locks} {token : FrameToken}
    (h : exitFrame locks = some (locks', some token)) {depth : FrameSlot}
    (hdiff : depth ≠ token.depth) :
    locks'.frameSlots depth = locks.frameSlots depth := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none => simp [hstack] at h
    | some popped =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      simp [setFrameSlot, hdiff]

theorem exitFrame_outer_live {locks locks' : Locks} {popped outer : FrameToken}
    (h : exitFrame locks = some (locks', some popped))
    (hdiff : outer.depth ≠ popped.depth) (hlive : frameLive locks outer) :
    frameLive locks' outer := by
  unfold frameLive at *
  rw [exitFrame_other_slot_unchanged h hdiff]
  exact hlive

theorem exitFrame_counter {locks locks' : Locks} {popped : Option FrameToken}
    (h : exitFrame locks = some (locks', popped)) :
    locks'.frameCounter = locks.frameCounter := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rfl
    | some token =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rfl

theorem acquireFrame_none_of_slot_limit {locks : Locks} {rest : List (Option FrameToken)}
    (hstack : locks.frameStack = none :: rest)
    (hdepth : locks.frameDepth.val = FRAME_LOCK_SLOTS) :
    acquireFrame locks = none := by
  simp [acquireFrame, hstack, hdepth]

theorem acquireFrame_none_of_key_limit {locks : Locks} {rest : List (Option FrameToken)}
    (hstack : locks.frameStack = none :: rest)
    (hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS)
    (hkey : locks.frameCounter.val = KEY_LIMIT) :
    acquireFrame locks = none := by
  have hadv : advance locks.frameCounter = none := (advance_eq_none_iff _).2 hkey
  simp [acquireFrame, hstack, hdepth, hadv]

theorem acquireFrame_new_depth {locks locks' : Locks} {rest : List (Option FrameToken)}
    {token : FrameToken}
    (hstack : locks.frameStack = none :: rest)
    (h : acquireFrame locks = some (locks', token)) :
    token.depth.val = locks.frameDepth.val := by
  unfold acquireFrame at h
  rw [hstack] at h
  dsimp only at h
  by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
  · rw [dite_eq_left hdepth] at h
    cases hadv : advance locks.frameCounter with
    | none => simp [hadv] at h
    | some next =>
      rw [hadv] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rfl
  · rw [dite_eq_right hdepth] at h
    simp at h

theorem exitFrame_depth {locks locks' : Locks} {token : FrameToken}
    (h : exitFrame locks = some (locks', some token)) :
    locks'.frameDepth.val = token.depth.val := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none => simp [hstack] at h
    | some popped =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rfl

theorem acquireFrame_new_live {locks locks' : Locks} {rest : List (Option FrameToken)}
    {token : FrameToken}
    (hstack : locks.frameStack = none :: rest)
    (h : acquireFrame locks = some (locks', token)) : frameLive locks' token := by
  unfold acquireFrame at h
  rw [hstack] at h
  dsimp only at h
  by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
  · rw [dite_eq_left hdepth] at h
    cases hadv : advance locks.frameCounter with
    | none => simp [hadv] at h
    | some next =>
      rw [hadv] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      have hpos : 0 < next.val :=
        Nat.lt_of_le_of_lt (Nat.zero_le locks.frameCounter.val) (advance_increases hadv)
      exact ⟨Or.inl (Nat.ne_of_gt hpos), by simp [setFrameSlot]⟩
  · rw [dite_eq_right hdepth] at h
    simp at h

theorem acquireFrame_new_key_pos {locks locks' : Locks} {rest : List (Option FrameToken)}
    {token : FrameToken}
    (hstack : locks.frameStack = none :: rest)
    (h : acquireFrame locks = some (locks', token)) : 0 < token.key.val := by
  unfold acquireFrame at h
  rw [hstack] at h
  dsimp only at h
  by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
  · rw [dite_eq_left hdepth] at h
    cases hadv : advance locks.frameCounter with
    | none => simp [hadv] at h
    | some next =>
      rw [hadv] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      exact Nat.lt_of_le_of_lt (Nat.zero_le locks.frameCounter.val) (advance_increases hadv)
  · rw [dite_eq_right hdepth] at h
    simp at h

theorem initialLocks_stackInv : FrameStackInv initialLocks := by
  unfold FrameStackInv initialLocks FrameStackValid
  rfl

theorem enterFrame_stackInv {locks : Locks} (hinv : FrameStackInv locks) :
    FrameStackInv (enterFrame locks) := by
  unfold FrameStackInv at *
  unfold enterFrame
  dsimp only
  exact hinv

theorem acquireFrame_stackInv {locks locks' : Locks} {token : FrameToken}
    (hinv : FrameStackInv locks)
    (h : acquireFrame locks = some (locks', token)) :
    FrameStackInv locks' := by
  unfold FrameStackInv at *
  unfold acquireFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | some existing =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      exact hinv
    | none =>
      rw [hstack] at h
      dsimp only at h
      by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
      · rw [dite_eq_left hdepth] at h
        cases hadv : advance locks.frameCounter with
        | none => simp [hadv] at h
        | some next =>
          rw [hadv] at h
          dsimp only at h
          have hp := Option.some.inj h
          cases hp
          have hrest : FrameStackValid locks.frameSlots rest locks.frameDepth.val := by
            rw [hstack] at hinv
            simp only [FrameStackValid] at hinv
            exact hinv
          have hpos : 0 < next.val :=
            Nat.lt_of_le_of_lt (Nat.zero_le _) (advance_increases hadv)
          simp only [FrameStackValid]
          refine ⟨trivial, ?_, hpos, ?_⟩
          · simp [setFrameSlot]
          · exact frameStackValid_setFrameSlot hrest ⟨locks.frameDepth.val, hdepth⟩ (.key next)
              (Nat.le_refl _)
      · rw [dite_eq_right hdepth] at h
        simp at h

theorem exitFrame_stackInv {locks locks' : Locks} {popped : Option FrameToken}
    (hinv : FrameStackInv locks)
    (h : exitFrame locks = some (locks', popped)) :
    FrameStackInv locks' := by
  unfold FrameStackInv at *
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rw [hstack] at hinv
      simpa only [FrameStackValid] using hinv
    | some token =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      rw [hstack] at hinv
      simp only [FrameStackValid] at hinv
      rcases hinv with ⟨hdepth, hslot, hpos, hrest⟩
      exact frameStackValid_setFrameSlot hrest token.depth .sentinel (Nat.le_refl _)

/-- Every key stored in a frame slot is at most the global frame key counter. -/
def FrameKeysBound (locks : Locks) : Prop :=
  ∀ (depth : FrameSlot) (key : Key),
    locks.frameSlots depth = .key key → key.val ≤ locks.frameCounter.val

theorem initialLocks_keysBound : FrameKeysBound initialLocks := by
  unfold FrameKeysBound initialLocks
  intro depth key hkey
  simp only [FrameSlotState.key.injEq] at hkey
  subst hkey
  exact Nat.le_refl _

theorem enterFrame_keysBound {locks : Locks} (hbound : FrameKeysBound locks) :
    FrameKeysBound (enterFrame locks) := by
  unfold FrameKeysBound at *
  intro depth key hkey
  exact hbound depth key hkey

theorem acquireFrame_keysBound {locks locks' : Locks} {token : FrameToken}
    (hbound : FrameKeysBound locks)
    (h : acquireFrame locks = some (locks', token)) :
    FrameKeysBound locks' := by
  unfold FrameKeysBound at *
  unfold acquireFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | some existing =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      exact hbound
    | none =>
      rw [hstack] at h
      dsimp only at h
      by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
      · rw [dite_eq_left hdepth] at h
        cases hadv : advance locks.frameCounter with
        | none => simp [hadv] at h
        | some next =>
          rw [hadv] at h
          dsimp only at h
          have hp := Option.some.inj h
          cases hp
          intro depth key hkey
          by_cases hsame : depth = ⟨locks.frameDepth.val, hdepth⟩
          · rw [hsame] at hkey
            simp only [setFrameSlot, ite_true, FrameSlotState.key.injEq] at hkey
            rw [hkey]
            exact Nat.le_refl _
          · simp only [setFrameSlot, hsame, ite_false] at hkey
            exact Nat.le_trans (hbound depth key hkey) (Nat.le_of_lt (advance_increases hadv))
      · rw [dite_eq_right hdepth] at h
        simp at h

theorem exitFrame_keysBound {locks locks' : Locks} {popped : Option FrameToken}
    (hbound : FrameKeysBound locks)
    (h : exitFrame locks = some (locks', popped)) :
    FrameKeysBound locks' := by
  unfold FrameKeysBound at *
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      exact hbound
    | some token =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      intro depth key hkey
      by_cases hsame : depth = token.depth
      · rw [hsame] at hkey
        simp [setFrameSlot] at hkey
      · simp only [setFrameSlot, hsame, ite_false] at hkey
        exact hbound depth key hkey

/-- One successful frame operation: enter, acquire, or exit. -/
def FrameStep (locks locks' : Locks) : Prop :=
  locks' = enterFrame locks ∨
  (∃ token, acquireFrame locks = some (locks', token)) ∨
  (∃ popped, exitFrame locks = some (locks', popped))

/-- Zero or more successful frame operations. -/
inductive FrameSteps : Locks → Locks → Prop
  | refl (locks : Locks) : FrameSteps locks locks
  | head {locks mid locks' : Locks} :
      FrameStep locks mid → FrameSteps mid locks' → FrameSteps locks locks'

theorem frameStep_counter_le {locks locks' : Locks} (h : FrameStep locks locks') :
    locks.frameCounter.val ≤ locks'.frameCounter.val := by
  unfold FrameStep at h
  cases h with
  | inl hent =>
    subst hent
    exact Nat.le_refl _
  | inr hrest =>
    cases hrest with
    | inl hacq =>
      obtain ⟨token, hstep⟩ := hacq
      unfold acquireFrame at hstep
      cases hstack : locks.frameStack with
      | nil => simp [hstack] at hstep
      | cons entry rest =>
        cases entry with
        | some existing =>
          rw [hstack] at hstep
          dsimp only at hstep
          have hp := Option.some.inj hstep
          cases hp
          exact Nat.le_refl _
        | none =>
          rw [hstack] at hstep
          dsimp only at hstep
          by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
          · rw [dite_eq_left hdepth] at hstep
            cases hadv : advance locks.frameCounter with
            | none => simp [hadv] at hstep
            | some next =>
              rw [hadv] at hstep
              dsimp only at hstep
              have hp := Option.some.inj hstep
              cases hp
              exact Nat.le_of_lt (advance_increases hadv)
          · rw [dite_eq_right hdepth] at hstep
            simp at hstep
    | inr hexit =>
      obtain ⟨popped, hstep⟩ := hexit
      unfold exitFrame at hstep
      cases hstack : locks.frameStack with
      | nil => simp [hstack] at hstep
      | cons entry rest =>
        cases entry with
        | none =>
          rw [hstack] at hstep
          dsimp only at hstep
          have hp := Option.some.inj hstep
          cases hp
          exact Nat.le_refl _
        | some token =>
          rw [hstack] at hstep
          dsimp only at hstep
          have hp := Option.some.inj hstep
          cases hp
          exact Nat.le_refl _

theorem frameStep_keysBound {locks locks' : Locks} (hstep : FrameStep locks locks')
    (hbound : FrameKeysBound locks) : FrameKeysBound locks' := by
  unfold FrameStep at hstep
  cases hstep with
  | inl hent =>
    subst hent
    exact enterFrame_keysBound hbound
  | inr hrest =>
    cases hrest with
    | inl hacq =>
      obtain ⟨token, h⟩ := hacq
      exact acquireFrame_keysBound hbound h
    | inr hexit =>
      obtain ⟨popped, h⟩ := hexit
      exact exitFrame_keysBound hbound h

theorem frameSteps_counter_le {locks locks' : Locks} (h : FrameSteps locks locks') :
    locks.frameCounter.val ≤ locks'.frameCounter.val := by
  induction h with
  | refl => exact Nat.le_refl _
  | head hstep hrest ih =>
      exact Nat.le_trans (frameStep_counter_le hstep) ih

theorem frameSteps_keysBound {locks locks' : Locks} (h : FrameSteps locks locks')
    (hbound : FrameKeysBound locks) : FrameKeysBound locks' := by
  induction h with
  | refl => exact hbound
  | head hstep hrest ih =>
      exact ih (frameStep_keysBound hstep hbound)

/-- Reachable frame-state invariant: key bounds plus the frame-stack invariant. -/
def FrameInv (locks : Locks) : Prop :=
  FrameKeysBound locks ∧ FrameStackInv locks

theorem initialLocks_frameInv : FrameInv initialLocks :=
  ⟨initialLocks_keysBound, initialLocks_stackInv⟩

theorem frameStep_stackInv {locks locks' : Locks} (hstep : FrameStep locks locks')
    (hinv : FrameStackInv locks) : FrameStackInv locks' := by
  unfold FrameStep at hstep
  cases hstep with
  | inl hent =>
    subst hent
    exact enterFrame_stackInv hinv
  | inr hrest =>
    cases hrest with
    | inl hacq =>
      obtain ⟨token, h⟩ := hacq
      exact acquireFrame_stackInv hinv h
    | inr hexit =>
      obtain ⟨popped, h⟩ := hexit
      exact exitFrame_stackInv hinv h

theorem frameStep_frameInv {locks locks' : Locks} (hstep : FrameStep locks locks')
    (hinv : FrameInv locks) : FrameInv locks' :=
  ⟨frameStep_keysBound hstep hinv.1, frameStep_stackInv hstep hinv.2⟩

theorem frameSteps_frameInv {locks locks' : Locks} (h : FrameSteps locks locks')
    (hinv : FrameInv locks) : FrameInv locks' := by
  induction h with
  | refl => exact hinv
  | head hstep hrest ih =>
      exact ih (frameStep_frameInv hstep hinv)

theorem reachable_frameInv {locks : Locks} (h : FrameSteps initialLocks locks) :
    FrameInv locks :=
  frameSteps_frameInv h initialLocks_frameInv

theorem frameStep_retired {locks locks' : Locks} {token : FrameToken}
    (hstep : FrameStep locks locks')
    (hkey : token.key.val ≤ locks.frameCounter.val)
    (hnot : ¬ frameLive locks token) :
    token.key.val ≤ locks'.frameCounter.val ∧ ¬ frameLive locks' token := by
  unfold FrameStep at hstep
  cases hstep with
  | inl hent =>
    subst hent
    exact ⟨hkey, by simpa [frameLive, enterFrame] using hnot⟩
  | inr hrest =>
    cases hrest with
    | inl hacq =>
      obtain ⟨tok, h⟩ := hacq
      unfold acquireFrame at h
      cases hstack : locks.frameStack with
      | nil => simp [hstack] at h
      | cons entry rest =>
        cases entry with
        | some existing =>
          rw [hstack] at h
          dsimp only at h
          have hp := Option.some.inj h
          cases hp
          exact ⟨hkey, hnot⟩
        | none =>
          rw [hstack] at h
          dsimp only at h
          by_cases hdepth : locks.frameDepth.val < FRAME_LOCK_SLOTS
          · rw [dite_eq_left hdepth] at h
            cases hadv : advance locks.frameCounter with
            | none => simp [hadv] at h
            | some next =>
              rw [hadv] at h
              dsimp only at h
              have hp := Option.some.inj h
              cases hp
              constructor
              · exact Nat.le_trans hkey (Nat.le_of_lt (advance_increases hadv))
              · intro hlive
                unfold frameLive at hlive hnot
                by_cases hsame : token.depth = ⟨locks.frameDepth.val, hdepth⟩
                · rw [hsame] at hlive
                  have hslot := hlive.2
                  simp only [setFrameSlot, ite_true, FrameSlotState.key.injEq] at hslot
                  have hlt : token.key.val < next.val :=
                    Nat.lt_of_le_of_lt hkey (advance_increases hadv)
                  rw [hslot] at hlt
                  exact (Nat.lt_irrefl _) hlt
                · simp only [setFrameSlot, hsame, ite_false] at hlive
                  exact hnot hlive
          · rw [dite_eq_right hdepth] at h
            simp at h
    | inr hexit =>
      obtain ⟨popped, h⟩ := hexit
      unfold exitFrame at h
      cases hstack : locks.frameStack with
      | nil => simp [hstack] at h
      | cons entry rest =>
        cases entry with
        | none =>
          rw [hstack] at h
          dsimp only at h
          have hp := Option.some.inj h
          cases hp
          exact ⟨hkey, hnot⟩
        | some poppedToken =>
          rw [hstack] at h
          dsimp only at h
          have hp := Option.some.inj h
          cases hp
          constructor
          · exact hkey
          · intro hlive
            unfold frameLive at hlive hnot
            by_cases hsame : token.depth = poppedToken.depth
            · rw [hsame] at hlive
              simp [setFrameSlot] at hlive
            · simp only [setFrameSlot, hsame, ite_false] at hlive
              exact hnot hlive

theorem frameSteps_retired {locks locks' : Locks} {token : FrameToken}
    (h : FrameSteps locks locks')
    (hkey : token.key.val ≤ locks.frameCounter.val)
    (hnot : ¬ frameLive locks token) :
    token.key.val ≤ locks'.frameCounter.val ∧ ¬ frameLive locks' token := by
  induction h with
  | refl => exact ⟨hkey, hnot⟩
  | head hstep hrest ih =>
      have hmid := frameStep_retired hstep hkey hnot
      exact ih hmid.1 hmid.2

theorem exitFrame_retired_never_live {locks locks1 locks2 : Locks} {token : FrameToken}
    (hlive : frameLive locks token)
    (hbound : FrameKeysBound locks)
    (hexit : exitFrame locks = some (locks1, some token))
    (hsteps : FrameSteps locks1 locks2) :
    ¬ frameLive locks2 token := by
  have hkey : token.key.val ≤ locks1.frameCounter.val := by
    have hboundKey : token.key.val ≤ locks.frameCounter.val :=
      hbound token.depth token.key hlive.2
    rw [exitFrame_counter hexit]
    exact hboundKey
  have hnot : ¬ frameLive locks1 token := exitFrame_old_not_live hexit
  exact (frameSteps_retired hsteps hkey hnot).2

theorem exitFrame_stack_some {locks locks' : Locks} {token : FrameToken}
    (h : exitFrame locks = some (locks', some token)) :
    ∃ rest, locks.frameStack = some token :: rest := by
  unfold exitFrame at h
  cases hstack : locks.frameStack with
  | nil => simp [hstack] at h
  | cons entry rest =>
    cases entry with
    | none => simp [hstack] at h
    | some popped =>
      rw [hstack] at h
      dsimp only at h
      have hp := Option.some.inj h
      cases hp
      exact ⟨rest, rfl⟩

theorem frameStack_live_of_reachable {locks : Locks}
    (hreach : FrameSteps initialLocks locks) {token : FrameToken}
    (hmem : some token ∈ locks.frameStack) : frameLive locks token :=
  frameStackValid_mem_frameLive (reachable_frameInv hreach).2 hmem

theorem frameStack_key_pos_of_reachable {locks : Locks}
    (hreach : FrameSteps initialLocks locks) {token : FrameToken}
    (hmem : some token ∈ locks.frameStack) : 0 < token.key.val := by
  have hinv := (reachable_frameInv hreach).2
  unfold FrameStackInv at hinv
  exact (frameStackValid_mem hinv hmem).2.1

theorem frameStack_depths_distinct_of_reachable {locks : Locks}
    (hreach : FrameSteps initialLocks locks) {t1 t2 : FrameToken}
    (h1 : some t1 ∈ locks.frameStack) (h2 : some t2 ∈ locks.frameStack)
    (hne : t1 ≠ t2) : t1.depth ≠ t2.depth := by
  intro hdepth
  have hinv := (reachable_frameInv hreach).2
  unfold FrameStackInv at hinv
  exact hne (frameStackValid_depth_unique hinv h1 h2 (congrArg Fin.val hdepth))

theorem exitFrame_outer_live_of_reachable {locks locks' : Locks}
    (hreach : FrameSteps initialLocks locks) {popped outer : FrameToken}
    (hexit : exitFrame locks = some (locks', some popped))
    (houterMem : some outer ∈ locks.frameStack) (hne : outer ≠ popped) :
    frameLive locks' outer := by
  obtain ⟨rest, hstack⟩ := exitFrame_stack_some hexit
  have houterRest : some outer ∈ rest := by
    rw [hstack] at houterMem
    rcases List.mem_cons.mp houterMem with htop | htail
    · exfalso
      exact hne (Option.some.inj htop)
    · exact htail
  have hrestValid : FrameStackValid locks.frameSlots rest popped.depth.val := by
    have hinv := (reachable_frameInv hreach).2
    unfold FrameStackInv at hinv
    rw [hstack] at hinv
    simp only [FrameStackValid] at hinv
    exact hinv.2.2.2
  have hmemOuter := frameStackValid_mem hrestValid houterRest
  have hlive : frameLive locks outer :=
    ⟨Or.inl (Nat.ne_of_gt hmemOuter.2.1), hmemOuter.1⟩
  have hdiff : outer.depth ≠ popped.depth := by
    intro hdepth
    have hval := congrArg Fin.val hdepth
    have hlt := hmemOuter.2.2
    omega
  exact exitFrame_outer_live hexit hdiff hlive

theorem exitFrame_retired_never_live_of_reachable {locks locks1 locks2 : Locks}
    {token : FrameToken}
    (hreach : FrameSteps initialLocks locks)
    (hexit : exitFrame locks = some (locks1, some token))
    (hsteps : FrameSteps locks1 locks2) :
    ¬ frameLive locks2 token := by
  have hinv := reachable_frameInv hreach
  obtain ⟨rest, hstack⟩ := exitFrame_stack_some hexit
  have hlive : frameLive locks token := by
    apply frameStackValid_mem_frameLive hinv.2
    rw [hstack]
    simp
  exact exitFrame_retired_never_live hlive hinv.1 hexit hsteps

theorem exitFrame_reenter_not_live_of_reachable {locks locks1 locks2 : Locks}
    {old new : FrameToken}
    (hreach : FrameSteps initialLocks locks)
    (hexit : exitFrame locks = some (locks1, some old))
    (hacq : acquireFrame (enterFrame locks1) = some (locks2, new)) :
    ¬ frameLive locks2 old := by
  apply exitFrame_retired_never_live_of_reachable hreach hexit
  apply FrameSteps.head
  · exact Or.inl rfl
  · apply FrameSteps.head
    · exact Or.inr (Or.inl ⟨new, hacq⟩)
    · exact FrameSteps.refl locks2

theorem exitFrame_reenter_not_live {locks locks1 locks2 : Locks} {old new : FrameToken}
    (hlive : frameLive locks old)
    (hbound : FrameKeysBound locks)
    (hexit : exitFrame locks = some (locks1, some old))
    (hacq : acquireFrame (enterFrame locks1) = some (locks2, new)) :
    ¬ frameLive locks2 old := by
  apply exitFrame_retired_never_live hlive hbound hexit
  apply FrameSteps.head
  · exact Or.inl rfl
  · apply FrameSteps.head
    · exact Or.inr (Or.inl ⟨new, hacq⟩)
    · exact FrameSteps.refl locks2

theorem exitFrame_reenter_same_depth {locks locks1 locks2 : Locks} {old new : FrameToken}
    (hexit : exitFrame locks = some (locks1, some old))
    (hacq : acquireFrame (enterFrame locks1) = some (locks2, new)) :
    new.depth.val = old.depth.val := by
  have hnew := acquireFrame_new_depth (locks := enterFrame locks1)
    (rest := locks1.frameStack) rfl hacq
  have hsame : (enterFrame locks1).frameDepth.val = locks1.frameDepth.val := rfl
  exact hnew.trans (hsame.trans (exitFrame_depth hexit))

theorem frameLive_zero_word_false (locks : Locks) (token : FrameToken)
    (hkey : token.key.val = 0) (hdepth : token.depth.val = 0) :
    ¬ frameLive locks token := by
  intro hlive
  rcases hlive.1 with hk | hd
  · exact hk hkey
  · exact hd hdepth

theorem static_live (locks : Locks) (slot : StaticSlot) :
    live locks (.static slot firstKey) := by
  cases slot <;> simp [live, staticKey, firstKey]

end YianSafety
