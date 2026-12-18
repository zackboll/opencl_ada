// SPDX-License-Identifier: Apache-2.0
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>

#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { PLATFORMS, DEVICES, PLATFORM_INFO, DEVICE_INFO };
enum { WRITE, OMIT_LAST, NULL_LAST, OVERLAP, OMIT_FIRST, OMIT_COUNT };

struct _cl_platform_id { unsigned index; };
struct _cl_device_id { unsigned index; };
static struct _cl_platform_id platforms[4];
static struct _cl_device_id devices[4];

struct step {
    int op;
    cl_ulong selector;
    size_t capacity;
    cl_int status;
    cl_ulong reported;
    cl_ulong value;
    int flag;
};

static _Thread_local struct step steps[24];
static _Thread_local unsigned length, current;
static pthread_barrier_t overlap;

static void require(int condition, const char *message)
{
    if (!condition) {
        fprintf(stderr, "mock call %u of %u: %s\n", current, length, message);
        abort();
    }
}

static int aligned(const void *address, size_t alignment)
{
    return (uintptr_t)address % alignment == 0;
}

void discovery_mock_push(int op, cl_ulong selector, size_t capacity, cl_int status,
                         cl_ulong reported, cl_ulong value, int flag)
{
    require(length < sizeof steps / sizeof steps[0], "script overflow");
    steps[length++] = (struct step){op, selector, capacity, status, reported, value, flag};
}

void discovery_mock_finish(void)
{
    require(current == length, "script not consumed");
    current = length = 0;
}

void discovery_mock_begin_overlap(void)
{
    require(pthread_barrier_init(&overlap, NULL, 2) == 0, "barrier init");
}

void discovery_mock_end_overlap(void)
{
    require(pthread_barrier_destroy(&overlap) == 0, "barrier destroy");
}

static struct step next(int op, cl_ulong selector, size_t capacity, void *value, void *size)
{
    require(current < length, "unexpected extra call");
    struct step step = steps[current++];
    require(step.op == op && step.selector == selector, "wrong operation, selector or filter");
    require(step.capacity == capacity, "wrong input capacity");
    require((capacity == 0) == (value == NULL), "wrong data pointer for capacity");
    require(size != NULL, "missing returned-count pointer");
    if (step.flag == OVERLAP) {
        int status = pthread_barrier_wait(&overlap);
        require(status == 0 || status == PTHREAD_BARRIER_SERIAL_THREAD, "barrier wait");
    }
    return step;
}

static size_t slots(struct step step)
{
    size_t count = step.reported < step.capacity ? step.reported : step.capacity;
    require(count <= 4, "fixture list too large");
    if (count && step.flag == OMIT_LAST)
        --count;
    return count;
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetPlatformIDs(
    cl_uint capacity, cl_platform_id *out, cl_uint *total)
{
    struct step step = next(PLATFORMS, 0, capacity, out, total);
    require(aligned(total, _Alignof(cl_uint)), "misaligned platform count");
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *total = (cl_uint)step.reported;
        size_t count = slots(step);
        require(aligned(out, _Alignof(cl_platform_id)), "misaligned platform storage");
        for (size_t i = 0; i < count; ++i)
            out[i] = (i + 1 == count && step.flag == NULL_LAST) ? NULL : &platforms[i];
    }
    return step.status;
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetDeviceIDs(
    cl_platform_id platform, cl_device_type filter, cl_uint capacity, cl_device_id *out, cl_uint *total)
{
    struct step step = next(DEVICES, filter, capacity, out, total);
    require(platform == &platforms[0], "wrong platform identity");
    require(aligned(total, _Alignof(cl_uint)), "misaligned device count");
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *total = (cl_uint)step.reported;
        size_t count = slots(step);
        require(aligned(out, _Alignof(cl_device_id)), "misaligned device storage");
        for (size_t i = 0; i < count; ++i)
            out[i] = (i + 1 == count && step.flag == NULL_LAST) ? NULL : &devices[i];
    }
    return step.status;
}

static void write_string(struct step step, void *out)
{
    static const char data[][5] = { "Ada", "", "Bad!", "A\0a", "CL" };
    require(step.value < sizeof data / sizeof data[0], "bad string fixture value");
    size_t bytes = step.reported < step.capacity ? step.reported : step.capacity;
    require(bytes <= sizeof data[0], "bad fixture string size");
    if (bytes && step.flag == OMIT_LAST)
        --bytes;
    size_t start = bytes && step.flag == OMIT_FIRST ? 1 : 0;
    memcpy((char *)out + start, data[step.value] + start, bytes - start);
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetPlatformInfo(
    cl_platform_id platform, cl_platform_info selector, size_t capacity, void *out, size_t *written)
{
    struct step step = next(PLATFORM_INFO, selector, capacity, out, written);
    require(platform == &platforms[0], "wrong platform info identity");
    require(aligned(written, _Alignof(size_t)), "misaligned size pointer");
    if (step.status == CL_SUCCESS) {
        *written = (size_t)step.reported;
        if (out)
            write_string(step, out);
    }
    return step.status;
}

#define SCALAR(T) do { \
    require(capacity == sizeof(T) && aligned(out, _Alignof(T)), "wrong scalar layout"); \
    T value = (T)step.value; \
    memcpy(out, &value, sizeof value); \
} while (0)

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetDeviceInfo(
    cl_device_id device, cl_device_info selector, size_t capacity, void *out, size_t *written)
{
    struct step step = next(DEVICE_INFO, selector, capacity, out, written);
    require(device == &devices[0], "wrong device info identity");
    require(aligned(written, _Alignof(size_t)), "misaligned size pointer");
    if (step.status != CL_SUCCESS)
        return step.status;
    *written = (size_t)step.reported;
    if (!out)
        return CL_SUCCESS;
    switch (selector) {
    case CL_DEVICE_TYPE: SCALAR(cl_device_type); break;
    case CL_DEVICE_VENDOR_ID:
    case CL_DEVICE_MAX_COMPUTE_UNITS:
    case CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS: SCALAR(cl_uint); break;
    case CL_DEVICE_GLOBAL_MEM_SIZE: SCALAR(cl_ulong); break;
    case CL_DEVICE_AVAILABLE: SCALAR(cl_bool); break;
    case CL_DEVICE_MAX_WORK_GROUP_SIZE: SCALAR(size_t); break;
    case CL_DEVICE_MAX_WORK_ITEM_SIZES: {
        require(aligned(out, _Alignof(size_t)) && capacity % sizeof(size_t) == 0,
                "missing native array alignment or stride");
        size_t count = step.reported < capacity ? step.reported : capacity;
        count /= sizeof(size_t);
        if (count && step.flag == OMIT_LAST)
            --count;
        for (size_t i = 0; i < count; ++i) {
            size_t value = (size_t)step.value + i;
            memcpy((char *)out + i * sizeof value, &value, sizeof value);
        }
        break;
    }
    default: write_string(step, out); break;
    }
    return CL_SUCCESS;
}