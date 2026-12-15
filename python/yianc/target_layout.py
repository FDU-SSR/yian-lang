"""Target layout queries shared by semantic analysis and code generation."""

from __future__ import annotations

from collections.abc import Mapping

from llvmlite import ir

from yianc.analysis.const_eval import TargetLayout
from yianc.analysis.ty.context import TypeCtx
from yianc.codegen.llvm.base.module import apply_target
from yianc.codegen.llvm.base.types import LLTypeCtx


def target_layout_provider(
    type_ctx: TypeCtx, unit_names: Mapping[int, str], raw_pointers: bool
) -> TargetLayout:
    """Use the emitted module's exact ABI layout for compile-time layout queries."""
    module = ir.Module(name="yian.comptime.layout")
    apply_target(module)
    layout = LLTypeCtx(type_ctx, module, dict(unit_names), raw_pointers)
    return TargetLayout(size_of=layout.get_type_size, align_of=layout.get_type_alignment)
