/* SPDX-License-Identifier: Apache-2.0 */
/* Deterministic native model for nonblocking buffer transfers. Host memory is
 * accessed only when a command is executed after enqueue has returned (by an
 * explicit fixture_run, a successful wait or a successful finish). Ada heap
 * allocations are instrumented so that releasing staging storage while a
 * command may still access it is reported before any deferred access. */
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(ok, what) do { if (!(ok)) { fprintf(stderr, "transfer fixture: %s\n", what); abort(); } } while (0)
#define CAPACITY 4096
#define MAX_DEPS 4

/* ---- Ada heap instrumentation ------------------------------------------ */
void *__real___gnat_malloc(size_t);
void __real___gnat_free(void *);
struct block {
    const unsigned char *base;
    size_t size;
    unsigned live, held, staging;
    /* Execution drops held, but only a host synchronization clears this. */
    cl_event needs_sync;
};
static struct block blocks[8192];
static const void *freed_staging[64];
static unsigned freed_next;
static pthread_mutex_t heap = PTHREAD_MUTEX_INITIALIZER;
static size_t threshold = 512, fail_at;
static unsigned large_allocs, large_frees, staging_registered, staging_freed;
static unsigned queue_retains, queue_releases, event_acquisitions, event_releases;

void *__wrap___gnat_malloc(size_t size)
{
    pthread_mutex_lock(&heap);
    int fail = fail_at && size >= fail_at;
    if (fail) fail_at = 0;
    pthread_mutex_unlock(&heap);
    /* An impossible request makes the real allocator raise Storage_Error. */
    if (fail) return __real___gnat_malloc(SIZE_MAX);
    unsigned char *p = __real___gnat_malloc(size);
    pthread_mutex_lock(&heap);
    unsigned i = 0;
    while (i < sizeof blocks / sizeof blocks[0] && blocks[i].live) ++i;
    CHECK(i < sizeof blocks / sizeof blocks[0], "allocation tracker capacity");
    blocks[i] = (struct block){.base = p, .size = size, .live = 1};
    if (size >= threshold) ++large_allocs;
    for (unsigned j = 0; j < sizeof freed_staging / sizeof freed_staging[0]; ++j)
        if (freed_staging[j] == p) freed_staging[j] = NULL;
    pthread_mutex_unlock(&heap);
    return p;
}

void __wrap___gnat_free(void *p)
{
    pthread_mutex_lock(&heap);
    unsigned i = 0;
    while (i < sizeof blocks / sizeof blocks[0] && !(blocks[i].live && blocks[i].base == p)) ++i;
    if (i == sizeof blocks / sizeof blocks[0]) {
        for (unsigned j = 0; j < sizeof freed_staging / sizeof freed_staging[0]; ++j)
            CHECK(!p || freed_staging[j] != p, "double free of staging storage");
    } else {
        CHECK(!blocks[i].held,
              "premature staging reclamation while a native command may access it");
        CHECK(!blocks[i].needs_sync, "staging reclaimed without host synchronization");
        if (blocks[i].staging) {
            ++staging_freed;
            freed_staging[freed_next++ % (sizeof freed_staging / sizeof freed_staging[0])] = p;
        }
        if (blocks[i].size >= threshold) ++large_frees;
        blocks[i].live = 0;
    }
    pthread_mutex_unlock(&heap);
    __real___gnat_free(p);
}

static struct block *owning_block(const void *host, size_t size)
{
    /* Integer addresses avoid relational comparison of unrelated pointers. */
    for (unsigned i = 0; i < sizeof blocks / sizeof blocks[0]; ++i) {
        if (!blocks[i].live || size > blocks[i].size) continue;
        uintptr_t offset = (uintptr_t)host - (uintptr_t)blocks[i].base;
        if (offset <= blocks[i].size - size) return &blocks[i];
    }
    return NULL;
}

void fixture_mark(size_t minimum) { pthread_mutex_lock(&heap); threshold = minimum; large_allocs = large_frees = 0; pthread_mutex_unlock(&heap); }
void fixture_fail_alloc(size_t minimum) { fail_at = minimum; }
unsigned fixture_heap(unsigned i)
{
    unsigned held = 0, live = 0, unsynchronized = 0;
    pthread_mutex_lock(&heap);
    for (unsigned j = 0; j < sizeof blocks / sizeof blocks[0]; ++j) {
        held += blocks[j].live && blocks[j].held;
        live += blocks[j].live && blocks[j].staging;
        unsynchronized += blocks[j].live && blocks[j].needs_sync;
    }
    const unsigned values[] = {large_allocs, large_frees, staging_registered, staging_freed, held, live, unsynchronized};
    pthread_mutex_unlock(&heap);
    CHECK(i < sizeof values / sizeof values[0], "heap counter index");
    return values[i];
}

/* ---- Native object model ------------------------------------------------ */
static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { int tag; } device;
static struct _cl_context { unsigned app, attached; } contexts[24];
static struct _cl_command_queue {
    unsigned app, attached;
    cl_context context;
    cl_command_queue_properties flags;
} queues[48];
static struct _cl_mem { unsigned app, commands; cl_context context; size_t size; unsigned char bytes[256]; } mems[48];
static struct _cl_event {
    unsigned app, dependency_refs, command, fixture_ref, gate, executed;
    cl_context context;
    cl_command_queue queue;
    cl_command_type kind;
    cl_int state;
    cl_event dependencies[MAX_DEPS];
    cl_uint count;
    cl_mem buffer;
    void *host;
    size_t offset, size;
} events[256];
static unsigned nc, nq, nm, ne;
enum { WRITE, READ, QRETAIN, QRELEASE, WAIT, FINISH, FLUSH, EINFO, ERELEASE, ERETAIN, MINFO, QINFO, PROFILE,
       COUNTERS };
static unsigned calls[COUNTERS];
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static unsigned overlap;
static struct { const void *host; const cl_event *list; cl_event *out; } other;

static _Thread_local struct {
    unsigned armed, retained, direction, mode, race;
    cl_command_queue queue;
    cl_mem mem;
    size_t offset, size;
    cl_uint count;
    cl_event deps[MAX_DEPS];
    cl_int retain_code;
} expected;
static _Thread_local unsigned wait_permits, finish_permits, event_release_fails, queue_release_fails;
static unsigned unwinding; /* a test assertion failed: let finalization fail closed */
static _Thread_local cl_int wait_code, finish_code, status_query_code, mem_info_code;

static void lock(void) { CHECK(!pthread_mutex_lock(&mutex), "lock"); }
static void unlock(void) { CHECK(!pthread_mutex_unlock(&mutex), "unlock"); }
static void count(unsigned i) { lock(); ++calls[i]; unlock(); }

static void maybe_drop_queue(cl_command_queue q)
{
    if (q && !q->app && !q->attached && q->context) {
        CHECK(q->context->attached, "queue context attachment");
        --q->context->attached;
        q->context = NULL;
    }
}
static void maybe_drop_mem(cl_mem m)
{
    if (m && !m->app && !m->commands && m->context) {
        CHECK(m->context->attached, "buffer context attachment");
        --m->context->attached;
        m->context = NULL;
    }
}
static void maybe_drop_event(cl_event e)
{
    if (!e->app && !e->dependency_refs && !e->command && !e->fixture_ref && e->context) {
        CHECK(e->context->attached, "event context attachment");
        --e->context->attached;
        e->context = NULL;
        if (e->queue) { CHECK(e->queue->attached, "event queue attachment"); --e->queue->attached; maybe_drop_queue(e->queue); }
    }
}

/* Unsatisfied waited-on user events forbid releasing non-event objects. */
static void no_unsatisfied_user_waits(const char *what)
{
    for (unsigned i = 0; i < ne; ++i) {
        cl_event e = &events[i];
        if (!e->command) continue;
        for (cl_uint j = 0; j < e->count; ++j)
            CHECK(!(e->dependencies[j]->kind == CL_COMMAND_USER && e->dependencies[j]->state > CL_COMPLETE), what);
    }
}

/* ---- Deferred command execution ----------------------------------------- */
static int terminal(cl_event e) { return e->state <= CL_COMPLETE; }

static struct block *staging_of(cl_event e)
{
    struct block *b = owning_block(e->host, e->size);
    return b && b->staging ? b : NULL;
}

static void finish_command(cl_event e, cl_int state)
{
    if (e->host) {
        pthread_mutex_lock(&heap);
        struct block *b = staging_of(e);
        CHECK(b && b->held, "deferred native access to reclaimed staging storage");
        if (e->kind == CL_COMMAND_WRITE_BUFFER && state == CL_COMPLETE)
            memcpy(e->buffer->bytes + e->offset, e->host, e->size);       /* deferred host read */
        else if (e->kind == CL_COMMAND_READ_BUFFER)
            /* Success copies device bytes; failure leaves unspecified bytes. */
            state == CL_COMPLETE ? (void)memcpy(e->host, e->buffer->bytes + e->offset, e->size)
                                 : (void)memset(e->host, 0xEE, e->size);
        --b->held;
        pthread_mutex_unlock(&heap);
    }
    e->state = state;
    e->executed = 1;
    e->fixture_ref = 0;
    if (e->command) {
        e->command = 0;
        for (cl_uint i = 0; i < e->count; ++i) { --e->dependencies[i]->dependency_refs; maybe_drop_event(e->dependencies[i]); }
        if (e->buffer) { --e->buffer->commands; maybe_drop_mem(e->buffer); }
        maybe_drop_event(e);
    }
}

static int progress(cl_event e);
static _Thread_local unsigned raise_in_finish;
extern void transfer_raise(void); /* Ada callback raising Program_Error */

/* Execute when every dependency is terminal; return whether e is terminal. */
static int run(cl_event e)
{
    if (terminal(e)) return 1;
    if (e->gate) return 0;
    cl_int state = CL_COMPLETE;
    for (cl_uint i = 0; i < e->count; ++i) {
        cl_event d = e->dependencies[i];
        if (d->command && !run(d)) return 0;
        if (!terminal(d)) return 0;
        if (d->state < 0) state = CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
    }
    finish_command(e, state);
    return 1;
}

static cl_event make_event(cl_context c, cl_command_queue q, cl_command_type kind, unsigned app)
{
    lock();
    CHECK(ne < sizeof events / sizeof events[0], "event capacity");
    cl_event e = &events[ne++];
    unlock();
    *e = (struct _cl_event){.app = app, .command = q != NULL, .context = c, .queue = q, .kind = kind,
                           .state = q ? CL_QUEUED : CL_SUBMITTED};
    lock();
    ++c->attached;
    if (q) { ++q->attached; event_acquisitions += app; }
    unlock();
    return e;
}

/* Test controls */
cl_event fixture_user(cl_context c) { return make_event(c, NULL, CL_COMMAND_USER, 1); }
void fixture_signal(cl_event e, cl_int state)
{
    CHECK(e->context && !terminal(e), "signal of dead or terminal event");
    if (e->kind == CL_COMMAND_USER) e->state = state; else finish_command(e, state);
}
void fixture_hold(cl_event e, unsigned held) { e->gate = held; }
int fixture_run(cl_event e) { return run(e); }
cl_int fixture_state(cl_event e) { return e->state; }
unsigned fixture_in_flight(cl_event e) { return e->command; }
void fixture_force_state(cl_event e, cl_int state) { e->state = state; }
unsigned fixture_calls(unsigned i) { CHECK(i < COUNTERS, "counter index"); lock(); unsigned v = calls[i]; unlock(); return v; }
unsigned fixture_queue_refs(cl_command_queue q) { return q->app; }
unsigned fixture_event_refs(cl_event e) { return e->app; }
unsigned fixture_mem_commands(cl_mem m) { return m->commands; }
unsigned fixture_context_live(cl_context c) { return c->app + c->attached; }
void fixture_seed(cl_mem m, unsigned char base)
{ for (unsigned i = 0; i < sizeof m->bytes; ++i) m->bytes[i] = (unsigned char)(base + 3 * i); }
unsigned char fixture_byte(cl_mem m, size_t i) { CHECK(i < sizeof m->bytes, "device byte index"); return m->bytes[i]; }
void fixture_waits(unsigned permits, cl_int code) { wait_permits = permits; wait_code = code; }
void fixture_finishes(unsigned permits, cl_int code) { finish_permits = permits; finish_code = code; }
void fixture_queries(cl_int status, cl_int mem) { status_query_code = status; mem_info_code = mem; }
void fixture_release_failures(unsigned event, unsigned queue) { event_release_fails = event; queue_release_fails = queue; }
void fixture_expect(unsigned direction, unsigned mode, unsigned race, cl_command_queue q, cl_mem m, size_t offset,
                    size_t size, cl_uint count, cl_event first, cl_event second)
{
    CHECK(!expected.armed, "missing native transfer dispatch");
    expected.armed = 1; expected.retained = 0; expected.direction = direction; expected.mode = mode;
    expected.race = race; expected.queue = q; expected.mem = m; expected.offset = offset; expected.size = size;
    expected.count = count; expected.deps[0] = first; expected.deps[1] = second;
}
void fixture_unwinding(void) { unwinding = 1; }
void fixture_idle(void)
{
    CHECK(!expected.armed, "missing native transfer dispatch");
    CHECK(!wait_permits && !finish_permits, "expected wait or finish not called");
    CHECK(!event_release_fails && !queue_release_fails, "expected release failure not exercised");
    CHECK(!wait_code && !finish_code, "expected wait or finish failure not exercised");
}

/* ---- Discovery, contexts, queues and buffers ---------------------------- */
cl_int __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *values, cl_uint *total)
{ if (total) *total = 1; if (values && n) *values = &platform; return CL_SUCCESS; }
cl_int __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *values, cl_uint *total)
{
    CHECK(p == &platform && kind, "discovery arguments");
    if (total) *total = 1;
    if (values && n) *values = &device;
    return CL_SUCCESS;
}
cl_context __wrap_clCreateContext(const cl_context_properties *props, cl_uint n, const cl_device_id *devs,
    void (CL_CALLBACK *callback)(const char *, const void *, size_t, void *), void *user, cl_int *status)
{
    CHECK(props && n == 1 && devs && devs[0] == &device && !callback && !user && status, "context creation");
    lock(); CHECK(nc < sizeof contexts / sizeof contexts[0], "context capacity"); cl_context c = &contexts[nc++]; unlock();
    c->app = 1; *status = CL_SUCCESS;
    return c;
}
cl_int __wrap_clRetainContext(cl_context c) { (void)c; CHECK(0, "unexpected context retain"); return 0; }
cl_int __wrap_clReleaseContext(cl_context c)
{
    CHECK(c && c->app == 1, "context release");
    no_unsatisfied_user_waits("context released while a queued command waits on an unsatisfied user event");
    --c->app;
    return CL_SUCCESS;
}
cl_command_queue __wrap_clCreateCommandQueue(cl_context c, cl_device_id d, cl_command_queue_properties p, cl_int *s)
{
    CHECK(c && c->app && d == &device && s, "queue creation");
    lock(); CHECK(nq < sizeof queues / sizeof queues[0], "queue capacity"); cl_command_queue q = &queues[nq++];
    ++c->attached; unlock();
    *q = (struct _cl_command_queue){.app = 1, .context = c, .flags = p};
    *s = CL_SUCCESS;
    return q;
}
cl_int __wrap_clRetainCommandQueue(cl_command_queue q)
{
    count(QRETAIN);
    CHECK(expected.armed, "queue retain after local rejection (local rejection bypassed)");
    CHECK(!expected.retained && q == expected.queue, "duplicate or wrong-queue recovery retain");
    CHECK(q->app && q->context, "retain of dead queue");
    if (expected.mode == 4) { expected.armed = 0; return -3160; }
    expected.retained = 1;
    lock(); ++q->app; ++queue_retains; unlock();
    return CL_SUCCESS;
}
cl_int __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    count(QRELEASE);
    CHECK(q && q->app && q->context, "queue release without a reference (duplicate release)");
    no_unsatisfied_user_waits("queue released while a queued command waits on an unsatisfied user event");
    if (queue_release_fails) { --queue_release_fails; return -3164; }
    lock(); --q->app; ++queue_releases; maybe_drop_queue(q); unlock();
    return CL_SUCCESS;
}
cl_int __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info name, size_t cap, void *v, size_t *n)
{
    count(QINFO);
    CHECK(q && q->app && name == CL_QUEUE_CONTEXT && v && cap == sizeof(cl_context), "queue context query");
    memcpy(v, &q->context, sizeof q->context);
    if (n) *n = sizeof q->context;
    return CL_SUCCESS;
}
cl_int __wrap_clFlush(cl_command_queue q) { (void)q; count(FLUSH); CHECK(0, "unexpected implicit Flush"); return 0; }
/* Includes commands that already terminated before the host call, even
 * without an application event reference. Fixture event slots are stable. */
static void synchronize_host(cl_event event, cl_command_queue queue)
{
    pthread_mutex_lock(&heap);
    for (unsigned i = 0; i < sizeof blocks / sizeof blocks[0]; ++i) {
        cl_event e = blocks[i].needs_sync;
        if (e && (event ? e == event : e->queue == queue)) {
            CHECK(terminal(e) && e->executed, "synchronization before command termination");
            blocks[i].needs_sync = NULL;
        }
    }
    pthread_mutex_unlock(&heap);
}

cl_int __wrap_clFinish(cl_command_queue q)
{
    count(FINISH);
    if (unwinding) return -9999;
    CHECK(finish_permits, "unexpected implicit Finish");
    --finish_permits;
    CHECK(q && q->app && q->context, "Finish without a live queue reference (recovery reference lost)");
    if (raise_in_finish) { raise_in_finish = 0; transfer_raise(); }
    if (finish_code) { cl_int c = finish_code; finish_code = 0; return c; }
    for (unsigned i = 0; i < ne; ++i)
        if (events[i].command && events[i].queue == q)
            CHECK(progress(&events[i]), "Finish would block indefinitely");
    synchronize_host(NULL, q);
    return CL_SUCCESS;
}
cl_mem __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t size, void *host, cl_int *status)
{
    CHECK(c && c->app && flags && size && size <= sizeof mems[0].bytes && !host && status, "buffer creation");
    lock(); CHECK(nm < sizeof mems / sizeof mems[0], "buffer capacity"); cl_mem m = &mems[nm++]; ++c->attached; unlock();
    *m = (struct _cl_mem){.app = 1, .context = c, .size = size};
    *status = CL_SUCCESS;
    return m;
}
cl_int __wrap_clRetainMemObject(cl_mem m) { (void)m; CHECK(0, "unexpected buffer retain"); return 0; }
cl_int __wrap_clReleaseMemObject(cl_mem m)
{
    CHECK(m && m->app == 1, "buffer release");
    no_unsatisfied_user_waits("buffer released while a queued command waits on an unsatisfied user event");
    lock(); --m->app; maybe_drop_mem(m); unlock();
    return CL_SUCCESS;
}
cl_int __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info name, size_t cap, void *v, size_t *n)
{
    count(MINFO);
    CHECK(m && m->app && v, "buffer query identity");
    if (mem_info_code) return mem_info_code;
    if (name == CL_MEM_SIZE) { CHECK(cap == sizeof(size_t), "size layout"); memcpy(v, &m->size, sizeof m->size); }
    else { CHECK(name == CL_MEM_CONTEXT && cap == sizeof(cl_context), "buffer context selector");
           memcpy(v, &m->context, sizeof m->context); }
    if (n) *n = cap;
    return CL_SUCCESS;
}

/* ---- Events ------------------------------------------------------------- */
static void write_value(size_t cap, void *v, size_t *n, const void *value, size_t size)
{
    CHECK(v && cap == size, "fixed event query layout");
    memcpy(v, value, size);
    if (n) *n = size;
}
cl_int __wrap_clGetEventInfo(cl_event e, cl_event_info name, size_t cap, void *v, size_t *n)
{
    count(EINFO);
    CHECK(e && e->context && (e->app || e->fixture_ref), "query of dead or unowned event");
    switch (name) {
    case CL_EVENT_CONTEXT: write_value(cap, v, n, &e->context, sizeof e->context); return CL_SUCCESS;
    case CL_EVENT_COMMAND_TYPE: write_value(cap, v, n, &e->kind, sizeof e->kind); return CL_SUCCESS;
    case CL_EVENT_COMMAND_EXECUTION_STATUS:
        if (status_query_code == 1) { if (n) *n = sizeof e->state; return CL_SUCCESS; }
        if (status_query_code) return status_query_code;
        write_value(cap, v, n, &e->state, sizeof e->state); return CL_SUCCESS;
    default: CHECK(0, "event query selector"); return CL_INVALID_VALUE;
    }
}
cl_int __wrap_clGetEventProfilingInfo(cl_event e, cl_profiling_info name, size_t cap, void *v, size_t *n)
{
    count(PROFILE);
    CHECK(e && e->context && e->app, "profiling of dead event");
    if (!e->queue || !(e->queue->flags & CL_QUEUE_PROFILING_ENABLE) || e->state != CL_COMPLETE)
        return CL_PROFILING_INFO_NOT_AVAILABLE;
    const cl_ulong base = 1000 * (cl_ulong)(e - events);
    const cl_ulong stamp = base + (cl_ulong)(name - CL_PROFILING_COMMAND_QUEUED);
    write_value(cap, v, n, &stamp, sizeof stamp);
    return CL_SUCCESS;
}
cl_int __wrap_clRetainEvent(cl_event e) { (void)e; CHECK(0, "unexpected event retain"); return 0; }
cl_int __wrap_clReleaseEvent(cl_event e)
{
    count(ERELEASE);
    CHECK(e && e->context && e->app, "release of an unowned or already released event");
    if (event_release_fails) { --event_release_fails; return -3163; }
    lock(); --e->app; ++event_releases; maybe_drop_event(e); unlock();
    return CL_SUCCESS;
}
cl_int __wrap_clWaitForEvents(cl_uint n, const cl_event *list)
{
    count(WAIT);
    if (unwinding) return -9999;
    CHECK(wait_permits, "unexpected implicit wait");
    --wait_permits;
    CHECK(n == 1 && list && list[0] && list[0]->context && list[0]->app, "wait list identity");
    if (wait_code) { cl_int c = wait_code; wait_code = 0; return c; }
    CHECK(progress(list[0]), "wait would block indefinitely");
    synchronize_host(list[0], NULL);
    return list[0]->state == CL_COMPLETE ? CL_SUCCESS : CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
}

cl_int __wrap_clEnqueueMarkerWithWaitList(cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out)
{
    CHECK(q && q->app && q->context && out && n <= MAX_DEPS && ((n == 0) == (list == NULL)), "marker arguments");
    cl_event e = make_event(q->context, q, CL_COMMAND_MARKER, 1);
    e->count = n;
    for (cl_uint i = 0; i < n; ++i) { e->dependencies[i] = list[i]; ++list[i]->dependency_refs; }
    *out = e;
    return CL_SUCCESS;
}

/* ---- Nonblocking transfers ---------------------------------------------- */
static const unsigned char *caller_base;
static size_t caller_size;
static unsigned blocked;
static _Thread_local unsigned complete_when_blocked;
static _Thread_local cl_event last_transfer;
cl_event fixture_last(void) { return last_transfer; }
void fixture_raise_in_finish(void) { raise_in_finish = 1; }
void fixture_caller(const void *base, size_t size) { caller_base = base; caller_size = size; }
void fixture_complete_when_blocked(unsigned enable) { complete_when_blocked = enable; }
unsigned fixture_blocked(void) { return blocked; }
unsigned fixture_overlap(void) { lock(); unsigned v = overlap; unlock(); return v; }

/* A host wait that would block forever lets the "device" finish gated work,
 * so tests can show that a wait or Finish really waited before reclamation. */
static int progress(cl_event e)
{
    if (run(e)) return 1;
    if (!complete_when_blocked) return 0;
    ++blocked;
    for (unsigned i = 0; i < ne; ++i) {
        events[i].gate = 0;
        if (events[i].kind == CL_COMMAND_USER && events[i].state > CL_COMPLETE) events[i].state = CL_COMPLETE;
    }
    return run(e);
}

static cl_int transfer(unsigned direction, cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset, size_t size,
                       const void *host, cl_uint n, const cl_event *list, cl_event *out)
{
    count(direction ? READ : WRITE);
    CHECK(expected.armed, "unexpected transfer enqueue (local rejection bypassed or duplicate dispatch)");
    CHECK(expected.retained, "recovery queue reference not acquired before dispatch");
    CHECK(direction == expected.direction, "wrong transfer operation");
    CHECK(blocking == CL_FALSE, "transfer must be nonblocking (CL_FALSE)");
    CHECK(q == expected.queue && m == expected.mem && q->app >= 2 && m->app && q->context == m->context,
          "wrong transfer queue/buffer identity or context");
    CHECK(offset == expected.offset && size == expected.size, "wrong transfer offset/length");
    CHECK(out != NULL && *out == NULL, "missing writable completion-event output");
    CHECK(n == expected.count && ((n == 0) == (list == NULL)), "dependency count/pointer");
    for (cl_uint i = 0; i < n && i < 2; ++i) CHECK(list[i] == expected.deps[i], "dependency identities/order");
    CHECK(!caller_base || (uintptr_t)host + size <= (uintptr_t)caller_base ||
          (uintptr_t)host >= (uintptr_t)caller_base + caller_size,
          "native pointer references caller-owned storage");
    lock();
    if (expected.race) {
        if (++overlap == 1) {
            other.host = host; other.list = list; other.out = out;
            while (overlap == 1) CHECK(!pthread_cond_wait(&ready, &mutex), "native overlap wait");
        } else {
            CHECK(host != other.host && out != other.out && (!list || list != other.list),
                  "shared staging, dependency or event-output storage between callers");
            CHECK(!pthread_cond_broadcast(&ready), "native overlap signal");
        }
    }
    unlock();
    pthread_mutex_lock(&heap);
    struct block *b = owning_block(host, size);
    CHECK(b && !b->held && !b->staging, "host pointer is not fresh binding-owned staging storage");
    b->staging = 1; ++staging_registered;
    pthread_mutex_unlock(&heap);

    expected.armed = 0;
    if (expected.mode == 1) return -3161;      /* failure, no command accepted */

    cl_event e = make_event(q->context, q, direction ? CL_COMMAND_READ_BUFFER : CL_COMMAND_WRITE_BUFFER,
                            expected.mode == 0);
    e->fixture_ref = expected.mode != 0;       /* untracked work stays modelled */
    last_transfer = e;
    e->buffer = m; e->host = (void *)host; e->offset = offset; e->size = size; e->count = n;
    lock();
    ++m->commands;
    for (cl_uint i = 0; i < n; ++i) {
        CHECK(list[i]->context == q->context && (list[i]->app || list[i]->fixture_ref), "incompatible dependency");
        e->dependencies[i] = list[i]; ++list[i]->dependency_refs;
    }
    unlock();
    pthread_mutex_lock(&heap);
    ++b->held;
    b->needs_sync = e;
    pthread_mutex_unlock(&heap);
    switch (expected.mode) {
    case 2: *out = NULL; return CL_SUCCESS;    /* accepted, no event */
    case 3: *out = e; return -3162;            /* failure with unexpected, unowned event */
    default: *out = e; return CL_SUCCESS;
    }
}

cl_int __wrap_clEnqueueWriteBuffer(cl_command_queue q, cl_mem m, cl_bool b, size_t o, size_t s, const void *h,
                                   cl_uint n, const cl_event *l, cl_event *e)
{ return transfer(0, q, m, b, o, s, h, n, l, e); }
cl_int __wrap_clEnqueueReadBuffer(cl_command_queue q, cl_mem m, cl_bool b, size_t o, size_t s, void *h,
                                  cl_uint n, const cl_event *l, cl_event *e)
{ return transfer(1, q, m, b, o, s, h, n, l, e); }

void fixture_drained(unsigned abandoned_staging, unsigned abandoned_queue_refs)
{
    for (unsigned i = 0; i < ne; ++i) {
        CHECK(events[i].app == 0 || events[i].kind == CL_COMMAND_USER, "leaked application event reference");
        if (events[i].kind == CL_COMMAND_USER && events[i].app) { events[i].app = 0; maybe_drop_event(&events[i]); }
    }
    unsigned queue_refs = 0;
    for (unsigned i = 0; i < nq; ++i) queue_refs += queues[i].app;
    CHECK(queue_refs == abandoned_queue_refs, "queue reference leak or premature queue release");
    CHECK(nq + queue_retains == queue_releases + abandoned_queue_refs, "queue release ledger");
    CHECK(event_acquisitions == event_releases, "command event release ledger");
    printf("Native successes: queues created %u, retained %u, released %u; command events acquired %u, released %u\n",
           nq, queue_retains, queue_releases, event_acquisitions, event_releases);
    CHECK(fixture_heap(4) == 0, "native command still holds staging storage");
    CHECK(fixture_heap(5) == abandoned_staging, "staging storage leak");
    for (unsigned i = 0; i < ne; ++i) CHECK(!events[i].command, "unfinished native command");
    for (unsigned i = 0; i < ne; ++i) CHECK(!events[i].context, "leaked native event attachment");
    for (unsigned i = 0; i < nm; ++i) CHECK(!mems[i].context, "leaked native buffer attachment");
    for (unsigned i = 0; i < nc; ++i) {
        unsigned kept = 0;
        for (unsigned j = 0; j < nq; ++j) kept += queues[j].context == &contexts[i];
        CHECK(!contexts[i].app && contexts[i].attached == kept, "leaked context attachment");
    }
}
