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

## Local qualification results

One campaign, from a clean clone of the candidate `304e470` (tree `5943e94`),
2026-12-24 00:53:36 to 01:16:30 local time, on Linux 6.12.122 x86-64. Compiler
jobs were capped at four.

Toolchain: GNAT 16.1.0, GPRbuild 26.0.0, alr 2.1.1, GNATdoc 26.0.0, Python
3.13.5 and cc 14.2.0 (13.3.0 in the Ubuntu container). PoCL 5.0-2.1build3 ran with ocl-icd 2.3.2-1build1 in an Ubuntu 24.04
container, PoCL 6.0-6 with ocl-icd 2.3.3-1 in a Debian 13 container, and the
pinned Oclgrind 21.10-3 on the host.

**All 24 steps passed.**

- Input verification, generation check, earlier Raw baselines, 11 loader checks,
  `actionlint` and the whitespace and clean-tree checks.
- 129 generator and workflow tests and 15 compatibility inventory tests, also on
  Python 3.10.
- The full build and test run on both PoCL versions; 20 consecutive runs of each
  of 16 mocks and the asynchronous execution mock.
- 20 independent consumers, on both PoCL versions and the pinned gate.
- The pinned OpenCL 1.2 Oclgrind gate. It prints five `FAIL:` observations about
  simulator behavior from checks this task does not change; they do not fail it.
- GNATdoc with 487 warnings, none from the new package; the no-platform check.

Separately, on builds of the same candidate: the ABI, mock and live tests with
the whole build recompiled with `-gnata -gnatVa`, the two-device test, and 20
consecutive PoCL 6.0 live runs passed. The live test and the consumer also
passed on the AMD GPU above.

| Live program binary round trip | Binary bytes | Zero bytes |
| --- | ---: | ---: |
| PoCL 5.0 | 49113 | 14919 |
| PoCL 6.0 | 48705 | 14488 |
| Oclgrind 21.10 | 3176 | 420 |
| AMD 3590.0 (optional) | 3952 | 1821 |

Each imported, built and executed four programs and rejected four inputs, after
which the context reference count was back at its baseline. The mock runs 92
scenarios, checks release counts for each creation attempt and fails on any
remaining context, program or kernel reference.

**Mutation and control totals**, counted from the completed runners' output.

| Runner | Cases | Runner | Cases |
| --- | ---: | --- | ---: |
| ABI | 19 | Asynchronous | 26 |
| Discovery | 16 | Transfer | 38 |
| Capability R1 | 18 | Resolver | 9 |
| Context | 19 | Buffer operation | 48 |
| Queue | 20 | Buffer mapping | 46 |
| Buffer | 25 | Image | 36 |
| Program | 34 | Image operation | 53 |
| Kernel | 30 | Sampler | 50 |
| Argument | 31 | User event | 48 |
| Execution | 34 | **Program binary** | **59** |
| Event | 24 | **Total** | **683** |

The 59 program binary cases are 57 mutants and two unmodified controls.

The two site builds, their comparison, the site qualification with negative
controls and the browser checks passed on the candidate. They are rerun on the
commit that adds this record and reported on the pull request, as are hosted CI
results.

## Compatibility

The five new operations are `NOT_EXECUTED` in the six retained COMPAT-003
environments; no historical entry was promoted.

## Changes to existing qualification fixtures

- The legacy loader fixture and baseline inventory list 57 imports.
- The sampler, image operation and user event mocks also wrap, and forbid,
  `clCreateProgramWithBinary`; the program loader check lists it.
- The inventory fixture expects 224 operations.
- `verify_raw_baseline.py` also protects the OPENCL-020-R1 baseline.
- The pinned OpenCL 1.2 gate also runs the live harness.
- Mutation shard 1 also runs the program binary suite.
- The site's example count is now twenty.

## OPENCL-022-R1: binary metadata consistency

### Defects corrected

The device list and the binary sizes are separate native queries. In the
candidate above:

- `Binary_Sizes` and `Binary_Size` paired the sizes with a list read earlier and
  never read it again, so a reorder or count change could attach a size to the
  wrong device, or report the failed size query of a stale count.
- `Export_Binary` reported `Binary_Unavailable` from a single unconfirmed read.
- `Export_Binary` made its second retrieval without reading the metadata again,
  into buffers sized and ordered before the first one.

### Correction

- Every size query is followed by a second read of the device list. Sizes are
  published only if both lists match; otherwise the query is retried within the
  attempt limit and reported as `Retry_Exhausted`. `Binary_Size` selects by
  identity from that confirmed list.
- Export requires two agreeing reads before it reports `Binary_Unavailable` or
  allocates, and reads again between the two retrievals and after the second.

Signatures, result types, limits, ownership and `Raw` are unchanged.
[Architecture](../architecture.md#managed-program-binaries) has the contract.

### New deterministic checks

The mock now moves metadata at a chosen size query or retrieval: order, device
count, size, a transient zero size and a withdrawn binary. It rejects a
retrieval whose devices or sizes differ from what the caller last read, and one
made with buffers from an abandoned attempt. It has 114 scenarios (92 before).

Eight mutation controls were added, each with its own diagnostic: an
unconfirmed size list, a stale count reported as a failure, a size matched by
an earlier position, an extra size attempt, a dropped recheck status,
unconfirmed unavailability, no recheck between retrievals, and a recheck that
ignores device order.

Existing checks changed with the new query sequence:

- "Changed sizes ignored" is now caught as a retrieval from an abandoned
  attempt.
- The never settling size scenario grows on every query.
- The retried size change runs at three points of an attempt, with two, three
  and four retrievals in total, where it ran once with four.
- A single export attempt that sees a size change stops after one retrieval
  instead of two.
- Two mutation anchors follow the new source text.

### R1 local qualification results

Affected gates, run from clean clones of `5118665` (tree `d7ed260`) with the
same toolchains and runtimes as above. All 11 steps passed:

- ABI, mock, PoCL live and two-device tests on PoCL 5.0 and 6.0; 20 consecutive
  PoCL 6.0 live runs.
- 20 consecutive mock runs with the whole build recompiled with
  `-gnata -gnatVa`.
- 20 independent consumers on PoCL 5.0; the pinned Oclgrind gate, which prints
  the same number of `FAIL:` observations (five) as before.
- GNATdoc with 487 warnings, none from the package; compatibility and CI
  inventories; whitespace and clean-tree checks.
- The optional AMD live test and consumer.

The program binary mutation suite, run on the same tree, passed 67 cases: 65
mutants and two unmodified controls.

Not rerun: the other mutation and control suites (624 cases), generator tests,
loader checks, Raw baselines, generation check and `actionlint`. R1 changes only
the child package, its mock and mutation suite, and documentation. No other
library unit depends on the child package, and no generator input, `Raw`
declaration, inventory or workflow changed. Hosted CI reruns all of them.

Site gates on the final commit and hosted CI results are reported on the pull
request.

## Known limitations

- A change of metadata that is undone between two reads cannot be detected, and
  a change after the last read cannot be either. Synchronize the owner.
- A retrieval call that fails or is malformed is not retried, even if a
  concurrent change caused it.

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
