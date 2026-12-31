/* SPDX-License-Identifier: Apache-2.0 */
/* Independent native observations of managed identities. Nothing here
 * creates, retains or releases a device. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdint.h>

cl_int live_parent(cl_device_id device, cl_device_id *parent)
{ return clGetDeviceInfo(device, CL_DEVICE_PARENT_DEVICE, sizeof *parent, parent, NULL); }
cl_int live_units(cl_device_id device, cl_uint *units)
{ return clGetDeviceInfo(device, CL_DEVICE_MAX_COMPUTE_UNITS, sizeof *units, units, NULL); }
cl_int live_references(cl_device_id device, cl_uint *count)
{ return clGetDeviceInfo(device, CL_DEVICE_REFERENCE_COUNT, sizeof *count, count, NULL); }
cl_int live_type(cl_device_id device, intptr_t *words, cl_uint capacity, cl_uint *length)
{
    size_t bytes = 0;
    cl_int status = clGetDeviceInfo(device, CL_DEVICE_PARTITION_TYPE, capacity * sizeof *words, words, &bytes);
    *length = (cl_uint)(bytes / sizeof *words);
    return status;
}
cl_int live_context_devices(cl_context context, cl_device_id *devices, cl_uint capacity, cl_uint *length)
{
    size_t bytes = 0;
    cl_int status = clGetContextInfo(context, CL_CONTEXT_DEVICES, capacity * sizeof *devices, devices, &bytes);
    *length = (cl_uint)(bytes / sizeof *devices);
    return status;
}
