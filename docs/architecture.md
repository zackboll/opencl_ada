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
Raw, then pass it to the helper. Future context, program, kernel and event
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

See the [ABI policy](abi.md) and [qualification record](qualification/opencl-004.md)
for the tested native Linux targets and the distinction between local evidence
and hosted qualification of the exact delivery.