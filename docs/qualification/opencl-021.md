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

| Count | Before | After |
| --- | ---: | ---: |
| Generated Raw commands | 67 | 70 |
| Cumulative OpenCL 1.2 commands (of 89) | 66 (74.2%) | 69 (77.5%) |
| Registry types | 60 | 62 |
| Registry constants | 252 | 270 |
| Synthesized declarations | 13 | 13 |
| Mandatory OpenCL imports | 56 | 59 |
| Managed operations and paths | 219 | 236 |
| Independent Alire consumers | 19 | 20 |

## Source identities

Base: `origin/main` `88b69cdb8fe83e8ca78c87aec3564b151ef3093b` (PR #26 merge).
The qualified candidate is named with the campaign results below.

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
| Program devices | R9142-9143, R10426-10431 | A program from source has its context's devices. | The reported list is the only build admission list. |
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
- an unreported sibling, root or nested sub-device is rejected, alone or beside
  a reported device, without reaching the compiler;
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
63 cases on disposable copies, assigned to shard 3 on both architectures. A
runtime case counts only when the run fails with its named diagnostic; a build
failure counts only for the linker, narrowed-word and copy cases.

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

No completed campaign is recorded in this revision, and the development runs
above are not a substitute for one. A first campaign on the earlier candidate
`7841c49bc9a4d1f770dc23f45ccdebc5c625175b` ended during the OpenCL 1.2 profile
gate, without a completion marker or a recorded failure. Its cause is unknown,
and its partial results are not claimed for this candidate.
