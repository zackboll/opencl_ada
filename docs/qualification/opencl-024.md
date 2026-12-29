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
