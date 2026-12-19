/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <assert.h>
#include <stdint.h>

typedef cl_int (CL_API_CALL *enqueue_signature)(cl_command_queue, cl_kernel, cl_uint,
    const size_t *, const size_t *, const size_t *, cl_uint, const cl_event *, cl_event *);
_Static_assert(_Generic(&clEnqueueNDRangeKernel, enqueue_signature: 1, default: 0), "pinned NDRange signature");
_Static_assert(sizeof(size_t) == 8 && sizeof(cl_uint) == 4 && sizeof(cl_ulong) == 8, "qualified ABI widths");

static struct _cl_command_queue { int id; } queue;
static struct _cl_kernel { int id; } kernel;
static struct _cl_event { int id; } event[3];
static struct _cl_device_id { int id; } device;

cl_command_queue abi_queue(void) { return &queue; }
cl_kernel abi_kernel(void) { return &kernel; }
cl_event abi_event(unsigned i) { return &event[i]; }
cl_device_id abi_device(void) { return &device; }

static const cl_int constants[] = {
    CL_INVALID_KERNEL_ARGS, CL_INVALID_WORK_DIMENSION, CL_INVALID_WORK_GROUP_SIZE,
    CL_INVALID_WORK_ITEM_SIZE, CL_INVALID_GLOBAL_OFFSET, CL_INVALID_GLOBAL_WORK_SIZE,
    CL_DEVICE_LOCAL_MEM_SIZE, CL_DEVICE_ADDRESS_BITS, CL_DEVICE_DOUBLE_FP_CONFIG, CL_DEVICE_QUEUE_PROPERTIES,
    CL_PROGRAM_BINARY_TYPE, CL_PROGRAM_BINARY_TYPE_EXECUTABLE, CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS,
    CL_DEVICE_MAX_WORK_ITEM_SIZES, CL_DEVICE_MAX_WORK_GROUP_SIZE, CL_INVALID_PROGRAM_EXECUTABLE,
    CL_INVALID_EVENT_WAIT_LIST, CL_OUT_OF_RESOURCES, CL_OUT_OF_HOST_MEMORY, CL_MEM_OBJECT_ALLOCATION_FAILURE
};
cl_int abi_constant(unsigned i) { return constants[i]; }
size_t abi_size(unsigned i) { return i ? _Alignof(size_t) : sizeof(size_t); }
cl_ulong abi_capacity(void) { return UINT64_C(0xf123456789abcdef); }
cl_int abi_status(unsigned i) { return i ? -123456789 : CL_OUT_OF_RESOURCES; }
cl_command_type abi_ndrange_type(void) { return CL_COMMAND_NDRANGE_KERNEL; }

static void array(const size_t *a, const size_t expected[3])
{
    assert(a && (uintptr_t)a % _Alignof(size_t) == 0 && "size_t pointer and alignment");
    for (unsigned i = 0; i < 3; i++) assert(a[i] == expected[i] && "size_t dimension layout and order");
}

cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim,
    const size_t *offset, const size_t *global, const size_t *local, cl_uint count,
    const cl_event *wait, cl_event *out)
{
    static unsigned calls;
    ++calls;
    assert(q == &queue && k == &kernel && "queue and kernel identity");
    static const size_t g[3] = {UINT64_C(0x1300000007), UINT64_C(0x210000000f), UINT64_C(0xff00000005)};
    array(global, g);
    if (calls == 3) {
        assert(dim == 3 && !offset && !local && !count && !wait && out && !*out && "empty asynchronous ABI");
        *out = &event[2];
        return CL_SUCCESS;
    }
    if (dim == 3) {
        assert(!offset && !local && !count && !wait && !out && "optional null pointers");
        return abi_status(0);
    }
    assert(dim == UINT32_C(0xfedcba03) && "full work_dim width");
    static const size_t o[3] = {UINT64_C(0x1200000005), UINT64_C(0x2300000003), 9};
    static const size_t l[3] = {11, UINT64_C(0x3300000005), UINT64_C(0x4400000007)};
    array(offset, o);
    array(local, l);
    assert(count == UINT32_C(0x89abc002) && "full event count width");
    assert(wait && out && out != wait && out != wait + 1 &&
           wait[0] == &event[0] && wait[1] == &event[1] && "event pointer forwarding");
    *out = &event[2];
    return abi_status(1);
}

cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id id, cl_device_info selector, size_t size,
    void *value, size_t *written)
{
    assert(id == &device && selector == CL_DEVICE_LOCAL_MEM_SIZE && size == sizeof(cl_ulong) &&
           value && (uintptr_t)value % _Alignof(cl_ulong) == 0 && written && "capacity representation");
    *(cl_ulong *)value = abi_capacity();
    *written = sizeof(cl_ulong);
    return CL_SUCCESS;
}