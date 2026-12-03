"""
Yian type → LLVM IR type mapping.
"""

from __future__ import annotations
from collections.abc import Sequence
from typing import cast

from llvmlite import ir
from llvmlite.binding import create_target_data  # type: ignore

from yianc.analysis.ty import ty as Type
from yianc.analysis.ty.context import TypeCtx
from yianc.codegen.llvm.base.value import LLType


class LLTypeCtx:
    """Maps Yian ``TypeCtx`` type IDs to ``ir.Type`` objects."""

    def __init__(self, type_ctx: TypeCtx, module: ir.Module, unit_names: dict[int, str], raw_pointers: bool = False) -> None:
        self.__type_ctx = type_ctx
        self.__module = module
        self.__unit_names = unit_names
        # Raw-pointer mode uses bare 8 B pointers without fat-pointer metadata.
        self.__raw_pointers = raw_pointers

        self.__storage: dict[int, ir.Type] = {}
        self.__void = ir.VoidType()
        self.__empty_struct: ir.LiteralStructType = ir.LiteralStructType([])  # type: ignore
        self.__i1: ir.IntType = ir.IntType(1)  # type: ignore
        self.__i8: ir.IntType = ir.IntType(8)  # type: ignore
        self.__i32: ir.IntType = ir.IntType(32)  # type: ignore
        self.__i64: ir.IntType = ir.IntType(64)  # type: ignore
        # Opaque pointers carry no pointee type (LLVM's sole representation since LLVM 15).
        # GEP/load sites supply explicit types (see emitters/memory.py and function/core.py), so pointer construction
        # does not materialize the pointee: pointer layout is independent of it, and self-referential struct/enum
        # bodies need not be completed when constructing pointers.
        self.__ptr: ir.PointerType = ir.PointerType()  # type: ignore
        # str and slice share the 24 B layout {data,word,size};
        # raw-pointer mode uses {data,size}, 16 B.
        if self.__raw_pointers:
            self.__str_ll_type: ir.LiteralStructType = ir.LiteralStructType([self.__ptr, self.__i64])  # type: ignore
        else:
            self.__str_ll_type = ir.LiteralStructType([self.__ptr, self.__i64, self.__i64])  # type: ignore
        # Four-field fat pointer {data,word,index:u32,size:u32} = 8+8+4+4 = 24 B;
        # word encodes lock and key (see lockmech); index/size count elements in 32 bits.
        self.__fat_pointer: ir.LiteralStructType = ir.LiteralStructType([self.__ptr, self.__i64, self.__i32, self.__i32])  # type: ignore
        # Two-field reference {data,word}, 16 B.
        self.__ref_pointer: ir.LiteralStructType = ir.LiteralStructType([self.__ptr, self.__i64])  # type: ignore
        self.__trait_object: ir.LiteralStructType = (
            ir.LiteralStructType([self.__ptr, self.__ptr]) if self.__raw_pointers
            else ir.LiteralStructType([self.__ptr, self.__i64, self.__ptr])  # type: ignore[arg-type]
        )  # type: ignore
        self.__target_data = create_target_data(self.__module.data_layout)
        self.__layout_cache: dict[int, tuple[int, int]] = {}  # type_id → (size, align)

    # ------------------------------------------------------------------
    # public
    # ------------------------------------------------------------------

    @property
    def ptr_type(self) -> ir.PointerType:
        """Opaque pointer type: the LLVM representation of data pointers (dyn/T*/T&/slice data).

        GEP's element type and load's value type are explicit at use sites; the pointer carries no pointee.
        """
        return self.__ptr

    def get_ll_type(self, type_id: int) -> LLType:
        return LLType(type_id, self.__get_raw_type(type_id))

    def get_ll_func_type(self, type_id: int) -> ir.FunctionType:
        """Build the LLVM function *signature* for a function-item or method type.

        Bypasses ZST erasure: a function-item *value* is zero-sized (erased to
        ``{}`` in value position), but the function itself must still be
        declared/called with its real signature. Methods are not ZST, but share
        this path so every declared callable is built consistently.
        """
        ty_def = self.__type_ctx[type_id]
        match ty_def:
            case Type.FunctionType():
                sig = self.__handle_function(ty_def)
            case Type.MethodType():
                sig = self.__handle_method(ty_def)
            case _:
                raise ValueError(f"not a callable type: {type(ty_def).__name__}")
        assert isinstance(sig, ir.FunctionType)
        return sig

    def get_trait_object_method_type(self, method_type_id: int, object_type_id: int) -> ir.FunctionType:
        """Build the uniform dynamic-call signature for one object-safe method."""
        method_ty = self.__type_ctx[method_type_id]
        assert isinstance(method_ty, Type.MethodType)
        parameters = [object_type_id]
        parameters.extend(
            parameter.type_id
            for parameter in self.__type_ctx.get_params(method_type_id)
            if not self.is_zst(parameter.type_id)
        )
        return self.__build_function_type(
            self.__type_ctx.get_return_type(method_type_id),
            parameters,
        )

    def get_type_size(self, type_id: int) -> int:
        size, _ = self.__stable_layout(type_id)
        return size

    def get_type_alignment(self, type_id: int) -> int:
        _, alignment = self.__stable_layout(type_id)
        return alignment

    def is_niche_enum(self, type_id: int) -> bool:
        variants = self.__type_ctx.get_enum_variants(type_id)
        if len(variants) != 2:
            return False

        has_unit = False
        payload_type_id: int | None = None
        for variant in variants:
            if variant.payload_type is None:
                has_unit = True
            else:
                if payload_type_id is not None:
                    return False
                payload_type_id = variant.payload_type
        if not has_unit or payload_type_id is None:
            return False

        effective = self.__niche_payload_field_type(payload_type_id)
        if effective is None or self.__type_ctx.is_zst(effective):
            return False
        effective_type = self.__type_ctx[effective]
        if isinstance(effective_type, Type.SliceType):
            return not self.__type_ctx.is_zst(effective_type.element_type)
        return isinstance(
            effective_type,
            (Type.PointerType, Type.RefType, Type.FunctionPointerType, Type.StrType),
        )

    def __niche_payload_field_type(self, payload_type_id: int) -> int | None:
        payload_type = self.__type_ctx[payload_type_id]
        if not isinstance(payload_type, Type.StructType):
            return None
        fields = self.__type_ctx.get_struct_fields(payload_type_id)
        if len(fields) != 1:
            return None
        return fields[0].type_id

    def __niche_payload_type_id(self, type_id: int) -> int:
        for variant in self.__type_ctx.get_enum_variants(type_id):
            if variant.payload_type is not None:
                effective = self.__niche_payload_field_type(variant.payload_type)
                assert effective is not None
                return effective
        raise AssertionError(f"niche enum {type_id} has no payload variant")

    def is_zst(self, type_id: int) -> bool:
        """Return whether a type is a Zero-Sized Type (carries no runtime info).

        Delegates to the type layer's authoritative predicate so codegen and
        analysis agree. Consistent with ``get_type_size(...) == 0``.
        """
        return self.__type_ctx.is_zst(type_id)

    # ------------------------------------------------------------------
    # type handlers
    # ------------------------------------------------------------------

    def __mangle_type(self, type_id: int) -> str:
        """Build a unique LLVM type name from the type definition's unit and name."""
        type_def = self.__type_ctx[type_id]
        assert isinstance(type_def, (Type.StructType, Type.EnumType))
        unit_name = self.__unit_names.get(type_def.unit_id, "unknown")
        return f"{unit_name}.{type_def.custom_def.name}.{type_id}"

    def __get_raw_type(self, type_id: int) -> ir.Type:
        if type_id in self.__storage:
            return self.__storage[type_id]

        ty_def = self.__type_ctx[type_id]

        # Zero-sized types are erased to an empty struct `{}` — a legal,
        # zero-byte, verifier-safe stand-in usable as a value, field, array
        # element, or pointee (unlike `void`, which is only legal as a
        # function return type; that case is handled in __build_function_type).
        if self.__type_ctx.is_zst(type_id):
            self.__storage[type_id] = self.__empty_struct
            return self.__empty_struct

        match ty_def:
            case Type.VoidType():    result = self.__void
            case Type.NeverType():   result = self.__void
            case Type.BoolType():    result = self.__i1
            case Type.CharType():    result = self.__i32
            case Type.StrType():     result = self.__str_ll_type
            case Type.IntType():     result = self.__handle_int(ty_def)
            case Type.FloatType():   result = self.__handle_float(ty_def)
            case Type.PointerType(): result = self.__handle_pointer(ty_def)
            case Type.CPtrType():   result = self.__ptr
            case Type.RefType():     result = self.__handle_ref(ty_def)
            case Type.TraitObjectType(): result = self.__trait_object
            case Type.SliceType():   result = self.__handle_slice(ty_def)
            case Type.ArrayType():   result = self.__handle_array(ty_def)
            case Type.TupleType():   result = self.__handle_tuple(ty_def)
            case Type.StructType():  result = self.__handle_struct(type_id, ty_def)
            case Type.EnumType():    result = self.__handle_enum(type_id, ty_def)
            case Type.MethodType():  result = self.__handle_method(ty_def)
            case Type.FunctionType(): result = self.__handle_function(ty_def)
            case Type.FunctionPointerType(): result = self.__handle_function_pointer(ty_def)
            case _:
                raise ValueError(f"Type {type(ty_def).__name__} cannot be converted to LLVM IR type")

        self.__storage[type_id] = result
        return result

    def __handle_int(self, type_def: Type.IntType) -> ir.Type:
        return ir.IntType(type_def.size * 8)  # type: ignore

    def __handle_float(self, type_def: Type.FloatType) -> ir.Type:
        match type_def.size:
            case 2: return ir.HalfType()
            case 4: return ir.FloatType()
            case 8: return ir.DoubleType()
            case _: raise ValueError(f"Invalid float size: {type_def.size}")

    def __handle_pointer(self, type_def: Type.PointerType) -> ir.Type:
        # 4-field fat pointer {data, word, index, size} = 24B
        # word packs lock and key; index/size are 32-bit element counts (see lockmech).
        # Pointer-to-ZST never reaches here: is_zst erasure (above) runs first.
        # Raw-pointer mode uses bare 8 B opaque pointers; GEP's source_etype and load's typ
        # are supplied explicitly at use sites.
        if self.__raw_pointers:
            return self.__ptr
        return self.__fat_pointer

    def __handle_ref(self, type_def: Type.RefType) -> ir.Type:
        # Two-field reference <data,word>, 16 B, without index/size.
        # References to ZSTs are erased upstream; raw-pointer mode uses opaque pointers.
        if self.__raw_pointers:
            return self.__ptr
        return self.__ref_pointer

    def __handle_slice(self, type_def: Type.SliceType) -> ir.Type:
        # Three-field slice {data:T*,word:u64,size:u64}, 24 B, without index.
        # Raw-pointer mode uses two fields {T*,u64}.
        data_type = self.__ptr
        if self.__raw_pointers:
            return ir.LiteralStructType([data_type, self.__i64])
        return ir.LiteralStructType([data_type, self.__i64, self.__i64])

    def __handle_array(self, type_def: Type.ArrayType) -> ir.Type:
        length_ty = self.__type_ctx[type_def.length]
        assert isinstance(length_ty, Type.LiteralValueType)
        return ir.ArrayType(self.__get_raw_type(type_def.element_type), length_ty.value)

    def __handle_tuple(self, type_def: Type.TupleType) -> ir.Type:
        return ir.LiteralStructType([self.__get_raw_type(element_type) for element_type in type_def.element_types])

    def __handle_struct(self, type_id: int, _type_def: Type.StructType) -> ir.Type:
        identified = cast(ir.Type, self.__module.context.get_identified_type(self.__mangle_type(type_id)))  # type: ignore
        self.__storage[type_id] = identified
        # Distinct type ids can name the same already-materialized struct;
        # set_body must run only once for an identified type.
        if not identified.is_opaque:
            return identified
        self.__fill_struct_body(type_id, identified)
        return identified  # type: ignore

    def __fill_struct_body(self, type_id: int, identified: ir.Type) -> None:
        identified.set_body(*[self.__get_raw_type(f.type_id) for f in self.__type_ctx.get_struct_fields(type_id)])  # type: ignore

    def __handle_enum(self, type_id: int, _type_def: Type.EnumType) -> ir.Type:
        if self.is_niche_enum(type_id):
            result = self.__get_raw_type(self.__niche_payload_type_id(type_id))
            self.__storage[type_id] = result
            return result
        identified = cast(ir.Type, self.__module.context.get_identified_type(self.__mangle_type(type_id)))  # type: ignore
        self.__storage[type_id] = identified
        if not identified.is_opaque:
            return identified
        self.__fill_enum_body(type_id, identified)
        return identified  # type: ignore

    def __fill_enum_body(self, type_id: int, identified: ir.Type) -> None:
        max_size, max_align = 0, 1
        for variant in self.__type_ctx.get_enum_variants(type_id):
            if variant.payload_type is None:
                continue
            variant_size, variant_align = self.__stable_layout(variant.payload_type)
            max_size, max_align = max(max_size, variant_size), max(max_align, variant_align)
        pad = (max_size + max_align - 1) // max_align * max_align if max_size > 0 else 0
        # Use i32 payload slots: SROA/instcombine can split [N x i8] into byte copies
        # (~150 instructions for a 72 B payload, including a json Vec::push), while i32 slots use
        # 4-byte moves. Total slot size 4*ceil(pad/4) equals align_up(pad,4), preserving enum
        # size/alignment (see __stable_layout's EnumType branch); payload reads/writes bitcast first
        # to the actual payload type, so the slot element type does not affect semantics.
        slots = (pad + 3) // 4
        identified.set_body(self.__i32, ir.ArrayType(self.__i32, slots))  # type: ignore

    def __build_function_type(self, ret_type_id: int, param_type_ids: Sequence[int], receiver_type_id: int | None = None) -> ir.FunctionType:
        # A zero-sized return type lowers to `void` (nothing is returned);
        # `void` is the only LLVM type legal in return position for a ZST.
        ret = self.__void if self.is_zst(ret_type_id) else self.__get_raw_type(ret_type_id)
        # Zero-sized parameters carry no data and are dropped from the signature.
        # In fat mode, pointer params/returns lower to the 4-field aggregate.
        # pointer-to-ZST params stay ZST and remain dropped.
        params = [self.__get_raw_type(param_type) for param_type in param_type_ids if not self.is_zst(param_type)]
        if receiver_type_id is not None and not self.is_zst(receiver_type_id):
            # Pass receivers by T& reference to the value type; receiver_type_id is that value type.
            # In fat mode, alloc_ref yields the 16B {data, word} representation.
            # Raw mode uses a bare pointer. Fat T* to T& conversion drops index/size.
            ref_type_id = self.__type_ctx.alloc_ref(receiver_type_id)
            if not self.is_zst(ref_type_id):
                params.insert(0, self.__get_raw_type(ref_type_id))
        return ir.FunctionType(ret, params)

    def __handle_function(self, type_def: Type.FunctionType) -> ir.Type:
        return self.__build_function_type(
            type_def.return_type(self.__type_ctx),
            [param_type.type_id for param_type in type_def.parameters(self.__type_ctx)],
        )

    def __handle_method(self, type_def: Type.MethodType) -> ir.Type:
        receiver = None if type_def.is_static else type_def.receiver_type(self.__type_ctx)
        return self.__build_function_type(
            type_def.return_type(self.__type_ctx),
            [param_type.type_id for param_type in type_def.parameters(self.__type_ctx)],
            receiver,
        )

    def __handle_function_pointer(self, type_def: Type.FunctionPointerType) -> ir.Type:
        # Function pointers remain typed: llvmlite CallInstr/Value.function_type reads the signature from
        # callee.pointee. Indirect calls need a signature-bearing pointer (LLVM opaque pointers require an explicit
        # signature at the call site, but llvmlite only supports deriving it from the pointee).
        return self.__build_function_type(type_def.return_type, type_def.parameter_types).as_pointer()

    # ------------------------------------------------------------------
    # stable layout
    # ------------------------------------------------------------------

    @staticmethod
    def __align_up(value: int, align: int) -> int:
        return (value + align - 1) // align * align if align > 1 else value

    def __stable_layout(self, type_id: int) -> tuple[int, int]:
        cached = self.__layout_cache.get(type_id)
        if cached is not None:
            return cached
        type_def = self.__type_ctx[type_id]

        # Pointer-to-ZST and other ZST types have zero size and alignment 1.
        if self.__type_ctx.is_zst(type_id):
            result = (0, 1)
            self.__layout_cache[type_id] = result
            return result

        if isinstance(type_def, (Type.VoidType, Type.NeverType)):
            result = (0, 1)
        elif isinstance(type_def, Type.BoolType):
            result = (1, 1)
        elif isinstance(type_def, Type.CharType):
            result = (4, 4)
        elif isinstance(type_def, Type.IntType):
            result = (type_def.size, type_def.size)
        elif isinstance(type_def, Type.FloatType):
            result = (type_def.size, type_def.size)
        elif isinstance(type_def, Type.PointerType):
            # fat pointer — {ptr, i64, i32, i32} = 24B, align 8.
            # Raw-pointer mode uses bare 8 B pointers with alignment 8.
            if self.__raw_pointers:
                result = (self.__ptr.get_abi_size(self.__target_data), self.__ptr.get_abi_alignment(self.__target_data))  # type: ignore
            else:
                result = (self.__fat_pointer.get_abi_size(self.__target_data), self.__fat_pointer.get_abi_alignment(self.__target_data))  # type: ignore
        elif isinstance(type_def, Type.RefType):
            # References use the same bare-pointer ABI in raw mode.  Keep the
            # two-field metadata representation only for checked/fat mode.
            if self.__raw_pointers:
                result = (self.__ptr.get_abi_size(self.__target_data), self.__ptr.get_abi_alignment(self.__target_data))  # type: ignore
            else:
                result = (self.__ref_pointer.get_abi_size(self.__target_data), self.__ref_pointer.get_abi_alignment(self.__target_data))  # type: ignore
        elif isinstance(type_def, Type.TraitObjectType):
            result = (self.__trait_object.get_abi_size(self.__target_data), self.__trait_object.get_abi_alignment(self.__target_data))  # type: ignore
        elif isinstance(type_def, Type.FunctionPointerType):
            # Risk 5: function pointers stay bare 8-byte pointers (no fat pointer).
            result = (self.__ptr.get_abi_size(self.__target_data), self.__ptr.get_abi_alignment(self.__target_data))  # type: ignore
        elif isinstance(type_def, Type.ArrayType):
            element_size, element_align = self.__stable_layout(type_def.element_type)
            length_ty = self.__type_ctx[type_def.length]
            assert isinstance(length_ty, Type.LiteralValueType)
            result = (element_size * length_ty.value, element_align)
        elif isinstance(type_def, Type.EnumType):
            if self.is_niche_enum(type_id):
                result = self.__stable_layout(self.__niche_payload_type_id(type_id))
            else:
                max_size, max_align = 0, 1
                for variant in type_def.get_variants(self.__type_ctx):
                    if variant.payload_type is None:
                        continue
                    variant_size, variant_align = self.__stable_layout(variant.payload_type)
                    max_size, max_align = max(max_size, variant_size), max(max_align, variant_align)
                payload_size = self.__align_up(max_size, max_align) if max_size > 0 else 0
                result = (self.__align_up(4 + payload_size, 4), 4)
        else:
            ll_type = self.__get_raw_type(type_id)
            result = (ll_type.get_abi_size(self.__target_data), ll_type.get_abi_alignment(self.__target_data))  # type: ignore

        self.__layout_cache[type_id] = result
        return result  # type: ignore
