/* SPDX-License-Identifier: Apache-2.0 */
/* Strict native model for OPENCL-019 samplers and mixed-resource arguments.
 *
 * Every production import is wrapped; unmodelled ones abort. Each reference
 * changing call and each assignment is appended to a per-thread ledger that
 * the tests compare exactly: +x retain, -x release, !x refused release, ~x
 * refused retain, =N:x assignment (x is bN buffer, iN image, sN sampler, v
 * scalar, L local), E enqueue, -e event release. The command model keeps
 * memory objects alive itself, as specified, but does NOT keep samplers
 * alive, like the runtimes observed to deviate: a sampler whose last
 * reference disappears under a pending command is reported. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { CONTEXTS = 8, OBJECTS = 256, KERNELS = 128, EVENTS = 64, SLOTS = 8, LEDGER = 4096 };
enum { UNSET, VALUE, LOCAL, MEMORY, SAMPLER };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id { int token; } device;
struct _cl_context { unsigned refs, attached; };
struct _cl_program { unsigned refs, kernels; cl_context context; };
struct _cl_mem { unsigned refs, image, number, fail_release, fail_retain, commands; cl_context context; };
struct _cl_sampler { unsigned refs, number, fail_release, fail_retain, retains, releases, abandoned, created; cl_context context;
                     cl_bool normalized; cl_addressing_mode addressing; cl_filter_mode filtering; };
struct slot { unsigned kind; cl_mem mem; cl_sampler sampler; };
struct _cl_kernel { unsigned refs, count, fail_release, unset; cl_int set_code; cl_program program;
                    struct slot slots[SLOTS]; };
struct _cl_command_queue { unsigned refs; cl_context context; };
struct _cl_event { unsigned refs, fail_release; cl_int status; cl_context context; struct slot slots[SLOTS]; };

static struct _cl_context contexts[CONTEXTS];
static struct _cl_program programs[CONTEXTS];
static struct _cl_mem mems[OBJECTS];
static struct _cl_sampler samplers[OBJECTS];
static struct _cl_kernel kernels[KERNELS];
static struct _cl_command_queue queues[CONTEXTS];
static struct _cl_event events[EVENTS];
static unsigned nc, np, nm, nb, ni, ns, nk, nq, ne, enqueues;
static _Thread_local char ledger[LEDGER];
static _Thread_local unsigned used;
static struct { unsigned mode; cl_int code; } creation;
static struct { cl_uint selector; unsigned mode; cl_ulong value; } override;
static struct { cl_int code; unsigned output; } launch;
static cl_int finish_code, status_code, wait_code;
static _Thread_local unsigned watching, fail_at, seen, fired;
static unsigned rendezvous_armed, arrivals, generation;
static const void *storage[2];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;

/* _Exit, because concurrent callers may fail at once. */
static void check(int valid, const char *message)
{ if (!valid) { fprintf(stderr, "sampler mock: %s\n", message); fflush(NULL); _Exit(1); } }
static void note(const char *format, unsigned a, const char *b, int c)
{
    int n = snprintf(ledger + used, LEDGER - used, format, a, b, c);
    check(n > 0 && used + (unsigned)n < LEDGER, "ledger overflow");
    used += (unsigned)n;
}
static void mark(const char *text) { note("%.0u%s%.0d", 0, text, 0); }
static void object(char op, char family, unsigned number)
{ char text[3] = {op, family, 0}; note("%2$s%1$u ", number, text, 0); }
#define MEM_LOG(op, m) object(op, (m)->image ? 'i' : 'b', (m)->number)
#define SAMPLER_LOG(op, s) object(op, 's', (s)->number)
static int is_mem(const void *h) { for (unsigned i = 0; i < nm; ++i) if (h == &mems[i]) return 1; return 0; }
static int is_sampler(const void *h) { for (unsigned i = 0; i < ns; ++i) if (h == &samplers[i]) return 1; return 0; }

/* --- Controls ------------------------------------------------------------- */
void mix_take(char *out, unsigned capacity)
{ check(used < capacity, "ledger storage"); memcpy(out, ledger, used); out[used] = 0; used = 0; }
cl_device_id mix_device(void) { return &device; }
unsigned mix_refs(cl_mem m) { check(is_mem(m), "memory identity"); return m->refs; }
unsigned smp_refs(cl_sampler s) { check(is_sampler(s), "sampler identity"); return s->refs; }
void mix_fail_release(cl_mem m, unsigned times) { m->fail_release = times; }
void smp_fail_release(cl_sampler s, unsigned times) { s->fail_release = times; }
void mix_fail_retain(cl_mem m) { m->fail_retain = 1; }
void smp_fail_retain(cl_sampler s, unsigned after) { s->fail_retain = after; }
void mix_count(cl_kernel k, cl_uint count) { check(count <= SLOTS, "slot count"); k->count = count; }
void mix_set_code(cl_kernel k, cl_int code, unsigned unset) { k->set_code = code; k->unset = unset; }
void mix_fail_kernel(cl_kernel k) { k->fail_release = 1; }
unsigned mix_kernel_refs(cl_kernel k) { return k->refs; }
void mix_rendezvous(void) { rendezvous_armed = 1; }
unsigned mix_generations(void) { return generation; }
void smp_create_mode(unsigned mode, cl_int code) { creation.mode = mode; creation.code = code; }
void smp_override(cl_uint selector, unsigned mode, cl_ulong value)
{ override.selector = selector; override.mode = mode; override.value = value; }
void smp_describe(cl_sampler s, cl_uint *normalized, cl_uint *addressing, cl_uint *filtering)
{ *normalized = s->normalized; *addressing = s->addressing; *filtering = s->filtering; }
void run_launch(cl_int code, unsigned output) { launch.code = code; launch.output = output; }
void run_finish(cl_int code) { finish_code = code; }
void run_status_code(cl_int code) { status_code = code; }
void run_wait(cl_int code) { wait_code = code; }
/* Report a status without finishing the command in the model. */
void run_status(cl_event e, cl_int status) { e->status = status; }

/* --- Allocation probe: heap here, secondary stack in mix.adb ------------- */
void mix_watch(unsigned on, unsigned fail) { watching = on; fail_at = fail; seen = 0; if (on) fired = 0; }
unsigned mix_fired(void) { return fired; }
unsigned mix_allocation(char kind)
{
    if (!watching) return 0;
    mark(kind == 'm' ? "@m " : "@s ");
    if (!fail_at || ++seen != fail_at) return 0;
    fired = 1; return 1;
}
void *__real___gnat_malloc(size_t);
/* An impossible request makes the real allocator raise Storage_Error. */
void *__wrap___gnat_malloc(size_t n) { return __real___gnat_malloc(mix_allocation('m') ? SIZE_MAX : n); }

/* Every acquisition is released or explicitly recovered after abandonment. */
void smp_account(unsigned *acquired, unsigned *released, unsigned *abandoned)
{
    *acquired = *released = *abandoned = 0;
    for (unsigned i = 0; i < ns; ++i) {
        *acquired += samplers[i].created + samplers[i].retains;
        *released += samplers[i].releases;
        *abandoned += samplers[i].abandoned;
    }
}
unsigned run_enqueues(void) { return enqueues; }
cl_event run_last_event(void) { check(ne > 0, "no event"); return &events[ne - 1]; }
void run_fail_event_release(cl_event e) { e->fail_release = 1; }
/* Complete a command: a sampler it uses must still exist. */
void run_complete(cl_event e, cl_int status)
{
    for (unsigned i = 0; i < SLOTS; ++i) {
        if (e->slots[i].kind == SAMPLER) check(e->slots[i].sampler->refs > 0, "sampler destroyed under a pending command");
        if (e->slots[i].kind == MEMORY) --e->slots[i].mem->commands;
    }
    e->status = status;
}
void mix_recover(cl_kernel k, cl_mem m, cl_sampler s)
{
    if (k) k->refs = 0;
    if (m) --m->refs;
    if (s) { check(s->refs, "recovering a reference that is not outstanding"); --s->refs; ++s->abandoned; }
}
void mix_done(void)
{
    for (unsigned i = 0; i < nm; ++i) check(!mems[i].refs && !mems[i].commands, "leaked memory object");
    for (unsigned i = 0; i < ns; ++i) {
        check(!samplers[i].refs, "leaked sampler");
        check(samplers[i].created + samplers[i].retains == samplers[i].releases + samplers[i].abandoned,
              "unaccounted sampler reference");
    }
    for (unsigned i = 0; i < nk; ++i) check(!kernels[i].refs, "leaked kernel");
    for (unsigned i = 0; i < ne; ++i) check(!events[i].refs, "leaked event");
    for (unsigned i = 0; i < nq; ++i) check(!queues[i].refs, "leaked queue");
    for (unsigned i = 0; i < nc; ++i) check(!contexts[i].refs, "leaked context owner");
    for (unsigned i = 0; i < np; ++i) check(!programs[i].refs, "leaked program");
}

/* --- Owners --------------------------------------------------------------- */
cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *p, cl_uint *total)
{ if (n && p) *p = &platform; if (total) *total = 1; return CL_SUCCESS; }
cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
    void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *), void *user, cl_int *code)
{
    check(p && n == 1 && d && d[0] == &device && !notify && !user && code && nc < CONTEXTS, "create context");
    cl_context c = &contexts[nc++]; c->refs = 1; *code = CL_SUCCESS; return c;
}
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{ check(c && c->refs, "release context"); --c->refs; return CL_SUCCESS; }
void __wrap_clCompileProgram(void);
void __wrap_clCompileProgram(void) { check(0, "unexpected clCompileProgram"); }
void __wrap_clLinkProgram(void);
void __wrap_clLinkProgram(void) { check(0, "unexpected clLinkProgram"); }
cl_int CL_API_CALL __wrap_clGetKernelArgInfo(cl_kernel k, cl_uint i, cl_kernel_arg_info key,
                                           size_t n, void *v, size_t *written)
{
    (void)k; (void)i; (void)key; (void)n; (void)v; (void)written;
    check(0, "unexpected clGetKernelArgInfo");
    return CL_INVALID_OPERATION;
}

void __wrap_clCreateProgramWithBinary(void);
void __wrap_clCreateProgramWithBinary(void) { check(0, "unexpected clCreateProgramWithBinary"); }

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s,
                                                       const size_t *lengths, cl_int *code)
{
    check(c && c->refs && n == 1 && s && lengths && code && np < CONTEXTS, "create program");
    cl_program p = &programs[np++]; *p = (struct _cl_program){1, 0, c}; *code = CL_SUCCESS; return p;
}
cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{ check(p && p->refs, "release program"); --p->refs; return CL_SUCCESS; }
cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *code)
{
    check(p && p->refs && name && code && nk < KERNELS, "create kernel");
    cl_kernel k = &kernels[nk++];
    *k = (struct _cl_kernel){.refs = 1, .count = 1, .program = p};
    *code = CL_SUCCESS; return k;
}
cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{
    check(k && k->refs, "duplicate kernel release");
    mark("-k ");
    if (k->fail_release) { --k->fail_release; return CL_OUT_OF_RESOURCES; }
    for (unsigned i = 0; i < SLOTS; ++i) {
        check(k->slots[i].kind != MEMORY || k->slots[i].mem->refs, "object released before kernel");
        check(k->slots[i].kind != SAMPLER || k->slots[i].sampler->refs, "object released before kernel");
    }
    --k->refs; return CL_SUCCESS;
}
cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context c, cl_mem_flags flags, size_t n, void *host, cl_int *code)
{
    check(c && c->refs && flags == CL_MEM_READ_WRITE && n && !host && code && nm < OBJECTS, "create buffer");
    cl_mem m = &mems[nm++]; *m = (struct _cl_mem){.refs = 1, .number = nb++, .context = c};
    *code = CL_SUCCESS; return m;
}
cl_mem CL_API_CALL __wrap_clCreateImage(cl_context c, cl_mem_flags flags, const cl_image_format *f,
                                       const cl_image_desc *d, void *host, cl_int *code)
{
    check(c && c->refs && flags && f && d && !host && code && nm < OBJECTS, "create image");
    cl_mem m = &mems[nm++]; *m = (struct _cl_mem){.refs = 1, .image = 1, .number = ni++, .context = c};
    *code = CL_SUCCESS; return m;
}
cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem m)
{
    check(is_mem(m), "memory retain of a non-memory identity");
    check(m->refs, "memory retain lifetime");
    if (m->fail_retain) { m->fail_retain = 0; MEM_LOG('~', m); return CL_OUT_OF_RESOURCES; }
    ++m->refs; MEM_LOG('+', m); return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem m)
{
    check(is_mem(m), "memory release of a non-memory identity");
    check(m->refs, "duplicate memory release");
    if (m->fail_release) { --m->fail_release; MEM_LOG('!', m); return CL_OUT_OF_HOST_MEMORY; }
    --m->refs; MEM_LOG('-', m); return CL_SUCCESS;
}
static cl_int reply(size_t n, void *out, size_t *written, const void *value, size_t width)
{
    check(n == width && out && written, "fixed information storage");
    memcpy(out, value, width); *written = width; return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem m, cl_mem_info key, size_t n, void *v, size_t *written)
{
    check(is_mem(m) && m->refs && key == CL_MEM_CONTEXT, "memory context query");
    return reply(n, v, written, &m->context, sizeof m->context);
}

/* --- Samplers ------------------------------------------------------------- */
cl_sampler CL_API_CALL __wrap_clCreateSampler(cl_context c, cl_bool normalized, cl_addressing_mode mode,
                                             cl_filter_mode filter, cl_int *code)
{
    check(c && c->refs && code && ns < OBJECTS, "create sampler context and status storage");
    check(normalized == CL_FALSE || normalized == CL_TRUE, "create sampler Boolean");
    cl_sampler s = &samplers[ns];
    *s = (struct _cl_sampler){.number = ns, .context = c, .normalized = normalized, .addressing = mode,
                             .filtering = filter};
    mark("Cs ");
    switch (creation.mode) {
    case 1: *code = creation.code; return NULL;
    case 2: *code = CL_SUCCESS; return NULL;
    case 3: *code = creation.code; ++ns; return s;
    case 4: return s;
    default: s->refs = 1; s->created = 1; ++ns; *code = CL_SUCCESS; return s;
    }
}
cl_int CL_API_CALL __wrap_clRetainSampler(cl_sampler s)
{
    check(is_sampler(s), "sampler retain of a non-sampler identity");
    check(s->refs, "sampler retain lifetime");
    if (s->fail_retain && !--s->fail_retain) { SAMPLER_LOG('~', s); return CL_OUT_OF_RESOURCES; }
    ++s->refs; ++s->retains; SAMPLER_LOG('+', s); return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clReleaseSampler(cl_sampler s)
{
    check(is_sampler(s), "sampler release of a non-sampler identity");
    check(s->refs, "duplicate sampler release");
    if (s->fail_release) { --s->fail_release; SAMPLER_LOG('!', s); return CL_OUT_OF_HOST_MEMORY; }
    --s->refs; ++s->releases; SAMPLER_LOG('-', s); return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetSamplerInfo(cl_sampler s, cl_sampler_info key, size_t n, void *out, size_t *written)
{
    check(is_sampler(s) && s->refs && out && written, "sampler information identity");
    cl_uint refs = s->refs;
    union { cl_uint u; cl_context c; } value = {0};
    size_t width = sizeof(cl_uint);
    switch (key) {
    case CL_SAMPLER_REFERENCE_COUNT: value.u = refs; mark("qr "); break;
    case CL_SAMPLER_CONTEXT: value.c = s->context; width = sizeof(cl_context); mark("qc "); break;
    case CL_SAMPLER_NORMALIZED_COORDS: value.u = s->normalized; mark("qn "); break;
    case CL_SAMPLER_ADDRESSING_MODE: value.u = s->addressing; mark("qa "); break;
    case CL_SAMPLER_FILTER_MODE: value.u = s->filtering; mark("qf "); break;
    default: check(0, "unknown sampler selector");
    }
    check(n == width, "sampler information width");
    if (override.selector == key) {
        switch (override.mode) {
        case 1: *written = width - 1; return CL_SUCCESS;
        case 2: return (cl_int)override.value;
        case 3: if (width == sizeof value.c) value.c = NULL; else value.u = (cl_uint)override.value; break;
        case 4: *written = width; return CL_SUCCESS;
        case 5: memcpy(out, &value, width); *written = width + 4; return CL_SUCCESS;
        }
    }
    memcpy(out, &value, width); *written = width; return CL_SUCCESS;
}

/* --- Arguments ------------------------------------------------------------ */
/* Both callers must be inside the assignment before either storage is read. */
static void meet(const void *value)
{
    check(!pthread_mutex_lock(&lock), "rendezvous lock");
    unsigned current = generation;
    storage[arrivals++] = value;
    if (arrivals == 2) {
        const unsigned char *a = storage[0], *b = storage[1];
        check(a && b && (a + sizeof(void *) <= b || b + sizeof(void *) <= a),
              "concurrent callers share native handle storage");
        arrivals = 0; ++generation;
        check(!pthread_cond_broadcast(&arrived), "rendezvous wake");
    } else {
        while (current == generation) check(!pthread_cond_wait(&arrived, &lock), "rendezvous wait");
    }
    check(!pthread_mutex_unlock(&lock), "rendezvous unlock");
}
cl_int CL_API_CALL __wrap_clSetKernelArg(cl_kernel k, cl_uint index, size_t n, const void *value)
{
    check(k && k->refs, "assignment kernel identity");
    check(index < k->count, "exact argument index");
    struct slot next = {0};
    char text[12];
    if (rendezvous_armed) meet(value);
    if (!value) {
        check(n, "local argument size");
        next.kind = LOCAL; strcpy(text, "L");
    } else if (n == sizeof(cl_int)) {
        next.kind = VALUE; strcpy(text, "v");
    } else {
        void *handle;
        check(n == sizeof(void *), "exact object argument size");
        check((uintptr_t)value % _Alignof(void *) == 0, "handle storage alignment");
        memcpy(&handle, value, sizeof handle);
        if (is_mem(handle)) {
            next.kind = MEMORY; next.mem = handle;
            check(next.mem->refs && next.mem->context == k->program->context, "live same-context memory object");
            snprintf(text, sizeof text, "%c%u", next.mem->image ? 'i' : 'b', next.mem->number);
        } else if (is_sampler(handle)) {
            next.kind = SAMPLER; next.sampler = handle;
            check(next.sampler->refs && next.sampler->context == k->program->context, "live same-context sampler");
            snprintf(text, sizeof text, "s%u", next.sampler->number);
        } else check(0, "exact object handle indirection and identity");
    }
    for (unsigned i = 0; i < SLOTS; ++i) {
        check(k->slots[i].kind != MEMORY || k->slots[i].mem->refs, "premature previous release");
        check(k->slots[i].kind != SAMPLER || k->slots[i].sampler->refs, "premature previous release");
    }
    cl_int code = k->set_code;
    note("=%u:%s", index, text, 0);
    if (code) note("(%3$d)", 0, "", code);
    mark(" ");
    if (code == CL_SUCCESS) k->slots[index] = next;
    else if (k->unset) k->slots[index] = (struct slot){0};
    k->set_code = 0; k->unset = 0;
    return code;
}
cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t n, void *v, size_t *written)
{
    check(k && k->refs, "kernel information identity");
    if (key == CL_KERNEL_NUM_ARGS) return reply(n, v, written, &k->count, sizeof k->count);
    if (key == CL_KERNEL_CONTEXT)
        return reply(n, v, written, &k->program->context, sizeof k->program->context);
    check(key == CL_KERNEL_PROGRAM, "kernel selector");
    return reply(n, v, written, &k->program, sizeof k->program);
}

/* --- Launch model --------------------------------------------------------- */
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                         cl_command_queue_properties flags, cl_int *code)
{
    check(c && c->refs && d == &device && !flags && code && nq < CONTEXTS, "create queue");
    cl_command_queue q = &queues[nq++]; *q = (struct _cl_command_queue){1, c}; *code = CL_SUCCESS; return q;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{ check(q && q->refs, "release queue"); --q->refs; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info key, size_t n, void *v,
                                               size_t *written)
{
    static const cl_device_id selected = &device;
    check(q && q->refs, "queue query");
    if (key == CL_QUEUE_CONTEXT) return reply(n, v, written, &q->context, sizeof q->context);
    check(key == CL_QUEUE_DEVICE, "queue selector");
    return reply(n, v, written, &selected, sizeof selected);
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
cl_int CL_API_CALL __wrap_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim,
    const size_t *offset, const size_t *global, const size_t *local, cl_uint count, const cl_event *wait,
    cl_event *event)
{
    check(q && q->refs && k && k->refs && dim == 1 && !offset && global && !local && !count && !wait,
          "launch arguments");
    ++enqueues;
    note("E%.0u%s%.0d ", 0, "", 0);
    /* Output 2: a failure which nevertheless writes an event, so the command may exist. */
    if (launch.code && launch.output != 2) return launch.code;
    if (event) {
        check(ne < EVENTS, "events");
        cl_event e = &events[ne++];
        *e = (struct _cl_event){.refs = 1, .status = CL_QUEUED, .context = q->context};
        memcpy(e->slots, k->slots, sizeof e->slots);
        for (unsigned i = 0; i < SLOTS; ++i) if (e->slots[i].kind == MEMORY) ++e->slots[i].mem->commands;
        if (launch.output) { e->refs = 0; for (unsigned i = 0; i < SLOTS; ++i)
                                 if (e->slots[i].kind == MEMORY) --e->slots[i].mem->commands; }
        if (launch.output != 1) *event = e;
    }
    return launch.code;
}
cl_int CL_API_CALL __wrap_clGetEventInfo(cl_event e, cl_event_info key, size_t n, void *v, size_t *written)
{
    check(e && e->refs, "event query");
    if (key == CL_EVENT_CONTEXT) { mark("qx "); return reply(n, v, written, &e->context, sizeof e->context); }
    check(key == CL_EVENT_COMMAND_EXECUTION_STATUS, "event status query");
    mark("qe ");
    if (status_code) return status_code;
    return reply(n, v, written, &e->status, sizeof e->status);
}
cl_int CL_API_CALL __wrap_clReleaseEvent(cl_event e)
{
    check(e && e->refs, "duplicate event release");
    if (e->fail_release) { --e->fail_release; mark("!e "); return CL_OUT_OF_HOST_MEMORY; }
    --e->refs; mark("-e "); return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clFinish(cl_command_queue q)
{ check(q && q->refs, "finish queue"); mark("F "); return finish_code; }
cl_int CL_API_CALL __wrap_clWaitForEvents(cl_uint n, const cl_event *list)
{
    check(n == 1 && list && list[0] && list[0]->refs, "wait list");
    mark("W ");
    if (wait_code) return wait_code;
    if (list[0]->status > 0) run_complete(list[0], CL_COMPLETE);
    return list[0]->status < 0 ? CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST : CL_SUCCESS;
}

/* Every other production import is unexpected. */
#define UNEXPECTED(name) void __wrap_##name(void); void __wrap_##name(void) { check(0, "unexpected " #name); }
UNEXPECTED(clBuildProgram) UNEXPECTED(clCreateCommandQueueWithProperties) UNEXPECTED(clCreateContextFromType)
UNEXPECTED(clEnqueueBarrierWithWaitList) UNEXPECTED(clEnqueueCopyBuffer) UNEXPECTED(clEnqueueCopyBufferRect)
UNEXPECTED(clEnqueueCopyBufferToImage) UNEXPECTED(clEnqueueCopyImage) UNEXPECTED(clEnqueueCopyImageToBuffer)
UNEXPECTED(clEnqueueFillBuffer) UNEXPECTED(clEnqueueFillImage) UNEXPECTED(clEnqueueMapBuffer)
UNEXPECTED(clEnqueueMarkerWithWaitList) UNEXPECTED(clEnqueueReadBuffer) UNEXPECTED(clEnqueueReadImage)
UNEXPECTED(clEnqueueUnmapMemObject) UNEXPECTED(clEnqueueWriteBuffer) UNEXPECTED(clEnqueueWriteImage)
UNEXPECTED(clFlush) UNEXPECTED(clGetContextInfo) UNEXPECTED(clGetDeviceIDs) UNEXPECTED(clGetEventProfilingInfo)
UNEXPECTED(clGetImageInfo) UNEXPECTED(clGetPlatformInfo) UNEXPECTED(clGetProgramInfo)
UNEXPECTED(clGetSupportedImageFormats) UNEXPECTED(clRetainCommandQueue) UNEXPECTED(clRetainContext)
UNEXPECTED(clRetainEvent) UNEXPECTED(clRetainKernel) UNEXPECTED(clRetainProgram)
UNEXPECTED(clCreateUserEvent) UNEXPECTED(clSetUserEventStatus)
UNEXPECTED(clCreateSubDevices) UNEXPECTED(clRetainDevice) UNEXPECTED(clReleaseDevice)

/* Ledger number of a live or released identity within its family. */
unsigned mix_number(const void *h)
{
    if (is_mem(h)) return ((const struct _cl_mem *)h)->number;
    check(is_sampler(h), "number of an unknown identity");
    return ((const struct _cl_sampler *)h)->number;
}
