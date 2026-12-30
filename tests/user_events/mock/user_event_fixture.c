/* SPDX-License-Identifier: Apache-2.0 */
/* Strict native model for OPENCL-020 user events.
 *
 * Every production import is wrapped; unmodelled ones abort. State changing
 * calls and execution status queries are appended to a per-thread ledger that
 * the tests compare exactly:
 *   C:uN user event created      C:x creation that transferred nothing
 *   S:uN=V accepted signal       S:uN=V!C refused signal with code C
 *   Q:x status query             R:x release, R:x! refused release
 *   M B N W G [deps]>eN          marker, barrier, NDRange, write, read
 *   w[list] host wait            F:qN flush, Z:qN finish
 *   +qN -qN -bN -kN -pN -cN      non-event retain and releases, -qN! refused
 * The model aborts on what OpenCL or the binding contract forbids: a non-event
 * release while commands wait on a pending user event, a host wait or finish
 * that could never return, and any use of a released event. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { CONTEXTS = 8, QUEUES = 16, BUFFERS = 8, EVENTS = 64, DEPS = 8, BYTES = 64, LEDGER = 4096 };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
static struct _cl_context { unsigned refs, number; } contexts[CONTEXTS];
static struct _cl_command_queue { unsigned refs, number; cl_context context; } queues[QUEUES];
static struct _cl_mem { unsigned refs, number; cl_context context; unsigned char bytes[BYTES]; } buffers[BUFFERS];
static struct _cl_program { unsigned refs, number; cl_context context; } programs[CONTEXTS];
static struct _cl_kernel { unsigned refs, number; cl_program program; } kernels[CONTEXTS];
static struct _cl_event {
    unsigned refs, number, user, count;
    cl_int status;
    cl_command_type kind;
    cl_context context;
    cl_command_queue queue;
    cl_event dependencies[DEPS];
    cl_mem memory;
    unsigned char *host;
    size_t offset, size;
} events[EVENTS];
static unsigned nc, nq, nb, np, nk, ne, users, commands;
static struct { unsigned mode; cl_int code; } creation;
static struct { unsigned count; cl_int code; } set_fault, query_fault;
static unsigned release_fault, queue_release_fault, abandoned_queues;
/* Suite-wide event reference account. */
static unsigned long acquired, released, abandoned_total;
static cl_int launch_code;
static unsigned armed, arrivals[3], generation[3];
static const void *seen[3];
static _Thread_local char ledger[LEDGER];
static _Thread_local unsigned used;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;

static void check(int valid, const char *message)
{ if (!valid) { fprintf(stderr, "user event mock: %s\n", message); fflush(NULL); _Exit(1); } }
static void lock_model(void) { check(!pthread_mutex_lock(&lock), "lock"); }
static void unlock_model(void) { check(!pthread_mutex_unlock(&lock), "unlock"); }
#define NOTE(...) do { int n_ = snprintf(ledger + used, LEDGER - used, __VA_ARGS__); \
    check(n_ > 0 && used + (unsigned)n_ < LEDGER, "ledger overflow"); used += (unsigned)n_; } while (0)
static char family(cl_event e) { return e->user ? 'u' : 'e'; }

/* Both callers must be inside the same native call with distinct storage. */
static void meet(unsigned phase, const void *storage)
{
    lock_model();
    if (armed & (1u << phase)) {
        unsigned current = generation[phase];
        if (++arrivals[phase] == 1) {
            seen[phase] = storage;
            while (current == generation[phase]) check(!pthread_cond_wait(&arrived, &lock), "rendezvous wait");
        } else {
            check(arrivals[phase] == 2 && storage && storage != seen[phase], "concurrent callers share storage or identity");
            arrivals[phase] = 0; ++generation[phase]; armed &= ~(1u << phase);
            check(!pthread_cond_broadcast(&arrived), "rendezvous wake");
        }
    }
    unlock_model();
}

/* --- Controls and observations -------------------------------------------- */
void ue_create_mode(unsigned mode, cl_int code) { creation.mode = mode; creation.code = code; }
void ue_set_fault(unsigned count, cl_int code) { set_fault.count = count; set_fault.code = code; }
void ue_query_fault(unsigned count, cl_int code) { query_fault.count = count; query_fault.code = code; }
void ue_release_fault(unsigned count) { release_fault = count; }
void ue_queue_release_fault(unsigned count) { queue_release_fault = count; }
void ue_expect_abandoned_queues(unsigned count) { abandoned_queues = count; }
void ue_launch_fault(cl_int code) { launch_code = code; }
void ue_arm(unsigned mask) { armed = mask; }
unsigned ue_number(cl_event e) { check(e != NULL, "number of a null event"); return e->number; }
cl_int ue_status(cl_event e) { check(e != NULL, "status of a null event"); return e->status; }
unsigned ue_refs(cl_event e) { check(e != NULL, "references of a null event"); return e->refs; }
int ue_ledger_is(const char *expected)
{
    const int same = !strcmp(ledger, expected);
    if (!same) fprintf(stderr, "user event ledger\n expected: %s\n observed: %s\n", expected, ledger);
    ledger[0] = 0; used = 0;
    return same;
}
void ue_forget(void) { ledger[0] = 0; used = 0; }

/* Exact reference account: every owned reference was released or is one of the
 * expected abandoned ones. */
void ue_scenario_end(unsigned abandoned)
{
    unsigned outstanding = 0;
    for (unsigned i = 0; i < ne; ++i) outstanding += events[i].refs;
    if (outstanding != abandoned)
        fprintf(stderr, "user event mock: outstanding %u, expected %u\n", outstanding, abandoned);
    check(outstanding == abandoned, "event reference account");
    abandoned_total += abandoned;
    unsigned queue_refs = 0;
    for (unsigned i = 0; i < nq; ++i) queue_refs += queues[i].refs;
    check(queue_refs == abandoned_queues, "leaked queue reference");
    abandoned_queues = 0;
    for (unsigned i = 0; i < nb; ++i) check(!buffers[i].refs, "leaked buffer");
    for (unsigned i = 0; i < np; ++i) check(!programs[i].refs, "leaked program");
    for (unsigned i = 0; i < nk; ++i) check(!kernels[i].refs, "leaked kernel");
    for (unsigned i = 0; i < nc; ++i) check(!contexts[i].refs, "leaked context");
    check(!set_fault.count && !query_fault.count && !release_fault && !queue_release_fault && !creation.mode &&
          !launch_code && !armed, "an armed control was not consumed");
    nc = nq = nb = np = nk = ne = users = commands = 0;
    ledger[0] = 0; used = 0;
}
void ue_totals(void)
{
    check(acquired == released + abandoned_total, "suite reference account");
    printf("REFERENCE ACCOUNT: acquired %lu released %lu abandoned %lu outstanding 0\n",
           acquired, released, abandoned_total);
    fflush(stdout);
}

/* --- Command model -------------------------------------------------------- */
static int waited_user_pending(void)
{
    for (unsigned i = 0; i < ne; ++i)
        if (events[i].status > CL_COMPLETE)
            for (unsigned j = 0; j < events[i].count; ++j)
                if (events[i].dependencies[j]->user && events[i].dependencies[j]->status > CL_COMPLETE) return 1;
    return 0;
}
static void propagate(void)
{
    for (unsigned i = 0; i < ne; ++i) {
        cl_event e = &events[i];
        if (e->user || e->status <= CL_COMPLETE) continue;
        cl_int result = CL_COMPLETE;
        unsigned ready = 1;
        for (unsigned j = 0; j < e->count; ++j) {
            if (e->dependencies[j]->status > CL_COMPLETE) ready = 0;
            else if (e->dependencies[j]->status < 0) result = -9999;
        }
        if (!ready) continue;
        e->status = result;
        if (e->kind == CL_COMMAND_WRITE_BUFFER && result == CL_COMPLETE)
            memcpy(e->memory->bytes + e->offset, e->host, e->size);
        if (e->kind == CL_COMMAND_READ_BUFFER) {
            /* A failed read may have written part of its destination. */
            if (result == CL_COMPLETE) memcpy(e->host, e->memory->bytes + e->offset, e->size);
            else memset(e->host, 0xEE, e->size);
        }
    }
}
static void non_event_release(const char *what)
{ check(!waited_user_pending(), what); }

/* --- Events ---------------------------------------------------------------- */
cl_event CL_API_CALL __wrap_clCreateUserEvent(cl_context c, cl_int *code)
{
    check(c && c->refs && code, "create user event context and status storage");
    meet(0, code);
    lock_model();
    check(ne < EVENTS, "event capacity");
    cl_event e = &events[ne];
    *e = (struct _cl_event){.user = 1, .status = CL_SUBMITTED, .kind = CL_COMMAND_USER, .context = c, .number = users};
    const unsigned mode = creation.mode;
    creation.mode = 0;
    cl_event result = e;
    switch (mode) {
    case 1: *code = creation.code; result = NULL; break;
    case 2: *code = CL_SUCCESS; result = NULL; break;
    case 3: *code = creation.code; ++ne; break; /* never owned by the caller */
    case 4: ++ne; break;                        /* status left unwritten */
    default: *code = CL_SUCCESS; e->refs = 1; ++ne; ++users; ++acquired;
    }
    if (mode) NOTE("C:x "); else NOTE("C:u%u ", e->number);
    unlock_model();
    return result;
}
cl_int CL_API_CALL __wrap_clSetUserEventStatus(cl_event e, cl_int status)
{
    check(e && e->user && e->refs, "signal identity is not a live user event");
    meet(1, e);
    lock_model();
    cl_int code = CL_SUCCESS;
    if (set_fault.count) { --set_fault.count; code = set_fault.code; }
    else if (status > CL_COMPLETE) code = CL_INVALID_VALUE;
    else if (e->status <= CL_COMPLETE) code = CL_INVALID_OPERATION;
    if (code == CL_SUCCESS) { NOTE("S:u%u=%d ", e->number, status); e->status = status; propagate(); }
    else NOTE("S:u%u=%d!%d ", e->number, status, code);
    unlock_model();
    return code;
}
cl_int CL_API_CALL __wrap_clReleaseEvent(cl_event e)
{
    check(e && e->refs, "release of a released or unowned event");
    lock_model();
    cl_int code = CL_SUCCESS;
    if (release_fault) { --release_fault; code = CL_OUT_OF_RESOURCES; NOTE("R:%c%u! ", family(e), e->number); }
    else { --e->refs; ++released; NOTE("R:%c%u ", family(e), e->number); }
    unlock_model();
    return code;
}
cl_int CL_API_CALL __wrap_clRetainEvent(cl_event e)
{
    check(e && e->refs, "retain of a released event");
    ++e->refs; ++acquired; NOTE("+%c%u ", family(e), e->number);
    return CL_SUCCESS;
}
static cl_int reply(size_t n, void *out, size_t *written, const void *value, size_t width)
{
    check(n == width && out && written, "fixed information storage");
    memcpy(out, value, width); *written = width; return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetEventInfo(cl_event e, cl_event_info key, size_t n, void *out, size_t *written)
{
    check(e && e->refs, "query of a released event");
    if (key == CL_EVENT_CONTEXT) return reply(n, out, written, &e->context, sizeof e->context);
    if (key == CL_EVENT_COMMAND_QUEUE) return reply(n, out, written, &e->queue, sizeof e->queue);
    if (key == CL_EVENT_COMMAND_TYPE) return reply(n, out, written, &e->kind, sizeof e->kind);
    if (key == CL_EVENT_REFERENCE_COUNT) { const cl_uint refs = e->refs; return reply(n, out, written, &refs, sizeof refs); }
    check(key == CL_EVENT_COMMAND_EXECUTION_STATUS, "event selector");
    lock_model();
    NOTE("Q:%c%u ", family(e), e->number);
    cl_int code = CL_SUCCESS;
    if (query_fault.count) { --query_fault.count; code = query_fault.code; }
    unlock_model();
    return code ? code : reply(n, out, written, &e->status, sizeof e->status);
}
cl_int CL_API_CALL __wrap_clGetEventProfilingInfo(cl_event e, cl_profiling_info key, size_t n, void *out,
                                                 size_t *written)
{
    (void)key; (void)n; (void)out; (void)written;
    check(e && e->refs && e->user, "profiling identity");
    return CL_PROFILING_INFO_NOT_AVAILABLE;
}
static int blocked(cl_event e)
{
    if (e->status <= CL_COMPLETE) return 0;
    return 1; /* propagate() leaves only commands gated by a pending user event */
}
cl_int CL_API_CALL __wrap_clWaitForEvents(cl_uint n, const cl_event *list)
{
    check(n && n <= DEPS && list, "wait list");
    lock_model();
    cl_int code = CL_SUCCESS;
    NOTE("w[");
    for (cl_uint i = 0; i < n; ++i) {
        check(list[i] && list[i]->refs, "wait on a released event");
        check(!blocked(list[i]), "host wait on an unresolved user event would never return");
        if (list[i]->status < 0) code = CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
        NOTE("%s%c%u", i ? "," : "", family(list[i]), list[i]->number);
    }
    NOTE("] ");
    unlock_model();
    return code;
}

/* --- Enqueues -------------------------------------------------------------- */
static cl_int enqueue(char op, cl_command_type kind, cl_command_queue q, cl_uint n, const cl_event *list,
                      cl_event *out, cl_mem memory, size_t offset, size_t size, void *host)
{
    check(q && q->refs && out, "enqueue queue and event output");
    check(n <= DEPS && ((n == 0) == (list == NULL)), "dependency count and pointer");
    meet(2, list);
    lock_model();
    if (launch_code) {
        const cl_int code = launch_code;
        launch_code = 0;
        NOTE("%c[!] ", op);
        unlock_model();
        return code;
    }
    check(ne < EVENTS, "event capacity");
    cl_event e = &events[ne++];
    *e = (struct _cl_event){.refs = 1, .number = commands++, .count = n, .status = CL_QUEUED, .kind = kind,
                           .context = q->context, .queue = q, .memory = memory, .offset = offset, .size = size,
                           .host = host};
    ++acquired;
    NOTE("%c[", op);
    for (cl_uint i = 0; i < n; ++i) {
        check(list[i] && list[i]->refs && list[i]->context == q->context, "native received incompatible dependency");
        e->dependencies[i] = list[i];
        NOTE("%s%c%u", i ? "," : "", family(list[i]), list[i]->number);
    }
    NOTE("]>e%u ", e->number);
    *out = e;
    propagate();
    unlock_model();
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clEnqueueMarkerWithWaitList(cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out)
{ return enqueue('M', CL_COMMAND_MARKER, q, n, list, out, NULL, 0, 0, NULL); }
cl_int CL_API_CALL __wrap_clEnqueueBarrierWithWaitList(cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out)
{ return enqueue('B', CL_COMMAND_BARRIER, q, n, list, out, NULL, 0, 0, NULL); }
cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim, const size_t *offset,
    const size_t *global, const size_t *local, cl_uint n, const cl_event *list, cl_event *out)
{
    check(k && k->refs && dim == 1 && !offset && global && !local, "launch arguments");
    return enqueue('N', CL_COMMAND_NDRANGE_KERNEL, q, n, list, out, NULL, 0, 0, NULL);
}
cl_int CL_API_CALL __wrap_clEnqueueWriteBuffer(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset,
    size_t size, const void *bytes, cl_uint n, const cl_event *list, cl_event *out)
{
    check(m && m->refs && blocking == CL_FALSE && bytes && offset + size <= BYTES, "nonblocking write arguments");
    return enqueue('W', CL_COMMAND_WRITE_BUFFER, q, n, list, out, m, offset, size, (void *)(uintptr_t)bytes);
}
cl_int CL_API_CALL __wrap_clEnqueueReadBuffer(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset,
    size_t size, void *bytes, cl_uint n, const cl_event *list, cl_event *out)
{
    check(m && m->refs && blocking == CL_FALSE && bytes && offset + size <= BYTES, "nonblocking read arguments");
    return enqueue('G', CL_COMMAND_READ_BUFFER, q, n, list, out, m, offset, size, bytes);
}

/* --- Owners ---------------------------------------------------------------- */
cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *total)
{ if (n && p) *p = &platform; if (total) *total = 1; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *d,
                                        cl_uint *total)
{ check(p == &platform && kind == CL_DEVICE_TYPE_CPU, "device query"); if (n && d) *d = &device; if (total) *total = 1;
  return CL_SUCCESS; }
cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
    void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *), void *user, cl_int *code)
{
    check(p && n == 1 && d && d[0] == &device && !notify && !user && code && nc < CONTEXTS, "create context");
    cl_context c = &contexts[nc]; *c = (struct _cl_context){1, nc}; ++nc; *code = CL_SUCCESS; return c;
}
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "release context"); non_event_release("context released while a waited-on user event is pending");
  --c->refs; NOTE("-c%u ", c->number); return CL_SUCCESS; }
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d, cl_command_queue_properties flags,
                                                         cl_int *code)
{
    check(c && c->refs && d == &device && !flags && code && nq < QUEUES, "create queue");
    cl_command_queue q = &queues[nq]; *q = (struct _cl_command_queue){1, nq, c}; ++nq; *code = CL_SUCCESS; return q;
}
cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{ check(q && q->refs, "retain queue"); ++q->refs; NOTE("+q%u ", q->number); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ check(q && q->refs, "release queue"); non_event_release("queue released while a waited-on user event is pending");
  if (queue_release_fault) { --queue_release_fault; NOTE("-q%u! ", q->number); return CL_OUT_OF_RESOURCES; }
  --q->refs; NOTE("-q%u ", q->number); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q)
{ check(q && q->refs, "flush queue"); NOTE("F:q%u ", q->number); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{
    check(q && q->refs, "finish queue");
    for (unsigned i = 0; i < ne; ++i)
        check(events[i].queue != q || !blocked(&events[i]), "finish behind an unresolved user event would never return");
    NOTE("Z:q%u ", q->number);
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info key, size_t n, void *v,
                                               size_t *written)
{
    static const cl_device_id selected = &device;
    check(q && q->refs, "queue query");
    if (key == CL_QUEUE_CONTEXT) return reply(n, v, written, &q->context, sizeof q->context);
    check(key == CL_QUEUE_DEVICE, "queue selector");
    return reply(n, v, written, &selected, sizeof selected);
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t n, void *host, cl_int *code)
{
    check(c && c->refs && flags == CL_MEM_READ_WRITE && n == BYTES && !host && code && nb < BUFFERS, "create buffer");
    cl_mem m = &buffers[nb]; *m = (struct _cl_mem){.refs = 1, .number = nb, .context = c}; ++nb;
    for (unsigned i = 0; i < BYTES; ++i) m->bytes[i] = (unsigned char)(i + 1);
    *code = CL_SUCCESS; return m;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{ check(m && m->refs, "release buffer"); non_event_release("buffer released while a waited-on user event is pending");
  --m->refs; NOTE("-b%u ", m->number); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info key, size_t n, void *v, size_t *written)
{
    static const size_t size = BYTES;
    check(m && m->refs, "memory query");
    if (key == CL_MEM_SIZE) return reply(n, v, written, &size, sizeof size);
    check(key == CL_MEM_CONTEXT, "memory selector");
    return reply(n, v, written, &m->context, sizeof m->context);
}
long __wrap_clCompileProgram(void);
long __wrap_clCompileProgram(void) { check(0, "unexpected clCompileProgram"); return 0; }
long __wrap_clLinkProgram(void);
long __wrap_clLinkProgram(void) { check(0, "unexpected clLinkProgram"); return 0; }
cl_int CL_API_CALL __wrap_clGetKernelArgInfo(cl_kernel k, cl_uint i, cl_kernel_arg_info key,
                                           size_t n, void *v, size_t *written)
{
    (void)k; (void)i; (void)key; (void)n; (void)v; (void)written;
    check(0, "unexpected clGetKernelArgInfo");
    return CL_INVALID_OPERATION;
}

long __wrap_clCreateProgramWithBinary(void);
long __wrap_clCreateProgramWithBinary(void) { check(0, "unexpected clCreateProgramWithBinary"); return 0; }

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s, const size_t *lengths,
                                                       cl_int *code)
{
    check(c && c->refs && n == 1 && s && lengths && code && np < CONTEXTS, "create program");
    cl_program p = &programs[np]; *p = (struct _cl_program){1, np, c}; ++np; *code = CL_SUCCESS; return p;
}
cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{ check(p && p->refs, "release program"); non_event_release("program released while a waited-on user event is pending");
  --p->refs; NOTE("-p%u ", p->number); return CL_SUCCESS; }
cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *code)
{
    check(p && p->refs && name && code && nk < CONTEXTS, "create kernel");
    cl_kernel k = &kernels[nk]; *k = (struct _cl_kernel){1, nk, p}; ++nk; *code = CL_SUCCESS; return k;
}
cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{ check(k && k->refs, "release kernel"); non_event_release("kernel released while a waited-on user event is pending");
  --k->refs; NOTE("-k%u ", k->number); return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t n, void *v, size_t *written)
{
    static const cl_uint arguments = 0;
    check(k && k->refs, "kernel information identity");
    if (key == CL_KERNEL_NUM_ARGS) return reply(n, v, written, &arguments, sizeof arguments);
    if (key == CL_KERNEL_CONTEXT) return reply(n, v, written, &k->program->context, sizeof k->program->context);
    check(key == CL_KERNEL_PROGRAM, "kernel selector");
    return reply(n, v, written, &k->program, sizeof k->program);
}
cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info key, size_t n,
                                               void *v, size_t *written)
{
    static const cl_build_status built = CL_BUILD_SUCCESS;
    static const cl_program_binary_type executable = CL_PROGRAM_BINARY_TYPE_EXECUTABLE;
    check(p && d == &device, "build query");
    if (key == CL_PROGRAM_BUILD_STATUS) return reply(n, v, written, &built, sizeof built);
    check(key == CL_PROGRAM_BINARY_TYPE, "build selector");
    return reply(n, v, written, &executable, sizeof executable);
}
cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id d, cl_device_info key, size_t n, void *v, size_t *written)
{
    static const cl_uint dimensions = 3, bits = 64;
    static const cl_ulong local = 1u << 20;
    check(d == &device, "device query");
    if (key == CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS) return reply(n, v, written, &dimensions, sizeof dimensions);
    if (key == CL_DEVICE_ADDRESS_BITS) return reply(n, v, written, &bits, sizeof bits);
    check(key == CL_DEVICE_LOCAL_MEM_SIZE, "device selector");
    return reply(n, v, written, &local, sizeof local);
}
cl_int CL_API_CALL __wrap_clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id d, cl_kernel_work_group_info key,
                                                  size_t n, void *v, size_t *written)
{
    static const size_t none[3] = {0, 0, 0};
    static const cl_ulong local = 0;
    check(k && k->refs && d == &device, "work-group query");
    if (key == CL_KERNEL_COMPILE_WORK_GROUP_SIZE) return reply(n, v, written, none, sizeof none);
    check(key == CL_KERNEL_LOCAL_MEM_SIZE, "work-group selector");
    return reply(n, v, written, &local, sizeof local);
}

/* --- Forbidden imports ----------------------------------------------------- */
#define FORBID(name) long __wrap_##name(void); \
    long __wrap_##name(void) { check(0, "unexpected native call: " #name); return 0; }
FORBID(clBuildProgram) FORBID(clCreateContextFromType) FORBID(clCreateImage) FORBID(clCreateSampler)
FORBID(clEnqueueCopyBuffer) FORBID(clEnqueueCopyBufferToImage) FORBID(clEnqueueCopyImage)
FORBID(clEnqueueCopyImageToBuffer) FORBID(clEnqueueFillBuffer) FORBID(clEnqueueFillImage)
FORBID(clEnqueueMapBuffer) FORBID(clEnqueueReadImage) FORBID(clEnqueueUnmapMemObject)
FORBID(clEnqueueWriteImage) FORBID(clGetContextInfo) FORBID(clGetImageInfo) FORBID(clGetPlatformInfo)
FORBID(clGetProgramInfo) FORBID(clGetSamplerInfo) FORBID(clGetSupportedImageFormats) FORBID(clReleaseSampler)
FORBID(clRetainMemObject) FORBID(clRetainSampler) FORBID(clSetKernelArg)
FORBID(clCreateSubDevices) FORBID(clRetainDevice) FORBID(clReleaseDevice)
