# OPENCL-024: separate program compilation and linking

## Baseline and scope

Fetched `origin/main` at `b315db9dea9e9ffbb6bee89af503f8dcf3c974a4`,
tree `cfcc58adad5c38f8176edf7a74c0124e4d67eca8` (OPENCL-022-R1).
PRs #28 and #29 were open at isolation and at the pre-campaign refresh;
neither feature branch was incorporated. Counts come from the baseline and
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

Full clean-tree qualification and hosted results are not established by these
checks. Candidate identity and step logs are recorded separately at launch.
