# SPDX-License-Identifier: Apache-2.0
"""Assemble the selected binding and return the identities actually emitted."""

from . import commands, policy, target
from .ada_types import NativeInteger, Scalar, resolve
from .constants import literal
from .dependencies import order
from .model import RegistryError
from .c_types import type_references
from .names import Namespace

COMMENTS = {
    "clGetPlatformIDs": [
        "Pass zero and null for a count query. For a list query, the caller",
        "supplies at least Num_Entries contiguous aliased elements, passing",
        "access to the first one. OpenCL writes the total count if requested.",
    ],
    "clGetDeviceIDs": ["The same storage and count rules apply to Devices."],
}
INFO_COMMENT = [
    "For a size query, pass zero and System.Null_Address and request the",
    "byte count via Param_Value_Size_Ret. For a value query, supply writable",
    "storage of at least Param_Value_Size bytes with the required alignment",
    "and lifetime. The caller interprets the bytes according to Param_Name.",
    "Param_Value_Size_Ret can be null when the byte count is not needed.",
]
COMMENTS.update(dict.fromkeys(("clGetPlatformInfo", "clGetDeviceInfo", "clGetContextInfo"), INFO_COMMENT))
COMMENTS.update({
    "clCreateContext": ["Create one owned reference on success. Pass thin pointers to the first",
                        "elements of the terminated property list and Num_Devices device IDs.",
                        "Errcode_Ret is optional; Pfn_Notify may be null."],
    "clCreateContextFromType": ["Create one owned reference for a device-type mask. Properties,",
                                "Pfn_Notify and Errcode_Ret are nullable."],
    "clRetainContext": ["Acquire one additional native reference on success."],
    "clReleaseContext": ["Release one native reference; other references may keep Item alive."],
})
TYPE_COMMENTS = {
    "cl_context": "Opaque context identity. Copying this value does not retain it.",
    "intptr_t": "Native signed pointer-sized integer on the qualified GNAT/Linux ABI.",
    "cl_context_properties": "One native signed element of a context property list.",
    "cl_context_info": "Selector for the type and layout of context information.",
}


def raw(registry, pins):
    for kind, selected, definitions in (("type", policy.TYPES, registry.types),
                                         ("constant", policy.CONSTANTS, registry.constants),
                                         ("command", policy.COMMANDS, registry.commands)):
        missing = sorted(selected.keys() - definitions.keys())
        if missing:
            raise RegistryError(f"missing selected {kind}: {', '.join(missing)}")

    for name in policy.COMMANDS:
        needed = set(commands.dependencies(registry, registry.commands[name]))
        missing = sorted(needed - policy.TYPES.keys())
        if missing:
            raise RegistryError(f"{name}: select Ada mappings for {', '.join(missing)}")
    for name, (_, c_type) in policy.CONSTANTS.items():
        if c_type not in policy.TYPES:
            raise RegistryError(f"{name}: select Ada mapping for {c_type}")
    if policy.NULL_HANDLES.keys() - policy.TYPES.keys():
        raise RegistryError("null handle selected without an Ada type mapping")

    ns = Namespace()
    for fixed in ("OpenCL", "Raw", "Interfaces", "System"):
        ns.claim(f"scaffolding {fixed}", override=fixed)
    names = {n: ns.claim(n, override=ada) for n, ada in policy.TYPES.items()}
    nulls = {n: ns.claim(f"null {n}", override=ada) for n, ada in policy.NULL_HANDLES.items()}
    representations, required = {}, set()
    for name in names:
        representation, chain = resolve(registry, name)
        representations[name] = representation, chain
        required.update(chain[:-1])
    selected_callbacks = {}
    callbacks = {}
    for name in policy.COMMANDS:
        for param in registry.commands[name].parameters:
            required.update(dep for dep in type_references(param.type) if dep in {"void", "char"})
            if param.type.kind != "callback":
                continue
            key = (name, param.name)
            if key not in policy.CALLBACKS:
                raise RegistryError(f"{name}: select an Ada callback name for {param.name}")
            ada = policy.CALLBACKS[key]
            if ada not in callbacks:
                ns.claim(f"callback {name}.{param.name}", override=ada)
                callbacks[ada] = param.type
            elif callbacks[ada].callback != param.type.callback:
                raise RegistryError(f"{name}: conflicting declarations for callback {ada}")
            selected_callbacks[key] = ada
    if selected_callbacks.keys() != policy.CALLBACKS.keys():
        raise RegistryError("stale callback naming entries")

    lines = ["--  SPDX-License-Identifier: Apache-2.0",
             "--  Registry definitions copyright 2013-2026 The Khronos Group Inc.",
             "--  C header definitions copyright (c) 2008-2026 The Khronos Group Inc.",
             "--  Generated Ada adaptation; do not edit. See docs/provenance.md.",
             "--  Regenerate with: python3 tools/generate_bindings.py"]
    for key, repository in (("registry", "OpenCL-Docs"), ("headers", "OpenCL-Headers")):
        pin = pins[key]
        lines.append(f"--  {repository} {pin['release']} ({pin['commit']})")
    lines += ["", "with Interfaces;", "with Interfaces.C;", "with System;", "", "package OpenCL.Raw is",
              f'   pragma Linker_Options ("{target.LOADER}");', ""]

    def selected_parents(name):
        return tuple(dep for dep in representations[name][1][:-1] if dep in names)

    private = []
    seen_tags = set()
    handles = False
    for name in order(names, selected_parents):
        ada = names[name]
        representation, _ = representations[name]
        if isinstance(representation, (Scalar, NativeInteger)):
            # Use distinct Ada integer types for semantic checking, even when
            # different C typedef names share a representation. Inherit the
            # qualified fixed-width layout or the compiler's native C layout.
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a non-handle type")
            if handles:
                lines.append("")
                handles = False
            parent = representation.ada_parent
            if isinstance(representation, NativeInteger) and (not representation.signed_pointer or name == "intptr_t"):
                declaration = f"subtype {ada} is {parent};"
            else:
                if isinstance(representation, NativeInteger):
                    parent = names.get("intptr_t", parent)
                declaration = f"type {ada} is new {parent};"
            lines.append(f"   {declaration}")
        else:
            if representation.target in seen_tags:
                raise RegistryError(f"{name}: selected handles must have distinct C struct tags")
            seen_tags.add(representation.target)
            if not handles:
                lines.append("")
                handles = True
            lines.append(f"   type {ada} is private;")
            private.append(f"   type {ada} is new {target.ADDRESS};")
        if name in TYPE_COMMENTS:
            lines.append(f"   --  {TYPE_COMMENTS[name]}")
    for name, null in nulls.items():
        ada = names[name]
        lines.append(f"   {null} : constant {ada};")
        if name == "cl_context":
            lines.append("   --  No native context identity.")
        private.append(f"   {null} : constant {ada} := {ada} (System.Null_Address);")

    emitted = {"type": names, "enum": {}, "command": {}}
    lines.append("")
    for name, (spelling, c_type) in policy.CONSTANTS.items():
        ada = ns.claim(name, override=spelling)
        scalar, _ = representations[c_type]
        if isinstance(scalar, NativeInteger) and scalar.signed_pointer:
            # Conservatively restrict literals to the signed minimum width of
            # the target profiles; the Ada compiler checks the actual range.
            scalar = Scalar(32, True)
        if not isinstance(scalar, Scalar):
            raise RegistryError(f"{name}: constant requires an integer type")
        value = literal(registry.constants[name], registry.constants, bits=scalar.bits, signed=scalar.signed)
        lines.append(f"   {ada} : constant {names[c_type]} := {value};")
        if name.startswith("CL_CONTEXT_") or name in {
            "CL_INVALID_CONTEXT", "CL_INVALID_PROPERTY", "CL_INVALID_DEVICE_TYPE",
            "CL_INVALID_OPERATION", "CL_OUT_OF_RESOURCES", "CL_OUT_OF_HOST_MEMORY"
        }:
            lines.append(f"   --  Khronos {name}.")
        emitted["enum"][name] = ada

    for ada, decl in callbacks.items():
        lines.append("")
        lines.extend(commands.callback(registry, decl, ada, names))
        lines += ["   --  Nullable C callback; the runtime may invoke it asynchronously.",
                  "   --  Keep the callback and User_Data valid for the context lifetime.",
                  "   --  A release need not destroy the context. Contain all Ada exceptions",
                  "   --  before returning to C. Nested callbacks/trampolines are not qualified."]

    if {cmd for cmd, _ in policy.PARAM_NAMES} - policy.COMMANDS.keys():
        raise RegistryError("parameter naming override for an unselected command")
    for name, spelling in policy.COMMANDS.items():
        ada = ns.claim(name, override=spelling)
        lines.append("")
        lines.extend(f"   --  {line}" for line in COMMENTS.get(name, ()))
        lines.extend(commands.emit(registry, registry.commands[name], ada, names, policy.PARAM_NAMES,
                                   selected_callbacks))
        emitted["command"][name] = ada
    lines += ["", "private", *private, "end OpenCL.Raw;", ""]
    return "\n".join(lines), emitted, required