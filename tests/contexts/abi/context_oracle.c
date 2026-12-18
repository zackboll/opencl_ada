/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *);
extern __typeof__(clCreateContext) __wrap_clCreateContext;
extern __typeof__(clCreateContextFromType) __wrap_clCreateContextFromType;
extern __typeof__(clRetainContext) __wrap_clRetainContext;
extern __typeof__(clReleaseContext) __wrap_clReleaseContext;
extern __typeof__(clGetContextInfo) __wrap_clGetContextInfo;

static struct _cl_context { int opaque; } object;
static struct _cl_device_id { int opaque; } device;
static struct _cl_platform_id { int opaque; } platform;
static const unsigned char payload = 173;
static const char message[] = "OpenCL ABI";
static const size_t callback_size = (SIZE_MAX / 4) + 7;
static const cl_device_type mask = UINT64_C(0xdedcba9876543202);
static unsigned stage;
static pthread_t caller;
static const cl_context_properties *properties;
static const cl_device_id *devices;
static void *cookie;
static cl_int *error;
static size_t *written;

static void check(int valid, const char *reason)
{
    if (!valid) { fprintf(stderr, "context ABI: %s\n", reason); abort(); }
}

size_t ctx_abi_layout(unsigned index)
{
    const size_t values[] = {
        sizeof(cl_context), _Alignof(cl_context), sizeof(intptr_t), _Alignof(intptr_t),
        sizeof(cl_context_properties), _Alignof(cl_context_properties),
        sizeof(cl_context_info), _Alignof(cl_context_info), sizeof(notify), _Alignof(notify)
    };
    check(index < sizeof values / sizeof *values, "layout index");
    return values[index];
}

int ctx_abi_range(intmax_t lo, intmax_t hi, intmax_t prop_lo, intmax_t prop_hi)
{
    return lo == INTPTR_MIN && hi == INTPTR_MAX && prop_lo == INTPTR_MIN && prop_hi == INTPTR_MAX &&
           (intptr_t)-1 < 0 && (cl_context_properties)-1 < 0;
}

int ctx_abi_constants(cl_context_info refs, cl_context_info devs, cl_context_info props,
                      cl_context_info count, cl_context_properties key,
                      cl_int context, cl_int property, cl_int type, cl_int operation,
                      cl_int resources, cl_int memory)
{
    return refs == CL_CONTEXT_REFERENCE_COUNT && devs == CL_CONTEXT_DEVICES &&
           props == CL_CONTEXT_PROPERTIES && count == CL_CONTEXT_NUM_DEVICES && key == CL_CONTEXT_PLATFORM &&
           context == CL_INVALID_CONTEXT && property == CL_INVALID_PROPERTY && type == CL_INVALID_DEVICE_TYPE &&
           operation == CL_INVALID_OPERATION && resources == CL_OUT_OF_RESOURCES && memory == CL_OUT_OF_HOST_MEMORY;
}

cl_context_properties ctx_abi_platform_word(void) { return (intptr_t)&platform; }
cl_device_id ctx_abi_device(void) { return &device; }
cl_context ctx_abi_context(void) { return &object; }
int ctx_abi_done(void) { return stage == 6; }

void ctx_abi_expect(const cl_context_properties *p, const cl_device_id *d,
                    void *u, cl_int *e, size_t *w)
{
    properties = p; devices = d; cookie = u; error = e; written = w;
    caller = pthread_self();
}

int ctx_abi_callback_args(const char *text, const void *info, size_t size, const void *user)
{
    /* Check addresses before Ada dereferences anything, including in mutants. */
    return text == message && info == &payload && size == callback_size && user == cookie &&
           !pthread_equal(caller, pthread_self());
}

CL_API_ENTRY cl_context CL_API_CALL
__wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
                      notify callback, void *user, cl_int *status)
{
    check(stage++ == 0 && p == properties && n == 2 && d == devices &&
          !callback && !user && status == error, "clCreateContext arguments/order");
    check((uintptr_t)p % _Alignof(cl_context_properties) == 0 &&
          p[0] == CL_CONTEXT_PLATFORM && p[1] == (intptr_t)&platform && p[2] == 0,
          "property list layout");
    check((uintptr_t)d % _Alignof(cl_device_id) == 0 && d[0] == &device && !d[1], "device layout");
    *status = CL_SUCCESS;
    return &object;
}

struct invocation { notify cb; void *user; };
static void *invoke(void *argument)
{
    const struct invocation *call = argument;
    call->cb(message, &payload, callback_size, call->user);
    return NULL;
}

CL_API_ENTRY cl_context CL_API_CALL
__wrap_clCreateContextFromType(const cl_context_properties *p, cl_device_type kind,
                              notify callback, void *user, cl_int *status)
{
    if (stage == 2) {
        ++stage;
        check(!p && kind == mask && !callback && !user && !status, "nullable creation pointers");
        return NULL;
    }
    check(stage++ == 1 && !p && kind == mask && !status, "clCreateContextFromType arguments/order");
    check(callback && user == cookie, "callback/user_data forwarding");
    struct invocation call = {callback, user};
    pthread_t worker;
    check(pthread_create(&worker, NULL, invoke, &call) == 0, "pthread_create");
    check(pthread_join(worker, NULL) == 0, "pthread_join");
    return NULL;
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clRetainContext(cl_context item)
{
    check(stage++ == 3 && item == &object, "clRetainContext identity");
    return CL_OUT_OF_RESOURCES; /* failed retain preserves the existing reference */
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clReleaseContext(cl_context item)
{
    check(stage++ == 5 && item == &object, "clReleaseContext identity");
    return CL_SUCCESS;
}

CL_API_ENTRY cl_int CL_API_CALL
__wrap_clGetContextInfo(cl_context item, cl_context_info selector, size_t capacity, void *data, size_t *size)
{
    check(stage++ == 4 && item == &object && selector == CL_CONTEXT_REFERENCE_COUNT &&
          capacity == callback_size && data == cookie && size == written, "clGetContextInfo arguments/order");
    /* No write to data: the synthetic full-width capacity isn't an allocation. */
    *size = callback_size;
    return CL_INVALID_OPERATION;
}