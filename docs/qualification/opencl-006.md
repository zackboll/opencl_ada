# OPENCL-006 qualification — managed command queues

This record describes the original OPENCL-006 implementation. Its loader
requirement was superseded by [OPENCL-COMPAT-001](opencl-compat-001.md).

## Baseline and coverage

Baseline: merged `origin/main` `458f59f56b1ffb4389d0432fc0cca05f2a61b22b`,
tree `904f2ff12b4665715d4c46ae5073201f92ea45fb` (OPENCL-005). Before
implementation the local run passed 63 generator tests, 98 discovery
scenarios, 42 context lifecycle scenarios, 38 mutation controls, PoCL,
empty ICD and all three checkout/staged examples. The input pins and
Apache-2.0 license are unchanged. The compatibility gate checks the exact
prior Raw declarations and coverage identities from OPENCL-004 and OPENCL-005.

| Inventory | Registered | Generated before → after | Deferred before → after | Unsupported |
| --- | ---: | ---: | ---: | ---: |
| Commands | 252 | 9 → 16 | 188 → 181 | 55 |
| Types | 249 | 20 → 25 | 150 → 145 | 79 |
| Constants | 1334 | 44 → 52 | 1221 → 1213 | 69 |

Synthesized declarations: 4 → 6 (`Null_Command_Queue` and the typed
`Queue_Properties_Key`, a second Ada use of the existing selector's registry
definition). The generator suite expands from 63 to 71 tests. See the
[generated inventory](../../generated/coverage.md) and [provenance](../provenance.md).

## API and native contract

`OpenCL.Command_Queues` provides a limited owner, explicit `Create`,
`Close`, `Is_Open`, `Borrow`, `Flush`, `Finish`, `Associated_Context`,
`Associated_Device`, `Reference_Count` and `Properties`. `Host_Properties`
requests in-order execution by default, with independent out-of-order and
profiling options. The caller supplies an open context owner, borrowed
device and explicit `Legacy` or `With_Properties` path. There is no device
enumeration inside creation, no version-string dispatch and no fallback.
The runtime validates compatibility and capabilities; failures preserve
the original status and never silently remove requested properties.

Legacy creation is core 1.0, deprecated in 2.0; property-based creation is
core 2.0. The static managed package references both symbols, so even a
legacy-only managed consumer needs a loader exporting both. Symbol presence
is checked separately from device support. The selected ICD must implement
the chosen path and requested capabilities. No extension dispatch or
compatibility claim for older loaders is made.

`cl_command_queue_properties` is an unsigned 64-bit bitfield through
`cl_bitfield`. The modern list is three aligned `cl_queue_properties`
words through `cl_properties` and `cl_ulong`: key `CL_QUEUE_PROPERTIES`,
mask and zero. This is not the signed pointer-sized `cl_context_properties`
ABI. The fixed list is bounded by a division-based storage check and lives
throughout the call. Information results use aligned fixed storage, exact
reported byte counts and non-null identities; masks preserve unknown bits.
The reference count is observational only.

The pinned `clReleaseContext` contract defers destruction until the
context's reference count is zero **and** attached objects including
queues are released. The queue holds no Ada pointer to the parent and the
binding issues no extra context retain. Associated context/device results
are borrowed identities; keep the issuing queue open during use. Serialize
creation, close and finalization with access to the same Ada owner; keep
the parent owner open during `Create`. Independent owners can be used
concurrently subject to OpenCL's native threading contract.

`Close` and best-effort finalization release only the owned queue
reference. Failed explicit release preserves the owner for retry; failed
finalization is not retried and does not propagate. Native release
implicitly flushes and need not destroy the queue immediately; the wrapper
does not call `Finish`. `Flush` issues prior work; `Finish` waits for prior
commands and may block for an implementation-dependent duration, with no
Ada cancellation or timeout guarantee. No commands or events are enqueued
by this milestone; profiling enablement does not qualify event profiling.

## Independent qualification

- The pinned-header C oracle checks all seven new symbol bindings and both
  creation signatures, handle size/alignment and returns, const list storage,
  selector and property types and values, distinct context/device forwarding,
  optional status pointers, full-width masks and `size_t`, and status propagation.
  Existing probes, including context callbacks, remain in the same qualification.
- The Ada lifecycle driver calls the production package and generated imports
  with a C fixture using ordered, thread-local scripts. It checks exact call
  counts and verifies live native references and attachments. After parent
  close its application reference is zero and its queue attachment remains;
  after the final queue reference is released the attachment is removed. Parent
  finalization, shared and independent parents, parent recreation, malformed
  creation, failed release/finalization, explicit raw retain/release and
  concurrent independent owners are included in the 53 scenarios.
- Nine ABI mutations exercise handle representation, property element and
  mask representation, argument order, context/device forwarding, termination,
  external symbol and information selector. Nine lifecycle mutations exercise
  missing, duplicate and premature release, missing clear, failed publication,
  incorrect associated identities, hidden parent retain and hidden cleanup
  `Finish`. The runners use disposable workspaces and require intended
  diagnostics; only the deliberately missing external symbol expects a link
  failure. The 38 previous negative controls remain separate.
- Local Linux x86-64 qualification passed 20 consecutive runs of all 53
  deterministic queue scenarios, all 18 new controls and all 38 previous
  controls. The 71 generator tests also passed with Python 3.10.20.
- Native PoCL tests on x86-64 and AArch64 are separate hosted lanes. The queue
  test compares all four queries against independent Raw calls, exercises
  both creation paths, profiling enablement, repeated creation and release,
  multiple queues, parent close/finalization, flush and finish. Out-of-order
  success is exercised only when advertised, otherwise the native unsupported
  status path is checked. The local x86-64 PoCL run advertised support and
  passed the out-of-order path. Hosted runs report results per delivered tree.
- The four independent Alire examples are built and run from the source checkout
  and from a staged Ada-only distribution. The new example displays queue
  properties and reference count, closes the originating context, uses the
  queue again and explicitly closes it. The staged tree has no generator,
  Khronos inputs or C test adapters.

Local commands (with a PoCL ICD selected for live runs):

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
python3 tools/tests/verify_queue_loader.py
alr -n test
for i in $(seq 20); do timeout 30 ./tests/queues/bin/queue_mock || exit; done
python3 tools/tests/qualify_queue_mutations.py
sh tools/tests/qualify_consumer.sh
git diff --check
```