# SPDX-License-Identifier: Apache-2.0
"""Validate and render ordered Ada imports from the intermediate representation."""

import re

from .ada_types import check_declarator
from .model import RegistryError, Unsupported
from .names import Namespace


def dependencies(registry, command):
    if command.alias:
        raise Unsupported(f"command alias to {command.alias}; exported-symbol policy not implemented")
    for kind, macro in command.annotations:
        if not re.fullmatch(rf"CL_API_{kind.upper()}__VERSION_[1-3]_[0-2](?:_DEPRECATED)?", macro):
            raise Unsupported(f"unqualified C ABI annotation {macro}")
    check_declarator(registry, command.result, result=True)
    for param in command.parameters:
        check_declarator(registry, param.type)
    return (command.result.base, *(p.type.base for p in command.parameters))


def emit(registry, command, name, types, overrides):
    dependencies(registry, command)
    formals = Namespace()
    for c_name, ada_name in types.items():
        # An earlier formal must not hide a later subtype mark.
        formals.claim(f"type {c_name}", override=ada_name)
    params = []
    for param in command.parameters:
        formal = formals.claim(param.name, override=overrides.get((command.name, param.name)))
        params.append((formal, ("access " if param.type.pointers else "") + type_name(param.type.base, types)))
    unused = sorted(p for (cmd, p) in overrides if cmd == command.name and
                    p not in {arg.name for arg in command.parameters})
    if unused:
        raise RegistryError(f"{command.name}: stale parameter naming overrides: {', '.join(unused)}")
    result = type_name(command.result.base, types)
    lines = [f"   function {name}"]
    if params:
        width = max(len(formal) for formal, _ in params)
        for index, (formal, ada_type) in enumerate(params):
            leading = "     (" if index == 0 else "      "
            trailer = f") return {result}" if index == len(params) - 1 else ";"
            lines.append(f"{leading}{formal:<{width}} : {ada_type}{trailer}")
    else:
        lines[-1] += f" return {result}"
    lines.append(f'     with Import, Convention => C, External_Name => "{command.name}";')
    return lines


def type_name(name, types):
    if name not in types:
        raise RegistryError(f"{name}: command type is not in the Ada emission selection")
    return types[name]