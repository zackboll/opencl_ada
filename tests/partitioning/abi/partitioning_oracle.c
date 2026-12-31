/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header judge of the three partitioning imports. */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef cl_int (CL_API_CALL *create_fn)(cl_device_id, const cl_device_partition_property *, cl_uint,
                                        cl_device_id *, cl_uint *);
typedef cl_int (CL_API_CALL *reference_fn)(cl_device_id);
#define SIGNATURE(fn, sig) _Static_assert(_Generic(&fn, sig: 1, default: 0), #fn " prototype")
SIGNATURE(clCreateSubDevices, create_fn);
SIGNATURE(clRetainDevice, reference_fn);
SIGNATURE(clReleaseDevice, reference_fn);
_Static_assert(_Generic((cl_device_partition_property)0, intptr_t: 1, default: 0), "partition word type");
_Static_assert(_Generic((cl_device_affinity_domain)0, cl_bitfield: 1, default: 0), "affinity type");

#define CHECK(ok, what) do { if (!(ok)) { fprintf(stderr, "partitioning ABI: %s\n", what); exit(1); } } while (0)
static int ids[4];
static unsigned creations, retains, releases;
cl_device_id abi_device(unsigned i) { CHECK(i < 4, "device index"); return (cl_device_id)&ids[i]; }

size_t abi_layout(unsigned i) {
    const size_t values[] = {
        sizeof(cl_device_partition_property), _Alignof(cl_device_partition_property),
        (cl_device_partition_property)-1 < 0, sizeof(void *),
        sizeof(cl_device_affinity_domain), _Alignof(cl_device_affinity_domain),
        (cl_device_affinity_domain)-1 > 0, sizeof(cl_device_id), _Alignof(cl_device_id),
        sizeof(cl_uint), sizeof(cl_int)};
    CHECK(i < sizeof values / sizeof values[0], "layout index");
    return values[i];
}

int64_t abi_constant(unsigned i) {
    const int64_t values[] = {
        CL_DEVICE_PARENT_DEVICE, CL_DEVICE_PARTITION_MAX_SUB_DEVICES, CL_DEVICE_PARTITION_PROPERTIES,
        CL_DEVICE_PARTITION_AFFINITY_DOMAIN, CL_DEVICE_PARTITION_TYPE, CL_DEVICE_REFERENCE_COUNT,
        CL_DEVICE_PARTITION_EQUALLY, CL_DEVICE_PARTITION_BY_COUNTS, CL_DEVICE_PARTITION_BY_COUNTS_LIST_END,
        CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN, CL_DEVICE_AFFINITY_DOMAIN_NUMA,
        CL_DEVICE_AFFINITY_DOMAIN_L4_CACHE, CL_DEVICE_AFFINITY_DOMAIN_L3_CACHE,
        CL_DEVICE_AFFINITY_DOMAIN_L2_CACHE, CL_DEVICE_AFFINITY_DOMAIN_L1_CACHE,
        CL_DEVICE_AFFINITY_DOMAIN_NEXT_PARTITIONABLE, CL_DEVICE_PARTITION_FAILED,
        CL_INVALID_DEVICE_PARTITION_COUNT};
    CHECK(i < sizeof values / sizeof values[0], "constant index");
    return values[i];
}

void abi_done(void) { CHECK(creations == 4 && retains == 1 && releases == 1, "every import was called"); }

cl_int __wrap_clCreateSubDevices(cl_device_id in, const cl_device_partition_property *p, cl_uint n,
                                 cl_device_id *out, cl_uint *total) {
    CHECK(in == abi_device(0), "input device identity");
    CHECK(p && (uintptr_t)p % _Alignof(cl_device_partition_property) == 0, "property storage");
    switch (++creations) {
    case 1: /* count query: by counts, with both terminators */
        CHECK(n == 0 && !out && total, "count-only arguments");
        CHECK(p[0] == CL_DEVICE_PARTITION_BY_COUNTS && p[1] == 3 && p[2] == 1 &&
              p[3] == CL_DEVICE_PARTITION_BY_COUNTS_LIST_END && p[4] == 0, "by-counts list contents");
        *total = UINT32_C(0xfedcba98);
        return CL_SUCCESS;
    case 2: /* output array and full-width signed words */
        CHECK(n == 2 && out && total, "output-array arguments");
        CHECK(p[0] == INTPTR_MIN && p[1] == INTPTR_MAX && p[2] == -1 && p[3] == 0,
              "native pointer-width signed words");
        out[0] = abi_device(1);
        out[1] = abi_device(2);
        *total = 2;
        return CL_DEVICE_PARTITION_FAILED;
    case 3: /* the count is nullable */
        CHECK(n == UINT32_MAX && out && !total, "nullable count");
        CHECK(p[0] == CL_DEVICE_PARTITION_EQUALLY && p[1] == INT64_C(0xffffffff) && p[2] == 0,
              "full cl_uint count in a property word");
        return CL_INVALID_DEVICE_PARTITION_COUNT;
    default: /* the output array is nullable */
        CHECK(creations == 4 && !out && !total && n == 0, "nullable outputs");
        CHECK(p[0] == CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN &&
              p[1] == CL_DEVICE_AFFINITY_DOMAIN_NEXT_PARTITIONABLE && p[2] == 0, "affinity list contents");
        return INT32_MIN;
    }
}

cl_int __wrap_clRetainDevice(cl_device_id device) {
    CHECK(device == abi_device(3), "retained identity");
    ++retains;
    return -701;
}

cl_int __wrap_clReleaseDevice(cl_device_id device) {
    CHECK(device == abi_device(2), "released identity");
    ++releases;
    return -702;
}
