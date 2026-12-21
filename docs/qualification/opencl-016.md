# OPENCL-016 — Generated buffer mapping and managed mapped-memory lifetime

## Scope

- Two generated Raw commands, `clEnqueueMapBuffer` and
  `clEnqueueUnmapMemObject`, with `cl_map_flags` and seven constants.
- A limited managed owner, `OpenCL.Buffers.Mapping.Mapped_Region`, for
  bounded host access to one **blocking** buffer mapping, with independent
  native references and an explicit unmap state machine.
- **Out of scope:** nonblocking managed mapping, image and SVM mapping,
  unrestricted persistent host pointers, managed sub-buffers, workers,
  cancellation and production timeouts. No OpenCL 2.x/3.x dependency is
  introduced. No zero-copy, pinned-memory or performance claim is made.

PR #15 (OPENCL-DOC-002, the pending documentation PR) is not incorporated. No
crate version, tag, Pages deployment or Alire publication is part of this
change.

## Baseline

`origin/main` after [PR #19](https://github.com/zackboll/opencl_ada/pull/19)
(OPENCL-015, merged 2026-12-21T00:50:32Z): commit
`13822f2986d9318a7d9ec2e6aec35c31e9da6a77`, tree
`48ae4b22d49451a8e003bba97d506ed634ea5ae2`. PR #19 head `f5b6fdf` is the
OPENCL-015-R1 correction recorded in [opencl-015.md](opencl-015.md). The
branch `feature/opencl-016-buffer-mapping` and its worktree were created from
that commit.

All baseline gates were rerun on an exact `git archive` of that tree with the
isolated PoCL 6.0-6 ICD: input verification, generator tests, `--check`, the
compatibility inventory and fixtures, the eight system-loader checks,
`alr build`, `alr test` and all 15 mutation runners. All 30 steps exited 0.

| Inventory | Expected | Observed |
| --- | ---: | ---: |
| Raw commands | 48 | 48 |
| Cumulative OpenCL 1.2 commands | 47/89 | 47/89 |
| Registry types / constants | 50 / 165 | 50 / 165 |
| Synthesized declarations | 12 | 12 |
| Mandatory direct imports | 39 | 39 (`nm` on `libopencl_ada.a` = `baseline.txt`) |
| Generator tests | 95 | 95 |
| Managed compatibility operations / fixtures | 160 / 11 | 160 / 11 |
| Mutation/control cases | 391 | 391 (395 `PASS` lines; the 4 non-case lines are explained in opencl-015.md) |
| Independent Alire consumers | 14 | 14 |

## Specification audit

Sources are pinned to OpenCL-Docs `v3.1.2`
(`219be24fc8947c68ee45b4d25b55a92b8f799f29`), the commit already pinned for
`cl.xml`:
[`api/opencl_runtime_layer.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
(SHA-256 `ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166`) and
[`config/footnotes.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/config/footnotes.asciidoc)
(SHA-256 `3c8395720c32eae52c541b24b270dcae852ae8bdf97a3ae4b7d7ea348bd833d3`).
Line numbers (L) refer to the runtime layer file unless noted.

| Topic | Specification | Binding rule |
| --- | --- | --- |
| Blocking map | "Mapping Buffer Objects", L1708–1711: with `CL_TRUE` the call returns only once the region is mapped "and the application can access the contents". | Only `CL_TRUE`; access permitted on return. |
| Nonblocking map | L1713–1719: the pointer "cannot be used until the map command has completed". | Out of scope; repeated in the Raw doc. |
| Success/failure form | L1753–1754: success returns a pointer and `CL_SUCCESS`; otherwise "a `NULL` pointer" with an error code. | Any other pairing, or an unwritten status, is `Inconsistent`; never adopted. |
| Errors | L1755–1800 (`CL_INVALID_VALUE` for range, zero size or flags; `CL_MAP_FAILURE`; `CL_INVALID_OPERATION` for host-access flags and overlapping write maps). | Exact `errcode_ret` in `Map_Status`. |
| Region size | L1802–1804: at least _size_ bytes; access outside is undefined. | `Read`/`Write` bounded by the requested length. |
| Read access | Map flags table, L1824–1832 (`CL_MAP_READ`: latest bits on completion). | `Read_Only`, `Read_Write` permit `Read`. |
| Write access | L1833–1841 (`CL_MAP_WRITE`). | `Write_Only`, `Read_Write` permit `Write`. |
| Write-invalidate | L1842–1854: contents "are to be discarded"; latest bits not guaranteed. | `Read` refused for `Write_Invalidate`. |
| Flag combinations | L1856–1857: `CL_MAP_READ` or `CL_MAP_WRITE` and `CL_MAP_WRITE_INVALIDATE_REGION` "are mutually exclusive". | Exactly four masks accepted, before any native call. |
| Unmap pointer | "Unmapping Mapped Memory Objects", L6358–6359, L6410 (`CL_INVALID_VALUE` for a foreign pointer). | Exact address stored and forwarded unchanged. |
| When access stops | L6381–6382: host accesses through the pointer "are considered to be complete". | Access ends on any acceptance, before `Unmap` returns. |
| Acceptance vs completion | L6373–6377 (event identifies the command); L6397–6398 (status of the call). | `Unmap` reports acceptance; `Synchronize` completion. |
| Map count | L6384–6390; query table L6698 with footnote `fn-map-count-usage` (footnotes L81–85): "immediately stale … unsuitable for general use … for debugging". | `Mem_Map_Count` used for debug observations only. |
| Synchronization | L6392–6393 (map is a synchronization point); `clFinish`, L14650–14652. | `Synchronize` is one `clFinish`, then one status query. |
| Status meaning | Event objects, L12419–12428: `CL_COMPLETE` is success; negative is abnormal termination. | Query alone never authorizes cleanup; negative is `Failed`. |
| Buffer lifetime | `clReleaseMemObject`, L5914–5919. | Region holds its own retained reference; released only after a proven unmap. |
| Queue lifetime | `clReleaseCommandQueue`, L355–365 (deletion after commands finish; implicit flush). | Region holds its own retained queue for the unmap and recovery `clFinish`. |
| Implicit flush | `clFlush`, L14605–14616: blocking maps flush implicitly. | No explicit `clFlush`. |
| Aliasing | "Accessing Mapped Regions", L6430–6462 (sub-buffer and parent overlap; overlapping write maps are `CL_INVALID_OPERATION`; no command may use a write-mapped object or write a read-mapped one before unmap). | Documented caller obligation; not detected across owners. |
| After unmap | L6468–6469: access through an unmapped pointer is undefined. | Address cleared on acceptance; never exposed. |

**Derived recovery rules.** A rejected unmap with no event created no command
(L6375–6377), so the mapping and host access remain and an explicit retry is
valid. An accepted unmap is never resubmitted, since resubmission could unmap
a later mapping at the same address. A failed `clFinish` or status query
proves nothing, so every resource is kept and `Synchronize` may be repeated.
A negative unmap status, a nonterminal status after a successful `clFinish`,
or acceptance without an event leaves the mapping state unknown. No specified
operation proves such a mapping ended (map count is debug-only), so the
buffer reference is deliberately abandoned.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 48 | **50** |
| Cumulative OpenCL 1.2 commands | 47/89 (52.8%) | **49/89 (55.1%)** |
| Per-feature 1.0 / 1.1 / 1.2 generated | 40 / 4 / 3 | 42 / 4 / 3 |
| Types / constants generated | 50 / 165 | 51 / 172 |
| Synthesized declarations | 12 | 12 |

New type `cl_map_flags` (`Map_Flags`, a distinct `Unsigned_64` bitfield).
New constants: `CL_MAP_READ`, `CL_MAP_WRITE` (1.0),
`CL_MAP_WRITE_INVALIDATE_REGION` (1.2), `CL_MEM_MAP_COUNT`, `CL_MAP_FAILURE`,
`CL_COMMAND_MAP_BUFFER` and `CL_COMMAND_UNMAP_MEM_OBJECT`. `CL_INVALID_VALUE`,
`CL_INVALID_OPERATION`, `CL_MEM_OBJECT_ALLOCATION_FAILURE`,
`CL_MISALIGNED_SUB_BUFFER_OFFSET` and
`CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST`, the other specified mapping
errors, were already generated.

`clEnqueueMapBuffer` is the first command with a pointer result. The lowering
previously rejected every pointer result. A new reviewed policy set,
`POINTER_RESULTS`, admits exactly an unqualified `void *` result for listed
commands and renders it as `System.Address`. `const void *`, typed and
double-pointer results stay `Unsupported`, as does every unlisted command,
including `clEnqueueMapImage`. A stale entry for an unselected command is a
`RegistryError`. Two reviewed formal names avoid hiding the new subtype mark
(`map_flags` becomes `Flags`, and the unmap `memobj` becomes `Memory`).

Four new generator tests (99 total) cover both signatures, their `const`
qualifiers and core membership, the narrowness of the pointer-result
exception, and the flag type and constants (including 1.2 membership of
`CL_MAP_WRITE_INVALIDATE_REGION`). `verify_raw_baseline.py` now also protects
the OPENCL-015 baseline (12 baselines in total); every earlier Raw declaration,
coverage identity, pin and the license are unchanged. Generation is
idempotent, and generated Ada was never edited by hand.

### Independent C/Ada ABI probes

[`map_oracle.c`](../../tests/buffers/abi/map_oracle.c) is compiled against
the pinned headers and wraps both symbols with GNU ld `--wrap`; a
`_Static_assert` requires each wrapper type to equal the exact `cl.h`
prototype. [`map_abi.adb`](../../tests/buffers/abi/map_abi.adb) reports Ada's
own layouts and makes four calls:

- `Map_Flags` and `System.Address` size and alignment against
  `cl_map_flags` and `void *`; all seven constants against `cl.h`.
- A blocking map whose flags carry bit 62 with `READ|WRITE`, offset and size
  above 32 bits, two ordered wait events, writable event and status outputs;
  the returned pointer is checked by identity.
- A nonblocking write-invalidate map with null event arguments returning
  null with `CL_MAP_FAILURE` (`-12`); a map with a null status pointer.
- An unmap of the exact returned pointer with two wait events and a writable
  output event, returning the signed status `-30`.

## Managed API

New package [`OpenCL.Buffers.Mapping`](../../src/opencl-buffers-mapping.ads)
(all additive; no existing declaration changed):

- `type Mapped_Region is limited private` (controlled).
- `type Map_Mode is (Read_Only, Write_Only, Read_Write, Write_Invalidate)`,
  `subtype Map_Mask is Raw.Map_Flags`.
- `type Region_State is (Empty, Mapped, Unmap_Pending, Unmapped, Failed, Cleanup_Debt)`.
- `type Limits` (`Max_Map_Bytes`, `Max_Access_Bytes`, `Information`) and
  defaults of one MiB.
- `Map_Step`, `Map_State`, `Map_Result`, `Unmap_State`, `Unmap_Result`,
  `Synchronization_Result`, `Cleanup_Result`, `Status_Report`.
- `procedure Map (Region; Queue; Owner; Offset, Length; Mode; Result; Budget)`
  and an overload taking `Flags : Map_Mask`.
- `Is_Mapped`, `Length`, `Access_Mode`, `State`, `Status` (local only).
- `procedure Read (Region; Offset; Into : in out Byte_Array; Result)` and
  `procedure Write (Region; Offset; From : Byte_Array; Result)`.
- `procedure Unmap (Region; Result)`, `procedure Synchronize (Region; Result; Budget)`,
  `procedure Close (Region; Result)`.

The contract and state machine are in the [architecture guide](../architecture.md#managed-mapped-regions).

### Ownership guarantees

- Each region retains the buffer and then the queue before mapping, and
  stores only those owned native handles. It never stores an Ada access to
  the original owners, which may be closed or finalized while the region
  remains fully usable (qualified in the fixture and live).
- A failed retain rolls back; a failed rollback leaves exactly that reference
  as `Cleanup_Debt`, retried by `Close`.
- The buffer and queue references are released only after a proven unmap
  (`Unmapped`), or after a specified map failure. If the mapping state is
  unknown, the buffer reference is deliberately abandoned. An unresolved
  `Unmap_Pending` or `Mapped` region at finalization abandons every reference.
- Host access ends when the unmap is accepted; the address is cleared before
  `Unmap` returns and is never exposed through the API.
- An accepted unmap is never resubmitted; a rejected one is retried only by
  an explicit `Unmap` call. A failed `clFinish` or status query is
  recoverable by calling `Synchronize` again.
- Enqueue, `clFinish`, status-query and command outcomes are reported in
  separate fields with exact native statuses.
- Finalization contains exceptions and may block in `clFinish`.

## Deterministic behavior fixture

A new `map` mode of the buffer tests,
[`buffer_map.adb`](../../tests/buffers/map/buffer_map.adb) with
[`map_fixture.c`](../../tests/buffers/map/map_fixture.c), wraps only the
OpenCL calls the region and its setup may make; any other import fails to
link. The fixture:

- places mapped storage on private pages that end at a `PROT_NONE` guard
  page; read-only maps are `PROT_READ`, and an accepted unmap makes the pages
  `PROT_NONE` before returning. A `SIGSEGV`/`SIGBUS` handler names the fault:
  host access after unmap acceptance, write to a read-only mapping, access
  outside the region, or access to an unadopted (contradictory) mapping;
- counts buffer, queue and event references exactly, and aborts on a
  **premature release**: any release of a buffer or queue while its unmap is
  unresolved, or of a last reference a mapping still needs;
- applies unmap effects only when `clFinish` completes the queue; aborts on
  duplicate or unexpected unmap submissions, maps without independent
  references, nonblocking managed maps, wrong flags, offsets or lengths, and
  invalid flags, out-of-range regions or context mismatch reaching native
  code. It also aborts on any `CL_MEM_MAP_COUNT` query by the binding;
- at each session end, requires every expected call to have happened and no
  leaked event, buffer, queue or context reference. Deliberately abandoned
  references are acknowledged by the test only after it has asserted the
  abandonment.

| Area | Scenarios |
| --- | ---: |
| Read-only (exact bytes, write refused, native map count 1 → 0), write-only, whole-buffer read/write, write-invalidate; each with sentinels | 4 |
| Host access: out-of-range and wrapping offsets, empty, access limit, after unmap, empty owner | 1 |
| Local rejections: closed owners; six invalid masks; zero and unrepresentable lengths; map limits; six out-of-range or wrapping ranges; preserved metadata failures; context mismatch both ways; occupied destination | 4 |
| Retain failures (buffer, queue), rollback, failed rollback as debt | 1 |
| Five native map failures with exact status and full rollback | 1 |
| Success with null, failure with an address, unwritten status: never adopted; buffer abandoned | 1 |
| Region survives explicit closure, and scope finalization, of the buffer, queue and context owners | 2 |
| Rejected unmap (still `Mapped`, explicit retry); accepted unmap ends access, never resubmitted, `Close` refuses; failed `Finish` and failed query recovered | 2 |
| Failed unmap command; nonterminal status after `Finish`; acceptance without an event; failure with an unexpected event | 3 |
| Three release failures as per-reference debt, each retried exactly once | 1 |
| Finalization: complete cleanup; unresolved after failed `Finish`; rejected unmap; exception inside native `clFinish` contained | 4 |
| Two independent owners on separate tasks meeting inside native map | 1 |
| **Total** | **25** |

The suite passed **20 consecutive runs** locally (and within the full gate
run below); CI repeats it 20 times on each native architecture. The 50 + 60
prior `buffer_mock` scenarios are unchanged.

## Mutation and control campaign

The 391 prior mutation/control cases are unchanged and still pass.
[`qualify_buffer_mapping_mutations.py`](../../tools/tests/qualify_buffer_mapping_mutations.py)
adds **46** cases: two unmodified controls and 44 mutations, each required to
reach its own named diagnostic (an unrelated failure does not count).

| Required category | Mutations (diagnostic source) |
| --- | --- |
| Wrong mapping flags | Mask altered; `Read_Write` mapped as write-only (fixture); flag value, width and high bits (oracle) |
| Wrong offsets or lengths | Offset and length altered (fixture); swapped in the call and in the formal order (oracle) |
| Truncated native size | `Size` formal narrowed to `UInt` (oracle) |
| Incorrect pointer representation | Map result narrowed to `Unsigned_32` (oracle) |
| Incorrect pointer forwarded to unmap | Address + 1 (oracle and fixture) |
| Missing access permission checks | Read check, write check (assertion; guard-page fault) |
| Missing bounds checks | Host bounds, unchecked host sum, access limit, buffer range, unchecked range sum, context, invalid masks, write-invalidate combinations |
| Missing retains | Buffer retain, queue retain, rollback of a failed retain |
| Premature reference release | Buffer or queue released on acceptance; `Close` of an unresolved unmap; buffer released while the mapping state is unknown; finalization cleanup after an unresolved `Finish` |
| Host access after unmap acceptance | Address kept and state check relaxed (guard-page fault) |
| Duplicate unmap submission | Resubmission from `Unmap_Pending`; automatic retry after rejection |
| Failed synchronization treated as success | Failed `Finish` ignored; failed unmap command treated as unmapped; status query without `Finish` |
| Premature cleanup | Contradictory map adopted; exception escaping finalization; nonblocking managed map |
| Incorrect import symbol | Map and unmap symbols (linker); event and status outputs not forwarded (oracle) |

Total: **391 + 46 = 437** mutation/control cases. The compatibility fixtures
also gained one test with eight negative controls (core floor, two dropped
retains, a dropped `clFinish`, a reassigned witness, dropped operations and
two promotion attempts).

## Compatibility

The linked production surface grows from 39 to **41** direct imports:
`clEnqueueMapBuffer` and `clEnqueueUnmapMemObject`, both core 1.0. The
documented OpenCL 1.2 loader floor is unchanged and no 2.x/3.x export
becomes mandatory. `Write_Invalidate` passes a core 1.2 flag value; the
managed baseline already targets 1.2 devices.

- [`baseline.txt`](../../tests/queues/compat/baseline.txt) lists 41
  commands; `qualify_queue_compat.py` requires exactly that set from `nm`.
- The strict legacy-computation loader exports 41 symbols; the two new ones
  are link-only and abort if called. Its 74-call ledger is unchanged.
- `verify_buffer_loader.py` also checks the system loader for both mapping
  commands and for the event and queue calls the region uses.
- `managed-compatibility.tsv`, `managed-native-contract.tsv` and
  `managed-witnesses.tsv` add the 13 `Buffers.Mapping` operations (173
  total), all core 1.0, under a new `buffer-mapping` profile.
- That profile is recorded **`NOT_EXECUTED`** in all six retained COMPAT-003
  environments, because those logs predate the witness. It is deliberately
  absent from the validator's live-witness allowlists, so a PASS claim fails
  validation until a reviewer updates both from inspected runs. Historical
  observations and compatibility claims are unchanged.

## Native results

Local environment: Debian 13 x86-64, AMD Ryzen 9 7945HX, Alire 2.1.1,
GNAT 14.2.0 toolchain (`gnatls` 14.2.0, GCC 14.2.0), GPRbuild Pro 18.0w,
Python 3.13.5, ocl-icd 2.3.3-1. No AArch64 or OpenCL 1.2 hardware run is
claimed locally; native AArch64 results come only from hosted CI.

| Witness | PoCL 6.0-6 (isolated Debian extraction, OpenCL 3.0, LLVM 18.1.8) | Oclgrind 21.10-3 (pinned, isolated, OpenCL 1.2) |
| --- | --- | --- |
| Read-only map: exact 24 bytes at offset 17; `Write` refused locally | PASS | PASS |
| Write-only and read/write maps, unmap, blocking readback, sentinels | PASS | PASS |
| Write-invalidate map fully overwritten, sentinels | PASS | PASS |
| Kernel consumes mapped writes; 80 results and 16 sentinels read through a read-only map | PASS | PASS |
| Region read, written, unmapped and closed after buffer, queue and context owners closed | PASS | PASS |
| Region survives scope finalization of its owners; its own finalization unmaps and releases | PASS | PASS |
| `CL_MEM_MAP_COUNT` while mapped / after unmap / mapped after owners closed (debug only) | 1 / 0 / 1 | **0 / 0 / 0** |
| Native C: map, write-invalidate, unmap computation (`opencl12_mapping.c`) | PASS | PASS |
| Native C: `READ\|WRITE_INVALIDATE` map (specified `-30`, null) | 0, non-null | 0, non-null |
| Native C: out-of-range map (specified `-30`, null) | `-30`, null | `-30`, null |
| Native C: unmap of a foreign pointer (specified `-30`) | `-30` | **0** |
| Example `opencl_buffer_mapping` (checkout and Ada-only stage) | PASS | PASS |

Expected bytes are computed independently on the host; sentinels outside
every mapped or kernel-written region must be unchanged. The live harness is
[`map_live.adb`](../../tests/buffers/live/map_live.adb), run from
`buffer_live` on both runtimes; it observes but never asserts the map count.

**Recorded runtime deviations (observations, not managed failures).** Both
runtimes accept the mutually exclusive `CL_MAP_READ | CL_MAP_WRITE_INVALIDATE_REGION`
mask with `CL_SUCCESS`, contrary to L1766 and L1856–1857. This is why the
binding rejects every combination locally before native submission. In the
pinned Oclgrind source
([`runtime.cpp` at `5c9a39f`](https://github.com/jrprice/Oclgrind/blob/5c9a39f2f6a6c0d0ab3d09cc4da046d41e09c214/src/runtime/runtime.cpp),
SHA-256 `b62ab92d7ebf1fbee5d45ddf0dcc492a4d8347f824165f65caa1fc541824da50`),
`CL_MEM_MAP_COUNT` always returns 0 (L2028–2031), and
`clEnqueueUnmapMemObject` checks only that `mapped_ptr` is non-null
(L4848–4851), so a foreign pointer is accepted. The managed region never
forwards a foreign pointer and never consults the map count, so neither
deviation changes production behavior. The native C probe prints the
specified versus observed values and does not assert them; no Ada
workaround was added.

### Local execution record

A single sequential run over the final source (all files except this record)
exited 0 at every one of its 36 steps and wrote its completion marker:

| Gate | Result |
| --- | --- |
| Input verification, `--check`, `verify_raw_baseline.py` (12 baselines) | PASS |
| Generator tests | 99 (95 prior + 4) PASS |
| Compatibility inventory / fixtures | 173 operations / 12 fixtures PASS |
| Eight system-loader symbol checks | PASS |
| `alr build`; `alr test` with isolated PoCL (all ABI, mock, map and live suites; queue compatibility ×20, 41 imports, 74-call ledger) | PASS |
| `buffer_mock` and `buffer_map` 20 consecutive runs each | PASS |
| 16 mutation runners | 437 cases PASS (391 prior + 46 new); 441 `PASS` lines include the 4 non-case lines explained in opencl-015.md |
| 15 consumers from the checkout and from the Ada-only stage | 30 PASS |
| GNATdoc 26.0.0 public HTML (incl. the new mapping checks) | PASS; 494 warnings, the baseline count, none in the new package |

The documentation workflow was then run on the committed revision: two site
builds (`tools/site/build.py`, the second with `PYTHONHASHSEED=8675309`) were
byte-for-byte identical, and `tools/site/qualify.py --negative-controls`
passed (25 HTML pages, 21 public API pages, 15 examples; six negative
controls rejected). This required classifying `OpenCL.Buffers.Mapping` in the
site's API grouping and registering its contract phrases, both in
`tools/site/`. Neither file affects any gate above. Pages were not deployed.

The pinned Oclgrind gate (`qualify_opencl12.sh`: identity, the three native C
probes, ten live harnesses including mapping, and all 15 consumers twice)
passed on the final source; its native mapping observations are recorded in
the table above. Hosted CI runs the same gates on the exact PR commit on
x86-64 and AArch64.

## Commands

```sh
python3 tools/generate_bindings.py --verify-inputs && python3 tools/generate_bindings.py --check
PYTHONPATH=tools python3 -m unittest discover -s tools/tests
python3 tools/tests/validate_managed_compatibility.py && python3 tools/tests/qualify_compatibility_inventory.py -v
python3 tools/tests/verify_raw_baseline.py && python3 tools/tests/verify_buffer_loader.py
OCL_ICD_VENDORS=/path/to/pocl.icd alr test   # ABI, mock, map and live buffers; queue compat x20
for i in $(seq 20); do ./tests/buffers/bin/buffer_map || exit; done
python3 tools/tests/qualify_buffer_mapping_mutations.py
sh tools/tests/qualify_consumer.sh && sh tools/tests/qualify_opencl12.sh
```

## Remaining limitations

- Only blocking managed mapping is provided. Nonblocking managed mapping,
  image and SVM mapping, persistent host pointers, managed sub-buffers,
  workers, cancellation and production timeouts are out of scope.
- Mapping is not claimed to be zero-copy, pinned, or faster than
  `Buffers.Read`/`Write`; every `Read` and `Write` copies through Ada arrays.
- `Map` blocks until the region is accessible; `Synchronize` and finalization
  call `clFinish`, which waits for all earlier work on the queue and can block
  indefinitely. There is no timeout or cancellation.
- A failed unmap command, a nonterminal status after `clFinish`, an unmap
  accepted without an event, or a contradictory map response leaves the
  mapping state unknown: the buffer reference (and, at finalization, every
  unresolved reference) is deliberately leaked rather than released.
- Conflicting device commands, overlapping maps and aliasing through
  sub-buffers or other owners are not detected; the caller must order them
  as the specification requires. Both qualified runtimes accept an invalid
  flag combination natively, and Oclgrind accepts a foreign unmap pointer;
  the binding never relies on either check.
- `CL_MEM_MAP_COUNT` is a stale debugging observation and is reported as 0
  by Oclgrind 21.10.
- Simulator results are not conformance or hardware evidence. No AArch64 run
  is claimed locally; native AArch64 PoCL and simulator results come only from
  hosted CI.
- The managed-compatibility observation table is intentionally not promoted
  for `buffer-mapping` in this change.
