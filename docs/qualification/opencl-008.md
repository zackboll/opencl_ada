# OPENCL-008 qualification — source programs and synchronous builds

## Baseline and provenance

[PR #6](https://github.com/zackboll/opencl_ada/pull/6) is merged. The starting
`origin/main` is `1965bfdbc282fa8db3ea92a5976c5850a5620248`, tree
`bec9e9cec577dbf8e0c54c50e7d17639f1d29dee`, identical to the OPENCL-007
delivery tree. The [merged baseline CI](https://github.com/zackboll/opencl_ada/actions/runs/50343762453)
passed on Python 3.10, native Linux x86-64 and native Linux AArch64. A fresh
local baseline archive passed pin verification, 75 generator tests,
regeneration, the native regression suite (98 discovery, 42 context,
53 queue and 50 buffer scenarios), and all five consumers in both checkout
and staged builds. The expected 79 negative and eight unmodified mutation
controls are unchanged and were also rerun locally against OPENCL-008.
There were no unexpected baseline differences. The Khronos inputs,
attribution and Apache-2.0 license are unchanged.

| Registry inventory | Registered | Generated before → after | Deferred before → after | Unsupported before → after |
| --- | ---: | ---: | ---: | ---: |
| Commands | 252 | 22 → 28 | 175 → 170 | 55 → 54 |
| Types | 249 | 30 → 34 | 140 → 136 | 79 → 79 |
| Constants | 1334 | 68 → 84 | 1197 → 1181 | 69 → 69 |

Synthesized declarations: 8 → 11 (null program, source pointer element,
build callback). The one formerly unsupported command moved to generated
because of the narrowly selected `const char **` lowering. The compatibility
gate compares complete declarations and selected coverage identities back
through OPENCL-004, including OPENCL-007.

## Qualification design and local observations

- **Generator:** 79 tests (four new), including wrong pointer depth, base,
  constness and selection, signed status, and callback lowering. Python
  3.10.19 passed input validation, deterministic regeneration across hash
  seeds and working directories, and artifact freshness.
- **ABI:** Two layout/constant entry points, 15 scripted calls covering all
  six imports, and one library-level C-to-Ada callback invocation on the
  calling thread. The C fixture uses prototypes checked by the pinned header.
  It validates two distinct input pointers, an explicit embedded zero byte,
  a C write to a source slot, nullable arguments, 32-bit unsigned counts
  with the high bit set, and native sizes above 32 bits without large
  allocations. The six actual system loader exports are checked separately.
- **Mock:** 75 scenarios, including one-MiB exact source, nondefault string
  and list bounds, contradictory creation responses, retained references,
  native program/queue/buffer attachments, release retry and failed
  finalization, build selection and budgets, all signed states, sized
  diagnostics, changing sizes and malformed data. Two independent Ada tasks
  rendezvous inside C during builds and again during log fills with disjoint
  buffers, without sleeps. The suite passed 20 consecutive local runs.
- **PoCL:** Four cycles (two after explicit parent close, two after parent
  finalization); each independently compares four program queries, initial
  and final build status, options and logs with Raw. Valid builds returned
  `CL_SUCCESS` (`0`) and reported `CL_BUILD_SUCCESS` (`0`). Invalid source
  creation succeeded; each build returned `CL_BUILD_PROGRAM_FAILURE` (`-11`)
  and reported `CL_BUILD_ERROR` (`-2`) with the owner still open. No kernels
  were created or executed. On local native Linux x86-64 the successful logs
  were empty and failed logs were 177 bytes, identical to the Raw bytes.
  The exact 178-byte native budget including NUL succeeded and 177 bytes
  returned `Resource_Limit` without a partial value. Lengths and wording
  are not portable. The local runtime was PoCL `6.0+debian` (OpenCL 3.0,
  LLVM `18.1.8`), driver `6.0+debian`, platform `Portable Computing Language`,
  and device `cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`.
- **Consumer and docs:** The new example uses managed APIs only and runs
  both valid and deliberately invalid compilation. The qualification script
  builds and runs all six examples against both the checkout and a staged
  Ada-only distribution. GNATdoc checks public HTML for the Program API
  while preserving the existing buffer API check.

Native hosted qualification is configured for x86-64 and AArch64. Results
on either architecture apply only to the tested delivery tree and runtime
printed in its job log; local x86-64 results do not establish AArch64 support.

## Mutation campaign and first-attempt evidence

The previous 79 negative and eight unmodified controls are retained. The
program campaign adds nine ABI defects (eight runtime checks and one
misspelled export rejected by the linker), 23 behavioral defects (compiled
and rejected at the intended runtime assertion), and one passing unmodified
control per suite. Copies are disposable and outside the production tree.

First-attempt logs were retained locally. The ABI driver initially lacked
visibility of the C unsigned division operator, and the first callback
driver used a nested subprogram that required a trampoline. The qualified
callback is library-level and does not need an executable stack. The mock
first build caught an explicit C pointer comparison, use of a device-only
view for a platform identity, and missing native size-operator visibility.
The live driver initially used an object-image attribute on an expression;
the qualified form applies the type's image function. The mutation runner
rejected an ambiguous build-count edit and rejected a reversal mutation that
failed early on array bounds. The final reversal uses a one-based aggregate
and must reach the independent native ordering assertion.

## Reproduction and limits

Select a native PoCL ICD, then run:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
for kind in queue buffer program; do python3 "tools/tests/verify_${kind}_loader.py" || exit; done
alr -n test
for i in $(seq 20); do
    timeout 30 ./tests/buffers/bin/buffer_mock && timeout 30 ./tests/programs/bin/program_mock || exit
done
for suite in abi discovery context queue buffer program; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

Bounds do not sandbox a faulty in-process ICD, limit its internal memory or
give synchronous builds a timeout or cancellation. Serialize operations on
the same owner. Separate metadata queries are not atomic. See the [contracts](../architecture.md#managed-source-programs)
and [roadmap](../roadmap.md) for excluded scope.