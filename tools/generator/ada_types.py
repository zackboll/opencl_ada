# SPDX-License-Identifier: Apache-2.0
"""Lower fixed-width integer typedefs, opaque handles and simple pointers."""

from dataclasses import dataclass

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
    if root.kind != "basetype" or root.name not in INTEGERS:
        raise Unsupported(f"{name}: no ABI mapping for {root.kind} {root.name}")
    # Keep the lowering precondition explicit for callers supplying an IR
    # directly. Never infer a fixed width from a name with a declaration body.
    validate_basetype(root)
    validate_header_reference(root, registry.types)
    scalar = INTEGERS[root.name]
    alignment = None
    for alias in chain[1:]:
        requested = registry.types[alias].alignment
        if requested is not None:
            if requested != scalar.bits // 8:
                raise Unsupported(f"{alias}: non-natural alignment {requested}")
            alignment = requested
    return Scalar(scalar.bits, scalar.signed, alignment), chain


def check_declarator(registry, decl, *, result=False):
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
    return resolve(registry, decl.base)