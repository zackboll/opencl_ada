/* SPDX-License-Identifier: Apache-2.0 */
/* OPENCL-019 native witness: does a pending NDRange keep its arguments alive?
 *
 *   opencl12_samplers sampler  release the sampler while the command waits
 *   opencl12_samplers image    release the image while the command waits
 *   opencl12_samplers keep     release nothing (control)
 *
 * The specification requires the edge pixel in all three. A new object with
 * different behavior is created after each release, so that reuse of freed
 * storage is visible. The sampler result is an observation, because some
 * runtimes deviate; a wrong image or control result is a failure, because the
 * binding relies on deferred deletion of memory objects.
 * No user event holds the command: releasing objects then is itself undefined.
 */
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#include <CL/cl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <threads.h>

#define OK(x) do { cl_int s_ = (x); if (s_) { printf("FAIL line %d: %d\n", __LINE__, s_); exit(2); } } while (0)
static atomic_int opened;
static void CL_CALLBACK hold(void *unused)
{
    (void)unused;
    const struct timespec pause = {.tv_nsec = 1000000};
    while (!atomic_load(&opened)) thrd_sleep(&pause, NULL);
}

int main(int argc, char **argv)
{
    const char *mode = argc == 2 ? argv[1] : "";
    if (strcmp(mode, "sampler") && strcmp(mode, "image") && strcmp(mode, "keep")) {
        fprintf(stderr, "usage: %s sampler|image|keep\n", argv[0]);
        return 2;
    }
    cl_platform_id p; cl_device_id d; cl_int e;
    OK(clGetPlatformIDs(1, &p, NULL));
    OK(clGetDeviceIDs(p, CL_DEVICE_TYPE_CPU, 1, &d, NULL));
    char name[256], device[256], driver[256];
    OK(clGetPlatformInfo(p, CL_PLATFORM_VERSION, sizeof name, name, NULL));
    OK(clGetDeviceInfo(d, CL_DEVICE_NAME, sizeof device, device, NULL));
    OK(clGetDeviceInfo(d, CL_DRIVER_VERSION, sizeof driver, driver, NULL));
    printf("RUNTIME platform=[%s] device=[%s] driver=[%s]\n", name, device, driver);
    printf("EXPECTED %s: 11 22 33 44\n", mode);
    cl_context c = clCreateContext(NULL, 1, &d, NULL, NULL, &e); OK(e);
    cl_command_queue gate_q = clCreateCommandQueue(c, d, 0, &e); OK(e);
    cl_command_queue q = clCreateCommandQueue(c, d, 0, &e); OK(e);
    unsigned char pixels[4] = {11, 22, 33, 44}, noise[4] = {91, 92, 93, 94};
    const cl_image_format f = {CL_RGBA, CL_UNSIGNED_INT8};
    const cl_image_desc desc = {.image_type = CL_MEM_OBJECT_IMAGE2D, .image_width = 1, .image_height = 1};
    cl_mem image = clCreateImage(c, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, &f, &desc, pixels, &e); OK(e);
    cl_mem out = clCreateBuffer(c, CL_MEM_READ_WRITE, 4, NULL, &e); OK(e);
    const char *source = "__kernel void k(read_only image2d_t i, sampler_t s, __global uchar *o) {"
                         " vstore4(convert_uchar4(read_imageui(i, s, (int2)(-1, 0))), 0, o); }";
    cl_program program = clCreateProgramWithSource(c, 1, &source, NULL, &e); OK(e);
    OK(clBuildProgram(program, 1, &d, "", NULL, NULL));
    cl_kernel k = clCreateKernel(program, "k", &e); OK(e);
    cl_sampler edge = clCreateSampler(c, CL_FALSE, CL_ADDRESS_CLAMP_TO_EDGE, CL_FILTER_NEAREST, &e); OK(e);
    OK(clSetKernelArg(k, 0, sizeof image, &image));
    OK(clSetKernelArg(k, 1, sizeof edge, &edge));
    OK(clSetKernelArg(k, 2, sizeof out, &out));

    /* Oclgrind runs queued commands on the calling thread, and only when asked. */
    const int lazy = strstr(name, "Oclgrind") != NULL;
    cl_event gate = NULL, done;
    if (!lazy) {
        OK(clEnqueueNativeKernel(gate_q, hold, NULL, 0, 0, NULL, NULL, 0, NULL, &gate));
        OK(clFlush(gate_q));
    }
    const size_t one = 1;
    OK(clEnqueueNDRangeKernel(q, k, 1, NULL, &one, NULL, lazy ? 0 : 1, lazy ? NULL : &gate, &done));
    if (!lazy) OK(clFlush(q));
    if (mode[0] == 's') {
        OK(clReleaseSampler(edge));
        cl_sampler border = clCreateSampler(c, CL_FALSE, CL_ADDRESS_CLAMP, CL_FILTER_NEAREST, &e); OK(e);
        (void)border;
    } else if (mode[0] == 'i') {
        OK(clReleaseMemObject(image));
        cl_mem other = clCreateImage(c, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, &f, &desc, noise, &e); OK(e);
        (void)other;
    }
    cl_int status;
    OK(clGetEventInfo(done, CL_EVENT_COMMAND_EXECUTION_STATUS, sizeof status, &status, NULL));
    if (status == CL_COMPLETE) { printf("FAIL: command was not pending\n"); return 2; }
    atomic_store(&opened, 1);
    if (!lazy) OK(clFinish(gate_q));
    OK(clFinish(q));
    unsigned char r[4];
    OK(clEnqueueReadBuffer(q, out, CL_TRUE, 0, 4, r, 0, NULL, NULL));
    const int conforms = !memcmp(r, pixels, 4);
    printf("%s [%s] %s: output %d %d %d %d\n", conforms ? "CONFORMS" : "DEVIATES", name, mode, r[0], r[1], r[2], r[3]);
    /* Process exit reclaims the objects; releasing a freed sampler is not safe. */
    return conforms || mode[0] == 's' ? 0 : 1;
}
