module

import all YianSafety.Authority.Permission
import all YianSafety.Restricted.Views
import all YianSafety.Restricted.Copy
import all YianSafety.Restricted.Allocation
import all YianSafety.Restricted.Boundary
import all YianSafety.Restricted.Witness.Copy
import all YianSafety.Restricted.Witness.Allocation

/-!
# Restricted builtin contract index

Exhaustive mapping of the frontend `BuiltinKind` enum from
`YianSafety.Authority.Permission` to its admission class and concrete operation
contract.  There is no second builtin enumeration: every case names the
original constructor and an actual operation, success, rejection or
termination theorem.  Contract propositions are concise names for the
module-level operation results, not duplicated proofs.  All declarations are
private.
-/

namespace YianSafety

/-! ## Admission partition from Authority/Permission -/

private theorem builtin_partition_counts :
    unrestrictedKinds.length = 10 ∧ ffiKinds.length = 4 ∧
      restrictedKinds.length = 16 ∧ allBuiltinKinds.length = 30 ∧
      (∀ k : BuiltinKind, k ∈ allBuiltinKinds) := by
  rcases builtin_partition with ⟨hu, hf, hr, ha, hall, _⟩
  exact ⟨hu, hf, hr, ha, hall⟩

private theorem builtin_classification (k : BuiltinKind) :
    (k.isUnrestricted = true ↔ k ∈ unrestrictedKinds) ∧
      (k.isFfiBuiltin = true ↔ k ∈ ffiKinds) ∧
      (k.isRestricted = true ↔ k ∈ restrictedKinds) := by
  rcases builtin_partition with ⟨_, _, _, _, _, hflags, _⟩
  have h := hflags k
  exact ⟨h.2.2, h.2.1, h.1⟩

private theorem restricted_admitted_authorized {g : Graph} {p : Program}
    {occ : RawRestrictedOccurrence}
    (hcheck : checkProgram g p = .accepted)
    (ho : ProgramRestrictedOccurs p occ) :
    (permissionsOfUnit g occ.unit).restricted = true :=
  (accepted_authorized hcheck).restricted occ ho

private theorem ffi_admitted_authorized {g : Graph} {p : Program}
    {op : RawFfiOperation}
    (hcheck : checkProgram g p = .accepted)
    (hmem : op ∈ programFfiOperations p) :
    FfiAuthorized g p op :=
  (accepted_authorized hcheck).ffi ⟨op, hmem⟩

/-! ## Operation contract propositions -/

/-! ## Exhaustive classification and contract mapping -/

/-- Each original frontend builtin maps to its concrete contract proposition.
Ordinary static/format-transfer builtins only prove classification; Panic and
every restricted/FFI family name an operation rule. -/
private def kindRule : BuiltinKind → Prop
  | .SizeOf => True
  | .AlignOf => True
  | .Implements => True
  | .Append => True
  | .Write => True
  | .Print => True
  | .Println => True
  | .Eprint => True
  | .Eprintln => True
  | .Panic => PanicRule
  | .Undef => UndefRule
  | .Dangling => DanglingRule
  | .BitCast => BitCastRule
  | .Alloc => AllocRule
  | .Realloc => ReallocRule
  | .RuntimeFail => RuntimeFailRule
  | .AssumeInit => AssumeInitRule
  | .MemCopy => MemCopyRule
  | .SliceFromParts => SliceFromPartsRule
  | .SliceRange => SliceRangeRule
  | .SliceGetPtr => SliceGetPtrRule
  | .SliceGetLen => SliceGetLenRule
  | .StrFromParts => StrFromPartsRule
  | .StrGetPtr => SliceGetPtrRule
  | .StrGetLen => SliceGetLenRule
  | .ArgBytes => ArgBytesRule
  | .FfiAddr => FfiRule
  | .FfiParts => FfiRule
  | .FfiNull => FfiRule
  | .FfiPtrCast => FfiRule

private theorem kind_rule_total (k : BuiltinKind) : kindRule k := by
  cases k with
  | SizeOf => trivial
  | AlignOf => trivial
  | Implements => trivial
  | Append => trivial
  | Write => trivial
  | Print => trivial
  | Println => trivial
  | Eprint => trivial
  | Eprintln => trivial
  | Panic => exact panic_rule
  | Undef => exact undef_rule
  | Dangling => exact dangling_rule
  | BitCast => exact bit_cast_rule
  | Alloc => exact alloc_rule
  | Realloc => exact realloc_rule
  | RuntimeFail => exact runtime_fail_rule
  | AssumeInit => exact assume_init_rule
  | MemCopy => exact mem_copy_rule
  | SliceFromParts => exact slice_from_parts_rule
  | SliceRange => exact slice_range_rule
  | SliceGetPtr => exact slice_get_ptr_rule
  | SliceGetLen => exact slice_get_len_rule
  | StrFromParts => exact str_from_parts_rule
  | StrGetPtr => exact slice_get_ptr_rule
  | StrGetLen => exact slice_get_len_rule
  | ArgBytes => exact arg_bytes_rule
  | FfiAddr => exact ffi_rule
  | FfiParts => exact ffi_rule
  | FfiNull => exact ffi_rule
  | FfiPtrCast => exact ffi_rule

/-- The nine ordinary non-Panic builtins take the classification-only transfer
route; internal calls are checked separately and library behavior is left to E. -/
private theorem ordinary_non_panic_classification_only (k : BuiltinKind)
    (hu : k.isUnrestricted = true) (hne : k ≠ .Panic) : kindRule k := by
  cases k <;> simp_all [kindRule, BuiltinKind.isUnrestricted]

private theorem panic_termination_rule : kindRule .Panic := panic_rule

/-- The original enum is exhausted by the three admission classes, and each
kind carries its operation rule.  `Panic` is the only unrestricted kind with a
termination rule; the other nine unrestricted kinds explicitly take the
classification-only transfer route. -/
private theorem contracts_exhaustive (k : BuiltinKind) :
    ((k ∈ unrestrictedKinds ∨ k ∈ ffiKinds ∨ k ∈ restrictedKinds) ∧
      ¬ (k ∈ unrestrictedKinds ∧ k ∈ ffiKinds) ∧
      ¬ (k ∈ unrestrictedKinds ∧ k ∈ restrictedKinds) ∧
      ¬ (k ∈ ffiKinds ∧ k ∈ restrictedKinds)) ∧
      kindRule k := by
  rcases builtin_partition with ⟨_, _, _, _, _, _, hdisjoint⟩
  exact ⟨hdisjoint k, kind_rule_total k⟩

end YianSafety
