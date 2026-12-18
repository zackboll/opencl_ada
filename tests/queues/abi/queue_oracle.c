/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern __typeof__(clCreateCommandQueue) __wrap_clCreateCommandQueue;
extern __typeof__(clCreateCommandQueueWithProperties) __wrap_clCreateCommandQueueWithProperties;
extern __typeof__(clRetainCommandQueue) __wrap_clRetainCommandQueue;
extern __typeof__(clReleaseCommandQueue) __wrap_clReleaseCommandQueue;
extern __typeof__(clGetCommandQueueInfo) __wrap_clGetCommandQueueInfo;
extern __typeof__(clFlush) __wrap_clFlush;
extern __typeof__(clFinish) __wrap_clFinish;

static struct _cl_context { int token; } context;
static struct _cl_device_id { int token; } device;
static struct _cl_command_queue { int token; } legacy, modern;
static unsigned step;
#define HIGH (UINT64_C(1) << 63)
#define MASK (HIGH | CL_QUEUE_PROFILING_ENABLE | CL_QUEUE_OUT_OF_ORDER_EXEC_MODE_ENABLE)
#define LARGE ((size_t)1 << (sizeof(size_t) * 8 - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "queue ABI: %s\n", message); exit(1); }
}

void queue_layout(unsigned h, unsigned ha, unsigned s, unsigned sa, unsigned m, unsigned ma,
                  unsigned w, unsigned wa, unsigned p, unsigned pa, unsigned c, unsigned ca)
{
    check(h == sizeof(cl_command_queue) && ha == _Alignof(cl_command_queue), "handle layout");
    check(s == sizeof(cl_command_queue_info) && sa == _Alignof(cl_command_queue_info), "selector layout");
    check(m == sizeof(cl_command_queue_properties) && ma == _Alignof(cl_command_queue_properties), "mask layout");
    check(w == sizeof(cl_queue_properties) && wa == _Alignof(cl_queue_properties), "queue word layout");
    check(p == sizeof(cl_properties) && pa == _Alignof(cl_properties), "property word layout");
    check(c == sizeof(cl_context_properties) && ca == _Alignof(cl_context_properties), "context word layout");
    _Static_assert(_Generic((cl_command_queue_properties)0, cl_ulong: 1, default: 0), "queue mask typedef");
    _Static_assert(_Generic((cl_queue_properties)0, cl_ulong: 1, default: 0), "queue word typedef");
    _Static_assert(_Generic((cl_properties)0, cl_ulong: 1, default: 0), "general word typedef");
    _Static_assert(_Generic((cl_context_properties)0, intptr_t: 1, default: 0), "context word typedef");
}

void queue_constants(cl_command_queue_info c, cl_command_queue_info d, cl_command_queue_info r,
                     cl_command_queue_info p, cl_queue_properties key,
                     cl_command_queue_properties out, cl_command_queue_properties prof, cl_int bad, cl_int flags)
{
    check(c == CL_QUEUE_CONTEXT && d == CL_QUEUE_DEVICE && r == CL_QUEUE_REFERENCE_COUNT &&
          p == CL_QUEUE_PROPERTIES, "information selector identity");
    check(key == CL_QUEUE_PROPERTIES && out == CL_QUEUE_OUT_OF_ORDER_EXEC_MODE_ENABLE &&
          prof == CL_QUEUE_PROFILING_ENABLE && bad == CL_INVALID_COMMAND_QUEUE &&
          flags == CL_INVALID_QUEUE_PROPERTIES, "property and status constants");
}

cl_context queue_context(void) { return &context; }
cl_device_id queue_device(void) { return &device; }
cl_command_queue queue_expected(unsigned which) { return which ? &modern : &legacy; }
void queue_abi_done(void) { check(step == 9, "incomplete ABI script"); }

static void creation_handles(cl_context c, cl_device_id d)
{
    check(c == &context, "creation context identity/order");
    check(d == &device, "creation device identity/order");
}

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *error)
{
    unsigned call = step++;
    check(call <= 1, "legacy symbol/order");
    creation_handles(c, d);
    check(flags == MASK, "legacy full-width mask");
    check((error == NULL) == (call == 1), "legacy nullable error pointer");
    if (error) *error = CL_INVALID_QUEUE_PROPERTIES;
    return error ? NULL : &legacy;
}

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueueWithProperties(cl_context c, cl_device_id d,
                                                                      const cl_queue_properties *props, cl_int *error)
{
    unsigned call = step++;
    check(call == 2 || call == 3, "modern symbol/order");
    creation_handles(c, d);
    check((error == NULL) == (call == 3), "modern nullable error pointer");
    if (!error) {
        check(props == NULL, "nullable property pointer");
        return &modern;
    }
    check(props && (uintptr_t)props % _Alignof(cl_queue_properties) == 0, "modern list alignment");
    check(props[0] == CL_QUEUE_PROPERTIES && props[1] == MASK, "modern list key/value");
    check(props[2] == 0, "modern list terminator");
    *error = CL_SUCCESS;
    return &modern;
}

cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector,
                                               size_t size, void *value, size_t *written)
{
    check(step++ == 4 && q == &modern, "info symbol/handle");
    check(selector == CL_QUEUE_PROPERTIES && size == LARGE && !value && written, "info parameter ABI");
    *written = LARGE + 7;
    return CL_INVALID_VALUE;
}

#define ACTION(symbol, order, item, code) \
    cl_int CL_API_CALL __wrap_##symbol(cl_command_queue q) { \
        check(step++ == order && q == &item, #symbol " symbol/handle"); return code; \
    }
ACTION(clRetainCommandQueue, 5, legacy, CL_OUT_OF_RESOURCES)
ACTION(clReleaseCommandQueue, 6, legacy, CL_OUT_OF_HOST_MEMORY)
ACTION(clFlush, 7, modern, CL_INVALID_COMMAND_QUEUE)
ACTION(clFinish, 8, modern, CL_INVALID_OPERATION)