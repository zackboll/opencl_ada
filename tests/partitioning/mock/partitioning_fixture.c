/* SPDX-License-Identifier: Apache-2.0 */
/* Strict native model for OPENCL-021 device partitioning.
 *
 * Every production import is wrapped; unmodelled ones abort. Devices count
 * application references and attachments (contexts, queues) separately and are
 * deleted when both are zero. State changing calls are appended to a
 * per-thread ledger that the tests compare exactly:
 *   N:x[words]>n   count-only clCreateSubDevices, N:x[words]!C refused
 *   C:x[words]>s,s creating call, C:x[words]!C refused
 *   T:s retain     R:s release, R:s!C refused release
 *   +cN[devices] -cN context, +qN:s -qN queue
 * The model aborts on what OpenCL or the binding contract forbids: releasing or
 * retaining a root device, releasing an unowned reference, using a deleted
 * device, a property list shorter than its terminators, and any allocation
 * between acquiring references and recording them. */
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { DEVICES = 96, CONTEXTS = 8, QUEUES = 8, WORDS = 32, LEDGER = 4096, BLOCKS = 16, SCRIPTS = 2 };
static struct _cl_platform_id { int token; } platform;
static struct _cl_device_id {
    unsigned number, root, refs, attachments, untrusted;
    cl_uint units, maximum;
    cl_device_id parent;
    cl_device_partition_property type[WORDS];
    unsigned type_words;
} root_device, devices[DEVICES];
static struct _cl_context { unsigned refs, number, count; cl_device_id members[WORDS]; } contexts[CONTEXTS];
static struct _cl_command_queue { unsigned refs, number; cl_device_id device; cl_context context; } queues[QUEUES];
static unsigned nd, nc, nq;
static unsigned long calls, creating_calls, acquired, released, abandoned_total;
static struct { cl_uint units, maximum; cl_device_affinity_domain affinity; cl_uint parts; } caps = {8, 8, 37, 2};
static struct { cl_device_info key; cl_device_partition_property words[WORDS]; unsigned n; } script[SCRIPTS];
static struct { cl_device_info key; unsigned mode, step; cl_int code; } fault;
static struct { unsigned mode; cl_uint value; cl_int code; } count_control;
static struct { unsigned mode; cl_int code; } create_control;
static struct { unsigned number, count; cl_int code; } release_faults[4];
static cl_int retain_code;
static unsigned armed, arrivals[2], generation[2];
static const void *seen[2], *seen_list[2];
static _Thread_local char ledger[LEDGER];
static _Thread_local unsigned used, window, fail_after_count, fail_next;
static _Thread_local struct { const char *start; size_t size; } blocks[BLOCKS];
static _Thread_local unsigned next_block;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t arrived = PTHREAD_COND_INITIALIZER;

static void check(int valid, const char *message)
{ if (!valid) { fprintf(stderr, "partitioning mock: %s\n", message); fflush(NULL); _Exit(1); } }
static void lock_model(void) { check(!pthread_mutex_lock(&lock), "lock"); }
static void unlock_model(void) { check(!pthread_mutex_unlock(&lock), "unlock"); }
#define NOTE(...) do { int n_ = snprintf(ledger + used, LEDGER - used, __VA_ARGS__); \
    check(n_ > 0 && used + (unsigned)n_ < LEDGER, "ledger overflow"); used += (unsigned)n_; } while (0)

/* --- Allocation instrumentation --------------------------------------------- */
void *__real___gnat_malloc(size_t);
/* An impossible request makes the real allocator raise Storage_Error. */
void *__wrap___gnat_malloc(size_t n)
{
    check(!window, "allocation after native acquisition");
    if (fail_next) { fail_next = 0; return __real___gnat_malloc(SIZE_MAX); }
    char *p = __real___gnat_malloc(n);
    blocks[next_block % BLOCKS].start = p; blocks[next_block % BLOCKS].size = n; ++next_block;
    return p;
}
/* The bytes available from p in a recorded allocation, or SIZE_MAX (stack). */
static size_t room(const void *p)
{
    for (unsigned i = 0; i < BLOCKS && i < next_block; ++i) {
        const unsigned at = (next_block - 1 - i) % BLOCKS;
        const char *c = p;
        if (blocks[at].start && c >= blocks[at].start && c < blocks[at].start + blocks[at].size)
            return (size_t)(blocks[at].start + blocks[at].size - c);
    }
    return SIZE_MAX;
}

/* --- Identities ------------------------------------------------------------- */
static int known(cl_device_id d)
{ return d == &root_device || (d >= devices && d < devices + nd); }
static void live(cl_device_id d, const char *use)
{ check(known(d) && (d->root || d->refs || d->attachments), use); }
static const char *name(cl_device_id d)
{
    static _Thread_local char text[8][16];
    static _Thread_local unsigned at;
    char *out = text[at++ % 8];
    if (d == &root_device) snprintf(out, 16, "r"); else snprintf(out, 16, "s%u", d->number);
    return out;
}

/* --- Test controls ---------------------------------------------------------- */
void pm_root(cl_uint units, cl_uint maximum, uint64_t affinity, cl_uint parts)
{ caps.units = units; caps.maximum = maximum; caps.affinity = affinity; caps.parts = parts; }
void pm_script(cl_uint key, const cl_device_partition_property *words, cl_uint n)
{
    const unsigned at = key == CL_DEVICE_PARTITION_TYPE;
    check(n <= WORDS, "script capacity");
    script[at].key = key; script[at].n = n;
    if (n) memcpy(script[at].words, words, n * sizeof *words);
}
void pm_query(cl_uint key, cl_uint mode, cl_int code)
{ fault.key = key; fault.mode = mode; fault.code = code; fault.step = 0; }
void pm_count(cl_uint mode, cl_uint value, cl_int code)
{ count_control.mode = mode; count_control.value = value; count_control.code = code; }
void pm_create(cl_uint mode, cl_int code) { create_control.mode = mode; create_control.code = code; }
void pm_refuse_release(cl_uint number, cl_uint times, cl_int code)
{
    for (unsigned i = 0; i < 4; ++i)
        if (!release_faults[i].count) {
            release_faults[i].number = number; release_faults[i].count = times; release_faults[i].code = code;
            return;
        }
    check(0, "release fault capacity");
}
void pm_refuse_retain(cl_int code) { retain_code = code; }
void pm_fail_allocation(cl_uint phase) { if (phase == 1) fail_after_count = 1; else fail_next = 1; }
void pm_end_window(void) { window = 0; }
void pm_arm(cl_uint mask) { armed = mask; }
cl_uint pm_number(cl_device_id d) { check(known(d) && d != &root_device, "number of a non-sub-device"); return d->number; }
cl_uint pm_references(cl_device_id d) { check(known(d), "references of an unknown device"); return d->refs; }
cl_uint pm_live_devices(void)
{
    cl_uint total = 0;
    for (unsigned i = 0; i < nd; ++i) total += devices[i].refs || devices[i].attachments;
    return total;
}
unsigned long pm_calls(void) { return calls; }
unsigned long pm_creating_calls(void) { return creating_calls; }
int pm_ledger_is(const char *expected)
{
    if (used && ledger[used - 1] == ' ') ledger[--used] = 0;
    const int same = !strcmp(ledger, expected);
    if (!same) fprintf(stderr, "ledger:   [%s]\nexpected: [%s]\n", ledger, expected);
    ledger[0] = 0; used = 0;
    return same;
}
void pm_forget(void) { ledger[0] = 0; used = 0; }
/* Every reference is released, or is exactly the leak the scenario expects. */
void pm_scenario_end(cl_uint abandoned)
{
    unsigned long outstanding = 0;
    for (unsigned i = 0; i < nd; ++i) {
        outstanding += devices[i].refs;
        check(!devices[i].attachments, "leaked device attachment");
    }
    if (outstanding != abandoned)
        fprintf(stderr, "partitioning mock: outstanding %lu, expected %u\n", outstanding, abandoned);
    check(outstanding == abandoned, "device reference account");
    abandoned_total += abandoned;
    for (unsigned i = 0; i < nc; ++i) check(!contexts[i].refs, "leaked context");
    for (unsigned i = 0; i < nq; ++i) check(!queues[i].refs, "leaked queue");
    for (unsigned i = 0; i < 4; ++i) check(!release_faults[i].count, "an armed release control was not consumed");
    check(!retain_code && !armed && !fail_after_count && !fail_next && !window,
          "an armed control was not consumed");
    nd = nc = nq = 0;
    ledger[0] = 0; used = 0;
    caps.units = 8; caps.maximum = 8; caps.affinity = 37; caps.parts = 2;
    memset(script, 0, sizeof script); memset(&fault, 0, sizeof fault);
    memset(&count_control, 0, sizeof count_control); memset(&create_control, 0, sizeof create_control);
}
void pm_totals(void)
{
    check(acquired == released + abandoned_total, "suite reference account");
    printf("REFERENCE ACCOUNT: acquired %lu released %lu abandoned %lu outstanding 0\n",
           acquired, released, abandoned_total);
    fflush(stdout);
}

/* --- Discovery and device information --------------------------------------- */
cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *out, cl_uint *total)
{ if (total) *total = 1; if (n && out) *out = &platform; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *out,
                                         cl_uint *total)
{
    check(p == &platform && kind, "device enumeration");
    root_device.root = 1;
    if (total) *total = 1;
    if (n && out) *out = &root_device;
    return CL_SUCCESS;
}
static cl_int reply(size_t n, void *out, size_t *written, const void *value, size_t width)
{
    if (out) { if (n < width) return CL_INVALID_VALUE; memcpy(out, value, width); }
    if (written) *written = width;
    return CL_SUCCESS;
}
/* Partition word arrays, with the scripted size and content faults. */
static cl_int array_reply(cl_device_info key, size_t n, void *out, size_t *written,
                          const cl_device_partition_property *words, unsigned count)
{
    const unsigned mode = fault.key == key ? fault.mode : 0;
    size_t bytes = count * sizeof *words;
    check(written != NULL, "array query size output");
    if (!out) {
        check(!n, "size query capacity");
        if (mode == 1) return fault.code;
        if (mode == 3) bytes += 4;
        if (mode == 5 && !fault.step) bytes -= sizeof *words;
        if (mode == 6) bytes = (count + fault.step) * sizeof *words;
        if (mode == 7 && !fault.step) bytes += sizeof *words;
        if (mode == 9) bytes = (size_t)1 << 30;
        if (mode != 10) *written = bytes;
        return CL_SUCCESS;
    }
    if (mode == 2) return fault.code;
    if (mode == 6) { ++fault.step; return CL_INVALID_VALUE; }
    if (mode == 5 && !fault.step) { ++fault.step; return CL_INVALID_VALUE; }
    if (mode == 7) fault.step = 1;
    if (n < bytes) return CL_INVALID_VALUE;
    if (mode != 4 && bytes) memcpy(out, words, bytes);
    *written = bytes;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetDeviceInfo(cl_device_id d, cl_device_info key, size_t n, void *out, size_t *written)
{
    static const cl_device_partition_property all[] = {
        CL_DEVICE_PARTITION_EQUALLY, CL_DEVICE_PARTITION_BY_COUNTS, CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN};
    static const cl_device_partition_property none[] = {0};
    ++calls;
    live(d, "query of a deleted device");
    const cl_uint units = d->root ? caps.units : d->units;
    const cl_uint maximum = d->root ? caps.maximum : d->maximum;
    if (key == CL_DEVICE_PARTITION_PROPERTIES || key == CL_DEVICE_PARTITION_TYPE) {
        const unsigned at = key == CL_DEVICE_PARTITION_TYPE;
        if (script[at].key == key) return array_reply(key, n, out, written, script[at].words, script[at].n);
        if (at) return array_reply(key, n, out, written, d->root ? none : d->type, d->root ? 1 : d->type_words);
        return array_reply(key, n, out, written, units > 1 ? all : none, units > 1 ? 3 : 1);
    }
    if (fault.key == key && fault.mode == 1) return fault.code;
    if (fault.key == key && fault.mode == 8) {
        check(out && written && n >= 4, "short scalar storage");
        *written = n - 1; return CL_SUCCESS;
    }
    if (fault.key == key && fault.mode == 4) { check(written != NULL, "size output"); *written = n; return CL_SUCCESS; }
    switch (key) {
    case CL_DEVICE_MAX_COMPUTE_UNITS: return reply(n, out, written, &units, sizeof units);
    case CL_DEVICE_PARTITION_MAX_SUB_DEVICES: return reply(n, out, written, &maximum, sizeof maximum);
    case CL_DEVICE_PARTITION_AFFINITY_DOMAIN:
        return reply(n, out, written, &caps.affinity, sizeof caps.affinity);
    case CL_DEVICE_PARENT_DEVICE: return reply(n, out, written, &d->parent, sizeof d->parent);
    case CL_DEVICE_REFERENCE_COUNT: {
        /* Like PoCL, count context attachments as internal references. */
        const cl_uint refs = d->root ? 1 : d->refs + d->attachments;
        return reply(n, out, written, &refs, sizeof refs);
    }
    default: check(0, "unexpected device selector"); return CL_INVALID_VALUE;
    }
}

/* --- Partitioning ------------------------------------------------------------ */
/* Both callers must be inside the same native call with distinct storage. */
static void meet(unsigned phase, const void *storage, const void *list)
{
    lock_model();
    if (armed & (1u << phase)) {
        unsigned current = generation[phase];
        if (++arrivals[phase] == 1) {
            seen[phase] = storage; seen_list[phase] = list;
            while (current == generation[phase]) check(!pthread_cond_wait(&arrived, &lock), "rendezvous wait");
        } else {
            check(arrivals[phase] == 2 && storage && storage != seen[phase] && list != seen_list[phase],
                  "concurrent callers share storage or property list");
            arrivals[phase] = 0; ++generation[phase]; armed &= ~(1u << phase);
            check(!pthread_cond_broadcast(&arrived), "rendezvous release");
        }
    }
    unlock_model();
}
/* Length of a complete list, its counts, and the sub-device count it asks for. */
static unsigned parse(cl_device_id parent, const cl_device_partition_property *p, cl_uint *units,
                      cl_uint *count, char *text, size_t size)
{
    const size_t limit = room(p) / sizeof *p;
    const cl_uint available = parent->root ? caps.units : parent->units;
    unsigned n = 0;
    check(limit >= 3, "property list shorter than its terminators");
    if (p[0] == CL_DEVICE_PARTITION_BY_COUNTS) {
        cl_uint total = 0;
        for (n = 1; n < WORDS && p[n] != 0; ++n) {
            check(n + 1 < limit, "property list shorter than its terminators");
            check(p[n] > 0 && p[n] <= UINT32_MAX, "sub-device compute unit count");
            units[n - 1] = (cl_uint)p[n]; total += (cl_uint)p[n];
        }
        *count = n - 1;
        check(*count > 0, "empty count list");
        check(n + 1 < limit && n + 1 < WORDS, "property list shorter than its terminators");
        check(p[n] == CL_DEVICE_PARTITION_BY_COUNTS_LIST_END && p[n + 1] == 0,
              "missing count-list or property-list terminator");
        check(total <= available, "native count total");
        n += 2;
    } else {
        check(p[2] == 0, "missing property-list terminator");
        n = 3;
        if (p[0] == CL_DEVICE_PARTITION_EQUALLY) {
            check(p[1] > 0 && p[1] <= available, "equal partition size");
            *count = available / (cl_uint)p[1];
            for (unsigned i = 0; i < *count && i < WORDS; ++i) units[i] = (cl_uint)p[1];
        } else {
            check(p[0] == CL_DEVICE_PARTITION_BY_AFFINITY_DOMAIN && p[1] > 0 &&
                  ((uint64_t)p[1] & caps.affinity), "unadvertised affinity domain or scheme");
            *count = caps.parts;
            for (unsigned i = 0; i < *count && i < WORDS; ++i) units[i] = available / caps.parts;
        }
    }
    size_t at = 0;
    for (unsigned i = 0; i < n; ++i)
        at += (size_t)snprintf(text + at, size - at, "%s%lld", i ? "," : "", (long long)p[i]);
    check(at < size && *count <= WORDS, "list text capacity");
    return n;
}
cl_int CL_API_CALL __wrap_clCreateSubDevices(cl_device_id in, const cl_device_partition_property *p,
                                             cl_uint capacity, cl_device_id *out, cl_uint *total)
{
    cl_uint units[WORDS], count;
    char text[256];
    ++calls;
    live(in, "partition of a deleted device");
    check(p != NULL, "property list");
    meet(out ? 1 : 0, out ? (const void *)out : (const void *)total, p);
    lock_model();
    const unsigned words = parse(in, p, units, &count, text, sizeof text);
    if (!out) {
        check(!capacity && total, "count query arguments");
        if (fail_after_count) { fail_after_count = 0; fail_next = 1; }
        if (count_control.mode == 1) { NOTE("N:%s[%s]!%d ", name(in), text, count_control.code);
            unlock_model(); return count_control.code; }
        if (count_control.mode == 3) count = count_control.value;
        if (count_control.mode != 2) { *total = count; NOTE("N:%s[%s]>%u ", name(in), text, count); }
        else NOTE("N:%s[%s]>? ", name(in), text);
        unlock_model();
        return CL_SUCCESS;
    }
    ++creating_calls;
    check(total != NULL, "creating call count output");
    for (cl_uint i = 0; i < capacity; ++i) check(!out[i], "output slots are initialized to null");
    const unsigned mode = create_control.mode;
    if (mode == 1) {
        NOTE("C:%s[%s]!%d ", name(in), text, create_control.code);
        unlock_model(); return create_control.code;
    }
    if (capacity < count && mode != 9) {
        NOTE("C:%s[%s]!%d ", name(in), text, CL_INVALID_VALUE);
        unlock_model(); return CL_INVALID_VALUE;
    }
    /* Modes 9 and 11 create one fewer than queried. */
    if ((mode == 9 || mode == 11) && count > 1) --count;
    check(nd + count <= DEVICES && count <= capacity, "device capacity");
    NOTE("C:%s[%s]>", name(in), text);
    const unsigned untrusted = mode == 2 || (mode >= 3 && mode <= 8) || mode == 11;
    for (cl_uint i = 0; i < count; ++i) {
        cl_device_id d = &devices[nd];
        *d = (struct _cl_device_id){.number = nd, .refs = 1, .units = units[i], .maximum = units[i] > 1 ? units[i] : 0,
                                    .parent = in, .untrusted = untrusted, .type_words = words};
        memcpy(d->type, p, words * sizeof *p);
        out[i] = d;
        NOTE("%s%s", i ? "," : "", name(d));
        ++nd; ++acquired;
    }
    NOTE(" ");
    *total = count;
    cl_int code = CL_SUCCESS;
    switch (mode) {
    case 2: code = create_control.code; break;          /* handles with an error */
    case 3: *total = 0; break;
    case 4: *total = capacity + 1; break;
    case 5: out[0] = NULL; break;                        /* null identity */
    case 6: out[count - 1] = out[0]; break;              /* duplicate */
    case 7: out[count - 1] = in; break;                  /* the parent itself */
    case 8: *total = UINT32_MAX; break;                  /* unwritten count */
    case 11: check(count < capacity, "extra identity slot"); out[count] = &devices[0]; break;
    default: break;
    }
    if (!untrusted) window = 1;
    unlock_model();
    return code;
}

/* --- References ------------------------------------------------------------- */
cl_int CL_API_CALL __wrap_clRetainDevice(cl_device_id d)
{
    ++calls;
    check(d != &root_device, "root device retained");
    live(d, "retain of a deleted device");
    lock_model();
    cl_int code = retain_code;
    retain_code = 0;
    if (code) NOTE("T:%s!%d ", name(d), code);
    else { ++d->refs; ++acquired; NOTE("T:%s ", name(d)); window = 1; }
    unlock_model();
    return code;
}
cl_int CL_API_CALL __wrap_clReleaseDevice(cl_device_id d)
{
    ++calls;
    check(d != &root_device, "root device released");
    check(known(d), "release of an unknown identity");
    check(!d->untrusted, "release of an untrusted identity");
    check(d->refs, "release of a released or unowned device reference");
    lock_model();
    cl_int code = CL_SUCCESS;
    for (unsigned i = 0; i < 4; ++i)
        if (release_faults[i].count && release_faults[i].number == d->number) {
            --release_faults[i].count; code = release_faults[i].code;
            break;
        }
    if (code) NOTE("R:%s!%d ", name(d), code);
    else { --d->refs; ++released; NOTE("R:%s ", name(d)); }
    unlock_model();
    return code;
}

/* --- Context and queue attachments ------------------------------------------ */
cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *ids,
    void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *), void *data, cl_int *code)
{
    ++calls;
    check(p && p[0] == CL_CONTEXT_PLATFORM && !p[2] && n && n <= WORDS && ids && !notify && !data && code &&
          nc < CONTEXTS, "context creation");
    cl_context c = &contexts[nc];
    *c = (struct _cl_context){.refs = 1, .number = nc, .count = n};
    NOTE("+c%u[", nc);
    for (cl_uint i = 0; i < n; ++i) {
        live(ids[i], "context on a deleted device");
        c->members[i] = ids[i];
        if (!ids[i]->root) ++ids[i]->attachments;
        NOTE("%s%s", i ? "," : "", name(ids[i]));
    }
    NOTE("] ");
    ++nc; *code = CL_SUCCESS; return c;
}
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{
    ++calls;
    check(c && c->refs, "release of a released context");
    --c->refs; NOTE("-c%u ", c->number);
    for (unsigned i = 0; i < c->count; ++i) if (!c->members[i]->root) --c->members[i]->attachments;
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetContextInfo(cl_context c, cl_context_info key, size_t n, void *out, size_t *written)
{
    ++calls;
    check(c && c->refs, "query of a released context");
    if (key == CL_CONTEXT_NUM_DEVICES) { const cl_uint v = c->count; return reply(n, out, written, &v, sizeof v); }
    check(key == CL_CONTEXT_DEVICES, "context selector");
    return reply(n, out, written, c->members, c->count * sizeof *c->members);
}
cl_command_queue CL_API_CALL __wrap_clCreateCommandQueue(cl_context c, cl_device_id d,
                                                        cl_command_queue_properties flags, cl_int *code)
{
    ++calls;
    check(c && c->refs && code && !flags && nq < QUEUES, "queue creation");
    live(d, "queue on a deleted device");
    unsigned member = 0;
    for (unsigned i = 0; i < c->count; ++i) member |= c->members[i] == d;
    check(member, "queue device outside its context");
    cl_command_queue q = &queues[nq];
    *q = (struct _cl_command_queue){.refs = 1, .number = nq, .device = d, .context = c};
    if (!d->root) ++d->attachments;
    NOTE("+q%u:%s ", nq, name(d));
    ++nq; *code = CL_SUCCESS; return q;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    ++calls;
    check(q && q->refs, "release of a released queue");
    --q->refs; if (!q->device->root) --q->device->attachments;
    NOTE("-q%u ", q->number);
    return CL_SUCCESS;
}
cl_int CL_API_CALL __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info key, size_t n,
                                               void *out, size_t *written)
{
    ++calls;
    check(q && q->refs && key == CL_QUEUE_DEVICE, "queue query");
    live(q->device, "queue device deleted");
    return reply(n, out, written, &q->device, sizeof q->device);
}

/* --- Forbidden imports ------------------------------------------------------ */
#define FORBID(n) long __wrap_##n(void); \
    long __wrap_##n(void) { check(0, "unexpected native call: " #n); return 0; }
FORBID(clBuildProgram) FORBID(clCompileProgram) FORBID(clLinkProgram)
FORBID(clCreateBuffer) FORBID(clCreateContextFromType)
FORBID(clCreateImage) FORBID(clCreateImage2D) FORBID(clCreateImage3D)
FORBID(clCreateKernel) FORBID(clCreateProgramWithBinary) FORBID(clCreateProgramWithSource) FORBID(clCreateSampler)
FORBID(clCreateUserEvent) FORBID(clEnqueueBarrierWithWaitList) FORBID(clEnqueueCopyBuffer)
FORBID(clEnqueueCopyBufferToImage) FORBID(clEnqueueCopyImage) FORBID(clEnqueueCopyImageToBuffer)
FORBID(clEnqueueFillBuffer) FORBID(clEnqueueFillImage) FORBID(clEnqueueMapBuffer)
FORBID(clEnqueueMapImage) FORBID(clEnqueueMarkerWithWaitList) FORBID(clEnqueueNDRangeKernel) FORBID(clEnqueueReadBuffer)
FORBID(clEnqueueReadImage) FORBID(clEnqueueUnmapMemObject) FORBID(clEnqueueWriteBuffer)
FORBID(clEnqueueWriteImage) FORBID(clFinish) FORBID(clFlush)
FORBID(clGetEventInfo) FORBID(clGetEventProfilingInfo) FORBID(clGetImageInfo)
FORBID(clGetKernelArgInfo) FORBID(clGetKernelInfo) FORBID(clGetKernelWorkGroupInfo) FORBID(clGetMemObjectInfo)
FORBID(clGetPlatformInfo) FORBID(clGetProgramBuildInfo) FORBID(clGetProgramInfo)
FORBID(clGetSamplerInfo) FORBID(clGetSupportedImageFormats) FORBID(clReleaseEvent)
FORBID(clReleaseKernel) FORBID(clReleaseMemObject) FORBID(clReleaseProgram)
FORBID(clReleaseSampler) FORBID(clRetainCommandQueue) FORBID(clRetainContext)
FORBID(clRetainEvent) FORBID(clRetainKernel) FORBID(clRetainMemObject)
FORBID(clRetainProgram) FORBID(clRetainSampler) FORBID(clSetKernelArg)
FORBID(clSetUserEventStatus) FORBID(clWaitForEvents)
