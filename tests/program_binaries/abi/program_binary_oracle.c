/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header oracle: nothing here is derived from the binding. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateProgramWithBinary) __wrap_clCreateProgramWithBinary;
extern __typeof__(clGetProgramInfo) __wrap_clGetProgramInfo;
extern __typeof__(clGetProgramBuildInfo) __wrap_clGetProgramBuildInfo;

static struct _cl_program { int tag; } program;
static struct _cl_context { int tag; } context;
static struct _cl_device_id { int tag; } devices[3];
static unsigned step;
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "program binary ABI: %s\n", message); exit(1); }
}

void binary_layout(unsigned n, unsigned na, unsigned u, unsigned ua, unsigned i, unsigned ia,
                   unsigned bp, unsigned bpa, unsigned device_stride, unsigned length_stride,
                   unsigned slot_stride, unsigned status_stride, unsigned type_bits, unsigned type_align)
{
#define LAYOUT(bits, alignment, type, label) \
    check((bits) == sizeof(type) * CHAR_BIT && (alignment) == _Alignof(type), label " layout")
    LAYOUT(n, na, size_t, "native size");
    LAYOUT(u, ua, cl_uint, "native count");
    LAYOUT(i, ia, cl_int, "native status");
    LAYOUT(bp, bpa, const unsigned char *, "binary pointer");
    LAYOUT(type_bits, type_align, cl_program_binary_type, "binary type");
#undef LAYOUT
    check(device_stride == sizeof(cl_device_id), "device array stride");
    check(length_stride == sizeof(size_t), "length array stride");
    check(slot_stride == sizeof(const unsigned char *), "binary pointer array stride");
    check(status_stride == sizeof(cl_int), "binary status array stride");
    _Static_assert(_Generic((cl_program_binary_type)0, cl_uint: 1, default: 0), "binary type typedef");
    _Static_assert((cl_int)-1 < 0, "signed status");
}

void binary_constants(cl_program_info sizes, cl_program_info binaries, cl_program_build_info selector,
                      cl_program_binary_type none, cl_program_binary_type object,
                      cl_program_binary_type library, cl_program_binary_type executable,
                      cl_int invalid_binary, cl_int minimum)
{
    check(sizes == CL_PROGRAM_BINARY_SIZES && binaries == CL_PROGRAM_BINARIES, "program binary selectors");
    check(selector == CL_PROGRAM_BINARY_TYPE, "binary type selector");
    check(none == CL_PROGRAM_BINARY_TYPE_NONE && object == CL_PROGRAM_BINARY_TYPE_COMPILED_OBJECT &&
          library == CL_PROGRAM_BINARY_TYPE_LIBRARY && executable == CL_PROGRAM_BINARY_TYPE_EXECUTABLE,
          "binary type constants");
    check(invalid_binary == CL_INVALID_BINARY, "invalid binary status");
    check(minimum == INT32_MIN, "signed status range");
}

cl_program binary_program(void) { return &program; }
cl_context binary_context(void) { return &context; }
cl_device_id binary_device(unsigned i) { check(i < 3, "device index"); return &devices[i]; }
void binary_abi_done(void) { check(step == 6, "incomplete call script"); }

cl_program CL_API_CALL __wrap_clCreateProgramWithBinary(cl_context ctx, cl_uint count, const cl_device_id *list,
    const size_t *lengths, const unsigned char **binaries, cl_int *status, cl_int *errcode)
{
    unsigned call = step++;
    check(ctx == &context, "creation symbol/context");
    if (call == 1) {
        check(count == UINT32_C(0xF1234567) && !list && !lengths && !binaries && !status && !errcode,
              "full-width device count and nullable arguments");
        return NULL;
    }
    check(call == 0 && count == 3, "creation device count");
    check(list && list[0] == &devices[2] && list[1] == &devices[0] && list[2] == &devices[1], "device array");
    check(lengths && lengths[0] == 3 && lengths[1] == LARGE + 5 && lengths[2] == 1, "native length array");
    check(binaries && memcmp(binaries[0], "a\0b", 3) == 0 && binaries[1][0] == 0xFF && binaries[2][0] == 0x80,
          "binary pointer array");
    check(status && errcode && status != errcode, "status outputs");
    status[0] = CL_SUCCESS;
    status[1] = CL_INVALID_BINARY;
    status[2] = INT32_MIN + 7;
    *errcode = -12345;
    return &program;
}

cl_int CL_API_CALL __wrap_clGetProgramInfo(cl_program item, cl_program_info selector, size_t cap, void *data,
                                           size_t *written)
{
    unsigned call = step++;
    check(item == &program && written, "program info symbol/outputs");
    if (call == 2) {
        size_t *sizes = data;
        check(selector == CL_PROGRAM_BINARY_SIZES && cap == 3 * sizeof(size_t), "size array capacity");
        check((uintptr_t)data % _Alignof(size_t) == 0, "size array alignment");
        sizes[0] = LARGE + 1; sizes[1] = 0; sizes[2] = 9;
        *written = 3 * sizeof(size_t);
        return CL_SUCCESS;
    }
    check(call == 3 && selector == CL_PROGRAM_BINARIES, "binary selector");
    unsigned char **slots = data;
    check(cap == 3 * sizeof(unsigned char *) && (uintptr_t)data % _Alignof(unsigned char *) == 0,
          "binary pointer capacity/alignment");
    check(slots[0] && !slots[1] && slots[2] && slots[0] != slots[2], "binary pointer slots");
    slots[0][0] = 0; slots[0][1] = 0xFE; slots[2][0] = 0x7F;
    *written = LARGE + 3;
    return -54321;
}

cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program item, cl_device_id device,
    cl_program_build_info selector, size_t cap, void *data, size_t *written)
{
    unsigned call = step++;
    check(call >= 4 && item == &program && selector == CL_PROGRAM_BINARY_TYPE, "binary type symbol/selector");
    check(device == &devices[call - 4], "binary type device");
    check(cap == sizeof(cl_program_binary_type) && data && written, "binary type capacity");
    *(cl_program_binary_type *)data = call == 4 ? CL_PROGRAM_BINARY_TYPE_LIBRARY : UINT32_C(0xF0000001);
    *written = sizeof(cl_program_binary_type);
    return CL_SUCCESS;
}
