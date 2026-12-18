# Handwritten OpenCL API architecture

[`OpenCL.Raw`](../src/opencl-raw.ads) remains a separately usable, generated
ABI interface. Its [coverage](../generated/coverage.md) describes declarations,
not high-level functionality or supported device features. The library links
the system loader; it adds no C imports or production C adapters above Raw.

## Public packages and coverage

| Ada package | Handwritten coverage |
| --- | --- |
| [`OpenCL.Results`](../src/opencl-results.ads) | Shared outcome kinds, optional original status, generic scalar/sequence results, and a common string result |
| [`OpenCL.Discovery`](../src/opencl-discovery.ads) | Distinct private borrowed `Platform` and `Device` identities, native-width numeric subtypes and per-call limits |
| [`OpenCL.Discovery.Platforms`](../src/opencl-discovery-platforms.ads) | `Enumerate` and all 5 generated platform selectors: `Name`, `Vendor`, `Version`, `Profile`, `Extensions` |
| [`OpenCL.Discovery.Devices`](../src/opencl-discovery-devices.ads) | Filtered `Enumerate` and all 14 generated device selectors: `Name`, `Vendor`, `Driver_Version`, `Version`, `Profile`, `Extensions`, `Kind`, `Vendor_ID`, `Compute_Units`, `Max_Work_Item_Dimensions`, `Max_Work_Group_Size`, `Max_Work_Item_Sizes`, `Global_Memory_Size`, `Available` |
| [`OpenCL.Discovery.Borrowing`](../src/opencl-discovery-borrowing.ads) | Exact raw `Borrow` overloads and `View` of a trusted raw device; no transfer or retain |
| [`OpenCL.Contexts`](../src/opencl-contexts.ads) | Limited `Context`, `Create` overloads, `Close`, `Is_Open`, `Borrow`, `Reference_Count`, `Number_Of_Devices`, `Associated_Devices`, `Platform_Property`, and scalar result instances `Counts` and `Platforms` |

Discovery never chooses a platform or device on the caller's behalf. Device
enumeration requires an explicit platform. `All_Types` is the OpenCL special
mask; use the Ada `or` operator to combine the named flag constants. Zero
and unknown filter bits are rejected locally, except for `All_Types` itself.
The type returned by `Kind` preserves all 64 bits, including unknown bits.

Identities are comparable by equality within their own type. Copying an
identity does not retain it; discarding one does not release it. Identities are
valid only as long as the runtime says they are; a default-initialized identity
is rejected without calling C. Consumers never manage C pointers or buffers.
Results are ordinary Ada values and can outlive the scratch buffers. All
collections are one-based and enumeration preserves the runtime's order.

## Result convention

Check `Kind` before accessing `Value`, which exists only on `Success`. Sequence
`Length` is zero on failure, and also on success for a valid empty string.
Use `Status.Present` before reading `Status.Code`:

| Kind | Meaning and status |
| --- | --- |
| `Success` | Validated value; no status needed |
| `No_Platforms` | Zero platform count (no status) or `CL_PLATFORM_NOT_FOUND_KHR` (preserved) |
| `No_Matching_Devices` | Zero device count (no status) or `CL_DEVICE_NOT_FOUND` (preserved) |
| `Runtime_Failure` | Other non-success runtime statuses are preserved exactly, including invalid selectors or stale identities rejected by OpenCL |
| `Invalid_Argument` | Local validation (e.g., default identity or invalid filter); no status |
| `Resource_Limit` | A configured cap, representational bound or scratch/result storage failure; retain the original fill error if it triggered the growth check |
| `Inconsistent_Response` | Malformed bytes/counts, null handles, invalid Booleans or stable dimension disagreement; retain the original fill error if it triggered the growth check |
| `Retry_Exhausted` | Evidence of a count/size change on the final attempt; retain the last fill error if there was one |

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
opaque handles initialized to null. Future program, kernel and event
queries can use the same helpers without introducing new C adapters. Raw handles
and storage addresses are implementation details of this layer.

There is no discovery cache or shared error state. The binding does not add
synchronization to the loader or vendor ICD. Calls that the runtime allows to
overlap use independent Ada scratch storage and results. No operation promises
an atomic snapshot across multiple calls; changes that do not affect reported
sizes/counts cannot be detected. As with Raw, an in-process ICD must honor
buffer capacities and C pointer lifetimes. The binding validates the protocol
and detectable incomplete writes, but cannot sandbox a driver or prove that
each byte of a fixed-width scalar was written if the ICD falsely reports success.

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
native mask by value. There is no fallback between the two paths.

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