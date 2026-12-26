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
Only a nonzero execution with the intended diagnostic counts as detection;
compile failures do not count. Shard 3 runs it on both hosted architectures
using the existing compiler budget and scheduler. `alr test` includes the ABI
and mock, and consumer qualification requires actual introspection with the
option on the pinned runtimes, not just successful execution.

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

Generator verification, previous Raw baselines through OPENCL-022, 130 Python
tests, 15 compatibility inventory tests, the new ABI and 159 deterministic
checks, kernel and argument ABI/mock/PoCL regressions, and 20 repetitions of
the legacy compatibility gate passed locally. Focused builds used GNAT 16
with `-gnata -gnatVa`. The existing kernel and argument unit sources and
shared query implementation are unchanged. No older runtime or mutation
results are counted as passes for this change. Follow the pull request for
remaining gate results and architecture-specific hosted evidence.
