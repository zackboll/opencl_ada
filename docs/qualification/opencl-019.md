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
image, a clamp-to-edge sampler and a buffer, enqueues a read
outside the image behind a native-kernel gate, releases the last sampler
reference, creates a clamp sampler, then opens the gate. The specification
requires the edge pixel `11 22 33 44`.

| Runtime | Sampler released | Sampler kept (control) | Image released instead |
| --- | --- | --- | --- |
| PoCL 6.0-6 | **`0 0 0 0`** (every run, also with `MALLOC_PERTURB_`) | correct | correct |
| PoCL 5.0-2.1build3, default allocator | correct (address not reused) | correct | correct |
| PoCL 5.0-2.1build3, glibc `tcache_count=0` and `MALLOC_PERTURB_` | **`0 0 0 0`** (3 of 3) | correct | not run |
| Oclgrind 21.10 (no gate; runs on `clFinish`) | correct | correct | correct |

PoCL's `POCL_DEBUG=refcounts` log shows the sampler reaching count 0 and being
freed while the command is pending, and the new sampler reusing its address. In
the `v6.0` source (`952bc559f790e5deb5ae48692c4a19619b53fcdc`),
`pocl_ndrange_kernel.c` retains memory objects and copies sampler handles for
an ordinary launch; it retains samplers only when recording a command buffer.
The PoCL 5.0 log shows the same free while pending; its
correct default result depends on the freed memory not being reused. Source
inspection shows the same code for main at
`103cf299516b4cb8181a8755526731567d90cb43`. Oclgrind copies the sampler's value at assignment. No upstream
report has been filed.

### Managed retention

See the [architecture table](../architecture.md#in-flight-lifetime). In short,
an accepted asynchronous launch retains one reference per bound sampler slot,
held by the `Event` until the command is observed finished. It is bounded by
the kernel's tracked-entry limit (at most 4096), allocated before any retain.
Uncertain outcomes (no usable event, `Completion_Unknown`, finalization of an
unfinished command) deliberately leak those references rather than release
them. Buffer and image lifetimes, and the existing asynchronous buffer
contract, are unchanged.

**Behavior change to note in review:** `Events.Close` on an event that holds
samplers returns `Invalid_Argument` while its command is unfinished. Events
without samplers behave as before. A caller that closes without waiting must
now wait first, only for kernels with sampler arguments.

Release on `CL_COMPLETE` or a negative status rests on that status observation
meaning the command no longer uses its arguments. It is not treated as a host
memory synchronization point. A failed launch releases its sampler references
at once, so the existing native user-event rule applies to it too.

Without this retention the live snapshot case fails on PoCL 6.0 with
`first command used a later argument`.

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
  (appended) and `Submission_Result.Sampler_Cleanup`.

**Source compatibility.** Exhaustive `case` statements over `Binding_Kind` or
`Preflight_Phase` must handle the new literals, and positional aggregates of
`Submission_Result` need the new component. The managed inventory grows from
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
  43 cases, 4 unmodified controls and 39 mutations, each required to fail with
  a named diagnostic. With the 526 earlier cases, the total is 569. Only the four renamed symbols are linker rejections. In
  hosted CI this runner is its own job: the x86-64 native job last took 34m53s
  (run 50973137662) of its unchanged 40-minute limit.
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
and release samplers, and both launch paths may retain them. Their historical
`PASS` observations are of the earlier implementation, on paths without
samplers, and are not evidence for the new calls.

## Remaining limitations

- The strict model does not instrument allocation, so "no allocation after the
  candidate retain" for image and sampler arguments rests on the shared
  transaction code, not on a measurement.
- Typed setters do not check the OpenCL C signature, image type or access
  qualifier.
- Sampler protection does not cover commands enqueued through `Raw`, or Raw
  release of borrowed handles.
- Retained references are deliberately leaked when completion cannot be known.
- After `Run` reports `Completion_Unknown`, a failed `clRetainSampler` is
  ignored; that sampler is then not protected.
- Images rely on the specified deferred deletion, observed to hold in the three
  runtimes above.
- Simulator and CPU results are not conformance or hardware evidence.
