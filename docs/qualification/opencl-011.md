# OPENCL-011 qualification: synchronous NDRange and real computation

## Baseline and provenance

[PR #9](https://github.com/zackboll/opencl_ada/pull/9) was fetched and verified
merged into `main`. The starting commit was
`ee193e8bf29e4e71b1b672be468ad244e9a43a8f`, tree
`48335175f47210ada425b2a5b888c61354eec17d`, exactly the OPENCL-010-R1 head tree.
The checked baseline has 34 generated commands, 39 registry types, 102
registry constants and 12 synthesized declarations; 83 generator tests;
399 discovery/context/queue/buffer/program/kernel scenarios; 168 argument
checks and 34 argument ABI checks; 168 negative and 14 unmodified mutation
controls; and eight independent consumers. The detached baseline checkout
passed the local generator, regression, mutation, consumer and GNATdoc checks.
The baseline [main CI run](https://github.com/zackboll/opencl_ada/actions/runs/50388925667)
passed Python 3.10 and x86-64. Its AArch64 job passed native tests and consumer
checks but failed downloading GNATdoc (`curl` exit 28); subsequent steps in
that job did not run. Delivery CI still requires GNATdoc on both architectures
and uses bounded retries for the verified Alire archive download.

| Generated coverage | Before | After |
| --- | ---: | ---: |
| Commands | 34 | 35 |
| Registry types | 39 | 41 |
| Registry constants | 102 | 114 |
| Synthesized declarations | 12 | 12 |

The registry and separately pinned headers, attribution and Apache-2.0 license
are unchanged. The Raw baseline gate also protects the selected declarations
and coverage identities from OPENCL-010-R1. The Raw import is the original
OpenCL 1.0 entry point; nonzero offsets and the executable binary-type query
have their own version requirements. This is not complete OpenCL coverage.

## What the tests check

- The generator suite has 84 tests. The NDRange test locks the complete
  registry parameter shape, qualifiers and order. The independently pinned
  header oracle adds one C prototype check, one C width assertion, 20
  constant comparisons, a native layout comparison, a typed capacity query,
  two wrapped enqueue calls and a writable event-output comparison. The
  actual loader export is checked independently. The C fixture does not
  dereference arrays at its intentionally high raw count and dimension values.
- The deterministic fixture covers 51 scripted scenarios, including
  preflight rejection without enqueue or Finish, exact phase statuses for
  enqueue failures and accepted commands with unknown completion, and an
  explicit subsequent Finish on the same queue. Independent tasks rendezvous
  inside both native calls, with separate geometry storage and results.
  The fixture rejects unexpected phase order, object retains/releases and
  hidden event activity. The local boundary tests include a synthetic 32-bit
  device on a 64-bit host; 32-bit host ABIs are not qualified.
  The local ABI, mock and live execution suite passed 20 consecutive runs.
- The [execution mutation inventory](../../tools/tests/qualify_execution_mutations.py)
  defines seven ABI and 25 managed negative controls, with two unmodified
  positive controls. Each disposable case requires its named runtime
  assertion or linker diagnostic, not just a nonzero exit. Previous mutation
  inventories are retained and rerun independently.

## Local computation

Native Debian 13 x86-64 with GNAT 16.1.0, GPRbuild 26.0.0, Alire 2.1.1,
ocl-icd 2.3.3 and PoCL 6.0+debian (LLVM 18.1.8) used the CPU device
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`.

- The [standalone managed vector consumer](../../examples/vector_add/src/opencl_vector_add.adb)
  checks every one of 256 values against `(A + 3 * B + Bias) mod 256` with
  distinct input patterns and explicit cleanup.
- The live test verifies the values consumed for all eight integer scalar
  widths/signs and the exact binary32 and binary64 output bits. FP64 was
  advertised and executed. The first launch writes to a buffer whose host
  owner has closed; another independent kernel copies it to a managed owner
  for host readback. A later launch verifies replacement of both that buffer
  binding and the signed scalar value.
- Barrier-dependent local-memory reduction checks six groups of four, then
  three groups of eight after replacing the dynamic argument allocation.
  Managed requests were 16 and 32 bytes; PoCL reported zero native kernel
  local bytes, and the device reported 1,048,576 bytes. These are separate
  observations, not inferred actual consumption.
- The required uniform 2D launch verifies 24 work-items with local size
  `(2, 3)`; the 3D launch verifies 60 work-items with runtime-selected local
  size. Both use nonzero offsets. Nonconstant atomic increments detect missed
  and repeated indices; every non-target location retains its sentinel.
- Both in-order and advertised out-of-order queues were exercised. Writes
  and prior kernels completed before dependent launches. The two cycles
  exercise parent closure and finalization, independent kernels sharing one
  program, buffer retention, and explicit and automatic cleanup.

The [managed execution contract](../architecture.md#managed-synchronous-execution)
documents the conservative resource policy, recovery from unknown completion,
native lifetime and caller synchronization. CPU computation is not GPU
qualification. See the PR's native job logs for delivery-specific hosted
architectures, runtime versions and outcomes.

## Reproduction

With the PoCL ICD selected, run the commands below from a clean checkout:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
for suite in queue buffer program kernel argument execution; do
    python3 "tools/tests/verify_${suite}_loader.py" || exit
done
alr -n build
alr -n test
for i in $(seq 20); do
    for mode in abi mock live; do
        timeout 90 "./tests/execution/bin/execution_$mode" || exit
    done
done
for suite in abi discovery context queue buffer program kernel argument execution; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

The consumer gate runs all nine independently pinned crates in both the
checkout and an Ada-only staged distribution. Initial local logs recorded
the generator's formal-name collision, Ada operator visibility, a null-array
aggregate edge case, and two mutation setup errors. The null managed vectors
now have explicit null bounds, native optional arrays use indexed aggregates,
and mutation representations are legal Ada so the intended native assertions
can reject them. No previous inventory denominator was changed.