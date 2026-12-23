"""Contextual conversion shapes used by call matching and HIR lowering."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum, auto
from typing import TYPE_CHECKING

from yianc.analysis.error import AnalysisError
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.type_ops import can_type_literal
from yianc.analysis.unit import hir as HIR
from yianc.analysis.unit.hir_traversal import HirVisitor
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.parse.operator import UnaryOperator

if TYPE_CHECKING:
    from yianc.analysis.ty.context import DerefLoad, LookupResult, TypeCtx


class __LoopExits(HirVisitor):
    def __init__(self) -> None:
        self.exits: list[HIR.Break] = []

    def enter_expr(self, expr: HIR.Expr) -> bool:
        if isinstance(expr, HIR.Break):
            self.exits.append(expr)
        return not isinstance(expr, HIR.Loop)


def loop_exits(body: HIR.Block) -> list[HIR.Break]:
    collector = __LoopExits()
    collector.visit_expr(body)
    return collector.exits


def result_sites(expr: HIR.ControlFlow) -> list[HIR.Block | HIR.Break]:
    """Only the tails or exits that supply this expression's result."""
    if isinstance(expr, HIR.Block):
        return [expr]
    if isinstance(expr, HIR.If):
        return [expr.then_branch, expr.else_branch] if expr.else_branch is not None else []
    if isinstance(expr, HIR.Match):
        return [arm.body for arm in expr.arms]
    return list(loop_exits(expr.body))


def result_value(site: HIR.Block | HIR.Break) -> HIR.Expr | None:
    if isinstance(site, HIR.Break):
        return site.value
    return site.stmts[-1] if site.stmts else None


def needs_context(ctx: TypeCtx, expr: HIR.Expr) -> bool:
    if isinstance(expr, (HIR.Array, HIR.ArrayRepeat)):
        return expr.element_type == ctx.contextual_element_id
    return isinstance(expr, HIR.Tuple | HIR.ControlFlow) and expr.type_id == ctx.contextual_element_id


def aggregate_elements(ctx: TypeCtx, expr: HIR.Expr, expected: int) -> list[tuple[HIR.Expr, int]] | None:
    """Pair the children of an aggregate constructor with their contextual types."""
    target = ctx[expected]
    if isinstance(expr, HIR.Tuple) and isinstance(target, Type.TupleType):
        if len(expr.field_values) != len(target.element_types):
            raise AnalysisError("Tuple element count does not match the expected type", expr.span)
        return list(zip(expr.field_values, target.element_types))
    if isinstance(expr, (HIR.Array, HIR.ArrayRepeat)) and isinstance(target, Type.ArrayType):
        source = ctx[expr.type_id]
        assert isinstance(source, Type.ArrayType)
        if not isinstance(ctx[target.length], Type.ConstGenericType) and source.length != target.length:
            raise AnalysisError("Array length does not match the expected type", expr.span)
        elements = expr.elements if isinstance(expr, HIR.Array) else [expr.element]
        return [(element, target.element_type) for element in elements]
    return None


class Conversion(Enum):
    IDENTITY = auto()
    LITERAL = auto()
    ARRAY_DECAY = auto()
    ARRAY_VIEW = auto()
    TIERED_VIEW = auto()
    RAW_POINTER_TO_SLICE = auto()
    AGGREGATE = auto()
    CONTROL_FLOW = auto()
    ADDRESS = auto()
    DEREF = auto()
    TRAIT_OBJECT = auto()


def view_conversions(ctx: TypeCtx, actual: int) -> tuple[tuple[int, Conversion], ...]:
    """Describe the view types of a source, including a raw-mode rejection."""
    source = ctx[actual]
    if isinstance(source, Type.ArrayType):
        return ((ctx.alloc_pointer(source.element_type), Conversion.ARRAY_DECAY),)
    if isinstance(source, (Type.PointerType, Type.RefType)):
        pointee = ctx[source.pointee_type]
        choices: list[tuple[int, Conversion]] = []
        if isinstance(pointee, Type.ArrayType):
            choices.append((ctx.alloc_pointer(pointee.element_type), Conversion.ARRAY_VIEW))
            choices.append((ctx.alloc_slice(pointee.element_type), Conversion.ARRAY_VIEW))
        if isinstance(source, Type.PointerType):
            kind = Conversion.RAW_POINTER_TO_SLICE if ctx.raw_pointers else Conversion.TIERED_VIEW
            choices.append((ctx.alloc_slice(source.pointee_type), kind))
            if not isinstance(pointee, Type.TraitType):
                choices.append((ctx.alloc_ref(source.pointee_type), Conversion.TIERED_VIEW))
        return tuple(choices)
    if isinstance(source, Type.SliceType):
        return ((ctx.alloc_ref(source.element_type), Conversion.TIERED_VIEW),)
    return ()


def direct_conversion(ctx: TypeCtx, actual: int, expected: int) -> Conversion | None:
    """Classify a source and target without inspecting or mutating expression nodes."""
    if actual == expected or actual == ctx.never_id:
        return Conversion.IDENTITY
    if can_type_literal(ctx, actual, expected):
        return Conversion.LITERAL
    if not isinstance(ctx[expected], (Type.PointerType, Type.SliceType, Type.RefType)):
        return None
    return next((kind for target, kind in view_conversions(ctx, actual) if target == expected), None)


def raw_pointer_slice_error(ctx: TypeCtx, actual: int, expected: int, span: SrcSpan) -> AnalysisError:
    return AnalysisError(
        f"cannot coerce '{ctx.get_name(actual)}' to '{ctx.get_name(expected)}' in raw pointer mode; "
        "implicit pointer-to-slice conversion is not supported",
        span,
    )


@dataclass(frozen=True, slots=True)
class ConversionPlan:
    """A checked conversion. Only lowering commits its calls and result types."""

    source: HIR.Expr
    target: int
    kind: Conversion
    children: tuple[ConversionPlan, ...] = ()
    steps: tuple[DerefLoad | LookupResult, ...] = ()
    methods: tuple[int, ...] = ()

    def uses_view(self) -> bool:
        if self.kind in (Conversion.AGGREGATE, Conversion.CONTROL_FLOW):
            return any(child.uses_view() for child in self.children)
        return self.kind not in (Conversion.IDENTITY, Conversion.LITERAL, Conversion.DEREF)


def plan_conversion(ctx: TypeCtx, expr: HIR.Expr, expected: int, *, allow_contextual: bool = True) -> ConversionPlan:
    """Match a solved target without changing HIR.

    Method lookup tries type matches first. Rebuilding a pointer address
    and searching a dereference chain belong to the contextual pass.
    """
    actual = expr.type_id
    if actual == ctx.never_id or (actual == expected and not isinstance(expr, HIR.Aggregate | HIR.ControlFlow)):
        return ConversionPlan(expr, expected, Conversion.IDENTITY)

    if isinstance(expr, HIR.ControlFlow) and actual != ctx.void_id:
        results: list[ConversionPlan] = []
        for site in result_sites(expr):
            value = result_value(site)
            if value is None:
                raise AnalysisError("expected a value on every result path", site.span)
            results.append(plan_conversion(ctx, value, expected, allow_contextual=allow_contextual))
        return ConversionPlan(expr, expected, Conversion.CONTROL_FLOW, tuple(results))

    elements = aggregate_elements(ctx, expr, expected)
    if elements is not None:
        children = tuple(plan_conversion(ctx, value, target, allow_contextual=allow_contextual) for value, target in elements)
        return ConversionPlan(expr, expected, Conversion.AGGREGATE, children)
    if needs_context(ctx, expr):
        raise AnalysisError("aggregate literal requires a contextual type", expr.span)

    kind = direct_conversion(ctx, actual, expected)
    if kind == Conversion.RAW_POINTER_TO_SLICE:
        raise raw_pointer_slice_error(ctx, actual, expected, expr.span)
    if kind == Conversion.LITERAL:
        if isinstance(expr, (HIR.IntLiteral, HIR.FloatLiteral)):
            return ConversionPlan(expr, expected, kind)
        if isinstance(expr, (HIR.Unary, HIR.Binary)):
            operands = (expr.operand,) if isinstance(expr, HIR.Unary) else (expr.left, expr.right)
            children = tuple(plan_conversion(ctx, value, expected, allow_contextual=allow_contextual) for value in operands)
            return ConversionPlan(expr, expected, kind, children)
    elif kind == Conversion.ARRAY_DECAY and isinstance(expr, (HIR.Array, HIR.ArrayRepeat)):
        array = plan_conversion(ctx, expr, actual, allow_contextual=allow_contextual)
        return ConversionPlan(expr, expected, kind, (array,))
    elif kind is not None:
        return ConversionPlan(expr, expected, kind)

    target = ctx[expected]
    if isinstance(target, Type.TraitObjectType):
        return __trait_conversion(ctx, expr, target)

    # Only a fresh address can materialize a converted operand. Loading a
    # stored pointer never changes the representation of its pointee.
    if (
        isinstance(expr, HIR.Unary) and expr.op == UnaryOperator.AddrOf
        and isinstance(target, (Type.PointerType, Type.RefType))
        and expr.operand.type_id != target.pointee_type
        and (allow_contextual or isinstance(target, Type.RefType))
    ):
        operand = expr.operand
        if (
            isinstance(target, Type.RefType) or isinstance(operand, HIR.Aggregate)
            or direct_conversion(ctx, operand.type_id, target.pointee_type) is not None
        ):
            child = plan_conversion(
                ctx, operand, target.pointee_type, allow_contextual=allow_contextual and isinstance(target, Type.RefType),
            )
            return ConversionPlan(expr, expected, Conversion.ADDRESS, (child,))

    if allow_contextual:
        path = ctx.contextual_deref_path(actual, expected, expr.span)
        if path:
            return ConversionPlan(expr, expected, Conversion.DEREF, steps=tuple(path))
    raise AnalysisError(f"Expected type '{ctx.get_name(expected)}' but got '{ctx.get_name(actual)}'", expr.span)


def __trait_conversion(ctx: TypeCtx, expr: HIR.Expr, target: Type.TraitObjectType) -> ConversionPlan:
    expr_ty = ctx[expr.type_id]
    trait_type_id = target.trait_type_id
    expected = target.type_id
    ctx.check_trait_object_safe(trait_type_id, expr.span)
    if not isinstance(expr_ty, (Type.PointerType, Type.RefType)):
        raise AnalysisError(
            f"trait object '{ctx.get_name(expected)}' requires a concrete pointer or reference, "
            f"got '{ctx.get_name(expr.type_id)}'",
            expr.span,
        )
    concrete_type_id = expr_ty.pointee_type
    if isinstance(ctx[concrete_type_id], Type.TraitObjectType):
        raise AnalysisError("trait-object upcasts are not supported", expr.span)
    if isinstance(expr, HIR.Unary) and expr.op == UnaryOperator.AddrOf and not expr.operand.is_place:
        raise AnalysisError("cannot create a trait object from a temporary value", expr.span)
    impl_match = ctx.get_trait_impl(concrete_type_id, trait_type_id)
    if impl_match is None:
        raise AnalysisError(
            f"type '{ctx.get_name(concrete_type_id)}' does not implement "
            f"'{ctx.get_name(trait_type_id)}'",
            expr.span,
        )
    impl, substitutions = impl_match
    trait_ty = ctx[trait_type_id]
    assert isinstance(trait_ty, Type.TraitType)
    method_ids: list[int] = []
    for method_name, trait_method_id in ctx.get_trait_methods(trait_type_id).items():
        trait_method_ty = ctx[trait_method_id]
        assert isinstance(trait_method_ty, Type.MethodType)
        if trait_method_ty.custom_def.is_static:
            continue
        impl_method_id = impl.methods[method_name]
        concrete_method_id = ctx.instantiate(impl_method_id, substitutions)
        method_ids.append(concrete_method_id)
    return ConversionPlan(expr, expected, Conversion.TRAIT_OBJECT, methods=tuple(method_ids))
