# Draft PoCL issue (not submitted)

Submitting this needs the repository owner's authorization.

## Title

`clReleaseSampler` destroys a sampler used by a pending `clEnqueueNDRangeKernel`

## Body

A sampler set as a kernel argument is freed by the last `clReleaseSampler` even
while an already enqueued NDRange using it has not run. The command then reads
freed or reused storage.

The OpenCL specification, `clReleaseSampler`
([Runtime API, v3.1.2](https://github.com/KhronosGroup/OpenCL-Docs/blob/v3.1.2/api/opencl_runtime_layer.asciidoc),
reference page `clReleaseSampler`), says:

> The sampler object is deleted after the reference count becomes zero and
> commands queued for execution on a command-queue(s) that use _sampler_ have
> finished.

### Reproducer

`opencl12_samplers.c` (attach
[the file](../../tests/qualification/opencl12_samplers.c)); it needs only
OpenCL 1.2 and native kernels:

```sh
cc -std=c11 opencl12_samplers.c -lOpenCL -o witness
./witness keep      # control: release nothing
./witness image     # control: release the image instead
./witness sampler   # release the sampler while the command is pending
```

A native kernel on another queue holds the NDRange back. The kernel reads a
1x1 `CL_RGBA`/`CL_UNSIGNED_INT8` image at x = -1 through a
`CLK_ADDRESS_CLAMP_TO_EDGE` sampler. After releasing that sampler, the program
creates a `CL_ADDRESS_CLAMP` sampler and then lets the command run. No user
event is involved.

Expected bytes, in all three modes: `11 22 33 44`.

### Observed

PoCL 6.0+debian (Debian package 6.0-6, LLVM 18.1.8), x86-64, CPU device
`cpu-skylake-avx512-AMD Ryzen 9 7945HX with Radeon Graphics`, Debian 13:

| Mode | Output |
| --- | --- |
| `keep` | `11 22 33 44` |
| `image` | `11 22 33 44` |
| `sampler` | **`0 0 0 0`** (every run, with and without `MALLOC_PERTURB_`) |

`POCL_DEBUG=refcounts` shows the sampler reaching reference count 0 and being
freed while the command is pending, and the next `clCreateSampler` reusing its
address.

Secondary result on PoCL 5.0+debian (Ubuntu 24.04 package 5.0-2.1build3, glibc
2.39, same CPU): all modes are correct with the default allocator. With
`GLIBC_TUNABLES=glibc.malloc.tcache_count=0 MALLOC_PERTURB_=165`, `sampler`
printed `0 0 0 0` in 3 of 3 runs, which is consistent with the same early free.
This was first seen with an earlier form of the program and repeated with the
attached one.

### Likely cause

Read from source, not confirmed by a patch: in `lib/CL/pocl_ndrange_kernel.c`,
`pocl_kernel_copy_args` copies the sampler handle for an ordinary launch.
`clRetainSampler` is called only in `pocl_record_ndrange_kernel` (command
buffers). The same holds in `v6.0`, `v7.2` and `main` at
`103cf299516b4cb8181a8755526731567d90cb43`. Only 6.0 and 5.0 were run.
