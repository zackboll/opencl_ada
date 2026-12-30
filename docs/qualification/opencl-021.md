# OPENCL-021 — Device partitioning and managed sub-device ownership

## Scope

- Three generated Raw commands, all core 1.2: `clCreateSubDevices`,
  `clRetainDevice`, `clReleaseDevice`, with `cl_device_partition_property`,
  `cl_device_affinity_domain` and 18 constants.
- Six typed queries in `OpenCL.Discovery.Devices`.
- New packages `OpenCL.Devices` and `OpenCL.Devices.Partitioning`.
- No existing operation changes behavior. In particular `Programs.Build` admits
  exactly the devices the program reports, as before.
- **Out of scope:** `cl_ext_device_fission`, automatic fallback, scheduling,
  any 2.x or 3.x import, the host-array APIs of OPENCL-QA-001, OPENCL-DOC-002
  and the GNATdoc enhancer.

| Count | PR #27 baseline | Integrated OPENCL-021 |
| --- | ---: | ---: |
| Generated Raw commands | 68 | 71 |
| Cumulative OpenCL 1.2 commands (of 89) | 67 (75.3%) | 70 (78.7%) |
| Registry types | 60 | 62 |
| Registry constants | 257 | 275 |
| Synthesized declarations | 14 | 14 |
| Mandatory OpenCL imports | 57 | 60 |
| Managed operations and paths | 224 | 241 |
| Independent Alire consumers | 20 | 21 |

## Source identities

The original campaign used the PR #26 base `88b69cdb8fe83e8ca78c87aec3564b151ef3093b`.
The delivery branch was rebased onto PR #27, `b315db9dea9e9ffbb6bee89af503f8dcf3c974a4`
(OPENCL-022-R1). The original commits are local evidence, not ancestors of
the rebased branch. The integrated source candidate is
`ce7421d8d8031ab5f39e79f6faf22b89f1a83f7f`, tree
`17ea4b44729c7acb99e4e3ed9244b57cd47466b5`.

| Input | Identity |
| --- | --- |
| OpenCL-Docs `v3.1.2` | `219be24fc8947c68ee45b4d25b55a92b8f799f29` |
| `api/opencl_platform_layer.asciidoc` SHA-256 | `ad1b16562849d0e0d88644a892103810cedee1312c5068bab5ebf71087308a07` |
| `api/opencl_runtime_layer.asciidoc` SHA-256 | `ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166` |
| OpenCL-Headers `v2026.05.29` | `6fe718c31a45fe25151362a72ef041c3a1047cbd` |

## Specification audit

Lines refer to the platform layer unless marked R (runtime layer).

| Topic | Lines | Text | Binding rule |
| --- | --- | --- | --- |
| Sub-device queries | 536-545 | Same as the root except five selectors. | Ordinary `Discovery.Device` identities. |
| Root parent | 1513-1519 | A root device returns `NULL`. | `Lineage.Is_Root`; query failure stays a failure. |
| Schemes | 1528-1542 | Zero when no scheme yields two sub-devices. | Empty list. PoCL deviates (below). |
| Partition type | 1561-1583 | No bytes or a single zero for no type. | Empty list. |
| Reference count | 1584-1590 | A root device reports one. | Observation only. |
| Lists | 2966-2974, 3015-3019 | Property list ends in 0; by-counts has its own list end. | Two terminators for by-counts. |
| Count query | 2975-2985 | `out_devices` and `num_devices_ret` are nullable; the array must hold every sub-device. | Count, then one create with that capacity. |
| Further partitioning | 2991-2992 | Sub-devices can be partitioned again. | Any borrowed identity may be a parent. |
| Errors | 3066-3097 | `NULL` with an error. | Exact status; identities written with an error are not owned. |
| Root retain and release | 3142-3145, 3172-3175 | The count is unchanged. | Never retained, owned or released. |
| Deletion | 3192-3196 | Count zero and attached objects released. Releasing an unobtained reference is undefined. | Own only acquired references. |
| Contexts | 3219-3222, 3885-3889 | Sub-devices may form a context, which lists them. | Forwarded unchanged. PoCL deviates (below). |
| Program devices | R9144-9145, R9533-9539, R9603-9604, R10426-10431 | A source program has its context's devices; build targets must be associated. | The reported list is the only build admission list. |
| Parent executables | R10741-10753 | A binary built for a parent serves its sub-devices. | Building for a reported root serves sub-device queues. No admission follows from ancestry. |

The specification does not say that a sub-device keeps its parent alive, so
no rule here depends on it.

### Declarations

[`partitioning_oracle.c`](../../tests/partitioning/abi/partitioning_oracle.c)
judges the Ada imports against the pinned `cl.h`: 3 prototypes with `_Generic`;
that the property word **is `intptr_t`** and the mask **is `cl_bitfield`**; 18
constants; signedness, size and alignment of both, separately; and 6 calls
covering the count-only and output-array forms, nullable outputs, both by-counts
terminators, `INTPTR_MIN`, `INTPTR_MAX`, -1, a full `cl_uint` in a word, a full
count output, exact device identities and statuses.

## Selected policy and consequences

The contract is in
[the architecture guide](../architecture.md#device-partitioning-and-sub-devices).

- A reply is trusted only if it is completely consistent. Otherwise nothing is
  owned **and nothing is released**: a defective runtime may leak objects.
  This covers a zero, excessive or unwritten count, null or duplicate
  identities, the parent returned as a child, an identity beyond the count,
  identities written with an error, and a by-counts reply with fewer entries.
- A shorter but consistent reply to an equal or affinity request is accepted,
  and exactly the returned references are owned.
- All ownership storage precedes acquisition. The fixture aborts on any
  allocation between a creating call or retain and its recording.
- `Retain` was added so that a reference can be acquired and tested explicitly.
- Errors before the creating call report the stage reached. No scheme is
  substituted for another.

### `Programs.Build` and sub-device contexts

`Programs.Associated_Devices` is the authoritative build list. An earlier
candidate also admitted any device whose ancestors were listed. That was removed
before publication: it admitted sub-devices that were never in the context, such
as siblings.

| Kind | Statement |
| --- | --- |
| Specification | A context's device list names its sub-devices, and a source program has its context's devices. |
| Specification | A binary built for a parent device can be used by all its sub-devices. |
| PoCL 6.0 and 5.0 only | Both lists name the root for a sub-device context. |
| PoCL 6.0 only | Native `clBuildProgram` accepts a sibling that is outside the context (ad hoc native probe, not a committed witness). |

Consequently, on PoCL the binding rejects explicit sub-devices in `Build`;
callers build for the reported root and run on sub-device queues.

[`program_mock.adb`](../../tests/programs/mock/program_mock.adb) covers, with
any device query aborting the fixture:

- a reported sub-device, and two reported siblings, are accepted and forwarded
  in the caller's order;
- an unreported sibling, root or nested sub-device is rejected without reaching
  the compiler, as is a mixed list containing a reported device and its
  unlisted sibling;
- when the list names the root for a sub-device context, the sub-device is
  rejected and the reported root is accepted.

There is no parent-device query in `Build`, hence no parent-query failure to
preserve. `Discovery.Devices.Parent` keeps exact statuses and is covered by the
partitioning fixtures.

The live test and the example build for the reported devices. The live test
also requires rejection of a sibling outside the context. No qualified runtime
names sub-devices in the list, so their acceptance is shown by the fixture only.

## Deterministic tests

[`partitioning_mock.adb`](../../tests/partitioning/mock/partitioning_mock.adb)
with [`partitioning_fixture.c`](../../tests/partitioning/mock/partitioning_fixture.c):
32 scenario accounts, every production import wrapped, unmodelled ones abort.
The model aborts on a root retain or release, releasing an unowned or untrusted
reference, using a deleted device, a list shorter than its terminators and
allocation after acquisition.

### Native reference ledgers (exact, compared per step)

`N:x[words]>n` count query, `C:x[words]>s,s` creation, `T:s` retain, `R:s`
release, `!C` refused with code C, `+c -c +q -q` contexts and queues.

| Scenario | Ledger |
| --- | --- |
| Equally, inspect, close | `N:r[4230,4,0]>2 C:r[4230,4,0]>s0,s1` / `R:s0 R:s1` |
| By counts | `N:r[4231,3,1,0,0]>2 C:r[4231,3,1,0,0]>s0,s1` / `R:s0 R:s1` |
| Affinity | `N:r[4232,1,0]>2 C:r[4232,1,0]>s0,s1` |
| Invalid or unsupported request | no `clCreateSubDevices` |
| Sub-device bound | `N:r[4230,4,0]>2` only |
| Count query refused | `N:r[4230,4,0]!-18` |
| Count grew between calls | `N:r[4230,4,0]>1 C:r[4230,4,0]!-30` |
| Contradictory reply | `C:r[4230,4,0]>s0,s1` and no release |
| Partial release, retries | `R:s0 R:s1!-5 R:s2 R:s3!-6` / `R:s1 R:s3!-6` / `R:s3` |
| Finalization with a refusal | `R:s2!-5 R:s3` (one pass) |
| Retain, creator closes first | `T:s1` / `R:s0 R:s1` / `R:s1!-5` / `R:s1` |
| Nested, parents closed first | `C:s0[4230,2,0]>s2,s3` / `R:s0 R:s1` / `R:s2 R:s3` |
| Context and queue outlive owner | `+c0[s0,s1] +q0:s0` / `R:s0 R:s1` / `-q0 -c0` |

The concurrent scenario makes both tasks meet inside the count query and inside
creation, where the model requires distinct count storage, output arrays and
property lists.

**Reference account** over the suite: 76 acquired, 57 released, 19 abandoned by
design, 0 outstanding. The abandoned ones are 1 from the truncated by-counts
reply, 17 from the contradictory replies and 1 from the refused finalization.

## Mutation controls

[`qualify_partitioning_mutations.py`](../../tools/tests/qualify_partitioning_mutations.py):
63 cases on disposable copies, assigned to shard 3 on both architectures.

Since R1 each oracle runs directly under a 60-second Python deadline. A
runtime rejection requires exit 1, empty standard output and exactly one
complete report:

- ABI: `ASSERTION_ERROR` with the named assertion.
- C fixture: its `partitioning mock:` message alone.
- Ada mock driver: the printed label, then `PROGRAM_ERROR` with that label.
  Ledger comparisons first print both ledgers. For 12 named mutants the
  defective owner instead reaches one specific fixture check after the label.

The three linker cases require only undefined references to the renamed
symbol; the two compiler cases require exactly their errors in the test's main
unit. Behavioral mutants must build. Timeouts, signals, launch failures, other
exit codes and additional errors never count.
[`test_partitioning_mutations.py`](../../tools/tests/test_partitioning_mutations.py)
checks these rejections and every registered convention. Earlier runs used a
helper that accepted any nonzero exit after a matching diagnostic, so the
partitioning counts recorded below for `ce7421d` do not qualify R1.

| Category | Cases |
| --- | ---: |
| Unmodified controls | 2 |
| Native symbol | 3 |
| Wrong signedness | 2 |
| ABI representation | 2 |
| Constant value | 4 |
| Malformed property list | 10 |
| Truncated or unchecked count | 5 |
| Wrong identity | 8 |
| Premature release | 4 |
| Duplicate release | 4 |
| Lost cleanup obligation | 6 |
| Missing validation | 7 |
| Lost native status | 5 |
| Ownership copying | 1 |

`qualify_program_mutations.py` gains one control, which fails if admission
starts querying ancestry.

## Runtime capabilities

| Observation | PoCL 6.0 (x86-64) | PoCL 5.0 (Ubuntu 24.04 container) | Oclgrind 21.10 |
| --- | --- | --- | --- |
| Compute units / maximum sub-devices | 32 / 32 | 32 / 32 | 1 / 0 |
| Schemes | equally, by counts | equally, by counts | none |
| Affinity domains | 0 | 0 | 0 |
| Equal and by-counts computation | PASS | PASS | NOT_SUPPORTED |
| Affinity-domain partitioning | NOT_SUPPORTED | NOT_SUPPORTED | NOT_SUPPORTED |

Observations, none of which the binding depends on:

- **PoCL:** contexts and programs of sub-devices list the root device, while
  `CL_QUEUE_DEVICE` reports the sub-device. This deviates from the specification
  and is not portable behavior.
- **PoCL 6.0:** by-counts `CL_DEVICE_PARTITION_TYPE` ends in one zero, not two;
  both forms are accepted.
- **PoCL 6.0:** a root limited to one compute unit (`POCL_CPU_MAX_CU_COUNT=1`)
  still advertises both schemes. The live test reports NOT_SUPPORTED.
- **PoCL 6.0:** the sub-device reference count rises from 1 to 2 with a context,
  and after releasing the application reference a queue can still be created.
  Partitioning a sub-device also raises its count.
- **Oclgrind:** `clCreateSubDevices` returns `CL_INVALID_VALUE`.

[`opencl12_partitioning.c`](../../tests/qualification/opencl12_partitioning.c)
observes this without the binding.
[`partitioning_live.adb`](../../tests/partitioning/live/partitioning_live.adb)
compares parent, compute units, partition type, reference count and context
devices with independent native queries, builds and runs a kernel on every
sub-device, checks 256 bytes each against the CPU calculation, holds a queue
across the owner's release, computes on a retained sub-device after its creator
closed, and partitions a sub-device again.

## Remaining limitations

- On PoCL, `Build` rejects explicit sub-devices. Acceptance of listed
  sub-devices is shown only by the fixture.
- Affinity-domain partitioning is exercised only by fixtures.
- No GPU sub-device and no OpenCL 1.2 hardware was exercised.
- The live path runs on PoCL CPU devices only.
- Contradictory replies leak on purpose.
- The user event release restriction is documented, not enforced.
- New managed operations are recorded `NOT_EXECUTED` in the historical
  compatibility runs.

## Local qualification campaign

### Evidence history

- **Incomplete.** `7841c49bc9a4d1f770dc23f45ccdebc5c625175b` (tree
  `716e4eaef9be788f2730fde6b674a7a760c9726c`) stopped during the simulator
  gate after 13 zero exits. No completion marker, no recorded failure, cause
  unknown. The retained `campaign-1-incomplete.log` has SHA-256
  `9a1180038b15f572e901bdd82ada02ac1676ea8d9522089680c3da2d982c2854`.
  No qualification credit is taken from this partial run.
- **Completed with one failure.** Clean clone of
  `58d1e4605c56c3ee1ac168071bbf8ad6ef0fdf90` (tree
  `ecca536fc9fe87fe082e4b9868b477db814609b4`), 2026-12-25 00:05–00:50
  UTC−05:00, 8 CPUs, 24 GiB RAM, 4 GiB swap. `DONE` and the final
  `CAMPAIGN-DONE` agree on the candidate and `failed-steps=1`. All 75 step
  starts match exits in order: 74 zero, shard 4 exit 1. The retained
  `campaign.log` has SHA-256
  `4ec840ca89bde4e2b37e112d82ffd6fe23702a5f525504c1426629c8f0cac130`.

Measured host: Linux 6.12.122+deb13-amd64, Ryzen 9 7945HX, GNAT 16.1.0,
GPRbuild 26.0.0 (Alire package 26.0.1), alr 2.1.1, GNATdoc 26.0.0,
GCC 14.2.0, Python 3.13.5 and container Python 3.10.22. PoCL 6.0-6 and
pinned Oclgrind 21.10-3 used ocl-icd 2.3.3-1. The Ubuntu 24.04 container
used PoCL 5.0-2.1build3 and ocl-icd 2.3.2-1build1.

### Completed campaign results before integration

- Passed: pinned inputs, 129 tests on each Python, generation check, 236-path
  inventory and 15 inventory tests, CI assignment, prior Raw baselines,
  12 loader scripts, library build, `alr test`, 59-import comparison,
  no-platform path, whitespace and tracked-tree checks.
- Passed: 20 repeats of each of 16 mocks plus asynchronous execution, 20 live
  PoCL 6 partition runs requiring both schemes, ABI and native witness. On
  PoCL 5 the ABI, 20 mock and 20 live runs, example and native witness passed.
  The 20 independent consumers passed on PoCL 6 and the simulator, including
  the explicit unsupported outcome for partitioning on the latter.
- Passed: simulator profile, mutation shards 1–3, sampler and resolver controls,
  both site builds including public API generation, byte comparison, negative
  controls and browser checks. The simulator's five existing `FAIL:` observations
  concern kernel attributes, overlapping copies, sub-buffer alignment, an unbuilt
  program error and profiling. They are not conformance passes.
- **Shard 4:** buffer operation, buffer and capability R1 passed. The program
  suite stopped after 18 cases. The close-on-compilation-failure mutant changes
  `Build` to take an `in out` owner. The new mock helper supplied a constant,
  so the mutant did not compile. Only the helper's mode changed; the oracle
  still requires the intended runtime rejection. Neither `Programs.Build` nor
  context ownership changed relative to PR #27.

### Integration checks on `ce7421d`

The two native and mutation jobs each had a four-CPU, 10 GiB RAM, 1 GiB swap
limit. The native job used a clean clone; the mutation runner used disposable
copies with four workers and one compiler slot each. The Ubuntu integration
container was limited to three CPUs and 5 GiB RAM.

- `actionlint` 1.7.7, pins, generation with a different hash seed, the CI
  inventory (20 suites, two architectures), 241-path compatibility audit and
  Raw preservation through OPENCL-022-R1 passed. The selected coverage rows and
  synthesized declarations from the pre-integration partitioning candidate are
  also preserved. Both Python versions passed 132 generator/workflow tests and 15
  compatibility tests. The 3.10 command hit an outer timeout during the latter
  suite; that suite passed separately.
- Library build, `alr test` on PoCL 6, legacy whole-library link and resolver
  controls passed. `nm` matched all 60 baseline imports, none mandatory from
  2.x or 3.x. The additional import relative to the 59-import campaign is
  `clCreateProgramWithBinary` (1.0). The updated program loader check passed.
- `program_mock` passed 83 scenarios, `program_binary_mock` 114 and the
  partitioning mock 32 accounts. These three mocks, mixed arguments, user
  events and image operations each passed 20 consecutive runs. Twenty live
  partitioning runs required both equal and by-counts execution on PoCL 6.
- PoCL 5 passed the program, binary and partitioning mock and live checks
  plus both new examples. Both PoCL versions passed the two-device binary
  test. The pinned simulator profile passed with the same five observations
  as before; no partitioning support was inferred. All 21 independent
  consumers passed their checks in both checkout and staged form on PoCL 6
  and the simulator.
- The underlying partitioning code, example, native witness and live test
  match `58d1e46`. The earlier PoCL 5 repeat counts, native witness, unchanged
  loader probes and no-platform result are retained, not new measurements.
- The integrated site build passed with 32 HTML pages, 28 public API pages
  and 21 examples. The 487 GNATdoc warnings match the earlier candidate
  after removing source coordinates. The final documentation-only revision's
  site comparison, browser checks and hosted CI status are reported separately.

### Mutation evidence retained from `58d1e46`

Fifteen completed suites account for **430 cases**. Their runners, tested
operations and fixtures were unchanged. The new binary-program child is not
used by these tests, and its additions to Raw preserved all previously selected
declarations. All 100 distinct string literals from these runners that matched
Raw exactly once still match exactly once. The queue ABI and mock suite is
distinct from the changed legacy loader test, which was rerun.

| Runner | Cases | Runner | Cases | Runner | Cases |
| --- | ---: | --- | ---: | --- | ---: |
| ABI | 19 | Discovery | 16 | Capability R1 | 18 |
| Context | 19 | Queue | 20 | Buffer | 25 |
| Buffer operation | 48 | Buffer mapping | 46 | Image | 36 |
| Argument | 31 | Kernel | 30 | Execution | 34 |
| Event | 24 | Asynchronous | 26 | Transfer | 38 |

### Mutation results on `ce7421d`

All eight recorded integration steps exited zero, including the six-suite
mutation job. The resolver controls ran inside `alr test`. The program suite
now reaches the intended runtime diagnostic for the close-on-failure mutant
and rejects the ancestry-query mutant. The other suites cover the binary
child and the mocks whose import wrappers changed.

| Runner | Cases |
| --- | ---: |
| Program | 35 |
| Partitioning | 63 |
| Program binary | 67 |
| Image operation | 53 |
| User event | 48 |
| Sampler | 50 |
| Resolver | 9 |
| **Integrated subtotal** | **325** |

**755 distinct mutation/control cases across 22 runners** (430 retained +
325 integrated). This is a combined evidence count, not a single all-green
campaign. Neither superseded runs nor the 18 cases before the shard 4 failure
are counted a second time. Hosted x86-64 and AArch64 results are separate.

## R1: mutation verdicts and integration with OPENCL-025 and OPENCL-023

R1 replaces the verdict logic described under [Mutation controls](#mutation-controls)
and merges main `973008863fb4383e339a84f8127ff6f978142026` (PR #30 and PR #28)
into the reviewed head `1d5fda9c8132746e5528f30e47fc2d0f9c9635ac`. The tables
and results above describe the earlier candidates and are kept as recorded.
Changes relative to that main:

| Inventory | Main | Integrated |
| --- | ---: | ---: |
| Cumulative OpenCL 1.0–1.2 commands | 69/89 | 72/89 |
| Cumulative OpenCL 1.0–1.2 types | 57/65 | 59/65 |
| Cumulative OpenCL 1.0–1.2 constants | 256/422 | 274/422 |
| All generated commands | 70/252 | 73/252 |
| All generated types | 64/249 | 66/249 |
| All generated constants | 276/1334 | 294/1334 |
| Managed operations and paths | 246 | 263 |
| Direct managed loader imports | 59 | 62 |
| Independent consumers | 22 | 23 |
| Mutation suites | 21 | 22 |

All features appended to the same inventories, so conflicts were resolved by
keeping every set of entries. The Raw specification and coverage reports were
regenerated from the pinned inputs, not merged by hand. The Raw baseline check
now also protects the merged OPENCL-023 declarations. The partitioning fixture
additionally forbids `clEnqueueMapImage` and `clGetKernelArgInfo`. No library
source changed other than the regenerated Raw specification.

The 63 mutation targets and both unmodified controls are unchanged. Two
diagnostics that were matched as prefixes are now written out in full.

Earlier runs do not qualify the integrated candidate. Its identities, local
results and hosted evidence are in [PR #29](https://github.com/zackboll/opencl_ada/pull/29).

## R1: integration with OPENCL-024

PR #31 merged while the candidate above was being qualified. This integration
merges main `4cc70e61a9d2a87d779ec67ea4b1a97cf4d028dc` into
`e58eb1d10974fe0e54dca7c17abbf6bd1ed4eae5`. Changes relative to that main:

| Inventory | Main | Integrated |
| --- | ---: | ---: |
| Cumulative OpenCL 1.0–1.2 commands | 71/89 | 74/89 |
| Cumulative OpenCL 1.0–1.2 types | 57/65 | 59/65 |
| Cumulative OpenCL 1.0–1.2 constants | 262/422 | 280/422 |
| All generated commands | 72/252 | 75/252 |
| All generated types | 64/249 | 66/249 |
| All generated constants | 282/1334 | 300/1334 |
| Managed operations and paths | 250 | 267 |
| Direct managed loader imports | 61 | 64 |
| Independent consumers | 23 | 24 |
| Mutation suites | 22 | 23 |

Both features' entries are kept in every shared inventory, and the Raw
specification and coverage reports were regenerated from the pinned inputs. The
partitioning fixture additionally forbids `clCompileProgram` and `clLinkProgram`.

The Raw baseline check now also protects the merged OPENCL-024 declarations. It
previously rewrote the two use-site lists that OPENCL-024 extended back to their
older form, which would reject OPENCL-024 itself as a baseline. It now accepts
each older row either unchanged or with exactly that extension.

The campaign on `e58eb1d` completed with every gate passing. It qualifies that
candidate only: every suite compiles the Raw specification, which this
integration changes. The integrated candidate's identity, local results and
hosted evidence are in [PR #29](https://github.com/zackboll/opencl_ada/pull/29).
