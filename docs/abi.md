# Raw ABI and target policy

[`OpenCL.Raw`](../src/opencl-raw.ads) is a thin static Ada library interface
to the system OpenCL ICD loader. It does not allocate, retain/release objects,
translate errors to exceptions, or dispatch through extension pointers.
See [reconciliation](qualification/opencl-003.md#registryheader-reconciliation)
for the upstream sources and [qualification](qualification/opencl-003.md)
for observed results, separate from declaration coverage.
For pointer-free discovery, see the [handwritten Ada API](architecture.md);
the Raw interfaces and caller responsibilities below are unchanged.

| C declaration | Ada representation |
| --- | --- |
| `cl_char`, `cl_short`, `cl_int`, `cl_long` | Distinct derivations of `Interfaces.Integer_8`, `_16`, `_32`, `_64` |
| `cl_uchar`, `cl_ushort`, `cl_uint`, `cl_ulong` | Distinct derivations of `Interfaces.Unsigned_8`, `_16`, `_32`, `_64`; not native C `long` |
| `cl_bool` | Full unsigned 32-bit integer, including values outside `False_Value`/`True_Value`; neither Ada `Boolean` nor C `_Bool` |
| `cl_platform_info`, `cl_device_info`, `cl_context_info`, `cl_command_queue_info`, `cl_mem_info`, `cl_mem_object_type` | Distinct unsigned 32-bit selector or kind types, not Ada enumerations; C considers the typedefs compatible |
| `cl_bitfield`, `cl_device_type`, `cl_command_queue_properties`, `cl_mem_flags` | Unsigned 64-bit modular arithmetic; `Device_Type_All` preserves the registry value, not all 64 bits set |
| `cl_properties`, `cl_queue_properties` | Distinct Ada derivations (`Property_Word`, `Queue_Properties`) of the unsigned 64-bit representation, following `cl_queue_properties` → `cl_properties` → `cl_ulong`; not `intptr_t` |
| `size_t` | `Size_T`, a subtype of `Interfaces.C.size_t`; width/alignment come from the target compiler |
| `intptr_t`, `cl_context_properties` | `Intptr_T` uses GNAT `Interfaces.C.ptrdiff_t`'s signed native range; `Context_Properties` is a distinct derivation. The C oracle checks both against `intptr_t`, not C `long`. |
| `cl_platform_id`, `cl_device_id`, `cl_context`, `cl_command_queue`, `cl_mem`, `cl_event` | Distinct private, address-sized types derived from `System.Address`; not structures to dereference; null is constructed from `System.Null_Address` |
| Writable `T *` | Nullable `access T` to one aliased object (or to the first element of contiguous storage); a thin pointer |
| `const T *`, `const char *` | Thin nullable `access constant T` or `access constant Interfaces.C.char`; may designate the first element of contiguous storage |
| `void *`, `const void *` | `System.Address`; represents `NULL` as `System.Null_Address`, not an access-to-address or an Ada array descriptor. Caller must honor pointee constness. |
| `cl_channel_order`, `cl_channel_type`, `cl_image_info` | Distinct unsigned 32-bit types; unknown channel values are preserved, not rejected |
| `cl_buffer_region`, `cl_image_format`, `cl_image_desc` | `Convention => C` records whose member order, spelling and declared types must match a reviewed shape exactly (`FIELD_RECORDS`/`SIZE_RECORDS`); any other shape is `Unsupported`, never translated generically. The oracle checks size, alignment and every field offset against `cl.h` |
| `cl_image_desc` final member | `Mem_Object : Mem`. The registry spells an anonymous union of `cl_mem buffer` and `cl_mem mem_object`; `cl.h` declares it as that union (OpenCL 2.0 with anonymous-union support) or as a lone `buffer`. Every form is one `cl_mem`, so one handle field is layout-identical; the oracle checks the union alias offset |
| Context error callback | `Context_Notify`, a nullable access-to-procedure with `Convention => C` and a native `Size_T` argument |

The registry describes C types and shapes; [`target.py`](../tools/generator/target.py)
selects the GNAT/Linux conventions. Exact-width scalars inherit the GNAT
`Interfaces` layouts for an eight-bit storage unit and natural alignments of
1, 2, 4 and 8 bytes. Registry alignment attributes must agree with that policy;
arbitrary requested alignments are not silently accepted. Addresses and
typed pointers follow the GNAT target ABI. No size or alignment clause forces
native width to 64 bits. The test oracle explicitly compares sizes, alignment,
ranges, and live C call behavior; on Linux x86-64, data pointers and `size_t`
are both eight bytes and eight-byte aligned.

`CL_API_CALL` expands to nothing with the default Linux headers; imports use
`Convention => C` and the exact registry symbol. `CL_API_ENTRY` is empty by
default there. Linux `CL_CALLBACK` is also empty and maps to `Convention => C`.
The Windows header branch uses `__stdcall` for `CL_API_CALL` and
`CL_CALLBACK`; this generator has no Windows ABI profile or fallback. GNAT's
`Linker_Options ("-lOpenCL")` links the system loader, not PoCL directly.
GNU ld interposition is test-only. Build with GNAT supporting Ada 2022 and
GPRbuild. No macOS, Windows, 32-bit or other ABI is claimed. Linux x86-64 and
native Linux AArch64 are tested as separate CI jobs; only successful runs on
the exact integrated revision count as qualification.

## OpenCL 1.2 loader baseline

Managed code links directly only to core OpenCL 1.2 or earlier exports. The
1.2 floor comes from `clEnqueueMarkerWithWaitList`,
`clEnqueueBarrierWithWaitList`, `clEnqueueFillBuffer`, `clCreateImage` and
`clEnqueueFillImage`; the other three image copy commands are core 1.0;
the mapping imports `clEnqueueMapBuffer`, `clEnqueueMapImage` and `clEnqueueUnmapMemObject` and the
other four managed image object imports are core 1.0. The deprecated
`clCreateImage2D` and `clCreateImage3D` are Raw-only and never linked by the
managed library. The device partitioning imports `clCreateSubDevices`,
`clRetainDevice` and `clReleaseDevice` are core 1.2. The generated Raw declarations remain intact:
calling `OpenCL.Raw.Create_Command_Queue_With_Properties` directly still
requires its core 2.0 export. Merely using other Raw declarations does not.

The explicit managed `With_Properties` path uses the Linux/glibc dynamic
linker (`-ldl`): `dlopen` with `RTLD_NOLOAD | RTLD_LAZY` takes a temporary
reference to the already-linked `libOpenCL.so.1`; `dlsym` uses that handle,
not `RTLD_DEFAULT`. The temporary reference is balanced with `dlclose`;
the original dependency keeps the loader and its dependencies resident.
The binding converts a non-null address to the pinned `CL_API_CALL`
signature using a representation size check. As in Raw, the call takes two
opaque handles, a thin const property-list pointer, and a thin writable
status pointer and returns the queue identity by value. Linux x86-64 and
AArch64 are the qualification targets for this indirect call; this is not
a new target profile. See the [qualification record](qualification/opencl-compat-001.md).

## Counting and retrieving values

- To count platforms/devices, pass `Num_Entries => 0`, a null list pointer,
  and `Count'Access` for the corresponding `Num_Platforms` or `Num_Devices`
  output. For a list, pass a positive capacity and access to its first aliased
  handle, with that many contiguous slots. The optional count output reports
  the total, not the number written; consume at most the number that fit.
  A count and a list obtained by separate calls may differ. Check every return
  status before using outputs. An empty ICD can return `Platform_Not_Found_KHR`.
- To size an information value, pass `0`, `System.Null_Address`, and access to
  an aliased `Size_T`. On success, it receives the number of **bytes** required.
  For the second call, pass the byte capacity and the address of writable
  storage. `Param_Value_Size_Ret => null` is allowed when no byte count is
  wanted. A null value address means no value storage; the capacity is then
  ignored. An invalid selector, or too small a capacity with a non-null value
  address, can return `Invalid_Value`.
- Provide the actual capacity, alignment and lifetime for the selected C
  type until the call returns. Do not pass the address of an access variable
  instead of the target's address. Only thin pointers/addresses cross the raw
  ABI; no Ada string/array descriptors cross it. The caller interprets bytes
  only on success and owns the storage.
- All selected string queries return C characters and a terminator included
  in the returned byte count. Use a dynamically sized `Interfaces.C.char_array`
  and its first element's address. Check the reported length and terminator
  before converting within that bounded buffer. `Device_Max_Work_Item_Sizes`
  returns one contiguous native `Size_T` per `Device_Max_Work_Item_Dimensions`;
  allocate a correctly aligned array and validate the returned byte count.

The [standalone example](../examples/discovery/src/opencl_discovery.adb) shows the
two-call pattern. Generated version/extension membership is not a guarantee of
runtime feature availability.

## Context creation and callbacks

`Create_Context` and `Create_Context_From_Type` return the opaque handle by
value. A successful creation owns one reference. The optional `Errcode_Ret`
receives a `cl_int`, not an address or a status out of band. A non-null handle
paired with an error is not an established transfer of ownership. `Get_Context_Info`
uses the same size/address protocol as discovery, returning scalars, contiguous
`Device_ID` elements or contiguous `Context_Properties` words as selected.

When supplied, properties are a native signed key/value list terminated by
zero. `CL_CONTEXT_PLATFORM` carries the bits of the actual native platform
pointer. The Ada helper is qualified against a separate C `(intptr_t)` cast,
not an assumption about the width of `long`. Input arrays and their alignment
must remain valid throughout creation; pass no Ada descriptors.

OpenCL may call an error callback asynchronously, including on foreign
threads. Use a library-level Ada callback with C convention. Its storage and
`User_Data` must remain valid until the context is actually destroyed, not
merely until one release returns. Treat callback pointers as borrowed,
read-only where qualified by C, and do not unconditionally dereference a
nullable argument. The callback must contain every Ada exception before
returning to C. No nested Ada callbacks or compiler-specific trampolines are
qualified. The test uses a controlled joined POSIX thread and does not try
to induce a production driver error. Automatic callback registration or
cleanup is outside the managed API.

## Raw memory objects and transfers

`Create_Buffer` returns `Mem` by value, accepts a full-width `Mem_Flags`
and takes an optional writable `Int` status pointer. `Get_Mem_Object_Info`
uses the same size/address protocol as other queries. Its selected payloads
are `Size_T`, `Mem_Flags`, `Mem_Object_Type`, `UInt` and `Context`.

`Enqueue_Read_Buffer` and `Enqueue_Write_Buffer` take native `Bool`, byte
offset and size (`Size_T`), host address, wait count (`UInt`), nullable thin
`access constant Event` to the first wait-list element, and nullable thin
`access Event` to writable event-result storage. Passing a null pointer for
the event result is different from passing a pointer to `Null_Event`.
The C write source is `const void *`; the read destination is `void *`.
Both use `System.Address` in Ada. The Raw caller is responsible for supplying
valid storage, respecting constness and retaining that storage until native
completion. In contrast, `OpenCL.Events.Transfers` passes `CL_FALSE` with
private staging and a writable event output. It uses the existing queue
retain/release and wait/query/finish imports. The sole Raw additions are
`Command_Read_Buffer` (`0x11F3`) and `Command_Write_Buffer` (`0x11F4`), both
`Command_Type`.

The [independent nonblocking oracle](../tests/transfers/abi/transfer_oracle.c)
checks four signatures against pinned headers and five wrapped calls. It
sets the high bit of both `size_t` arguments, checks the exact host address
and byte direction, three ordered dependencies versus zero/null, writable
completion storage and signed status propagation. Only two payload bytes are
touched; the high counts are ABI sentinels, not live OpenCL requests. The
[deferred model](../tests/transfers/mock/transfer_fixture.c) separately
checks actual storage lifetime. Neither probe replaces the blocking tests.

The pinned-header oracle checks both opaque layouts and null values, flag
signedness/width, selectors and both event-pointer cases. It forwards offsets,
allocation and transfer lengths above 32 bits but does not allocate that
much storage. Managed `Byte_Array` component size, alignment and stride are
checked against C `unsigned char` on each native qualification target.

### Copy, fill, sub-buffers and rectangular transfers

| Minimum OpenCL | Raw imports |
| --- | --- |
| 1.0 | `Enqueue_Copy_Buffer` |
| 1.1 | `Create_Sub_Buffer`, `Enqueue_Read_Buffer_Rect`, `Enqueue_Write_Buffer_Rect`, `Enqueue_Copy_Buffer_Rect` |
| 1.2 | `Enqueue_Fill_Buffer` |

`Buffer_Region` is a C-convention record of two native `Size_T` fields,
`Origin` then `Size`, with no padding. Pass `Region'Address` as
`Create_Info` together with `Buffer_Create_Type_Region`. The origin must be a
multiple of `CL_DEVICE_MEM_BASE_ADDR_ALIGN` (reported in **bits**). A
successful sub-buffer owns one reference and its native attachment keeps the
parent alive; `Mem_Associated_Memobject` and `Mem_Offset` identify it.

`Enqueue_Fill_Buffer` takes the address of `Pattern_Size` pattern bytes,
which the runtime copies during the call; offset and size must be multiples
of the pattern size. `Enqueue_Copy_Buffer` takes source then destination.

The rectangular imports take three thin `access constant Size_T` pointers,
each addressing three contiguous native values: buffer (or source) origin,
host (or destination) origin, and region. The first coordinate and region
width are in **bytes**; the other two are rows and slices. Four row and
slice pitches follow (zero selects the tight default), then the host
address for read and write. The byte offset of `(x, y, z)` is
`x + y * row_pitch + z * slice_pitch`.

The [independent region oracle](../tests/buffers/abi/region_oracle.c)
compares the `Buffer_Region` size, alignment and field offsets, the create
type and all new constants, and one call to each import with distinct
`size_t` values above 32 bits in every scalar, origin, region and pitch slot,
exact pointer identity, two ordered events and writable event output.

### Image copy, fill and buffer/image transfers

`clEnqueueCopyImage`, `clEnqueueCopyImageToBuffer` and
`clEnqueueCopyBufferToImage` (core 1.0) and `clEnqueueFillImage` (core 1.2)
are generated as `Enqueue_Copy_Image`, `Enqueue_Copy_Image_To_Buffer`,
`Enqueue_Copy_Buffer_To_Image` and `Enqueue_Fill_Image`. Origins and regions
are thin read-only pointers to three contiguous `size_t` values; byte offsets
are native `size_t`. `fill_color` is `const void *`, so Raw takes
`System.Address`: the caller supplies four aliased `cl_float`, `cl_uint` or
`cl_int` components as the image's channel data type requires (one `cl_float`
for `CL_DEPTH`). The managed `Unsigned_Color` and `Float_Color` types have the
size, alignment and component offsets of `cl_uint4` and `cl_float4`, checked by
the oracle. New constants: `Image_Format_Mismatch` and the four image command
types. See the [OPENCL-018 record](qualification/opencl-018.md).

### Image mapping

`clEnqueueMapImage` and `CL_COMMAND_MAP_IMAGE` (0x11FC) are core 1.0.
The [C11 probe](../tests/image_mapping/abi/probe.c) checks `CL_API_CALL`
and all twelve parameters against the pinned header. The Ada caller tests
opaque queue/image identities, blocking flag, 64-bit flags, two const
three-`size_t` vectors, writable native row and slice pitches, wait count
and list, optional event and signed error outputs, and pointer identity.
High-bit patterns test transport, not valid device geometry. The pinned
[specification](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
requires a row pitch output in bytes; for an ordinary 2D image the slice
pitch output may be null and otherwise returns zero. Managed code passes
null and imposes no pixel alignment constraint on the returned row stride.

### Buffer mapping

| Minimum OpenCL | Raw imports and constants |
| --- | --- |
| 1.0 | `Enqueue_Map_Buffer`, `Enqueue_Unmap_Mem_Object`, `Map_Flags`, `Map_Read`, `Map_Write`, `Mem_Map_Count`, `Map_Failure`, `Command_Map_Buffer`, `Command_Unmap_Mem_Object` |
| 1.2 | `Map_Write_Invalidate_Region` |

`Enqueue_Map_Buffer` and `Enqueue_Map_Image` alone have pointer results. The
generator admits exactly an unqualified `void *` result for commands listed
in `policy.POINTER_RESULTS` and renders it as `System.Address`; `const void *`,
typed and double-pointer results stay unsupported. `Map_Flags` is a distinct full-width 64-bit bitfield.
`Errcode_Ret` and `Event_Ret` are writable thin pointers, and offset and size
are native `Size_T`. Pass the address returned by the map unchanged as
`Mapped_Ptr`.

The [independent map oracle](../tests/buffers/abi/map_oracle.c) statically
asserts both wrapped prototypes against `cl.h`, compares the flag and
pointer layouts and all seven new constants, and checks flag values with a
bit above 62, `size_t` offsets and sizes above 32 bits, nullable wait lists,
event and status outputs, the returned pointer, a null result with
`CL_MAP_FAILURE`, and exact pointer identity on unmap.

## Event commands and metadata

| Minimum OpenCL | Raw imports |
| --- | --- |
| 1.0 | `clRetainEvent`, `clReleaseEvent`, `clGetEventInfo`, `clWaitForEvents`, `clGetEventProfilingInfo` |
| 1.2 | `clEnqueueMarkerWithWaitList`, `clEnqueueBarrierWithWaitList` |

`CL_EVENT_CONTEXT`, `CL_COMMAND_USER`, and the wait error
`CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST` date to 1.1; the Raw binding
does not select user-event creation, mutation or callbacks. The event
symbols above remain direct imports and do not depend on the optional
core 2.0 queue constructor.

`cl_event` is an opaque, aligned handle. Wait and enqueue counts use unsigned
32-bit `cl_uint`; the list pointer is thin `access constant Event`, and the
enqueue output is separate writable `access Event`. Queries take a `Size_T`
capacity and optional writable `access Size_T` byte count. Selectors and
command identifiers use their distinct unsigned typedefs; execution status
is signed `cl_int`, application reference counts are `cl_uint`, and profiling
values are unsigned `cl_ulong`. The pinned-header oracle verifies signatures,
layouts, high-bit values, arrays, nullable pointers and output writes; a
separate check inspects loader exports. Native test hosts are Linux x86-64 and
AArch64; no Windows or 32-bit qualification is claimed.

## Program and compiler information

`Program` is a distinct opaque pointer-sized identity. The selectors
`Program_Info` and `Program_Build_Info` use `cl_uint` representation;
`Build_Status` uses signed `cl_int` representation. The negative values for
none, error and in-progress are not operation return codes.

The pinned `clCreateProgramWithSource` declaration is `const char **` for
source: pass `access Source_Char_Pointer` to the first of `Count` contiguous,
aliased pointer slots, each containing a thin C pointer to read-only
characters. The slots themselves are writable. `Count` is `UInt`;
`Lengths` is null or points to the first of `Count` contiguous native
`Size_T` values; each zero length or a null array selects native NUL
termination. Keep the slots, lengths and source bytes live during the call.
`Errcode_Ret` is an optional writable `Int` pointer. Raw callers may pass
multiple sources and control logical byte lengths explicitly.

`Build_Program` takes a native `UInt` count, a nullable thin pointer to the
device list, a nullable thin pointer to constant option characters, a
nullable `Program_Notify` C-convention access-to-procedure, and native
`User_Data`. With a non-null callback, follow OpenCL's lifetime and thread
rules, and contain all Ada exceptions before returning to C. The oracle
tests callback forwarding on the calling thread using a library-level Ada
subprogram. This is not managed callback registration. Program and build
queries use the same size/storage/returned-size protocol as discovery;
build queries additionally take a native device identity.

## Kernel information and work-group information

`Kernel` lowers the C `struct _cl_kernel *` typedef to a distinct private
pointer-sized identity. `Null_Kernel` is the native null pointer. Both
`Kernel_Info` and `Kernel_Work_Group_Info` have unsigned `cl_uint` layout.
`Create_Kernel` returns the opaque handle by value, accepts a read-only
`const char *` to contiguous NUL-terminated bytes, and can write the native
status to an optional `cl_int *`. Keep the name live through the call. The
retain/release calls take the kernel by value. Both query calls accept
native `size_t` capacity, a `void *` result and an optional writable
`size_t *` for the response byte count. The work-group call also takes a
`cl_device_id` by value; the managed API requires an explicit non-null one.

| Selector (`CL_KERNEL_` prefix) | Native value |
| --- | --- |
| `FUNCTION_NAME`, `ATTRIBUTES` | NUL-terminated native `char` array |
| `NUM_ARGS`, `REFERENCE_COUNT` | `cl_uint` |
| `CONTEXT`, `PROGRAM` | Borrowed `cl_context`, `cl_program` respectively |
| `WORK_GROUP_SIZE`, `PREFERRED_WORK_GROUP_SIZE_MULTIPLE` | `size_t` |
| `COMPILE_WORK_GROUP_SIZE` | Exactly three aligned consecutive `size_t` elements in X/Y/Z order |
| `LOCAL_MEM_SIZE`, `PRIVATE_MEM_SIZE` | `cl_ulong` (unsigned 64-bit, not native `unsigned long`) |

The pinned registry lists all five commands and the selector types in core
1.0; all selected selectors except `CL_KERNEL_ATTRIBUTES` also appear in the
registry's 1.0 block. `CL_KERNEL_ATTRIBUTES` is listed in core 1.2 and guarded
by `CL_VERSION_1_2` in the headers. The preferred multiple and private memory
selectors are unguarded in the current headers and listed under 1.0 in the
registry, but appear in the historical [OpenCL 1.1 specification][ocl11],
not [OpenCL 1.0][ocl10] (both §5.7.3). Do not infer their availability on a
1.0 ICD from the declaration inventory. The managed API returns
unsupported-selector or incompatible-device errors directly rather than
inventing values. Native qualification probes layouts, pointers, symbols and
values above 32 bits without allocating large buffers; it does not establish
full conformance to any OpenCL version.

[ocl10]: https://registry.khronos.org/OpenCL/specs/opencl-1.0.pdf
[ocl11]: https://registry.khronos.org/OpenCL/specs/opencl-1.1.pdf

## Kernel argument storage

`Set_Kernel_Arg` imports `clSetKernelArg`: opaque kernel by value, zero-based
unsigned 32-bit `cl_uint` index, native `size_t` byte count, `const void *`
as `System.Address`, and signed `cl_int` status. The IR retains constness;
the Ada address carrier does not enforce it. Pass naturally aligned storage
live until return; the native call copies its bytes. For a buffer, pass the
address of a `cl_mem` object containing the handle, with size `sizeof(cl_mem)`
(8 bytes, 8-byte alignment on the qualified Linux targets), **not** the
handle as a data address or the allocation size. Local allocation passes a
null pointer and a positive native byte count in the managed API.

| OpenCL C scalars | Raw Ada types | Width |
| --- | --- | --- |
| `char`, `uchar` | `Char`, `UChar` | 8 bits, signed and unsigned |
| `short`, `ushort` | `Short`, `UShort` | 16 bits, signed and unsigned |
| `int`, `uint` | `Int`, `UInt` | 32 bits, signed and unsigned |
| `long`, `ulong` | `Long`, `ULong` | 64 bits, signed and unsigned |
| `float` | `Float` (`Interfaces.C.C_float` parent) | IEEE binary32 |
| `double` | `Double` (`Interfaces.C.double` parent) | IEEE binary64 |

The pinned non-Windows Khronos header typedefs `cl_float` and `cl_double` to
C `float` and `double`; the XML adds their natural 4- and 8-byte alignments.
The C oracle uses independent sizes, alignments, distinctive bit patterns and
constants on Linux x86-64 and AArch64. Its wrapped calls are separate from the
actual loader export check. Host FP64 layout does not imply device support.
`cl_bool` is a host API boolean, not a typed OpenCL C kernel bool argument.
Half, vectors, structures/unions, arbitrary records and byte/address managed
setters and SVM are out of scope.

Image and sampler arguments use the same indirection as buffers: the address
of a `cl_mem` or `cl_sampler` object with its `sizeof` (8 bytes, 8-byte
alignment on the qualified targets). A null handle in storage and a null value
pointer are different requests.

### Sampler commands

`clCreateSampler`, `clRetainSampler`, `clReleaseSampler` and
`clGetSamplerInfo` (core 1.0) are generated as `Create_Sampler`,
`Retain_Sampler`, `Release_Sampler` and `Get_Sampler_Info`. `cl_sampler` is an
opaque pointer with `Null_Sampler`; `cl_addressing_mode`, `cl_filter_mode` and
`cl_sampler_info` are distinct unsigned 32-bit types; `normalized_coords` is
the unsigned `cl_bool`. `clCreateSampler` is deprecated in OpenCL 2.0 and
remains part of the 1.2 API. `clCreateSamplerWithProperties` is not selected.
[`sampler_oracle.c`](../tests/samplers/abi/sampler_oracle.c) checks these
against the pinned `cl.h`. See the [OPENCL-019 record](qualification/opencl-019.md).

### User event commands

`clCreateUserEvent` and `clSetUserEventStatus` (core 1.1) are generated as
`Create_User_Event` and `Set_User_Event_Status`: a context and a nullable
`access Int` returning `Event`, and an `Event` with a signed `Int` execution
status returning `Int`. `CL_COMMAND_USER` is `Command_User` (`16#1204#`) in the
unsigned `Command_Type`.
[`user_event_oracle.c`](../tests/user_events/abi/user_event_oracle.c) checks
the prototypes, representations, constants and full-width status forwarding
against the pinned `cl.h`. See the [OPENCL-020 record](qualification/opencl-020.md).

### Program binaries

`clCreateProgramWithBinary` (core 1.0) is `Create_Program_With_Binary`:
context, `UInt` device count, read-only device array, read-only native `size_t`
array, `access Binary_Byte_Pointer` to the pointer array, and two nullable
`access Int` outputs for the per-device and creation statuses.
`clGetProgramInfo` returns `CL_PROGRAM_BINARY_SIZES` as a `size_t` array and
fills `CL_PROGRAM_BINARIES` through an array of caller pointers.
`cl_program_binary_type` is an unsigned 32-bit value.
[`program_binary_oracle.c`](../tests/program_binaries/abi/program_binary_oracle.c)
checks prototypes, strides, constants, full-width counts and signed statuses
against the pinned `cl.h`.

## Device partitioning commands

`clCreateSubDevices`, `clRetainDevice` and `clReleaseDevice` (core 1.2) are
generated as `Create_Sub_Devices`, `Retain_Device` and `Release_Device`.
`cl_device_partition_property` is `intptr_t`: `Device_Partition_Property` is a
distinct **signed** pointer-width derivation of `Intptr_T`, and the property
list is an `access constant` pointer to its first word.
`cl_device_affinity_domain` is `cl_bitfield`: `Device_Affinity_Domain` is an
**unsigned 64-bit** type. They are separate representations and are qualified
separately. `Out_Devices` and `Num_Devices_Ret` are nullable.

The six `Device_Info` selectors 0x1042 to 0x1047, the four property constants
(`Device_Partition_By_Counts_List_End` is zero), the six affinity bits and the
errors -18 and -68 are generated. `cl_ext_device_fission` declarations are not
selected.
[`partitioning_oracle.c`](../tests/partitioning/abi/partitioning_oracle.c)
checks these against the pinned `cl.h`. See the
[OPENCL-021 record](qualification/opencl-021.md).

## NDRange enqueue

The generated `Enqueue_ND_Range_Kernel` directly imports
`clEnqueueNDRangeKernel`: queue, kernel, `UInt` dimension count, three
read-only native `size_t` pointers, `UInt` event count, read-only event-list
pointer, writable event-output pointer, and signed `Int` status. Optional
pointers map to native null. The managed path passes first-element pointers
to contiguous aliased C arrays, never array descriptors. Synchronous `Run`
passes zero and two null event pointers. Asynchronous `OpenCL.Events.Execution`
uses the very same import, with a separate writable event slot and the
ordered contiguous dependency array (null for zero dependencies).
The C oracle checks the exact Khronos prototype, pointer alignment and
ordering, full-width counts, distinct high bits in `size_t` elements, null
and non-null optional pointers, writable event output separate from dependency
storage, exact native statuses, and `CL_COMMAND_NDRANGE_KERNEL`. The local-memory
capacity selector returns `cl_ulong`, not `size_t`. The system loader symbol
is checked separately from linker interposition.

### Kernel argument metadata (OpenCL 1.2)

`clGetKernelArgInfo` takes a kernel, `cl_uint` index, `cl_kernel_arg_info`
selector, native `size_t`, writable `void *` and `size_t *`, returning signed
`cl_int`. Selectors and address/access qualifiers are `cl_uint`, not C enums;
type qualifiers are a `cl_bitfield` (`cl_ulong`). The independent C11 oracle
in `tests/kernel_argument_info/abi` checks the pinned prototype including
`CL_API_CALL`, layouts, all selected constants, full-width argument passing
and signed status return against the generated Ada import. Availability of
this loader symbol says nothing about a particular program's metadata.

### Separate compilation (OPENCL-024)

The [C oracle](../tests/compilation/abi/compilation_oracle.c) checks both
`CL_API_CALL` prototypes against pinned headers at `CL_TARGET_OPENCL_VERSION=120`.
`const cl_program *` and `const cl_device_id *` address arrays of handles,
not arrays of pointers to handle slots. `const char **` addresses writable
pointer slots to immutable bytes. Device and input counts are `cl_uint`;
status is signed `cl_int`, returned directly for compilation and through a
writable pointer for linking. `clLinkProgram` returns a `cl_program` by value.
Both take the same nullable `CL_CALLBACK` program notification and `void *`
as `clBuildProgram`. Wrapped forwarding tests and real loader export checks
are separate; the complete legacy loader includes both commands.

A `cl_uint` count declared too wide or signed can still arrive intact in a
register, so forwarding tests alone do not qualify the declaration.
[Compilation_Declarations](../tests/compilation/abi/compilation_declarations.ads)
restates both Ada profiles as renamings, which are illegal unless every parameter
type matches, and the oracle compares the size, alignment and range of `UInt`
with the pinned `cl_uint`.
