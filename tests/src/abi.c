/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <CL/cl_ext.h>
#include <stddef.h>
#include <stdint.h>

typedef cl_int (CL_API_CALL *platform_query)(cl_uint, cl_platform_id *, cl_uint *);
typedef cl_int (CL_API_CALL *device_query)(cl_platform_id, cl_device_type, cl_uint,
                                           cl_device_id *, cl_uint *);

_Static_assert(_Generic(&clGetPlatformIDs, platform_query: 1, default: 0),
               "header platform signature changed");
_Static_assert(_Generic(&clGetDeviceIDs, device_query: 1, default: 0),
               "header device signature changed");
_Static_assert(_Generic((cl_int)0, int32_t: 1, default: 0), "cl_int is not int32_t");
_Static_assert(_Generic((cl_uint)0, uint32_t: 1, default: 0), "cl_uint is not uint32_t");
_Static_assert(_Generic((cl_ulong)0, uint64_t: 1, default: 0), "cl_ulong is not uint64_t");
_Static_assert(_Generic((cl_bitfield)0, cl_ulong: 1, default: 0), "cl_bitfield is not cl_ulong");
_Static_assert(_Generic((cl_device_type)0, cl_bitfield: 1, default: 0), "device mask is not cl_bitfield");
_Static_assert(!_Generic((cl_device_id)0, cl_platform_id: 1, default: 0), "handle types must differ");

/* Compare the actual Ada representations with this machine's OpenCL headers.
   This test helper is never linked into the library. */
int opencl_abi_matches(size_t int_bytes, size_t uint_bytes, size_t mask_bytes,
                       size_t platform_bytes, size_t device_bytes,
                       size_t int_align, size_t uint_align, size_t mask_align,
                       size_t platform_align, size_t device_align,
                       int int_signed, int uint_signed, int mask_signed,
                       cl_int success, cl_int no_devices, cl_int no_platforms,
                       cl_device_type all_devices, cl_platform_id null_platform,
                       cl_device_id null_device)
{
    return int_bytes == sizeof(cl_int)
        && uint_bytes == sizeof(cl_uint)
        && mask_bytes == sizeof(cl_device_type)
        && platform_bytes == sizeof(cl_platform_id)
        && device_bytes == sizeof(cl_device_id)
        && int_align == _Alignof(cl_int)
        && uint_align == _Alignof(cl_uint)
        && mask_align == _Alignof(cl_device_type)
        && platform_align == _Alignof(cl_platform_id)
        && device_align == _Alignof(cl_device_id)
        && int_signed == _Generic((cl_int)0, int32_t: 1, default: 0)
        && uint_signed == !_Generic((cl_uint)0, uint32_t: 1, default: 0)
        && mask_signed == !_Generic((cl_device_type)0, uint64_t: 1, default: 0)
        && success == CL_SUCCESS
        && no_devices == CL_DEVICE_NOT_FOUND
        && no_platforms == CL_PLATFORM_NOT_FOUND_KHR
        && all_devices == CL_DEVICE_TYPE_ALL
        && null_platform == NULL && null_device == NULL;
}

/* GNU ld redirects the test program's imports here. Compare live argument
   registers/values before forwarding ordinary calls to the real loader. */
extern cl_int CL_API_CALL __real_clGetPlatformIDs(cl_uint, cl_platform_id *, cl_uint *);
extern cl_int CL_API_CALL __real_clGetDeviceIDs(cl_platform_id, cl_device_type, cl_uint,
                                              cl_device_id *, cl_uint *);

static struct {
    cl_platform_id *platform;
    cl_device_id *device;
    cl_uint *count;
    int active;
} probe;

static max_align_t platform_cookie;

cl_platform_id opencl_abi_begin(cl_platform_id *platform, cl_device_id *device, cl_uint *count)
{
    probe.platform = platform;
    probe.device = device;
    probe.count = count;
    probe.active = 1;
    return (cl_platform_id)&platform_cookie;
}

void opencl_abi_end(void)
{
    probe.active = 0;
}

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint entries, cl_platform_id *platforms, cl_uint *count)
{
    if (!probe.active)
        return __real_clGetPlatformIDs(entries, platforms, count);
    return entries == UINT32_C(0x89abcdef) && platforms == probe.platform && count == probe.count
        ? -12345 : CL_INVALID_VALUE;
}

cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id platform, cl_device_type kind, cl_uint entries,
                                        cl_device_id *devices, cl_uint *count)
{
    if (!probe.active)
        return __real_clGetDeviceIDs(platform, kind, entries, devices, count);
    return platform == (cl_platform_id)&platform_cookie && kind == UINT64_C(0x12345678abcdef01)
        && entries == UINT32_C(0xfedcba98) && devices == probe.device && count == probe.count
        ? -23456 : CL_INVALID_VALUE;
}

_Static_assert(_Generic(&__wrap_clGetPlatformIDs, platform_query: 1, default: 0), "platform wrapper ABI");
_Static_assert(_Generic(&__wrap_clGetDeviceIDs, device_query: 1, default: 0), "device wrapper ABI");
