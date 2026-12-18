# opencl_ada

[![CI](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml/badge.svg)](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml)

An Apache-2.0 Ada 2022 library for the host side of OpenCL. The first
development version (`0.1.0-dev`) enumerates platforms and devices and queries
their information through the system OpenCL loader. It has no kernel execution
or buffer API yet.

## Build and run

On Debian 13 or Ubuntu 24.04, install [Alire](https://alire.ada.dev/) with a
GNAT toolchain and GPRbuild. Install the OpenCL loader development package
to link consumers and PoCL to run the smoke test without a GPU.

```sh
sudo apt-get update
sudo apt-get install ocl-icd-opencl-dev pocl-opencl-icd
git clone https://github.com/zackboll/opencl_ada.git
cd opencl_ada
alr build
alr test
```

The test builds a [separate Ada consumer](tests/src/opencl_smoke.adb) pinned to
the checkout. It compares representations, ranges, constants and call
behavior with the pinned Khronos C headers, then runs string, scalar, array
and error-path queries against a real CPU device. To select PoCL on a system with
multiple ICDs, run `OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr test`.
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

[OpenCL.Raw](src/opencl-raw.ads) also provides `Get_Platform_Info` and
`Get_Device_Info`. Use a size query with `System.Null_Address`, then pass the
address of storage sized and aligned for the value. See the [raw ABI guide](docs/abi.md)
for caller responsibilities and target support. Run the standalone Ada-only
consumer against the local crate:

```sh
cd examples/discovery
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

## Development

`OpenCL.Raw` is generated from pinned Khronos inputs. Only the committed
Ada source is compiled; ordinary consumers do not need Python, the XML
registry, or the C test helper. To regenerate or check the committed outputs
with Python 3.10 or newer:

```sh
python3 tools/generate_bindings.py
python3 tools/generate_bindings.py --check
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
```

The [coverage report](generated/coverage.md) inventories the registry; it is
not a claim of complete support for any OpenCL version. See the
[generator guide](docs/generator/README.md), [source provenance](docs/provenance.md),
[qualification record](docs/qualification/opencl-003.md) and
[roadmap](docs/roadmap.md) for maintenance and planned ABI work.

Licensed under [Apache 2.0](LICENSE).
