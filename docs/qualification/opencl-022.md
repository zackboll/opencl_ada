# OPENCL-022: managed program binary import and export

## Scope

Core OpenCL 1.0 `clCreateProgramWithBinary`, the program binary queries of
`clGetProgramInfo`, the OpenCL 1.2 `CL_PROGRAM_BINARY_TYPE` values, and the
child package `OpenCL.Programs.Binaries`. Contracts are in
[architecture](../architecture.md#managed-program-binaries). Program caches,
portable serialization, managed multi-device import, separate compilation and
linking, IL programs and asynchronous builds are not included.

## Declarations

Signatures were checked against the pinned `cl.xml` and `cl.h` (lowering and
the independent C oracle) and behavior against the Khronos OpenCL 1.2 reference
pages for `clCreateProgramWithBinary` and `clGetProgramInfo`. The pinned
inputs are unchanged and all earlier `Raw` declarations are preserved.

| Inventory (generated / registered) | Before | After |
| --- | --- | --- |
| OpenCL 1.0 commands | 55 / 66 | 56 / 66 |
| Cumulative 1.0-1.2 commands | 66 / 89 | 67 / 89 |
| OpenCL 1.0 constants | 195 / 314 | 197 / 314 |
| Cumulative 1.0-1.2 constants | 232 / 422 | 237 / 422 |
| Cumulative 1.0-1.2 types | 53 / 65 | 53 / 65 |
| All commands | 67 / 252 | 68 / 252 |
| All constants | 252 / 1334 | 257 / 1334 |
| All types | 60 / 249 | 60 / 249 |
| Synthesized helpers | 13 | 14 |
| Managed operations in the compatibility inventory | 219 | 224 |

These count declarations and managed operations. Neither is runtime
conformance or complete managed coverage.

## Test design

| Layer | Oracle |
| --- | --- |
| `tests/program_binaries/abi` | C fixture compiled from the pinned headers: prototypes, strides, constants, full-width counts, signed statuses |
| `tests/program_binaries/mock` | Strict native model with call and reference ledgers; expected bytes are held by the Ada scenarios |
| `tests/program_binaries/live` | PoCL or Oclgrind; exported bytes compared with an independent native retrieval; results computed on the host |
| `examples/program_binaries` | Managed round trip; all 256 results compared with a CPU calculation |
| `tools/tests/qualify_program_binary_mutations.py` | Each edit of a disposable copy must produce its own named diagnostic |

Mock sizes near `Natural'Last`, 2**32, 2**63 and `size_t'Last` have no storage
behind them, so a narrowing or missing limit cannot pass by copying data.

## Runtime observations

These are observations of particular builds, not guarantees. Raw C probes and
the live harness produced them on Linux x86-64.

| Behavior | PoCL 5.0 / 6.0 | Oclgrind 21.10 | AMD 3590.0 (gfx1100) |
| --- | --- | --- | --- |
| Binary sizes before any build | `CL_INVALID_PROGRAM` | zero | zero |
| Type of an imported, unbuilt program | executable | executable | executable |
| Re-export of an imported program equals the input | yes | **no** | yes |
| Devices listed after building one of two | both, one zero size | one device only was available | only the built one |
| Null destination for an available binary | **segmentation fault** | not observed | skipped |
| Garbage binary | null handle, `-42` | null handle, `-42` | **live handle** with `-42` |

The PoCL crash is why `Export_Binary` supplies a destination for every nonzero
size. The AMD handle holds a reference count of one and a context reference
until released, which is why `Create_From_Binary` releases unpublished handles.

## Known limitations

- Binaries are not portable. No cross-device, cross-driver, cross-version or
  cross-architecture reuse was tested or is claimed.
- Native retrieval has no per-binary capacity. A runtime that writes more than
  it reported cannot be contained.
- A runtime that serializes differently on two consecutive retrievals cannot be
  exported.
- Managed import takes one device per call.
- Multi-device binaries were exercised with two PoCL CPU devices (one build of
  one device, then both) and by the mocks. AMD multi-device export through the
  managed API was not run.
- The GPU runs are optional local observations, not a CI requirement.
- AArch64 results come only from hosted CI.
