# OPENCL-004 qualification

## Baseline and scope

The incorporated `origin/main` is `52d3643d6903d32ca60ff7873fae65059af822e2`
(tree `b45e29d8a3d07ac59bd3f08741d66ed0f064a813`). GitHub records [PR #2](https://github.com/zackboll/opencl_ada/pull/2)
merged at precisely that commit. Its [hosted baseline](https://github.com/zackboll/opencl_ada/actions/runs/50203759634)
passed the native Linux x86-64 and AArch64 jobs and the Python 3.10 job.
Before the changes, local x86-64 PoCL, empty ICD, 51 generator tests and all
16 ABI mutations passed. No baseline repairs were needed.

The [architecture record](../architecture.md) inventories the public packages,
two enumeration operations and 19 typed information queries (5 platform,
14 device), and specifies error/status conventions, borrowing, one-based
collections, limits, retry sequences, string and array representations, and
concurrency assumptions. Discovery adds no OpenCL imports or resource
ownership. No contexts, queues, buffers, programs, kernels, events or
callbacks are implemented. No new upstream inputs or third-party Ada binding
sources were used. See [provenance](../provenance.md) for license and attribution.

## Raw preservation and existing gates

The Raw Ada package, both coverage reports, all pinned Khronos files including
the integrity manifest, and `LICENSE` are byte-identical to the baseline.
Generated coverage is unchanged: **4 commands, 16 registry types, 33 registry
constants and 2 synthesized null handles**. Handwritten coverage is tracked
separately in the architecture record.

| Generated artifact | SHA-256 |
| --- | --- |
| `src/opencl-raw.ads` | `da4eb62c662190fec2cc9c3008607f0c30f90e8e3e34616b58afd00977a31b04` |
| `generated/coverage.json` | `28308162a5184c9951d8ece2209d08efe0c624f6966cc48d6b58360e851c9db5` |
| `generated/coverage.md` | `101e4372a6d442e54898e9633d70e4b788e62df85a02dc600db5ab15fc36055c` |

51 existing generator tests passed on CPython 3.10.19 and 3.13.5, including
three byte-identical regenerations per interpreter with different hash seeds
and working directories. Pinned-input verification and `--check` passed.
The unchanged ABI probes passed. All 16 independent mutations were rejected
by their pre-existing diagnostics (4 compiler, 3 linker, 9 runtime ABI
probes) and the unmodified control passed. The mutation script stages only
the Raw units so a handwritten client cannot mask the intended diagnostic.

## Deterministic mocks and concurrency

The separate `discovery_mock` executable uses the real Ada production packages
and generated imports. GNU ld resolves the four imports to a C fixture
compiled against the pinned headers; neither its hooks nor the linker wrap
options reach the production library or the separately linked live test.
The fixture requires every step to match operation, selector/filter, handle,
capacity, pointer presence and relevant native alignment. The Ada driver
checks typed values and error classification and the fixture rejects missing
and extra calls, including unexpected retries.

| Scenario family | Passed locally |
| --- | ---: |
| Platform enumeration | 14 |
| Device enumeration and arguments | 13 |
| Strings and byte limits | 22 |
| Scalars, native widths and Boolean | 12 |
| Work-item arrays and dimension counts | 20 |
| Independent concurrent Ada callers | 2 |
| **Total** | **83** |

Resource checks include platform/device count caps, limits reached during
growth, information-byte caps including fixed-size values, and native values
too large for Ada allocation arithmetic even with raised limits. Tests check
growth/shrinkage, zero results, null handles, unwritten slots, invalid
terminators, inconsistent counts, unrelated runtime errors without retry, and
exhaustion for enumeration, strings and arrays. The two callers rendezvous
inside the actual fixture on both enumeration and information calls, with
independent thread-local scripts. They obtain different counts and one receives
a value while the other retains its own runtime error; a process timeout bounds
the test in case a regression prevents a rendezvous.

## Native runtime and distribution

Local environment: Debian 13 Linux x86-64, Alire 2.1.1, GNAT/GCC 16.1.0,
GPRbuild 26.0.0, ocl-icd 2.3.3-1 and isolated Debian PoCL 6.0-6. PoCL was
selected via its own ICD directory and extracted library and data paths, not
through the host AMD ICD. The typed runtime test passed independent Raw
comparisons of all selectors, enumeration counts and four device filters
(`CPU`, `GPU`, `CPU or GPU` and `Default_Device`), observing one platform and
one device. The filters are compared with Raw, not hard-coded device
properties. Both the Raw and typed empty-ICD checks passed in separate
processes; the typed result preserved `CL_PLATFORM_NOT_FOUND_KHR`.

The standalone Raw and typed Alire examples built and ran against the checkout
and against a fresh staged Ada-only distribution containing no C fixture or
ABI test, generator, reports, upstream tree or other non-distribution files.
GNATdoc 26.0.0 generated public HTML from the GNAT-style comments.

The hosted matrix runs the same checks on `ubuntu-24.04` (x86-64) and
`ubuntu-24.04-arm` (native AArch64), with a separate Python 3.10 gate. No
local AArch64 result is claimed. The delivery PR records the exact tested
HEAD, tree, base and hosted run; the baseline run above does not qualify the
typed implementation. There is no Windows, macOS or 32-bit qualification.
The discovery API cannot guarantee atomic snapshots or protect an in-process
caller from a driver writing past a supplied buffer.

## Reproduction

With a system PoCL installation, run these from the root and repeat the
generator commands with Python 3.10:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
alr -n build
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr -n test
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd sh tools/tests/qualify_consumer.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
python3 tools/tests/qualify_abi_mutations.py
git diff --exit-code 52d3643d6903d32ca60ff7873fae65059af822e2 HEAD -- \
  src/opencl-raw.ads generated upstream/khronos LICENSE
git diff --check origin/main HEAD
```