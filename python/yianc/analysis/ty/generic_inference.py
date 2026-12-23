from __future__ import annotations

from collections import defaultdict
from collections.abc import Iterable, Iterator
from typing import TYPE_CHECKING

from yianc.analysis.coercion import (
    Conversion, ConversionPlan, aggregate_elements, needs_context, plan_conversion, raw_pointer_slice_error,
    result_sites, result_value, view_conversions,
)
from yianc.analysis.error import AnalysisError
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.type_ops import can_type_literal
from yianc.analysis.unit import hir as HIR
from yianc.frontend.lex.position import SrcSpan

if TYPE_CHECKING:
    from yianc.analysis.ty.context import TypeCtx


class GenericInference:
    def __init__(self, type_ctx: TypeCtx, span: SrcSpan):
        """Create a new generic-inference session.

        Args:
            type_ctx: The type context used to resolve, allocate, and name types.
            span: The source span used for diagnostics emitted by this session.
        """
        self.__type_ctx = type_ctx
        self.__span = span
        self.__bindings: dict[int, list[int]] = defaultdict(list)  # generic type id -> list of candidate type ids
        self.__solved_substs: dict[int, int] | None = None

    def constrain(self, expected_type_id: int, actual_type_id: int) -> None:
        """Add a new inference constraint.

        The expected type is treated as a pattern. If it contains generic
        parameters, the corresponding parts of the actual type are recorded as
        candidate bindings. If it is already concrete, the method validates
        structural compatibility and raises `AnalysisError` when the types do
        not match.

        Args:
            expected_type_id: The type shape we want the actual type to satisfy.
            actual_type_id: The concrete type observed at the call site.
        """
        expected_ty = self.__type_ctx[expected_type_id]

        if isinstance(expected_ty, (Type.GenericType, Type.ConstGenericType)):
            self.__bindings[expected_type_id].append(actual_type_id)
            return

        actual_ty = self.__type_ctx[actual_type_id]

        if isinstance(expected_ty, Type.PointerType) and isinstance(actual_ty, Type.PointerType):
            self.constrain(expected_ty.pointee_type, actual_ty.pointee_type)
            return

        if isinstance(expected_ty, Type.RefType) and isinstance(actual_ty, Type.RefType):
            self.constrain(expected_ty.pointee_type, actual_ty.pointee_type)
            return

        if isinstance(expected_ty, Type.TraitObjectType) and isinstance(actual_ty, Type.TraitObjectType):
            self.constrain(expected_ty.trait_type_id, actual_ty.trait_type_id)
            return

        if isinstance(expected_ty, Type.TraitObjectType) and isinstance(actual_ty, (Type.PointerType, Type.RefType)):
            if not self.__type_ctx.contains_generic(expected_type_id):
                return

        if isinstance(expected_ty, Type.SliceType) and isinstance(actual_ty, Type.SliceType):
            self.constrain(expected_ty.element_type, actual_ty.element_type)
            return

        # A borrowed parameter accepts an explicit `&value` pointer; infer the
        # pointee in both the concrete and the generic `T&` form.
        if isinstance(expected_ty, Type.RefType) and isinstance(actual_ty, Type.PointerType):
            self.constrain(expected_ty.pointee_type, actual_ty.pointee_type)
            return

        if isinstance(expected_ty, Type.RefType) and not self.__type_ctx.contains_generic(expected_type_id) and isinstance(actual_ty, Type.SliceType):
            self.constrain(expected_ty.pointee_type, actual_ty.element_type)
            return

        if isinstance(expected_ty, Type.ArrayType) and isinstance(actual_ty, Type.ArrayType):
            self.constrain(expected_ty.element_type, actual_ty.element_type)
            self.constrain(expected_ty.length, actual_ty.length)
            return

        if isinstance(expected_ty, Type.TupleType) and isinstance(actual_ty, Type.TupleType):
            if len(expected_ty.element_types) != len(actual_ty.element_types):
                raise AnalysisError("tuple element counts do not match during generic inference", self.__span)
            for expected_element, actual_element in zip(expected_ty.element_types, actual_ty.element_types):
                self.constrain(expected_element, actual_element)
            return

        if isinstance(expected_ty, Type.FunctionPointerType) and isinstance(actual_ty, Type.FunctionPointerType):
            if len(expected_ty.parameter_types) != len(actual_ty.parameter_types):
                raise AnalysisError("function pointer parameter counts do not match during generic inference", self.__span)
            for expected_param, actual_param in zip(expected_ty.parameter_types, actual_ty.parameter_types):
                self.constrain(expected_param, actual_param)
            self.constrain(expected_ty.return_type, actual_ty.return_type)
            return

        if isinstance(expected_ty, Type.CustomType) and isinstance(actual_ty, Type.CustomType):
            if id(expected_ty.custom_def) != id(actual_ty.custom_def):
                raise AnalysisError(
                    f"cannot infer generic arguments from '{self.__type_ctx.get_name(actual_type_id)}' to '{self.__type_ctx.get_name(expected_type_id)}'",
                    self.__span,
                )

            for expected_arg, actual_arg in zip(expected_ty.generic_args, actual_ty.generic_args):
                self.constrain(expected_arg, actual_arg)
            return

        if can_type_literal(self.__type_ctx, actual_type_id, expected_type_id):
            return

        if expected_type_id != actual_type_id:
            raise AnalysisError(
                f"cannot infer generic arguments from '{self.__type_ctx.get_name(actual_type_id)}' for '{self.__type_ctx.get_name(expected_type_id)}'",
                self.__span,
            )

    def __partial_type(self, type_id: int) -> int:
        substitutions = self.__known_substitutions()
        if not substitutions:
            return type_id
        return self.__type_ctx.instantiate(type_id, substitutions)

    def __known_substitutions(self) -> dict[int, int]:
        substitutions: dict[int, int] = {}
        for generic_id in list(self.__bindings):
            candidates = self.__bindings[generic_id]
            if not candidates:
                continue
            try:
                value = self.__resolve_binding(generic_id, set(), final=False)
            except AnalysisError:
                continue
            if value == self.__type_ctx.never_id:
                continue
            if self.__type_ctx.default_literals(value) != value:
                continue
            substitutions[generic_id] = value
        return substitutions

    def __constrain_candidate(self, expected: int, actual: int) -> None:
        snapshot = {key: values.copy() for key, values in self.__bindings.items()}
        try:
            self.constrain(expected, actual)
        except AnalysisError:
            self.__bindings = defaultdict(list, snapshot)
            raise

    def __match_argument(self, expected: int, argument: HIR.Expr) -> None:
        """Collect possible bindings. Only the solved target determines legality."""
        ctx = self.__type_ctx
        actual = argument.type_id
        expected_ty = ctx[expected]
        if actual == ctx.never_id:
            if isinstance(expected_ty, (Type.GenericType, Type.ConstGenericType)):
                self.constrain(expected, actual)
            return

        pending = needs_context(ctx, argument)
        if isinstance(expected_ty, Type.GenericType):
            target = self.__partial_type(expected)
            if not ctx.contains_generic(target):
                try:
                    plan = plan_conversion(ctx, argument, target)
                except AnalysisError:
                    pass
                else:
                    if plan.uses_view() or pending:
                        self.__constrain_candidate(expected, target)
                        return

        if pending:
            raise AnalysisError("aggregate literal requires a contextual type", argument.span)

        if actual == expected or not isinstance(expected_ty, (Type.GenericType, Type.PointerType, Type.SliceType, Type.RefType)):
            self.__constrain_candidate(expected, actual)
            return
        choices = view_conversions(ctx, actual)
        if not choices:
            self.__constrain_candidate(expected, actual)
            return

        # Only view selection uses the provisional type. In particular, a
        # scalar or tuple argument still contributes to the original pattern.
        target = self.__partial_type(expected) if ctx.contains_generic(expected) else expected
        if actual == target:
            self.__constrain_candidate(expected, actual)
            return
        for candidate, kind in choices:
            if candidate != target:
                continue
            if kind == Conversion.RAW_POINTER_TO_SLICE:
                raise raw_pointer_slice_error(ctx, actual, target, self.__span)
            self.__constrain_candidate(expected, candidate)
            return

        self.__constrain_candidate(expected, actual)

    def __array_candidates(self, pattern: int, actual: int) -> list[dict[int, int]]:
        """Each interpretation binds the complete pattern, including array lengths."""
        ctx = self.__type_ctx
        target = ctx[pattern]
        if not isinstance(target, (Type.PointerType, Type.SliceType)):
            return []
        views = view_conversions(ctx, actual)
        targets = [
            candidate for candidate, kind in views
            if kind in (Conversion.ARRAY_DECAY, Conversion.ARRAY_VIEW) and type(ctx[candidate]) is type(target)
        ]
        if not targets:
            return []
        if isinstance(ctx[actual], Type.PointerType):
            if isinstance(target, Type.PointerType):
                if isinstance(ctx[target.pointee_type], Type.ArrayType):
                    targets.insert(0, actual)
                else:
                    targets.append(actual)
            else:
                targets.extend(candidate for candidate, kind in views
                               if kind == Conversion.TIERED_VIEW and isinstance(ctx[candidate], Type.SliceType))

        candidates: list[dict[int, int]] = []
        for candidate in targets:
            trial = GenericInference(ctx, self.__span)
            try:
                trial.constrain(pattern, candidate)
                candidates.append(trial.substitutions())
            except AnalysisError:
                continue
        return candidates

    def __feasible(self, bindings: dict[int, int]) -> bool:
        """Whether candidate bindings merge with every constraint without defaulting literals."""
        trial = GenericInference(self.__type_ctx, self.__span)
        trial.__bindings = defaultdict(list, {key: values.copy() for key, values in self.__bindings.items()})
        for key, value in bindings.items():
            trial.constrain(key, value)
        for generic_id, candidates in trial.__bindings.items():
            if not candidates:
                continue
            try:
                trial.__resolve_binding(generic_id, set(), final=False)
            except AnalysisError:
                return False
        return True

    def __propagate(self, choices: list[list[dict[int, int]]], fixed: dict[int, int]) -> bool:
        while True:
            before = len(fixed)
            for alternatives in choices:
                viable = [bindings for bindings in alternatives
                          if all(fixed.get(key, value) == value for key, value in bindings.items())
                          and self.__feasible(fixed | bindings)]
                if not viable:
                    return False
                if len(viable) == 1:
                    fixed.update(viable[0])
            if len(fixed) == before:
                return True

    def __solve_views(self, choices: list[list[dict[int, int]]]) -> None:
        if not choices:
            return
        initial = self.__known_substitutions()
        fixed = initial.copy()
        if not self.__propagate(choices, fixed):
            raise AnalysisError("incompatible generic array views", self.__span)
        for alternatives in choices:
            if all(key in fixed for key in alternatives[0]):
                continue
            for bindings in alternatives:
                if any(key in fixed and fixed[key] != value for key, value in bindings.items()):
                    continue
                trial = fixed | bindings
                if self.__propagate(choices, trial):
                    fixed = trial
                    break
            else:
                raise AnalysisError("incompatible generic array views", self.__span)
        for key, value in fixed.items():
            if key not in initial:
                self.constrain(key, value)

    def __argument_elements(self, expected: int, argument: HIR.Expr) -> Iterator[tuple[int, HIR.Expr]]:
        if isinstance(argument, HIR.ControlFlow) and argument.type_id not in (self.__type_ctx.never_id, self.__type_ctx.void_id):
            for site in result_sites(argument):
                value = result_value(site)
                if value is None:
                    raise AnalysisError("expected a value on every result path", site.span)
                yield from self.__argument_elements(expected, value)
            return
        elements = aggregate_elements(self.__type_ctx, argument, expected)
        if elements is None:
            yield expected, argument
            return
        target = self.__type_ctx[expected]
        if isinstance(target, Type.ArrayType):
            source = self.__type_ctx[argument.type_id]
            assert isinstance(source, Type.ArrayType)
            self.constrain(target.length, source.length)
        for element, element_type in elements:
            yield from self.__argument_elements(element_type, element)

    def constrain_arguments(
        self, pairs: Iterable[tuple[int, HIR.Expr]], *, allow_contextual: bool = True,
    ) -> list[ConversionPlan]:
        """Infer from the original patterns, then check every complete expression."""
        ctx = self.__type_ctx
        arguments = list(pairs)
        deferred: list[tuple[int, AnalysisError]] = []
        shaped: list[list[dict[int, int]]] = []
        views: list[list[dict[int, int]]] = []
        for parameter, argument in arguments:
            if not ctx.contains_generic(parameter):
                continue
            for expected, element in self.__argument_elements(parameter, argument):
                if not ctx.contains_generic(expected):
                    continue
                candidates = self.__array_candidates(expected, element.type_id)
                if candidates:
                    pattern = ctx[expected]
                    if isinstance(pattern, Type.PointerType) and isinstance(ctx[pattern.pointee_type], Type.ArrayType):
                        shaped.append(candidates)
                    else:
                        views.append(candidates)
                    continue
                try:
                    self.__match_argument(expected, element)
                except AnalysisError as error:
                    # Another argument may determine this parameter's target.
                    deferred.append((expected, error))

        self.__solve_views(shaped + views)
        substitutions = self.substitutions()
        for expected, error in deferred:
            if ctx.contains_generic(ctx.instantiate(expected, substitutions)):
                raise error
        return [
            plan_conversion(ctx, argument, self.instantiate(parameter), allow_contextual=allow_contextual)
            for parameter, argument in arguments
        ]

    def instantiate(self, type_id: int) -> int:
        """Instantiate a type with the solved substitutions.

        This resolves all collected bindings first, substitutes every generic
        parameter in `type_id`, and then applies default concrete types for any
        remaining literal types. The result must not contain unresolved generic
        parameters; otherwise inference is considered incomplete.

        Args:
            type_id: The type to instantiate after inference completes.

        Returns:
            A fully instantiated type ID.

        Raises:
            AnalysisError: If inference remains incomplete after substitution.
        """
        self.__solve()
        assert self.__solved_substs is not None

        instantiated_type_id = self.__type_ctx.instantiate(type_id, self.__solved_substs)
        instantiated_type_id = self.__type_ctx.default_literals(instantiated_type_id)

        if self.__type_ctx.contains_generic(instantiated_type_id):
            raise AnalysisError(
                f"cannot infer generic type '{self.__type_ctx.get_name(type_id)}' from the call arguments",
                self.__span,
            )

        return instantiated_type_id

    def substitutions(self) -> dict[int, int]:
        """Return the solved generic substitutions.

        The returned dictionary maps generic type IDs to the concrete type IDs
        inferred for them. A copy is returned so callers cannot mutate the
        cached solution stored inside the inference session.
        """
        self.__solve()
        assert self.__solved_substs is not None
        return dict(self.__solved_substs)

    def __solve(self) -> None:
        """Solve all generic bindings once and cache the result.

        Binding resolution is performed in deterministic order by generic ID.
        Each binding is resolved recursively, merged across candidates, and then
        normalized with default literal handling before being cached.
        """
        if self.__solved_substs is not None:
            return

        self.__solved_substs = {}
        for generic_id in sorted(self.__bindings):
            self.__solved_substs[generic_id] = self.__resolve_binding(generic_id, set())

        for generic_id, type_id in list(self.__solved_substs.items()):
            self.__solved_substs[generic_id] = self.__type_ctx.default_literals(self.__type_ctx.instantiate(type_id, self.__solved_substs))

    def __resolve_binding(self, generic_id: int, resolving: set[int], *, final: bool = True) -> int:
        """Resolve one generic parameter into a concrete candidate type.

        A binding may have several candidate types. They are resolved one by one
        and merged into a single compatible type. The `resolving` set is used to
        detect cycles when a generic references itself through other bindings.

        Args:
            generic_id: The generic type ID being resolved.
            resolving: The current recursion stack of generic IDs.
            final: Whether to choose literal defaults and require a concrete
                result. Partial target substitution keeps literals for later
                argument constraints.

        Returns:
            The resolved type ID for the generic parameter.

        Raises:
            AnalysisError: If no candidate exists, merging fails, or a cycle is
            detected.
        """
        if final and self.__solved_substs is not None and generic_id in self.__solved_substs:
            return self.__solved_substs[generic_id]

        if generic_id in resolving:
            raise AnalysisError(
                f"cyclic generic inference detected for '{self.__type_ctx.get_name(generic_id)}'",
                self.__span,
            )

        resolving.add(generic_id)
        candidates = self.__bindings[generic_id]
        if not candidates:
            raise AnalysisError(
                f"cannot infer generic parameter '{self.__type_ctx.get_name(generic_id)}'",
                self.__span,
            )

        merged_type_id: int | None = None
        for candidate_type_id in candidates:
            resolved_candidate = self.__resolve_type(candidate_type_id, resolving, final=final)
            if merged_type_id is None:
                merged_type_id = resolved_candidate
            else:
                merged_type_id = self.__type_ctx.merge_types([merged_type_id, resolved_candidate], self.__span)

        assert merged_type_id is not None

        if final:
            merged_type_id = self.__type_ctx.default_literals(merged_type_id)
            if self.__type_ctx.contains_generic(merged_type_id):
                raise AnalysisError(
                    f"cannot infer generic parameter '{self.__type_ctx.get_name(generic_id)}'",
                    self.__span,
                )

        resolving.remove(generic_id)
        if final and self.__solved_substs is not None:
            self.__solved_substs[generic_id] = merged_type_id
        return merged_type_id

    def __resolve_type(self, type_id: int, resolving: set[int], *, final: bool = True) -> int:
        """Recursively replace any nested generic bindings inside a type.

        Composite types are rebuilt from their resolved children so the final
        merged candidate uses the most specific fully-resolved shape available.
        Unbound generics are preserved as-is.
        """
        ty = self.__type_ctx[type_id]

        match ty:
            case Type.GenericType() | Type.ConstGenericType():
                if type_id in self.__bindings:
                    return self.__resolve_binding(type_id, resolving, final=final)
                return type_id
            case Type.LiteralValueType():
                return type_id
            case Type.PointerType(pointee_type=pointee_type):
                return self.__type_ctx.alloc_pointer(self.__resolve_type(pointee_type, resolving, final=final))
            case Type.RefType(pointee_type=pointee_type):
                return self.__type_ctx.alloc_ref(self.__resolve_type(pointee_type, resolving, final=final))
            case Type.TraitObjectType(trait_type_id=trait_type_id):
                return self.__type_ctx.alloc_trait_object(self.__resolve_type(trait_type_id, resolving, final=final))
            case Type.SliceType(element_type=element_type):
                return self.__type_ctx.alloc_slice(self.__resolve_type(element_type, resolving, final=final))
            case Type.ArrayType(element_type=element_type, length=length):
                return self.__type_ctx.alloc_array(
                    self.__resolve_type(element_type, resolving, final=final),
                    self.__resolve_type(length, resolving, final=final),
                )
            case Type.TupleType(element_types=element_types):
                return self.__type_ctx.alloc_tuple([self.__resolve_type(element_type, resolving, final=final) for element_type in element_types])
            case Type.FunctionPointerType(parameter_types=parameter_types, return_type=return_type):
                return self.__type_ctx.alloc_function_pointer(
                    [self.__resolve_type(parameter_type, resolving, final=final) for parameter_type in parameter_types],
                    self.__resolve_type(return_type, resolving, final=final),
                )
            case Type.StructType(generic_args=generic_args):
                if len(generic_args) == 0:
                    return type_id
                return self.__type_ctx.alloc_instance(type_id, [self.__resolve_type(arg_type, resolving, final=final) for arg_type in generic_args])
            case Type.EnumType(generic_args=generic_args):
                if len(generic_args) == 0:
                    return type_id
                return self.__type_ctx.alloc_instance(type_id, [self.__resolve_type(arg_type, resolving, final=final) for arg_type in generic_args])
            case Type.TraitType(generic_args=generic_args):
                if len(generic_args) == 0:
                    return type_id
                return self.__type_ctx.alloc_instance(type_id, [self.__resolve_type(arg_type, resolving, final=final) for arg_type in generic_args])
            case Type.MethodType(generic_args=generic_args):
                if len(generic_args) == 0:
                    return type_id
                return self.__type_ctx.alloc_instance(type_id, [self.__resolve_type(arg_type, resolving, final=final) for arg_type in generic_args])
            case Type.FunctionType(generic_args=generic_args):
                if len(generic_args) == 0:
                    return type_id
                return self.__type_ctx.alloc_instance(type_id, [self.__resolve_type(arg_type, resolving, final=final) for arg_type in generic_args])
            case _:
                return type_id
