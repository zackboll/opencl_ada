/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native C witness for OPENCL-018 image copy, fill and
 * buffer/image transfers. It never uses the Ada binding. Specified
 * computations are asserted against a host model; unspecified conversions and
 * runtime error checks are printed with the specified value, not asserted.
 * A device without images reports NOT_SUPPORTED, not success. */
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "native image operation oracle line %d: %s\n", __LINE__, #condition); \
    exit(EXIT_FAILURE); \
} } while (0)

enum { W = 7, H = 5, E = 4, BYTES = W * H * E, OFFSET = 5, BUFFER = BYTES + 16 };

static cl_context context;
static cl_command_queue queue;
static const size_t whole_origin[3] = {0, 0, 0}, whole_region[3] = {W, H, 1};

static cl_mem image(cl_channel_type type)
{
    const cl_image_format format = {CL_RGBA, type};
    cl_image_desc desc;
    cl_int code;
    memset(&desc, 0, sizeof desc);
    desc.image_type = CL_MEM_OBJECT_IMAGE2D; desc.image_width = W; desc.image_height = H;
    cl_mem result = clCreateImage(context, CL_MEM_READ_WRITE, &format, &desc, NULL, &code);
    CHECK(result && code == CL_SUCCESS);
    return result;
}

static void store(cl_mem target, const unsigned char *bytes)
{
    CHECK(clEnqueueWriteImage(queue, target, CL_TRUE, whole_origin, whole_region, 0, 0, bytes, 0, NULL, NULL) ==
          CL_SUCCESS);
}

static void load(cl_mem source, unsigned char *bytes)
{
    CHECK(clEnqueueReadImage(queue, source, CL_TRUE, whole_origin, whole_region, 0, 0, bytes, 0, NULL, NULL) ==
          CL_SUCCESS);
}

/* The first pixel after filling the whole image with one color. */
static void fill_first(cl_mem target, const void *color, unsigned char first[E])
{
    unsigned char out[BYTES];
    CHECK(clEnqueueFillImage(queue, target, color, whole_origin, whole_region, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clFinish(queue) == CL_SUCCESS);
    load(target, out);
    memcpy(first, out, E);
}

int main(void)
{
    cl_platform_id platform;
    cl_device_id device;
    cl_int code;
    cl_bool support = 7;
    CHECK(clGetPlatformIDs(1, &platform, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceIDs(platform, CL_DEVICE_TYPE_ALL, 1, &device, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceInfo(device, CL_DEVICE_IMAGE_SUPPORT, sizeof support, &support, NULL) == CL_SUCCESS);
    CHECK(support == CL_TRUE || support == CL_FALSE);
    if (support != CL_TRUE) {
        puts("NOT_SUPPORTED: native C image operations not executed (CL_DEVICE_IMAGE_SUPPORT is CL_FALSE)");
        return 0;
    }
    context = clCreateContext(NULL, 1, &device, NULL, NULL, &code);
    CHECK(context && code == CL_SUCCESS);
    queue = clCreateCommandQueue(context, device, 0, &code);
    CHECK(queue && code == CL_SUCCESS);

    /* RGBA UNSIGNED_INT8, UNORM_INT8 are in the required minimum list. */
    cl_mem first = image(CL_UNSIGNED_INT8), second = image(CL_UNSIGNED_INT8), unorm = image(CL_UNORM_INT8);
    cl_mem source = clCreateBuffer(context, CL_MEM_READ_WRITE, BUFFER, NULL, &code);
    CHECK(source && code == CL_SUCCESS);
    cl_mem destination = clCreateBuffer(context, CL_MEM_READ_WRITE, BUFFER, NULL, &code);
    CHECK(destination && code == CL_SUCCESS);

    unsigned char a[BYTES], b[BYTES], data[BUFFER], final[BUFFER], out[BYTES], read[BUFFER];
    for (int i = 0; i < BYTES; ++i) { a[i] = (unsigned char)(i * 13 + 3); b[i] = (unsigned char)(i * 7 + 90); }
    for (int i = 0; i < BUFFER; ++i) { data[i] = (unsigned char)(i * 29 + 1); final[i] = 0xA7; }
    store(first, a);
    store(second, b);
    CHECK(clEnqueueWriteBuffer(queue, source, CL_TRUE, 0, BUFFER, data, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueWriteBuffer(queue, destination, CL_TRUE, 0, BUFFER, final, 0, NULL, NULL) == CL_SUCCESS);

    /* Buffer -> first (4x3 at (2,1)), fill (3x2 at (1,2)), first -> second
     * (5x3 from (1,1) to (2,2)), second -> buffer (4x3 from (1,1)). */
    const size_t at[3] = {2, 1, 0}, loaded[3] = {4, 3, 1}, fill_at[3] = {1, 2, 0}, filled[3] = {3, 2, 1};
    const size_t from[3] = {1, 1, 0}, to[3] = {2, 2, 0}, copied[3] = {5, 3, 1}, saved[3] = {4, 3, 1};
    const cl_uint color[4] = {17, 34, 51, 68};
    CHECK(clEnqueueCopyBufferToImage(queue, source, first, OFFSET, at, loaded, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueFillImage(queue, first, color, fill_at, filled, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueCopyImage(queue, first, second, from, to, copied, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueCopyImageToBuffer(queue, second, destination, from, saved, OFFSET, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clFinish(queue) == CL_SUCCESS);

    for (int y = 0; y < 3; ++y) memcpy(a + ((1 + y) * W + 2) * E, data + OFFSET + y * 4 * E, 4 * E);
    for (int y = 0; y < 2; ++y)
        for (int x = 0; x < 3; ++x)
            for (int c = 0; c < E; ++c) a[((2 + y) * W + 1 + x) * E + c] = (unsigned char)color[c];
    for (int y = 0; y < 3; ++y) memcpy(b + ((2 + y) * W + 2) * E, a + ((1 + y) * W + 1) * E, 5 * E);
    for (int y = 0; y < 3; ++y) memcpy(final + OFFSET + y * 4 * E, b + ((1 + y) * W + 1) * E, 4 * E);
    load(first, out);
    CHECK(!memcmp(out, a, BYTES));
    load(second, out);
    CHECK(!memcmp(out, b, BYTES));
    CHECK(clEnqueueReadBuffer(queue, destination, CL_TRUE, 0, BUFFER, read, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(!memcmp(read, final, BUFFER));
    puts("PASS: native C buffer->image, fill, image copy and image->buffer match the host model");

    const cl_float exact[4] = {1.0f, 0.0f, 0.2f, 0.6f};
    unsigned char pixel[E];
    fill_first(unorm, exact, pixel);
    CHECK(pixel[0] == 255 && pixel[1] == 0 && pixel[2] == 51 && pixel[3] == 153);
    puts("PASS: native C UNORM_INT8 fill takes a float4 color");

    /* Observations. None of these is relied on by the managed API. */
    const cl_uint large[4] = {256, 300, 511, 0xFFFFFFFFu};
    fill_first(first, large, pixel);
    printf("OBSERVED: UNSIGNED_INT8 fill {256,300,511,UINT_MAX} stored {%u,%u,%u,%u} (fill narrowing unspecified)\n",
           pixel[0], pixel[1], pixel[2], pixel[3]);
    const cl_float outside[4] = {2.0f, -1.0f, 0.5f, 1.5f};
    fill_first(unorm, outside, pixel);
    printf("OBSERVED: UNORM_INT8 fill {2,-1,0.5,1.5} stored {%u,%u,%u,%u}\n", pixel[0], pixel[1], pixel[2], pixel[3]);
    const size_t overlap_to[3] = {1, 0, 0}, small[3] = {3, 2, 1}, past[3] = {W - 1, 0, 0};
    printf("OBSERVED: overlapping same-image copy status %d (specified %d)\n",
           (int)clEnqueueCopyImage(queue, first, first, whole_origin, overlap_to, small, 0, NULL, NULL),
           CL_MEM_COPY_OVERLAP);
    printf("OBSERVED: different-format copy status %d (specified %d)\n",
           (int)clEnqueueCopyImage(queue, first, unorm, whole_origin, whole_origin, small, 0, NULL, NULL),
           CL_IMAGE_FORMAT_MISMATCH);
    printf("OBSERVED: copy from a region past the row end status %d (specified %d)\n",
           (int)clEnqueueCopyImage(queue, first, second, past, whole_origin, small, 0, NULL, NULL),
           CL_INVALID_VALUE);
    CHECK(clFinish(queue) == CL_SUCCESS);

    CHECK(clReleaseMemObject(source) == CL_SUCCESS && clReleaseMemObject(destination) == CL_SUCCESS);
    CHECK(clReleaseMemObject(first) == CL_SUCCESS && clReleaseMemObject(second) == CL_SUCCESS);
    CHECK(clReleaseMemObject(unorm) == CL_SUCCESS);
    CHECK(clReleaseCommandQueue(queue) == CL_SUCCESS && clReleaseContext(context) == CL_SUCCESS);
    return 0;
}
