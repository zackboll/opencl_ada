/* SPDX-License-Identifier: Apache-2.0 */
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (CL_CALLBACK *notify)(const char *, const void *, size_t, void *);
extern __typeof__(clGetPlatformIDs) __wrap_clGetPlatformIDs;
extern __typeof__(clGetDeviceIDs) __wrap_clGetDeviceIDs;
extern __typeof__(clCreateContext) __wrap_clCreateContext;
extern __typeof__(clCreateContextFromType) __wrap_clCreateContextFromType;
extern __typeof__(clGetContextInfo) __wrap_clGetContextInfo;
extern __typeof__(clRetainContext) __wrap_clRetainContext;
extern __typeof__(clReleaseContext) __wrap_clReleaseContext;

static struct _cl_platform_id { int opaque; } platforms[2];
static struct _cl_device_id { int opaque; } devices[2][2];
static struct _cl_context {
    unsigned refs, platform, releases;
    cl_device_id devices[2];
    cl_context_properties properties[3];
} slots[64], not_owned;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_barrier_t barrier;
static unsigned next_slot;
static void *parallel_outputs[2];
static _Thread_local unsigned mode, scenario, expected_platform, creates, releases, retains, probes;

static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "context fixture: %s\n", reason); abort(); }
}

/* Each thread gets its own script/counters. Slots are never recycled, so the
 * fixture can detect stale identities without dereferencing invalid pointers. */
void ctx_mock_start(unsigned p, unsigned creation, unsigned info)
{
    check(p < 2, "script platform");
    expected_platform = p; mode = creation; scenario = info;
    creates = releases = retains = probes = 0;
}

void ctx_mock_finish(unsigned c, unsigned r, unsigned t)
{
    check(creates == c, "creation call count");
    check(releases == r, "release call count");
    check(retains == t, "retain call count");
}

void ctx_mock_no_leaks(void)
{
    for (unsigned i = 0; i < next_slot; ++i) check(slots[i].refs == 0, "live context leaked");
}

void ctx_mock_allow_failed_finalizer(void)
{
    struct _cl_context *item = &slots[next_slot - 1];
    check(item->refs == 1 && item->releases == 1, "finalization must try once, not claim cleanup");
    item->refs = 0; /* Test-only cleanup of deliberately unreleased fixture reference. */
}

void ctx_mock_threads(int start)
{
    check((start ? pthread_barrier_init(&barrier, NULL, 2) : pthread_barrier_destroy(&barrier)) == 0,
          "barrier setup/teardown");
}

static void overlap(void)
{
    if (scenario == 20) {
        int rc = pthread_barrier_wait(&barrier);
        check(rc == 0 || rc == PTHREAD_BARRIER_SERIAL_THREAD, "barrier rendezvous");
    }
}

cl_int CL_API_CALL __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *out, cl_uint *total)
{
    check(total && ((n == 0 && !out) || (n == 2 && out)), "platform enumeration");
    *total = 2;
    if (out) { out[0] = &platforms[0]; out[1] = &platforms[1]; }
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n,
                                       cl_device_id *out, cl_uint *total)
{
    check(p == &platforms[0] || p == &platforms[1], "discovery platform identity");
    unsigned index = p == &platforms[1];
    check(kind == CL_DEVICE_TYPE_ALL && total && ((n == 0 && !out) || (n == 2 && out)), "device enumeration");
    *total = 2;
    if (out) { out[0] = &devices[index][0]; out[1] = &devices[index][1]; }
    return CL_SUCCESS;
}

static cl_context create(const cl_context_properties *p, const cl_device_id *d, cl_int *status)
{
    ++creates;
    check(p && (uintptr_t)p % _Alignof(cl_context_properties) == 0 &&
          p[0] == CL_CONTEXT_PLATFORM && p[1] == (intptr_t)&platforms[expected_platform] && p[2] == 0,
          "wrong platform property/layout");
    check(status != NULL && (uintptr_t)status % _Alignof(cl_int) == 0, "creation status pointer");
    overlap();
    if (mode == 1 || mode == 3) { *status = CL_INVALID_DEVICE; return mode == 1 ? NULL : &not_owned; }
    if (mode == 2) { *status = CL_SUCCESS; return NULL; }
    if (mode == 4 || mode == 5) return mode == 4 ? NULL : &not_owned;
    if (mode == 6) { *status = CL_DEVICE_NOT_FOUND; return NULL; }
    pthread_mutex_lock(&lock);
    check(next_slot < sizeof slots / sizeof *slots, "slot exhaustion");
    cl_context item = &slots[next_slot++];
    pthread_mutex_unlock(&lock);
    item->refs = 1; item->platform = expected_platform;
    memcpy(item->devices, d, sizeof item->devices);
    memcpy(item->properties, p, sizeof item->properties);
    *status = CL_SUCCESS;
    return item;
}

cl_context CL_API_CALL __wrap_clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
                                             notify cb, void *u, cl_int *e)
{
    check(!cb && !u && n == 2 && d && (uintptr_t)d % _Alignof(cl_device_id) == 0, "device creation arguments");
    check(d[0] == &devices[expected_platform][1] && d[1] == &devices[expected_platform][0], "device order/identity");
    return create(p, d, e);
}

cl_context CL_API_CALL __wrap_clCreateContextFromType(const cl_context_properties *p, cl_device_type kind,
                                                     notify cb, void *u, cl_int *e)
{
    check(!cb && !u && kind == (CL_DEVICE_TYPE_CPU | CL_DEVICE_TYPE_GPU), "device type creation arguments");
    const cl_device_id ordered[] = {&devices[expected_platform][1], &devices[expected_platform][0]};
    return create(p, ordered, e);
}

static void live(cl_context item, const char *reason)
{
    int found = 0;
    /* Compare only immutable slot addresses; never dereference untrusted inputs. */
    for (unsigned i = 0; i < sizeof slots / sizeof *slots; ++i) if (item == &slots[i]) { found = 1; break; }
    check(found && item->refs, reason);
}

cl_int CL_API_CALL __wrap_clRetainContext(cl_context item)
{
    ++retains;
    live(item, "retain identity");
    if (scenario == 19) return CL_OUT_OF_RESOURCES;
    ++item->refs;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clReleaseContext(cl_context item)
{
    ++releases;
    /* If a mutant publishes a failure handle, allow its assertion to unwind
     * without masking the diagnostic. Never treat this as a real reference. */
    if (item == &not_owned) return CL_INVALID_CONTEXT;
    live(item, "release of unknown or already dead context");
    overlap();
    if (++item->releases == 1 && (scenario == 1 || scenario == 2)) return CL_OUT_OF_RESOURCES;
    --item->refs;
    return CL_SUCCESS;
}

static cl_int output(size_t capacity, void *out, size_t *written, const void *value, size_t bytes, size_t alignment)
{
    if (!out) { check(capacity == 0, "probe capacity"); *written = bytes; return CL_SUCCESS; }
    check((uintptr_t)out % alignment == 0, "query alignment");
    if (bytes > capacity) return CL_INVALID_VALUE;
    memcpy(out, value, bytes); *written = bytes;
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetContextInfo(cl_context item, cl_context_info selector, size_t capacity,
                                         void *out, size_t *written)
{
    live(item, "query of unknown or dead context");
    check(written && item->platform == expected_platform, "wrong context information identity");
    if (selector == CL_CONTEXT_REFERENCE_COUNT || selector == CL_CONTEXT_NUM_DEVICES) {
        check(out && capacity == sizeof(cl_uint), "scalar buffer");
        if (selector == CL_CONTEXT_REFERENCE_COUNT && scenario == 20) {
            parallel_outputs[expected_platform] = out;
            overlap();
            check(parallel_outputs[0] != parallel_outputs[1], "shared context query storage");
            overlap();
        }
        if (scenario == 3 || (scenario == 20 && expected_platform == 0)) return CL_INVALID_CONTEXT;
        cl_uint value = selector == CL_CONTEXT_REFERENCE_COUNT ? item->refs : 2;
        if (scenario == 4 || (scenario == 20 && selector == CL_CONTEXT_REFERENCE_COUNT && expected_platform == 1))
            value = UINT32_C(0xf1234567);
        if (scenario == 5 || scenario == 21) value = 1 + (probes > 0);
        if (scenario == 7) { *written = sizeof(value) - 1; return CL_SUCCESS; }
        if (scenario == 18) return CL_SUCCESS; /* untouched size and value */
        return output(capacity, out, written, &value, sizeof value, _Alignof(cl_uint));
    }
    if (selector == CL_CONTEXT_DEVICES) {
        cl_device_id values[] = {item->devices[0], item->devices[1]};
        if (scenario == 8) values[1] = NULL;
        if (scenario == 9) { *written = sizeof values - 1; return CL_SUCCESS; }
        if (scenario == 10) { *written = SIZE_MAX - SIZE_MAX % sizeof(cl_device_id); return CL_SUCCESS; }
        if (scenario == 13 && out) { *written = capacity + sizeof(cl_device_id); return CL_SUCCESS; }
        if (scenario == 14 && out) return CL_OUT_OF_HOST_MEMORY;
        if (scenario == 16 && out) { *written = capacity; return CL_SUCCESS; }
        if (!out) ++probes;
        size_t bytes = sizeof values;
        if ((scenario == 5 || scenario == 21) && probes == 1 && !out) bytes /= 2;
        if (scenario == 21 && probes == 1 && out) bytes /= 2;
        return output(capacity, out, written, values, bytes, _Alignof(cl_device_id));
    }
    check(selector == CL_CONTEXT_PROPERTIES, "unknown selector");
    cl_context_properties values[3];
    memcpy(values, item->properties, sizeof values);
    if (scenario == 11) values[2] = 1;
    if (scenario == 12) values[0] = CL_CONTEXT_PLATFORM + 1;
    if (scenario == 15) values[1] = (intptr_t)&platforms[!expected_platform];
    if (scenario == 17) return output(capacity, out, written, values, 0, _Alignof(cl_context_properties));
    return output(capacity, out, written, values, sizeof values, _Alignof(cl_context_properties));
}