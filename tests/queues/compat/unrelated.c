/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 200
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>

cl_command_queue CL_API_CALL clCreateCommandQueueWithProperties(cl_context c, cl_device_id d,
                                                               const cl_queue_properties *p, cl_int *status)
{
    (void)c; (void)d; (void)p; (void)status;
    fputs("compat loader: resolved the modern symbol outside the linked OpenCL loader\n", stderr);
    abort();
}