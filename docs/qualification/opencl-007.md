# OPENCL-007 qualification — managed buffers and blocking transfers

## Baseline and generated coverage

[PR #5](https://github.com/zackboll/opencl_ada/pull/5) was verified merged.
The branch starts at `origin/main` `5a9fb9c66c8fd789243c93644815c495862f4338`,
tree `33c19f80104a8c40b050969e94b947f3d15ebebe`. The baseline passed 71
generator tests, 98 discovery, 42 context and 53 queue scenarios, native
x86-64 PoCL and 56 negative controls. The merged baseline's
[hosted run](https://github.com/zackboll/opencl_ada/actions/runs/50243341955)
passed on Python 3.10, native Linux x86-64 and native Linux AArch64. No
unexpected baseline count differences were found. The input pins and
Apache-2.0 license are unchanged; the compatibility gate protects exact
previous Raw declarations and coverage identities back through OPENCL-004.

| Inventory | Registered | Generated before → after | Deferred before → after | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| Commands | 252 | 16 → 22 | 181 → 175 | 55 |
| Types | 249 | 25 → 30 | 145 → 140 | 79 |
| Constants | 1334 | 52 → 68 | 1213 → 1197 | 69 |

Synthesized declarations: 6 → 8 (`Null_Mem`, `Null_Event`). Generator tests:
71 → 75. The six commands are core 1.0; two selected transfer error
constants first appear in 1.1. The [inventory](../../generated/coverage.md)
does not claim full version or feature support.

## Qualification design

The independent C oracle compiles against pinned Khronos headers. It checks
four layout/constant/null probes and fourteen scripted calls across all six
new imports. It exercises `size_t` values above 32 bits without allocating
that much memory. It checks both event-pointer forms, writable status and
event storage, memory handle returns, all five metadata layouts and host
array stride/size/alignment. The system loader's six actual exports are
checked separately from the linker-wrapped oracle.

The separate memory fixture uses native reference and attachment counters
and per-object byte storage. Fifty deterministic scenarios cover ownership,
malformed create/query replies, exact host addresses, native errors, local
transfer rejections, byte contents and concurrent operations. In its
concurrency case two native enqueues rendezvous using a condition variable
while each task holds separate owners and host arrays. Unexpected enqueues,
retains, releases, flushes and finishes are rejected. `size_t` is 64 bits on
both qualified ABIs; offsets up to its maximum are representable, and host
lengths with the declared `Integer` index cannot exceed it. The local tests
exercise range arithmetic at the native maximum; nonrepresentable lengths
are guarded, not fabricated using invalid Ada descriptors.

The native PoCL driver runs eight cycles, alternating explicit context
closure and scope exit. It compares all five typed metadata queries against
separate Raw calls, checks every transferred byte including surrounding bytes
and exact-end reads/writes, and uses a compatible second queue after closure
of the original queue. It rejects an incompatible queue. No GPU is needed.

The five independent Alire examples are built and run from a clean checkout
and from an Ada-only staged distribution. The new example uses no Raw
pointers, performs full and partial transfers and checks every outcome.

Local native Linux x86-64 used Portable Computing Language (OpenCL 3.0,
PoCL `6.0+debian`, LLVM `18.1.8`), driver `6.0+debian`, and device
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`. The buffer ABI,
all eight PoCL cycles, and 20 consecutive 50-scenario mock runs passed.
Hosted Linux x86-64 and native Linux AArch64 qualify the same tests and
record the actual PoCL platform, device and driver in each job log.

## Controls and first-attempt findings

The mutation campaign retains all 56 existing negative controls (16
base ABI, 5 discovery, 17 context, 18 queue), plus their six unmodified
controls. The buffer campaign adds 23 negatives and two unmodified controls:
eight ABI defects (seven intended runtime rejections, one linker rejection
for a misspelled export), and fifteen ownership/transfer defects, all of which
must compile and fail at their intended runtime checks. Positive controls
must build and run. Mutations only affect disposable source trees.

First-attempt logs were retained during qualification. Findings included:

- Ada requires separate generic instances and renaming bodies for the public
  query declarations; the first library build caught direct instantiations.
- Adding a transfer dependency on `cl_bool` changed the first missing-mapping
  diagnostic. The discovery test now isolates discovery so it still asserts
  the original constant diagnostic; transfer dependencies have separate tests.
- Explicitly aliased unconstrained Ada formals require an unconstrained
  nominal subtype on the actual. The examples and tests now initialize these
  objects by index-named aggregates. The empty-array case uses an explicit
  null index range to avoid a compiler overflow for `[]` at `Integer'First`.
- A positional call masked the ABI parameter-order mutation; named associations
  now make the mutation fail at the C offset/length assertion. Ownership
  assertions log before unwinding so a subsequent native call from finalization
  cannot hide the intended failure.
- The first GNATdoc wrapper looked for a title tag; the generated package
  uses an `h1` instead. The gate checks that heading and the public API names.

## Reproduction and limits

With a PoCL ICD selected, run:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
python3 tools/tests/verify_queue_loader.py
python3 tools/tests/verify_buffer_loader.py
alr -n test
for i in $(seq 20); do timeout 30 ./tests/buffers/bin/buffer_mock || exit; done
for suite in abi discovery context queue buffer; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

The mock is cooperative and in-process; it does not prove safety against a
broken ICD writing beyond supplied storage or validate actual device memory
ordering. PoCL checks real execution on CPU, not GPU or vendor portability.
The bounded blocking call does not provide a time limit or cancellation, and
a failed native read may have altered the destination. Callers must synchronize
owner mutation/lifetime and overlapping host access, and follow OpenCL's
rules for sharing device objects across queues. See the
[managed contracts](../architecture.md#managed-buffers-and-blocking-transfers)
and [roadmap](../roadmap.md) for deferred scope.