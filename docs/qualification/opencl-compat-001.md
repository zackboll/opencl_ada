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

The native archive audit checks all 37 direct OpenCL references against
the pinned core membership, including both 1.2 event enqueues. Presence of
an export does not guarantee that a device supports an operation or feature.
The current discovery string accessors are unchanged; structured version
and capability discovery is OPENCL-COMPAT-002.

## Resolution, ABI and ownership

`Legacy` remains a direct call with the native mask by value. After owner,
context, device and budget validation, `With_Properties` looks up the exact
core symbol through an already-loaded `libOpenCL.so.1` handle. No global
search, new loader, ICD/extension lookup, cached pointer or implicit fallback
is used. The temporary handle reference is balanced before the call; the
linked dependency remains resident. Linux/glibc, GNAT, and the pinned Linux
`CL_API_CALL` profile are assumed. No Windows, macOS, 32-bit or non-glibc ABI
is qualified here.

An absent or unresolved entry point yields `Entry_Point_Unavailable` with
no native status, no queue creation or release, and an empty owner. A
resolved constructor uses the same aligned three-word, zero-terminated
property list and writable `cl_int` as the former direct call. Driver errors
are preserved as native failures; contradictory or unwritten results do
not publish a reference. Successful creation transfers one reference and
does not add a context retain. Explicit close and finalization retain their
existing behavior. Adding an outcome kind may require updating exhaustive
Ada `case` statements over `Outcome_Kind` in consumers.

## Independent qualification

- `qualify_queue_compat.py` compiles two actual `libOpenCL.so.1` fixtures
  against the pinned 1.2 and 2.0 header profiles. It checks their dynamic
  exports, links an Ada-only consumer against the legacy fixture, and checks
  that the resulting executable has no undefined modern symbol. Separate
  eager-binding processes run that same consumer against each fixture. An
  additional unrelated preloaded export must be ignored with either loader.
- The fixture checks distinct native identities, property-list alignment,
  key, mask and terminator, status and handle forwarding, separate native
  rejection versus missing export, exact dispatch/release counts, use after
  parent close, and both explicit close and finalization. The fixtures are
  focused compatibility witnesses, not full ICD implementations.
- The existing pinned-header Raw ABI oracle is unchanged. The existing
  deterministic managed fixture still runs all 53 scenarios, including
  malformed responses, concurrent independent owners and failed releases;
  it additionally checks that loader lookup is confined to validated modern
  calls. The live PoCL and staged Ada-only consumer gates exercise both paths.
- The existing Linux x86-64 and AArch64 CI jobs run these gates independently.
  Generator checks, existing mutation controls, empty ICD, Raw preservation,
  native GNATdoc and GitHub Pages checks remain in place.

## Documentation status

The stock GNATdoc 26.0.0 and Pages workflow remains active. The official
`ada-gnatdoc-enhancer` v0.1.10 cannot reconcile native pages for nested public
generic packages in `OpenCL.Results` ([upstream issue #56](https://github.com/zackboll/ada-gnatdoc-enhancer/issues/56),
[OPENCL-DOC-002 PR #15](https://github.com/zackboll/opencl_ada/pull/15)). This
limits enhancer cutover only and does not block compatibility development
or native documentation. No integration or source-view authorization change
is part of this task.