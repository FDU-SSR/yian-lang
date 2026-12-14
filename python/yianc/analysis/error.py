from __future__ import annotations

from yianc.frontend.lex.position import SrcSpan


class AnalysisError(ValueError):
    def __init__(self, message: str, span: SrcSpan) -> None:
        super().__init__(message)
        self.span = span


def unresolved_name(name: str, span: SrcSpan, prefix: str, suffix: str = "") -> AnalysisError:
    return AnalysisError(prefix + name + suffix, span)


class ComptimeConditionError(AnalysisError):
    """A compile-time condition cannot be evaluated to a boolean value."""


class MultipleMainError(AnalysisError):
    """Another top-level main conflicts with the program entry."""


class EditorIncomplete(AnalysisError):
    """Abort an unfinished body without duplicating its frontend diagnostic."""
