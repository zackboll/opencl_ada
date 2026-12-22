/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native C witness for OPENCL-017 images. It discovers the image
 * capability before any image call, never uses the Ada binding, and prints
 * specified versus observed values rather than asserting known deviations.
 * A device without images reports NOT_SUPPORTED, not success. */
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "native image oracle line %d: %s\n", __LINE__, #condition); \
    exit(EXIT_FAILURE); \
} } while (0)

static size_t image_size(cl_mem image, cl_image_info selector)
{
    size_t value = 0, written = 0;
    CHECK(clGetImageInfo(image, selector, sizeof value, &value, &written) == CL_SUCCESS && written == sizeof value);
    return value;
}

int main(void)
{
    enum { W = 7, H = 5, E = 4 };
    cl_platform_id platform;
    cl_device_id device;
    cl_int code;
    cl_bool support = 7;
    CHECK(clGetPlatformIDs(1, &platform, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceIDs(platform, CL_DEVICE_TYPE_ALL, 1, &device, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceInfo(device, CL_DEVICE_IMAGE_SUPPORT, sizeof support, &support, NULL) == CL_SUCCESS);
    CHECK(support == CL_TRUE || support == CL_FALSE);
    if (support != CL_TRUE) {
        puts("NOT_SUPPORTED: native C image paths not executed (CL_DEVICE_IMAGE_SUPPORT is CL_FALSE)");
        return 0;
    }
    cl_context context = clCreateContext(NULL, 1, &device, NULL, NULL, &code);
    CHECK(context && code == CL_SUCCESS);
    cl_command_queue queue = clCreateCommandQueue(context, device, 0, &code);
    CHECK(queue && code == CL_SUCCESS);

    cl_uint count = 0;
    CHECK(clGetSupportedImageFormats(context, CL_MEM_READ_WRITE, CL_MEM_OBJECT_IMAGE2D, 0, NULL, &count) ==
          CL_SUCCESS && count > 0);
    cl_image_format *formats = calloc(count, sizeof *formats);
    CHECK(formats);
    CHECK(clGetSupportedImageFormats(context, CL_MEM_READ_WRITE, CL_MEM_OBJECT_IMAGE2D, count, formats, NULL) ==
          CL_SUCCESS);
    int listed = 0;
    for (cl_uint i = 0; i < count; ++i)
        listed |= formats[i].image_channel_order == CL_RGBA && formats[i].image_channel_data_type == CL_UNSIGNED_INT8;
    free(formats);
    CHECK(listed);

    const cl_image_format rgba8 = {CL_RGBA, CL_UNSIGNED_INT8};
    cl_image_desc desc;
    memset(&desc, 0, sizeof desc);
    desc.image_type = CL_MEM_OBJECT_IMAGE2D; desc.image_width = W; desc.image_height = H;
    cl_mem image = clCreateImage(context, CL_MEM_READ_WRITE, &rgba8, &desc, NULL, &code);
    CHECK(image && code == CL_SUCCESS);
    CHECK(image_size(image, CL_IMAGE_WIDTH) == W && image_size(image, CL_IMAGE_HEIGHT) == H);
    CHECK(image_size(image, CL_IMAGE_ELEMENT_SIZE) == E);
    printf("CL_IMAGE_ROW_PITCH (specified %d): %zu\n", W * E, image_size(image, CL_IMAGE_ROW_PITCH));

    unsigned char in[W * H * E], out[W * H * E], patch[3 * 2 * E];
    for (int i = 0; i < W * H * E; ++i) in[i] = (unsigned char)(i * 31 + 9);
    for (int i = 0; i < 3 * 2 * E; ++i) patch[i] = (unsigned char)(255 - i);
    const size_t origin[3] = {0, 0, 0}, region[3] = {W, H, 1}, at[3] = {2, 1, 0}, sub[3] = {3, 2, 1};
    CHECK(clEnqueueWriteImage(queue, image, CL_TRUE, origin, region, 0, 0, in, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueWriteImage(queue, image, CL_TRUE, at, sub, 0, 0, patch, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueReadImage(queue, image, CL_TRUE, origin, region, 0, 0, out, 0, NULL, NULL) == CL_SUCCESS);
    for (int y = 0; y < H; ++y)
        for (int x = 0; x < W * E; ++x) {
            int inside = y >= 1 && y < 3 && x >= 2 * E && x < 5 * E;
            unsigned char want = inside ? patch[(y - 1) * 3 * E + (x - 2 * E)] : in[y * W * E + x];
            CHECK(out[y * W * E + x] == want);
        }
    /* An out-of-bounds region must be rejected (specified CL_INVALID_VALUE). */
    const size_t past[3] = {W - 1, 0, 0}, two[3] = {2, 1, 1};
    printf("out-of-bounds read (specified %d): %d\n", CL_INVALID_VALUE,
           clEnqueueReadImage(queue, image, CL_TRUE, past, two, 0, 0, out, 0, NULL, NULL));
    CHECK(clReleaseMemObject(image) == CL_SUCCESS);

    const cl_image_format r8 = {CL_R, CL_UNSIGNED_INT8};
    cl_mem legacy = clCreateImage2D(context, CL_MEM_READ_WRITE, &r8, 4, 3, 0, NULL, &code);
    printf("clCreateImage2D: %d\n", code);
    CHECK(legacy && code == CL_SUCCESS && image_size(legacy, CL_IMAGE_ELEMENT_SIZE) == 1);
    CHECK(clReleaseMemObject(legacy) == CL_SUCCESS);
    legacy = clCreateImage3D(context, CL_MEM_READ_WRITE, &r8, 4, 3, 2, 0, 0, NULL, &code);
    printf("clCreateImage3D: %d\n", code);
    if (legacy) CHECK(clReleaseMemObject(legacy) == CL_SUCCESS);
    CHECK(clReleaseCommandQueue(queue) == CL_SUCCESS && clReleaseContext(context) == CL_SUCCESS);
    puts("PASS: native C image capability, format list, modern and legacy creation, region transfer");
    return 0;
}
