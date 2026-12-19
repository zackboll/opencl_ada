# OPENCL-014: managed nonblocking transfers and host-memory lifetime

**Finalization may block indefinitely.** Use explicit `Wait` or `Synchronize`
and inspect `Close`. Native acceptance is not execution success, and safe
storage reclamation is not permission to publish read data.

## Baseline and scope

[PR #12](https://github.com/zackboll/opencl_ada/pull/12) merged at
`de3f1a4b9516d793a906461d24e3a4d6589d9ad8`. Fetched `main` had the expected
tree `2d25e400e139394f956ab8b672d218ef41b3547e`. The detached baseline passed
local generation, native x86-64, ABI, repeat, documentation, empty ICD,
consumer and mutation gates. Its [hosted workflow](https://github.com/zackboll/opencl_ada/actions/runs/50523552757)
also passed Python 3.10 and both native Linux architectures.

| Inventory | Baseline | OPENCL-014 |
| --- | ---: | ---: |
| Generated commands / registry types | 42 / 44 | 42 / 44 |
| Registry constants / synthesized declarations | 132 / 12 | 134 / 12 |
| Generator tests | 85 | 86 |
| Discovery, context, queue, buffer, program, kernel scenarios | 399 | 399 |
| Argument checks | 168 | 168 |
| Synchronous / event / asynchronous kernel scenarios | 51 / 40 / 61 | 51 / 40 / 61 |
| Transfer scenarios | 0 | 56 |
| Production negative controls | 244 | 275 |
| Fixture-model controls | 3 | 6 |
| Transfer instrumentation controls | 0 | 3 |
| Unmodified controls | 19 | 20 |
| Independent Alire consumers | 11 | 12 |

Only the two [buffer command types](../abi.md#raw-memory-objects-and-transfers)
are added to Raw. Prior declarations and selected registry identities through
OPENCL-013, synthesized helpers, pinned inputs and Apache-2.0 remain unchanged.
Blocking `Read` and `Write` still dispatch `CL_TRUE` without events. Neither
synchronous nor asynchronous kernel dispatch acquires staging.

## Transfer state transitions

The [public specification](../../src/opencl-events-transfers.ads) and
[architecture](../architecture.md#managed-nonblocking-transfers) describe the
full operation contracts. `Empty` covers initial and closed owners. Separate
submission results identify rejection even when no resource remains open.

| Operation | Evidence | Resulting state / next operation |
| --- | --- | --- |
| Enqueue into nonempty owner | Local rejection | Unchanged, including debt |
| Enqueue into Empty | Validation, allocation, metadata or retain failure | Empty; no dispatch |
| Dispatch | Failure with null event | Empty after rollback; Cleanup_Debt if queue release failed |
| Dispatch | Success with event | Pending; Borrow, Poll, Wait or Synchronize |
| Dispatch | Success without event, or failure with an unexpected unowned event | Untracked; Synchronize, never resubmit |
| Poll pending or unknown | Queued/submitted/running, bad query/status, complete or negative | Pending, Unknown, Needs_Sync or Failed_Needs_Sync respectively |
| Wait pending, unknown or Needs_Sync | Success, -14 with confirmed negative execution, unrelated error with negative execution, or inconclusive | Completed, Failed, Failed_Needs_Sync or Unknown respectively |
| Wait Failed_Needs_Sync | -14, unrelated error or contradictory success | Failed, unchanged or Failed with Inconsistent_Response respectively |
| Synchronize unresolved owner | Failed Finish | Unchanged; retry observation or recovery |
| Synchronize unresolved owner | Successful Finish and complete, negative or missing/unreliable status | Completed, Failed or Queue_Finished respectively |
| Close unresolved owner | Even if a poll saw success or failure | Refused without waiting or releasing |
| Close synchronized owner or debt | All releases succeed / any fail | Empty / Cleanup_Debt; retry only failed references |
| Close Empty | No calls | Empty |

Only a `Completed` read permits `Copy_Result`. The equal-length `in out`
array can have any lower bound; rejected retrieval never modifies it.
Successful copies are repeatable before close. Never treat the success of a
query or cleanup as the outcome of the command. A failed wait followed by
`CL_COMPLETE` is conservatively inconclusive. A failed wait followed by an
exact negative execution status establishes termination, not readable bytes.
The [pinned rules](../provenance.md) say a status query is not host
synchronization. Even a positive observation of `CL_COMPLETE` needs a wait
or successful Finish before using the result. Finish without command-specific
evidence permits discard, not successful readback.

## OPENCL-014-R1

The pinned Khronos [runtime layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
separates execution status and synchronization:

* Lines 1056–1085 defer read use and write storage reuse until completion.
  Lines 12632–12653 distinguish `CL_COMPLETE` from negative abnormal termination.
  The note at 12942–12949 explicitly says the status query is not a host
  synchronization point. Neither sign of terminal status makes polling a wait.
* Lines 12552–12575 define completion for `clWaitForEvents` to include
  negative execution, make the listed events synchronization points and
  specify `CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST` (-14) for a negative
  event. With exactly one owned event there is no ambiguity about which
  event caused -14. We accept that wait **with independently confirmed
  negative execution** for reclamation, never publication. A missing query
  result leaves the owner unresolved. Other wait errors provide no such
  evidence, even if the execution status itself is -14.
* Lines 14640–14657 make `clFinish` a synchronization point covering all
  previously queued commands. Only success permits reclamation. Known failure
  remains failure; a new query cannot replace its recorded signed status.
  Save each operation's result for its native outcomes; `Status.Last` is not
  a history. A failed recovery preserves all resources for another attempt.

Before changing production, the independent C free check rejected `32170e2`
with `staging reclaimed without host synchronization` in two runs: the
existing write with wait -3175 and execution -14, then the existing negative
read poll moved ahead of that abort. In both cases execution had dropped the
native hold. The model now separately records each allocation's pending host
synchronization until a completing event wait or successful matching queue
Finish. It does not infer synchronization from the Ada state or lack of holds.

The original 44 intents now include refused `Close` and explicit recovery
for both reviewed paths. Six additional scenarios per direction exercise
poll, unrelated wait failure, confirmed and unconfirmed -14, and finalization
with successful and failed queue fallback. They check actual native calls,
references, frees and unchanged destinations. Four new production controls
restore premature free after poll, unrelated wait failure or skipped finalizer
synchronization, and publication of an unsynchronized failed read. The first
three must hit the C free check and the fourth the rejected-copy assertion.
The existing synchronized failed-read control remains separate.

Local result: 56/56 scenarios passed in each of 20 consecutive runs (1,120
passes). All four new mutants compiled and reached those runtime diagnostics.
The two new failed-finalization cases deliberately retain storage and a queue
reference despite zero deferred accesses outstanding. This is a safety policy,
not proof of a late driver access. Recovery and finalization can still block
indefinitely. A caller matching all transfer states must handle the new state.

## Resource ownership and exceptional paths

| Resource | Owner and lifetime |
| --- | --- |
| Caller bytes | No asynchronous loan. Write snapshot made before dispatch; read destination supplied only at retrieval. |
| Private byte array | One extra copy per write or read retrieval. Default payload cap and per-transfer staging cap are each 1 MiB. Both, native size, positive Ada bound, buffer capacity, offset, contexts and dependencies are validated before allocation. |
| Queue | One retain before dispatch, independent of the Ada queue owner. A failed retain frees staging without dispatch. A clean enqueue failure rolls back this reference. Otherwise keep it through recovery and close. |
| Event | The transfer owns the returned reference only for native success with non-null output. Borrow through dependency submission or queries. An unexpected failure output is neither published nor released. |
| Buffer, context and dependencies | Native attachments protect accepted commands, not Ada owners. No speculative retains. The bounded native list is private to a call and need not persist past enqueue. |

`Close` never waits and cannot cancel work. Inspect event and queue releases
separately. Releasing an event cannot cancel the command. Queue release may
implicitly submit work. A transfer finalizer tries the event wait when
possible, then queue recovery if still unresolved. If these fail, even by
exception, it does **not** deallocate potentially live storage. Plain storage
and queue fields can leak one allocation and one reference per such incident,
including resources kept alive by that queue. Controlled event finalization
still attempts release. Failed releases at scope exit may also leak references.
There is no global orphan list, worker, timeout, or cancellation.

Synchronize access to each owner and order conflicting device-buffer accesses.
Explicitly submit cross-queue producers. Raw users must keep host storage live
and signal waited-on user events before non-event releases, including rollback
and scope exit. The live lifetime test therefore uses a native command gate,
not an unsatisfied user event, when closing parents.

## Reproduction and evidence

The [complete public Ada example](../../examples/async_transfers/src/opencl_async_transfers.adb)
selects a device, builds a byte-combination kernel, binds three buffers,
enqueues two temporary arrays, flushes the producer, launches with both write
events, reads after the kernel, waits on the read, copies and checks all 256
bytes, profiles when available and closes explicitly. There is no blocking
transfer or Finish between graph stages.

With a CPU PoCL ICD selected, run from the checkout root:

```sh
alr -n build
alr -n test
for i in $(seq 20); do timeout -k 5 30 tests/transfers/bin/transfer_mock || exit; done
python3 tools/tests/qualify_transfer_mutations.py
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
```

* The ABI oracle checks four signatures, two command types and five wrapped
  calls. The loader check resolves all eight production symbols independently.
* The C model records host addresses but moves bytes only on deferred execution.
  GNAT allocation wrappers check actual extents, holds, premature free and
  duplicate reclamation. Per run: 19 writes and 18 reads, 37 registered
  staging allocations, 33 frees, four deliberate abandonments and zero remaining
  native holds after late accesses. A separate failed retain balances one
  allocation and free before registration. A failed allocation never retains.
* Of 38 queue retain attempts, 37 succeed. Including 16 original queues,
  49 of 52 release attempts succeed; the other three are injected failures
  followed by retry. Only the four deliberately abandoned references remain.
  All 33 acquired command events (including markers) are released in 34
  attempts. Test user gates are fixture-owned and counted separately from
  command events. The model checks final attachment balances.
* The mutation driver requires each named diagnostic, not just exit failure.
  It distinguishes 31 production faults from three model defects (eager copy,
  ignored dependency failure, lingering hold) and three instrumentation faults
  (lost live record, missing registration, disabled allocation failure).
  The duplicate-free control quarantines storage to avoid invalid access.
* Local Linux x86-64 PoCL 6.0: a blocked write survived mutation and scope exit;
  premature retrieval preserved sentinels. Failed dependency returned wait
  `-14` and command `-1` (not assumed portable). Four-queue and advertised
  out-of-order runs each matched 48 CPU results. Managed command types and all
  four timestamps matched independent native queries. Same-device end/start
  ordering is checked on each edge in the out-of-order run.

Native CI targets Linux x86-64 and AArch64 only. No claim covers 32-bit hosts,
Windows, GPU performance, zero-copy, pinned or mapped storage, SVM, images,
rectangular transfers, automatic submission, managed callbacks or user events.
