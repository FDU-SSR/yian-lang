from __future__ import annotations

from typing import Protocol

from yianc.analysis.coercion import ConversionPlan
from yianc.analysis.unit import hir as HIR
from yianc.frontend.parse import ast as AST


class ExprEvaluator(Protocol):
    def value(self, expr: AST.Expr) -> HIR.Expr:
        ...

    def contextual_value(self, expr: AST.Expr) -> HIR.Expr:
        ...

    def coerce(self, expr: HIR.Expr, expected: int) -> HIR.Expr:
        ...

    def apply_conversion(self, plan: ConversionPlan) -> HIR.Expr:
        ...
