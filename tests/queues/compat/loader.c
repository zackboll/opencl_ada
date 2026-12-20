/* SPDX-License-Identifier: Apache-2.0 */
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
static _Thread_local struct _cl_context { unsigned refs, attachments; } context;
static _Thread_local struct _cl_command_queue { unsigned refs; cl_command_queue_properties flags; } queue;
static atomic_uint contexts, context_drops, legacy_calls, modern_calls, drops, flushes, finishes, live_queues;

static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "compat loader: %s\n", reason); abort(); }
}

/* Verify exact dispatch and ownership even if the Ada program prints PASS.
 * In particular unavailable/failed modern requests must not fall back. */
static void __attribute__((destructor)) finish_fixture(void)
{
#if CL_TARGET_OPENCL_VERSION >= 200
    const char *mode = getenv("OPENCL_TEST_RESOLVER");
    if (mode && !strcmp(mode, "concurrent")) {
        check(contexts == 2 && !legacy_calls && modern_calls == 2 && drops == 2 && flushes == 2 && finishes == 2,
              "concurrent dispatch/ownership counts");
    } else if (mode && !strcmp(mode, "recovery")) {
        check(contexts == 1 && !legacy_calls && modern_calls == 1 && drops == 1 && !flushes && !finishes,
              "lookup recovery dispatch/ownership counts");
    } else {
        check(contexts == 5 && modern_calls == 3 && drops == 5 && flushes == 4 && finishes == 4,
              "modern dispatch/ownership counts");
        check(legacy_calls == 3, "legacy dispatch count on modern loader");
    }
#else
    check(contexts == 3 && legacy_calls == 3 && modern_calls == 0 && drops == 3 && flushes == 2 && finishes == 2,
          "legacy dispatch/ownership counts");
#endif
    check(contexts == context_drops && !live_queues && !context.refs && !context.attachments && !queue.refs,
          "leaked ownership");
}

cl_int CL_API_CALL clGetPlatformIDs(cl_uint capacity, cl_platform_id *out, cl_uint *total)
{
    check(total && ((!capacity && !out) || (capacity == 1 && out)), "platform discovery ABI");
    *total = 1;
    if (out) *out = &platform;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint capacity,
                                cl_device_id *out, cl_uint *total)
{
    check(p == &platform && kind == CL_DEVICE_TYPE_ALL && total &&
          ((!capacity && !out) || (capacity == 1 && out)), "device discovery ABI");
    *total = 1;
    if (out) *out = &device;
    return CL_SUCCESS;
}

cl_context CL_API_CALL clCreateContext(const cl_context_properties *p, cl_uint n,
                                      const cl_device_id *devices,
                                      void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
                                      void *data, cl_int *status)
{
    check(!context.refs && !context.attachments && p && p[0] == CL_CONTEXT_PLATFORM &&
          p[1] == (intptr_t)&platform && !p[2] && n == 1 && devices && *devices == &device &&
          !notify && !data && status, "context creation ABI or previous context still live");
    ++contexts;
    context.refs = 1;
    *status = CL_SUCCESS;
    return &context;
}

cl_int CL_API_CALL clReleaseContext(cl_context c)
{
    check(c == &context && c->refs == 1, "context release without ownership");
    --c->refs;
    ++context_drops;
    return CL_SUCCESS;
}

/* Other direct imports in the same Ada package objects must be satisfied
 * at link time, but none should be called by this queue-only consumer. */
cl_int CL_API_CALL clGetPlatformInfo(cl_platform_id p, cl_platform_info key, size_t size,
                                    void *out, size_t *written)
{
    (void)p; (void)key; (void)size; (void)out; (void)written;
    check(0, "unexpected platform information query");
    return CL_INVALID_OPERATION;
}

cl_int CL_API_CALL clGetDeviceInfo(cl_device_id d, cl_device_info key, size_t size,
                                  void *out, size_t *written)
{
    (void)d; (void)key; (void)size; (void)out; (void)written;
    check(0, "unexpected device information query");
    return CL_INVALID_OPERATION;
}

cl_int CL_API_CALL clGetContextInfo(cl_context c, cl_context_info key, size_t size,
                                   void *out, size_t *written)
{
    (void)c; (void)key; (void)size; (void)out; (void)written;
    check(0, "unexpected context information query");
    return CL_INVALID_OPERATION;
}

cl_context CL_API_CALL clCreateContextFromType(const cl_context_properties *p, cl_device_type type,
                                              void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
                                              void *data, cl_int *status)
{
    (void)p; (void)type; (void)notify; (void)data; (void)status;
    check(0, "unexpected context creation by device type");
    return NULL;
}

static cl_command_queue create_queue(cl_context c, cl_device_id d,
                                     cl_command_queue_properties flags, cl_int *status)
{
    check(c == &context && c->refs == 1 && d == &device && status && !queue.refs &&
          !context.attachments, "queue context, device, status pointer or ownership");
    check(flags == (CL_QUEUE_OUT_OF_ORDER_EXEC_MODE_ENABLE | CL_QUEUE_PROFILING_ENABLE), "queue flags");
    *status = CL_SUCCESS;
    queue.flags = flags;
    queue.refs = 1;
    ++context.attachments;
    ++live_queues;
    return &queue;
}

cl_command_queue CL_API_CALL clCreateCommandQueue(cl_context c, cl_device_id d,
                                                 cl_command_queue_properties flags, cl_int *status)
{
    check(flags != 0, "unexpected legacy dispatch for a missing modern export");
    ++legacy_calls;
    return create_queue(c, d, flags, status);
}

#if CL_TARGET_OPENCL_VERSION >= 200
cl_command_queue CL_API_CALL clCreateCommandQueueWithProperties(cl_context c, cl_device_id d,
                                                               const cl_queue_properties *p, cl_int *status)
{
    ++modern_calls;
    check(c == &context && d == &device && status, "modern context, device or status pointer");
    check(p && (uintptr_t)p % _Alignof(cl_queue_properties) == 0 && p[0] == CL_QUEUE_PROPERTIES &&
          p[2] == 0, "modern property list ABI");
    if (!p[1]) { *status = CL_INVALID_OPERATION; return NULL; }
    return create_queue(c, d, p[1], status);
}
#endif

static void check_queue(cl_command_queue q)
{
    check(q == &queue && q->refs == 1 && context.attachments == 1, "queue or context attachment not live");
}

cl_int CL_API_CALL clReleaseCommandQueue(cl_command_queue q)
{
    check_queue(q);
    ++drops;
    --q->refs;
    --context.attachments;
    --live_queues;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector,
                                        size_t capacity, void *out, size_t *written)
{
    check_queue(q);
    check(!context.refs && out && written, "queue inspection must survive parent close");
#define REPORT(type, value) do { \
    type object = (value); \
    check(capacity == sizeof(object) && (uintptr_t)out % _Alignof(type) == 0, "queue info ABI"); \
    memcpy(out, &object, sizeof(object)); \
    *written = sizeof(object); \
    return CL_SUCCESS; \
} while (0)
    switch (selector) {
    case CL_QUEUE_CONTEXT: REPORT(cl_context, &context);
    case CL_QUEUE_DEVICE: REPORT(cl_device_id, &device);
    case CL_QUEUE_REFERENCE_COUNT: REPORT(cl_uint, q->refs);
    case CL_QUEUE_PROPERTIES: REPORT(cl_command_queue_properties, q->flags);
    default: check(0, "unexpected selector"); return CL_INVALID_VALUE;
    }
#undef REPORT
}

cl_int CL_API_CALL clFlush(cl_command_queue q)
{
    check_queue(q);
    ++flushes;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clFinish(cl_command_queue q)
{
    check_queue(q);
    ++finishes;
    return CL_SUCCESS;
}