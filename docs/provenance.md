# Source provenance

`opencl_ada` began in a new Git history. Its Ada packages, test program and
build files were written for this project. No source, tests, examples or
documentation were imported from another Ada binding.

## Current declarations

The two entry points in [OpenCL.Raw](../src/opencl-raw.ads) were translated
by hand from the Khronos [OpenCL-Headers v2026.05.29 release](https://github.com/KhronosGroup/OpenCL-Headers/tree/6fe718c31a45fe25151362a72ef041c3a1047cbd).
The release commit is `6fe718c31a45fe25151362a72ef041c3a1047cbd`.

| Upstream input | Used here |
| --- | --- |
| [CL/cl_platform.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl_platform.h) | Fixed-width integer types |
| [CL/cl.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl.h) | Handle types, device mask, status codes, platform and device queries |
| [CL/cl_ext.h](https://github.com/KhronosGroup/OpenCL-Headers/blob/6fe718c31a45fe25151362a72ef041c3a1047cbd/CL/cl_ext.h) | `CL_PLATFORM_NOT_FOUND_KHR` |

Copyright (c) 2008-2026 The Khronos Group Inc. The headers are distributed
under the [Apache License 2.0](../LICENSE). In the Ada translation, function
names use Ada spelling, opaque handles have separate private types, and
pointer parameters use anonymous access types. The external names match the
OpenCL C ABI. No headers, drivers or runtime binaries are bundled.

The C helper under `tests/` compiles against the **installed** headers.
The release above records the design input. A local build does not fetch it.

## Future generation

A candidate source for the generator is the
[Khronos XML registry at v3.1.2](https://github.com/KhronosGroup/OpenCL-Docs/blob/219be24fc8947c68ee45b4d25b55a92b8f799f29/xml/cl.xml).
The registry is not an input to the current build. Review its file-level
license and exceptions when adding it. Record the exact input commits,
file checksums, generator version and regeneration command with the output.
Keep upstream notices and mark adaptations. Use the official specifications
for behavior and write examples and explanatory prose independently.
