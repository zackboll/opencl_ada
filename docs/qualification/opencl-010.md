# OPENCL-010 qualification: typed kernel arguments without execution

## Baseline and generated surface

Fetched `origin/main` and verified [PR #8](https://github.com/zackboll/opencl_ada/pull/8)
was merged. The milestone started at merge commit
`211190703baf44070370d2db4944ca5cd0bfd44d`, tree
`04190122a529e7fb0dc96d1cc8ee2d96c4c3e318`. The merge tree matches the
OPENCL-009 head tree. Its [main CI run](https://github.com/zackboll/opencl_ada/actions/runs/50375462745)
passed Python 3.10 and both native Linux architectures. An independent exported
baseline tree passed the generator, native x86-64 campaign, seven consumers
in both layouts, GNATdoc, and all 139 negative and 12 unmodified mutations.
The six baseline mock groups were 98 discovery, 42 context, 53 queue, 50
buffer, 75 program, and 81 kernel scenarios (399 total), as expected.

| Metric | OPENCL-009 | OPENCL-010 | OPENCL-010-R1 |
| --- | ---: | ---: | ---: |
| Generated registry commands | 33 | 34 | 34 |
| Generated registry types | 37 | 39 | 39 |
| Generated registry constants | 99 | 102 | 102 |
| Synthesized declarations | 12 | 12 | 12 |
| Generator/workflow tests | 81 | 83 | 83 |
| Existing deterministic mock scenarios | 399 | 399 | 399 |
| Argument mock checks | 0 | 119 | 168 |
| Argument ABI checks | 0 | 34 | 34 |
| Negative / unmodified mutation controls | 139 / 12 | 167 / 14 | 168 / 14 |
| Independent Alire consumers (each built twice) | 7 | 8 | 8 |

The registry denominators remain unchanged. The bare `float` and `double`
roots are used by emitted typedef mappings but still have no separate Ada
declarations. Previous selected declarations, coverage identities, pins and
license are checked against the earlier revisions. `clEnqueueNDRangeKernel`
is not selected. The package contains no managed execution operation.

## ABI and ownership evidence

The wrapped C/Ada oracle has 13 layout probes, 11 scalar/handle byte and
forwarding probes, one integer range/signedness check, one full-width `size_t`
and null-pointer/status check, and eight status-constant checks. C independently
type-checks the pinned prototype (including `const void *`) and checks the C
floating-point model. The floating expectations are integer bit patterns,
not formatted decimal equality. The actual `libOpenCL.so.1` export check is
independent of wrapping. Successful bits are not a claim about kernel device
consumption. Such a claim needs execution qualification in OPENCL-011.

The independent mock deliberately does not retain native argument buffers.
It verifies typed storage, exact size and index, per-slot retains including
one buffer in multiple kernels, owner closure and finalization, all
scalar/buffer/local replacement pairs, the successful replacement order and
rollback on assignment error. Resource failures model both old-value and
unset outcomes, preserving the old reference while excluding uncertainty
from readiness and complete local totals. Candidate and superseded release
failures preserve retry debt and block new assignments. Kernel release
failure preserves active binding state; closed cleanup can preserve multiple
failed releases and does not release the kernel twice. Final parent attachment
checks run after explicit and automatic cleanup. The fixture uses a native
condition-variable rendezvous for overlapping scalar, local and buffer calls
on independent owners. Same-owner concurrent mutation is not qualified.

The ordinary memory transaction and bounded cleanup model are specified in
[architecture](../architecture.md#managed-kernel-arguments). Limits are
host bookkeeping and allocation limits, not launch-fit checks. Native
runtime refusal can prevent complete cleanup even on finalization.

## Live PoCL observations

Four cycles exercise explicit closure and scope finalization, typed `long`
and `float`, supported FP64 executables, global buffer binding/replacement,
local resizing, zero-argument readiness, invalid index and native size
errors. Independent Raw reference observations use a retained observer, not
exact portable counts; the tests do not enqueue kernels. Native local-memory
queries are compared to independent Raw reads at requests 0, 64 and 256.
Managed dynamic bytes must be exactly those requests. Native Linux x86-64
PoCL `6.0+debian` (OpenCL 3.0, LLVM 18.1.8, Ryzen 9 7945HX CPU) returned
0 at all three sizes on each cycle. This omits dynamic bytes that the pinned
spec says should be included. Investigation of the
[PoCL v6.0 query implementation](https://github.com/pocl/pocl/blob/v6.0/lib/CL/clGetKernelWorkGroupInfo.c)
shows a metadata-only result or zero for `CL_KERNEL_LOCAL_MEM_SIZE`, while
assignment stores the size in the separate dynamic-argument slots. The test
reports this omission distinctly; other observations must cover each
requested size above the baseline. The library preserves the native value
and does not substitute for it or add dynamic bytes to it. PoCL accepts
`double` only where this test builds the advertised FP64 executable; no
general FP64 or non-PoCL device claim follows.

## Mutation controls and first attempts

All previous controls are retained. The new argument campaign adds eight ABI
mutations (seven intended runtime rejections, one linker rejection) and 20
behavioral mutations (all intended runtime rejections), and one unmodified
control for each suite. The [inventory](../../tools/tests/qualify_argument_mutations.py)
records the required diagnostics, not just nonzero exit codes. Source copies
are disposable trees outside the production worktree.

First-attempt logs were retained locally. Generator tests initially tried to
resolve vector names absent as XML type definitions; the test now checks
that they are not selected. GNAT rejected positional aggregate boxes,
generic instantiations used directly as overload bodies, and missing test
operator visibility. The ABI width mutant was originally rejected by the
signed range check before its intended layout check; the oracle now runs
layouts before ranges. The first clean regression run caught an extra native
kernel release attempt during finalization. Finalization now preserves the
previous single kernel release attempt; the second pass is restricted to
buffer cleanup. The native local-memory discrepancy is reproducible in both
the managed and independent Raw query and is not an Ada accounting failure.
Hosted results apply to the exact CI-tested merge-preview tree.

## OPENCL-010-R1: pending cleanup after failed kernel finalization

Reviewed HEAD `3d881e92d45d747a0f97c0e810ca0dc65eba472e` skipped all buffer
cleanup when the one native kernel release failed during finalization.
R1 retries the independent pending reference once without releasing any
potentially active argument references. Closed-owner cleanup is unchanged.

R1 adds three fixture scenarios (49 checks): failed candidate rollback,
failed superseded release after a committed replacement, and a candidate
release that fails until the fixture disarms it. The replacement test uses
the same buffer identity for the superseded reference and one still-active
slot. Before fixture recovery, each test verifies one kernel release attempt,
one pending release attempt, the live slot identities and exact remaining
reference counts. The fixture then explicitly releases the kernel first and
recovers all remaining references. Final attachment checks include these
objects.

The corrected fixture was built against the reviewed source in a disposable
tree before the fix. All three scenarios, selected independently, rejected
the reviewed implementation at the pending-release-count assertion. They
pass on R1, and restoring the faulty finalization guard is now a required
runtime rejection in the disposable mutation suite. All 167 previous negative
controls and 14 unmodified controls remain in place.

## Reproduction

With the native PoCL ICD selected (`OCL_ICD_VENDORS`), run from the checkout:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
for suite in queue buffer program kernel argument; do
    python3 "tools/tests/verify_${suite}_loader.py" || exit
done
alr -n build
alr -n test
for suite in buffer program kernel argument; do
    for i in $(seq 20); do timeout 30 "./tests/${suite}s/bin/${suite}_mock" || exit; done
done
for suite in abi discovery context queue buffer program kernel argument; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

The consumer check stages only the manifest, project file, license, Ada
library and Ada examples; it does not need generator inputs, Python, a C
test fixture or coverage reports. The hosted workflow runs the minimum
Python version and both native Linux runners without cross-compilation.