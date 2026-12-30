# opencl_ada

[![CI](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml/badge.svg)](https://github.com/zackboll/opencl_ada/actions/workflows/ci.yml)

An Apache-2.0 Ada 2022 library for the host side of OpenCL. The first
development version (`0.1.0-dev`) provides typed platform/device discovery
and managed OpenCL contexts, host command queues, buffers, bounded blocking
and nonblocking host transfers, synchronous device-side buffer copy and fill,
bounded host access to blocking buffer mappings, two-dimensional images
with capability and format discovery, blocking region transfers, pitched host mapping and
synchronous device-side image copy, fill and buffer/image transfers,
samplers with typed image and sampler kernel arguments,
source programs with bounded diagnostics, separate OpenCL C compilation
and linking, and named kernels with typed metadata, argument bindings and
bounded synchronous or asynchronous NDRange execution. Managed events support
explicit kernel, marker and barrier dependencies, per-command completion and
profiling, and managed user events let the application decide when dependent
commands may start. A built program's device-specific binary can be exported and
imported again without recompiling the source. Supported devices can be partitioned into managed
sub-devices that work with the same contexts, queues, programs and kernels.
For the initial release, target an **OpenCL 1.2 or newer device**
with a compatible Linux ICD loader and an online compiler for source kernels.
The legacy path does not require any OpenCL 2.x exports. The managed baseline
has been exercised on Oclgrind 21.10 (an OpenCL 1.2 simulator) and PoCL 6.0
(OpenCL 3.0 CPU); AMD OpenCL 2.x GPU evidence is narrower. Discovery can read
older device information, but the library is not qualified for linking against
a 1.0/1.1-only loader. See the [runtime qualification and limitations](docs/qualification/opencl-compat-003.md).
This is not a claim of OpenCL conformance or complete API coverage. There are
no managed event or completion callbacks.

## Documentation

The [documentation website](https://zackboll.github.io/opencl_ada/) brings
together getting started, the GNATdoc API reference, runnable examples,
and the declaration inventory. See the [documentation build guide](docs/site/README.md)
to build and qualify the site from a local revision.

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

The tests build separate Ada consumers pinned to the checkout. They check
the Raw ABI against the pinned Khronos C headers, exercise deterministic
typed discovery and lifecycle mocks (including concurrent calls), and compare
typed results with separate Raw queries against a real CPU implementation. To select
PoCL on a system with multiple ICDs, run
`OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr test`.

To exercise that error path separately with the Linux ocl-icd loader, run
the following after building the test.

```sh
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
```

## Inspect runtime and compiler capabilities

The [capabilities example](examples/capabilities/src/opencl_capabilities.adb) reports
platform/device runtime versions separately from OpenCL C, along with extension
names, supported language revisions, and optional feature macros. Legacy version
text does not supply a patch. Use `OpenCL.Versions.Find` to distinguish an exact
name match or miss from an unavailable or failed inventory; a runtime version
alone does not establish feature support.

```sh
(cd examples/capabilities && alr run)
```

## Use from another Alire project

The crate is in development. From a consumer project, pin a local checkout.

```sh
alr with opencl_ada --use=/absolute/path/to/opencl_ada
```

The GPR project is `opencl_ada.gpr`. Add `with "opencl_ada";` to a consumer
GPR file if needed. The Ada library uses the system linker option
`-lOpenCL`. It includes no C shim; the managed queue's optional entry point
uses the Linux dynamic linker (`-ldl`). Native test fixtures compile C code.

Use [typed discovery](docs/architecture.md) unless you need direct C ABI
access. Results distinguish an empty ICD from other failures and retain the
original OpenCL status when one is relevant. Check `Kind` before accessing
`Value`.

```ada
with Ada.Text_IO;
with OpenCL.Discovery.Platforms;
with OpenCL.Results;

procedure Count_Platforms is
   package Platforms renames OpenCL.Discovery.Platforms;
   use type OpenCL.Results.Outcome_Kind;
   Found : constant Platforms.Lists.Result := Platforms.Enumerate;
begin
   if Found.Kind = OpenCL.Results.Success then
      Ada.Text_IO.Put_Line ("Platforms:" & Found.Length'Image);
   else
      Ada.Text_IO.Put_Line ("Discovery: " & Found.Kind'Image);
      if Found.Status.Present then
         Ada.Text_IO.Put_Line ("OpenCL status:" & Found.Status.Code'Image);
      end if;
   end if;
end Count_Platforms;
```

Run the [typed example](examples/typed_discovery/src/opencl_typed_discovery.adb)
to list all platforms and devices. The [raw example](examples/discovery/src/opencl_discovery.adb)
remains a separate consumer of [OpenCL.Raw](src/opencl-raw.ads); see the
[raw ABI guide](docs/abi.md) for caller responsibilities and target support.

```sh
(cd examples/typed_discovery && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/discovery && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/contexts && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/queues && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/buffers && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/programs && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/kernels && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
(cd examples/arguments && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [managed context example](examples/contexts/src/opencl_managed_context.adb)
selects a platform and CPU device explicitly, prints context information, and
checks the outcome of `Close`. Pass `--scope-exit` to the built executable to
exercise automatic cleanup instead. A context owns one reference and cannot be
copied. A failed explicit `Close` leaves it open; scope exit attempts one
best-effort release but cannot guarantee successful cleanup. Raw asynchronous
callbacks are not registered or managed by `OpenCL.Contexts`.

The [managed queue example](examples/queues/src/opencl_managed_queue.adb)
selects a context and device, creates a profiling-enabled host queue, prints
its property mask and reference count, and flushes and finishes it. It then
closes the context owner and uses the queue again: the native queue keeps its
context alive. Closing or finalizing the queue releases one reference; it
does not wait for completion with `Finish`.

Choose `Legacy` (core 1.0, deprecated in 2.0) or `With_Properties` (core 2.0)
explicitly. The example defaults to `Legacy`; pass `--with-properties` to the
executable to select the modern path. `With_Properties` resolves its entry
point in the linked Linux OpenCL loader on demand. If it is unavailable,
creation returns `Entry_Point_Unavailable` without an OpenCL status. An
export does not guarantee support on the selected runtime/device; native
failures preserve the exact status and requested options are never dropped.
There is no silent fallback. Direct calls to the generated Raw 2.0 import
still require its export. Use `OpenCL.Events.Profiling` to query timestamps on
a completed event from a profiling-enabled queue.

The [managed buffer example](examples/buffers/src/opencl_managed_buffer.adb)
allocates a buffer, writes and reads byte arrays, checks every byte after a
partial update, and explicitly closes all three owners. `OpenCL.Buffers`
owns one memory reference; the native buffer survives closure or finalization
of its original context owner. `Read_Only` and `Write_Only` restrict **kernel**
access, not host transfers. Managed creation does not take a host pointer.

`Read` and `Write` take an open queue and buffer in the same native context,
a byte offset and an aliased `Byte_Array`. The array length is the byte count
and the default per-call cap is 1 MiB (`Max_Transfer_Bytes` is configurable).
For example, `Host : aliased Byte_Array := [10 .. 17 => 0];` is an eight-byte
destination. The native operation has completed on success; there is no
timeout or cancellation guarantee, and a failed native read may modify `Host`.
Synchronize owner creation, closure and finalization with their use and
synchronize overlapping host storage access. See the
[managed contracts](docs/architecture.md#managed-buffers-and-blocking-transfers).

The [buffer operations example](examples/buffer_operations/src/opencl_buffer_operations.adb)
fills one buffer with a repeated 4-byte pattern and clears another, copies a
partial region between them on the device, reads the result back and checks
all 64 bytes against an independent host calculation. `Copy` and `Fill`
validate owners, lengths, checked ranges, contexts, same-owner overlap and
(for `Fill`) a 1–128-byte power-of-two pattern with aligned offset and
length. Each enqueues once and calls `Finish` only if the runtime accepted
the command; `Result.State` is `Completed` only when both succeeded, and the
exact enqueue and completion statuses are returned separately. `Fill` uses
the native OpenCL 1.2 `clEnqueueFillBuffer`; there is no host emulation.
Aliasing between distinct owners (for example Raw sub-buffers of one
parent) is not detected locally. Sub-buffers and rectangular transfers are
Raw-only. See the [qualification record](docs/qualification/opencl-015.md).

```sh
(cd examples/buffer_operations && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [buffer mapping example](examples/buffer_mapping/src/opencl_buffer_mapping.adb)
maps 16 bytes of a buffer with a blocking `OpenCL.Buffers.Mapping.Map`, reads
and writes them through bounded `Read` and `Write` calls, unmaps explicitly,
synchronizes, reads the buffer back and checks every byte against an
independent host calculation. It then leaves a write-invalidate region in
scope to show that finalization unmaps it. The mapped address is never
exposed; `Read` and `Write` enforce the map mode (read-only, write-only,
read/write or write-invalidate) and the region bounds. Each region retains
its own buffer and queue references, so it outlives the original Ada owners.
Host access ends as soon as an unmap is accepted, the unmap is never
resubmitted, and only a successful `Synchronize` reports `Unmapped`. A
failed or unprovable unmap leaves the buffer reference deliberately
abandoned rather than released. Mapping is not claimed to be zero-copy,
pinned or faster. See the [qualification record](docs/qualification/opencl-016.md).

```sh
(cd examples/buffer_mapping && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [image example](examples/image_objects/src/opencl_image_objects.adb)
selects a device by `OpenCL.Images.Supports_Images`, lists the context's
supported 2D read/write formats and picks `RGBA`/`UNSIGNED_INT8` only if it is
listed. It creates an 8x6 image with `Create_2D`, writes every pixel and then a
3x2 region with blocking transfers, reads the image back and checks all 192
bytes against an independent host calculation, then closes every owner. A
device without images is reported as a capability limitation, not as a result.
Images are optional per device: an OpenCL 3.x version report is not proof of
image support, and a listed format is only the union over the context's
devices. `Create_2D` uses only the OpenCL 1.2 `clCreateImage` and never falls
back to the deprecated constructors, which are available in `OpenCL.Raw`.
Managed transfers are tightly packed and allowed only for four reviewed
formats whose element size matches the native query; there are no hidden
allocations or conversions. See the [image contract](docs/architecture.md#managed-images)
and the [qualification record](docs/qualification/opencl-017.md).

```sh
(cd examples/image_objects && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [image mapping example](examples/image_mapping/src/opencl_image_mapping.adb)
checks CPU image support, maps a 6×4 rectangle and updates a 3×2 patch.
`OpenCL.Images.Mapping` copies tightly packed byte arrays row by row using
the returned byte stride, without exposing the pointer or converting pixels.
The owner retains the image and queue independently. Check `Map_Result.State`:
`Mapped_Inaccessible` still requires `Unmap`, `Synchronize` and `Close`.
Map, synchronization and finalization can block indefinitely. See the
[ownership and recovery contract](docs/architecture.md#managed-image-mapping).

```sh
(cd examples/image_mapping && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [image operations example](examples/image_operations/src/opencl_image_operations.adb)
fills two images with typed colors, copies a patch from a buffer into one,
copies between the images, copies the result back into a buffer and checks
every byte of the buffer and both images. `OpenCL.Images.Operations` enqueues
one native command and calls `clFinish` only if it was accepted. `Finish`
waits for all earlier work on the queue and can block indefinitely; on an
out-of-order queue, order conflicting earlier commands first. A fill takes a
four-component `Unsigned_Color` or `Float_Color`, never stored pixel bytes.
See the [image operation contract](docs/architecture.md#managed-image-operations).

```sh
(cd examples/image_operations && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [image kernel example](examples/image_kernels/src/opencl_image_kernels.adb)
binds a managed image, sampler and buffer to a kernel, closes the image and
sampler owners, runs the kernel and checks every output byte.
`OpenCL.Samplers` creates samplers with `clCreateSampler` and
`Set_Argument` passes image and sampler handles. The kernel owner keeps its
own reference to each; the OpenCL C signature is not checked. See the
[sampler and image argument contract](docs/architecture.md#managed-samplers-and-image-arguments),
including its in-flight sampler lifetime limits.

```sh
(cd examples/image_kernels && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

The [managed program example](examples/programs/src/opencl_managed_program.adb)
creates two programs from Ada strings, closes the original context owner,
and builds each for a specifically selected CPU. One build intentionally
fails: the example checks the native compilation outcome separately from
per-device status and log retrieval, then closes both program owners.
`Create_From_Source` copies exactly the supplied bytes (default cap 1 MiB);
`Build` passes exact options (default cap 64 KiB) and can block for an
implementation-dependent duration. Neither operation interprets the strings
as shell commands. See the [managed program contracts](docs/architecture.md#managed-source-programs).

The [managed kernel example](examples/kernels/src/opencl_managed_kernel.adb)
builds a source program for a discovered CPU device, creates a named kernel,
and queries its name, argument count and work-group properties after closing
the Ada Program owner. The kernel's native Program attachment keeps both the
native Program and its Context alive. `Create` accepts exact name bytes with a
default 4 KiB native storage cap including the terminator. Work-group queries
require an explicit device; their results are not launch validation. See the
[managed kernel contracts](docs/architecture.md#managed-kernels-and-work-group-metadata).

The [managed argument example](examples/arguments/src/opencl_managed_arguments.adb)
sets a typed `int`, a buffer, and a positive local-memory size, then checks
readiness and managed dynamic bytes without enqueuing anything. Indices are
zero-based. Each managed buffer binding retains its own reference, so closing
the original Buffer owner is safe after assignment. Check `Assignment` and
`Cleanup` separately: a successful replacement can leave a release to retry.
`Arguments_Ready` is bookkeeping, not a signature or launch check. See the
[argument contracts](docs/architecture.md#managed-kernel-arguments).

### Compile and link OpenCL C separately

The [separate compilation example](examples/separate_compilation/src/opencl_separate_compilation.adb)
uses one in-memory header and two translation units. It closes the inputs
before creating a kernel and compares every output byte with a CPU calculation.

```sh
cd examples/separate_compilation
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

Check `Discovery.Devices.Compiler_Available` and `Linker_Available` independently
of the runtime version. `Programs.Compilation.Compile` leaves diagnostics on
the source owner. `Link` explicitly requests `Executable` or `Library`. Test its
`Result`, not `Is_Open`: some runtimes return a program with a failed link. The
destination then holds it for `Build_Status` and `Build_Log` only
(`Programs.Is_Failed_Link`), until `Close`. It cannot be built, compiled, linked,
used as a header or used to create a kernel. A library must be linked into an
executable before use. See
[ownership and limits](docs/architecture.md#managed-separate-compilation)
and [qualification](docs/qualification/opencl-024.md).

### Inspect kernel arguments

The [argument metadata example](examples/kernel_argument_info/src/opencl_kernel_argument_info.adb)
compares two independent builds, first without options and then with
`-cl-kernel-arg-info`. It checks names, type spellings, address spaces,
access modes and type qualifiers, then binds and runs the same computation
and verifies all 256 output bytes for each build.

```sh
cd examples/kernel_argument_info
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

Use `OpenCL.Kernels.Argument_Info` on an existing kernel. Check `Reply.Kind`
before reading `Reply.Value`; `Is_Unavailable (Reply.Kind, Reply.Status)`
identifies `CL_KERNEL_ARG_INFO_NOT_AVAILABLE` specifically. Request metadata
when building the program: a device version alone cannot predict availability,
and some implementations provide it even without the option. The binding
never rebuilds a program to get it. Unknown enum values and flag bits survive
in `Native`. A type string does not establish Ada representation compatibility,
and a qualifier says nothing about ownership. See the
[observational contract](docs/architecture.md#managed-kernel-argument-introspection).

### Reuse a compiled program

The [program binaries example](examples/program_binaries/src/opencl_program_binaries.adb)
builds a source program, exports the selected device's binary, closes the
program, creates a new one from those bytes and checks all 256 results:

```sh
cd examples/program_binaries
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

`OpenCL.Programs.Binaries` provides `Binary_Sizes`, `Binary_Size`,
`Binary_Type`, `Export_Binary` and `Create_From_Binary`; the imported program
is built with `Programs.Build`. Limits default to 64 MiB per binary and 256 MiB
per call. **A binary is specific to what produced it**: do not assume another
device, driver, compiler or architecture accepts it, and keep the source as a
fallback. This is not a program cache. See the
[binary contracts](docs/architecture.md#managed-program-binaries) and the
[qualification record](docs/qualification/opencl-022.md).

### Run a managed kernel

Run the complete [vector-addition example](examples/vector_add/src/opencl_vector_add.adb)
as a standalone Alire consumer:

```sh
cd examples/vector_add
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

The example discovers a CPU device, builds an OpenCL C program, writes two
buffers, binds the buffers and a typed bias, and checks all 256 results against
`(A + 3 * B + Bias) mod 256`. All resources are managed; the example uses no
native addresses. `OpenCL.Execution.Run (Queue, Kernel, [256])` asks the
runtime to select a local size. You can also supply offsets and explicit
uniform local sizes for one, two or three dimensions.

Inspect `Execution_Result.State`: `Not_Enqueued` identifies where preflight
stopped, `Enqueue_Failed` preserves the native enqueue status, `Completed`
means the queue finished, and `Completion_Unknown` means enqueue succeeded
but Finish did not establish completion. In that last case, do not use the
output or resubmit automatically. Explicitly `Finish` the same queue before
conflicting operations. Finish can block without a timeout and does not
establish prior dependencies for an out-of-order queue. See the
[execution contract](docs/architecture.md#managed-synchronous-execution)
for geometry, lifetime, resource limits and the conservative local-memory policy.

### Synchronize commands with managed events

The [managed event example](examples/managed_events/src/opencl_managed_events.adb)
uses two queues in one context. It enqueues a producer marker, explicitly
flushes the producer queue, and enqueues a consumer barrier with
`[OpenCL.Events.Borrow (Produced)]` as its dependency list. After the second
enqueue succeeds, the producer event owner can close: native OpenCL keeps the
dependency alive as needed. `Wait (Consumed, Result)` waits for that command,
not the entire queue. It does not release the event. The example observes the
native execution status, retrieves profiling data when available, then leaves
the consumer event to finalize after closing the original queues and context.

```sh
cd examples/managed_events
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

Check the enqueue result before using an event, and check query `Kind` before
reading `Value`. A successful status query can observe `Failed` with the exact
negative command status. An unsuccessful wait is not cancellation. For an
out-of-order queue, a marker does not on its own order later commands; a
barrier does. See the [event contract](docs/architecture.md#managed-events)
for lifetime, bounds, and the producer submission responsibility.

### Enqueue an asynchronous kernel graph

The [asynchronous computation example](examples/async_execution/src/opencl_async_execution.adb)
launches two different kernels on same-context queues, explicitly flushes
the producer, and supplies its event as the consumer dependency. It closes
the producer event after the consumer is accepted, waits for the consumer,
reports command status and profiling, and checks all 256 results and four
sentinels using an independent CPU calculation.

```sh
cd examples/async_execution
OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run
```

`OpenCL.Events.Execution.Enqueue` uses the same launch validation as `Run`,
but does not wait or finish the queue. `Accepted` means a command was queued
and the destination owns its event, not that the result is ready. If the
runtime accepts the command without returning an event, keep the same queue
and explicitly synchronize it before conflicting operations; do not re-enqueue
the command. See the [asynchronous contract](docs/architecture.md#managed-asynchronous-execution).

### Transfer bytes without blocking the submitting task

The [managed transfer example](examples/async_transfers/src/opencl_async_transfers.adb)
submits two writes, flushes their producer queue, runs a kernel depending on
both, then reads its output after the kernel event. It waits on the read,
copies its result, checks all 256 bytes against a CPU calculation, prints
available profiling timestamps and explicitly closes the owners.

```sh
cd examples/async_transfers
alr run
```

`OpenCL.Events.Transfers.Transfer` is limited. `Enqueue_Write` snapshots an
ordinary byte array before returning. `Enqueue_Read` targets private storage.
This costs an extra copy, with a default **1 MiB per transfer** staging budget.
Acceptance is not completion. Use `Borrow` for dependencies, `Wait` to
synchronize, and `Copy_Result` only for a `Completed` read. A `Poll` reporting
`Needs_Sync` or `Failed_Needs_Sync` does not authorize cleanup. Use `Wait`
or `Synchronize` before `Close`; failed reads never expose data. For
`Untracked` work, use `Synchronize`, not a second enqueue. Queue recovery
alone cannot validate missing read results.

**Finalization may block indefinitely.** `Close` refuses pending or unknown
work; retry outstanding release failures explicitly. If finalization cannot
prove native access has ended, it leaks staging and the queue reference
rather than risking use-after-free. See the [state and lifetime contract](docs/architecture.md#managed-nonblocking-transfers).

### Signal dependencies from the application

The [user events example](examples/user_events/src/opencl_user_events.adb)
enqueues two dependent kernels on two queues and a nonblocking read behind one
`OpenCL.Events.User_Events.User_Event`, confirms that nothing has started,
signals completion and checks all 256 bytes against a CPU calculation.

```sh
(cd examples/user_events && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

**While commands wait on an unsignaled user event, releasing any non-event
OpenCL object is undefined behavior**, including at scope exit. Declare the
`User_Event` after the owners whose commands use it. That orders finalization;
it does not guarantee that the signal is accepted. While work is gated, give
nonblocking transfers `On_Rejection => Defer_Release`, and see the contract for
operations that are unsupported in that window. `Complete` signals success
and `Fail` an explicit negative status, each once; `Close` refuses an
unresolved event, and finalization tries to fail it, never completing it. Some
runtimes block in `Flush` behind an unsignaled event. See the
[user event contract](docs/architecture.md#managed-user-events) and the
[qualification record](docs/qualification/opencl-020.md).

### Partition a device into sub-devices

The [device partitioning example](examples/device_partitioning/src/opencl_device_partitioning.adb)
prints a device's advertised capabilities, creates two sub-devices, computes on
each through the managed context, queue, program and kernel APIs, and releases
them with a checked `Close`.

```sh
(cd examples/device_partitioning && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)
```

Partitioning is optional. A device that advertises no usable scheme is reported
as `NOT_SUPPORTED`, and no other scheme is tried on your behalf. `Sub_Devices`
is a limited owner: borrowing an identity retains nothing, and Ada values do not
extend native lifetimes. A sub-device is a non-event object, so do not close or
finalize its owner while any command waits on an unsignaled user event.
Build programs for the devices `Programs.Associated_Devices` reports and run on
sub-device queues. The tested PoCL versions report the root in the program's
device list, not on the queues. See the [partitioning contract](docs/architecture.md#sub-device-identities-in-contexts-and-programs)
and the [qualification record](docs/qualification/opencl-021.md).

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
[typed discovery qualification record](docs/qualification/opencl-004.md),
[context qualification record](docs/qualification/opencl-005.md),
[queue qualification record](docs/qualification/opencl-006.md),
[buffer qualification record](docs/qualification/opencl-007.md),
[program qualification record](docs/qualification/opencl-008.md),
[kernel qualification record](docs/qualification/opencl-009.md),
[argument qualification record](docs/qualification/opencl-010.md),
[execution qualification record](docs/qualification/opencl-011.md),
[event qualification record](docs/qualification/opencl-012.md),
[asynchronous execution qualification record](docs/qualification/opencl-013.md),
[nonblocking transfer qualification record](docs/qualification/opencl-014.md),
[OpenCL 1.2 baseline qualification](docs/qualification/opencl-compat-001.md),
[structured capabilities qualification](docs/qualification/opencl-compat-002.md),
[image qualification record](docs/qualification/opencl-017.md),
[image mapping qualification record](docs/qualification/opencl-025.md),
[image operation qualification record](docs/qualification/opencl-018.md),
[sampler qualification record](docs/qualification/opencl-019.md),
[user event qualification record](docs/qualification/opencl-020.md),
[device partitioning qualification record](docs/qualification/opencl-021.md),
[program binary qualification record](docs/qualification/opencl-022.md) and
[roadmap](docs/roadmap.md) for maintenance and planned ABI work.

See [CI qualification](docs/qualification/opencl-ci-001.md) for the native
runner matrix, mutation shards, and instructions for adding a suite.

Licensed under [Apache 2.0](LICENSE).
