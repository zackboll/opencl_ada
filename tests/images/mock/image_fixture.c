/* SPDX-License-Identifier: Apache-2.0 */
/* Deterministic native model for OPENCL-017 managed images.
 *
 * Every OpenCL call the managed image package and its setup may make is
 * wrapped; any other import fails to link and both legacy constructors abort.
 * The model counts context, queue and image references exactly, stores image
 * pixels so transfers have independently checked byte effects, and accepts a
 * transfer only when an expectation armed by the test matches every forwarded
 * value. Local validation failures therefore surface as "unexpected transfer
 * (local rejection bypassed)" rather than as wrong bytes. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WRAP(name) extern __typeof__(name) __wrap_##name;
WRAP(clGetPlatformIDs) WRAP(clGetDeviceIDs) WRAP(clGetDeviceInfo) WRAP(clCreateContextFromType)
WRAP(clRetainContext) WRAP(clReleaseContext) WRAP(clCreateCommandQueue) WRAP(clRetainCommandQueue)
WRAP(clReleaseCommandQueue) WRAP(clGetCommandQueueInfo) WRAP(clFlush) WRAP(clFinish) WRAP(clRetainMemObject)
WRAP(clReleaseMemObject) WRAP(clGetMemObjectInfo) WRAP(clCreateImage) WRAP(clCreateImage2D) WRAP(clCreateImage3D)
WRAP(clGetSupportedImageFormats) WRAP(clGetImageInfo) WRAP(clEnqueueReadImage) WRAP(clEnqueueWriteImage)
#undef WRAP

enum { SLOTS = 16, STORE = 1024, SCRIPT = 8 };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
struct _cl_context { unsigned refs, images; };
struct _cl_command_queue { cl_context parent; unsigned refs; };
struct _cl_mem {
    cl_context parent; unsigned refs; cl_image_format format; size_t width, height, element;
    unsigned char bytes[STORE];
};

/* One scripted reply of clGetSupportedImageFormats. mode: 0 normal (report
 * count, fill min(count, capacity) entries); 1 failure code; 2 leave the count
 * unwritten; 3 report count but leave entries unwritten; 4 report a count the
 * binding must refuse to store: any following fill call aborts. */
struct reply { unsigned mode; cl_uint count; cl_int code; };

static _Thread_local struct {
    struct _cl_context contexts[SLOTS]; struct _cl_command_queue queues[SLOTS]; struct _cl_mem images[SLOTS];
    unsigned nc, nq, ni;
    cl_bool image_support; cl_int support_code; size_t max_width, max_height;
    struct { cl_context parent; cl_mem_flags flags; cl_image_format format; size_t width, height;
             unsigned mode; cl_int code; size_t element; } create;
    struct reply replies[SCRIPT]; unsigned nreplies, next_reply; cl_mem_flags query_flags;
    cl_mem_object_type query_type; cl_image_format listed[64];
    cl_int release_code; unsigned no_fill, mismatch_served;
    struct { cl_mem item; cl_uint selector; cl_int code; } info;
    size_t element_override; cl_image_format format_override; unsigned format_override_set;
    struct { cl_command_queue queue; cl_mem image; size_t origin[2], region[2], row; void *host; size_t length;
             unsigned direction; cl_int code; } io;
    unsigned rendezvous, transfers;
} s;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static unsigned arrivals, generation;

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "image mock: %s\n", message); fflush(stderr); exit(1); }
}

static int live(cl_context c) { return c && (c->refs || c->images); }

/* --- Scenario control from Ada ------------------------------------------- */
void fixture_device(cl_bool support, cl_int code, size_t width, size_t height)
{ s.image_support = support; s.support_code = code; s.max_width = width; s.max_height = height; }
/* Create modes: 0 success; 1 failure with code; 2 success with null;
 * 3 failure with a handle; 4 status left unwritten. */
void fixture_create(cl_context c, cl_mem_flags flags, cl_channel_order order, cl_channel_type type,
                    size_t width, size_t height, size_t element, unsigned mode, cl_int code)
{
    check(!s.create.parent, "create already expected");
    s.create.parent = c; s.create.flags = flags; s.create.format.image_channel_order = order;
    s.create.format.image_channel_data_type = type; s.create.width = width; s.create.height = height;
    s.create.element = element; s.create.mode = mode; s.create.code = code;
}
void fixture_formats(cl_mem_flags flags, cl_mem_object_type type, const cl_image_format *list, unsigned n)
{
    check(n <= 64, "format list size");
    s.query_flags = flags; s.query_type = type; memcpy(s.listed, list, n * sizeof *list);
}
void fixture_reply(unsigned mode, cl_uint count, cl_int code)
{
    if (s.next_reply == s.nreplies) s.next_reply = s.nreplies = 0;  /* Previous script fully consumed. */
    check(s.nreplies < SCRIPT, "reply script");
    s.replies[s.nreplies].mode = mode; s.replies[s.nreplies].count = count; s.replies[s.nreplies].code = code;
    ++s.nreplies;
}
void fixture_release_failure(cl_int code) { s.release_code = code; }
void fixture_info(cl_mem item, cl_uint selector, cl_int code)
{ s.info.item = item; s.info.selector = selector; s.info.code = code; }
void fixture_element_override(size_t element) { s.element_override = element; }
void fixture_format_override(cl_channel_order order, cl_channel_type type)
{ s.format_override.image_channel_order = order; s.format_override.image_channel_data_type = type;
  s.format_override_set = 1; }
/* Direction: 1 write to the image, 2 read from it. */
void fixture_transfer(cl_command_queue q, cl_mem m, size_t x, size_t y, size_t w, size_t h, size_t row,
                      void *host, size_t length, unsigned direction, cl_int code)
{
    check(!s.io.queue, "transfer already expected");
    s.mismatch_served = 0;
    s.io.queue = q; s.io.image = m; s.io.origin[0] = x; s.io.origin[1] = y; s.io.region[0] = w;
    s.io.region[1] = h; s.io.row = row; s.io.host = host; s.io.length = length; s.io.direction = direction;
    s.io.code = code;
}
void fixture_rendezvous(void) { s.rendezvous = 1; }
unsigned fixture_image_refs(cl_mem m) { return m->refs; }
unsigned fixture_context_refs(cl_context c) { return c->refs; }
unsigned fixture_context_images(cl_context c) { return c->images; }
unsigned fixture_transfers(void) { return s.transfers; }
void fixture_image_bytes(cl_mem m, unsigned char *out, size_t n)
{ check(n <= STORE, "image byte view"); memcpy(out, m->bytes, n); }
void fixture_image_load(cl_mem m, const unsigned char *in, size_t n)
{ check(n <= STORE, "image byte load"); memcpy(m->bytes, in, n); }

void fixture_done(void)
{
    check(!s.create.parent && !s.io.queue && !s.info.item && !s.release_code && !s.element_override &&
          !s.format_override_set && !s.rendezvous && s.next_reply == s.nreplies, "expected operation not called");
    for (unsigned i = 0; i < s.ni; ++i) check(!s.images[i].refs, "leaked image reference");
    for (unsigned i = 0; i < s.nq; ++i) check(!s.queues[i].refs, "leaked queue reference");
    for (unsigned i = 0; i < s.nc; ++i) check(!live(&s.contexts[i]), "leaked context reference or attachment");
    memset(&s, 0, sizeof s);
}

/* --- Native model --------------------------------------------------------- */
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
cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id d, cl_device_info selector, size_t cap, void *data,
                                          size_t *written)
{
    check(d == &device && data && written, "device query");
    if (selector == CL_DEVICE_IMAGE_SUPPORT) {
        if (s.support_code) return s.support_code;
        check(cap == sizeof(cl_bool), "image support storage");
        memcpy(data, &s.image_support, sizeof(cl_bool));
        *written = sizeof(cl_bool);
        return CL_SUCCESS;
    }
    check(selector == CL_DEVICE_IMAGE2D_MAX_WIDTH || selector == CL_DEVICE_IMAGE2D_MAX_HEIGHT, "device selector");
    check(cap == sizeof(size_t), "image dimension storage");
    memcpy(data, selector == CL_DEVICE_IMAGE2D_MAX_WIDTH ? &s.max_width : &s.max_height, sizeof(size_t));
    *written = sizeof(size_t);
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
cl_int CL_API_CALL __wrap_clRetainContext(cl_context c)
{ (void)c; check(0, "unnecessary context retain"); return CL_INVALID_CONTEXT; }
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "context released too often"); --c->refs; return CL_SUCCESS; }

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *status)
{
    check(c && c->refs && d == &device && !flags && status && s.nq < SLOTS, "queue creation arguments");
    cl_command_queue q = &s.queues[s.nq++];
    q->parent = c; q->refs = 1;
    *status = CL_SUCCESS;
    return q;
}
cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{ (void)q; check(0, "unexpected queue retain"); return CL_INVALID_COMMAND_QUEUE; }
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ check(q && q->refs == 1, "unexpected queue release"); q->refs = 0; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q) { (void)q; check(0, "unexpected flush"); return 0; }
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q) { (void)q; check(0, "unexpected finish"); return 0; }
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector, size_t cap,
                                               void *data, size_t *written)
{
    check(q && q->refs && selector == CL_QUEUE_CONTEXT && cap == sizeof(cl_context) && data && written,
          "queue query");
    if (s.info.item == (cl_mem)(void *)q && s.info.selector == selector) {
        cl_int code = s.info.code; s.info.item = NULL; return code;
    }
    memcpy(data, &q->parent, sizeof q->parent);
    *written = sizeof q->parent;
    return CL_SUCCESS;
}

cl_mem CL_API_CALL __wrap_clCreateImage(cl_context c, cl_mem_flags flags, const cl_image_format *format,
                                        const cl_image_desc *desc, void *host, cl_int *errcode)
{
    check(s.create.parent != NULL, "unexpected image creation (local rejection bypassed)");
    check(c == s.create.parent && live(c) && c->refs, "wrong creation context");
    check(flags == s.create.flags, "wrong image creation flags");
    check(format && format->image_channel_order == s.create.format.image_channel_order &&
          format->image_channel_data_type == s.create.format.image_channel_data_type, "wrong channel order or data type");
    check(desc && desc->image_type == CL_MEM_OBJECT_IMAGE2D, "not an ordinary 2D image");
    check(desc->image_width == s.create.width && desc->image_height == s.create.height, "wrong image width/height");
    check(!desc->image_depth && !desc->image_array_size && !desc->image_row_pitch && !desc->image_slice_pitch &&
          !desc->num_mip_levels && !desc->num_samples && !desc->buffer, "unqualified descriptor field");
    check(!host, "host pointer passed to managed creation");
    check(errcode != NULL, "creation status not requested");
    unsigned mode = s.create.mode; cl_int code = s.create.code;
    cl_mem m = NULL;
    if (mode == 0 || mode == 3 || mode == 4) {
        check(s.ni < SLOTS && s.create.width * s.create.height * s.create.element <= STORE, "image slots");
        m = &s.images[s.ni++];
        m->parent = c; m->refs = mode == 0 ? 1 : 0; m->format = *format;
        m->width = s.create.width; m->height = s.create.height; m->element = s.create.element;
        memset(m->bytes, 0x5A, sizeof m->bytes);
        if (mode == 0) ++c->images;
    }
    memset(&s.create, 0, sizeof s.create);
    if (mode == 4) return m;                  /* Status left unwritten. */
    *errcode = mode == 0 || mode == 2 ? CL_SUCCESS : code;
    return mode == 2 ? NULL : m;
}
cl_mem CL_API_CALL __wrap_clCreateImage2D(cl_context c, cl_mem_flags f, const cl_image_format *i, size_t w, size_t h,
                                          size_t r, void *p, cl_int *e)
{ (void)c; (void)f; (void)i; (void)w; (void)h; (void)r; (void)p; (void)e; check(0, "legacy 2D constructor used");
  return NULL; }
cl_mem CL_API_CALL __wrap_clCreateImage3D(cl_context c, cl_mem_flags f, const cl_image_format *i, size_t w, size_t h,
                                          size_t d, size_t r, size_t sp, void *p, cl_int *e)
{ (void)c; (void)f; (void)i; (void)w; (void)h; (void)d; (void)r; (void)sp; (void)p; (void)e;
  check(0, "legacy 3D constructor used"); return NULL; }

cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m) { (void)m; check(0, "unexpected image retain"); return 0; }
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(m && m->refs, "image released too often or never owned");
    if (s.release_code) { cl_int code = s.release_code; s.release_code = 0; return code; }
    if (--m->refs == 0) --m->parent->images;
    return CL_SUCCESS;
}

static cl_int info(cl_mem m, cl_uint selector, size_t cap, void *data, size_t *written, const void *value,
                   size_t width)
{
    if (s.info.item == m && s.info.selector == selector) {
        cl_int code = s.info.code; s.info.item = NULL;
        if (code) return code;
    }
    check(cap == width && data && written, "information query storage");
    memcpy(data, value, width);
    *written = width;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info selector, size_t cap, void *data, size_t *written)
{
    check(m && m->refs, "image query handle");
    if (selector == CL_MEM_CONTEXT) return info(m, selector, cap, data, written, &m->parent, sizeof m->parent);
    check(selector == CL_MEM_REFERENCE_COUNT, "unexpected memory selector");
    cl_uint refs = m->refs;
    return info(m, selector, cap, data, written, &refs, sizeof refs);
}
cl_int CL_API_CALL __wrap_clGetImageInfo(cl_mem m, cl_image_info selector, size_t cap, void *data, size_t *written)
{
    check(m && m->refs, "image query handle");
    switch (selector) {
    case CL_IMAGE_WIDTH: return info(m, selector, cap, data, written, &m->width, sizeof(size_t));
    case CL_IMAGE_HEIGHT: return info(m, selector, cap, data, written, &m->height, sizeof(size_t));
    case CL_IMAGE_ELEMENT_SIZE: {
        size_t element = s.element_override ? s.element_override : m->element;
        s.mismatch_served = s.element_override && s.element_override != m->element;
        s.element_override = 0;
        return info(m, selector, cap, data, written, &element, sizeof element);
    }
    case CL_IMAGE_FORMAT: {
        cl_image_format format = s.format_override_set ? s.format_override : m->format;
        s.format_override_set = 0;
        return info(m, selector, cap, data, written, &format, sizeof format);
    }
    default:
        check(0, "unexpected image selector");
        return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clGetSupportedImageFormats(cl_context c, cl_mem_flags flags, cl_mem_object_type type,
                                                     cl_uint entries, cl_image_format *formats, cl_uint *count)
{
    check(c && live(c) && c->refs, "format query context");
    check(flags == s.query_flags && type == s.query_type, "wrong format query flags/type");
    check(!(formats && s.no_fill), "unbounded format allocation reached native fill");
    check(s.next_reply < s.nreplies, "unexpected format query (retry bound exceeded)");
    check(count != NULL, "format count not requested");
    check((entries == 0) == (formats == NULL), "inconsistent format capacity/storage");
    check(!(formats && s.no_fill), "unbounded format allocation reached native fill");
    struct reply r = s.replies[s.next_reply++];
    s.no_fill = r.mode == 4;
    if (r.mode == 1) return r.code;
    if (r.mode != 2) *count = r.count;
    if (formats && r.mode == 0)
        for (cl_uint i = 0; i < entries && i < r.count; ++i) formats[i] = s.listed[i];
    return CL_SUCCESS;
}

static void rendezvous(void)
{
    if (!s.rendezvous) return;
    check(pthread_mutex_lock(&lock) == 0, "rendezvous lock");
    unsigned current = generation;
    if (++arrivals == 2) { arrivals = 0; ++generation; check(pthread_cond_broadcast(&arrived) == 0, "signal"); }
    while (current == generation) check(pthread_cond_wait(&arrived, &lock) == 0, "rendezvous wait");
    check(pthread_mutex_unlock(&lock) == 0, "rendezvous unlock");
    s.rendezvous = 0;
}

static cl_int transfer(unsigned direction, cl_command_queue q, cl_mem m, cl_bool blocking, const size_t *origin,
                       const size_t *region, size_t row, size_t slice, const void *host, cl_uint count,
                       const cl_event *list, cl_event *event)
{
    /* Conditions that no valid managed request can produce are named first. */
    check(q && m && q->refs && m->refs, "transfer on a released queue or image");
    check(q->parent == m->parent, "context mismatch reached native transfer");
    check(!s.mismatch_served, "transfer after a native element-size mismatch");
    check(s.io.queue != NULL, "unexpected transfer (local rejection bypassed)");
    check(direction == s.io.direction, "wrong transfer direction");
    check(q == s.io.queue && m == s.io.image, "wrong transfer queue/image");
    check(blocking == CL_TRUE, "not a blocking transfer");
    check(origin && region, "null origin/region");
    check(origin[0] == s.io.origin[0] && origin[1] == s.io.origin[1] && origin[2] == 0, "wrong transfer origin");
    check(region[0] == s.io.region[0] && region[1] == s.io.region[1] && region[2] == 1, "wrong transfer region");
    check(row == s.io.row && slice == 0, "wrong transfer pitch");
    check(host == s.io.host, "wrong host pointer");
    check(!count && !list && !event, "non-null event arguments");
    check(origin[0] <= m->width && region[0] <= m->width - origin[0] && origin[1] <= m->height &&
          region[1] <= m->height - origin[1], "out-of-bounds region reached native transfer");
    check(row == region[0] * m->element && row * region[1] == s.io.length, "host length or element size mismatch");
    cl_int code = s.io.code;
    memset(&s.io, 0, sizeof s.io);
    rendezvous();
    ++s.transfers;
    for (size_t y = 0; y < region[1]; ++y) {
        unsigned char *pixels = m->bytes + ((origin[1] + y) * m->width + origin[0]) * m->element;
        unsigned char *bytes = (unsigned char *)host + y * row;
        /* A failed read deliberately scribbles over the destination. */
        if (direction == 1 && code == CL_SUCCESS) memcpy(pixels, bytes, row);
        else if (direction == 2) { if (code == CL_SUCCESS) memcpy(bytes, pixels, row); else memset(bytes, 0xEE, row); }
    }
    return code;
}
cl_int CL_API_CALL __wrap_clEnqueueWriteImage(cl_command_queue q, cl_mem m, cl_bool b, const size_t *o,
                                              const size_t *r, size_t rp, size_t sp, const void *p, cl_uint n,
                                              const cl_event *l, cl_event *e)
{ return transfer(1, q, m, b, o, r, rp, sp, p, n, l, e); }
cl_int CL_API_CALL __wrap_clEnqueueReadImage(cl_command_queue q, cl_mem m, cl_bool b, const size_t *o,
                                             const size_t *r, size_t rp, size_t sp, void *p, cl_uint n,
                                             const cl_event *l, cl_event *e)
{ return transfer(2, q, m, b, o, r, rp, sp, p, n, l, e); }

/* Independent statement of the reviewed managed format policy, from cl.h and
 * the specification's byte layouts, not from the Ada package. Kind is the
 * Managed_Format position. Returns nothing; any difference aborts. */
void fixture_policy(unsigned kind, cl_channel_order order, cl_channel_type type, size_t element)
{
    static const struct { cl_channel_order order; cl_channel_type type; size_t element; } policy[4] = {
        {CL_R, CL_UNSIGNED_INT8, 1}, {CL_RGBA, CL_UNSIGNED_INT8, 4}, {CL_RGBA, CL_UNORM_INT8, 4},
        {CL_RGBA, CL_FLOAT, 4 * sizeof(cl_float)}};
    check(kind < 4, "managed format policy size");
    check(order == policy[kind].order && type == policy[kind].type, "managed format policy differs from cl.h");
    check(element == policy[kind].element, "managed element size differs from the independent layout");
}
