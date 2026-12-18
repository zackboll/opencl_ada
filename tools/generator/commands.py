# SPDX-License-Identifier: Apache-2.0
"""Validate and render ordered Ada imports from the intermediate representation."""

import re

from . import target
from .ada_types import lower_declarator
from .model import RegistryError, Unsupported
from .names import Namespace


def lower(registry, command):
    if command.alias:
        raise Unsupported(f"command alias to {command.alias}; exported-symbol policy not implemented")
    for kind, macro in command.annotations:
        if not re.fullmatch(rf"CL_API_{kind.upper()}__VERSION_[1-3]_[0-2](?:_DEPRECATED)?", macro):
            raise Unsupported(f"unqualified C ABI annotation {macro}")
    return (lower_declarator(registry, command.result, result=True),
            tuple(lower_declarator(registry, param.type) for param in command.parameters))


def dependencies(registry, command):
    result, params = lower(registry, command)
    return tuple(decl.dependency for decl in (result, *params) if decl.dependency is not None)


def emit(registry, command, name, types, overrides):
    result, parameters = lower(registry, command)
    formals = Namespace()
    for c_name, ada_name in types.items():
        # An earlier formal must not hide a later subtype mark.
        formals.claim(f"type {c_name}", override=ada_name)
    formals.claim("address package", override=target.ADDRESS.split(".")[0])
    params = []
    for param, lowered in zip(command.parameters, parameters):
        formal = formals.claim(param.name, override=overrides.get((command.name, param.name)))
        params.append((formal, lowered.render(types)))
    unused = sorted(p for (cmd, p) in overrides if cmd == command.name and
                    p not in {arg.name for arg in command.parameters})
    if unused:
        raise RegistryError(f"{command.name}: stale parameter naming overrides: {', '.join(unused)}")
    result = result.render(types)
    lines = [f"   function {name}"]
    if params:
        width = max(len(formal) for formal, _ in params)
        for index, (formal, ada_type) in enumerate(params):
            leading = "     (" if index == 0 else "      "
            trailer = f") return {result}" if index == len(params) - 1 else ";"
            lines.append(f"{leading}{formal:<{width}} : {ada_type}{trailer}")
    else:
        lines[-1] += f" return {result}"
    lines.append(f'     with Import, Convention => {target.CONVENTION}, External_Name => "{command.name}";')
    return lines