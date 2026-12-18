# Implementation roadmap

Each milestone should leave a buildable crate and a runnable consumer.
The current bootstrap is intentionally small enough to serve as a
regression test for later generated declarations.

| Milestone | Scope | Evidence |
| --- | --- | --- |
| OPENCL-001 | Ada 2022, Alire, licensing and Linux CI | Static build, C size and constant checks, live discovery and empty-loader test |
| OPENCL-002 | Deterministic thin-binding generator | Generator, pinned inputs, declaration inventory and bootstrap ABI probes delivered for qualification and independent review |
| OPENCL-003 | Declaration-level ABI and coverage verification | Generate or independently model C/Ada ABI probes for selected layouts and call signatures, reconcile header/registry revisions, and add target-specific policies before expanding the binding |
| OPENCL-004 | Typed platform and device discovery | Query names, versions and capabilities with explicit error handling |
| OPENCL-005 | Contexts and queues | Test ownership, retain/release and cleanup after failed initialization |
| OPENCL-006 | Typed buffers | Validate sizes and bounds and round-trip data |
| OPENCL-007 | Programs and kernels | Build a kernel, report compiler diagnostics and verify vector addition |
| OPENCL-008 | Events and profiling | Exercise dependency chains and profiling availability |
| OPENCL-009 | Images and samplers | Verify transfers on supported devices and handle missing capabilities |
| OPENCL-010 | Optional features and extensions | Resolve optional calls only where supported |
| OPENCL-011 | Portability and hardware | Document the tested compilers, architectures, loaders and drivers |
| OPENCL-012 | Documentation and release | Build GNATdoc, check examples and verify a clean Alire installation |

Keep generated low-level declarations separate from handwritten Ada
abstractions. Ordinary consumers should be able to build from a release
without fetching registry files or running a generator. Track declaration
coverage separately from runtime support on a particular device.
