/* SPDX-License-Identifier: Apache-2.0 */
/* OPENCL-021 native witness, without the binding: what does the first device
 * advertise, and does creating sub-devices behave accordingly? When it can
 * partition, also observe whether a context alone keeps a sub-device whose
 * application reference has been released. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>

#define OK(x) do { cl_int s_ = (x); if (s_) { printf("FAIL line %d: %d\n", __LINE__, s_); exit(2); } } while (0)
#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); exit(2); } } while (0)

static cl_uint references_of(cl_device_id device)
{
    cl_uint count = 0;
    OK(clGetDeviceInfo(device, CL_DEVICE_REFERENCE_COUNT, sizeof count, &count, NULL));
    return count;
}

/* The handle is queried after release only if the runtime has already counted
 * the context as a holder; otherwise that would be a use of a deleted object. */
static void context_attachment(cl_device_id root, cl_uint units)
{
    const cl_device_partition_property half[] = {CL_DEVICE_PARTITION_EQUALLY, units / 2, 0};
    cl_device_id sub[64] = {0}, parent = NULL;
    cl_uint count = 0;
    cl_int status;
    OK(clCreateSubDevices(root, half, 64, sub, &count));
    CHECK(count >= 2 && sub[0] && sub[1] && sub[0] != sub[1]);
    OK(clGetDeviceInfo(sub[0], CL_DEVICE_PARENT_DEVICE, sizeof parent, &parent, NULL));
    CHECK(parent == root && references_of(sub[0]) == 1);
    cl_context context = clCreateContext(NULL, 1, sub, NULL, NULL, &status);
    OK(status);
    const cl_uint attached = references_of(sub[0]);
    OK(clReleaseDevice(sub[0]));
    if (attached > 1) {
        const cl_uint remaining = references_of(sub[0]);
        cl_command_queue queue = clCreateCommandQueue(context, sub[0], 0, &status);
        OK(status);
        OK(clFinish(queue));
        OK(clReleaseCommandQueue(queue));
        printf("ATTACHMENT: reference count 1 -> %u with a context -> %u after release; queue still usable\n",
               attached, remaining);
    } else {
        puts("ATTACHMENT: the runtime does not count a context; the released handle was not used");
    }
    OK(clReleaseContext(context));
    for (cl_uint i = 1; i < count; ++i) OK(clReleaseDevice(sub[i]));
}

int main(void)
{
    cl_platform_id p; cl_device_id d, parent = NULL;
    cl_device_partition_property schemes[16] = {0};
    cl_device_affinity_domain domains = 0;
    cl_uint units = 0, maximum = 0, references = 0;
    size_t bytes = 0;
    OK(clGetPlatformIDs(1, &p, NULL));
    OK(clGetDeviceIDs(p, CL_DEVICE_TYPE_ALL, 1, &d, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_MAX_COMPUTE_UNITS, sizeof units, &units, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_PARTITION_MAX_SUB_DEVICES, sizeof maximum, &maximum, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_PARTITION_PROPERTIES, sizeof schemes, schemes, &bytes));
    OK(clGetDeviceInfo(d, CL_DEVICE_PARTITION_AFFINITY_DOMAIN, sizeof domains, &domains, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_PARENT_DEVICE, sizeof parent, &parent, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_REFERENCE_COUNT, sizeof references, &references, NULL));
    CHECK(!parent && references == 1);
    /* A root device's count is unchanged by retain and release. */
    OK(clRetainDevice(d));
    OK(clReleaseDevice(d));
    OK(clGetDeviceInfo(d, CL_DEVICE_REFERENCE_COUNT, sizeof references, &references, NULL));
    CHECK(references == 1);
    const size_t listed = bytes / sizeof schemes[0];
    printf("RUNTIME units=%u max_sub_devices=%u affinity=%llu schemes=%zu first=%lld\n", units, maximum,
           (unsigned long long)domains, listed, listed ? (long long)schemes[0] : 0LL);
    const cl_device_partition_property equal[] = {CL_DEVICE_PARTITION_EQUALLY, 1, 0};
    cl_uint count = 0;
    const cl_int status = clCreateSubDevices(d, equal, 0, NULL, &count);
    if (!listed || !schemes[0]) {
        printf("NOT_SUPPORTED: no partition scheme advertised; count query returned %d\n", status);
        CHECK(status != CL_SUCCESS);
    } else {
        printf("OBSERVATION: partitioning advertised; count query returned %d with %u\n", status, count);
        if (units >= 2 && units <= 128) context_attachment(d, units);
    }
    return 0;
}
