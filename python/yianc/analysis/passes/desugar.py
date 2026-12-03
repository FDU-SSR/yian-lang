"""Normalize parameter patterns and lower surface control flow into core AST nodes."""
from __future__ import annotations


from typing import Callable

from yianc.frontend.lex import token as Tok
from yianc.frontend.lex.position import SrcPosition, SrcSpan
from yianc.frontend.parse import ast as AST
from yianc.frontend.parse import ast_type as ASTTy
from yianc.frontend.parse.ast_traversal import AstRewriter, AstVisitor
from yianc.frontend.parse.error import ParseError
from yianc.frontend.parse.operator import BinaryOperator, UnaryOperator
from yianc.utils.log import CompilerLog


def ch_desugar():
    return CompilerLog.get("desugar")


class _ClosureParamNormalizer(AstVisitor):
    def __init__(self, normalize: Callable[[list[AST.VarInfo | AST.PatternParam], AST.Block], list[AST.VarInfo | AST.PatternParam]]) -> None:
        self.__normalize = normalize

    def enter_expr(self, expr: AST.Expr) -> bool:
        if isinstance(expr, AST.ClosureExpr):
            expr.params = self.__normalize(expr.params, expr.body)
        return True


class _ControlFlowRewriter(AstRewriter):
    def __init__(self, transform: Callable[[AST.Expr], AST.Expr]) -> None:
        self.__transform = transform

    def rewrite_expr(self, expr: AST.Expr) -> AST.Expr:
        super().rewrite_expr(expr)
        transformed = self.__transform(expr)
        return expr if transformed is expr else self.rewrite_expr(transformed)


class _ExprDesugarRewriter(AstRewriter):
    def rewrite_expr(self, expr: AST.Expr) -> AST.Expr:
        super().rewrite_expr(expr)
        if isinstance(expr, AST.Matches):
            matched = AST.Literal(span=expr.span, literal=Tok.BoolLiteral(raw="true", span=expr.span, value=True))
            unmatched = AST.Literal(span=expr.span, literal=Tok.BoolLiteral(raw="false", span=expr.span, value=False))
            return AST.Match(
                span=expr.span,
                expr=expr.value,
                arms=[
                    AST.MatchArm(
                        span=expr.pattern.span,
                        pattern=expr.pattern,
                        guard=None,
                        body=AST.Block(span=expr.span, stmts=[matched]),
                        origin=AST.MatchArmOrigin.CONDITION,
                    ),
                    AST.MatchArm(
                        span=expr.span,
                        pattern=AST.WildcardPattern(span=expr.span),
                        guard=None,
                        body=AST.Block(span=expr.span, stmts=[unmatched]),
                        origin=AST.MatchArmOrigin.SYNTHETIC,
                    ),
                ],
            )
        if isinstance(expr, AST.Binary):
            if expr.op == BinaryOperator.Range:
                return AST.Call(
                    span=expr.span,
                    callee=AST.Identifier(span=expr.span, name="Range"),
                    args=[
                        AST.Arg(span=expr.left.span, name=None, value=expr.left),
                        AST.Arg(span=expr.right.span, name=None, value=expr.right),
                    ],
                )
            if expr.op == BinaryOperator.In:
                return AST.MethodCall(
                    span=expr.span,
                    receiver=expr.right,
                    method_name=AST.Identifier(span=expr.span, name="contains"),
                    generics=[],
                    args=[AST.Arg(span=expr.left.span, name=None, value=expr.left)],
                )
        return expr


class _PrintArgumentRewriter(AstRewriter):
    """Normalize non-template print arguments to one-interpolation templates."""

    def rewrite_expr(self, expr: AST.Expr) -> AST.Expr:
        super().rewrite_expr(expr)
        if not isinstance(expr, AST.Builtin) or not expr.kind.is_print_entry or len(expr.args) != 1:
            return expr
        value = expr.args[0].value
        if isinstance(value, AST.FormatTemplate):
            return expr
        if isinstance(value, AST.Literal) and isinstance(value.literal, Tok.StrLiteral):
            return expr
        expr.args[0].value = AST.FormatTemplate(
            span=value.span,
            parts=[AST.FormatValuePart(span=value.span, expr=value)],
        )
        return expr


class _TryRewriter(AstRewriter):
    """Expand propagation into trait-qualified calls and ordinary control flow."""

    def __init__(self) -> None:
        self.__in_callable = False
        self.__next_binding = 0
        self.imports: list[AST.Import] = []

    def rewrite_callable(self, body: AST.Block) -> None:
        previous = self.__in_callable
        self.__in_callable = True
        try:
            self.rewrite_block(body)
        finally:
            self.__in_callable = previous

    def rewrite_expr(self, expr: AST.Expr) -> AST.Expr:
        if isinstance(expr, AST.ClosureExpr):
            for capture in expr.captures:
                capture.expr = self.rewrite_expr(capture.expr)
            self.rewrite_callable(expr.body)
            return expr
        super().rewrite_expr(expr)
        if not isinstance(expr, AST.TryExpr):
            return expr
        if not self.__in_callable:
            raise ParseError("'?' is only allowed inside a function, method or closure", expr.span)
        if not self.imports:
            position = SrcPosition(-1, -1, expr.span.path)
            import_span = SrcSpan(position, position)
            for target, alias in (("Try", "%try_trait"), ("FromResidual", "%from_residual_trait")):
                self.imports.append(AST.Import(
                    span=import_span,
                    paths=[AST.Identifier(import_span, part, synthetic=True) for part in ("std", "core", "try")],
                    target=AST.Identifier(import_span, target, synthetic=True),
                    alias=AST.Identifier(import_span, alias, synthetic=True),
                ))

        index = self.__next_binding
        self.__next_binding += 1
        value = AST.Identifier(expr.span, f"%try_value_{index}", synthetic=True)
        residual = AST.Identifier(expr.span, f"%try_residual_{index}", synthetic=True)
        reference = AST.Identifier(expr.span, f"%try_reference_{index}", synthetic=True)
        borrowed = isinstance(expr.operand, AST.Unary) and expr.operand.op == UnaryOperator.AddrOf
        branch = AST.TraitCall(
            span=expr.span, trait=AST.Identifier(expr.span, "%try_trait", synthetic=True),
            self_type=AST.ArgumentType(0), trait_args=[None, None],
            method_name=AST.Identifier(expr.span, "branch", synthetic=True),
            args=[AST.Arg(expr.span, None, reference if borrowed else expr.operand)],
        )
        conversion = AST.TraitCall(
            span=expr.span, trait=AST.Identifier(expr.span, "%from_residual_trait", synthetic=True),
            self_type=AST.CallableReturnType(), trait_args=[AST.ArgumentType(0)],
            method_name=AST.Identifier(expr.span, "from_residual", synthetic=True),
            args=[AST.Arg(expr.span, None, residual)],
        )
        arms: list[AST.MatchArm] = []
        for variant, binding, result in (
            ("Continue", value, value),
            ("Break", residual, AST.Return(expr.span, conversion)),
        ):
            arms.append(AST.MatchArm(
                span=expr.span,
                pattern=AST.ConstructPattern(
                    span=expr.span, name=AST.Identifier(expr.span, variant, synthetic=True),
                    qualifier=None, positional=[AST.NamePattern(expr.span, binding)], named=None,
                ),
                guard=None, body=AST.Block(expr.span, [result]), origin=AST.MatchArmOrigin.SYNTHETIC,
            ))
        expanded = AST.Match(expr.span, branch, arms)
        if not borrowed:
            return expanded
        return AST.Match(expr.span, expr.operand, [AST.MatchArm(
            span=expr.span, pattern=AST.BindPattern(expr.span, reference, AST.WildcardPattern(expr.span)),
            guard=None, body=AST.Block(expr.span, [expanded]), origin=AST.MatchArmOrigin.SYNTHETIC,
        )])


class _RollbackRewriter(AstRewriter):
    """Give each block that directly uses rollback or commit one hidden flag."""

    def rewrite_expr(self, expr: AST.Expr) -> AST.Expr:
        if isinstance(expr, AST.Block):
            return self.rewrite_block(expr)
        return super().rewrite_expr(expr)

    def rewrite_block(self, block: AST.Block) -> AST.Block:
        self.rewrite_children(block)
        uses_scope = any(isinstance(stmt, (AST.Rollback, AST.Commit)) for stmt in block.stmts)
        if not uses_scope:
            return block
        anchor = next(stmt.span for stmt in block.stmts if isinstance(stmt, (AST.Rollback, AST.Commit)))
        flag = AST.Identifier(span=anchor, name="%committed", synthetic=True)
        statements: list[AST.Expr] = []
        for statement in block.stmts:
            if isinstance(statement, AST.Rollback):
                statements.append(self.__guarded_cleanup(anchor, flag, statement))
            elif isinstance(statement, AST.Commit):
                statements.append(self.__commit(statement.span, flag))
            else:
                statements.append(statement)
        block.stmts = [AST.VarDecl(
            span=anchor,
            name=flag,
            var_type=ASTTy.DeducedType(span=anchor),
            init_expr=AST.Literal(span=anchor, literal=Tok.BoolLiteral(raw="false", span=anchor, value=False)),
        ), *statements]
        return block

    def __guarded_cleanup(self, anchor: SrcSpan, flag: AST.Identifier, statement: AST.Rollback) -> AST.Defer:
        reference = AST.Identifier(span=anchor, name=flag.name, synthetic=True)
        condition = AST.Unary(span=statement.span, op=UnaryOperator.LogicalNot, operand=reference)
        action = AST.Semi(span=statement.span, expr=statement.action)
        body = AST.Block(span=statement.span, stmts=[action])
        guarded = AST.If(
            span=statement.span,
            condition=condition,
            then_branch=body,
            elif_branches=[],
            else_branch=None,
        )
        return AST.Defer(span=statement.span, action=guarded)

    def __commit(self, span: SrcSpan, flag: AST.Identifier) -> AST.Semi:
        target = AST.Identifier(span=span, name=flag.name, synthetic=True)
        value = AST.Literal(span=span, literal=Tok.BoolLiteral(raw="true", span=span, value=True))
        assignment = AST.Binary(span=span, op=BinaryOperator.Assign, left=target, right=value)
        return AST.Semi(span=span, expr=assignment)


class Desugar:
    def __init__(self, program: AST.Program):
        self.__program = program
        self.__try_rewriter = _TryRewriter()

    def run(self) -> None:
        """Normalize callable parameters and lower control-flow syntax."""
        for item in self.__program.items:
            match item:
                case AST.FuncDef():
                    item.params = self.__normalize_params(item.params, item.body)
                    self.__desugar_body(item.body)
                case AST.Impl():
                    for method in item.items:
                        method.decl.params = self.__normalize_params(method.decl.params, method.body)
                        self.__desugar_body(method.body)
                case AST.TraitDef():
                    for trait_item in item.items:
                        if isinstance(trait_item, AST.MethodDef):
                            trait_item.decl.params = self.__normalize_params(trait_item.decl.params, trait_item.body)
                            self.__desugar_body(trait_item.body)
                case AST.ConstDef():
                    item.value = self.__try_rewriter.rewrite_expr(item.value)
                    item.value = _PrintArgumentRewriter().rewrite_expr(item.value)
                case _:
                    continue
        self.__program.items = self.__try_rewriter.imports + self.__program.items

    def __desugar_body(self, body: AST.Block) -> None:
        _ClosureParamNormalizer(self.__normalize_params).visit_expr(body)
        _ControlFlowRewriter(self.__transform_control_flow).rewrite_block(body)
        _RollbackRewriter().rewrite_block(body)
        _ExprDesugarRewriter().rewrite_block(body)
        self.__try_rewriter.rewrite_callable(body)
        _PrintArgumentRewriter().rewrite_block(body)

    def __normalize_params(
        self, params: list[AST.VarInfo | AST.PatternParam], body: AST.Block,
    ) -> list[AST.VarInfo | AST.PatternParam]:
        normalized: list[AST.VarInfo | AST.PatternParam] = []
        for index, param in enumerate(params):
            if isinstance(param, AST.VarInfo):
                normalized.append(param)
                continue
            hidden = AST.Identifier(span=param.span, name=f"%arg_{index}", synthetic=True)
            normalized.append(AST.VarInfo(param.span, hidden, param.var_type))
            body.parameter_bindings.append(AST.PatternLet(
                span=param.span, pattern=param.pattern,
                var_type=param.var_type, init_expr=hidden, is_parameter=True,
            ))
        return normalized

    # ------------------------------------------------------------------
    # Control-flow lowering
    # ------------------------------------------------------------------

    def __transform_control_flow(self, expr: AST.Expr) -> AST.Expr:
        if isinstance(expr, AST.If) and expr.elif_branches:
            return self.__desugar_if_chain(expr)
        if isinstance(expr, AST.If) and isinstance(expr.condition, AST.LetCondition):
            return self.__desugar_if_let(expr)
        if isinstance(expr, AST.While):
            return self.__desugar_while(expr)
        if isinstance(expr, AST.For):
            return self.__desugar_for(expr)
        if isinstance(expr, AST.Assert):
            return self.__desugar_assert(expr)
        return expr

    def __desugar_assert(self, stmt: AST.Assert) -> AST.If:
        message = stmt.message
        if message is None:
            message_value = f"assertion failed at {stmt.span}"
            message = AST.Literal(
                span=stmt.span,
                literal=Tok.StrLiteral(raw=f"\"{message_value}\"", span=stmt.span, value=message_value),
            )

        panic_call = AST.Builtin(
            span=stmt.span,
            kind=AST.BuiltinKind.Panic,
            type_args=[],
            args=[AST.Arg(span=message.span, name=None, value=message)],
        )

        return AST.If(
            span=stmt.span,
            condition=AST.Unary(span=stmt.condition.span, op=UnaryOperator.LogicalNot, operand=stmt.condition),
            then_branch=AST.Block(span=stmt.span, stmts=[panic_call]),
            elif_branches=[],
            else_branch=None,
        )

    def __desugar_while(self, stmt: AST.While) -> AST.Loop:
        if isinstance(stmt.condition, AST.LetCondition):
            condition = stmt.condition
            matched = AST.Match(
                span=condition.span, expr=condition.value,
                arms=[
                    AST.MatchArm(condition.pattern.span, condition.pattern, None, stmt.body, AST.MatchArmOrigin.CONDITION),
                    AST.MatchArm(stmt.span, AST.WildcardPattern(stmt.span), None,
                                 AST.Block(stmt.span, [AST.Break(stmt.span)]), AST.MatchArmOrigin.SYNTHETIC),
                ],
            )
            return AST.Loop(stmt.span, AST.Block(stmt.body.span, [matched]))
        break_if = AST.If(
            span=stmt.span,
            condition=AST.Unary(span=stmt.condition.span, op=UnaryOperator.LogicalNot, operand=stmt.condition),
            then_branch=AST.Block(span=stmt.span, stmts=[AST.Break(span=stmt.span)]),
            elif_branches=[],
            else_branch=None,
        )

        return AST.Loop(
            span=stmt.span,
            body=AST.Block(span=stmt.body.span, stmts=[break_if, stmt.body]),
        )

    def __desugar_if_let(self, stmt: AST.If) -> AST.Match:
        condition = stmt.condition
        assert isinstance(condition, AST.LetCondition)
        fallback = stmt.else_branch or AST.Block(stmt.span, [])
        return AST.Match(
            span=stmt.span, expr=condition.value,
            arms=[
                AST.MatchArm(condition.pattern.span, condition.pattern, None, stmt.then_branch, AST.MatchArmOrigin.CONDITION),
                AST.MatchArm(fallback.span, AST.WildcardPattern(fallback.span), None,
                             fallback, AST.MatchArmOrigin.SYNTHETIC),
            ],
        )

    def __desugar_for(self, stmt: AST.For) -> AST.Block:
        iter_name = AST.Identifier(span=stmt.span, name="%iter", synthetic=True)
        iter_init = AST.MethodCall(
            span=stmt.iterable.span,
            receiver=stmt.iterable,
            method_name=AST.Identifier(span=stmt.iterable.span, name="into_iter", synthetic=True),
            generics=[],
            args=[],
        )
        iter_decl = AST.VarDecl(
            span=stmt.span,
            var_type=ASTTy.DeducedType(span=stmt.span),
            name=iter_name,
            init_expr=iter_init,
        )

        next_call = AST.MethodCall(
            span=stmt.span,
            receiver=AST.Identifier(span=stmt.span, name=iter_name.name, synthetic=True),
            method_name=AST.Identifier(span=stmt.span, name="next", synthetic=True),
            generics=[],
            args=[],
        )
        some_arm = AST.MatchArm(
            span=stmt.pattern.span,
            pattern=AST.ConstructPattern(
                span=stmt.pattern.span,
                name=AST.Identifier(span=stmt.pattern.span, name="Some", synthetic=True),
                qualifier=None,
                positional=[stmt.pattern],
                named=None,
            ),
            guard=None,
            body=stmt.body,
            origin=AST.MatchArmOrigin.FOR_ITEM,
        )
        none_arm = AST.MatchArm(
            span=stmt.span,
            pattern=AST.NamePattern(
                span=stmt.span,
                name=AST.Identifier(span=stmt.span, name="None", synthetic=True),
            ),
            guard=None,
            body=AST.Block(span=stmt.span, stmts=[AST.Break(span=stmt.span)]),
            origin=AST.MatchArmOrigin.SYNTHETIC,
        )

        return AST.Block(
            span=stmt.span,
            stmts=[
                iter_decl,
                AST.Loop(
                    span=stmt.span,
                    body=AST.Block(
                        span=stmt.body.span,
                        stmts=[AST.Match(span=stmt.span, expr=next_call, arms=[some_arm, none_arm])],
                    ),
                ),
            ],
        )

    def __desugar_if_chain(self, stmt: AST.If) -> AST.If:
        current_else = stmt.else_branch
        for elif_cond, elif_branch in reversed(stmt.elif_branches):
            current_else = AST.Block(
                span=elif_branch.span,
                stmts=[AST.If(
                    span=elif_branch.span,
                    condition=elif_cond,
                    then_branch=elif_branch,
                    elif_branches=[],
                    else_branch=current_else,
                )],
            )
        return AST.If(
            span=stmt.span,
            condition=stmt.condition,
            then_branch=stmt.then_branch,
            elif_branches=[],
            else_branch=current_else,
        )
