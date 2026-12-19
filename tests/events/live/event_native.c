/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>

/* Test-only user events: no library adoption, callback, or user-event API. */
cl_event test_user_event(cl_context context, cl_int *status) {
    return clCreateUserEvent(context, status);
}
cl_int test_satisfy(cl_event event, int fail) {
    return clSetUserEventStatus(event, fail ? -1001 : CL_COMPLETE);
}
cl_int test_profile(cl_event event, unsigned stage, cl_ulong *stamp, size_t *written) {
    const cl_profiling_info selectors[] = {CL_PROFILING_COMMAND_QUEUED, CL_PROFILING_COMMAND_SUBMIT,
                                           CL_PROFILING_COMMAND_START, CL_PROFILING_COMMAND_END};
    if (stage >= sizeof(selectors) / sizeof(selectors[0])) return CL_INVALID_VALUE;
    return clGetEventProfilingInfo(event, selectors[stage], sizeof(*stamp), stamp, written);
}