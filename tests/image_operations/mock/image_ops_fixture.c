/* SPDX-License-Identifier: Apache-2.0 */
/* Strict deterministic native model for OPENCL-018 image operations.
 *
 * All 50 direct production imports are wrapped. Anything an image operation
 * or its owners must not call aborts, so a hidden host transfer, map, retain,
 * pattern fill or legacy constructor cannot pass. Every call an operation
 * makes, including any release, is added to a ledger that the test compares. A command is accepted only if
 * it matches the armed expectation, and its effect on the model's bytes is
 * applied only by a successful clFinish. Conditions that no valid managed
 * request can produce are checked independently and named first.
 *
 * Concurrent fills and image copies meet twice. Both callers are first held
 * before either reads an argument, and the live storage they passed must be
 * disjoint. Both are then held until each has inspected its own arguments. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WRAP(name) extern __typeof__(name) __wrap_##name;
WRAP(clGetPlatformIDs) WRAP(clGetDeviceIDs) WRAP(clCreateContextFromType) WRAP(clReleaseContext)
WRAP(clCreateCommandQueue) WRAP(clReleaseCommandQueue) WRAP(clGetCommandQueueInfo) WRAP(clFinish)
WRAP(clCreateImage) WRAP(clCreateBuffer) WRAP(clReleaseMemObject) WRAP(clGetMemObjectInfo)
WRAP(clGetImageInfo) WRAP(clEnqueueCopyImage) WRAP(clEnqueueCopyImageToBuffer)
WRAP(clEnqueueCopyBufferToImage) WRAP(clEnqueueFillImage)
#undef WRAP

enum { SLOTS = 16, STORE = 4096, LEDGER = 64 };
enum { COPY = 1, TO_BUFFER = 2, FROM_BUFFER = 3, FILL = 4 };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
struct _cl_context { unsigned refs, objects; };
struct _cl_command_queue { cl_context parent; unsigned refs; };
struct _cl_mem {
    cl_context parent; unsigned refs, is_image; cl_image_format format; size_t width, height, element, size;
    unsigned char bytes[STORE];
};
struct command {
    unsigned op; cl_command_queue queue; cl_mem source, destination;
    size_t sx, sy, dx, dy, width, height, offset; unsigned char color[16]; cl_int enqueue_code, finish_code;
};

static _Thread_local struct {
    struct _cl_context contexts[SLOTS]; struct _cl_command_queue queues[SLOTS]; struct _cl_mem objects[SLOTS];
    unsigned nc, nq, no;
    struct command expected, pending;
    char ledger[LEDGER]; unsigned length;
    struct { const void *item; cl_uint selector; cl_int code; } info;
    size_t element_override; const void *element_item;
    cl_image_format format_override; const void *format_item;
    unsigned mismatch_served, rendezvous, commands, watching, allocations;
} s;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static unsigned arrivals, generation, comparisons;

/* Storage one caller handed to a command: its address and extent only. */
struct span { const void *base; size_t size; int color; };
enum { SPANS = 3 };
static struct { unsigned op; struct span spans[SPANS]; } callers[2];

/* _Exit, because two concurrent callers may fail at once and exit() must not
 * be entered twice. */
static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "image operation mock: %s\n", message); fflush(NULL); _Exit(1); }
}

static void note(char call)
{
    check(s.length + 1 < LEDGER, "native call ledger overflow (retry or loop)");
    s.ledger[s.length++] = call;
}

/* --- Ada heap instrumentation: operations must not allocate -------------- */
void *__real___gnat_malloc(size_t);
void *__wrap___gnat_malloc(size_t size)
{
    if (s.watching) ++s.allocations;
    return __real___gnat_malloc(size);
}

/* --- Scenario control from Ada ------------------------------------------- */
void ops_expect(unsigned op, cl_command_queue queue, cl_mem source, cl_mem destination, size_t sx, size_t sy,
                size_t dx, size_t dy, size_t width, size_t height, size_t offset, const void *color,
                cl_int enqueue_code, cl_int finish_code)
{
    check(!s.expected.op, "command already expected");
    s.expected = (struct command){.op = op, .queue = queue, .source = source, .destination = destination,
        .sx = sx, .sy = sy, .dx = dx, .dy = dy, .width = width, .height = height, .offset = offset,
        .enqueue_code = enqueue_code, .finish_code = finish_code};
    if (color) memcpy(s.expected.color, color, sizeof s.expected.color);
}
void ops_begin(void) { s.length = 0; s.allocations = 0; s.mismatch_served = 0; s.watching = 1; }
void ops_end(char *out, size_t capacity)
{
    s.watching = 0;
    check(!s.allocations, "host allocation inside an image operation");
    check(s.length < capacity, "ledger storage");
    memset(out, ' ', capacity);
    memcpy(out, s.ledger, s.length);
}
void ops_fail_info(const void *item, cl_uint selector, cl_int code)
{ s.info.item = item; s.info.selector = selector; s.info.code = code; }
void ops_override_element(cl_mem item, size_t element) { s.element_item = item; s.element_override = element; }
void ops_override_format(cl_mem item, cl_channel_order order, cl_channel_type type)
{ s.format_item = item; s.format_override = (cl_image_format){order, type}; }
void ops_rendezvous(void) { s.rendezvous = 1; }
unsigned ops_disjoint_meetings(void)
{
    check(pthread_mutex_lock(&lock) == 0, "rendezvous lock");
    unsigned count = comparisons;
    check(pthread_mutex_unlock(&lock) == 0, "rendezvous unlock");
    return count;
}
/* A failed worker must not leave its peer held in a rendezvous. */
void ops_abandon(void) { check(0, "concurrent worker failed"); }
unsigned ops_commands(void) { return s.commands; }
unsigned ops_pending(void) { return s.pending.op != 0; }
void ops_load(cl_mem m, const unsigned char *in, size_t n)
{ check(n == m->size, "byte load length"); memcpy(m->bytes, in, n); }
void ops_bytes(cl_mem m, unsigned char *out, size_t n)
{ check(n == m->size, "byte view length"); memcpy(out, m->bytes, n); }

void ops_done(void)
{
    check(!s.expected.op && !s.info.item && !s.element_item && !s.format_item && !s.rendezvous,
          "expected operation not called");
    check(!s.pending.op, "accepted command never finished");
    for (unsigned i = 0; i < s.no; ++i) check(!s.objects[i].refs, "leaked memory reference");
    for (unsigned i = 0; i < s.nq; ++i) check(!s.queues[i].refs, "leaked queue reference");
    for (unsigned i = 0; i < s.nc; ++i)
        check(!s.contexts[i].refs && !s.contexts[i].objects, "leaked context reference or attachment");
    memset(&s, 0, sizeof s);
}

/* --- Native object model -------------------------------------------------- */
cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *total)
{ if (n && p) *p = &platform; if (total) *total = 1; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *d,
                                         cl_uint *total)
{
    check(p == &platform && kind == CL_DEVICE_TYPE_CPU, "device discovery selector");
    if (n && d) *d = &device;
    if (total) *total = 1;
    return CL_SUCCESS;
}
cl_context CL_API_CALL __wrap_clCreateContextFromType(const cl_context_properties *p, cl_device_type kind,
    void (CL_CALLBACK *callback)(const char *, const void *, size_t, void *), void *user, cl_int *status)
{
    (void)p; (void)kind; (void)callback; (void)user;
    check(s.nc < SLOTS && status, "context slots");
    cl_context c = &s.contexts[s.nc++];
    c->refs = 1;
    *status = CL_SUCCESS;
    return c;
}
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "context released too often"); if (s.watching) note('R'); --c->refs; return CL_SUCCESS; }
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *status)
{
    check(c && c->refs && d == &device && !flags && status && s.nq < SLOTS, "queue creation arguments");
    cl_command_queue q = &s.queues[s.nq++];
    q->parent = c; q->refs = 1;
    *status = CL_SUCCESS;
    return q;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ check(q && q->refs == 1, "unexpected queue release"); if (s.watching) note('R'); q->refs = 0; return CL_SUCCESS; }

static cl_int info(const void *item, cl_uint selector, size_t cap, void *data, size_t *written, const void *value,
                   size_t width)
{
    if (s.info.item == item && s.info.selector == selector) {
        cl_int code = s.info.code; s.info.item = NULL;
        return code;
    }
    check(cap == width && data && written, "information query storage");
    memcpy(data, value, width);
    *written = width;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector, size_t cap,
                                               void *data, size_t *written)
{
    check(q && q->refs && selector == CL_QUEUE_CONTEXT, "queue query");
    note('Q');
    return info(q, selector, cap, data, written, &q->parent, sizeof q->parent);
}
static cl_mem object(cl_context c)
{
    check(c && c->refs && s.no < SLOTS, "memory object slots");
    cl_mem m = &s.objects[s.no++];
    m->parent = c; m->refs = 1; ++c->objects;
    memset(m->bytes, 0x5A, sizeof m->bytes);
    return m;
}
cl_mem CL_API_CALL __wrap_clCreateImage(cl_context c, cl_mem_flags flags, const cl_image_format *format,
                                        const cl_image_desc *desc, void *host, cl_int *errcode)
{
    check(flags == CL_MEM_READ_WRITE && format && desc && !host && errcode, "image creation arguments");
    check(desc->image_type == CL_MEM_OBJECT_IMAGE2D, "not an ordinary 2D image");
    cl_mem m = object(c);
    m->is_image = 1; m->format = *format; m->width = desc->image_width; m->height = desc->image_height;
    size_t channels = format->image_channel_order == CL_R ? 1 : 4;
    m->element = channels * (format->image_channel_data_type == CL_FLOAT ? 4 : 1);
    m->size = m->width * m->height * m->element;
    check(m->size <= STORE, "image model storage");
    *errcode = CL_SUCCESS;
    return m;
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t size, void *host, cl_int *errcode)
{
    check(flags == CL_MEM_READ_WRITE && size && size <= STORE && !host && errcode, "buffer creation arguments");
    cl_mem m = object(c);
    m->size = size;
    *errcode = CL_SUCCESS;
    return m;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(m && m->refs, "memory released too often or never owned");
    if (s.watching) note('R');
    if (--m->refs == 0) --m->parent->objects;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info selector, size_t cap, void *data, size_t *written)
{
    check(m && m->refs, "memory query handle");
    if (selector == CL_MEM_CONTEXT) {
        note(m->is_image ? 'I' : 'B');
        return info(m, selector, cap, data, written, &m->parent, sizeof m->parent);
    }
    check(selector == CL_MEM_SIZE && !m->is_image, "unexpected memory selector");
    note('S');
    return info(m, selector, cap, data, written, &m->size, sizeof m->size);
}
cl_int CL_API_CALL __wrap_clGetImageInfo(cl_mem m, cl_image_info selector, size_t cap, void *data, size_t *written)
{
    check(m && m->refs && m->is_image, "image query handle");
    switch (selector) {
    case CL_IMAGE_WIDTH: note('W'); return info(m, selector, cap, data, written, &m->width, sizeof(size_t));
    case CL_IMAGE_HEIGHT: note('H'); return info(m, selector, cap, data, written, &m->height, sizeof(size_t));
    case CL_IMAGE_ELEMENT_SIZE: {
        size_t element = m->element;
        note('E');
        if (s.element_item == m) { element = s.element_override; s.element_item = NULL; s.mismatch_served = 1; }
        return info(m, selector, cap, data, written, &element, sizeof element);
    }
    case CL_IMAGE_FORMAT: {
        cl_image_format format = m->format;
        note('F');
        if (s.format_item == m) { format = s.format_override; s.format_item = NULL; }
        return info(m, selector, cap, data, written, &format, sizeof format);
    }
    default:
        check(0, "unexpected image selector");
        return CL_INVALID_VALUE;
    }
}

/* --- Commands ------------------------------------------------------------- */
/* Two-caller barrier, entered with the lock held. The last to arrive runs
 * `last` while the first is still held. */
static void meet(void (*last)(void))
{
    unsigned current = generation;
    if (++arrivals == 2) {
        if (last) last();
        arrivals = 0;
        ++generation;
        check(pthread_cond_broadcast(&arrived) == 0, "signal");
    }
    while (current == generation) check(pthread_cond_wait(&arrived, &lock) == 0, "rendezvous wait");
}

/* Both callers are still inside their commands, so every published range is
 * live at once and no two of them, one from each caller, may intersect. */
static void compare_storage(void)
{
    check(callers[0].op == callers[1].op, "concurrent callers met inside different commands");
    for (unsigned i = 0; i < SPANS; ++i)
        for (unsigned j = 0; j < SPANS; ++j) {
            const struct span a = callers[0].spans[i], b = callers[1].spans[j];
            if ((uintptr_t)a.base >= (uintptr_t)b.base + b.size || (uintptr_t)b.base >= (uintptr_t)a.base + a.size)
                continue;
            check(!a.color && !b.color, "concurrent fill callers share fill color storage");
            check(callers[0].op != FILL, "concurrent fill callers share native geometry storage");
            check(0, "concurrent copy callers share native geometry storage");
        }
    ++comparisons;
}

/* First meeting, before either caller reads any argument contents. */
static void enter(unsigned op, const struct span spans[SPANS])
{
    if (!s.rendezvous) return;
    for (unsigned i = 0; i < SPANS; ++i) check(spans[i].base != NULL, "concurrent argument missing");
    check(pthread_mutex_lock(&lock) == 0, "rendezvous lock");
    callers[arrivals].op = op;
    memcpy(callers[arrivals].spans, spans, sizeof callers[arrivals].spans);
    meet(compare_storage);
    check(pthread_mutex_unlock(&lock) == 0, "rendezvous unlock");
}

/* Second meeting, after each caller has inspected all of its arguments. */
static void leave(void)
{
    if (!s.rendezvous) return;
    check(pthread_mutex_lock(&lock) == 0, "rendezvous lock");
    meet(NULL);
    check(pthread_mutex_unlock(&lock) == 0, "rendezvous unlock");
    s.rendezvous = 0;
}

static int inside(cl_mem m, const size_t *origin, const size_t *region)
{
    return origin[0] <= m->width && region[0] <= m->width - origin[0] && origin[1] <= m->height &&
           region[1] <= m->height - origin[1] && !origin[2] && region[2] == 1;
}

/* Common to all four commands: the invariants no valid request can break,
 * then the armed expectation. */
static void admit(unsigned op, cl_command_queue q, cl_mem source, cl_mem destination, cl_uint count,
                  const cl_event *list, cl_event *event)
{
    check(q && q->refs && destination && destination->refs && (!source || source->refs),
          "command on a released queue or object");
    check(q->parent == destination->parent && (!source || q->parent == source->parent),
          "context mismatch reached native command");
    check(!s.mismatch_served, "command after a native element-size mismatch");
    check(!s.pending.op, "command resubmitted before completion");
    check(!count && !list && !event, "non-null event arguments");
    /* Identity is checked before geometry, so a swap is named as a swap. */
    if (s.expected.op) {
        check(s.expected.op == op, "wrong native command");
        check(q == s.expected.queue, "wrong command queue");
        check(source == s.expected.source && destination == s.expected.destination,
              "wrong source/destination handles");
    }
}

static cl_int accept(unsigned op)
{
    const struct command e = s.expected;
    check(e.op == op, "unexpected command (local rejection bypassed)");
    leave();
    ++s.commands;
    note(" CTUL"[op]);
    s.expected.op = 0;
    if (e.enqueue_code == CL_SUCCESS) s.pending = e;
    return e.enqueue_code;
}

cl_int CL_API_CALL __wrap_clEnqueueCopyImage(cl_command_queue q, cl_mem source, cl_mem destination,
    const size_t *from, const size_t *to, const size_t *region, cl_uint count, const cl_event *list, cl_event *event)
{
    const struct span spans[SPANS] = {{from, 3 * sizeof *from, 0}, {to, 3 * sizeof *to, 0},
                                      {region, 3 * sizeof *region, 0}};
    enter(COPY, spans);
    admit(COPY, q, source, destination, count, list, event);
    check(source && source->is_image && destination->is_image && from && to && region, "copy image operands");
    if (s.expected.op == COPY) {
        check(from[0] == s.expected.sx && from[1] == s.expected.sy, "wrong source origin");
        check(to[0] == s.expected.dx && to[1] == s.expected.dy, "wrong destination origin");
        check(region[0] == s.expected.width && region[1] == s.expected.height, "wrong region");
    }
    check(source->format.image_channel_order == destination->format.image_channel_order &&
          source->format.image_channel_data_type == destination->format.image_channel_data_type,
          "format mismatch reached native command");
    check(inside(source, from, region) && inside(destination, to, region),
          "out-of-bounds region reached native command");
    check(source != destination || from[0] >= to[0] + region[0] || to[0] >= from[0] + region[0] ||
          from[1] >= to[1] + region[1] || to[1] >= from[1] + region[1], "overlapping copy reached native command");
    return accept(COPY);
}

cl_int CL_API_CALL __wrap_clEnqueueCopyImageToBuffer(cl_command_queue q, cl_mem source, cl_mem destination,
    const size_t *from, const size_t *region, size_t offset, cl_uint count, const cl_event *list, cl_event *event)
{
    admit(TO_BUFFER, q, source, destination, count, list, event);
    check(source && source->is_image && !destination->is_image && from && region, "wrong source/destination handles");
    if (s.expected.op == TO_BUFFER) {
        check(from[0] == s.expected.sx && from[1] == s.expected.sy, "wrong source origin");
        check(region[0] == s.expected.width && region[1] == s.expected.height, "wrong region");
        check(offset == s.expected.offset, "wrong buffer offset");
    }
    check(inside(source, from, region), "out-of-bounds region reached native command");
    check(offset <= destination->size && region[0] * region[1] * source->element <= destination->size - offset,
          "buffer range out of bounds reached native command");
    return accept(TO_BUFFER);
}

cl_int CL_API_CALL __wrap_clEnqueueCopyBufferToImage(cl_command_queue q, cl_mem source, cl_mem destination,
    size_t offset, const size_t *to, const size_t *region, cl_uint count, const cl_event *list, cl_event *event)
{
    admit(FROM_BUFFER, q, source, destination, count, list, event);
    check(source && !source->is_image && destination->is_image && to && region, "wrong source/destination handles");
    if (s.expected.op == FROM_BUFFER) {
        check(to[0] == s.expected.dx && to[1] == s.expected.dy, "wrong destination origin");
        check(region[0] == s.expected.width && region[1] == s.expected.height, "wrong region");
        check(offset == s.expected.offset, "wrong buffer offset");
    }
    check(inside(destination, to, region), "out-of-bounds region reached native command");
    check(offset <= source->size && region[0] * region[1] * destination->element <= source->size - offset,
          "buffer range out of bounds reached native command");
    return accept(FROM_BUFFER);
}

cl_int CL_API_CALL __wrap_clEnqueueFillImage(cl_command_queue q, cl_mem destination, const void *color,
    const size_t *to, const size_t *region, cl_uint count, const cl_event *list, cl_event *event)
{
    const struct span spans[SPANS] = {{color, sizeof(cl_uint4), 1}, {to, 3 * sizeof *to, 0},
                                      {region, 3 * sizeof *region, 0}};
    enter(FILL, spans);
    admit(FILL, q, NULL, destination, count, list, event);
    check(destination->is_image && color && to && region, "fill operands");
    if (s.expected.op == FILL) {
        check(to[0] == s.expected.dx && to[1] == s.expected.dy, "wrong destination origin");
        check(region[0] == s.expected.width && region[1] == s.expected.height, "wrong region");
        if (memcmp(color, s.expected.color, 16)) {
            unsigned found = 0;
            for (unsigned i = 0; i < 4; ++i)
                for (unsigned j = 0; j < 4; ++j)
                    if (!memcmp((const char *)color + 4 * i, s.expected.color + 4 * j, 4)) { ++found; break; }
            check(found != 4, "wrong fill color component order");
            check(0, "wrong fill color representation");
        }
        memcpy(s.expected.color, color, 16);
    }
    check(!((uintptr_t)color % _Alignof(cl_float4)), "fill color alignment");
    check(inside(destination, to, region), "out-of-bounds region reached native command");
    return accept(FILL);
}

/* Independent effect of one completed command on the model bytes. */
static unsigned char *pixel(cl_mem m, size_t x, size_t y) { return m->bytes + (y * m->width + x) * m->element; }

static void apply(const struct command *c)
{
    cl_mem from = c->source, to = c->destination;
    unsigned char staged[STORE];
    if (c->op == COPY) {
        const size_t row = c->width * from->element;
        for (size_t y = 0; y < c->height; ++y) memcpy(staged + y * row, pixel(from, c->sx, c->sy + y), row);
        for (size_t y = 0; y < c->height; ++y) memcpy(pixel(to, c->dx, c->dy + y), staged + y * row, row);
    } else if (c->op == TO_BUFFER) {
        const size_t row = c->width * from->element;
        for (size_t y = 0; y < c->height; ++y)
            memcpy(to->bytes + c->offset + y * row, pixel(from, c->sx, c->sy + y), row);
    } else if (c->op == FROM_BUFFER) {
        const size_t row = c->width * to->element;
        for (size_t y = 0; y < c->height; ++y)
            memcpy(pixel(to, c->dx, c->dy + y), from->bytes + c->offset + y * row, row);
    } else {
        unsigned char value[16];
        if (to->format.image_channel_data_type == CL_FLOAT) {
            memcpy(value, c->color, 16);
        } else if (to->format.image_channel_data_type == CL_UNSIGNED_INT8) {
            cl_uint in[4];
            memcpy(in, c->color, 16);
            for (unsigned i = 0; i < 4; ++i) value[i] = (unsigned char)in[i];
        } else {
            cl_float in[4];
            memcpy(in, c->color, 16);
            for (unsigned i = 0; i < 4; ++i)
                value[i] = (unsigned char)lrintf(fminf(fmaxf(in[i] * 255.0f, 0.0f), 255.0f));
        }
        for (size_t y = 0; y < c->height; ++y)
            for (size_t x = 0; x < c->width; ++x) memcpy(pixel(to, c->dx + x, c->dy + y), value, to->element);
    }
}

cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{
    check(q && q->refs, "finish on a released queue");
    check(s.pending.op && s.pending.queue == q, "finish without an accepted command");
    note('N');
    if (s.pending.finish_code != CL_SUCCESS) {
        cl_int code = s.pending.finish_code;
        s.pending.finish_code = CL_SUCCESS;  /* A later synchronization succeeds. */
        return code;
    }
    apply(&s.pending);
    memset(&s.pending, 0, sizeof s.pending);
    return CL_SUCCESS;
}

/* --- Forbidden imports ----------------------------------------------------- */
#define FORBID(name) long __wrap_##name(void); \
    long __wrap_##name(void) { check(0, "unexpected native call: " #name); return 0; }
FORBID(clBuildProgram) FORBID(clCreateContext) FORBID(clCreateKernel) FORBID(clCreateProgramWithSource)
FORBID(clCompileProgram)
FORBID(clLinkProgram)
FORBID(clGetKernelArgInfo)
FORBID(clCreateProgramWithBinary)
FORBID(clEnqueueBarrierWithWaitList) FORBID(clEnqueueCopyBuffer) FORBID(clEnqueueFillBuffer)
FORBID(clEnqueueMapBuffer) FORBID(clEnqueueMarkerWithWaitList) FORBID(clEnqueueNDRangeKernel)
FORBID(clEnqueueReadBuffer) FORBID(clEnqueueReadImage) FORBID(clEnqueueUnmapMemObject)
FORBID(clEnqueueWriteBuffer) FORBID(clEnqueueWriteImage) FORBID(clFlush) FORBID(clGetContextInfo)
FORBID(clGetDeviceInfo) FORBID(clGetEventInfo) FORBID(clGetEventProfilingInfo) FORBID(clGetKernelInfo)
FORBID(clGetKernelWorkGroupInfo) FORBID(clGetPlatformInfo) FORBID(clGetProgramBuildInfo)
FORBID(clGetProgramInfo) FORBID(clGetSupportedImageFormats) FORBID(clReleaseEvent) FORBID(clReleaseKernel)
FORBID(clReleaseProgram) FORBID(clRetainCommandQueue) FORBID(clRetainContext) FORBID(clRetainEvent)
FORBID(clRetainKernel) FORBID(clRetainMemObject) FORBID(clRetainProgram) FORBID(clSetKernelArg)
FORBID(clWaitForEvents) FORBID(clCreateImage2D) FORBID(clCreateImage3D)
FORBID(clCreateSampler) FORBID(clRetainSampler) FORBID(clReleaseSampler) FORBID(clGetSamplerInfo)
FORBID(clCreateUserEvent) FORBID(clSetUserEventStatus)
FORBID(clCreateSubDevices) FORBID(clRetainDevice) FORBID(clReleaseDevice)
