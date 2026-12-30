/* SPDX-License-Identifier: Apache-2.0 */
/* Reuse the assignment and ownership ledger. Interpose only on count
 * retrieval to inject protocol failures independently of the setter. */
#define __wrap_clGetKernelInfo ordinary_kernel_info
#include "../../arguments/mock/argument_fixture.c"
#undef __wrap_clGetKernelInfo

static cl_uint scenario, expected_index, reads, fills, counts;
static cl_ulong bits;
static cl_kernel expected_kernel;

void arg_setup(cl_kernel k, cl_uint index, cl_uint test, cl_ulong value)
{
    expected_kernel = k;
    expected_index = index;
    scenario = test;
    bits = value;
    reads = fills = counts = 0;
}
cl_uint arg_reads(void) { return reads; }
cl_uint arg_fills(void) { return fills; }
cl_uint arg_counts(void) { return counts; }

cl_int CL_API_CALL __wrap_clRetainKernel(cl_kernel k)
{
    (void)k;
    CHECK(0, "unexpected kernel retain");
    return CL_INVALID_KERNEL;
}

cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim,
    const size_t *offset, const size_t *global, const size_t *local,
    cl_uint n, const cl_event *events, cl_event *out)
{
    (void)q; (void)k; (void)dim; (void)offset; (void)global; (void)local; (void)n; (void)events; (void)out;
    CHECK(0, "unexpected execution");
    return CL_INVALID_KERNEL;
}

cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t n, void *v, size_t *written)
{
    if (key == CL_KERNEL_NUM_ARGS) {
        ++counts;
        if (scenario == 30) return -771;
        if (scenario == 31) { *written = sizeof(cl_uint); return CL_SUCCESS; }
        if (scenario == 32) return CL_SUCCESS;
        if (scenario == 33 && counts == 2) return CL_INVALID_KERNEL;
    }
    return ordinary_kernel_info(k, key, n, v, written);
}

cl_int CL_API_CALL __wrap_clGetKernelArgInfo(cl_kernel k, cl_uint index, cl_kernel_arg_info key,
                                           size_t capacity, void *out, size_t *written)
{
    CHECK(k && k == expected_kernel && k->refs == 1, "kernel identity");
    CHECK(index == expected_index, "argument index forwarding");
    CHECK(index < k->count, "argument index validation");
    CHECK(written && (out != NULL) == (capacity != 0), "query protocol");
    ++reads;
    if (out) ++fills;
    if (scenario == 1) return CL_KERNEL_ARG_INFO_NOT_AVAILABLE;
    if (scenario == 2) return CL_INVALID_ARG_INDEX;
    if (scenario == 3 && reads == 2) return -733;
    if (scenario == 4 && reads == 2) return CL_KERNEL_ARG_INFO_NOT_AVAILABLE;
    if (scenario == 5) return CL_SUCCESS; /* no size */
    if (scenario == 6) { *written = capacity; return CL_SUCCESS; }
    if (key == CL_KERNEL_ARG_NAME || key == CL_KERNEL_ARG_TYPE_NAME) {
        const char *s = key == CL_KERNEL_ARG_NAME ? "field_42" : "struct Pixel *";
        if (scenario == 10) s = "";
        if (scenario == 11) s = "x";
        size_t n = strlen(s) + 1;
        if (!out) {
            if (scenario == 12) n = SIZE_MAX;
            if (scenario == 13) n = (size_t)1 << 32;
            if (scenario == 14 && reads == 1) n = 4;
            if (scenario == 15) n += 8;
            if (scenario == 16) n = 4 + fills;
            *written = n;
            return CL_SUCCESS;
        }
        if (scenario == 16 || scenario == 17 || capacity < n) return CL_INVALID_VALUE;
        if (scenario == 18) return CL_SUCCESS;
        *written = n;
        if (scenario == 19) { *written = capacity + 1; return CL_SUCCESS; }
        if (scenario == 20) return CL_SUCCESS;
        memcpy(out, s, n);
        if (scenario == 21) ((char *)out)[n - 1] = '!';
        if (scenario == 22) ((char *)out)[1] = 0;
        if (scenario == 23) --*written;
        if (scenario == 24) *written = 0;
        return CL_SUCCESS;
    }
    CHECK(key == CL_KERNEL_ARG_ADDRESS_QUALIFIER || key == CL_KERNEL_ARG_ACCESS_QUALIFIER ||
          key == CL_KERNEL_ARG_TYPE_QUALIFIER, "argument selector");
    size_t width = key == CL_KERNEL_ARG_TYPE_QUALIFIER ? sizeof(cl_bitfield) : sizeof(cl_uint);
    CHECK(out && capacity == width && (uintptr_t)out % width == 0, "qualifier storage");
    *written = width;
    if (scenario == 7) --*written;
    if (scenario == 8) ++*written;
    cl_ulong value = bits + (scenario == 9 && reads == 2);
    cl_uint narrow = (cl_uint)value;
    const void *data = width == sizeof value ? (void *)&value : (void *)&narrow;
    memcpy(out, data, width - (scenario == 25));
    return CL_SUCCESS;
}
