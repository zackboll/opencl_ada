# SPDX-License-Identifier: Apache-2.0
"""Validate and render ordered Ada imports from the intermediate representation."""

import re

from . import policy, target
from .ada_types import lower_declarator
from .c_types import validate_basetype, validate_header_reference
from .model import RegistryError, Unsupported
from .names import Namespace


def lower(registry, command):
    if command.alias:
        raise Unsupported(f"command alias to {command.alias}; exported-symbol policy not implemented")
    for kind, macro in command.annotations:
        if not re.fullmatch(rf"CL_API_{kind.upper()}__VERSION_[1-3]_[0-2](?:_DEPRECATED)?", macro):
            raise Unsupported(f"unqualified C ABI annotation {macro}")
    def parameter(param):
        if (command.name, param.name) in policy.SOURCE_PARAMETERS:
            return lower_declarator(registry, param.type, source_pointer=policy.SOURCE_POINTER)
        if (command.name, param.name) == policy.BINARY_PARAMETER:
            return lower_declarator(registry, param.type, binary_pointer=policy.BINARY_POINTER)
        if param.type.kind == "callback":
            return lower_callback(registry, param.type)
        return lower_declarator(registry, param.type)

    return (lower_declarator(registry, command.result, result=True,
                             address_result=command.name in policy.POINTER_RESULTS),
            tuple(parameter(param) for param in command.parameters))


def lower_callback(registry, decl):
    signature = decl.callback
    if (signature is None or signature.result.base != "void" or signature.result.pointers
            or signature.result.const or signature.result.array is not None or signature.result.kind != "object"):
        raise Unsupported(f"callback declarator requires a void prototype: {decl.spelling}")
    if signature.annotation not in target.CALLBACK_CONVENTIONS:
        raise Unsupported(f"unqualified callback ABI annotation {signature.annotation!r}")
    void = registry.types.get("void")
    if void is None or void.kind != "basetype":
        raise RegistryError("void: expected an external C base type")
    validate_basetype(void)
    validate_header_reference(void, registry.types)
    return tuple(lower_declarator(registry, param.type) for param in signature.parameters)


def dependencies(registry, command):
    result, params = lower(registry, command)
    return tuple(decl.dependency for arg in (result, *params)
                 for decl in (arg if isinstance(arg, tuple) else (arg,))
                 if decl.dependency is not None)


def callback(registry, decl, name, types):
    lowered = lower_callback(registry, decl)
    formals = Namespace()
    for c_name, ada_name in types.items():
        formals.claim(f"type {c_name}", override=ada_name)
    for fixed in ("System", "Interfaces", name):
        formals.claim(f"scaffolding {fixed}", override=fixed)
    args = [(formals.claim(p.name or f"arg_{i}", override=policy.CALLBACK_PARAM_NAMES.get((name, p.name))),
             t.render(types))
            for i, (p, t) in enumerate(zip(decl.callback.parameters, lowered), 1)]
    lines = [f"   type {name} is access procedure"]
    if args:
        width = max(len(formal) for formal, _ in args)
        lines.extend(("     (" if i == 0 else "      ") + f"{formal:<{width}} : {typ}" +
                     (")" if i == len(args) - 1 else ";") for i, (formal, typ) in enumerate(args))
    lines.append(f"     with Convention => {target.CALLBACK_CONVENTIONS[decl.callback.annotation]};")
    return lines


def emit(registry, command, name, types, overrides, callbacks=None):
    result, parameters = lower(registry, command)
    formals = Namespace()
    for c_name, ada_name in types.items():
        # An earlier formal must not hide a later subtype mark.
        formals.claim(f"type {c_name}", override=ada_name)
    formals.claim("address package", override=target.ADDRESS.split(".")[0])
    formals.claim("C character package", override="Interfaces")
    if any(command.name == cmd for cmd, _ in policy.SOURCE_PARAMETERS):
        formals.claim("source element type", override=policy.SOURCE_POINTER)
    if command.name == policy.BINARY_PARAMETER[0]:
        formals.claim("binary element type", override=policy.BINARY_POINTER)
    for typename in sorted(set((callbacks or {}).values())):
        formals.claim(f"callback type {typename}", override=typename)
    params = []
    for param, lowered in zip(command.parameters, parameters):
        formal = formals.claim(param.name, override=overrides.get((command.name, param.name)))
        if isinstance(lowered, tuple):
            key = (command.name, param.name)
            if key not in (callbacks or {}):
                raise RegistryError(f"{command.name}: select an Ada callback name for {param.name}")
            params.append((formal, callbacks[key]))
        else:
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