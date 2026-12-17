/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <CL/cl_ext.h>
#include <stddef.h>

/* Compare the actual Ada representations with this machine's OpenCL headers.
   This test helper is never linked into the library. */
int opencl_abi_matches(size_t int_bytes, size_t uint_bytes, size_t mask_bytes,
                       size_t platform_bytes, size_t device_bytes,
                       cl_int success, cl_int no_devices, cl_int no_platforms,
                       cl_device_type all_devices)
{
    return int_bytes == sizeof(cl_int)
        && uint_bytes == sizeof(cl_uint)
        && mask_bytes == sizeof(cl_device_type)
        && platform_bytes == sizeof(cl_platform_id)
        && device_bytes == sizeof(cl_device_id)
        && success == CL_SUCCESS
        && no_devices == CL_DEVICE_NOT_FOUND
        && no_platforms == CL_PLATFORM_NOT_FOUND_KHR
        && all_devices == CL_DEVICE_TYPE_ALL;
}
