# Binding generator

The library builds the committed [`OpenCL.Raw`](../../src/opencl-raw.ads)
specification directly. There is no handwritten alternative or build-time
generator hook. Higher-level Ada abstractions live in separate packages.

## Run locally

From the repository root, with Python 3.10+ and no third-party modules:

```sh
python3 tools/generate_bindings.py --verify-inputs
python3 tools/generate_bindings.py
python3 tools/generate_bindings.py --check
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
```

The script resolves the repository from its own location; it can also be run
by absolute path from another directory. It writes UTF-8 with LF line endings.
`--check` regenerates in memory, compares all three artifacts byte for byte,
and fails for altered or missing output. No mode downloads inputs. The tests
regenerate three times under different hash seeds and working directories in
an isolated copy and verify drift and input-integrity diagnostics.

## Data flow and policy

1. `provenance.py` verifies an allowlist and SHA-256 for every vendored input.
   Git review of the manifest authorizes changes to these trust roots.
2. `registry.py` validates element shapes and references. `c_types.py` reads
   C declarators from mixed XML text and `<type>`/`<name>` boundaries. The
   `model.py` records keep typedefs, struct tags, field dependencies, ordered
   parameters, callback prototypes, pointers, arrays, qualifiers, aliases and availability separately.
   Recognized but unmapped forms are retained as C spelling, not lowered by
   guessing. Extension conditions, core removals and aliases are inventoried,
   not interpreted as loader dispatch or proof of availability.
3. `ada_types.py` resolves typedef chains using a dependency walk with cycle
   checks and lowers supported declarators (value, typed pointer, or untyped
   address). `constants.py` recognizes signed decimal, hex, an optional `U`
   suffix, bit positions and explicit aliases, then range-checks selected
   values. It is not a general C evaluator. `commands.py` lowers ordered
   declarators to imports with original symbol names. `policy.py` selects
   symbols, constant types and explicit public spelling overrides; it does
   not contain the imported parameter lists or constant values. `target.py`
   describes the GNAT/Linux ABI policy independently of the registry.
4. `emit.py` applies selection and emits the Ada package. `coverage.py` accounts
   for actual emitted identities and reports omissions. Selection order is
   fixed in policy; graph traversal follows explicit dependencies; inventory
   keys are sorted and core releases are ordered numerically. No timestamps,
   machine metadata or absolute paths are written into outputs.

This separation lets new patterns be added and tested without changing how
existing XML becomes Ada. Unknown XML elements/attributes and unresolvable
marked references fail generation; recognized but unmapped C constructs are
reported as unsupported. `cl_loader_layers` lists `CL/cl_icd.h` without a
type definition; that exact external-header requirement is recorded explicitly.

### Registry grammar boundary

The pinned Khronos form of a `basetype` is an empty named entry with one
`requires` reference to an include directive. Inline bodies are rejected,
even if their names match known fixed-width integer types. Include entries
are either a matching directive or an external C name whose source is noted
by a header dependency or a registry comment. The parser does not interpret
the included files or the prose of those comments.

Ordinary prototypes, parameters and named fields use ordered `<type>` and
`<name>` markers. A recognized function-pointer envelope can contain an
unmarked callback return type, and simple anonymous union fields have their
own text grammar. Alias-only commands may omit a prototype; an alias with
a prototype must still pass declaration validation. Typedef and aggregate
forms are validated before lowering. Recognized but unmapped forms (such as
multiple pointer levels and unions) are unsupported, not errors.
Unrecognized declaration forms outside this registry grammar fail with the
symbol and form to review, rather than being treated as valid omissions.
Callback parameter lists are parsed into ordered declarators with names (when
present), base types, pointer levels and qualifiers. The parser verifies the
type dependencies of the return and arguments. Only simple qualified `void`
prototypes can be lowered; other forms are rejected or reported as unsupported.
This is not a C compiler and macro bodies are not semantically validated.

### ABI rules

The XML supplies declaration structure, order, values and membership. The
pinned C headers independently qualify the selected target ABI and clarify
native types, macros, calling conventions, alignment and untyped constant
groups. They are not an alternate source silently substituted for a malformed
registry entry. The C ABI helper checks compatibility with the header
prototypes and GNU ld wrappers probe register/parameter behavior, then forward
the live calls to the loader. Separately run the controlled mutation checks:

```sh
python3 tools/tests/qualify_abi_mutations.py
python3 tools/tests/qualify_context_mutations.py
```

Selected exact-width integers resolve through checked typedef chains and inherit
the appropriate Ada `Interfaces` layout. The fixed-width typedefs become distinct
Ada integer types even when C considers them compatible. Native `size_t` lowers
to `Interfaces.C.size_t`, without a generator-supplied width or alignment.
`intptr_t` lowers to GNAT's native signed pointer-sized `Interfaces.C.ptrdiff_t`
on the Linux targets, checked independently against the pinned C headers.
Unclassified native C types are not mapped by name similarity. A single
object pointer becomes nullable anonymous `access` or `access constant` to the
corresponding Ada type; `const char *` uses `Interfaces.C.char` and both forms
of `void *` map to `System.Address`. Opaque typedef handles can be returned by
value; arbitrary C pointer results are not lowered. See the [ABI guide](../abi.md) for alignment,
calling convention rules, consumer contracts and qualification limits.
The five selected kernel imports use existing lowering rules: an opaque
handle result, read-only `const char *` name, nullable writable status, and
generic information buffers with native capacities. `Null_Kernel` is the
only new synthesized declaration. The fixed three-element native dimension
array belongs to the handwritten typed API; the Raw query accepts `void *`.
Kernel argument access, cloning, enumeration and NDRange are not selected.
Core membership counts remain literal to the pinned XML; see the ABI guide
for the historical availability of preferred multiples and private memory.
Selected callback formals reuse a named C-convention access-to-procedure type.
The generator requires compatible declarations when sharing that name, checks
its namespace and dependencies, and derives the profile from the registry, not
from the naming table. Unknown or missing callback convention annotations are
not treated as C by default. Structures, unions, arrays, multiple indirections,
platform includes, command alias emission
and complex macros are not lowered. The IR can retain them for later work.

### Ada identifiers

Break camel-case and acronym-to-word boundaries, collapse separators, and
join words with a single underscore. Preserve all-capital words; capitalize
other words. Prefix names starting with digits with `C_` and append `_C` for
Ada reserved words. Public bootstrap spellings, including `Get_Platform_IDs`,
`Get_Device_IDs` and its formal `Kind`, take precedence as explicit overrides.
Each Ada scope rejects case-insensitive collisions rather than choosing a
winner or adding traversal-dependent suffixes; resolve them with reviewed
overrides. Imported names remain exactly as in the XML. Future automatic
package-level naming must define namespace-prefix rules before selection.

## Read the inventory

[`coverage.json`](../../generated/coverage.json) inventories individual C
commands, types and constants, their Ada identity when emitted, availability,
alias targets for commands, and omission reasons. The
[summary](../../generated/coverage.md) groups declarations by each core
feature's `require` blocks, not a cumulative version support count. A symbol
may be in more than one group or extension. A deferred entry was parsed and
is not selected; for constants it means the expression is understood, not
that a type has been assigned. Unsupported entries have no current lowering
rule. Invalid data fail validation rather than becoming an omission.

The JSON lists synthesized Ada helpers separately from registry counts.
`CL_QUEUE_PROPERTIES` is counted once as an information selector; its
additional `Queue_Properties_Key` declaration is synthesized from the same
registry value. Queue mask and list elements resolve to unsigned 64-bit
types through `cl_bitfield` and `cl_properties`, respectively. Neither is
the signed `intptr_t` context property word. Modern queue creation lowers
`const cl_queue_properties *` to a nullable `access constant Queue_Properties`.
Raw imports preserve registry ABI annotations and membership separately:
legacy queue creation is core 1.0, deprecated in 2.0; the modern symbol
is core 2.0. See [queue qualification](../qualification/opencl-006.md).

The six memory and transfer symbols are core 1.0 declarations. The
`cl_mem_flags` chain resolves through `cl_bitfield` to unsigned 64-bit
storage; `cl_mem` and `cl_event` lower to distinct opaque handles. Their
null values are separately counted as synthesized helpers. Transfer
parameters retain `const` in the parsed and lowered models even when
`void *` and `const void *` render identically as `System.Address`.
Event wait-list and output pointers render as distinct nullable access
forms. Allocation size, offset and transfer length all derive from `size_t`.
See [buffer qualification](../qualification/opencl-007.md).

The six program symbols are core 1.0 declarations. The signed
`cl_build_status` chain resolves through `cl_int`. For the exact
`clCreateProgramWithSource.strings` object declaration (`const char **`)
only, lowering emits a nullable access to a writable slot containing a
`Source_Char_Pointer` to constant C `char`. Other pointer-to-pointer inputs
remain unsupported. The named C callback for `clBuildProgram` retains
the registry's program and user-data arguments. The source pointer element,
callback and null program handle are synthesized declarations, not extra
registry entries. See [program qualification](../qualification/opencl-008.md).

Runtime qualification exercises platform/device discovery, managed contexts
and host command queues, buffer ownership and bounded blocking transfers,
managed source ownership and bounded per-device diagnostics from synchronous builds.
Parsed versions/extensions and generated
declarations do not establish a device feature or full support for any
OpenCL version.

## Kernel argument additions

OPENCL-010 selects only `clSetKernelArg`, its three argument-error constants,
and `cl_float`/`cl_double` in addition to the previously selected declarations.
The lowered `const void *` preserves its pointee constness in the IR even
though it emits the same `System.Address` as a writable void pointer. The
floating exception is an exact typedef-chain and alignment whitelist using
GNAT C interop types. It does not add bare floating C roots, floating aliases,
vectors or any floating command declarators. Pinned-header and loader probes
are independent of the generator. `clEnqueueNDRangeKernel` remains deferred.

## Update pinned Khronos inputs


1. Choose explicit releases/commits from official Khronos repositories. Use
   `git ls-remote` to verify the tag and peeled commit; review version changes
   and file-specific terms. A header release and registry release need not
   describe the same API revision.
2. Fetch by full commit and exact path (e.g. the immutable links in
   [provenance](../provenance.md)). Preserve bytes and notices. Compute
   `sha256sum` for each file and review the manifest, license/attribution,
   allowlist, and generated attribution together. Do not add specification
   prose or unused upstream files.
3. Verify checksums, regenerate, inspect inventory changes, resolve new
   constructs explicitly, and update tests and provenance. Review any changed
   function, value or layout against both upstream inputs. Then build the
   separate consumer and rerun ABI, PoCL and empty-ICD qualification.
4. For a new API, add only needed mappings and selection entries, plus
   synthetic parser tests and independent ABI and runtime evidence. Commit
   the pins and related outputs together. CI checks updates; it never
   changes the pins or commits generated files.

### OPENCL-011: NDRange

Select `clEnqueueNDRangeKernel`, its six geometry/argument errors, device
local memory and address width, and the executable binary-type selector and
value. Device double-precision and host-queue properties support portable
qualification decisions. The existing const-scalar-pointer and writable
event-pointer lowering is reused; there are no synthetic additions. The
independent pinned-header oracle checks native calls and constants, while
coverage remains a declaration inventory, not a runtime support statement.

### OPENCL-012: event selection

Select the seven event reference, metadata, wait, profiling, marker and
barrier imports directly from the registry. `cl_event_info`, `cl_command_type`
and `cl_profiling_info` are distinct `cl_uint` typedefs. Keep signed `cl_int`
execution status separate from unsigned counts and `cl_ulong` timestamps.
The existing pointer lowering preserves const-contiguous event input and
writable event output; native query lengths stay `size_t`. The four initial
profiling selectors are selected; `CL_PROFILING_COMMAND_COMPLETE` is deferred.
No new synthesized helper or upstream input is needed. Validate the seven
parameter lists and version annotations in the generator suite, cross-check
with the pinned C oracle and probe the real loader separately.

### OPENCL-013: NDRange event identification

Select `CL_COMMAND_NDRANGE_KERNEL` as `OpenCL.Raw.Command_ND_Range_Kernel`,
of the existing `Command_Type`. No command, typedef, synthesized declaration,
lowering or pin is added or changed. The previous `clEnqueueNDRangeKernel`
signature already supports explicit native wait lists and owned event output.

### OPENCL-014: transfer event identification

Select `CL_COMMAND_READ_BUFFER` and `CL_COMMAND_WRITE_BUFFER` as constants
of the existing `cl_command_type` mapping. This brings the inventory to
42 commands, 44 registry types, 134 registry constants and 12 synthesized
declarations. Both enqueue imports already support `CL_FALSE`, ordered
wait lists and completion output. Staging and recovery belong to the
handwritten child of `OpenCL.Events`, not generator policy or pointer lowering.

### OPENCL-018: image copy, fill and buffer/image transfers

Select `clEnqueueCopyImage`, `clEnqueueCopyImageToBuffer`,
`clEnqueueCopyBufferToImage` and `clEnqueueFillImage`,
`CL_IMAGE_FORMAT_MISMATCH` and the four image command types. All other status
constants they need were already selected. No new lowering rule is required:
origins and regions are thin `size_t` pointers and the fill color is the
existing `const void *` mapping. This brings the inventory to 61 commands, 56
registry types, 238 registry constants and 12 synthesized declarations. Typed
fill colors belong to the handwritten `OpenCL.Images.Operations`, not to
generator policy.

### OPENCL-019: sampler objects

Select `clCreateSampler`, `clRetainSampler`, `clReleaseSampler` and
`clGetSamplerInfo` with `cl_sampler`, `cl_sampler_info`, `cl_addressing_mode`
and `cl_filter_mode`; `CL_INVALID_SAMPLER`, the five addressing modes, two
filter modes and five information selectors; and the `Null_Sampler` helper.
`CL_ADDRESS_MIRRORED_REPEAT` is a 1.1 value, the rest are 1.0. No new lowering
rule is required. This brings the inventory to 65 commands, 60 registry types,
251 registry constants and 13 synthesized declarations. 2.x creation
properties and mipmap state are not selected.

### OPENCL-020: user events

Select `clCreateUserEvent` and `clSetUserEventStatus` and the
`CL_COMMAND_USER` command type. The only policy additions beyond the selection
are two formal names that avoid hiding the `Context` and `Event` subtype marks.
No new lowering rule is required. This brings the inventory to 67 commands, 60
registry types, 252 registry constants and 13 synthesized declarations.
`clSetEventCallback` is not selected.

### OPENCL-022: program binaries

Select `clCreateProgramWithBinary`, `CL_PROGRAM_BINARY_SIZES`,
`CL_PROGRAM_BINARIES` and the three remaining OpenCL 1.2
`CL_PROGRAM_BINARY_TYPE_*` values. `clGetProgramInfo`,
`clGetProgramBuildInfo`, `CL_PROGRAM_BINARY_TYPE`, the executable type value
and `CL_INVALID_BINARY` were already emitted and are unchanged.

One lowering rule is added, restricted to the `binaries` parameter of this one
command and to the exact declarator `const unsigned char **`: it becomes
`access Binary_Byte_Pointer`, a thin pointer to read-only
`Interfaces.C.unsigned_char`. It is the only lowered use of `unsigned char`;
every other pointer-to-pointer still fails closed.
This brings the inventory to 68 commands, 60 registry types, 257 registry
constants and 14 synthesized declarations. `unsigned char` moves from
unsupported to deferred: it is a dependency of an emitted mapping.

### OPENCL-024: separate compilation

The second authorized `const char **` site is exactly
`clCompileProgram.header_include_names`. It shares `Source_Char_Pointer`
with `clCreateProgramWithSource.strings`. Both new 1.2 commands use
`Program_Notify`; callback signature conflicts still fail generation.
The two new imports are both mandatory core 1.2 symbols. With OPENCL-025
below, the inventory is 71 commands (70 through 1.2), 60 types, 264 constants
and 14 helpers.

### OPENCL-025: image mapping

`policy.POINTER_RESULTS` admits exactly `clEnqueueMapBuffer` and
`clEnqueueMapImage`, and only for an unqualified single `void *` result.
The latter adds one core 1.0 command and `CL_COMMAND_MAP_IMAGE` without
new types or helpers. Const origin and extent pointers and writable pitch
outputs use the existing native `size_t` lowering. The [ABI checks](../abi.md#image-mapping)
are independent of the generated declaration inventory; neither establishes
device image support. Regenerate with `python3 tools/generate_bindings.py`.

### OPENCL-023: kernel argument information

Select `clGetKernelArgInfo`, its four registry typedefs and 18 constants.
The selectors that would collide with a qualifier type use an `_Info` suffix.
Existing scalar, bitfield, pointer and signed status lowering suffices. Do not
select the later `CL_KERNEL_ARG_TYPE_PIPE`. With OPENCL-025, totals are
70 commands, 64 registry types, 276 constants and 14 synthesized declarations.

### OPENCL-021: device partitioning

Select `clCreateSubDevices`, `clRetainDevice` and `clReleaseDevice`, six device
selectors, four partition properties, six affinity bits and two errors. The
partition property word is signed and pointer-sized; the affinity bitfield is
unsigned and 64 bits. With OPENCL-023, OPENCL-024 and OPENCL-025, totals are
75 commands, 66 registry types, 300 constants and 14 synthesized declarations.
