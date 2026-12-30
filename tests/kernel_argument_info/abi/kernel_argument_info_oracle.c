/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>

typedef cl_int (CL_API_CALL *query)(cl_kernel, cl_uint, cl_kernel_arg_info, size_t, void *, size_t *);
_Static_assert(_Generic(&clGetKernelArgInfo, query: 1, default: 0), "prototype");
_Static_assert(sizeof(cl_uint) == 4 && sizeof(cl_bitfield) == 8 && sizeof(size_t) == 8, "LP64");
_Static_assert(CL_KERNEL_ARG_INFO_NOT_AVAILABLE == -19 && CL_INVALID_ARG_INDEX == -49, "errors");

#define LAYOUT(T) sizeof(T), _Alignof(T), (T)-1
static const uint64_t expected[] = {
    LAYOUT(cl_uint), LAYOUT(cl_kernel_arg_info), LAYOUT(cl_kernel_arg_address_qualifier),
    LAYOUT(cl_kernel_arg_access_qualifier), LAYOUT(cl_kernel_arg_type_qualifier), LAYOUT(size_t),
    CL_INVALID_ARG_INDEX, CL_KERNEL_ARG_INFO_NOT_AVAILABLE,
    CL_KERNEL_ARG_ADDRESS_QUALIFIER, CL_KERNEL_ARG_ACCESS_QUALIFIER, CL_KERNEL_ARG_TYPE_NAME,
    CL_KERNEL_ARG_TYPE_QUALIFIER, CL_KERNEL_ARG_NAME, CL_KERNEL_ARG_ADDRESS_GLOBAL,
    CL_KERNEL_ARG_ADDRESS_LOCAL, CL_KERNEL_ARG_ADDRESS_CONSTANT, CL_KERNEL_ARG_ADDRESS_PRIVATE,
    CL_KERNEL_ARG_ACCESS_READ_ONLY, CL_KERNEL_ARG_ACCESS_WRITE_ONLY, CL_KERNEL_ARG_ACCESS_READ_WRITE,
    CL_KERNEL_ARG_ACCESS_NONE, CL_KERNEL_ARG_TYPE_NONE, CL_KERNEL_ARG_TYPE_CONST,
    CL_KERNEL_ARG_TYPE_RESTRICT, CL_KERNEL_ARG_TYPE_VOLATILE
};

int arg_abi(const uint64_t *values, size_t n)
{
    if (n != sizeof expected / sizeof *expected) return 0;
    for (size_t i = 0; i < n; ++i) if (values[i] != expected[i]) return 0;
    return 1;
}

static int token;
cl_kernel arg_token(void) { return (cl_kernel)&token; }
cl_int CL_API_CALL __wrap_clGetKernelArgInfo(cl_kernel k, cl_uint index, cl_kernel_arg_info key,
                                           size_t capacity, void *out, size_t *written)
{
    if (k != arg_token() || index != 0xf1234567u || key != CL_KERNEL_ARG_NAME ||
        capacity != SIZE_MAX - 3 || !out || !written || *(cl_ulong *)out != 123) {
        fputs("argument query ABI\n", stderr);
        abort();
    }
    *(cl_ulong *)out = UINT64_MAX - 9;
    *written = SIZE_MAX - 7;
    return CL_KERNEL_ARG_INFO_NOT_AVAILABLE;
}
