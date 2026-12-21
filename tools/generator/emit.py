# SPDX-License-Identifier: Apache-2.0
"""Assemble the selected binding and return the identities actually emitted."""

from . import commands, policy, target
from .ada_types import NativeFloat, NativeInteger, Scalar, SizeRecord, VersionRecord, resolve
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
QUEUE_DOCS = {
    "clCreateCommandQueue": ["Create a host queue (core 1.0, deprecated in 2.0).",
                             "@param On_Context The native parent context.",
                             "@param Device The selected device in that context.",
                             "@param Flags The native host queue property bitfield.",
                             "@param Errcode_Ret Optional writable status storage.",
                             "@return An owned queue reference on success; null on failure."],
    "clCreateCommandQueueWithProperties": ["Create a queue with a property list (core 2.0).",
                                           "@param On_Context The native parent context.",
                                           "@param Device The selected device in that context.",
                                           "@param Property_List Null or a pointer to the first of the terminated queue words.",
                                           "@param Errcode_Ret Optional writable status storage.",
                                           "@return An owned queue reference on success; null on failure."],
    "clRetainCommandQueue": ["Acquire one additional native reference on success."],
    "clReleaseCommandQueue": ["Release one reference and implicitly flush; not a Finish."],
    "clFlush": ["Issue previously queued commands; does not wait for completion."],
    "clFinish": ["Wait for all previously queued commands to complete."],
    "clGetCommandQueueInfo": [*INFO_COMMENT,
                              "@param Item A live native queue.",
                              "@param Param_Name Selector determining the native value layout.",
                              "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                              "@param Param_Value Writable aligned storage or System.Null_Address.",
                              "@param Param_Value_Size_Ret Optional writable byte count.",
                              "@return The native OpenCL status."],
}
for command in ("clRetainCommandQueue", "clReleaseCommandQueue", "clFlush", "clFinish"):
    QUEUE_DOCS[command] += ["@param Item A live native queue.", "@return The native OpenCL status."]
MEMORY_DOCS = {
    "clCreateBuffer": ["Create one owned memory reference on success.",
                       "@param On_Context The native parent context.",
                       "@param Flags Native creation flags, subject to the OpenCL contract.",
                       "@param Size Allocation size in native bytes.",
                       "@param Host_Ptr Null or host storage per the selected flags.",
                       "@param Errcode_Ret Optional writable status storage.",
                       "@return The memory handle, or null on failure."],
    "clRetainMemObject": ["Acquire one additional native memory reference on success.",
                          "@param Item A live native memory object.", "@return The native OpenCL status."],
    "clReleaseMemObject": ["Release one native memory reference.",
                           "@param Item A live native memory object.", "@return The native OpenCL status."],
    "clGetMemObjectInfo": [*INFO_COMMENT,
                          "@param Item A live native memory object.",
                          "@param Param_Name Selector determining the native value layout.",
                          "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                          "@param Param_Value Writable aligned storage or System.Null_Address.",
                          "@param Param_Value_Size_Ret Optional writable byte count.",
                          "@return The native OpenCL status."],
}
for direction, access in (("Read", "Writable destination"), ("Write", "Read-only source")):
    MEMORY_DOCS[f"clEnqueue{direction}Buffer"] = [
        "Enqueue a buffer transfer under the native OpenCL lifetime rules.",
        "@param Item A live native command queue.",
        "@param Buffer A live buffer in the same native context.",
        f"@param Blocking_{direction} CL_TRUE or CL_FALSE.",
        "@param Offset Offset in buffer bytes.",
        "@param Size Number of bytes to transfer.",
        f"@param Ptr {access}; must remain valid until completion.",
        "@param Num_Events_In_Wait_List Length of the native wait list.",
        "@param Event_Wait_List Null or access to the first contiguous event handle.",
        "@param Event_Ret Optional writable event handle storage.",
        "@return The native OpenCL status.",
    ]
MEMORY_DOCS["clCreateSubBuffer"] = [
    "Create one owned sub-buffer reference on success (core 1.1). The native",
    "sub-buffer keeps its parent alive; no separate Ada retain is implied.",
    "@param Buffer A live parent buffer, not itself a sub-buffer.",
    "@param Flags Native flags; access must be compatible with the parent.",
    "@param Create_Type The layout of Create_Info, e.g. Buffer_Create_Type_Region.",
    "@param Create_Info Address of a Buffer_Region for the region create type.",
    "   Origin must be aligned to the device's CL_DEVICE_MEM_BASE_ADDR_ALIGN bits.",
    "@param Errcode_Ret Optional writable status storage.",
    "@return The sub-buffer handle, or null on failure.",
]
_WAIT_DOCS = ["@param Num_Events_In_Wait_List Length of the native wait list.",
              "@param Event_Wait_List Null or access to the first contiguous event handle.",
              "@param Event_Ret Optional writable event handle storage.",
              "@return The native OpenCL status."]
MEMORY_DOCS["clEnqueueCopyBuffer"] = [
    "Enqueue a device copy between buffers (core 1.0). Overlapping regions of",
    "one buffer are rejected natively with CL_MEM_COPY_OVERLAP.",
    "@param Item A live native command queue.",
    "@param Src_Buffer A live source buffer in the queue's context.",
    "@param Dst_Buffer A live destination buffer in the queue's context.",
    "@param Src_Offset Source byte offset.", "@param Dst_Offset Destination byte offset.",
    "@param Size Number of bytes to copy.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueFillBuffer"] = [
    "Enqueue a repeated-pattern device fill (core 1.2). The pattern bytes are",
    "copied during the call; Offset and Size must be multiples of Pattern_Size.",
    "@param Item A live native command queue.",
    "@param Buffer A live buffer in the queue's context.",
    "@param Pattern Address of Pattern_Size read-only bytes.",
    "@param Pattern_Size One of 1, 2, 4, 8, 16, 32, 64 or 128 bytes.",
    "@param Offset Byte offset of the filled region.",
    "@param Size Number of bytes to fill.", *_WAIT_DOCS]
_RECT_DOCS = ["Origins and Region address three contiguous native size_t values each.",
              "Region is in bytes, rows and slices; zero pitches select the tight default."]
for _direction, _access in (("Read", "Writable destination"), ("Write", "Read-only source")):
    MEMORY_DOCS[f"clEnqueue{_direction}BufferRect"] = [
        f"Enqueue a rectangular buffer {_direction.lower()} (core 1.1).", *_RECT_DOCS,
        "@param Item A live native command queue.",
        "@param Buffer A live buffer in the queue's context.",
        f"@param Blocking_{_direction} CL_TRUE or CL_FALSE.",
        "@param Buffer_Origin Byte, row and slice origin within the buffer.",
        "@param Host_Origin Byte, row and slice origin within host memory.",
        "@param Region Width in bytes, height in rows and depth in slices.",
        "@param Buffer_Row_Pitch Buffer bytes per row, or zero.",
        "@param Buffer_Slice_Pitch Buffer bytes per slice, or zero.",
        "@param Host_Row_Pitch Host bytes per row, or zero.",
        "@param Host_Slice_Pitch Host bytes per slice, or zero.",
        f"@param Ptr {_access}; must remain valid until completion.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueCopyBufferRect"] = [
    "Enqueue a rectangular device copy (core 1.1).", *_RECT_DOCS,
    "@param Item A live native command queue.",
    "@param Src_Buffer A live source buffer in the queue's context.",
    "@param Dst_Buffer A live destination buffer in the queue's context.",
    "@param Src_Origin Byte, row and slice origin within the source.",
    "@param Dst_Origin Byte, row and slice origin within the destination.",
    "@param Region Width in bytes, height in rows and depth in slices.",
    "@param Src_Row_Pitch Source bytes per row, or zero.",
    "@param Src_Slice_Pitch Source bytes per slice, or zero.",
    "@param Dst_Row_Pitch Destination bytes per row, or zero.",
    "@param Dst_Slice_Pitch Destination bytes per slice, or zero.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueMapBuffer"] = [
    "Enqueue a buffer map (core 1.0) and return the mapped host address. A",
    "blocking map returns after the region is accessible; a nonblocking map's",
    "address must not be used until the map command completes. Access stops",
    "once a matching unmap is enqueued. The result is null on failure.",
    "@param Item A live host command queue.",
    "@param Buffer A live buffer in the queue's context.",
    "@param Blocking_Map CL_TRUE or CL_FALSE.",
    "@param Flags Map_Read, Map_Write, both, or Map_Write_Invalidate_Region alone.",
    "@param Offset Byte offset of the mapped region.",
    "@param Size Positive number of bytes to map.",
    "@param Num_Events_In_Wait_List Length of the native wait list.",
    "@param Event_Wait_List Null or access to the first contiguous event handle.",
    "@param Event_Ret Optional writable event handle storage.",
    "@param Errcode_Ret Optional writable status storage.",
    "@return The mapped host address, or System.Null_Address on failure.",
]
MEMORY_DOCS["clEnqueueUnmapMemObject"] = [
    "Enqueue an unmap (core 1.0) of an address returned by a map of Memory.",
    "Success means the command was accepted, not that the unmap completed.",
    "@param Item A live host command queue.",
    "@param Memory The mapped live memory object in the queue's context.",
    "@param Mapped_Ptr The exact address returned by the matching map.", *_WAIT_DOCS]

TYPE_COMMENTS = {
    "cl_buffer_create_type": "Selector for the layout of sub-buffer creation information.",
    "cl_map_flags": "Full-width unsigned map flag bitfield (core 1.0).",
    "cl_buffer_region": "Sub-buffer origin and size in bytes, both native size_t (core 1.1).\n"
                        "   --  @field Origin Byte offset in the parent, aligned to the device base alignment.\n"
                        "   --  @field Size Positive byte length of the region.",
    "cl_context": "Opaque context identity. Copying this value does not retain it.",
    "intptr_t": "Native signed pointer-sized integer on the qualified GNAT/Linux ABI.",
    "cl_context_properties": "One native signed element of a context property list.",
    "cl_context_info": "Selector for the type and layout of context information.",
    "cl_command_queue": "Opaque queue identity. Copying this value does not retain it.",
    "cl_command_queue_info": "Selector for the type and layout of queue information.",
    "cl_command_queue_properties": "Full-width queue property bitfield, not a list element.",
    "cl_properties": "Unsigned cl_ulong-based property word in the pinned headers.",
    "cl_queue_properties": "Unsigned element of a command queue property list.",
    "cl_mem": "Opaque memory identity. Copying this value does not retain it.",
    "cl_event": "Opaque event identity. Copying this value does not retain it.",
    "cl_event_info": "Selector for the type and layout of event information.",
    "cl_command_type": "Full-width unsigned command identifier.",
    "cl_profiling_info": "Selector for a device timestamp returned as cl_ulong.",
    "cl_mem_flags": "Full-width unsigned memory flag bitfield.",
    "cl_mem_info": "Selector for the type and layout of memory information.",
    "cl_mem_object_type": "Native memory object kind.",
    "cl_program": "Opaque program identity. Copying this value does not retain it.",
    "cl_program_info": "Selector for the type and layout of program information.",
    "cl_program_build_info": "Selector for per-device build information.",
    "cl_build_status": "Signed compilation status, distinct from a query's return status.",
    "cl_kernel": "Opaque kernel identity. Copying this value does not retain it.",
    "cl_kernel_info": "Selector for the type and layout of kernel information.",
    "cl_kernel_work_group_info": "Selector for per-device kernel work-group information.",
}

PROGRAM_DOCS = {
    "clCreateProgramWithSource": ["Create one owned program reference without compiling.",
                                 "Strings points to Count contiguous source pointers.",
                                 "Lengths is null or points to Count contiguous native size_t values.",
                                 "A null Lengths or zero element selects NUL-terminated input.",
                                 "Errcode_Ret is optional; keep all storage live through the call."],
    "clRetainProgram": ["Acquire one native program reference on success."],
    "clReleaseProgram": ["Release one native program reference."],
    "clBuildProgram": ["Device_List and Options are nullable under the native contract.",
                       "A null Pfn_Notify selects synchronous compilation."],
    "clGetProgramInfo": INFO_COMMENT,
    "clGetProgramBuildInfo": INFO_COMMENT,
    "clCreateKernel": ["Create one owned kernel reference from an executable program.",
                       "Keep the read-only NUL-terminated Kernel_Name live through the call.",
                       "Errcode_Ret is nullable and receives the native creation status."],
    "clRetainKernel": ["Acquire one native kernel reference on success."],
    "clReleaseKernel": ["Release one native kernel reference."],
    "clGetKernelInfo": INFO_COMMENT,
    "clGetKernelWorkGroupInfo": INFO_COMMENT,
    "clSetKernelArg": ["Zero-based index, native byte size, and address of read-only argument storage.",
                       "Pass System.Null_Address where allowed (e.g. local memory). Argument bytes",
                       "are copied during the call; the kernel does not retain memory objects."],
    "clEnqueueNDRangeKernel": ["Enqueue without waiting for completion. Geometry pointers, when",
                               "supplied, address Work_Dim contiguous native size_t values.",
                               "Offsets, local sizes, wait list and event output may be null",
                               "under the native contract. No Ada array descriptors are passed."],
    "clRetainEvent": ["Acquire one additional event reference on success (core 1.0).",
                      "@param Item A live event.", "@return The native OpenCL status."],
    "clReleaseEvent": ["Release one event reference; not cancellation (core 1.0).",
                       "@param Item An event with an owned reference.", "@return The native OpenCL status."],
    "clWaitForEvents": ["Host wait for a nonempty contiguous list of same-context events (core 1.0).",
                        "@param Num_Events Number of elements in Event_List.",
                        "@param Event_List Access to the first of Num_Events live event identities.",
                        "@return The native OpenCL status."],
    "clEnqueueMarkerWithWaitList": ["Enqueue a marker (core 1.2). A nonempty list points to its first",
                                    "contiguous event; pass zero and null for an empty list.",
                                    "Optional writable Event_Ret must not alias the wait list."],
    "clEnqueueBarrierWithWaitList": ["Enqueue a barrier (core 1.2), which also orders subsequent commands.",
                                     "Wait-list and output pointers follow the marker contract."],
}

for _command, _description in (("clGetEventInfo", "Event metadata query (core 1.0)."),
                               ("clGetEventProfilingInfo", "Event profiling query (core 1.0).")):
    PROGRAM_DOCS[_command] = [_description, *INFO_COMMENT, "@param Item A live event.",
                              "@param Param_Name Selector determining the native value layout.",
                              "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                              "@param Param_Value Writable aligned storage or System.Null_Address.",
                              "@param Param_Value_Size_Ret Optional writable byte count.",
                              "@return The native OpenCL status."]
for _command in ("clEnqueueMarkerWithWaitList", "clEnqueueBarrierWithWaitList"):
    PROGRAM_DOCS[_command] += ["@param Item A live native queue.",
                               "@param Num_Events_In_Wait_List Length of the native wait list.",
                               "@param Event_Wait_List Null or access to the first contiguous event handle.",
                               "@param Event_Ret Optional writable storage for the resulting owned event.",
                               "@return The native OpenCL status."]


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
    if policy.POINTER_RESULTS - policy.COMMANDS.keys():
        raise RegistryError("address result selected for an unselected command")
    if policy.NULL_HANDLES.keys() - policy.TYPES.keys():
        raise RegistryError("null handle selected without an Ada type mapping")
    if policy.PROPERTY_KEYS.keys() - policy.CONSTANTS.keys():
        raise RegistryError("property key selected without its registry constant")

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
        representation, chain = representations[name]
        if isinstance(representation, VersionRecord):
            if representation.scalar not in names:
                raise RegistryError(f"{name}: select Ada mapping for {representation.scalar}")
            return (representation.scalar,)
        if isinstance(representation, SizeRecord):
            if "size_t" not in names:
                raise RegistryError(f"{name}: select Ada mapping for size_t")
            return ("size_t",)
        return tuple(dep for dep in chain[:-1] if dep in names)

    private = []
    seen_tags = set()
    handles = False
    for name in order(names, selected_parents):
        ada = names[name]
        representation, _ = representations[name]
        if isinstance(representation, (Scalar, NativeInteger, NativeFloat)):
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
        elif isinstance(representation, VersionRecord):
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a record type")
            handles = False
            lines += ["", f"   type {ada} is record",
                      f"      Version : {names[representation.scalar]};",
                      f"      Name    : Interfaces.C.char_array (0 .. {representation.name_size - 1});",
                      "   end record with Convention => C;",
                      "   --  Native version and inline NUL-terminated C name buffer."]
        elif isinstance(representation, SizeRecord):
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a record type")
            handles = False
            fields = Namespace()
            members = [fields.claim(field, candidate=field) for field in representation.fields]
            width = max(len(member) for member in members)
            lines += ["", f"   type {ada} is record",
                      *(f"      {member:<{width}} : {names['size_t']};" for member in members),
                      "   end record with Convention => C;"]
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
        elif name == "cl_command_queue":
            lines.append("   --  No native queue identity.")
        elif name in ("cl_mem", "cl_event"):
            lines.append("   --  No native memory or event identity.")
        elif name == "cl_program":
            lines.append("   --  No native program identity.")
        elif name == "cl_kernel":
            lines.append("   --  No native kernel identity.")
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
        if name.startswith(("CL_CONTEXT_", "CL_QUEUE_")) or name in {
            "CL_INVALID_CONTEXT", "CL_INVALID_PROPERTY", "CL_INVALID_DEVICE_TYPE",
            "CL_INVALID_OPERATION", "CL_OUT_OF_RESOURCES", "CL_OUT_OF_HOST_MEMORY",
            "CL_INVALID_COMMAND_QUEUE", "CL_INVALID_QUEUE_PROPERTIES",
        }:
            lines.append(f"   --  Khronos {name}.")
        emitted["enum"][name] = ada

    for name, (spelling, c_type) in policy.PROPERTY_KEYS.items():
        ada = ns.claim(f"property key {name}", override=spelling)
        scalar, _ = representations[c_type]
        if not isinstance(scalar, Scalar) or scalar.signed:
            raise RegistryError(f"{name}: expected an unsigned fixed-width property key type")
        value = literal(registry.constants[name], registry.constants, bits=scalar.bits, signed=False)
        lines.append(f"   {ada} : constant {names[c_type]} := {value};")
        lines.append(f"   --  Khronos {name} as a property-list key.")

    if policy.SOURCE_PARAMETER[0] in policy.COMMANDS:
        if not any(p.name == policy.SOURCE_PARAMETER[1]
                   for p in registry.commands[policy.SOURCE_PARAMETER[0]].parameters):
            raise RegistryError("missing selected source pointer parameter")
        source_pointer = ns.claim("source pointer element", override=policy.SOURCE_POINTER)
        lines += ["", f"   type {source_pointer} is access constant Interfaces.C.char",
                  "     with Convention => C;",
                  "   --  A thin pointer to read-only source bytes. The native pointer slots",
                  "   --  themselves are not const in the pinned declaration."]

    for ada, decl in callbacks.items():
        lines.append("")
        lines.extend(commands.callback(registry, decl, ada, names))
        if ada == "Program_Notify":
            lines += ["   --  Nullable C build notification. Keep the callback and User_Data",
                      "   --  valid through notification; contain Ada exceptions before returning to C."]
        else:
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
        lines.extend(f"   --  {line}" for line in QUEUE_DOCS.get(name, ()))
        lines.extend(f"   --  {line}" for line in MEMORY_DOCS.get(name, ()))
        lines.extend(f"   --  {line}" for line in PROGRAM_DOCS.get(name, ()))
        emitted["command"][name] = ada
    lines += ["", "private", *private, "end OpenCL.Raw;", ""]
    return "\n".join(lines), emitted, required