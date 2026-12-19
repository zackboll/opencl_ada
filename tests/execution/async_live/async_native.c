/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <stdatomic.h>
#include <threads.h>

/* Test-only gate. The worker never invokes OpenCL, touches Ada storage,
 * or owns any application OpenCL references. The outer test watchdog bounds
 * the whole process if a broken enqueue waits for the gated graph. */
static atomic_bool opened;
static void CL_CALLBACK hold(void *unused)
{
    (void)unused;
    const struct timespec pause = {.tv_nsec = 1000000};
    while (!atomic_load(&opened)) thrd_sleep(&pause, NULL);
}

cl_event async_native_gate(cl_command_queue queue, cl_int *status)
{
    cl_event event = NULL;
    atomic_store(&opened, 0);
    *status = clEnqueueNativeKernel(queue, hold, NULL, 0, 0, NULL, NULL, 0, NULL, &event);
    return event;
}

void async_open_gate(void) { atomic_store(&opened, 1); }
cl_event async_user_gate(cl_context context, cl_int *status) { return clCreateUserEvent(context, status); }
cl_int async_signal(cl_event event, cl_int status) { return clSetUserEventStatus(event, status); }

cl_int async_profile(cl_event event, unsigned stage, cl_ulong *value, size_t *written)
{
    static const cl_profiling_info phases[] = {CL_PROFILING_COMMAND_QUEUED, CL_PROFILING_COMMAND_SUBMIT,
                                              CL_PROFILING_COMMAND_START, CL_PROFILING_COMMAND_END};
    if (stage >= sizeof phases / sizeof phases[0]) return CL_INVALID_VALUE;
    return clGetEventProfilingInfo(event, phases[stage], sizeof *value, value, written);
}

int async_native_supported(cl_device_id device)
{
    cl_device_exec_capabilities caps = 0;
    return clGetDeviceInfo(device, CL_DEVICE_EXECUTION_CAPABILITIES, sizeof caps, &caps, NULL) == CL_SUCCESS &&
           (caps & CL_EXEC_NATIVE_KERNEL) != 0;
}