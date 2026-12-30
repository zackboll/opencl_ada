#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Stage ordinary distribution files only. No build can see the registry,
# generator, generated reports or C test shim through the local crate pin.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
case ${1-} in
    '') queue_profile=both ;;
    --legacy-only) queue_profile=legacy ;;
    *) echo 'usage: qualify_consumer.sh [--legacy-only]' >&2; exit 2 ;;
esac
qualify_example() (
    cd "$1"
    program_name=$2
    alr -n build
    output=$(timeout -k 5 90 "./bin/$2")
    printf '%s\n' "$output"
    # Check that a device is shown, not just a platform or an empty ICD.
    printf '%s\n' "$output" | grep -q '^  [^ ]'
    if [ "$2" = opencl_typed_discovery ]; then
        for field in Type Available 'Compute units' 'Global memory (bytes)' \
                     'Max work-group size' 'Max work-item dimensions' 'Max work-item sizes'; do
            printf '%s\n' "$output" | grep -Fq "    $field:"
        done
    elif [ "$2" = opencl_capabilities ]; then
        for line in '  Runtime: ' '  Platform extensions:' '  Device: ' '    Compiler available: ' \
                    '    Runtime: ' '    Runtime meets 1.2: ' '    Runtime meets 2.0.1: ' \
                    '    OpenCL C version: ' '    OpenCL C versions:' \
                    '    Device extensions:' '    OpenCL C features:' '    __opencl_c_fp64: '; do
            printf '%s\n' "$output" | grep -Fq "$line"
        done
    elif [ "$2" = opencl_managed_context ]; then
        printf '%s\n' "$output" | grep -Fq 'Context explicitly closed'
        printf '%s\n' "$output" | grep -Fq '  Device: '
        output=$("./bin/$2" --scope-exit)
        printf '%s\n' "$output" | grep -Fq 'Leaving scope with open owner (automatic cleanup)'
    elif [ "$2" = opencl_managed_queue ]; then
        set -- "$output"
        if [ "$queue_profile" = both ]; then
            modern=$(timeout -k 5 90 ./bin/opencl_managed_queue --with-properties)
            printf '%s\n' "$modern"
            set -- "$@" "$modern"
        fi
        for both do
            for line in '  Device: ' '  Queue property mask:' '  Queue reference count (observation):' \
                        '  Queue still valid after originating context closed' 'Queue explicitly closed'; do
                printf '%s\n' "$both" | grep -Fq "$line"
            done
        done
    elif [ "$2" = opencl_managed_buffer ]; then
        for line in '  Device: ' 'Full and partial blocking transfers verified byte for byte' \
                    'Buffer, queue and context explicitly closed'; do
            printf '%s\n' "$output" | grep -Fq "$line"
        done
    elif [ "$2" = opencl_image_mapping ]; then
        # Both pinned PoCL profiles and Oclgrind advertise all four.
        for format in R_UNSIGNED_INT8 RGBA_UNSIGNED_INT8 RGBA_UNORM_INT8 RGBA_FLOAT32; do
            printf '%s\n' "$output" | grep -Eq "^PASS: image mapping $format pitch [1-9][0-9]* row [1-9][0-9]*$"
        done
    elif [ "$2" = opencl_image_objects ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        if printf '%s\n' "$output" | grep -Fxq 'Image transfer verified; every owner explicitly closed'; then
            for line in '  Selected format: RGBA, UNSIGNED_INT8' '  Created 8 x 6 image, 4 bytes per pixel' \
                        '  Wrote the full image, then a 3x2 region at pixel (4, 2)' \
                        '  All 192 image bytes match the independent host calculation'; do
                printf '%s\n' "$output" | grep -Fxq "$line"
            done
        else
            # An explicit capability limitation is a valid, distinct outcome.
            printf '%s\n' "$output" | grep -Fxq 'No device with image support and the RGBA, UNSIGNED_INT8 format; no image computation was run'
            printf '%s\n' 'NOT_SUPPORTED: image example reported a capability limitation'
        fi
    elif [ "$2" = opencl_image_operations ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        if printf '%s\n' "$output" | grep -Fxq 'Image operations verified; every owner explicitly closed'; then
            for line in '  Selected format: RGBA, UNSIGNED_INT8' '  Filled both images with typed colors' \
                        '  Copied a 3x2 patch from the input buffer into the source image' \
                        '  Copied a 5x4 rectangle between the images and filled a 2x2 corner' \
                        '  Copied the whole target image into the output buffer' \
                        '  All 208 output buffer bytes and both images match the host calculation'; do
                printf '%s\n' "$output" | grep -Fxq "$line"
            done
        else
            # An explicit capability limitation is a valid, distinct outcome.
            printf '%s\n' "$output" | grep -Fxq 'No device with image support and the RGBA, UNSIGNED_INT8 format; no image computation was run'
            printf '%s\n' 'NOT_SUPPORTED: image operations example reported a capability limitation'
        fi
    elif [ "$2" = opencl_buffer_mapping ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        for line in '  Mapped 16 bytes at offset 16 for READ_WRITE' \
                    '  Read 4 bytes, wrote 8 bytes; a write past the region end was rejected locally' \
                    '  Unmap accepted, then completed: UNMAPPED' \
                    '  All 48 buffer bytes match the independent host calculation' \
                    '  Region left in scope was unmapped by finalization; bytes verified' \
                    'Buffer mapping verified; every owner closed'; do
            printf '%s\n' "$output" | grep -Fxq "$line"
        done
    elif [ "$2" = opencl_buffer_operations ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        for line in '  Filled source with a 4-byte pattern and cleared the target' \
                    '  Copied 20 bytes from source offset 8 to target offset 30' \
                    '  All 64 target bytes match the independent host calculation' \
                    '  Overlapping same-buffer copy rejected locally: OVERLAP' \
                    'Buffer fill and copy verified; every owner explicitly closed'; do
            printf '%s\n' "$output" | grep -Fxq "$line"
        done
    elif [ "$2" = opencl_managed_program ]; then
        for line in '  Device: ' 'Synchronous CPU compilation succeeded' 'Deliberate compilation failure: OpenCL' \
                    'Compiler log (' 'Programs and context explicitly closed'; do
            printf '%s\n' "$output" | grep -Fq "$line"
        done
    elif [ "$2" = opencl_separate_compilation ]; then
        printf '%s\n' "$output" | grep -Fxq 'Separate compilation verified: 256 bytes; owners closed'
    elif [ "$2" = opencl_kernel_argument_info ]; then
        # Recount the individual fields in each build, not the success markers.
        # Both pinned runtimes also have to pass the image kernel consumer.
        printf '%s\n' "$output" | python3 "$root/tools/tests/verify_argument_witness.py" --require-images
    elif [ "$2" = opencl_program_binaries ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        for line in '  Exported the binary and closed the source program' \
                    '  Created a new program from the binary' \
                    '  All 256 results from the imported program match the CPU calculation' \
                    'Program binary round trip verified; every owner explicitly closed'; do
            printf '%s\n' "$output" | grep -Fxq "$line"
        done
    elif [ "$2" = opencl_managed_kernel ]; then
        for line in '  Device: ' 'Kernel still usable after program owner closed: example' \
                    '  Arguments: 0' '  Kernel work-group size:' '  Preferred multiple:' '  Local memory bytes:' \
                    'Kernel, program and context explicitly closed'; do
            printf '%s\n' "$output" | grep -Fq "$line"
        done
    elif [ "$2" = opencl_managed_arguments ]; then
        for line in '  Device: ' 'Arguments ready after original buffer owner closed' \
                    '  Managed dynamic local bytes: 64' 'All owners closed; kernel not executed'; do
            printf '%s\n' "$output" | grep -Fq "$line"
        done
    elif [ "$2" = opencl_vector_add ]; then
        printf '%s\n' "$output" | grep -Fxq 'Verified all 256 vector results'
        printf '%s\n' "$output" | grep -Fxq 'All computation owners explicitly closed'
    elif [ "$2" = opencl_managed_events ]; then
        printf '%s\n' "$output" | grep -Fxq 'Consumer execution: COMPLETE (OpenCL 0)'
        for stage in QUEUED SUBMITTED START ENDED; do
            printf '%s\n' "$output" | grep -Eq "^  Profiling $stage: [0-9]+ device ns$"
        done
        printf '%s\n' "$output" | grep -Fxq 'Producer event closed explicitly; consumer event left to finalization'
    elif [ "$2" = opencl_async_execution ]; then
        printf '%s\n' "$output" | grep -Fxq 'Consumer execution: COMPLETE (OpenCL 0)'
        printf '%s\n' "$output" | grep -Fxq 'Verified all 256 asynchronous results and four sentinels'
        printf '%s\n' "$output" | grep -Fxq 'Producer event and queue closed explicitly; consumer event left to finalization'
        for stage in QUEUED SUBMITTED START ENDED; do
            printf '%s\n' "$output" | grep -Eq "^  Profiling $stage: [0-9]+ device ns$"
        done
    elif [ "$2" = opencl_image_kernels ]; then
        printf '%s\n' "$output" | grep -Fxq '  All 256 output bytes match the host calculation'
        printf '%s\n' "$output" | grep -Fxq 'Image kernel verified; every owner released'
    elif [ "$2" = opencl_user_events ]; then
        printf '%s\n' "$output" | grep -Fxq '  Graph enqueued: user event -> kernel -> kernel -> nonblocking read, not yet started'
        printf '%s\n' "$output" | grep -Fxq '  User event signaled; dependent commands completed'
        printf '%s\n' "$output" | grep -Fxq '  All 256 results match the independent CPU calculation'
        printf '%s\n' "$output" | grep -Fxq 'User event graph verified; every owner released'
    elif [ "$2" = opencl_device_partitioning ]; then
        printf '%s\n' "$output" | grep -Fq '  Device: '
        if printf '%s\n' "$output" | grep -Fxq 'Device partitioning verified; every owner released'; then
            for line in '  Maximum sub-devices: ' '  Partition schemes: ' '  Created '; do
                printf '%s\n' "$output" | grep -Fq "$line"
            done
            for index in 1 2; do
                printf '%s\n' "$output" | grep -Fxq "  Sub-device $index: all 256 results match the independent CPU calculation"
            done
        else
            # An explicit capability limitation is a valid, distinct outcome.
            printf '%s\n' "$output" | grep -Fxq 'NOT_SUPPORTED: no device can be partitioned equally or by counts; nothing was computed'
            printf '%s\n' 'NOT_SUPPORTED: device partitioning example reported a capability limitation'
        fi
    elif [ "$2" = opencl_async_transfers ]; then
        printf '%s\n' "$output" | grep -Fxq '  Graph submitted: 2 nonblocking writes -> kernel -> nonblocking read'
        printf '%s\n' "$output" | grep -Fxq '  All 256 results match the independent CPU calculation'
        printf '%s\n' "$output" | grep -Fxq 'Asynchronous transfers completed and every resource closed explicitly'
        printf '%s\n' "$output" | grep -Eq '^  read profile \(ns\): QUEUED= ?[0-9]+ SUBMITTED= ?[0-9]+ START= ?[0-9]+ ENDED= ?[0-9]+$'
    fi
    printf 'PASS: independent Ada-only Alire consumer %s\n' "$program_name"
)

qualify_example "$root/examples/discovery" opencl_discovery
qualify_example "$root/examples/typed_discovery" opencl_typed_discovery
qualify_example "$root/examples/capabilities" opencl_capabilities
qualify_example "$root/examples/contexts" opencl_managed_context
qualify_example "$root/examples/queues" opencl_managed_queue
qualify_example "$root/examples/buffers" opencl_managed_buffer
qualify_example "$root/examples/buffer_operations" opencl_buffer_operations
qualify_example "$root/examples/buffer_mapping" opencl_buffer_mapping
qualify_example "$root/examples/programs" opencl_managed_program
qualify_example "$root/examples/separate_compilation" opencl_separate_compilation
qualify_example "$root/examples/program_binaries" opencl_program_binaries
qualify_example "$root/examples/kernels" opencl_managed_kernel
qualify_example "$root/examples/kernel_argument_info" opencl_kernel_argument_info
qualify_example "$root/examples/arguments" opencl_managed_arguments
qualify_example "$root/examples/vector_add" opencl_vector_add
qualify_example "$root/examples/managed_events" opencl_managed_events
qualify_example "$root/examples/async_execution" opencl_async_execution
qualify_example "$root/examples/async_transfers" opencl_async_transfers
qualify_example "$root/examples/user_events" opencl_user_events
qualify_example "$root/examples/image_mapping" opencl_image_mapping
qualify_example "$root/examples/image_objects" opencl_image_objects
qualify_example "$root/examples/image_operations" opencl_image_operations
qualify_example "$root/examples/image_kernels" opencl_image_kernels
qualify_example "$root/examples/device_partitioning" opencl_device_partitioning

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "$root/alire.toml" "$root/opencl_ada.gpr" "$root/LICENSE" "$stage/"
cp -R "$root/src" "$stage/src"
cd "$stage"
alr -n build
printf '%s\n' 'PASS: Ada-only library build without upstream inputs or generator'
for pair in discovery:opencl_discovery typed_discovery:opencl_typed_discovery capabilities:opencl_capabilities contexts:opencl_managed_context queues:opencl_managed_queue buffers:opencl_managed_buffer buffer_operations:opencl_buffer_operations buffer_mapping:opencl_buffer_mapping programs:opencl_managed_program program_binaries:opencl_program_binaries separate_compilation:opencl_separate_compilation kernels:opencl_managed_kernel kernel_argument_info:opencl_kernel_argument_info arguments:opencl_managed_arguments vector_add:opencl_vector_add managed_events:opencl_managed_events async_execution:opencl_async_execution async_transfers:opencl_async_transfers user_events:opencl_user_events image_mapping:opencl_image_mapping image_objects:opencl_image_objects image_operations:opencl_image_operations image_kernels:opencl_image_kernels device_partitioning:opencl_device_partitioning; do
    example=examples/${pair%:*}
    program=${pair#*:}
    mkdir -p "$example"
    cp "$root/$example/alire.toml" "$root/$example/$program.gpr" "$example/"
    cp -R "$root/$example/src" "$example/src"
    qualify_example "$stage/$example" "$program"
done