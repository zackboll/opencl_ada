/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <CL/cl_ext.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef cl_int (CL_API_CALL *platform_info_query)(cl_platform_id, cl_platform_info,
                                                 size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *device_info_query)(cl_device_id, cl_device_info,
                                               size_t, void *, size_t *);

#define COMPATIBLE(expression, type) _Generic((expression), type: 1, default: 0)
_Static_assert(COMPATIBLE(&clGetPlatformInfo, platform_info_query), "platform info header ABI");
_Static_assert(COMPATIBLE(&clGetDeviceInfo, device_info_query), "device info header ABI");
_Static_assert(CHAR_BIT == 8, "eight-bit C bytes required");
_Static_assert(COMPATIBLE((cl_char)0, int8_t), "cl_char");
_Static_assert(COMPATIBLE((cl_uchar)0, uint8_t), "cl_uchar");
_Static_assert(COMPATIBLE((cl_short)0, int16_t), "cl_short");
_Static_assert(COMPATIBLE((cl_ushort)0, uint16_t), "cl_ushort");
_Static_assert(COMPATIBLE((cl_long)0, int64_t), "cl_long");
_Static_assert(COMPATIBLE((cl_ulong)0, uint64_t), "cl_ulong");
_Static_assert(COMPATIBLE((cl_bool)0, cl_uint), "cl_bool");
_Static_assert(COMPATIBLE((cl_bitfield)0, cl_ulong), "cl_bitfield");
_Static_assert(COMPATIBLE((cl_platform_info)0, cl_uint), "cl_platform_info");
_Static_assert(COMPATIBLE((cl_device_info)0, cl_uint), "cl_device_info");

/* Ranges encoded as uint64_t even for negative minima (modulo 2**64).
   Compare Ada value size AND object size: typed outputs write C objects. */
#define LAYOUT(type, negative, min, max) \
    {sizeof(type), _Alignof(type), negative, (uint64_t)(min), (uint64_t)(max)}
static const struct {
    size_t bytes, align;
    int is_signed;
    uint64_t first, last;
} layouts[] = {
    LAYOUT(cl_char, 1, INT8_MIN, INT8_MAX),
    LAYOUT(cl_uchar, 0, 0, UINT8_MAX),
    LAYOUT(cl_short, 1, INT16_MIN, INT16_MAX),
    LAYOUT(cl_ushort, 0, 0, UINT16_MAX),
    LAYOUT(cl_int, 1, INT32_MIN, INT32_MAX),
    LAYOUT(cl_uint, 0, 0, UINT32_MAX),
    LAYOUT(cl_long, 1, INT64_MIN, INT64_MAX),
    LAYOUT(cl_ulong, 0, 0, UINT64_MAX),
    LAYOUT(cl_bool, 0, 0, UINT32_MAX),
    LAYOUT(cl_bitfield, 0, 0, UINT64_MAX),
    LAYOUT(cl_device_type, 0, 0, UINT64_MAX),
    LAYOUT(cl_platform_info, 0, 0, UINT32_MAX),
    LAYOUT(cl_device_info, 0, 0, UINT32_MAX),
    LAYOUT(size_t, 0, 0, SIZE_MAX),
    LAYOUT(void *, 0, 0, 0),
    LAYOUT(cl_version, 0, 0, UINT32_MAX),
    LAYOUT(cl_version_khr, 0, 0, UINT32_MAX)
};

_Static_assert(COMPATIBLE((cl_version)0, uint32_t), "cl_version storage");
_Static_assert(COMPATIBLE((cl_version_khr)0, uint32_t), "cl_version_khr storage");

#define RECORD_LAYOUT(T) \
    (bytes == sizeof(T) && alignment == _Alignof(T) && ver == offsetof(T, version) \
     && name == offsetof(T, name) && extent == sizeof(((T *)0)->name) && stride == sizeof(T))
int opencl_version_record_layout(int khr, size_t bytes, size_t alignment,
                                size_t ver, size_t name, size_t extent, size_t stride)
{
    return khr ? RECORD_LAYOUT(cl_name_version_khr) : RECORD_LAYOUT(cl_name_version);
}

int opencl_version_decode(cl_version packed, unsigned major, unsigned minor, unsigned patch)
{
    return major == CL_VERSION_MAJOR(packed) && minor == CL_VERSION_MINOR(packed)
        && patch == CL_VERSION_PATCH(packed) && CL_MAKE_VERSION(major, minor, patch) == packed
        && major == CL_VERSION_MAJOR_KHR(packed) && minor == CL_VERSION_MINOR_KHR(packed)
        && patch == CL_VERSION_PATCH_KHR(packed) && CL_MAKE_VERSION_KHR(major, minor, patch) == packed;
}

int opencl_info_layout(unsigned index, size_t value_bits, size_t object_bits,
                       size_t align, int is_signed, uint64_t first, uint64_t last)
{
    return index < sizeof(layouts) / sizeof(layouts[0])
        && layouts[index].bytes * CHAR_BIT == value_bits && object_bits == value_bits
        && layouts[index].align == align && layouts[index].is_signed == is_signed
        && layouts[index].first == first && layouts[index].last == last;
}

int opencl_info_constant(unsigned index, uint64_t value)
{
    static const uint64_t expected[] = {
        CL_PLATFORM_PROFILE, CL_PLATFORM_VERSION, CL_PLATFORM_NAME,
        CL_PLATFORM_VENDOR, CL_PLATFORM_EXTENSIONS,
        CL_DEVICE_TYPE, CL_DEVICE_VENDOR_ID, CL_DEVICE_MAX_COMPUTE_UNITS,
        CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS, CL_DEVICE_MAX_WORK_GROUP_SIZE,
        CL_DEVICE_MAX_WORK_ITEM_SIZES, CL_DEVICE_GLOBAL_MEM_SIZE, CL_DEVICE_AVAILABLE,
        CL_DEVICE_NAME, CL_DEVICE_VENDOR, CL_DRIVER_VERSION, CL_DEVICE_PROFILE,
        CL_DEVICE_VERSION, CL_DEVICE_EXTENSIONS,
        CL_DEVICE_TYPE_DEFAULT, CL_DEVICE_TYPE_CPU, CL_DEVICE_TYPE_GPU,
        CL_DEVICE_TYPE_ACCELERATOR, CL_DEVICE_TYPE_CUSTOM, CL_DEVICE_TYPE_ALL,
        CL_FALSE, CL_TRUE, CL_SUCCESS, (uint64_t)CL_DEVICE_NOT_FOUND,
        (uint64_t)CL_INVALID_VALUE, (uint64_t)CL_INVALID_PLATFORM,
        (uint64_t)CL_INVALID_DEVICE, (uint64_t)CL_PLATFORM_NOT_FOUND_KHR,
        CL_PLATFORM_NUMERIC_VERSION, CL_PLATFORM_NUMERIC_VERSION_KHR,
        CL_PLATFORM_EXTENSIONS_WITH_VERSION, CL_PLATFORM_EXTENSIONS_WITH_VERSION_KHR,
        CL_DEVICE_NUMERIC_VERSION, CL_DEVICE_NUMERIC_VERSION_KHR,
        CL_DEVICE_EXTENSIONS_WITH_VERSION, CL_DEVICE_EXTENSIONS_WITH_VERSION_KHR,
        CL_DEVICE_COMPILER_AVAILABLE, CL_DEVICE_OPENCL_C_VERSION, CL_DEVICE_OPENCL_C_NUMERIC_VERSION_KHR,
        CL_DEVICE_OPENCL_C_ALL_VERSIONS, CL_DEVICE_OPENCL_C_FEATURES,
        CL_NAME_VERSION_MAX_NAME_SIZE, CL_NAME_VERSION_MAX_NAME_SIZE_KHR,
        CL_VERSION_MAJOR_BITS, CL_VERSION_MINOR_BITS, CL_VERSION_PATCH_BITS,
        CL_VERSION_MAJOR_BITS_KHR, CL_VERSION_MINOR_BITS_KHR, CL_VERSION_PATCH_BITS_KHR
    };
    return index < sizeof(expected) / sizeof(expected[0]) && expected[index] == value;
}

int opencl_info_scalars(cl_long signed_wide, cl_ulong unsigned_wide, cl_bool flag)
{
    return signed_wide == -INT64_C(0x123456789abcdef)
        && unsigned_wide == UINT64_C(0xfedcba9876543210)
        && flag == UINT32_C(0xc0abcdef);
}

extern cl_int CL_API_CALL __real_clGetPlatformInfo(cl_platform_id, cl_platform_info,
                                                  size_t, void *, size_t *);
extern cl_int CL_API_CALL __real_clGetDeviceInfo(cl_device_id, cl_device_info,
                                                size_t, void *, size_t *);

static max_align_t platform_cookie, device_cookie;
static struct {
    void *value;
    size_t *written;
    int active;
} probe;

cl_platform_id opencl_info_begin(void *value, size_t *written, cl_device_id *device)
{
    probe.value = value;
    probe.written = written;
    probe.active = 1;
    *device = (cl_device_id)&device_cookie;
    return (cl_platform_id)&platform_cookie;
}

void opencl_info_end(void)
{
    probe.active = 0;
}

/* Only write after validating both addresses and the entire scalar argument.
   The size/selector cookies are intentionally not valid OpenCL arguments;
   the probe never forwards them to the ICD. */
static int info_storage(size_t size, void *value, size_t *written, size_t cookie,
                        cl_ulong payload)
{
    if (size == 0 && value == NULL && written == NULL)
        return 1;
    if (size != cookie || value != probe.value || written != probe.written)
        return 0;
    memcpy(value, &payload, sizeof(payload));
    *written = cookie ^ (size_t)UINT64_C(0xff55112233445566);
    return 1;
}

cl_int CL_API_CALL __wrap_clGetPlatformInfo(cl_platform_id platform, cl_platform_info selector,
                                          size_t size, void *value, size_t *written)
{
    if (!probe.active)
        return __real_clGetPlatformInfo(platform, selector, size, value, written);
    return platform == (cl_platform_id)&platform_cookie && selector == UINT32_C(0xcdef9801)
        && info_storage(size, value, written, (size_t)UINT64_C(0xc0ffee6543219870),
                        UINT64_C(0x87abcdef76543210)) ? -INT32_C(0x61234567) : CL_INVALID_VALUE;
}

cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id device, cl_device_info selector,
                                        size_t size, void *value, size_t *written)
{
    if (!probe.active)
        return __real_clGetDeviceInfo(device, selector, size, value, written);
    return device == (cl_device_id)&device_cookie && selector == UINT32_C(0x8765abcd)
        && info_storage(size, value, written, (size_t)UINT64_C(0xfedcba8765432019),
                        UINT64_C(0xbadcab1e01234567)) ? -INT32_C(0x71654321) : CL_INVALID_VALUE;
}

_Static_assert(COMPATIBLE(&__wrap_clGetPlatformInfo, platform_info_query), "platform info wrapper ABI");
_Static_assert(COMPATIBLE(&__wrap_clGetDeviceInfo, device_info_query), "device info wrapper ABI");

int opencl_work_item_sizes_match(cl_device_id device, size_t bytes, const size_t *ada)
{
    size_t *native = malloc(bytes);
    if (native == NULL)
        return 0;
    size_t written = 0;
    int ok = bytes % sizeof(size_t) == 0
        && __real_clGetDeviceInfo(device, CL_DEVICE_MAX_WORK_ITEM_SIZES,
                                 bytes, native, &written) == CL_SUCCESS
        && written == bytes;
    for (size_t i = 0; ok && i < bytes / sizeof(size_t); ++i)
        ok = ada[i] == native[i];
    free(native);
    return ok;
}