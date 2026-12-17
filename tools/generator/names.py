# SPDX-License-Identifier: Apache-2.0
"""Deterministic Ada spelling and namespace validation."""

import re

from .model import RegistryError

RESERVED = frozenset("""
abort abs abstract accept access aliased all and array at begin body case
constant declare delay delta digits do else elsif end entry exception exit
for function generic goto if in interface is limited loop mod new not null
of or others out overriding package parallel pragma private procedure protected
raise range record rem renames requeue return reverse select separate some
subtype synchronized tagged task terminate then type until use when while with xor
""".split())


def normalize(symbol):
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", symbol)
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", text)
    parts = re.findall(r"[A-Za-z0-9]+", text)
    if not parts:
        raise RegistryError(f"cannot normalize Ada name from {symbol!r}")
    name = "_".join(part if part.isupper() else part.capitalize() for part in parts)
    if name[0].isdigit():
        name = "C_" + name
    if name.lower() in RESERVED:
        name += "_C"
    return name


class Namespace:
    def __init__(self):
        self.owners = {}

    def claim(self, symbol, *, candidate=None, override=None):
        name = override if override is not None else normalize(candidate if candidate is not None else symbol)
        key = name.lower()
        if key in RESERVED or not re.fullmatch(r"[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)*", name):
            raise RegistryError(f"{symbol}: invalid Ada identifier {name!r}")
        if key in self.owners:
            raise RegistryError(f"Ada identifier collision: {name} ({self.owners[key]} and {symbol}); "
                                "add a reviewed naming override")
        self.owners[key] = symbol
        return name