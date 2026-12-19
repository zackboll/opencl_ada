# OPENCL-013 qualification: asynchronous NDRange and in-flight lifetime

## Baseline and scope

[PR #11](https://github.com/zackboll/opencl_ada/pull/11) was merged before
production changes. The fetched `main` was
`703e7ae9784566187292f5d426c209e4d0155fd8`, tree
`b06029f4dc9c0772588f3176a6ebfd743983407a`, exactly as requested. The detached
baseline passed the local native, generator, Raw compatibility, loader,
consumer, repetition, documentation, no-ICD and mutation gates. The
[baseline main workflow](https://github.com/zackboll/opencl_ada/actions/runs/50435584047)
passed Python 3.10, Linux x86-64 PoCL and native Linux AArch64 PoCL.

| Inventory | Baseline | OPENCL-013 |
| --- | ---: | ---: |
| Generated commands | 42 | 42 |
| Generated registry types | 44 | 44 |
| Generated registry constants | 131 | 132 |
| Synthesized declarations | 12 | 12 |
| Generator tests | 85 | 85 |
| Discovery/context/queue/buffer/program/kernel scenarios | 399 | 399 |
| Argument checks | 168 | 168 |
| Synchronous execution scenarios | 51 | 51 |
| Managed event scenarios | 40 | 40 |
| Asynchronous fixture scenarios | 0 | 61 |
| Existing negative / unmodified controls | 222 / 18 | 222 / 18 |
| New async production negatives / fixture-model negatives / unmodified | 0 / 0 / 0 | 22 / 3 / 1 |
| Independent Alire consumers | 10 | 11 |

The only Raw addition is the registry-defined `CL_COMMAND_NDRANGE_KERNEL`.
The previous signature and selected coverage rows, Khronos pins, provenance,
and ABI representations are unchanged. The independent C oracle now also
checks the command-type constant and empty-list dispatch with writable output.
The existing high-bit dimension/count and native-size geometry probes remain,
as do distinct ordered dependencies and separate output/event-list storage,
exact native failures, and the separate loader checks.

## Contract and example

Use `OpenCL.Execution.Run` to enqueue once without events and call `Finish`
once after acceptance, never after failed enqueue. Use
`OpenCL.Events.Execution.Enqueue` to obtain an event without waiting for
execution. Both use the same preflight for launch geometry, executable and
argument state, and retain the existing conservative local-memory check:
native bytes plus managed dynamic bytes must fit, even where the runtime
already includes the dynamic bytes in its observation.

The [standalone Ada example](../../examples/async_execution/src/opencl_async_execution.adb)
contains full setup, scalar/buffer binding, recovery and cleanup. Its essential
dispatch sequence is:

```ada
A.Enqueue (Producer_Queue, Producer, [256], E.No_Dependencies, Produced, Submission,
           Global_Offset => [2]);
Submitted ("enqueue producer", Producer_Queue);
Q.Flush (Producer_Queue, Outcome);
Check ("submit producer", Outcome);
A.Enqueue (Consumer_Queue, Consumer, [256], [E.Borrow (Produced)], Consumed, Submission,
           Global_Offset => [2]);
Submitted ("enqueue consumer", Consumer_Queue);
E.Close (Produced, Outcome);
Check ("release producer event", Outcome);
E.Wait (Consumed, Outcome);
```

Inspect the enqueue classification before continuing (see the
[phase and recovery table](../architecture.md#managed-asynchronous-execution)).
For validation rejection, report the phase, launch step, and exact metadata
status when present; no command was enqueued. For native enqueue failure,
report the exact code regardless of output inconsistency. An unexpected event
on native failure is unowned. For `Accepted_Without_Event`, the command was
accepted: explicitly synchronize the same queue with `Finish`, never retry,
and do not treat queue completion as a command-specific status. For `Accepted`,
check both the wait result and event execution status before reading the output.
A negative command status and a native wait error are distinct. Profiling is
optional and is measured by the native device, not by a host clock.

Same-context dependencies can be borrowed from different queues. The binding
does not flush producer queues. Order cross-queue progress explicitly, and
arrange synchronization with argument changes, owner release and conflicting
access. Event release is neither wait nor cancellation. The test watchdog is
not a production timeout. Managed buffer transfers remain blocking.

## Independent fixture and mutation controls

The asynchronous mode of the [execution driver](../../tests/execution/mock/execution_mock.adb)
replays the existing scripted rejections through the public asynchronous API,
plus additional metadata, dependency, malformed output, overlap and lifecycle
cases. Scenarios count distinct scripted launch outcomes, not every assertion,
native call or owner release. The C model independently captures scalar,
buffer and local argument state, acquires command and event attachments, and
uses explicit test progression to end work and release attachments. It checks
pending status, no hidden calls, exact forwarding and separate output, list
and geometry storage while two native enqueue calls overlap. It distinguishes
command execution `-56781` from wait failure `-14`, then completes the
unrelated command. In the snapshot graph, both input slots alias the same
buffer for each launch; failed replacement does not affect the earlier
snapshot. Independent expected results are 95 and 137.

The [async controls](../../tools/tests/qualify_async_mutations.py) separate Ada
production faults from native fixture faults. The latter remove command buffer
or dependency attachments, or substitute current kernel arguments at
completion; they are not counted as production faults. Earlier execution
controls still require their original diagnostic and detection mechanism:
validation and geometry anchors moved to `opencl-nd_ranges.adb`; synchronous
event-argument and duplicate-enqueue anchors now target the `Run` dispatch
call. Narrowing controls adapt the new internal conversion to keep the
intentional ABI defect buildable. The omitted-pointer control selects the
original synchronous probe explicitly after a second null-geometry call was
added. No prior control was removed or permitted to fail earlier.

## Pinned lifetime rules and real computation

The [provenance record](../provenance.md) links the pinned release and
argument clauses. Managed slot references last from assignment to replacement
or cleanup. Native attachments keep accepted commands, buffers, kernels,
programs, queues and events alive as needed. The application owns the event
reference returned by native success, not the command itself. Neither the
fixture's model increments nor an observed PoCL reference count are evidence
of a required native count. No speculative managed retain is issued.

The [live test](../../tests/execution/async_live/execution_async_live.adb)
uses user events for genuinely pending return and negative dependency tests.
The pinned specification requires setting a waited-on user event's status
before any non-event OpenCL object release. For pending non-event closure and
replacement the test instead gates commands behind an event from a test-only
C native kernel on a dedicated queue; the helper never touches Ada objects or
calls OpenCL from the worker. This qualification requires PoCL's advertised
`CL_EXEC_NATIVE_KERNEL`, not a capability required by the managed API.

While the native gate holds work, the live test explicitly closes or finalizes
the input, kernel, program, context and original queue owners. It verifies
pending state again after scope exit and uses independent output owners and an
open readback queue. In the out-of-order graph it releases the producer event
with no spare app-owned reference; the subsequent consumer proves progress.
The in-order graph separately retains a legitimate native profiling reference
before releasing the managed producer event. Both graph modes verify 32
outputs each for the cross-queue graph and both argument snapshots, plus
prefix and suffix sentinels. The two pending enqueues use the same kernel but
different input/output identities, biases 7/43, and local sizes and byte
requests 2/4; each output is checked with an independent host calculation.

Local Linux x86-64: PoCL 6.0+debian, OpenCL 3.0, LLVM 18.1.8,
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`, queue property
masks 2 (in-order + profiling) and 3 (out-of-order + profiling). The two
sentinels on either side of each array were `165`. The first six output
elements were graph `69 95 127 165 209 3`, snapshot A `47 36 69 58 91 80`,
snapshot B `55 62 71 50 95 110`. User status `-1001` yielded native wait `-14`
and a dependent command status of `-1`; only negativity is required for the
dependent command. Example matching managed/C profiling observations in ns:

| NDRange | Queued | Submitted | Start | End |
| --- | ---: | ---: | ---: | ---: |
| In-order producer | 90575799846987 | 90575799890509 | 90575799892903 | 90575799893635 |
| In-order consumer | 90575799850935 | 90575799894476 | 90575805460188 | 90575805628694 |
| Out-of-order consumer | 90575887152496 | 90575887376957 | 90575887378911 | 90575887379632 |

Full values, runtime versions and fresh timestamps are reported in native CI
logs. Merge-preview tree verification and hosted job links are delivery
evidence, not inferred from local tests. No GPU, non-Linux, 32-bit host, or
nonblocking host-memory lifetime qualification is claimed.

## Reproduction

Use the PoCL ICD and execute the checks in the
[CI workflow](../../.github/workflows/ci.yml), including `alr -n test`,
20 bounded reruns of `./tests/execution/bin/execution_mock --async`, the
prior test repetitions, old and new mutation campaigns, GNATdoc, empty ICD,
and all eleven consumers both from checkout and from the Ada-only stage.

First-attempt tooling failures were retained in the local logs. The baseline
repetition command used the wrong plural directory for `execution`; the
corrected sequence reran all 20. The stock local Ubuntu container did not
include Python 3.10; the baseline and delivery minimum-version gates run in
the hosted Python job. The initial live build needed an initialized aliased
readback array to match the unconstrained formal. The old ABI mutations
needed unchanged dispatch selection in the oracle, an explicit synchronous
anchor for the omitted pointer, and a narrowing conversion in the shared
call site. The async shared-storage mutations needed explicit conversion of
the modular count for comparison, so they build and reach the native
distinct-storage assertion instead of failing at compile time.