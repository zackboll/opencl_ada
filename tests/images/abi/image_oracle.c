/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header oracle for the OPENCL-017 image commands. The Ada
 * driver reports its own layouts and calls each generated import; every
 * layout and forwarded value is checked against cl.h here, never against Ada.
 * OPENCL-018 adds the four copy/fill commands and both fill-color layouts.
 * Both deprecated constructors are declared regardless of deprecation macros. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#include <CL/cl.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateImage) __wrap_clCreateImage;
extern __typeof__(clCreateImage2D) __wrap_clCreateImage2D;
extern __typeof__(clCreateImage3D) __wrap_clCreateImage3D;
extern __typeof__(clGetSupportedImageFormats) __wrap_clGetSupportedImageFormats;
extern __typeof__(clGetImageInfo) __wrap_clGetImageInfo;
extern __typeof__(clEnqueueReadImage) __wrap_clEnqueueReadImage;
extern __typeof__(clEnqueueWriteImage) __wrap_clEnqueueWriteImage;
extern __typeof__(clEnqueueCopyImage) __wrap_clEnqueueCopyImage;
extern __typeof__(clEnqueueCopyImageToBuffer) __wrap_clEnqueueCopyImageToBuffer;
extern __typeof__(clEnqueueCopyBufferToImage) __wrap_clEnqueueCopyBufferToImage;
extern __typeof__(clEnqueueFillImage) __wrap_clEnqueueFillImage;

/* The wrapped prototypes must be exactly the pinned declarations. */
#define SAME(fn, type) _Static_assert(__builtin_types_compatible_p(__typeof__(&__wrap_##fn), type), #fn " signature")
SAME(clCreateImage, cl_mem (CL_API_CALL *)(cl_context, cl_mem_flags, const cl_image_format *, const cl_image_desc *,
                                           void *, cl_int *));
SAME(clCreateImage2D, cl_mem (CL_API_CALL *)(cl_context, cl_mem_flags, const cl_image_format *, size_t, size_t, size_t,
                                             void *, cl_int *));
SAME(clCreateImage3D, cl_mem (CL_API_CALL *)(cl_context, cl_mem_flags, const cl_image_format *, size_t, size_t, size_t,
                                             size_t, size_t, void *, cl_int *));
SAME(clGetSupportedImageFormats, cl_int (CL_API_CALL *)(cl_context, cl_mem_flags, cl_mem_object_type, cl_uint,
                                                        cl_image_format *, cl_uint *));
SAME(clGetImageInfo, cl_int (CL_API_CALL *)(cl_mem, cl_image_info, size_t, void *, size_t *));
SAME(clEnqueueReadImage, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, cl_bool, const size_t *, const size_t *,
                                                size_t, size_t, void *, cl_uint, const cl_event *, cl_event *));
SAME(clEnqueueWriteImage, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, cl_bool, const size_t *, const size_t *,
                                                 size_t, size_t, const void *, cl_uint, const cl_event *, cl_event *));
SAME(clEnqueueCopyImage, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, cl_mem, const size_t *, const size_t *,
                                                const size_t *, cl_uint, const cl_event *, cl_event *));
SAME(clEnqueueCopyImageToBuffer, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, cl_mem, const size_t *,
                                                        const size_t *, size_t, cl_uint, const cl_event *,
                                                        cl_event *));
SAME(clEnqueueCopyBufferToImage, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, cl_mem, size_t, const size_t *,
                                                        const size_t *, cl_uint, const cl_event *, cl_event *));
SAME(clEnqueueFillImage, cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, const void *, const size_t *,
                                                const size_t *, cl_uint, const cl_event *, cl_event *));
/* Independent header facts the Ada record layout relies on. */
_Static_assert(sizeof(cl_channel_order) == 4 && sizeof(cl_channel_type) == 4, "32-bit channel fields");
_Static_assert(sizeof(cl_image_format) == 8, "no padding in cl_image_format");
_Static_assert(sizeof(((cl_image_desc *)0)->buffer) == sizeof(cl_mem), "descriptor memory member");

static struct _cl_context { int token; } context;
static struct _cl_command_queue { int token; } queue;
static struct _cl_mem { int token; } image, parent, legacy2d, legacy3d, target_image, buffer;
static struct _cl_event { int token; } first, second, produced;
static unsigned step;
static const void *host_in;
static void *host_out;
static const cl_event *waits;
static cl_event *output;
static cl_int *status;
static cl_uint *count_out;
static cl_image_format *formats_out;
static const size_t *origin_in, *region_in, *destination_in;
static const void *float_color_in, *unsigned_color_in;
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))
#define HIGH (UINT64_C(1) << 62)

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "image ABI: %s\n", message); exit(1); }
}

void image_format_layout(unsigned bits, unsigned align, unsigned order_offset, unsigned type_offset,
                         unsigned order_bits, unsigned type_bits, unsigned stride_bits, unsigned array_align)
{
    check(bits == sizeof(cl_image_format) * CHAR_BIT && align == _Alignof(cl_image_format),
          "image format layout");
    check(order_offset == offsetof(cl_image_format, image_channel_order) &&
          type_offset == offsetof(cl_image_format, image_channel_data_type), "image format field offsets");
    check(order_bits == sizeof(cl_channel_order) * CHAR_BIT && type_bits == sizeof(cl_channel_type) * CHAR_BIT,
          "image format field widths");
    check(stride_bits == sizeof(cl_image_format[2]) / 2 * CHAR_BIT && array_align == _Alignof(cl_image_format),
          "image format array storage");
}

/* Offsets in declaration order: type, width, height, depth, array size, row
 * pitch, slice pitch, mip levels, samples, memory object. */
void image_desc_layout(unsigned bits, unsigned align, const unsigned *offsets, const unsigned *widths)
{
    static const size_t expected[10] = {
        offsetof(cl_image_desc, image_type), offsetof(cl_image_desc, image_width),
        offsetof(cl_image_desc, image_height), offsetof(cl_image_desc, image_depth),
        offsetof(cl_image_desc, image_array_size), offsetof(cl_image_desc, image_row_pitch),
        offsetof(cl_image_desc, image_slice_pitch), offsetof(cl_image_desc, num_mip_levels),
        offsetof(cl_image_desc, num_samples), offsetof(cl_image_desc, buffer)};
    static const size_t width[10] = {
        sizeof(cl_mem_object_type), sizeof(size_t), sizeof(size_t), sizeof(size_t), sizeof(size_t),
        sizeof(size_t), sizeof(size_t), sizeof(cl_uint), sizeof(cl_uint), sizeof(cl_mem)};
    check(bits == sizeof(cl_image_desc) * CHAR_BIT && align == _Alignof(cl_image_desc), "image descriptor layout");
    for (unsigned i = 0; i < 10; ++i) {
        check(offsets[i] == expected[i], "image descriptor field offsets");
        check(widths[i] == width[i] * CHAR_BIT, "image descriptor field widths");
    }
#if defined(CL_VERSION_2_0) && __CL_HAS_ANON_UNION__
    check(offsetof(cl_image_desc, mem_object) == offsetof(cl_image_desc, buffer), "descriptor union alias");
#endif
}

void image_scalars(unsigned order_bits, unsigned order_align, unsigned type_bits, unsigned type_align,
                   unsigned info_bits, unsigned info_align)
{
    check(order_bits == sizeof(cl_channel_order) * CHAR_BIT && order_align == _Alignof(cl_channel_order) &&
          type_bits == sizeof(cl_channel_type) * CHAR_BIT && type_align == _Alignof(cl_channel_type) &&
          info_bits == sizeof(cl_image_info) * CHAR_BIT && info_align == _Alignof(cl_image_info),
          "image scalar layout");
}

void image_constants(const cl_channel_order *orders, const cl_channel_type *types, const cl_mem_object_type *kinds,
                     const cl_image_info *infos, const cl_device_info *devices, const cl_int *errors,
                     cl_command_type read, cl_command_type write)
{
    static const cl_channel_order o[13] = {CL_R, CL_A, CL_RG, CL_RA, CL_RGB, CL_RGBA, CL_BGRA, CL_ARGB,
                                           CL_INTENSITY, CL_LUMINANCE, CL_Rx, CL_RGx, CL_RGBx};
    static const cl_channel_type t[15] = {CL_SNORM_INT8, CL_SNORM_INT16, CL_UNORM_INT8, CL_UNORM_INT16,
        CL_UNORM_SHORT_565, CL_UNORM_SHORT_555, CL_UNORM_INT_101010, CL_SIGNED_INT8, CL_SIGNED_INT16,
        CL_SIGNED_INT32, CL_UNSIGNED_INT8, CL_UNSIGNED_INT16, CL_UNSIGNED_INT32, CL_HALF_FLOAT, CL_FLOAT};
    static const cl_mem_object_type k[6] = {CL_MEM_OBJECT_IMAGE2D, CL_MEM_OBJECT_IMAGE3D,
        CL_MEM_OBJECT_IMAGE2D_ARRAY, CL_MEM_OBJECT_IMAGE1D, CL_MEM_OBJECT_IMAGE1D_ARRAY,
        CL_MEM_OBJECT_IMAGE1D_BUFFER};
    static const cl_image_info i[11] = {CL_IMAGE_FORMAT, CL_IMAGE_ELEMENT_SIZE, CL_IMAGE_ROW_PITCH,
        CL_IMAGE_SLICE_PITCH, CL_IMAGE_WIDTH, CL_IMAGE_HEIGHT, CL_IMAGE_DEPTH, CL_IMAGE_ARRAY_SIZE,
        CL_IMAGE_BUFFER, CL_IMAGE_NUM_MIP_LEVELS, CL_IMAGE_NUM_SAMPLES};
    static const cl_device_info d[10] = {CL_DEVICE_IMAGE_SUPPORT, CL_DEVICE_IMAGE2D_MAX_WIDTH,
        CL_DEVICE_IMAGE2D_MAX_HEIGHT, CL_DEVICE_IMAGE3D_MAX_WIDTH, CL_DEVICE_IMAGE3D_MAX_HEIGHT,
        CL_DEVICE_IMAGE3D_MAX_DEPTH, CL_DEVICE_IMAGE_MAX_BUFFER_SIZE, CL_DEVICE_IMAGE_MAX_ARRAY_SIZE,
        CL_DEVICE_MAX_READ_IMAGE_ARGS, CL_DEVICE_MAX_WRITE_IMAGE_ARGS};
    static const cl_int e[4] = {CL_IMAGE_FORMAT_NOT_SUPPORTED, CL_INVALID_IMAGE_FORMAT_DESCRIPTOR,
                                CL_INVALID_IMAGE_SIZE, CL_INVALID_IMAGE_DESCRIPTOR};
    for (unsigned n = 0; n < 13; ++n) check(orders[n] == o[n], "channel order values");
    for (unsigned n = 0; n < 15; ++n) check(types[n] == t[n], "channel data type values");
    for (unsigned n = 0; n < 6; ++n) check(kinds[n] == k[n], "image object type values");
    for (unsigned n = 0; n < 11; ++n) check(infos[n] == i[n], "image information selectors");
    for (unsigned n = 0; n < 10; ++n) check(devices[n] == d[n], "device image selectors");
    for (unsigned n = 0; n < 4; ++n) check(errors[n] == e[n], "image error values");
    check(read == CL_COMMAND_READ_IMAGE && write == CL_COMMAND_WRITE_IMAGE, "image command types");
}

cl_context image_context(void) { return &context; }
cl_command_queue image_queue(void) { return &queue; }
cl_mem image_object(unsigned which)
{ return which == 0 ? &image : which == 1 ? &parent : which == 2 ? &legacy2d : &legacy3d; }
cl_event image_event(unsigned which) { return which == 0 ? &first : which == 1 ? &second : &produced; }
void image_addresses(const void *in, void *out, const cl_event *list, cl_event *event, cl_int *errcode,
                     cl_uint *count, cl_image_format *formats, const size_t *origin, const size_t *region)
{
    host_in = in; host_out = out; waits = list; output = event; status = errcode; count_out = count;
    formats_out = formats; origin_in = origin; region_in = region;
}
void image_done(void) { check(step == 15, "incomplete call script"); }

/* OPENCL-018: fill colors are cl_float4 and cl_uint4 by layout. */
void image_color_layout(unsigned unsigned_bits, unsigned unsigned_align, const unsigned *unsigned_offsets,
                        unsigned float_bits, unsigned float_align, const unsigned *float_offsets)
{
    check(unsigned_bits == sizeof(cl_uint4) * CHAR_BIT && unsigned_align == _Alignof(cl_uint4),
          "unsigned fill color layout");
    check(float_bits == sizeof(cl_float4) * CHAR_BIT && float_align == _Alignof(cl_float4),
          "float fill color layout");
    for (unsigned i = 0; i < 4; ++i) {
        check(unsigned_offsets[i] == offsetof(cl_uint4, s) + i * sizeof(cl_uint), "unsigned fill color components");
        check(float_offsets[i] == offsetof(cl_float4, s) + i * sizeof(cl_float), "float fill color components");
    }
}

void image_operation_constants(cl_int mismatch, cl_int overlap, cl_int misaligned, cl_command_type copy,
                               cl_command_type to_buffer, cl_command_type from_buffer, cl_command_type fill)
{
    check(mismatch == CL_IMAGE_FORMAT_MISMATCH && overlap == CL_MEM_COPY_OVERLAP &&
          misaligned == CL_MISALIGNED_SUB_BUFFER_OFFSET, "image operation status values");
    check(copy == CL_COMMAND_COPY_IMAGE && to_buffer == CL_COMMAND_COPY_IMAGE_TO_BUFFER &&
          from_buffer == CL_COMMAND_COPY_BUFFER_TO_IMAGE && fill == CL_COMMAND_FILL_IMAGE,
          "image operation command types");
}

void image_operation_addresses(const size_t *destination, const void *float_color, const void *unsigned_color)
{ destination_in = destination; float_color_in = float_color; unsigned_color_in = unsigned_color; }

cl_mem image_operation_object(unsigned which) { return which == 0 ? &target_image : &buffer; }

static void events(cl_uint count, const cl_event *list, cl_event *event)
{
    check(count == 2 && list == waits && event == output, "event pointer forwarding");
    check(list[0] == &first && list[1] == &second && *event == NULL, "event input representation");
    *event = &produced;
}

cl_mem CL_API_CALL __wrap_clCreateImage(cl_context c, cl_mem_flags flags, const cl_image_format *format,
                                        const cl_image_desc *desc, void *host, cl_int *errcode)
{
    switch (step++) {
    case 0:
        check(c == &context && flags == (HIGH | CL_MEM_READ_ONLY), "create image context/flags");
        check(format && format->image_channel_order == CL_RGBA && format->image_channel_data_type == CL_FLOAT,
              "create image format");
        check(desc && desc->image_type == CL_MEM_OBJECT_IMAGE2D && desc->image_width == LARGE + 1 &&
              desc->image_height == LARGE + 2 && desc->image_depth == LARGE + 3 &&
              desc->image_array_size == LARGE + 4 && desc->image_row_pitch == LARGE + 5 &&
              desc->image_slice_pitch == LARGE + 6 && desc->num_mip_levels == 0xFFFFFFF7u &&
              desc->num_samples == 0xFFFFFFF8u && desc->buffer == &parent, "create image descriptor");
        check(host == host_out && errcode == status, "create image host/status pointers");
        *errcode = CL_SUCCESS;
        return &image;
    case 1:
        check(c == &context && !flags && format && desc && !host && errcode == status, "create image failure call");
        *errcode = CL_INVALID_IMAGE_DESCRIPTOR;
        return NULL;
    default:
        check(0, "unexpected create image call");
        return NULL;
    }
}

cl_mem CL_API_CALL __wrap_clCreateImage2D(cl_context c, cl_mem_flags flags, const cl_image_format *format,
                                          size_t width, size_t height, size_t row, void *host, cl_int *errcode)
{
    check(step++ == 2 && c == &context && flags == CL_MEM_WRITE_ONLY, "legacy 2D symbol/context/flags");
    check(format && format->image_channel_order == CL_R && format->image_channel_data_type == CL_UNSIGNED_INT8,
          "legacy 2D format");
    check(width == LARGE + 11 && height == LARGE + 12 && row == LARGE + 13, "legacy 2D width/height/pitch ABI");
    check(host == host_out && errcode == status, "legacy 2D host/status pointers");
    *errcode = CL_SUCCESS;
    return &legacy2d;
}

cl_mem CL_API_CALL __wrap_clCreateImage3D(cl_context c, cl_mem_flags flags, const cl_image_format *format,
                                          size_t width, size_t height, size_t depth, size_t row, size_t slice,
                                          void *host, cl_int *errcode)
{
    check(step++ == 3 && c == &context && flags == CL_MEM_READ_WRITE, "legacy 3D symbol/context/flags");
    check(format && format->image_channel_order == CL_BGRA && format->image_channel_data_type == CL_UNORM_INT8,
          "legacy 3D format");
    check(width == LARGE + 21 && height == LARGE + 22 && depth == LARGE + 23 && row == LARGE + 24 &&
          slice == LARGE + 25, "legacy 3D width/height/depth/pitch ABI");
    check(!host && !errcode, "legacy 3D nullable host/status");
    return &legacy3d;
}

cl_int CL_API_CALL __wrap_clGetSupportedImageFormats(cl_context c, cl_mem_flags flags, cl_mem_object_type kind,
                                                     cl_uint entries, cl_image_format *formats, cl_uint *count)
{
    switch (step++) {
    case 4:
        check(c == &context && flags == (HIGH | CL_MEM_WRITE_ONLY) && kind == CL_MEM_OBJECT_IMAGE1D_ARRAY,
              "format query context/flags/type");
        check(!entries && !formats && count == count_out, "format count query pointers");
        *count = 0xFFFFFFF3u;
        return CL_SUCCESS;
    case 5:
        check(c == &context && flags == CL_MEM_READ_ONLY && kind == CL_MEM_OBJECT_IMAGE2D,
              "format query context/flags/type");
        check(entries == 3 && formats == formats_out && count == count_out, "format array storage forwarding");
        for (unsigned n = 0; n < 3; ++n) {
            formats[n].image_channel_order = 0x80000001u + n;
            formats[n].image_channel_data_type = 0x90000001u + n;
        }
        *count = 3;
        return CL_SUCCESS;
    case 6:
        check(!entries && !formats && !count, "nullable format query outputs");
        return CL_INVALID_CONTEXT;
    default:
        check(0, "unexpected format query");
        return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clGetImageInfo(cl_mem item, cl_image_info selector, size_t cap, void *data, size_t *ret)
{
    check(step++ == 7 && item == &image, "image info symbol/handle");
    check(selector == CL_IMAGE_ELEMENT_SIZE && cap == LARGE + 31 && data == host_out && ret, "image info arguments");
    *(size_t *)data = LARGE + 32;
    *ret = LARGE + 33;
    return CL_SUCCESS;
}

static void geometry(const size_t *origin, const size_t *region)
{
    check(origin == origin_in && region == region_in, "origin/region pointer forwarding");
    check(origin[0] == LARGE + 41 && origin[1] == LARGE + 42 && origin[2] == LARGE + 43 &&
          region[0] == LARGE + 44 && region[1] == LARGE + 45 && region[2] == LARGE + 46, "origin/region values");
}

cl_int CL_API_CALL __wrap_clEnqueueReadImage(cl_command_queue q, cl_mem item, cl_bool blocking, const size_t *origin,
                                             const size_t *region, size_t row, size_t slice, void *ptr,
                                             cl_uint count, const cl_event *list, cl_event *event)
{
    check(step++ == 8 && q == &queue && item == &image, "read image symbol/queue/image");
    check(blocking == CL_FALSE, "read image blocking flag");
    geometry(origin, region);
    check(row == LARGE + 47 && slice == LARGE + 48, "read image pitch ABI");
    check(ptr == host_out, "read image host pointer");
    events(count, list, event);
    return CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
}

cl_int CL_API_CALL __wrap_clEnqueueWriteImage(cl_command_queue q, cl_mem item, cl_bool blocking, const size_t *origin,
                                              const size_t *region, size_t row, size_t slice, const void *ptr,
                                              cl_uint count, const cl_event *list, cl_event *event)
{
    check(step++ == 9 && q == &queue && item == &image, "write image symbol/queue/image");
    check(blocking == CL_TRUE, "write image blocking flag");
    geometry(origin, region);
    check(row == LARGE + 49 && slice == LARGE + 50, "write image pitch ABI");
    check(ptr == host_in, "write image host pointer");
    check(!count && !list && !event, "nullable write dependencies");
    return CL_INVALID_IMAGE_SIZE;
}

/* Source origin, destination origin and region carry nine distinct values. */
static void source_geometry(const size_t *origin, const size_t *region)
{ geometry(origin, region); }

static void destination_geometry(const size_t *origin)
{
    check(origin == destination_in, "destination origin pointer forwarding");
    check(origin[0] == LARGE + 51 && origin[1] == LARGE + 52 && origin[2] == LARGE + 53, "destination origin values");
}

cl_int CL_API_CALL __wrap_clEnqueueCopyImage(cl_command_queue q, cl_mem src, cl_mem dst, const size_t *src_origin,
                                             const size_t *dst_origin, const size_t *region, cl_uint count,
                                             const cl_event *list, cl_event *event)
{
    check(step++ == 10 && q == &queue, "copy image symbol/queue");
    check(src == &image && dst == &target_image, "copy image source/destination handles");
    source_geometry(src_origin, region);
    destination_geometry(dst_origin);
    events(count, list, event);
    return CL_MEM_COPY_OVERLAP;
}

cl_int CL_API_CALL __wrap_clEnqueueCopyImageToBuffer(cl_command_queue q, cl_mem src, cl_mem dst,
                                                     const size_t *src_origin, const size_t *region, size_t offset,
                                                     cl_uint count, const cl_event *list, cl_event *event)
{
    check(step++ == 11 && q == &queue, "copy image to buffer symbol/queue");
    check(src == &image && dst == &buffer, "copy image to buffer source/destination handles");
    source_geometry(src_origin, region);
    check(offset == LARGE + 61, "copy image to buffer byte offset ABI");
    events(count, list, event);
    return CL_MISALIGNED_SUB_BUFFER_OFFSET;
}

cl_int CL_API_CALL __wrap_clEnqueueCopyBufferToImage(cl_command_queue q, cl_mem src, cl_mem dst, size_t offset,
                                                     const size_t *dst_origin, const size_t *region, cl_uint count,
                                                     const cl_event *list, cl_event *event)
{
    check(step++ == 12 && q == &queue, "copy buffer to image symbol/queue");
    check(src == &buffer && dst == &target_image, "copy buffer to image source/destination handles");
    check(offset == LARGE + 62, "copy buffer to image byte offset ABI");
    check(region == region_in && region[0] == LARGE + 44 && region[1] == LARGE + 45 && region[2] == LARGE + 46,
          "origin/region pointer forwarding");
    destination_geometry(dst_origin);
    check(!count && !list && !event, "nullable copy dependencies");
    return CL_IMAGE_FORMAT_MISMATCH;
}

cl_int CL_API_CALL __wrap_clEnqueueFillImage(cl_command_queue q, cl_mem item, const void *color,
                                             const size_t *origin, const size_t *region, cl_uint count,
                                             const cl_event *list, cl_event *event)
{
    const unsigned which = step++;
    check((which == 13 || which == 14) && q == &queue && item == &target_image, "fill image symbol/queue/image");
    source_geometry(origin, region);
    if (which == 13) {
        cl_float4 value;
        check(color == float_color_in, "float fill color pointer");
        memcpy(&value, color, sizeof value);
        check(value.s[0] == 0.125f && value.s[1] == -2.5f && value.s[2] == 1048576.0f && value.s[3] == 0.75f,
              "float fill color values");
        events(count, list, event);
        return CL_SUCCESS;
    }
    cl_uint4 value;
    check(color == unsigned_color_in, "unsigned fill color pointer");
    memcpy(&value, color, sizeof value);
    check(value.s[0] == 0x80000001u && value.s[1] == 0x90000002u && value.s[2] == 0xA0000003u &&
          value.s[3] == 0xFFFFFFFEu, "unsigned fill color values");
    check(!count && !list && !event, "nullable fill dependencies");
    return CL_IMAGE_FORMAT_NOT_SUPPORTED;
}
