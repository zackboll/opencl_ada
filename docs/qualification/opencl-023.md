# OPENCL-023: managed kernel argument introspection

## Scope and inventory

[Contract](../architecture.md#managed-kernel-argument-introspection) ·
[Public spec](../../src/opencl-kernels-argument_info.ads) ·
[Live example](../../examples/kernel_argument_info/src/opencl_kernel_argument_info.adb)

Changes relative to `b315db9` (OPENCL-022 merged, OPENCL-021 not included):

| Inventory | Before | After |
| --- | ---: | ---: |
| Cumulative OpenCL 1.0–1.2 commands | 67/89 | 68/89 |
| Cumulative OpenCL 1.0–1.2 types | 53/65 | 57/65 |
| Cumulative OpenCL 1.0–1.2 constants | 237/422 | 255/422 |
| All generated commands | 68/252 | 69/252 |
| All generated types | 60/249 | 64/249 |
| All generated constants | 257/1334 | 275/1334 |
| Managed operations and paths | 224 | 230 |
| Direct managed loader imports | 57 | 58 |
| Independent consumers | 20 | 21 |

These are inventories, not a claim of complete API coverage or OpenCL
conformance. Five operations query arguments; `Is_Unavailable` is local.
No new owner, build behavior, setter, dispatch path or compiler option default.
The six retained COMPAT-003 observations remain `NOT_EXECUTED` for this API.

## Independent checks

The generator adds `clGetKernelArgInfo` using the pinned `cl.xml`. The C11
oracle in `tests/kernel_argument_info/abi` uses the pinned Khronos `cl.h`
with `CL_TARGET_OPENCL_VERSION=120`. The Ada side passes a high unsigned
index, non-null handle, full native size and writable outputs to a linker
wrapper; the C side independently checks the signature and all 18 constants,
including the signed unavailable status. Width, alignment and last-value
comparisons distinguish 32-bit enums from the 64-bit mask and native sizes.

The deterministic ledger reuses the argument fixture for native references,
slots and assignment expectations. It injects malformed counts, strings,
qualifiers, failures at both reads, size changes and exhaustion. The tests
compare all known enum cases, all eight flag combinations with and without
unknown bits, and unknown enum values. They check an unbound and a bound
slot, readiness, retained buffer identity, call counts and final releases.
The metadata fixture rejects execution and unexpected retains. The sampler,
image operation and user event fixtures also forbid the new import.

`tools/tests/qualify_kernel_argument_info_mutations.py` runs separate ABI
and mock controls plus 7 ABI and 20 behavioral mutants in disposable copies.
The runner executes each binary directly with a 30-second deadline. Ada
rejections require exit 1 and the exact `PROGRAM_ERROR` diagnostic (plus the
mock's label). Only the C fixture checks may instead abort: the exact fixture
message must accompany `SIGABRT` or GNAT's exit 1 with `PROGRAM_ERROR :
unhandled signal`. A timeout after printing the right text, launch or build
failure, other signal, unrelated diagnostic or other exit cannot count as a
detection. Shard 3 runs it on both hosted architectures
using the existing compiler budget and scheduler. `alr test` includes the ABI
and mock, and consumer qualification requires actual introspection with the
option on the pinned runtimes, not just successful execution.

Each build counts attempted, verified, unavailable and capability-skipped
properties separately. All 25 non-image properties are mandatory. Only a
negative image capability permits skipping the other 10, never missing
metadata. `qualify_consumer.sh` calls `verify_argument_witness.py` to
reconstruct the counts from individual argument rows and match the exact
per-field `-19` reports, summary, computation and closure in each build.
The pinned PoCL and Oclgrind gates require images and all 35 successes with
the option. Without it, unavailable fields are permitted but omissions are
not. `test_kernel_argument_info.py` exercises both rejection conventions,
timeouts after diagnostics, incomplete or duplicate observations, false
success markers, miscounts and inappropriate capability skips.

## Local Linux x86-64 observations

The independent consumer builds **without** options first, then explicitly
with `-cl-kernel-arg-info`, creating separate programs and kernels. Each
configuration checked 35 properties (five per argument) including the
read-only and write-only image kernel, followed by all 256 CPU comparisons
for the scalar, global, constant and local computation. All owners were
closed. The image kernel demonstrates metadata only; it is not dispatched.

| Runtime | Without option | With option | Computation |
| --- | --- | --- | --- |
| Ubuntu PoCL 5.0-2.1build3 | 35/35 | 35/35 | both passed |
| Debian PoCL 6.0-6 | 35/35 | 35/35 | both passed |
| Oclgrind 21.10-3 | 35/35 | 35/35 | both passed |

These observations are not guarantees. On another implementation an absent
property (-19) is reported separately and does not prevent binding or
execution. An unexpected type spelling is a mismatch for this particular
example, not a compatibility decision by the API. The optional AMD source
probe failed at compilation (the driver's PCH referenced a missing Clang 17
header); no GPU introspection result is claimed.

Before R1, generator verification, previous Raw baselines through OPENCL-022, 130 Python
tests, 15 compatibility inventory tests, the new ABI and 159 deterministic
checks, kernel and argument ABI/mock/PoCL regressions, and 20 repetitions of
the legacy compatibility gate passed locally. Focused builds used GNAT 16
with `-gnata -gnatVa`. The existing kernel and argument unit sources and
shared query implementation are unchanged. Stage B completed on reviewed
commit `6ccc46a6317c4fa3983c9d68f5b6085db18c3fb6` (tree
`631b44addfa4e606fc8413e82daeedd1efba24a7`). R1 leaves the resolver, ABI,
kernel, argument, image-operation, sampler and user-event mutation suites
and their inputs unchanged. Their Stage B passes remain applicable; the
previous argument-info mutation and live consumer verdicts do not qualify
R1. See [PR #28](https://github.com/zackboll/opencl_ada/pull/28) for exact
R1 candidate identities, reruns and architecture-specific hosted evidence.

## R2: integration with OPENCL-025

R2 merges main `7893fdb9b5b8a670fb9b6f06236586e8a709839a` (OPENCL-025, PR #30)
into the reviewed R1 head `b95bc719c0f644570cbfaa6365e3c91b8321d6e3`. The
tables and observations above describe the earlier candidates and are kept
as recorded. Changes relative to that main:

| Inventory | Main | Integrated |
| --- | ---: | ---: |
| Cumulative OpenCL 1.0–1.2 commands | 68/89 | 69/89 |
| Cumulative OpenCL 1.0–1.2 types | 53/65 | 57/65 |
| Cumulative OpenCL 1.0–1.2 constants | 238/422 | 256/422 |
| All generated commands | 69/252 | 70/252 |
| All generated types | 60/249 | 64/249 |
| All generated constants | 258/1334 | 276/1334 |
| Managed operations and paths | 240 | 246 |
| Direct managed loader imports | 58 | 59 |
| Independent consumers | 21 | 22 |

Both features appended to the same inventories, so conflicts were resolved by
keeping both sets of entries. Shard 3 runs both new mutation suites. The Raw
specification and coverage reports were regenerated from the pinned inputs,
not merged by hand. The Raw baseline check now also protects the merged
OPENCL-025 declarations. `OpenCL.Kernels.Argument_Info`, `OpenCL.Images.Mapping`,
their tests, mutation runners and the live witness verifier are byte-identical
to their reviewed versions.

Earlier runs do not qualify the integrated candidate. Its identities, local
results and hosted evidence are in [PR #28](https://github.com/zackboll/opencl_ada/pull/28).
