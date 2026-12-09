from __future__ import annotations

from dataclasses import dataclass

from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.lex.token import Identifier, Punctuator, PunctuatorKind as P, StrLiteral, Token
from yianc.frontend.parse.error import ParseError
from yianc.frontend.parse.stream import TokenStream


_CLOSERS = {P.LParen: P.RParen, P.LBracket: P.RBracket, P.LBrace: P.RBrace}


@dataclass(frozen=True)
class _Parameter:
    name: str
    category: type[Identifier] | type[StrLiteral]


@dataclass(frozen=True)
class _Reference:
    name: str


@dataclass(frozen=True)
class _Repeat:
    pieces: list[Token | _Reference]
    separator: Punctuator | None


@dataclass(frozen=True)
class _Macro:
    fixed: list[_Parameter]
    shape: list[_Parameter | Token]
    template: list[Token | _Reference | _Repeat]


def __punct(token: Token | None, kind: P) -> bool:
    return isinstance(token, Punctuator) and token.kind is kind


def __group(stream: TokenStream, left: P) -> TokenStream:
    opening = stream.consume_punctuator(left)
    closing = [_CLOSERS[left]]
    tokens: list[Token] = []
    while not stream.at_end():
        token = stream.next()
        if isinstance(token, Punctuator):
            if token.kind in _CLOSERS:
                closing.append(_CLOSERS[token.kind])
            elif token.kind in _CLOSERS.values():
                if token.kind is not closing.pop():
                    raise ParseError("mismatched delimiter in macro group", token.span)
                if not closing:
                    return TokenStream([*tokens, Punctuator(P.EOF, token.span)])
        tokens.append(token)
    raise ParseError("unclosed macro group", opening.span)


def __parameter(stream: TokenStream, names: set[str]) -> _Parameter:
    stream.consume_punctuator(P.Dollar)
    name = stream.peek()
    if not isinstance(name, Identifier):
        raise ParseError("expected a macro parameter name", name.span)
    if name.name in names:
        raise ParseError(f"macro parameter '${name.name}' is declared more than once", name.span)
    stream.advance()
    stream.consume_punctuator(P.Colon)
    category = stream.next()
    if not isinstance(category, Identifier) or category.name not in ("ident", "strlit"):
        raise ParseError("expected macro parameter category 'ident' or 'strlit'", category.span)
    names.add(name.name)
    return _Parameter(name.name, Identifier if category.name == "ident" else StrLiteral)


def __list_shape(stream: TokenStream, names: set[str], listed: set[str]) -> list[_Parameter | Token]:
    dollar = stream.consume_punctuator(P.Dollar)
    shape_stream = __group(stream, P.LParen)
    shape: list[_Parameter | Token] = []
    separated = True
    while not shape_stream.at_end():
        token = shape_stream.peek()
        if __punct(token, P.Dollar):
            if not separated:
                raise ParseError("macro list parameters must be separated by punctuation", token.span)
            parameter = __parameter(shape_stream, names)
            shape.append(parameter)
            listed.add(parameter.name)
            separated = False
        else:
            if __punct(token, P.Comma):
                raise ParseError("a comma cannot appear inside a macro list pattern", token.span)
            separated |= isinstance(token, Punctuator)
            shape.append(shape_stream.next())
    if not listed:
        raise ParseError("macro list pattern must declare a parameter", dollar.span)
    stream.consume_punctuator(P.Comma)
    stream.consume_punctuator(P.Star)
    return shape


def __reference(stream: TokenStream, names: set[str], listed: set[str],
                repeating: bool, span: SrcSpan) -> _Reference:
    token = stream.peek()
    if not isinstance(token, Identifier):
        raise ParseError("expected a macro parameter or repetition after '$'", span)
    if token.name not in names:
        raise ParseError(f"undefined macro parameter '${token.name}'", token.span)
    if token.name in listed and not repeating:
        raise ParseError(f"macro parameter '${token.name}' may not appear outside a repetition group", token.span)
    stream.advance()
    return _Reference(token.name)


def __repeat(stream: TokenStream, names: set[str], listed: set[str], span: SrcSpan) -> _Repeat:
    body = __group(stream, P.LParen)
    pieces: list[Token | _Reference] = []
    while not body.at_end():
        token = body.next()
        if __punct(token, P.Dollar):
            if __punct(body.peek(), P.LParen):
                raise ParseError("nested macro repetition is not supported", token.span)
            pieces.append(__reference(body, names, listed, True, token.span))
        else:
            pieces.append(token)
    if not any(isinstance(piece, _Reference) and piece.name in listed for piece in pieces):
        raise ParseError("macro repetition must reference a list parameter", span)
    separator = stream.consume_punctuator(P.Comma) if __punct(stream.peek(), P.Comma) else None
    stream.consume_punctuator(P.Star)
    return _Repeat(pieces, separator)


def __definition(stream: TokenStream) -> _Macro:
    stream.consume_punctuator(P.LParen)
    names: set[str] = set()
    listed: set[str] = set()
    fixed: list[_Parameter] = []
    if not (__punct(stream.peek(), P.RParen) or __punct(stream.peek(), P.Semicolon)):
        while True:
            fixed.append(__parameter(stream, names))
            if not __punct(stream.peek(), P.Comma):
                break
            stream.advance()
    shape: list[_Parameter | Token] = []
    if __punct(stream.peek(), P.Semicolon):
        stream.advance()
        shape = __list_shape(stream, names, listed)
    stream.consume_punctuator(P.RParen)

    body = __group(stream, P.LBrace)
    template: list[Token | _Reference | _Repeat] = []
    while not body.at_end():
        token = body.next()
        if not __punct(token, P.Dollar):
            template.append(token)
        elif __punct(body.peek(), P.LParen):
            template.append(__repeat(body, names, listed, token.span))
        else:
            template.append(__reference(body, names, listed, False, token.span))
    return _Macro(fixed, shape, template)


def __arguments(stream: TokenStream, name: Identifier, macro: _Macro) -> dict[str, Token]:
    values: list[Token] = []
    if not (__punct(stream.peek(), P.RParen) or __punct(stream.peek(), P.Semicolon)):
        while True:
            if __punct(stream.peek(), P.RParen) or __punct(stream.peek(), P.Semicolon):
                raise ParseError("expected a macro argument", stream.peek().span)
            values.append(stream.next())
            if not __punct(stream.peek(), P.Comma):
                break
            stream.advance()
    if len(values) != len(macro.fixed):
        span = values[len(macro.fixed)].span if len(values) > len(macro.fixed) else stream.peek().span
        raise ParseError(f"macro '{name.name}' expects {len(macro.fixed)} arguments, got {len(values)}", span)
    arguments: dict[str, Token] = {}
    for i, (parameter, token) in enumerate(zip(macro.fixed, values, strict=True), 1):
        if not isinstance(token, parameter.category):
            raise ParseError(f"macro argument ${i} has the wrong category", token.span)
        arguments[parameter.name] = token
    return arguments


def __rows(stream: TokenStream, shape: list[_Parameter | Token]) -> list[dict[str, Token]]:
    rows: list[dict[str, Token]] = []
    if not shape or not __punct(stream.peek(), P.Semicolon):
        return rows
    stream.advance()
    if __punct(stream.peek(), P.RParen):
        return rows
    while True:
        row: dict[str, Token] = {}
        for part in shape:
            token = stream.peek()
            if isinstance(part, _Parameter):
                if not isinstance(token, part.category):
                    raise ParseError("macro list argument has the wrong shape", token.span)
                row[part.name] = token
            elif type(part) is not type(token) or repr(part) != repr(token):
                raise ParseError("macro list argument has the wrong shape", token.span)
            stream.advance()
        rows.append(row)
        if __punct(stream.peek(), P.RParen):
            return rows
        if not __punct(stream.peek(), P.Comma):
            raise ParseError("macro list argument has the wrong shape", stream.peek().span)
        stream.advance()


def __call(stream: TokenStream, name: Identifier, macro: _Macro) -> list[Token]:
    stream.consume_punctuator(P.Exclamation)
    stream.consume_punctuator(P.LParen)
    arguments = __arguments(stream, name, macro)
    rows = __rows(stream, macro.shape)
    stream.consume_punctuator(P.RParen)
    stream.consume_punctuator(P.Semicolon)

    result: list[Token] = []
    for piece in macro.template:
        if isinstance(piece, _Reference):
            result.append(arguments[piece.name])
        elif isinstance(piece, _Repeat):
            for i, row in enumerate(rows):
                if i and piece.separator is not None:
                    result.append(piece.separator)
                for part in piece.pieces:
                    if isinstance(part, _Reference):
                        result.append(row[part.name] if part.name in row else arguments[part.name])
                    else:
                        result.append(part)
        else:
            result.append(piece)
    return result


def _expand_declaration(stream: TokenStream, macros: dict[str, _Macro],
                        attribute_span: SrcSpan | None) -> list[Token] | None:
    """Consume a macro at the parser's current declaration boundary, if present."""
    head = stream.peek()
    if not isinstance(head, Identifier):
        return None
    name = stream.peek_nth(1)
    definition = head.name == "macro" and isinstance(name, Identifier)
    invocation = __punct(name, P.Exclamation) and __punct(stream.peek_nth(2), P.LParen)
    if not definition and not invocation:
        return None
    if attribute_span is not None:
        raise ParseError("attributes are not allowed on macros", attribute_span)
    stream.advance()
    if isinstance(name, Identifier) and definition:
        stream.advance()
        if name.name in macros:
            raise ParseError(f"macro '{name.name}' is already defined", name.span)
        macros[name.name] = __definition(stream)
        return []
    macro = macros.get(head.name)
    if macro is None:
        raise ParseError(f"unknown macro '{head.name}'", head.span)
    return __call(stream, head, macro)
