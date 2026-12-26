/* SPDX-License-Identifier: Apache-2.0 */
/* Each image has its own queue and event. Script a single fault per phase.
 * Trace includes every query and reference operation on those three objects. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { W = 9, H = 6, GUARD = 23, STORE = GUARD * 2 + H * (W * 16 + 7) };
static struct _cl_platform_id { int id; } platform;
static struct _cl_device_id { int id; } device;
static struct _cl_context { int refs; } context, foreign;
struct _cl_command_queue { int refs, finished; };
struct _cl_event { int refs; };
struct _cl_mem {
    int refs, pending, unknown;
    cl_image_format format;
    size_t bpp, stride;
    unsigned char bytes[STORE];
    void *ptr;
    cl_command_queue queue;
    struct _cl_event event;
};
static struct _cl_mem images[128];
static struct _cl_command_queue queues[128];
static unsigned nq, nm, fault, pos;
static cl_mem active;
static char trace[256];
static void check(int ok, const char *msg)
{
    if (!ok) { printf("ORACLE: %s\n", msg); exit(41); }
}
static void log_call(char c)
{
    check(pos + 1 < sizeof trace, "call overflow");
    trace[pos++] = c;
    trace[pos] = 0;
}
void script(unsigned f) { fault = f; }
void select_pair(cl_mem m, cl_command_queue q)
{
    check(m && m->refs && q && q->refs, "pair");
    active = m;
    if (!m->queue) m->queue = q;
    check(m->queue == q, "queue identity");
}
void audit(const char *expected, int mem, int queue, int event)
{
    if (strcmp(expected, trace)) printf("expected '%s', got '%s'\n", expected, trace);
    check(!strcmp(expected, trace), "call order");
    check(active->refs == mem && active->queue->refs == queue && active->event.refs == event,
          "reference balance");
    pos = 0;
    trace[0] = 0;
}
static void image_ok(cl_mem m) { check(m == active && m->refs, "image identity"); }
static void queue_ok(cl_command_queue q) { check(q == active->queue && q->refs, "queue identity"); }
static void event_ok(cl_event e) { check(e == &active->event && e->refs, "event identity"); }
static size_t offset(cl_mem m, unsigned x, unsigned y) { return GUARD + y*m->stride + x*m->bpp; }
static unsigned char pixel(cl_mem m, unsigned x, unsigned y, unsigned b)
{ return (unsigned char)(11*x + 29*y + 7*b + (m-images)); }
void verify_pixels(int patched)
{
    unsigned char expected[STORE];
    memset(expected, 0xed, STORE);
    for (unsigned y = 0; y < H; ++y)
        for (unsigned x = 0; x < W; ++x)
            for (unsigned b = 0; b < active->bpp; ++b)
                expected[offset(active,x,y)+b] = patched && x >= 3 && x < 6 && y >= 2 && y < 4
                    ? (unsigned char)(157 + ((y-2)*3 + x-3)*active->bpp + b) : pixel(active,x,y,b);
    check(!memcmp(expected, active->bytes, STORE), "pixels or padding");
}
unsigned image_number(void) { return (unsigned)(active-images); }
cl_int clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *count)
{ if (n && p) *p = &platform; if (count) *count = 1; return 0; }
cl_int clGetDeviceIDs(cl_platform_id p, cl_device_type t, cl_uint n, cl_device_id *d, cl_uint *count)
{
    check(p == &platform && t == CL_DEVICE_TYPE_CPU, "discovery");
    if (n && d) *d = &device;
    if (count) *count = 1;
    return 0;
}
cl_context clCreateContextFromType(const cl_context_properties *p, cl_device_type t,
    void (CL_CALLBACK *cb)(const char *,const void *,size_t,void *), void *u, cl_int *status)
{
    check(p && t == CL_DEVICE_TYPE_CPU && !cb && !u && !context.refs++, "context");
    *status = 0;
    return &context;
}
cl_int clReleaseContext(cl_context c)
{ check(c == &context && --c->refs == 0, "context balance"); return 0; }
cl_command_queue clCreateCommandQueue(cl_context c, cl_device_id d, cl_command_queue_properties p, cl_int *s)
{
    check(c == &context && d == &device && !p && nq < 128, "queue");
    *s = 0;
    queues[nq].refs = 1;
    return &queues[nq++];
}
cl_mem clCreateImage(cl_context c, cl_mem_flags f, const cl_image_format *fmt,
                     const cl_image_desc *desc, void *ptr, cl_int *status)
{
    check(c == &context && f == CL_MEM_READ_WRITE && desc->image_type == CL_MEM_OBJECT_IMAGE2D &&
          desc->image_width == W && desc->image_height == H && !ptr && nm < 128, "creation");
    cl_mem m = &images[nm++];
    m->refs = 1;
    m->format = *fmt;
    m->bpp = fmt->image_channel_order == CL_R ? 1 : fmt->image_channel_data_type == CL_FLOAT ? 16 : 4;
    m->stride = W*m->bpp + 7; /* deliberately odd byte pitch */
    memset(m->bytes, 0xed, STORE);
    for (unsigned y = 0; y < H; ++y)
        for (unsigned x = 0; x < W; ++x)
            for (unsigned b = 0; b < m->bpp; ++b) m->bytes[offset(m,x,y)+b] = pixel(m,x,y,b);
    *status = 0;
    return m;
}
#define RETURN_VALUE(v) do { check(size == sizeof(v) && data && written, "query size"); \
    memcpy(data, &(v), sizeof(v)); *written = sizeof(v); return 0; } while (0)
cl_int clGetImageInfo(cl_mem m, cl_image_info key, size_t size, void *data, size_t *written)
{
    image_ok(m);
    size_t v;
    cl_image_format fmt = m->format;
    switch (key) {
    case CL_IMAGE_FORMAT:
        log_call('f');
        if (fault == 31) fmt.image_channel_order = CL_BGRA;
        if (fault == 34) return -341;
        RETURN_VALUE(fmt);
    case CL_IMAGE_ELEMENT_SIZE: log_call('e'); v = m->bpp + (fault == 32); break;
    case CL_IMAGE_WIDTH: log_call('w'); v = W; break;
    case CL_IMAGE_HEIGHT: log_call('h'); v = H; break;
    default: check(0, "image selector"); return -1;
    }
    RETURN_VALUE(v);
}
cl_int clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info key, size_t size, void *data, size_t *written)
{
    queue_ok(q); log_call('c'); check(key == CL_QUEUE_CONTEXT, "queue selector");
    cl_context c = &context;
    RETURN_VALUE(c);
}
cl_int clGetMemObjectInfo(cl_mem m, cl_mem_info key, size_t size, void *data, size_t *written)
{
    image_ok(m); log_call('i'); check(key == CL_MEM_CONTEXT, "memory selector");
    cl_context c = fault == 33 ? &foreign : &context;
    RETURN_VALUE(c);
}
cl_int clRetainMemObject(cl_mem m)
{ image_ok(m); log_call('M'); if (fault == 1) return -101; ++m->refs; return 0; }
cl_int clRetainCommandQueue(cl_command_queue q)
{
    queue_ok(q); log_call('Q'); check(active->refs == 2, "image retain");
    if (fault == 2 || fault == 3) return -102;
    ++q->refs;
    return 0;
}
cl_int clReleaseMemObject(cl_mem m)
{
    image_ok(m); log_call('m');
    check(m->refs > 1 || (!m->ptr && !m->pending && !m->unknown), "premature image release");
    if (fault == 3 || fault == 4) return -103;
    --m->refs;
    return 0;
}
cl_int clReleaseCommandQueue(cl_command_queue q)
{
    queue_ok(q); log_call('q');
    check(q->refs > 1 || (!active->ptr && !active->pending), "premature queue release");
    if (fault == 4 || fault == 6) return -104;
    --q->refs;
    return 0;
}
static unsigned shape, mask;
void expect_map(unsigned geometry, unsigned flags) { shape = geometry; mask = flags; }
void *clEnqueueMapImage(cl_command_queue q, cl_mem m, cl_bool block, cl_map_flags flags,
    const size_t *o, const size_t *r, size_t *row, size_t *slice, cl_uint n,
    const cl_event *wait, cl_event *event, cl_int *code)
{
    static const size_t origins[][3] = {{0,0,0},{2,1,0},{2,5,0}};
    static const size_t extents[][3] = {{W,H,1},{5,4,1},{5,1,1}};
    image_ok(m); queue_ok(q); log_call('A');
    check(m->refs == 2 && q->refs == 2 && !m->ptr, "queue retain");
    check(block == CL_TRUE && flags == mask && row && !slice && !n && !wait && !event && code, "dispatch");
    check(o && !memcmp(o, origins[shape], sizeof origins[0]), "origin");
    check(r && !memcmp(r, extents[shape], sizeof extents[0]), "extent");
    if (fault != 12) *code = fault == 5 || fault == 6 || fault == 11 ? -205 : 0;
    if (fault == 5 || fault == 6) return NULL;
    if (fault >= 10 && fault <= 12) { m->unknown = 1; return fault == 10 ? NULL : m->bytes; }
    m->ptr = m->bytes + offset(m,o[0],o[1]);
    if (fault == 16) m->ptr = (void *)(UINTPTR_MAX - 3);
    if (fault != 13) *row = fault == 14 ? r[0]*m->bpp-1 : fault == 15 ? SIZE_MAX :
                          fault == 17 ? (SIZE_MAX/3 + 1) : m->stride;
    return m->ptr;
}
cl_int clEnqueueUnmapMemObject(cl_command_queue q, cl_mem m, void *ptr, cl_uint n,
                               const cl_event *wait, cl_event *event)
{
    queue_ok(q); image_ok(m); log_call('U');
    check(ptr && m->ptr == ptr && !m->pending, "unmap pointer");
    check(!n && !wait && event && !*event, "unmap arguments");
    if (fault == 20) return -220;
    m->ptr = NULL;
    m->pending = 1;
    q->finished = 0;
    if (fault != 21) *event = &m->event;
    if (fault == 22) return -222;
    if (fault != 21) m->event.refs = 1;
    return 0;
}
cl_int clFinish(cl_command_queue q)
{
    queue_ok(q); log_call('F'); check(active->pending, "finish pending");
    if (fault == 23) return -223;
    q->finished = 1;
    if (!active->event.refs) { active->pending = 0; active->unknown = 1; }
    return 0;
}
cl_int clGetEventInfo(cl_event e, cl_event_info key, size_t size, void *data, size_t *written)
{
    event_ok(e); log_call('S'); check(active->queue->finished, "finish first");
    check(key == CL_EVENT_COMMAND_EXECUTION_STATUS, "event selector");
    if (fault == 24) return -224;
    cl_int value = fault == 25 ? -225 : fault == 26 ? CL_RUNNING : CL_COMPLETE;
    active->pending = 0;
    active->unknown = value != CL_COMPLETE;
    RETURN_VALUE(value);
}
cl_int clReleaseEvent(cl_event e)
{
    event_ok(e); log_call('E'); check(!active->pending, "premature event release");
    if (fault == 4) return -105;
    --e->refs;
    return 0;
}
/* Call the real fixture guards in separate invocations; none may return. */
void control(unsigned which)
{
    cl_event e = NULL;
    switch (which) {
    case 1: active->bytes[GUARD + W*active->bpp] ^= 1; verify_pixels(0); break;
    case 2: clEnqueueUnmapMemObject(active->queue,active,active->bytes,0,NULL,&e); break;
    case 3: clReleaseMemObject(active); break;
    case 4: clReleaseCommandQueue(active->queue); break;
    }
}
