from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum, auto
from typing import TYPE_CHECKING, TypeAlias

from yianc.builtins import BuiltinKind
from yianc.frontend.lex.position import SrcSpan
from yianc.frontend.parse.ast_export import export_program
from yianc.frontend.parse.ast_type import DeducedType
from yianc.frontend.parse.operator import BinaryOperator, UnaryOperator
from yianc.frontend.parse.ast_type import ASTType, ConstExpr

if TYPE_CHECKING:
    from yianc.frontend.lex.position import SrcPosition
    from yianc.frontend.lex.token import CharLiteral, IntLiteral
    from yianc.frontend.lex.token import Literal as LexLiteral


class ExpressionSyntax:
    """Editor extent is separate from diagnostic spans and serialization fields."""

    syntax_span: SrcSpan | None = None
    syntax_recovered: bool = False


@dataclass
class Identifier(ExpressionSyntax):
    span: SrcSpan
    name: str
    synthetic: bool = False

    def __repr__(self) -> str:
        return self.name


@dataclass
class TypeGenericParam:
    """Type generic parameter, such as <T> or <T = i32>."""
    span: SrcSpan
    name: Identifier
    default_type: ASTType | None = None

    def __repr__(self) -> str:
        return self.name.name


@dataclass
class ConstGenericParam:
    """Constant generic parameter, such as <const N: u64>."""
    span: SrcSpan
    name: Identifier
    value_type: ASTType      # Constant type annotation, such as u64.

    def __repr__(self) -> str:
        return f"const {self.name.name}: {self.value_type}"


GenericParam: TypeAlias = TypeGenericParam | ConstGenericParam


@dataclass
class Program:
    span: SrcSpan
    items: list[ProgramItem]

    def export(self) -> str:
        return export_program(self)


@dataclass
class Import:
    span: SrcSpan
    paths: list[Identifier]
    target: Identifier
    alias: Identifier | None
    #: Position just past the statement's terminator, recorded by the parser —
    #: the only place that sees it.  Both halves of an ``import a, b;`` statement
    #: carry the same end.  ``None`` for an import the compiler injected.
    end: SrcPosition | None = None

    def full_span(self) -> SrcSpan | None:
        """The whole statement, keyword through terminator.

        ``span`` is only the ``import``/``from`` keyword, which is what an error
        about the name points at.  Removing the statement (a quick fix for an
        import that cannot resolve) needs its extent, and that is a fact the
        parser has, not something a consumer should re-derive from tokens.
        """
        if self.end is None:
            return None
        return SrcSpan(self.span.start.clone(), self.end.clone())

    def __repr__(self) -> str:
        paths_str = ".".join(path.name for path in self.paths)
        if self.alias:
            return f"from {paths_str} import {self.target.name} as {self.alias.name}"
        else:
            return f"from {paths_str} import {self.target.name}"


@dataclass
class Alias:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    target: ASTType

    def __repr__(self) -> str:
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        return f"typedef {self.name.name}{generics_str} = {self.target}"


@dataclass
class VarInfo:
    span: SrcSpan
    name: Identifier
    var_type: ASTType

    def __repr__(self) -> str:
        return f"{self.name.name}: {self.var_type}"


@dataclass
class PatternParam:
    span: SrcSpan
    pattern: Pattern
    var_type: ASTType

    def __repr__(self) -> str:
        return f"{self.pattern}: {self.var_type}"


class AttrKind(Enum):
    Pub = "pub"
    PubFfi = "pub(ffi)"
    Ffi = "ffi"
    Static = "static"
    PubPackage = "pub(package)"


@dataclass
class Attr:
    span: SrcSpan
    kind: AttrKind

    def __repr__(self) -> str:
        return self.kind.value


@dataclass
class FuncDef:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    params: list[VarInfo | PatternParam]
    ret_type: ASTType | None
    body: Block

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        params_str = ", ".join(str(param) for param in self.params)
        ret_type_str = f" -> {self.ret_type}" if self.ret_type else ""
        return f"{attrs_str} {self.name.name}{generics_str}({params_str}){ret_type_str}"


@dataclass
class OpaqueTypeDef:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier


@dataclass
class ExternFuncDecl:
    span: SrcSpan
    name: Identifier
    params: list[VarInfo]
    ret_type: ASTType | None
    signature_recovered: bool = field(default=False, repr=False, compare=False)


@dataclass
class ExternBlock:
    span: SrcSpan
    attrs: list[Attr]
    abi: str
    functions: list[ExternFuncDecl]


@dataclass
class ConstDef:
    """A scalar compile-time constant with an explicit type."""

    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    const_type: ASTType
    value: Expr

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        return f"{attrs_str} const {self.name.name}: {self.const_type} = {self.value}"


@dataclass
class FieldInfo:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    field_type: ASTType

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        return f"{attrs_str} {self.name.name}: {self.field_type}"


@dataclass
class DeriveSpec:
    span: SrcSpan
    name: Identifier
    arguments: list[ASTType] = field(default_factory=list[ASTType])


@dataclass
class StructDef:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    fields: list[FieldInfo]
    derives: list[DeriveSpec] = field(default_factory=list[DeriveSpec])

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        fields_str = ", ".join(str(field) for field in self.fields)
        return f"{attrs_str} struct {self.name.name}{generics_str} {{ {fields_str} }}"


@dataclass
class VariantInfo:
    span: SrcSpan
    name: Identifier
    fields: list[VarInfo]
    tag: int | None = None
    tag_span: SrcSpan | None = None

    def __repr__(self) -> str:
        fields_str = ", ".join(str(field) for field in self.fields)
        return f"{self.name.name}({fields_str})" if self.fields else self.name.name


@dataclass
class EnumDef:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    variants: list[VariantInfo]
    derives: list[DeriveSpec] = field(default_factory=list[DeriveSpec])

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        variants_str = ", ".join(str(variant) for variant in self.variants)
        return f"{attrs_str} enum {self.name.name}{generics_str} {{ {variants_str} }}"


@dataclass
class Impl:
    span: SrcSpan
    generics: list[GenericParam]
    target: ASTType
    trait: ASTType | None
    items: list[MethodDef]
    conditions: list[tuple[Identifier, list[ASTType]]] = field(default_factory=list[tuple[Identifier, list[ASTType]]])  # [(param_name, [TraitA, TraitB]), ...]
    bindings: list[tuple[Identifier, ASTType]] = field(default_factory=list[tuple[Identifier, ASTType]])

    def __repr__(self) -> str:
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        if self.trait:
            return f"impl{generics_str} {self.trait} for {self.target} {{ ... }}"
        else:
            return f"impl{generics_str} {self.target} {{ ... }}"


@dataclass
class TraitDerivation:
    """A struct or enum method template inside a trait."""

    span: SrcSpan
    shape: str
    signature: str
    body: str
    signature_span: SrcSpan
    body_span: SrcSpan


@dataclass
class AssociatedDecl:
    name: Identifier
    default_type: ASTType | None = None

    def __repr__(self) -> str:
        if self.default_type is not None:
            return f"typedef {self.name.name} = {self.default_type};"
        return f"typedef {self.name.name};"


@dataclass
class TraitDef:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    items: list[TraitItem]

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        return f"{attrs_str} trait {self.name.name}{generics_str} {{ ... }}"


@dataclass
class MethodDef:
    span: SrcSpan
    decl: MethodDecl
    body: Block

    def __repr__(self) -> str:
        return f"{self.decl} {{ ... }}"


@dataclass
class MethodDecl:
    span: SrcSpan
    attrs: list[Attr]
    name: Identifier
    generics: list[GenericParam]
    params: list[VarInfo | PatternParam]
    ret_type: ASTType | None
    signature_recovered: bool = field(default=False, repr=False, compare=False)

    def __repr__(self) -> str:
        attrs_str = " ".join(str(attr) for attr in self.attrs)
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        params_str = ", ".join(str(param) for param in self.params)
        ret_type_str = f" -> {self.ret_type}" if self.ret_type else ""
        return f"{attrs_str} fn {self.name.name}{generics_str}({params_str}){ret_type_str}"


@dataclass
class Block(ExpressionSyntax):
    span: SrcSpan
    stmts: list[Expr]
    #: Position just past the closing ``}``, recorded by the parser.  ``None``
    #: for a block the compiler synthesized (desugaring), which no source owns.
    end: SrcPosition | None = None
    parameter_bindings: list[PatternLet] = field(default_factory=lambda: [])

    def full_span(self) -> SrcSpan | None:
        """The block's extent: opening brace through matching closing brace.

        ``span`` is only the opening brace, because that is where an error about
        the block points.  Anything that needs the whole body — deciding which
        references are *inside* a definition, say — reads this instead of
        counting braces in the token stream.
        """
        if self.end is None:
            return None
        return SrcSpan(self.span.start.clone(), self.end.clone())


@dataclass
class Semi(ExpressionSyntax):
    span: SrcSpan
    expr: Expr

    def __repr__(self) -> str:
        return f"{self.expr};"


@dataclass
class VarDecl(ExpressionSyntax):
    span: SrcSpan
    name: Identifier
    var_type: ASTType
    init_expr: Expr | None

    def __repr__(self) -> str:
        init_str = f" = {self.init_expr}" if self.init_expr else ""
        if isinstance(self.var_type, DeducedType):
            return f"let {self.name.name}{init_str}"
        return f"let {self.name.name}: {self.var_type}{init_str}"


@dataclass
class PatternLet(ExpressionSyntax):
    span: SrcSpan
    pattern: Pattern
    var_type: ASTType
    init_expr: Expr
    else_branch: Block | None = None
    is_parameter: bool = False


@dataclass
class LetCondition:
    span: SrcSpan
    pattern: Pattern
    value: Expr


@dataclass
class Return(ExpressionSyntax):
    span: SrcSpan
    expr: Expr | None

    def __repr__(self) -> str:
        expr_str = f" {self.expr}" if self.expr else ""
        return f"return{expr_str}"


@dataclass
class If(ExpressionSyntax):
    span: SrcSpan
    condition: Expr | LetCondition
    then_branch: Block
    elif_branches: list[tuple[Expr | LetCondition, Block]]
    else_branch: Block | None

    def __repr__(self) -> str:
        elif_str = "".join(f" elif {cond} {{ ... }}" for cond, _ in self.elif_branches)
        else_str = " else { ... }" if self.else_branch else ""
        return f"if {self.condition} {{ ... }}{elif_str}{else_str}"


@dataclass
class ComptimeIf(ExpressionSyntax):
    span: SrcSpan
    condition: Expr
    then_branch: Block
    else_branch: Block | None

    def __repr__(self) -> str:
        else_str = " else { ... }" if self.else_branch is not None else ""
        return f"comptime if {self.condition} {{ ... }}{else_str}"


@dataclass
class CompileConfig(ExpressionSyntax):
    span: SrcSpan
    name: str

    def __repr__(self) -> str:
        return self.name


@dataclass
class For(ExpressionSyntax):
    span: SrcSpan
    pattern: Pattern
    iterable: Expr
    body: Block

    def __repr__(self) -> str:
        return f"for {self.pattern} in {self.iterable} {{ ... }}"


@dataclass
class While(ExpressionSyntax):
    span: SrcSpan
    condition: Expr | LetCondition
    body: Block

    def __repr__(self) -> str:
        return f"while {self.condition} {{ ... }}"


@dataclass
class Loop(ExpressionSyntax):
    span: SrcSpan
    body: Block

    def __repr__(self) -> str:
        return "loop { ... }"


@dataclass
class Match(ExpressionSyntax):
    span: SrcSpan
    expr: Expr
    arms: list[MatchArm]

    def __repr__(self) -> str:
        arms_str = " | ".join(f"{arm.pattern} => {{ ... }}" for arm in self.arms)
        return f"match {self.expr} {{ {arms_str} }}"


@dataclass
class Matches(ExpressionSyntax):
    span: SrcSpan
    value: Expr
    pattern: Pattern

    def __repr__(self) -> str:
        return f"({self.value} matches {self.pattern})"


class MatchArmOrigin(Enum):
    USER = "user"
    CONDITION = "condition"
    FOR_ITEM = "for_item"
    SYNTHETIC = "synthetic"


@dataclass
class MatchArm:
    span: SrcSpan
    pattern: Pattern
    guard: Expr | None
    body: Block
    origin: MatchArmOrigin = MatchArmOrigin.USER


@dataclass
class Break(ExpressionSyntax):
    span: SrcSpan
    expr: Expr | None = None

    def __repr__(self) -> str:
        expr_str = f" {self.expr}" if self.expr else ""
        return f"break{expr_str}"


@dataclass
class Continue(ExpressionSyntax):
    span: SrcSpan

    def __repr__(self) -> str:
        return "continue"


@dataclass
class Defer(ExpressionSyntax):
    span: SrcSpan
    action: Expr

    def __repr__(self) -> str:
        return f"defer {self.action};"


@dataclass
class Rollback(ExpressionSyntax):
    span: SrcSpan
    action: Expr

    def __repr__(self) -> str:
        return f"rollback {self.action};"


@dataclass
class Commit(ExpressionSyntax):
    span: SrcSpan

    def __repr__(self) -> str:
        return "commit;"


@dataclass
class Assert(ExpressionSyntax):
    span: SrcSpan
    condition: Expr
    message: Expr | None

    def __repr__(self) -> str:
        message_str = f": {self.message}" if self.message else ""
        return f"assert {self.condition}{message_str}"


@dataclass
class Delete(ExpressionSyntax):
    span: SrcSpan
    target: Expr

    def __repr__(self) -> str:
        return f"del {self.target}"


@dataclass
class WildcardPattern:
    span: SrcSpan

    def __repr__(self) -> str:
        return "_"


@dataclass
class LiteralPattern:
    span: SrcSpan
    literal: LexLiteral


@dataclass
class RangePattern:
    span: SrcSpan
    lower: IntLiteral | CharLiteral
    upper: IntLiteral | CharLiteral


@dataclass
class NamePattern:
    span: SrcSpan
    name: Identifier


@dataclass
class BindPattern:
    span: SrcSpan
    name: Identifier
    inner: Pattern


@dataclass
class OrPattern:
    span: SrcSpan
    alternatives: list[Pattern]


@dataclass
class FieldPattern:
    span: SrcSpan
    name: Identifier
    pattern: Pattern


@dataclass
class ConstructPattern:
    span: SrcSpan
    name: Identifier
    qualifier: ASTType | None
    positional: list[Pattern] | None
    named: list[FieldPattern] | None
    rest: bool = False


@dataclass
class TuplePattern:
    span: SrcSpan
    elements: list[Pattern]


@dataclass
class SequencePattern:
    span: SrcSpan
    prefix: list[Pattern]
    suffix: list[Pattern]
    rest: bool


@dataclass
class Binary(ExpressionSyntax):
    span: SrcSpan
    op: BinaryOperator
    left: Expr
    right: Expr

    def __repr__(self) -> str:
        if self.op == BinaryOperator.Index:
            return f"{self.left}[{self.right}]"
        else:
            return f"({self.left} {self.op} {self.right})"


@dataclass
class Unary(ExpressionSyntax):
    span: SrcSpan
    op: UnaryOperator
    operand: Expr

    def __repr__(self) -> str:
        return f"({self.op}{self.operand})"


@dataclass
class Arg:
    span: SrcSpan
    name: Identifier | None
    value: Expr

    def __repr__(self) -> str:
        if self.name:
            return f"{self.name.name}={self.value}"
        else:
            return str(self.value)


@dataclass
class Call(ExpressionSyntax):
    """
    Could be:

    1. free functions like `foo(1, 2)`
    2. constructors like `Point(x=1, y=2)`
    3. function pointers like `let f: fn(i32) -> i32 = ...; f(42)`
    4. basic types like `i32(42)`, `u32('a')`, etc.
    """

    span: SrcSpan
    callee: Expr
    args: list[Arg]

    def __repr__(self) -> str:
        args_str = ", ".join(str(arg) for arg in self.args)
        return f"{self.callee}({args_str})"


@dataclass
class Builtin(ExpressionSyntax):
    """One instruction in the reserved ``@`` namespace."""

    span: SrcSpan
    kind: BuiltinKind
    type_args: list[ASTType]
    args: list[Arg]

    def __repr__(self) -> str:
        types = f"<{', '.join(str(arg) for arg in self.type_args)}>" if self.type_args else ""
        args = f"({', '.join(str(arg) for arg in self.args)})" if self.args else ""
        return f"{self.kind.spelling}{types}{args}"


@dataclass
class MethodCall(ExpressionSyntax):
    span: SrcSpan
    receiver: Expr
    method_name: Identifier
    generics: list[ASTType]
    args: list[Arg]

    def __repr__(self) -> str:
        generics_str = f"<{', '.join(str(gen) for gen in self.generics)}>" if self.generics else ""
        args_str = ", ".join(str(arg) for arg in self.args)
        return f"{self.receiver}.{self.method_name.name}{generics_str}({args_str})"


@dataclass
class ArgumentType:
    """The type of an already checked call argument."""

    index: int


@dataclass
class CallableReturnType:
    """The resolved return type of the enclosing callable."""


TypeSource: TypeAlias = ASTType | ArgumentType | CallableReturnType


@dataclass
class TraitCall(ExpressionSyntax):
    """A trait-qualified static call with explicit or inferred type sources."""

    span: SrcSpan
    trait: Expr
    self_type: TypeSource
    trait_args: list[TypeSource | None]
    method_name: Identifier
    args: list[Arg]


@dataclass
class TryExpr(ExpressionSyntax):
    span: SrcSpan
    operand: Expr


@dataclass
class FieldAccess(ExpressionSyntax):
    span: SrcSpan
    receiver: Expr
    field_name: Identifier

    def __repr__(self) -> str:
        return f"{self.receiver}.{self.field_name.name}"


@dataclass
class DynValue(ExpressionSyntax):
    span: SrcSpan
    value: Expr

    def __repr__(self) -> str:
        return f"dyn {self.value}"


@dataclass
class DynBuffer(ExpressionSyntax):
    span: SrcSpan
    size: Expr
    element: Expr

    def __repr__(self) -> str:
        return f"dyn[{self.size}] {self.element}"


@dataclass
class TypeItem(ExpressionSyntax):
    """
    Represents stuff like `Option<T>`, `Foo<i32*, String>`, etc.
    """

    span: SrcSpan
    name: Identifier
    generics: list[ASTType | ConstExpr]

    def __repr__(self) -> str:
        generics_str = f"<{', '.join(repr(gen) for gen in self.generics)}>" if self.generics else ""
        return f"{self.name.name}{generics_str}"


@dataclass
class Tuple(ExpressionSyntax):
    span: SrcSpan
    elements: list[Expr]

    def __repr__(self) -> str:
        elements_str = ", ".join(str(elem) for elem in self.elements)
        return f"({elements_str})"


@dataclass
class Array(ExpressionSyntax):
    span: SrcSpan
    elements: list[Expr]

    def __repr__(self) -> str:
        elements_str = ", ".join(str(elem) for elem in self.elements)
        return f"[{elements_str}]"


@dataclass
class ArrayRepeat(ExpressionSyntax):
    span: SrcSpan
    element: Expr
    count: Expr

    def __repr__(self) -> str:
        return f"[{self.element}; {self.count}]"


@dataclass
class Literal(ExpressionSyntax):
    span: SrcSpan
    literal: LexLiteral

    def __repr__(self) -> str:
        return str(self.literal)


ProgramItem: TypeAlias = (
    Import
    | Alias
    | ConstDef
    | FuncDef
    | OpaqueTypeDef | ExternBlock
    | StructDef | EnumDef | TraitDef
    | Impl
)


TraitItem: TypeAlias = (
    TraitDerivation |
    MethodDecl | MethodDef | AssociatedDecl
)


@dataclass
class CaptureItem:
    """Closure capture entry: name = expr."""

    span: SrcSpan
    name: Identifier
    expr: Expr

    def __repr__(self) -> str:
        return f"{self.name.name} = {self.expr}"


@dataclass
class ClosureExpr(ExpressionSyntax):
    """Closure expression: |captures| (params) -> R { body }."""

    span: SrcSpan
    captures: list[CaptureItem]
    params: list[VarInfo | PatternParam]
    return_type: ASTType | None      # None means a void return.
    body: Block

    def __repr__(self) -> str:
        captures_str = ", ".join(repr(c) for c in self.captures)
        params_str = ", ".join(repr(p) for p in self.params)
        ret_str = f" -> {self.return_type}" if self.return_type is not None else ""
        return f"|{captures_str}| ({params_str}){ret_str} {{ ... }}"


class FormatAlignment(Enum):
    """Requested alignment of one formatted field; DEFAULT keeps the representation's own direction."""

    DEFAULT = auto()
    LEFT = auto()
    RIGHT = auto()


@dataclass
class FormatCountLiteral:
    """A decimal specification count written in the source."""

    value: int
    span: SrcSpan

    def __repr__(self) -> str:
        return str(self.value)


@dataclass
class FormatCountDynamic:
    """A count expression inside braces; the span includes both braces."""

    expr: Expr
    span: SrcSpan

    def __repr__(self) -> str:
        return f"{{{self.expr}}}"


FormatCount: TypeAlias = FormatCountLiteral | FormatCountDynamic


@dataclass
class FormatSpec:
    """Optional specification of one interpolation."""

    alignment: FormatAlignment
    zero_pad: bool
    width: FormatCount | None
    precision: FormatCount | None
    fixed: bool
    span: SrcSpan

    def __repr__(self) -> str:
        parts: list[str] = []
        if self.alignment is FormatAlignment.LEFT:
            parts.append("<")
        elif self.alignment is FormatAlignment.RIGHT:
            parts.append(">")
        if self.zero_pad:
            parts.append("0")
        if self.width is not None:
            parts.append(repr(self.width))
        if self.precision is not None:
            parts.append(".")
            parts.append(repr(self.precision))
        if self.fixed:
            parts.append("f")
        return "".join(parts)


@dataclass
class FormatLiteralPart:
    """Decoded literal text inside a formatted template."""

    span: SrcSpan
    text: str

    def __repr__(self) -> str:
        return repr(self.text)


@dataclass
class FormatValuePart:
    """Interpolation expression inside a formatted template."""

    span: SrcSpan
    expr: Expr
    spec: FormatSpec | None = None

    def __repr__(self) -> str:
        if self.spec is not None:
            return f"{{{self.expr}:{self.spec}}}"
        return f"{{{self.expr}}}"


FormatPart: TypeAlias = FormatLiteralPart | FormatValuePart


@dataclass
class FormatTemplate(ExpressionSyntax):
    """A source formatted string kept as ordered literal and interpolation parts."""

    span: SrcSpan
    parts: list[FormatPart]

    def __repr__(self) -> str:
        return "f{" + ", ".join(repr(part) for part in self.parts) + "}"


@dataclass
class Recovery(ExpressionSyntax):
    """Unfinished editor syntax owns only already parsed children, never a fake name."""

    span: SrcSpan
    children: list[Expr]
    bindings: list[Identifier] = field(default_factory=list[Identifier])


Expr: TypeAlias = (
    Binary | Unary | FieldAccess
    | Call | Builtin | MethodCall | TraitCall | TryExpr
    | DynValue | DynBuffer
    | TypeItem | Identifier | Literal
    | Tuple | Array | ArrayRepeat
    | Block
    | VarDecl | PatternLet
    | If | ComptimeIf | For | While | Loop | Match | Matches
    | Return | Break | Continue | Defer | Rollback | Commit | Assert
    | Delete
    | Semi
    | ClosureExpr | CompileConfig | FormatTemplate | Recovery
)

Pattern: TypeAlias = (
    WildcardPattern
    | LiteralPattern | RangePattern | NamePattern | BindPattern
    | OrPattern | ConstructPattern | TuplePattern | SequencePattern
)
