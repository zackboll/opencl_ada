/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(c, text) do { if (!(c)) { fputs("argument mock: " text "\n", stderr); abort(); } } while (0)
enum { UNSET, SCALAR, BUFFER, LOCAL };
static struct _cl_platform_id { int id; } platform;
static struct _cl_device_id { int id; } device;
static struct _cl_context { unsigned refs, programs, buffers; } contexts[12];
static struct _cl_program { unsigned refs, kernels; cl_context context; } programs[12];
static struct _cl_mem { unsigned refs, releases, fail_release; cl_int fail_retain, fail_info; cl_context context; } buffers[32];
struct slot { cl_uint index; unsigned kind; size_t size; union { cl_mem mem; unsigned char bytes[8]; } data; };
struct expectation {
    unsigned kind, align, unset, overlap;
    cl_uint index;
    size_t size;
    uint64_t bits;
    cl_mem memory;
    cl_int code;
};
static struct _cl_kernel {
    unsigned refs, calls, releases, fail_release;
    cl_uint count;
    cl_int fail_info;
    cl_program program;
    struct slot slots[16];
    struct expectation expect;
} kernels[24];
static unsigned nc, np, nm, nk;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static const void *first_data;
static cl_kernel first_kernel;
static unsigned generation;

cl_device_id a_device(void) { return &device; }
unsigned a_refs(cl_mem m) { CHECK(m, "buffer identity"); return m->refs; }
unsigned a_mem_releases(cl_mem m) { return m->releases; }
unsigned a_calls(cl_kernel k) { return k->calls; }
unsigned a_releases(cl_kernel k) { return k->releases; }
unsigned a_kernel_refs(cl_kernel k) { return k->refs; }
unsigned a_overlaps(void) { return generation; }
void a_count(cl_kernel k, cl_uint count) { k->count = count; }
void a_fail_kernel(cl_kernel k) { k->fail_release = 1; }
void a_fail_release(cl_mem m, unsigned attempts) { m->fail_release = attempts; }
void a_fail_retain(cl_mem m) { m->fail_retain = CL_OUT_OF_RESOURCES; }
void a_fail_info(cl_mem m) { m->fail_info = CL_OUT_OF_HOST_MEMORY; }
void a_fail_kernel_info(cl_kernel k) { k->fail_info = CL_OUT_OF_HOST_MEMORY; }

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *total)
{ if (n && p) *p = &platform; if (total) *total = 1; return CL_SUCCESS; }

void a_expect(cl_kernel k, unsigned kind, cl_uint index, size_t size, unsigned align, uint64_t bits,
              cl_mem memory, cl_int code, unsigned unset, unsigned overlap)
{
    CHECK(k && k->refs && !k->expect.kind && kind, "expectation not consumed");
    k->expect = (struct expectation){kind, align, unset, overlap, index, size, bits, memory, code};
}

static struct slot *slot(cl_kernel k, cl_uint index)
{
    struct slot *unused = NULL;
    for (unsigned i = 0; i < sizeof k->slots / sizeof k->slots[0]; ++i) {
        if (k->slots[i].kind && k->slots[i].index == index) return &k->slots[i];
        if (!k->slots[i].kind && !unused) unused = &k->slots[i];
    }
    CHECK(unused, "fixture slots exhausted");
    return unused;
}

unsigned a_slot(cl_kernel k, cl_uint index) { return slot(k, index)->kind; }
cl_mem a_slot_buffer(cl_kernel k, cl_uint index)
{
    CHECK(k && k->refs, "live kernel for slot inspection");
    struct slot *s = slot(k, index);
    return s->kind == BUFFER ? s->data.mem : NULL;
}

static void rendezvous(cl_kernel k, const void *data)
{
    CHECK(!pthread_mutex_lock(&lock), "rendezvous lock");
    if (!first_kernel) {
        unsigned current = generation;
        first_kernel = k;
        first_data = data;
        do { CHECK(!pthread_cond_wait(&cv, &lock), "rendezvous wait"); } while (current == generation);
    } else {
        CHECK(k != first_kernel && (!data || data != first_data), "overlap requires independent argument storage");
        first_kernel = NULL;
        ++generation;
        CHECK(!pthread_cond_broadcast(&cv), "rendezvous broadcast");
    }
    CHECK(!pthread_mutex_unlock(&lock), "rendezvous unlock");
}

cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel k, cl_uint index, size_t n, const void *value)
{
    CHECK(k && k->refs && k->expect.kind, "unexpected assignment or kernel identity");
    struct expectation e = k->expect;
    k->expect.kind = 0;
    ++k->calls;
    CHECK(index == e.index && index < k->count, "exact argument index");
    CHECK(n == e.size, "exact argument size");
    struct slot *s = slot(k, index);
    CHECK(s->kind != BUFFER || s->data.mem->refs > 0, "premature previous buffer release");
    if (e.overlap) rendezvous(k, value);
    if (e.kind == LOCAL) {
        CHECK(!value && n, "local argument must use null storage");
    } else {
        CHECK(value && (uintptr_t)value % e.align == 0, "argument storage alignment");
        if (e.kind == BUFFER) {
            cl_mem m;
            CHECK(n == sizeof m && e.align == _Alignof(cl_mem), "memory handle layout");
            memcpy(&m, value, sizeof m);
            CHECK(m == e.memory && m->context == k->program->context, "exact buffer indirection and identity");
            CHECK(m->refs >= 2, "candidate retain precedes assignment");
        } else {
            uint64_t actual = 0;
            switch (n) {
            case 1: { uint8_t x; memcpy(&x, value, n); actual = x; break; }
            case 2: { uint16_t x; memcpy(&x, value, n); actual = x; break; }
            case 4: { uint32_t x; memcpy(&x, value, n); actual = x; break; }
            case 8: memcpy(&actual, value, n); break;
            default: CHECK(0, "scalar ABI width");
            }
            CHECK(actual == e.bits, "exact scalar bit pattern");
        }
    }
    if (e.code == CL_SUCCESS) {
        *s = (struct slot){.index = index, .kind = e.kind, .size = n};
        if (e.kind == BUFFER) s->data.mem = e.memory;
        if (e.kind == SCALAR) memcpy(s->data.bytes, value, n);
    } else if (e.unset) {
        CHECK(e.code == CL_OUT_OF_RESOURCES || e.code == CL_OUT_OF_HOST_MEMORY, "illegal mock unset error");
        s->kind = UNSET;
    }
    /* Intentionally no native retain or release when a slot changes. */
    return e.code;
}

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
    void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *), void *user, cl_int *code)
{
    CHECK(p && p[0] == CL_CONTEXT_PLATFORM && p[1] == (intptr_t)&platform && !p[2] &&
          n == 1 && d && d[0] == &device && !notify && !user && code && nc < 12, "create context");
    cl_context c = &contexts[nc++]; c->refs = 1; *code = CL_SUCCESS; return c;
}
cl_int CL_API_CALL __wrap_clRetainContext(cl_context c)
{ (void)c; CHECK(0, "unnecessary context retain"); return CL_INVALID_CONTEXT; }
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ CHECK(c && c->refs, "release context"); --c->refs; return CL_SUCCESS; }

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s,
                                                       const size_t *lengths, cl_int *code)
{
    CHECK(c && c->refs && n == 1 && s && *s && lengths && *lengths && code && np < 12, "create program");
    cl_program p = &programs[np++]; *p = (struct _cl_program){1, 0, c};
    ++c->programs; *code = CL_SUCCESS; return p;
}
cl_int CL_API_CALL __wrap_clRetainProgram(cl_program p)
{ (void)p; CHECK(0, "unnecessary program retain"); return CL_INVALID_PROGRAM; }
static void detach_program(cl_program p)
{ if (!p->refs && !p->kernels) --p->context->programs; }
cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{ CHECK(p && p->refs, "release program"); --p->refs; detach_program(p); return CL_SUCCESS; }

cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *code)
{
    CHECK(p && p->refs && name && code && nk < 24, "create kernel");
    cl_kernel k = &kernels[nk++]; k->refs = 1; k->program = p;
    k->count = strcmp(name, "zero") == 0 ? 0 : 1;
    ++p->kernels; *code = CL_SUCCESS; return k;
}
cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{
    CHECK(k && k->refs && !k->expect.kind, "duplicate kernel release or unused expectation");
    ++k->releases;
    if (k->fail_release) { --k->fail_release; return CL_OUT_OF_RESOURCES; }
    for (unsigned i = 0; i < sizeof k->slots / sizeof k->slots[0]; ++i)
        CHECK(k->slots[i].kind != BUFFER || k->slots[i].data.mem->refs, "buffer released before kernel");
    --k->refs; --k->program->kernels; detach_program(k->program); return CL_SUCCESS;
}

static cl_int info(size_t n, void *value, size_t *written, size_t width, const void *expected)
{
    CHECK(n == width && value && written, "fixed information storage");
    memcpy(value, expected, width); *written = width; return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t n, void *v, size_t *written)
{
    CHECK(k && k->refs, "kernel information identity");
    if (key == CL_KERNEL_NUM_ARGS) return info(n, v, written, sizeof k->count, &k->count);
    if (key == CL_KERNEL_CONTEXT) {
        if (k->fail_info) { cl_int code = k->fail_info; k->fail_info = 0; return code; }
        return info(n, v, written, sizeof k->program->context, &k->program->context);
    }
    return CL_INVALID_VALUE;
}
cl_int CL_API_CALL __wrap_clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id d, cl_kernel_work_group_info key,
                                                size_t n, void *v, size_t *written)
{
    CHECK(k && k->refs && d == &device && key == CL_KERNEL_LOCAL_MEM_SIZE, "local memory query");
    cl_ulong native = 17;
    for (unsigned i = 0; i < sizeof k->slots / sizeof k->slots[0]; ++i)
        if (k->slots[i].kind == LOCAL) native += k->slots[i].size;
    return info(n, v, written, sizeof native, &native);
}

cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t n, void *host, cl_int *code)
{
    CHECK(c && c->refs && flags == CL_MEM_READ_WRITE && n == 257 && !host && code && nm < 32, "create buffer");
    cl_mem m = &buffers[nm++]; *m = (struct _cl_mem){.refs = 1, .context = c};
    ++c->buffers; *code = CL_SUCCESS; return m;
}
cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{
    CHECK(m && m->refs, "retain buffer identity/lifetime");
    if (m->fail_retain) { cl_int code = m->fail_retain; m->fail_retain = 0; return code; }
    ++m->refs; return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    CHECK(m && m->refs, "duplicate buffer release");
    ++m->releases;
    if (m->fail_release) {
        if (m->fail_release != UINT_MAX) --m->fail_release;
        return CL_OUT_OF_HOST_MEMORY;
    }
    if (!--m->refs) --m->context->buffers;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info key, size_t n, void *v, size_t *written)
{
    CHECK(m && m->refs && key == CL_MEM_CONTEXT, "buffer context query");
    if (m->fail_info) { cl_int code = m->fail_info; m->fail_info = 0; return code; }
    return info(n, v, written, sizeof m->context, &m->context);
}

void a_done(void)
{
    for (unsigned i = 0; i < nc; ++i)
        CHECK(!contexts[i].refs && !contexts[i].programs && !contexts[i].buffers, "final parent attachments");
    for (unsigned i = 0; i < nk; ++i) CHECK(!kernels[i].refs && !kernels[i].expect.kind, "final kernel lifetime");
    for (unsigned i = 0; i < nm; ++i) CHECK(!buffers[i].refs, "final buffer lifetime");
}