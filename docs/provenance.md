# Source provenance

`opencl_ada` began in a new Git history. Its Ada packages, test program and
build files were written for this project. No source, tests, examples or
documentation were imported from another Ada binding.

## Pinned Khronos inputs

The [manifest](../upstream/khronos/manifest.json) records the repository,
release, immutable commit, repository-relative path and SHA-256 for every
vendored file. The files are unmodified, including their notices.

| Upstream input | Role | File-level license and copyright |
| --- | --- | --- |
| OpenCL-Docs [xml/cl.xml](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/xml/cl.xml) | API declarations and availability inventory | Apache-2.0 **with the exceptions in the XML**; copyright 2013–2026 The Khronos Group Inc. |
| OpenCL-Headers [CL/cl.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl.h) | C handles, constants and prototypes | Apache-2.0; copyright (c) 2008–2026 The Khronos Group Inc. |
| OpenCL-Headers [CL/cl_ext.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl_ext.h) | `CL_PLATFORM_NOT_FOUND_KHR` | Apache-2.0; copyright (c) 2008–2026 The Khronos Group Inc. |
| OpenCL-Headers [CL/cl_platform.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl_platform.h) | C scalar declarations and calling conventions | Apache-2.0; copyright (c) 2008–2026 The Khronos Group Inc. |
| OpenCL-Headers [CL/cl_version.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl_version.h) | Transitive include; header version macros | Apache-2.0; copyright (c) 2018–2026 The Khronos Group Inc. |

Verified directly against upstream: annotated tag `v3.1.2` peels to
`219be24fc8947c68ee45b4d25b55a92b8f799f29` (OpenCL-Docs; release published
2026-09-17); `v2026.05.29` peels to `6fe718c31a45fe25151362a72ef041c3a1047cbd`
(OpenCL-Headers; published 2026-05-29). The headers and XML both identify
OpenCL 3.1, but the header snapshot predates the registry and is not assumed
to encode the same API revision. The [OPENCL-003 reconciliation](qualification/opencl-003.md#registryheader-reconciliation)
compares the selected discovery declarations. Compare future additions individually.

The OpenCL-Docs [top-level license guidance](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/LICENSE)
points to file-level terms. The XML preserves the full generated-code
attribution and combination exceptions in its opening comment. The generated
Ada retains attribution regardless of the attribution exception. The project
[LICENSE](../LICENSE) is byte-identical to the pinned
[OpenCL-Headers LICENSE](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/LICENSE).
No proprietary specification prose, driver or runtime binary is bundled.

The [generated binding](../src/opencl-raw.ads) is an Apache-2.0 adaptation.
The generator, policies, tests and original documentation are independently
developed under Apache-2.0. No other Ada binding was used. Ordinary builds
compile the committed Ada; the generator reads the local registry, while the
ABI test compiles against the pinned headers. Neither workflow fetches
Khronos files. See the [generator guide](generator/README.md) for updates.

The caller guidance and runtime test semantics are based on the pinned
OpenCL-Docs [OpenCL Platform Layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_platform_layer.asciidoc)
(copyright 2017–2026 The Khronos Group Inc., CC-BY-4.0). No source or
specification prose from that file is bundled. Ada interoperability follows
the language-defined `Interfaces`/`Interfaces.C` packages (Ada 2022 Reference
Manual, [Annex B](https://www.ada-auth.org/standards/22rm/html/RM-B.html))
and GNAT's target layouts, tested directly by the C oracle. No new generator
or consumer dependencies were introduced. PoCL (MIT) and ocl-icd (BSD-2-Clause)
remain external runtime qualification tools; no binaries are bundled.

OPENCL-005 reuses the same immutable registry and headers. The context imports,
constants and callback profile are derived from the pinned declarations; the
native type policy and the C ABI and lifecycle oracles were written independently
for this repository. No previous OpenCL Ada binding or fork was consulted or
used. The same OpenCL Platform Layer source informs context creation, ownership,
properties and callback behavior; no additional upstream files are vendored.
OPENCL-006 also uses the same pinned [Runtime Layer source](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc)
for command queue creation, property interpretation, queries and implicit
flush on release. The Platform Layer `clReleaseContext` contract explicitly
includes attached queues in context lifetime. Queue Ada code and its test
fixtures are independent implementations; expected C types and calls in the
oracle are written against the unchanged pinned headers, not the Ada output.

OPENCL-007 uses those same immutable inputs. Memory-object and transfer
signatures, typedefs and enumerants are selected from `cl.xml` and ABI-tested
using an independent oracle compiled against pinned `CL/cl.h` and its pinned
includes. The OpenCL Runtime Layer informs lifetime, memory flags, metadata
and transfer semantics. The managed implementation, mock reference and
byte-storage model, and test programs were independently written for this
repository without consulting or adapting a previous Ada OpenCL binding.
No new upstream source or dependency is bundled.

OPENCL-008 preserves the same license, attribution and immutable registry
and header inputs. The selected program declarations come from `cl.xml`;
the narrow source-pointer lowering preserves the pinned header's exact
pointer depth and constness. An independent C fixture compiles against
those pinned headers, and actual loader exports are checked separately.
The managed source/build implementation and fixtures were independently
written for this repository without consulting or adapting previous Ada
OpenCL bindings. No additional upstream source is bundled.

OPENCL-009 adds named kernel declarations selected from the same immutable
`cl.xml` and checks the C signatures, selectors, widths and array layout
against the same pinned OpenCL-Headers. The Khronos Runtime Layer at the
pinned OpenCL-Docs commit informs object attachments, selector semantics
and the rebuild restriction. The Ada owner, C attachment fixture and ABI
oracle were written independently for this repository. No code from a prior
Ada OpenCL binding was consulted or copied, and no new upstream input is bundled.

OPENCL-010 selects `clSetKernelArg`, the three argument-specific errors and
two floating scalar types from the same pinned registry. The same pinned
`cl.h` and `cl_platform.h` independently qualify the callable signature and
scalar layout. The pinned [Runtime Layer](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L10923)
defines copied argument storage, non-retention, resource-failure uncertainty
and local-memory selector semantics. No prior Ada OpenCL binding was consulted,
copied or adapted. No vendored file, attribution or license changed.

OPENCL-011 uses the same independent `cl.xml` and C header pins for NDRange,
associated selectors and status codes. The managed launch policy and the C
execution fixtures were written for this repository without consulting,
copying or adapting a prior Ada OpenCL binding. The pinned Runtime Layer's
[NDRange](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L11998),
[kernel release](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L10887)
and [Finish](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L14638)
sections define enqueue acceptance, deferred destruction and queue-wide
completion. No upstream files, attributions or license changed.

OPENCL-012 selects seven event commands, three event-related typedefs and 17
constants from the same registry. The C ABI oracle is independently defined
against the separately pinned headers. The handwritten owner, tests and C
fixture were written for this repository. The pinned Runtime Layer sections on
[event objects](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L12542),
[markers and barriers](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L13317),
and [profiling and flush](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L14429)
inform the managed contract. No upstream files, attributions, pins or license
changed.

OPENCL-013 selects only `CL_COMMAND_NDRANGE_KERNEL` from the same pinned
registry and reuses the existing NDRange import. The independent C fixture
and live helper were written for this repository against the unchanged header
pin. The pinned Runtime Layer's release rules for
[queues](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L350),
[memory objects](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L5888),
[programs](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L9380),
[kernels and their arguments](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L10887),
[events](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L13079)
and the Platform Layer's [context release rules](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_platform_layer.asciidoc#L3731)
establish deferred destruction independently of PoCL observations. The live
fixture obeys the pinned [user-event release restriction](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L12495).
No upstream file, attribution, pin, or license changed.

OPENCL-014 selects only the registry command types for buffer reads and
writes from those same inputs. The pinned Runtime Layer defines
[host pointer reuse](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L1063),
[terminal status and successful waits](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L12552),
[why status polling is not host synchronization](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L12942),
[submission and implicit flush](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L14613)
and [queue synchronization](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L14647).
The deferred destruction and user-event rules above also apply to transfers.
The staging policy, native model and fault injections are project code, not
Khronos guarantees about malformed implementations.

OPENCL-018 selects four image copy and fill commands, `CL_IMAGE_FORMAT_MISMATCH`
and four image command types from the same pinned registry, reconciled with the
pinned `cl.h`. The Runtime Layer sections on
[copying image objects](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L3827),
[filling image objects](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L3975)
and [image/buffer copies](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/api/opencl_runtime_layer.asciidoc#L4104)
inform the managed contract. The C oracle, fixtures and witnesses were written
for this repository. No upstream file, attribution, pin or license changed.
