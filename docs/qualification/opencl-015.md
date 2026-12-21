# OPENCL-015 — Generated buffer operations and managed copy/fill

> This file previously held a four-line pointer from COMPAT-002 for the
> capabilities example, which reused "milestone 15" in the site catalog.
> That example now links to its own record,
> [OPENCL-COMPAT-002](opencl-compat-002.md); no qualification content was lost.

## Scope

- Six generated Raw commands: `clCreateSubBuffer`, `clEnqueueCopyBuffer`,
  `clEnqueueFillBuffer`, `clEnqueueReadBufferRect`, `clEnqueueWriteBufferRect`
  and `clEnqueueCopyBufferRect`, with `cl_buffer_create_type`,
  `cl_buffer_region` and ten constants.
- Managed synchronous `OpenCL.Buffers.Copy` and `OpenCL.Buffers.Fill`.
- Raw-only sub-buffers and rectangular transfers, qualified live.
- **Deferred:** managed sub-buffer ownership, managed rectangular transfers,
  asynchronous managed copy/fill, and detection of aliasing between distinct
  owners. No OpenCL 2.x/3.x dependency is introduced.

PR #15 (OPENCL-DOC-002) is not incorporated. No crate version, tag, Pages
deployment or Alire publication is part of this change.

## Baseline

`origin/main` after [PR #18](https://github.com/zackboll/opencl_ada/pull/18)
(merged 2026-12-20): commit `b8d2cddd0ac0f78eb5dfb04274fcd1af790cfe0e`, tree
`816c713e76f35ee90a9b8824b128f3580b2ea776`. The worktree branch
`feature/opencl-015-buffer-operations` was created from that commit.

All baseline gates were rerun on an exact `git archive` of that tree with
the isolated PoCL ICD: input verification, 89 generator tests, `--check`,
the compatibility inventory (158 operations, 11 fixtures), `alr build`,
`alr test`, all 14 mutation runners, and the legacy loader gate. All exited 0.

| Inventory | Expected | Observed |
| --- | ---: | ---: |
| Raw commands | 42 | 42 |
| Cumulative OpenCL 1.2 commands | 41/89 | 41/89 (1.0: 39, 1.1: 0, 1.2: 2) |
| Registry types / constants | 48 / 155 | 48 / 155 |
| Synthesized declarations | 12 | 12 |
| Mandatory direct imports | 37 | 37 (`nm` on `libopencl_ada.a` = `baseline.txt`) |
| Generator tests | 89 | 89 |
| Mutation/control cases | 343 | 343 (see below) |
| Independent Alire consumers | 13 | 13 |

**Investigated difference.** Counting every `PASS` line of the 14 mutation
runners gives 347, not 343. The extra four are not cases: three are the
setup confirmations `PASS: legacy/modern/computation fixture has exactly N
dynamic exports` printed while `qualify_resolver_mutations.py` builds its
loader fixtures, and one is the aggregate summary line
`PASS: R1 17 production mutations, 1 clean control; 0 fixture-model mutations`
of the capability runner. Excluding those, 343 cases match COMPAT-002/003.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 42 | **48** |
| Cumulative OpenCL 1.2 commands | 41/89 (46.1%) | **47/89 (52.8%)** |
| Per-feature 1.0 / 1.1 / 1.2 generated | 39 / 0 / 2 | 40 / 4 / 3 |
| Types / constants generated | 48 / 155 | 50 / 165 |
| Synthesized declarations | 12 | 12 |

New registry types: `cl_buffer_create_type` (`Buffer_Create_Type`) and
`cl_buffer_region` (`Buffer_Region`). New constants: `CL_MEM_COPY_OVERLAP`,
`CL_MEM_ASSOCIATED_MEMOBJECT`, `CL_MEM_OFFSET`, `CL_DEVICE_MEM_BASE_ADDR_ALIGN`,
`CL_BUFFER_CREATE_TYPE_REGION`, and the five `CL_COMMAND_*` types for copy,
fill and the three rectangular commands.

`cl_buffer_region` was previously `unsupported` ("no ABI mapping for
struct"). It now lowers through a new, deliberately narrow `SIZE_RECORDS`
policy: the record is accepted only if its registry members are exactly
`origin` then `size`, each an unqualified, non-pointer, non-array `size_t`
with no anonymous members, and `size_t` itself is the qualified native
integer. Any other shape is `Unsupported`; a record can never be a command
declarator. `clCreateSubBuffer` keeps `const void *` as `System.Address`,
as the C signature is typed by `buffer_create_type`, not by the record.

`verify_raw_baseline.py` confirms every earlier Raw declaration, coverage
identity, pin and the license are unchanged against all 11 recorded baselines.
Generated Ada was never edited by hand; the `@field` documentation for
`Buffer_Region` comes from the generator.

### Independent C/Ada ABI probes

[`region_oracle.c`](../../tests/buffers/abi/region_oracle.c) is compiled
against the pinned headers and wraps the six symbols with GNU ld `--wrap`.
[`region_abi.adb`](../../tests/buffers/abi/region_abi.adb) reports Ada's own
layout; it never compares against Ada values.

- `cl_buffer_region`: size, alignment, offsets of `origin` and `size`, field
  widths, and a static assertion that C has no padding.
- `cl_buffer_create_type` size/alignment; all ten constants against `cl.h`.
- One call per import. Every `size_t` scalar, origin, region and pitch slot
  carries a distinct value above 32 bits; origin/region/host/pattern pointers
  are checked by identity and alignment; two ordered wait events and a
  writable output event; signed statuses (`-8`, `-13`, `-30`, `-5`) return.

Six new generator tests (95 total) cover signatures, `const` qualifiers,
core membership (1.0/1.1/1.2 suffix and `require` owner), record emission,
fail-closed rejection of five malformed record shapes, and constants.
## Managed API

New public declarations in [`OpenCL.Buffers`](../../src/opencl-buffers.ads)
(all additive; no existing signature changed):

- `type Command_State is (Not_Enqueued, Enqueue_Failed, Completed, Completion_Unknown)`
- `type Command_Step` (13 literals, in validation order)
- `type Command_Result` with `State`, `Rejected_At`, `Validation`,
  `Enqueue_Status` and `Finish_Status`
- `procedure Copy (Queue; Source, Destination; Source_Offset, Destination_Offset, Length; Result; Max_Transfer_Bytes; Budget)`
- `procedure Fill (Queue; Owner; Pattern : aliased in Byte_Array; Offset, Length; Result; Max_Transfer_Bytes; Budget)`

The contract is in the [architecture guide](../architecture.md#managed-buffer-copy-and-fill).
`Fill` uses native `clEnqueueFillBuffer` only and accepts the eight OpenCL
pattern sizes. Arithmetic is on the full-width `Byte_Count`; every range check
is `Offset <= Size` followed by `Length <= Size - Offset`, and the overlap check
compares differences only. Rejections return `Not_Enqueued` without any
enqueue or `Finish`. A rejected enqueue is `Enqueue_Failed` and never reaches
`Finish`. An accepted enqueue is followed by exactly one `clFinish` on the same
queue, and only a successful `Finish` yields `Completed`. Nothing is retried
or resubmitted, and no asynchronous form is introduced.

Overlap detection is deliberately limited to regions of the **same owner**.
Distinct owners aliasing one allocation are left to the runtime, whose status
is preserved in `Enqueue_Status`; no claim is made to detect every alias.

## Deterministic behavior fixture

`buffer_mock` keeps its 50 previous scenarios and adds 60 in
[`device_commands.adb`](../../tests/buffers/mock/device_commands.adb) against
[`buffer_fixture.c`](../../tests/buffers/mock/buffer_fixture.c). The fixture
applies copy and fill effects only on a successful `clFinish` after an
accepted command, aborts on any unexpected enqueue, `Finish`, retain, release
or Raw-only command, and verifies at scenario end that no command or
synchronization is pending.

| Area | Scenarios |
| --- | ---: |
| Fill for each pattern size (1–128 B) at an aligned nonzero offset; independently computed bytes and sentinels | 8 |
| Copy: partial, whole, single-byte ends, same-owner adjacent and backward | 5 |
| Local rejections: closed owners (5), zero length (2), pattern size (3), alignment (2), transfer cap (2), wrapping offsets (3), out of range incl. exact end (5), same-owner overlap (3), context mismatch (4), preserved native metadata failures, malformed response and budget (6); destination bytes unchanged after each | 36 |
| Enqueue rejection, six native codes, copy and fill each: no `Finish`, no change | 6 |
| Accepted then failed `Finish`, four native codes, copy and fill each: `Completion_Unknown`, exact status, no change | 4 |
| Unchanged reference and attachment counts after all statuses | 1 |
| Two concurrent independent callers meeting inside native fill and copy enqueue | 1 |
| **Total** | **60** |

The `Representation` rejection is unreachable on 64-bit `size_t` and is not
counted there. The new fixture passed **20 consecutive runs** locally (and in
the full gate run below); CI repeats it 20 times on each native architecture.

## Mutation and control campaign

The 343 prior mutation/control cases are unchanged and still pass (14 prior
runners). [`qualify_buffer_operation_mutations.py`](../../tools/tests/qualify_buffer_operation_mutations.py)
adds **48** cases: two unmodified controls and 46 mutations, each required to
reach its own named diagnostic (an unrelated failure does not count).

| Required category | Mutations and diagnostic |
| --- | --- |
| Argument forwarding | Copy offsets swapped, length off by one, event output forwarded (fixture); copy/fill offset and pattern forwarding, rect event pointer (oracle) |
| Wrong source or destination | Swapped, source used twice (fixture); copy source/destination swap (oracle) |
| Wrong pattern size or pointer | Halved size and offset pointer (fixture); pattern pointer, size and formal order (oracle) |
| Buffer region layout | Field order, field width, padding, create-type width and value, region pointer (oracle `buffer region …`) |
| Rectangular pitch forwarding | Row/slice formal swap, host pitch swap, origin/region pointers (oracle) |
| Missing range validation | Source, destination, unchecked sum, alignment, pattern size, overlap, zero length |
| Missing context validation | Source context, destination context |
| Completion sequencing | Finish after rejected enqueue, missing Finish, Finish on another queue, automatic resubmission |
| Fabricated success | Completed after failed Finish, dropped Finish status, translated enqueue status, enqueue failure as success |
| Incorrect symbol | Copy, fill and sub-buffer (linker), write-rect bound to read-rect (oracle) |

There are no new fixture-model or instrumentation controls. Total:
**343 + 48 = 391** mutation/control cases. The compatibility fixtures also
gained one test with seven negative controls (promotion from mocks, core
floor, dropped `clFinish`, reassigned witness).

## Compatibility

The linked production surface grows from 37 to **39** direct imports:
`clEnqueueCopyBuffer` (1.0) and `clEnqueueFillBuffer` (1.2). Both are core
OpenCL 1.2 or earlier, so the documented 1.2 loader floor is unchanged and no
2.x/3.x export becomes mandatory. The four other new Raw imports are not
referenced by managed code and are absent from `libopencl_ada.a`; calling them
directly needs a 1.1 export.

- [`baseline.txt`](../../tests/queues/compat/baseline.txt) lists 39 commands;
  `qualify_queue_compat.py` requires exactly that set from `nm`.
- The strict legacy-computation loader exports 39 symbols; the two new ones
  are link-only and abort if called. Its 74-call ledger is unchanged.
- `verify_buffer_loader.py` also checks the system loader for the six new
  commands and `clFinish`.
- `managed-compatibility.tsv`, `managed-native-contract.tsv` and
  `managed-witnesses.tsv` add `Buffers.Copy` (1.0) and `Buffers.Fill` (1.2)
  with `clFinish` and the range/context selectors (160 operations).
- Their profile `buffer-commands` is recorded **`NOT_EXECUTED`** in all six
  retained COMPAT-003 environments: those logs predate the witness. It is also
  deliberately absent from the validator's live-witness allowlists, so a PASS
  claim fails validation until a reviewer updates both the allowlist and the
  observation table from inspected runs. The new results below are recorded
  here only.

## Native results

Local environment: Debian 13 x86-64, AMD Ryzen 9 7945HX, Alire 2.1.1,
GNAT 16.1.0, GPRbuild 26.0.0, GCC 14.2.0, Python 3.13.5, ocl-icd 2.3.3-1.
No AArch64 or OpenCL 1.2 hardware run is claimed locally.

| Witness | PoCL 6.0-6 (isolated Debian extraction, OpenCL 3.0, LLVM 18.1.8) | Oclgrind 21.10-3 (pinned, isolated, OpenCL 1.2) |
| --- | --- | --- |
| Managed fill, all 8 pattern sizes, sentinels | PASS | PASS |
| Managed partial and same-buffer copy | PASS | PASS |
| Six local copy/fill rejections, no device change | PASS | PASS |
| Raw rectangular write, read, copy (origins 7/2/1, 9/0/0, 1/3/2; region 5×3×2; pitches 16/96, 20/100, 12/48) | PASS | PASS |
| Raw sub-buffer parent attachment, offset, aliasing, parent kept alive | PASS (128-byte base alignment) | PASS (128-byte base alignment) |
| Misaligned sub-buffer origin | PASS: `-13`, null handle | **FAIL**: `0`, handle returned |
| Overlapping copy between aliased sub-buffers | PASS: `-8` | **FAIL**: `0` (accepted; synchronized) |
| Same-buffer overlapping copy, native C | `-8` | `-8` |
| Example `opencl_buffer_operations` (checkout + Ada-only stage) | PASS | PASS |

Expected values are computed independently on the CPU (fill repetition,
byte copies, and the rectangular formula `x + y · row + z · slice`);
sentinels outside each region must be unchanged. The native C probe
[`opencl12_buffers.c`](../../tests/qualification/opencl12_buffers.c) repeats
the fill/copy computation and prints the specified versus observed status for
the three overlap/alignment cases, independent of Ada.

**Oclgrind 21.10 deviations.** In the pinned source
([`runtime.cpp` at `5c9a39f`](https://github.com/jrprice/Oclgrind/blob/5c9a39f2f6a6c0d0ab3d09cc4da046d41e09c214/src/runtime/runtime.cpp),
SHA-256 `b62ab92d7ebf1fbee5d45ddf0dcc492a4d8347f824165f65caa1fc541824da50`), `clCreateSubBuffer` never consults the base
alignment, and `clEnqueueCopyBuffer` reports overlap only when
`src_buffer == dst_buffer`. Under `--oclgrind-21.10`, the live test asserts
these exact observed values and prints `FAIL`, so a fix or a different
regression fails the gate; PoCL and every other runtime are held to the
specification. No Ada workaround was added. These are recorded as FAIL, not
NOT_SUPPORTED, and they did not change production code.

### Local execution record

A single sequential run over the final source (all files except this record)
exited 0 at every step and wrote its completion marker:

| Gate | Result |
| --- | --- |
| Input verification, `--check`, `verify_raw_baseline.py` (11 baselines) | PASS |
| Generator tests | 95 (89 prior + 6) PASS |
| Compatibility inventory / fixtures | 160 operations / 11 fixtures PASS |
| Eight system-loader symbol checks | PASS |
| `alr build`; `alr test` with isolated PoCL (all ABI, mock and live suites; queue compatibility ×20, 39 imports, 74-call ledger) | PASS |
| `buffer_mock` 20 consecutive runs (50 + 60 scenarios each) | PASS |
| 15 mutation runners | 391 cases PASS (343 prior + 48 new); 395 `PASS` lines include the 4 non-case lines explained above |
| 14 consumers from checkout and from the Ada-only stage | 28 PASS |
| GNATdoc 26.0.0 public HTML | PASS; 494 warnings, identical to the baseline set |

The pinned Oclgrind gate (`qualify_opencl12.sh`: identity, both native C
probes, ten live harnesses and all 14 consumers twice) passed on an earlier
working tree. After it, the only source changes were generator-emitted
`@field` comments on `Buffer_Region`, the text of one simulator-only summary
line in `region_live.adb`, and named associations in the ABI driver. None
changes a declaration or simulator behavior. Hosted CI runs the simulator gate
on the exact PR commit on both architectures.

## Commands

```sh
python3 tools/generate_bindings.py --verify-inputs && python3 tools/generate_bindings.py --check
PYTHONPATH=tools python3 -m unittest discover -s tools/tests
python3 tools/tests/validate_managed_compatibility.py && python3 tools/tests/qualify_compatibility_inventory.py -v
python3 tools/tests/verify_raw_baseline.py
OCL_ICD_VENDORS=/path/to/pocl.icd alr test   # ABI, mock and live buffers; queue compat x20
for i in $(seq 20); do ./tests/buffers/bin/buffer_mock || exit; done
python3 tools/tests/qualify_buffer_operation_mutations.py
sh tools/tests/qualify_consumer.sh && sh tools/tests/qualify_opencl12.sh
```

## Remaining limitations

- Managed sub-buffers, managed rectangular transfers and asynchronous
  copy/fill are deferred. Raw callers own sub-buffer references and storage.
- Overlap between distinct owners that alias one allocation is not detected
  locally; Oclgrind 21.10 does not detect it either.
- `Finish` waits for all earlier work on the queue and cannot time out. After
  `Completion_Unknown`, the caller must resynchronize before reusing bytes.
- `Representation` rejection is not reachable on the 64-bit qualification
  targets.
- Simulator results are not conformance or hardware evidence. No AArch64 run
  is claimed locally; native AArch64 PoCL and simulator results come only from
  hosted CI.
- The managed-compatibility observation table is intentionally not promoted
  for `buffer-commands` in this change.

## OPENCL-015-R1

Hosted CI run 50693356353 on `a2bf34a` (tree `a2152d0`) passed every
substantive step on both native jobs, `Ada 2022 / PoCL` and
`Ada 2022 / PoCL (AArch64)`. Both jobs failed only the final
`Check integrated patch whitespace` step (`git diff --check` against base
`b8d2cdd`):

- `tests/buffers/live/region_live.adb:359: new blank line at EOF.`
- `tests/buffers/mock/device_commands.adb:485: new blank line at EOF.`

Correction commit `077a798` (tree `16d3f0e`) only removes the trailing
blank line from each file, leaving exactly one terminating newline. The diff
against `a2bf34a` is two deleted empty lines; there are no functional, API,
ABI, generator or workflow changes, and the whitespace gate is unchanged.
The local execution record above and the substantive hosted results for
`a2bf34a` still apply, so the local campaign was not rerun.

`git diff --check`, `git diff --cached --check` and
`git diff --check origin/main HEAD` exit 0. The branch is based on current
`main` (`b8d2cdd`), so the prospective merge tree is `16d3f0e`, and
`git diff --check` from `main` to that tree also exits 0. This note is
documentation only and is committed separately.
