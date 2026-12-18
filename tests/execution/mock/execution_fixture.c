/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(c, msg) do { if (!(c)) { fprintf(stderr, "execution mock: %s\n", msg); abort(); } } while (0)
static struct _cl_platform_id { int id; } platform;
static struct _cl_context { unsigned refs; } contexts[2];
static struct _cl_device_id { unsigned index; } devices[2] = {{0}, {1}};
static struct _cl_program { unsigned refs, kernels; cl_context context; } programs[2];
static struct _cl_mem { unsigned refs, fail_release; cl_context context; } buffers[2];
static struct _cl_command_queue { unsigned refs; cl_context context; cl_device_id device; } queues[2];
static struct _cl_kernel { unsigned refs, args; cl_program program; cl_mem buffer; } kernels[2];
static unsigned nc, np, nq, nk, nm;

struct script {
    const char *trace;
    unsigned pos, scenario, dim, overlap;
    cl_int enqueue, finish;
    cl_ulong native_bytes, capacity;
    size_t global[3], offset[3], local[3];
};
static struct script scripts[2];
static _Thread_local struct script *active;

cl_device_id fixture_device(unsigned i) { return &devices[i]; }
void fixture_begin(unsigned i, const char *trace, unsigned scenario, unsigned dim,
                   cl_int enqueue, cl_int finish, cl_ulong native_bytes, cl_ulong capacity)
{
    CHECK(i < 2 && !active && !scripts[i].trace, "begin script");
    scripts[i] = (struct script){.trace = trace, .scenario = scenario, .dim = dim, .overlap = scenario == 30,
        .enqueue = enqueue, .finish = finish, .native_bytes = native_bytes, .capacity = capacity};
    active = &scripts[i];
}
void fixture_geometry(unsigned i, size_t global, size_t offset, size_t local)
{
    CHECK(active && i < 3, "configure geometry");
    active->global[i] = global; active->offset[i] = offset; active->local[i] = local;
}
void fixture_end(void)
{
    CHECK(active && !active->trace[active->pos], "missing phase in native sequence");
    active->trace = NULL; active = NULL;
}
static void step(char c)
{
    if (!active || active->trace[active->pos] != c) {
        fprintf(stderr, "execution mock: unexpected native phase %c; expected %c at %u (scenario %u)\n",
                c, active ? active->trace[active->pos] : '?', active ? active->pos : 0,
                active ? active->scenario : 0);
        abort();
    }
    ++active->pos;
}

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *out, cl_uint *count)
{ CHECK(!active, "unexpected platform query"); if (n && out) *out = &platform; if (count) *count = 1; return CL_SUCCESS; }
cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
    void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *), void *user, cl_int *code)
{
    CHECK(!active && p && p[1] == (intptr_t)&platform && n == 1 && d && !notify && !user && nc < 2, "create context");
    cl_context c = &contexts[nc++]; c->refs = 1; *code = CL_SUCCESS; return c;
}
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
    cl_command_queue_properties props, cl_int *code)
{
    CHECK(!active && c && c->refs && d && !props && nq < 2, "create queue");
    cl_command_queue q = &queues[nq++]; *q = (struct _cl_command_queue){1, c, d}; *code = CL_SUCCESS; return q;
}
cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s,
    const size_t *len, cl_int *code)
{
    CHECK(!active && c && c->refs && n == 1 && s && *s && len && *len && np < 2, "create program");
    cl_program p = &programs[np++]; *p = (struct _cl_program){1, 0, c}; *code = CL_SUCCESS; return p;
}
cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *code)
{
    CHECK(!active && p && p->refs && name && nk < 2, "create kernel");
    cl_kernel k = &kernels[nk++]; *k = (struct _cl_kernel){1, strcmp(name, "zero") ? 3 : 0, p, NULL};
    ++p->kernels; *code = CL_SUCCESS; return k;
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t n, void *ptr, cl_int *code)
{
    CHECK(!active && c && c->refs && flags && n && !ptr && nm < 2, "create buffer");
    cl_mem m = &buffers[nm++]; *m = (struct _cl_mem){1, 0, c}; *code = CL_SUCCESS; return m;
}

#define RELEASE(type, name) cl_int CL_API_CALL __wrap_clRelease##name(type x) \
{ CHECK(!active && x && x->refs, "unexpected release " #name); --x->refs; return CL_SUCCESS; }
#define NO_RETAIN(type, name) cl_int CL_API_CALL __wrap_clRetain##name(type x) \
{ (void)x; CHECK(0, "unexpected retain " #name); return CL_INVALID_VALUE; }
RELEASE(cl_context, Context)
RELEASE(cl_program, Program)
RELEASE(cl_command_queue, CommandQueue)
NO_RETAIN(cl_context, Context)
NO_RETAIN(cl_command_queue, CommandQueue)
NO_RETAIN(cl_program, Program)
NO_RETAIN(cl_kernel, Kernel)
cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{ CHECK(!active && k && k->refs && k->program->kernels, "unexpected kernel release"); --k->refs; --k->program->kernels; return 0; }
cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{ CHECK(!active && m && m->refs, "unexpected memory retain"); ++m->refs; return 0; }
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    CHECK(!active && m && m->refs, "unexpected memory release");
    if (m->fail_release) { --m->fail_release; return CL_OUT_OF_RESOURCES; }
    --m->refs; return 0;
}
static cl_int arg_code;
void fixture_arg_code(cl_int code) { arg_code = code; }
void fixture_fail_release(cl_mem m) { m->fail_release = 1; }
cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel k, cl_uint i, size_t n, const void *v)
{
    CHECK(!active && k == &kernels[0] && k->refs && i < k->args && n, "unexpected assignment");
    if (arg_code) { cl_int code = arg_code; arg_code = 0; return code; }
    if (i == 0) { CHECK(v && n == sizeof(cl_mem), "buffer argument"); k->buffer = *(const cl_mem *)v; }
    else CHECK(!v, "local argument");
    return CL_SUCCESS;
}

static cl_int info(size_t size, void *out, size_t *written, const void *value, size_t bytes)
{
    CHECK(written && ((out && size == bytes) || (!out && !size)), "metadata buffer size");
    if (out) memcpy(out, value, bytes);
    *written = bytes; return CL_SUCCESS;
}
#define SCALAR(type, v) do { const type value = (v); return info(size, out, written, &value, sizeof value); } while (0)
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info selector, size_t size, void *out, size_t *written)
{ CHECK(!active && m && m->refs && selector == CL_MEM_CONTEXT, "buffer context query"); SCALAR(cl_context, m->context); }
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info selector,
    size_t size, void *out, size_t *written)
{
    CHECK(active && q == &queues[active - scripts] && q->refs, "queue metadata identity");
    if (selector == CL_QUEUE_CONTEXT) { step('q'); SCALAR(cl_context, active->scenario == 1 ? &contexts[1] : q->context); }
    CHECK(selector == CL_QUEUE_DEVICE, "queue selector"); step('d');
    SCALAR(cl_device_id, active->scenario == 2 ? NULL : q->device);
}
cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info selector, size_t size, void *out, size_t *written)
{
    CHECK(k && k->refs && (!active || k == &kernels[active - scripts]), "kernel metadata identity");
    switch (selector) {
    case CL_KERNEL_NUM_ARGS: if (active) step('a'); SCALAR(cl_uint, k->args);
    case CL_KERNEL_CONTEXT: if (active) step('c'); SCALAR(cl_context, k->program->context);
    case CL_KERNEL_PROGRAM: step('p'); SCALAR(cl_program, k->program);
    default: CHECK(0, "kernel selector"); return CL_INVALID_VALUE;
    }
}
cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info selector,
    size_t size, void *out, size_t *written)
{
    CHECK(active && p == kernels[active - scripts].program && p->kernels && d == queues[active - scripts].device,
          "borrowed program and queue device identity");
    if (selector == CL_PROGRAM_BUILD_STATUS) {
        step('b');
        if (active->scenario == 4) return -123456780;
        SCALAR(cl_build_status, active->scenario == 3 ? CL_BUILD_NONE : active->scenario == 18 ? -91 : CL_BUILD_SUCCESS);
    }
    CHECK(selector == CL_PROGRAM_BINARY_TYPE, "program build selector"); step('t');
    SCALAR(cl_program_binary_type, active->scenario == 5 ? CL_PROGRAM_BINARY_TYPE_LIBRARY : CL_PROGRAM_BINARY_TYPE_EXECUTABLE);
}
cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id d, cl_device_info selector, size_t size, void *out, size_t *written)
{
    CHECK(active && d == queues[active - scripts].device, "device metadata identity");
    switch (selector) {
    case CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS: step('m'); SCALAR(cl_uint, active->scenario == 6 ? 1 : 3);
    case CL_DEVICE_ADDRESS_BITS: step('w'); SCALAR(cl_uint, active->scenario == 7 ? 32 : active->scenario == 17 ? 48 : 64);
    case CL_DEVICE_MAX_WORK_ITEM_SIZES: {
        step(out ? 'i' : 's');
        const size_t dims[3] = {active->scenario == 8 ? 1 : 128, 128, active->scenario == 16 ? 0 : 128};
        return info(size, out, written, dims, sizeof dims);
    }
    case CL_DEVICE_MAX_WORK_GROUP_SIZE: step('g'); SCALAR(size_t, active->scenario == 9 ? 1 : 128);
    case CL_DEVICE_LOCAL_MEM_SIZE:
        step('l'); if (active->scenario == 19) return -123456785; SCALAR(cl_ulong, active->capacity);
    default: CHECK(0, "device selector"); return CL_INVALID_VALUE;
    }
}
cl_int CL_API_CALL __wrap_clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id d, cl_kernel_work_group_info selector,
    size_t size, void *out, size_t *written)
{
    CHECK(active && k == &kernels[active - scripts] && k->refs && d == queues[active - scripts].device,
          "work group kernel/device identity");
    switch (selector) {
    case CL_KERNEL_WORK_GROUP_SIZE: step('k'); SCALAR(size_t, active->scenario == 10 ? 1 : 128);
    case CL_KERNEL_COMPILE_WORK_GROUP_SIZE: {
        step('r'); const size_t shape[3] = {active->scenario == 11 ? 4 : active->scenario >= 12 && active->scenario <= 13 ? 2 : 0,
            active->scenario == 11 || active->scenario == 13 ? 1 : 0, active->scenario == 11 || active->scenario == 13 ? 1 : 0};
        return info(size, out, written, shape, sizeof shape);
    }
    case CL_KERNEL_LOCAL_MEM_SIZE:
        step('n'); if (active->scenario == 14) return -123456781; SCALAR(cl_ulong, active->native_bytes);
    default: CHECK(0, "work group selector"); return CL_INVALID_VALUE;
    }
}

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static unsigned at_rendezvous[2];
static const size_t *saved[3];
static void rendezvous(unsigned phase, const size_t *g, const size_t *o, const size_t *l)
{
    CHECK(!pthread_mutex_lock(&lock), "lock");
    if (++at_rendezvous[phase] == 1) {
        saved[0] = g; saved[1] = o; saved[2] = l;
        while (at_rendezvous[phase] == 1) CHECK(!pthread_cond_wait(&cv, &lock), "wait");
    } else {
        if (phase == 0) {
            const size_t *current[3] = {g, o, l};
            for (unsigned i = 0; i < 3; ++i) for (unsigned j = 0; j < 3; ++j)
                if (current[i] && saved[j]) CHECK(current[i] != saved[j], "disjoint overlapping geometry");
        }
        CHECK(!pthread_cond_broadcast(&cv), "broadcast");
    }
    CHECK(!pthread_mutex_unlock(&lock), "unlock");
}
static void geometry(cl_uint dim, const size_t *actual, const size_t *expected, int optional)
{
    if (optional && expected[0] == SIZE_MAX) { CHECK(!actual, "null optional geometry"); return; }
    CHECK(actual && (uintptr_t)actual % _Alignof(size_t) == 0, "native geometry alignment");
    for (cl_uint i = 0; i < dim; ++i) CHECK(actual[i] == expected[i], "native geometry values and ordering");
}
cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim,
    const size_t *o, const size_t *g, const size_t *l, cl_uint count, const cl_event *wait, cl_event *out)
{
    step('e'); CHECK(q == &queues[active - scripts] && k == &kernels[active - scripts] && q->refs && k->refs,
                    "enqueue queue and kernel identity");
    CHECK(!k->args || (k->buffer && k->buffer->refs), "bound buffer still live");
    CHECK(dim == active->dim, "exact work_dim");
    CHECK(!count && !wait && !out, "zero and null event arguments");
    if (active->overlap) rendezvous(0, g, o, l);
    geometry(dim, g, active->global, 0); geometry(dim, o, active->offset, 1); geometry(dim, l, active->local, 1);
    return active->enqueue;
}
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{
    step('f'); CHECK(q == &queues[active - scripts] && q->refs, "Finish identity");
    if (active->overlap) rendezvous(1, NULL, NULL, NULL);
    return active->finish;
}
cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q)
{ (void)q; CHECK(0, "unexpected Flush"); return CL_INVALID_COMMAND_QUEUE; }
cl_event CL_API_CALL __wrap_clCreateUserEvent(cl_context context, cl_int *code)
{ (void)context; (void)code; CHECK(0, "hidden event creation"); return NULL; }
cl_int CL_API_CALL __wrap_clRetainEvent(cl_event event)
{ (void)event; CHECK(0, "hidden event retain"); return CL_INVALID_EVENT; }
cl_int CL_API_CALL __wrap_clReleaseEvent(cl_event event)
{ (void)event; CHECK(0, "hidden event release"); return CL_INVALID_EVENT; }
void fixture_clean(void)
{
    for (unsigned i = 0; i < 2; ++i)
        CHECK(!contexts[i].refs && !programs[i].refs && !programs[i].kernels && !queues[i].refs &&
              !kernels[i].refs && !buffers[i].refs, "final native references");
    CHECK(at_rendezvous[0] == 2 && at_rendezvous[1] == 2, "both calls overlapped");
}