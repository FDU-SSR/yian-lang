"""Source formatting for YIAN.

The formatter reads a file the way the compiler does — lexer, then parser — and
re-emits the token stream with canonical whitespace, line breaks and comment
placement.  It never adds or removes a token, so a formatted file means the same
program.  The rules, the five invariants it is checked against and the commands
that run them (``python3 -m yianc.format --verify/--cases/--stats``) are in
``toolchain/fmt/docs/01.formatter.md``.

Public entry point: :func:`yianc.format.format_text`.
"""

from yianc.format.formatter import format_text, format_tokens

__all__ = ["format_text", "format_tokens"]
