# OPENCL-COMPAT-001 qualification — portable OpenCL 1.2 baseline

## Scope and baseline audit

Started independently from `origin/main` at `610728c` (OPENCL-DOC-001).
The baseline concerns OpenCL **loader imports** for the supported managed
workflows, not complete OpenCL coverage, device capabilities, or a new target
ABI. The existing generated Raw declarations, coverage and Khronos pins
remain unchanged. Direct use of the Raw 2.0 constructor still requires its
symbol; managed clients no longer link to that constructor.

| Workflow | Direct loader requirements |
| --- | --- |
| Platform/device discovery, contexts, host queues, buffers, programs, kernels and arguments | Selected core 1.0 commands, including `clCreateCommandQueue` |
| Synchronous and asynchronous NDRange; blocking and nonblocking transfers | Selected core 1.0 enqueue, query and reference operations |
| Events | Core 1.0 event operations; core 1.2 `clEnqueueMarkerWithWaitList` and `clEnqueueBarrierWithWaitList` |
| Explicit `With_Properties` | Optional core 2.0 `clCreateCommandQueueWithProperties`, resolved at call time |

The native archive audit requires exact equality with the independent
[37-command list](../../tests/queues/compat/baseline.txt), then checks
each command against the pinned core membership. Both wait-list event
enqueues are core 1.2. Presence of an export does not guarantee that a
device supports an operation or feature.
The current discovery string accessors are unchanged; structured version
and capability discovery is OPENCL-COMPAT-002.

## Resolution, ABI and ownership

`Legacy` remains a direct call with the native mask by value. After owner,
context, device and budget validation, `With_Properties` looks up the exact
core symbol through an already-loaded `libOpenCL.so.1` handle. No global
search, new loader, ICD/extension lookup, cached pointer or implicit fallback
is used. The temporary handle reference is balanced before the call; the
linked dependency remains resident. This assumes the standard Linux/glibc
`libOpenCL.so.1` SONAME in the linked namespace, GNAT, and the pinned Linux
`CL_API_CALL` profile. The POSIX handle lookup includes that object's
dependency scope, not the unrelated process-global scope. No alternate
SONAME, Windows, macOS, 32-bit or non-glibc ABI is qualified here.

An absent or unresolved entry point yields `Entry_Point_Unavailable` with
no native status, no queue creation or release, and an empty owner. A
resolved constructor uses the same aligned three-word, zero-terminated
property list and writable `cl_int` as the former direct call. Driver errors
are preserved as native failures; contradictory or unwritten results do
not publish a reference. Successful creation transfers one reference and
does not add a context retain. Explicit close and finalization retain their
existing behavior. Adding an outcome kind may require updating exhaustive
Ada `case` statements over `Outcome_Kind` in consumers.

## Loader inventories and computation

The reviewed revision qualified only focused queue loaders. R1 preserves
those four runs (legacy and modern, each with and without a decoy export)
and adds a separate full-baseline computation fixture and resolver probes.
The runner checks exact dynamic export sets, not just counts:

| `libOpenCL.so.1` fixture | Exact exports |
| --- | --- |
| Focused legacy (OpenCL 1.2 headers), 13 | `clCreateCommandQueue`, `clCreateContext`, `clCreateContextFromType`, `clFinish`, `clFlush`, `clGetCommandQueueInfo`, `clGetContextInfo`, `clGetDeviceIDs`, `clGetDeviceInfo`, `clGetPlatformIDs`, `clGetPlatformInfo`, `clReleaseCommandQueue`, `clReleaseContext` |
| Focused modern (OpenCL 2.0 headers), 14 | The exact focused legacy set plus `clCreateCommandQueueWithProperties` |
| Legacy computation (OpenCL 1.2 headers), 37 | Every name in [the independent baseline list](../../tests/queues/compat/baseline.txt) and nothing else; no modern constructor |

The separate decoy DSO exports only `clCreateCommandQueueWithProperties`
and aborts if called. Eager binding, `ldd` path checks, and inspection of
undefined dynamic symbols verify which fixture is used and that no consumer
statically imports the modern constructor. The resolver probes wrap only
the dynamic linker calls, not OpenCL calls.

The existing Ada vector-add example links against the **37-export legacy
fixture** using normal `-lOpenCL`. Its CPU expectation checks all 256
bytes against `(A + 3 * B + 19) mod 256`. The C model validates the exact
source and build arguments, buffers, transfer contents and blocking flags,
kernel and argument identities/widths, launch geometry, selectors and
completion order. Its 74-call ledger ends with one completed dispatch,
one kernel release, six memory releases (three retained bindings and three
owners), and one release each for program, queue and context. No reference
or attachment remains. The resolver ledger is all zero for this workflow,
even with the decoy present. The fixture implements the 26 commands used by
the workflow; the other 11 exports reject calls. This establishes loader
link/runtime and representative workflow compatibility with a model, **not**
qualification on an actual OpenCL 1.2 ICD. Native PoCL computation (with the
system loader) remains an independent gate.

## Resolver and reference evidence

In addition to the four original focused scenarios, R1 runs five new
instrumented scenarios. The table gives the native-loader ledger per process:

| Scenario | Open attempts | Acquired | Lookups | Found | Successful closes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Focused legacy | 1 | 1 | 1 | 0 | 1 |
| Focused modern | 3 | 3 | 3 | 3 | 3 |
| Recovery | 3 | 2 | 2 | 1 | 2 |
| Concurrent modern | 2 | 2 | 2 | 2 | 2 |
| Legacy computation | 0 | 0 | 0 | 0 | 0 |

The probe checks the SONAME and flags against glibc headers, checks each
lookup and close against the same per-thread handle, and delegates to real
glibc except for two isolated failures. Recovery makes one open fail and
one lookup fail after a real open. Both leave the same owner empty with no
native status; a third call succeeds without caching the failures. The
concurrent case rendezvouses two independent Ada callers while both hold
real temporary references, then checks both native queue lifetimes and
successful closes. This evidence concerns the references acquired by this
resolver, not the total reference count held by unrelated code or the loader.

The nine new disposable Ada mutations require these specific rejections:

| Mutation | Required diagnostic |
| --- | --- |
| Restore direct modern import | Linker: undefined `clCreateCommandQueueWithProperties` |
| Look up on `Legacy` | Probe: lookup during Legacy-only computation |
| Use global scope | Unrelated DSO: modern symbol resolved outside linked loader |
| Remove `RTLD_NOLOAD` | Probe: incorrect lookup flags |
| Forward null modern device | Fixture: modern context, device or status pointer |
| Fall back to `Legacy` | Fixture: unexpected legacy dispatch for a missing modern export |
| Fabricate status for missing export | Ada: missing modern export must be a local failure |
| Replace native failure code | Ada: modern rejection must preserve native status |
| Omit temporary close | Probe: unbalanced temporary loader reference ledger |

## Regression qualification

- `qualify_queue_compat.py --repeat 20` runs nine scenarios per repetition
  (four preserved, five new; 180 process runs including 20 computations).
  `qualify_resolver_mutations.py` separately requires all nine mutations
  to fail for their intended reasons. Both run from the existing queue gate.
- The pinned-header Raw ABI oracle is unchanged. The existing
  deterministic managed fixture still runs all 53 scenarios, including
  malformed responses, concurrent independent owners and failed releases;
  it additionally checks that loader lookup is confined to validated modern
  calls. The live PoCL and staged Ada-only consumer gates exercise both paths.
- The existing Linux x86-64 and AArch64 CI jobs run these gates independently.
  All 304 existing mutation/control cases, the 12 checkout and staged Alire
  consumers, generator checks, empty ICD, Raw preservation, native GNATdoc
  and GitHub Pages checks remain in place.

## Documentation status

The stock GNATdoc 26.0.0 and Pages workflow remains active. The official
`ada-gnatdoc-enhancer` v0.1.10 cannot reconcile native pages for nested public
generic packages in `OpenCL.Results` ([upstream issue #56](https://github.com/zackboll/ada-gnatdoc-enhancer/issues/56),
[OPENCL-DOC-002 PR #15](https://github.com/zackboll/opencl_ada/pull/15)). This
limits enhancer cutover only and does not block compatibility development
or native documentation. No integration or source-view authorization change
is part of this task.