/* SPDX-License-Identifier: Apache-2.0 */
/* Strict native model: arguments are checked here and every reference is
 * ledgered. Expected bytes are supplied by the Ada scenarios. */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WRAP(name) extern __typeof__(name) __wrap_##name
WRAP(clCreateContext); WRAP(clRetainContext); WRAP(clReleaseContext); WRAP(clGetContextInfo);
WRAP(clCreateProgramWithSource); WRAP(clCreateProgramWithBinary); WRAP(clRetainProgram);
WRAP(clReleaseProgram); WRAP(clBuildProgram); WRAP(clGetProgramInfo); WRAP(clGetProgramBuildInfo);
WRAP(clCreateKernel); WRAP(clReleaseKernel);
#undef WRAP

static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { int tag; } devices[5];
static struct _cl_context { cl_uint refs, attachments, count; cl_device_id ids[3]; } contexts[64];
static struct _cl_program {
    cl_context parent;
    cl_uint refs, attachments, count;
    cl_device_id ids[3];
    unsigned char *bytes[3];
    size_t size[3];
    int built[3];
    cl_build_status state[3];
    cl_program_binary_type type;
    unsigned knob[16];
    unsigned sizes_queries, fills;
    /* The metadata the caller last read; retrieval must not rely on anything older. */
    cl_device_id seen_id[3];
    size_t seen_size[3];
    /* Size queries answered when metadata last moved after a retrieval. */
    unsigned moved;
} programs[128];
static struct _cl_kernel { cl_program parent; cl_uint refs; } kernels[8];
static unsigned next_context, next_program, next_kernel;

/* Keep in step with the Ada scenarios. */
enum { CREATE, RELEASE, SIZES, BINARIES, TYPE, CONTEXT_INFO, DEVICE_INFO, BUILD, KINDS };
static unsigned calls[KINDS];
enum { SIZE_REPLY, SIZE_SKIP, SIZE_CHANGE, ORDER_CHANGE, FILL_MODE, FILL_FAIL, QUERY_FAIL, RELEASE_FAIL,
       BUILD_FAIL, TYPE_REPLY, SIZE_ZERO, COUNT_CHANGE, FILL_CHANGE };

static struct {
    int armed;
    cl_context context;
    cl_device_id device;
    const unsigned char *bytes;
    size_t length;
    int handle, write_code, write_status;
    cl_int code, status;
} expected;
static unsigned context_fail, refuse_release;

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "program binary mock: %s\n", message); exit(1); }
}

cl_platform_id pb_platform(void) { return &platform; }
cl_device_id pb_device(unsigned i) { check(i < 5, "device index"); return &devices[i]; }
unsigned pb_calls(unsigned i) { check(i < KINDS, "call category"); return calls[i]; }
unsigned pb_program_refs(cl_program p) { return p->refs; }
unsigned pb_attachments(cl_context c) { return c->attachments; }
cl_program pb_last_program(void) { check(next_program > 0, "no program"); return &programs[next_program - 1]; }
unsigned pb_programs(void) { return next_program; }
void pb_knob(cl_program p, unsigned knob, unsigned value) { check(knob < 16, "knob"); p->knob[knob] = value; }
void pb_context_fail(unsigned mode) { context_fail = mode; }
void pb_refuse_release(void) { refuse_release = 1; }
void pb_type(cl_program p, cl_program_binary_type type) { p->type = type; }

/* Native device order is whatever this call establishes. */
void pb_order(cl_program p, unsigned count, cl_device_id a, cl_device_id b, cl_device_id c)
{
    check(count >= 1 && count <= 3, "order count");
    p->count = count; p->ids[0] = a; p->ids[1] = b; p->ids[2] = c;
}

void pb_binary(cl_program p, unsigned slot, const unsigned char *bytes, size_t length)
{
    check(slot < p->count, "binary slot");
    free(p->bytes[slot]);
    p->bytes[slot] = NULL;
    p->size[slot] = length;
    if (length && bytes) {
        p->bytes[slot] = malloc(length);
        check(p->bytes[slot] != NULL, "fixture storage");
        memcpy(p->bytes[slot], bytes, length);
    }
}

/* Report a size with no storage behind it: it must never be filled. */
void pb_claim(cl_program p, unsigned slot, size_t length) { pb_binary(p, slot, NULL, 0); p->size[slot] = length; }

void pb_expect_create(cl_context c, cl_device_id d, const unsigned char *bytes, size_t length, int handle,
                      int write_code, cl_int code, int write_status, cl_int status)
{
    check(!expected.armed, "unconsumed creation expectation");
    expected.armed = 1; expected.context = c; expected.device = d; expected.bytes = bytes;
    expected.length = length; expected.handle = handle; expected.write_code = write_code; expected.code = code;
    expected.write_status = write_status; expected.status = status;
}

void pb_done(void)
{
    unsigned i;
    check(!expected.armed, "expected creation never happened");
    for (i = 0; i < next_context; ++i)
        check(!contexts[i].refs && !contexts[i].attachments, "leaked context reference");
    for (i = 0; i < next_program; ++i)
        check(!programs[i].refs && !programs[i].attachments, "leaked program reference");
    for (i = 0; i < next_kernel; ++i)
        check(!kernels[i].refs, "leaked kernel reference");
}

static void reap_program(cl_program p)
{
    if (!p->refs && !p->attachments && p->parent) {
        check(p->parent->attachments > 0, "context attachment underflow");
        p->parent->attachments--;
        p->parent = NULL;
    }
}

static cl_program new_program(cl_context c)
{
    cl_program p;
    check(next_program < 128, "program pool");
    p = &programs[next_program++];
    p->parent = c; p->refs = 1;
    c->attachments++;
    return p;
}

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *properties, cl_uint count,
    const cl_device_id *list, void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
    void *data, cl_int *errcode)
{
    cl_context c;
    check(properties && count >= 1 && count <= 3 && list && !notify && !data && errcode, "context arguments");
    check(next_context < 64, "context pool");
    c = &contexts[next_context++];
    c->refs = 1; c->count = count;
    memcpy(c->ids, list, count * sizeof *list);
    *errcode = CL_SUCCESS;
    return c;
}

cl_int CL_API_CALL __wrap_clRetainContext(cl_context c) { c->refs++; return CL_SUCCESS; }
cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{
    check(c->refs > 0, "context released twice");
    c->refs--;
    return CL_SUCCESS;
}

static cl_int reply(size_t cap, void *data, size_t *written, const void *value, size_t bytes)
{
    if (written) *written = bytes;
    if (data) {
        if (cap < bytes) return CL_INVALID_VALUE;
        memcpy(data, value, bytes);
    }
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetContextInfo(cl_context c, cl_context_info selector, size_t cap, void *data,
                                           size_t *written)
{
    calls[CONTEXT_INFO]++;
    check(c->refs > 0, "query on a released context");
    if (context_fail) return -9001;
    if (selector == CL_CONTEXT_NUM_DEVICES) return reply(cap, data, written, &c->count, sizeof c->count);
    check(selector == CL_CONTEXT_DEVICES, "context selector");
    return reply(cap, data, written, c->ids, c->count * sizeof c->ids[0]);
}

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint count, const char **strings,
                                                      const size_t *lengths, cl_int *errcode)
{
    cl_program p;
    check(c->refs && count == 1 && strings && lengths && errcode, "source arguments");
    p = new_program(c);
    p->count = c->count;
    memcpy(p->ids, c->ids, sizeof p->ids);
    *errcode = CL_SUCCESS;
    return p;
}

cl_program CL_API_CALL __wrap_clCreateProgramWithBinary(cl_context c, cl_uint count, const cl_device_id *list,
    const size_t *lengths, const unsigned char **binaries, cl_int *status, cl_int *errcode)
{
    cl_program p = NULL;
    calls[CREATE]++;
    check(expected.armed, "unexpected binary creation");
    expected.armed = 0;
    check(c == expected.context && c->refs, "creation context");
    check(count == 1 && list && list[0] == expected.device, "creation device array");
    check(lengths && lengths[0] == expected.length, "creation length");
    check(binaries && binaries[0], "creation binary pointer");
    check(memcmp(binaries[0], expected.bytes, expected.length) == 0, "creation bytes");
    check(status && errcode, "creation status outputs");
    if (expected.handle) {
        p = new_program(c);
        p->count = 1; p->ids[0] = list[0];
        p->type = CL_PROGRAM_BINARY_TYPE_EXECUTABLE;
        pb_binary(p, 0, binaries[0], lengths[0]);
    }
    if (expected.write_status) status[0] = expected.status;
    if (expected.write_code) *errcode = expected.code;
    return p;
}

cl_int CL_API_CALL __wrap_clRetainProgram(cl_program p) { p->refs++; return CL_SUCCESS; }

cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{
    calls[RELEASE]++;
    check(p >= programs && p < programs + next_program && p->refs > 0, "program released twice or unknown");
    if (refuse_release || p->knob[RELEASE_FAIL]) { refuse_release = 0; p->knob[RELEASE_FAIL] = 0; return -9002; }
    p->refs--;
    reap_program(p);
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clBuildProgram(cl_program p, cl_uint count, const cl_device_id *list,
    const char *options, void (CL_CALLBACK *notify)(cl_program, void *), void *data)
{
    cl_uint i, j;
    calls[BUILD]++;
    check(p->refs && count && list && !notify && !data, "build arguments");
    (void)options;
    for (i = 0; i < count; ++i) {
        for (j = 0; j < p->count && p->ids[j] != list[i]; ++j) {}
        check(j < p->count, "build device");
        p->built[j] = !p->knob[BUILD_FAIL];
        p->state[j] = p->knob[BUILD_FAIL] ? CL_BUILD_ERROR : CL_BUILD_SUCCESS;
    }
    return p->knob[BUILD_FAIL] ? CL_BUILD_PROGRAM_FAILURE : CL_SUCCESS;
}

/* After a retrieval, buffers from that attempt must be abandoned: a new attempt
 * reads the sizes at least twice before it retrieves again. */
static void mark_moved(cl_program p) { if (p->fills) p->moved = p->sizes_queries; }

/* Exchange two devices together with their binaries. */
static void swap_devices(cl_program p, unsigned x, unsigned y)
{
    cl_device_id id = p->ids[x]; unsigned char *b = p->bytes[x]; size_t n = p->size[x];
    p->ids[x] = p->ids[y]; p->bytes[x] = p->bytes[y]; p->size[x] = p->size[y];
    p->ids[y] = id; p->bytes[y] = b; p->size[y] = n;
    mark_moved(p);
}

/* Append one byte to the first binary. */
static void grow(cl_program p)
{
    unsigned char more[512];
    size_t n = p->size[0] + 1;
    check(n <= sizeof more, "growth bound");
    memcpy(more, p->bytes[0], p->size[0]);
    more[n - 1] = 0x5C;
    pb_binary(p, 0, more, n);
    mark_moved(p);
}

/* SIZE_CHANGE: grow once on that query number, or 99 on every query.
 * ORDER_CHANGE, before the sizes are written: 2 swaps devices 0 and 1 once,
 * 4 swaps devices 1 and 2 once, 5 swaps devices 0 and 1 every time.
 * COUNT_CHANGE, on the first query: 1 drops the last device, 2 adds one. */
static cl_int sizes_reply(cl_program p, size_t cap, void *data, size_t *written)
{
    size_t *out = data, bytes;
    cl_uint i;
    calls[SIZES]++;
    p->sizes_queries++;
    if (p->knob[SIZE_CHANGE] == p->sizes_queries || p->knob[SIZE_CHANGE] == 99) grow(p);
    if (p->knob[ORDER_CHANGE] == 2 && p->sizes_queries == 1) swap_devices(p, 0, 1);
    if (p->knob[ORDER_CHANGE] == 4 && p->sizes_queries == 1) swap_devices(p, 1, 2);
    if (p->knob[ORDER_CHANGE] == 5) swap_devices(p, 0, 1);
    if (p->knob[COUNT_CHANGE] == 1 && p->sizes_queries == 1) p->count--;
    if (p->knob[COUNT_CHANGE] == 2 && p->sizes_queries == 1) p->count++;
    bytes = p->count * sizeof(size_t);
    check(data && written && (cap == bytes || p->knob[COUNT_CHANGE]) && (uintptr_t)data % _Alignof(size_t) == 0,
          "size array shape");
    if (cap < bytes) return CL_INVALID_VALUE;
    for (i = 0; i < p->count; ++i) {
        if (p->knob[SIZE_SKIP] == i + 1) continue;
        out[i] = p->knob[SIZE_ZERO] == i + 1 && p->sizes_queries == 1 ? 0 : p->size[i];
        p->seen_size[i] = out[i];
    }
    switch (p->knob[SIZE_REPLY]) {
    case 1: *written = bytes - sizeof(size_t); break;
    case 2: *written = bytes + sizeof(size_t); break;
    case 3: break; /* never written */
    default: *written = bytes;
    }
    return CL_SUCCESS;
}

/* FILL_MODE: 1 leaves each final byte unwritten, 2 differs between calls,
 * 3 short count, 4 rewrites a pointer slot, 5 unwritten count.
 * ORDER_CHANGE, after retrieving: 1 swaps after the second call, 3 after the first.
 * FILL_CHANGE, after retrieving: 1 grows after the first call, 2 after every
 * call, 3 withdraws the second binary after the first call. */
static cl_int binaries_reply(cl_program p, size_t cap, void *data, size_t *written)
{
    unsigned char **out = data;
    size_t bytes = p->count * sizeof *out;
    cl_uint i, j;
    calls[BINARIES]++;
    p->fills++;
    check(data && written && cap == bytes && (uintptr_t)data % _Alignof(unsigned char *) == 0,
          "binary pointer array shape");
    if (p->knob[FILL_FAIL] == p->fills) return -9003;
    for (i = 0; i < p->count; ++i)
        check(p->ids[i] == p->seen_id[i] && p->size[i] == p->seen_size[i], "retrieval against stale metadata");
    check(!p->moved || p->sizes_queries >= p->moved + 2, "retrieval into an abandoned snapshot");
    for (i = 0; i < p->count; ++i) {
        if (!p->size[i]) {
            check(!out[i], "destination for an unavailable binary");
            continue;
        }
        /* Some runtimes write through every slot that has a binary. */
        check(out[i] != NULL, "null destination for an available binary");
        check(p->bytes[i] != NULL, "retrieval of a claimed-only binary");
        for (j = 0; j < i; ++j) check(!out[j] || out[j] != out[i], "aliased destinations");
        memcpy(out[i], p->bytes[i], p->size[i] - (p->knob[FILL_MODE] == 1));
        if (p->knob[FILL_MODE] == 2 && p->fills % 2 == 0) out[i][0] ^= 1;
    }
    if (p->knob[ORDER_CHANGE] == 1 && p->fills == 2) swap_devices(p, 0, 1);
    if (p->knob[ORDER_CHANGE] == 3 && p->fills == 1) swap_devices(p, 0, 1);
    if ((p->knob[FILL_CHANGE] == 1 && p->fills == 1) || p->knob[FILL_CHANGE] == 2) grow(p);
    if (p->knob[FILL_CHANGE] == 3 && p->fills == 1) { pb_binary(p, 1, NULL, 0); mark_moved(p); }
    if (p->knob[FILL_MODE] == 4) out[0] = NULL;
    if (p->knob[FILL_MODE] == 3) *written = bytes - sizeof *out;
    else if (p->knob[FILL_MODE] != 5) *written = bytes;
    return CL_SUCCESS;
}

/* QUERY_FAIL: 1 device count, 2 device list, 3 sizes, 4 binary type, 5 device
 * list once the sizes have been read. */
cl_int CL_API_CALL __wrap_clGetProgramInfo(cl_program p, cl_program_info selector, size_t cap, void *data,
                                           size_t *written)
{
    check(p->refs > 0, "query on a released program");
    switch (selector) {
    case CL_PROGRAM_NUM_DEVICES:
        calls[DEVICE_INFO]++;
        if (p->knob[QUERY_FAIL] == 1) return -9101;
        return reply(cap, data, written, &p->count, sizeof p->count);
    case CL_PROGRAM_DEVICES:
        if (p->knob[QUERY_FAIL] == 2) return -9102;
        if (p->knob[QUERY_FAIL] == 5 && p->sizes_queries) return -9105;
        if (data && cap >= p->count * sizeof p->ids[0]) memcpy(p->seen_id, p->ids, p->count * sizeof p->ids[0]);
        return reply(cap, data, written, p->ids, p->count * sizeof p->ids[0]);
    case CL_PROGRAM_BINARY_SIZES:
        if (p->knob[QUERY_FAIL] == 3) { calls[SIZES]++; return -9103; }
        return sizes_reply(p, cap, data, written);
    case CL_PROGRAM_BINARIES:
        return binaries_reply(p, cap, data, written);
    default:
        check(0, "unexpected program selector");
        return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info selector,
                                                size_t cap, void *data, size_t *written)
{
    static const char log[] = "imported binary: unresolved symbol";
    cl_uint i;
    for (i = 0; i < p->count && p->ids[i] != d; ++i) {}
    check(p->refs && i < p->count, "build information device");
    if (selector == CL_PROGRAM_BINARY_TYPE) {
        calls[TYPE]++;
        if (p->knob[QUERY_FAIL] == 4) return -9104;
        if (p->knob[TYPE_REPLY]) {
            check(data != NULL, "type storage");
            *written = 1;
            return CL_SUCCESS;
        }
        return reply(cap, data, written, &p->type, sizeof p->type);
    }
    if (selector == CL_PROGRAM_BUILD_STATUS) return reply(cap, data, written, &p->state[i], sizeof p->state[i]);
    check(selector == CL_PROGRAM_BUILD_LOG, "build selector");
    return reply(cap, data, written, log, sizeof log);
}

cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *errcode)
{
    cl_kernel k;
    check(p->refs && name && errcode && strcmp(name, "run") == 0, "kernel arguments");
    if (!p->built[0]) { *errcode = CL_INVALID_PROGRAM_EXECUTABLE; return NULL; }
    check(next_kernel < 8, "kernel pool");
    k = &kernels[next_kernel++];
    k->parent = p; k->refs = 1;
    p->attachments++;
    *errcode = CL_SUCCESS;
    return k;
}

cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{
    check(k->refs == 1, "kernel released twice");
    k->refs = 0;
    k->parent->attachments--;
    reap_program(k->parent);
    return CL_SUCCESS;
}
