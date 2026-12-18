# OPENCL-003 qualification

## Inputs and baseline

| Input | Identity |
| --- | --- |
| Fetched `origin/main` | `7936491a5369177f80d6df085453dde1b30c1533`, tree `92a34214761d60ff97fec4b9131919c6e1ac50ef` |
| Merged PR #1 reviewed HEAD | `f8c5128556542d7133faea2b766e74a0212f4a54` (same tree as the merge) |
| OpenCL-Docs (registry) | `v3.1.2`, `219be24fc8947c68ee45b4d25b55a92b8f799f29` |
| OpenCL-Headers | `v2026.05.29`, `6fe718c31a45fe25151362a72ef041c3a1047cbd` |

Before changes the baseline passed the input and committed-output checks,
43 generator tests each on CPython 3.10.19 and 3.13.5 (including three
byte-identical regenerations), `alr build`, ABI and enumeration tests with
PoCL (one CPU device), the empty ICD check and all six independent ABI
mutations. The fetched main also had a [successful hosted build](https://github.com/zackboll/opencl_ada/actions/runs/50200080250).
No baseline defect required repair. See [OPENCL-002](opencl-002.md) for the
previous qualification and fail-closed registry parser boundary.

## Registry/header reconciliation

These comparisons use the checked-in [registry](../../upstream/khronos/registry/xml/cl.xml),
[`cl_platform.h`](../../upstream/khronos/headers/CL/cl_platform.h),
[`cl.h`](../../upstream/khronos/headers/CL/cl.h) and
[`cl_ext.h`](../../upstream/khronos/headers/CL/cl_ext.h). Ranges below refer to
the pinned files. The header is an independent check, never a replacement
for malformed registry data.

| Selection | Registry declaration | Pinned C header and result |
| --- | --- | --- |
| `cl_char`, `cl_uchar`, `cl_short`, `cl_ushort`, `cl_int`, `cl_uint`, `cl_long`, `cl_ulong` | `types` 92–113: `intN_t`/`uintN_t` via `stdint`, 8/16/32/64 bits respectively, requested alignment 2/4/8 where annotated | `cl_platform.h` 250–260: same stdint aliases on Linux. Header uses natural target alignment for these aliases, not the XML's explicit GNU attributes; checked against those requirements by the oracle. No native C `long` assumption. |
| `cl_bool`, `cl_platform_info`, `cl_device_info` | `types` 159–164: aliases of `cl_uint` | `cl.h` 45–50: same aliases. Distinct Ada types preserve selector identities that C typedef compatibility cannot distinguish. |
| `cl_bitfield`, `cl_device_type` | `types` 160–162: `cl_device_type` → `cl_bitfield` → `cl_ulong` | `cl.h` 46–48: same chain and unsigned representation. |
| `size_t`, `void` and writable `void *` | `types` 84–90: external bases via `CL/cl_platform.h`; `void *` appears in both info commands | `cl_platform.h` includes `<stddef.h>` (line 359); C `void` is built in. Info prototypes spell writable `void *`; the registry provides no width for `size_t`, and the generator supplies none. |
| `cl_platform_id`, `cl_device_id` | `types`: pointers to distinct opaque `struct` tags | `cl.h` 35–36: same opaque pointers; no pointee layout is used. |
| `clGetPlatformInfo`, `clGetDeviceInfo` | `commands` 3619–3643: `cl_int`, handle, respective information selector, `size_t`, `void *`, `size_t *`, in that order | `cl.h` 983–1003: same structure, symbol, return and parameter identities. The registry gives `CL_API_SUFFIX__VERSION_1_0`; the header also spells `CL_API_ENTRY` and `CL_API_CALL`, which are empty in the default Linux build. `_Generic` assertions check both C prototypes and wrappers. |
| `CL_PLATFORM_PROFILE`, `CL_PLATFORM_VERSION`, `CL_PLATFORM_NAME`, `CL_PLATFORM_VENDOR`, `CL_PLATFORM_EXTENSIONS` | `cl_platform_info`, 1572–1577 | `cl.h` 279–284: matching `#define`s and values for every selected platform selector. |
| `CL_DEVICE_TYPE`, `CL_DEVICE_VENDOR_ID`, `CL_DEVICE_MAX_COMPUTE_UNITS`, `CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS`, `CL_DEVICE_MAX_WORK_GROUP_SIZE`, `CL_DEVICE_MAX_WORK_ITEM_SIZES`, `CL_DEVICE_GLOBAL_MEM_SIZE`, `CL_DEVICE_AVAILABLE` | `cl_device_info`, starting at 1591 | `cl.h` 303–347: matching values. The header marks `CL_DEVICE_MAX_WORK_ITEM_SIZES` deprecated and uses the same value for `CL_DEVICE_MAX_WORK_GROUP_SIZES` (3.1); the latter is not selected or credited as generated. |
| `CL_DEVICE_NAME`, `CL_DEVICE_VENDOR`, `CL_DRIVER_VERSION`, `CL_DEVICE_PROFILE`, `CL_DEVICE_VERSION`, `CL_DEVICE_EXTENSIONS` | Same `cl_device_info` group | `cl.h` 352–360: matching values. |
| `CL_DEVICE_TYPE_DEFAULT`, `CL_DEVICE_TYPE_CPU`, `CL_DEVICE_TYPE_GPU`, `CL_DEVICE_TYPE_ACCELERATOR`, `CL_DEVICE_TYPE_CUSTOM`, `CL_DEVICE_TYPE_ALL` | `cl_device_type`, 897–904: bit positions plus literal `ALL` | `cl.h` 293–301: equivalent shifts and literal; `ALL` is `0xFFFFFFFF`, zero-extended to the 64-bit typedef. |
| `CL_FALSE`, `CL_TRUE` | `cl_bool`, 819–825 | `cl.h` 271–273: same numerical macros; Ada uses the unsigned `Bool` typedef, not a Boolean enumeration. |
| `CL_SUCCESS`, `CL_DEVICE_NOT_FOUND`, `CL_INVALID_VALUE`, `CL_INVALID_PLATFORM`, `CL_INVALID_DEVICE`, `CL_PLATFORM_NOT_FOUND_KHR` | `ErrorCodes.0` (622–679), `ErrorCodes.1000` (690–693) | `cl.h` 187–221 and `cl_ext.h` 892: matching numerical macros; `cl_int` is the status type in the reconciled prototypes, not a typedef attached to the registry's allocation groups. |

All four commands belong to core 1.0. Of the 33 constants, 31 are listed in
core 1.0, `CL_DEVICE_TYPE_CUSTOM` in core 1.2 (also header-guarded), and
`CL_PLATFORM_NOT_FOUND_KHR` in `cl_khr_icd` only. `size_t` and `void` are
external language types, not promoted core typedefs. See [provenance](../provenance.md)
and the [ABI guide](../abi.md) for language and target policy references.

## Declaration coverage

| Inventory | Registered | Generated before → after | Deferred before → after | Unsupported before → after |
| --- | ---: | ---: | ---: | ---: |
| Commands | 252 | 2 → 4 | 48 → 79 | 202 → 169 |
| Types | 249 | 5 → 16 | 156 → 147 | 88 → 86 |
| Constants | 1334 | 4 → 33 | 1261 → 1232 | 69 → 69 |

156 extensions inventoried before and after. The two null-handle helpers
are unchanged and excluded from the registry counts. No extra type is
emitted for `void *` and no unselected alias counts as generated. More
commands are recognized/deferred because their pointer forms are now
understood; no imports outside the four-command selection are emitted.
See the [coverage report](../../generated/coverage.md) and its JSON inventory.

## Independent checks and runtime evidence

Baseline and local tests used Debian 13.8 x86-64, Alire 2.1.1, GNAT/GCC
16.1.0, GPRbuild 26.0.0 and ocl-icd 2.3.3-1. PoCL CPU ICD from Debian
`6.0-6` was isolated via `OCL_ICD_VENDORS` with the extracted prefix's
libraries and PoCL data directory, not the machine's default AMD ICD.

The independent C oracle uses the pinned headers, not generator metadata.
It tests C typedef compatibility, Ada value and object layout (including
range and alignment), handle and pointer identity, all 33 numerical
constants, and full-width input and output cookies. The `size_t` cookies use
nonzero high 32 bits on both 64-bit targets; scalar cookies include a
negative `cl_long`, a high-bit `cl_ulong`, and a `cl_bool` above `1`.
The information-call wrappers check order, handles, selector, size and
both pointer arguments, then write a scalar through `void *` and a
separate native count through `size_t *`. They also test null outputs;
probe cookies are intercepted, never sent to the ICD. Ada compilation tests
selector identity and pointer indirection, which cannot be recovered from
two numerically identical pointer or selector representations at runtime.

The local PoCL run reported `Portable Computing Language`, `OpenCL 3.0
PoCL 6.0+debian` and one CPU device. It retrieved all 11 selected strings
with exact lengths and terminators; the device reported type 2, vendor
ID 65542, 32 compute units, 3 dimensions, work-group limit 4096, global
memory 90144956416 bytes, and availability 1. The work-item result was
24 bytes, three aligned and contiguous eight-byte values `[4096, 4096,
4096]`, compared with a separate C query. These are observations, not test
expectations for other hardware. Both invalid selectors and zero capacity
with non-null storage returned `CL_INVALID_VALUE`; an empty ICD directory
returned `CL_PLATFORM_NOT_FOUND_KHR`.

Local generator qualification: 51 tests each on CPython 3.10.19 and
3.13.5, including the three regenerations under different directories and
hash seeds on each version; input verification and `--check` passed.

| Generated artifact | SHA-256 |
| --- | --- |
| `src/opencl-raw.ads` | `da4eb62c662190fec2cc9c3008607f0c30f90e8e3e34616b58afd00977a31b04` |
| `generated/coverage.json` | `28308162a5184c9951d8ece2209d08efe0c624f6966cc48d6b58360e851c9db5` |
| `generated/coverage.md` | `101e4372a6d442e54898e9633d70e4b788e62df85a02dc600db5ab15fc36055c` |

The separate Alire ABI consumer and the standalone Ada-only example build
from the local crate. `qualify_consumer.sh` builds the library first, then
builds and runs the example in a distribution containing no `tools`,
`generated` reports, `upstream` tree or test C sources. Ordinary library or
consumer builds do not run Python.

## Reproduction and target status

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
alr -n build
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr -n test
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd sh tools/tests/qualify_consumer.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
python3 tools/tests/qualify_abi_mutations.py
git diff --check origin/main HEAD
```

Each controlled mutation starts from a fresh disposable source copy; the
script requires the expected compile-time, link-time or runtime diagnostic
and a passing unmodified control. It neither invokes the generator nor
changes committed artifacts.

| Rejected by | Local controlled mutations |
| --- | --- |
| Compiler (4) | Existing 32-bit `Device_Type`; extra indirection on the platform size output; platform selector changed to `Device_Info`; device selector changed to `UInt` |
| Linker (3) | Renamed symbols for platform enumeration and both info queries |
| ABI probe (9) | Existing signed `Device_Type`, reordered platform enumeration, changed error constant and narrowed device handle; narrowed `size_t`, narrowed `cl_bool`, signed `cl_ulong`, and reordered parameters in each of the two info imports |

Before OPENCL-003, one target (Linux x86-64) was qualified for the two
enumeration commands. Locally, one target (Linux x86-64) is qualified for
all four discovery commands. There is no local native AArch64 environment.
The hosted `ubuntu-24.04-arm` job runs the same clean build, native
pinned-header ABI and mutation checks, PoCL information and empty-ICD tests,
and Ada-only consumer builds; until that job passes the exact delivery is
**UNQUALIFIED** on Linux AArch64. No additional target is claimed.

The PR delivery record tracks the final commit/tree, incorporated main,
hosted CI run and merge preview identities and independent review request.
This record does not embed its own commit/tree, which would change on edit.