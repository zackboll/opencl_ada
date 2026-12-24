# OPENCL-020 — Managed user events and explicit dependency signaling

## Scope

- Two generated Raw commands, both core 1.1: `clCreateUserEvent` and
  `clSetUserEventStatus`, with the `CL_COMMAND_USER` constant.
- A new package, `OpenCL.Events.User_Events`.
- Comment-only clarifications in `OpenCL.Events.Execution` and
  `OpenCL.Events.Transfers`. No existing body or declaration changed.
- **Out of scope:** event callbacks, workers, timeouts, cancellation, any 2.x
  or 3.x dependency, the host-array APIs of OPENCL-QA-001, OPENCL-DOC-002 and
  the GNATdoc enhancer.

## Source identities

| Identity | Value |
| --- | --- |
| PR #23 merge (expected baseline) | `08ded2042bcfc630b177962e25a43bfb795979c0` |
| Base: `origin/main` with OPENCL-CI-001 (PR #24) | `e82d7dd85e9c42ba7d798f7523d0e92e27ab1ea1`, tree `0a0e7a23087a8716c1524486c5962c7c93010c5e` |
| Qualified candidate | `ef3e7b25b8bc5c3f59425a771409bbc7bf54443c`, tree `24fed0396e9c9b7b0819e8d74bc2f79fd6050755` |

Work started on `08ded20` in the worktree `opencl_ada-020`. PR #24 merged
during development and was fast-forwarded in before the first commit. Its
workflow structure is kept: `user_event` is added to mutation shard 2 and to
the independent required-suite set, and the loader check to the shared setup
action. No mutation campaign was moved back into the native jobs.

## Specification audit

OpenCL-Docs `v3.1.2` (`219be24fc8947c68ee45b4d25b55a92b8f799f29`),
`api/opencl_runtime_layer.asciidoc`, SHA-256
`ea33d05fd001e64224e39b8bb8475b81b591f1a6b3d8e5e208ae293e10f7e166`.

| Topic | Lines | Text | Binding rule |
| --- | --- | --- | --- |
| Initial status | 12416, 12475 | User events start `CL_SUBMITTED`. | Verified on both runtimes; the model starts there. |
| Creation | 12448-12474 | Valid handle and `CL_SUCCESS`, or `NULL` with an error. | Anything contradictory or unwritten transfers nothing. |
| Permitted status | 12485-12489, 12531-12533 | `CL_COMPLETE` or a negative integer; else `CL_INVALID_VALUE`. | Zero and positive `Fail` values rejected locally. |
| Once only | 12490-12491, 12534-12535 | A second change is `CL_INVALID_OPERATION`. | A resolved owner makes no further call. |
| Pending release | 12493-12523 | Releasing non-event objects while commands wait on an unsignaled user event is undefined. | Documented; declaration-order rule; cannot be enforced. |
| Last release | 13101-13117 | Waiters on a released, unsignaled event wait forever. | `Close` refuses; finalization tries to fail the event first. |
| Deferred deletion | 13093-13095 | An event lives while commands need it. | No extra retain for dependencies. |
| Termination | 12425-12445 | Negative status terminates; the queue and context may become implementation-defined. | Failure cases use a context for nothing else afterwards where practical; documented. |
| Waiting | 12567-12571 | A negative status gives -14 from `clWaitForEvents`. | Unchanged `Wait` and transfer rules. |
| Queue identity, profiling | 12611-12612, 14567-14569 | No queue; no profiling data. | Observed in the model and live queries. |
| Cross-queue progress | 14621-14625 | Producer queues need `clFlush` or a blocking call. | No implicit flush; see the Oclgrind observation. |

### Declarations

Pinned `CL/cl.h` (OpenCL-Headers `v2026.05.29`,
`6fe718c31a45fe25151362a72ef041c3a1047cbd`):
`cl_event clCreateUserEvent(cl_context, cl_int *)`,
`cl_int clSetUserEventStatus(cl_event, cl_int)`, `CL_COMMAND_USER 0x1204`.
[`user_event_oracle.c`](../../tests/user_events/abi/user_event_oracle.c) checks
both prototypes with `_Generic`, 8 constants, 4 layout groups and 6 calls,
including `INT32_MIN`, `INT32_MAX` and a null `errcode_ret`.

## Selected policy and consequences

The contract is in [the architecture guide](../architecture.md#managed-user-events).

- `Close` never signals. It releases only a resolved event.
- Finalization of an unsignaled event signals -20020 once. If accepted, it
  releases and dependents are terminated, so their results are lost and their queue and
  context may be implementation-defined. It never completes an event.
- **Deliberately abandoned references**: one event reference when the
  finalization signal is refused and one status query does not show a terminal
  status (waiters may then never finish), and one when the finalization release
  is refused. Neither is recoverable through the API.
- Signaling is not synchronization and not success. Transfer staging
  reclamation and sampler retention are unchanged.

## Generated declarations

| Inventory | Before | After |
| --- | ---: | ---: |
| Commands generated (registry 252) | 65 | **67** |
| Cumulative OpenCL 1.2 commands | 64/89 (71.9%) | **66/89 (74.2%)** |
| Per-feature 1.0 / 1.1 / 1.2 commands | 55 / 4 / 5 | 55 / 6 / 5 |
| Registry types | 60 | 60 |
| Registry constants | 251 | **252** |
| Synthesized declarations | 13 | 13 |
| Mandatory OpenCL imports | 54 | **56** |
| Generator and workflow tests | 108 | **110** (117 discovered with CI-001's 7) |
| Managed operations | 210 | **219** |
| Independent consumers | 18 | **19** |
| Mutation suites in CI shards | 17 | **18** |

Both new imports are core 1.1. No 2.x or 3.x import was added: the exact
56-symbol inventory is checked against the archive and a whole-library link
with the legacy loader fixture. Earlier Raw declarations, pins and license are
checked against every retained baseline, now including OPENCL-019-R1
(`dcb038c22b04d87efe9f21ccac50314c68d03cbc`).

## Deterministic qualification

[`user_event_mock.adb`](../../tests/user_events/mock/user_event_mock.adb) with
the strict model
[`user_event_fixture.c`](../../tests/user_events/mock/user_event_fixture.c):
36 scenarios. Every direct production import is wrapped. The model aborts on a
non-event release while commands wait on a pending user event, a host wait or
`clFinish` that could not return, and any use of a released event.

### Native call ledgers (exact, compared per step)

`C:uN` creation, `C:x` creation that transferred nothing, `S:uN=V` signal
(`!C` refused), `Q:` status query, `R:` release (`!` refused), `M B N W G`
marker, barrier, NDRange, write, read with their wait lists, `w[..]` host wait,
`+q -q -b -c` queue, buffer and context references.

| Scenario | Ledger |
| --- | --- |
| Create, complete, close | `C:u0` / `S:u0=0 R:u0` / `-c0` |
| Creation replies 1-4 (error, null success, handle with error, unwritten) | `C:x -c0` |
| Fail with -1, -14, -19999, -123456789, -2147483647, -2147483648 | `C:u0 S:u0=V Q:u0` / `R:u0` |
| Zero and positive `Fail` | no native call |
| Second or contradictory signal | no native call |
| Refused completion, refused failure, recovery | `S:u0=0!-6 S:u0=-321!-5 S:u0=-321` |
| Signaled through Raw, then `Fail`, then `Close` | `S:u0=0 S:u0=-9!-59 Q:u0 R:u0` |
| Pending `Close`; failing query | `Q:u0`; `Q:u0` |
| Refused release twice, retry | `R:u0! R:u0! R:u0` |
| Finalize completed / failed | `S:u0=0 R:u0 -c0` / `S:u0=-42 R:u0 -c0` |
| Finalize unsignaled, and during unwinding | `S:u0=-20020 R:u0 -c0` |
| Finalize, signal refused | `S:u0=-20020!-6 Q:u0 -c0` |
| Finalize, already terminal | `S:u0=-55 S:u0=-20020!-59 Q:u0 R:u0 -c0` |
| Finalize, release refused | `S:u0=-20020 R:u0! -c0` |
| Two queues, two events | `M[u0]>e0 M[u0,e0]>e1 B[u1,u0]>e2` / `S:u0=0 S:u1=-88 w[e1,u0] w[u1]` |
| Cross-context and closed identities | no native call |
| Two launches on one event | `N[u0]>e0 N[u0]>e1` / `S:u0=0 w[e1]` |
| Gated write and read | `+q0 W[u0]>e0 +q0 G[e0]>e1` / `Q:e1` / `S:u0=V w[e1]` |
| Unwinding with gated work | `S:u0=-20020 R:u0 R:e1 w[e0] Q:e0 R:e0 -q0 -b0 -q0` |
| Rejected dependent enqueue | `M[!]` |
| Concurrent, per task | `C:uN M[uN]>eM S:uN=V R:eM R:uN` |

The concurrent case makes both tasks meet inside `clCreateUserEvent`, the
enqueue and `clSetUserEventStatus`, where the model requires distinct status
storage, wait lists and event identities. It does not depend on timing.

**Reference account** over the suite: 47 acquired, 43 released, 4 abandoned by
design (refused finalization signal twice, refused finalization release twice),
0 outstanding. The model checks the account after every scenario.

## Mutation controls

[`qualify_user_event_mutations.py`](../../tools/tests/qualify_user_event_mutations.py):
38 cases on disposable copies. A runtime case counts only when the run fails
with its named diagnostic; a build failure counts only for the linker and copy
cases. In CI it is the `user_event` suite in shard 2, on both architectures.

| Category | Case: diagnostic reached |
| --- | --- |
| Control (2) | Unmodified ABI and mock: pass. |
| Native symbol (2) | Either import renamed: `undefined reference`. |
| ABI representation (2) | Command value: `pinned user event constant 0`; signed type: `command type representation`. |
| Status forwarding (5) | Constant or narrowed failure code: `full-width native status`; `CL_SUBMITTED` as completion: `complete: classification`; zero accepted: `Fail never signals success`; positive forwarded: `positive status 1`. |
| Premature release (5) | Release after signal: `release of a released or unowned event`; pending or submitted released: `pending close: classification`; finalization without signal: `finalization fails the event, then releases once`; release after refused signal: `refused signal abandons the reference`. |
| Repeated signaling (2) | Resolved owner signals again: `second completion`; two native signals: `complete then release` ledger. |
| Implicit success (6) | Finalization or `Close` completes; refused signal resolves or reports success; null success or unwritten status accepted. |
| Wrong identity (3) | Borrow of the latest event: `exact borrowed identities in order`; signal of the latest event: `independent gates`; shared status storage: `concurrent callers share storage or identity`. |
| Lost native status (5) | Creation, refused signal, successful signal, close query and refused release statuses. |
| Reference accounting (5) | Skipped release, forgotten ownership, extra retain, release of an unowned reply, second finalization release. |
| Ownership copying (1) | Assigning a `User_Event`: the compiler rejects a limited assignment. |

The first runs found weaknesses in the qualification itself, corrected before
the recorded run: the ABI driver did not check `Command_Type` signedness on the
Ada side; three controls stopped at an earlier diagnostic than intended; and an
assertion raised inside a scope could be hidden when the model aborted during
finalization, so the driver now prints each diagnostic before unwinding.

## Native runtime qualification

[`user_event_live.adb`](../../tests/user_events/live/user_event_live.adb) uses
only managed operations to create, gate and signal. Its C helper makes
independent status, command type and reference count queries. The process is
bounded by an external `timeout`; production code has no timeout.

| Case | Evidence |
| --- | --- |
| A success | Kernel stays queued or submitted while an ungated kernel completes; pending `Close` refused; after `Complete`, 64 results equal the CPU calculation. |
| B failure | `Fail (-12345)`; managed and native queries report -12345; the dependent is negative and `Wait` fails. |
| C transfers | Gated write and dependent read; nothing published while gated or after signaling alone; success publishes 64 verified bytes, failure leaves the destination unchanged. |
| D graph | Two queues, two user events, two kernels on one event, a marker and a barrier; a command needing both events stays unresolved after the first. |
| E finalization | An unsignaled event leaving scope terminates its marker. |

No case releases a non-event object while a command waits on an unsignaled
event.

### Observed runtime differences

| Observation | PoCL 6.0 (x86-64) | PoCL 5.0 (Ubuntu 24.04 container) | Oclgrind 21.10 |
| --- | --- | --- | --- |
| Dependent status after `Fail (-12345)` | -1 | -1 | -12345 |
| Dependent status after finalization | -1 | -1 | -20020 |
| `clFlush` while gated by an unsignaled event | returns | returns | **blocks** |

**Oclgrind.** `clFlush` does not return while a queued command waits on an
unsignaled user event; the native witness reproduces it without the binding.
The live harness therefore takes `--oclgrind-21.10`, which omits the explicit
flushes, and `Flush` submission of gated work is **unsupported there, not
passed**. All other cases pass on the simulator. The pinned gate runs the
witness's `flush` mode as a reported observation.

[`opencl12_user_events.c`](../../tests/qualification/opencl12_user_events.c)
checks initial status, command type, both signal paths, `CL_INVALID_VALUE` for
a positive status and `CL_INVALID_OPERATION` for a second signal, with no Ada
code.

## Consumer

[`examples/user_events`](../../examples/user_events/src/opencl_user_events.adb)
uses managed APIs only: two dependent kernels on two queues and a nonblocking
read behind one user event, checked over 256 bytes. It signals before flushing,
so it also runs on Oclgrind.

## Local qualification results

One campaign, from a clean clone of the candidate `ef3e7b2` (tree `24fed03`),
2026-12-22 23:38:06 to 23:51:54 local time, on Linux 6.12.122 x86-64.

Toolchain: GNAT 16.1.0, GPRbuild 26.0.0, alr 2.1.1, Python 3.13.5, cc 14.2.0,
ocl-icd 2.3.3-1, PoCL 6.0-6 and Oclgrind 21.10-3. The container used
ocl-icd 2.3.2-1build1, PoCL 5.0-2.1build3 and GPRbuild 26.0.1.

**63 of 66 steps passed; 3 failed.** The two site builds and the site
qualification stopped with `source reference missing:
docs/qualification/opencl-020.md`: the candidate's catalogs name this record,
which the candidate does not contain. The `diff -r` and browser steps that
followed exited 0 on the output of those failed builds, so they are not
counted as site evidence. All site steps are rerun on the commit that adds
this record, and their results are reported on the pull request. No other step
is affected by adding a documentation file, and none was rerun.

Passed on the candidate:

- `actionlint`; the pinned OpenCL 1.2 Oclgrind gate; input verification,
  generation check and earlier Raw baselines; 11 loader checks.
- 117 generator and workflow tests and 15 compatibility inventory tests, also
  on Python 3.10.
- The full build and test run; 20 consecutive runs of each of 15 mocks, the
  asynchronous execution mock and the PoCL live test.
- 19 independent consumers, on both the pinned gate and PoCL.
- GNATdoc with 487 warnings, the OPENCL-019 count; the no-platform check.
- In the Ubuntu 24.04 container: the ABI oracle, 20 mock runs, 20 live runs,
  the consumer and the native witness.

The pinned gate also prints two `FAIL:` observations about Oclgrind's
sub-buffer validation. They are outside this task and do not fail the gate.

**Mutation and control totals**, counted from the completed runners' output.
The suites ran concurrently in isolated copies.

| Runner | Cases | Runner | Cases |
| --- | ---: | --- | ---: |
| ABI | 19 | Event | 24 |
| Discovery | 16 | Asynchronous | 26 |
| Capability R1 | 18 | Transfer | 38 |
| Context | 19 | Resolver | 9 |
| Queue | 20 | Buffer operation | 48 |
| Buffer | 25 | Buffer mapping | 46 |
| Program | 34 | Image | 36 |
| Kernel | 30 | Image operation | 53 |
| Argument | 31 | Sampler | 50 |
| Execution | 34 | **User event** | **38** |
| | | **Total** | **614** |

The machine was shared with unrelated benchmarking during the campaign. No step
timed out.

Hosted CI results are recorded on the pull request.

## Compatibility

The nine new operations are `NOT_EXECUTED` in the six retained COMPAT-003
environments; no historical entry was promoted. The audited `Create`,
`Complete`, `Fail` and `Finalize` floor is 1.1.

## Changes to existing qualification fixtures

- The legacy loader fixture and baseline inventory list 56 imports.
- The sampler and image operation mocks also wrap, and forbid, the two new
  imports.
- The inventory fixture expects 219 operations.
- `verify_raw_baseline.py` also protects the OPENCL-019-R1 baseline.
- The pinned OpenCL 1.2 gate also runs the witness and the live harness.
- The site's example count, previously stale at "Fifteen", is now nineteen.

## Limitations

- The binding does not track which commands wait on a user event and cannot
  stop an application, or its own release paths, from releasing objects then.
  See [the architecture guide](../architecture.md#declaration-order).
- A blocked `Flush`, `Finish` or wait behind an unsignaled event has no timeout
  or cancellation.
- Identities set through `Raw` are only observed by `Close`; `State` is local.
- No event callbacks. Simulator and CPU results are not OpenCL 1.2 hardware or
  conformance evidence. No GPU was exercised for this task.

## OPENCL-020-R1: dependency failure-path safety

Two independent review findings on head
`658c2f09d372e0f486a3c31c68419993d7ccf83e`. `origin/main` (`73a0ee7`,
OPENCL-CI-CPU-001) is merged in; history was not rewritten.

### P1: rejected transfer released a queue while work was gated

Reproduced with the unchanged strict fixture and unchanged production source
(`opencl-events-transfers.adb`, identical to the reviewed head, SHA-256
`c0e354ae399508a3d8b529b31be359e0ac106ac7b194a08c00a94d6e261a66af`).
A reproduction-only driver created an unsignaled user event, enqueued a gated
write, then made the next nonblocking write fail with -5 after the queue
retain. The fixture stopped with:

```text
user event mock: queue released while a waited-on user event is pending
```

That is undefined behavior under the pinned runtime specification, lines
12493-12523. The reviewed example's gated read had the same path.

### Correction

`Enqueue_Write` and `Enqueue_Read` take
`On_Rejection : Rejection_Policy := Release_Reference`. `Defer_Release` frees
staging, calls no release, keeps the queue reference as `Cleanup_Debt`, sets
`Rollback_Deferred` and preserves the native enqueue status. `Close` releases
it, with retry. Finalization never does: an unclosed deferred reference leaks.
Ordinary transfers behave as before. The example opts in for its gated read and
closes it only after an accepted `Fail`.

Safety is not inferred from `After`: any pending user event makes the release
undefined, and the binding does not track them. The alternative, narrowing the
example to fallible work after signaling only, was rejected because it cannot
describe a dependent read enqueued behind gated kernels.

### Audit of the other internal releases

| Path | While a user event is pending |
| --- | --- |
| Rejected nonblocking transfer | Supported only with `Defer_Release`. |
| Rejected marker, barrier, or launch without sampler arguments | No release. Checked for the marker and launch; the barrier by inspection. |
| Sampler retention rollback and rejected launch with sampler arguments | Unsupported. |
| `Execution.Run` with sampler arguments; closing a sampler-holding event | Unsupported. |
| `Set_Argument` replacement or rejected object assignment; `Retry_Cleanup` | Unsupported. |
| Failed `Buffers.Mapping.Map` | Unsupported. |

The unsupported rows come from source inspection and are documented. Those
ownership packages are unchanged.

### P2: declaration order is not successful signaling

The specification, architecture guide, README, example and live harness
comments now say that declaration order fixes finalization order only, and that
a refused finalization signal may leave work blocked and later releases unsafe.
The best-effort -20020 policy is unchanged: no implicit success, no wait.

### New deterministic checks

Seven scenarios in `user_event_mock.adb` (36 to 43), plus a rejected gated
launch in the existing launch scenario:

- Deferred rollback of a write and a read after an accepted gated command, then
  a successful and a negative signal; refused release and retry.
- Two independent pending events, one signaled: releases stay deferred.
- Refused finalization signal with blocked work and deferred debt. Only the
  event and transfer are finalized while the gate is pending; the test resolves
  it natively before releasing anything else.
- Finalization abandons deferred debt, also after a refused release.
- The default policy still releases at once and retries at finalization.

Ten mutation controls in `qualify_user_event_mutations.py` (38 to 48):

| Control | Intended diagnostic |
| --- | --- |
| Deferred policy releases at once; safety inferred from `After` | `queue released while a waited-on user event is pending` |
| Finalization or `Wait` releases the debt early | the same |
| Deferred owner reported empty; reference forgotten | `deferred reference retained as cleanup debt` |
| Refused deferred release forgets ownership | `refused deferred release keeps ownership` |
| Enqueue status replaced | `original native enqueue status` |
| Deferral not reported | `no rollback release called` |
| Every rejection defers | `ordinary rejection releases at once` |

### Earlier statements that R1 supersedes

- Scope, "No existing body or declaration changed": R1 adds
  `Rejection_Policy`, the `On_Rejection` parameter of `Enqueue_Write` and
  `Enqueue_Read`, and `Submission_Result.Rollback_Deferred`, and changes the
  `Transfers` body. The managed operation inventory stays at 219.
- 36 scenarios and 47 acquired, 43 released, 4 abandoned references: now 43
  scenarios and 59 acquired, 54 released, 5 abandoned, 0 outstanding.
- 38 user event mutation cases and a total of 614: now 48 and 624.
- "Two `FAIL:` observations": the pinned gate prints five, in this campaign and
  in the earlier one. Two concern sub-buffer validation; the others concern the
  attributed kernel string, the status for an unbuilt program and profiling on a
  non-profiling queue. None fails the gate.

### R1 local qualification results

One campaign, from a clean clone of the candidate `6f14f46` (tree `ce9169b`),
2026-12-23 23:04:44 to 23:16:52 local time, with the host toolchain listed
above. The container used ocl-icd 2.3.2-1build1, PoCL 5.0-2.1build3 and
GPRbuild 26.0.1.

**All 66 steps passed.** These results were measured on the candidate; none is
carried over from the earlier campaign.

- `actionlint`; the pinned OpenCL 1.2 Oclgrind gate; input verification,
  generation check and earlier Raw baselines; 11 loader checks, 56 imports.
- 126 generator and workflow tests and 15 compatibility inventory tests, also
  on Python 3.10; 219 managed operations and paths.
- The full build and test run; 20 consecutive runs of each of 15 mocks, the
  asynchronous execution mock and the PoCL live test.
- 624 mutation and control cases from 20 runners. The user event runner has 48;
  the other 19 counts equal those in the table above.
- 19 independent consumers, on both the pinned gate and PoCL.
- GNATdoc with 487 warnings; the no-platform check.
- In the Ubuntu 24.04 container: the ABI oracle, 20 mock runs, 20 live runs,
  the consumer and the native witness.
- Site build, repeat build and comparison, qualification with negative controls
  and the browser check.

This section was added after the campaign. The documentation checks rerun on
the commit that records it, and hosted CI, are reported on the pull request.
No OpenCL 1.2 hardware was exercised.
