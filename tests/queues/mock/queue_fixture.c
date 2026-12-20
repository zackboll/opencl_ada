/* SPDX-License-Identifier: Apache-2.0 */
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clGetPlatformIDs) __wrap_clGetPlatformIDs;
extern __typeof__(clGetDeviceIDs) __wrap_clGetDeviceIDs;
extern __typeof__(clCreateContext) __wrap_clCreateContext;
extern __typeof__(clRetainContext) __wrap_clRetainContext;
extern __typeof__(clReleaseContext) __wrap_clReleaseContext;
extern __typeof__(clCreateCommandQueue) __wrap_clCreateCommandQueue;
extern __typeof__(clCreateCommandQueueWithProperties) __wrap_clCreateCommandQueueWithProperties;
extern __typeof__(clRetainCommandQueue) __wrap_clRetainCommandQueue;
extern __typeof__(clReleaseCommandQueue) __wrap_clReleaseCommandQueue;
extern __typeof__(clGetCommandQueueInfo) __wrap_clGetCommandQueueInfo;
extern __typeof__(clFlush) __wrap_clFlush;
extern __typeof__(clFinish) __wrap_clFinish;

enum { PARENT = 1, DROP_PARENT, LEGACY, MODERN, DROP, RETAIN, CONTEXT, DEVICE, COUNT, MASK, FLUSH, FINISH };
struct event { unsigned op, index, arg, mode; cl_int code; };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } devices[2];
static struct _cl_context { unsigned refs, children; cl_device_id device; } contexts[128];
static struct _cl_command_queue {
    unsigned refs, implicit_flushes;
    cl_context parent;
    cl_device_id device;
    cl_command_queue_properties flags;
} queues[128], not_owned;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_barrier_t barrier;
static unsigned nc, nq;
static _Thread_local cl_context parents[4];
static _Thread_local cl_command_queue children[4];
static _Thread_local struct event script[48];
static _Thread_local unsigned head, tail;

static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "queue fixture: %s\n", reason); abort(); }
}

void queue_expect(unsigned op, unsigned index, unsigned arg, unsigned mode, cl_int code)
{
    check(tail < sizeof(script) / sizeof(script[0]) && index < 4, "invalid test script");
    script[tail++] = (struct event){op, index, arg, mode, code};
}

static struct event next(unsigned op, const char *reason)
{
    check(head < tail && script[head].op == op, reason);
    return script[head++];
}

void queue_script_done(void)
{
    check(head == tail, "missing scripted native calls");
    head = tail = 0;
    memset(parents, 0, sizeof(parents));
    memset(children, 0, sizeof(children));
}

void queue_no_leaks(void)
{
    for (unsigned i = 0; i < nq; ++i)
        check(queues[i].refs == 0 && queues[i].implicit_flushes > 0, "queue reference/implicit flush accounting");
    for (unsigned i = 0; i < nc; ++i)
        check(contexts[i].refs == 0 && contexts[i].children == 0, "context reference/attachment accounting");
}

void queue_check_parent(unsigned index, unsigned refs, unsigned attachments)
{
    check(index < 4 && parents[index] && parents[index]->refs == refs &&
          parents[index]->children == attachments, "unexpected parent references/attachments");
}

void queue_failed_finalizer(void)
{
    cl_command_queue q = children[0];
    check(q && q->refs == 1 && q->implicit_flushes == 0, "failed finalization changed references");
    cl_int result = __wrap_clReleaseCommandQueue(q);
    check(result == CL_SUCCESS, "test cleanup of intentionally unreleased queue");
}

void queue_barrier(int enable)
{
    check((enable ? pthread_barrier_init(&barrier, NULL, 2) : pthread_barrier_destroy(&barrier)) == 0,
          "barrier setup/teardown");
}

static void sync_threads(void)
{
    int rc = pthread_barrier_wait(&barrier);
    check(rc == 0 || rc == PTHREAD_BARRIER_SERIAL_THREAD, "barrier rendezvous");
}

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *out, cl_uint *total)
{
    check(total && ((!n && !out) || (n == 1 && out)), "platform discovery ABI");
    *total = 1;
    if (out) *out = &platform;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n,
                                       cl_device_id *out, cl_uint *total)
{
    check(p == &platform && kind == CL_DEVICE_TYPE_ALL && total &&
          ((!n && !out) || (n == 2 && out)), "device discovery ABI");
    *total = 2;
    if (out) { out[0] = &devices[0]; out[1] = &devices[1]; }
    return CL_SUCCESS;
}

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n,
    const cl_device_id *d, void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
    void *user, cl_int *code)
{
    struct event e = next(PARENT, "unexpected context creation");
    check(p && p[0] == CL_CONTEXT_PLATFORM && (uintptr_t)p[1] == (uintptr_t)&platform && p[2] == 0,
          "context property list");
    check(n == 1 && d && e.arg < 2 && *d == &devices[e.arg] && !notify && !user && code,
          "context creation arguments");
    pthread_mutex_lock(&lock);
    check(nc < sizeof(contexts) / sizeof(contexts[0]), "out of context slots");
    cl_context c = &contexts[nc++];
    *c = (struct _cl_context){1, 0, *d};
    pthread_mutex_unlock(&lock);
    parents[e.index] = c;
    *code = CL_SUCCESS;
    return c;
}

cl_int CL_API_CALL __wrap_clRetainContext(cl_context c)
{
    (void)c;
    check(0, "unnecessary native parent retain");
    return CL_INVALID_CONTEXT;
}

cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{
    struct event e = next(DROP_PARENT, "unexpected parent release");
    check(c && c == parents[e.index] && c->refs, "wrong/dead parent release");
    --c->refs;
    return CL_SUCCESS;
}

static cl_command_queue create(struct event e, cl_context c, cl_device_id d,
                               cl_command_queue_properties flags, cl_int *code)
{
    unsigned parent = (e.arg >> 2) & 3;
    unsigned device = (e.arg >> 4) & 1;
    check(c && c == parents[parent] && c->refs, "wrong parent context identity");
    check(d == &devices[device] && code, "wrong creation device identity or error pointer");
    check(flags == (e.arg & 3), "wrong queue flags");
    if (e.mode == 5) sync_threads();
    if (e.mode != 3 && e.mode != 4) *code = e.code;
    if (e.mode >= 1 && e.mode <= 4)
        return e.mode == 2 || e.mode == 4 ? &not_owned : NULL;
    if (d != c->device) {
        check(e.code == CL_INVALID_DEVICE, "missing compatibility failure");
        return NULL;
    }
    if (e.code != CL_SUCCESS) return NULL;
    pthread_mutex_lock(&lock);
    check(nq < sizeof(queues) / sizeof(queues[0]), "out of queue slots");
    cl_command_queue q = &queues[nq++];
    *q = (struct _cl_command_queue){1, 0, c, d, flags};
    ++c->children;
    pthread_mutex_unlock(&lock);
    children[e.index] = q;
    return q;
}

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *code)
{
    return create(next(LEGACY, "unexpected legacy creation"), c, d, flags, code);
}

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueueWithProperties(cl_context c, cl_device_id d,
                                                                      const cl_queue_properties *p, cl_int *code)
{
    struct event e = next(MODERN, "unexpected modern creation");
    check(p && (uintptr_t)p % _Alignof(cl_queue_properties) == 0 && p[0] == CL_QUEUE_PROPERTIES,
          "queue property key/alignment");
    check(p[2] == 0, "queue property terminator");
    return create(e, c, d, p[1], code);
}

/* Keep the ordered managed scenarios independent of the system loader's
 * exports. The separate shared-library qualification exercises real dlsym. */
void *__real_dlopen(const char *name, int flags);

void *__wrap_dlopen(const char *name, int flags)
{
    check(head < tail && script[head].op == MODERN, "lookup outside validated modern creation");
    check(name && strcmp(name, "libOpenCL.so.1") == 0 && flags == (RTLD_NOLOAD | RTLD_LAZY),
          "wrong loader or lookup flags");
    return __real_dlopen(name, flags);
}

void *__wrap_dlsym(void *handle, const char *name)
{
    check(handle && strcmp(name, "clCreateCommandQueueWithProperties") == 0, "unexpected optional lookup");
    return (void *)__wrap_clCreateCommandQueueWithProperties;
}

static struct event queue_call(unsigned op, cl_command_queue q, const char *reason)
{
    struct event e = next(op, reason);
    check(q && q == children[e.index] && q->refs, "wrong or dead queue identity");
    check(q->parent->refs || q->parent->children, "queue lost its native parent");
    return e;
}

cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{
    struct event e = queue_call(RETAIN, q, "unexpected queue retain");
    if (e.code == CL_SUCCESS) ++q->refs;
    return e.code;
}

cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    struct event e = queue_call(DROP, q, "unexpected queue release");
    if (e.mode == 5) sync_threads();
    if (e.code == CL_SUCCESS) {
        ++q->implicit_flushes;
        if (--q->refs == 0) --q->parent->children;
    }
    return e.code;
}

cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector,
                                               size_t capacity, void *out, size_t *written)
{
    unsigned op;
    union { cl_context context; cl_device_id device; cl_uint count; cl_command_queue_properties mask; } v;
    size_t width, alignment;
    switch (selector) {
    case CL_QUEUE_CONTEXT: op = CONTEXT; width = sizeof(v.context); alignment = _Alignof(cl_context); break;
    case CL_QUEUE_DEVICE: op = DEVICE; width = sizeof(v.device); alignment = _Alignof(cl_device_id); break;
    case CL_QUEUE_REFERENCE_COUNT: op = COUNT; width = sizeof(v.count); alignment = _Alignof(cl_uint); break;
    case CL_QUEUE_PROPERTIES: op = MASK; width = sizeof(v.mask); alignment = _Alignof(cl_command_queue_properties); break;
    default: check(0, "unknown information selector"); return CL_INVALID_VALUE;
    }
    struct event e = queue_call(op, q, "wrong information selector or call order");
    check(capacity == width && out && (uintptr_t)out % alignment == 0 && written, "fixed info storage ABI");
    if (e.code != CL_SUCCESS) return e.code;
    switch (op) {
    case CONTEXT: v.context = e.mode == 3 ? NULL : q->parent; break;
    case DEVICE: v.device = e.mode == 3 ? NULL : q->device; break;
    case COUNT: v.count = e.mode == 4 ? UINT32_MAX : q->refs; break;
    default: v.mask = q->flags | (e.mode == 4 ? UINT64_C(1) << 63 : 0); break;
    }
    memcpy(out, &v, width);
    if (e.mode != 6) *written = e.mode == 1 ? width - 1 : e.mode == 2 ? width + 1 : width;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q) { return queue_call(FLUSH, q, "unexpected Flush").code; }
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q) { return queue_call(FINISH, q, "unexpected Finish").code; }