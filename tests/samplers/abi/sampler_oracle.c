/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header oracle for OPENCL-019. The Ada driver reports its
 * own layouts and constants and calls each generated import; every value is
 * checked against cl.h here, never against an Ada declaration. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateSampler) __wrap_clCreateSampler;
extern __typeof__(clRetainSampler) __wrap_clRetainSampler;
extern __typeof__(clReleaseSampler) __wrap_clReleaseSampler;
extern __typeof__(clGetSamplerInfo) __wrap_clGetSamplerInfo;
extern __typeof__(clSetKernelArg) __wrap_clSetKernelArg;

#define SAME(fn, type) _Static_assert(__builtin_types_compatible_p(__typeof__(&__wrap_##fn), type), #fn " signature")
SAME(clCreateSampler, cl_sampler (CL_API_CALL *)(cl_context, cl_bool, cl_addressing_mode, cl_filter_mode, cl_int *));
SAME(clRetainSampler, cl_int (CL_API_CALL *)(cl_sampler));
SAME(clReleaseSampler, cl_int (CL_API_CALL *)(cl_sampler));
SAME(clGetSamplerInfo, cl_int (CL_API_CALL *)(cl_sampler, cl_sampler_info, size_t, void *, size_t *));
_Static_assert(sizeof(cl_sampler) == sizeof(void *) && sizeof(cl_mem) == sizeof(void *), "pointer handles");
_Static_assert((cl_bool)-1 > 0 && (cl_int)-1 < 0, "cl_bool is unsigned and cl_int signed");

#define CHECK(c, text) do { if (!(c)) { fprintf(stderr, "sampler ABI %s\n", text); exit(1); } } while (0)
#define LARGE ((size_t)0xF123456789ABCDEFull)
static unsigned calls[5];

/* Full-width identities: all pointer bits matter. */
void *abi_identity(unsigned n) { return (void *)(uintptr_t)(UINTPTR_MAX - 0x1000u * n - 7u); }

/* Sizes in bits and alignments in bytes, as the Ada side reports them. */
void abi_layout(unsigned which, unsigned size, unsigned alignment)
{
    static const struct { size_t size, alignment; } expected[] = {
        {sizeof(cl_sampler), _Alignof(cl_sampler)}, {sizeof(cl_bool), _Alignof(cl_bool)},
        {sizeof(cl_addressing_mode), _Alignof(cl_addressing_mode)},
        {sizeof(cl_filter_mode), _Alignof(cl_filter_mode)}, {sizeof(cl_sampler_info), _Alignof(cl_sampler_info)},
        {sizeof(cl_int), _Alignof(cl_int)}, {sizeof(cl_mem), _Alignof(cl_mem)},
        {sizeof(cl_uint), _Alignof(cl_uint)}, {sizeof(cl_context), _Alignof(cl_context)}};
    if (which >= sizeof expected / sizeof expected[0] || size != expected[which].size * 8
        || alignment != expected[which].alignment) {
        fprintf(stderr, "sampler ABI layout %u\n", which);
        exit(1);
    }
}
void abi_signedness(int status, int boolean, int mode, int filter)
{ CHECK(status && !boolean && !mode && !filter, "integer signedness"); }
void abi_constant(unsigned which, long long value)
{
    static const long long expected[] = {
        CL_FALSE, CL_TRUE, CL_INVALID_SAMPLER, CL_ADDRESS_NONE, CL_ADDRESS_CLAMP_TO_EDGE, CL_ADDRESS_CLAMP,
        CL_ADDRESS_REPEAT, CL_ADDRESS_MIRRORED_REPEAT, CL_FILTER_NEAREST, CL_FILTER_LINEAR,
        CL_SAMPLER_REFERENCE_COUNT, CL_SAMPLER_CONTEXT, CL_SAMPLER_NORMALIZED_COORDS,
        CL_SAMPLER_ADDRESSING_MODE, CL_SAMPLER_FILTER_MODE};
    if (which >= sizeof expected / sizeof expected[0] || value != expected[which]) {
        fprintf(stderr, "sampler ABI constant %u\n", which);
        exit(1);
    }
}
void abi_null(const void *const *sampler) { CHECK(*sampler == NULL, "null sampler identity"); }

cl_sampler CL_API_CALL __wrap_clCreateSampler(cl_context c, cl_bool normalized, cl_addressing_mode mode,
                                             cl_filter_mode filter, cl_int *status)
{
    unsigned n = calls[0]++;
    CHECK(c == abi_identity(1), "create context identity");
    CHECK(normalized == (n ? CL_FALSE : CL_TRUE), "create normalized flag");
    CHECK(mode == (n ? CL_ADDRESS_NONE : CL_ADDRESS_MIRRORED_REPEAT), "create addressing mode");
    CHECK(filter == (n ? CL_FILTER_NEAREST : CL_FILTER_LINEAR), "create filter mode");
    CHECK((n == 0) == (status != NULL), "create status pointer");
    if (status) *status = CL_INVALID_SAMPLER;
    return abi_identity(2);
}
cl_int CL_API_CALL __wrap_clRetainSampler(cl_sampler s)
{ ++calls[1]; CHECK(s == abi_identity(2), "retain sampler identity"); return CL_OUT_OF_RESOURCES; }
cl_int CL_API_CALL __wrap_clReleaseSampler(cl_sampler s)
{ ++calls[2]; CHECK(s == abi_identity(2), "release sampler identity"); return CL_OUT_OF_HOST_MEMORY; }
cl_int CL_API_CALL __wrap_clGetSamplerInfo(cl_sampler s, cl_sampler_info key, size_t size, void *value,
                                           size_t *written)
{
    ++calls[3];
    CHECK(s == abi_identity(2) && key == CL_SAMPLER_FILTER_MODE && size == LARGE && value && written,
          "information forwarding");
    const cl_filter_mode mode = CL_FILTER_LINEAR;
    memcpy(value, &mode, sizeof mode);
    *written = LARGE - 1;
    return CL_INVALID_SAMPLER;
}
cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel k, cl_uint index, size_t size, const void *value)
{
    unsigned n = calls[4]++;
    CHECK(k == abi_identity(3) && index == 0x80000000u + n, "argument kernel and index");
    if (n == 3) { /* A null value pointer is not a pointer to a null handle. */
        CHECK(!value && size == LARGE, "null value pointer");
        return CL_SUCCESS;
    }
    CHECK(value, "argument value pointer");
    CHECK(size == (n == 1 ? sizeof(cl_sampler) : sizeof(cl_mem)), "argument byte size");
    void *handle;
    memcpy(&handle, value, sizeof handle);
    if (n == 0) CHECK(handle == abi_identity(4), "image handle indirection");
    else if (n == 1) CHECK(handle == abi_identity(2), "sampler handle indirection");
    else CHECK(handle == NULL, "null handle indirection");
    return CL_SUCCESS;
}
void abi_complete(void)
{ CHECK(calls[0] == 2 && calls[1] == 1 && calls[2] == 1 && calls[3] == 1 && calls[4] == 4, "every import was called"); }
