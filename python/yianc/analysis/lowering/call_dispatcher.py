from __future__ import annotations

from collections.abc import Sequence
from typing import TYPE_CHECKING

from yianc.analysis.error import AnalysisError
from yianc.analysis.lowering.expr_evaluator import ExprEvaluator
from yianc.analysis.symbol.symbol import Symbol, SymbolKind
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.context import LookupResult
from yianc.analysis.ty.generic_inference import GenericInference
from yianc.analysis.unit import hir as HIR
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.parse import ast as AST
from yianc.frontend.parse.operator import UnaryOperator
from yianc.utils.log import CompilerLog


def ch_call():
    return CompilerLog.get("call_dispatch")


if TYPE_CHECKING:
    from yianc.analysis.lowering.state import DefinitionState


class CallDispatcher:
    def __init__(self, ctx: DefinitionState, expr: ExprEvaluator):
        self.__ctx = ctx
        self.__expr = expr

    def dispatch_method_call(self, span: SrcSpan, receiver: HIR.Expr, method_name: str, generic_args: list[int] | None, args: list[HIR.Expr], context_name: str) -> HIR.Expr:
        ch_call().trace(lambda: f"dispatch '{method_name}' on {self.__ctx.type_ctx.get_name(receiver.type_id)}")
        lookup = self.__ctx.type_ctx.method_lookup(
            receiver.type_id, receiver.span, method_name, generic_args,
            [arg.type_id for arg in args],
        )

        if lookup is None:
            raise AnalysisError(f"Unknown {context_name} '{method_name}' on {self.__ctx.type_ctx.get_name(receiver.type_id)}", span)

        # Static call site (Self.foo() / Type.foo()) requires a static method
        # and has no auto-deref (there is no instance to deref).
        if isinstance(receiver, HIR.Ty):
            method_ty = self.__ctx.type_ctx[lookup.method_id]
            assert isinstance(method_ty, Type.MethodType)
            if not method_ty.custom_def.is_static:
                type_name = self.__ctx.type_ctx.get_name(receiver.type_id)
                raise AnalysisError(
                    f"cannot call instance method '{method_name}' as a static method on '{type_name}'; "
                    f"declare it 'static fn' or call it on an instance",
                    span,
                )
            # Static calls have no auto-deref chain — skip directly to build.
            return self.build_method_call(span, receiver, lookup, args, context_name)

        # auto-deref: insert deref nodes for each level in the deref chain
        for _ in range(lookup.deref_count):
            current_ty = self.__ctx.type_ctx[receiver.type_id]
            if isinstance(current_ty, (Type.PointerType, Type.RefType)):
                # pointer / reference deref
                receiver = HIR.Unary(span, UnaryOperator.Deref, receiver, current_ty.pointee_type, is_place=True)
            else:
                # Deref trait deref: call deref() method
                deref_lookup = self.__ctx.type_ctx.method_lookup(
                    receiver.type_id, receiver.span, "deref", None, []
                )
                assert deref_lookup is not None, f"Deref trait impl expected for type '{self.__ctx.type_ctx.get_name(receiver.type_id)}'"
                deref_call = self.build_method_call(span, receiver, deref_lookup, [], context_name)
                result_ty = self.__ctx.type_ctx[deref_call.type_id]
                if isinstance(result_ty, Type.PointerType):
                    # deref() returns a pointer → auto-deref the result (Deref trait special handling)
                    receiver = HIR.Unary(span, UnaryOperator.Deref, deref_call, result_ty.pointee_type, is_place=True)
                else:
                    receiver = deref_call

        if lookup.dynamic:
            receiver_ty = self.__ctx.type_ctx[receiver.type_id]
            assert isinstance(receiver_ty, Type.TraitObjectType)
            method_ty = self.__ctx.type_ctx[lookup.method_id]
            assert isinstance(method_ty, Type.MethodType)
            parameters = self.__ctx.type_ctx.get_params(lookup.method_id)
            coerced_args = [
                self.__expr.coerce(argument, parameter.type_id)
                for argument, parameter in zip(args, parameters)
            ]
            slot_index = 0
            for candidate_name, candidate_id in self.__ctx.type_ctx.get_trait_methods(receiver_ty.trait_type_id).items():
                candidate_ty = self.__ctx.type_ctx[candidate_id]
                assert isinstance(candidate_ty, Type.MethodType)
                if candidate_ty.custom_def.is_static:
                    continue
                if candidate_name == method_name:
                    break
                slot_index += 1
            return HIR.TraitObjectMethodCall(
                span=span,
                receiver=receiver,
                trait_type_id=receiver_ty.trait_type_id,
                method_id=lookup.method_id,
                slot_index=slot_index,
                args=coerced_args,
                type_id=self.__ctx.type_ctx.get_return_type(lookup.method_id),
                is_place=False,
            )

        return self.build_method_call(span, receiver, lookup, args, context_name)

    def handle_call(self, node: AST.Call) -> HIR.Expr:
        if isinstance(node.callee, AST.Identifier):
            assert self.__ctx.symbol_ctx is not None
            symbol = self.__ctx.symbol_ctx.lookup(node.callee.name)
            if isinstance(symbol, Symbol) and symbol.kind == SymbolKind.Function:
                function_ty = self.__ctx.type_ctx[symbol.type_id]
                if isinstance(function_ty, Type.FunctionType) and function_ty.custom_def.is_extern:
                    if not self.__ctx.ffi_allowed:
                        raise AnalysisError("extern C function calls require an ffi fn", node.span)
                    self.__ctx.names.record(node.callee.span, symbol, symbol.type_id, synthetic=node.callee.synthetic)
                    return self.__handle_function_call(node.span, symbol.type_id, node.callee.name, node.args)
            if isinstance(symbol, Symbol) and symbol.kind == SymbolKind.Function and self.__ctx.type_ctx.contains_generic(symbol.type_id):
                # A generic function is called through its symbol, not by
                # evaluating the callee as a value, so the reference is recorded
                # here: navigation, hover and signature help all need it.
                self.__ctx.names.record(node.callee.span, symbol, symbol.type_id, synthetic=node.callee.synthetic)
                return self.__handle_function_call(node.span, symbol.type_id, node.callee.name, node.args)

        callee = self.__expr.value(node.callee)
        if isinstance(callee, HIR.Ty):
            return self.__handle_type_call(node.span, callee, node.args)
        resolved = callee.type_id
        ty = self.__ctx.type_ctx[resolved]
        if isinstance(ty, Type.FunctionType):
            params = ty.parameters(self.__ctx.type_ctx)
            return self.__emit_concrete_call(node.span, callee, node.args, [p.type_id for p in params], ty.return_type(self.__ctx.type_ctx), resolved)
        if isinstance(ty, Type.ClosureType):
            return self.__emit_concrete_call(node.span, callee, node.args, [p.type_id for p in ty.parameters], ty.return_type, None)
        if isinstance(ty, Type.FunctionPointerType):
            return self.__emit_concrete_call(node.span, callee, node.args, ty.parameter_types, ty.return_type, None)

        raise AnalysisError("expression is not callable", node.span)

    def __emit_concrete_call(self, span: SrcSpan, callee: HIR.Expr, args: list[AST.Arg], param_types: Sequence[int], return_type: int, report_id: int | None) -> HIR.Expr:
        if self.__has_named_arg(args):
            raise AnalysisError("named arguments are not supported for callable values", span)
        if len(param_types) != len(args):
            raise AnalysisError(f"callable expects {len(param_types)} arguments, got {len(args)}", span)
        coerced_args = [self.__expr.coerce(self.__expr.argument_value(arg.value), pt) for arg, pt in zip(args, param_types)]
        if report_id is not None:
            self.__ctx.report_def(report_id)
        return HIR.Invoke(span=span, callable=callee, args=coerced_args, type_id=return_type, is_place=False)

    def handle_method_call(self, node: AST.MethodCall) -> HIR.Expr:
        receiver = self.__expr.value(node.receiver)
        if isinstance(receiver, HIR.Ty):
            return self.__handle_static_or_variant_method_call(node, receiver)

        return self.__handle_instance_method_call(node, receiver)

    def handle_trait_call(self, node: AST.TraitCall) -> HIR.MethodCall:
        trait = self.__expr.value(node.trait)
        if not isinstance(trait, HIR.Ty):
            raise AnalysisError("trait-qualified call requires a trait", node.span)
        args = self.__resolve_positional_args(node.args, "trait-qualified call")
        self_type = self.__resolve_type_source(node.self_type, args, node.span)
        trait_args = [
            self.__resolve_type_source(source, args, node.span) if source is not None else None
            for source in node.trait_args
        ]
        return self.__build_trait_call(node.span, trait.type_id, self_type, trait_args, node.method_name.name, [], args)

    def __resolve_type_source(self, source: AST.TypeSource, args: list[HIR.Expr], span: SrcSpan) -> int:
        if isinstance(source, AST.ArgumentType):
            return self.__ctx.type_ctx.default_literals(args[source.index].type_id)
        if isinstance(source, AST.CallableReturnType):
            return_type = self.__ctx.current_return_type()
            if return_type is None:
                raise AnalysisError("call requires an enclosing function or method", span)
            return return_type
        return self.__ctx.resolve_type(source)

    def __build_trait_call(
        self, span: SrcSpan, trait_type: int, self_type: int, trait_args: list[int | None],
        method_name: str, generic_args: list[int], args: list[HIR.Expr],
    ) -> HIR.MethodCall:
        lookup = self.__ctx.type_ctx.trait_method_lookup(
            self_type, trait_type, trait_args, method_name, generic_args,
            [arg.type_id for arg in args], span,
        )
        receiver = HIR.Ty(span=span, type_id=self_type, is_place=False)
        return self.build_method_call(span, receiver, lookup, args, "trait-qualified call")

    def __handle_function_call(self, span: SrcSpan, func_type_id: int, func_name: str, args: list[AST.Arg]) -> HIR.Expr:
        if self.__has_named_arg(args):
            raise AnalysisError(f"named arguments are not supported for function call '{func_name}'", span)

        func_ty = self.__ctx.type_ctx[func_type_id]
        if not isinstance(func_ty, Type.FunctionType):
            raise AnalysisError(f"'{func_name}' is not a function", span)

        if not self.__ctx.ffi_allowed and (
            func_ty.custom_def.ffi_only
            or any(self.__ctx.type_ctx.contains_ffi_type(item.type_id) for item in func_ty.custom_def.parameters)
            or self.__ctx.type_ctx.contains_ffi_type(func_ty.custom_def.return_type)
        ):
            raise AnalysisError("FFI-only function requires an ffi fn", span)

        parameters = func_ty.parameters(self.__ctx.type_ctx)
        expected_type_ids = [param.type_id for param in parameters]
        coerced_args, inference = self.__infer_arguments(span, expected_type_ids, args, f"function call '{func_name}'")

        instantiated_func_id = inference.instantiate(func_type_id)
        # report reachable instantiated function to the semantic context
        if not func_ty.custom_def.is_extern:
            self.__ctx.report_def(instantiated_func_id)

        instantiated_func_ty = self.__ctx.type_ctx[instantiated_func_id]
        assert isinstance(instantiated_func_ty, Type.FunctionType)
        return HIR.Call(
            span=span,
            func=instantiated_func_id,
            args=coerced_args,
            type_id=instantiated_func_ty.return_type(self.__ctx.type_ctx),
            is_place=False,
        )

    def __handle_type_call(self, span: SrcSpan, callable_type: HIR.Ty, args: list[AST.Arg]) -> HIR.Expr:
        ty = self.__ctx.type_ctx[callable_type.type_id]

        if isinstance(ty, Type.FunctionType):
            return self.__handle_function_call(span, callable_type.type_id, self.__ctx.type_ctx.get_name(callable_type.type_id), args)

        if isinstance(ty, Type.StructType):
            return self.__handle_struct_construction(span, callable_type.type_id, args)

        if isinstance(ty, (Type.IntType, Type.FloatType, Type.IntLiteralType, Type.FloatLiteralType, Type.CharType)):
            return self.__handle_cast(span, callable_type.type_id, args)

        raise AnalysisError(f"type '{self.__ctx.type_ctx.get_name(callable_type.type_id)}' is not callable", span)

    def __handle_struct_construction(self, span: SrcSpan, struct_type_id: int, args: list[AST.Arg]) -> HIR.Expr:
        struct_ty = self.__ctx.type_ctx[struct_type_id]
        assert isinstance(struct_ty, Type.StructType)

        fields = self.__ctx.type_ctx.get_struct_fields(struct_type_id)
        self.__record_field_names(args, fields)
        coerced_fields, inference = self.__resolve_named_or_positional_struct_args(span, struct_type_id, fields, args)

        instantiated_struct_id = inference.instantiate(struct_type_id)
        return HIR.StructConstruct(span=span, struct_id=instantiated_struct_id, field_values=coerced_fields, type_id=instantiated_struct_id, is_place=False)

    def __record_field_names(self, args: list[AST.Arg], fields: list[Type.StructField]) -> None:
        """Record ``field = value`` names in a construction as references.

        The HIR keeps only the field *names* of a construction, so the name span
        has to be captured here, where the AST argument and the resolved field
        are both in hand.
        """
        for arg in args:
            if arg.name is None:
                continue
            for field in fields:
                if field.name == arg.name.name:
                    self.__ctx.names.record(arg.name.span, field, field.type_id)
                    break

    def __handle_cast(self, span: SrcSpan, target_type_id: int, args: list[AST.Arg]) -> HIR.Expr:
        if self.__has_named_arg(args):
            raise AnalysisError("named arguments are not supported for type casts", span)

        if len(args) != 1:
            raise AnalysisError("type casts accept exactly one argument", span)

        value = self.__expr.value(args[0].value)
        source_type = self.__ctx.type_ctx[value.type_id]
        target_type = self.__ctx.type_ctx[target_type_id]
        if isinstance(source_type, Type.BoolType) and isinstance(target_type, (Type.IntType, Type.IntLiteralType)):
            raise AnalysisError("cannot convert bool to an integer", span)

        return HIR.Cast(span=span, value=value, target_type=target_type_id, type_id=target_type_id, is_place=False)

    def __handle_instance_method_call(self, node: AST.MethodCall, receiver: HIR.Expr) -> HIR.Expr:
        args = self.__resolve_positional_args(node.args, "method call")
        return self.dispatch_method_call(
            node.span,
            receiver,
            node.method_name.name,
            [self.__ctx.resolve_type(generic) for generic in node.generics] if node.generics else None,
            args,
            "method call",
        )

    def __handle_static_or_variant_method_call(self, node: AST.MethodCall, receiver: HIR.Ty) -> HIR.Expr:
        ty = self.__ctx.type_ctx[receiver.type_id]

        if isinstance(ty, Type.TraitType):
            return self.__handle_trait_qualified_call(node, ty)

        if isinstance(ty, Type.EnumType):
            variant = ty.get_variant_by_name(node.method_name.name, self.__ctx.type_ctx)
            if variant is not None:
                return self.build_variant_construction(node.span, receiver.type_id, variant, node.args)

        args = self.__resolve_positional_args(node.args, "static method call")
        return self.dispatch_method_call(
            node.span,
            receiver,
            node.method_name.name,
            [self.__ctx.resolve_type(generic) for generic in node.generics] if node.generics else None,
            args,
            "static method call",
        )

    def __handle_trait_qualified_call(self, node: AST.MethodCall, trait_ty: Type.TraitType) -> HIR.Expr:
        if not node.generics:
            raise AnalysisError("trait-qualified call requires an explicit Self type", node.span)
        method_name = node.method_name.name
        declared_id = self.__ctx.type_ctx.get_trait_methods(trait_ty.type_id).get(method_name)
        if declared_id is None:
            raise AnalysisError(f"Unknown trait method '{method_name}'", node.span)
        declared_ty = self.__ctx.type_ctx[declared_id]
        assert isinstance(declared_ty, Type.MethodType)
        self_type_id = self.__ctx.resolve_type(node.generics[0])
        trait_type_id = self.__complete_qualified_trait(node, trait_ty, self_type_id)
        trait_args = list(self.__ctx.type_ctx[trait_type_id].generic_args)
        method_generics = [self.__ctx.resolve_type(generic) for generic in node.generics[1:]]

        if declared_ty.is_static:
            args = self.__resolve_positional_args(node.args, "trait-qualified call")
            return self.__build_trait_call(
                node.span, trait_type_id, self_type_id, trait_args, method_name, method_generics, args,
            )

        return self.__handle_qualified_instance_call(
            node, trait_type_id, trait_args, self_type_id, method_name, method_generics,
        )

    def __complete_qualified_trait(self, node: AST.MethodCall, trait_ty: Type.TraitType, self_type_id: int) -> int:
        if isinstance(node.receiver, AST.Identifier):
            return self.__ctx.type_ctx.complete_instance(trait_ty.type_id, [], self_type_id, node.span)
        return trait_ty.type_id

    def __handle_qualified_instance_call(
        self, node: AST.MethodCall, trait_type_id: int, trait_args: list[int], self_type_id: int,
        method_name: str, method_generics: list[int],
    ) -> HIR.Expr:
        if not node.args:
            raise AnalysisError("trait-qualified instance method call requires a receiver argument", node.span)
        if node.args[0].name is not None:
            raise AnalysisError(
                "trait-qualified instance method call requires a positional receiver argument",
                node.args[0].span,
            )
        receiver_value = self.__expr.value(node.args[0].value)
        receiver_value = self.__expr.coerce(receiver_value, self.__ctx.type_ctx.alloc_ref(self_type_id))
        receiver = HIR.Unary(
            span=receiver_value.span,
            op=UnaryOperator.Deref,
            operand=receiver_value,
            type_id=self_type_id,
            is_place=True,
        )
        args: list[HIR.Expr] = []
        for arg in node.args[1:]:
            if arg.name is not None:
                raise AnalysisError("named arguments are not supported for trait-qualified call", arg.name.span)
            args.append(self.__expr.argument_value(arg.value))

        lookup = self.__ctx.type_ctx.trait_method_lookup(
            self_type_id, trait_type_id, trait_args, method_name, method_generics,
            [arg.type_id for arg in args], node.span,
        )
        method_ty = self.__ctx.type_ctx[lookup.method_id]
        assert isinstance(method_ty, Type.MethodType)
        if method_ty.custom_def.is_static:
            raise AnalysisError("trait-qualified instance method resolved to a static implementation", node.span)
        return self.build_method_call(node.span, receiver, lookup, args, "trait-qualified call")

    def build_method_call(self, span: SrcSpan, receiver: HIR.Expr, lookup: LookupResult, args: list[HIR.Expr], context_name: str) -> HIR.MethodCall:
        """Construct HIR.MethodCall from a successful `method_lookup` result.

        Handles GenericInference + coercion for receiver and args,
        reports the instantiated method via DefinitionState.report_def,
        and returns a fully-typed HIR.MethodCall node.

        `lookup.method_id` is expected to be an instantiated/concrete method type id.
        """
        method_type = self.__ctx.type_ctx[lookup.method_id]
        assert isinstance(method_type, Type.MethodType)
        if not self.__ctx.ffi_allowed and (
            method_type.custom_def.ffi_only
            or any(self.__ctx.type_ctx.contains_ffi_type(item.type_id) for item in method_type.custom_def.parameters)
            or self.__ctx.type_ctx.contains_ffi_type(method_type.custom_def.return_type)
        ):
            raise AnalysisError("FFI-only method requires an ffi fn", span)
        parameters = method_type.parameters(self.__ctx.type_ctx)
        expected_type_ids = [method_type.receiver_type(self.__ctx.type_ctx)] + [param.type_id for param in parameters]

        coerced_receiver, coerced_args, inference = self.__infer_receiver_and_args(span, receiver, expected_type_ids, args, context_name)
        # A Self-bound call in an abstract trait body resolves to a declaration,
        # which may have no procedure body. The concrete cloned method is checked
        # separately and reports its selected impl method there.
        if not isinstance(self.__ctx.type_ctx[lookup.impl.target], Type.SelfType):
            self.__ctx.report_def(lookup.method_id)

        return HIR.MethodCall(
            span=span,
            receiver=coerced_receiver,
            method_id=lookup.method_id,
            args=coerced_args,
            type_id=inference.instantiate(method_type.return_type(self.__ctx.type_ctx)),
            is_place=False,
        )

    def build_variant_construction(self, span: SrcSpan, enum_type_id: int, variant: Type.EnumVariant, args: list[AST.Arg]) -> HIR.Expr:
        if not args:
            if variant.payload_type is not None:
                raise AnalysisError(f"variant '{variant.name}' expects an argument", span)
            inference = GenericInference(self.__ctx.type_ctx, span)
            return self.__finish_variant_construction(span, enum_type_id, variant, None, inference)

        if self.__has_named_arg(args):
            if variant.payload_type is not None:
                self.__record_field_names(
                    args, self.__ctx.type_ctx.get_struct_fields(variant.payload_type)
                )
            coerced_args, inference = self.__resolve_named_variant_args(span, variant, args)
            return self.__finish_variant_construction(span, enum_type_id, variant, coerced_args, inference)

        if variant.payload_type is None:
            raise AnalysisError(f"variant '{variant.name}' does not take any arguments", span)

        # payload_type is always a StructType when it is not None.
        payload_ty = self.__ctx.type_ctx[variant.payload_type]
        assert isinstance(payload_ty, Type.StructType)
        fields = self.__ctx.type_ctx.get_struct_fields(payload_ty.type_id)
        if len(args) != len(fields):
            raise AnalysisError(f"variant '{variant.name}' expects {len(fields)} arguments, got {len(args)}", span)

        arg_values = [self.__expr.argument_value(arg.value) for arg in args]
        field_type_ids = [field.type_id for field in fields]

        inference = GenericInference(self.__ctx.type_ctx, span)
        inference.constrain_arguments((field_type, value.type_id) for field_type, value in zip(field_type_ids, arg_values))

        coerced_values = [self.__expr.coerce(val, inference.instantiate(field_type_id)) for field_type_id, val in zip(field_type_ids, arg_values)]
        args_dict = {field.name: val for field, val in zip(fields, coerced_values)}
        return self.__finish_variant_construction(span, enum_type_id, variant, args_dict, inference)

    def __finish_variant_construction(
        self, span: SrcSpan, enum_type_id: int, variant: Type.EnumVariant,
        args: dict[str, HIR.Expr] | None, inference: GenericInference,
    ) -> HIR.VariantConstruct:
        """Require a concrete enum identity and instantiate its selected payload."""
        instantiated_enum_id = inference.instantiate(enum_type_id)
        payload_type = None
        if variant.payload_type is not None:
            payload_type = inference.instantiate(variant.payload_type)

        concrete_variant = Type.EnumVariant(
            name=variant.name, payload_type=payload_type,
            discriminant=variant.discriminant, span=variant.span,
        )
        return HIR.VariantConstruct(
            span=span, enum_id=instantiated_enum_id, variant=concrete_variant,
            args=args, type_id=instantiated_enum_id, is_place=False,
        )

    def __resolve_positional_args(self, args: list[AST.Arg], context_name: str) -> list[HIR.Expr]:
        if self.__has_named_arg(args):
            raise AnalysisError(f"named arguments are not supported for {context_name}", args[0].span)
        return [self.__expr.argument_value(arg.value) for arg in args]

    def __infer_arguments(self, span: SrcSpan, expected_type_ids: list[int], args: list[AST.Arg], context_name: str) -> tuple[list[HIR.Expr], GenericInference]:
        if len(expected_type_ids) != len(args):
            raise AnalysisError(f"{context_name} expects {len(expected_type_ids)} arguments, got {len(args)}", span)

        inference = GenericInference(self.__ctx.type_ctx, span)
        values = [self.__expr.argument_value(arg.value) for arg in args]
        inference.constrain_arguments(
            (expected, self.__decayed_type_for_inference(expected, value.type_id))
            for expected, value in zip(expected_type_ids, values)
        )

        coerced_args = [self.__expr.coerce(value, inference.instantiate(expected_type_id)) for expected_type_id, value in zip(expected_type_ids, values)]
        return coerced_args, inference

    def __infer_receiver_and_args(self, span: SrcSpan, receiver: HIR.Expr, expected_type_ids: list[int], args: list[HIR.Expr], context_name: str) -> tuple[HIR.Expr, list[HIR.Expr], GenericInference]:
        if len(expected_type_ids) != len(args) + 1:
            raise AnalysisError(f"{context_name} expects {len(expected_type_ids) - 1} arguments, got {len(args)}", span)

        inference = GenericInference(self.__ctx.type_ctx, span)
        inference.constrain(expected_type_ids[0], receiver.type_id)
        inference.constrain_arguments(
            (expected, self.__decayed_type_for_inference(expected, value.type_id))
            for expected, value in zip(expected_type_ids[1:], args)
        )

        coerced_receiver = self.__expr.coerce(receiver, inference.instantiate(expected_type_ids[0]))
        coerced_args = [self.__expr.coerce(value, inference.instantiate(expected_type_id)) for expected_type_id, value in zip(expected_type_ids[1:], args)]
        return coerced_receiver, coerced_args, inference

    def __decayed_type_for_inference(self, expected_type_id: int, actual_type_id: int) -> int:
        """Expose array decay to generic argument inference.

        The actual coercion is still emitted by ExprChecker.coerce().  This
        helper only supplies the post-decay shape while solving generic type
        parameters; keeping it here avoids changing method overload lookup.
        """
        expected_ty = self.__ctx.type_ctx[expected_type_id]
        if not isinstance(expected_ty, Type.PointerType):
            return actual_type_id

        expected_pointee_ty = self.__ctx.type_ctx[expected_ty.pointee_type]
        actual_ty = self.__ctx.type_ctx[actual_type_id]
        if isinstance(actual_ty, Type.ArrayType) and not isinstance(expected_pointee_ty, Type.ArrayType):
            return self.__ctx.type_ctx.alloc_pointer(actual_ty.element_type)
        if isinstance(actual_ty, Type.PointerType):
            actual_pointee_ty = self.__ctx.type_ctx[actual_ty.pointee_type]
            if isinstance(actual_pointee_ty, Type.ArrayType) and not isinstance(expected_pointee_ty, Type.ArrayType):
                return self.__ctx.type_ctx.alloc_pointer(actual_pointee_ty.element_type)
        return actual_type_id

    def __resolve_named_or_positional_struct_args(self, span: SrcSpan, struct_type_id: int, fields: list[Type.StructField], args: list[AST.Arg]) -> tuple[dict[str, HIR.Expr], GenericInference]:
        if not args:
            inference = GenericInference(self.__ctx.type_ctx, span)
            return {}, inference

        if self.__has_named_arg(args):
            if any(arg.name is None for arg in args):
                raise AnalysisError("named and positional arguments cannot be mixed", span)

            field_by_name = {field.name: field for field in fields}
            resolved_values: dict[str, HIR.Expr] = {}
            for arg in args:
                assert arg.name is not None
                field = field_by_name.get(arg.name.name)
                if field is None:
                    raise AnalysisError(f"unknown field '{arg.name.name}' in struct constructor", arg.name.span)
                if field.name in resolved_values:
                    raise AnalysisError(f"duplicate field '{field.name}' in struct constructor", arg.name.span)
                resolved_values[field.name] = self.__expr.argument_value(arg.value)

            if len(resolved_values) != len(fields):
                missing = [field.name for field in fields if field.name not in resolved_values]
                if missing:
                    raise AnalysisError(f"missing struct fields: {', '.join(missing)}", span)
            inference = GenericInference(self.__ctx.type_ctx, span)
            inference.constrain_arguments((field.type_id, resolved_values[field.name].type_id) for field in fields)

            return (
                {
                    field.name: self.__expr.coerce(resolved_values[field.name], inference.instantiate(field.type_id))
                    for field in fields
                },
                inference,
            )

        if len(args) != len(fields):
            raise AnalysisError(
                f"struct '{self.__ctx.type_ctx.get_name(struct_type_id)}' expects {len(fields)} fields, got {len(args)}",
                span,
            )

        inference = GenericInference(self.__ctx.type_ctx, span)
        values = [self.__expr.argument_value(arg.value) for arg in args]
        inference.constrain_arguments((field.type_id, value.type_id) for field, value in zip(fields, values))

        return (
            {
                field.name: self.__expr.coerce(value, inference.instantiate(field.type_id))
                for field, value in zip(fields, values)
            },
            inference,
        )

    def __resolve_named_variant_args(self, span: SrcSpan, variant: Type.EnumVariant, args: list[AST.Arg]) -> tuple[dict[str, HIR.Expr], GenericInference]:
        if any(arg.name is None for arg in args):
            raise AnalysisError("named and positional arguments cannot be mixed", span)
        if variant.payload_type is None:
            raise AnalysisError(f"variant '{variant.name}' does not take any arguments", span)

        payload_ty = self.__ctx.type_ctx[variant.payload_type]
        assert isinstance(payload_ty, Type.StructType)
        fields = self.__ctx.type_ctx.get_struct_fields(payload_ty.type_id)
        field_by_name = {field.name: field for field in fields}

        resolved_values: dict[str, HIR.Expr] = {}
        for arg in args:
            assert arg.name is not None
            field = field_by_name.get(arg.name.name)
            if field is None:
                raise AnalysisError(f"unknown field '{arg.name.name}' in variant '{variant.name}'", arg.name.span)
            if field.name in resolved_values:
                raise AnalysisError(f"duplicate field '{field.name}' in variant '{variant.name}'", arg.name.span)
            resolved_values[field.name] = self.__expr.argument_value(arg.value)

        if len(resolved_values) != len(fields):
            missing = [field.name for field in fields if field.name not in resolved_values]
            if missing:
                raise AnalysisError(f"missing variant fields: {', '.join(missing)}", span)

        inference = GenericInference(self.__ctx.type_ctx, span)
        inference.constrain_arguments((field.type_id, resolved_values[field.name].type_id) for field in fields)

        coerced_args = {
            field.name: self.__expr.coerce(resolved_values[field.name], inference.instantiate(field.type_id))
            for field in fields
        }
        return coerced_args, inference

    def __has_named_arg(self, args: list[AST.Arg]) -> bool:
        return any(arg.name is not None for arg in args)
