"""Shared resources for one semantic-analysis run."""

from __future__ import annotations

from pathlib import Path
from collections.abc import Sequence

from yianc.analysis.const_eval import ConstantExpressionEvaluator, ConstantValue, TargetLayout
from yianc.analysis.error import AnalysisError, ComptimeConditionError
from yianc.analysis.facts.names import NameReferences
from yianc.analysis.package_map import PackageMap
from yianc.analysis.resolution.types import TypeResolver
from yianc.analysis.resolution.aliases import AliasRegistry
from yianc.analysis.symbol.context import SymbolCtx
from yianc.analysis.ty.context import TypeCtx
from yianc.analysis.unit.procedures import ProcedureRegistry
from yianc.analysis.unit.unit_data import UnitData
from yianc.analysis.symbol.symbol import AliasSymbol, Symbol, SymbolKind
from yianc.analysis.ty import ty as Type
from yianc.analysis.unit import hir as HIR
from yianc.frontend.parse.ast_type import ASTType, ConstExpr, InstanceType, NamedType
from yianc.frontend.parse import ast as AST
from yianc.frontend.lex.position import SrcSpan


class SemanticState:
    def __init__(
        self,
        type_ctx: TypeCtx,
        raw_pointers: bool,
        unit_datas: dict[int, UnitData],
        packages: PackageMap | None = None,
        stdlib_root: Path | None = None,
        layout: TargetLayout | None = None,
    ) -> None:
        self.type_ctx = type_ctx
        self.raw_pointers = raw_pointers
        self.unit_datas = unit_datas
        self.packages = packages
        self.stdlib_root = stdlib_root
        self.__layout = layout
        self.__constant_defs: dict[tuple[int, int], AST.ConstDef] = {}
        self.__constant_values: dict[tuple[int, int], tuple[ConstantValue, int]] = {}
        self.__constant_stack: list[tuple[int, int]] = []
        self.procedures = ProcedureRegistry(type_ctx)
        self.names = NameReferences()
        self.editor_recovery = False
        self.editor_errors: list[AnalysisError] = []
        self.editor_syntax_regions: tuple[SrcSpan, ...] = ()
        self.aliases = AliasRegistry(type_ctx, self.resolve_type_in)
        self.__type_resolver = TypeResolver(type_ctx, self.names, self.constant_value, self.aliases)
        self.__default_stack: set[int] = set()
        type_ctx.set_default_provider(self.ensure_default_types)

    def resolve_type_in(self, ast_type: ASTType, symbol_ctx: SymbolCtx) -> int:
        return self.__type_resolver.resolve(ast_type, symbol_ctx)

    def resolve_generic_argument(self, argument: ASTType | ConstExpr, symbol_ctx: SymbolCtx) -> int:
        return self.__type_resolver.resolve_generic_argument(argument, symbol_ctx)

    def resolve_trait_use_in(self, syntax: ASTType, symbol_ctx: SymbolCtx, receiver_type_id: int) -> int:
        """Complete a trait named in an impl header, condition, or builtin with its receiver as Self."""
        base: ASTType | None = None
        arguments: list[ASTType | ConstExpr] = []
        match syntax:
            case NamedType():
                base = syntax
            case InstanceType(base=NamedType() as named, generic_args=generic_args):
                base = named
                arguments = list(generic_args)
            case _:
                pass

        if base is None:
            return self.resolve_type_in(syntax, symbol_ctx)
        symbol = symbol_ctx.lookup_typed(base.name.name)
        if symbol is None or symbol.kind != SymbolKind.Type:
            return self.resolve_type_in(syntax, symbol_ctx)
        ty = self.type_ctx[symbol.type_id]
        if not isinstance(ty, Type.TraitType):
            return self.resolve_type_in(syntax, symbol_ctx)

        explicit = [self.resolve_generic_argument(arg, symbol_ctx) for arg in arguments]
        return self.complete_instance(symbol.type_id, explicit, receiver_type_id, syntax.span)

    def ensure_default_types(self, type_id: int) -> tuple[int | None, ...]:
        """Resolve a declaration's default types once, in its own generic scope."""
        ty = self.type_ctx[type_id]
        if not isinstance(ty, (Type.StructType, Type.EnumType, Type.TraitType)):
            return ()
        custom_def = ty.custom_def
        if custom_def.defaults_ready:
            return custom_def.default_types
        key = id(custom_def)
        if key in self.__default_stack:
            raise AnalysisError("circular generic parameter default", custom_def.span)

        unit = self.unit_datas.get(custom_def.unit_id)
        if unit is None:
            custom_def.defaults_ready = True
            return custom_def.default_types
        item: AST.StructDef | AST.EnumDef | AST.TraitDef | None = None
        for candidate in unit.items():
            if isinstance(candidate, (AST.StructDef, AST.EnumDef, AST.TraitDef)) \
                    and candidate.name.name == custom_def.name:
                item = candidate
                break
        if item is None:
            custom_def.defaults_ready = True
            return custom_def.default_types

        self.__default_stack.add(key)
        scope = unit.symbol_ctx.clone()
        scope.enter_scope()
        try:
            for param, generic in zip(item.generics, custom_def.generics, strict=True):
                kind = SymbolKind.ConstGeneric if isinstance(param, AST.ConstGenericParam) else SymbolKind.Type
                scope.add_symbol(param.name.name, kind, generic, span=param.name.span)
            if isinstance(ty, Type.TraitType):
                scope.add_symbol("Self", SymbolKind.Type, self.type_ctx.alloc_self_type(type_id))
            defaults: list[int | None] = []
            for param in item.generics:
                if isinstance(param, AST.TypeGenericParam) and param.default_type is not None:
                    defaults.append(self.resolve_type_in(param.default_type, scope))
                else:
                    defaults.append(None)
        finally:
            scope.exit_scope()
            self.__default_stack.discard(key)
        custom_def.default_types = tuple(defaults)
        custom_def.defaults_ready = True
        return custom_def.default_types

    def complete_instance(self, type_id: int, explicit: Sequence[int], receiver: int | None,
                          span: SrcSpan) -> int:
        return self.type_ctx.complete_instance(type_id, explicit, receiver, span)

    def signature_available(self, start: SrcSpan, end: SrcSpan) -> bool:
        """Recovered parameter syntax cannot define a trustworthy callable signature."""
        return not any(region.path == start.path and
                       (start.start.row, start.start.col) <= (region.start.row, region.start.col) <=
                       (end.start.row, end.start.col)
                       for region in self.editor_syntax_regions)

    def resolve_const_expr(self, const_expr: ConstExpr, symbol_ctx: SymbolCtx) -> int:
        return self.__type_resolver.resolve_const_expr(const_expr, symbol_ctx)

    def resolve_type_symbol(self, symbol: Symbol | AliasSymbol, arguments: list[int] | None = None,
                            span: SrcSpan | None = None) -> int:
        return self.__type_resolver.resolve_symbol(symbol, arguments, span)

    def register_constant(self, unit_id: int, symbol_id: int, definition: AST.ConstDef) -> None:
        self.__constant_defs[(unit_id, symbol_id)] = definition

    def constant_value(self, symbol: Symbol) -> tuple[ConstantValue, int]:
        """Resolve an imported or local constant to its defining value."""
        origin = symbol.const_origin
        if origin is None:
            raise AnalysisError(
                f"Constant '{symbol.name}' has no compile-time definition",
                symbol.span or SrcSpan.empty(),
            )
        return self.__evaluate_constant(origin)

    def evaluate_constants(self) -> None:
        """Evaluate each declared constant, including declarations not referenced elsewhere."""
        for origin in self.__constant_defs:
            self.__evaluate_constant(origin)

    def evaluate_comptime_condition(self, expr: HIR.Expr) -> bool:
        """Evaluate one typed condition before checking either branch body."""
        if self.__layout is None:
            raise ComptimeConditionError("comptime if condition evaluation failed: target layout unavailable", expr.span)
        evaluator = ConstantExpressionEvaluator(
            self.type_ctx, self.__layout, "comptime if condition"
        )
        try:
            value, _ = evaluator.evaluate(expr)
        except AnalysisError as error:
            raise ComptimeConditionError(str(error), error.span) from error
        if type(value) is not bool:
            raise ComptimeConditionError(
                "comptime if condition is not compile-time evaluable: condition is not bool", expr.span
            )
        return value

    def __evaluate_constant(self, origin: tuple[int, int]) -> tuple[ConstantValue, int]:
        cached = self.__constant_values.get(origin)
        if cached is not None:
            return cached

        definition = self.__constant_defs.get(origin)
        if definition is None:
            raise AnalysisError("Unknown compile-time constant", SrcSpan.empty())
        if origin in self.__constant_stack:
            cycle = self.__constant_stack[self.__constant_stack.index(origin):] + [origin]
            names = [self.__constant_defs[item].name.name for item in cycle]
            raise AnalysisError(
                f"Circular constant dependency: {' -> '.join(names)}",
                definition.name.span,
            )

        self.__constant_stack.append(origin)
        try:
            unit_id, symbol_id = origin
            unit = self.unit_datas[unit_id]
            symbol = unit.symbol_ctx.get(symbol_id)
            if isinstance(symbol, AliasSymbol):
                raise AnalysisError("constant declaration resolved to an alias", definition.name.span)
            type_id = self.resolve_type_in(definition.const_type, unit.symbol_ctx)
            symbol.type_id = type_id
            for candidate_unit in self.unit_datas.values():
                for _candidate_id, candidate in candidate_unit.symbol_ctx.items():
                    if isinstance(candidate, Symbol) and candidate.const_origin == origin:
                        candidate.type_id = type_id
            resolved_type = self.type_ctx[type_id]
            while isinstance(resolved_type, Type.ArrayType):
                resolved_type = self.type_ctx[resolved_type.element_type]
            if not isinstance(
                resolved_type,
                (Type.IntType, Type.FloatType, Type.BoolType, Type.CharType, Type.StrType),
            ):
                raise AnalysisError(
                    "constant declarations require a scalar or a fixed array of supported values",
                    definition.const_type.span,
                )

            # A temporary definition context lets constant initializers use the
            # ordinary expression checker without creating a runtime function.
            from yianc.analysis.lowering.expr_checker import ExprChecker
            from yianc.analysis.lowering.state import DefKind, DefinitionState

            state = DefinitionState(self)
            state.begin_def(
                unit_id=unit_id,
                def_type_id=type_id,
                def_kind=DefKind.Function,
                ast_body=AST.Block(span=definition.value.span, stmts=[]),
                return_type_id=type_id,
                receiver_type_id=None,
                is_static=False,
                symbol_ctx=unit.symbol_ctx.clone(),
            )
            state.set_def_reporter(lambda _type_id: None)
            checker = ExprChecker(state)
            initializer = checker.coerce(checker.value(definition.value), type_id)
            if self.__layout is None:
                raise AnalysisError("constant evaluation has no target layout", definition.value.span)
            evaluator = ConstantExpressionEvaluator(
                self.type_ctx,
                self.__layout,
                "constant initializer",
            )
            value, _ = evaluator.evaluate(initializer)
            result = (value, type_id)
            self.__constant_values[origin] = result
            return result
        finally:
            self.__constant_stack.pop()
