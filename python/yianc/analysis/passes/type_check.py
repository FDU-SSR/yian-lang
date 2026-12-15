"""Worklist-driven type checking — lowers AST function/method bodies to HIR.

With ``recover=True`` the pass records recoverable diagnostics and continues with
other queued entry-reachable definitions. Strict compilation stops at the first error.
"""

from __future__ import annotations

from yianc.analysis.lowering.state import DefKind, DefinitionState
from yianc.analysis.diagnostics import Diagnostic, Stage, diagnostic_from_error
from yianc.analysis.error import AnalysisError, EditorIncomplete, MultipleMainError
from yianc.analysis.lowering.expr_checker import ExprChecker
from yianc.analysis.symbol.context import SymbolCtx
from yianc.analysis.symbol.symbol import SymbolKind
from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.context import TypeCtx
from yianc.analysis.unit import hir as HIR
from yianc.analysis.unit.def_point import DefPoint
from yianc.analysis.unit.unit_data import UnitData
from yianc.error import CompilerError
from yianc.frontend.parse import ast as AST
from yianc.utils.log import CompilerLog


def ch_tc():
    return CompilerLog.get("type_check")


#: The errors a definition body may raise and still be recoverable from.
#: Other exception types propagate without recovery.
RECOVERABLE_ERRORS = (AnalysisError, CompilerError)


class TypeCheck:
    def __init__(self, ctx: DefinitionState, recover: bool = False):
        self.__ctx = ctx
        self.__recover = recover
        self.__errors: list[Diagnostic] = []
        # One condition at one position is one diagnostic: a generic body that
        # fails is instantiated once per use, and the editor must not show the
        # same squiggle five times.
        self.__reported: set[tuple[str, str, int, int]] = set()

        self.__worklist: list[DefPoint] = []
        self.__def_points: dict[int, DefPoint] = {}  # type_id -> DefPoint
        self.__entry_type_id: int | None = None

        self.__current_type_id: int = -1
        self.__current_locals: list[int] = []
        self.__current_params: list[int] = []
        # Lexical type bindings visible to nested closures: module scope plus
        # the enclosing definition's generic parameters and Self, without its
        # parameters or locals (closures capture values explicitly).
        self.__current_type_scope: SymbolCtx | None = None

        self.__expr_helper = ExprChecker(self.__ctx)

        # Register concrete definitions discovered while checking expressions.
        self.__ctx.set_def_reporter(self.__report_def_point)

    def __report_def_point(self, type_id: int) -> None:
        """Idempotently register a reachable `type_id` as a DefPoint and enqueue it.

        A concrete instantiated function or method is scheduled when expression
        checking discovers its type ID.
        """
        if type_id in self.__def_points:
            return
        body, unit_id = self.__ctx.procedures.get(type_id)

        unit = self.__ctx.unit_datas[unit_id]
        ty = self.__ctx.type_ctx[type_id]
        if isinstance(ty, Type.ClosureType) and self.__current_type_scope is not None:
            # A closure body resolves enclosing generic parameters and Self,
            # but not enclosing locals; captures and closure parameters are
            # injected as the closure's own scope when it is checked.
            symbol_ctx = self.__current_type_scope.clone()
        else:
            symbol_ctx = unit.symbol_ctx
        dp = DefPoint(type_id=type_id, unit_id=unit_id, ast_body=body, symbol_ctx=symbol_ctx)
        self.__def_points[type_id] = dp
        self.__worklist.append(dp)

    def run(self) -> None:
        try:
            self.__find_main()
        except AnalysisError as error:
            if not self.__ctx.editor_recovery:
                raise
            self.__record(error)
            return
        self.__drain()

    def __drain(self) -> None:
        reported_multiple_main = False
        while self.__worklist:
            def_point = self.__worklist.pop()
            ty = self.__ctx.type_ctx[def_point.type_id]
            if def_point.type_id != self.__entry_type_id and isinstance(ty, Type.FunctionType) and ty.custom_def.name == "main":
                if not reported_multiple_main:
                    error = MultipleMainError("Multiple 'main' functions found", ty.custom_def.span)
                    if not self.__recover:
                        raise error
                    self.__record(error)
                    reported_multiple_main = True
                continue
            ch_tc().trace(lambda: f"checking {self.__ctx.type_ctx.get_name(def_point.type_id)}")
            try:
                self.__type_check_def(def_point)
            except RECOVERABLE_ERRORS as error:
                if not self.__recover:
                    raise
                self.__record(error)
                for local_error in self.__ctx.editor_errors:
                    self.__record(local_error)
                self.__ctx.editor_errors.clear()

    def __record(self, error: Exception) -> None:
        """Record one recovered error, ignoring a repeat of the same condition."""
        if isinstance(error, EditorIncomplete):
            return
        diagnostic = diagnostic_from_error(error, stage=Stage.TYPE_CHECK)
        span = diagnostic.span
        key = (diagnostic.code, str(span.path), span.start.row, span.start.col)
        if key in self.__reported:
            return
        self.__reported.add(key)
        self.__errors.append(diagnostic)

    def export(self) -> dict[int, DefPoint]:
        return self.__def_points

    def export_diagnostics(self) -> tuple[Diagnostic, ...]:
        """Errors collected while recovering (empty unless ``recover=True``).

        Ordered by position so a client that renders them in order sees them top
        to bottom, the way they appear in the file.
        """
        return tuple(
            sorted(
                self.__errors,
                key=lambda diagnostic: (
                    str(diagnostic.span.path),
                    diagnostic.span.start.row,
                    diagnostic.span.start.col,
                ),
            )
        )

    @property
    def entry_type_id(self) -> int | None:
        """The type ID of the selected entry, or None if selection has not succeeded."""
        return self.__entry_type_id

    def __find_main(self) -> None:
        """Locate the program entry and register it as the first definition.

        With a ``--packages`` root package the entry is exactly
        ``packages[root].entry``. Without a package map, the
        entry is the single ``main`` of the non-stdlib units.
        """
        if self.__ctx.packages is not None:
            self.__find_package_main()
            return

        candidates: list[tuple[UnitData, AST.FuncDef]] = []
        for unit in self.__ctx.unit_datas.values():
            if unit.is_stdlib:
                continue
            item = self.__main_def(unit)
            if item is not None:
                candidates.append((unit, item))
        for _unit, item in candidates:
            if item.generics:
                raise AnalysisError("The 'main' function cannot have generics", item.span)
        if not candidates:
            raise CompilerError("No 'main' function found")
        if len(candidates) > 1:
            raise MultipleMainError("Multiple 'main' functions found", candidates[1][1].span)
        self.__register_main(candidates[0][0], candidates[0][1])

    def __find_package_main(self) -> None:
        assert self.__ctx.packages is not None
        root = self.__ctx.packages.root
        spec = self.__ctx.packages.packages.get(root)
        if spec is None:
            raise CompilerError(f"the --packages file has no entry for root package '{root}'")
        if spec.entry is None:
            raise CompilerError(f"Package '{root}' has no program entry (kind '{spec.kind}')")

        entry = spec.entry.resolve()
        unit = next((u for u in self.__ctx.unit_datas.values() if u.path.resolve() == entry), None)
        if unit is None:
            raise CompilerError(f"Program entry {entry} was not passed to the compiler")
        item = self.__main_def(unit)
        if item is None:
            raise CompilerError(f"No 'main' function found in the program entry {entry}")
        self.__register_main(unit, item)

    @staticmethod
    def __main_def(unit: UnitData) -> AST.FuncDef | None:
        for item in unit.items():
            if isinstance(item, AST.FuncDef) and item.name.name == "main":
                return item
        return None

    def __register_main(self, unit: UnitData, item: AST.FuncDef) -> None:
        if item.generics:
            raise AnalysisError("The 'main' function cannot have generics", item.span)
        symbol = unit.symbol_ctx.lookup_typed("main")
        assert symbol is not None

        main_ty = self.__ctx.type_ctx[symbol.type_id]
        if self.__ctx.editor_recovery and not self.__ctx.type_ctx.editor_type_available(symbol.type_id):
            return
        assert isinstance(main_ty, Type.FunctionType)
        ret_ty = main_ty.return_type(self.__ctx.type_ctx)
        if ret_ty != self.__ctx.type_ctx.void_id:
            raise AnalysisError(
                f"main must return '()', not {self.__ctx.type_ctx.get_name(ret_ty)}; "
                "use std.core.env.exit(code) for non-zero exit",
                item.span,
            )

        main_def_point = DefPoint(type_id=symbol.type_id, unit_id=unit.unit_id, ast_body=item.body, symbol_ctx=unit.symbol_ctx)
        self.__worklist.append(main_def_point)
        self.__def_points[symbol.type_id] = main_def_point
        self.__entry_type_id = symbol.type_id

    def __type_check_def(self, def_point: DefPoint) -> None:
        self.__current_type_id = def_point.type_id
        self.__current_locals = []
        self.__current_type_scope = None

        ty = self.__ctx.type_ctx[self.__current_type_id]
        if isinstance(ty, Type.ClosureType):
            def_point.body = self.__check_closure(def_point)
        elif isinstance(ty, Type.FunctionType):
            def_point.body = self.__check_function(def_point)
        elif isinstance(ty, Type.MethodType):
            def_point.body = self.__check_method(def_point)
        else:
            raise CompilerError(f"Type with id {def_point.type_id} is not a function, method, or closure type")

        def_point.locals = self.__current_locals
        def_point.params = self.__current_params
        assert self.__ctx.symbol_ctx is not None
        def_point.symbol_ctx = self.__ctx.symbol_ctx

    def __check_function(self, def_point: DefPoint) -> HIR.Block:
        func_ty = self.__ctx.type_ctx[self.__current_type_id]
        assert isinstance(func_ty, Type.FunctionType)

        self.__ctx.begin_def(
            unit_id=def_point.unit_id,
            def_type_id=def_point.type_id,
            def_kind=DefKind.Function,
            ast_body=def_point.ast_body,
            return_type_id=func_ty.return_type(self.__ctx.type_ctx),
            receiver_type_id=None,
            is_static=False,
            symbol_ctx=def_point.symbol_ctx.clone(),
        )
        self.__current_locals = self.__ctx.locals

        assert self.__ctx.symbol_ctx is not None

        for generic_id, generic_arg_id in zip(func_ty.custom_def.generics, func_ty.generic_args):
            generic_ty = self.__ctx.type_ctx[generic_id]
            if isinstance(generic_ty, Type.GenericType):
                self.__ctx.symbol_ctx.add_symbol(generic_ty.name, SymbolKind.Type, generic_arg_id)
            elif isinstance(generic_ty, Type.ConstGenericType):
                self.__ctx.symbol_ctx.add_symbol(generic_ty.name, SymbolKind.ConstGeneric, generic_arg_id)

        self.__current_type_scope = self.__ctx.symbol_ctx.clone()

        for param in func_ty.parameters(self.__ctx.type_ctx):
            symbol_id = self.__ctx.symbol_ctx.add_symbol(param.name, SymbolKind.Variable, param.type_id, span=param.span)
            assert symbol_id is not None
            self.__ctx.push_local(symbol_id)

        self.__current_params = list(self.__ctx.locals)

        body = self.__check_body_with_parameter_patterns(def_point.ast_body)
        return_type_id = func_ty.return_type(self.__ctx.type_ctx)
        self.__coerce_expression_body_tail(body, return_type_id)
        return body

    def __check_method(self, def_point: DefPoint) -> HIR.Block:
        method_ty = self.__ctx.type_ctx[self.__current_type_id]
        assert isinstance(method_ty, Type.MethodType)

        scope, inherited = self.__ctx.procedures.method_scope(method_ty, def_point.symbol_ctx)
        self.__ctx.begin_def(
            unit_id=def_point.unit_id,
            def_type_id=def_point.type_id,
            def_kind=DefKind.Method,
            ast_body=def_point.ast_body,
            return_type_id=method_ty.return_type(self.__ctx.type_ctx),
            receiver_type_id=method_ty.receiver_type(self.__ctx.type_ctx),
            is_static=method_ty.custom_def.is_static,
            symbol_ctx=scope,
        )
        self.__current_locals = self.__ctx.locals

        assert self.__ctx.symbol_ctx is not None

        for generic_id, generic_arg_id in zip(method_ty.custom_def.generics[inherited:], method_ty.generic_args[inherited:]):
            generic_ty = self.__ctx.type_ctx[generic_id]
            if isinstance(generic_ty, Type.GenericType):
                self.__ctx.symbol_ctx.add_symbol(generic_ty.name, SymbolKind.Type, generic_arg_id)
            elif isinstance(generic_ty, Type.ConstGenericType):
                self.__ctx.symbol_ctx.add_symbol(generic_ty.name, SymbolKind.ConstGeneric, generic_arg_id)

        self_type_id = method_ty.receiver_type(self.__ctx.type_ctx)
        self.__ctx.symbol_ctx.add_symbol("Self", SymbolKind.Type, self_type_id)

        self.__current_type_scope = self.__ctx.symbol_ctx.clone()

        if not method_ty.custom_def.is_static:
            ref_type_id = self.__ctx.type_ctx.alloc_ref(self_type_id)
            symbol_id = self.__ctx.symbol_ctx.add_symbol("self", SymbolKind.Variable, ref_type_id)
            assert symbol_id is not None
            self.__ctx.push_local(symbol_id)

        for param in method_ty.parameters(self.__ctx.type_ctx):
            symbol_id = self.__ctx.symbol_ctx.add_symbol(param.name, SymbolKind.Variable, param.type_id, span=param.span)
            assert symbol_id is not None
            self.__ctx.push_local(symbol_id)

        self.__current_params = list(self.__ctx.locals)

        body = self.__check_body_with_parameter_patterns(def_point.ast_body)
        return_type_id = method_ty.return_type(self.__ctx.type_ctx)
        self.__coerce_expression_body_tail(body, return_type_id)
        return body

    def __check_closure(self, def_point: DefPoint) -> HIR.Block:
        """Type-check a closure body with captures and parameters as local variables."""
        closure_ty = self.__ctx.type_ctx[def_point.type_id]
        assert isinstance(closure_ty, Type.ClosureType)
        self.__current_type_scope = def_point.symbol_ctx.clone()

        self.__ctx.begin_def(
            unit_id=def_point.unit_id,
            def_type_id=def_point.type_id,
            def_kind=DefKind.Closure,
            ast_body=def_point.ast_body,
            return_type_id=closure_ty.return_type,
            receiver_type_id=None,
            is_static=False,
            symbol_ctx=def_point.symbol_ctx.clone(),
        )
        self.__current_locals = self.__ctx.locals

        assert self.__ctx.symbol_ctx is not None

        # Inject capture variables as locals
        for cv in closure_ty.captured_vars:
            sid = self.__ctx.symbol_ctx.add_symbol(cv.name, SymbolKind.Variable, cv.type_id)
            if sid is not None:
                self.__ctx.push_local(sid)

        # Inject parameters as locals
        for param in closure_ty.parameters:
            sid = self.__ctx.symbol_ctx.add_symbol(param.name, SymbolKind.Variable, param.type_id, span=param.span)
            if sid is not None:
                self.__ctx.push_local(sid)

        self.__current_params = list(self.__ctx.locals)

        body = self.__check_body_with_parameter_patterns(def_point.ast_body)
        return_type_id = closure_ty.return_type
        self.__coerce_expression_body_tail(body, return_type_id)
        return body

    def __check_body_with_parameter_patterns(self, ast_body: AST.Block) -> HIR.Block:
        bindings = [self.__expr_helper.lower_pattern_let(binding) for binding in ast_body.parameter_bindings]
        body = self.__expr_helper.check_block(ast_body)
        body.stmts[:0] = bindings
        return body

    def __coerce_expression_body_tail(self, body: HIR.Block, return_type_id: int) -> None:
        """Align an implicit expression return with the declared return type.

        Explicit ``return`` expressions already go through
        :meth:`ExprChecker.lower_return`.  A block's final expression is
        otherwise emitted directly as the function result, so it needs the
        same pointer/reference (and literal) coercion before CFG lowering.
        Diverging and statement-valued tails do not produce a return value.
        """
        if not body.stmts or return_type_id == TypeCtx.void_id:
            return
        last = body.stmts[-1]
        if last.type_id in (TypeCtx.void_id, TypeCtx.never_id):
            return
        if last.type_id != return_type_id:
            body.stmts[-1] = self.__expr_helper.coerce(last, return_type_id)
        body.type_id = return_type_id
