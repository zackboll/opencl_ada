# OPENCL-019 — Managed samplers and typed image/sampler kernel arguments

## Scope

- Four generated Raw commands, all core 1.0: `clCreateSampler` (deprecated in
  2.0, not removed from the 1.x API), `clRetainSampler`, `clReleaseSampler` and
  `clGetSamplerInfo`.
- A new package, `OpenCL.Samplers`, and additive `Set_Argument` overloads for
  `Images.Image` and `Samplers.Sampler` in `OpenCL.Kernels`.
- Sampler retention for accepted commands (a change to
  `OpenCL.Events.Execution`, `OpenCL.Events` and `OpenCL.Execution`), because a
  runtime was found not to keep a released sampler alive.
- **Out of scope:** `clCreateSamplerWithProperties`, any mandatory 2.x/3.x
  import, managed 1D, 3D or array images, mapping, asynchronous image host
  transfers, format conversion, argument signature introspection, SVM,
  device-side enqueue, graphics interoperability, Windows, macOS, releases and
  documentation-enhancer work.

## Baseline

Branch `feature/opencl-019-samplers-image-arguments` in the worktree
`opencl_ada-019`, from `origin/main`
`71be65e6096a4a3b84188d61b1b610d64d33081c` (PR #22), whose tree is the
qualified `24067c4839a689ac8271825daf60eddcbc52ba54`. Measured before any
change: 61 Raw commands, 60/89 cumulative OpenCL 1.2, 56 types, 238 constants,
12 synthesized declarations, 50 mandatory imports, 106 generator tests, 196
managed operations and 17 consumers, all as expected. The 526 mutation and
control cases are the recorded OPENCL-018-R1 total. The baseline campaign was
not repeated: [OPENCL-018](opencl-018.md) covers the identical tree.

## Specification audit

Pinned to OpenCL-Docs `v3.1.2`
(`219be24fc8947c68ee45b4d25b55a92b8f799f29`).

| Ref | File | SHA-256 |
| --- | --- | --- |
| R | `api/opencl_runtime_layer.asciidoc` | `ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166` |
| P | `api/opencl_platform_layer.asciidoc` | `ad1b16562849d0e0d88644a892103810cedee1312c5068bab5ebf71087308a07` |
| A | `api/opencl_architecture.asciidoc` | `068395c2d26f9ed497af4af324f321b1d725ae62a78bc924ecbfe168ec38bfcd` |
| E | `env/image_addressing_and_filtering.asciidoc` | `807c8ae57d63275672435f101270b216d0969a9437c97afced0433544e3f5f4c` |
| C | `OpenCL_C.txt` | `205ec8793ebd5e1685f6e3e346aa6c01ac0337518ad3aaaa22e0fc4d5e0e9c81` |

| Topic | Text | Binding rule |
| --- | --- | --- |
| Creation | R L8905-8942: context, three modes; `CL_INVALID_VALUE` for an invalid value **or combination**. R does not list the invalid combinations. | Open context required; native status preserved. |
| Coordinates and addressing | C L10134-10143: `REPEAT` and `MIRRORED_REPEAT` "can only be used with normalized coordinates", otherwise coordinates may be undefined. | Exactly those two combinations are rejected locally. |
| Optional images | R L8935-8937: `CL_INVALID_OPERATION` if no device supports images. P L695. | A capability, never a version inference. |
| Information | R L9027-9080: `cl_uint` count, `cl_context`, `cl_bool`, the two mode enums. `CL_SAMPLER_PROPERTIES` is 3.0. | Five fixed-width queries. |
| Reference counting | R L8954-8955, L8996-8997. Deletion: R L8979-8982, after the count is zero **and** queued commands using the sampler have finished. | One reference per owner and per bound slot. |
| Argument layout | R L10956-10957, L10994-10995, L11051-11055: address of the object handle, size `sizeof(cl_mem)` or `sizeof(cl_sampler)`. | Exactly that. |
| Retention | R L11009-11023: a kernel does not retain memory or sampler arguments. | The binding retains. |
| Failed assignment | R L11087-11095: kernel state may change only for the two resource errors, to the old value or unset. | Unchanged uncertain-assignment rule. |
| Enqueued work | R L5914-5916 (memory objects), L8979-8982 (samplers), L10898-10900 (kernels); argument values form part of the kernel-instance (A L281-282, R L10940-10941). | See [in-flight lifetimes](#in-flight-lifetimes). |
| OpenCL C restrictions | C L3630-3636 (no sampler reads of `read_write` images), L3859-3868 (`sampler_t`), L10126 (one image, same coordinate kind), L10189-10203 (border color), L10339-10346 (integer reads: nearest only). | Caller responsibility; documented. |
| Device limits | P L842-849: `CL_DEVICE_MAX_SAMPLERS`, at least 16 with image support. | Left to the runtime. |
| Precision | E L383-386: exact location only for unnormalized nearest with none, clamp or clamp-to-edge. E L793: UNORM to float within 1.5 ulp. | Live tolerances below. |
| User events | R L12493-12499: releasing a non-event object while a command waits on an unset user event is undefined. | No test uses a user event to hold a command. |

**Stated uncertainties.** The runtime layer does not say which combinations are
invalid, and the language text calls unnormalized repeat both unusable and
"may" undefined; the binding takes the prohibition. The argument snapshot for
samplers rests on reading "commands ... that use _sampler_" to include kernel
commands taking it as an argument.

## In-flight lifetimes

Four different things are kept apart: a successful assignment copies a handle;
the managed slot owns a reference; the native command may or may not keep the
object alive; and successful completion is established only by the existing
wait or `Finish` contracts.

### A deviation, established without Ada

[`opencl12_samplers.c`](../../tests/qualification/opencl12_samplers.c) binds an
image, a clamp-to-edge sampler and a buffer, enqueues a read outside the image
behind a native-kernel gate, releases the last sampler reference, creates a
clamp sampler, then opens the gate. It prints the platform, device, driver,
expected bytes and observed bytes. Expected in every mode: `11 22 33 44`.

All runs were on x86-64 with the CPU or simulator device named. PoCL device:
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`.

**Confirmed with the committed witness:**

| Runtime (driver) | Sampler released | Sampler kept (control) | Image released instead |
| --- | --- | --- | --- |
| PoCL 6.0+debian (Debian 13, package 6.0-6, LLVM 18.1.8) | **`0 0 0 0`** (every run, with and without `MALLOC_PERTURB_=165`) | `11 22 33 44` | `11 22 33 44` |
| PoCL 5.0+debian (Ubuntu 24.04, 5.0-2.1build3, glibc 2.39), default allocator | `11 22 33 44` | `11 22 33 44` | `11 22 33 44` |
| PoCL 5.0+debian, `glibc.malloc.tcache_count=0`, `MALLOC_PERTURB_=165` | **`0 0 0 0`** (3 of 3) | `11 22 33 44` | `11 22 33 44` |
| Oclgrind 21.10, device `Oclgrind Simulator` (no gate; runs on `clFinish`) | `11 22 33 44` | `11 22 33 44` | `11 22 33 44` |

The defect is confirmed on PoCL 6.0 under default settings. On PoCL 5.0 it
shows only when the allocator reuses the freed memory, so the default result
there does not establish correct lifetime handling. A
[draft upstream issue](opencl-019-pocl-issue.md) is retained and has **not** been
submitted.

On PoCL 6.0, `POCL_DEBUG=refcounts` with the committed witness shows the sampler
reaching count 0 and being freed while the command is pending. In the `v6.0`,
`v7.2` and `main` (`103cf299516b4cb8181a8755526731567d90cb43`) sources,
`pocl_ndrange_kernel.c` copies sampler handles for an ordinary launch and
retains samplers only in `pocl_record_ndrange_kernel`, for command buffers.
Only 6.0 and 5.0 were run. Oclgrind copies the sampler's value at assignment.

### Managed retention

See the [architecture tables](../architecture.md#in-flight-lifetime). Every
launch of a kernel with samplers retains one reference per bound sampler slot
**before** `clEnqueueNDRangeKernel`; a refused retain prevents the enqueue. The
references are bounded by the kernel's tracked-entry limit (at most 4096).
They are released after a terminal status (`Events.Close`), a successful
`Finish` (`Run`), or a launch that certainly created no command. Otherwise they
are deliberately never released, and `Abandoned_Samplers` counts them. Event
finalization has no result to report through; it never waits and abandons what
it cannot release. Buffer and image lifetimes, and the existing asynchronous
buffer contract, are unchanged.

**Behavior changes to review.**

- `Events.Close` on an event that holds samplers returns `Invalid_Argument`
  while its command is unfinished. Events without samplers behave as before.
- `Execution.Run` on a kernel with samplers now makes a retain and a release
  per slot around every launch, and can fail with `Sampler_Retention`.

**Corrected in review of the first candidate** (`231c997`):

- A failed enqueue that nevertheless wrote an event released the sampler
  references, although a command might exist. They are now kept.
- `Run` retained only after `Finish` had failed, ignored a refused retain, and
  did not report the references it kept.

Release on `CL_COMPLETE` or a negative status rests on that status observation
meaning the command no longer uses its arguments. It is not treated as a host
memory synchronization point. A failed launch releases its sampler references
at once, so the existing native user-event rule applies to it too.

Without this retention the live snapshot case fails on PoCL 6.0 with
`first command used a later argument`.

### Retention contract evidence

[`lifetime_mock.adb`](../../tests/samplers/mock/lifetime_mock.adb) against the
strict model. The model does not keep samplers alive for commands and aborts if
one is destroyed under a pending command.

| Contract | Procedure |
| --- | --- |
| Successful synchronous execution and cleanup, including a refused release | `Synchronous` |
| Synchronous execution with failed `Finish` | `Synchronous` |
| Successful asynchronous execution and cleanup | `Pending_Commands (Complete)`, `Sharing` |
| Accepted enqueue with missing event; failure with contradictory event | `Unaccepted` |
| Failed enqueue and rollback, including a refused rollback release | `Unaccepted` |
| Partial retain failure, both launch paths | `Unaccepted`, `Synchronous` |
| Pending `Close` refusal: queued, submitted, running, unrecognized status | `Pending_Commands` |
| Completed `Close` | `Pending_Commands`, `Sharing` |
| Negative status and synchronization by `Wait` | `Pending_Commands (-14)` |
| Failed wait, failed status query, failed sampler and event releases | `Pending_Commands` |
| Finalization: completed, failed, pending, unqueryable, refused release | `Finalization` |
| Two commands sharing one sampler | `Sharing` |
| Kernel closure, finalization and replacement in flight | `Pending_Commands`, `Kernel_Finalization` |
| Launches and events without samplers unchanged | `Without_Samplers` |
| Allocation ordering | `Allocation_Ordering` |

**Reference account.** The model counts every sampler creation, retain, release
and explicit recovery, and `mix_done` requires
`acquired = released + abandoned` with nothing outstanding in all three mock
suites. The lifetime suite checks the account after each scenario; its totals
are 94 acquired, 78 released, 16 abandoned by design and 0 outstanding. The
abandoned ones are the references the binding reported (or, at finalization,
documented); the test recovers exactly that many.

**Allocation ordering.** The lifetime suite wraps both `__gnat_malloc` and the
secondary-stack allocator and logs each allocation among the native calls. In
image assignment, sampler assignment, asynchronous launch and synchronous
launch (two sampler slots) no allocation follows the first retain. The same
holds for replacing a binding and for rolling back a rejected or uncertain
candidate. For the four fresh paths each allocation before the retain is then
failed in turn: no reference is acquired and
nothing stays owed. A secondary-stack failure reaches a launch caller as
`Storage_Error`, before any native acquisition. Allocations inside the OpenCL
runtime are outside this measurement.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 61 | **65** |
| Cumulative OpenCL 1.2 commands | 60/89 (67.4%) | **64/89 (71.9%)** |
| Per-feature 1.0 / 1.1 / 1.2 commands | 51 / 4 / 5 | 55 / 4 / 5 |
| Types (registry 249) | 56 | **60** |
| Constants (registry 1334) | 238 | **251** |
| Synthesized declarations | 12 | **13** (`Null_Sampler`) |
| Mandatory direct imports | 50 | **54** |

`CL_ADDRESS_MIRRORED_REPEAT` has 1.1 provenance; the other new constants are
1.0. No new lowering rule was needed. Generated Ada was not edited by hand, and
pins and license are unchanged.

## Managed API additions

- `OpenCL.Samplers`: `Sampler`, `Addressing`, `Filtering`, `Create`, `Close`,
  `Is_Open`, `Borrow`, `Reference_Count`, `Associated_Context`,
  `Normalized_Coordinates`, `Addressing_Mode`, `Filter_Mode`.
- `OpenCL.Kernels`: two `Set_Argument` overloads, `Binding_Kind` literals
  `Image` and `Sampler` (appended), `Sampler_Identities`, `Bound_Samplers`.
- `OpenCL.Events`: `Holds_Samplers`.
- `OpenCL.Events.Execution`: `Preflight_Phase` literal `Sampler_Retention`
  (appended); `Submission_Result.Sampler_Cleanup` and `Abandoned_Samplers`.
- `OpenCL.Execution`: `Validation_Step` literal `Sampler_Retention`
  (appended); `Execution_Result.Sampler_Cleanup` and `Abandoned_Samplers`.

**Source compatibility.** Exhaustive `case` statements over `Binding_Kind`,
`Preflight_Phase` or `Validation_Step` must handle the new literals, and
positional aggregates of `Submission_Result` or `Execution_Result` need the new
components. The managed inventory grows from
196 to 210 operations.

## Verification design

- **ABI oracle** ([`sampler_oracle.c`](../../tests/samplers/abi/sampler_oracle.c)):
  signature identity with `cl.h` for the four commands and `clSetKernelArg`,
  layouts, signedness, 15 constants, null handle, full-width identities,
  outputs, image and sampler indirection, argument sizes, null handle versus
  null pointer. Real loader exports are checked by
  [`verify_sampler_loader.py`](../../tools/tests/verify_sampler_loader.py).
- **Strict model** ([`mix_fixture.c`](../../tests/samplers/mock/mix_fixture.c)):
  wraps all 54 imports, keeps per-thread call ledgers with family and identity.
  `sampler_mock` covers ownership and metadata; `mixed_mock` every ordered pair
  of the five binding kinds, all nine object-family failure paths, sharing,
  lifetimes, mixed-family finalization and concurrency; `lifetime_mock`
  retention for asynchronous and synchronous launches.
- **Concurrency:** two tasks with separate kernels and objects meet inside
  `clSetKernelArg` before either handle is read; disjoint storage, each task's
  own ledger, results and final counts are checked, four times. Mutation of one
  shared kernel remains the caller's to synchronize.
- **Mutation controls** ([`qualify_sampler_mutations.py`](../../tools/tests/qualify_sampler_mutations.py)):
  4 unmodified controls and 46 mutations, each required to fail with a named
  diagnostic. Only the four renamed symbols are linker rejections. In
  hosted CI this runner is its own job: the x86-64 native job last took 34m53s
  (run 50973137662) of its unchanged 40-minute limit. The `Qualification
  complete` job always runs and fails unless the generator, both sampler-control
  jobs and both native jobs succeeded, so a skipped job cannot pass. The
  repository has no branch protection; making that check required is the
  owner's decision.
- **Live** ([`image_kernel_live.adb`](../../tests/samplers/live/image_kernel_live.adb)):
  cases A-F against a CPU model of E's formulas, sampled reads also against a
  direct C computation; case E also checks sampler context attachment after the
  context owner closes or finalizes. Exact comparison for nearest reads at unambiguous
  coordinates. For linear filtering, where the specification defines no
  precision, one 8-bit step is allowed; this is the test's choice.

### Adapted existing tests

- The argument mutation runner's anchors followed the private bookkeeping
  change. Each of its 31 cases keeps its original diagnostic.
- The legacy loader fixture, baseline inventory and image operation mock list
  54 imports.
- The inventory fixture expects 210 operations.
- `verify_raw_baseline.py` also protects the OPENCL-018-R1 baseline.
- The pinned OpenCL 1.2 gate also runs the native witness and the live image
  kernel harness.

## Compatibility

All 54 imports are core 1.2 or earlier. The 14 new operations are
`NOT_EXECUTED` in the six retained COMPAT-003 environments, and no historical
entry was promoted. `image-support` can now also be witnessed by the
`image-arguments` or `sampler` profile.

The audited dependency lists of some existing operations grew: kernel closure,
cleanup and every setter may release a sampler, event closure may query status
and release samplers, and both launch paths may retain and release them. Their historical
`PASS` observations are of the earlier implementation, on paths without
samplers, and are not evidence for the new calls.

## Remaining limitations

- Typed setters do not check the OpenCL C signature, image type or access
  qualifier.
- Sampler protection does not cover commands enqueued through `Raw`, or Raw
  release of borrowed handles.
- Retained references are deliberately leaked when completion cannot be known.
  No API reclaims them later, even after a successful `Finish`.
- On the development host's AMD GPU runtime (not a qualified platform) an image
  write from read-only-mapped host memory reports success but changes only part
  of the image, so live case B fails there. See
  [OPENCL-019-R1](#opencl-019-r1). Case F needs native kernels, which that
  device lacks.
- Images rely on the specified deferred deletion, observed to hold in the three
  runtimes above.
- Simulator and CPU results are not conformance or hardware evidence.

## Execution record

All local runs: Debian 13 x86-64, pinned Alire toolchain (GNAT 16.1.0), from
clean clones. Base `71be65e6096a4a3b84188d61b1b610d64d33081c`.

| Candidate | Role |
| --- | --- |
| `231c9979f50e0b1f606b3690d8a9755f705bed7e` | First candidate; full campaign, 60 of 60 steps passed |
| `aaf758916a28c1450e58fd0f011f26048bbed547` | Review corrections; affected gates re-run |
| `7ea1ff80047819c99096e786570e3c04b76d4237` | Final code and tests; only `lifetime_mock.adb` and two documents differ from `aaf7589` |

**Newly executed for the corrections** (`aaf7589`): pinned Oclgrind 21.10 gate
(native witness, live harnesses, 18 consumers), generator tests (108) and input,
artifact, compatibility, inventory and Raw baseline checks, `alr test` on PoCL
6.0, 20 repetitions each of the synchronous, asynchronous, sampler, mixed and
lifetime mocks, the execution, asynchronous, event and sampler mutation runners,
all consumers, GNATdoc, the PoCL 5.0 container and Pages (two identical builds,
negative controls, desktop and mobile).

**Newly executed for the final commit** (`7ea1ff8`): the sampler test suite, 20
lifetime-mock repetitions, and the sampler and resolver mutation runners.

**Retained from `231c997`** because the corrections change none of their inputs
(the changed library units are `opencl-execution` and
`opencl-events-execution`, which these do not exercise): the other 14 mutation
runners, the loader checks, the image,
buffer-mapping, image-operation and argument mock repetitions, and the
no-platform check.

**Mutation and control totals**, counted from the completed runners' output:

| Runner | Cases | Runner | Cases |
| --- | ---: | --- | ---: |
| ABI | 19 | Event | 24 |
| Discovery | 16 | Asynchronous | 26 |
| Capability R1 | 18 | Transfer | 38 |
| Context | 19 | Resolver | 9 |
| Queue | 20 | Buffer operation | 48 |
| Buffer | 25 | Buffer mapping | 46 |
| Program | 34 | Image | 36 |
| Kernel | 30 | Image operation | 53 |
| Argument | 31 | Sampler | 50 |
| Execution | 34 | **Total** | **576** |

Deterministic checks: sampler 268, mixed 916, lifetime 264. GNATdoc warnings
487 (baseline 494), none new. Hosted CI results are recorded on the pull request.

## OPENCL-019-R1

AMD image readback isolation and an `Events.Close` documentation correction, on
reviewed head `686b32130e734c7071d4a96dd302cb97c07e04aa`. No production
statement changes.

### AMD image write

**Classification: reproduced on the merged baseline, and independently
reproduced without the binding, as a runtime deviation.** OPENCL-019 did not
introduce it. No workaround is made and no
image check is weakened or skipped: live case B still fails on this runtime.

Host: Debian 13, kernel `6.12.122+deb13-amd64`, `OpenCL 2.1 AMD-APP (3590.0)`,
driver `3590.0 (HSA1.1,LC)`, ICD `libamdocl64.so` from `rocm-opencl-icd`
5.7.1-6+deb13u1 (SHA-256 `67a9339ed30a32c5b939000a91ff09131399dfbd41a2357a18bb1cbdc88b13a8`),
`libhsa-runtime64-1` 6.1.2-3. Devices `gfx1100` (`1002:744c`) and `gfx1036`.

Every test creates a write-only 8 x 6 `RGBA, UNSIGNED_INT8` image, makes a
blocking write and a blocking read of the whole image at row pitch 32, and
compares all 192 bytes. No kernel or sampler is involved. In the poisoned
variants the image is first filled with `0x3C` from writable memory.

**Ada**, [`image_readback.adb`](../../tests/qualification/image_readback/image_readback.adb),
the same file built against baseline `71be65e` and the reviewed head, `gfx1100`,
five runs per storage, plain and poisoned (60 runs per build, same results):

| Source storage | Mapping | Result, both builds |
| --- | --- | --- |
| `aliased constant`, as live case B | `r-xp` | **160 of 192 wrong, 10 of 10** |
| `aliased constant`, `Alignment => 16` | `r-xp` | **160 of 192 wrong, 10 of 10** |
| Variable, library level, heap, aligned variable | `rw-p` | 0 wrong, 10 of 10 each |

**C**, [`opencl12_image_host_memory.c`](../../tests/qualification/opencl12_image_host_memory.c),
no binding, `gfx1100`, offsets 0, 8 and 16, three runs each, plain and poisoned
(216 runs):

| Source mapping | Result |
| --- | --- |
| Not writable: constant data (`r--p`, and `r-xp` when linked with `-z noseparate-code`), anonymous `r--p` and `r-xp`, file `r--p` and `r-xp` | **160 of 192 wrong, 108 of 108** |
| Writable: data, BSS, stack, heap, anonymous `rw-p` and `rwxp` | 0 wrong, 108 of 108 |

- The write returns `CL_SUCCESS` and the source is unchanged. Only the first 16
  bytes of rows 0 and 1 are written; poisoned bytes stay `0x3C`.
- Both builds and the original harness make the same native calls: platform
  context property, queue properties 0, flags 2, region 8 x 6, pitch 32.
- No earlier operation is needed, so it does not depend on prior runtime state.
  In the original harness, case A writes from a `rw-p` mapping and passes; case
  B writes from `r-xp`, where GNAT placed its constant, and fails.
- `gfx1036`, one poisoned run each: the same results for the Ada constant and
  variable (both builds) and for C constant, anonymous read-only and writable.
- Controls: the C constant, data, anonymous and file cases and the Ada constant
  (both builds) are correct on PoCL 6.0. Buffer writes from constant data of
  192 bytes and 1 MiB are correct on `gfx1100`.

This establishes the behavior of this driver stack for read-only host sources.
Its cause inside the stack is not established, and other AMD releases were not
tested. Nothing has been reported upstream.

**Correction.** The statement above that a C program did not reproduce the
failure was wrong. Those programs wrote from writable memory, or wrote constant
data after a writable write of the same bytes into reused image memory, so stale
content passed the comparison.

### Over-aligned arrays and aliased formals (pre-existing, not fixed)

Found while comparing aligned storage. It is independent of OpenCL runtimes and
of OPENCL-019:

```ada
Source : aliased constant Byte_Array := [0 .. 191 => 16#A5#] with Alignment => 64;
```

Passed to an `aliased` formal of the unconstrained type, the callee sees wrong
bounds. With GNAT 16.1.0 and 14.2.0, alignment 16 is correct; 32 and 64 give
`'Length = 1` at `-O0`, and a small probe raised `Storage_Error` at `-O2`. On
the merged baseline, `Buffers.Write` of this `Source` reports `Success` and
transfers one unrelated byte. `Images.Write` rejects it as `Host_Length`. Reads
were not tested. This appears to be a compiler defect; it has not been confirmed
or reported. The repository declares no such object. The public contract is
unchanged here and needs a separate decision.

### `Events.Close`

The specification and architecture notes now state that sampler cleanup can
make partial progress: successful releases are committed and not repeated,
refused ones stay held for retry, and an open event stays open. The lifetime
suite already checks this.

### R1 qualification

Focused gates on a clean clone of `5aaa69a`, PoCL 6.0, all passed: pinned
inputs, 108 generator tests, artifact check, compatibility contract and
inventory (210 operations), build, the sampler suite (ABI, mocks 268 / 916 /
264, live kernels), the event suite, both new diagnostics, GNATdoc (487
warnings, unchanged) and Pages (two identical builds, desktop and mobile).

Retained: the local campaign above and the seven hosted qualification jobs,
which passed on `686b321`. No generated artifact, production statement or
mutation target changed, so the 576 mutation and control cases and the 18
consumers were not re-run. The two diagnostics are not part of CI.
