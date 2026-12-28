"""Names for compiler-provided instructions in the reserved ``@`` namespace."""

from __future__ import annotations

from enum import Enum


class BuiltinKind(Enum):
    SizeOf = "sizeof"
    AlignOf = "alignof"
    Implements = "implements"
    Undef = "undef"
    Dangling = "dangling"
    BitCast = "bitcast"
    Alloc = "alloc"
    Realloc = "realloc"
    Panic = "panic"
    RuntimeFail = "runtime_fail"
    AssumeInit = "assume_init"
    MemCopy = "memcpy"
    SliceFromParts = "slice_from_parts"
    SliceRange = "slice_range"
    SliceGetPtr = "slice_get_ptr"
    SliceGetLen = "slice_get_len"
    StrFromParts = "str_from_parts"
    StrGetPtr = "str_get_ptr"
    StrGetLen = "str_get_len"
    ArgBytes = "arg_bytes"
    FfiAddr = "ffi_addr"
    FfiParts = "ffi_parts"
    FfiNull = "ffi_null"
    FfiPtrCast = "ffi_ptr_cast"
    Append = "append"
    Write = "write"
    Print = "print"
    Println = "println"
    Eprint = "eprint"
    Eprintln = "eprintln"

    @property
    def spelling(self) -> str:
        return f"@{self.value}"

    @property
    def is_print_entry(self) -> bool:
        return self in (BuiltinKind.Print, BuiltinKind.Println, BuiltinKind.Eprint, BuiltinKind.Eprintln)

    @classmethod
    def try_from_name(cls, name: str) -> BuiltinKind | None:
        return _BUILTIN_KIND_BY_NAME.get(name)


_BUILTIN_KIND_BY_NAME: dict[str, BuiltinKind] = {kind.value: kind for kind in BuiltinKind}
