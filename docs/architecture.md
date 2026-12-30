# Handwritten OpenCL API architecture

[`OpenCL.Raw`](../src/opencl-raw.ads) remains a separately usable, generated
ABI interface. Its [coverage](../generated/coverage.md) describes declarations,
not high-level functionality or supported device features. The library links
the system loader and uses the Linux dynamic linker for the optional modern
queue constructor. There are no production C adapters.

The [managed runtime inventory](qualification/opencl-compat-003.md) is separate
from Raw declaration coverage. In particular, both NDRange paths query
`CL_PROGRAM_BINARY_TYPE` during preflight, so the managed dispatch floor is
1.2 even though its enqueue command is from 1.0. Managed event wait lists
query `CL_EVENT_CONTEXT` (1.1); marker and barrier submission use the 1.2
wait-list entry points. The linked surface has 46 direct OpenCL imports,
including those 1.2 entry points, the 1.2 `clEnqueueFillBuffer` used by
`Buffers.Fill` and the 1.2 `clCreateImage` used by `Images.Create_2D`.
Images are additionally an optional *device capability*: no core version,
including 3.x, implies `CL_DEVICE_IMAGE_SUPPORT`. An old device behind a compatible loader is
not the same as a loader that lacks them. A resolved modern queue symbol is
not proof that a particular device supports the request; native errors are
preserved and there is no implicit fallback.

## Public packages and coverage

| Ada package | Handwritten coverage |
| --- | --- |
| [`OpenCL.Results`](../src/opencl-results.ads) | Shared outcome kinds, optional original status, generic scalar/sequence results, and a common string result |
| [`OpenCL.Discovery`](../src/opencl-discovery.ads) | Distinct private borrowed `Platform` and `Device` identities, native-width numeric subtypes and per-call limits |
| [`OpenCL.Discovery.Platforms`](../src/opencl-discovery-platforms.ads) | `Enumerate` and all 5 generated platform selectors: `Name`, `Vendor`, `Version`, `Profile`, `Extensions` |
| [`OpenCL.Discovery.Devices`](../src/opencl-discovery-devices.ads) | Filtered `Enumerate` and all 14 generated device selectors: `Name`, `Vendor`, `Driver_Version`, `Version`, `Profile`, `Extensions`, `Kind`, `Vendor_ID`, `Compute_Units`, `Max_Work_Item_Dimensions`, `Max_Work_Group_Size`, `Max_Work_Item_Sizes`, `Global_Memory_Size`, `Available`; the OpenCL 1.2 partition queries `Parent`, `Max_Sub_Devices`, `Partition_Properties`, `Partition_Affinity_Domains`, `Partition_Type`, `Reference_Count` |
| [`OpenCL.Devices.Partitioning`](../src/opencl-devices-partitioning.ads) | Limited `Sub_Devices` owner: `Partition_Equally`, `Partition_By_Counts`, `Partition_By_Affinity_Domain`, `Retain`, `Borrow`, `Borrow_All`, `Length`, `Held_References`, `Is_Open`, `Close` |
| [`OpenCL.Discovery.Borrowing`](../src/opencl-discovery-borrowing.ads) | Exact raw `Borrow` overloads and `View` of a trusted raw device; no transfer or retain |
| [`OpenCL.Contexts`](../src/opencl-contexts.ads) | Limited `Context`, `Create` overloads, `Close`, `Is_Open`, `Borrow`, `Reference_Count`, `Number_Of_Devices`, `Associated_Devices`, `Platform_Property`, and scalar result instances `Counts` and `Platforms` |
| [`OpenCL.Command_Queues`](../src/opencl-command_queues.ads) | Limited queue owner, explicit legacy and property-based creation, four metadata queries, `Flush` and `Finish` |
| [`OpenCL.Buffers`](../src/opencl-buffers.ads) | Limited buffer owner, five metadata queries, bounded host `Write` and `Read`, synchronous device `Copy` and `Fill` |
| [`OpenCL.Buffers.Mapping`](../src/opencl-buffers-mapping.ads) | Limited `Mapped_Region` owner: blocking `Map` (mode and flag-mask forms), `Is_Mapped`, `Length`, `Access_Mode`, `State`, `Status`, bounded `Read` and `Write`, `Unmap`, `Synchronize`, `Close` |
| [`OpenCL.Images`](../src/opencl-images.ads) | Limited 2D `Image` owner: `Create_2D`, `Close`, `Is_Open`, `Borrow`, six metadata queries; `Supports_Images`, `Max_2D_Size`, `Supported_Formats`; reviewed `Managed_Format` policy; blocking tightly packed `Write` and `Read` |
| [`OpenCL.Images.Mapping`](../src/opencl-images-mapping.ads) | Limited mapped 2D rectangle, bounded pitched access, explicit unmap completion and cleanup |
| [`OpenCL.Images.Operations`](../src/opencl-images-operations.ads) | Synchronous device `Copy`, typed `Fill`, `Copy_To_Buffer` and `Copy_From_Buffer` for managed images |
| [`OpenCL.Events.User_Events`](../src/opencl-events-user_events.ads) | Limited `User_Event` owner: `Create`, `Is_Open`, `Borrow`, `State`, `Execution_Status`, `Complete`, `Fail`, `Close` |
| [`OpenCL.Programs`](../src/opencl-programs.ads) | Limited source program owner, four program metadata queries, synchronous `Build`, and three per-device build queries |
| [`OpenCL.Programs.Binaries`](../src/opencl-programs-binaries.ads) | Binary sizes and type, bounded export for a selected device, and creation from a binary for a selected device |
| [`OpenCL.Kernels.Argument_Info`](../src/opencl-kernels-argument_info.ads) | Optional names, type spellings and lossless qualifier observations on an existing kernel |
| [`OpenCL.Kernels`](../src/opencl-kernels.ads) | Limited named kernel owner, six kernel information queries, and five explicit-device work-group queries |

Discovery never chooses a platform or device on the caller's behalf. Device
enumeration requires an explicit platform. `All_Types` is the OpenCL special
mask; use the Ada `or` operator to combine the named flag constants. Zero
and unknown filter bits are rejected locally, except for `All_Types` itself.
The type returned by `Kind` preserves all 64 bits, including unknown bits.

Identities are comparable by equality within their own type. Copying an
identity does not retain it; discarding one does not release it. Identities are
valid only as long as the runtime says they are; a default-initialized identity
is rejected without calling C. Managed consumers never manage C pointers or
native information buffers.
Results are ordinary Ada values and can outlive the scratch buffers. All
collections are one-based and enumeration preserves the runtime's order.

## Result convention

Check `Kind` before accessing `Value`, which exists only on `Success`. Sequence
`Length` is zero on failure, and also on success for a valid empty string.
Use `Status.Present` before reading `Status.Code`:

| Kind | Meaning and status |
| --- | --- |
| `Success` | Validated value or successful operation; `Build` and event enqueue/wait also report the native success code |
| `No_Platforms` | Zero platform count (no status) or `CL_PLATFORM_NOT_FOUND_KHR` (preserved) |
| `No_Matching_Devices` | Zero device count (no status) or `CL_DEVICE_NOT_FOUND` (preserved) |
| `Runtime_Failure` | Other non-success runtime statuses are preserved exactly, including invalid selectors or stale identities rejected by OpenCL |
| `Invalid_Argument` | Local validation (e.g., default identity or invalid filter); no status |
| `Resource_Limit` | A configured cap, representational bound or scratch/result storage failure; retain the original fill error if it triggered the growth check |
| `Inconsistent_Response` | Malformed bytes/counts, null handles, invalid Booleans or stable dimension disagreement; retain the original fill error if it triggered the growth check |
| `Retry_Exhausted` | Evidence of a count/size change on the final attempt; retain the last fill error if there was one |
| `Entry_Point_Unavailable` | The requested optional loader export could not be resolved; no OpenCL status |

Do not translate `CL_INVALID_VALUE` into `Invalid_Argument` or synthesize a
C code for a local failure. Future packages should share these classifications
where applicable. The outcome model describes operation failures, not Ada
programming errors such as reading the absent variant of a result or exhausting
storage when a caller later copies a result.

## Limits, storage and retries

`Limits` defaults to 4,096 platforms, 4,096 devices per platform, 1,048,576
C information bytes per query and three attempts (including the initial one).
Zero count/byte limits disallow allocations of that kind, not querying whether
enumeration is empty. Fixed-size scalar calls also honor the byte limit and
make one call. A caller may raise limits, but cannot bypass representability
checks or physical storage constraints. Byte accounting excludes Ada result
copies, allocator metadata and runtime allocations. Scratch arrays have
checked layout and alignment and are reclaimed on every return or exception.

- **Enumeration:** A count probe is followed by up to `Max_Attempts` fills.
  An over-capacity total on success becomes the next capacity. Smaller totals
  consume only the reported prefix. Zero and the matching not-found code end
  enumeration immediately. Null or unwritten handles in the prefix are errors.
  A count output left untouched fails closed at the representational bound,
  rather than being mistaken for an empty result.
- **Strings:** A size probe is followed by up to `Max_Attempts` fills. Growth
  after `CL_INVALID_VALUE` is retried only if an independent size probe succeeds
  and confirms a larger size. Otherwise the original fill error is returned.
  A smaller successful byte count needs an exact-size confirmation fill, so a
  preinitialized byte cannot be mistaken for a terminator. A valid result has
  exactly one final C NUL in the reported bytes, no earlier NUL, and is returned
  as a one-based Ada `String` with the NUL removed. No encoding is assumed.
- **Work-item limits:** Each attempt reads the dimension count and probes the
  array size. A size/count disagreement is retried only if a second dimension
  query shows the count changed. `CL_INVALID_VALUE` on fill uses the same
  independent growth confirmation as strings. Returned lengths must be
  divisible by native `size_t` stride, fit the buffer, and agree with the
  dimension count. Zero dimensions or zero-valued limits are invalid. Result
  index 1 corresponds to OpenCL dimension 0.
- **Scalars:** Returned bytes must exactly match the selected representation.
  Native `size_t` and the 64-bit `cl_ulong` are not narrowed; `cl_bool` converts
  only after verifying it is exactly `CL_FALSE` or `CL_TRUE`.

The private `OpenCL.Queries` package owns the fixed-size, string and contiguous
array protocols. Bind a handle and selector in a local Ada function that calls
Raw, then pass it to the helper. Contexts extend the array helper to definite
opaque handles initialized to null. Event queries reuse the fixed-size helper
without introducing new C adapters. Raw handles
and storage addresses are implementation details of this layer.

There is no discovery cache or shared error state. The binding does not add
synchronization to the loader or vendor ICD. Calls that the runtime allows to
overlap use independent Ada scratch storage and results. No operation promises
an atomic snapshot across multiple calls; changes that do not affect reported
sizes/counts cannot be detected. As with Raw, an in-process ICD must honor
buffer capacities and C pointer lifetimes. The binding validates the protocol
and detectable incomplete writes, but cannot sandbox a driver or prove that
each byte of a fixed-width scalar was written if the ICD falsely reports success.

## Structured runtime and compiler capabilities

`OpenCL.Discovery.Platforms` and `OpenCL.Discovery.Devices` report structured
runtime versions and inventories using `OpenCL.Versions` (the short name for
`OpenCL.Discovery.Versions`). On legacy implementations, only the runtime
major/minor and extension names are necessarily available. A packed numeric
reply carries its patch explicitly; the legacy text does not.

Device runtime and backwards-compatible OpenCL C versions are independent.
The compiler flag covers source or IL. Neither that flag nor a runtime version
is evidence that a particular OpenCL C version, extension or optional feature
is supported. Read the appropriate inventory and use `Versions.Find` for an
exact, case-sensitive lookup. Only an available inventory can report a miss;
unavailable and failed are separate lookup results. See the
[qualification record](qualification/opencl-compat-002.md) for selector rules.

## Device partitioning and sub-devices

[`OpenCL.Discovery.Devices`](../src/opencl-discovery-devices.ads) has bounded
typed queries for partitioning (OpenCL 1.2), and
[`OpenCL.Devices.Partitioning`](../src/opencl-devices-partitioning.ads) owns
sub-devices. Sub-devices are ordinary `Discovery.Device` identities: there is no
second identity type.

### Capability queries

| Query | Result | Notes |
| --- | --- | --- |
| `Parent` | `Lineage` | A root device is success with `Is_Root`; a failed query is a failure. |
| `Max_Sub_Devices` | count | Zero is a valid observation. |
| `Partition_Properties` | property words | One final zero is removed. Unknown values are preserved. |
| `Partition_Affinity_Domains` | 64-bit mask | Every bit is preserved. |
| `Partition_Type` | property words | The creation list as reported, terminators included. |
| `Reference_Count` | positive count | An observation only. |

Property words are native signed `intptr_t`; the affinity mask is an unsigned
64-bit `cl_bitfield`. Lists use the common byte bound and retry policy, and a
partial word, unwritten storage or a missing terminator is
`Inconsistent_Response`. Neither a query nor a partition request consults a
version report: a device that rejects the selectors returns its native status.

### Requests

Each request validates its arguments locally (positive counts, a nonempty count
list, a sum representable in `cl_uint`, exactly one named affinity bit), then
requires the scheme to be advertised and the request to fit
`CL_DEVICE_MAX_COMPUTE_UNITS` and `CL_DEVICE_PARTITION_MAX_SUB_DEVICES`. The
native lists are

| Scheme | Words |
| --- | --- |
| Equally | `0x1086, n, 0` |
| By counts | `0x1087, c1, ..., cN, 0 (count list), 0 (property list)` |
| Affinity domain | `0x1088, domain, 0` |

There is one count query and at most one creating call. `Partition_Result`
reports the stage reached: `Request`, `Capability`, `Count_Query`, `Creation`
or `Created`. There is no retry and no fallback to another scheme. `Limits`
bounds the count entries, returned sub-devices and both native arrays. All
ownership storage is allocated before the creating call.

### Ownership

| Fact (pinned specification) | Binding rule |
| --- | --- |
| `clRetainDevice`/`clReleaseDevice` leave a root device unchanged. | Root devices are never retained, owned or released. |
| Releasing a reference that was not obtained by creation or retain is undefined. | An owner releases only what it acquired. |
| A sub-device is deleted when its count is zero and attached objects are released. | Contexts and queues keep the native object; no Ada pointer does. |

References are taken only from a consistent reply: `CL_SUCCESS`, a count between
one and the queried count (exactly the requested number for by-counts), that
many distinct non-null identities other than the parent, and nothing written
beyond them. Any other reply owns **and releases nothing**, so a defective
runtime may leak objects rather than have an unowned handle released.

`Close` releases each held reference once, in creation order. Successful
releases are committed individually and only failed ones remain for another
`Close`. Finalization makes one pass and abandons what it cannot release.
`Retain` gives a second owner its own reference after confirming the device has
a parent.

Partitioning a sub-device takes no reference to it. The specification does not
state that a parent stays alive for its children: keep the parent's owner open
while the parent identity is used.

**Releasing a sub-device is releasing a non-event object.** The
[user event restriction](#managed-user-events) applies to `Close` and to
finalization. Declaration order fixes finalization order only; nothing is
signaled, waited for or synchronized implicitly.

### Sub-device identities in contexts and programs

**Specification.** Contexts may be created from sub-devices and
`CL_CONTEXT_DEVICES` lists the devices and sub-devices in the context. A program
created from source is associated with the devices of its context.

**Binding rule.** `Programs.Associated_Devices` is the authoritative build list.
`Programs.Build` accepts only identities in it, as it did before OPENCL-021. It
makes no ancestry query, and no record of the devices given to
`Contexts.Create` is kept.

**Observed limitation, not an OpenCL guarantee.** PoCL 6.0 and 5.0 report the
**root** device in `CL_CONTEXT_DEVICES` and `CL_PROGRAM_DEVICES` for a context
created from sub-devices, while `CL_QUEUE_DEVICE` reports the sub-device. There,
`Build` rejects the sub-devices themselves with `Invalid_Argument`. Build for the
reported devices and execute on the sub-device queues:

```ada
declare
   Targets : constant Discovery.Devices.Lists.Result := Programs.Associated_Devices (Program);
begin
   case Targets.Kind is
      when Results.Success =>
         Build_Result := Programs.Build (Program, Targets.Value);
      when others =>
         Build_Result := (Targets.Kind, Targets.Status);
   end case;
end;
```

The specification lets an executable built for a parent device serve all its
sub-devices. Code written this way also works where the list names the
sub-devices. A sibling that the list does not name is rejected by the binding,
even where the runtime's own `clBuildProgram` accepts it (PoCL 6.0 does).

[Separate compilation](#managed-separate-compilation) follows the same rule:
`Compile` accepts only devices in the program's list and `Link` only devices in
the context's list. Neither substitutes a parent for a sub-device.

## Managed context ownership and queries

`Create` requires an empty owner, an explicit borrowed platform and either a
nonempty borrowed device collection or a valid device-type mask. It forwards
the exact device identities and order; the runtime decides whether those
devices belong to that platform. Explicit-device creation checks the slot count,
native count representability and the combined scratch byte bound before
allocating. Filter creation checks the property storage bound but cannot cap
the runtime's own device selection. There is no implicit platform selection.

The private property helper constructs `[CL_CONTEXT_PLATFORM, platform word, 0]`
in aligned contiguous native signed storage. The platform word is obtained by
a size-checked bit reinterpretation of the actual Raw platform handle, not by
an integer cast from an Ada discovery record. The list is valid for the whole
native call; only access to its first element crosses the ABI. No public API
accepts arbitrary property keys or permits high-level callback registration.

An Ada context starts empty and cannot be assigned or copied. Successful
creation publishes exactly one reference, with no implicit retain. A default
or closed owner does not call the runtime when closed or queried. `Borrow`
does not retain, extend the lifetime, or authorize release. A future child
operation must keep its source owner alive during the native call and must
document any reference it explicitly acquires. The same rule applies to
associated device views while they depend on a context for validity.

`Close` releases once. Success empties the owner; failure preserves the
original status and leaves the owner open. The caller may retry explicitly.
Finalization makes at most one best-effort release attempt if still open,
including during exception unwinding. It neither propagates exceptions nor
guarantees that a failing native release freed anything. Releasing this
reference does not guarantee destruction if another native reference exists.
There is no managed retain or shared reference-counted Ada owner in this API.

Creation checks the handle and status independently. A null handle with a
native error reports that error (`No_Matching_Devices` for `CL_DEVICE_NOT_FOUND`).
A null success or a non-null error is inconsistent, with the original code
preserved. `cl_int`'s minimum is reserved as an unwritten-status sentinel;
that value is not an OpenCL creation status. A missing status does not publish
an owner, even with a non-null handle. The binding does not guess ownership or
release an untrusted handle in a malformed response.

`Reference_Count` and `Number_Of_Devices` report nonzero full-width `cl_uint`
observations, not synchronization primitives. `Associated_Devices` checks
nonzero count, byte stride, alignment, limits and non-null slots. It retries
only bounded confirmed growth or count changes, then returns the runtime
order without partial results. `Platform_Property` reads the runtime's
list and validates its exact supported layout, selected platform identity
and terminator; it does not simply return a cached value or support extensions.
Neither reference counts nor query success influence ownership. Independent
owners share no mutable Ada state; using the same owner concurrently with
creation, close or finalization requires caller synchronization. The runtime
is trusted to honor capacities, pointer lifetimes and ownership contracts.

## Managed host command queues

`OpenCL.Command_Queues.Create` takes an empty limited owner, an open
`Contexts.Context`, an explicit `Discovery.Device`, `Host_Properties`, and
an explicit creation path. It borrows both identities without enumeration or
selection. A closed context, invalid device, or live destination is rejected
locally. OpenCL checks compatibility and capability support, and its errors
are preserved. The default options request in-order execution without
profiling; either or both Boolean options can be enabled. The modern path
uses a bounded stack list of three aligned unsigned native words, distinct
from the context's signed pointer-sized words. The legacy path passes the
native mask by value. After local validation and the storage-budget check,
the modern path looks up the core symbol only through the already-linked
`libOpenCL.so.1` handle. If it is unavailable, no constructor is called and
the owner remains empty. Finding the export is not a device capability check:
native failures still preserve their original status. There is no fallback
between the paths, no version parsing, and no process-global Ada cache.

The queue owner stores only its own handle. Successful, validated creation
transfers one native queue reference; contradictory status/handle pairs and
unwritten status are rejected without publishing or releasing an untrusted
handle. The pinned OpenCL `clReleaseContext` contract defers context deletion
until the reference count reaches zero **and** attached objects (including
queues) are released. There is no Ada access to the source owner and no
additional context retain. Explicit parent close, parent finalization, and
reusing that owner for a new native context therefore do not change the
identity associated with an existing queue. Closing one queue does not
invalidate other queues attached to the same context.

`Close` releases one reference, clearing the owner only on success. Empty
close is a local success. Finalization attempts release once if still open
and suppresses exceptions; it cannot guarantee cleanup after native failure.
Native release implicitly flushes; actual deletion also depends on other
references and completion of queued work. Neither path calls `Finish`.

Fixed-size queries check byte counts, alignment and configured bounds, and
reject null associated identities. `Associated_Context` returns an opaque,
comparable `Context_Identity`; `Associated_Device` returns a borrowed
`Discovery.Device`. Both are valid for use while the issuing queue remains
open. `Borrow` is an explicit Raw bridge, not a transfer or retain. The
property mask preserves unknown bits, and reference count is an observation,
not an ownership test. Neither information queries nor ownership inspection
flush or wait. `Flush` issues previously queued work; `Finish` waits for its
completion under the native contract and may block without a timeout or
cancellation guarantee. Both reject empty owners locally.

Synchronize accesses to an owner with creation, close and finalization of
that owner, including keeping the source context open during queue creation.
Independent Ada owners have no shared mutable Ada bookkeeping. See the
[ABI policy](abi.md) and the [discovery](qualification/opencl-004.md),
[context](qualification/opencl-005.md) and [queue](qualification/opencl-006.md)
qualification records for evidence and limitations.

## Managed buffers and blocking transfers

`OpenCL.Buffers.Buffer` is a limited, initially empty owner. `Create` takes
an open context, a positive byte count representable by native `size_t`,
and one of `Read_Write`, `Read_Only` or `Write_Only`. These are **kernel**
access modes, not host access restrictions. `Create` supplies a null host
pointer and does not accept arbitrary flags, `USE_HOST_PTR`, `COPY_HOST_PTR`,
`ALLOC_HOST_PTR` or host-access flags. A validated success publishes one
reference; unwritten status or contradictory status/handle pairs publish none.

`Close` releases that reference once and clears the owner only on native
success; failures preserve the handle and original status so the caller can
retry. An empty close makes no native call. Scope exit makes one best-effort
attempt and contains exceptions; it cannot guarantee cleanup if release
fails. No cleanup flushes or finishes a queue. `Borrow` and `Associated_Context`
return borrowed native identities, not references the caller should release.
No extra context retain or Ada pointer to the parent is stored. Queue and
memory attachments independently keep the native context alive after its
last application reference is released. Neither owner relies on the other.

The five memory queries use fixed-size aligned native storage and validate
returned byte counts. They preserve native widths, including unknown flag
bits and unrecognized object-type values. A null associated context is a
malformed response. Reference counts are observations, not synchronization
guarantees. `Discovery.Limits.Max_Information_Bytes` bounds each metadata
query, independently of the transfer cap.

`Read` and `Write` take a `Byte_Array` of contiguous unsigned octets with
one-byte alignment. Use an aliased object with an unconstrained nominal
subtype, for example `Host : aliased Byte_Array := [10 .. 17 => 0];`. The
array's actual lower bound may be any `Integer`; only the first component's
address and length go to C. The binding neither allocates nor copies host
storage. Offset and length are checked for native representability before
use. By default, each call can transfer at most 1 MiB; an explicit
`Max_Transfer_Bytes` overrides the cap and zero disables nonempty transfers.

Empty arrays, closed owners, out-of-range intervals and mismatched native
context identities are rejected locally; representational and budget limits
return `Resource_Limit`. The size check uses `Count <= Size - Offset` only
after verifying `Offset <= Size`. Any validation query failure prevents
enqueue and preserves its outcome, including the original native error.
Both transfers enqueue `CL_TRUE` with no wait list and no output event.
The wrapper performs no implicit `Flush`, `Finish`, retain or release.

Successful return means the native read or write has completed. This is not
a timeout, cancellation facility, or guarantee about other queued work. A
native read error may leave some destination bytes changed. Synchronize owner
creation, close and finalization against their use, and overlapping host
storage access. Independent operations remain subject to the native runtime's
threading and ordering contracts. See the [qualification record](qualification/opencl-007.md).

## Managed buffer copy and fill

`Copy` (core 1.0 `clEnqueueCopyBuffer`) and `Fill` (core 1.2
`clEnqueueFillBuffer`) are synchronous device-side commands. Neither moves
bytes through the host, and `Fill` is never emulated with host writes. Both
take an explicit queue and buffer owners, and return a `Command_Result`:

| Field | Meaning |
| --- | --- |
| `State` | `Not_Enqueued`, `Enqueue_Failed`, `Completed` or `Completion_Unknown` |
| `Rejected_At` | The validation step that prevented enqueue, or `No_Rejection` |
| `Validation` | Local rejection kind, or a preserved native metadata failure |
| `Enqueue_Status` | Present exactly when enqueue was called, including success |
| `Finish_Status` | Present exactly when `clFinish` was called, including success |

Validation runs in `Command_Step` order: open owners, positive length,
the pattern size (1, 2, 4, 8, 16, 32, 64 or 128 bytes) for `Fill`, `size_t`
representability, offset and length alignment to the pattern for `Fill`,
`Max_Transfer_Bytes`, same-owner overlap for `Copy`, each buffer's checked
range (subtraction only; `Offset <= Size` first), the queue context, and each
buffer context. Representability and the transfer cap return
`Resource_Limit`; native query failures keep their exact status.

After validation the command is enqueued once with no wait list or event.
A native rejection is `Enqueue_Failed`; `Finish` is **not** called and no
resubmission is attempted. Only an accepted command is followed by exactly
one `clFinish` on the same queue: success is `Completed`, failure is
`Completion_Unknown` with its exact status. In the latter case the command
may still be in flight or may have completed; do not reuse the affected
bytes, resubmit, or close the queue until it has been synchronized again.
`Finish` waits for all earlier work on that queue, not just this command, and
there is no timeout or cancellation. Out-of-order queues need dependencies
established by the caller.

Overlap is only detected for two regions of the **same owner**. Distinct
owners can alias one native allocation (for example Raw sub-buffers of one
parent); the runtime is then responsible and its status (such as
`CL_MEM_COPY_OVERLAP`) is preserved in `Enqueue_Status`. Oclgrind 21.10 does
not detect that aliased case; see the [qualification record](qualification/opencl-015.md).

Sub-buffers (`Create_Sub_Buffer` with `Buffer_Region`) and rectangular
reads, writes and copies are Raw only. Managed sub-buffer ownership and
managed rectangular transfers are deferred.

## Managed mapped regions

[`OpenCL.Buffers.Mapping`](../src/opencl-buffers-mapping.ads) gives bounded
host access to one **blocking** mapping (`clEnqueueMapBuffer`, core 1.0;
`Write_Invalidate` uses a core 1.2 flag). The mapped address is never
exposed: `Read` and `Write` copy between the region and Ada `Byte_Array`
values, checking the state, the access mode, `Offset <= Length`,
`Bytes <= Length - Offset` (no sum is formed) and a per-call
`Max_Access_Bytes`. Mapping is not claimed to be zero-copy, pinned or faster
than `Buffers.Read`/`Write`.

| `Map_Mode` | Native flags | `Read` | `Write` |
| --- | --- | --- | --- |
| `Read_Only` | `CL_MAP_READ` | yes | refused |
| `Write_Only` | `CL_MAP_WRITE` | refused | yes |
| `Read_Write` | `CL_MAP_READ \| CL_MAP_WRITE` | yes | yes |
| `Write_Invalidate` | `CL_MAP_WRITE_INVALIDATE_REGION` | refused (contents unspecified) | yes |

The flag-mask `Map` overload accepts exactly these four masks; zero, unknown
bits and any combination of `CL_MAP_WRITE_INVALIDATE_REGION` with
`CL_MAP_READ` or `CL_MAP_WRITE` are rejected at `Flags` before any native
call. Validation then checks a positive length, `size_t` and host-offset
representability, `Max_Map_Bytes`, the checked buffer range, and the queue
and buffer contexts (native statuses preserved), in `Map_Step` order.

### References and lifetime

Before mapping, the region retains the buffer and then the queue
(`clRetainMemObject`, `clRetainCommandQueue`). A failed queue retain rolls
back the buffer retain; a failed rollback leaves exactly that reference as
`Cleanup_Debt`. The region stores only native handles it owns, never an Ada
access to the original owners, which may then be closed or finalized while
the region stays usable. The buffer reference is needed until the unmap has
completed and the queue reference until then too, since the unmap and the
recovery `clFinish` use it.

### State machine

| State | Host access | Operations |
| --- | --- | --- |
| `Empty` | none | `Map`; `Close` is a no-op |
| `Mapped` | by mode | `Read`, `Write`, `Unmap`; `Close` refuses |
| `Unmap_Pending` | **none** | `Synchronize`; `Close` refuses |
| `Unmapped` | none | `Close` |
| `Failed` | none | `Close` (if the mapping state is unknown, the buffer reference is abandoned; the event and queue references are released) |
| `Cleanup_Debt` | none | `Close` retries exactly the failed releases |

- **Map.** `clEnqueueMapBuffer` is called once with `CL_TRUE`, no wait list
  and no event. Success requires `CL_SUCCESS` and a non-null address. A
  specified failure (non-success, null) rolls both references back. Success
  with null, failure with a non-null address, or an unwritten status is
  `Inconsistent`: the address is never adopted, the region is `Failed`, and
  the buffer reference is never released because a mapping may exist.
- **Unmap.** `clEnqueueUnmapMemObject` is called once on the retained queue
  with the exact mapped address and an event output. A failure without an
  event creates no command, so the region stays `Mapped` and the caller may
  call `Unmap` again. Any acceptance ends host access **before** the call
  returns, and the region becomes `Unmap_Pending`; it is never submitted
  again. Success without an event, or a failure that writes an event, is
  reported as `Inconsistent`; that event is never adopted or released.
- **Synchronize.** One `clFinish` on the retained queue (it waits for all
  earlier work on that queue), then one `CL_EVENT_COMMAND_EXECUTION_STATUS`
  query. `CL_COMPLETE` gives `Unmapped`. A negative status (failed unmap
  command) or a nonterminal status after a successful `Finish`, or no event,
  gives `Failed` with the mapping state unknown. A failed `Finish` or status
  query keeps `Unmap_Pending`, so unrelated synchronization failures can be
  recovered by calling `Synchronize` again. A status query is never treated
  as host synchronization on its own.
- **Close and finalization.** `Close` never blocks or waits; it refuses
  `Mapped` and `Unmap_Pending`. Finalization of a `Mapped` region submits its
  single unmap; an `Unmap_Pending` region is synchronized once (one
  `clFinish`, then one status query). Then one of three cleanups applies:

  | Outcome | State left | Unmap event | Buffer | Queue |
  | --- | --- | --- | --- | --- |
  | `CL_COMPLETE` after a successful `Finish` | `Unmapped`, then `Close` | released | released | released |
  | Unresolved: unmap rejected, failed `Finish` or failed status query | `Mapped` or `Unmap_Pending` | abandoned if owned | abandoned | abandoned |
  | Mapping state unknown: after a successful `Finish`, a failed unmap command, a nonterminal status or no event; or a contradictory map | `Failed`, then `Close` | released if owned | **abandoned** | released |

  In the unresolved case, finalization cannot clean up safely, so it
  abandons every reference the region still holds. In the unknown case,
  `clFinish` has already returned and the region is `Failed`, as after an
  explicit `Synchronize`. `Close` then deliberately abandons only the buffer
  reference, because no specified operation can prove that the mapping
  ended, and releases the references that are independently safe to release.
  A failed release at scope exit leaks that reference. Exceptions are
  contained; any reference not yet released when one occurs is abandoned.
  **Finalization can block indefinitely** in `clFinish`; use explicit
  `Unmap`, `Synchronize` and `Close` to observe every outcome.

`CL_MEM_MAP_COUNT` is generated for diagnostics only. The specification
states the returned count is immediately stale, so it is never used to
decide state. While a region is mapped for writing, no enqueued command may
access the buffer, its sub-buffers or parent; while mapped for reading, none
may write them. The binding does not detect conflicting commands or
overlapping maps between owners. See the [qualification record](qualification/opencl-016.md)
for the specification audit.

## Managed nonblocking transfers

[`OpenCL.Events.Transfers`](../src/opencl-events-transfers.ads) is a child of
`Events` so it can reuse private event acquisition and dependency marshalling
without exporting adoption. `Transfer` is limited and starts `Empty`.
`Is_Open`, `State`, `Status` and `Borrow` are local observations. Serialize
all access to one owner, including finalization. Separate owners do not share
scratch space. The binding does not resolve conflicting device accesses.

**Finalization may block indefinitely.** For observable outcomes, use `Wait`
or `Synchronize`, then `Close`. Neither waiting nor queue synchronization has
a production watchdog. Release is not cancellation. Submit cross-queue
producers explicitly, normally with `Command_Queues.Flush`. A native queue
release can itself flush. With user events, satisfy waited-on user events
before *any* non-event release, including failed-enqueue rollback or scope
exit. Keep Raw host storage alive yourself.

### Submission and ownership

`Enqueue_Write` and `Enqueue_Read` select direction by construction. Both
check an empty destination, bounded non-null dependencies (64 by default),
positive byte count within **both** `Max_Transfer_Bytes` and `Max_Staging_Bytes`
(default 1 MiB each), `Natural` staging bound and native `size_t` range.
`OpenCL.Buffer_Ranges` shares owner, capacity, subtraction-based interval and
context checks with blocking transfers. Each dependency must match the queue
context. Metadata budgets apply to the fixed queries. Only after validation
are any list and payload allocated. Allocation failure reports `Resource_Limit`.
Limits cover payload bytes per owner, not allocator overhead or aggregate use.

| Resource | Acquisition and use | End of ownership |
| --- | --- | --- |
| Caller array | Copy write bytes before dispatch; no borrowed pointer. Read destination used only by `Copy_Result`. | Reuse or discard immediately after the call. |
| Private staging | One heap allocation per request reaching retain; one extra host copy per write or retrieval. | Free on safe rejection or synchronized `Close`, never on status observation alone. |
| Recovery queue | One successful `clRetainCommandQueue` before dispatch; no Ada owner pointer. | Roll back on clean failure, otherwise release at `Close`. |
| Completion event | Only native success plus non-null output supplies one reference. | Borrow for dependencies, status or profiling until `Close`; never release a borrow. |
| Buffer, context, dependencies | Native attachments protect accepted work. No extra binding retains. | Original owners may close after acceptance subject to user-event rules. The contiguous list itself lasts through dispatch only. |

Dispatch uses `CL_FALSE` exactly once with writable event output, no polling,
wait, finish, flush, retry or worker. Enqueue acceptance does not imply
completion. `Submission_Result` distinguishes validation, metadata, retain,
enqueue, malformed outputs and rollback. Keep the result of each operation;
`Status` describes the dispatched request and latest observation, not a log.

### Transitions

| From | Operation and evidence | To |
| --- | --- | --- |
| Empty | Local, metadata or retain failure; no enqueue | Empty |
| Empty | Failed enqueue, null event: free and roll back queue | Empty or Cleanup_Debt |
| Empty | Same, with `Defer_Release`: free, release nothing ([recovery](#error-recovery-while-work-is-gated)) | Cleanup_Debt |
| Empty | Success with event | Pending |
| Empty | Success without event or failure with unexpected event (never adopted or released) | Untracked |
| Pending, Unknown | Poll: positive known / unknown or query error / complete / negative | Pending / Unknown / Needs_Sync / Failed_Needs_Sync |
| Pending, Unknown, Needs_Sync | Wait: success / -14 with negative execution / other error with negative execution / inconclusive error | Completed / Failed / Failed_Needs_Sync / Unknown |
| Failed_Needs_Sync | Wait: -14 / unrelated error / contradictory success | Failed / Failed_Needs_Sync / Failed with Inconsistent_Response |
| Pending, Unknown, Needs_Sync, Failed_Needs_Sync, Untracked | Synchronize: failed Finish | unchanged |
| Same | Successful Finish with complete / negative (including prior evidence) / absent or inconclusive event evidence | Completed / Failed / Queue_Finished |
| Completed, Failed, Queue_Finished, Cleanup_Debt | Close | Empty or Cleanup_Debt |

`Empty` also means closed; another `Close` succeeds. Other closes refuse
without native calls. No open owner can be overwritten. `Close` frees safe
staging once and retries only references whose releases failed. Reports keep
wait, query, signed command status, finish and both releases distinct.

`CL_COMPLETE` means command success; a negative value means abnormal
termination. Neither status query **synchronizes with the host**. Both
`Needs_Sync` and `Failed_Needs_Sync` require `Wait` or `Synchronize` before
reclamation. A single-event wait returning `CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST`
(-14) with confirmed negative execution synchronizes without command success.
An unrelated wait failure does not, even if the command's own code is -14.
A known negative code survives recovery without another query. Successful
`Finish` authorizes reclamation, but without command evidence permits discard only.
Only `Completed` reads support repeatable `Copy_Result` until close. The
`in out` destination must have exactly the requested length; any lower bound
works. Rejection leaves all bytes unchanged.

Finalization waits on a usable event and falls back to queue synchronization
if needed. If unresolved, plain access and queue fields deliberately leak;
only the event component attempts release. Release failures can also leak
references. A queue release deferred by `Defer_Release` is never made by
finalization. No orphan registry or hidden task exists. See the
[qualification record](qualification/opencl-014.md) for evidence and limitations.

## Managed images

[`OpenCL.Images`](../src/opencl-images.ads) owns one native 2D image reference
and performs bounded blocking transfers of tightly packed rectangles. Image
support is optional per device; the API never infers it from a version, from
the presence of image entry points or constants, or from another device.

### Capability and format discovery

`Supports_Images` queries `CL_DEVICE_IMAGE_SUPPORT` and rejects any `cl_bool`
other than `CL_FALSE` or `CL_TRUE`. `Max_2D_Size` returns the device's
`CL_DEVICE_IMAGE2D_MAX_WIDTH` and `..._HEIGHT`; they are meaningful only when
images are supported. `Supported_Formats` calls `clGetSupportedImageFormats`
for an explicit image type and kernel access mode. It first requests the
count, then fills exactly that capacity:

- Zero is a successful empty list, as specified when no device supports images.
- An unwritten count is `Inconsistent_Response`. Counts above
  `Max_Information_Bytes / sizeof (cl_image_format)` are `Resource_Limit`,
  checked before any allocation; allocation failure is also `Resource_Limit`.
- A grown count is retried up to `Max_Attempts`, then `Retry_Exhausted`. A
  shrunk count returns the written prefix. An entry left unwritten (a zero
  channel order or data type, values never allocated) is `Inconsistent_Response`.
- Native failures keep their exact status. Unknown channel orders and data
  types are preserved numerically, not rejected.

The list is the **union** over all devices in the context, so a listed format
does not prove that every device of a multi-device context supports it, and a
constant declared in `OpenCL.Raw` does not prove support at all.

### Ownership

`Create_2D` calls only `clCreateImage` (core 1.2): image type
`CL_MEM_OBJECT_IMAGE2D`, the given width, height and format, the kernel access
flag for `Read_Write`, `Read_Only` or `Write_Only`, and otherwise zero:
no host pointer or host-memory flags, no pitches, array size, depth, mipmaps,
samples or memory object. It never falls back to `clCreateImage2D`. Zero
dimensions and a closed context are rejected locally; device maxima and format
support are checked natively and their exact statuses are preserved. As for
buffers, an unwritten status or a contradictory handle/status pair is never
adopted. `Close` releases once and keeps the reference after a failed release
so it can be retried; finalization makes one best-effort attempt and contains
exceptions. No context retain is taken: the native image keeps its context
alive, so an image remains usable after its context owner closes.

### Managed format policy and transfers

`Managed_Format` lists four reviewed formats with an unambiguous byte layout:
`R`/`UNSIGNED_INT8` (1 byte), `RGBA`/`UNSIGNED_INT8` and `RGBA`/`UNORM_INT8`
(4 bytes, R G B A) and `RGBA`/`FLOAT` (16 bytes). `Managed_Element_Size`
returns zero for every other format, including packed (`UNORM_SHORT_565`,
`UNORM_INT_101010`), padded (`RGBx`) and unknown ones; transfers on them are
rejected as `Unsupported_Format` without any native transfer.

`Write` and `Read` take pixel origin `X, Y`, region `Width, Height` and a host
`Byte_Array` holding exactly `Width * Height * element size` bytes, rows top to
bottom with no padding. Validation, in this order, stops at the first failure
and reports it in `Transfer_Result.Rejected_At`:

1. Open queue and image owners; positive width and height.
2. The native `CL_IMAGE_FORMAT` must be a managed format, and the native
   `CL_IMAGE_ELEMENT_SIZE` must equal the policy size (`Element_Size_Mismatch`).
3. `Width * element` and its product with `Height` are checked by division
   before being formed; then the transfer cap and the exact host length.
4. `X <= image width` and `Width <= image width - X` (likewise for Y), using
   the native width and height, so no sum can wrap.
5. The queue's and image's native contexts must be identical.

Only then is one blocking `clEnqueueReadImage` or `clEnqueueWriteImage` issued,
with origin `(X, Y, 0)`, region `(Width, Height, 1)`, row pitch
`Width * element`, slice pitch 0, and no events. There are no hidden host
allocations, conversions or reinterpretations. `Completed` means the native
call returned `CL_SUCCESS`; `Transfer_Failed` preserves the exact status and,
as for blocking buffer reads, a failed read may already have modified `Host`.

Raw keeps explicit row and slice pitches, both deprecated 1.0 constructors,
all image types and formats. Device-side copy, fill and buffer/image transfers
are in [managed image operations](#managed-image-operations). Managed 1D, 3D
and array images and nonblocking host image transfers are not provided.
See the [qualification record](qualification/opencl-017.md).

## Managed image mapping

[`OpenCL.Images.Mapping`](../src/opencl-images-mapping.ads) maps only ordinary
managed 2D images. `Map` accepts a mode or a full native flag mask. As for
buffer mappings, read-only permits only reads, write-only and 1.2 write-invalidate
permit only writes, and read/write permits both. Initialize the whole invalidated
rectangle before unmapping: old data is not guaranteed. No color conversion,
zero-copy guarantee or direct pointer access is involved.

The owner checks the actual image format and pixel size against the four
managed layouts, dimensions and matching native contexts before retaining
the image and queue. It requests `(X,Y,0)` and `(Width,Height,1)` with `CL_TRUE`.
Closing or finalizing the original owners then has no effect on these references.
`Max_Map_Bytes` limits logical pixel bytes. The independent `Max_Span_Bytes`
limits `(Height - 1) * Row_Pitch + Width * Element_Size`, including intervening
padding but not a trailing gap. A division check bounds that sum and the final
address must not wrap. Each access checks the relative rectangle by subtraction
before copying any byte. Containment bounds every row endpoint. Host length
must exactly match the packed rectangle and fit `Max_Access_Bytes`; array
lower bounds need not be zero. `Information` bounds validation queries.

* `Mapped` allows host access. `Mapped_Inaccessible` is a **known** successful
  map with a missing, short, unrepresentable or over-budget pitch/span. No
  host access is possible; **both states require unmap** with the original address.
* An unmap rejected without an event leaves the state intact for explicit
  retry. Acceptance immediately ends access. `Unmap_Pending` holds the
  references until `Synchronize` establishes `clFinish` and `CL_COMPLETE`
  on the owned event. Retry a failed Finish or event query, never the enqueue.
* `Close` refuses either mapped state and pending work. After `Unmapped` it
  releases the event, image and queue. Failed releases, including rollback,
  leave `Cleanup_Debt`; retry `Close`. A contradictory map response, missing
  completion event or failed/nonterminal completion after Finish means `Failed`:
  `Close` reports `Memory_Abandoned` instead of releasing a possibly mapped
  image. A map count is not completion evidence.
* `Map`, `Synchronize` and finalization may block indefinitely. Finalization
  attempts unmap and synchronization as needed and contains exceptions. If
  rejection or failed synchronization leaves a live obligation, it abandons
  all remaining references. Prefer explicit cleanup for observable results.

Serialize owner access and order outstanding commands, overlapping mappings,
aliased images and out-of-order queue dependencies yourself. No conflict
tracking, timeout or cancellation is provided. Do not enqueue conflicting
access during the map; a read map excludes writers, a write map excludes
both readers and writers. See [qualification](qualification/opencl-025.md).

## Managed image operations

[`OpenCL.Images.Operations`](../src/opencl-images-operations.ads) adds
synchronous device-side `Copy`, typed `Fill`, `Copy_To_Buffer` and
`Copy_From_Buffer` for the managed 2D images above. It changes no owner
representation: it is a child package that borrows the image, buffer and queue
identities for one call. No context or queue is created, and no host staging,
host allocation, format conversion, scaling or software fallback is used.

### Completion

The contract is that of [buffer copy and fill](#managed-buffer-copy-and-fill).
`Command_Result` separates `Not_Enqueued`, `Enqueue_Failed`, `Completed` and
`Completion_Unknown`, and keeps the validation outcome, enqueue status and
Finish status independently. A rejected request enqueues nothing; a failed
enqueue makes no Finish call; an accepted command is followed by exactly one
`clFinish` on the same queue and is never resubmitted. There is no Flush, event,
dependency insertion, retry or asynchronous form. Finish is queue-wide and may
block indefinitely. On an out-of-order queue the caller must order previously
submitted conflicting commands first. After `Completion_Unknown`, synchronize
the queue before issuing conflicting work or relying on the bytes.

### Validation

Steps run in this order and stop at the first failure (`Rejected_At`):

1. Open owners; positive width and height.
2. For each image, source first: the native format must be managed and the
   native element size must equal the policy size. A copy additionally requires
   the two native formats to be identical. A fill requires the color type that
   matches the image's channel data type.
3. `Width * element * Height` is checked by division before each product, then
   against `Max_Transfer_Bytes` (default 1 MiB, also applied to fills).
4. Ranges, source first. Image rectangles are checked by subtraction, so no
   origin plus extent is formed; a buffer range is `Offset <= Size` and
   `Bytes <= Size - Offset` in the full-width byte count.
5. Within one native image, a copy whose rectangles overlap is rejected.
   Adjacent rectangles and rectangles sharing only columns or only rows are
   allowed.
6. The queue's context, then the source's, then the destination's.

Geometry is forwarded as origin `(X, Y, 0)` and region `(Width, Height, 1)`.
Buffer bytes are tightly packed rows; the byte offset is passed unchanged. The
pinned specification gives no alignment rule for that offset. It does require a
sub-buffer's own origin to satisfy the device's base-address alignment
(`CL_MISALIGNED_SUB_BUFFER_OFFSET`); managed buffers are never sub-buffers.

### Fill colors

| Managed format | Color type | Native argument |
| --- | --- | --- |
| `R_Unsigned_Int8`, `RGBA_Unsigned_Int8` | `Unsigned_Color` | `cl_uint4`, R G B A |
| `RGBA_Unorm_Int8`, `RGBA_Float32` | `Float_Color` | `cl_float4`, R G B A |

The color is not the stored pixel. Even a one-byte `R` image takes four
`cl_uint` components, and `UNORM_INT8` takes floating-point values such as 1.0,
not packed bytes. The wrong overload is rejected as `Color_Mismatch`. The
binding passes the components unchanged and imposes no value restriction, but
portable results need care:

- The color is a private stack copy that lives until `clFinish` returns. The
  pinned specification says that a buffer-fill pattern may be reused when the
  enqueue returns, but states no such rule for `fill_color`. The binding assumes
  the runtime has read it by then, which matters only after
  `Completion_Unknown`. The Khronos C++ wrapper's by-value
  `enqueueFillImage` supports that assumption but is not a normative guarantee;
  see the [OPENCL-018 record](qualification/opencl-018.md#fill-color-lifetime-assumption).
- For `UNSIGNED_INT8`, the fill section only says the color is converted. The
  clamp to 0 to 255 in the pinned environment specification is stated for
  kernel image write instructions. PoCL 6.0 saturates a fill and Oclgrind 21.10
  truncates it, so use 0 to 255.
- For `UNORM_INT8`, the write-instruction rule saturates to 0.0 to 1.0, scales
  by 255 and permits approximate rounding; infinities and NaN are
  implementation-defined. PoCL stores 127 and Oclgrind 128 for 0.5, so only
  values whose product with 255 is an integer are portable.

## Managed samplers and image arguments

`OpenCL.Samplers.Sampler` is a limited owner of one `cl_sampler` reference,
with the same ownership rules as images: validated success acquires one
reference, a contradictory creation reply acquires none, a failed release
keeps the owner open, and finalization attempts one release. There is no
context retain, Ada parent pointer, Flush or Finish.

### Mode selection

`Addressing` is `None`, `Clamp_To_Edge`, `Clamp`, `Repeat` or
`Mirrored_Repeat`; `Filtering` is `Nearest` or `Linear`. Only `Repeat` and
`Mirrored_Repeat` without normalized coordinates are rejected locally, because
OpenCL C restricts those modes to normalized coordinates. Every other
combination reaches the runtime. Creation success does not make a sampler
suitable for every read: integer reads (`read_imagei`, `read_imageui`) need
nearest filtering, and with integer coordinates an unnormalized, nearest,
non-repeating sampler. Precision is specified only for unnormalized nearest
sampling with `None`, `Clamp` or `Clamp_To_Edge`.

Image support is an optional device capability, reported by
`Images.Supports_Images` and never inferred from a version. Without it,
creation returns the native `CL_INVALID_OPERATION`. Device limits such as
`CL_DEVICE_MAX_SAMPLERS` are enforced by the runtime at launch.

Metadata queries validate the returned width and value. A native addressing or
filter value outside the reviewed set, a Boolean other than 0 or 1, a null
context or a zero reference count is `Inconsistent_Response`, never converted.

### Argument representation

`Set_Argument` passes the address of one `cl_mem` (image) or `cl_sampler`
with `sizeof` that handle. A sampler is never cast to a memory handle. The
setters check the open owners, index, context and limits, not the kernel
signature, image dimensionality or access qualifier; the runtime reports what
it detects. `Binding_Kind` gains `Image` and `Sampler` after the existing
literals. **Source compatibility:** an exhaustive `case` over `Binding_Kind`
without `others` must add both.

### Replacement and cleanup

Each slot records the family of the one reference it owns. The transaction is
the one used for buffers: reserve the node, retain the candidate, assign,
commit, then release the superseded reference. A failed assignment releases
the candidate; an uncertain one keeps the old reference and state. A refused
release stays pending with its family and is retried with the matching
function. A refused kernel release releases no active reference of any family.

### In-flight lifetime

Assignment copies the handle, not ownership: the specification says a kernel
object does not retain its memory or sampler arguments. For enqueued commands
it says a memory object and a sampler are deleted only after their reference
count is zero **and** queued commands using them have finished.

Buffers and images rely on that guarantee. **Samplers do not**, because it was
not observed: PoCL 5.0 and 6.0 destroy a released sampler while a command using
it is pending, and that command then reads through freed or reused storage. The binding
therefore retains samplers itself:

| Execution | Extra sampler references (one per bound slot, retained before enqueue) |
| --- | --- |
| `Events.Execution.Enqueue`, accepted with an event | Held by the `Event` |
| Enqueue failed without an event | Released at once; refusals stay in the destination for `Close` |
| A retain fails (nothing is enqueued) | Earlier ones released; refusals stay in the destination for `Close` |
| Success without an event, or failure that wrote one | Abandoned; counted in `Submission_Result.Abandoned_Samplers` |
| `Execution.Run`, `Completed` or `Enqueue_Failed` | Released; a refusal is abandoned and counted |
| `Execution.Run`, `Completion_Unknown` | Abandoned; counted in `Execution_Result.Abandoned_Samplers` |
| `Execution.Run`, a retain fails (`Sampler_Retention`, nothing enqueued) | Earlier ones released; a refusal is abandoned and counted |

"Abandoned" means never released by the binding. `Sampler_Cleanup` preserves
the first refused release. `Run` has no owner to keep a refusal for retry.

`Events.Close` on an event holding samplers queries its status once. Until the
command has completed or failed, it changes nothing and returns
`Invalid_Argument`. **This differs from events without samplers**, which close
at any time: call `Events.Wait` first. Event finalization never waits; for an
unfinished command it releases the event and leaves the sampler references
unreleased for the life of the process. Events without sampler holds behave as
before. Commands enqueued through `Raw` receive no such protection.

Sampler cleanup is not all-or-nothing. When a release is refused:

- every other held reference is still tried, and successful releases are
  committed;
- only the refused references stay held, so a retry never releases one twice;
- an open event stays open, and a destination left by a rejected launch keeps
  the obligation without an event;
- `Close` returns the first failure and can be called again.

If all samplers are released and only the event release fails, the event stays
open with `Holds_Samplers` false, and the retry releases just the event.

Four facts are separate:

| Fact | Established by | What it permits |
| --- | --- | --- |
| Terminal command status | `CL_COMPLETE` or negative execution status | Releasing the samplers |
| Successful execution | `CL_COMPLETE` only | Treating the command as done |
| Host synchronization | Successful `Wait` or `Finish`, or `Wait` returning -14 for a failed command | Relying on memory contents |
| Safe sampler reclamation | Terminal status seen by `Close`, or successful `Finish` in `Run` | Releasing the retained references |

A successful `Wait` releases nothing by itself; `Close` does. A failed wait or
status query establishes nothing. Release relies on a terminal status meaning
the command no longer uses its arguments; OpenCL calls such a command complete.
It is not a host synchronization point.
A launch that is not accepted releases its references immediately, so satisfy
waited-on native user events first, as for any non-event release.

## Managed source programs

`OpenCL.Programs.Program` starts empty and is limited. `Create_From_Source`
requires an open managed context and an empty program. It acquires one native
reference only when both the returned handle and status establish success.
It does not compile, retain the context separately, or store a reference to
the Ada context owner. The program's native context attachment lets it outlive
that owner; queues, buffers and other programs have independent attachments.
`Close` releases one reference and clears the owner on success, is a no-op
when empty, and preserves ownership on release failure for retry. Scope exit
attempts one best-effort release and does not propagate exceptions. Borrowed
handles and metadata identities confer no retain or release rights.

Creation copies one `String` of any valid lower bound to native character
storage, passing a pointer slot and an explicit positive `size_t` length.
The default 1 MiB cap is configurable; empty strings, embedded NULs and
unrepresentable sizes are rejected before creation. No extra logical bytes
or persistent source storage are added. The NUL restriction is a policy of
this Ada API, not a Raw ABI restriction.

`Build` requires a nonempty explicit list of distinct, non-null device
identities, in the caller's order. It validates membership using native
program metadata and propagates metadata failures before compilation. A
device that the program does not report is rejected, including a sub-device of a
reported one; see
[sub-device identities](#sub-device-identities-in-contexts-and-programs).
`Build_Limits` bounds the device count (4,096 by default), native list bytes
(64 KiB), membership queries and logical options bytes (64 KiB). Nonempty
options are copied exactly with one extra NUL byte, included in the
representational allocation check; embedded NULs are rejected. Empty
options pass a null pointer. The binding does not parse the strings, invoke
a shell or launch a subprocess compiler. It supplies null callback and
user data for a synchronous native build without fallback or retry. The
call may block for an implementation-dependent duration and provides no
timeout or cancellation. Native failure preserves the Program and reports
the original `clBuildProgram` code.

`Build_Status`, `Build_Options` and `Build_Log` all take one explicit device.
A successful query can report `Error` as the compilation state. The exact
signed build status is preserved with `None`, `Success`, `Error`,
`In_Progress` or `Unrecognized` interpretation. On query failure the
outcome instead describes the query, not compilation. Strings include
the native NUL in the allocation budget (1 MiB and three attempts by
default), exclude it from the Ada result, preserve valid empty and multiline
strings, and reject inconsistent counts and malformed termination. Detected
size changes use bounded retries; oversized diagnostics are never silently
truncated. Program metadata uses fixed-value and bounded native array
reads; device identity order is preserved.

Synchronize builds, queries, closure and finalization of each Program owner.
Independent owners can be used concurrently subject to the ICD contract.
Separate queries do not form an atomic snapshot. Bounds constrain Ada
allocations and retrieval attempts; they cannot stop an in-process ICD from
violating its buffer contract, blocking, or allocating memory internally.
See the [program qualification record](qualification/opencl-008.md).

## Managed program binaries

`OpenCL.Programs.Binaries` is a child of the source program API. It reuses the
limited `Program` owner: there is no second owner type, and `Build`, the build
queries, `Close`, finalization and kernel creation are unchanged.

Binaries are opaque bytes. They are copied byte for byte, embedded zeros
included, and are never interpreted, rewritten, compressed or checked. They
are **not portable**: do not assume another device, implementation, driver,
compiler or architecture accepts one. The package keeps no cache and defines
no serialization format.

### Queries

`Binary_Sizes` returns every associated device with its size, in
`CL_PROGRAM_DEVICES` order; `Binary_Size` selects one. Zero means the runtime
offers no binary. `Binary_Type` (OpenCL 1.2) reports `No_Binary`,
`Compiled_Object`, `Library`, `Executable` or `Unrecognized` with the exact
native value. `Executable` describes the binary, not this program's build
state: PoCL and Oclgrind report it for an imported program that has not been
built. Before any successful build, PoCL rejects the size query with
`CL_INVALID_PROGRAM` (`-44`) while Oclgrind and AMD return zero sizes; the
binding preserves whichever happens.

After a build for only some devices, runtimes also differ in the devices a
program lists. PoCL keeps both context devices with a zero size for the unbuilt
one; AMD 3590.0 narrows the list to the built device. A selected device that is
no longer listed is `Invalid_Argument`.

The device list and the sizes are separate native queries, so a size is only
meaningful with the list it was read under. Both size queries read the list,
then the sizes, then the list again, and publish only when the two lists name
the same devices in the same order. A changed list is retried as a whole within
`Limits.Max_Attempts`, then reported as `Retry_Exhausted`; `Binary_Size` picks
its device from the confirmed list by identity, not by an earlier position. A
change that is undone between the two list reads cannot be detected, and the
result describes the program only at the time of the query.

### Export

`Export_Binary` writes into caller storage with any lower bound. `State`
distinguishes a local rejection, a failed native query, `Binary_Unavailable`
and `Exported`. The destination is written only for `Exported`, and only its
first `Length` elements.

The native retrieval call takes an array of destination pointers, one per
associated device, with no capacity for any of them. The specification lets a
null pointer skip a device, but PoCL 5.0 and 6.0 crash on a null destination
for an available binary. The binding therefore allocates a destination for
**every** nonzero size, and passes null only where the size is zero. Each
attempt:

1. reads the device list and sizes, then reads both again and requires them to
   agree; only then is `Binary_Unavailable` reported or the limits applied to
   every size;
2. retrieves all available binaries;
3. reads the sizes and device list again, and abandons the attempt if either
   moved, so buffers from a stale snapshot are never passed to the runtime;
4. retrieves again, with a differently prefilled buffer for the selected one;
5. reads the sizes and device list once more.

A change in sizes, device order or device count seen by these reads is retried
within `Limits.Max_Attempts` (3), then reported as `Retry_Exhausted`. A failed
or malformed retrieval call is reported as it is, without a retry, even if a
concurrent change caused it. With unchanged metadata, any difference between
the two retrievals, including a byte the runtime never wrote, is
`Inconsistent_Response`; a runtime that serializes differently on consecutive
calls therefore cannot be exported. Short or unwritten counts, unwritten sizes
and a rewritten pointer slot are rejected the same way.

Retrieval has no capacity argument. These checks narrow the window in which
sizes can go stale but cannot close it: they cannot stop a runtime, or a
concurrent build of the same program, from writing past a buffer. Synchronize
the owner.

### Limits

`Binary_Limits` bounds one binary (64 MiB by default) and the temporary binary
bytes of one call (256 MiB). An export counts every available binary plus the
verification copy of the selected one. `Information` bounds the device count,
metadata bytes and attempts. The destination must hold the whole binary;
nothing is truncated.

### Creation and ownership

`Create_From_Binary` creates for exactly one explicitly selected device, after
checking it against the context's device list. It requires an empty owner, an
open context and nonempty bytes, and copies them for the native call. The
program is not built. The `Raw` import keeps the complete multi-device form.

`Creation_Result` keeps the creation status, the per-device binary status and
any cleanup status apart. A status is present only if the runtime wrote it.

| Native reply | `State` | Owner | A non-null handle is |
| --- | --- | --- | --- |
| success, handle, binary status success | `Created` | holds it | published |
| `CL_INVALID_BINARY` as either status, with a failing creation status | `Binary_Rejected` | unchanged | released once |
| any other failing creation status | `Creation_Failed` | unchanged | released once |
| success, but no handle or no successful binary status | `Contradictory_Response` | unchanged | released once |
| creation status never written | `Contradictory_Response` | unchanged | released once |

**Conservative cleanup.** The specification returns null on failure. AMD
3590.0 returns a live program together with `CL_INVALID_BINARY`: it has a
reference count of one and holds a context reference until released. This API
therefore releases, exactly once, every non-null handle it does not publish.
This differs from the other managed creators, which leave a contradictory
handle alone. A refused release is reported in `Cleanup`, is not retried, and
leaves that reference behind.

An imported program holds its own native context attachment and outlives the
Ada context owner. A failed `Build` preserves the owner, its status and log.

See the [OPENCL-022 record](qualification/opencl-022.md).

## Managed kernels and work-group metadata

`OpenCL.Kernels.Kernel` starts empty and owns exactly one native kernel
reference when open. `Create` requires an open managed Program and an empty
Kernel. It does not build the Program. It copies the exact bytes of the Ada
`String`, regardless of its lower bound, and appends one NUL. Empty names,
embedded NULs and lengths exceeding the configured storage budget or native
representation are rejected locally. The default is 4,096 bytes including the
NUL. No identifier parsing, trimming, normalization or fallback occurs.
The runtime checks whether the program has an executable, the name exists,
and the definitions agree across executable devices. A contradictory or
unwritten creation reply does not establish ownership; no guessed reference
is released. A written creation status is preserved even on success.

`Close` releases the owner's kernel reference before any managed argument
references. Kernel release failure leaves it open for retry. See the argument
cleanup rules below for the closed-but-pending state and finalization. An Ada
owner becoming closed is not proof of native destruction: a sibling kernel
has its own attachment and an externally retained reference can keep the same
kernel alive. A live native kernel keeps the Program alive, and that Program
keeps its Context alive, even after both Ada parents close or finalize. The
binding neither retains these parents nor stores Ada references to their
owners; no queue is retained. `Borrow`, `Associated_Program`, and
`Associated_Context` expose borrowed identities, not additional owned
references. Use them only while a native owner or attachment makes them live.
Native `clBuildProgram` may reject a build with `CL_INVALID_OPERATION` while
kernel objects remain attached; managed `Build` does not bypass the restriction.

Names and attributes use bounded, terminating-NUL-checked retrieval with
bounded retries. Empty attributes are valid but empty names are not. Context
and program replies must carry non-null identities. Counts are full native
`cl_uint`; reference counts are observations, not synchronization. Bounded
fixed replies must have the exact native byte count. Caller synchronization
is required for access, closure and finalization of the same owner and for
keeping inputs live. Separate queries are not a snapshot.

Work-group queries require an explicit non-null borrowed device. The runtime
decides executable/device compatibility and selector availability. Kernel
work-group sizes and preferred multiples are native `size_t`; local memory
bytes and per-work-item private memory bytes preserve all of `cl_ulong`.
`Compile_Work_Group_Size` returns three native `size_t` values in X/Y/Z order;
the runtime's all-zero result is preserved. Kernel-specific limits differ
from device-wide limits. Preferred multiples and memory use depend on the
implementation; these observations alone cannot establish that an NDRange
is valid. See the [selector availability notes](abi.md#kernel-information-and-work-group-information)
and [kernel qualification record](qualification/opencl-009.md).

## Managed kernel argument introspection

`OpenCL.Kernels.Argument_Info` borrows the existing limited kernel during
one query. Synchronize access and closure as for its parent. Each operation
checks the open state locally and validates the zero-based `Argument_Index`
against `CL_KERNEL_NUM_ARGS` without narrowing. An out-of-range index (including
any index for a zero-argument kernel) is `Invalid_Argument` without a native
status. A native `CL_INVALID_ARG_INDEX` instead remains `Runtime_Failure`
with status -49. `Is_Unavailable (Reply.Kind, Reply.Status)` tests for
`Runtime_Failure` with `CL_KERNEL_ARG_INFO_NOT_AVAILABLE` (-19), not for an
invalid index, a missing loader symbol or an arbitrary failure.

The OpenCL 1.2 entry point does not promise that information was retained.
Pass `-cl-kernel-arg-info` explicitly to `Programs.Build` to request it for
source compilation. Absence of the option does not imply absence of metadata.
The binding never builds, changes options, caches results or queries a
second program. Properties are separate observations, not a snapshot.

`Discovery.Limits.Max_Information_Bytes` bounds each native buffer, including
the count and terminators. `Argument_Name` and `Argument_Type_Name` use the
shared bounded string reader: no zero-byte reply, missing final NUL or
interior NUL; a single NUL represents an empty string. Return all preceding
bytes, without trimming or interpreting them. Confirm a shorter fill at the
shorter capacity. Retry `CL_INVALID_VALUE` only on confirmed growth. Apply
`Max_Attempts` and the byte limit again, reporting `Retry_Exhausted` or
`Resource_Limit` rather than truncating. No binding can contain a driver
writing outside the provided storage.

Fixed values (including the count) require two matching exact-width replies
into buffers initialized to zero and all ones respectively. This detects
consistent partial or missing writes without reserving any native value.
Contradictions are `Inconsistent_Response`; a native failure on either read
preserves its status. This fixed check is independent of string retries.
`Address_Qualifier` and `Access_Qualifier` preserve the 32-bit `Native` value
alongside the decoded space or mode. `Unknown_Access` differs from a reported
`No_Access_Qualifier`. `Type_Qualifiers` returns the complete 64-bit `Native`
mask, three independent Booleans and the remaining `Unknown_Bits`.

Metadata neither validates an Ada representation nor supplies structure
layout, vector alignment or ABI size. Qualifiers are not memory ownership
guarantees. No query assigns, retains, releases or enqueues. `Set_Argument`,
`Arguments_Ready` and execution do not call these queries or require them to
succeed. See [OPENCL-023 qualification](qualification/opencl-023.md).

## Managed kernel arguments

`Set_Argument` overloads take zero-based `Argument_Index` (`cl_uint`) and a
typed scalar, managed Buffer, Image or Sampler. `Set_Local_Argument` requests positive local
bytes. The native argument count is validated without narrowing; no dense
allocation depends on that count. Managed scalar typing ensures size, layout
and representation, not that the declared OpenCL C type matches. A matching
OpenCL C executable is the caller's responsibility. See the [scalar ABI](abi.md#kernel-argument-storage).

Each sparse slot stores its index, a binding kind (`Unset`, `Scalar`, `Buffer`,
`Local_Memory`, `Uncertain`, `Image`, `Sampler`), scalar representation or local
byte count when known, and at most one owned memory-object or sampler
reference (see [samplers and image arguments](#managed-samplers-and-image-arguments)). Untracked indices are unset.
Setters validate the open owner, index, metadata and limits before reserving
any needed slot. Buffer setters require an open non-null Buffer with the same
native context; metadata failures are preserved. No managed argument points
to an Ada Buffer owner. Storage reservation failure is local and precedes
native reference acquisition or argument changes.

| Native outcome | Managed state and reference behavior |
| --- | --- |
| Candidate retain fails | Keep the old slot unchanged; no native assignment. |
| Native assignment succeeds | Commit the slot and its candidate reference, then release the old reference. Even self-replacement retains first and releases afterward. |
| Ordinary native assignment error | Keep the old slot unchanged and release the candidate, if acquired. |
| `CL_OUT_OF_RESOURCES` or `CL_OUT_OF_HOST_MEMORY` | Report the assignment failure and mark the slot uncertain. The pinned spec permits keeping the old value or clearing it, not installing the candidate. Keep the old reference and local size upper bound; release the candidate. A successful reassignment restores known state. |
| Candidate or superseded release fails | Report the exact release status in `Cleanup`, independent of `Assignment`. Store the obligation for `Retry_Cleanup`; further assignments are blocked while it is pending. |

`clSetKernelArg` copies argument data and does not retain memory objects. The
managed owner acquires one reference per buffer binding, even when the same
buffer is used in multiple slots or kernels. `Retry_Cleanup` on an open owner
only retries the single pending release. On `Close`, if the kernel release
fails, no bindings or cleanup obligations are discarded. On success the
kernel identity is immediately cleared, all argument releases are attempted,
and only failed obligations remain. A closed owner cannot be reused until
cleanup succeeds. Repeating `Close` (or calling `Retry_Cleanup`) on that
closed owner retries release obligations without releasing the kernel again.
`Has_Pending_Cleanup` is independent of `Is_Open`. Finalization attempts
kernel release once. If it fails, finalization preserves every potentially
active argument reference and makes one best-effort release attempt for
the independent pending candidate or superseded reference, if present.
That reference is distinct from active references even when another slot
holds the same native buffer identity. If the owner is closed, finalization
makes at most two object cleanup passes. It contains exceptions. A runtime
refusing release can still leave native references outstanding.

`Argument_Limits` defaults to 128 tracked entries (configurable 0–4096),
1 MiB per local argument, 4 MiB total dynamic local bytes, and the normal
metadata budget. Each assignment allocates at most one fixed-size entry, and
all other temporary argument storage is fixed-size stack storage. Each owner
can hold at most 4096 tracked nodes and one extra release obligation. Closed
cleanup reuses the same nodes, not a second data structure. Limit checks
subtract from the remaining aggregate budget to avoid overflow and exclude
the replaced slot; any *other* uncertain former local slot is conservatively
charged its previous size. `Bound_Local_Memory_Bytes` reports only requested
dynamic bytes and fails if any slot is uncertain. It is distinct from native
`CL_KERNEL_LOCAL_MEM_SIZE` (implementation/compiler requirements, static and
per spec dynamic bytes), and from device-wide capacity. Do not add the dynamic
total to the native value to report actual consumption or use either as a
guarantee of launch fit.

`Arguments_Ready` checks that all native indices have a known managed binding
(including the vacuously ready zero-argument kernel). It does not prove that
the signature, queue, device, geometry, or resource usage permits execution.
Release debt does not undo a committed binding. Synchronize all operations
on a given owner, including inspections, closure and Raw access, and keep
input owners live throughout a call. Independent owners may be used in
parallel. Raw borrowing remains non-owning; an external native kernel retain
does not extend argument-buffer lifetimes. After managed closure, external
Raw users must own any buffer references they still need. Direct Raw argument
mutation invalidates managed bookkeeping; inspections cannot detect it.

## Managed synchronous execution

`OpenCL.Execution.Run` takes an open managed queue and kernel. Every native
argument index must have a known managed assignment and there must be no
pending cleanup. The preflight queries both native context identities, the
queue's device and the kernel's associated program, and checks both per-device
build status and executable binary type. Binary-type discovery requires OpenCL
1.2. No owner is constructed for the borrowed program, and there is no implicit
build or extra retain. The original program and context owners may already
have closed or finalized.

Geometry vectors accept any integer lower bound; elements in increasing index
order are X, Y, Z. Global sizes must have one to three positive elements. Empty
offsets or local sizes pass null. Offsets, sizes and offset-plus-extent are
checked against host and device `size_t`; products are checked before
multiplication. `Limits` defaults to 16,777,216 global work-items and the
standard discovery metadata budget. Explicit local sizes must divide the
corresponding global sizes and fit the per-dimension, device-wide and
kernel-specific limits. Three zero compile-time dimensions mean no requirement;
three positive values require matching explicit local sizes (implicit higher
dimensions are one). Mixed zeros are invalid metadata. Preferred multiples
are only hints. When allowed and omitted, local-size selection is the runtime's
responsibility; the binding imposes no uniformity policy on that choice.

Local memory is preflighted by comparing the sum of the native kernel
observation and the managed dynamic requests against the device capacity,
using subtraction to avoid overflow. The result keeps all three observations
and the capacity decision separate. Some PoCL runtimes omit dynamic requests
from the native query. This policy still rejects an oversized dynamic request,
but it may double-count dynamic bytes on runtimes that report them, rejecting
otherwise valid launches. The bound is not actual memory consumption and
acceptance does not guarantee native resource availability.

A kernel with sampler arguments first retains one reference per bound slot; a
refused retain is `Sampler_Retention` and nothing is enqueued. Those references
are released after a failed enqueue or a successful Finish, and abandoned after
a failed Finish (see [in-flight lifetime](#in-flight-lifetime)). A kernel
without samplers makes no such call.

Successful validation calls enqueue exactly once with zero event count and
null event pointers, followed by exactly one Finish only if enqueue succeeded.
There is no implicit Flush, retry, event creation or per-command event status.
The result distinguishes preflight rejection (including metadata-query errors
with their exact native status), enqueue failure, queue-wide completion and
accepted enqueue with unknown completion. Each native phase has a separate
exact status, including success, when called.

Finish can block for an implementation-dependent duration and include unrelated
prior work. No timeout or cancellation is provided. On unknown completion,
do not assume outputs are ready and do not automatically resubmit. Keep the
same queue available for explicit `Command_Queues.Finish` recovery before
conflicting operations. A successful Finish is queue-wide synchronization;
it does not retrieve a per-command outcome or create dependencies between
otherwise unordered commands. For out-of-order queues, establish required
ordering beforehand, e.g. with completed blocking writes or a prior Finish.

Callers must synchronize execution with argument mutation, raw handle use,
owner closure/finalization, and conflicting device-buffer use. Concurrent
mutation of the same queue or kernel is not supported. Geometry arrays are
private to the invocation and live through enqueue only. Managed buffer
references remain in the kernel's argument state. Native commands hold the
resources they need; native release is not cancellation. Keep a managed
buffer owner for host readback; a borrowed argument identity cannot create one.

## Managed events

`OpenCL.Events.Event` is a limited owner of one native reference, initially
closed. `Borrow` returns a copyable, non-retaining identity. The optional
`OpenCL.Events.Borrowing` bridge exposes a `Raw.Event` or wraps an already-live
Raw handle as a borrowed identity. It does not adopt or release references.
An event's context and queue identities are also borrowed, not managed owners.
An absent queue is a valid observation (for example for a native user event);
a null event context is a malformed response.

Only a successful native enqueue with a non-null output transfers ownership.
An open destination is rejected without dispatch. A successful enqueue with a
null output and a failure with a non-null output are `Inconsistent_Response`,
preserving the native status. The latter output is never released: no valid
ownership transfer took place. Do not assume a malformed success means no
command was accepted, or automatically resubmit. A normal native enqueue
failure leaves the destination closed. `Close` is idempotent and retains the
original reference and error on failed release so it can be retried. Scope exit
makes one best-effort release, with no wait, flush, finish, or cancellation.
There is no Ada parent pointer or implicit queue or context retain. Native
attachments can keep an event and associated identities usable after the
original managed queue and context owners are gone.

Lists accept any `Integer` lower bound and preserve order and repeated
identities. All elements must be live and non-null and share one context; they
need not share a queue. Enqueue also checks the context against the target
queue. The default length limit is 64, configurable up to 65,536 (512 KiB of
handle slots on qualified hosts). Count is checked before conversion,
processing or allocation; allocation failure is `Resource_Limit`. Native
storage is contiguous, private to the call, and freed even on failure. Both
dependency arrays and event output pointers stay valid only through the native
call. The binding does not retain event references to marshal the list. The
caller must synchronize against concurrent mutation, owner close/finalization,
or Raw release and keep the handles live through every native use.

| Operation | Empty list | Nonempty list | Later commands in that queue |
| --- | --- | --- | --- |
| Marker | Waits for all previously enqueued commands on that queue | Waits for the specified events | No extra ordering on an out-of-order queue |
| Barrier | Waits for all previously enqueued commands on that queue | Waits for the specified events | Cannot execute before the barrier completes, including on an out-of-order queue |

In-order queues already serialize commands; explicit waits can add cross-queue
dependencies on either queue mode. Enqueue hands off exactly one native command
after validation and does not call `Flush`, `Finish`, or host-side wait. For
cross-queue progress the caller must arrange submission of each producer queue,
e.g. call `Command_Queues.Flush` explicitly. The native `clWaitForEvents` can
implicitly flush queues of the events being waited on; this is not a substitute
for submitting other producer queues in a dependency chain.

`Wait` accepts an owner, identity, or nonempty same-context list, preserves the
original native status (including success), and neither retries nor releases.
It can block indefinitely. It is not a timeout, cancellation, or queue-wide
`Finish`. An event's negative execution status is a command failure observed
by a successful metadata query; it need not equal a failing `Wait` status.
Unknown positive execution statuses and all negative values retain their
original signed code. Reference counts are observations, never lifetime proofs.
An event release is not command cancellation. `OpenCL.Execution.Run` remains
the existing synchronous queue-wide completion interface.

## Managed user events

[`OpenCL.Events.User_Events`](../src/opencl-events-user_events.ads) lets the
application decide when dependent commands may start. `User_Event` is a limited
owner of one native reference, separate from `Events.Event`: it is created
from an explicit context, not by an enqueue, and has its own signaling and
cleanup rules. There is no second identity type. `Borrow` returns the ordinary
`Events.Identity`, so markers, barriers, `Events.Execution.Enqueue`,
`Events.Transfers`, `Events.Wait` and the event queries accept it, with the same
context validation as any other dependency.

### Specification rules

| Topic | Rule (OpenCL 1.1 and 1.2 API) |
| --- | --- |
| Initial status | `CL_SUBMITTED`; command type `CL_COMMAND_USER`, no queue, no profiling data. |
| Permitted values | `CL_COMPLETE` or a negative integer. Anything else is `CL_INVALID_VALUE`. |
| Frequency | Once. A second change is `CL_INVALID_OPERATION`. |
| Negative value | Enqueued commands waiting on the event are terminated. |
| Release restriction | While enqueued commands wait on an unsignaled user event, releasing any non-event OpenCL object is undefined behavior. |
| Last release | Releasing the last reference of an unsignaled event can leave waiters blocked forever and associated objects leaked. |

### Operations

| Operation | Behavior |
| --- | --- |
| `Create` | One `clCreateUserEvent`. A null success, a failure with a handle or an unwritten status is `Inconsistent_Response`; nothing is adopted or released. |
| `Complete` / `Fail` | One `clSetUserEventStatus` while `Unsignaled`. `Fail` accepts any negative `cl_int` and forwards it unchanged; zero and positive values are rejected without a native call. |
| After an accepted signal | `Completed` or `Failed`; further signals are `Invalid_Argument` without a native call. |
| Refused signal | The exact native status is returned and the owner stays `Unsignaled`. Nothing is retried. |
| `Close`, resolved | One `clReleaseEvent`; a refused release keeps the reference for retry. |
| `Close`, `Unsignaled` | One status query. A terminal status (set through Raw) is accepted and released; a nonterminal status is `Invalid_Argument`; a failed query is returned. Close never signals. |

No operation flushes, finishes, waits or registers a callback.

### Closing and finalization

An explicit `Close` refuses an unresolved event: silently completing it would
start commands whose inputs the application may not have prepared.

Finalization of an `Unsignaled` owner signals `Finalization_Status` (-20020, a
binding choice, not a Khronos code) once. If the runtime accepts it, dependents
are terminated instead of left gated and the reference is released. This is best
effort: it never signals success and never waits. If the signal is refused, the
reference is released only after one status query shows a terminal status.
Otherwise it is **deliberately abandoned**: one native event reference leaks,
and its waiters may never finish. A refused release during finalization also
leaks that one reference. No API recovers either. Signal and `Close`
explicitly to observe these outcomes.

A terminated command may leave its command queue and context with
implementation-defined behavior. Do not assume they remain usable after `Fail`
or after finalization failed an event.

### Declaration order

The binding cannot enforce the release restriction for other owners. Ada
finalizes objects of one declarative part in reverse declaration order, so
declare each `User_Event` **after** every owner whose commands wait on it:

```ada
   Queue  : Command_Queues.Command_Queue;
   Output : Buffers.Buffer;
   Read   : Events.Transfers.Transfer;
   Start  : Events.User_Events.User_Event;  --  finalized first
```

In the opposite order an unwinding `Transfer` would wait forever for a gate that
has not been finalized yet, and earlier releases would be undefined. The same
rule covers argument replacement, rejected-enqueue rollback and every explicit
`Close` of a non-event owner: signal first.

Declaration order guarantees the order of finalization, **not that signaling
succeeds**. If the runtime refuses the finalization signal, dependent work may
stay blocked. Releasing the other owners is then unsafe, and their finalization
proceeds regardless. The binding cannot prevent this. Signal explicitly and
check the result where this matters.

### Error recovery while work is gated

The restriction covers *any* pending user event, so an empty or unrelated
dependency list does not make a release safe.

**Rejected nonblocking transfers.** By default a rejected enqueue releases the
recovery queue reference inside the call, where the caller cannot signal first.
While any command waits on an unsignaled user event, pass
`On_Rejection => Events.Transfers.Defer_Release`:

```ada
   Events.Transfers.Enqueue_Read (Queue, Output, 0, Length, After, Read, Sent,
                                  On_Rejection => Events.Transfers.Defer_Release);
```

| Step | Behavior under `Defer_Release` |
| --- | --- |
| Rejected enqueue | No release. `Acquisition` keeps the native status, `Rollback_Deferred` is true and the owner is `Cleanup_Debt`. Staging is freed: no command was accepted, so no read data exists to publish. |
| Caller | Give every waited-on user event a status, successful or negative. |
| `Close` | Releases the reference. A refused release keeps it for another `Close`. |
| Finalization without a successful `Close` | Never releases it: one queue reference leaks. |

The binding does not track user events. An explicit `Close` before the last
signal is still the caller's error. The option changes only a failure that
returned no event. A failure that returned one (`Failure_With_Event`) releases
nothing in the call and leaves an `Untracked` owner, like an accepted command
without an event. The default is unchanged for existing callers.

**Unsupported while a user event is pending.** These operations release
non-event objects inside the call and have no deferred form. Complete them
before gating work, or after signaling:

| Operation | Internal release |
| --- | --- |
| `Buffers.Mapping.Map` | A failed map releases the queue and buffer it retained. |
| Launch of a kernel with sampler arguments | A rejected launch or sampler retain releases samplers. |
| `Execution.Run` of such a kernel | Releases samplers even on success. |
| `Events.Close` or finalization of a sampler-holding event | Releases its samplers. |
| `Kernels.Set_Argument` | Replacing a buffer, image or sampler releases the previous one; a rejected object assignment releases the candidate. |
| `Kernels.Retry_Cleanup` | Releases outstanding objects. |

A rejected marker or barrier, and a rejected launch of a kernel without sampler
arguments, release nothing. This is not a claim that every failure path of a
gated multi-command graph is recoverable. Only the combinations stated here are
qualified, and each depends on the signal being accepted.

### Blocking behind an unsignaled event

`Events.Wait`, `Execution.Run`, `Finish`, blocking transfers, image operations
and mapping behind a gated command do not return unless another task signals.
Oclgrind 21.10 also blocks inside `clFlush` while a queued command waits on an
unsignaled user event; PoCL 6.0 and 5.0 return. Where the application allows
it, signal before submitting, or signal from a task that neither submits nor
waits. No production timeout exists.

### Signaling, synchronization and success

`Complete` or `Fail` resolves a dependency only. Dependent commands may still be
running afterwards, a status query is still not a host synchronization point,
and a successful signal says nothing about a dependent command. Staging
reclamation and publication keep the [transfer rules](#managed-nonblocking-transfers):
a gated `Transfer` needs `Wait` or `Synchronize` after the signal. Sampler
references held by a launch are still released only after its own command is
observed finished. A dependent of a failed event reports a negative status that
need not equal the signaled one (PoCL reports -1, Oclgrind propagates it).

## Managed asynchronous execution

[`OpenCL.Events.Execution`](../src/opencl-events-execution.ads) enqueues one
NDRange with ordered borrowed dependencies and a separate writable event
output. It runs the same bounded NDRange preflight as `OpenCL.Execution.Run`
and uses the marker/barrier list and ownership transactions. Array bounds
need not start at one; repeated identities are forwarded. Scratch geometry,
dependency storage and the completion output slot are invocation-local.
An empty list does not create extra ordering on out-of-order queues.

| State | Meaning and next step |
| --- | --- |
| `Validation_Rejected` | No dispatch. Inspect the phase, launch rejection step if applicable, and binding outcome. |
| `Metadata_Failed` | No dispatch. The validation outcome has the original native query error, or the sampler retain error when the phase is `Sampler_Retention`. |
| `Enqueue_Failed` | Native enqueue rejected the command. The original enqueue status is in `Acquisition.Status`. |
| `Accepted` | Enqueue succeeded and the destination owns one reference. Wait and inspect the command event before consuming results. |
| `Accepted_Without_Event` | Native success, no owned event. Keep the queue; explicitly synchronize the same queue, e.g. `Finish`, before conflicting use. Do not resubmit; successful queue synchronization does not recover per-command diagnostics. |
| `Failure_With_Event` | Native failure with a non-null output. The value is unowned and is not released or exposed. Inspect the exact native error. |

There is no automatic Flush, Wait, Finish, retry, polling or cancellation.
Explicitly Flush producer queues for cross-queue progress as required by
OpenCL. `Events.Wait` is event-specific; `Finish` waits for earlier work on
the queue, including unrelated commands. Neither reports profiling data or
releases the event. Check wait and execution status independently, including
the exact negative command status. Profiling remains optional, uses device
timestamps, and should not be compared across different devices.

OpenCL defers deletion of a kernel, memory object or sampler needed by an enqueued command,
of a program until attached kernels are deleted, of a context while objects
are attached, and of a queue while work requires it. An event needed by a
pending command or a dependency is not destroyed merely by releasing the
application reference. Queue release itself implicitly flushes under OpenCL;
the asynchronous binding does not call `Flush`. These are lifetime guarantees,
not promises of observable native reference-count increments. The binding
adds no Ada reference to parent owners, and its only per-command retain is for
sampler arguments (see [in-flight lifetime](#in-flight-lifetime)). If using a
user event, managed or borrowed through the bridge, first set the status of
waited-on user events before releasing any non-event OpenCL objects (including
replacement cleanup), as required by `clSetUserEventStatus`. See
[managed user events](#managed-user-events).

After accepted enqueue, a later sequential setter cannot change the earlier
command's captured arguments: this applies to scalar data, buffer identities
and dynamic local bytes. Managed slot references are a separate resource from
the native command's attachments. Retain-before-assignment, commit-before-old
release, candidate rollback, uncertainty and retryable cleanup are unchanged;
failed replacement cannot roll back accepted work. Callers must synchronize
against simultaneous enqueue and argument mutation of the same kernel and
against releases or conflicting buffer access. Asynchronous host transfers
use a separate staging owner, never a pinned caller array.

`Profiling` returns queued, submitted, start, or end as full unsigned 64-bit
nanoseconds in the device timer domain. It does not wait, estimate, or use a
host clock. Zero is a valid value. Availability typically requires successful
completion and a profiling-enabled queue; a user event has no profiling data.
Native errors including `CL_PROFILING_INFO_NOT_AVAILABLE` are preserved. Do not
compare timestamps across devices or assume that an event always has data.
## Managed separate compilation

`OpenCL.Programs.Compilation` uses core 1.2 `clCompileProgram` and
`clLinkProgram`. Neither version strings nor `Compiler_Available` establish
`Linker_Available`; query both flags. The operations don't preflight these
flags: a native rejection carries the actual status. Both calls are blocking,
with null callback and user data. There is no implicit build, retain, queue
flush, finish or retry. `Programs.Build` is unchanged, except that it rejects
a failed link (see below).

Use aliased, limited owners. `Header` and `Input` are limited records with
access discriminants so ordinary local `'Access` works without unchecked
access. The caller must keep the owners, device identities and names live
and synchronize all conflicting access, including builds, metadata queries,
closure and finalization. A list is not an ownership transfer. No reference to
an Ada input survives the call. An independent call uses independent storage.

* `Compile` accepts only programs created from source, including every header.
  Source provenance is set on successful creation and cleared on successful
  close. Headers share the target's native context. They need no binary and
  need not have been compiled. The explicit, ordered device selection must be
  nonempty, distinct, non-null and exactly associated with the target. An
  ancestor is not a substitute. Options are passed byte-for-byte. Empty
  options and both arrays for zero headers are null. Nonempty names are
  paired with their sources in input order; path components are allowed.
  As managed policy names must be nonempty and bytewise unique (the native
  search would use the first match); no path normalization is performed.
  Use trusted names and source; implementations may materialize headers or
  search host directories. All C strings reject embedded NULs. Query
  `Build_Log` on the still-open target after a compiler failure.
* `Link` requires an empty destination, open context, distinct exact context
  devices and a nonempty ordered list of open programs in that context.
  For each device, check input association before querying `Binary_Type`.
  Unassociated or `No_Binary` means absent. All inputs must provide compiled
  objects or libraries for that device, or **all** must be absent; the latter
  device stays in the list but gets no executable. A partial set is rejected
  locally instead of reaching `CL_INVALID_OPERATION`. Executables and unknown
  types are not accepted as link inputs. `Library` supplies `-create-library`
  followed, if necessary, by one space and the caller's options. `Executable`
  supplies just the options. The substring `-create-library` is reserved in
  additional options as a conservative managed policy. The driver checks the
  remaining option grammar. An executable needs no further build.
* `Limits.Build` reuses the build limits, including the effective option length
  before termination. `Max_Total_Bytes` covers native argument arrays and
  character buffers including all terminators. Metadata queries have separate
  limits; allocator bookkeeping, the runtime compiler and the caller's Ada
  values are not counted. Divide remaining capacity by stride before charging
  each allocation. Counts fit `cl_uint` and the total is capped at
  `Natural'Last` even if the caller requests more. Scratch is released on
  every exit. No heap acquisition follows successful native acquisition.
* The pinned [runtime layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L9889-L9944)
  says that a link which can begin returns a valid program, and that with null
  notification `errcode_ret` then reports `CL_SUCCESS` or
  `CL_LINK_PROGRAM_FAILURE`. Every other failure returns null. PoCL returns null
  for a failed link too. `Link` therefore handles each reply explicitly:

  | `errcode_ret` | Program | Result | Destination |
  | --- | --- | --- | --- |
  | `CL_SUCCESS` | new | `Success` | owns the program |
  | `CL_LINK_PROGRAM_FAILURE` | null | `Runtime_Failure`, -17 | empty |
  | `CL_LINK_PROGRAM_FAILURE` | new | `Runtime_Failure`, -17 | owns it, `Is_Failed_Link` |
  | other error | null | `Runtime_Failure`, exact status | empty |
  | `CL_SUCCESS` | null | `Inconsistent_Response`, status kept | empty |
  | other error | non-null | `Inconsistent_Response`, status kept | empty |
  | any written | an input | `Inconsistent_Response`, status kept | empty |
  | not written | any | `Inconsistent_Response`, no status | empty |

  Three facts are separate: `Is_Open` means that the owner holds a native
  reference, `Is_Failed_Link` that it holds one only for diagnosis, and the
  `Link` result whether linking succeeded.

  A failed-link owner is for diagnosis: `Build_Status` and bounded `Build_Log`
  work, `Close` releases it. `Programs.Build`, kernel creation and use as a link
  input, compile target or header are rejected without a native call. A native
  build could replace the link's status and log, or succeed on an owner that is
  still marked as failed. A refused `Close` keeps
  the reference and the state for a retry, and its status is reported by
  `Close`, separately from the link result. Finalization makes one release
  attempt; if that is refused, the reference is lost, as for any program owner.

  The last four rows establish no ownership. An unwritten status is detected
  with the reserved `cl_int'First` sentinel. Such a handle is deliberately
  neither adopted nor released, because releasing a reference that was not
  transferred could destroy an input or another owner's program. If a
  nonconforming driver did transfer one, it is abandoned. This differs from the
  binary-import cleanup policy.
* The linked program keeps its own context attachment; it survives closing or
  finalizing the inputs. `Programs.Close` leaves a failed release retryable;
  finalization attempts release once and suppresses failures. Resolve pending
  user events before release, including implicit finalization of programs or
  other referenced resources. Linking does not satisfy those dependencies.

See the [OPENCL-024 record](qualification/opencl-024.md).
