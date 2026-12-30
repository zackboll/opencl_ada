# OPENCL-024: separate program compilation and linking

## Baseline and scope

Fetched `origin/main` at `b315db9dea9e9ffbb6bee89af503f8dcf3c974a4`,
tree `cfcc58adad5c38f8176edf7a74c0124e4d67eca8` (OPENCL-022-R1).
PRs #28 and #29 were still open, and `main` unchanged, at isolation, before the
campaign and before delivery (2026-12-29); neither branch was incorporated. Counts come from the baseline and
candidate inventories, not from summing historical milestones.

| Inventory | Baseline | Candidate |
| --- | ---: | ---: |
| Raw commands | 68/252 | 70/252 |
| Core 1.2 alone | 5/15 | 7/15 |
| Cumulative through 1.2 | 67/89 | 69/89 |
| Constants, cumulative through 1.2 | 237/422 | 243/422 |
| Constants, total | 257/1334 | 263/1334 |
| Registry types, total | 60/249 | 60/249 |
| Synthesized declarations | 14 | 14 |
| Mandatory imports | 57 | 59 |
| Managed compatibility operations | 224 | 227 |
| Independent consumers | 20 | 21 |

`Compile`, `Link` and `Linker_Available` are `NOT_EXECUTED` in all six
historical COMPAT-003 environments. These counts do not establish support.
The new commands are core 1.2. No new loader resolution policy, pin, license
or minimum-version change is required.

## Contract audit

Compared the pinned XML and `CL/cl.h` with the OpenCL-Docs runtime layer at
`219be24fc8947c68ee45b4d25b55a92b8f799f29` (compile and link, including
lines 9677–9691, 9772–9780, 9843–9856, 9889–9944 and linker options) and
Khronos 1.2 reference pages. See the [ABI audit](../abi.md#separate-compilation-opencl-024)
and [managed contract](../architecture.md#managed-separate-compilation).

The source and headers must be source-created and share the native context.
Native duplicate includes shadow later entries; this API rejects ambiguity.
Exact selection is checked against program devices for compile and context
devices for link. A given device may lack inputs **in every program**;
that is not the inconsistent partial-coverage case. The selection isn't
silently narrowed. Executables are not link inputs. The linker is queried
independently from compiler and runtime version. No ancestry admission was
added to `Build` or to the new operations.

Synchronous link completion is determined by the written status, not by
whether work could begin. No failure publishes a program. Null/error gives
no managed log. An ambiguous non-null result is abandoned without assuming
ownership, not released speculatively. A successful new handle is published
without another allocation. Failed explicit release preserves the reference
for retry; finalization is best effort, not recovery. Resolve user events
before releasing resources, including by leaving scope.

## Development checks (not campaign or hosted evidence)

* Resolved Ada aggregate, array-bound and pointer accessibility errors during
  the first builds. Limited access discriminants permit safe local `'Access`.
  The Raw baseline verifier initially rejected new uses of two old helpers;
  it now accounts for exactly those additive use lists, not signature changes.
  Generated parameter comments removed 20 new GNATdoc warnings (487 remain).
* The pinned-header ABI oracle, deterministic mock, availability selector
  check and GNATdoc gate passed focused runs. The mock sweeps heap allocation
  failures and tests overlapping calls with native entry and exit barriers,
  per-caller storage comparisons, call counts and independent release ledgers.
  The new runner defines four ABI mutants, 26 behavior mutants and two
  unmodified controls. Every mutant must build, terminate normally with an
  expected error exit and print its named runtime rejection.
* On Linux x86-64, native PoCL 6.0+debian (LLVM 18.1.8) and Ubuntu 24.04
  PoCL 5.0-2.1build3 (LLVM 16.0.6) reported compiler and linker support. Both
  executed direct and library-linked programs after input closure, checked
  256 bytes each and reported `-15` with a bounded log and `-17` with no
  published program. The queried sequence was object, object, executable,
  library, executable; the executable remained queryable after context close.
* Oclgrind 21.10 rejected an angle-bracket embedded include, suggesting
  quotes. With quoted includes the same computations and types passed. It
  reports `CL_BUILD_PROGRAM_FAILURE` (-11) rather than -15, and succeeds on
  the unresolved external. The simulator branch asserts these observations
  and closes that program **without executing it**. This is not evidence of
  conforming negative paths. No hardware OpenCL 1.2 or AArch64 claim.
* An early reversed-input mutation used the caller's index range for its
  native array. Its index check exception was **not** credited. The correction
  reverses identities into a one-based native array to reach the order oracle.
* Local Podman lacks the delegated cpuset controller. The Ubuntu runner uses
  task affinity plus CPU quota and a memory limit, rather than `--cpuset-cpus`.

## Local qualification results

The campaign ran 2026-12-26 01:11:16 to 01:42:40 local time from two clean
clones of `9447a3274b9882ef3ab1c4905b193797a98288ee`, tree
`ee093acde196c28c92a3f8d16cc6c5f7491c79bf`, on Linux 6.12.122 x86-64 with GNAT
16.1.0, GPRbuild 26.0.1 and alr 2.1.1. The service was limited to 4 CPUs and
6 GiB, and each Ubuntu container, which has its own cgroup, to 4 CPUs and
10 GiB.

**The campaign failed: exit 1, with 4 of 30 steps failing.** Both site builds
stopped with `uncategorized API packages: {'OpenCL.Programs.Compilation'}`; the
site qualification and browser steps then had no complete site to check. The
new package had not been added to the site's API groups. The reproducibility
step exited 0 but compared two partial trees, so it is not counted as a pass.

The other 25 steps passed:

- Pinned inputs, generation check, Raw baselines, loader exports, `actionlint`.
- 131 generator and workflow tests and 15 compatibility tests, also on Python
  3.10.
- Build and full test action on PoCL 6.0 (ocl-icd 2.3.3-1) and on Ubuntu 24.04
  PoCL 5.0-2.1build3 (ocl-icd 2.3.2-1build1). Both audits found exactly 59
  direct imports, all core 1.2 or earlier.
- 20 consecutive runs of the new deterministic suite.
- 21 consumers, each from the checkout and from the staged Ada-only
  distribution, on both PoCL versions and in the Oclgrind gate.
- The Oclgrind 21.10 gate, which prints five `FAIL:` observations about
  simulator behavior from checks this task does not change, plus the deviations
  above.
- GNATdoc with 487 warnings, none from the new package; the no-platform check;
  whitespace and clean-tree checks.
- All four mutation shards and the sampler controls.

| Runner | Cases | Runner | Cases |
| --- | ---: | --- | ---: |
| ABI | 19 | Asynchronous | 26 |
| Discovery | 16 | Transfer | 38 |
| Capability R1 | 18 | Resolver (test action) | 9 |
| Context | 19 | Buffer operation | 48 |
| Queue | 20 | Buffer mapping | 46 |
| Buffer | 25 | Image | 36 |
| Program | 34 | Image operation | 53 |
| Kernel | 30 | Sampler | 50 |
| Argument | 31 | User event | 48 |
| Execution | 34 | Program binary | 67 |
| Event | 24 | **Separate compilation** | **32** |
| | | **Total** | **723** |

The 32 new cases are 30 mutants and two unmodified controls.

### Site correction

`fe00cd2ac141e48c97df900c5949b7467f09a537`, tree
`61765002219ff0e2330abc73c3b0ae709d1beb2b`, adds the package to its API group
and adds three of its contract phrases to the site qualification. On a clean
clone of it, two builds were identical (35 files), and the site qualification
with negative controls (27 API pages, 21 examples) and the browser checks passed.

### New and retained evidence

Only the site gates were rerun after the correction. The 25 passing steps are
**retained** from `9447a32`: the correction changes only `tools/site/build.py`
and `tools/site/qualify.py`, which only the whitespace and clean-tree steps
cover; both are repeated on the final commit. The commit that
adds these results changes documentation only; the site and whitespace gates
are rerun on it and reported on the pull request, as are hosted CI results.

## Known limitations

- AArch64 results come only from hosted CI. No OpenCL 1.2 hardware was tested.
- Oclgrind does not qualify the specified compile failure status, unresolved
  symbol failure or angle-bracket embedded includes.
- Live tests select one device. Multi-device selection, partial coverage and
  sub-device rejection are covered only by the deterministic fixture.
- The native count width control changes the values passed by the test driver,
  not the binding's count type. It shows that the oracle checks full-width
  values, not that a narrowed declaration would be caught.
- The shared storage control covers option storage only. The fixture also
  compares device, program and include-name storage, without a mutant for each.
- A refused release is tested through `Close`, not during finalization.
- Binary types and device lists are read before the link. A concurrent change
  between those reads and the link is not detected; synchronize the owners.
- A reference that a runtime returns with an error status is abandoned.

## OPENCL-024-R1: failed-link ownership and count declarations

Independent review of `edb9a3d9d5c41da5070c763ee4b50af0e64904a2`, tree
`1f802d484c9d1f53d19413ec5a89e95f8a17227d`, found two defects. The sections above
describe that reviewed state; this one supersedes their statements about non-null
failed links, the count width control, shared storage and refused finalization.

### Finding 1: a failed link can return a program

The reviewed `Link` called every non-null program with an error contradictory
and abandoned it. The pinned runtime layer (lines 9889-9944) says otherwise:

- If the link can begin, `clLinkProgram` returns a valid non-zero program.
- With null notification, `errcode_ret` is then `CL_SUCCESS`, or
  `CL_LINK_PROGRAM_FAILURE` if linking failed.
- Otherwise it returns null with an appropriate error.

So -17 with a new program transfers a reference. Any other error with a program
is outside the contract. Null with -17 is what PoCL returns and is accepted as an
ordinary failure without diagnostics.

**Reproduction.** One driver and one fixture, which acquires a real program for
this reply, ran against both production versions. The driver uses only the API
of the reviewed commit.

| Named assertion | Reviewed `edb9a3d` | Corrected |
| --- | --- | --- |
| `failed link classification` | **rejected**: `Inconsistent_Response`, -17 | ok: `Runtime_Failure`, -17 |
| `failed link reference owned` | **rejected** | ok |
| `failed link reference reclaimed` | **rejected**: still attached after scope exit | ok |

**Correction.** `Link` keeps its profile. On -17 with a new program, `Result` is
the original failure and the destination owns the reference. One function is
added, `Programs.Is_Failed_Link`. The alternatives were an internal release,
which loses the link log and needs somewhere to keep a refused release, and a
separate diagnostic owner type, which would duplicate `Program`. The cost is that
`Is_Open` no longer implies that a link succeeded, which the API comments, README
and [architecture](../architecture.md#managed-separate-compilation) now say. The
architecture page lists every status and handle combination.

- `Build_Status` and bounded `Build_Log` work on the owner. `Kernels.Create`
  and use as a link input, compile target or header are rejected locally.
- `Close` reports its own status. A refused one keeps the reference and the
  failed state for a retry. Finalization attempts one release; a refusal there
  abandons the reference, as for every program owner.
- Contradictory handles are still neither adopted nor released. That is a
  deliberate abandonment of a handle whose ownership is unknown, not a leak of
  an acquired one.

`Programs.Build` and the user-event restrictions are unchanged in R1. R2 below
makes `Programs.Build` reject a failed link.

### Finding 2: count declarations

The old `native count widths` case changes a value in the test driver. It is
kept as the fixture control `compile num_devices value`. The binding is now
checked in three ways:

- `Compilation_Declarations` restates both profiles as Ada renamings, which are
  illegal unless every parameter type matches.
- The C oracle compares the size, alignment and maximum of `UInt`, as Ada
  measures them, with the pinned `cl_uint`.
- Each count has its own high-bit value check and diagnostic in the oracle.

Each of the four parameters is declared as `Unsigned_16`, `Unsigned_64` and
`Integer_32`. A case counts only if the compiler reports exactly one error, at
the expected line, naming the expected function. The same change to the
restatement must then compile, so nothing else differed. `Unsigned_16` is also
run against the oracle, with one explicit conversion in the driver, and must
fail at that parameter's value check. Widened and signed counts are rejected
only at compile time, because they can reach C unchanged in a register. The
runner compares the oracle and pinned headers with the originals in every case.

### Other additions

- Failed-link scenarios: both -17 replies, input aliases with success and with
  -17, unwritten status with and without a handle, build status, bounded log,
  refused and retried `Close`, destination reuse, scope finalization, context
  attachment after context closure, and unchanged input reference counts. The
  fixture rejects any retain. One refused finalization must make exactly one
  attempt and is entered in the ledger as one abandoned reference.
- One shared-storage mutation for each compile and link array and string. The
  shared buffer is never written, and the fixture compares addresses after both
  callers arrive and before it reads contents.
- Source provenance across reuse of one owner: source, refused close, linked
  program, imported binary and source again.
- The fixture ends a rejected run with `_exit`, because both concurrent callers
  can reject at once.

### Hosted CI failure on the reviewed commit

Both native jobs of [run 52453946520](https://github.com/zackboll/opencl_ada/actions/runs/52453946520)
failed at `Verify exact prior Raw declarations, license and pins`. OPENCL-024
added baseline `b315db9` to the verifier but not to the workflow's shallow fetch
list. Local clones have full history, so the local campaign could not show it.
The commit is now fetched, and a test requires the two lists to be equal.

### Inventory

Only managed compatibility operations change, from 227 to 228. `OpenCL.Raw`, the
generated coverage, mandatory imports (59), consumers (21) and pins are
identical to the reviewed commit. `origin/main` was still `b315db9`, with #28,
#29 and #30 open and not incorporated.

### Local qualification results

The corrected candidate is `120deabc6f0f18712546b6ab339bc5b447a4bf1d`, tree
`129168d102d83143f6295513cee2464b97c9e8f3`, which is also the tree of a trial
merge into `main`. **All 32 steps passed** on 2026-12-29, 00:47:11 to 01:16:30
local time, from two clean clones on Linux x86-64. The service was limited to 4
CPUs and 6 GiB, and the Ubuntu container to 4 CPUs and 10 GiB. Every step was
executed on this candidate; none is retained from the reviewed commit.

- Pinned inputs, generation check and all 18 Raw baselines, also with the
  workflow's own step in a depth-1 clone; loader exports; `actionlint`.
- 132 generator and workflow tests and 15 compatibility tests, also on Python
  3.10. The inventory has 228 operations, and 20 suites are assigned to shards.
- Full test action on PoCL 6.0 and on Ubuntu 24.04 PoCL 5.0-2.1build3. Both
  audits found exactly 59 direct imports, all core 1.2 or earlier.
- 20 consecutive runs of the compilation mock natively, and 20 on Ubuntu of the
  compilation, program, program binary and kernel mocks.
- 21 consumers, from the checkout and from the staged distribution, on both PoCL
  versions and in the Oclgrind gate.
- The Oclgrind 21.10 gate, with the same five `FAIL:` observations as before.
- GNATdoc with the same 487 warnings as before; two identical site builds (35
  files), site qualification with negative controls, and browser checks.
- The no-platform check, and whitespace over the commit range and merge tree.

| Live result | PoCL 6.0 | PoCL 5.0 | Oclgrind 21.10 |
| --- | --- | --- | --- |
| Direct and library links, 256 bytes each, after input closure | pass | pass | pass |
| Binary types | as specified | as specified | as specified |
| Invalid source | -15, 396-byte log | -15, 330-byte log | **-11**, 286-byte log |
| Unresolved external | -17, null program | -17, null program | **accepted** |

The compilation runner completed 71 cases: 65 production mutations, 3 fixture
controls and 3 unmodified controls. Of the production mutations, 3 are
other ABI defects, 12 are wrong count declarations, 4 are narrowed counts at run
time and 46 are behavior defects. The other 20 runners, including program (34)
and program binary (67), repeated their previous case counts, for 762 in all.

The reproduction was repeated with the committed fixture against `edb9a3d` and
the candidate, with the results in the table above.

The commit that adds these results changes only this file. The site, GNATdoc,
inventory and whitespace gates are rerun on it and reported on the pull request,
with hosted CI. The other results are retained from the candidate.

### Remaining limitations

- No tested runtime returned a program with a failed link. That path rests on
  the specification and the deterministic fixture, not on live evidence.
- The Oclgrind deviations, single-device live tests, and lack of OpenCL 1.2
  hardware and GPU qualification described above remain.

## OPENCL-024-R2: failed-link builds and integration of OPENCL-025

Independent review of `b0281db8aa7720014c041c363439b337cc6a39bb`, tree
`00c4f386d282094a33847dfcc8484cb4ca922ca2`, accepted both R1 corrections and
found one more defect. This section supersedes the R1 statements about
`Programs.Build` and the inventory.

### Finding: `Programs.Build` accepted a failed link

The reviewed `Build` checked only that the owner was open. A native build of a
failed link could replace its status and log, or succeed while the owner stayed
marked as failed.

**Correction.** `Build` returns `Invalid_Argument` without a native status when
`Is_Failed_Link (Owner)` is true. The test is in the first condition, before the
associated-device query and any allocation. Nothing else in `Build` changed:
exact device membership, limits, options, native statuses and the profile are
the same, and no ancestry admission was added.

**Reproduction.** The same driver and fixture ran against both versions. The
fixture acquires a real program for the failed link and refuses to build it.

| Production source | Result |
| --- | --- |
| Reviewed `b0281db` | exit 42, `REJECT: failed link built`, raised in `clBuildProgram` |
| Reviewed, without the failed-link build calls | pass |
| Corrected | pass |

The second row shows that the new fixture and the ordinary builds below agree
with the reviewed behavior, so only the failed-link build differs. That row is
a focused development control, not a campaign step. The campaign repeated the
first row with the committed fixture and unchanged reviewed production sources
(`reproduction.log`) and the last row with the corrected production sources
(`native-compilation.log`).

**Evidence.** The fixture now counts every metadata query, release attempt and
build as well as compiles and links. A rejected build must leave all of these
counts, the native identity and the context attachment unchanged. The original
status, bounded log and reference count of one are then read again. This is
checked with and without options, after a refused `Close`, and after the context
owner is closed. The existing checks then cover the retried `Close`, exactly one
successful release, and reuse of the owner, which now includes a native build.

As a positive control, source, linked and imported programs are each built with
no options, with options, and with a native failure of -11. Each build must reach
the native call once and return its exact status. A sub-device is still rejected.

**Mutation.** One production mutation removes only the new condition. It builds,
runs and must be rejected with `failed link built`. The 71 R1 cases are
unchanged, for 72 in all.

### Integration

`origin/main` was `7893fdb9b5b8a670fb9b6f06236586e8a709839a`, tree
`22e6acd1b79d87beacd603130a9b80844eca3e87`, which merges #30 (OPENCL-025). It was
merged without rewriting history. #28 and #29 were still open and are not
incorporated.

- Both sides of each inventory, evidence, witness, contract, GNATdoc and
  documentation conflict are kept. No historical status was changed.
- `src/opencl-raw.ads` and the coverage reports were regenerated from the merged
  policy, not merged by hand.
- Main recorded the OPENCL-022-R1 baseline as `aef7c79`, this branch as its merge
  `b315db9`. The trees are identical and both are kept. `7893fdb` is added as the
  OPENCL-025 baseline. The workflow fetches all 20, and the R1 test still
  requires the two lists to be equal.
- `compilation` and `image_mapping` are both in mutation shard 3.

Totals are computed from each tree:

| Inventory | Reviewed `b0281db` | Main `7893fdb` | Integrated |
| --- | ---: | ---: | ---: |
| Raw commands (of 252) | 70 | 69 | 71 |
| Commands through 1.2 (of 89) | 69 | 68 | 70 |
| Constants (of 1334) | 263 | 258 | 264 |
| Constants through 1.2 (of 422) | 243 | 238 | 244 |
| Registry types (of 249) | 60 | 60 | 60 |
| Synthesized declarations | 14 | 14 | 14 |
| Mandatory imports | 59 | 58 | 60 |
| Managed operations | 228 | 240 | 244 |
| Generator and workflow tests | 132 | 129 | 132 |
| Raw baselines | 18 | 18 | 20 |
| Sharded mutation suites | 20 | 20 | 21 |
| Independent consumers | 21 | 21 | 22 |

Every increase over the reviewed commit comes from main, except the second name
for the OPENCL-022-R1 baseline. The correction itself adds only the mutation.

### Local qualification results

The corrected, integrated candidate was
`675711294164bc1dc306ef4e81e543143b610ef2`, tree
`b18811d9ff26f536b5caa8e61de8bad3219fb4e9`. The campaign verified both clean
qualification copies against those identities. A trial merge into the
incorporated main produced the same tree. A fetch after the campaign confirmed
that main was still `7893fdb9`; #28 and #29 were still open and #30 was fully
incorporated. No additional merge or native rerun was needed.

**All 35 campaign steps passed** on Linux x86-64, 2026-12-29 21:45:46 to
22:38:11 EST, with GNAT 16.1.0, GPRbuild 26.0.1 and Alire 2.1.1. The service
`opencl-024-r2-qualification.service` was limited to four CPUs and 6 GiB;
the Ubuntu 24.04 container was limited to four CPUs and 10 GiB. The local
evidence directory is `~/opencl-024-r2-evidence/campaign/`. `COMPLETE` records
exit 0; every entry in `results` agrees with its own zero `.status` and has a
matching `.log`. No required step was missing or incomplete. `service.log`
records the campaign sequence.

| Gate | Recorded passing steps | Result |
| --- | --- | --- |
| Identity and integrity | `identity`, `pins`, `shallow-baselines`, `python`, `inventories`, `workflows`, `python310` | Pinned inputs and regeneration were clean. All 20 exact Raw baselines passed, including a depth-1 workflow run. The 132 generator/workflow tests and 15 compatibility qualification tests passed locally and on Python 3.10. The 244-operation inventory, loader exports and `actionlint` passed. All 21 sharded suites are assigned once per architecture. |
| Native focused checks | `native-build`, `reproduction`, `native-compilation`, `native-image-mapping`, `deterministic`, `native-consumer` | Reviewed failure reproduced; corrected ABI, forwarding, ownership, guard and live checks passed. Compilation mock and image mapping mock and guard each passed 20 consecutive runs. Both feature consumers passed on PoCL 6.0. |
| Ubuntu and native full checks | `ubuntu-build`, `ubuntu-tests`, `repeats`, `ubuntu-consumers`, `ubuntu-no-platform`, `native-tests`, `native-consumers` | Full test action on PoCL 5.0-2.1build3 and PoCL 6.0, with 60 direct imports each, all core 1.2 or earlier. The nine Ubuntu deterministic programs each passed 20 runs. The empty-ICD path passed. Each runtime passed all 22 consumers from both checkout and Ada-only staging. |
| Simulator | `simulator` | Oclgrind 21.10 gate and both sets of 22 consumers passed under the simulator-specific assertions below. |
| Documentation | `gnatdoc`, `site`, `repeat-site`, `reproducible`, `site-controls`, `site-browser` | GNATdoc completed with 487 warnings. Both builds produced the same 36 files: 32 HTML pages (28 public API pages), assets and metadata. All 22 examples, 14 negative controls and desktop/mobile Chromium checks passed. |
| Mutations and controls | `mutations-1`, `mutations-2`, `mutations-3`, `mutations-4`, `sampler-controls`, `mutation-totals` | All 21 sharded suites and the separate sampler runner passed. The queue gate completed in shard 2 (20 cases, 60.9 s); the earlier interrupted focused invocation is not used as evidence. |
| Final campaign checks | `whitespace`, `clean-ubuntu` | Committed ranges were clean, the trial merge tree matched the candidate, and both qualification copies were clean. |

The compilation runner passed **72 cases**: 66 production mutations, 3 fixture
controls and 3 unmodified controls. The new production mutant removes the
failed-link guard and was rejected at the forbidden `clBuildProgram` call with
`failed link built`. The other suites contribute 691 cases under the R1
counting convention (including 50 sampler cases and 9 resolver mutations),
plus 29 OPENCL-025 production mutations, for **792**. The image mapping runner
also requires three unmodified passes (ABI, mock and guard) and a foreign-fault
rejection control: **796** including those four checks. Counts are per distinct
case, not multiplied by repeated runs or runtime profiles.

OPENCL-025's high-bit ABI probe, odd-pitch mock, both guard placements and their
negative controls passed. The five read mutants accepted by the sentinel mock
were rejected by the guard profile; an unrelated `SIGSEGV` was not counted as
a detection. The independent image mapping consumer passed for all four
formats on both PoCL versions and Oclgrind: logical row bytes 6, 24, 24 and 96
with native strides 11, 44, 44 and 176. Those are tightly packed 11-pixel image
rows, not evidence of native padding.

### Expected deviations and remaining limitations

- Both PoCL versions verified direct and library links (256 bytes each after
  closing inputs). Invalid source returned -15 with logs of 396 bytes (PoCL
  6.0) and 330 bytes (PoCL 5.0); unresolved externals returned -17 with no
  program. The failed-link owner path and the prohibition on building it are
  therefore qualified by the deterministic fixture, not by a live failed-link
  handle.
- Oclgrind 21.10 passed the positive links but returned -11 for invalid source
  (286-byte log), accepted the unresolved external and does not qualify
  angle-bracket embedded includes. Its five other expected `FAIL:` observations
  were the attributed kernel string, accepted overlapping aliased sub-buffer
  copy, accepted misaligned sub-buffer, unbuilt-program status -46 instead of
  -45, and successful profiling on a non-profiling queue. These are simulator
  deviations, not passing conformance checks or failed campaign steps.
- Live compilation uses one device. No OpenCL 1.2 hardware or GPU was tested;
  local runs are x86-64 only. Both hosted native architectures and their
  mutation shards remain mandatory. The other scope limits above still apply.

### Newly executed and retained evidence

All 35 steps were newly executed on the R2 candidate; no earlier campaign
results were credited. The earlier records and the interrupted queue log are
not substituted for current evidence. The final record commit changes only
this file: the native, simulator, consumer and mutation results are retained
from the candidate above. Final-head documentation, browser, integrity and
merge-tree checks are reported on PR #31.

## Integration after OPENCL-023

PR #28 merged after the R2 delivery. The integration combines reviewed PR #31
HEAD `57096a11e5b999fe5d1ced02c8b40cbafe0f0c62` with main
`973008863fb4383e339a84f8127ff6f978142026`. Both features' generator selections,
managed contracts, ABI fixtures, consumer registrations, mutation suites,
native CI steps and documentation entries are preserved. The Raw spec and
coverage reports were regenerated from the combined policy, not line-merged.
The integrated inventory contains 72 Raw commands (71 of 89 cumulative core
1.2 commands), 64 registry types, 282 registry constants, 14 synthesized
declarations, 61 mandatory imports, 250 managed operations and 23 consumers.

Integration checks executed in a separate environment: pinned-input and
generated-output verification, 141 Python generator/workflow tests, 15
compatibility inventory tests, managed and CI inventory validation, and
comparison of both parents' exact Raw lines and selected coverage entries.
The two extended synthesis use-site lists are the existing OPENCL-024
additions. Native Ada/PoCL compilation, mutation campaigns, consumer runs and
Pages qualification were not rerun in that environment; the R2 native
results above apply to its earlier tree. Full hosted qualification of the
new integration remains mandatory before merge.
