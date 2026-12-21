# SPDX-License-Identifier: Apache-2.0
"""Target-independent inventory of registry declarations and availability."""

from dataclasses import dataclass


class RegistryError(ValueError):
    """An invalid input, ambiguous declaration or invalid generation policy."""


class Unsupported(ValueError):
    """A parsed construct for which there is no safe lowering rule."""


@dataclass(frozen=True)
class CType:
    spelling: str
    base: str | None = None
    pointers: int = 0
    const: bool = False
    array: str | None = None
    kind: str = "object"  # object, callback, or unclassified declarator
    unmarked_base: str | None = None  # callback return type spelled in text
    callback: "Callback | None" = None


@dataclass(frozen=True)
class Parameter:
    name: str
    type: CType


@dataclass(frozen=True)
class Callback:
    result: CType
    annotation: str | None
    parameters: tuple[Parameter, ...]


@dataclass(frozen=True)
class TypeDef:
    name: str
    kind: str
    source: str
    dependencies: tuple[str, ...] = ()
    target: str | None = None
    alignment: int | None = None
    fields: tuple[Parameter, ...] = ()
    constants: tuple[str, ...] = ()
    raw_members: tuple[str, ...] = ()
    # Zero-based member positions of raw_members within the complete member
    # list; marked fields keep their relative order in `fields`.
    raw_positions: tuple[int, ...] = ()


@dataclass(frozen=True)
class Constant:
    name: str
    group: str
    form: str  # value, bitpos, or alias
    expression: str


@dataclass(frozen=True)
class Command:
    name: str
    result: CType | None
    parameters: tuple[Parameter, ...]
    alias: str | None = None
    annotations: tuple[tuple[str, str], ...] = ()


@dataclass(frozen=True)
class Membership:
    kind: str  # feature or extension
    owner: str
    action: str  # require or remove
    conditions: tuple[tuple[str, str], ...] = ()


@dataclass(frozen=True)
class Registry:
    types: dict[str, TypeDef]
    constants: dict[str, Constant]
    commands: dict[str, Command]
    versions: dict[str, str]
    extensions: dict[str, dict[str, str]]
    memberships: dict[tuple[str, str], tuple[Membership, ...]]