"""Expand structural bindings in the methods of a resolved trait."""
from __future__ import annotations

import re
from pathlib import Path
from collections.abc import Sequence

from yianc.frontend.lex.lexer import Lexer
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.lex.token import Identifier as IdentifierToken, Keyword, Punctuator, PunctuatorKind, Token
from yianc.frontend.parse import ast as AST
from yianc.frontend.parse.error import ParseError
from yianc.frontend.parse.parser import Parser

_METHOD = re.compile(r"\bfn\s+([A-Za-z_][A-Za-z0-9_]*)")


def _recipe_tokens(text: str, path: Path) -> list[tuple[Token, int, int]]:
    lexer = Lexer(path, text=text)
    lexer.lex()
    line_offsets = [0]
    line_offsets.extend(match.end() for match in re.finditer("\n", text))
    return [(token, line_offsets[token.span.start.row] + token.span.start.col,
             line_offsets[token.span.end.row] + token.span.end.col) for token in lexer.export()]


def _expand(text: str, is_enum: bool, fields: Sequence[AST.FieldInfo],
            variants: Sequence[AST.VariantInfo], spec: AST.DeriveSpec, prefix: str, method: str,
            variant: int | None = None, field: int | None = None) -> str:
    def entry() -> AST.VarInfo | AST.FieldInfo:
        assert field is not None
        return fields[field] if variant is None else variants[variant].fields[field]

    def binding(word: str) -> str:
        if word == "variant":
            if variant is None:
                raise ParseError("binding is outside an enum variant", spec.span)
            return variants[variant].name.name
        if word == "index":
            if variant is None:
                raise ParseError("binding is outside an enum variant", spec.span)
            return f"{variant}u64"
        if word == "tag":
            if variant is None:
                raise ParseError("binding is outside an enum variant", spec.span)
            tag = variants[variant].tag
            return f"{tag if tag is not None else variant}u64"
        if word == "field":
            if field is None:
                raise ParseError("binding is outside a field repetition", spec.span)
            return entry().name.name
        if word == "type":
            if field is None:
                raise ParseError("binding is outside a field repetition", spec.span)
            return f"{prefix}type_{variant}_{field}"
        raise ParseError("unknown derive binding", spec.span)

    tokens = _recipe_tokens(text, spec.span.path)

    def punct(index: int, kind: PunctuatorKind) -> bool:
        token = tokens[index][0]
        return isinstance(token, Punctuator) and token.kind == kind

    def word(index: int) -> str:
        token = tokens[index][0]
        if isinstance(token, IdentifierToken):
            return token.name
        if isinstance(token, Keyword):
            return token.kind.value
        raise ParseError("expected a derive binding", spec.span)

    out: list[str] = []
    index = 0
    cursor = 0
    while index < len(tokens) - 1:
        if not punct(index, PunctuatorKind.Dollar):
            index += 1
            continue
        out.append(text[cursor:tokens[index][1]])
        begin = index + 1
        if punct(begin, PunctuatorKind.LParen):
            depth = 1
            end = begin + 1
            while end < len(tokens) - 1:
                if punct(end, PunctuatorKind.LParen):
                    depth += 1
                elif punct(end, PunctuatorKind.RParen):
                    depth -= 1
                    if depth == 0:
                        break
                end += 1
            if depth != 0:
                raise ParseError("unterminated repetition", spec.span)
            inner = text[tokens[begin][2]:tokens[end][1]]
            index = end + 1
            separator = punct(index, PunctuatorKind.Comma)
            if separator:
                index += 1
            if index >= len(tokens) or not punct(index, PunctuatorKind.Star):
                raise ParseError("repetition requires '*'", spec.span)
            if not is_enum:
                if field is not None:
                    raise ParseError("unsupported repetition depth", spec.span)
                positions = [(None, position) for position in range(len(fields))]
            elif variant is None:
                positions = [(position, None) for position in range(len(variants))]
            elif field is None:
                positions = [(variant, position) for position in range(len(variants[variant].fields))]
            else:
                raise ParseError("unsupported repetition depth", spec.span)
            out.append((", " if separator else "").join(
                _expand(inner, is_enum, fields, variants, spec, prefix, method, variant_pos, field_pos)
                for variant_pos, field_pos in positions
            ))
        else:
            name = word(begin)
            index = begin
            if name == "fresh":
                if begin + 3 >= len(tokens) or not punct(begin + 1, PunctuatorKind.LParen) \
                        or not isinstance(tokens[begin + 2][0], IdentifierToken) \
                        or not punct(begin + 3, PunctuatorKind.RParen):
                    raise ParseError("invalid fresh-name binding", spec.span)
                v = "x" if variant is None else str(variant)
                f = "x" if field is None else str(field)
                out.append(f"{prefix}fresh_{method}_v{v}_f{f}_{word(begin + 2)}")
                index = begin + 3
            elif name == "stringify":
                if begin + 4 >= len(tokens) or not punct(begin + 1, PunctuatorKind.LParen) \
                        or not punct(begin + 2, PunctuatorKind.Dollar) or not punct(begin + 4, PunctuatorKind.RParen):
                    raise ParseError("invalid stringify binding", spec.span)
                target = word(begin + 3)
                if target not in ("field", "variant"):
                    raise ParseError("stringify requires $field or $variant", spec.span)
                out.append('"' + binding(target) + '"')
                index = begin + 4
            else:
                out.append(binding(name))
        cursor = tokens[index][2]
        index += 1
    return "".join(out) + text[cursor:]


def _method_name(recipe: AST.TraitDerivation) -> str:
    match = _METHOD.search(recipe.signature)
    if match is None:
        raise ParseError("recipe has no method name", recipe.signature_span)
    return match.group(1)


def expand_methods(item: AST.StructDef | AST.EnumDef, spec: AST.DeriveSpec,
                   declaration: AST.TraitDef) -> tuple[AST.Program, str]:
    is_enum = isinstance(item, AST.EnumDef)
    recipes = [member for member in declaration.items
               if isinstance(member, AST.TraitDerivation) and member.shape == ("enum" if is_enum else "struct")]
    declared = {member.name.name for member in declaration.items if isinstance(member, AST.MethodDecl)}
    declared |= {member.decl.name.name for member in declaration.items if isinstance(member, AST.MethodDef)}
    names = [_method_name(recipe) for recipe in recipes]
    for name in names:
        if name not in declared:
            raise ParseError(f"derivation recipe names no declared method '{name}'", spec.name.span)
    for member in declaration.items:
        if isinstance(member, AST.MethodDecl) and member.name.name not in names:
            raise ParseError(f"derivation is missing a recipe for required method '{member.name.name}'", spec.name.span)

    prefix = "__recipe_"
    header = "impl Self {"
    inputs = [header, *(recipe.signature + recipe.body for recipe in recipes)]
    if isinstance(item, AST.StructDef):
        inputs.extend(repr(field) for field in item.fields)
    else:
        inputs.extend(variant.name.name for variant in item.variants)
        inputs.extend(repr(field) for variant in item.variants for field in variant.fields)
    while any(prefix in text for text in inputs):
        prefix += "_"
    body: list[str] = []
    for recipe, name in zip(recipes, names, strict=True):
        text = recipe.signature + recipe.body
        text = _expand(text, is_enum, item.fields if not is_enum else [], item.variants if is_enum else [],
                       spec, prefix, name)
        body.append(text)
    source = header + "\n" + "\n".join(body) + "\n}"
    try:
        lexer = Lexer(spec.span.path, text=source)
        lexer.lex()
        tokens = lexer.export()
        for token in tokens:
            token.span = SrcSpan(spec.name.span.start.clone(), spec.name.span.end.clone())
            if isinstance(token, IdentifierToken) and token.name.startswith(prefix):
                token.name = "@" + token.name
        return Parser(tokens, source=source).parse(), "@" + prefix
    except ParseError as error:
        raise ParseError(str(error), spec.span) from error
