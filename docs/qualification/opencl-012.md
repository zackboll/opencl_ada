# OPENCL-012 qualification: managed command events

## Baseline and coverage

[PR #10](https://github.com/zackboll/opencl_ada/pull/10) was confirmed merged
before implementation. Freshly fetched `origin/main` was
`5d750c94220ec0b324f753de4e7593528c754fe2`, with the exact expected tree
`b927a8bb0aa821f1bda5a5f22bd24dd14634ebf3`. There were no baseline differences.
The [baseline hosted run](https://github.com/zackboll/opencl_ada/actions/runs/50413919396)
passed Python 3.10 and native x86-64 and AArch64 PoCL. Local baseline gates ran
from a detached checkout before any production changes: pinned inputs,
generator, exact Raw inventory, loaders, test suites, repetitions, all nine
consumers in both forms, GNATdoc, empty ICD and all mutation controls.

| Inventory | Baseline | OPENCL-012 |
| --- | ---: | ---: |
| Generated commands | 35 | 42 |
| Generated registry types | 41 | 44 |
| Generated registry constants | 114 | 131 |
| Synthesized declarations | 12 | 12 |
| Generator tests (includes workflow tests) | 84 | 85 |
| Discovery/context/queue/buffer/program/kernel scenarios | 399 | 399 |
| Argument checks | 168 | 168 |
| Execution scenarios | 51 | 51 |
| Event fixture scenarios | 0 | 40 |
| Negative mutation controls | 200 | 222 |
| Unmodified mutation controls | 16 | 18 |
| Independent Alire consumers | 9 | 10 |

All previous Raw declarations and selected coverage rows are checked. The
only updated old Raw text is the obsolete comment stating there is no
managed event API. The generator adds no new lowering and upstream pins,
Apache-2.0, and `OpenCL.Execution.Run` are unchanged. See the
[ABI and loader requirements](../abi.md#event-commands-and-metadata) and the
[managed contract](../architecture.md#managed-events).

## Independent ABI, fixture, and mutations

The event [C oracle](../../tests/events/abi/event_oracle.c) checks seven
exact pinned-header signatures. The Ada probe checks 19 constants (17 new,
two existing event-related errors), five layout/signedness assertions, eight
wrapped calls and four output assertions. Array stride and identity order
are checked in C, not derived from Ada. The oracle exercises high native
`size_t` capacities and output lengths, a high unsigned count, a signed
negative execution value, native pointer alignment, both nullable arguments,
a writable event output and a high-bit 64-bit profiling timestamp. Seven
loader export checks run independently of the linker wrappers.

Each scenario in the [managed driver](../../tests/events/mock/event_mock.adb)
is counted once when its scripted sequence reaches `Scenario`, not once per
assertion or native call. Several scenarios contain multiple closely related
checks. The fixture independently tracks application references, native
command attachments, context/queue associations, dependency references and
native status transitions. It verifies cleanup on successful and failed
release, no implicit wait/Flush/Finish/retain, ordered and repeated dependencies,
validation before enqueue, malformed outputs and metadata sizes, all four
timestamps (including zero and high-bit values), and exact native wait/status
separation. Two Ada callers overlap in the C enqueue fixture; one gets an
owned event, the other gets a different output with a native failure and no
ownership. Their dependency and output addresses must be distinct.

The [event mutations](../../tools/tests/qualify_event_mutations.py) add 22
negative controls: 20 rejected at intended runtime checks, one at compile time
(copying a limited owner), one at link time (wrong native symbol). Two
unmodified controls must pass. No compile failure is accepted for a runtime
control. All nine earlier mutation inventories remain mandatory.

## Native observations

Local native Linux x86-64 (Debian 13, GNAT 16.1.0, Alire 2.1.1, ocl-icd 2.3.3)
used PoCL 6.0+debian, OpenCL 3.0 with LLVM 18.1.8, on
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`. Queue property
masks were 0 (in-order), 2 (in-order + profiling), and 3 (out-of-order +
profiling). A marker/barrier chain on two queues completed after explicit
producer Flush and producer event owner closure. When a test-only native user
event remained pending, the dependent command did not complete successfully.
Satisfying it unblocked the success case. In the failure case the user status
was `-1001`, native wait returned `-14`, and the dependent reported `-1`; only
the negative dependent status is required, not that vendor-specific value.

In a local run, the four profiling selectors returned the following device
nanoseconds and agreed exactly with independent C Raw queries:

| Queued | Submitted | Start | End |
| ---: | ---: | ---: | ---: |
| 79651466783884 | 79651466784024 | 79651466790326 | 79651466790867 |

A completed marker on a non-profiling queue returned
`CL_PROFILING_INFO_NOT_AVAILABLE`. The out-of-order run measured marker end,
barrier start, barrier end and following marker start in that order
(`79651617931674`, `79651617940681`, `79651617941062`, `79651617948085` ns).
The following marker's only explicit dependency was a separate completed
user event; it did not depend directly on the pending producer. Native events
remained queryable and waitable after original managed queue/context owners
were explicitly closed or finalized. Each native test executable has a
watchdog; no production operation gains a timeout guarantee.

Delivery-specific hosted job results and the merge-preview tree comparison
are reported with the PR. The supported native qualification targets are
Linux x86-64 and native AArch64 with PoCL, not Windows, 32-bit hosts or GPUs.

## Reproduce from a clean checkout

Select the PoCL ICD and run:

```sh
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/verify_raw_baseline.py
for suite in queue buffer program kernel argument execution event; do
    python3 "tools/tests/verify_${suite}_loader.py" || exit
done
alr -n build
alr -n test
for i in $(seq 20); do
    for mode in abi mock live; do
        timeout -k 5 60 "./tests/events/bin/event_$mode" || exit
    done
done
for suite in abi discovery context queue buffer program kernel argument execution event; do
    python3 "tools/tests/qualify_${suite}_mutations.py" || exit
done
sh tools/tests/qualify_consumer.sh
sh tools/tests/qualify_gnatdoc.sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
git diff --check origin/main HEAD
```

The consumer gate runs all ten crates from the checkout and an Ada-only
distribution. The new [managed consumer](../../examples/managed_events/src/opencl_managed_events.adb)
uses no Raw package, registry, Python, or test helper. It shows how to examine
each result before continuing, flush the producer queue, close a dependency
owner after enqueue, wait on a consumer, and report profiling errors without
inventing timestamps. The hosted workflow also retains 20 repetitions of
each previously required deterministic buffer/program/kernel/argument/execution
suite and the bounded GNATdoc download retries.

## Initial failures and scope

- The first managed build rejected positional default boxes and a visible
  null array constant over a private identity type. An explicit no-status
  constant and private completion of the array constant resolved them. A
  subsequent build needed explicit scalar operator visibility in the count check.
- The first fixture build rejected conditional renamings of limited owners;
  workers now choose borrowed identities. The live test and consumer initially
  used incorrect discovery package names; both now use the existing public APIs.
- The first event mutation run found the swapped selectors at an earlier
  assertion than expected. That assertion now names the affected context
  selector. The next run caught a missing `use type` in the unsigned-status
  test mutation before runtime; the corrected mutation compiles and reaches the
  intended execution state assertion. Existing test denominators did not change.
- The initial GNATdoc gate passed with warnings for event declarations that
  contained parameter tags but no prose. The public comments now include both.

No asynchronous NDRange, nonblocking host transfer, managed user event,
event callback/pooling, producer auto-flush, host-memory lifetime tracking,
cancellation, production timeout, or duration helper is provided.