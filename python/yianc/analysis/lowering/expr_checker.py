from __future__ import annotations

from yianc.analysis.const_eval import ConstantValue
from yianc.analysis.error import AnalysisError, EditorIncomplete, unresolved_name
from yianc.analysis.lowering.assign_check import build_assign
from yianc.analysis.lowering.builtin_dispatcher import BuiltinDispatcher
from yianc.analysis.lowering.call_dispatcher import CallDispatcher
from yianc.analysis.lowering.closure import ClosureHelper
from yianc.analysis.lowering.format import FormatDestination, FormatLowering
from yianc.analysis.lowering.op_builder import OpBuilder
from yianc.analysis.lowering.pattern_checker import PatternChecker, PatternRoot
from yianc.analysis.lowering.state import LoopFrame, DefinitionState
from yianc.analysis.symbol.symbol import AliasSymbol, Symbol, SymbolKind
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.context import DerefLoad, TypeCtx
from yianc.builtins import BuiltinKind
from yianc.analysis.unit import hir as HIR
from yianc.frontend.lex import token as Tok
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.parse import ast as AST
from yianc.frontend.parse import ast_type as ASTTy
from yianc.frontend.parse.ast_type import (BinaryConstExpr, GenericConstExpr,
                                              LiteralConstExpr, UnaryConstExpr)
from yianc.frontend.parse.operator import UnaryOperator
from yianc.frontend.parse.ast_traversal import AstVisitor
from yianc.analysis.symbol.context import SymbolCtx
from yianc.utils.log import CompilerLog

# Lazy channel accessors — called at runtime, after CompilerLog is initialised.


def ch_expr():
    return CompilerLog.get("type_check.expr")


def ch_coerce():
    return CompilerLog.get("type_check.coerce")


class _UnavailableBindings(AstVisitor):
    """A failed binding preserves its names for lexical shadowing, without types."""

    def __init__(self, symbols: SymbolCtx) -> None:
        self.symbols = symbols

    def enter_pattern(self, pattern: AST.Pattern) -> bool:
        if isinstance(pattern, (AST.NamePattern, AST.BindPattern)):
            self.symbols.block_unavailable(pattern.name.name, pattern.name.span)
        return True


class ExprChecker:
    """Type checking and HIR construction with opt-in editor statement recovery."""

    def __init__(self, ctx: DefinitionState):
        self.__ctx = ctx
        self.__call_dispatcher = CallDispatcher(ctx, self)
        self.__builtin_dispatcher = BuiltinDispatcher(ctx, self)
        self.__closure_helper = ClosureHelper(ctx, self)
        self.__op_builder = OpBuilder(ctx, self, self.__call_dispatcher)
        self.__pattern_checker = PatternChecker(ctx, self, self.__op_builder)
        self.__format_lowering = FormatLowering(ctx, self)
        self.__defer_loop_base: int | None = None

    def value(self, expr: AST.Expr, *, preserve_literal_if: bool = False) -> HIR.Expr:
        if self.__ctx.editor_recovery and expr.syntax_recovered:
            if isinstance(expr, AST.Call):
                self.value(expr.callee)
                for argument in expr.args:
                    self.value(argument.value)
            elif isinstance(expr, AST.MethodCall):
                self.value(expr.receiver)
                for argument in expr.args:
                    self.value(argument.value)
            elif isinstance(expr, AST.Binary):
                self.value(expr.left)
                self.value(expr.right)
            elif isinstance(expr, (AST.Array, AST.Tuple)):
                for element in expr.elements:
                    self.value(element)
            elif isinstance(expr, AST.ArrayRepeat):
                self.value(expr.element)
                self.value(expr.count)
            raise EditorIncomplete("Incomplete editor expression", expr.span)
        result = self.__value(expr, preserve_literal_if)
        if self.__ctx.editor_recovery and not self.__ctx.type_ctx.editor_type_available(result.type_id):
            raise EditorIncomplete("Unresolved editor type", expr.span)
        if expr.syntax_span is not None:
            self.__ctx.names.record_expression(
                expr.syntax_span or expr.span, result.type_id, result.is_place, isinstance(result, HIR.Ty),
            )
        return result

    def argument_value(self, expr: AST.Expr) -> HIR.Expr:
        """Evaluate a call or constructor argument with native literal context.

        The native compiler propagates an expected parameter type into an
        untyped `if` argument, so the chosen callable can narrow its literal
        branches. Python resolves arguments before selecting the callable;
        keeping the literal type on a direct `if` argument lets inference and
        the later coercion apply the same narrowing.
        """
        return self.value(expr, preserve_literal_if=True)

    def __value(self, expr: AST.Expr, preserve_literal_if: bool) -> HIR.Expr:
        """Evaluate an expression and return its value (HIR.Expr)."""
        ch_expr().trace(lambda: f"value({type(expr).__name__})")
        match expr:
            case AST.Recovery():
                for child in expr.children:
                    self.value(child)
                raise EditorIncomplete("Incomplete editor expression", expr.span)
            # --- control-flow / statement-like expressions ---
            case AST.Block():
                return self.check_block(expr)
            case AST.If():
                return self.lower_if(expr, preserve_literals=preserve_literal_if)
            case AST.ComptimeIf():
                return self.lower_comptime_if(expr)
            case AST.Loop():
                return self.lower_loop(expr)
            case AST.Match():
                return self.lower_match(expr)
            case AST.Return():
                return self.lower_return(expr)
            case AST.Break():
                return self.lower_break(expr)
            case AST.Continue():
                return self.lower_continue(expr)
            case AST.Defer():
                return self.lower_defer(expr)
            case AST.Delete():
                return self.lower_delete(expr)
            case AST.VarDecl():
                return self.lower_var_decl(expr)
            case AST.PatternLet():
                return self.lower_pattern_let(expr)
            case AST.Semi():
                return self.lower_semi(expr)
            case AST.For() | AST.While() | AST.Assert() | AST.TryExpr():
                raise AnalysisError(f"Unexpected statement type {type(expr).__name__} after desugaring", expr.span)
            # --- original expression types ---
            case AST.Binary():
                return self.__handle_binary(expr)
            case AST.Unary():
                return self.__handle_unary(expr)
            case AST.FieldAccess():
                return self.__handle_field_access(expr)
            case AST.Call():
                return self.__call_dispatcher.handle_call(expr)
            case AST.Builtin():
                if expr.kind in (BuiltinKind.Append, BuiltinKind.Write, BuiltinKind.Print,
                                 BuiltinKind.Println, BuiltinKind.Eprint, BuiltinKind.Eprintln,
                                 BuiltinKind.Panic):
                    return self.__format_lowering.lower_builtin(expr)
                return self.__builtin_dispatcher.handle(expr)
            case AST.MethodCall():
                return self.__handle_method_call(expr)
            case AST.TraitCall():
                return self.__call_dispatcher.handle_trait_call(expr)
            case AST.DynValue():
                return self.__handle_dyn_value(expr)
            case AST.DynBuffer():
                return self.__handle_dyn_buffer(expr)
            case AST.TypeItem():
                return self.__handle_type_item(expr)
            case AST.Identifier():
                return self.__handle_identifier(expr)
            case AST.CompileConfig():
                return HIR.BoolLiteral(
                    span=expr.span,
                    value=self.__ctx.raw_pointers,
                    type_id=TypeCtx.bool_id,
                    is_place=False,
                )
            case AST.FormatTemplate():
                return self.__format_lowering.lower_template(expr.span, FormatDestination.OWNED_STRING, expr.parts)
            case AST.Literal():
                return self.__handle_literal(expr)
            case AST.Tuple():
                return self.__handle_tuple(expr)
            case AST.Array():
                return self.__handle_array(expr)
            case AST.ArrayRepeat():
                return self.__handle_array_repeat(expr)
            case AST.ClosureExpr():
                return self.__closure_helper.check_closure_expr(expr)

    def __handle_binary(self, node: AST.Binary) -> HIR.Expr:
        return self.__op_builder.build_binary(node.span, node.op, node.left, node.right)

    def __handle_unary(self, node: AST.Unary) -> HIR.Expr:
        return self.__op_builder.build_unary(node.span, node.op, node.operand)

    def __handle_field_access(self, node: AST.FieldAccess) -> HIR.Expr:
        result = self.__op_builder.build_field_access(
            node.span, node.receiver, node.field_name.name
        )
        match result:
            case HIR.FieldAccess(field=field, type_id=type_id):
                self.__ctx.names.record(node.field_name.span, field, type_id)
            case HIR.VariantConstruct(variant=variant, type_id=type_id):
                # A variant without payload is spelled like a field access
                # (`Shape.Point`), so it arrives here rather than as a call.
                self.__ctx.names.record(node.field_name.span, variant, type_id)
            case _:
                pass
        return result

    def __handle_method_call(self, node: AST.MethodCall) -> HIR.Expr:
        result = self.__call_dispatcher.handle_method_call(node)
        match result:
            case HIR.MethodCall(method_id=method_id, type_id=type_id):
                # The method itself, not the receiver's type.
                self.__ctx.names.record(node.method_name.span, method_id, type_id, synthetic=node.method_name.synthetic)
            case HIR.TraitObjectMethodCall(method_id=method_id, type_id=type_id):
                self.__ctx.names.record(node.method_name.span, method_id, type_id, synthetic=node.method_name.synthetic)
            case HIR.VariantConstruct(variant=variant, type_id=type_id):
                self.__ctx.names.record(node.method_name.span, variant, type_id, synthetic=node.method_name.synthetic)
            case _:
                pass
        return result

    def __handle_dyn_value(self, node: AST.DynValue) -> HIR.Expr:
        return self.__op_builder.build_dyn_value(node.span, node.value)

    def __handle_dyn_buffer(self, node: AST.DynBuffer) -> HIR.Expr:
        return self.__op_builder.build_dyn_buffer(node.span, node.element, node.size)

    def __handle_type_item(self, node: AST.TypeItem) -> HIR.Expr:
        assert self.__ctx.symbol_ctx is not None

        generic_arg_ids = [self.resolve_generic_arg(arg) for arg in node.generics]
        # Hardcoded type constructors (Tuple / Fn) have no registered
        # symbol — intercept by name before the symbol lookup.
        type_id = self.__ctx.type_ctx.try_builtin_ctor(node.name.name, generic_arg_ids)
        if type_id is not None:
            return HIR.Ty(span=node.span, type_id=type_id, is_place=False)

        symbol = self.__ctx.symbol_ctx.lookup(node.name.name)
        if symbol is None or symbol.kind not in (SymbolKind.Type, SymbolKind.ConstGeneric, SymbolKind.Function, SymbolKind.Alias):
            raise unresolved_name(node.name.name, node.name.span, "Unknown type '", "'")

        # A type written in an expression (`Point.new(...)`, `Pair<Meters>.of(...)`)
        # is a reference like any other: recording it is what lets navigation,
        # hover and member completion know what the receiver is.
        type_id = self.__ctx.resolve_type_symbol(symbol, generic_arg_ids, node.span)
        self.__ctx.names.record(node.name.span, symbol, type_id)

        if symbol.kind == SymbolKind.Function:
            self.__ctx.report_def(type_id)

        return HIR.Ty(span=node.span, type_id=type_id, is_place=False)

    def resolve_generic_arg(self, arg: AST.ASTType | AST.ConstExpr) -> int:
        """Resolve a generic argument — either a type or a const expression — to a TypeId."""
        match arg:
            case LiteralConstExpr() | GenericConstExpr() | UnaryConstExpr() | BinaryConstExpr():
                return self.__resolve_const_expr(arg)
            case ASTTy.NamedType(name=name):
                assert self.__ctx.symbol_ctx is not None
                symbol = self.__ctx.symbol_ctx.lookup(name.name)
                if isinstance(symbol, Symbol) and symbol.kind == SymbolKind.Constant:
                    return self.__ctx.resolve_const_expr(
                        ASTTy.GenericConstExpr(span=name.span, name=name), self.__ctx.symbol_ctx
                    )
                return self.__ctx.resolve_type(arg)
            case _:
                return self.__ctx.resolve_type(arg)

    def __resolve_const_expr(self, const_expr: AST.ConstExpr) -> int:
        """Resolve a ConstExpr to a TypeId."""
        match const_expr:
            case LiteralConstExpr() | GenericConstExpr() | UnaryConstExpr() | BinaryConstExpr():
                assert self.__ctx.symbol_ctx is not None
                return self.__ctx.resolve_const_expr(const_expr, self.__ctx.symbol_ctx)
            case _:
                raise AnalysisError("Unsupported const expression", const_expr.span)

    def __handle_identifier(self, node: AST.Identifier) -> HIR.Expr:
        assert self.__ctx.symbol_ctx is not None

        symbol = self.__ctx.symbol_ctx.lookup(node.name)
        if symbol is None:
            c_types = {
                "c_int": self.__ctx.type_ctx.c_int_id,
                "c_uint": self.__ctx.type_ctx.c_uint_id,
                "c_size": self.__ctx.type_ctx.c_size_id,
                "c_char": self.__ctx.type_ctx.c_char_id,
            }
            if node.name in c_types and self.__ctx.ffi_allowed:
                return HIR.Ty(span=node.span, type_id=c_types[node.name], is_place=False)
            raise unresolved_name(node.name, node.span, "Unknown identifier '", "'")

        if isinstance(symbol, AliasSymbol):
            type_id = self.__ctx.resolve_type_symbol(symbol, span=node.span)
            self.__ctx.names.record(node.span, symbol, type_id, synthetic=node.synthetic)
            return HIR.Ty(span=node.span, type_id=type_id, is_place=False)

        # Record the declaration at the identifier span for navigation and hover.
        match symbol.kind:
            case SymbolKind.Variable:
                self.__ctx.names.record(node.span, symbol, symbol.type_id, synthetic=node.synthetic)
                return HIR.Var(span=node.span, symbol_id=symbol.symbol_id, type_id=symbol.type_id, is_place=True)
            case SymbolKind.Constant:
                value, type_id = self.__ctx.constant_value(symbol)
                self.__ctx.names.record(node.span, symbol, type_id, synthetic=node.synthetic)
                return self.__constant_expression(node.span, value, type_id)
            case SymbolKind.Function:
                function_ty = self.__ctx.type_ctx[symbol.type_id]
                if isinstance(function_ty, Type.FunctionType) and function_ty.custom_def.is_extern:
                    raise AnalysisError("extern C function cannot be used as a value", node.span)
                if self.__ctx.type_ctx.contains_generic(symbol.type_id):
                    raise AnalysisError(
                        f"cannot use generic function '{node.name}' as a value; "
                        f"a function variable must bind a concrete function",
                        node.span,
                    )
                self.__ctx.names.record(node.span, symbol, symbol.type_id, synthetic=node.synthetic)
                self.__ctx.report_def(symbol.type_id)
                return HIR.Ty(span=node.span, type_id=symbol.type_id, is_place=True)
            case SymbolKind.Type | SymbolKind.ConstGeneric:
                type_id = symbol.type_id
                ty = self.__ctx.type_ctx[type_id]
                if isinstance(ty, Type.LiteralValueType):
                    self.__ctx.names.record(node.span, symbol, ty.value_type, synthetic=node.synthetic)
                    if type(ty.value) is bool:
                        return HIR.BoolLiteral(
                            span=node.span, value=ty.value, type_id=ty.value_type, is_place=False
                        )
                    return HIR.IntLiteral(span=node.span, value=ty.value, type_id=ty.value_type, is_place=False)
                self.__ctx.names.record(node.span, symbol, type_id, synthetic=node.synthetic)
                return HIR.Ty(span=node.span, type_id=type_id, is_place=False)
            case SymbolKind.Alias:
                raise AnalysisError("alias declaration requires an alias symbol", node.span)

    def __constant_expression(self, span: SrcSpan, value: ConstantValue, type_id: int) -> HIR.Expr:
        resolved_type = self.__ctx.type_ctx[type_id]
        if isinstance(resolved_type, Type.IntType):
            assert type(value) is int
            return HIR.IntLiteral(span=span, value=value, type_id=type_id, is_place=False)
        if isinstance(resolved_type, Type.FloatType):
            assert type(value) is float
            return HIR.FloatLiteral(span=span, value=value, type_id=type_id, is_place=False)
        if isinstance(resolved_type, Type.BoolType):
            assert type(value) is bool
            return HIR.BoolLiteral(span=span, value=value, type_id=type_id, is_place=False)
        if isinstance(resolved_type, Type.CharType):
            assert type(value) is str
            return HIR.CharLiteral(span=span, value=value, type_id=type_id, is_place=False)
        if isinstance(resolved_type, Type.StrType):
            assert type(value) is str
            return HIR.StrLiteral(span=span, value=value, type_id=type_id, is_place=False)
        if isinstance(resolved_type, Type.ArrayType):
            assert isinstance(value, tuple)
            element_type = resolved_type.element_type
            elements = [self.__constant_expression(span, element, element_type) for element in value]
            return HIR.Array(span=span, element_type=element_type, elements=elements, type_id=type_id, is_place=False)
        raise AnalysisError("constant value has an unsupported type", span)

    def __handle_literal(self, node: AST.Literal) -> HIR.Expr:
        literal = node.literal

        match literal:
            case Tok.IntLiteral():
                if literal.suffix is None:
                    type_id = TypeCtx.int_literal_id
                else:
                    intrinsic_type = Type.IntrinsicType.from_str(literal.suffix)
                    if intrinsic_type is None:
                        raise AnalysisError(f"Unknown intrinsic type suffix '{literal.suffix}'", node.span)
                    type_id = TypeCtx.intrinsic_type(intrinsic_type)
                return HIR.IntLiteral(span=node.span, value=literal.value, type_id=type_id, is_place=False)
            case Tok.FloatLiteral():
                if literal.suffix is None:
                    type_id = TypeCtx.float_literal_id
                else:
                    intrinsic_type = Type.IntrinsicType.from_str(literal.suffix)
                    if intrinsic_type is None:
                        raise AnalysisError(f"Unknown intrinsic type suffix '{literal.suffix}'", node.span)
                    type_id = TypeCtx.intrinsic_type(intrinsic_type)
                return HIR.FloatLiteral(span=node.span, value=literal.value, type_id=type_id, is_place=False)
            case Tok.CharLiteral():
                return HIR.CharLiteral(span=node.span, value=literal.value, type_id=TypeCtx.char_id, is_place=False)
            case Tok.StrLiteral():
                return HIR.StrLiteral(span=node.span, value=literal.value, type_id=TypeCtx.str_id, is_place=False)
            case Tok.BoolLiteral():
                return HIR.BoolLiteral(span=node.span, value=literal.value, type_id=TypeCtx.bool_id, is_place=False)

    def __handle_tuple(self, node: AST.Tuple) -> HIR.Expr:
        elements = [self.value(element) for element in node.elements]
        type_id = self.__ctx.type_ctx.alloc_tuple([element.type_id for element in elements])
        return HIR.Tuple(span=node.span, field_values=elements, type_id=type_id, is_place=False)

    def __handle_array(self, node: AST.Array) -> HIR.Expr:
        if not node.elements:
            raise AnalysisError("Cannot infer the type of an empty array literal", node.span)

        elements = [self.value(element) for element in node.elements]
        element_type_id = self.__ctx.type_ctx.infer_common_type([element.type_id for element in elements], node.span, "array elements")
        if any(element.type_id != element_type_id for element in elements):
            elements = [self.coerce(element, element_type_id) for element in elements]

        length_id = self.__ctx.type_ctx.alloc_literal_value(len(elements), self.__ctx.type_ctx.u64_id)
        type_id = self.__ctx.type_ctx.alloc_array(element_type_id, length_id)
        return HIR.Array(span=node.span, element_type=element_type_id, elements=elements, type_id=type_id, is_place=False)

    def __handle_array_repeat(self, node: AST.ArrayRepeat) -> HIR.Expr:
        element = self.value(node.element)
        element_type_id = self.__ctx.type_ctx.default_literals(element.type_id)

        count_expr = self.value(node.count)
        count_type_id = self.__extract_count_type_id(count_expr, node.span)

        type_id = self.__ctx.type_ctx.alloc_array(element_type_id, count_type_id)
        return HIR.ArrayRepeat(span=node.span, element_type=element_type_id,
                               element=element, type_id=type_id, is_place=False)

    def __extract_count_type_id(self, expr: HIR.Expr, span: SrcSpan) -> int:
        """Extract the length type_id for :meth:`alloc_array` from a count expression.

        - A literal integer creates a fresh ``LiteralValueType``.
        - An already-resolved ``LiteralValueType`` (e.g. from a const generic
          that has been instantiated) is used as-is.
        - A ``HIR.Ty`` whose type is a ``ConstGenericType`` is used as-is
          (generic array ``[T; N]`` — the length will be resolved during
          monomorphisation).
        """
        cty = self.__ctx.type_ctx[expr.type_id]
        if isinstance(cty, Type.LiteralValueType):
            return expr.type_id
        if isinstance(expr, HIR.IntLiteral):
            return self.__ctx.type_ctx.alloc_literal_value(
                expr.value, self.__ctx.type_ctx.u64_id)
        if isinstance(expr, HIR.Ty):
            return expr.type_id
        raise AnalysisError(
            "array repeat count must be a compile-time constant", span)

    def coerce(self, expr: HIR.Expr, expected: int) -> HIR.Expr:
        try:
            return self.__coerce_ordinary(expr, expected)
        except AnalysisError:
            path = self.__ctx.type_ctx.contextual_deref_path(expr.type_id, expected, expr.span)
            if path is None:
                raise

        current = expr
        for step in path:
            if isinstance(step, DerefLoad):
                current = HIR.Unary(expr.span, UnaryOperator.Deref, current, step.target, is_place=True)
            else:
                current = self.__call_dispatcher.build_method_call(expr.span, current, step, [], "Deref coercion")
        return current

    def __coerce_ordinary(self, expr: HIR.Expr, expected: int) -> HIR.Expr:
        if self.__ctx.type_ctx.is_same_type(expr.type_id, expected):
            return expr
        ch_coerce().trace(lambda: f"coerce {self.__ctx.type_ctx.get_name(expr.type_id)} -> {self.__ctx.type_ctx.get_name(expected)}")

        # never is subtype of everything — no coercion needed
        if expr.type_id == TypeCtx.never_id:
            return expr

        expected_ty = self.__ctx.type_ctx[expected]
        expr_ty = self.__ctx.type_ctx[expr.type_id]

        if isinstance(expected_ty, Type.TraitObjectType):
            trait_type_id = expected_ty.trait_type_id
            self.__ctx.type_ctx.check_trait_object_safe(trait_type_id, expr.span)
            if not isinstance(expr_ty, (Type.PointerType, Type.RefType)):
                raise AnalysisError(
                    f"trait object '{self.__ctx.type_ctx.get_name(expected)}' requires a concrete pointer or reference, "
                    f"got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
                    expr.span,
                )
            concrete_type_id = expr_ty.pointee_type
            if isinstance(self.__ctx.type_ctx[concrete_type_id], Type.TraitObjectType):
                raise AnalysisError("trait-object upcasts are not supported", expr.span)
            if isinstance(expr, HIR.Unary) and expr.op == UnaryOperator.AddrOf and not expr.operand.is_place:
                raise AnalysisError("cannot create a trait object from a temporary value", expr.span)
            impl_match = self.__ctx.type_ctx.get_trait_impl(concrete_type_id, trait_type_id)
            if impl_match is None:
                raise AnalysisError(
                    f"type '{self.__ctx.type_ctx.get_name(concrete_type_id)}' does not implement "
                    f"'{self.__ctx.type_ctx.get_name(trait_type_id)}'",
                    expr.span,
                )
            impl, substitutions = impl_match
            trait_ty = self.__ctx.type_ctx[trait_type_id]
            assert isinstance(trait_ty, Type.TraitType)
            method_ids: list[int] = []
            for method_name, trait_method_id in self.__ctx.type_ctx.get_trait_methods(trait_type_id).items():
                trait_method_ty = self.__ctx.type_ctx[trait_method_id]
                assert isinstance(trait_method_ty, Type.MethodType)
                if trait_method_ty.custom_def.is_static:
                    continue
                impl_method_id = impl.methods[method_name]
                concrete_method_id = self.__ctx.type_ctx.instantiate(impl_method_id, substitutions)
                method_ids.append(concrete_method_id)
                self.__ctx.report_def(concrete_method_id)
            return HIR.TraitObjectCoerce(
                span=expr.span,
                value=expr,
                concrete_type_id=concrete_type_id,
                trait_type_id=trait_type_id,
                method_ids=method_ids,
                type_id=expected,
                is_place=False,
            )

        # Array decay: T[N] -> T*.  Take the address of an array value and
        # re-anchor the resulting T[N]* at its first element.
        if (
            isinstance(expected_ty, Type.PointerType)
            and isinstance(expr_ty, Type.ArrayType)
            and expected == self.__ctx.type_ctx.alloc_pointer(expr_ty.element_type)
        ):
            addr = HIR.Unary(
                span=expr.span,
                op=UnaryOperator.AddrOf,
                operand=expr,
                type_id=self.__ctx.type_ctx.alloc_pointer(expr.type_id),
                is_place=False,
            )
            return HIR.BitCast(
                span=expr.span,
                value=addr,
                target_type=expected,
                type_id=expected,
                is_place=False,
            )

        # Re-anchor T[N]* -> T* without copying the array.
        if isinstance(expected_ty, Type.PointerType) and isinstance(expr_ty, Type.PointerType):
            pointee_ty = self.__ctx.type_ctx[expr_ty.pointee_type]
            if isinstance(pointee_ty, Type.ArrayType) and expected == self.__ctx.type_ctx.alloc_pointer(pointee_ty.element_type):
                return HIR.BitCast(
                    span=expr.span,
                    value=expr,
                    target_type=expected,
                    type_id=expected,
                    is_place=False,
                )

        # Tiered-pointer degradation (docs/security.md §tiered-pointers):
        # explicit annotation downgrades along T* → T[] → T&. The value-level
        # representation (dropping index/size fields) is codegen's job — here we
        # relabel via BitCast and let codegen re-shape the value.
        if isinstance(expr_ty, Type.PointerType) and isinstance(expected_ty, Type.SliceType) and expected == self.__ctx.type_ctx.alloc_slice(expr_ty.pointee_type):
            # Raw pointer mode: a bare `T*` carries no length, so downgrading it
            # to `T[]` would fabricate a size out of thin air. Reject it and ask
            # the user to materialize the slice explicitly.
            if self.__ctx.type_ctx.raw_pointers:
                raise AnalysisError(
                    f"cannot coerce '{self.__ctx.type_ctx.get_name(expr.type_id)}' to '{self.__ctx.type_ctx.get_name(expected)}' in raw pointer mode; "
                    "implicit pointer-to-slice conversion is not supported",
                    expr.span,
                )
            return HIR.BitCast(span=expr.span, value=expr, target_type=expected, type_id=expected, is_place=False)
        # `T* -> U&`: the pointee can also coerce (literal typing). First coerce the addressed expression to
        # the expected pointee (making the address `U*`), then apply the `T* -> T&` conversion below. Otherwise
        # `&<literal>` retains `T*` in the reference, materializes the literal's type, and yields invalid reads.
        if isinstance(expr_ty, Type.PointerType) and isinstance(expected_ty, Type.RefType) \
                and not self.__ctx.type_ctx.is_same_type(expr_ty.pointee_type, expected_ty.pointee_type) \
                and isinstance(expr, HIR.Unary) and expr.op == UnaryOperator.AddrOf:
            expr.operand = self.coerce(expr.operand, expected_ty.pointee_type)
            expr.type_id = self.__ctx.type_ctx.alloc_pointer(expected_ty.pointee_type)
            expr_ty = self.__ctx.type_ctx[expr.type_id]
        if isinstance(expr_ty, Type.PointerType) and isinstance(expected_ty, Type.RefType) \
                and expected == self.__ctx.type_ctx.alloc_ref(expr_ty.pointee_type):
            return HIR.BitCast(
                span=expr.span,
                value=expr,
                target_type=expected,
                type_id=expected,
                is_place=False,
            )

        if isinstance(expr_ty, Type.SliceType) and isinstance(expected_ty, Type.RefType) \
                and expected == self.__ctx.type_ctx.alloc_ref(expr_ty.element_type):
            return HIR.BitCast(
                span=expr.span,
                value=expr,
                target_type=expected,
                type_id=expected,
                is_place=False,
            )

        match expr:
            case HIR.IntLiteral():
                if not isinstance(expected_ty, (Type.IntType, Type.FloatType, Type.IntLiteralType, Type.FloatLiteralType)):
                    raise AnalysisError(f"cannot coerce integer literal to '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                expr.type_id = expected
                return expr
            case HIR.FloatLiteral():
                if not isinstance(expected_ty, (Type.FloatType, Type.FloatLiteralType)):
                    raise AnalysisError(f"cannot coerce float literal to '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                expr.type_id = expected
                return expr
            case HIR.CharLiteral() | HIR.StrLiteral() | HIR.BoolLiteral() | HIR.Var() | HIR.Ty() | HIR.Closure():
                if not self.__ctx.type_ctx.is_same_type(expr.type_id, expected):
                    raise AnalysisError(
                        f"Expected type '{self.__ctx.type_ctx.get_name(expected)}' but got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
                        expr.span,
                    )
                return expr
            case HIR.Tuple():
                if not isinstance(expected_ty, Type.TupleType):
                    raise AnalysisError(f"Expected tuple type but got '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                if len(expected_ty.element_types) != len(expr.field_values):
                    raise AnalysisError("Tuple element count does not match the expected type", expr.span)
                expr.field_values = [
                    self.coerce(field, expected_element)
                    for field, expected_element in zip(expr.field_values, expected_ty.element_types)
                ]
                expr.type_id = expected
                return expr
            case HIR.Array():
                if not isinstance(expected_ty, Type.ArrayType):
                    raise AnalysisError(f"Expected array type but got '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                expr.elements = [self.coerce(element, expected_ty.element_type) for element in expr.elements]
                expr.element_type = expected_ty.element_type
                expr.type_id = expected
                return expr
            case HIR.ArrayRepeat():
                if not isinstance(expected_ty, Type.ArrayType):
                    raise AnalysisError(f"Expected array type but got '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                expr.element = self.coerce(expr.element, expected_ty.element_type)
                expr.element_type = expected_ty.element_type
                expr.type_id = expected
                return expr
            case HIR.Binary():
                if isinstance(expr_ty, (Type.IntLiteralType, Type.FloatLiteralType)):
                    expr.left = self.coerce(expr.left, expected)
                    expr.right = self.coerce(expr.right, expected)
                    expr.type_id = expected
                return expr
            case HIR.Unary():
                if isinstance(expr_ty, (Type.IntLiteralType, Type.FloatLiteralType)):
                    expr.operand = self.coerce(expr.operand, expected)
                    expr.type_id = expected
                elif isinstance(expr_ty, Type.PointerType) and isinstance(expected_ty, Type.PointerType):
                    expr.operand = self.coerce(expr.operand, expected_ty.pointee_type)
                    expr.type_id = expected
                elif expr.type_id != expected:
                    raise AnalysisError(
                        f"Expected type '{self.__ctx.type_ctx.get_name(expected)}' "
                        f"but got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
                        expr.span,
                    )
                return expr
            case HIR.DynValue():
                if not isinstance(expected_ty, Type.PointerType):
                    raise AnalysisError(f"Expected pointer type for dynamic value, got '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                expr.value = self.coerce(expr.value, expected_ty.pointee_type)
                expr.type_id = expected
                return expr
            case HIR.DynBuffer():
                if not isinstance(expected_ty, Type.PointerType):
                    raise AnalysisError(f"Expected pointer type for dynamic buffer, got '{self.__ctx.type_ctx.get_name(expected)}'", expr.span)
                if expr.element is None:
                    # ZST element: nothing to initialize, pointee must match as written.
                    if not self.__ctx.type_ctx.is_same_type(expr.element_type, expected_ty.pointee_type):
                        raise AnalysisError(
                            f"Expected type '{self.__ctx.type_ctx.get_name(expected)}' but got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
                            expr.span,
                        )
                else:
                    expr.element = self.coerce(expr.element, expected_ty.pointee_type)
                    expr.element_type = expected_ty.pointee_type
                expr.type_id = expected
                return expr
            case HIR.Block() | HIR.If() | HIR.Loop() | HIR.Match():
                # Expression-typed control flow: coerce by updating type_id
                # (literal types → concrete types, etc.)
                if isinstance(expr_ty, (Type.IntLiteralType, Type.FloatLiteralType)):
                    if not isinstance(expected_ty, (Type.IntType, Type.FloatType, Type.IntLiteralType, Type.FloatLiteralType)):
                        raise AnalysisError(
                            f"cannot coerce literal-typed block/if/loop/match to '{self.__ctx.type_ctx.get_name(expected)}'",
                            expr.span)
                    return self.__coerce_control_flow(expr, expected)
                elif isinstance(expr_ty, (Type.IntType, Type.FloatType)) \
                        and isinstance(expected_ty, (Type.IntType, Type.FloatType)):
                    # Defaulted literals inside a tail block/if/match still need
                    # the declared result type. Recurse into the value-producing
                    # branches; non-literal leaves reject through coerce().
                    return self.__coerce_control_flow(expr, expected)
                elif expr.type_id != expected:
                    raise self.__control_flow_type_error(expr, expected)
                return expr
            case _:
                if expr.type_id != expected:
                    raise AnalysisError(
                        f"Expected type '{self.__ctx.type_ctx.get_name(expected)}' "
                        f"but got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
                        expr.span,
                    )
                return expr

    def __coerce_control_flow(self, expr: HIR.Expr, expected: int) -> HIR.Expr:
        """Coerce defaulted literals in the value-producing branches of control flow."""
        if isinstance(expr, HIR.Block):
            if not expr.stmts:
                raise self.__control_flow_type_error(expr, expected)
            last = expr.stmts[-1]
            if last.type_id == TypeCtx.never_id:
                return expr
            if last.type_id == TypeCtx.void_id:
                raise self.__control_flow_type_error(expr, expected)
            expr.stmts[-1] = self.__coerce_control_flow(last, expected)
            expr.type_id = expected
            return expr
        if isinstance(expr, HIR.If):
            if expr.else_branch is None:
                raise self.__control_flow_type_error(expr, expected)
            expr.then_branch = self.__coerce_control_flow(expr.then_branch, expected)
            expr.else_branch = self.__coerce_control_flow(expr.else_branch, expected)
            expr.type_id = expected
            return expr
        if isinstance(expr, HIR.Match):
            for arm in expr.arms:
                arm.body = self.__coerce_control_flow(arm.body, expected)
            expr.type_id = expected
            return expr
        if isinstance(expr, HIR.Loop):
            raise self.__control_flow_type_error(expr, expected)
        return self.coerce(expr, expected)

    def __control_flow_type_error(self, expr: HIR.Expr, expected: int) -> AnalysisError:
        return AnalysisError(
            f"Expected type '{self.__ctx.type_ctx.get_name(expected)}' "
            f"but got '{self.__ctx.type_ctx.get_name(expr.type_id)}'",
            expr.span,
        )

    def call_method(self, receiver: HIR.Expr, method_name: str, generic_args: list[int] | None, args: list[HIR.Expr]) -> HIR.Expr:
        return self.__call_dispatcher.dispatch_method_call(receiver.span, receiver, method_name, generic_args, args, "method call")

    def call_into_iter(self, iterable: HIR.Expr) -> HIR.Expr:
        return self.call_method(iterable, "into_iter", None, [])

    def call_next(self, iterator: HIR.Expr) -> HIR.Expr:
        return self.call_method(iterator, "next", None, [])

    def call_eq(self, lhs: HIR.Expr, rhs: HIR.Expr) -> HIR.Expr:
        rhs_ptr = HIR.Unary(span=rhs.span, op=UnaryOperator.AddrOf, operand=rhs, type_id=self.__ctx.type_ctx.alloc_pointer(rhs.type_id), is_place=False)
        return self.call_method(lhs, "eq", None, [rhs_ptr])

    def check_format_pattern(self, pattern: AST.Pattern, type_id: int) -> HIR.Pattern:
        """Check one test pattern for compiler-generated formatting matches."""
        return self.__pattern_checker.check(pattern, type_id, root_mode=PatternRoot.TEST, by_ref=False)

    def assign(self, span: SrcSpan, target: HIR.Expr, value: HIR.Expr) -> HIR.Binary:
        return build_assign(self.__ctx.type_ctx, self.coerce, span, target, value)

    def logical_not(self, operand: HIR.Expr) -> HIR.Expr:
        if operand.type_id != TypeCtx.bool_id:
            operand_name = self.__ctx.type_ctx.get_name(operand.type_id)
            raise AnalysisError(f"logical not expects a bool value, got '{operand_name}'", operand.span)

        return HIR.Unary(
            span=operand.span,
            op=UnaryOperator.LogicalNot,
            operand=operand,
            type_id=TypeCtx.bool_id,
            is_place=False,
        )

    # ------------------------------------------------------------------
    # block / control-flow lowering (expression-oriented)
    # ------------------------------------------------------------------

    def check_block(self, ast_block: AST.Block) -> HIR.Block:
        self.__ctx.enter_scope()
        stmts: list[HIR.Expr] = []
        symbols = self.__ctx.symbol_ctx
        assert symbols is not None
        try:
            first_error: AnalysisError | None = None
            for stmt in ast_block.stmts:
                checkpoint = symbols.checkpoint() if self.__ctx.editor_recovery else None
                loop_counts = [len(frame.break_value_type_ids) for frame in self.__ctx.loop_stack]
                try:
                    stmts.append(self.value(stmt))
                except AnalysisError as error:
                    if not self.__ctx.editor_recovery:
                        raise
                    if checkpoint is not None:
                        symbols.restore(checkpoint)
                    for frame, count in zip(self.__ctx.loop_stack, loop_counts):
                        del frame.break_value_type_ids[count:]
                    failed_statement = stmt.expr if isinstance(stmt, AST.Semi) else stmt
                    if isinstance(failed_statement, AST.VarDecl):
                        available = False
                        if not isinstance(failed_statement.var_type, ASTTy.DeducedType):
                            try:
                                type_id = self.__ctx.resolve_type(failed_statement.var_type)
                                if self.__ctx.type_ctx.editor_type_available(type_id) and not isinstance(self.__ctx.type_ctx[type_id], Type.TraitType):
                                    self.__ctx.declare_local(failed_statement.name, type_id)
                                    available = True
                            except AnalysisError:
                                pass
                        if not available:
                            symbols.block_unavailable(failed_statement.name.name, failed_statement.name.span)
                    elif isinstance(failed_statement, AST.PatternLet):
                        _UnavailableBindings(symbols).visit_pattern(failed_statement.pattern)
                    elif isinstance(failed_statement, AST.Recovery):
                        for binding in failed_statement.bindings:
                            symbols.block_unavailable(binding.name, binding.span)
                    self.__ctx.editor_errors.append(error)
                    first_error = first_error or error
            if first_error is not None:
                raise first_error
        finally:
            if self.__ctx.editor_recovery:
                self.__ctx.names.record_scope(ast_block.full_span() or ast_block.span, symbols)
            self.__ctx.exit_scope()
        block_type_id = stmts[-1].type_id if stmts else TypeCtx.void_id
        return HIR.Block(span=ast_block.span, stmts=stmts, type_id=block_type_id, is_place=False)

    def lower_var_decl(self, stmt: AST.VarDecl) -> HIR.Let:
        assert self.__ctx.symbol_ctx is not None

        if isinstance(stmt.var_type, ASTTy.DeducedType):
            if stmt.init_expr is None:
                raise AnalysisError("cannot infer the type of a variable without an initializer", stmt.span)
            init_expr = self.value(stmt.init_expr)
            var_type_id = self.__ctx.type_ctx.default_literals(init_expr.type_id)
            init_expr = self.coerce(init_expr, var_type_id)
        else:
            var_type_id = self.__ctx.resolve_type(stmt.var_type)
            resolved_var_type = var_type_id
            if isinstance(self.__ctx.type_ctx[resolved_var_type], Type.TraitType):
                raise AnalysisError("trait types are unsized; use 'Trait&' for a trait object", stmt.span)
            init_expr = self.coerce(self.value(stmt.init_expr), var_type_id) if stmt.init_expr is not None else None

        symbol_id = self.__ctx.declare_local(stmt.name, var_type_id, replace=True)

        init_hir: HIR.Expr | None = None
        if init_expr is not None:
            var = HIR.Var(span=stmt.name.span, symbol_id=symbol_id, type_id=var_type_id, is_place=True)
            init_hir = self.assign(stmt.span, var, init_expr)

        return HIR.Let(span=stmt.span, init=init_hir, type_id=TypeCtx.void_id, is_place=False, symbol_id=symbol_id)

    def lower_pattern_let(self, stmt: AST.PatternLet) -> HIR.Expr:
        if isinstance(stmt.var_type, ASTTy.DeducedType):
            value = self.value(stmt.init_expr)
            value = self.coerce(value, self.__ctx.type_ctx.default_literals(value.type_id))
        else:
            type_id = self.__ctx.resolve_type(stmt.var_type)
            value = self.coerce(self.value(stmt.init_expr), type_id)

        value_ty = self.__ctx.type_ctx[value.type_id]
        if isinstance(stmt.var_type, ASTTy.DeducedType) and isinstance(value_ty, Type.PointerType) and self.__pattern_tests_value(stmt.pattern):
            if not isinstance(value, HIR.Unary) or value.op != UnaryOperator.AddrOf:
                raise AnalysisError("Pointer values cannot be destructured; use '&place'", stmt.pattern.span)
            value = self.coerce(value, self.__ctx.type_ctx.alloc_ref(value_ty.pointee_type))

        else_block = self.check_block(stmt.else_branch) if stmt.else_branch is not None else None
        if else_block is not None and else_block.type_id != TypeCtx.never_id:
            raise AnalysisError("The else block of a pattern declaration must diverge", else_block.span)

        pattern = self.__pattern_checker.check(
            stmt.pattern, value.type_id, root_mode=PatternRoot.BINDING, by_ref=False,
            replace=not stmt.is_parameter,
        )
        if isinstance(pattern, HIR.WildcardPattern) and else_block is None:
            return HIR.Semi(stmt.span, value, TypeCtx.void_id, False)
        return HIR.PatternLet(stmt.span, value, pattern, else_block, TypeCtx.void_id, False, stmt.is_parameter)

    def __pattern_tests_value(self, pattern: AST.Pattern) -> bool:
        if isinstance(pattern, AST.BindPattern):
            return self.__pattern_tests_value(pattern.inner)
        if isinstance(pattern, AST.OrPattern):
            return any(self.__pattern_tests_value(alt) for alt in pattern.alternatives)
        return isinstance(pattern, (
            AST.LiteralPattern, AST.RangePattern, AST.ConstructPattern,
            AST.TuplePattern, AST.SequencePattern,
        ))

    def lower_semi(self, stmt: AST.Semi) -> HIR.Expr:
        expr = self.value(stmt.expr)
        # Divergent expressions (return/break/continue/panic) should not be
        # wrapped in Semi — their never-typed semantics must propagate.
        if expr.type_id == TypeCtx.never_id:
            return expr
        return HIR.Semi(span=stmt.span, expr=expr, type_id=TypeCtx.void_id, is_place=False)

    def lower_if(self, stmt: AST.If, preserve_literals: bool = False) -> HIR.If:
        assert self.__ctx.symbol_ctx is not None

        if stmt.elif_branches:
            raise AnalysisError("Unexpected elif branches after desugaring", stmt.span)
        if isinstance(stmt.condition, AST.LetCondition):
            raise AnalysisError("Unexpected let condition after desugaring", stmt.condition.span)

        cond_expr = self.coerce(self.value(stmt.condition), TypeCtx.bool_id)
        then_block = self.check_block(stmt.then_branch)
        else_block = self.check_block(stmt.else_branch) if stmt.else_branch is not None else None

        branch_types = [then_block.type_id]
        if else_block is not None:
            branch_types.append(else_block.type_id)
        else:
            branch_types.append(TypeCtx.void_id)
        if_type_id = self.__ctx.type_ctx.merge_types(branch_types, stmt.span)
        if not preserve_literals:
            if_type_id = self.__ctx.type_ctx.default_literals(if_type_id)

        return HIR.If(span=stmt.span, cond=cond_expr, then_branch=then_block, else_branch=else_block, type_id=if_type_id, is_place=False)

    def lower_comptime_if(self, stmt: AST.ComptimeIf) -> HIR.Block:
        cond_expr = self.coerce(self.value(stmt.condition), TypeCtx.bool_id)
        if self.__ctx.evaluate_comptime_condition(cond_expr):
            return self.check_block(stmt.then_branch)
        if stmt.else_branch is None:
            return HIR.Block(span=stmt.span, stmts=[], type_id=TypeCtx.void_id, is_place=False)
        return self.check_block(stmt.else_branch)

    def lower_loop(self, stmt: AST.Loop) -> HIR.Loop:
        loop_frame = LoopFrame(span=stmt.span)
        self.__ctx.push_loop(loop_frame)
        try:
            body_block = self.check_block(stmt.body)
            if not loop_frame.break_value_type_ids:
                loop_type_id = TypeCtx.never_id
            else:
                loop_type_id = self.__ctx.type_ctx.merge_types(
                    loop_frame.break_value_type_ids, stmt.span)
                loop_type_id = self.__ctx.type_ctx.default_literals(loop_type_id)
            return HIR.Loop(span=stmt.span, body=body_block, type_id=loop_type_id, is_place=False)
        finally:
            self.__ctx.pop_loop()

    def lower_match(self, stmt: AST.Match) -> HIR.Expr:
        assert self.__ctx.symbol_ctx is not None
        value_expr = self.value(stmt.expr)
        value_expr.type_id = self.__ctx.type_ctx.default_literals(value_expr.type_id)
        value_type = self.__ctx.type_ctx[value_expr.type_id]
        if isinstance(value_type, Type.PointerType):
            if not isinstance(value_expr, HIR.Unary) or value_expr.op != UnaryOperator.AddrOf:
                raise AnalysisError("match does not accept pointer scrutinees; use '&value' or a reference", stmt.expr.span)
            value_expr = self.coerce(value_expr, self.__ctx.type_ctx.alloc_ref(value_type.pointee_type))
            value_type = self.__ctx.type_ctx[value_expr.type_id]
        is_ref = isinstance(value_type, Type.RefType)
        matched_type_id = value_type.pointee_type if is_ref else value_expr.type_id
        arms: list[HIR.MatchArm] = []
        body_types: list[int] = []
        for arm in stmt.arms:
            self.__ctx.enter_scope()
            try:
                pattern = self.__pattern_checker.check(
                    arm.pattern, matched_type_id, root_mode=PatternRoot.TEST, by_ref=is_ref,
                )
                guard = self.coerce(self.value(arm.guard), TypeCtx.bool_id) if arm.guard is not None else None
                body = self.check_block(arm.body)
                arms.append(HIR.MatchArm(
                    span=arm.span, pattern=pattern, guard=guard, body=body,
                    origin=HIR.MatchArmOrigin(arm.origin.value),
                ))
                body_types.append(body.type_id)
            finally:
                self.__ctx.exit_scope()
        if body_types:
            try:
                match_type_id = self.__ctx.type_ctx.merge_types(body_types, stmt.span)
            except AnalysisError as original:
                match_type_id = -1
                candidates: list[int] = []
                for body_type in body_types:
                    for candidate in self.__ctx.type_ctx.deref_chain(body_type):
                        if candidate not in candidates:
                            candidates.append(candidate)
                for candidate in candidates:
                    tails: list[HIR.Expr] = []
                    matched = True
                    for arm in arms:
                        try:
                            body = arm.body
                            if isinstance(body, HIR.Block) and body.stmts:
                                tails.append(self.coerce(body.stmts[-1], candidate))
                            else:
                                matched = False
                                break
                        except AnalysisError:
                            matched = False
                            break
                    if matched:
                        for index, arm in enumerate(arms):
                            body = arm.body
                            if isinstance(body, HIR.Block) and body.stmts:
                                body.stmts[-1] = tails[index]
                                body.type_id = candidate
                        match_type_id = candidate
                        break
                if match_type_id == -1:
                    raise original
        else:
            match_type_id = TypeCtx.never_id
        match_type_id = self.__ctx.type_ctx.default_literals(match_type_id)
        return HIR.Match(span=stmt.span, value=value_expr, arms=arms, type_id=match_type_id, is_place=False, is_ref=is_ref)

    def lower_return(self, stmt: AST.Return) -> HIR.Return:
        assert self.__ctx.symbol_ctx is not None

        if self.__defer_loop_base is not None:
            raise AnalysisError("'return' is not allowed inside a deferred action", stmt.span)

        return_type_id = self.__ctx.current_return_type()
        if return_type_id is None:
            raise AnalysisError("return is not allowed outside of a function or method", stmt.span)

        if stmt.expr is None:
            if return_type_id != TypeCtx.void_id:
                raise AnalysisError("return value is required", stmt.span)
            return HIR.Return(span=stmt.span, value=None, type_id=TypeCtx.never_id, is_place=False)

        if return_type_id == TypeCtx.void_id:
            # A unit function returns its operand only when it is the unit value or diverges.
            value_expr = self.value(stmt.expr)
            if value_expr.type_id not in (TypeCtx.void_id, TypeCtx.never_id):
                raise AnalysisError("function returning '()' cannot return a value", stmt.expr.span)
            return HIR.Return(span=stmt.span, value=value_expr, type_id=TypeCtx.never_id, is_place=False)

        value_expr = self.coerce(self.value(stmt.expr), return_type_id)
        return HIR.Return(span=stmt.span, value=value_expr, type_id=TypeCtx.never_id, is_place=False)

    def lower_break(self, stmt: AST.Break) -> HIR.Break:
        if self.__defer_loop_base == len(self.__ctx.loop_stack):
            raise AnalysisError("'break' requires a loop inside the deferred action", stmt.span)

        if not self.__ctx.loop_stack:
            raise AnalysisError("'break' is only allowed inside a loop", stmt.span)

        loop_frame = self.__ctx.loop_stack[-1]
        value: HIR.Expr | None = None
        if stmt.expr is not None:
            value = self.value(stmt.expr)
            loop_frame.break_value_type_ids.append(value.type_id)
        else:
            loop_frame.break_value_type_ids.append(TypeCtx.void_id)

        return HIR.Break(span=stmt.span, type_id=TypeCtx.never_id, is_place=False, value=value)

    def lower_continue(self, stmt: AST.Continue) -> HIR.Continue:
        if self.__defer_loop_base == len(self.__ctx.loop_stack):
            raise AnalysisError("'continue' requires a loop inside the deferred action", stmt.span)

        if not self.__ctx.loop_stack:
            raise AnalysisError("'continue' is only allowed inside a loop", stmt.span)

        return HIR.Continue(span=stmt.span, type_id=TypeCtx.never_id, is_place=False)

    def lower_defer(self, stmt: AST.Defer) -> HIR.Defer:
        if self.__defer_loop_base is not None:
            raise AnalysisError("nested defer is not allowed inside a deferred action", stmt.span)

        self.__defer_loop_base = len(self.__ctx.loop_stack)
        try:
            action = self.value(stmt.action)
        finally:
            self.__defer_loop_base = None

        return HIR.Defer(
            span=stmt.span,
            action=action,
            type_id=TypeCtx.void_id,
            is_place=False,
        )

    def lower_delete(self, stmt: AST.Delete) -> HIR.Delete:
        assert self.__ctx.symbol_ctx is not None

        target_expr = self.value(stmt.target)
        target_type = self.__ctx.type_ctx[target_expr.type_id]
        if not isinstance(target_type, (Type.PointerType, Type.SliceType, Type.RefType)):
            # Deletion views: T*/T[]/T& can all be del targets; release supports all three representations, and is_raw's
            # data component rejects offset releases at runtime. Other types remain invalid, including StrType
            # (a defensive unreachable case: str is always a value type and never has a pointer representation).
            raise AnalysisError("delete target must be a pointer, slice, or reference expression", stmt.target.span)
        return HIR.Delete(span=stmt.span, target=target_expr, type_id=TypeCtx.void_id, is_place=False)
