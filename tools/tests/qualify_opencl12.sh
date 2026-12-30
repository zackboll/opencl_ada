#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Qualification dependencies are extracted into a private directory, not installed.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export LC_ALL=C
case $(uname -m) in
    x86_64)
        arch=amd64; triplet=x86_64-linux-gnu
        icd=fd5f96634aaae53d7bc5cf60d0cdc50edb12f3b64790eb0c045377b46fe3bcea
        ocl=0c348d98c407f396d1def91ad62cdb76e12ad1a8bf12ec6020867df86cf7ab72
        llvm=cd986403cfe53f47c41b80667f6b344c40fe35de4c5081dad9358b4c77cf64a8 ;;
    aarch64)
        arch=arm64; triplet=aarch64-linux-gnu
        icd=ef30d2908e6bb3e8e6da039840ed5396b435985e4238505415e99a4435594bff
        ocl=316c7766c3f3d4d6bd2f4439d5f6e237d0a0093ed1d73da548f978ae387f5c0c
        llvm=f22c3e843b12de66d642dceddc1db0de02934a4028dd60aecc4722f8bf04e6d6 ;;
    *) echo 'BLOCKED: no pinned native Oclgrind package for this host' >&2; exit 1 ;;
esac
unpack() {
    file=${1##*/}
    curl -fLsS --retry 2 --connect-timeout 15 --max-time 90 "https://deb.debian.org/debian/pool/main/$1" -o "$scratch/$file"
    printf '%s  %s\n' "$2" "$scratch/$file" | sha256sum -c -
    dpkg-deb -f "$scratch/$file" Package Version Architecture
    dpkg-deb -x "$scratch/$file" "$scratch/runtime"
}
unpack "o/oclgrind/oclgrind_21.10-3_$arch.deb" "$icd"
unpack "o/oclgrind/liboclgrind-21.10_21.10-3_$arch.deb" "$ocl"
unpack "l/llvm-toolchain-14/libllvm14_14.0.6-12_$arch.deb" "$llvm"
unpack l/llvm-toolchain-14/libclang-common-14-dev_14.0.6-12_all.deb 838781bfc798bcbdca68516db6546cf83677078efa57851bb957c19e265de7c6

# Keep the system ICD loader; select exactly one vendor in this subprocess.
# The packaged PCH refers to an absolute system path. Use the documented
# compiler switches and the matching extracted headers, not a patched binary.
unset LD_PRELOAD OCL_ICD_FILENAMES OPENCL_LAYERS OPENCL_LAYER_PATH OCL_ICD_PLATFORM_SORT
export OCL_ICD_VENDORS="$scratch/vendors"
export LD_LIBRARY_PATH="$scratch/runtime/usr/lib/$triplet"
export OCLGRIND_DISABLE_PCH=1 OCLGRIND_NUM_THREADS=2
export OCLGRIND_BUILD_OPTIONS="-I$scratch/runtime/usr/lib/llvm-14/lib/clang/14.0.6/include"
export OPENCL_QUALIFICATION_PLATFORM=Oclgrind
mkdir "$OCL_ICD_VENDORS"
impl="$scratch/runtime/usr/lib/oclgrind/liboclgrind-rt-icd.so"
printf '%s\n' "$impl" > "$OCL_ICD_VENDORS/oclgrind.icd"
uname -m
readelf -h "$impl" | grep -E 'Class:|Machine:'
ldd "$impl"
dpkg-query -W ocl-icd-libopencl1 clinfo libedit2 libz3-4
timeout -k 5 45 clinfo > "$scratch/clinfo"
cat "$scratch/clinfo"
grep -Eq '^Number of platforms +1$' "$scratch/clinfo"
grep -Eq '^Number of devices +1$' "$scratch/clinfo"
grep -Eq '^  Platform Version +OpenCL 1\.2 \(Oclgrind 21\.10\)$' "$scratch/clinfo"
grep -Eq '^  Device Version +OpenCL 1\.2 \(Oclgrind 21\.10\)$' "$scratch/clinfo"
grep -Eq '^  Device OpenCL C Version +OpenCL C 1\.2 \(Oclgrind 21\.10\)$' "$scratch/clinfo"
grep -Eq '^  Compiler Available +Yes$' "$scratch/clinfo"
grep -Eq '^  Driver Version +Oclgrind 21\.10$' "$scratch/clinfo"
printf '%s\n' 'PASS: verified isolated OpenCL 1.2 simulator identity'

cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_native.c -lOpenCL -o "$scratch/opencl12_native"
timeout -k 5 45 "$scratch/opencl12_native"
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_buffers.c -lOpenCL -o "$scratch/opencl12_buffers"
timeout -k 5 45 "$scratch/opencl12_buffers"
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_mapping.c -lOpenCL -o "$scratch/opencl12_mapping"
timeout -k 5 45 "$scratch/opencl12_mapping"
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_images.c -lOpenCL -o "$scratch/opencl12_images"
timeout -k 5 45 "$scratch/opencl12_images"
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_image_operations.c -lOpenCL -o "$scratch/opencl12_image_operations"
timeout -k 5 45 "$scratch/opencl12_image_operations"
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_samplers.c -lOpenCL -o "$scratch/opencl12_samplers"
for mode in keep image sampler; do
    timeout -k 5 45 "$scratch/opencl12_samplers" "$mode"
done
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_user_events.c -lOpenCL -o "$scratch/opencl12_user_events"
for mode in complete fail; do
    timeout -k 5 45 "$scratch/opencl12_user_events" "$mode"
done
# An observation, not a qualification: a blocked clFlush is reported as such.
flush=0
timeout -k 5 10 "$scratch/opencl12_user_events" flush || flush=$?
case $flush in
    0) ;;
    124) echo 'OBSERVATION: clFlush blocked behind an unsignaled user event (unsupported here)' ;;
    *) exit "$flush" ;;
esac

# Partitioning support is optional. This records whether the runtime advertises
# it; the managed live test below must then reject partitioning, not pass it.
cc -std=c11 -Wall -Wextra -Werror -I upstream/khronos/headers \
    tests/qualification/opencl12_partitioning.c -lOpenCL -o "$scratch/opencl12_partitioning"
timeout -k 5 45 "$scratch/opencl12_partitioning"

live() (
    dir=$1; stem=$2; mode=$3; shift 3
    cd "$root/tests/$dir"
    alr -n build -- "-X${mode}_TEST_MODE=live"
    timeout -k 5 90 "./bin/${stem}_live" "$@"
    printf 'PASS: OpenCL 1.2 live %s\n' "$stem"
)
live discovery discovery DISCOVERY
live contexts context CONTEXT
live queues queue QUEUE --legacy-only
live buffers buffer BUFFER --legacy-only --oclgrind-21.10
live programs program PROGRAM
live program_binaries program_binary PROGRAM_BINARY
live compilation compilation COMPILATION --oclgrind-21.10
live kernels kernel KERNEL --oclgrind-21.10
live arguments argument ARGUMENT
live execution execution EXECUTION
live events event EVENT --baseline-only
live user_events user_event USER_EVENT --oclgrind-21.10
live transfers transfer TRANSFER --basic-only
live partitioning partitioning PARTITIONING --expect-unsupported
live images image IMAGE --oclgrind-21.10
live image_operations image_ops IMAGE_OPERATION
(
    cd "$root/tests/samplers"
    alr -n build -- -XSAMPLER_TEST_MODE=live
    timeout -k 5 90 ./bin/image_kernel_live
    printf 'PASS: OpenCL 1.2 live image kernels\n'
)
sh tools/tests/qualify_consumer.sh --legacy-only