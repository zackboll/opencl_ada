/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <float.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef cl_int (CL_API_CALL *argument_signature)(cl_kernel, cl_uint, size_t, const void *);
_Static_assert(_Generic(&clSetKernelArg, argument_signature: 1, default: 0), "pinned argument signature");
_Static_assert(CHAR_BIT == 8 && sizeof(cl_uint) == 4 && sizeof(size_t) == 8, "qualified Linux targets");
_Static_assert((cl_char)-1 < 0 && (cl_short)-1 < 0 && (cl_int)-1 < 0 && (cl_long)-1 < 0,
               "signed Khronos integer typedefs");
_Static_assert((cl_uchar)-1 > 0 && (cl_ushort)-1 > 0 && (cl_uint)-1 > 0 && (cl_ulong)-1 > 0,
               "unsigned Khronos integer typedefs");
_Static_assert(FLT_RADIX == 2 && FLT_MANT_DIG == 24 && FLT_MAX_EXP == 128 &&
               DBL_MANT_DIG == 53 && DBL_MAX_EXP == 1024, "binary32 and binary64");

static struct _cl_kernel { int identity; } kernel;
static struct _cl_mem { int identity; } mem;
cl_kernel arg_kernel(void) { return &kernel; }
cl_mem arg_memory(void) { return &mem; }

#define LAYOUT(type) sizeof(type), _Alignof(type)
static const size_t layout[][2] = {
    {LAYOUT(cl_char)}, {LAYOUT(cl_uchar)}, {LAYOUT(cl_short)}, {LAYOUT(cl_ushort)},
    {LAYOUT(cl_int)}, {LAYOUT(cl_uint)}, {LAYOUT(cl_long)}, {LAYOUT(cl_ulong)},
    {LAYOUT(cl_float)}, {LAYOUT(cl_double)}, {LAYOUT(cl_mem)}, {LAYOUT(size_t)}, {LAYOUT(cl_kernel)}
};
size_t arg_layout(unsigned i, unsigned align) { return layout[i][align]; }

cl_int arg_error(unsigned i)
{
    static const cl_int codes[] = {CL_INVALID_ARG_INDEX, CL_INVALID_ARG_VALUE, CL_INVALID_ARG_SIZE,
        CL_OUT_OF_RESOURCES, CL_OUT_OF_HOST_MEMORY, CL_INVALID_MEM_OBJECT, CL_INVALID_KERNEL, CL_INVALID_CONTEXT};
    return codes[i];
}

static int bytes(const void *value, size_t n, unsigned i, const void *expected)
{
    return value && n == layout[i][0] && (uintptr_t)value % layout[i][1] == 0 && memcmp(value, expected, n) == 0;
}

#define CASE(i, type, literal) case UINT32_C(0xfedcba00) + i: { \
    const type expected = literal; return bytes(value, n, i, &expected) ? CL_SUCCESS : CL_INVALID_ARG_SIZE; }

cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel item, cl_uint index, size_t n, const void *value)
{
    if (item != &kernel) return CL_INVALID_KERNEL;
    switch (index) {
    CASE(0, cl_char, -89)
    CASE(1, cl_uchar, 0xd3)
    CASE(2, cl_short, -12345)
    CASE(3, cl_ushort, 0xfedc)
    CASE(4, cl_int, -123456789)
    CASE(5, cl_uint, UINT32_C(0xf1e2d3c4))
    CASE(6, cl_long, -INT64_C(0x123456789abcdef))
    CASE(7, cl_ulong, UINT64_C(0xfedcba9876543210))
    CASE(8, uint32_t, UINT32_C(0xbf9e0419))
    CASE(9, uint64_t, UINT64_C(0x400921fb54442d18))
    CASE(10, cl_mem, &mem)
    case UINT32_C(0xfedcba0b):
        return !value && n == UINT64_C(0x123456789abcdef0) ? CL_OUT_OF_HOST_MEMORY : CL_INVALID_ARG_VALUE;
    default: return CL_INVALID_ARG_INDEX;
    }
}