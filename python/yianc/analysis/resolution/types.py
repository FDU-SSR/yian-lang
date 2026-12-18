from __future__ import annotations

from collections.abc import Callable
from typing import TYPE_CHECKING

from yianc.analysis.const_eval import ConstantExpressionEvaluator, ConstantValue, TargetLayout
from yianc.analysis.error import AnalysisError, unresolved_name
from yianc.analysis.facts.names import NameReferences
from yianc.analysis.symbol.symbol import AliasSymbol, Symbol, SymbolKind
from yianc.analysis.resolution.aliases import AliasRegistry
from yianc.analysis.ty import ty as Type
from yianc.analysis.unit import hir as HIR
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.lex.token import IntLiteral
from yianc.frontend.parse import ast_type as ASTTy
from yianc.frontend.parse.ast_type import (ASTType, ConstExpr,
                                              GenericConstExpr,
                                              LiteralConstExpr)

if TYPE_CHECKING:
    from yianc.analysis.symbol.context import SymbolCtx
    from yianc.analysis.ty.context import TypeCtx


class TypeResolver:
    def __init__(
        self,
        type_ctx: TypeCtx,
        names: NameReferences,
        constant_value: Callable[[Symbol], tuple[ConstantValue, int]],
        aliases: AliasRegistry,
    ):
        self.__ctx = type_ctx
        self.__names = names
        self.__constant_value = constant_value
        self.__aliases = aliases
        self.__const_eval = ConstantExpressionEvaluator(
            type_ctx,
            TargetLayout(lambda _type_id: 0, lambda _type_id: 0),
            "type-level constant expression",
        )

    INT_MAPPING = {
        (True, 1): 14,
        (True, 2): 15,
        (True, 4): 16,
        (True, 8): 17,
        (False, 1): 18,
        (False, 2): 19,
        (False, 4): 20,
        (False, 8): 21,
    }

    FLOAT_MAPPING = {
        2: 22,
        4: 23,
        8: 24,
    }

    def resolve(self, ty: ASTType, symbol_ctx: SymbolCtx) -> int:
        """Resolve source syntax to a semantic type, expanding transparent aliases."""
        return self.__resolve(ty, symbol_ctx)

    def resolve_const_expr(self, const_expr: ConstExpr, symbol_ctx: SymbolCtx) -> int:
        """Resolve a type-level integer expression to its constant type ID."""
        return self.__resolve_const_expr(const_expr, symbol_ctx)

    def resolve_symbol(self, symbol: Symbol | AliasSymbol, arguments: list[int] | None = None,
                       span: SrcSpan | None = None) -> int:
        """Apply declaration parameters before producing a semantic type ID."""
        use_span = span or symbol.span or SrcSpan.empty()
        if isinstance(symbol, AliasSymbol):
            if arguments is None:
                return self.__aliases.template(symbol.alias_id)
            return self.__aliases.apply(symbol.alias_id, arguments, use_span)
        if arguments is None:
            return symbol.type_id
        ty = self.__ctx[symbol.type_id]
        if not isinstance(ty, Type.CustomType):
            raise AnalysisError("Generic argument count mismatch", use_span)
        if isinstance(ty, (Type.StructType, Type.EnumType, Type.TraitType)):
            return self.__ctx.complete_instance(symbol.type_id, arguments, None, use_span)
        if len(arguments) != len(ty.custom_def.generics):
            raise AnalysisError("Generic argument count mismatch", use_span)
        normalized = [self.__normalize_generic_argument(generic, argument, use_span)
                      for generic, argument in zip(ty.custom_def.generics, arguments, strict=True)]
        return self.__ctx.alloc_instance(symbol.type_id, normalized)

    def resolve_generic_argument(self, argument: ASTType | ConstExpr, symbol_ctx: SymbolCtx) -> int:
        """Resolve one generic argument, whether it denotes a type or a constant."""
        return self.__resolve_generic_arg(argument, symbol_ctx)

    def __normalize_generic_argument(self, generic: int, argument: int, span: SrcSpan) -> int:
        parameter = self.__ctx[generic]
        actual = self.__ctx[argument]
        if not isinstance(parameter, Type.ConstGenericType) or not isinstance(actual, Type.LiteralValueType):
            return argument
        expected = self.__ctx[parameter.value_type]
        if isinstance(expected, Type.IntType):
            bits = expected.size * 8
            low = -(1 << (bits - 1)) if expected.signed else 0
            high = (1 << (bits - int(expected.signed))) - 1
            if not low <= actual.value <= high:
                raise AnalysisError("constant argument is out of range", span)
        elif isinstance(expected, Type.BoolType) and not isinstance(actual.value, bool):
            raise AnalysisError("boolean argument requires a boolean constant", span)
        return self.__ctx.alloc_literal_value(actual.value, parameter.value_type)

    def __resolve(self, ty: ASTType, symbol_ctx: SymbolCtx) -> int:
        """Resolve each type constructor from its semantic components."""
        match ty:
            case ASTTy.IntType(signed=signed, width=width):
                return self.INT_MAPPING[(signed, width)]
            case ASTTy.CScalarType(name=name):
                if not symbol_ctx.allows_ffi:
                    raise AnalysisError("C ABI types require FFI permission", ty.span)
                return {
                    "c_int": self.__ctx.c_int_id,
                    "c_uint": self.__ctx.c_uint_id,
                    "c_size": self.__ctx.c_size_id,
                    "c_char": self.__ctx.c_char_id,
                }[name]
            case ASTTy.CPtrType(pointee_type=pointee_type):
                if not symbol_ctx.allows_ffi:
                    raise AnalysisError("cptr<T> requires FFI permission", ty.span)
                return self.__ctx.alloc_cptr(self.resolve(pointee_type, symbol_ctx))
            case ASTTy.FloatType(width=width):
                return self.FLOAT_MAPPING[width]
            case ASTTy.BoolType():
                return self.__ctx.bool_id
            case ASTTy.StrType():
                return self.__ctx.str_id
            case ASTTy.CharType():
                return self.__ctx.char_id
            case ASTTy.VoidType():
                return self.__ctx.void_id
            case ASTTy.NeverType():
                return self.__ctx.never_id
            case ASTTy.ArrayType(element_type=element_type, size=size):
                element_type_id = self.resolve(element_type, symbol_ctx)
                size_id = self.__resolve_const_expr(size, symbol_ctx)
                length_ty = self.__ctx[size_id]
                if isinstance(length_ty, Type.LiteralValueType) and (
                    type(length_ty.value) is not int or length_ty.value < 0
                ):
                    raise AnalysisError("array length must be a non-negative integer", size.span)
                return self.__ctx.alloc_array(element_type_id, size_id)
            case ASTTy.TupleType(element_types=element_types):
                element_type_ids = [self.resolve(et, symbol_ctx) for et in element_types]
                return self.__ctx.alloc_tuple(element_type_ids)
            case ASTTy.PointerType(pointee_type=pointee_type):
                pointee_type_id = self.resolve(pointee_type, symbol_ctx)
                return self.__ctx.alloc_pointer(pointee_type_id)
            case ASTTy.RefType(pointee_type=pointee_type):
                pointee_type_id = self.resolve(pointee_type, symbol_ctx)
                self.__check_trait_ref_arguments(pointee_type, pointee_type_id, symbol_ctx)
                return self.__ctx.alloc_ref(pointee_type_id)
            case ASTTy.SliceType(element_type=element_type):
                element_type_id = self.resolve(element_type, symbol_ctx)
                return self.__ctx.alloc_slice(element_type_id)
            case ASTTy.NamedType(name=name):
                symbol = symbol_ctx.lookup(name.name)
                if symbol is None:
                    raise unresolved_name(name.name, ty.span, "Undefined type: ")
                if symbol.kind not in (SymbolKind.Type, SymbolKind.ConstGeneric, SymbolKind.Alias):
                    raise AnalysisError(f"{name} is not a type", ty.span)
                # Record the name as written: editors navigate and hover type
                # annotations, which no HIR expression represents.
                type_id = self.resolve_symbol(symbol, span=name.span)
                self.__check_alias_access(symbol, symbol_ctx, name.span)
                self.__names.record(name.span, symbol, type_id)
                return type_id
            case ASTTy.InstanceType(base=base, generic_args=generic_args, bindings=bindings):
                if bindings:
                    raise AnalysisError("named generic bindings are only allowed in impl conditions", ty.span)
                # Hardcoded type constructors (Tuple / Fn) are not
                # registered symbols — intercept by name first.
                arg_ids = [self.__resolve_generic_arg(arg, symbol_ctx) for arg in generic_args]
                if isinstance(base, ASTTy.NamedType):
                    type_id = self.__ctx.try_builtin_ctor(base.name.name, arg_ids)
                    if type_id is not None:
                        return type_id
                    symbol = symbol_ctx.lookup(base.name.name)
                    if symbol is not None and symbol.kind in (SymbolKind.Type, SymbolKind.Alias):
                        type_id = self.resolve_symbol(symbol, arg_ids, ty.span)
                        self.__check_alias_access(symbol, symbol_ctx, ty.span)
                        self.__names.record(base.name.span, symbol, type_id)
                        return type_id
                base_type_id = self.__resolve(base, symbol_ctx)
                return self.__ctx.alloc_instance(base_type_id, arg_ids)
            case ASTTy.FunctionType(param_types=param_types, return_type=return_type):
                param_type_ids = [self.resolve(pt, symbol_ctx) for pt in param_types]
                return_type_id = self.__ctx.void_id if return_type is None else self.resolve(return_type, symbol_ctx)
                return self.__ctx.alloc_function_pointer(param_type_ids, return_type_id)
            case ASTTy.DeducedType():
                raise AnalysisError("Cannot resolve deduced type '_'", ty.span)
            case ASTTy.ProjectionType(base=base, name=member, target=target):
                member_name = member.name
                if target is not None:
                    receiver = self.resolve(target, symbol_ctx)
                    trait_id = self.__resolve_projection_trait(base, receiver, symbol_ctx)
                    projection_id = self.__ctx.alloc_projection(receiver, trait_id, member_name)
                    return self.__ctx.resolve_projection_type(projection_id)
                base_id = self.resolve(base, symbol_ctx)
                trait_id: int | None = None
                base_ty = self.__ctx[base_id]
                if isinstance(base_ty, Type.SelfType):
                    trait_id = base_ty.trait_type_id
                projection_id = self.__ctx.alloc_projection(base_id, trait_id, member_name)
                return self.__ctx.resolve_projection_type(projection_id)

    def __check_alias_access(self, symbol: Symbol | AliasSymbol, scope: SymbolCtx, span: SrcSpan) -> None:
        if isinstance(symbol, AliasSymbol) and not scope.allows_ffi \
                and self.__ctx.contains_ffi_type(self.__aliases.template(symbol.alias_id)):
            raise AnalysisError("C ABI types require FFI permission", span)

    def __check_trait_ref_arguments(
        self,
        ast_type: ASTType,
        type_id: int,
        symbol_ctx: SymbolCtx,
    ) -> None:
        """Reject bare generic trait names before `T&` erases source syntax."""
        if not isinstance(ast_type, ASTTy.NamedType):
            return
        symbol = symbol_ctx.lookup(ast_type.name.name)
        if symbol is None or symbol.kind not in (SymbolKind.Type, SymbolKind.Alias):
            return
        if isinstance(self.__ctx[type_id], Type.TraitType) \
                and isinstance(symbol, AliasSymbol) and self.__aliases.generics(symbol.alias_id):
            raise AnalysisError(
                f"trait object type '{self.__ctx.get_name(type_id)}' requires all generic arguments",
                ast_type.span,
            )
        trait_type_id = type_id
        trait_ty = self.__ctx[trait_type_id]
        if isinstance(trait_ty, Type.TraitType) and trait_ty.custom_def.generics:
            formals = set(trait_ty.custom_def.generics)
            if any(argument in formals or isinstance(self.__ctx[argument], Type.SelfType)
                   for argument in trait_ty.generic_args):
                raise AnalysisError(
                    f"trait object type '{self.__ctx.get_name(trait_type_id)}' requires all generic arguments",
                    ast_type.span,
                )

    def __resolve_projection_trait(self, syntax: ASTType, receiver: int, symbol_ctx: SymbolCtx) -> int:
        match syntax:
            case ASTTy.NamedType(name=name):
                base_name = name.name
                explicit: list[int] = []
            case ASTTy.InstanceType(base=ASTTy.NamedType(name=name), generic_args=generic_args, bindings=bindings):
                if bindings:
                    raise AnalysisError("named generic bindings are only allowed in impl conditions", syntax.span)
                base_name = name.name
                explicit = [self.__resolve_generic_arg(arg, symbol_ctx) for arg in generic_args]
            case _:
                raise AnalysisError("qualified projection requires a trait", syntax.span)
        symbol = symbol_ctx.lookup_typed(base_name)
        if symbol is None or symbol.kind != SymbolKind.Type:
            raise AnalysisError(f"qualified projection requires a trait: '{base_name}'", syntax.span)
        trait_ty = self.__ctx[symbol.type_id]
        if not isinstance(trait_ty, Type.TraitType):
            raise AnalysisError(f"qualified projection requires a trait: '{base_name}'", syntax.span)
        return self.__ctx.complete_instance(symbol.type_id, explicit, receiver, syntax.span)

    def __resolve_const_expr(self, const_expr: ConstExpr, symbol_ctx: SymbolCtx) -> int:
        match const_expr:
            case LiteralConstExpr(literal=IntLiteral(value=value, suffix=suffix)):
                value_type = self.__integer_literal_type(suffix, self.__ctx.u64_id, const_expr.span)
                return self.__ctx.alloc_literal_value(value, value_type)
            case GenericConstExpr(name=name):
                symbol = symbol_ctx.lookup(name.name)
                if symbol is None:
                    raise unresolved_name(name.name, const_expr.span, "Undefined const generic '", "'")
                if isinstance(symbol, AliasSymbol):
                    raise AnalysisError(f"'{name.name}' is not a compile-time constant", const_expr.span)
                if symbol.kind == SymbolKind.Constant:
                    value, value_type = self.__constant_value(symbol)
                    self.__names.record(name.span, symbol, value_type)
                    value_ty = self.__ctx[value_type]
                    if type(value) is int and isinstance(value_ty, Type.IntType):
                        return self.__ctx.alloc_literal_value(value, value_type)
                    if type(value) is bool and isinstance(value_ty, Type.BoolType):
                        return self.__ctx.alloc_literal_value(value, value_type)
                    raise AnalysisError(
                        f"'{name.name}' cannot be used as a compile-time generic argument",
                        const_expr.span,
                    )
                if symbol.kind not in (SymbolKind.Type, SymbolKind.ConstGeneric):
                    raise AnalysisError(f"'{name.name}' is not a compile-time constant", const_expr.span)
                self.__names.record(name.span, symbol, symbol.type_id)
                return symbol.type_id
            case ASTTy.UnaryConstExpr() | ASTTy.BinaryConstExpr():
                value, type_id = self.__evaluate_const_tree(const_expr, symbol_ctx)
                if value is None:
                    raise AnalysisError(
                        "arithmetic on an unresolved const generic is not supported",
                        const_expr.span,
                    )
                assert type(value) is int
                if isinstance(self.__ctx[type_id], Type.IntLiteralType):
                    type_id = self.__ctx.i64_id if value < 0 else self.__ctx.u64_id
                return self.__ctx.alloc_literal_value(value, type_id)
            case _:
                raise AnalysisError(f"Unsupported const expression: {const_expr}", const_expr.span)

    def __resolve_generic_arg(self, arg: ASTType | ConstExpr, symbol_ctx: SymbolCtx) -> int:
        match arg:
            case LiteralConstExpr() | GenericConstExpr() | ASTTy.UnaryConstExpr() | ASTTy.BinaryConstExpr():
                return self.__resolve_const_expr(arg, symbol_ctx)
            case ASTTy.NamedType(name=name):
                symbol = symbol_ctx.lookup(name.name)
                if isinstance(symbol, Symbol) and symbol.kind == SymbolKind.Constant:
                    return self.__resolve_const_expr(
                        ASTTy.GenericConstExpr(span=name.span, name=name), symbol_ctx
                    )
                return self.resolve(arg, symbol_ctx)
            case _:
                return self.resolve(arg, symbol_ctx)

    def __evaluate_const_tree(self, expr: ConstExpr, symbol_ctx: SymbolCtx) -> tuple[int | None, int]:
        """Evaluate one concrete integer subtree; preserve direct generic values."""
        match expr:
            case LiteralConstExpr(literal=IntLiteral(value=value, suffix=suffix)):
                value_type = self.__integer_literal_type(
                    suffix, self.__ctx.int_literal_id, expr.span
                )
                return value, value_type
            case LiteralConstExpr():
                raise AnalysisError("type-level constants must be integer literals", expr.span)
            case GenericConstExpr(name=name):
                symbol = symbol_ctx.lookup(name.name)
                if symbol is None:
                    raise unresolved_name(name.name, expr.span, "Undefined const generic '", "'")
                if isinstance(symbol, AliasSymbol):
                    raise AnalysisError(f"'{name.name}' is not a compile-time integer", expr.span)
                if symbol.kind == SymbolKind.Constant:
                    value, value_type = self.__constant_value(symbol)
                    self.__names.record(name.span, symbol, value_type)
                    if type(value) is not int or not self.__is_integer_type(value_type):
                        raise AnalysisError(
                            f"'{name.name}' is not an integer compile-time constant", expr.span
                        )
                    return value, value_type
                if symbol.kind == SymbolKind.ConstGeneric:
                    self.__names.record(name.span, symbol, symbol.type_id)
                    return None, symbol.type_id
                if symbol.kind == SymbolKind.Type:
                    self.__names.record(name.span, symbol, symbol.type_id)
                    ty = self.__ctx[symbol.type_id]
                    if isinstance(ty, Type.LiteralValueType) and type(ty.value) is int:
                        return ty.value, ty.value_type
                raise AnalysisError(f"'{name.name}' is not a compile-time integer", expr.span)
            case ASTTy.UnaryConstExpr(op=op, operand=operand):
                value, type_id = self.__evaluate_const_tree(operand, symbol_ctx)
                if value is None:
                    return None, type_id
                inner = HIR.IntLiteral(span=operand.span, value=value, type_id=type_id, is_place=False)
                expression = HIR.Unary(
                    span=expr.span, op=op, operand=inner, type_id=type_id, is_place=False
                )
                result, result_type = self.__const_eval.evaluate(expression)
                assert type(result) is int
                return result, result_type
            case ASTTy.BinaryConstExpr(op=op, left=left, right=right):
                left_value, left_type = self.__evaluate_const_tree(left, symbol_ctx)
                right_value, right_type = self.__evaluate_const_tree(right, symbol_ctx)
                if left_value is None or right_value is None:
                    return None, left_type
                result_type = self.__ctx.merge_types([left_type, right_type], expr.span)
                expression = HIR.Binary(
                    span=expr.span,
                    op=op,
                    left=HIR.IntLiteral(span=left.span, value=left_value, type_id=result_type, is_place=False),
                    right=HIR.IntLiteral(span=right.span, value=right_value, type_id=result_type, is_place=False),
                    type_id=result_type,
                    is_place=False,
                )
                result, result_type = self.__const_eval.evaluate(expression)
                assert type(result) is int
                return result, result_type
        raise AnalysisError(f"Unsupported const expression: {expr}", expr.span)

    def __is_integer_type(self, type_id: int) -> bool:
        return isinstance(self.__ctx[type_id], Type.IntType)

    def __integer_literal_type(self, suffix: str | None, default: int, span: SrcSpan) -> int:
        if suffix is None:
            return default
        intrinsic = Type.IntrinsicType.from_str(suffix)
        if intrinsic is None:
            raise AnalysisError(f"Unknown integer suffix '{suffix}'", span)
        type_id = self.__ctx.intrinsic_type(intrinsic)
        if not self.__is_integer_type(type_id):
            raise AnalysisError(f"Suffix '{suffix}' is not an integer type", span)
        return type_id
