/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only C: an independent direct computation with its own context and
 * objects, and a native-kernel gate. No user event is used: releasing objects
 * while a command waits on an unset user event is undefined in OpenCL. */
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#include <CL/cl.h>
#include <stdatomic.h>
#include <stddef.h>
#include <threads.h>

static atomic_bool opened;
static void CL_CALLBACK hold(void *unused)
{
    (void)unused;
    const struct timespec pause = {.tv_nsec = 1000000};
    while (!atomic_load(&opened)) thrd_sleep(&pause, NULL);
}
int live_native_supported(cl_device_id device)
{
    cl_device_exec_capabilities caps = 0;
    return clGetDeviceInfo(device, CL_DEVICE_EXECUTION_CAPABILITIES, sizeof caps, &caps, NULL) == CL_SUCCESS &&
           (caps & CL_EXEC_NATIVE_KERNEL) != 0;
}
cl_event live_gate(cl_command_queue queue, cl_int *status)
{
    cl_event event = NULL;
    atomic_store(&opened, 0);
    *status = clEnqueueNativeKernel(queue, hold, NULL, 0, 0, NULL, NULL, 0, NULL, &event);
    if (*status == CL_SUCCESS) *status = clFlush(queue);
    return event;
}
void live_open(void) { atomic_store(&opened, 1); }

/* 4x4 RGBA image, one sampler, kernel(image, sampler, out, table) over 8x8. */
cl_int live_direct(cl_device_id device, const char *source, const char *name, cl_channel_type type,
                   const unsigned char *pixels, cl_bool normalized, cl_addressing_mode addressing,
                   cl_filter_mode filter, cl_int table, unsigned char *out)
{
    cl_int e, first = CL_SUCCESS;
#define STEP(x) do { if (first == CL_SUCCESS) { x; if (e != CL_SUCCESS) first = e; } } while (0)
    cl_context c = NULL; cl_command_queue q = NULL; cl_mem image = NULL, buffer = NULL;
    cl_sampler sampler = NULL; cl_program program = NULL; cl_kernel kernel = NULL;
    const cl_image_format format = {CL_RGBA, type};
    const cl_image_desc desc = {.image_type = CL_MEM_OBJECT_IMAGE2D, .image_width = 4, .image_height = 4};
    const size_t global[2] = {8, 8};
    STEP(c = clCreateContext(NULL, 1, &device, NULL, NULL, &e));
    STEP(q = clCreateCommandQueue(c, device, 0, &e));
    STEP(image = clCreateImage(c, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, &format, &desc, (void *)pixels, &e));
    STEP(buffer = clCreateBuffer(c, CL_MEM_READ_WRITE, 256, NULL, &e));
    STEP(sampler = clCreateSampler(c, normalized, addressing, filter, &e));
    STEP(program = clCreateProgramWithSource(c, 1, &source, NULL, &e));
    STEP(e = clBuildProgram(program, 1, &device, "", NULL, NULL));
    STEP(kernel = clCreateKernel(program, name, &e));
    STEP(e = clSetKernelArg(kernel, 0, sizeof image, &image));
    STEP(e = clSetKernelArg(kernel, 1, sizeof sampler, &sampler));
    STEP(e = clSetKernelArg(kernel, 2, sizeof buffer, &buffer));
    STEP(e = clSetKernelArg(kernel, 3, sizeof table, &table));
    STEP(e = clEnqueueNDRangeKernel(q, kernel, 2, NULL, global, NULL, 0, NULL, NULL));
    STEP(e = clEnqueueReadBuffer(q, buffer, CL_TRUE, 0, 256, out, 0, NULL, NULL));
#undef STEP
    if (kernel) clReleaseKernel(kernel);
    if (program) clReleaseProgram(program);
    if (sampler) clReleaseSampler(sampler);
    if (buffer) clReleaseMemObject(buffer);
    if (image) clReleaseMemObject(image);
    if (q) clReleaseCommandQueue(q);
    if (c) clReleaseContext(c);
    return first;
}

unsigned live_limit(cl_device_id device, unsigned selector)
{
    cl_uint value = 0;
    const cl_device_info info = selector ? CL_DEVICE_MAX_READ_IMAGE_ARGS : CL_DEVICE_MAX_SAMPLERS;
    return clGetDeviceInfo(device, info, sizeof value, &value, NULL) == CL_SUCCESS ? value : 0;
}
