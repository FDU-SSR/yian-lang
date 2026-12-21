module

import all YianSafety.Core.Safety

/-!
# Shared restricted absolute address and copy interval

Absolute addresses and copy intervals used by restricted copy, reallocation and
FFI contracts.  All declarations are private.
-/

namespace YianSafety

/-- Absolute address of the current position of a view. -/
private def View.absAddress (view : View) : Nat :=
  view.origin.base + view.rootOffset

/-- Byte interval touched by copying `byteCount` bytes at the view's current
absolute address. -/
private def memCopyRange (view : View) (byteCount : Nat) : ByteRange :=
  { start := view.absAddress, extent := byteCount }

/-- A range contained in one region and a range contained in a disjoint region
are disjoint; used to connect source/target origin separation to copy ranges. -/
private theorem memCopyRange_disjoint_of_within_disjoint
    {oldView newView : View} {copyBytes : Nat}
    {oldRegion newRegion : ByteRange}
    (hold : Within (memCopyRange oldView copyBytes) oldRegion)
    (hnew : Within (memCopyRange newView copyBytes) newRegion)
    (hdisj : ByteRange.disjoint oldRegion newRegion) :
    ByteRange.disjoint (memCopyRange oldView copyBytes)
      (memCopyRange newView copyBytes) := by
  simp only [ByteRange.disjoint, ByteRange.stop] at hdisj ⊢
  simp only [Within, ByteRange.stop] at hold hnew
  rcases hdisj with hz | hz | hle | hle <;> omega

end YianSafety
