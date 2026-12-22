# OPENCL-017 — Generated image bindings, managed image ownership, format discovery and blocking image transfers

## Scope

- Seven generated Raw commands: `clCreateImage` (1.2), the deprecated OpenCL
  1.0 constructors `clCreateImage2D` and `clCreateImage3D`,
  `clGetSupportedImageFormats`, `clGetImageInfo`, `clEnqueueReadImage` and
  `clEnqueueWriteImage`, with `cl_channel_order`, `cl_channel_type`,
  `cl_image_info`, the `cl_image_format` and `cl_image_desc` records, and 61
  constants.
- A limited managed owner, `OpenCL.Images.Image`, for ordinary 2D images
  created only with `clCreateImage`, with device capability and context
  format discovery, a reviewed managed format policy and blocking,
  tightly packed rectangular `Read` and `Write`.
- **Out of scope:** managed 1D, 3D and array images, image-buffer
  associations, image copy and fill, image/buffer copies, image mapping,
  managed pitched and nonblocking image transfers, samplers, managed image
  kernel arguments and OpenCL 2.x/3.x optional image additions. No new
  mandatory OpenCL 2.x or 3.x import is introduced.

PR #15 (the outstanding documentation PR) is not incorporated. No crate
version, tag, Pages deployment or Alire publication is part of this change.

## Baseline

Development started while PR #20 (OPENCL-016-R1) was open, in a separate
worktree, from its exact reviewed head
`24f49e4bf6e48a69972202b240d9480e231d0fe1` (tree
`b8bebe26fee647d6d3b83fa71ed5235ab2ecf144`). PR #20 merged at
2026-12-21T04:43:14Z as `cae70933a4ccde6d8592f43f5fa2a3f3ef251577`, whose
tree is the same `b8bebe2`; `git log 24f49e4..origin/main` contains only the
merge commit and `git diff 24f49e4 origin/main` is empty. PR #20 needed no
correction. The branch was rebased onto `origin/main` before delivery (see
[Delivery](#delivery)).

The baseline was not re-qualified: its evidence is the OPENCL-016-R1 record
and the hosted runs on the same tree. The inventory was re-measured on the
baseline tree (log `baseline-inventory.log`):

| Inventory | Expected | Observed |
| --- | ---: | ---: |
| Raw commands | 50 | 50 |
| Cumulative OpenCL 1.2 commands | 49/89 | 49/89 |
| Registry types / constants | 51 / 172 | 51 / 172 |
| Synthesized declarations | 12 | 12 |
| Mandatory direct imports | 41 | 41 (`baseline.txt`) |
| Generator tests | 99 | 99 |
| Mutation/control cases | 437 | 437 (inherited from opencl-016.md; runners unchanged) |
| Managed compatibility operations | 173 | 173 |
| Independent Alire consumers | 15 | 15 |

## Specification audit

Pinned to OpenCL-Docs `v3.1.2` (`219be24fc8947c68ee45b4d25b55a92b8f799f29`),
the commit pinned for `cl.xml`:
[`api/opencl_runtime_layer.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
(SHA-256 `ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166`,
"R" below) and
[`api/opencl_platform_layer.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_platform_layer.asciidoc)
(SHA-256 `ad1b16562849d0e0d88644a892103810cedee1312c5068bab5ebf71087308a07`, "P").

| Topic | Specification | Binding rule |
| --- | --- | --- |
| Image capability | P L695–699: `CL_DEVICE_IMAGE_SUPPORT` is `CL_TRUE` if images are supported "and `CL_FALSE` otherwise". | `Supports_Images` is the only capability evidence; any other `cl_bool` is `Inconsistent_Response`. |
| API availability vs capability | R L2233–2236, L2447–2449, L2543–2545 (`CL_INVALID_OPERATION` if no device in the context supports images); R L3778 (transfer on a device without images). | Entry points are mandatory in core; the capability is per device. No version (including 3.x) is treated as proof. |
| 2D dimension limits | P L785–800: `IMAGE2D_MAX_WIDTH/HEIGHT`, at least 16384 if images are supported, 0 otherwise; R L2891–2909 ("for all devices in the context"). | `Max_2D_Size` reports both; checking is native (`CL_INVALID_IMAGE_SIZE`), only zero is rejected locally. |
| Supported format enumeration | R L3175–3179: a **union** over all devices; empty when no device supports images. Errors R L3183–3198 (`CL_INVALID_VALUE` if `num_entries` is zero with a non-null list). | Empty list is a success; the union caveat is documented; count and fill calls are always consistent. |
| Minimum formats | R L3290–3322: for 1.2 and 3.x full-profile devices with images, `CL_RGBA` with `UNORM_INT8`, `UNSIGNED_INT8`, `FLOAT` and others, and `CL_BGRA`/`UNORM_INT8`. Single-channel `CL_R` is not required for 1.2/3.x. | The policy does not assume any format exists; each must be listed. |
| Format descriptor | R L2567–2575 (bits per element must be a power of two); channel orders R L2577–2667; data types R L2669–2811; byte layouts R L2813–2845; packed types R L2847–2861. | Only four unpacked formats are sized; packed (`565`, `555`, `101010`) and padded (`x`) orders are never sized. |
| Creation | R L2225–2340: valid non-zero image and `CL_SUCCESS`, else `NULL` with an error. | Unwritten status or any contradictory pair is not adopted. |
| Flags | R L2106–2107: zero defaults to `CL_MEM_READ_WRITE`; access-mode meaning R L3360–3391. | The managed constructor always passes one explicit kernel access flag. |
| Host pointer | R L2320–2322 (`CL_INVALID_HOST_PTR` pairing rules). | Managed creation passes a null pointer and no host-memory flags. |
| Descriptor fields | R L2921–2936 (row pitch zero without a host pointer), L2950–2967 (slice pitch), L2974–2984 (`num_mip_levels` and `num_samples` must be 0), L2985–2996 (`mem_object` null except for image-from-memory). | Managed descriptor: 2D, width, height, every other field zero or null. |
| Legacy constructors | R L2375–2458 (`clCreateImage2D`), L2460–2554 (`clCreateImage3D`, depth > 1); deprecated by 1.2 (`cl.xml` feature 1.2 `remove` comment; `cl.h` `CL_API_PREFIX__VERSION_1_1_DEPRECATED`). | Raw only. The managed package never calls them and never falls back. |
| Origin and region | R L3642–3661: 2D images require `origin[2] = 0` and `region[2] = 1`; no region value may be 0. | Managed origin `(X, Y, 0)`, region `(Width, Height, 1)`; zero rejected locally. |
| Pitches | R L3667–3682: row pitch ≥ element size × width, 0 selects it; slice pitch must be 0 for 1D/2D images. | Managed row pitch is exactly `Width × element`, slice pitch 0. Raw keeps both full-width parameters. |
| Element size | R L4619–4624 (`CL_IMAGE_ELEMENT_SIZE`, bytes per element). | The policy size must equal this native value before any transfer. |
| Row pitch query | R L4625–4634: zero at creation returns width × element size. | Checked live; Oclgrind's deviation is recorded below. |
| Bounds | R L3749–3755: out-of-bounds regions and a null pointer are `CL_INVALID_VALUE`. | Checked locally first, with subtraction (no wrap). |
| Blocking host memory | R L3708–3734: a blocking read returns after the data is copied; a blocking write's memory may be reused on return. | Only `CL_TRUE`; Ada arrays are used only for the call's duration. |
| Failed read | R L3738–3789 (error list; partial writes are not excluded). | A failed read may have modified the destination; documented as for buffers. |
| Retention and destruction | R L5855–5925: release decrements; the object is deleted after the count reaches zero and queued commands finish. | One reference per owner; failed release keeps it for retry; images outlive context owners natively. |

**Mandatory API vs optional capability.** All seven commands are core
entry points the loader must export (`clCreateImage` from 1.2, the others
from 1.0). Image support is separately optional for each device. An
advertised capability that then fails (a native error) is reported with the
exact status. It is distinct from an absent capability (`Supports_Images`
false), which the live harness and the example report as `NOT_SUPPORTED`
without crediting any operation.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 50 | **57** |
| Cumulative OpenCL 1.2 commands | 49/89 (55.1%) | **56/89 (62.9%)** |
| Per-feature 1.0 / 1.1 / 1.2 generated | 42 / 4 / 3 | 48 / 4 / 4 |
| Types / constants generated | 51 / 172 | 56 / 233 |
| Synthesized declarations | 12 | 12 |

The coverage figures are computed from `generated/coverage.json`, not
assumed. `clCreateImage2D` and `clCreateImage3D` are required by the 1.0
feature (and listed in the 1.2 feature's deprecation `require` comment); the
per-feature counts follow the registry's `require` membership.

New types: `Channel_Order`, `Channel_Type`, `Image_Info` (distinct unsigned
32-bit derivations), and the records `Image_Format` and `Image_Desc`. New
constants (61, all core 1.0–1.2): 13 channel orders (including the 1.1
`Rx`, `RGx`, `RGBx`), 15 channel data types, 6 image object types, 11
image information selectors, 10 device image selectors, 4 image errors and
2 command types. OpenCL 2.x image constants (sRGB, depth, ABGR,
`UNORM_INT_101010_2`) are deliberately not selected. Reviewed names avoid
hiding subtype marks: `CL_IMAGE_FORMAT` is `Image_Format_Info`, `CL_FLOAT`
is `Float_Channel`, and the `context`, `image_format`, `image_desc` and
`image` formals become `On_Context`, `Format`, `Descriptor` and `Item`.

### Record representation

The registry (`cl.xml` L295–314) and the pinned header (`CL/cl.h` L128–153)
were reconciled as independent inputs:

| Member | Registry | `cl.h` | Ada |
| --- | --- | --- | --- |
| `cl_image_format` | `cl_channel_order`, `cl_channel_type` | same, both `cl_uint` | `Channel_Order`, `Channel_Type` (32-bit) |
| `image_type` | `cl_mem_object_type` | same | `Mem_Object_Type` (32-bit) |
| width … slice pitch | six `size_t` | six `size_t` | six `Size_T` (native) |
| `num_mip_levels`, `num_samples` | `cl_uint` | `cl_uint` | `UInt` |
| final member | text-only `union { cl_mem buffer; cl_mem mem_object; }` | anonymous union under `CL_VERSION_2_0 && __CL_HAS_ANON_UNION__`, otherwise a lone `cl_mem buffer` | one `Mem_Object : Mem` |

The registry's union was previously preserved as raw text and never lowered.
The generator now admits exactly two reviewed record shapes
(`policy.FIELD_RECORDS`), plus one exact union spelling
(`policy.RECORD_UNIONS`) whose alternatives are the same opaque handle and
which must be the final member. Every marked member must match the reviewed
spelling, order and declared type, and lower to a 32/64-bit fixed-width
integer with natural alignment, native `size_t` or an opaque handle. Any
other shape, union text, position or member type is `Unsupported`; there is
no general C structure translator. These records are admitted only as
pointer parameters, never by value or as results. Because `Mem` is private,
`Image_Desc` gets its C convention by `pragma Convention` in the private part
(an aspect would freeze the record before `Mem`'s full view).

On the qualified LP64 targets the descriptor is 72 bytes, 8-byte aligned: a
4-byte type, 4 bytes of padding, six 8-byte sizes, two 4-byte counts and an
8-byte handle. These numbers were not assumed: the ABI oracle compares every
offset, width, size and alignment with `offsetof`/`sizeof`/`_Alignof` from
the pinned header on each architecture.

Five generator tests (104 in total) cover the seven signatures and their
feature membership and deprecation suffixes, both exact record shapes and
declaration order, eight fail-closed record mutations (reordering,
narrowing, truncation, removed, altered or moved union, reordered format) and
a narrowed channel typedef, the pointer-only rule for records, and 12
constants with their exact feature owners. `verify_raw_baseline.py` now also
protects the OPENCL-016 baseline (13 baselines). Every earlier Raw
declaration, coverage identity, pin and the license are unchanged. Generated
Ada was never edited by hand.

### Independent C/Ada ABI probes

[`image_oracle.c`](../../tests/images/abi/image_oracle.c) wraps all seven
symbols with GNU ld `--wrap`; `_Static_assert` requires each wrapper type to
equal the exact `cl.h` prototype. [`image_abi.adb`](../../tests/images/abi/image_abi.adb)
reports Ada's own layouts and makes ten calls. The oracle checks:

- `Image_Format` size, alignment, both offsets and widths, and the array
  stride and alignment used for format lists; `Image_Desc` size, alignment
  and all ten offsets and widths, and the `buffer`/`mem_object` alias offset.
- `Channel_Order`, `Channel_Type` and `Image_Info` layouts; all 61 constant
  values against `cl.h`.
- `clCreateImage` with every descriptor field distinct and full-width
  (sizes above 2^62, counts near 2^32), flags with bit 62, a non-null host and
  memory object, the status pointer, and a signed failure status.
- `clCreateImage2D`/`clCreateImage3D` with distinct width, height, depth and
  pitch values (substitution detection) and a nullable status.
- Format count and list queries: full-width count, exact array storage,
  element order and representation, nullable outputs and a signed status.
- `clGetImageInfo` with a full-width capacity, value and written size.
- Read and write with the exact origin and region pointers and six distinct
  values, full-width row and slice pitches, host pointer identity, two wait
  events and a writable output event (read) and null dependencies (write),
  returning signed statuses `-14` and `-40`.

Loader exports are verified separately by
[`verify_image_loader.py`](../../tools/tests/verify_image_loader.py) against
the system `libOpenCL.so.1`. Locally (ocl-icd 2.3.3-1) `nm -D` shows
`clCreateImage@@OPENCL_1.2` and the other six `@@OPENCL_1.0`.

## Managed API

New package [`OpenCL.Images`](../../src/opencl-images.ads) (all additive; no
existing declaration changed):

- `type Image is limited private` (controlled); `Kernel_Access`,
  `Image_Type`, `Image_Format` (native `Order` and `Data_Type`),
  `Format_List`, `Extent_2D`, `Managed_Format`, `Transfer_State`,
  `Transfer_Step`, `Transfer_Result`; result instances `Format_Lists`,
  `Formats`, `Sizes`, `Counts`, `Flags`, `Context_Identities`, `Extents`.
- Discovery: `Supports_Images`, `Max_2D_Size`, `Supported_Formats`.
- Policy: `To_Format`, `Managed_Element_Size`.
- Ownership: `Create_2D`, `Close`, `Is_Open`, `Borrow`, `Finalize`.
- Metadata: `Width`, `Height`, `Format`, `Element_Size`, `Reference_Count`,
  `Associated_Context`.
- Transfers: `Write`, `Read` (blocking, tightly packed).

The contract is in the [architecture guide](../architecture.md#managed-images).

### Managed format policy

| `Managed_Format` | Order / data type | Bytes per pixel | Basis |
| --- | --- | ---: | --- |
| `R_Unsigned_Int8` | `CL_R` / `CL_UNSIGNED_INT8` | 1 | One unnormalized 8-bit channel (R L2735–2738) |
| `RGBA_Unsigned_Int8` | `CL_RGBA` / `CL_UNSIGNED_INT8` | 4 | Bytes R, G, B, A (R L2813–2830) |
| `RGBA_Unorm_Int8` | `CL_RGBA` / `CL_UNORM_INT8` | 4 | Same layout; normalized on the device, not on the host |
| `RGBA_Float32` | `CL_RGBA` / `CL_FLOAT` | 16 | Four native `cl_float` (R L2759–2766) |

All four are valid combinations (`CL_R` and `CL_RGBA` accept every listed
data type; none is a packed type). The deterministic fixture independently
states this table from `cl.h` and fails on any difference. Every other
format, including the packed `UNORM_SHORT_565`/`555`/`INT_101010`, padded
`Rx`/`RGx`/`RGBx`, `HALF_FLOAT` and unknown values, has no managed size: a
transfer returns `Unsupported_Format` without a native call. No runtime is
required to support any of these formats; each is used only if listed.

### Ownership guarantees

- One validated native reference per owner; an unwritten status, success
  with a null handle, or failure with a handle is never adopted.
- `Close` releases once; a failed release keeps the exact reference and
  status for retry. Finalization makes one best-effort attempt and contains
  exceptions; a refused release at finalization abandons the reference.
- No context retain is taken; the native image keeps its context alive, so
  the image stays usable after its context owner closes (qualified live).
- No silent constructor fallback: `Create_2D` calls only `clCreateImage`.

## Deterministic behavior fixture

A new test crate, [`tests/images`](../../tests/images), has `abi`, `mock` and
`live` modes. The mock wraps every OpenCL call the package and its setup may
make; any other import fails to link, and the two legacy constructors abort if
called. [`image_fixture.c`](../../tests/images/mock/image_fixture.c) counts
context, queue and image references exactly and stores image pixels. It
accepts a transfer only when an armed expectation matches every forwarded
value, and it applies effects to its own byte store so the test can check
them (a failed read deliberately scribbles over the destination). Native
conditions that no valid request can produce, such as a context mismatch, an
out-of-bounds region, a transfer after an element-size mismatch or a fill
after an unbounded count, have their own diagnostics. At each group's end it
requires every expectation to have been consumed and no leaked reference.

| Area | Scenarios |
| --- | ---: |
| Capability supported; absent; malformed `cl_bool`, native failure and null device | 3 |
| Managed policy against an independent `cl.h` table; packed, padded and unknown formats unsized | 1 |
| Enumeration order and unknown values; empty list; grow then shrink; retry exhaustion; byte bound and count overflow; unwritten count and entries, native failure, closed context | 6 |
| Creation and metadata; zero dimensions and closed context; two native failures; three contradictory responses; failed release and retry | 5 |
| Survival after context-owner closure; scope finalization; refused release at finalization contained | 3 |
| Full and partial rectangles with fixture-side byte and sentinel checks | 2 |
| Empty regions, seven out-of-range or wrapping coordinates; byte-count overflow (including a wrapped product that equals the host length), transfer cap; host length short, long and empty | 3 |
| Packed and unknown formats; element-size mismatch (native size and native format); single-channel 8-bit | 3 |
| Five validation query failures with exact statuses; context mismatch and closed owners | 2 |
| Failed native write and read with exact status (read scribble observed) | 1 |
| Two independent owners on separate tasks meeting inside native transfers | 1 |
| **Total** | **30** |

No rejected request reaches native code; the fixture's transfer counter is
asserted. The suite passed **20 consecutive runs** locally (and within the
full gate run below); CI repeats it 20 times on each architecture.

## Mutation and control campaign

The 437 prior mutation/control cases are unchanged.
[`qualify_image_mutations.py`](../../tools/tests/qualify_image_mutations.py)
adds **36** cases: two unmodified controls (ABI and mock) and 34 mutations,
each required to fail with its own named diagnostic. A build failure, a
timeout or any other output does not count, and the unmodified control in
each mode must pass.

| Required category | Mutations (diagnostic source) |
| --- | --- |
| Incorrect image format layout | Fields reordered; channel order narrowed to 16 bits (oracle) |
| Incorrect descriptor field order or width | Width/height reordered; depth narrowed to `UInt`; memory member dropped (oracle) |
| Incorrect native symbol | `clCreateImage` renamed (linker) |
| Width/height substitution | Managed creation swaps them (fixture); legacy 2D swaps them (oracle) |
| Wrong channel order or data type | Wrong `CL_RGBA` and `CL_FLOAT` values (oracle); policy maps `R` to `A` or `FLOAT` to `HALF_FLOAT` (independent fixture policy) |
| Wrong origin or region pointer | Origin and region pointers swapped (oracle); managed origin `(Y, X)` and region depth 0 (fixture) |
| Truncated native pitch | Read row pitch narrowed to `UInt` (oracle) |
| Event forwarding | Read output event not forwarded (oracle) |
| Missing capability validation | Malformed `cl_bool` accepted |
| Format count overflow | Count bound removed: unbounded allocation reaches the native fill |
| Missing bounds checks | Width bound removed; unchecked `X + Width` sum |
| Incorrect element-size calculation | `RGBA_Float32` sized as 4 bytes |
| Missing native element-size reconciliation | Native element-size comparison removed |
| Incorrect host byte-count validation | Exact-length check weakened; byte-count product unchecked (wrapping product) |
| Missing context validation | Queue/image context comparison removed |
| Incorrect ownership or release | Release right after adoption; owner not cleared on release; reference dropped after a failed release; finalization does not release; silent legacy-constructor fallback |
| Fabricated success after a native failure | Failed transfer reported `Completed`; failed creation reported successful; contradictory creation adopted |

Total: **437 + 36 = 473** mutation/control cases. The compatibility fixtures
gain one test (13 in total) with seven negative controls and three
promotion attempts: a 1.0 floor for the 1.2 `Create_2D`, an added legacy
constructor dependency, a dropped capability requirement, dropped
`CL_IMAGE_ELEMENT_SIZE` and `CL_MEM_CONTEXT` selectors, a version-only witness
for an `image-support` operation and a dropped operation. Two PASS claims and a
mock witness are each rejected as `unsupported promotion or non-live witness`.

## Compatibility

The linked production surface grows from 41 to **46** direct imports:
`clCreateImage` (core 1.2) and `clGetSupportedImageFormats`,
`clGetImageInfo`, `clEnqueueReadImage`, `clEnqueueWriteImage` (core 1.0). The
deprecated `clCreateImage2D` and `clCreateImage3D` are Raw-only and are not
linked. The documented OpenCL 1.2 loader floor is unchanged (`clCreateImage`
joins the existing 1.2 imports), and no 2.x/3.x export becomes mandatory.

- [`baseline.txt`](../../tests/queues/compat/baseline.txt) lists 46
  commands; `qualify_queue_compat.py` requires exactly that set from `nm`
  and that each is core 1.2 or earlier.
- The strict legacy-computation loader exports all 46 at pinned-header
  signatures; the five new ones are link-only and abort if called. Its
  74-call ledger is unchanged.
- `verify_image_loader.py` checks the system loader for all seven image
  commands and the device, memory and queue queries the package uses.
- `managed-compatibility.tsv`, `managed-native-contract.tsv` and
  `managed-witnesses.tsv` add 18 `Images` operations (191 total). The
  audited contract lists every command and selector, including the
  validation queries of `Read`/`Write`. `Create_2D` has core floor 1.2; the
  other native operations 1.0.
- A new requirement, `image-support`, records the optional device
  capability. It is distinct from any core floor and may be witnessed only by
  the capability-checked `image` profile; `managed-format` records the
  policy. A version-only witness is rejected.
- Four new profiles (`image-capability`, `image`, `image-host`,
  `image-detail`) are **`NOT_EXECUTED`** in all six retained COMPAT-003
  environments, because those logs predate the witnesses. They are absent
  from the validator's live allowlists, so a PASS claim fails validation
  until a reviewer updates both from inspected runs. Finalization and the
  open predicate are grouped separately (`image-detail`) from the executed
  live paths, so a later promotion of `image` cannot credit them.
  Historical observations and claims are unchanged.

## Native results

Local environment: Debian 13 x86-64, AMD Ryzen 9 7945HX, ocl-icd 2.3.3-1.
Toolchain (measured through Alire at the start of the final campaign; see
[Local execution record](#local-execution-record)). No AArch64 or hardware
GPU run is claimed locally; native AArch64 results come only from hosted CI.
AMD GPU qualification was not attempted.

Devices and formats were selected only by discovery: the device by
`Supports_Images`, and each managed format only if it appears in that
context's 2D `READ_WRITE` list.

| Observation | PoCL 6.0-6 (isolated Debian extraction, OpenCL 3.0, LLVM 18.1.8) | Oclgrind 21.10-3 (pinned, isolated, OpenCL 1.2) |
| --- | --- | --- |
| `CL_DEVICE_IMAGE_SUPPORT` | TRUE | TRUE |
| 2D maximum | 32768 × 32768 | 8192 × 8192 |
| 2D `READ_WRITE` formats listed (managed) / 2D `READ_ONLY` (Raw) | 56 / 56 | 104 / 104 |
| Managed `R_UNSIGNED_INT8`, `RGBA_UNSIGNED_INT8`, `RGBA_UNORM_INT8`, `RGBA_FLOAT32` listed | all four | all four |
| Per format: 13×7 image; native size, format, element size (1/4/4/16), one reference, context | PASS (4 formats) | PASS (4 formats) |
| Per format: full write and read of independently generated bytes, every byte | PASS | PASS |
| Per format: 6×4 region at (3, 2), full readback, changed pixels and untouched sentinels, region read | PASS | PASS |
| Per format: metadata and full read after the original context owner closed; explicit close | PASS | PASS |
| Raw `clGetSupportedImageFormats` count and fill (RGBA8 present) | PASS | PASS |
| Raw `clCreateImage` 6×4 RGBA8; host row pitches 32 and 17 (padded); 3×2 region at (2, 1) read and modified; zero-pitch full read; host padding untouched | PASS | PASS |
| Raw `clCreateImage2D` 9×5 `R`/`UNSIGNED_INT8` transfer | PASS | PASS |
| Raw `clCreateImage3D` 4×3×2 `R`/`UNSIGNED_INT8`, row pitch 7, slice pitch 23 | PASS | PASS |
| `CL_IMAGE_ROW_PITCH` after zero-pitch creation (specified width × element) | 24, 9, 4 (as specified) | **0, 0, 0** |
| Native C: out-of-bounds region read (specified `-30`) | `-30` | **0** |
| Native C witness `opencl12_images.c` (capability, list, creation, region transfer, legacy constructors) | PASS | PASS |
| Example `opencl_image_objects` (checkout and Ada-only stage) | PASS | PASS |

The live harnesses are [`image_live.adb`](../../tests/images/live/image_live.adb)
and [`raw_images.adb`](../../tests/images/live/raw_images.adb). Neither
runtime lacked images, so no `NOT_SUPPORTED` line was produced; the harness,
the C witness and the example each have an explicit `NOT_SUPPORTED` path for
a device without images, which is reported and never counted as a pass.

**Recorded simulator deviations (observations, not managed failures).** In
the pinned Oclgrind source
([`runtime.cpp` at `5c9a39f`](https://github.com/jrprice/Oclgrind/blob/5c9a39f2f6a6c0d0ab3d09cc4da046d41e09c214/src/runtime/runtime.cpp),
SHA-256 `b62ab92d7ebf1fbee5d45ddf0dcc492a4d8347f824165f65caa1fc541824da50`,
the file recorded in OPENCL-016):

- `CL_IMAGE_ROW_PITCH` returns the descriptor's stored pitch (L2120–2123),
  which is zero for a zero-pitch creation, instead of width × element size
  (R L4625–4634). The Raw harness asserts this exact deviation only when run
  with `--oclgrind-21.10` (as `qualify_opencl12.sh` does) and prints a
  `DEVIATION:` line; without the flag, or on PoCL, it requires the specified
  value. A mismatched flag fails, as was checked on PoCL.
- `clEnqueueReadImage` (L4393–4439) forwards to a rectangular buffer read
  without image-bounds validation, so an out-of-bounds region returns 0
  instead of `CL_INVALID_VALUE` (R L3752). The C witness prints, but does not
  assert, the observed status. The managed package checks bounds locally
  before any native call and never relies on the runtime check.

Neither deviation changes managed behavior; no driver workaround was added.

### Local execution record

All times are 2026-12-21, -0500. The campaign ran on the working tree that
was then committed; the only file modified after it started is this record.
`git diff HEAD | sha256sum` at the start of the full run, the Oclgrind run
and the native C PoCL probe was identical
(`29cf9d630a3adae5572712e47e85a4a2b4f1d766156db327e799cf7bcfe5e196`), and a
`find -newer` over the tree after the runs lists only this record.

**Toolchain**, measured through Alire at the start of the run: `alr 2.1.1`;
`alr exec -- gnatls --version` GNATLS 16.1.0; `alr exec -- gprbuild
--version` GPRBUILD 26.0.0 (2026-04-15); `python3` 3.13.5; standalone C probes
`cc` (Debian 14.2.0-19) 14.2.0; `ocl-icd-libopencl1` 2.3.3-1; GNATdoc
`gnatdoc_bin_26.0.0`.

One sequential run (`full-gates.sh`, log `full-gates.log`,
00:35:39–00:45:33) exited 0 at every one of its 48 steps and wrote its
completion marker:

| Gate | Result |
| --- | --- |
| Input verification, `--check`, `verify_raw_baseline.py` (13 baselines) | PASS |
| Generator tests | 104 (99 prior + 5) PASS |
| Compatibility inventory / fixtures | 191 operations / 13 fixtures PASS |
| Nine system-loader symbol checks (including `verify_image_loader.py`) | PASS |
| `alr build`; `alr test` with isolated PoCL (all suites including image ABI, 30 image scenarios and image live; queue compatibility ×20 with 46 imports and the 74-call ledger) | PASS |
| `image_mock` and `buffer_map` 20 consecutive runs each | PASS |
| 17 mutation runners | 473 cases PASS (437 prior + 36 new); 477 `PASS` lines include the 4 non-case lines explained in opencl-015.md |
| 16 consumers from the checkout and from the Ada-only stage | 32 PASS |
| GNATdoc 26.0.0 public HTML (including the new image checks) | PASS; 494 warnings, the baseline count, none in the new package |
| Empty ICD directory | PASS (no platforms reported) |

The pinned Oclgrind gate (`qualify_opencl12.sh`, log `sim-final.log`,
00:46:28) then passed on the same tree: simulator identity, the four native C
probes including `opencl12_images.c`, 11 live harnesses including
`image_live --oclgrind-21.10`, and all 16 consumers twice (32). The PoCL run
of the native C image probe is `pocl-native-c.log` (00:47:23). Retained local
evidence (not committed) is in `~/opencl-017-evidence/`.

## Commands

```sh
python3 tools/generate_bindings.py --verify-inputs && python3 tools/generate_bindings.py --check
PYTHONPATH=tools python3 -m unittest discover -s tools/tests
python3 tools/tests/validate_managed_compatibility.py && python3 tools/tests/qualify_compatibility_inventory.py -v
python3 tools/tests/verify_raw_baseline.py && python3 tools/tests/verify_image_loader.py
OCL_ICD_VENDORS=/path/to/pocl.icd alr test   # includes tests/images: abi, mock, live
for i in $(seq 20); do ./tests/images/bin/image_mock || exit; done
python3 tools/tests/qualify_image_mutations.py
sh tools/tests/qualify_consumer.sh && sh tools/tests/qualify_opencl12.sh
```

## Remaining limitations

- Managed images are ordinary 2D only, created with the OpenCL 1.2
  `clCreateImage`; there is no fallback to the 1.0 constructors, so a
  pre-1.2 runtime cannot create managed images (Raw can).
- Managed 1D, 3D and array images, image-buffer associations, image copy,
  fill and mapping, image/buffer copies, managed pitched and nonblocking
  transfers, samplers and managed image kernel arguments are not provided.
- Managed transfers support only four reviewed formats. Other formats,
  including packed, padded, half-float and vendor formats, can be created and
  enumerated but are transferred only through Raw.
- `Supported_Formats` reports the union over a context's devices; in a
  multi-device context a listed format may still fail on one device's queue.
- Device maxima are enforced natively, not locally; only zero sizes are
  rejected before the native call.
- A failed native read may already have modified the destination bytes.
  Transfers block; there is no timeout or cancellation.
- A release refused during finalization abandons that image reference.
- Simulator results are not conformance or hardware evidence. Oclgrind
  21.10's `CL_IMAGE_ROW_PITCH` and missing read-bounds check are recorded
  deviations. No AArch64 run is claimed locally.
- The managed-compatibility observation table is intentionally not promoted
  for the four image profiles in this change.

## Delivery

The branch `feature/opencl-017-image-objects` was created from the reviewed
PR #20 head `24f49e4` and rebased onto `origin/main` `cae7093` after PR #20
merged. Both have tree `b8bebe2`, so the rebase changed no file and the
qualified source is the committed source. Commit and tree identities,
whitespace checks of the committed range and the prospective merge tree, and
the hosted CI links are given in the pull request, since they are only known
after this record is committed.

## R1 — Pages excerpt, native CI budget and format-count documentation

Independent manual review of `5333626` (tree `3de6970`) found it not ready
to merge. R1 corrects three findings. It does not change production
semantics, Raw declarations, generated artifacts, the crate version,
licensing or Khronos pins, and it adds no qualification step and removes
none.

### Findings

1. **Pages build failure.** Hosted Pages job
   [156566631442](https://github.com/zackboll/opencl_ada/actions/runs/50738039383/job/156566631442)
   failed with `site build: '   end Run;' is not in list`. The
   `image_objects` excerpt in `docs/site/examples.json` started at
   `if not Support.Value then` (line 115 of
   `examples/image_objects/src/opencl_image_objects.adb`) and ended at
   `end Run;` (line 96), so the end marker came before the start marker.
   The builder found the start, then searched for the end only after it, and
   failed with a bare `ValueError` from `list.index`.
2. **Native CI time budget.** In hosted run
   [50738039447](https://github.com/zackboll/opencl_ada/actions/runs/50738039447),
   the x86-64 job
   ([156566631392](https://github.com/zackboll/opencl_ada/actions/runs/50738039447/job/156566631392))
   started at 05:48:39Z and was cancelled at 06:13:55Z (25 min 16 s), during
   step 37 (buffer-operation mutations). Steps 38–41 were skipped: buffer
   mapping mutations, image mutations, the Raw baseline and the whitespace
   check. No step failed. The AArch64 job in the same run passed every step
   in 22 min 08 s. Per-step durations from the GitHub API: the mutation
   runners (steps 24–37) dominate, with x86-64 taking 20–153 s per runner;
   on AArch64, steps 37–39 took 120, 115 and 89 s. Recent native jobs on
   `main` and PR #20 took 16 min 39 s to 22 min 01 s and have grown with
   each milestone's mutation runner. The x86-64 job needs about 30 min at the
   observed rate (25 min 16 s, plus about 5 min for the four remaining steps
   at AArch64 rates). That leaves too little margin under 25 min and
   supports 40.
3. **`Supported_Formats` documentation.** The specification said that any
   count change was retried. The implementation (`opencl-images.adb`)
   retries only when the count grows past the capacity. When it shrinks,
   it returns the validated written prefix without another fill. The
   deterministic scenario `changing count: grow is retried, shrink returns
   written prefix` in `tests/images/mock/image_mock.adb` already covers
   this behavior.

### Corrections

- **Excerpt.** `image_objects` now shows lines 63–88. The excerpt runs from
  the managed `I.Create_2D (Image, Context, Format, Width, Height,
  I.Read_Write, Result);` through the full write, the 3×2 region write, the
  full read and the independent host byte check. It stops before
  `I.Close (Image, Result);`. The source link is `#L63-L88`. The other four
  excerpts resolve to the same ranges as before (`typed_discovery` L105–L125,
  `buffer_operations` L77–L100, `buffer_mapping` L43–L69, `async_transfers`
  L144–L165).
- **Excerpt validation is now stricter.** `tools/site/qualify.py`
  `excerpt_range` is the single validator, and `build.py` uses it. It
  requires two non-blank markers, each an exact line of the example source.
  The end marker must follow the start marker. Each failure names the
  example, the source path, the marker and, when the markers are reversed,
  both line numbers. Site qualification now also requires `examples.json`
  to list each of the 16 consumers exactly once. For each excerpt, it
  requires the published page to contain the revision-pinned
  `#Lstart-Lend` source link and the exact source text of those lines.
- **New negative controls** (run by `qualify.py --negative-controls`
  alongside the six existing site controls, which are unchanged):
  reversed markers (the exact R0 pair), reversed valid markers, a missing
  start marker, a missing end marker, a whitespace-trimmed marker and a
  one-element marker list are each rejected by the validator. A wrong
  excerpt line range and altered excerpt text are each rejected in a
  mutated copy of the built site. Every control must fail with its
  expected diagnostic.
- **CI.** `.github/workflows/ci.yml`: the native matrix job timeout changes
  from 25 to 40 minutes, with a comment citing the measurement. Both
  architectures, all 43 step entries, PoCL and Oclgrind qualification, the
  GNATdoc gate, every mutation and control runner, and the per-test and
  subprocess timeouts are unchanged. The Pages workflow and the Python 3.10
  job are unchanged.
- **Documentation.** The `Supported_Formats` comment in
  `src/opencl-images.ads` now distinguishes a growing count (retried within
  `Budget.Max_Attempts`, then `Retry_Exhausted`) from a shrinking count
  (the validated written prefix is returned without another retry).

### Evidence newly executed for R1

All runs used commit `95b4d25` (tree `0028a4f`) or its working tree before
the commit, on the local environment recorded above, on 2026-12-21 (-0500).
Logs are in `~/opencl-017-r1-evidence/` (not committed).

| Gate | Result |
| --- | --- |
| R0 reproduction: R1 validator on an export of `5333626` | `image_objects` rejected: `markers are reversed: end marker '   end Run;' (line 96) does not follow start marker ... (line 115)`; the other four excerpts resolve |
| `--verify-inputs`, generator tests, `--check` | PASS; 104 tests |
| `verify_raw_baseline.py` (13 baselines), compatibility validation and inventory | PASS; 191 operations |
| Inventory from `generated/coverage.json` | 57 commands, 56 types and 233 constants generated; 56/89 cumulative OpenCL 1.2 commands |
| `alr build` and `qualify_gnatdoc.sh` with GNATdoc 26.0.0 | PASS; 494 warnings (the baseline count), none in `opencl-images.ads` |
| `build.py` twice (second with `PYTHONHASHSEED=8675309`), then `diff -r` | Both PASS; each build rechecked inputs, `--check`, `alr build` and the GNATdoc gate; trees byte-for-byte identical (30 files: 26 HTML pages, 22 public API pages, 16 examples) |
| `qualify.py --negative-controls` | PASS; 6 new validator controls, 6 existing site controls and 2 new site controls rejected with their expected diagnostics |
| `browser.mjs` (Chromium 149.0.7827.55, JavaScript disabled) | PASS: desktop 1440×960 light and mobile 390×844 dark under `/opencl_ada/`; 8 screenshots |
| Published examples page | 16 `Ada source` links; `image_objects` cites `#L63-L88` and its excerpt begins with `I.Create_2D` |
| `git diff --check`: working tree, staged changes, `cae7093..HEAD`, `5333626..HEAD`, and `main` tree to the prospective merge tree | All clean; `git merge-tree --write-tree origin/main HEAD` produces `0028a4f`, identical to the HEAD tree |

These results are for `95b4d25`. The R1 delivery commit adds only this
section. The final commit's whitespace and merge-tree checks are reported
with the push.

### Evidence retained from the reviewed revision

R1 changes only a documentation comment, the site catalog and tooling, and
a workflow timeout. None of them affects compiled behavior, so the full
native campaign was not repeated. The following results recorded above for
`5333626` still apply: `alr test` with PoCL, the 30 image scenarios and live
harnesses, the 20-run deterministic repeats, the 17 mutation runners (473
cases), 46 mandatory imports with the 74-call ledger, 16 consumers from the
checkout and the Ada-only stage, the pinned Oclgrind gate and the native C
probes. Hosted CI runs every gate again on both architectures with the
corrected budget.

### R1 delivery

R1 is pushed to `feature/opencl-017-image-objects` (PR #21) as normal
commits on top of `5333626`, with no force-push. The branch still contains
`origin/main` `cae7093`. The final commit, tree and hosted run URLs are
reported in the pull request.
