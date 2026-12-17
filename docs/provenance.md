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
to encode the same API revision. Only the selected bootstrap declarations
are compared between them. Compare any future additions individually.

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
