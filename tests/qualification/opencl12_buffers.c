/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native C witness for OPENCL-015 buffer commands. It records
 * specified versus observed behavior without using the Ada binding. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "native buffer oracle line %d: %s\n", __LINE__, #condition); \
    exit(EXIT_FAILURE); \
} } while (0)

int main(void)
{
    cl_platform_id platform;
    cl_device_id device;
    cl_int code;
    cl_uint bits = 0;
    unsigned char bytes[512], expected[512];
    CHECK(clGetPlatformIDs(1, &platform, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceIDs(platform, CL_DEVICE_TYPE_ALL, 1, &device, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceInfo(device, CL_DEVICE_MEM_BASE_ADDR_ALIGN, sizeof bits, &bits, NULL) == CL_SUCCESS);
    size_t align = bits / 8;
    CHECK(align >= 1 && 4 * align <= sizeof bytes);
    cl_context context = clCreateContext(NULL, 1, &device, NULL, NULL, &code);
    CHECK(context && code == CL_SUCCESS);
    cl_command_queue queue = clCreateCommandQueue(context, device, 0, &code);
    CHECK(queue && code == CL_SUCCESS);
    cl_mem parent = clCreateBuffer(context, CL_MEM_READ_WRITE, 4 * align, NULL, &code);
    CHECK(parent && code == CL_SUCCESS);

    /* Fill and copy computations, independent of the Ada model. */
    const unsigned char pattern[4] = {0x12, 0x34, 0x56, 0x78}, zero = 0;
    CHECK(clEnqueueFillBuffer(queue, parent, &zero, 1, 0, 4 * align, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueFillBuffer(queue, parent, pattern, 4, 8, 16, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clEnqueueCopyBuffer(queue, parent, parent, 8, 40, 12, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clFinish(queue) == CL_SUCCESS);
    CHECK(clEnqueueReadBuffer(queue, parent, CL_TRUE, 0, 64, bytes, 0, NULL, NULL) == CL_SUCCESS);
    memset(expected, 0, sizeof expected);
    for (int i = 0; i < 16; ++i) expected[8 + i] = pattern[i % 4];
    memcpy(expected + 40, expected + 8, 12);
    CHECK(!memcmp(bytes, expected, 64));
    code = clEnqueueCopyBuffer(queue, parent, parent, 0, 4, 8, 0, NULL, NULL);
    printf("native same-buffer overlapping copy: %d (specified %d)\n", code, CL_MEM_COPY_OVERLAP);
    if (code == CL_SUCCESS) CHECK(clFinish(queue) == CL_SUCCESS);

    cl_buffer_region region = {1, 8};
    cl_mem misaligned = clCreateSubBuffer(parent, CL_MEM_READ_WRITE, CL_BUFFER_CREATE_TYPE_REGION, &region, &code);
    printf("native misaligned sub-buffer origin 1 (alignment %zu bytes): %d, handle %s (specified %d, null)\n",
           align, code, misaligned ? "non-null" : "null", CL_MISALIGNED_SUB_BUFFER_OFFSET);
    if (misaligned) CHECK(clReleaseMemObject(misaligned) == CL_SUCCESS);

    cl_buffer_region a = {0, 2 * align}, b = {align, align};
    cl_mem first = clCreateSubBuffer(parent, CL_MEM_READ_WRITE, CL_BUFFER_CREATE_TYPE_REGION, &a, &code);
    CHECK(first && code == CL_SUCCESS);
    cl_mem second = clCreateSubBuffer(parent, CL_MEM_READ_WRITE, CL_BUFFER_CREATE_TYPE_REGION, &b, &code);
    CHECK(second && code == CL_SUCCESS);
    code = clEnqueueCopyBuffer(queue, first, second, align, 0, align, 0, NULL, NULL);
    printf("native aliased sub-buffer overlapping copy: %d (specified %d)\n", code, CL_MEM_COPY_OVERLAP);
    if (code == CL_SUCCESS) CHECK(clFinish(queue) == CL_SUCCESS);
    CHECK(clReleaseMemObject(second) == CL_SUCCESS);
    CHECK(clReleaseMemObject(first) == CL_SUCCESS);
    CHECK(clReleaseMemObject(parent) == CL_SUCCESS);
    CHECK(clReleaseCommandQueue(queue) == CL_SUCCESS);
    CHECK(clReleaseContext(context) == CL_SUCCESS);
    puts("PASS: native fill/copy computation, sub-buffer and overlap observations recorded");
    return EXIT_SUCCESS;
}
