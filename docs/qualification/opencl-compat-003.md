# OPENCL-COMPAT-003 — Managed runtime qualification

## Recommendation and scope

Target **OpenCL 1.2 or newer devices behind a Linux ICD loader with the 37
required exports**. Source-based workflows also require a usable online
compiler, compatible OpenCL C source and an executable for the selected device.
The initial profile is host queues, buffers, source programs, named kernels,
uniform 1–3D NDRange, events, and blocking/nonblocking host transfers. This is
not a claim that every conforming 1.2 or 3.x implementation has been tested,
that the simulator is conformant, or that the library implements every API.

| Profile | Disposition and scope |
| --- | --- |
| A — 1.0/1.1 discovery | Legacy text and extension names, with unknown patch and extension versions. 1.1 adds OpenCL C text; on 1.0 the binding does not issue that selector. Selector boundary tested deterministically. Actual 1.0/1.1 ICD and loader `NOT_EXECUTED` (not available here). Explicit `Custom` filters are 1.2. |
| B — 1.2 computation | Independent Oclgrind 21.10 simulator on native Linux x86-64. Successful managed baseline workflows verified; vendor defects and stress-test exceptions below. No 1.2 hardware result. |
| C — 2.x | AMD hardware results retained, with new narrow checks below. No 2.x symbol required for legacy workflows. Not an exhaustive 2.x device matrix. |
| D — 3.x baseline | PoCL native CPU on Linux. Retained x86-64/AArch64 gates; local rerun on x86-64 only. 3.0 structured selectors and basic managed computation are separate evidence. |
| E — Optional | A version is not enough to infer FP64, out-of-order execution, compiler availability, or other optional language features. FP64 uses a matching executable; out-of-order tests probe the actual queue capability. Modern host queues have no mandatory symbol or fallback and are tested explicitly on PoCL, not credited to 1.2. |
| F — Out of scope | Full 1.0/1.1 managed execution; images/samplers, SVM, pipes, device enqueue, subgroups, SPIR-V and binary ingestion, Windows/macOS, full OpenCL coverage and certification. |

## Merged baseline and specification inputs

[`origin/main` after PR #17](https://github.com/zackboll/opencl_ada/pull/17):
`9a2252378fe924575ee72a29d6d472a46f591751`, tree
`e905969e5a11509fb29d527c75f7d8b4d94d3ac0`. Its tree matches the reviewed
R1 head `55778346b2e8ae0f3be18665f961421c982a5f12`, including comparison,
patch provenance, capability-boundary and negative controls. Neither the
documentation cutover branch nor any release change is incorporated.

| Inventory | Merged baseline and this branch |
| --- | ---: |
| Generated commands / registry types / registry constants / synthesized declarations | 42 / 48 / 155 / 12 |
| Direct imports / generator tests / independent consumers | 37 / 89 / 13 |
| General discovery / capability / comparison and decode | 98 / 66 / 52 |
| Prior mutation/control cases | 343 |

No intervening count changes. All 15 local baseline mutation/compatibility
runners exited successfully, including the strict legacy-loader linkage and
74-call computation ledger with zero outstanding references and zero modern
resolver lookups. That fixture is not a 1.2 implementation.

The authority for identities, signatures and most selector revisions is the
[pinned manifest](../../upstream/khronos/manifest.json): OpenCL-Docs v3.1.2
(`219be24fc8947c68ee45b4d25b55a92b8f799f29`) and OpenCL-Headers v2026.05.29
(`6fe718c31a45fe25151362a72ef041c3a1047cbd`). Also consulted the pinned
[runtime layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
and [platform layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_platform_layer.asciidoc).
For historical introduction, the Khronos
[1.0](https://registry.khronos.org/OpenCL/specs/opencl-1.0.pdf),
[1.1](https://registry.khronos.org/OpenCL/specs/opencl-1.1.pdf) and
[1.2](https://registry.khronos.org/OpenCL/specs/opencl-1.2.pdf) PDFs had SHA-256
`d5fd914e3fa004de6926bb69e6120be9b058568170bcd2466c39d69e461882ea`,
`7754ec6404c204256660c7526db21c3f5f833f9860fef943f7e02338789eb301`, and
`560facfc9142ba9f10bca394d055ebb0925ae6c85db9c045fb5a42243d581722` respectively.
The historical 1.1 query table and change log, unlike current `cl.xml`, put
the preferred work-group multiple and private memory selectors at 1.1.

## Per-operation matrix and indirect dependencies

The [managed operation table](managed-compatibility.tsv) joins to the
[local evidence table](managed-evidence.tsv) by profile ID. The validator
expands rows to 158 overloads, explicit queue paths and implicit finalizers:

```sh
python3 tools/tests/validate_managed_compatibility.py --json
python3 tools/tests/qualify_compatibility_inventory.py -v
```

Operation keys are relative to `OpenCL`; `#n` identifies overloads in Ada
declaration order and `:name` identifies explicit `Creation_Path` values.
The `OpenCL.Versions` rename and generic result instances are not separate
implementations; implicit predefined Ada operations are out of this inventory.
A dash means no native dependency or no special requirement in that field.
`@` marks a guarded query, `$` expands audited shared call paths. The core
column is the minimum for the named path's result, not a library load floor.
An unavailable capability inventory is a checked, successful Ada observation,
but the **native inventory** is `NOT_SUPPORTED`. `PASS` is for the tested
path, not all arguments, all error codes, fault recovery, or driver conformance.
Native operation failures are `FAIL`, not `NOT_SUPPORTED`. A host-only or
untested branch can be `NOT_EXECUTED` even if tested by deterministic fixtures.

| Recorded local environment | PASS | FAIL | NOT_SUPPORTED | NOT_EXECUTED |
| --- | ---: | ---: | ---: | ---: |
| Oclgrind 21.10-3 x86-64 | 141 | 2 | 3 | 12 |
| PoCL 6.0-6 x86-64 | 146 | 0 | 0 | 12 |

| Operation family | Minimum and less obvious dependencies |
| --- | --- |
| Discovery | 1.0 base; 1.1 language text; the FP64 config selector is 1.2 core (earlier `cl_khr_fp64`). Work-item size arrays also validate the dimension count. Numeric runtime/versioned extension queries are core 3.0 or conditional on `cl_khr_extended_versioning` for the object queried. Core OpenCL C all-versions/features have no simulation from legacy text. |
| Context and queues | Native context/legacy host queue constructors are 1.0; `Associated_Devices` checks 1.1 `CL_CONTEXT_NUM_DEVICES`. Modern creation dynamically resolves the core 2.0 symbol from the already linked `libOpenCL.so.1`, not a KHR alternative or an arbitrary global symbol. |
| Blocking buffers | 1.0; validation queries `CL_MEM_SIZE`, `CL_MEM_CONTEXT`, and `CL_QUEUE_CONTEXT` before transfer. |
| Source and builds | 1.0; `Build` additionally reads `CL_PROGRAM_NUM_DEVICES` and `CL_PROGRAM_DEVICES`. The public diagnostics need the corresponding per-device status/options/log selectors. Binary type is not exposed as a public build query; both launches use it internally. |
| Kernels and arguments | Most paths are 1.0; preferred work-group multiple/private memory are 1.1; attributes are 1.2. Assignments validate `CL_KERNEL_NUM_ARGS`; buffer arguments compare the kernel and buffer contexts and retain/release memory independently. |
| NDRange | 1.2 on both paths because of `CL_PROGRAM_BINARY_TYPE`, despite 1.0 enqueue and build status. The paths check queue/kernel context, queue device, program, argument count, and geometry and local memory against device/kernel limits. Async additionally checks dependency contexts; sync calls `clFinish`. |
| Events and profiling | `CL_EVENT_CONTEXT` (1.1) is required for managed wait lists, including the single-event public waits. Marker/barrier with wait list are 1.2. Four profiling selectors are 1.0; require a completed profiled command. |
| Nonblocking transfers | 1.0 enqueue and retained queue; effective 1.1 with dependencies (`CL_EVENT_CONTEXT`). Poll uses event status, never authorizes host access. Wait or explicit queue synchronization precedes result access and reclamation. |

Validator fixtures: one positive inventory and 13 targeted negative cases
(missing/duplicate operations, command/selector identity, invalid core and
conditional version, extension identity, mock-based promotion, optional feature
promotion, and missing reasons). It validates source identities and registry
requirements, not driver conformance or automatic Ada body semantics; the
transitive paths and witness scope are reviewed manually. Native ABI evidence
remains the independent C/Ada ABI gates, not the declaration counts or the
managed operation table.

## Independent runtimes and isolation

The qualifying candidate is [Oclgrind v21.10](https://github.com/jrprice/Oclgrind/releases/tag/v21.10)
at `5c9a39f2f6a6c0d0ab3d09cc4da046d41e09c214`, BSD-3-Clause, Debian
`21.10-3` (upstream tar SHA-256 `b40ea81fcf64e9012d63c3128640fde9785ef4f304f9f876f53496595b8e62cc`;
Debian packaging tar `73647896551aade91a2d2f114098ce6a2195f272520b11adbc02b98dbb5b7c09`).
Its native host library implements and simulates OpenCL kernels; the advertised
CPU/GPU/accelerator/default mask does not describe physical devices. From a
clean checkout with Alire, C tools, OpenCL loader/dev package, `clinfo`,
`libedit2` and `libz3-4`:

```sh
sh tools/tests/qualify_opencl12.sh
```

The [runner](../../tools/tests/qualify_opencl12.sh) pins the x86-64 and
AArch64 ICD/core binaries and Debian LLVM/Clang 14.0.6-12 packages by exact
URLs and SHA-256, records host library/package identities, extracts to a new
temporary directory and selects only that vendor with `OCL_ICD_VENDORS`.
The host loader stays in place (local `ocl-icd-libopencl1` 2.3.3-1); the runner
does not use the Oclgrind preloading launcher or modify global ICD settings.
The package PCH references an absolute system include file. The runner
disables PCH with the upstream option and supplies the matching extracted
compiler header directory. This changes neither advertised strings nor the
ICD binary. The test suite and registry/header inputs are not consumers' build
dependencies. `clinfo` output, package checksums, ELF architecture and loader
details are printed by the gate. Host libraries and loader are supplied by
the host, not bundled; local `clinfo` 3.0.25.02.14-1, `libedit2` 3.1-20250104-1,
`libz3-4` 4.13.3-1, Alire 2.1.1, GNAT 16.1.0, GPRbuild 26.0.0.

| `clinfo` field | Native x86-64 Oclgrind 21.10 |
| --- | --- |
| Platform / device / OpenCL C | `OpenCL 1.2 (Oclgrind 21.10)` / same / `OpenCL C 1.2 (Oclgrind 21.10)` |
| Profile, compiler, device | `FULL_PROFILE`; compiler and linker available; one 64-bit little-endian simulated device |
| Limits | One compute unit; 3 dimensions, 1024 work-items per axis, group size 1024; 128 MiB global/maximum allocation and 32 KiB local |
| Queue and execution | In-order, out-of-order, 1000 ns profiling resolution; OpenCL and native kernels advertised, not a guarantee about native-gate behavior |
| Extensions | Platform `cl_khr_icd`; device `cl_khr_spir`, `cl_khr_3d_image_writes`, global/local int32 base and extended atomics, int64 base and extended atomics, `cl_khr_byte_addressable_store`, `cl_khr_fp64` |
| Modern inventory | No extended versioning advertised; legacy platform/device lists matched independent Raw queries (1 and 10 names), with no fabricated version. Core-only OpenCL C versions/features explicitly unavailable. |

Other candidates: stock Oclgrind 19.10 Debian `19.10-4` really advertises
1.2, but fails executable validation below; latest investigated upstream
26.03.1 (`6c56c5176fdd3f8ace00b91a3be394c50d22462f`) declares 3.0, not a
substitute for 1.2. The workstation's only globally configured ICD is AMD
`rocm-opencl-icd` `5.7.1-6+deb13u1` (`libamdocl64.so`); clinfo found OpenCL
2.1 AMD-APP (3590.0), two devices `gfx1100` and `gfx1036` advertising OpenCL
2.0 and OpenCL C 2.0, driver `3590.0 (HSA1.1,LC)`. No independent 1.2 hardware
ICD found. Earlier AMD evidence remains in
[COMPAT-001](opencl-compat-001.md) and [COMPAT-002](opencl-compat-002.md).
Newly run on the AMD GPU: structured capability example on both devices,
and 256 verified nonblocking graph results on `gfx1100`. The vector-add
and async execution consumers select CPUs and found none on this ICD;
these invocations do not qualify those consumers on AMD hardware.

## Computation and known failures

The simulator gate runs ten live Ada harnesses, one independent native C
probe, and all 13 consumers twice (checkout and Ada-only staged crate). It
compares discovery, lifetime and metadata against Raw or C as applicable.
Successful paths include all 256 vector values; eight integer scalar types,
binary32 and advertised FP64; replacement local storage with six and three
group sums; 24 two-dimensional and 60 three-dimensional work-items with
sentinels; 256 asynchronous results and four sentinels; 256 nonblocking graph
results; explicit and scoped release. Deliberate bad source yields `-11`,
build status `-2` and a log (122 bytes on the local run), with a one-byte
budget negative control. Nonblocking snapshots survive host modification,
premature reads expose no data, and a rejected dependency reports wait `-14`
separately from command `-1001`. Explicit queue synchronization checks that
an independent native retain keeps the queue alive after the original owner
closes and that all recovered bytes match. Positive profiling observations
match C queries; the simulator is not timing or performance evidence.

| Exception | Status | Evidence and disposition |
| --- | --- | --- |
| Oclgrind 19.10, managed launch | `FAIL` | On code from merged main, vector addition stops at `DEVICE_EXECUTABLE`. The independent C oracle reports `CL_BUILD_SUCCESS` but binary type `1` (`COMPILED_OBJECT`) rather than `4` (`EXECUTABLE`). The 1.2 build-info table requires executable after successful source `clBuildProgram`. 21.10 returns `4`; no Ada change. |
| Unbuilt `clCreateKernel`, Oclgrind 21.10 | `FAIL` | Native C and Ada see `-46` instead of specified `-45`; Ada preserves the native error and has no owner. The valid built-program path passes separately. Attached-kernel rebuild on this simulator is `NOT_EXECUTED` in the targeted kernel check; PoCL's negative check remains mandatory. |
| Attributed kernel metadata, Oclgrind 21.10 | `FAIL` | The full managed metadata check initially reported `INCONSISTENT_RESPONSE` for a nonempty attribute; the native C-only probe also reports wrong bytes. Upstream `clGetKernelInfo` takes `.c_str()` from a temporary `std::string` returned by `getAttributes()` before copying. Empty metadata and compile-time dimensions qualify separately. No Ada string-validation workaround. |
| Disabled-queue profiling, Oclgrind 21.10 | `FAIL` | C and Ada see native success instead of `CL_PROFILING_INFO_NOT_AVAILABLE` (`-7`) as required by the profiling contract; the upstream implementation checks only whether the event has a queue. Enabled-queue observations pass. |
| PoCL native-command-gated async and transfer stress on Oclgrind 21.10 | `FAIL` | Both full harnesses reached the native-gate section and hit the 35-second external watchdog (exit 124); the source implements `clFlush` by calling `clFinish`, unlike the separate submission/completion contract. Basic failed dependency cases and ordinary independent async/transfer graphs pass; the stress paths are not promoted. Full PoCL gates are unchanged. |
| Native Linux AArch64 (new runs) | `NOT_EXECUTED` locally | No local AArch64 host; native CI runs both PoCL and the pinned simulator. Do not count a job as passing until it completes. Prior AArch64 PoCL and ABI evidence is retained in the earlier qualification records. |

PoCL x86-64 local reruns used 6.0-6 (`OpenCL 3.0 PoCL 6.0+debian`, LLVM
18.1.8) on the Ryzen 9 7945HX CPU. The independent capability witness
matched 24 device extensions, 4 OpenCL C versions and 21 features on that
configuration. Full tests also cover modern queue resolution, event lifetimes,
failed dependencies, explicit sync and the empty ICD path. The existing
native PoCL and Pages CI jobs remain enabled. None of the disclosed simulator
failures required a change to production Ada, the Raw surface, the manifest,
the enhancer integration, or the deployment workflow.

## Initial release readiness checklist

- [x] Apache-2.0 license; Khronos registry/header attribution and pinned inputs.
- [x] Alire manifest still at `0.1.0-dev`; normal builds, staged Ada-only
  source distribution, and local path pins exercised. Installation requires
  an OpenCL loader development package and an appropriate ICD to run.
- [x] Ada 2022 GNAT toolchain and Linux x86-64 build/ABI/runtime scope identified;
  retain the independent native AArch64 qualification gate.
- [x] All 13 independent consumers tested; no extra qualification dependency for
  consumers and no new public example.
- [x] Documented loader/device separation, supported profile, the simulator
  versus hardware distinction, compiler/optional capability limits, and failures.
- [x] Existing native GNATdoc and Pages pipeline preserved.
- [ ] Review integrated hosted gates, including the native AArch64 results.
- [ ] Keep OPENCL-DOC-002 separate. Its enhanced documentation prerequisites
  remain outstanding (released enhancer fails on nested Results packages,
  [enhancer issue #56](https://github.com/zackboll/ada-gnatdoc-enhancer/issues/56));
  native documentation is not evidence of a qualified enhanced cutover.
- [ ] Manual technical review and release decision; no tag, version bump,
  deployment, publication or Alire index action here.

## R1 — Bind compatibility claims to audited operations

This section supersedes the original matrix totals and the pending hosted-run
entries above; the original observations and exceptions are retained. Review
was on PR #18 HEAD `3d87c5395850afe4ba4ff4dcb3d20677eddff61f`, tree
`7bc69a36b0cfbe32be34c1cf6693a65676de18a3`, against `main`
`9a2252378fe924575ee72a29d6d472a46f591751`, tree
`e905969e5a11509fb29d527c75f7d8b4d94d3ac0`. The retained hosted jobs checked
out merge preview `e2ccdbf862ed09d5affb5cf0043f1e51ff6da912`, with the same
tree as the reviewed HEAD. The 1.2 baseline workflows and production behavior
were accepted; this correction is to the inventory and its evidence only.

### Reproductions and mechanical contracts

Each independent manual review finding was reproduced in an exact `git archive`
of the reviewed HEAD. The same edits, against R1, now fail at the following
diagnostics (the fixtures also assert the affected operation identity):

| Finding | Reviewed validator | R1 validator |
| --- | --- | --- |
| A — change `Events.Transfers.Finalize` from `transfer-detail` to `transfer` | Accepted; local `NOT_EXECUTED` became `PASS` | `operation-specific evidence mismatch` for `Events.Transfers.Finalize` |
| B — remove `profiling-enabled` and replace `profiling` with `event` | Accepted; simulator `FAIL` became `PASS` | `audited native dependency mismatch` for `Events.Profiling/requirements` |
| C — replace `$dispatch` with just `clEnqueueNDRangeKernel` and lower `Execution.Run` to 1.0 | Accepted; 1.2 became 1.0 and executable/geometry queries disappeared from the output | `audited native dependency mismatch` for `Execution.Run/commands` |

The [operation-to-witness catalog](managed-witnesses.tsv) is independently
maintained from the claims, with exact expanded identities and a description
of what the assertion observes. It binds each operation to an audit profile,
not to any successful run bearing the same name. The
[observation table](managed-observations.tsv) explicitly joins each profile
to the environment and retained log/job identity, status, and a log marker
or an explanation of why a live witness is absent. The validator checks the
local evidence claims against those observations and emits each operation's
scope, runtime-specific observation, reason/limitation, source commit, tree,
and log in `--json`. Grouped rows are just shorthand for explicit identities.
For example, `Events.Borrowing.Borrow` is witnessed by the native timestamp
comparison, and `View` by a real native user-event dependency. Neither is
assumed from successful event submission alone.

The independent [native dependency contract](managed-native-contract.tsv)
spells out commands, selectors, guards, prerequisites and minimum revision
without `$` aliases. The validator compares sets *after* expanding claim
aliases, in addition to checking declaration identities and registry versions.
Both NDRange paths retain `CL_PROGRAM_BINARY_TYPE`; async also retains event
context and dependency-list requirements. List-taking event operations and
transfers now state their same-context and dependency-budget prerequisites
explicitly. In contrast, `Events.Transfers.Wait` waits on its own tracked
native event, not a caller-supplied list; it does not query `CL_EVENT_CONTEXT`.
Range/context query chains for buffers and transfer submission remain
mandatory, as does the resolved-core prerequisite for modern queue creation.

These checks detect claim/contract drift, missing identities, inconsistent
local observations and mismatched environment/job references. They do not
infer an Ada call graph, run the old logs, decide if a marker is sufficient,
or prove that a dependency contract is correct. A reviewer must inspect the
source paths and witness scope and explicitly update the affected contract,
claims and observations when justified. Matching edits to reviewed contracts
are possible; no whole-file checksum substitutes for that review.

The original positive and all 13 negative fixtures remain. R1 adds two
positives (regrouping without a semantic change, and a jointly amended
isolated dependency fixture) and 18 negatives: the three reproductions,
unqualified reassignment and failure concealment (`operation-specific
evidence mismatch`); command removal/substitution, selector substitution
with a lower revision, alias erasure, lost loader and extension prerequisites,
and lost async/transfer-range dependencies (`audited native dependency
mismatch`); unrelated live evidence (`unrelated live observation`); the
wrong architecture's job ID (`observation provenance mismatch`); altered
failure status (`runtime evidence claim differs from audited observation`);
and a missing operation identity (`operation-specific evidence identity
inventory differs`). The suite is now **3 positive and 31 negative fixtures**,
separate from the **89 generator tests** and **343 prior mutation/control cases**.

### Witness audit and retained hosted results

Four former local `PASS` operations are now `NOT_EXECUTED`: `Buffers.Is_Open`
and `Events.Is_Open` have no direct live predicate checks;
`Command_Queues.Is_Open` has an assertion only in the unsupported
out-of-order branch, not reached by these gates; and `Kernels.Has_Pending_Cleanup`
needs a direct cleanup-state observation, not just successful dispatch. No
other local status was promoted or downgraded. Among the corrected witnesses:

- Structured discovery uses `discovery_capability_live` as invoked by
  `discovery_live`. Device borrowing and `View` use the exact raw IDs and
  order from context inspection. Platform borrowing is exercised indirectly
  by the verified context property. The FP64 query is checked by the
  synchronous execution harness, which verifies results from a matching
  executable, not merely an extension string.
- Queue scope exit is exercised by live buffer cycles, and event scope exit
  by the managed events consumer. These scope witnesses are not leak ledgers.
  Kernel argument scope cleanup has a separate retained-reference observation.
  An armed `Events.Transfers.Finalize` remains `NOT_EXECUTED`: the live
  transfer cases close their armed owners explicitly; mock cleanup tests are
  not independent ICD evidence.
- Built kernel creation and successful/failed source build diagnostics are
  qualified within their own tested paths. The simulator's unbuilt-kernel
  `-46` instead of `-45` remains a separately recorded failure (confirmed by
  both hosted simulator probes). The attributed Ada query is skipped by the
  final simulator harness, but the exact attributed native case fails in the
  C probe on each architecture. Empty attributes succeed.
- The event harness checks four enabled profiling stages and the disabled
  queue case. Both simulator jobs reproduced the disabled-queue failure;
  positive timestamps do not override it. Both hosted PoCL jobs ran the
  native-command-gated async and transfer graphs, including the out-of-order
  branches. The hosted simulator jobs ran baseline event/basic transfer
  harnesses and successful ordinary graph examples; they **did not execute**
  the specialized simulator stress paths. Their previously observed local
  watchdog failures remain recorded, not reclassified as unsupported.

The retained [native CI run 50669703919](https://github.com/zackboll/opencl_ada/actions/runs/50669703919)
passed on both architectures. The [Pages qualification run 50669703937](https://github.com/zackboll/opencl_ada/actions/runs/50669703937/job/156350738573)
also passed against the reviewed merge preview (deployment skipped). The
native jobs recorded Alire 2.1.1, GNAT/GCC 16.1.0, GPRbuild 26.0.0 and
Ubuntu loader `2.3.2-1build1`. Both simulator jobs verified the pinned Debian
`21.10-3` runtime and LLVM/Clang `14.0.6-12`, native ELF architecture,
one `Oclgrind Simulator` device, OpenCL 1.2 platform/device, OpenCL C 1.2,
driver `Oclgrind 21.10`, and compiler availability. Both PoCL jobs recorded
package `5.0-2.1build3`, platform `OpenCL 3.0 PoCL 5.0+debian` with LLVM
16.0.6, driver `5.0+debian`, OpenCL C 1.2.0 (`CORE_QUERY`), and independently
matched 19 device extensions, four OpenCL C versions and 20 features.

| Runner/job | PoCL CPU device advertisement | Simulator observation |
| --- | --- | --- |
| [Ubuntu 24.04 x86-64 / 156350738564](https://github.com/zackboll/opencl_ada/actions/runs/50669703919/job/156350738564) | `cpu-skylake-avx512-INTEL(R) XEON(R) PLATINUM 8573C`; `OpenCL 3.0 PoCL HSTR: cpu-x86_64-pc-linux-gnu-skylake-avx512` | x86-64 ELF; 10 live harnesses, C probe and all 13 checkout/staged consumers |
| [Ubuntu 24.04 AArch64 / 156350738507](https://github.com/zackboll/opencl_ada/actions/runs/50669703919/job/156350738507) | `cpu--0xd49`; `OpenCL 3.0 PoCL HSTR: cpu-aarch64-unknown-linux-gnu-(null)` | AArch64 ELF; 10 live harnesses, C probe and all 13 checkout/staged consumers |

Each retained job's actual witness output was inspected in its PoCL or
isolated simulator section before recording the matching operation claims.
Equal totals across architectures do not substitute for a witness on each.
PoCL checkout/staged consumers also executed in both jobs; no local AArch64
run or OpenCL 1.2 hardware run is claimed.

| Environment (158 operations/paths each) | PASS | FAIL | NOT_SUPPORTED | NOT_EXECUTED |
| --- | ---: | ---: | ---: | ---: |
| Local Oclgrind 21.10-3 x86-64 | 137 | 2 | 3 | 16 |
| Local PoCL 6.0-6 x86-64 | 142 | 0 | 0 | 16 |
| Hosted Oclgrind 21.10-3 x86-64 | 137 | 2 | 3 | 16 |
| Hosted Oclgrind 21.10-3 AArch64 | 137 | 2 | 3 | 16 |
| Hosted PoCL 5.0-2.1build3 x86-64 | 142 | 0 | 0 | 16 |
| Hosted PoCL 5.0-2.1build3 AArch64 | 142 | 0 | 0 | 16 |

R1 reruns the inventory, its focused fixtures, generator/pin/integrity checks
and documentation gates. It retains prior runtime and mutation campaigns
with unchanged production Ada, native fixtures, compiler configuration,
runtime pins, consumer sources, and CI scripts. Counts remain 42 generated
commands, 48 registry types, 155 registry constants, 12 synthesized
declarations, 37 direct imports, and 13 independent consumers.

**Initial release recommendation:** OpenCL **1.2 or newer devices** behind
a compatible Linux loader exporting all 37 direct imports, with an online
compiler for source programs. Optional features require their own capability
checks. Simulator coverage is not conformance or hardware evidence; AMD 2.x
scope and all recorded limitations above still apply. Independent review of
R1, its hosted checks, and the separate **OPENCL-DOC-002** prerequisite
remain before the initial release decision.