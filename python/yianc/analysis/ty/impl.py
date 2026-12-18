from __future__ import annotations

from collections import defaultdict
from copy import deepcopy
from dataclasses import dataclass, field
from typing import TYPE_CHECKING

from yianc.analysis.error import AnalysisError
from yianc.analysis.ty import type_ops
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.generic_inference import GenericInference
from yianc.frontend.lex.position import SrcSpan

if TYPE_CHECKING:
    from yianc.analysis.ty.context import TypeCtx


@dataclass
class Impl:
    span: SrcSpan
    generics: list[int]
    target: int
    trait: int | None
    methods: dict[str, int] = field(default_factory=dict[str, int])
    conditions: dict[int, list[int]] = field(default_factory=dict[int, list[int]])  # generic_type_id -> [required_trait_type_id, ...]
    # Automatic implementations are fallback candidates when no explicit impl matches.
    automatic: bool = False
    associated: dict[str, int] = field(default_factory=dict[str, int])
    condition_bindings: list[tuple[int, int]] = field(default_factory=list[tuple[int, int]])


class ImplRegistry:
    def __init__(self, type_ctx: TypeCtx):
        self.__ctx = type_ctx

        self.__impls: list[Impl] = []

        self.__impl_cache: dict[int, list[Impl]] = defaultdict(list)  # target type -> list of impls for the target type
        self.__trait_impl_cache: dict[int, list[Impl]] = defaultdict(list)  # target type -> list of trait impls for the target type
        self.__generic_impl_cache: list[Impl] = []  # list of generic impls
        self.__trait_generic_impl_cache: list[Impl] = []  # list of generic trait impls

        # Only top-level has_impl queries are safe to memoize. Recursive
        # queries share a cycle-detection set and are context-dependent.
        self.__memoize_enabled = False
        self.__has_impl_cache: dict[tuple[int, int], bool] = {}
        self.__procedure_copies: list[tuple[int, int]] = []

    def enable_memoization(self) -> None:
        """Enable has_impl memoization after impl registration is complete."""
        self.__memoize_enabled = True

    def register_impl(self, span: SrcSpan, generics: list[int], target: int, trait: int | None, conditions: dict[int, list[int]] | None = None, *, automatic: bool = False) -> Impl:
        impl = Impl(span=span, generics=generics, target=target, trait=trait, conditions=conditions or {}, automatic=automatic)
        self.__impls.append(impl)
        return impl

    def check_impls(self) -> tuple[tuple[int, int], ...]:
        for impl in self.__impls:
            self.__check_impl(impl)

        self.__cache_impls()
        return tuple(self.__procedure_copies)

    def iter_impls(self) -> list[Impl]:
        return list(self.__impls)

    def find_deref_target(self, type_id: int) -> int | None:
        """
        If `type_id` implements the `Deref` trait, return the return type
        of the deref() method. Otherwise return None.

        Used by TypeCtx.try_deref to support auto-deref via the Deref trait.
        """
        deref_trait_ty = self.__ctx[self.__ctx.deref_id]
        assert isinstance(deref_trait_ty, Type.TraitType)

        def is_deref_impl(impl: Impl) -> bool:
            """Check whether *impl* is a Deref trait implementation."""
            if impl.trait is None or "deref" not in impl.methods:
                return False
            impl_trait_ty = self.__ctx[impl.trait]
            return (
                isinstance(impl_trait_ty, Type.TraitType)
                and impl_trait_ty.custom_def is deref_trait_ty.custom_def
            )

        # 1) Non-generic trait impls that match the exact target type
        for impl in self.__trait_impl_cache[type_id]:
            if is_deref_impl(impl):
                return self.__resolve_deref_target(impl, {})

        # 2) Generic trait impls — try to unify impl.target against type_id
        for impl in self.__trait_generic_impl_cache:
            if not is_deref_impl(impl):
                continue
            inference = GenericInference(self.__ctx, SrcSpan.empty())
            try:
                inference.constrain(impl.target, type_id)
                substs = inference.substitutions()
            except AnalysisError:
                continue
            if not self.check_conditions(impl, substs):
                continue
            return self.__resolve_deref_target(impl, substs)

        return None

    def check_conditions(self, impl: Impl, substs: dict[int, int], visited: set[tuple[int, int]] | None = None) -> bool:
        """Return True if all trait conditions and bindings on *impl* are satisfied under *substs*."""
        if not impl.conditions and not impl.condition_bindings:
            return True
        if visited is None:
            visited = set()
        for generic_id, required_traits in impl.conditions.items():
            concrete_type_id = substs.get(generic_id, generic_id)
            for trait_id in required_traits:
                try:
                    substed_trait = self.__ctx.instantiate(trait_id, substs)
                except AnalysisError:
                    return False
                if isinstance(self.__ctx[substed_trait], Type.FunctionPointerType):
                    if not self.__matches_function_condition(concrete_type_id, substed_trait):
                        return False
                    continue
                # Keep the ancestor path for cycle detection, but isolate
                # sibling conditions so one successful query cannot mark the
                # same (type, trait) pair as visited for the next condition.
                condition_visited = set(visited)
                # This is a recursive query, even when this method itself
                # was entered from a top-level has_impl call. Its result is
                # dependent on the shared cycle-detection path and must not
                # enter the top-level cache.
                if not self.has_impl(concrete_type_id, substed_trait, condition_visited, False):
                    return False
        for projection_id, pattern_id in impl.condition_bindings:
            try:
                actual = self.__ctx.instantiate(projection_id, substs)
                expected = self.__ctx.instantiate(pattern_id, substs)
            except AnalysisError:
                return False
            if self.__ctx.contains_generic(actual) or self.__ctx.contains_generic(expected):
                return False
            if not self.__ctx.is_same_type(actual, expected):
                return False
        return True

    def __callable_signature(self, type_id: int) -> tuple[list[int], int] | None:
        closure = type_ops._closure_type(self.__ctx, type_id)
        if closure is not None:
            return [parameter.type_id for parameter in closure.parameters], closure.return_type
        ty = self.__ctx[type_id]
        if isinstance(ty, Type.FunctionPointerType):
            return list(ty.parameter_types), ty.return_type
        if isinstance(ty, Type.FunctionType):
            parameters = self.__ctx.get_params(type_id)
            return [parameter.type_id for parameter in parameters], self.__ctx.get_return_type(type_id)
        return None

    def __matches_function_condition(self, concrete_type_id: int, required_type_id: int) -> bool:
        required = self.__ctx[required_type_id]
        if not isinstance(required, Type.FunctionPointerType):
            return False
        signature = self.__callable_signature(concrete_type_id)
        if signature is None:
            return False
        parameters, result = signature
        if len(required.parameter_types) != len(parameters):
            return False
        if not all(self.__ctx.is_same_type(left, right)
                   for left, right in zip(required.parameter_types, parameters)):
            return False
        if required.return_type == self.__ctx.error_id:
            return True
        return self.__ctx.is_same_type(required.return_type, result)

    def __merge_substs(self, target: dict[int, int], added: dict[int, int]) -> dict[int, int] | None:
        merged = dict(target)
        for key, value in added.items():
            if key in merged and not self.__ctx.is_same_type(merged[key], value):
                return None
            merged[key] = value
        return merged

    def __infer_condition_bindings(self, impl: Impl, generic_id: int, trait_id: int,
                                   substs: dict[int, int], span: SrcSpan) -> dict[int, int] | None:
        result = dict(substs)
        for projection_id, pattern_id in impl.condition_bindings:
            projection = self.__ctx[projection_id]
            if not isinstance(projection, Type.ProjectionType):
                continue
            if projection.base != generic_id or projection.trait != trait_id:
                continue
            try:
                actual = self.__ctx.instantiate(projection_id, result)
                expected = self.__ctx.instantiate(pattern_id, result)
            except AnalysisError:
                return None
            if self.__ctx.contains_generic(actual):
                return None
            inference = GenericInference(self.__ctx, span)
            try:
                inference.constrain(expected, actual)
                bound = inference.substitutions()
            except AnalysisError:
                return None
            merged = self.__merge_substs(result, bound)
            if merged is None:
                return None
            result = merged
        return result

    def infer_condition_substs(self, impl: Impl, substs: dict[int, int], span: SrcSpan) -> dict[int, int] | None:
        """Resolve generic arguments supplied by concrete trait-bound implementations."""
        if not impl.conditions and not impl.condition_bindings:
            return substs
        inferred = dict(substs)
        for generic_id, required_traits in impl.conditions.items():
            concrete_type_id = self.__ctx.instantiate(generic_id, inferred)
            if self.__ctx.contains_generic(concrete_type_id):
                return None
            for trait_id in required_traits:
                try:
                    required_trait_id = self.__ctx.instantiate(trait_id, inferred)
                except AnalysisError:
                    return None
                required_ty = self.__ctx[required_trait_id]
                if isinstance(required_ty, Type.FunctionPointerType):
                    signature = self.__callable_signature(concrete_type_id)
                    if signature is None:
                        return None
                    parameters, result = signature
                    if len(required_ty.parameter_types) != len(parameters):
                        return None
                    inference = GenericInference(self.__ctx, span)
                    try:
                        for expected, actual in zip(required_ty.parameter_types, parameters):
                            inference.constrain(expected, actual)
                        if required_ty.return_type != self.__ctx.error_id:
                            inference.constrain(required_ty.return_type, result)
                        bound_substs = inference.substitutions()
                    except AnalysisError:
                        return None
                    merged = self.__merge_substs(inferred, bound_substs)
                    if merged is None:
                        return None
                    inferred = merged
                    continue
                if not self.__ctx.contains_generic(required_trait_id):
                    if not self.has_impl(concrete_type_id, required_trait_id):
                        return None
                    bound = self.__infer_condition_bindings(impl, generic_id, trait_id, inferred, span)
                    if bound is None:
                        return None
                    inferred = bound
                    continue

                matches: list[dict[int, int]] = []
                for candidate in self.iter_candidate_impls(concrete_type_id):
                    if candidate.trait is None:
                        continue
                    candidate_inference = GenericInference(self.__ctx, span)
                    try:
                        candidate_inference.constrain(candidate.target, concrete_type_id)
                        candidate_substs = candidate_inference.substitutions()
                        concrete_trait_id = self.__ctx.instantiate(candidate.trait, candidate_substs)
                        if self.__ctx.contains_generic(concrete_trait_id):
                            continue
                        bound_inference = GenericInference(self.__ctx, span)
                        bound_inference.constrain(required_trait_id, concrete_trait_id)
                        bound_substs = bound_inference.substitutions()
                    except AnalysisError:
                        continue
                    if not self.has_impl(concrete_type_id, concrete_trait_id):
                        continue
                    merged = self.__merge_substs(inferred, bound_substs)
                    if merged is None:
                        continue
                    if merged not in matches:
                        matches.append(merged)

                if len(matches) != 1:
                    if len(matches) > 1:
                        raise AnalysisError("Ambiguous trait-bound type inference", span)
                    return None
                inferred = matches[0]
                bound = self.__infer_condition_bindings(impl, generic_id, trait_id, inferred, span)
                if bound is None:
                    return None
                inferred = bound

        if not self.check_conditions(impl, inferred):
            return None
        return inferred

    def has_impl(self, type_id: int, trait_id: int, visited: set[tuple[int, int]] | None = None, fresh: bool = False) -> bool:
        """Check whether *type_id* implements *trait_id*.

        A query with a newly created visited set is context-independent and
        may be cached. Recursive calls pass ``fresh=False`` so cycle
        detection cannot leak a context-dependent result into the cache.
        """
        if visited is None:
            visited = set()
            fresh = True
        key = (type_id, trait_id)
        if fresh and self.__memoize_enabled:
            cached = self.__has_impl_cache.get(key)
            if cached is not None:
                return cached
        result = self.__has_impl_inner(type_id, trait_id, visited)
        if fresh and self.__memoize_enabled:
            self.__has_impl_cache[key] = result
        return result

    def find_trait_impl(self, type_id: int, trait_id: int) -> tuple[Impl, dict[int, int]] | None:
        """Return the unique impl matching a fully concrete type and trait."""
        trait_ty = self.__ctx[trait_id]
        if not isinstance(trait_ty, Type.TraitType):
            return None
        matches: list[tuple[Impl, dict[int, int]]] = []
        for impl in self.iter_candidate_impls(type_id):
            if impl.trait is None:
                continue
            inference = GenericInference(self.__ctx, trait_ty.custom_def.span)
            try:
                inference.constrain(impl.target, type_id)
                inference.constrain(impl.trait, trait_id)
                substs = inference.substitutions()
            except AnalysisError:
                continue
            if self.check_conditions(impl, substs):
                matches.append((impl, substs))

        if len(matches) > 1:
            raise AnalysisError(
                f"Ambiguous implementation of trait '{self.__ctx.get_name(trait_id)}' "
                f"for type '{self.__ctx.get_name(type_id)}'",
                trait_ty.custom_def.span,
            )
        return matches[0] if matches else None

    def __has_impl_inner(self, type_id: int, trait_id: int, visited: set[tuple[int, int]]) -> bool:
        """Evaluate a has_impl query without consulting or updating its cache."""
        key = (type_id, trait_id)
        if key in visited:
            return False
        visited.add(key)

        exact = self.__trait_impl_cache.get(type_id, [])
        generic = self.__trait_generic_impl_cache
        target_trait = self.__ctx[trait_id]
        for automatic in (False, True):
            for impl in exact:
                if impl.automatic == automatic and impl.trait == trait_id and self.check_conditions(impl, {}, visited):
                    return True
            for impl in generic:
                if impl.automatic != automatic or impl.trait is None:
                    continue
                impl_trait = self.__ctx[impl.trait]
                if not (isinstance(impl_trait, Type.TraitType) and isinstance(target_trait, Type.TraitType)
                        and impl_trait.custom_def is target_trait.custom_def):
                    continue
                inference = GenericInference(self.__ctx, SrcSpan.empty())
                try:
                    inference.constrain(impl.target, type_id)
                    if not self.__ctx.contains_generic(trait_id):
                        inference.constrain(impl.trait, trait_id)
                    substs = inference.substitutions()
                except AnalysisError:
                    continue
                if automatic and not self.__ctx.contains_generic(trait_id):
                    resolved_trait = self.__ctx.instantiate(impl.trait, substs)
                    if not self.__ctx.is_same_type(resolved_trait, trait_id):
                        continue
                if self.check_conditions(impl, substs, visited):
                    return True

        return False

    def __matches_trait(self, impl: Impl, type_id: int, trait_id: int, visited: set[tuple[int, int]] | None = None) -> bool:
        if impl.trait is None:
            return False
        inference = GenericInference(self.__ctx, SrcSpan.empty())
        try:
            inference.constrain(impl.target, type_id)
            inference.constrain(impl.trait, trait_id)
            substs = inference.substitutions()
        except AnalysisError:
            return False
        return self.check_conditions(impl, substs, visited)

    def __resolve_deref_target(self, impl: Impl, substs: dict[int, int]) -> int | None:
        """Given a Deref impl and substitutions, return the return type of deref()."""
        deref_method_id = impl.methods["deref"]
        instantiated_id = deref_method_id
        if substs:
            instantiated_id = self.__ctx.instantiate(deref_method_id, substs)
        method_ty = self.__ctx[instantiated_id]
        assert isinstance(method_ty, Type.MethodType)
        return self.__ctx.get_return_type(instantiated_id)

    def __check_impl(self, impl: Impl) -> None:
        """
        Check if the given impl has implemented all required methods and that the signatures match.
        """
        if impl.trait is None:
            return
        trait_ty = self.__ctx[impl.trait]
        assert isinstance(trait_ty, Type.TraitType)

        impl_methods = impl.methods
        trait_methods = trait_ty.get_methods(self.__ctx)

        # Check that all methods in the trait are implemented
        for method_name, trait_method_ty_id in trait_methods.items():
            # method name in impl -> check signature matches the trait method
            if method_name in impl_methods:
                impl_method_ty_id = impl_methods[method_name]
                if not self.__impl_signature_match(
                    trait_ty.type_id, impl.target, trait_method_ty_id,
                    impl_method_ty_id, len(impl.generics), impl,
                ):
                    raise AnalysisError(
                        f"Method '{method_name}' in impl of trait '{self.__ctx.get_name(impl.trait)}' for type '{self.__ctx.get_name(impl.target)}' does not match the signature of the trait method",
                        impl.span,
                    )
                continue

            # method name not in impl -> check if the trait method has a default implementation
            trait_method_ty = self.__ctx[trait_method_ty_id]
            assert isinstance(trait_method_ty, Type.MethodType)
            if not trait_method_ty.custom_def.is_header:
                # add the default implementation to the impl
                impl.methods[method_name] = self.__clone_trait_method_as_impl(trait_method_ty_id, impl.target, impl)
                continue

            # method name not in impl and no default implementation -> error
            raise AnalysisError(
                f"Method '{method_name}' is not implemented for type '{self.__ctx.get_name(impl.target)}' in impl of trait '{self.__ctx.get_name(impl.trait)}'",
                impl.span,
            )

    def __impl_compatible(self, trait_type: int, target_type: int, type_from_trait: int, type_from_impl: int) -> bool:
        """Check method types after substituting only the trait's ``Self`` placeholder."""
        if self.__ctx.is_same_type(type_from_trait, type_from_impl):
            return True

        trait_type_def = self.__ctx[trait_type]
        trait_side_ty = self.__ctx[type_from_trait]
        impl_side_ty = self.__ctx[type_from_impl]

        if isinstance(trait_side_ty, Type.SelfType):
            self_trait_ty = self.__ctx[trait_side_ty.trait_type_id]
            if isinstance(self_trait_ty, Type.TraitType) and isinstance(trait_type_def, Type.TraitType) \
                    and self_trait_ty.custom_def is trait_type_def.custom_def:
                return self.__ctx.is_same_type(target_type, type_from_impl)

        if isinstance(trait_side_ty, (Type.GenericType, Type.ConstGenericType)) and \
           isinstance(impl_side_ty, (Type.GenericType, Type.ConstGenericType)):
            return True

        if isinstance(trait_side_ty, Type.PointerType) and isinstance(impl_side_ty, Type.PointerType):
            return self.__impl_compatible(trait_type, target_type, trait_side_ty.pointee_type, impl_side_ty.pointee_type)
        if isinstance(trait_side_ty, Type.RefType) and isinstance(impl_side_ty, Type.RefType):
            return self.__impl_compatible(trait_type, target_type, trait_side_ty.pointee_type, impl_side_ty.pointee_type)
        if isinstance(trait_side_ty, Type.SliceType) and isinstance(impl_side_ty, Type.SliceType):
            return self.__impl_compatible(trait_type, target_type, trait_side_ty.element_type, impl_side_ty.element_type)
        if isinstance(trait_side_ty, Type.ArrayType) and isinstance(impl_side_ty, Type.ArrayType):
            return self.__impl_compatible(trait_type, target_type, trait_side_ty.element_type, impl_side_ty.element_type) \
                and self.__impl_compatible(trait_type, target_type, trait_side_ty.length, impl_side_ty.length)
        if isinstance(trait_side_ty, Type.TupleType) and isinstance(impl_side_ty, Type.TupleType):
            return len(trait_side_ty.element_types) == len(impl_side_ty.element_types) and all(
                self.__impl_compatible(trait_type, target_type, left, right)
                for left, right in zip(trait_side_ty.element_types, impl_side_ty.element_types)
            )
        if isinstance(trait_side_ty, Type.FunctionPointerType) and isinstance(impl_side_ty, Type.FunctionPointerType):
            return len(trait_side_ty.parameter_types) == len(impl_side_ty.parameter_types) and all(
                self.__impl_compatible(trait_type, target_type, left, right)
                for left, right in zip(trait_side_ty.parameter_types, impl_side_ty.parameter_types)
            ) and self.__impl_compatible(trait_type, target_type, trait_side_ty.return_type, impl_side_ty.return_type)

        if isinstance(trait_side_ty, Type.ProjectionType) and isinstance(impl_side_ty, Type.ProjectionType):
            return trait_side_ty.name == impl_side_ty.name \
                and self.__impl_compatible(trait_type, target_type, trait_side_ty.base, impl_side_ty.base) \
                and (trait_side_ty.trait is None and impl_side_ty.trait is None or
                     trait_side_ty.trait is not None and impl_side_ty.trait is not None
                     and self.__impl_compatible(trait_type, target_type, trait_side_ty.trait, impl_side_ty.trait))
        if isinstance(trait_side_ty, Type.CustomType) and isinstance(impl_side_ty, Type.CustomType):
            return trait_side_ty.custom_def is impl_side_ty.custom_def \
                and len(trait_side_ty.generic_args) == len(impl_side_ty.generic_args) \
                and all(
                    self.__impl_compatible(trait_type, target_type, left, right)
                    for left, right in zip(trait_side_ty.generic_args, impl_side_ty.generic_args)
                )

        return False

    def __impl_projection_template(self, impl: Impl, trait_ty: Type.TraitType, target_type: int, name: str) -> int | None:
        if name in impl.associated:
            return impl.associated[name]
        trait_def = trait_ty.custom_def
        default = trait_def.associated.get(name)
        if default is None:
            return None
        subs: dict[int, int] = {}
        trait_instance = self.__ctx[impl.trait]
        if isinstance(trait_instance, Type.TraitType):
            for index, formal in enumerate(trait_def.generics):
                if index < len(trait_instance.generic_args):
                    subs[formal] = trait_instance.generic_args[index]
        self_type = self.__ctx.trait_self_type_id(trait_def)
        if self_type != -1:
            subs[self_type] = target_type
        return self.__ctx.instantiate(default, subs)

    def __expand_trait_projection(self, type_id: int, trait_ty: Type.TraitType, target_type: int, impl: Impl, depth: int = 0) -> int:
        if depth > 32:
            return type_id
        ty = self.__ctx[type_id]
        match ty:
            case Type.ProjectionType(base=base, trait=trait, name=name):
                base_ty = self.__ctx[base]
                matches_trait = False
                if isinstance(base_ty, Type.SelfType):
                    owner = self.__ctx[base_ty.trait_type_id]
                    if isinstance(owner, Type.TraitType) and owner.custom_def is trait_ty.custom_def:
                        matches_trait = True
                elif self.__ctx.is_same_type(base, target_type):
                    if trait is None:
                        matches_trait = True
                    else:
                        trait_ty_side = self.__ctx[trait]
                        if isinstance(trait_ty_side, Type.TraitType) and trait_ty_side.custom_def is trait_ty.custom_def:
                            matches_trait = True
                if matches_trait:
                    template = self.__impl_projection_template(impl, trait_ty, target_type, name)
                    if template is not None:
                        return self.__expand_trait_projection(template, trait_ty, target_type, impl, depth + 1)
                return type_id
            case Type.PointerType(pointee_type=pointee):
                return self.__ctx.alloc_pointer(self.__expand_trait_projection(pointee, trait_ty, target_type, impl, depth + 1))
            case Type.CPtrType(pointee_type=pointee):
                return self.__ctx.alloc_cptr(self.__expand_trait_projection(pointee, trait_ty, target_type, impl, depth + 1))
            case Type.RefType(pointee_type=pointee):
                return self.__ctx.alloc_ref(self.__expand_trait_projection(pointee, trait_ty, target_type, impl, depth + 1))
            case Type.SliceType(element_type=element):
                return self.__ctx.alloc_slice(self.__expand_trait_projection(element, trait_ty, target_type, impl, depth + 1))
            case Type.ArrayType(element_type=element, length=length):
                return self.__ctx.alloc_array(self.__expand_trait_projection(element, trait_ty, target_type, impl, depth + 1), length)
            case Type.TupleType(element_types=elements):
                return self.__ctx.alloc_tuple([self.__expand_trait_projection(e, trait_ty, target_type, impl, depth + 1) for e in elements])
            case Type.FunctionPointerType(parameter_types=params, return_type=result):
                return self.__ctx.alloc_function_pointer(
                    [self.__expand_trait_projection(p, trait_ty, target_type, impl, depth + 1) for p in params],
                    self.__expand_trait_projection(result, trait_ty, target_type, impl, depth + 1),
                )
            case Type.StructType(generic_args=args) | Type.EnumType(generic_args=args) \
                    | Type.TraitType(generic_args=args) | Type.MethodType(generic_args=args) \
                    | Type.FunctionType(generic_args=args):
                if len(args) == 0:
                    return type_id
                expanded = [self.__expand_trait_projection(a, trait_ty, target_type, impl, depth + 1) for a in args]
                if expanded == list(args):
                    return type_id
                return self.__ctx.alloc_instance(type_id, expanded)
            case _:
                return type_id

    def __impl_signature_match(self, trait_type: int, target_type: int, trait_method: int, impl_method: int, impl_generic_count: int, impl: Impl) -> bool:
        """
        Check that the method defined in the impl matches the method defined in the trait.
        """
        trait_method_ty = self.__ctx[trait_method]
        assert isinstance(trait_method_ty, Type.MethodType)
        impl_method_ty = self.__ctx[impl_method]
        assert isinstance(impl_method_ty, Type.MethodType)

        if trait_method_ty.is_static != impl_method_ty.is_static:
            return False

        receiver_type = self.__ctx.get_receiver_type(impl_method)

        if not self.__ctx.is_same_type(receiver_type, target_type):
            return False

        trait_receiver_type = self.__ctx.get_receiver_type(trait_method)
        trait_receiver_ty = self.__ctx[trait_receiver_type]
        trait_type_ty = self.__ctx[trait_type]
        if not isinstance(trait_receiver_ty, Type.SelfType) or not isinstance(trait_type_ty, Type.TraitType):
            return False
        self_trait_ty = self.__ctx[trait_receiver_ty.trait_type_id]
        if not isinstance(self_trait_ty, Type.TraitType) or self_trait_ty.custom_def is not trait_type_ty.custom_def:
            return False

        # Inherited trait and impl parameters do not belong to the method's arity.
        trait_own_generics = len(trait_method_ty.custom_def.generics) - len(trait_type_ty.custom_def.generics)
        impl_own_generics = len(impl_method_ty.custom_def.generics) - impl_generic_count
        if trait_own_generics != impl_own_generics:
            return False

        expected_return = self.__expand_trait_projection(self.__ctx.get_return_type(trait_method), trait_type_ty, target_type, impl)
        actual_return = self.__expand_trait_projection(self.__ctx.get_return_type(impl_method), trait_type_ty, target_type, impl)
        if not self.__impl_compatible(trait_type, target_type, expected_return, actual_return):
            return False
        trait_params = self.__ctx.get_params(trait_method)
        impl_params = self.__ctx.get_params(impl_method)
        if len(trait_params) != len(impl_params):
            return False
        for trait_param, impl_param in zip(trait_params, impl_params):
            expected_param = self.__expand_trait_projection(trait_param.type_id, trait_type_ty, target_type, impl)
            actual_param = self.__expand_trait_projection(impl_param.type_id, trait_type_ty, target_type, impl)
            if not self.__impl_compatible(trait_type, target_type, expected_param, actual_param):
                return False
        return True

    def __clone_trait_method_as_impl(self, trait_method_id: int, target_type: int, impl: Impl) -> int:
        """
        Clone the given trait method as an impl method for the given target type.

        This is used to add default implementations of trait methods to impls that do not provide their own implementation.
        """
        trait_method_ty = self.__ctx[trait_method_id]
        assert isinstance(trait_method_ty, Type.MethodType)

        # alloc a new method type
        method_type_id = self.__ctx.alloc_method(trait_method_ty.custom_def.name, span=trait_method_ty.custom_def.span)
        method_ty = self.__ctx[method_type_id]
        assert isinstance(method_ty, Type.MethodType)

        method_ty.custom_def = deepcopy(trait_method_ty.custom_def)
        old_self = trait_method_ty.custom_def.receiver_type

        generics = (*trait_method_ty.custom_def.generics, *impl.generics)
        method_ty.custom_def.receiver_type = target_type
        method_ty.custom_def.return_type = self.__subst_trait_self(method_ty.custom_def.return_type, old_self, target_type)
        for param in method_ty.custom_def.parameters:
            param.type_id = self.__subst_trait_self(param.type_id, old_self, target_type)

        self.__ctx.bind_template(
            method_type_id, generics,
            (*trait_method_ty.generic_args, *impl.generics),
        )

        self.__procedure_copies.append((trait_method_id, method_type_id))

        return method_type_id

    def __subst_trait_self(self, type_id: int, old_self: int, new_target: int) -> int:
        """Replace one trait's ``SelfType`` placeholder recursively."""
        if type_id == old_self:
            return new_target
        ty = self.__ctx[type_id]
        if isinstance(ty, Type.PointerType):
            return self.__ctx.alloc_pointer(self.__subst_trait_self(ty.pointee_type, old_self, new_target))
        if isinstance(ty, Type.RefType):
            return self.__ctx.alloc_ref(self.__subst_trait_self(ty.pointee_type, old_self, new_target))
        if isinstance(ty, Type.SliceType):
            return self.__ctx.alloc_slice(self.__subst_trait_self(ty.element_type, old_self, new_target))
        if isinstance(ty, Type.ArrayType):
            return self.__ctx.alloc_array(self.__subst_trait_self(ty.element_type, old_self, new_target), ty.length)
        if isinstance(ty, Type.TupleType):
            return self.__ctx.alloc_tuple([self.__subst_trait_self(et, old_self, new_target) for et in ty.element_types])
        if isinstance(ty, Type.FunctionPointerType):
            return self.__ctx.alloc_function_pointer([self.__subst_trait_self(pt, old_self, new_target) for pt in ty.parameter_types], self.__subst_trait_self(ty.return_type, old_self, new_target))
        if isinstance(ty, Type.ProjectionType):
            base = self.__subst_trait_self(ty.base, old_self, new_target)
            trait = None if ty.trait is None else self.__subst_trait_self(ty.trait, old_self, new_target)
            projection_id = self.__ctx.alloc_projection(base, trait, ty.name)
            return self.__ctx.resolve_projection_type(projection_id)
        if isinstance(ty, (Type.StructType, Type.EnumType, Type.TraitType, Type.MethodType, Type.FunctionType)):
            if ty.generic_args:
                return self.__ctx.alloc_instance(type_id, [self.__subst_trait_self(ga, old_self, new_target) for ga in ty.generic_args])
            return type_id
        return type_id

    def __cache_impls(self) -> None:
        """
        Cache the implementations for faster lookup.
        """
        for impl in self.__impls:
            if impl.trait is None and len(impl.generics) == 0:
                self.__impl_cache[impl.target].append(impl)
            elif impl.trait is not None and len(impl.generics) == 0:
                self.__trait_impl_cache[impl.target].append(impl)
            elif impl.trait is None and len(impl.generics) > 0:
                self.__generic_impl_cache.append(impl)
            elif impl.trait is not None and len(impl.generics) > 0:
                self.__trait_generic_impl_cache.append(impl)

    def methods_of(self, type_id: int) -> tuple[tuple[str, int], ...]:
        """Enumerate signatures after receiver inference and trait obligations succeed."""
        methods: dict[str, list[tuple[int, int]]] = {}
        for impl in self.iter_candidate_impls(type_id):
            inference = GenericInference(self.__ctx, impl.span)
            try:
                inference.constrain(impl.target, type_id)
                substitutions = self.infer_condition_substs(impl, inference.substitutions(), impl.span)
                if substitutions is None or not self.check_conditions(impl, substitutions):
                    continue
            except AnalysisError:
                continue
            for name, method_id in impl.methods.items():
                rank = 2 if impl.trait is None else 0 if impl.automatic else 1
                methods.setdefault(name, []).append((rank, self.__ctx.instantiate(method_id, substitutions)))
        return tuple((name, type_id) for name, candidates in methods.items()
                     for rank, type_id in dict.fromkeys(candidates)
                     if rank == max(candidate[0] for candidate in candidates))

    def iter_candidate_impls(self, type_id: int) -> list[Impl]:
        """Return the impls that could potentially match the given type_id.

        Explicit exact and generic impls remain candidates for method lookup.
        An automatic impl is omitted when a matching explicit trait impl has
        satisfied conditions; method lookup checks each remaining signature.
        """
        exact = self.__impl_cache.get(type_id, []) + self.__trait_impl_cache.get(type_id, [])
        generic = self.__generic_impl_cache + self.__trait_generic_impl_cache
        candidates = exact + generic
        explicit = [impl for impl in candidates if not impl.automatic]
        automatic: list[Impl] = []
        for impl in candidates:
            if not impl.automatic or impl.trait is None:
                continue
            inference = GenericInference(self.__ctx, SrcSpan.empty())
            try:
                inference.constrain(impl.target, type_id)
                trait_id = self.__ctx.instantiate(impl.trait, inference.substitutions())
            except AnalysisError:
                continue
            if not any(self.__matches_trait(other, type_id, trait_id) for other in explicit):
                automatic.append(impl)
        return explicit + automatic
