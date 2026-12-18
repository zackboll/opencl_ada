# OPENCL-009 qualification — named kernels and typed metadata

## Baseline and provenance

[PR #7](https://github.com/zackboll/opencl_ada/pull/7) is merged. Starting
`origin/main` was `10b0a88a9ebdd431675948860a9f2c18c482474c`, tree
`27cb44d44fada420ca241a78a378c4a347047256`, identical to the OPENCL-008
delivery tree. The [merged baseline CI](https://github.com/zackboll/opencl_ada/actions/runs/50351027694)
passed on Python 3.10 and native Linux x86-64 and AArch64. A fresh local archive
passed pin integrity, regeneration, 79 generator tests, the five deterministic
suites (98 discovery, 42 context, 53 queue, 50 buffer, 75 program; total 318),
111 negative and ten unmodified controls, six independent consumers in both
checkout and staged distribution builds, and GNATdoc. There were no baseline
count differences. The local PoCL ICD was run from a user-local Debian package
extraction because the system vendor directory did not contain a PoCL ICD.
No Khronos pins, attribution or licensing changed.

| Registry inventory | Registered | Generated before → after | Deferred before → after | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| Commands | 252 | 28 → 33 | 170 → 165 | 54 |
| Types | 249 | 34 → 37 | 136 → 133 | 79 |
| Constants | 1334 | 84 → 99 | 1181 → 1166 | 69 |

Synthesized declarations: 11 → 12 (`Null_Kernel`). The declaration gate
compares complete Raw declarations and selected coverage identities against
OPENCL-004 through OPENCL-008. The new commands are OpenCL 1.0 declarations;
see [ABI and selector availability](../abi.md#kernel-information-and-work-group-information)
for the historical work-group selector and OpenCL 1.2 attribute differences.

## Qualification design and local observations

- **Generator:** 81 tests, including two new tests covering the five profiles,
  intentionally excluded commands, and selector typedefs. The minimum-version
  gate uses Python 3.10 and regenerates in isolated directories under three
  different hash seeds.
- **ABI:** One C layout/alignment/null check, 15 C constant checks, ten
  scripted calls across all five wrappers, and one script-completion check.
  The oracle uses pinned-header prototypes and constant values. It verifies
  two creation pointer cases, writable status, opaque results, explicit
  device/identity forwarding, nullable size-output pointers, full-width
  `size_t` and `cl_ulong`, and exact size, alignment and ordering of the
  native `size_t[3]` output. The five actual loader exports are checked separately.
- **Mock:** 81 new scenarios (399 total with the previous suites), including
  exact name bytes and terminating NUL, contradictory creation replies, release
  retry and failure, invalid selectors/devices, and malformed or changing
  query sizes. Two Ada tasks rendezvous in C during one string fill and one
  work-group fill with disjoint native buffers and out sizes. This uses a
  condition variable, not timing or sleeps. The fixture separately counts
  attachments and native refs. It verifies that an externally retained kernel
  keeps the Program attached even after its managed owner empties, that the
  last native kernel release removes the final attachment, and that subsequent
  Program destruction removes its Context attachment. No destroyed native
  handle is dereferenced in the real ICD test.
- **PoCL:** Four cycles (two explicit and two finalized parent-owner paths),
  each builds for one explicit CPU and creates `zero_args`, `add`, and
  `required`. Exact names, argument counts (0, 3, 0), all six kernel queries,
  and all five work-group queries agree with separate Raw reads. Invalid name
  and pre-build creation report `-46` and `-45`; build with attached kernels
  reports `-59`. The two explicit cycles also exercise a retained native
  kernel after its Ada owner closes. No arguments are bound and no kernels
  execute. On local Linux x86-64, PoCL `6.0+debian` (OpenCL 3.0, LLVM
  `18.1.8`, driver `6.0+debian`) reports the `cpu-skylake-avx512-AMD Ryzen 9
  7945HX with Radeon Graphics` CPU, device-wide and tested kernel limits of
  4096, preferred multiple 8, and local/private bytes 0. The dimension triples
  are `(0, 0, 0)`, `(0, 0, 0)`, and `(2, 3, 1)`. Attribute byte counts
  excluding NUL were 0, 0 and 47; vendor formatting is not asserted.
- **Consumer and docs:** `examples/kernels` consumes only managed public
  APIs and queries a kernel after explicit Program closure. Qualification
  builds and runs all seven standalone Alire consumers in both checkout and
  Ada-only staging (no generator, vendored Khronos files, C shim or reports).
  GNATdoc checks public HTML for the Kernel API in addition to Buffer and Program.

The same native Linux x86-64 and native Linux AArch64 hosted jobs exercise
the complete campaign. Runtime, device and capability observations in each
job apply only to the tested integrated revision and ICD. The local x86-64
values above are not expectations for either hosted machine.

## Mutation controls and first attempts

The 111 previous negative and ten previous unmodified controls are retained.
The kernel suites add ten ABI defects (nine intended runtime rejections and
one misspelled export rejected by the linker) and 18 behavioral defects
(intended runtime rejections), with a passing unmodified control for each
suite: 139 negative and 12 unmodified controls in total. The tests mutate
disposable copies outside the library checkout. See the
[control inventory](../../tools/tests/qualify_kernel_mutations.py) for each
defect and its expected diagnostic.

First-attempt logs were kept locally. Alire rejected an overlong test crate
description; it was shortened. The first Ada mock builds caught an invalid
multi-object initialization and missing visibility of the `Interfaces`
unsigned operators. The first mutation campaign rejected a premature-release
mutant during cleanup instead of surfacing the original lifecycle failure.
The fixture now asserts that each accepted creation has its one live native
reference. The second run showed that finalization could mask the missing
state-clear assertion too. The driver now emits the original failing check
before unwinding owners, so the runner can identify the intended rejection.

## Reproduction and limits

Select a native PoCL ICD and run from the checkout:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
for kind in queue buffer program kernel; do python3 "tools/tests/verify_${kind}_loader.py" || exit; done
alr -n build
alr -n test
for kind in buffer program kernel; do
    for i in $(seq 20); do timeout 30 "./tests/${kind}s/bin/${kind}_mock" || exit; done
done
for suite in abi discovery context queue buffer program kernel; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

Bounds cannot sandbox a faulty in-process ICD, enforce timeout/cancellation
or limit native internal allocations. Synchronize operations on any one
owner. Counts are observations and metadata is not an atomic snapshot.
No claim is made for GPUs, other ICDs, non-Linux ABIs, or every feature of an
OpenCL version. The next scope is argument binding and argument-dependent
local memory accounting, not launch validation or execution.