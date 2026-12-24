/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WRAP(name) extern __typeof__(name) __wrap_##name
WRAP(clCreateContext); WRAP(clRetainContext); WRAP(clReleaseContext);
WRAP(clCreateCommandQueue); WRAP(clReleaseCommandQueue); WRAP(clCreateBuffer); WRAP(clReleaseMemObject);
WRAP(clCreateProgramWithSource); WRAP(clRetainProgram); WRAP(clReleaseProgram);
WRAP(clBuildProgram); WRAP(clGetProgramInfo); WRAP(clGetProgramBuildInfo);
WRAP(clGetDeviceInfo);
#undef WRAP

static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { int tag; } devices[4];
static struct _cl_context {
    cl_uint refs, attachments, count;
    cl_device_id ids[3];
} contexts[16];
static struct _cl_program {
    cl_context parent;
    cl_uint refs, expected_count;
    cl_device_id expected_ids[3];
    cl_build_status states[3];
    const char *logs[3], *options[3], *expected_options;
    cl_int build_code;
    unsigned release_error, meta, text, text_step, overlap;
} programs[24], contradiction;
static struct _cl_command_queue { cl_context parent; } queue;
static struct _cl_mem { cl_context parent; } mem;
static unsigned next_context, next_program, create_mode;
static const void *expected_source;
static size_t expected_length;
static int expect_create;
enum { CREATE, RELEASE, BUILD, INFO, BUILD_INFO, RETAIN, PARENT, KINDS };
static unsigned parent_of[4] = {4, 4, 4, 4}; /* 4: a root device */
static cl_int parent_code;
static atomic_uint calls[KINDS];
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
static unsigned arrivals[2];
static void *first_buffer;

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "program mock: %s\n", message); exit(1); }
}

cl_platform_id fixture_platform(void) { return &platform; }
cl_device_id fixture_device(unsigned i) { check(i < 4, "bad device index"); return &devices[i]; }
unsigned fixture_calls(unsigned i) { check(i < KINDS, "bad call category"); return atomic_load(&calls[i]); }
unsigned fixture_attachments(cl_context ctx) { return ctx->attachments; }
unsigned fixture_context_refs(cl_context ctx) { return ctx->refs; }
unsigned fixture_program_refs(cl_program p) { return p->refs; }
void fixture_expect_source(const void *bytes, size_t length, unsigned mode)
{
    check(!expect_create, "unconsumed source expectation");
    expected_source = bytes; expected_length = length; create_mode = mode; expect_create = 1;
}
void fixture_release_error(cl_program p) { p->release_error = 1; }
void fixture_meta(cl_program p, unsigned mode) { p->meta = mode; }
void fixture_text(cl_program p, unsigned mode) { p->text = mode; p->text_step = 0; }
void fixture_state(cl_program p, unsigned index, cl_build_status status) { p->states[index] = status; }
void fixture_expect_build(cl_program p, cl_uint count, cl_device_id first, cl_device_id second,
                          const char *options, cl_int code, unsigned overlap)
{
    check(!p->expected_count && count && count <= 2, "invalid build expectation");
    p->expected_count = count; p->expected_ids[0] = first; p->expected_ids[1] = second;
    p->expected_options = options; p->build_code = code; p->overlap = overlap;
}

static void rendezvous(unsigned phase, void *buffer)
{
    check(pthread_mutex_lock(&mutex) == 0, "rendezvous lock");
    if (arrivals[phase]++ == 0) {
        if (phase == 1) first_buffer = buffer;
        while (arrivals[phase] < 2) check(pthread_cond_wait(&cond, &mutex) == 0, "rendezvous wait");
    } else {
        check(arrivals[phase] == 2 && (!phase || (first_buffer && buffer && first_buffer != buffer)),
              "disjoint diagnostic buffers");
        check(pthread_cond_broadcast(&cond) == 0, "rendezvous broadcast");
    }
    check(pthread_mutex_unlock(&mutex) == 0, "rendezvous unlock");
}

void fixture_done(void)
{
    check(!expect_create && arrivals[0] == 2 && arrivals[1] == 2, "incomplete expectations/rendezvous");
    for (unsigned i = 0; i < next_context; ++i)
        check(!contexts[i].refs && !contexts[i].attachments, "native context leak");
    for (unsigned i = 0; i < next_program; ++i)
        check(!programs[i].refs && !programs[i].expected_count, "native program leak or missing build");
}

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *props, cl_uint n,
                                              const cl_device_id *list,
                                              void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
                                              void *data, cl_int *err)
{
    check(next_context < sizeof contexts / sizeof *contexts && n && n <= 3 && list && !notify && !data && err,
          "context creation arguments");
    check(props && props[0] == CL_CONTEXT_PLATFORM && props[1] == (intptr_t)&platform && !props[2],
          "context platform properties");
    cl_context ctx = &contexts[next_context++];
    ctx->refs = 1; ctx->count = n; memcpy(ctx->ids, list, n * sizeof *list);
    *err = CL_SUCCESS;
    return ctx;
}

static int context_live(cl_context ctx) { return ctx && (ctx->refs || ctx->attachments); }
cl_int CL_API_CALL __wrap_clRetainContext(cl_context ctx)
{
    (void)ctx; check(0, "unnecessary parent retain"); return CL_INVALID_OPERATION;
}
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context ctx)
{
    check(context_live(ctx) && ctx->refs, "unexpected context release"); --ctx->refs; return CL_SUCCESS;
}

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context ctx, cl_device_id id,
                                                        cl_command_queue_properties flags, cl_int *err)
{
    check(context_live(ctx) && id == ctx->ids[0] && !flags && err && !queue.parent, "queue attachment");
    queue.parent = ctx; ++ctx->attachments; *err = CL_SUCCESS; return &queue;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    check(q == &queue && context_live(q->parent), "queue release");
    --q->parent->attachments; q->parent = NULL; return CL_SUCCESS;
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context ctx, cl_mem_flags flags, size_t n, void *host, cl_int *err)
{
    check(context_live(ctx) && flags == CL_MEM_READ_WRITE && n == 32 && !host && err && !mem.parent,
          "buffer attachment");
    mem.parent = ctx; ++ctx->attachments; *err = CL_SUCCESS; return &mem;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(m == &mem && context_live(m->parent), "buffer release");
    --m->parent->attachments; m->parent = NULL; return CL_SUCCESS;
}

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context ctx, cl_uint count,
                                                       const char **strings, const size_t *length, cl_int *err)
{
    ++calls[CREATE];
    check(expect_create && context_live(ctx), "unexpected source creation"); expect_create = 0;
    check(count == 1 && strings && (uintptr_t)strings % _Alignof(const char *) == 0, "managed source count/storage");
    check(length && (uintptr_t)length % _Alignof(size_t) == 0 && *length && *length == expected_length,
          "exact source length");
    check(*strings && memcmp(*strings, expected_source, *length) == 0, "exact source bytes");
    check(err && (uintptr_t)err % _Alignof(cl_int) == 0, "managed creation status storage");
    if (create_mode == 1) { *err = CL_SUCCESS; return NULL; }
    if (create_mode == 2) { *err = CL_INVALID_VALUE; return &contradiction; }
    if (create_mode == 3) return &contradiction;
    if (create_mode == 4) { *err = CL_OUT_OF_HOST_MEMORY; return NULL; }
    check(next_program < sizeof programs / sizeof *programs, "program slots exhausted");
    cl_program p = &programs[next_program++];
    p->parent = ctx; ++ctx->attachments; p->refs = 1;
    for (unsigned i = 0; i < 3; ++i) { p->states[i] = CL_BUILD_NONE; p->logs[i] = ""; p->options[i] = ""; }
    *err = CL_SUCCESS; return p;
}

static void live(cl_program p)
{
    check(p && p->refs && context_live(p->parent), "unexpected program identity/lifetime");
}
cl_int CL_API_CALL __wrap_clRetainProgram(cl_program p) { ++calls[RETAIN]; live(p); ++p->refs; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{
    ++calls[RELEASE]; live(p);
    if (p->release_error) { p->release_error = 0; return CL_OUT_OF_RESOURCES; }
    if (--p->refs == 0) --p->parent->attachments;
    return CL_SUCCESS;
}

void fixture_parent(unsigned child, unsigned parent, cl_int code)
{ check(child < 4 && parent <= 4, "parent control"); parent_of[child] = parent; parent_code = code; }
cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id d, cl_device_info name, size_t cap, void *out,
                                          size_t *written)
{
    ++calls[PARENT];
    check(name == CL_DEVICE_PARENT_DEVICE && cap == sizeof(cl_device_id) && out && written, "parent query");
    unsigned i = 0;
    while (i < 4 && d != &devices[i]) ++i;
    check(i < 4, "parent query identity");
    if (parent_code) return parent_code;
    const cl_device_id parent = parent_of[i] == 4 ? NULL : &devices[parent_of[i]];
    memcpy(out, &parent, sizeof parent); *written = sizeof parent;
    return CL_SUCCESS;
}

static unsigned index_of(cl_context ctx, cl_device_id device)
{
    for (unsigned i = 0; i < ctx->count; ++i) if (ctx->ids[i] == device) return i;
    return ctx->count;
}
cl_int CL_API_CALL __wrap_clBuildProgram(cl_program p, cl_uint count, const cl_device_id *ids,
                                        const char *options, void (CL_CALLBACK *notify)(cl_program, void *),
                                        void *data)
{
    ++calls[BUILD]; live(p);
    check(p->expected_count, "unexpected build call");
    check(count == p->expected_count && ids && (uintptr_t)ids % _Alignof(cl_device_id) == 0, "build device count");
    check(!notify && !data, "managed callback/user_data must be null");
    check((options != NULL) == (p->expected_options != NULL), "empty build options representation");
    if (options) {
        size_t n = strlen(p->expected_options);
        check(memcmp(options, p->expected_options, n) == 0 && options[n] == '\0', "exact build options and NUL");
    }
    for (unsigned i = 0; i < count; ++i) {
        check(ids[i] == p->expected_ids[i], "build device identity/order");
        unsigned j = index_of(p->parent, ids[i]);
        for (unsigned d = 0; d < 4; ++d)
            if (ids[i] == &devices[d])
                for (unsigned a = parent_of[d], level = 0; j == p->parent->count && a < 4 && level < 4; ++level) {
                    j = index_of(p->parent, &devices[a]);
                    a = parent_of[a];
                }
        check(j < p->parent->count, "unassociated device forwarded");
        p->options[j] = p->expected_options ? p->expected_options : "";
        p->states[j] = p->build_code ? CL_BUILD_ERROR : CL_BUILD_SUCCESS;
        p->logs[j] = p->build_code ? "first error\nsecond error" : "built\nnotes";
    }
    p->expected_count = 0;
    if (p->overlap) rendezvous(0, NULL);
    return p->build_code;
}

static cl_int reply(size_t cap, void *out, size_t *written, const void *value, size_t len, size_t align)
{
    check(written != NULL, "missing returned size storage");
    if (out) {
        check((uintptr_t)out % align == 0, "unaligned query storage");
        if (cap < len) return CL_INVALID_VALUE;
        memcpy(out, value, len);
    } else check(!cap, "nonzero probe capacity");
    *written = len; return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetProgramInfo(cl_program p, cl_program_info name, size_t cap,
                                          void *out, size_t *written)
{
    ++calls[INFO]; live(p);
    cl_context ctx = p->parent;
    cl_device_id ids[3]; memcpy(ids, ctx->ids, sizeof ids);
    switch (name) {
    case CL_PROGRAM_REFERENCE_COUNT: return reply(cap, out, written, &p->refs, sizeof p->refs, _Alignof(cl_uint));
    case CL_PROGRAM_CONTEXT: return reply(cap, out, written, &ctx, sizeof ctx, _Alignof(cl_context));
    case CL_PROGRAM_NUM_DEVICES:
        if (p->meta == 1) return CL_OUT_OF_RESOURCES;
        return reply(cap, out, written, &ctx->count, sizeof ctx->count, _Alignof(cl_uint));
    case CL_PROGRAM_DEVICES:
        if (p->meta == 2) { *written = 3; return CL_SUCCESS; }
        if (p->meta == 3) ids[0] = NULL;
        if (p->meta == 4) return CL_INVALID_PROGRAM;
        if (p->meta == 5) { *written = sizeof(cl_device_id); return CL_SUCCESS; }
        if (p->meta == 6) ids[1] = ids[0];
        if (p->meta == 7 && out) { *written = cap + 1; return CL_SUCCESS; }
        return reply(cap, out, written, ids, ctx->count * sizeof *ids, _Alignof(cl_device_id));
    default: check(0, "wrong program information selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program p, cl_device_id device, cl_program_build_info name,
                                               size_t cap, void *out, size_t *written)
{
    ++calls[BUILD_INFO]; live(p);
    unsigned i = index_of(p->parent, device);
    if (i == p->parent->count) return CL_INVALID_DEVICE;
    if (name == CL_PROGRAM_BUILD_STATUS) {
        if (p->text == 11) { *written = sizeof(cl_build_status) - 1; return CL_SUCCESS; }
        return reply(cap, out, written, &p->states[i], sizeof p->states[i], _Alignof(cl_build_status));
    }
    if (name == CL_PROGRAM_BUILD_OPTIONS)
        return reply(cap, out, written, p->options[i], strlen(p->options[i]) + 1, 1);
    check(name == CL_PROGRAM_BUILD_LOG, "wrong build information selector");
    if (p->overlap && out) rendezvous(1, out);
    switch (p->text) {
    case 1: /* Growth confirmed by a second probe. */
        if (!p->text_step++) { *written = 2; return CL_SUCCESS; }
        return reply(cap, out, written, "grown", 6, 1);
    case 2: /* Shrink and confirm. */
        if (!p->text_step++) { *written = 11; return CL_SUCCESS; }
        return reply(cap, out, written, "short", 6, 1);
    case 3: if (!out) *written = 4; else *written = cap + 1; return CL_SUCCESS;
    case 4: return reply(cap, out, written, "abc", 3, 1); /* No terminator. */
    case 5: /* Always report growth after a rejected fill. */
        if (out) return CL_INVALID_VALUE;
        *written = ++p->text_step; return CL_SUCCESS;
    case 6: *written = SIZE_MAX; return CL_SUCCESS;
    case 7: return CL_INVALID_PROGRAM;
    case 8: return reply(cap, out, written, "a\0b", 4, 1);
    case 9: *written = 0; return CL_SUCCESS;
    case 10: if (out) return CL_OUT_OF_RESOURCES; *written = 8; return CL_SUCCESS;
    default: return reply(cap, out, written, p->logs[i], strlen(p->logs[i]) + 1, 1);
    }
}