from __future__ import annotations

from dataclasses import replace

from yianc.analysis.coercion import (
    Conversion, ConversionPlan, direct_conversion, loop_exits, needs_context, plan_conversion, result_sites,
)
from yianc.analysis.const_eval import ConstantValue
from yianc.analysis.error import AnalysisError, EditorIncomplete, unresolved_name
from yianc.analysis.lowering.assign_check import build_assign
from yianc.analysis.lowering.builtin_dispatcher import BuiltinDispatcher
from yianc.analysis.lowering.call_dispatcher import CallDispatcher
from yianc.analysis.lowering.closure import ClosureHelper
from yianc.analysis.lowering.format import FormatDestination, FormatLowering
from yianc.analysis.lowering.op_builder import OpBuilder
from yianc.analysis.lowering.pattern_checker import PatternChecker, PatternRoot
from yianc.analysis.lowering.state import DefinitionState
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
        self.__loop_contexts: list[bool] = []
        self.__defer_loop_base: int | None = None

    def value(self, expr: AST.Expr, *, contextual: bool = False) -> HIR.Expr:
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
        result = self.__value(expr, contextual)
        if not contextual and isinstance(result, (HIR.If, HIR.Match, HIR.Loop)):
            # Without an outer target, materialize the common branch type now.
            result = self.coerce(result, result.type_id)
        if contextual and needs_context(self.__ctx.type_ctx, result):
            return result
        if self.__ctx.editor_recovery and not self.__ctx.type_ctx.editor_type_available(result.type_id):
            raise EditorIncomplete("Unresolved editor type", expr.span)
        if expr.syntax_span is not None:
            self.__ctx.names.record_expression(
                expr.syntax_span or expr.span, result.type_id, result.is_place, isinstance(result, HIR.Ty),
            )
        return result

    def contextual_value(self, expr: AST.Expr) -> HIR.Expr:
        """Preserve literal operands until the target type is known."""
        return self.value(expr, contextual=True)

    def __value(self, expr: AST.Expr, contextual: bool) -> HIR.Expr:
        """Evaluate an expression and return its value (HIR.Expr)."""
        ch_expr().trace(lambda: f"value({type(expr).__name__})")
        match expr:
            case AST.Recovery():
                for child in expr.children:
                    self.value(child)
                raise EditorIncomplete("Incomplete editor expression", expr.span)
            # --- control-flow / statement-like expressions ---
            case AST.Block():
                return self.check_block(expr, contextual=contextual)
            case AST.If():
                return self.lower_if(expr, contextual)
            case AST.ComptimeIf():
                return self.lower_comptime_if(expr, contextual)
            case AST.Loop():
                return self.lower_loop(expr, contextual)
            case AST.Match():
                return self.lower_match(expr, contextual)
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
                return self.__handle_tuple(expr, contextual)
            case AST.Array():
                return self.__handle_array(expr, contextual)
            case AST.ArrayRepeat():
                return self.__handle_array_repeat(expr, contextual)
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

    def __handle_tuple(self, node: AST.Tuple, contextual: bool) -> HIR.Expr:
        ctx = self.__ctx.type_ctx
        elements = [self.value(element, contextual=contextual) for element in node.elements]
        if any(needs_context(ctx, element) for element in elements):
            type_id = ctx.contextual_element_id
        else:
            type_id = ctx.alloc_tuple([element.type_id for element in elements])
        return HIR.Tuple(span=node.span, field_values=elements, type_id=type_id, is_place=False)

    def __handle_array(self, node: AST.Array, contextual: bool) -> HIR.Expr:
        if not node.elements:
            raise AnalysisError("Cannot infer the type of an empty array literal", node.span)

        ctx = self.__ctx.type_ctx
        elements = [self.value(element, contextual=contextual) for element in node.elements]
        types = [element.type_id for element in elements]
        if any(needs_context(ctx, element) for element in elements):
            element_type = ctx.contextual_element_id
        else:
            try:
                element_type = ctx.infer_common_type(types, node.span, "array elements")
            except AnalysisError:
                merged = self.__common_conversion_target(types)
                if merged is not None:
                    element_type = merged
                elif contextual:
                    element_type = ctx.contextual_element_id
                else:
                    raise
        # A common type is only a candidate for inference. Converting here
        # would hide the source type from a later contextual conversion.
        if not contextual:
            elements = [self.coerce(element, element_type) for element in elements]

        length = ctx.alloc_literal_value(len(elements), ctx.u64_id)
        type_id = ctx.alloc_array(element_type, length)
        return HIR.Array(span=node.span, element_type=element_type, elements=elements, type_id=type_id, is_place=False)

    def __handle_array_repeat(self, node: AST.ArrayRepeat, contextual: bool) -> HIR.Expr:
        ctx = self.__ctx.type_ctx
        element = self.value(node.element, contextual=contextual)
        element_type = element.type_id if contextual else ctx.default_literals(element.type_id)
        if needs_context(ctx, element):
            element_type = ctx.contextual_element_id

        count_expr = self.value(node.count)
        count_type = self.__extract_count_type_id(count_expr, node.span)
        type_id = ctx.alloc_array(element_type, count_type)
        return HIR.ArrayRepeat(span=node.span, element_type=element_type, element=element, type_id=type_id, is_place=False)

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
        return self.apply_conversion(plan_conversion(self.__ctx.type_ctx, expr, expected))

    def apply_conversion(self, plan: ConversionPlan) -> HIR.Expr:
        """Materialize a checked plan only after a callable or target has been selected."""
        result = self.__materialize(plan)
        if result.type_id not in (plan.target, TypeCtx.never_id):
            raise AssertionError("conversion did not produce its checked target")
        return result

    def __materialize(self, plan: ConversionPlan) -> HIR.Expr:
        ctx = self.__ctx.type_ctx
        expr, expected, kind = plan.source, plan.target, plan.kind
        if kind == Conversion.IDENTITY:
            return expr
        ch_coerce().trace(lambda: f"coerce {ctx.get_name(expr.type_id)} -> {ctx.get_name(expected)}")
        values = [self.apply_conversion(child) for child in plan.children]
        target = ctx[expected]
        if kind == Conversion.CONTROL_FLOW:
            assert isinstance(expr, HIR.ControlFlow)
            for site, value in zip(result_sites(expr), values, strict=True):
                if value.type_id == ctx.never_id:
                    continue
                if isinstance(site, HIR.Break):
                    site.value = value
                else:
                    site.stmts[-1] = value
                    site.type_id = expected
            expr.type_id = expected
            return expr
        if kind == Conversion.AGGREGATE:
            if isinstance(expr, HIR.Tuple):
                return replace(expr, field_values=values, type_id=expected)
            assert isinstance(target, Type.ArrayType)
            if isinstance(expr, HIR.Array):
                return replace(expr, elements=values, element_type=target.element_type, type_id=expected)
            assert isinstance(expr, HIR.ArrayRepeat)
            return replace(expr, element=values[0], element_type=target.element_type, type_id=expected)
        if kind == Conversion.LITERAL:
            if isinstance(expr, HIR.Binary):
                return replace(expr, left=values[0], right=values[1], type_id=expected)
            if isinstance(expr, HIR.Unary):
                return replace(expr, operand=values[0], type_id=expected)
            assert isinstance(expr, (HIR.IntLiteral, HIR.FloatLiteral))
            return replace(expr, type_id=expected)
        if kind == Conversion.DEREF:
            current = expr
            for step in plan.steps:
                if isinstance(step, DerefLoad):
                    current = HIR.Unary(expr.span, UnaryOperator.Deref, current, step.target, is_place=True)
                else:
                    current = self.__call_dispatcher.build_method_call(expr.span, current, step, [], "Deref coercion")
            return current
        if kind == Conversion.TRAIT_OBJECT:
            source = ctx[expr.type_id]
            assert isinstance(source, (Type.PointerType, Type.RefType)) and isinstance(target, Type.TraitObjectType)
            for method in plan.methods:
                self.__ctx.report_def(method)
            return HIR.TraitObjectCoerce(
                span=expr.span, value=expr, concrete_type_id=source.pointee_type, trait_type_id=target.trait_type_id,
                method_ids=list(plan.methods), type_id=expected, is_place=False,
            )
        if kind == Conversion.ADDRESS:
            assert isinstance(expr, HIR.Unary) and isinstance(target, (Type.PointerType, Type.RefType))
            expr = replace(expr, operand=values[0], type_id=ctx.alloc_pointer(target.pointee_type))
            if isinstance(target, Type.PointerType):
                return expr
        elif kind == Conversion.ARRAY_DECAY:
            array = values[0] if values else expr
            expr = HIR.Unary(expr.span, UnaryOperator.AddrOf, array, ctx.alloc_pointer(array.type_id), False)
        else:
            assert kind in (Conversion.ARRAY_VIEW, Conversion.TIERED_VIEW)
        return HIR.BitCast(span=expr.span, value=expr, target_type=expected, type_id=expected, is_place=False)

    def __implicit_conversion_available(self, actual_type_id: int, expected_type_id: int) -> bool:
        """Whether the source can directly acquire the proposed common type."""
        ctx = self.__ctx.type_ctx
        conversion = direct_conversion(ctx, actual_type_id, expected_type_id)
        if conversion is not None:
            return conversion != Conversion.RAW_POINTER_TO_SLICE
        actual_ty = ctx[actual_type_id]
        expected_ty = ctx[expected_type_id]
        if isinstance(actual_ty, Type.ArrayType) and isinstance(expected_ty, Type.ArrayType):
            return actual_ty.length == expected_ty.length \
                and self.__implicit_conversion_available(actual_ty.element_type, expected_ty.element_type)
        return False

    def __common_conversion_target(self, type_ids: list[int]) -> int | None:
        """Select a direct conversion target among the original result types."""
        merged = next((type_id for type_id in type_ids if type_id != TypeCtx.never_id), None)
        if merged is None:
            return TypeCtx.never_id
        for type_id in type_ids:
            if type_id == TypeCtx.never_id or self.__ctx.type_ctx.is_same_type(merged, type_id):
                continue
            if self.__implicit_conversion_available(type_id, merged):
                continue
            if self.__implicit_conversion_available(merged, type_id):
                merged = type_id
                continue
            return None
        return merged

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

    def check_block(self, ast_block: AST.Block, *, contextual: bool = False, tail_type: int | None = None) -> HIR.Block:
        self.__ctx.enter_scope()
        stmts: list[HIR.Expr] = []
        symbols = self.__ctx.symbol_ctx
        assert symbols is not None
        try:
            first_error: AnalysisError | None = None
            for index, stmt in enumerate(ast_block.stmts):
                checkpoint = symbols.checkpoint() if self.__ctx.editor_recovery else None
                try:
                    if index == len(ast_block.stmts) - 1 and (contextual or tail_type not in (None, TypeCtx.void_id)):
                        tail = self.contextual_value(stmt)
                        if tail_type is not None and tail.type_id not in (TypeCtx.void_id, TypeCtx.never_id):
                            tail = self.coerce(tail, tail_type)
                        stmts.append(tail)
                    else:
                        stmts.append(self.value(stmt))
                except AnalysisError as error:
                    if not self.__ctx.editor_recovery:
                        raise
                    if checkpoint is not None:
                        symbols.restore(checkpoint)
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
        if contextual and stmts and needs_context(self.__ctx.type_ctx, stmts[-1]):
            block_type_id = self.__ctx.type_ctx.contextual_element_id
        return HIR.Block(span=ast_block.span, stmts=stmts, type_id=block_type_id, is_place=False)

    def lower_var_decl(self, stmt: AST.VarDecl) -> HIR.Let:
        assert self.__ctx.symbol_ctx is not None

        if isinstance(stmt.var_type, ASTTy.DeducedType):
            if stmt.init_expr is None:
                raise AnalysisError("cannot infer the type of a variable without an initializer", stmt.span)
            init_expr = self.value(stmt.init_expr)
            var_type_id = self.__ctx.type_ctx.default_literals(init_expr.type_id)
        else:
            var_type_id = self.__ctx.resolve_type(stmt.var_type)
            resolved_var_type = var_type_id
            if isinstance(self.__ctx.type_ctx[resolved_var_type], Type.TraitType):
                raise AnalysisError("trait types are unsized; use 'Trait&' for a trait object", stmt.span)
            init_expr = self.contextual_value(stmt.init_expr) if stmt.init_expr is not None else None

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
            value = self.coerce(self.contextual_value(stmt.init_expr), type_id)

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

    def __result_type(self, types: list[int], span: SrcSpan, contextual: bool) -> int:
        ctx = self.__ctx.type_ctx
        if contextual and ctx.contextual_element_id in types:
            if ctx.void_id in types:
                raise AnalysisError("expected a value on every result path", span)
            return ctx.contextual_element_id
        try:
            merged = ctx.merge_types(types, span)
        except AnalysisError:
            if ctx.void_id in types:
                raise
            if contextual:
                return ctx.contextual_element_id
            target = self.__common_conversion_target(types)
            if target is None:
                raise
            merged = target
        return merged if contextual else ctx.default_literals(merged)

    def lower_if(self, stmt: AST.If, contextual: bool) -> HIR.If:
        assert self.__ctx.symbol_ctx is not None

        if stmt.elif_branches:
            raise AnalysisError("Unexpected elif branches after desugaring", stmt.span)
        if isinstance(stmt.condition, AST.LetCondition):
            raise AnalysisError("Unexpected let condition after desugaring", stmt.condition.span)

        cond_expr = self.coerce(self.value(stmt.condition), TypeCtx.bool_id)
        contextual = contextual and stmt.else_branch is not None
        then_block = self.check_block(stmt.then_branch, contextual=contextual)
        else_block = self.check_block(stmt.else_branch, contextual=contextual) if stmt.else_branch is not None else None

        branch_types = [then_block.type_id]
        if else_block is not None:
            branch_types.append(else_block.type_id)
        else:
            branch_types.append(TypeCtx.void_id)
        if_type_id = self.__result_type(branch_types, stmt.span, contextual)

        return HIR.If(span=stmt.span, cond=cond_expr, then_branch=then_block, else_branch=else_block, type_id=if_type_id, is_place=False)

    def lower_comptime_if(self, stmt: AST.ComptimeIf, contextual: bool) -> HIR.Block:
        cond_expr = self.coerce(self.value(stmt.condition), TypeCtx.bool_id)
        if self.__ctx.evaluate_comptime_condition(cond_expr):
            return self.check_block(stmt.then_branch, contextual=contextual)
        if stmt.else_branch is None:
            return HIR.Block(span=stmt.span, stmts=[], type_id=TypeCtx.void_id, is_place=False)
        return self.check_block(stmt.else_branch, contextual=contextual)

    def lower_loop(self, stmt: AST.Loop, contextual: bool) -> HIR.Loop:
        self.__loop_contexts.append(contextual)
        try:
            body = self.check_block(stmt.body)
        finally:
            self.__loop_contexts.pop()

        ctx = self.__ctx.type_ctx
        types: list[int] = []
        for exit_node in loop_exits(body):
            value = exit_node.value
            if value is None:
                types.append(ctx.void_id)
            else:
                types.append(ctx.contextual_element_id if needs_context(ctx, value) else value.type_id)
        loop_type = self.__result_type(types, stmt.span, contextual)
        return HIR.Loop(span=stmt.span, body=body, type_id=loop_type, is_place=False)

    def lower_match(self, stmt: AST.Match, contextual: bool) -> HIR.Expr:
        assert self.__ctx.symbol_ctx is not None
        value_expr = self.value(stmt.expr)
        ctx = self.__ctx.type_ctx
        default_type = ctx.default_literals(value_expr.type_id)
        if default_type != value_expr.type_id:
            value_expr = self.coerce(value_expr, default_type)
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
                body = self.check_block(arm.body, contextual=contextual)
                arms.append(HIR.MatchArm(
                    span=arm.span, pattern=pattern, guard=guard, body=body,
                    origin=HIR.MatchArmOrigin(arm.origin.value),
                ))
                body_types.append(body.type_id)
            finally:
                self.__ctx.exit_scope()
        match_type = self.__result_type(body_types, stmt.span, contextual)
        return HIR.Match(stmt.span, value_expr, arms, match_type, False, is_ref)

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

        value_expr = self.coerce(self.contextual_value(stmt.expr), return_type_id)
        return HIR.Return(span=stmt.span, value=value_expr, type_id=TypeCtx.never_id, is_place=False)

    def lower_break(self, stmt: AST.Break) -> HIR.Break:
        if self.__defer_loop_base == len(self.__loop_contexts):
            raise AnalysisError("'break' requires a loop inside the deferred action", stmt.span)

        if not self.__loop_contexts:
            raise AnalysisError("'break' is only allowed inside a loop", stmt.span)

        value = self.value(stmt.expr, contextual=self.__loop_contexts[-1]) if stmt.expr is not None else None
        return HIR.Break(span=stmt.span, type_id=TypeCtx.never_id, is_place=False, value=value)

    def lower_continue(self, stmt: AST.Continue) -> HIR.Continue:
        if self.__defer_loop_base == len(self.__loop_contexts):
            raise AnalysisError("'continue' requires a loop inside the deferred action", stmt.span)

        if not self.__loop_contexts:
            raise AnalysisError("'continue' is only allowed inside a loop", stmt.span)

        return HIR.Continue(span=stmt.span, type_id=TypeCtx.never_id, is_place=False)

    def lower_defer(self, stmt: AST.Defer) -> HIR.Defer:
        if self.__defer_loop_base is not None:
            raise AnalysisError("nested defer is not allowed inside a deferred action", stmt.span)

        self.__defer_loop_base = len(self.__loop_contexts)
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
