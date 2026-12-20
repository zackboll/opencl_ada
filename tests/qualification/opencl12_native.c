/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "native oracle line %d: %s\n", __LINE__, #condition); \
    exit(EXIT_FAILURE); \
} } while (0)

int main(void)
{
    cl_platform_id platform;
    cl_device_id device;
    cl_int code, build = CL_BUILD_NONE;
    cl_program_binary_type binary = CL_PROGRAM_BINARY_TYPE_NONE;
    size_t bytes = 0;
    const char *source = "__attribute__((reqd_work_group_size(2,3,1))) __kernel void probe(void) {}";
    CHECK(clGetPlatformIDs(1, &platform, NULL) == CL_SUCCESS);
    CHECK(clGetDeviceIDs(platform, CL_DEVICE_TYPE_ALL, 1, &device, NULL) == CL_SUCCESS);
    cl_context context = clCreateContext(NULL, 1, &device, NULL, NULL, &code);
    CHECK(context && code == CL_SUCCESS);
    cl_program program = clCreateProgramWithSource(context, 1, &source, NULL, &code);
    CHECK(program && code == CL_SUCCESS);
    cl_kernel kernel = clCreateKernel(program, "probe", &code);
    CHECK(!kernel);
    printf("native unbuilt kernel: %d (specified %d)\n", code, CL_INVALID_PROGRAM_EXECUTABLE);
    CHECK(clBuildProgram(program, 1, &device, "-cl-std=CL1.2", NULL, NULL) == CL_SUCCESS);
    CHECK(clGetProgramBuildInfo(program, device, CL_PROGRAM_BUILD_STATUS, sizeof build, &build, &bytes) == CL_SUCCESS);
    CHECK(build == CL_BUILD_SUCCESS && bytes == sizeof build);
    CHECK(clGetProgramBuildInfo(program, device, CL_PROGRAM_BINARY_TYPE, sizeof binary, &binary, &bytes) == CL_SUCCESS);
    CHECK(bytes == sizeof binary);
    printf("native successful source build: status %d, binary type %u (specified %u)\n",
           build, (unsigned)binary, (unsigned)CL_PROGRAM_BINARY_TYPE_EXECUTABLE);
    CHECK(binary == CL_PROGRAM_BINARY_TYPE_EXECUTABLE);
    kernel = clCreateKernel(program, "probe", &code);
    CHECK(kernel && code == CL_SUCCESS);
    unsigned char attributes[128];
    memset(attributes, 0xff, sizeof attributes);
    CHECK(clGetKernelInfo(kernel, CL_KERNEL_ATTRIBUTES, sizeof attributes, attributes, &bytes) == CL_SUCCESS);
    CHECK(bytes > 1 && bytes <= sizeof attributes);
    const unsigned char *nul = memchr(attributes, 0, bytes);
    if (nul != attributes + bytes - 1 ||
        strcmp((const char *)attributes, "reqd_work_group_size(2,3,1)") != 0)
        puts("FAIL: native attributed kernel string differs from its specification");
    else
        puts("PASS: native attributed kernel string");
    cl_command_queue queue = clCreateCommandQueue(context, device, 0, &code);
    CHECK(queue && code == CL_SUCCESS);
    cl_event event = NULL;
    CHECK(clEnqueueMarkerWithWaitList(queue, 0, NULL, &event) == CL_SUCCESS && event);
    CHECK(clWaitForEvents(1, &event) == CL_SUCCESS);
    cl_ulong time = 0;
    code = clGetEventProfilingInfo(event, CL_PROFILING_COMMAND_START, sizeof time, &time, &bytes);
    printf("native profiling-disabled query: %d (specified %d)\n", code, CL_PROFILING_INFO_NOT_AVAILABLE);
    CHECK(clReleaseEvent(event) == CL_SUCCESS);
    CHECK(clReleaseCommandQueue(queue) == CL_SUCCESS);
    CHECK(clReleaseKernel(kernel) == CL_SUCCESS);
    CHECK(clReleaseProgram(program) == CL_SUCCESS);
    CHECK(clReleaseContext(context) == CL_SUCCESS);
    puts("PASS: native source build, executable binary type and resource release");
    return EXIT_SUCCESS;
}