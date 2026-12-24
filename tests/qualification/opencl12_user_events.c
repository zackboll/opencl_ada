/* SPDX-License-Identifier: Apache-2.0 */
/* OPENCL-020 native witness, without the binding.
 *
 *   opencl12_user_events complete   gate a command and signal CL_COMPLETE
 *   opencl12_user_events fail       gate a command and signal a negative status
 *   opencl12_user_events flush      does clFlush return while the command is gated?
 *
 * The first two check specified behavior. The third is an observation: a
 * runtime may block, so the caller bounds the process and reports it. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define OK(x) do { cl_int s_ = (x); if (s_) { printf("FAIL line %d: %d\n", __LINE__, s_); exit(2); } } while (0)
#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); exit(2); } } while (0)
static cl_int status(cl_event event)
{
    cl_int value = 99;
    OK(clGetEventInfo(event, CL_EVENT_COMMAND_EXECUTION_STATUS, sizeof value, &value, NULL));
    return value;
}

int main(int argc, char **argv)
{
    const char *mode = argc == 2 ? argv[1] : "";
    if (strcmp(mode, "complete") && strcmp(mode, "fail") && strcmp(mode, "flush")) {
        fprintf(stderr, "usage: %s complete|fail|flush\n", argv[0]);
        return 2;
    }
    setvbuf(stdout, NULL, _IONBF, 0);
    cl_platform_id p; cl_device_id d; cl_int e;
    OK(clGetPlatformIDs(1, &p, NULL));
    OK(clGetDeviceIDs(p, CL_DEVICE_TYPE_CPU, 1, &d, NULL));
    char platform[256];
    OK(clGetPlatformInfo(p, CL_PLATFORM_VERSION, sizeof platform, platform, NULL));
    printf("RUNTIME platform=[%s] mode=%s\n", platform, mode);
    cl_context c = clCreateContext(NULL, 1, &d, NULL, NULL, &e); OK(e);
    cl_command_queue q = clCreateCommandQueue(c, d, 0, &e); OK(e);
    cl_event user = clCreateUserEvent(c, &e); OK(e);
    cl_command_type kind = 0;
    OK(clGetEventInfo(user, CL_EVENT_COMMAND_TYPE, sizeof kind, &kind, NULL));
    CHECK(kind == CL_COMMAND_USER && status(user) == CL_SUBMITTED);
    cl_event done;
    OK(clEnqueueMarkerWithWaitList(q, 1, &user, &done));
    CHECK(status(done) > CL_COMPLETE);
    if (!strcmp(mode, "flush")) {
        puts("calling clFlush behind an unsignaled user event");
        OK(clFlush(q));
        puts("OBSERVATION: clFlush returned");
    }
    CHECK(clSetUserEventStatus(user, 1) == CL_INVALID_VALUE);
    const cl_int signal = strcmp(mode, "fail") ? CL_COMPLETE : -12345;
    OK(clSetUserEventStatus(user, signal));
    CHECK(status(user) == signal);
    CHECK(clSetUserEventStatus(user, CL_COMPLETE) == CL_INVALID_OPERATION);
    const cl_int waited = clWaitForEvents(1, &done);
    if (signal == CL_COMPLETE) CHECK(waited == CL_SUCCESS && status(done) == CL_COMPLETE);
    else CHECK(waited == CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST && status(done) < 0);
    printf("PASS: user event %s: signal %d, dependent %d\n", mode, signal, status(done));
    OK(clReleaseEvent(done));
    OK(clReleaseEvent(user));
    OK(clReleaseCommandQueue(q));
    OK(clReleaseContext(c));
    return 0;
}
