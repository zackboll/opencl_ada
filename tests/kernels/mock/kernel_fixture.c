/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test, label) do { if (!(test)) { fputs(label "\n", stderr); abort(); } } while (0)
static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { unsigned tag; } devices[] = {{1}, {2}};
static struct _cl_context { unsigned refs; cl_device_id device; } contexts[8];
static struct _cl_program { unsigned refs, attached; cl_context context; int built; } programs[8];
static struct _cl_kernel { unsigned refs; cl_program program; unsigned name; } kernels[24];
static unsigned next_context, next_program, next_kernel;
enum { CREATE, RELEASE, RETAIN, INFO, GROUP, PROG_DROP, CTX_DROP, BUILD, COUNTERS };
static atomic_uint calls[COUNTERS];
enum { NORMAL, FAIL_RELEASE, NULL_SUCCESS, NONNULL_FAILURE, UNWRITTEN, BAD_DEFINITION,
       NULL_CONTEXT, NULL_PROGRAM, QUERY_ERROR, MISSING_NUL, OVERSIZED, GROW, CHURN, HUGE,
       SHORT_DIMS, LONG_DIMS, UNSUPPORTED, ZERO_SIZE, EMPTY_NAME, SHORT_FIXED, SHRINK, EMBEDDED_NUL };
static unsigned mode, reads;
static int concurrent;

cl_platform_id k_mock_platform(void) { return &platform; }
cl_device_id k_mock_device(unsigned n) { CHECK(n < 2, "fixture device index"); return &devices[n]; }
unsigned k_mock_calls(unsigned n) { CHECK(n < COUNTERS, "fixture counter index"); return atomic_load(&calls[n]); }
void k_mock_mode(unsigned n) { mode = n; reads = 0; }
void k_mock_concurrent(int on) { concurrent = on; }
unsigned k_mock_attached(cl_program p) { return p->attached; }
unsigned k_mock_program_refs(cl_program p) { return p->refs; }
unsigned k_mock_context_refs(cl_context c) { return c->refs; }
unsigned k_mock_kernel_refs(cl_kernel k) { return k->refs; }
void k_mock_fresh(cl_kernel k) { CHECK(k && k->refs == 1, "creation must keep its native kernel reference"); }

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static unsigned generation;
static struct { cl_kernel kernel; void *out; size_t *written; int group; } peer;

static void overlap(cl_kernel k, void *out, size_t *written, int group)
{
    CHECK(pthread_mutex_lock(&lock) == 0, "rendezvous lock");
    if (peer.out == NULL) {
        unsigned current = generation;
        peer.kernel = k; peer.out = out; peer.written = written; peer.group = group;
        do { CHECK(pthread_cond_wait(&ready, &lock) == 0, "rendezvous wait"); } while (generation == current);
    } else {
        CHECK(peer.kernel != k && peer.kernel->program != k->program &&
              peer.kernel->program->context->device != k->program->context->device &&
              peer.group != group && peer.out != out && peer.written != written &&
              peer.out != (void *)written && out != (void *)peer.written, "disjoint overlapping kernel queries");
        peer.out = NULL;
        ++generation;
        CHECK(pthread_cond_broadcast(&ready) == 0, "rendezvous broadcast");
    }
    CHECK(pthread_mutex_unlock(&lock) == 0, "rendezvous unlock");
}

unsigned k_mock_overlaps(void) { return generation; }

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *props, cl_uint count,
    const cl_device_id *devs, void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *),
    void *data, cl_int *status)
{
    CHECK(props && props[0] == CL_CONTEXT_PLATFORM && props[1] == (intptr_t)&platform && props[2] == 0 &&
          count == 1 && (devs[0] == &devices[0] || devs[0] == &devices[1]) && !notify && !data && status,
          "fixture context creation");
    CHECK(next_context < sizeof contexts / sizeof contexts[0], "fixture contexts exhausted");
    cl_context result = &contexts[next_context++];
    *result = (struct _cl_context){1, devs[0]};
    *status = CL_SUCCESS;
    return result;
}

cl_int CL_API_CALL __wrap_clRetainContext(cl_context c)
{ (void)c; CHECK(0, "unnecessary context retain"); return CL_INVALID_CONTEXT; }

cl_int CL_API_CALL __wrap_clReleaseContext(cl_context c)
{
    CHECK(c && c->refs, "unexpected context identity/lifetime");
    ++calls[CTX_DROP];
    --c->refs;
    return CL_SUCCESS;
}

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context c, cl_uint count, const char **strings,
                                                       const size_t *lengths, cl_int *status)
{
    CHECK(c && c->refs && count == 1 && strings && lengths && lengths[0] == 6 &&
          memcmp(strings[0], "source", 6) == 0 && status, "fixture program creation");
    CHECK(next_program < sizeof programs / sizeof programs[0], "fixture programs exhausted");
    cl_program result = &programs[next_program++];
    *result = (struct _cl_program){1, 0, c, 0};
    ++c->refs;
    *status = CL_SUCCESS;
    return result;
}

cl_int CL_API_CALL __wrap_clRetainProgram(cl_program p)
{ (void)p; CHECK(0, "unnecessary program retain"); return CL_INVALID_PROGRAM; }

static void program_drop(cl_program p)
{
    CHECK(p && p->refs, "unexpected program identity/lifetime");
    if (--p->refs == 0) {
        CHECK(p->attached == 0 && p->context->refs, "program destruction with live attachment");
        --p->context->refs;
    }
}

cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program p)
{
    ++calls[PROG_DROP];
    program_drop(p);
    return CL_SUCCESS;
}

static cl_int reply(size_t bytes, void *out, size_t *written, const void *value, size_t actual, size_t alignment)
{
    CHECK(written, "missing fixture size output");
    if (out) {
        CHECK(bytes == actual && (uintptr_t)out % alignment == 0, "exact native output layout");
        memcpy(out, value, actual);
    } else {
        CHECK(bytes == 0, "native probe capacity");
    }
    *written = actual;
    return CL_SUCCESS;
}
#define REPLY(value, type) reply(bytes, out, written, &(value), sizeof(value), _Alignof(type))

cl_int CL_API_CALL __wrap_clGetProgramInfo(cl_program p, cl_program_info key, size_t bytes, void *out, size_t *written)
{
    CHECK(p && p->refs, "unexpected program identity/lifetime");
    cl_uint one = 1;
    if (key == CL_PROGRAM_NUM_DEVICES) return REPLY(one, cl_uint);
    if (key == CL_PROGRAM_CONTEXT) return REPLY(p->context, cl_context);
    CHECK(key == CL_PROGRAM_DEVICES, "fixture program selector");
    return REPLY(p->context->device, cl_device_id);
}

cl_int CL_API_CALL __wrap_clBuildProgram(cl_program p, cl_uint count, const cl_device_id *list, const char *options,
                                       void (CL_CALLBACK *notify)(cl_program, void *), void *data)
{
    CHECK(p && p->refs && count == 1 && list[0] == p->context->device && !options && !notify && !data,
          "fixture build selection");
    ++calls[BUILD];
    if (p->attached) return CL_INVALID_OPERATION;
    p->built = 1;
    return CL_SUCCESS;
}

/* Exact bytes are independent of the Ada caller, including high bytes, the
 * default storage boundary, and a name the runtime (not Ada) rejects. */
static unsigned exact_name(const char *name)
{
    static const unsigned char special[] = {'v', ' ', 0xe9, ' ', 0};
    CHECK(name, "kernel name forwarding");
    if (*name == 'a') {
        CHECK(memcmp(name, "alpha", sizeof "alpha") == 0, "exact kernel name and NUL"); return 1;
    }
    if (*name == 'b') {
        CHECK(memcmp(name, "beta", sizeof "beta") == 0, "exact kernel name and NUL"); return 2;
    }
    if (*name == 'v') {
        CHECK(memcmp(name, special, sizeof special) == 0, "exact kernel name and NUL"); return 3;
    }
    if (*name == 'x') {
        for (size_t i = 0; i < 4095; ++i) CHECK(name[i] == 'x', "exact boundary name bytes");
        CHECK(name[4095] == '\0', "exact boundary name terminator"); return 4;
    }
    CHECK(*name == '!' && name[1] == '\0', "unexpected kernel creation or name forwarding");
    return 0;
}

cl_kernel CL_API_CALL __wrap_clCreateKernel(cl_program p, const char *name, cl_int *status)
{
    CHECK(p && p->refs && status, "managed kernel creation identity/status");
    ++calls[CREATE];
    unsigned index = exact_name(name);
    if (mode == UNWRITTEN) return &kernels[0];
    if (mode == NULL_SUCCESS) { *status = CL_SUCCESS; return NULL; }
    if (mode == NONNULL_FAILURE) { *status = CL_INVALID_KERNEL_NAME; return &kernels[0]; }
    if (!p->built) { *status = CL_INVALID_PROGRAM_EXECUTABLE; return NULL; }
    if (mode == BAD_DEFINITION) { *status = CL_INVALID_KERNEL_DEFINITION; return NULL; }
    if (!index) { *status = CL_INVALID_KERNEL_NAME; return NULL; }
    CHECK(next_kernel < sizeof kernels / sizeof kernels[0], "fixture kernels exhausted");
    cl_kernel k = &kernels[next_kernel++];
    *k = (struct _cl_kernel){1, p, index};
    ++p->attached; ++p->refs;
    *status = CL_SUCCESS;
    return k;
}

cl_int CL_API_CALL __wrap_clRetainKernel(cl_kernel k)
{
    CHECK(k && k->refs, "unexpected kernel identity/lifetime");
    ++calls[RETAIN];
    ++k->refs;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clReleaseKernel(cl_kernel k)
{
    CHECK(k && k->refs, "unexpected kernel identity/lifetime");
    ++calls[RELEASE];
    if (mode == FAIL_RELEASE) return CL_OUT_OF_RESOURCES;
    if (--k->refs == 0) {
        CHECK(k->program->attached, "missing program attachment");
        --k->program->attached;
        program_drop(k->program);
    }
    return CL_SUCCESS;
}

static cl_int text_reply(cl_kernel k, size_t bytes, void *out, size_t *written, const char *text)
{
    CHECK(written, "missing string size output");
    size_t len = strlen(text) + 1;
    if (!out) {
        CHECK(bytes == 0, "string probe capacity");
        switch (mode) {
        case GROW: *written = reads ? len : 2; break;
        case CHURN: *written = 2 + reads; break;
        case HUGE: *written = SIZE_MAX; break;
        case ZERO_SIZE: *written = 0; break;
        case SHRINK: *written = len + 5; break;
        default: *written = len; break;
        }
        return CL_SUCCESS;
    }
    if (concurrent) overlap(k, out, written, 0);
    if (mode == CHURN || (mode == GROW && reads == 0)) { ++reads; return CL_INVALID_VALUE; }
    CHECK(bytes == len || (mode == SHRINK && bytes == len + 5), "unexpected string capacity");
    memcpy(out, text, len);
    if (mode == MISSING_NUL) ((char *)out)[len - 1] = '?';
    if (mode == EMBEDDED_NUL) ((char *)out)[0] = '\0';
    *written = mode == OVERSIZED ? len + 1 : len;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t bytes, void *out, size_t *written)
{
    CHECK(k && k->refs && k->program->refs && k->program->context->refs, "unexpected kernel identity/lifetime");
    ++calls[INFO];
    if (mode == QUERY_ERROR) return CL_INVALID_KERNEL;
    switch (key) {
    case CL_KERNEL_FUNCTION_NAME:
        return text_reply(k, bytes, out, written, mode == EMPTY_NAME ? "" : k->name == 1 ? "alpha" : "beta");
    case CL_KERNEL_ATTRIBUTES:
        if (mode == UNSUPPORTED) return CL_INVALID_VALUE;
        return text_reply(k, bytes, out, written, k->name == 1 ? "" : "fixture attribute");
    case CL_KERNEL_CONTEXT: {
        cl_context c = mode == NULL_CONTEXT ? NULL : k->program->context;
        return REPLY(c, cl_context);
    }
    case CL_KERNEL_PROGRAM: {
        cl_program p = mode == NULL_PROGRAM ? NULL : k->program;
        return REPLY(p, cl_program);
    }
    case CL_KERNEL_NUM_ARGS: {
        cl_uint n = k->name == 1 ? 0 : UINT32_MAX;
        cl_int result = REPLY(n, cl_uint);
        if (mode == SHORT_FIXED) --*written;
        return result;
    }
    case CL_KERNEL_REFERENCE_COUNT: {
        cl_uint n = k->name == 1 ? k->refs : UINT32_MAX - 3;
        return REPLY(n, cl_uint);
    }
    default: CHECK(0, "unexpected kernel selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL __wrap_clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id device, cl_kernel_work_group_info key,
                                                 size_t bytes, void *out, size_t *written)
{
    CHECK(k && k->refs && k->program->refs && k->program->context->refs, "unexpected kernel identity/lifetime");
    ++calls[GROUP];
    if (device != k->program->context->device) return CL_INVALID_DEVICE;
    if (mode == UNSUPPORTED) return CL_INVALID_VALUE;
    if (concurrent) overlap(k, out, written, 1);
    switch (key) {
    case CL_KERNEL_WORK_GROUP_SIZE: {
        size_t value = SIZE_MAX - 10 * device->tag - k->name;
        return REPLY(value, size_t);
    }
    case CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE: {
        size_t value = (UINT64_C(1) << 40) + k->name;
        return REPLY(value, size_t);
    }
    case CL_KERNEL_LOCAL_MEM_SIZE: {
        cl_ulong value = UINT64_C(0xfedcba9876543210) + k->name;
        return REPLY(value, cl_ulong);
    }
    case CL_KERNEL_PRIVATE_MEM_SIZE: {
        cl_ulong value = UINT64_MAX - k->name;
        return REPLY(value, cl_ulong);
    }
    case CL_KERNEL_COMPILE_WORK_GROUP_SIZE: {
        size_t dims[3] = {0, 0, 0};
        if (k->name == 2) { dims[0] = (UINT64_C(1) << 40) + 7; dims[1] = 23; dims[2] = 41; }
        cl_int result = REPLY(dims, size_t[3]);
        if (mode == SHORT_DIMS) *written -= sizeof(size_t);
        if (mode == LONG_DIMS) *written += sizeof(size_t);
        return result;
    }
    default: CHECK(0, "unexpected work-group selector"); return CL_INVALID_VALUE;
    }
}