# Implementation roadmap

Each milestone should leave a buildable crate and a runnable consumer.
The current bootstrap is intentionally small enough to serve as a
regression test for later generated declarations.

| Milestone | Scope | Evidence |
| --- | --- | --- |
| OPENCL-001 | Ada 2022, Alire, licensing and Linux CI | Static build, C size and constant checks, live discovery and empty-loader test |
| OPENCL-002 | Deterministic thin-binding generator | Generator, pinned inputs, declaration inventory and bootstrap ABI probes delivered for qualification and independent review |
| OPENCL-003 | ABI type mapping and raw discovery queries | Four generated imports, pinned-header reconciliation, independent ABI probes and PoCL string/scalar/array queries |
| OPENCL-004 | Typed platform and device discovery | [Ada API](architecture.md) over unchanged Raw, with bounded count/size retries, deterministic mock and concurrent tests, and [independent native PoCL comparisons](qualification/opencl-004.md) |
| OPENCL-005 | Contexts, native property words, and raw callbacks | [Qualification](qualification/opencl-005.md) of the limited owner, malformed results, release ordering, and native callback ABI |
| OPENCL-006 | Managed command queues | [Qualification](qualification/opencl-006.md) of explicit creation paths, typed properties, queue queries and native context lifetime; no buffer or execution API |
| OPENCL-007 | Managed host buffers and bounded, blocking buffer transfers | [Qualification](qualification/opencl-007.md) of memory-object ownership, context attachment, checked offsets and lengths, and exact error propagation |
| OPENCL-008 | Managed source programs and synchronous builds | [Qualification](qualification/opencl-008.md) of program ownership, context attachment, explicit device selection and bounded per-device build diagnostics |
| OPENCL-009 | Managed named kernel ownership and typed metadata | [Qualification](qualification/opencl-009.md) of kernel/program/context attachments and explicit-device work-group queries |
| OPENCL-010 | Typed kernel arguments, without execution | [Qualification](qualification/opencl-010.md) of scalar representations, buffer references, replacement/cleanup and local-memory accounting |
| OPENCL-011 | Synchronous managed NDRange path | [Qualification](qualification/opencl-011.md) of launch preflight, queue-wide completion and verified CPU computation |
| OPENCL-012 | Managed event ownership and explicit dependencies | [Qualification](qualification/opencl-012.md) of marker/barrier dispatch, event lifetime, command status, wait and profiling |
| OPENCL-013 | Asynchronous managed NDRange | [Qualification](qualification/opencl-013.md) of owned completion events, explicit dependencies, in-flight native resources and sequential argument snapshots |
| OPENCL-014 | Nonblocking host transfers | [Qualification](qualification/opencl-014.md) of staging ownership, deferred access, queue recovery and read isolation |
| OPENCL-COMPAT-001 | Portable OpenCL 1.2 baseline and optional queue entry point | [Qualification](qualification/opencl-compat-001.md) of direct imports, legacy and modern loaders, and native ownership |
| OPENCL-COMPAT-002 | Structured version and capability discovery | Separate API and qualification; not part of optional entry-point resolution |
| OPENCL-015 | Generated buffer operations and managed synchronous copy/fill | [Qualification](qualification/opencl-015.md) of six generated buffer commands, `cl_buffer_region` layout, Raw sub-buffers and rectangular transfers, and validated synchronous `Copy`/`Fill` |
| OPENCL-016 | Generated buffer mapping and managed mapped-region lifetime | [Qualification](qualification/opencl-016.md) of `clEnqueueMapBuffer`/`clEnqueueUnmapMemObject`, bounded blocking `Buffers.Mapping` regions with independent references, and the unmap state machine |
| OPENCL-017 | Generated image bindings and managed 2D images | [Qualification](qualification/opencl-017.md) of seven image commands including both deprecated 1.0 constructors, `cl_image_format`/`cl_image_desc` layouts, capability and format discovery, a reviewed format policy and blocking tightly packed transfers |
| OPENCL-018 | Generated image copy/fill bindings and buffer/image interoperability | [Qualification](qualification/opencl-018.md) of four image commands, synchronous managed copy, typed fill and both buffer/image directions |
| OPENCL-019 | Sampler bindings, managed samplers and image/sampler kernel arguments | [Qualification](qualification/opencl-019.md) of four sampler commands, a managed sampler owner, typed image and sampler arguments in one ownership transaction, in-flight sampler retention and live image kernels; 64/89 cumulative OpenCL 1.2 commands |
| OPENCL-020 | Managed user events and explicit dependency signaling | [Qualification](qualification/opencl-020.md) of two user event commands, one-time signaling and gated-release restrictions; 66/89 cumulative OpenCL 1.2 commands |
| OPENCL-022 | Managed program binaries | [Qualification](qualification/opencl-022.md) of bounded binary export and single-device import; merged before OPENCL-021, 67/89 cumulative OpenCL 1.2 commands |
| OPENCL-025 | Blocking managed 2D image mapping | [Qualification](qualification/opencl-025.md) of pitched host access, retained owners, unmap completion and inaccessible maps |
| OPENCL-021 | Device partitioning and managed sub-device ownership | [Qualification](qualification/opencl-021.md) of three partitioning commands, typed capability queries, a limited sub-device owner and live sub-device computation; 72/89 cumulative OpenCL 1.2 commands |
| Later | Initial release qualification and Alire crate preparation | Audit the complete managed workflow, public API, supported platforms and packaged examples |
| Later | Extended programs and arguments, further image operations, samplers | Qualify each feature separately |
| Later | High-level asynchronous callbacks, optional features and portability | Qualify callback state and actual context destruction independently; resolve optional calls only where supported |
| Later | Documentation and release | Build GNATdoc, check examples and verify a clean Alire installation |

Keep generated low-level declarations separate from handwritten Ada
abstractions. Ordinary consumers should be able to build from a release
without fetching registry files or running a generator. Track declaration
coverage separately from handwritten API coverage and runtime support on a
particular device. Carry the result and query conventions from OPENCL-004 into
future packages; ownership and release semantics start with OPENCL-005, not
with borrowed discovery identities.

OPENCL-007 explicitly defers nonblocking transfers, managed events and event
profiling, memory mapping/unmapping, sub-buffers, images, shared virtual
memory, arbitrary host-pointer lifetime management, programs and kernels,
device-to-device copies and asynchronous callbacks.

OPENCL-008 explicitly defers program binaries, intermediate-language
programs, separate compilation and linking, specialization constants,
compiler unloading, asynchronous builds, managed build callbacks, kernel
enumeration, kernel creation and ownership, kernel arguments, NDRange
execution, managed events, and nonblocking memory transfers.

OPENCL-009 explicitly defers kernel argument binding (typed scalar, buffer and
local-memory arguments), kernel argument introspection, NDRange execution and
launch geometry validation, managed events and profiling, asynchronous
execution, kernel cloning and enumeration, and nonblocking transfers.

OPENCL-010 defers NDRange execution, queue/kernel execution compatibility and
launch geometry, events, profiling, nonblocking operations, kernel argument
introspection, half, vectors, structures/unions, arbitrary records or managed
address arguments, images, samplers, and SVM. OPENCL-011 should verify the values
actually consumed by kernels, not assume that PoCL assignment success did so.

OPENCL-011 defers managed event objects and wait lists, per-command event
execution status, profiling, asynchronous kernel execution, nonblocking
transfers, explicit nonuniform work-groups, automatic launch-size tuning,
multi-device scheduling, images, samplers and SVM.

OPENCL-012 leaves synchronous `Run` unchanged. It does not implement managed
user events, callbacks, automatic producer submission, event pooling,
cancellation, timeout mechanisms, asynchronous NDRange or nonblocking host
transfers. Device timer comparisons across devices and GPU performance are
not qualified.

OPENCL-013 retains blocking host transfers and does not introduce user-event
ownership, cancellation, callbacks, workers, pooling, automatic submission,
or host-memory tracking. OPENCL-014 adds copied staging, not caller pinning,
mapping or zero-copy. OPENCL-015 follows independent review and merge; no
release or publication is part of transfer qualification.

OPENCL-016 adds blocking managed buffer mapping only. Nonblocking managed mapping,
SVM mapping, unrestricted persistent host pointers, managed
sub-buffers, workers, cancellation and production timeouts remain out of
scope. No zero-copy, pinning or performance claim is made.

OPENCL-017 adds managed ordinary 2D images with blocking tightly packed
transfers. Managed 1D, 3D and array images, image-buffer associations, image
copy and fill, image/buffer copies, managed pitched and
nonblocking image transfers, samplers, managed image kernel arguments, and
OpenCL 2.x/3.x optional image additions remain deferred.

OPENCL-018 adds synchronous image copy, typed fill and buffer/image copies for
the same four managed formats. Asynchronous image operations,
image format conversion, managed 1D, 3D and array images, samplers, image
kernel arguments and zero-copy or graphics interoperability remain deferred.

OPENCL-019 adds samplers and typed image and sampler kernel arguments.
`clCreateSamplerWithProperties`, managed 1D, 3D and array images, nonblocking image
mapping, asynchronous image host transfers, format conversion, kernel argument
introspection, SVM, device-side enqueue and graphics interoperability remain
deferred.

OPENCL-020 adds managed user events (`clCreateUserEvent`,
`clSetUserEventStatus`) with explicit one-time signaling. Event callbacks,
background signaling workers, timeouts, cancellation and OpenCL 2.x
dependencies remain out of scope, and the binding does not track which owners
have commands waiting on a user event.

OPENCL-021 adds device partitioning (`clCreateSubDevices`, `clRetainDevice`,
`clReleaseDevice`) with managed sub-device ownership. `cl_ext_device_fission`,
automatic partition selection or fallback, multi-device scheduling and load
balancing remain out of scope. Affinity-domain partitioning is qualified only
with deterministic fixtures, and no GPU sub-device has been exercised.

OPENCL-022 adds managed program binary export and single-device import.
Automatic program caches, cache invalidation, portable serialization, managed
multi-device import, separate compilation and linking, intermediate-language
programs, specialization constants, asynchronous builds and OpenCL 2.x/3.x
optional features remain out of scope.

OPENCL-023 adds [optional kernel argument introspection](qualification/opencl-023.md)
without changing assignment or dispatch. Automatic signature validation,
marshaling, arbitrary structures and vectors, kernel enumeration and cloning,
and post-1.2 type flags remain outside this milestone.
