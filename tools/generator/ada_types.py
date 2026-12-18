# SPDX-License-Identifier: Apache-2.0
"""Lower exact-width and native integers, opaque handles and writable pointers."""

from dataclasses import dataclass

from . import target
from .c_types import validate_basetype, validate_header_reference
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


@dataclass(frozen=True)
class LoweredDeclarator:
    dependency: str | None
    access: bool = False

    def render(self, types):
        if self.dependency is None:
            return target.ADDRESS
        if self.dependency not in types:
            raise RegistryError(f"{self.dependency}: command type is not in the Ada emission selection")
        return ("access " if self.access else "") + types[self.dependency]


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
    if root.kind == "handle" and len(chain) == 1:
        return root, chain
    if root.kind != "basetype" or root.name not in INTEGERS.keys() | target.NATIVE_INTEGERS.keys():
        raise Unsupported(f"{name}: no ABI mapping for {root.kind} {root.name}")
    # Keep the lowering precondition explicit for callers supplying an IR
    # directly. Never infer a fixed width from a name with a declaration body.
    validate_basetype(root)
    validate_header_reference(root, registry.types)
    if root.name in target.NATIVE_INTEGERS:
        if any(registry.types[alias].alignment is not None for alias in chain[1:]):
            raise Unsupported(f"{name}: explicit native integer alignment is not qualified")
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


def lower_declarator(registry, decl, *, result=False):
    if decl is None:
        raise RegistryError("missing command return type")
    if decl.kind != "object":
        raise Unsupported(f"{decl.kind} declarator: {decl.spelling}")
    if decl.array is not None:
        raise Unsupported("array declarator")
    if decl.pointers > 1:
        raise Unsupported("pointer-to-pointer declarator")
    if result and decl.pointers:
        raise Unsupported("pointer result")
    if decl.const:
        raise Unsupported("const-qualified declarator")
    if decl.base == "void":
        void = registry.types.get("void")
        if void is None or void.kind != "basetype":
            raise RegistryError("void: expected an external C base type")
        validate_basetype(void)
        validate_header_reference(void, registry.types)
        if decl.pointers == 1:
            return LoweredDeclarator(None)
        raise Unsupported("bare void declarator; procedure lowering not implemented")
    resolve(registry, decl.base)
    return LoweredDeclarator(decl.base, access=decl.pointers == 1)