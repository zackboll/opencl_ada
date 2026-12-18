/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateContextFromType) __wrap_clCreateContextFromType;
extern __typeof__(clRetainContext) __wrap_clRetainContext;
extern __typeof__(clReleaseContext) __wrap_clReleaseContext;
extern __typeof__(clGetPlatformIDs) __wrap_clGetPlatformIDs;
extern __typeof__(clGetDeviceIDs) __wrap_clGetDeviceIDs;
extern __typeof__(clCreateCommandQueue) __wrap_clCreateCommandQueue;
extern __typeof__(clRetainCommandQueue) __wrap_clRetainCommandQueue;
extern __typeof__(clReleaseCommandQueue) __wrap_clReleaseCommandQueue;
extern __typeof__(clGetCommandQueueInfo) __wrap_clGetCommandQueueInfo;
extern __typeof__(clFlush) __wrap_clFlush;
extern __typeof__(clFinish) __wrap_clFinish;
extern __typeof__(clCreateBuffer) __wrap_clCreateBuffer;
extern __typeof__(clRetainMemObject) __wrap_clRetainMemObject;
extern __typeof__(clReleaseMemObject) __wrap_clReleaseMemObject;
extern __typeof__(clGetMemObjectInfo) __wrap_clGetMemObjectInfo;
extern __typeof__(clEnqueueReadBuffer) __wrap_clEnqueueReadBuffer;
extern __typeof__(clEnqueueWriteBuffer) __wrap_clEnqueueWriteBuffer;

static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
struct _cl_context { unsigned refs, queues, buffers; };
struct _cl_command_queue { cl_context parent; unsigned refs; };
struct _cl_mem { cl_context parent; unsigned refs; size_t size; cl_mem_flags flags; unsigned char bytes[32]; };

static _Thread_local struct {
    struct _cl_context contexts[16];
    struct _cl_command_queue queues[16];
    struct _cl_mem buffers[16];
    unsigned nc, nq, nb;
    struct { cl_context parent; cl_mem_flags flags; size_t size; unsigned mode; } create;
    struct { cl_mem item; cl_int status; } release;
    struct { const void *item; cl_uint selector; unsigned mode; } info;
    struct { cl_command_queue queue; cl_mem mem; const void *host; size_t offset, length;
             unsigned direction; cl_int status; } io;
    unsigned allow_external, rendezvous;
} state;
static struct _cl_mem rejected;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static unsigned waiting;

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "buffer mock: %s\n", message); exit(1); }
}

static int live(cl_context c) { return c && (c->refs || c->queues || c->buffers); }
void fixture_parent(cl_context c, unsigned refs, unsigned queues, unsigned buffers)
{ check(c && c->refs == refs && c->queues == queues && c->buffers == buffers, "parent reference/attachment counts"); }
void fixture_memory(cl_mem m, unsigned refs)
{ check(m && m->refs == refs, "memory reference count"); }
void fixture_external(void) { ++state.allow_external; }
void fixture_rendezvous_enqueue(void) { state.rendezvous = 1; }

void fixture_done(void)
{
    check(!state.create.parent && !state.release.item && !state.info.item && !state.io.queue &&
          !state.allow_external && !state.rendezvous,
          "expected operation not called");
    for (unsigned i = 0; i < state.nc; ++i) check(!live(&state.contexts[i]), "leaked parent attachment");
    memset(&state, 0, sizeof state);
}

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *total)
{ if (n && p) *p = &platform; if (total) *total = 1; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *d, cl_uint *total)
{
    check(p == &platform && kind == CL_DEVICE_TYPE_CPU, "device discovery selector");
    if (n && d) *d = &device;
    if (total) *total = 1;
    return CL_SUCCESS;
}

cl_context CL_API_CALL __wrap_clCreateContextFromType(const cl_context_properties *p, cl_device_type kind,
    void (CL_CALLBACK *callback)(const char *, const void *, size_t, void *), void *user, cl_int *status)
{
    check(p && p[0] == CL_CONTEXT_PLATFORM && p[1] == (intptr_t)&platform && !p[2] &&
          kind == CL_DEVICE_TYPE_CPU && !callback && !user && status, "parent creation arguments");
    check(state.nc < 16, "context slots");
    cl_context c = &state.contexts[state.nc++];
    c->refs = 1;
    *status = CL_SUCCESS;
    return c;
}

cl_int CL_API_CALL __wrap_clRetainContext(cl_context c)
{ (void)c; check(0, "unnecessary parent retain"); return CL_INVALID_CONTEXT; }
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "unexpected parent release"); --c->refs; return CL_SUCCESS; }

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *status)
{
    check(live(c) && c->refs && d == &device && !flags && status, "queue creation arguments");
    check(state.nq < 16, "queue slots");
    cl_command_queue q = &state.queues[state.nq++];
    q->parent = c;
    q->refs = 1;
    ++c->queues;
    *status = CL_SUCCESS;
    return q;
}

cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{ (void)q; check(0, "unexpected queue retain"); return CL_INVALID_COMMAND_QUEUE; }
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ check(q && q->refs == 1, "unexpected queue release"); q->refs = 0; --q->parent->queues; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{ (void)q; check(0, "unexpected finish"); return CL_INVALID_COMMAND_QUEUE; }
cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q)
{ (void)q; check(0, "unexpected flush"); return CL_INVALID_COMMAND_QUEUE; }

void fixture_create(cl_context c, cl_mem_flags flags, size_t size, unsigned mode)
{ check(!state.create.parent, "creation already expected"); state.create.parent = c;
  state.create.flags = flags; state.create.size = size; state.create.mode = mode; }

cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t size, void *host, cl_int *status)
{
    check(live(c) && c->refs && c == state.create.parent, "unexpected memory creation/parent");
    check(flags == state.create.flags && size == state.create.size && !host && status, "memory creation arguments");
    unsigned mode = state.create.mode;
    state.create.parent = NULL;
    switch (mode) {
    case 1: *status = CL_MEM_OBJECT_ALLOCATION_FAILURE; return NULL;
    case 2: *status = CL_SUCCESS; return NULL;
    case 3: *status = CL_INVALID_BUFFER_SIZE; return &rejected;
    case 4: return &rejected;
    default: break;
    }
    check(state.nb < 16, "memory slots");
    cl_mem m = &state.buffers[state.nb++];
    m->parent = c;
    m->refs = 1;
    m->size = size;
    m->flags = flags;
    memset(m->bytes, 0xa6, sizeof m->bytes);
    ++c->buffers;
    *status = CL_SUCCESS;
    return m;
}

cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{
    check(m && m->refs && state.allow_external, "unexpected memory retain");
    --state.allow_external;
    ++m->refs;
    return CL_SUCCESS;
}

void fixture_release(cl_mem m, cl_int status)
{ check(!state.release.item && m && m->refs, "release setup"); state.release.item = m; state.release.status = status; }

cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(m && m->refs && m == state.release.item, "unexpected memory release/handle");
    state.release.item = NULL;
    if (state.release.status != CL_SUCCESS) return state.release.status;
    if (!--m->refs) --m->parent->buffers;
    return CL_SUCCESS;
}

void fixture_info(const void *item, cl_uint selector, unsigned mode)
{ check(!state.info.item, "info already expected"); state.info.item = item;
  state.info.selector = selector; state.info.mode = mode; }

static cl_int info(const void *item, cl_uint selector, size_t cap, void *data, size_t *written,
                   const void *value, size_t width, size_t alignment)
{
    check(cap == width && data && written && (uintptr_t)data % alignment == 0, "info ABI/storage");
    unsigned mode = 0;
    if (state.info.item == item) {
        check(selector == state.info.selector || selector == CL_MEM_SIZE, "incorrect metadata selector");
        if (selector == state.info.selector) { mode = state.info.mode; state.info.item = NULL; }
    }
    if (mode == 1) return CL_OUT_OF_RESOURCES;
    if (mode == 4) memset(data, 0, width); else memcpy(data, value, width);
    if (mode != 5) *written = mode == 2 ? width - 1 : mode == 3 ? width + 1 : width;
    return CL_SUCCESS;
}

#define INFO(type, expr) do { const type value = (expr); \
    return info(item, selector, cap, data, written, &value, sizeof value, _Alignof(type)); } while (0)

cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue item, cl_command_queue_info selector,
                                               size_t cap, void *data, size_t *written)
{
    check(item && item->refs && live(item->parent) && selector == CL_QUEUE_CONTEXT, "queue query identity/selector");
    INFO(cl_context, item->parent);
}

cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem item, cl_mem_info selector, size_t cap, void *data, size_t *written)
{
    check(item && item->refs && live(item->parent), "memory query handle");
    switch (selector) {
    case CL_MEM_SIZE: INFO(size_t, item->size);
    case CL_MEM_FLAGS: INFO(cl_mem_flags, item->flags | (UINT64_C(1) << 63));
    case CL_MEM_TYPE: INFO(cl_mem_object_type, CL_MEM_OBJECT_BUFFER);
    case CL_MEM_REFERENCE_COUNT: INFO(cl_uint, item->refs);
    case CL_MEM_CONTEXT: INFO(cl_context, item->parent);
    default: check(0, "incorrect metadata selector"); return CL_INVALID_VALUE;
    }
}
#undef INFO

void fixture_io(cl_command_queue q, cl_mem m, const void *host, size_t off, size_t len,
                unsigned direction, cl_int status)
{
    check(!state.io.queue, "transfer already expected");
    state.io.queue = q; state.io.mem = m; state.io.host = host; state.io.offset = off;
    state.io.length = len; state.io.direction = direction; state.io.status = status;
}

static cl_int transfer(cl_command_queue q, cl_mem m, cl_bool block, size_t off, size_t len,
                       const void *host, cl_uint count, const cl_event *list, cl_event *ev, unsigned direction)
{
    check(state.io.queue != NULL, "unexpected enqueue (local rejection bypassed)");
    check(q == state.io.queue && m == state.io.mem && q->refs && m->refs &&
          q->parent == m->parent && live(m->parent), "wrong transfer handle/context");
    check(direction == state.io.direction, "wrong transfer operation");
    check(block == CL_TRUE, "not a blocking transfer");
    check(!count && !list && !ev, "non-null event arguments");
    check(off == state.io.offset && len == state.io.length, "wrong transfer offset/length");
    check(host == state.io.host, "wrong host address (or copy)");
    check(off <= sizeof m->bytes && len <= sizeof m->bytes - off &&
          off <= m->size && len <= m->size - off, "fixture storage bounds");
    if (state.rendezvous) {
        check(pthread_mutex_lock(&mutex) == 0, "enqueue rendezvous lock");
        ++waiting;
        if (waiting == 2) check(pthread_cond_signal(&arrived) == 0, "enqueue rendezvous signal");
        while (waiting < 2) check(pthread_cond_wait(&arrived, &mutex) == 0, "enqueue rendezvous wait");
        check(pthread_mutex_unlock(&mutex) == 0, "enqueue rendezvous unlock");
        state.rendezvous = 0;
    }
    state.io.queue = NULL;
    return state.io.status;
}

cl_int CL_API_CALL __wrap_clEnqueueWriteBuffer(cl_command_queue q, cl_mem m, cl_bool block, size_t off,
                                              size_t len, const void *host, cl_uint count,
                                              const cl_event *list, cl_event *ev)
{
    cl_int status = transfer(q, m, block, off, len, host, count, list, ev, 1);
    if (status == CL_SUCCESS) memcpy(m->bytes + off, host, len);
    return status;
}

cl_int CL_API_CALL __wrap_clEnqueueReadBuffer(cl_command_queue q, cl_mem m, cl_bool block, size_t off,
                                             size_t len, void *host, cl_uint count, const cl_event *list, cl_event *ev)
{
    cl_int status = transfer(q, m, block, off, len, host, count, list, ev, 2);
    if (status == CL_SUCCESS) memcpy(host, m->bytes + off, len);
    else *(unsigned char *)host = 0x35; /* failed reads can change destination */
    return status;
}