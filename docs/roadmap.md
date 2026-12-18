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
| OPENCL-006 | Managed command queues | Explicit context/device selection, bounded typed properties, child lifetime tests; no buffer or execution API |
| Later | Buffers, programs, kernels, events, images, samplers | Validate bounds, transfer data, report build diagnostics, execute kernels and qualify dependency chains |
| Later | High-level asynchronous callbacks, optional features and portability | Qualify callback state and actual context destruction independently; resolve optional calls only where supported |
| Later | Documentation and release | Build GNATdoc, check examples and verify a clean Alire installation |

Keep generated low-level declarations separate from handwritten Ada
abstractions. Ordinary consumers should be able to build from a release
without fetching registry files or running a generator. Track declaration
coverage separately from handwritten API coverage and runtime support on a
particular device. Carry the result and query conventions from OPENCL-004 into
future packages; ownership and release semantics start with OPENCL-005, not
with borrowed discovery identities.
