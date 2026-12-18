/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test, label) do { if (!(test)) { fputs(label "\n", stderr); abort(); } } while (0)
static struct _cl_program { int tag; } program;
static struct _cl_kernel { int tag; } kernel;
static struct _cl_device_id { int tag; } device;
static unsigned step;

/* Compare the wrapped declarations with the independently pinned prototypes. */
#define WRAP(name) extern __typeof__(name) __wrap_##name
WRAP(clCreateKernel);
WRAP(clRetainKernel);
WRAP(clReleaseKernel);
WRAP(clGetKernelInfo);
WRAP(clGetKernelWorkGroupInfo);

cl_program k_abi_program(void) { return &program; }
cl_device_id k_abi_device(void) { return &device; }
cl_kernel k_abi_kernel(void) { return &kernel; }

void k_abi_layout(size_t ks, size_t ka, size_t is, size_t ia, size_t ws, size_t wa,
                  size_t ss, size_t sa, size_t ms, size_t ma, size_t ds, size_t da,
                  cl_kernel null_handle)
{
    CHECK(ks == sizeof(cl_kernel) && ka == _Alignof(cl_kernel) && null_handle == NULL, "kernel handle layout");
    CHECK(is == sizeof(cl_kernel_info) && ia == _Alignof(cl_kernel_info), "kernel selector layout");
    CHECK(ws == sizeof(cl_kernel_work_group_info) && wa == _Alignof(cl_kernel_work_group_info), "work-group selector layout");
    CHECK(ss == sizeof(size_t) && sa == _Alignof(size_t), "size_t width/alignment");
    CHECK(ms == sizeof(cl_ulong) && ma == _Alignof(cl_ulong), "cl_ulong width/alignment");
    CHECK(ds == sizeof(size_t[3]) && da == _Alignof(size_t[3]), "dimension array layout");
}

void k_abi_constants(unsigned n, cl_uint value)
{
    static const cl_uint expected[] = {
        (cl_uint)CL_INVALID_PROGRAM_EXECUTABLE, (cl_uint)CL_INVALID_KERNEL_NAME,
        (cl_uint)CL_INVALID_KERNEL_DEFINITION, (cl_uint)CL_INVALID_KERNEL,
        CL_KERNEL_FUNCTION_NAME, CL_KERNEL_NUM_ARGS, CL_KERNEL_REFERENCE_COUNT,
        CL_KERNEL_CONTEXT, CL_KERNEL_PROGRAM, CL_KERNEL_ATTRIBUTES, CL_KERNEL_WORK_GROUP_SIZE,
        CL_KERNEL_COMPILE_WORK_GROUP_SIZE, CL_KERNEL_LOCAL_MEM_SIZE,
        CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE, CL_KERNEL_PRIVATE_MEM_SIZE
    };
    CHECK(n < sizeof expected / sizeof expected[0] && value == expected[n], "kernel constant identity");
}

cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program item, const char *name, cl_int *status)
{
    CHECK(item == &program, "program forwarding");
    CHECK(name && memcmp(name, "opencl_abi", sizeof "opencl_abi") == 0, "kernel-name pointer and terminator");
    if (++step == 1) {
        CHECK(status && *status == 918, "kernel status pointer forwarding");
        *status = CL_INVALID_KERNEL_DEFINITION;
        return NULL;
    }
    CHECK(step == 2 && status == NULL, "nullable kernel status pointer");
    return &kernel;
}

cl_int CL_API_CALL __wrap_clRetainKernel(cl_kernel item)
{
    CHECK(++step == 3 && item == &kernel, "retain kernel identity");
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel item)
{
    CHECK(++step == 10 && item == &kernel, "release kernel identity");
    return CL_INVALID_KERNEL;
}

cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel item, cl_kernel_info key, size_t bytes, void *out, size_t *size)
{
    CHECK(item == &kernel && key == CL_KERNEL_NUM_ARGS, "kernel info selector and identity");
    if (++step == 4) {
        CHECK(bytes == 0 && !out && size, "kernel size probe forwarding");
        *size = sizeof(cl_uint);
    } else {
        CHECK(step == 5 && !size && bytes == sizeof(cl_uint) && out, "nullable kernel info size pointer");
        *(cl_uint *)out = UINT32_C(0xf1234567);
    }
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetKernelWorkGroupInfo(cl_kernel item, cl_device_id dev, cl_kernel_work_group_info key,
                                                  size_t bytes, void *out, size_t *size)
{
    CHECK(item == &kernel && dev == &device, "kernel work-group device forwarding");
    switch (++step) {
    case 6:
        CHECK(key == CL_KERNEL_WORK_GROUP_SIZE && bytes == (UINT64_C(1) << 40) + 37 && out && size,
              "full-width native capacity");
        *(size_t *)out = SIZE_MAX - 7;
        *size = sizeof(size_t);
        break;
    case 7:
        CHECK(key == CL_KERNEL_PRIVATE_MEM_SIZE && bytes == sizeof(cl_ulong) && out && !size,
              "private memory ABI and nullable work-group size pointer");
        *(cl_ulong *)out = UINT64_C(0xf123456789abcdef);
        break;
    case 8:
        CHECK(key == CL_KERNEL_LOCAL_MEM_SIZE && bytes == sizeof(cl_ulong) && out && size,
              "local memory ABI and byte count");
        *(cl_ulong *)out = UINT64_C(0xea9876543210abcd);
        *size = sizeof(cl_ulong);
        break;
    case 9: {
        const size_t dims[] = { (UINT64_C(1) << 40) + 1, 31, SIZE_MAX - 2 };
        CHECK(key == CL_KERNEL_COMPILE_WORK_GROUP_SIZE && bytes == sizeof dims && out && size &&
              (uintptr_t)out % _Alignof(size_t[3]) == 0, "dimension array buffer layout");
        memcpy(out, dims, sizeof dims);
        *size = sizeof dims;
        break;
    }
    default: abort();
    }
    return CL_SUCCESS;
}

void k_abi_complete(void) { CHECK(step == 10, "incomplete kernel ABI script"); }