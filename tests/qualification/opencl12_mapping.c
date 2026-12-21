/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native C witness for OPENCL-016 buffer mapping. It records
 * specified versus observed behavior without using the Ada binding. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "native mapping oracle line %d: %s\n", __LINE__, #condition); \
    exit(EXIT_FAILURE); \
} } while (0)

static cl_uint map_count(cl_mem memory)
{
    cl_uint count = 0xFFFFFFFFu;
    size_t written = 0;
    CHECK(clGetMemObjectInfo(memory, CL_MEM_MAP_COUNT, sizeof count, &count, &written) == CL_SUCCESS);
    CHECK(written == sizeof count);
    return count;
}

int main(void)
{
    enum { N = 64 };
    cl_platform_id platform;
    cl_device_id device;
    cl_int code;
    cl_event done = NULL;
    unsigned char initial[N], bytes[N], expected[N];
    CHECK(clGetPlatformIDs(1, &platform, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceIDs(platform, CL_DEVICE_TYPE_ALL, 1, &device, NULL) == CL_SUCCESS);
    cl_context context = clCreateContext(NULL, 1, &device, NULL, NULL, &code);
    CHECK(context && code == CL_SUCCESS);
    cl_command_queue queue = clCreateCommandQueue(context, device, 0, &code);
    CHECK(queue && code == CL_SUCCESS);
    for (int i = 0; i < N; ++i) initial[i] = (unsigned char)(11 * i + 7);
    cl_mem buffer = clCreateBuffer(context, CL_MEM_READ_WRITE, N, NULL, &code);
    CHECK(buffer && code == CL_SUCCESS);
    CHECK(clEnqueueWriteBuffer(queue, buffer, CL_TRUE, 0, N, initial, 0, NULL, NULL) == CL_SUCCESS);

    /* Blocking read map: exact bytes, then unmap and completion. */
    unsigned char *view = clEnqueueMapBuffer(queue, buffer, CL_TRUE, CL_MAP_READ, 5, 20, 0, NULL, NULL, &code);
    CHECK(view && code == CL_SUCCESS && !memcmp(view, initial + 5, 20));
    cl_uint mapped = map_count(buffer);
    CHECK(clEnqueueUnmapMemObject(queue, buffer, view, 0, NULL, &done) == CL_SUCCESS && done);
    CHECK(clFinish(queue) == CL_SUCCESS);
    cl_int status = CL_QUEUED;
    CHECK(clGetEventInfo(done, CL_EVENT_COMMAND_EXECUTION_STATUS, sizeof status, &status, NULL) == CL_SUCCESS);
    CHECK(status == CL_COMPLETE && clReleaseEvent(done) == CL_SUCCESS);
    cl_uint unmapped = map_count(buffer);

    /* Write and write-invalidate maps, then an independent readback. */
    memcpy(expected, initial, N);
    view = clEnqueueMapBuffer(queue, buffer, CL_TRUE, CL_MAP_WRITE, 30, 10, 0, NULL, NULL, &code);
    CHECK(view && code == CL_SUCCESS);
    for (int i = 0; i < 10; ++i) view[i] = expected[30 + i] = (unsigned char)(0xC0 + i);
    CHECK(clEnqueueUnmapMemObject(queue, buffer, view, 0, NULL, NULL) == CL_SUCCESS);
    view = clEnqueueMapBuffer(queue, buffer, CL_TRUE, CL_MAP_WRITE_INVALIDATE_REGION, 48, 8, 0, NULL, NULL, &code);
    CHECK(view && code == CL_SUCCESS);
    for (int i = 0; i < 8; ++i) view[i] = expected[48 + i] = (unsigned char)(0x90 + i);
    CHECK(clEnqueueUnmapMemObject(queue, buffer, view, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(clFinish(queue) == CL_SUCCESS);
    CHECK(clEnqueueReadBuffer(queue, buffer, CL_TRUE, 0, N, bytes, 0, NULL, NULL) == CL_SUCCESS);
    CHECK(!memcmp(bytes, expected, N));

    /* Specified local-rejection cases, observed natively. */
    void *bad = clEnqueueMapBuffer(queue, buffer, CL_TRUE, CL_MAP_READ | CL_MAP_WRITE_INVALIDATE_REGION, 0, 4,
                                   0, NULL, NULL, &code);
    printf("native READ|WRITE_INVALIDATE map: %d, pointer %s (specified %d, null)\n", code,
           bad ? "non-null" : "null", CL_INVALID_VALUE);
    if (bad) CHECK(clEnqueueUnmapMemObject(queue, buffer, bad, 0, NULL, NULL) == CL_SUCCESS);
    bad = clEnqueueMapBuffer(queue, buffer, CL_TRUE, CL_MAP_READ, 60, 8, 0, NULL, NULL, &code);
    printf("native out-of-range map: %d, pointer %s (specified %d, null)\n", code,
           bad ? "non-null" : "null", CL_INVALID_VALUE);
    if (bad) CHECK(clEnqueueUnmapMemObject(queue, buffer, bad, 0, NULL, NULL) == CL_SUCCESS);
    code = clEnqueueUnmapMemObject(queue, buffer, bytes, 0, NULL, NULL);
    printf("native unmap of a foreign pointer: %d (specified %d)\n", code, CL_INVALID_VALUE);
    CHECK(clFinish(queue) == CL_SUCCESS);

    printf("native CL_MEM_MAP_COUNT (debug observation): mapped %u, after unmap %u\n", mapped, unmapped);
    CHECK(clReleaseMemObject(buffer) == CL_SUCCESS);
    CHECK(clReleaseCommandQueue(queue) == CL_SUCCESS);
    CHECK(clReleaseContext(context) == CL_SUCCESS);
    puts("PASS: native map, write-invalidate and unmap computation; rejection observations recorded");
    return EXIT_SUCCESS;
}
