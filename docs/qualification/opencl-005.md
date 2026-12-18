# OPENCL-005 qualification

## Baseline and scope

The incorporated `origin/main` is `35f4535ccaca9357a2f4dc6c1a4258c3443661d3`
(tree `67a0d4f13f76fb4ed9033a0fe17224d5f8f7f306`), the merge commit of
[OPENCL-004](https://github.com/zackboll/opencl_ada/pull/3). Its [hosted run](https://github.com/zackboll/opencl_ada/actions/runs/50229174635)
passed on native Linux x86-64 and AArch64 and Python 3.10. Before implementation,
the 51 generator tests, 16 raw ABI mutations, 98 deterministic discovery
scenarios, 5 discovery mutations, all 19 typed information queries, PoCL and
empty ICD checks, and both independent consumers passed locally. No baseline
repairs were needed.

| Generated coverage | OPENCL-004 | OPENCL-005 | Registry inventory |
| --- | ---: | ---: | ---: |
| Commands | 4 | 9 | 252 |
| Types | 16 | 20 | 249 |
| Constants | 33 | 44 | 1,334 |
| Synthesized null handles | 2 | 3 | — |
| Synthesized callback types | 0 | 1 | — |

The [coverage report](../../generated/coverage.md) inventories declarations,
not runtime feature availability. `verify_raw_baseline.py` checks every
baseline Raw line and complete declaration against the immutable merge commit,
including names, formals, types, values, handle completions and external
symbols. It also checks every formerly selected coverage row and synthesized
helper, and verifies that the pins and Apache-2.0 license remain unchanged.
See [provenance](../provenance.md) for upstream attribution and independent
implementation.

## Context contract and oracles

The [architecture record](../architecture.md#managed-context-ownership-and-queries)
defines the public API, explicit device/platform selection, bounded native
storage, malformed response rules, and limited one-reference ownership.
Explicit failure to close preserves the handle and native code. Finalization
tries once when still open; it suppresses exceptions and cannot guarantee a
failing runtime freed anything. Nothing is retained implicitly. `Borrow` never
transfers ownership. Use of the same owner concurrent with mutation or
finalization requires caller synchronization. Reference counts are snapshots
for diagnostics, not evidence that a release is (or is not) owed.

The [ABI oracle](../../tests/contexts/abi/context_oracle.c) compiles independent
GNU ld wrapper declarations against the pinned Khronos headers. It checks
context handle size/alignment and direct returns (including null), selector
layout and all 11 new constants, `intptr_t` and property word size, alignment,
signedness and range. It checks thin const input pointers, the platform key,
C pointer-to-`intptr_t` representation, native stride and termination, retained
and released identity, optional status pointers, native `size_t` output and
original status. A POSIX foreign thread calls a library-level Ada callback
through a C-declared profile and is joined before its arguments leave scope.
The Ada callback verifies parameter order, original pointers, native-width
size, `user_data` round-trip, foreign-thread origin and exception containment.
The oracle also exercises null callbacks and does not depend on a driver
triggering an asynchronous error. The [ABI policy](../abi.md#context-creation-and-callbacks)
explains required callback/user-data lifetime and unsupported trampolines.

The deterministic lifecycle fixture separately interposes the real Raw
imports. It tracks distinct platforms and devices, exact list order, property
words, filter bits, native live references and call counts. The **42** named
scenarios exercise argument and overwrite rejections, native errors and
malformed creation status/handle pairs, close/no-op and finalization, failed
release and retain, exception unwinding, typed queries and malformed writes,
bounded growth, limits and exact identity forwarding. Two independent Ada
tasks rendezvous during creation, reference-count query and release. At the
query boundary their distinct output addresses are live simultaneously; one
caller gets a native error and the other receives full-width values and the
expected device array. No same-owner concurrent mutation is claimed.

## Mutations and native runtime

The two unmodified context controls must build and run first in their
respective disposable workspaces. The context ABI runner rejects ten
mutations (handle representation; `intptr_t` width and signedness; property
layout; creation order; external symbol; callback order and width; callback
and `user_data` forwarding). It accepts a reject only at the intended compiler,
linker, or runtime boundary. The seven lifecycle mutants compile and must be
rejected by the matching lifecycle diagnostic: missing, duplicate or premature
release, stale owner state, wrong context identity, ownership published after
failure, and wrong platform word. The C oracles check counts and pointers before
reading any input buffers, and malformed returned sizes do not write outside
their supplied capacities. The previous 16 ABI and 5 discovery mutation gates
are unchanged.

On local native Linux x86-64 (Alire 2.1.1, GNAT/GCC 16.1.0, GPRbuild 26,
ocl-icd 2.3.3 and isolated PoCL 6.0), the ABI and lifecycle checks passed.
PoCL exercised both creation paths, all four typed context queries and
representative Raw comparisons, explicit close, repeated create/close and
finalization, independent owners and safe invalid arguments. Both empty-ICD
paths and the existing discovery qualification passed. The raw, typed discovery
and managed context consumers each built and ran from the checkout and from a
staged Ada-only copy without Python or Khronos inputs. The context example ran
both explicit close and early scope exit. GNATdoc 26 generated public HTML.

The generator suite has **63** tests (51 baseline plus 12 context tests); it
passed locally on CPython 3.10.19 and 3.13.5, including three byte-identical
regenerations per interpreter with different working directories and hash
seeds. Pinned input verification, committed artifact checks and whitespace
checks are required on the delivery tree.

The hosted matrix runs native Linux x86-64 and AArch64, with an independent
Python 3.10 job. Refer to the delivery PR for the exact HEAD and merge-preview
tree and hosted job conclusions. Baseline or local results are not a claim
about the delivered tree on AArch64. Windows, macOS, 32-bit targets, arbitrary
property extensions, managed retain and high-level asynchronous callback state
are not qualified. An in-process native runtime must honor storage bounds and
reference ownership; it cannot be sandboxed by these Ada checks.

## Reproduction

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
alr -n build
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr -n test
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd sh tools/tests/qualify_consumer.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
python3 tools/tests/qualify_abi_mutations.py
python3 tools/tests/qualify_discovery_mutations.py
python3 tools/tests/qualify_context_mutations.py
git diff --check origin/main HEAD
```