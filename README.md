# opencl_ada

[![CI](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml/badge.svg)](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml)

An Apache-2.0 Ada 2022 library for the host side of OpenCL. The first
development version (`0.1.0-dev`) can enumerate platforms and devices through
the system OpenCL loader. It has no kernel execution or buffer API yet.

## Build and run

On Debian 13 or Ubuntu 24.04, install [Alire](https://alire.ada.dev/) with a
GNAT toolchain and GPRbuild. For the smoke test, install the OpenCL development
package and PoCL, a CPU implementation that works without a GPU.

```sh
sudo apt-get update
sudo apt-get install ocl-icd-opencl-dev pocl-opencl-icd
git clone https://github.com/zackboll/opencl_ada.git
cd opencl_ada
alr build
alr test
```

The test builds a [separate Ada consumer](tests/src/opencl_smoke.adb) pinned to
the checkout. It compares scalar and handle sizes and constants with the
installed C headers, then requires a real platform and a non-null device ID.
A result of `-1001` means the loader could not find a platform. Check that
a vendor ICD or PoCL is installed and visible.

To exercise that error path separately with the Linux ocl-icd loader, run
the following after building the test.

```sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
```

## Use from another Alire project

The crate is in development. From a consumer project, pin a local checkout.

```sh
alr with opencl_ada --use=/absolute/path/to/opencl_ada
```

The GPR project is `opencl_ada.gpr`. Add `with "opencl_ada";` to a consumer
GPR file if needed. The Ada library uses the system linker option
`-lOpenCL`. It includes no C shim. Only the ABI test compiles C code.

```ada
with Ada.Text_IO;
with OpenCL.Raw;

procedure Count_Platforms is
   package CL renames OpenCL.Raw;
   use type CL.Int;
   Count  : aliased CL.UInt := 0;
   Status : constant CL.Int := CL.Get_Platform_IDs (0, null, Count'Access);
begin
   if Status = CL.Success then
      Ada.Text_IO.Put_Line ("Platforms:" & Count'Image);
   else
      Ada.Text_IO.Put_Line ("OpenCL status:" & Status'Image);
   end if;
end Count_Platforms;
```

[OpenCL.Raw](src/opencl-raw.ads) preserves C status codes and caller-owned
storage. For a list query, pass the first element of an array of aliased
handles and a capacity that fits the array. The current build targets
Linux x86-64. Other platforms and calling conventions are unverified.

## Development

The next milestone is reproducible generation of the low-level Ada
declarations from pinned Khronos inputs. Broader ABI coverage and an
idiomatic Ada layer for device selection, contexts, buffers and kernels
will follow. See [the roadmap](docs/roadmap.md) and
[source provenance](docs/provenance.md).

Licensed under [Apache 2.0](LICENSE).
