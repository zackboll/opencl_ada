/* SPDX-License-Identifier: Apache-2.0 */
/* Deterministic native model for OPENCL-016 mapped regions.
 *
 * Mapped storage lives on private pages followed by a guard page. Read-only
 * maps are PROT_READ, an accepted unmap makes the pages PROT_NONE at once,
 * so host access after unmap acceptance, writes through read-only maps and
 * accesses past the region fault into a named diagnostic. References are
 * counted exactly: a buffer or queue whose last reference is released while
 * a mapping or pending unmap still needs it aborts. Unmap effects apply only
 * when clFinish completes the queue. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define WRAP(name) extern __typeof__(name) __wrap_##name;
WRAP(clGetPlatformIDs) WRAP(clGetDeviceIDs) WRAP(clCreateContextFromType) WRAP(clRetainContext)
WRAP(clReleaseContext) WRAP(clCreateCommandQueue) WRAP(clRetainCommandQueue) WRAP(clReleaseCommandQueue)
WRAP(clGetCommandQueueInfo) WRAP(clFlush) WRAP(clFinish) WRAP(clCreateBuffer) WRAP(clRetainMemObject)
WRAP(clReleaseMemObject) WRAP(clGetMemObjectInfo) WRAP(clEnqueueMapBuffer) WRAP(clEnqueueUnmapMemObject)
WRAP(clRetainEvent) WRAP(clReleaseEvent) WRAP(clGetEventInfo)
#undef WRAP

/* Mapping states. UNKNOWN: a contradictory map response, never adoptable.
 * ORPHANED: still mapped after a failed unmap enqueue the binding will not
 * retry; access has ended and the buffer remains needed. */
enum { MAPPED = 1, UNMAP_QUEUED, UNMAPPED, COMMAND_FAILED, UNKNOWN, ORPHANED };
enum { SLOTS = 16, CANARY = 0xC5 };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
struct _cl_context { unsigned refs; };
struct _cl_command_queue { cl_context parent; unsigned refs; };
struct _cl_mem { cl_context parent; unsigned refs, maps; size_t size; unsigned char bytes[256]; };
struct _cl_event { unsigned refs, foreign; cl_int status; };
struct mapping {
    cl_mem mem; cl_command_queue queue; unsigned char *base, *ptr; size_t data, offset, size;
    cl_map_flags flags; int state; cl_event event; cl_int outcome;
};

static _Thread_local struct {
    struct _cl_context contexts[SLOTS]; struct _cl_command_queue queues[SLOTS];
    struct _cl_mem mems[SLOTS]; struct _cl_event events[SLOTS]; struct mapping maps[SLOTS];
    unsigned nc, nq, nm, ne, nmap;
    struct { cl_command_queue queue; cl_mem mem; cl_map_flags flags; size_t offset, size;
             unsigned mode; cl_int code; } map;
    struct { unsigned armed, mode; cl_int code; } unmap;
    cl_int finish, outcome, retain_mem, retain_queue, release_mem, release_queue, release_event, event_query;
    unsigned raise, rendezvous, finishes, map_calls, unmap_calls;
    struct { const void *item; cl_uint selector; cl_int code; } info;
} s;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static unsigned arrivals, generation;
static size_t page;
extern void map_raise(void);

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "map mock: %s\n", message); fflush(stderr); _exit(1); }
}

static void say(const char *message)
{
    static const char prefix[] = "map mock: ";
    if (write(2, prefix, sizeof prefix - 1) < 0 || write(2, message, strlen(message)) < 0) _exit(2);
    if (write(2, "\n", 1) < 0) _exit(2);
    _exit(1);
}

/* Classify a fault on a fixture page using async-signal-safe calls only. */
static void fault(int signal, siginfo_t *info, void *context)
{
    (void)signal; (void)context;
    const unsigned char *at = info->si_addr;
    for (unsigned i = 0; i < s.nmap; ++i) {
        const struct mapping *m = &s.maps[i];
        if (!m->base || at < m->base || at >= m->base + m->data + page) continue;
        if (m->state == UNKNOWN) say("host access to an unadopted mapping");
        if (m->state != MAPPED) say("host access after unmap acceptance");
        if (at < m->ptr || at >= m->ptr + m->size) say("host access outside mapped region");
        if (m->flags == CL_MAP_READ) say("host write to read-only mapping");
        say("unexpected fault in mapped region");
    }
    say("unexpected memory fault");
}

static void setup(void)
{
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_sigaction = fault;
    action.sa_flags = SA_SIGINFO;
    sigemptyset(&action.sa_mask);
    check(sigaction(SIGSEGV, &action, NULL) == 0 && sigaction(SIGBUS, &action, NULL) == 0, "fault handler");
    page = (size_t)sysconf(_SC_PAGESIZE);
}

static void protect(struct mapping *m, int mode)
{ check(mprotect(m->base, m->data, mode) == 0, "fixture page protection"); }

/* A buffer is needed while a mapping may exist; a queue while it holds a
 * mapped region's future unmap or an unmap not yet finished. */
static int needs_mem(cl_mem m)
{
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].mem == m && s.maps[i].state != UNMAPPED) return 1;
    return 0;
}
static int needs_queue(cl_command_queue q)
{
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].queue == q && (s.maps[i].state == MAPPED || s.maps[i].state == UNMAP_QUEUED)) return 1;
    return 0;
}

/* No test owner releases a buffer or queue while that buffer's unmap is
 * unresolved (accepted, failed, orphaned or contradictory), so any release
 * in that window comes from the region and is premature. */
static int unresolved_mem(cl_mem m)
{
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].mem == m && s.maps[i].state >= UNMAP_QUEUED && s.maps[i].state != UNMAPPED) return 1;
    return 0;
}
static int unresolved_queue(cl_command_queue q)
{
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].queue == q && s.maps[i].state == UNMAP_QUEUED) return 1;
    return 0;
}

/* --- Scenario control from Ada ------------------------------------------- */
/* Map modes: 0 success; 1 failure (code, null); 2 success with null;
 * 3 failure with an address; 4 no status written, address returned. */
void fixture_expect_map(cl_command_queue q, cl_mem m, cl_map_flags flags, size_t offset, size_t size,
                        unsigned mode, cl_int code)
{
    check(pthread_once(&once, setup) == 0, "fixture setup");
    check(!s.map.queue, "map already expected");
    s.map.queue = q; s.map.mem = m; s.map.flags = flags; s.map.offset = offset; s.map.size = size;
    s.map.mode = mode; s.map.code = code;
}
/* Unmap modes: 0 accepted with event; 1 rejected without event;
 * 2 accepted without event; 3 rejected with an unexpected event. */
void fixture_expect_unmap(unsigned mode, cl_int code)
{ check(!s.unmap.armed, "unmap already expected"); s.unmap.armed = 1; s.unmap.mode = mode; s.unmap.code = code; }
/* Execution status the next accepted unmap reaches at clFinish. */
void fixture_unmap_outcome(cl_int status) { s.outcome = status; }
void fixture_finish(cl_int code) { s.finish = code; }
void fixture_finish_raise(void) { s.raise = 1; }
void fixture_retain_failures(cl_int mem, cl_int queue) { s.retain_mem = mem; s.retain_queue = queue; }
void fixture_release_failures(cl_int mem, cl_int queue, cl_int event)
{ s.release_mem = mem; s.release_queue = queue; s.release_event = event; }
void fixture_event_query(cl_int code) { s.event_query = code; }
void fixture_info(const void *item, cl_uint selector, cl_int code)
{ s.info.item = item; s.info.selector = selector; s.info.code = code; }
void fixture_rendezvous(void) { s.rendezvous = 1; }
unsigned fixture_mem_refs(cl_mem m) { return m->refs; }
unsigned fixture_queue_refs(cl_command_queue q) { return q->refs; }
unsigned fixture_map_count(cl_mem m) { return m->maps; }
unsigned fixture_map_calls(void) { return s.map_calls; }
unsigned fixture_unmap_calls(void) { return s.unmap_calls; }
unsigned fixture_finishes(void) { return s.finishes; }
unsigned fixture_live_events(void)
{ unsigned n = 0; for (unsigned i = 0; i < s.ne; ++i) n += !s.events[i].foreign && s.events[i].refs; return n; }
void fixture_bytes(cl_mem m, unsigned char *out, size_t n) { check(n <= sizeof m->bytes, "byte view"); memcpy(out, m->bytes, n); }
void fixture_load(cl_mem m, const unsigned char *in, size_t n) { check(n <= sizeof m->bytes, "byte load"); memcpy(m->bytes, in, n); }

/* After a test has asserted a deliberate abandonment, acknowledge it: the
 * unresolved mapping of m is retired in the model and the abandoned buffer
 * (and, if non-null, queue and event) references are dropped. */
void fixture_forgive(cl_mem m, cl_command_queue q)
{
    unsigned retired = 0;
    for (unsigned i = 0; i < s.nmap; ++i) {
        struct mapping *r = &s.maps[i];
        if (r->mem != m || r->state == UNMAPPED) continue;
        if (r->event && r->event->refs && r->state == UNMAP_QUEUED) --r->event->refs;
        r->state = UNMAPPED;
        ++retired;
    }
    /* At most one unresolved mapping; none when only the proof was missing. */
    check(retired <= 1 && m->refs > 1, "forgiving an unabandoned buffer reference");
    --m->refs;
    if (q) { check(q->refs > 1, "forgiving an unabandoned queue reference"); --q->refs; }
}

void fixture_done(void)
{
    check(!s.map.queue && !s.unmap.armed && !s.finish && !s.raise && !s.retain_mem && !s.retain_queue &&
          !s.release_mem && !s.release_queue && !s.release_event && !s.event_query && !s.info.item &&
          !s.rendezvous && !s.outcome, "expected operation not called");
    for (unsigned i = 0; i < s.ne; ++i) {
        int abandoned = 0;  /* An unresolved unmap's event is deliberately kept. */
        for (unsigned j = 0; j < s.nmap; ++j)
            abandoned |= s.maps[j].event == &s.events[i] && s.maps[j].state == UNMAP_QUEUED;
        check(s.events[i].foreign || !s.events[i].refs || abandoned, "leaked event reference");
    }
    for (unsigned i = 0; i < s.nm; ++i)
        check(!s.mems[i].refs || needs_mem(&s.mems[i]), "leaked buffer reference");
    for (unsigned i = 0; i < s.nq; ++i)
        check(!s.queues[i].refs || needs_queue(&s.queues[i]), "leaked queue reference");
    for (unsigned i = 0; i < s.nc; ++i) check(!s.contexts[i].refs, "leaked context reference");
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].base) check(munmap(s.maps[i].base, s.maps[i].data + page) == 0, "fixture page release");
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
cl_int CL_API_CALL __wrap_clRetainContext(cl_context c) { (void)c; check(0, "unexpected context retain"); return 0; }
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "context released too often"); --c->refs; return CL_SUCCESS; }

cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *status)
{
    check(c && c->refs && d == &device && !flags && status && s.nq < SLOTS, "queue creation arguments");
    cl_command_queue q = &s.queues[s.nq++];
    q->parent = c;
    q->refs = 1;
    *status = CL_SUCCESS;
    return q;
}
cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{
    check(q && q->refs, "retain of a released queue");
    if (s.retain_queue) { cl_int code = s.retain_queue; s.retain_queue = 0; return code; }
    ++q->refs;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    check(q && q->refs, "queue released too often");
    if (s.release_queue) { cl_int code = s.release_queue; s.release_queue = 0; return code; }
    check(!unresolved_queue(q) && (q->refs > 1 || !needs_queue(q)), "premature queue release");
    --q->refs;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clFlush(cl_command_queue q) { (void)q; check(0, "unexpected flush"); return 0; }

cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t size, void *host, cl_int *status)
{
    check(c && c->refs && flags == CL_MEM_READ_WRITE && size <= 256 && !host && status && s.nm < SLOTS,
          "buffer creation arguments");
    cl_mem m = &s.mems[s.nm++];
    m->parent = c; m->refs = 1; m->size = size;
    memset(m->bytes, 0xA6, sizeof m->bytes);
    *status = CL_SUCCESS;
    return m;
}
cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{
    check(m && m->refs, "retain of a released buffer");
    if (s.retain_mem) { cl_int code = s.retain_mem; s.retain_mem = 0; return code; }
    ++m->refs;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(m && m->refs, "buffer released too often");
    if (s.release_mem) { cl_int code = s.release_mem; s.release_mem = 0; return code; }
    check(!unresolved_mem(m) && (m->refs > 1 || !needs_mem(m)), "premature buffer release");
    --m->refs;
    return CL_SUCCESS;
}

static cl_int info(const void *item, cl_uint selector, size_t cap, void *data, size_t *written,
                   const void *value, size_t width)
{
    if (s.info.item == item && s.info.selector == selector) {
        cl_int code = s.info.code;
        s.info.item = NULL;
        if (code) return code;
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
    return info(q, selector, cap, data, written, &q->parent, sizeof q->parent);
}
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info selector, size_t cap, void *data, size_t *written)
{
    check(m && m->refs, "buffer query handle");
    if (selector == CL_MEM_SIZE) return info(m, selector, cap, data, written, &m->size, sizeof m->size);
    if (selector == CL_MEM_CONTEXT) return info(m, selector, cap, data, written, &m->parent, sizeof m->parent);
    check(0, "unexpected buffer selector (map count is never a decision input)");
    return CL_INVALID_VALUE;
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

void *CL_API_CALL __wrap_clEnqueueMapBuffer(cl_command_queue q, cl_mem m, cl_bool blocking, cl_map_flags flags,
                                            size_t offset, size_t size, cl_uint count, const cl_event *list,
                                            cl_event *event, cl_int *errcode)
{
    check(s.map.queue != NULL, "unexpected map (local rejection bypassed)");
    ++s.map_calls;
    check(q == s.map.queue && m == s.map.mem, "wrong map queue/buffer");
    check(q->refs >= 2 && m->refs >= 2, "map without independent references");
    check(q->parent == m->parent, "map context mismatch reached native call");
    check(blocking == CL_TRUE, "nonblocking managed map");
    check(flags == s.map.flags, "wrong map flags");
    check(flags == CL_MAP_READ || flags == CL_MAP_WRITE || flags == (CL_MAP_READ | CL_MAP_WRITE) ||
          flags == CL_MAP_WRITE_INVALIDATE_REGION, "invalid map flags reached native call");
    check(offset == s.map.offset && size == s.map.size, "wrong map offset/size");
    check(size && offset <= m->size && size <= m->size - offset, "map range reached native call");
    check(!count && !list && !event, "non-null map event arguments");
    check(errcode != NULL, "map status not requested");
    unsigned mode = s.map.mode;
    cl_int code = s.map.code;
    s.map.queue = NULL;
    rendezvous();
    if (mode == 1) { *errcode = code; return NULL; }
    check(s.nmap < SLOTS, "mapping slots");
    if (mode == 2) {
        /* Success with null: whether a mapping exists is unknown, so the
         * buffer must never be released. A ghost record has no pages. */
        struct mapping *ghost = &s.maps[s.nmap++];
        ghost->mem = m; ghost->queue = q; ghost->state = UNKNOWN;
        *errcode = CL_SUCCESS;
        return NULL;
    }
    struct mapping *r = &s.maps[s.nmap++];
    r->data = (offset % 8 + size + page - 1) / page * page;
    r->base = mmap(NULL, r->data + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    check(r->base != MAP_FAILED, "fixture pages");
    check(mprotect(r->base + r->data, page, PROT_NONE) == 0, "guard page");
    /* The region ends exactly at the guard page, so one byte past faults. */
    r->ptr = r->base + r->data - size;
    r->mem = m; r->queue = q; r->offset = offset; r->size = size; r->flags = flags;
    if (flags == CL_MAP_WRITE_INVALIDATE_REGION) memset(r->ptr, CANARY, size);
    else memcpy(r->ptr, m->bytes + offset, size);
    if (mode == 3 || mode == 4) {
        r->state = UNKNOWN;
        protect(r, PROT_NONE);
        if (mode == 3) *errcode = code;
        return r->ptr;
    }
    r->state = MAPPED;
    ++m->maps;
    if (flags == CL_MAP_READ) protect(r, PROT_READ);
    *errcode = CL_SUCCESS;
    return r->ptr;
}

static cl_event new_event(cl_int status, unsigned foreign)
{
    check(s.ne < SLOTS, "event slots");
    cl_event e = &s.events[s.ne++];
    e->refs = 1; e->foreign = foreign; e->status = status;
    return e;
}

cl_int CL_API_CALL __wrap_clEnqueueUnmapMemObject(cl_command_queue q, cl_mem m, void *mapped, cl_uint count,
                                                  const cl_event *list, cl_event *event)
{
    check(s.unmap.armed, "unexpected or duplicate unmap submission");
    ++s.unmap_calls;
    s.unmap.armed = 0;
    check(q && q->refs && m && m->refs, "unmap on a released queue or buffer");
    check(!count && !list, "non-null unmap wait list");
    check(event != NULL, "unmap event not requested");
    struct mapping *r = NULL;
    for (unsigned i = 0; i < s.nmap; ++i)
        if (s.maps[i].ptr == mapped && s.maps[i].mem == m) r = &s.maps[i];
    check(r != NULL, "unmap pointer not returned by a map of this buffer");
    check(r->state == MAPPED, "duplicate unmap submission");
    check(q == r->queue, "unmap on a different queue");
    if (s.unmap.mode == 1) return s.unmap.code;
    if (s.unmap.mode == 3) {
        r->state = ORPHANED;
        protect(r, PROT_NONE);
        *event = new_event(CL_QUEUED, 1);
        return s.unmap.code;
    }
    /* Accepted: the specification treats host accesses as complete now. */
    r->state = UNMAP_QUEUED;
    protect(r, PROT_NONE);
    r->outcome = s.outcome;
    s.outcome = 0;
    if (s.unmap.mode == 0) { r->event = new_event(CL_QUEUED, 0); *event = r->event; }
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{
    check(q && q->refs, "finish on a released queue");
    ++s.finishes;
    if (s.raise) { s.raise = 0; map_raise(); }
    if (s.finish) { cl_int code = s.finish; s.finish = 0; return code; }
    for (unsigned i = 0; i < s.nmap; ++i) {
        struct mapping *r = &s.maps[i];
        if (r->queue != q || r->state != UNMAP_QUEUED) continue;
        if (r->outcome != 0) {
            /* Failed, or contradictory nonterminal status after Finish. */
            r->state = COMMAND_FAILED;
            if (r->event) r->event->status = r->outcome;
            continue;
        }
        if (r->flags != CL_MAP_READ) {
            /* The device side reads back the host bytes; the host lost access
             * at acceptance, so only the model lifts the protection here. */
            protect(r, PROT_READ);
            memcpy(r->mem->bytes + r->offset, r->ptr, r->size);
            protect(r, PROT_NONE);
        }
        r->state = UNMAPPED;
        --r->mem->maps;
        if (r->event) r->event->status = CL_COMPLETE;
    }
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clRetainEvent(cl_event e) { (void)e; check(0, "unexpected event retain"); return 0; }
cl_int CL_API_CALL __wrap_clReleaseEvent(cl_event e)
{
    check(e && e->refs && !e->foreign, "release of an unowned or released event");
    if (s.release_event) { cl_int code = s.release_event; s.release_event = 0; return code; }
    --e->refs;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetEventInfo(cl_event e, cl_event_info selector, size_t cap, void *data, size_t *written)
{
    check(e && e->refs && !e->foreign, "query of an unowned or released event");
    check(selector == CL_EVENT_COMMAND_EXECUTION_STATUS, "unexpected event selector");
    if (s.event_query) { cl_int code = s.event_query; s.event_query = 0; return code; }
    check(cap == sizeof(cl_int) && data && written, "event query storage");
    memcpy(data, &e->status, sizeof(cl_int));
    *written = sizeof(cl_int);
    return CL_SUCCESS;
}
