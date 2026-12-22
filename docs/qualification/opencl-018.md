# OPENCL-018 — Generated image copy/fill bindings and managed buffer/image interoperability

## Scope

- Four generated Raw commands: `clEnqueueCopyImage`,
  `clEnqueueCopyImageToBuffer`, `clEnqueueCopyBufferToImage` (core 1.0) and
  `clEnqueueFillImage` (core 1.2), with five constants.
- An additive child package, `OpenCL.Images.Operations`: synchronous `Copy`,
  typed `Fill`, `Copy_To_Buffer` and `Copy_From_Buffer` for managed 2D images
  in the four reviewed formats. No existing owner representation changed.
- **Out of scope:** managed 1D, 3D and array images, image mapping,
  asynchronous or pitched operations, image kernel arguments, samplers,
  conversions, zero-copy or graphics interoperability, new 2.x/3.x imports,
  Windows and macOS, releases and documentation-enhancer work.

## Baseline

The task named the reviewed PR #21 head
`30125a91dafe63105aae116c9adb25f5a50799fc`. PR #21 had already merged
(2026-12-22T02:04:04Z) as `494a6636f69e8b99fc833fe54077dc65e1ac926b`, whose
tree `93ae9f1387a8b23b774ffd039d9b040d479cbe5d` equals the tree of `30125a9`.
The branch `feature/opencl-018-image-operations` was therefore created from
that `origin/main` commit in the separate worktree `opencl_ada-018`. The
OPENCL-017 worktree and branch were not modified.

Re-measured on the baseline before any change: 57 Raw commands, 56 registry
types, 233 constants, 12 synthesized declarations, 56/89 cumulative OpenCL 1.2
commands, 46 mandatory imports, 104 generator tests, 191 managed operations
and 16 consumers. All matched the expected values.

## Specification audit

Pinned to OpenCL-Docs `v3.1.2`
(`219be24fc8947c68ee45b4d25b55a92b8f799f29`). "R" is
[`api/opencl_runtime_layer.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
(SHA-256 `ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166`),
"E" is
[`env/image_addressing_and_filtering.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/env/image_addressing_and_filtering.asciidoc)
(SHA-256 `807c8ae57d63275672435f101270b216d0969a9437c97afced0433544e3f5f4c`)
and "C" is
[`api/appendix_c.asciidoc`](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/appendix_c.asciidoc)
(SHA-256 `f3c0e835bae38f1546f2fc2875f6d8faf856e66ba60649b5c08eeca99f89e53a`).

| Topic | Normative text | Binding rule |
| --- | --- | --- |
| Copy format compatibility | R L3907-3910: the exact same image format. R L3932-3933: `CL_IMAGE_FORMAT_MISMATCH`. | Native order and data type must be equal; no conversion. |
| Context requirements | R L3842-3843, L3925-3928, L3989-3990, L4115-4116, L4190-4191, L4250-4251, L4327-4328. | Queue, source and destination contexts are compared before enqueue. |
| 2D origin and region | R L3844-3885, L4003-4027: third origin 0, third region 1, no zero region value. | Origin `(X, Y, 0)`, region `(Width, Height, 1)`. |
| Out of bounds | R L3938-3939, L4071, L4200-4201, L4337-4338: `CL_INVALID_VALUE`. | Checked locally by subtraction. |
| Same-image overlap | R L3957-3958: `CL_MEM_COPY_OVERLAP`. | Rejected locally. |
| Packed buffer layout | R L4144-4154, L4302-4311: width x height x bytes per element from the byte offset. | No padding, staging or pitch. |
| Buffer offset alignment | No rule for the copy's byte offset. R L4211-4216, L4348-4353: a **sub-buffer's** origin must meet `CL_DEVICE_MEM_BASE_ADDR_ALIGN`. | No offset alignment is imposed; managed buffers are never sub-buffers. |
| Fill color | R L3992-4002: four floats unless the data type is an unnormalized integer type, then four signed or unsigned integers. | `Unsigned_Color` for `UNSIGNED_INT8`; `Float_Color` for `UNORM_INT8` and `FLOAT`, including `CL_R`. |
| Integer narrowing | E L1062-1115 states clamping for kernel image **write instructions**; the fill section says only "converted". | No restriction imposed; portable range documented. |
| Normalized conversion | E L840-877: saturate, scale by 255, preferred round-to-nearest-even with 0.6 tolerance; infinity and NaN implementation-defined (stated for write instructions). | No host conversion. Tests use exact products of 255. |
| Fill color lifetime | R L1615-1616 allows reuse of a **buffer** pattern on return; no such text for `fill_color`. | A private copy lives until `clFinish` returns; see [fill color lifetime](#fill-color-lifetime-assumption). |
| Events | R L3886-3905, L4028-4047: wait list reusable on return; event optional. | Null wait list and null event. |
| Ordering and completion | R L14381-14386: no order guarantee on out-of-order queues. R L14638-14654: `clFinish` waits for all previously queued commands. | One `clFinish` after an accepted enqueue; callers order earlier conflicting work. |
| Kernel access flags | R L3912-3915, L4049-4052, L4176-4179, L4313-4316: ignored by these commands. | Any managed access mode is accepted. |
| Optional image support | R L3961-3962, L4090-4091, L4227-4228, L4364-4365: `CL_INVALID_OPERATION` without image support. | A capability, not a version; native status preserved. |
| Host alignment | C L84-97 covers pointers for read/write and similar transfers. | Not applicable to the three copy commands; the managed color types are 16-byte aligned. |

## Fill color lifetime assumption

**What the binding does.** Each `Fill` overload passes `clEnqueueFillImage` the
address of a private copy of the color that lives until `Fill` returns, which is
after `clFinish` has returned. When `clFinish` succeeds, the command completed
while the copy was live and nothing further is assumed.

**What is assumed.** When `clFinish` fails (`Completion_Unknown`), the command
may still be pending after the copy is gone. The binding assumes the runtime
finished reading `fill_color` before `clEnqueueFillImage` returned.

**No normative guarantee.** The pinned specification states that the pattern of
`clEnqueueFillBuffer` may be reused or freed when the call returns (R
L1615-1616). Its `clEnqueueFillImage` text (R L3975-4101) says nothing about the
lifetime of `fill_color`.

**Supporting implementation evidence.** The Khronos C++ wrapper makes the same
assumption. In OpenCL-CLHPP `v2026.05.29`
(`5661a0efc215b1e05d3b90315c64f670101fdbde`),
[`CommandQueue::enqueueFillImage`](https://github.com/KhronosGroup/OpenCL-CLHPP/blob/5661a0efc215b1e05d3b90315c64f670101fdbde/include/CL/opencl.hpp#L8610-L8639)
takes `T fillColor` by value, passes its address to `clEnqueueFillImage` and
returns without waiting for completion. The event is optional, so the parameter
can go out of scope while the command is still pending. Separately, the pinned
Oclgrind 21.10 source reads `fill_color` during the enqueue call to build the
converted pixel. These are implementation behavior, **not** a specification
guarantee, and they do not cover every runtime.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 57 | **61** |
| Cumulative OpenCL 1.2 commands | 56/89 (62.9%) | **60/89 (67.4%)** |
| Per-feature 1.0 / 1.1 / 1.2 generated | 48 / 4 / 4 | 51 / 4 / 5 |
| Types / constants generated | 56 / 233 | 56 / 238 |
| Synthesized declarations | 12 | 12 |
| Mandatory direct imports | 46 | **50** |

New constants: `Image_Format_Mismatch` and the four image command types. All
other required status values already existed. No new lowering rule was
needed. Generated Ada was not edited by hand; pins and license are unchanged.
`verify_raw_baseline.py` now also protects the OPENCL-017-R1 baseline (14
baselines).

## Managed API

[`OpenCL.Images.Operations`](../../src/opencl-images-operations.ads) declares
`Color_Channel`, `Unsigned_Color`, `Float_Color`, `Command_State`,
`Command_Step`, `Command_Result`, `Copy`, two `Fill` overloads,
`Copy_To_Buffer` and `Copy_From_Buffer`. The contract, validation order and
fill-color rules are in the
[architecture guide](../architecture.md#managed-image-operations).

## Verification design

### Independent C/Ada ABI oracle

The existing [`image_oracle.c`](../../tests/images/abi/image_oracle.c) now
wraps eleven symbols. `_Static_assert` requires each wrapper type to equal the
`cl.h` prototype. It checks, for the four new commands: handle and argument
order, three origins/region arrays with distinct values above 2^62, byte
offsets above 2^62, wait-list and writable event forwarding, null
dependencies, signed statuses, both fill-color layouts against `cl_uint4` and
`cl_float4` (size, alignment, component offsets and values) and the status and
command-type constants. Real loader exports are checked separately by
[`verify_image_loader.py`](../../tools/tests/verify_image_loader.py).

### Deterministic fixture

[`tests/image_operations`](../../tests/image_operations) wraps all 50
production imports. Unexpected calls abort, including host transfers, pattern
fills, maps and retains. Each operation's native calls are compared as an
exact ledger, including queries, the one command, Finish and any release.
`__gnat_malloc` is wrapped to reject allocation inside an operation. The ledger
and allocation checks apply to the sequential scenarios, not to the concurrent
one (see [concurrency coverage](#concurrency-coverage)). A
command's bytes change only on a successful `clFinish`. It runs 26 scenarios:
copies and both buffer directions in all four formats, same-image adjacency
and overlap, typed fills, closed owners, empty and wrapping regions, byte-count
overflow and exact budgets, unsupported and mismatched formats, element-size
mismatch, every information-query failure, context mismatch, six enqueue
statuses per operation, Finish failure and recovery, and two tasks meeting
inside native calls.

### Concurrency coverage

The last scenario runs two tasks with separate contexts, queues, images,
geometry and fill colors, which meet inside a native fill and again inside a
native copy. It validates each result and every resulting image byte
independently, and the fixture's per-command checks (handles, geometry, color,
Finish pairing, forbidden imports) still apply.

It does **not** verify a native call ledger for concurrent execution, and its
allocation check is not armed. Exact call sequences, call counts and the absence
of allocation or release are established only by the sequential scenarios.

### Mutation controls

The 473 prior cases are preserved. One needed a change to keep testing what it
tested before: see [the failed gate](#failed-gate-and-correction).
[`qualify_image_operation_mutations.py`](../../tools/tests/qualify_image_operation_mutations.py)
adds 49: two unmodified controls and 47 mutations, each requiring its own
diagnostic. Only the four renamed-symbol cases are linker rejections.

| Category | Cases |
| --- | ---: |
| Unmodified controls | 2 |
| Incorrect imported native symbol | 4 |
| Source/destination handle reversal | 2 |
| Incorrect origin or region forwarding | 7 |
| Incorrect buffer offset | 4 |
| Missing context validation | 2 |
| Missing overflow protection | 3 |
| Missing bounds validation | 2 |
| Incorrect packed byte count | 2 |
| Missing format matching | 3 |
| Incorrect overlap detection | 3 |
| Incorrect fill-color component representation | 6 |
| Incorrect fill-color component ordering | 2 |
| Native fill replaced by a host write | 1 |
| Hidden host allocation | 1 |
| Finish after failed enqueue | 1 |
| Missing Finish after accepted enqueue | 1 |
| Fabricated success after failed Finish | 1 |
| Incorrect constants | 2 |
| **Total** | **49** |

### Compatibility and loader floor

- Five operations are added (196 total): `Copy`, `Copy_To_Buffer` and
  `Copy_From_Buffer` with core floor 1.0 and the two `Fill` overloads with 1.2,
  all requiring `image-support` and `managed-format`.
- Their `image-operations` profile is **`NOT_EXECUTED`** in all six retained
  COMPAT-003 environments, and no historical entry was promoted. The validator
  now lets `image-support` be witnessed by `image` or `image-operations`; the
  operation-specific witness table still fixes which one each operation uses.
- Direct imports are 50, all core 1.2 or earlier. The legacy computation
  loader exports all 50; the four new ones abort if called. A new audit links
  the **whole** static library against it, not only members a consumer pulls
  in. Explicit legacy and optional modern queue creation are unchanged.

## Native computation

Capabilities were discovered, never assumed. All four formats were listed for
2D `READ_WRITE` and images were supported everywhere below, so no
`NOT_SUPPORTED` line was produced.

| Observation | PoCL 6.0-6 (isolated, LLVM 18.1.8) | PoCL 5.0-2.1build3 (Ubuntu 24.04 container) | Oclgrind 21.10-3 (pinned) |
| --- | --- | --- | --- |
| Device version | OpenCL 3.0 | OpenCL 3.0 | OpenCL 1.2 |
| A-E per format, in-order and out-of-order | 8/8 PASS | 8/8 PASS | 8/8 PASS |
| Managed graph equals direct Raw graph | PASS | PASS | PASS |
| Native C witness, specified computations | PASS | PASS | PASS |
| Example `opencl_image_operations` | PASS | PASS | PASS |

Devices: PoCL `cpu-skylake-avx512-AMD Ryzen 9 7945HX` (x86-64); Oclgrind
Simulator. Hosts: Debian 13 (ocl-icd 2.3.3-1) and the container (ocl-icd
2.3.2-1build1). Toolchain: `alr 2.1.1`, GNATLS 16.1.0, GPRBUILD 26.0.0, `cc`
14.2.0 for local C probes, Python 3.13.5. No AArch64 or hardware GPU result is
claimed locally, and no real OpenCL 1.2 hardware was tested.

### Runtime observations (not requirements)

Printed by
[`opencl12_image_operations.c`](../../tests/qualification/opencl12_image_operations.c);
none is relied on by the managed API and no workaround was added.

| Native call | Specified | PoCL 5.0 and 6.0 | Oclgrind 21.10 |
| --- | --- | --- | --- |
| Copy whose source rectangle runs past the row end | `CL_INVALID_VALUE` (-30) | **0** | **0** |
| Overlapping same-image copy | `CL_MEM_COPY_OVERLAP` (-8) | -8 | **0** |
| Copy between different formats | -9 | -9 | -9 |
| `UNSIGNED_INT8` fill `{256, 300, 511, 2^32-1}` | not stated for fills | 255 255 255 255 | 0 44 255 255 |
| `UNORM_INT8` fill `{2, -1, 0.5, 1.5}` | 255 0 127-or-128 255 | 255 0 127 255 | 255 0 128 255 |

The first two rows are genuine runtime deviations. They are why bounds and
overlap are checked locally rather than left to the runtime.

## Local execution record

### Full campaign

One sequential run from a clean clone of
`08a85bb4e4bb5c2dfeab44aba8a1e6c439df0390` (tree
`4c010409cc6a4d0554ef8efa1728871d62e25e1a`), 2026-12-21, 22:02:26 to 22:32:27
(-0500). Of its 52 steps, 51 exited 0 and one failed. Logs are in
`~/opencl-018-evidence/` (not committed).

| Gate | Result |
| --- | --- |
| Pinned Oclgrind gate (`qualify_opencl12.sh`): simulator identity, 5 native C probes, 12 live harnesses, 17 consumers from checkout and stage | PASS; 34 consumer runs |
| Input verification, `--check`, `verify_raw_baseline.py` (14 baselines) | PASS |
| Generator tests | 106 (104 prior + 2) PASS |
| Compatibility inventory / fixtures | 196 operations / 14 fixtures PASS |
| Nine system-loader symbol checks | PASS |
| `alr build`; `alr test` with isolated PoCL 6.0 (all suites; queue compatibility x20 with 50 imports, the whole-library link and the 74-call ledger) | PASS |
| `image_mock`, `buffer_map`, `image_ops_mock` 20 consecutive runs each | PASS |
| 18 mutation runners | 17 PASS; `qualify_argument_mutations.py` FAIL (below) |
| 17 consumers from the checkout and from the Ada-only stage (PoCL) | 34 PASS |
| GNATdoc 26.0.0 public HTML | PASS; 494 warnings (the baseline count), none for the new package |
| Empty ICD directory | PASS (no platforms reported) |
| Ubuntu 24.04 container, PoCL 5.0: operation mock and live, image live, example, native C witness | PASS |
| `git diff --check 494a663 HEAD` | PASS |

### Failed gate and correction

The argument control `floating-point representation` widens `Raw.Float` to
`double` and expects the argument ABI oracle to reject it. The new
`Float_Color` fixes 32-bit components, so the mutated library no longer
compiled (`size for "Float" too small`) and the oracle was never reached. The
runner correctly refused to count that build failure. The focused runs before
the campaign had not included this older runner.

`e715bb7d3f14b464c4a3bf64225403df187f6061` changes only that runner: the
disposable mutation also widens the fill color's component size. Its expected
diagnostic, `argument ABI layout 8`, is unchanged, and no production source
changed. The whole runner was then executed from a clean clone of `e715bb7`
(22:33:57 to 22:35:11): 31 of 31 cases passed (9 ABI, 22 mock).

Mutation totals: **473** prior cases (477 `PASS` lines, including the 4 non-case
lines explained in opencl-015.md) and **49** new, **522** in all.

### Newly executed and retained evidence

| Evidence | Source revision | Status |
| --- | --- | --- |
| All campaign gates except the argument runner | `08a85bb` | New; retained for `e715bb7`, which changes no other gate's input |
| Argument mutation runner | `e715bb7` | New |
| Native C witness on PoCL 6.0 | `e715bb7` | New |
| Pages: two byte-identical builds (27 HTML pages, 23 API pages, 17 examples), all 14 negative controls, Chromium 149.0.7827.55 desktop and mobile | `08a85bb` | Run before the campaign; retained. `e715bb7` and this record change no rendered input |
| OPENCL-017 qualification of the baseline tree | `30125a9` | Retained; baseline inventory was re-measured, not re-qualified |

Commit and tree identities after this record, merge-preview equality,
whitespace checks and hosted CI links are given in the pull request.

## Remaining limitations

- Managed images are ordinary 2D images in four formats; other formats stay
  Raw-only.
- `Completed` rests on the queue-wide `clFinish` status. No event is created,
  so an asynchronous command error that a runtime does not report through
  `clFinish` is not observed. This is the existing buffer Copy/Fill contract.
- After `Completion_Unknown`, a fill relies on the
  [lifetime assumption](#fill-color-lifetime-assumption), which has supporting
  implementation evidence but no normative guarantee.
- Concurrent execution has no native call-ledger verification.
- Only `UNSIGNED_INT8` components 0 to 255 and `UNORM_INT8` values with an
  integral product with 255 are portable.
- `Finish` can block indefinitely; there is no timeout or cancellation.
- Simulator and CPU results are not conformance or hardware evidence.
