/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native observations of managed identities. Nothing here
 * creates, signals, retains or releases an event. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>

cl_int live_status(cl_event event, cl_int *status)
{ return clGetEventInfo(event, CL_EVENT_COMMAND_EXECUTION_STATUS, sizeof *status, status, NULL); }
cl_int live_command_type(cl_event event, cl_command_type *kind)
{ return clGetEventInfo(event, CL_EVENT_COMMAND_TYPE, sizeof *kind, kind, NULL); }
cl_int live_references(cl_event event, cl_uint *count)
{ return clGetEventInfo(event, CL_EVENT_REFERENCE_COUNT, sizeof *count, count, NULL); }
