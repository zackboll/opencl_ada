# SPDX-License-Identifier: Apache-2.0
"""Lower exact-width and native integers, opaque handles and thin pointers."""

from dataclasses import dataclass

from . import policy, target
from .c_types import validate_basetype, validate_header_reference
from .constants import evaluate
from .dependencies import order
from .model import RegistryError, Unsupported


@dataclass(frozen=True)
class Scalar:
    bits: int
    signed: bool
    alignment: int | None = None

    @property
    def ada_parent(self):
        return f"Interfaces.{'Integer' if self.signed else 'Unsigned'}_{self.bits}"


@dataclass(frozen=True)
class NativeInteger:
    ada_parent: str
    signed_pointer: bool = False


@dataclass(frozen=True)
class NativeFloat:
    ada_parent: str


@dataclass(frozen=True)
class VersionRecord:
    scalar: str
    name_size: int


def lower_version_record(registry, definition):
    name = definition.name
    scalar, bound = policy.VERSION_RECORDS[name]
    actual = tuple((f.name, f.type.base, f.type.array, f.type.pointers, f.type.const, f.type.kind)
                   for f in definition.fields)
    if actual != (("version", scalar, None, 0, False, "object"),
                  ("name", "char", bound, 0, False, "object")):
        raise Unsupported(f"{name}: unexpected version record members")
    character = registry.types["char"]
    validate_basetype(character)
    validate_header_reference(character, registry.types)
    representation, _ = resolve(registry, scalar)
    if representation not in (Scalar(32, False), Scalar(32, False, 4)):
        raise Unsupported(f"{name}: version member is not an unsigned 32-bit scalar")
    size, _, _ = evaluate(registry.constants[bound], registry.constants)
    if size != 64:
        raise Unsupported(f"{name}: name member extent is not the qualified 64 bytes")
    return VersionRecord(scalar, size)


@dataclass(frozen=True)
class SizeRecord:
    fields: tuple[str, ...]


def lower_size_record(registry, definition):
    """Lower a record only if every member is exactly an unqualified size_t."""
    name = definition.name
    expected = policy.SIZE_RECORDS[name]
    actual = tuple((f.name, f.type.base, f.type.array, f.type.pointers, f.type.const, f.type.kind)
                   for f in definition.fields)
    if definition.raw_members or actual != tuple((field, "size_t", None, 0, False, "object") for field in expected):
        raise Unsupported(f"{name}: unexpected native size_t record members")
    representation, _ = resolve(registry, "size_t")
    if representation != NativeInteger(target.NATIVE_INTEGERS["size_t"]):
        raise Unsupported(f"{name}: member is not the qualified native size_t")
    return SizeRecord(expected)


@dataclass(frozen=True)
class FieldRecord:
    """An exact reviewed record. Each member is (namespace key, Ada override
    or None, C type); the optional union member is a single handle field."""
    members: tuple[tuple[str, str | None, str], ...]


def lower_field_record(registry, definition):
    """Lower only the exact reviewed shape; every deviation is unsupported."""
    name = definition.name
    expected = policy.FIELD_RECORDS[name]
    actual = tuple((f.name, f.type.base, f.type.array, f.type.pointers, f.type.const, f.type.kind)
                   for f in definition.fields)
    if actual != tuple((field, c_type, None, 0, False, "object") for field, c_type in expected):
        raise Unsupported(f"{name}: unexpected record members")
    union = policy.RECORD_UNIONS.get(name)
    if union is None:
        if definition.raw_members:
            raise Unsupported(f"{name}: unexpected unnamed record member")
        tail = ()
    else:
        spelling, ada_name, alternative, _ = union
        # The union must be exactly the reviewed text, and the final member.
        if definition.raw_members != (spelling,) or definition.raw_positions != (len(expected),):
            raise Unsupported(f"{name}: unexpected union member or position")
        tail = ((f"union {name}", ada_name, alternative),)
    members = (*((field, None, c_type) for field, c_type in expected), *tail)
    for field, _, c_type in members:
        representation, chain = resolve(registry, c_type)
        if isinstance(representation, Scalar):
            if representation.bits not in (32, 64) or representation.alignment not in (
                    None, target.INTEGER_ALIGNMENT[representation.bits]):
                raise Unsupported(f"{name}.{field}: unqualified fixed-width member")
        elif isinstance(representation, NativeInteger):
            if representation.signed_pointer or chain[0] != "size_t":
                raise Unsupported(f"{name}.{field}: unqualified native member")
        elif not (getattr(representation, "kind", None) == "handle" and len(chain) == 1):
            raise Unsupported(f"{name}.{field}: no qualified record member mapping for {c_type}")
    if union is not None and getattr(resolve(registry, union[2])[0], "kind", None) != "handle":
        raise Unsupported(f"{name}: union alternatives are not one opaque handle type")
    return FieldRecord(members)


@dataclass(frozen=True)
class LoweredDeclarator:
    dependency: str | None
    access: bool = False
    const: bool = False
    native: str | None = None

    def render(self, types):
        if self.native is not None:
            name = self.native
        elif self.dependency is None:
            name = target.ADDRESS
        elif self.dependency not in types:
            raise RegistryError(f"{self.dependency}: command type is not in the Ada emission selection")
        else:
            name = types[self.dependency]
        return ("access constant " if self.access and self.const else "access " if self.access else "") + name


# These are exact-width stdint.h names, never native C long/unsigned long.
INTEGERS = {f"{prefix}int{bits}_t": Scalar(bits, not prefix)
            for bits in (8, 16, 32, 64) for prefix in ("", "u")}


def resolve(registry, name):
    """Return (representation, typedef chain), or explain why lowering is unsafe."""
    def parent(symbol):
        if symbol not in registry.types:
            raise RegistryError(f"unknown C type: {symbol}")
        definition = registry.types[symbol]
        return (definition.target,) if definition.kind == "typedef" else ()

    chain = order([name], parent)
    root = registry.types[chain[0]]
    if name in policy.FLOAT_TYPEDEFS:
        base, alignment, ada = policy.FLOAT_TYPEDEFS[name]
        if (tuple(chain) != (base, name)
                or root.kind != "basetype" or registry.types[name].alignment != alignment):
            raise Unsupported(f"{name}: unexpected floating-point typedef")
        validate_basetype(root)
        validate_header_reference(root, registry.types)
        return NativeFloat(ada), chain
    if root.kind == "handle" and len(chain) == 1:
        return root, chain
    if name in policy.VERSION_RECORDS:
        if root.kind != "struct" or len(chain) != 1:
            raise Unsupported(f"{name}: expected a C struct definition")
        return lower_version_record(registry, root), chain
    if name in policy.SIZE_RECORDS:
        if root.kind != "struct" or len(chain) != 1:
            raise Unsupported(f"{name}: expected a C struct definition")
        return lower_size_record(registry, root), chain
    if name in policy.FIELD_RECORDS:
        if root.kind != "struct" or len(chain) != 1:
            raise Unsupported(f"{name}: expected a C struct definition")
        return lower_field_record(registry, root), chain
    if root.kind != "basetype" or root.name not in INTEGERS.keys() | target.NATIVE_INTEGERS.keys() | {"intptr_t"}:
        raise Unsupported(f"{name}: no ABI mapping for {root.kind} {root.name}")
    # Keep the lowering precondition explicit for callers supplying an IR
    # directly. Never infer a fixed width from a name with a declaration body.
    validate_basetype(root)
    validate_header_reference(root, registry.types)
    if root.name in target.NATIVE_INTEGERS or root.name == "intptr_t":
        if any(registry.types[alias].alignment is not None for alias in chain[1:]):
            raise Unsupported(f"{name}: explicit native integer alignment is not qualified")
        if root.name == "intptr_t":
            return NativeInteger(target.SIGNED_POINTER_INTEGER, signed_pointer=True), chain
        return NativeInteger(target.NATIVE_INTEGERS[root.name]), chain
    scalar = INTEGERS[root.name]
    alignment = None
    for alias in chain[1:]:
        requested = registry.types[alias].alignment
        if requested is not None:
            if requested != target.INTEGER_ALIGNMENT[scalar.bits]:
                raise Unsupported(f"{alias}: non-natural alignment {requested}")
            alignment = requested
    return Scalar(scalar.bits, scalar.signed, alignment), chain


def lower_declarator(registry, decl, *, result=False, source_pointer=None, binary_pointer=None,
                     address_result=False):
    """Lower one declarator. address_result admits exactly an unqualified
    `void *` result (rendered as System.Address); any other pointer result,
    including `const void *` or a typed pointer, stays unsupported."""
    if decl is None:
        raise RegistryError("missing command return type")
    if decl.kind != "object":
        raise Unsupported(f"{decl.kind} declarator: {decl.spelling}")
    if decl.array is not None:
        raise Unsupported("array declarator")
    if source_pointer is not None and (decl.base, decl.pointers, decl.const) != ("char", 2, True):
        raise Unsupported("source pointer array requires const char **")
    if binary_pointer is not None and (decl.base, decl.pointers, decl.const) != ("unsigned char", 2, True):
        raise Unsupported("binary pointer array requires const unsigned char **")
    if decl.pointers > 1 and source_pointer is None and binary_pointer is None:
        raise Unsupported("pointer-to-pointer declarator")
    if result and decl.pointers and not (
            address_result and (decl.base, decl.pointers, decl.const) == ("void", 1, False)):
        raise Unsupported("pointer result")
    if decl.const and not decl.pointers:
        raise Unsupported("const-qualified declarator")
    if binary_pointer is not None:
        external = registry.types.get(decl.base)
        if external is None or external.kind != "basetype":
            raise RegistryError(f"{decl.base}: expected an external C base type")
        validate_basetype(external)
        validate_header_reference(external, registry.types)
        return LoweredDeclarator(None, access=True, native=binary_pointer)
    if decl.base in {"void", "char"}:
        external = registry.types.get(decl.base)
        if external is None or external.kind != "basetype":
            raise RegistryError(f"{decl.base}: expected an external C base type")
        validate_basetype(external)
        validate_header_reference(external, registry.types)
        if decl.base == "char":
            if source_pointer is not None:
                return LoweredDeclarator(None, access=True, native=source_pointer)
            if decl.pointers == 1 and decl.const:
                return LoweredDeclarator(None, access=True, const=True, native="Interfaces.C.char")
            raise Unsupported("unqualified C char declarator")
        if decl.pointers == 1:
            return LoweredDeclarator(None, const=decl.const)  # Both render as thin addresses.
        raise Unsupported("bare void declarator; procedure lowering not implemented")
    representation, _ = resolve(registry, decl.base)
    if isinstance(representation, NativeFloat):
        raise Unsupported("floating-point command declarator")
    if isinstance(representation, (VersionRecord, SizeRecord)):
        raise Unsupported("record command declarator")
    if isinstance(representation, FieldRecord) and (result or decl.pointers != 1):
        # Only a thin pointer to a reviewed record; never a by-value record.
        raise Unsupported("record command declarator")
    return LoweredDeclarator(decl.base, access=decl.pointers == 1, const=decl.const)