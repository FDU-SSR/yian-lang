from __future__ import annotations

from dataclasses import dataclass, field

from yianc.analysis.error import AnalysisError
from yianc.analysis.symbol.symbol import AliasDefId, AliasSymbol, Symbol, SymbolAttribute, SymbolKind
from yianc.analysis.ty.intrinsics import IntrinsicIds
from yianc.error import CompilerError
from yianc.frontend.lex.position import SrcSpan


@dataclass
class Scope:
    symbols: dict[str, int]  # name -> symbol_id
    parent: Scope | None
    shared: bool = False  # symbols dict may be shared with another context
    unavailable: dict[str, SrcSpan] = field(default_factory=dict[str, SrcSpan])

    def clone(self) -> Scope:
        """Clones the scope, creating a new instance with the same symbols and parent."""
        return Scope(symbols=self.symbols.copy(), parent=self.parent.clone() if self.parent else None, unavailable=self.unavailable.copy())

    def clone_shared(self) -> Scope:
        """Clone the scope chain while sharing each symbols dictionary."""
        self.shared = True
        parent = self.parent.clone_shared() if self.parent else None
        return Scope(symbols=self.symbols, parent=parent, shared=True, unavailable=self.unavailable.copy())


class SymbolCtx:
    def __init__(self):
        self.allows_ffi = False
        self.denied: dict[int, AnalysisError] = {}
        self.__all_symbols: dict[int, Symbol | AliasSymbol] = {}
        self.__next_id_holder: list[int] = [0]
        self.__current_scope = Scope(symbols={}, parent=None)

        self.__exportable_symbols: dict[str, int] = {}  # name -> symbol_id

        # Clones share these dictionaries until the first write.
        self.__all_shared = False
        self.__exportable_shared = False

        # add built-in types
        self.add_symbol(name="bool", type_id=IntrinsicIds.bool_id, kind=SymbolKind.Type)
        self.add_symbol(name="char", type_id=IntrinsicIds.char_id, kind=SymbolKind.Type)
        self.add_symbol(name="str", type_id=IntrinsicIds.str_id, kind=SymbolKind.Type)

        self.add_symbol(name="i8", type_id=IntrinsicIds.i8_id, kind=SymbolKind.Type)
        self.add_symbol(name="i16", type_id=IntrinsicIds.i16_id, kind=SymbolKind.Type)
        self.add_symbol(name="i32", type_id=IntrinsicIds.i32_id, kind=SymbolKind.Type)
        self.add_symbol(name="i64", type_id=IntrinsicIds.i64_id, kind=SymbolKind.Type)

        self.add_symbol(name="u8", type_id=IntrinsicIds.u8_id, kind=SymbolKind.Type)
        self.add_symbol(name="u16", type_id=IntrinsicIds.u16_id, kind=SymbolKind.Type)
        self.add_symbol(name="u32", type_id=IntrinsicIds.u32_id, kind=SymbolKind.Type)
        self.add_symbol(name="u64", type_id=IntrinsicIds.u64_id, kind=SymbolKind.Type)

        self.add_symbol(name="f16", type_id=IntrinsicIds.f16_id, kind=SymbolKind.Type)
        self.add_symbol(name="f32", type_id=IntrinsicIds.f32_id, kind=SymbolKind.Type)
        self.add_symbol(name="f64", type_id=IntrinsicIds.f64_id, kind=SymbolKind.Type)

        self.add_symbol(name="int", type_id=IntrinsicIds.i32_id, kind=SymbolKind.Type)
        self.add_symbol(name="uint", type_id=IntrinsicIds.u32_id, kind=SymbolKind.Type)
        self.add_symbol(name="float", type_id=IntrinsicIds.f64_id, kind=SymbolKind.Type)

    def __next_symbol_id(self) -> int:
        symbol_id = self.__next_id_holder[0]
        self.__next_id_holder[0] += 1
        return symbol_id

    def __ensure_all_owned(self) -> None:
        """Detach the shared symbol table before mutating it."""
        if self.__all_shared:
            self.__all_symbols = self.__all_symbols.copy()
            self.__all_shared = False

    def __ensure_exportable_owned(self) -> None:
        """Detach the shared export table before mutating it."""
        if self.__exportable_shared:
            self.__exportable_symbols = self.__exportable_symbols.copy()
            self.__exportable_shared = False

    def __ensure_scope_owned(self) -> None:
        """Detach the current scope's symbol dictionary before mutating it."""
        if self.__current_scope.shared:
            self.__current_scope.symbols = self.__current_scope.symbols.copy()
            self.__current_scope.shared = False

    def checkpoint(self) -> Scope:
        return Scope(self.__current_scope.symbols.copy(), self.__current_scope.parent,
                     unavailable=self.__current_scope.unavailable.copy())

    def restore(self, checkpoint: Scope) -> None:
        self.__current_scope = checkpoint

    def block_unavailable(self, name: str, span: SrcSpan) -> None:
        """Keep a failed binding's shadowing without inventing a symbol or type."""
        self.__current_scope.unavailable[name] = span

    def visible_at(self, row: int, column: int) -> tuple[tuple[Symbol | AliasSymbol, ...], tuple[str, ...]]:
        items: list[Symbol | AliasSymbol] = []
        seen: set[str] = set()
        blocked: list[str] = []
        scope = self.__current_scope
        while scope is not None:
            for name, span in scope.unavailable.items():
                if (span.start.row, span.start.col) <= (row, column) and name not in seen:
                    seen.add(name)
                    blocked.append(name)
            for name, symbol_id in scope.symbols.items():
                symbol = self.__all_symbols[symbol_id]
                if scope.parent is not None and symbol.span is not None and (symbol.span.start.row, symbol.span.start.col) > (row, column):
                    continue
                if name not in seen:
                    seen.add(name)
                    items.append(symbol)
            scope = scope.parent
        return tuple(items), tuple(blocked)

    def enter_scope(self) -> None:
        """Enters a new scope."""
        self.__current_scope = Scope(symbols={}, parent=self.__current_scope)

    def exit_scope(self) -> None:
        """Exits the current scope."""
        if self.__current_scope.parent is None:
            raise CompilerError("Cannot exit global scope")
        self.__current_scope = self.__current_scope.parent

    def add_symbol(self, name: str, kind: SymbolKind, type_id: int,
                   attributes: set[SymbolAttribute] = set(),
                   span: SrcSpan | None = None,
                   const_origin: tuple[int, int] | None = None, *,
                   replace: bool = False) -> int | None:
        """
        Adds a new symbol to the current scope and returns its symbol ID.

        ``span`` is the declaration's name span, kept so editors can jump to it.
        Returns None if the symbol already exists in the current scope, unless
        ``replace`` selects a fresh declaration that shadows the old name; the
        replaced symbol keeps its ID and record for earlier references.
        """
        if not replace and name in self.__current_scope.symbols:
            return None  # Symbol already exists in the current scope

        self.__ensure_all_owned()
        self.__ensure_scope_owned()
        symbol_id = self.__next_symbol_id()
        self.__current_scope.symbols[name] = symbol_id
        # A successful declaration makes the name visible again after recovery blocked it.
        self.__current_scope.unavailable.pop(name, None)
        symbol = Symbol(
            symbol_id=symbol_id,
            name=name,
            kind=kind,
            type_id=type_id,
            attributes=attributes,
            span=span,
            const_origin=const_origin,
        )
        self.__all_symbols[symbol_id] = symbol

        # Visibility by package is checked by GlobalResolver after lookup.
        if (SymbolAttribute.Public in attributes or SymbolAttribute.FfiPublic in attributes or
                SymbolAttribute.Package in attributes) and self.__current_scope.parent is None:
            self.__ensure_exportable_owned()
            self.__exportable_symbols[name] = symbol_id

        return symbol_id

    def add_symbol_with_id(self, symbol_id: int, name: str, kind: SymbolKind,
                            type_id: int, span: SrcSpan | None = None) -> bool:
        """Add a symbol with a specific symbol_id. Returns False if ID exists."""
        if symbol_id in self.__all_symbols:
            return False
        if name in self.__current_scope.symbols:
            return False
        self.__ensure_all_owned()
        self.__ensure_scope_owned()
        self.__current_scope.symbols[name] = symbol_id
        symbol = Symbol(
            symbol_id=symbol_id, name=name, kind=kind, type_id=type_id,
            attributes=set(), span=span,
        )
        self.__all_symbols[symbol_id] = symbol
        self.__next_id_holder[0] = max(self.__next_id_holder[0], symbol_id + 1)
        return True

    def add_alias(self, name: str, alias_id: AliasDefId,
                  attributes: set[SymbolAttribute], span: SrcSpan | None) -> int | None:
        if name in self.__current_scope.symbols:
            return None
        self.__ensure_all_owned()
        self.__ensure_scope_owned()
        symbol_id = self.__next_symbol_id()
        self.__current_scope.symbols[name] = symbol_id
        self.__all_symbols[symbol_id] = AliasSymbol(symbol_id, name, alias_id, attributes, span)
        if (SymbolAttribute.Public in attributes or SymbolAttribute.FfiPublic in attributes or
                SymbolAttribute.Package in attributes) and self.__current_scope.parent is None:
            self.__ensure_exportable_owned()
            self.__exportable_symbols[name] = symbol_id
        return symbol_id

    def get(self, symbol_id: int) -> Symbol | AliasSymbol:
        """Gets a symbol by its ID."""
        return self.__all_symbols[symbol_id]

    def get_typed(self, symbol_id: int) -> Symbol:
        symbol = self.get(symbol_id)
        if isinstance(symbol, AliasSymbol):
            raise CompilerError("a value or nominal declaration cannot be an alias symbol")
        return symbol

    def lookup_typed(self, name: str) -> Symbol | None:
        symbol = self.lookup(name)
        return symbol if isinstance(symbol, Symbol) else None

    def items(self):
        return self.__all_symbols.items()

    def lookup(self, name: str) -> Symbol | AliasSymbol | None:
        """Looks up a symbol by name in the current scope and its parents."""
        scope = self.__current_scope
        while scope is not None:
            if name in scope.unavailable:
                return None
            if name in scope.symbols:
                symbol_id = scope.symbols[name]
                if symbol_id in self.denied:
                    raise self.denied[symbol_id]
                return self.__all_symbols[symbol_id]
            scope = scope.parent
        return None  # Symbol not found

    def lookup_exportable(self, name: str) -> Symbol | AliasSymbol | None:
        """Looks up an exportable symbol by name."""
        symbol_id = self.__exportable_symbols.get(name)
        if symbol_id is not None:
            return self.__all_symbols[symbol_id]
        return None

    def lookup_global(self, name: str) -> Symbol | AliasSymbol | None:
        """Looks up a name in the unit's top-level scope only.

        Unlike :meth:`lookup_exportable`, this also finds symbols that were
        declared without ``pub``; import resolution uses it to tell "not found"
        apart from "not public".
        """
        scope = self.__current_scope
        while scope.parent is not None:
            scope = scope.parent
        symbol_id = scope.symbols.get(name)
        if symbol_id is None:
            return None
        return self.__all_symbols[symbol_id]

    def clone(self) -> SymbolCtx:
        """Clone the context using copy-on-write symbol dictionaries."""
        new_ctx = SymbolCtx()
        new_ctx.allows_ffi = self.allows_ffi
        new_ctx.denied = self.denied.copy()
        new_ctx.__all_symbols = self.__all_symbols
        new_ctx.__next_id_holder = self.__next_id_holder
        new_ctx.__current_scope = self.__current_scope.clone_shared()
        new_ctx.__exportable_symbols = self.__exportable_symbols
        new_ctx.__all_shared = True
        new_ctx.__exportable_shared = True
        self.__all_shared = True
        self.__exportable_shared = True
        return new_ctx
