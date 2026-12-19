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
static struct _cl_context { unsigned refs, attached; } contexts[3];
static struct _cl_device_id { unsigned index; } devices[2] = {{0}, {1}};
static struct _cl_program { unsigned refs, kernels; cl_context context; } programs[3];
static struct _cl_mem { unsigned refs, fail_release, commands; cl_context context; cl_int value; } buffers[8];
static struct _cl_command_queue { unsigned refs, attached; cl_context context; cl_device_id device; } queues[3];
static struct _cl_kernel {
    unsigned refs, args, commands;
    cl_program program;
    cl_mem buffer, input[2];
    cl_int scalar;
    size_t local;
} kernels[3];
static unsigned nc, np, nq, nk, nm;

static struct _cl_event {
    unsigned refs, consumers, pending;
    cl_int status;
    cl_context context;
    cl_command_queue queue;
    cl_kernel kernel;
    cl_mem buffer, input[2];
    cl_int scalar;
    size_t local;
    cl_uint count;
    cl_event dependencies[3];
} events[64];
static struct _cl_event unowned;
static unsigned ne;

struct script {
    const char *trace;
    unsigned pos, scenario, dim, overlap;
    cl_int enqueue, finish;
    cl_ulong native_bytes, capacity;
    size_t global[3], offset[3], local[3];
    unsigned asynchronous, output_mode;
    cl_int event_query;
    cl_uint count;
    cl_event dependencies[3];
};
static struct script scripts[3];
static _Thread_local struct script *active;

cl_device_id fixture_device(unsigned i) { return &devices[i]; }
void fixture_begin(unsigned i, const char *trace, unsigned scenario, unsigned dim,
                   cl_int enqueue, cl_int finish, cl_ulong native_bytes, cl_ulong capacity)
{
    CHECK(i < 3 && !active && !scripts[i].trace, "begin script");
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
void fixture_async(cl_uint count, cl_event first, cl_event second, cl_event third,
                   unsigned output_mode, cl_int query)
{
    CHECK(active && count <= 3, "configure NDRange dependencies");
    active->asynchronous = 1;
    active->count = count;
    active->dependencies[0] = first; active->dependencies[1] = second; active->dependencies[2] = third;
    active->output_mode = output_mode; active->event_query = query;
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
    CHECK(!active && p && p[1] == (intptr_t)&platform && n == 1 && d && !notify && !user && nc < 3, "create context");
    cl_context c = &contexts[nc++]; c->refs = 1; *code = CL_SUCCESS; return c;
}
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
    cl_command_queue_properties props, cl_int *code)
{
    CHECK(!active && c && c->refs && d && !props && nq < 3, "create queue");
    cl_command_queue q = &queues[nq++]; *q = (struct _cl_command_queue){.refs = 1, .context = c, .device = d};
    ++c->attached;
    *code = CL_SUCCESS; return q;
}
cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s,
    const size_t *len, cl_int *code)
{
    CHECK(!active && c && c->refs && n == 1 && s && *s && len && *len && np < 3, "create program");
    cl_program p = &programs[np++]; *p = (struct _cl_program){1, 0, c}; ++c->attached; *code = CL_SUCCESS; return p;
}
cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *code)
{
    CHECK(!active && p && p->refs && name && nk < 3, "create kernel");
    cl_kernel k = &kernels[nk++];
    *k = (struct _cl_kernel){.refs = 1, .args = !strcmp(name, "zero") ? 0 : !strcmp(name, "snapshot") ? 5 : 3,
                            .program = p};
    ++p->kernels; *code = CL_SUCCESS; return k;
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t n, void *ptr, cl_int *code)
{
    CHECK(!active && c && c->refs && flags && n && !ptr && nm < 8, "create buffer");
    cl_mem m = &buffers[nm++]; *m = (struct _cl_mem){.refs = 1, .context = c};
    ++c->attached; *code = CL_SUCCESS; return m;
}

#define RELEASE(type, name) cl_int CL_API_CALL __wrap_clRelease##name(type x) \
{ CHECK(!active && x && x->refs, "unexpected release " #name); --x->refs; return CL_SUCCESS; }
#define NO_RETAIN(type, name) cl_int CL_API_CALL __wrap_clRetain##name(type x) \
{ (void)x; CHECK(0, "unexpected retain " #name); return CL_INVALID_VALUE; }
RELEASE(cl_context, Context)
static void free_queue(cl_command_queue q) { if (!q->refs && !q->attached) --q->context->attached; }
static void free_program(cl_program p) { if (!p->refs && !p->kernels) --p->context->attached; }
cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{ CHECK(!active && p && p->refs, "release program owner"); --p->refs; free_program(p); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ CHECK(!active && q && q->refs, "release queue owner"); --q->refs; free_queue(q); return CL_SUCCESS; }
NO_RETAIN(cl_context, Context)
NO_RETAIN(cl_command_queue, CommandQueue)
NO_RETAIN(cl_program, Program)
NO_RETAIN(cl_kernel, Kernel)
cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{
    CHECK(!active && k && k->refs && k->program->kernels, "unexpected kernel release");
    if (!--k->refs && !k->commands) { --k->program->kernels; free_program(k->program); }
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{ CHECK(!active && m && m->refs, "unexpected memory retain"); ++m->refs; return 0; }
static void free_buffer(cl_mem m) { if (!m->refs && !m->commands) --m->context->attached; }
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    CHECK(!active && m && m->refs, "unexpected memory release");
    if (m->fail_release) { --m->fail_release; return CL_OUT_OF_RESOURCES; }
    --m->refs; free_buffer(m); return 0;
}
static cl_int arg_code;
void fixture_arg_code(cl_int code) { arg_code = code; }
void fixture_fail_release(cl_mem m) { m->fail_release = 1; }
cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel k, cl_uint i, size_t n, const void *v)
{
    CHECK(!active && k && k->refs && i < k->args && n, "unexpected assignment");
    if (arg_code) { cl_int code = arg_code; arg_code = 0; return code; }
    if (i == 0) { CHECK(v && n == sizeof(cl_mem), "buffer argument"); k->buffer = *(const cl_mem *)v; }
    else if (k->args == 5 && i == 1) { CHECK(v && n == sizeof(cl_int), "scalar argument"); k->scalar = *(const cl_int *)v; }
    else if (k->args == 5 && i >= 3) { CHECK(v && n == sizeof(cl_mem), "input argument"); k->input[i-3] = *(const cl_mem *)v; }
    else { CHECK(!v, "local argument"); k->local = n; }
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
    if (selector == CL_QUEUE_CONTEXT) {
        step('q'); if (active->scenario == 21) return -123456721;
        SCALAR(cl_context, active->scenario == 1 ? &contexts[1] : q->context);
    }
    CHECK(selector == CL_QUEUE_DEVICE, "queue selector"); step('d');
    if (active->scenario == 23) return -123456723;
    SCALAR(cl_device_id, active->scenario == 2 ? NULL : q->device);
}
cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info selector, size_t size, void *out, size_t *written)
{
    CHECK(k && k->refs && (!active || k == &kernels[active - scripts]), "kernel metadata identity");
    switch (selector) {
    case CL_KERNEL_NUM_ARGS: if (active) step('a'); SCALAR(cl_uint, k->args);
    case CL_KERNEL_CONTEXT:
        if (active) { step('c'); if (active->scenario == 22) return -123456722; }
        SCALAR(cl_context, k->program->context);
    case CL_KERNEL_PROGRAM: step('p'); if (active->scenario == 24) return -123456724; SCALAR(cl_program, k->program);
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
    if (active->scenario == 25) return -123456725;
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
static const void *async_storage[5];
static unsigned async_overlap;
static void async_rendezvous(const size_t *g, const size_t *o, const size_t *l,
                             const cl_event *wait, cl_event *out)
{
    const void *current[] = {g, o, l, wait, out};
    CHECK(!pthread_mutex_lock(&lock), "async lock");
    if (++async_overlap == 1) {
        memcpy(async_storage, current, sizeof current);
        while (async_overlap == 1) CHECK(!pthread_cond_wait(&cv, &lock), "async rendezvous");
    } else {
        for (unsigned i = 0; i < 5; ++i) for (unsigned j = 0; j < 5; ++j)
            CHECK(current[i] && async_storage[j] && current[i] != async_storage[j], "disjoint async native storage");
        CHECK(!pthread_cond_broadcast(&cv), "async broadcast");
    }
    CHECK(!pthread_mutex_unlock(&lock), "async unlock");
}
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

static cl_int accept_command(cl_command_queue q, cl_kernel k, cl_uint count, const cl_event *wait, cl_event *out)
{
    if (active->enqueue != CL_SUCCESS) {
        if (active->output_mode == 2) *out = &unowned;
        return active->enqueue;
    }
    if (!pthread_mutex_lock(&lock)) {
        CHECK(ne < sizeof events / sizeof *events, "event capacity");
        cl_event e = &events[ne++];
        *e = (struct _cl_event){.refs = active->output_mode == 0, .pending = 1, .status = CL_QUEUED,
            .context = q->context, .queue = q, .kernel = k, .buffer = k->buffer,
            .input = {k->input[0], k->input[1]}, .scalar = k->scalar, .local = k->local, .count = count};
        ++k->commands; ++q->attached; ++q->context->attached;
        if (e->buffer) ++e->buffer->commands;
        for (unsigned i = 0; i < 2; ++i) if (e->input[i]) ++e->input[i]->commands;
        for (cl_uint i = 0; i < count; ++i) {
            e->dependencies[i] = wait[i];
            ++wait[i]->consumers;
        }
        if (e->refs) *out = e;
        CHECK(!pthread_mutex_unlock(&lock), "accept unlock");
    } else CHECK(0, "accept lock");
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim,
    const size_t *o, const size_t *g, const size_t *l, cl_uint count, const cl_event *wait, cl_event *out)
{
    step('e'); CHECK(q == &queues[active - scripts] && k == &kernels[active - scripts] && q->refs && k->refs,
                    "enqueue queue and kernel identity");
    CHECK(!k->args || (k->buffer && k->buffer->refs), "bound buffer still live");
    CHECK(dim == active->dim, "exact work_dim");
    if (active->asynchronous) {
        CHECK(count == active->count && (!!count == !!wait), "async dependency count and pointer");
        CHECK(out && !*out, "writable null-initialized completion output");
        if (active->overlap) async_rendezvous(g, o, l, wait, out);
        for (cl_uint i = 0; i < count; ++i)
            CHECK(out != &wait[i] && wait[i] == active->dependencies[i], "async dependency identities/order");
    } else {
        CHECK(!count && !wait && !out, "zero and null event arguments");
        if (active->overlap) rendezvous(0, g, o, l);
    }
    geometry(dim, g, active->global, 0); geometry(dim, o, active->offset, 1); geometry(dim, l, active->local, 1);
    return active->asynchronous ? accept_command(q, k, count, wait, out) : active->enqueue;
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
static void free_event(cl_event e)
{
    if (!(e->refs || e->consumers || e->pending) && e->context) {
        --e->context->attached; e->context = NULL;
        if (e->queue) { --e->queue->attached; free_queue(e->queue); }
    }
}
cl_int CL_API_CALL __wrap_clReleaseEvent(cl_event event)
{ CHECK(!active && event && event->refs, "unowned or unexpected event release"); --event->refs; free_event(event); return CL_SUCCESS; }

cl_event fixture_gate(unsigned context)
{
    CHECK(!active && context < nc && ne < sizeof events / sizeof *events, "fixture dependency gate");
    cl_event e = &events[ne++];
    *e = (struct _cl_event){.refs = 1, .status = CL_SUBMITTED, .context = &contexts[context]};
    ++e->context->attached;
    return e;
}

void fixture_signal(cl_event e, cl_int status)
{ CHECK(!active && e->refs && !e->kernel && status <= CL_COMPLETE, "signal fixture gate"); e->status = status; }

static void complete(cl_event e)
{
    if (!e->pending) return;
    cl_int status = CL_COMPLETE;
    for (cl_uint i = 0; i < e->count; ++i) {
        cl_event d = e->dependencies[i];
        CHECK(d->consumers, "dependency attachment missing");
        complete(d);
        if (d->status > CL_COMPLETE) return;
        if (d->status < CL_COMPLETE) status = -56781;
    }
    cl_kernel k = e->kernel;
    CHECK(e->context->attached && k->commands && k->program->kernels && e->queue->attached &&
          e->context == e->queue->context && e->context == k->program->context, "command parent attachment missing");
    if (k->args == 5 && status == CL_COMPLETE) {
        CHECK(e->buffer->commands && e->input[0]->commands && e->input[1]->commands, "command buffer attachment missing");
        e->buffer->value = e->scalar + e->input[0]->value + 3 * e->input[1]->value + (cl_int)e->local;
    }
    for (cl_uint i = 0; i < e->count; ++i) { --e->dependencies[i]->consumers; free_event(e->dependencies[i]); }
    for (unsigned i = 0; i < 2; ++i) if (e->input[i]) { --e->input[i]->commands; free_buffer(e->input[i]); }
    if (e->buffer) { --e->buffer->commands; free_buffer(e->buffer); }
    if (!--k->commands && !k->refs) { --k->program->kernels; free_program(k->program); }
    e->status = status;
    e->pending = 0;
    free_event(e);
}

cl_int CL_API_CALL __wrap_clGetEventInfo(cl_event e, cl_event_info selector, size_t size, void *out, size_t *written)
{
    CHECK(e && (e->refs || e->consumers || e->pending), "live event metadata identity");
    switch (selector) {
    case CL_EVENT_CONTEXT:
        if (active) { step('v'); if (active->event_query) return active->event_query; }
        SCALAR(cl_context, e->context);
    case CL_EVENT_COMMAND_EXECUTION_STATUS:
        CHECK(!active, "unexpected execution polling"); SCALAR(cl_int, e->status);
    case CL_EVENT_COMMAND_TYPE:
        SCALAR(cl_command_type, e->kernel ? CL_COMMAND_NDRANGE_KERNEL : CL_COMMAND_USER);
    default: CHECK(0, "async event metadata selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clWaitForEvents(cl_uint count, const cl_event *list)
{
    CHECK(!active && count && list, "unexpected implicit Wait");
    for (cl_uint i = 0; i < count; ++i) {
        CHECK(list[i]->refs, "explicit wait requires owned event");
        complete(list[i]);
        CHECK(!list[i]->pending, "wait with unsatisfied fixture dependency");
        if (list[i]->status < CL_COMPLETE) return CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
    }
    return CL_SUCCESS;
}

void fixture_value(cl_mem m, cl_int value) { CHECK(m->refs, "seed live buffer"); m->value = value; }
cl_int fixture_read(cl_mem m) { CHECK(m->refs, "read live buffer"); return m->value; }
void fixture_drain(void)
{
    for (unsigned i = 0; i < ne; ++i) complete(&events[i]);
    for (unsigned i = 0; i < ne; ++i) {
        CHECK(!events[i].pending && !events[i].refs && !events[i].consumers && !events[i].context,
              "final command and event references");
    }
    for (unsigned i = 0; i < nk; ++i) CHECK(!kernels[i].refs && !kernels[i].commands, "final kernel attachment");
    for (unsigned i = 0; i < nq; ++i) CHECK(!queues[i].refs && !queues[i].attached, "final queue attachment");
    for (unsigned i = 0; i < np; ++i) CHECK(!programs[i].refs && !programs[i].kernels, "final program attachment");
    for (unsigned i = 0; i < nc; ++i) CHECK(!contexts[i].refs && !contexts[i].attached, "final context attachment");
    for (unsigned i = 0; i < nm; ++i) CHECK(!buffers[i].refs && !buffers[i].commands, "final buffer attachment");
    CHECK(async_overlap == 2, "overlapping asynchronous enqueues");
}
void fixture_clean(void)
{
    for (unsigned i = 0; i < 2; ++i)
        CHECK(!contexts[i].refs && !programs[i].refs && !programs[i].kernels && !queues[i].refs &&
              !kernels[i].refs && !buffers[i].refs, "final native references");
    CHECK(at_rendezvous[0] == 2 && at_rendezvous[1] == 2, "both calls overlapped");
}