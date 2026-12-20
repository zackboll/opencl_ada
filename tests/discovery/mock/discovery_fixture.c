// SPDX-License-Identifier: Apache-2.0
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <CL/cl_ext.h>

#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { PLATFORMS, DEVICES, PLATFORM_INFO, DEVICE_INFO };
enum { WRITE, OMIT_LAST, NULL_LAST, OVERLAP, OMIT_FIRST, OMIT_COUNT };
enum { NO_IDENTITY = -1, IDENTITIES = 4 };

struct _cl_platform_id { unsigned index; };
struct _cl_device_id { unsigned index; };
static struct _cl_platform_id platforms[IDENTITIES];
static struct _cl_device_id devices[IDENTITIES];

struct step {
    int op;
    cl_ulong selector;
    size_t capacity;
    cl_int status;
    cl_ulong reported;
    cl_ulong value;
    int flag;
    int identity;
    unsigned round;
};

static _Thread_local struct step steps[40];
static _Thread_local unsigned length, current, required;
static _Thread_local int allow_tail;
static pthread_barrier_t overlap;
static pthread_mutex_t fill_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned arrived;
static struct fill {
    struct step step;
    uintptr_t data, size;
} fills[2];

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
                         cl_ulong reported, cl_ulong value, int flag, int identity, unsigned round)
{
    require(length < sizeof steps / sizeof steps[0], "script overflow");
    require(op == PLATFORMS ? identity == NO_IDENTITY : identity >= 0 && identity < IDENTITIES,
            "invalid scripted identity");
    require(!round || ((op == PLATFORM_INFO || op == DEVICE_INFO) && capacity && flag == WRITE),
            "fill round requires a value call");
    steps[length++] = (struct step){op, selector, capacity, status, reported, value, flag, identity, round};
}

/* For selected controls, script safe replies to forbidden calls so a
   mutant can reach the semantic assertion. Finish checks the exact count
   if the assertion succeeds. Other scenarios have no optional tail. */
void discovery_mock_allow_mutation_tail(void)
{
    require(!allow_tail && length > 0 && current == 0, "invalid optional tail");
    required = length;
    allow_tail = 1;
}

void discovery_mock_finish(void)
{
    require(current == (allow_tail ? required : length), "wrong number of native calls");
    current = length = required = 0;
    allow_tail = 0;
}

void discovery_mock_begin_overlap(void)
{
    require(pthread_barrier_init(&overlap, NULL, 2) == 0, "barrier init");
}

void discovery_mock_end_overlap(void)
{
    require(arrived == 0, "incomplete fill round");
    require(pthread_barrier_destroy(&overlap) == 0, "barrier destroy");
}

static int meet(void)
{
    int status = pthread_barrier_wait(&overlap);
    require(status == 0 || status == PTHREAD_BARRIER_SERIAL_THREAD, "barrier wait");
    return status == PTHREAD_BARRIER_SERIAL_THREAD;
}

static struct step next(int op, const void *handle, cl_ulong selector, size_t capacity,
                        void *value, void *size)
{
    require(current < length, "unexpected extra call");
    struct step step = steps[current++];
    if (step.op != op || step.selector != selector) {
        fprintf(stderr, "expected op %d selector %#llx, got op %d selector %#llx\n",
                step.op, (unsigned long long)step.selector, op, (unsigned long long)selector);
        require(0, "wrong operation, selector or filter");
    }
    switch (op) {
    case DEVICES: require(handle == &platforms[step.identity], "wrong device enumeration platform"); break;
    case PLATFORM_INFO: require(handle == &platforms[step.identity], "wrong platform info identity"); break;
    case DEVICE_INFO: require(handle == &devices[step.identity], "wrong device info identity"); break;
    }
    require(step.capacity == capacity, "wrong input capacity");
    require((capacity == 0) == (value == NULL), "wrong data pointer for capacity");
    require(size != NULL, "missing returned-count pointer");
    if (step.flag == OVERLAP)
        meet();
    return step;
}

static int disjoint(uintptr_t a, size_t a_bytes, uintptr_t b, size_t b_bytes)
{
    return a < b ? b - a >= a_bytes : a - b >= b_bytes;
}

static void begin_fill(struct step step, void *out, size_t *written)
{
    if (!step.round)
        return;
    require(pthread_mutex_lock(&fill_lock) == 0, "fill lock");
    require(arrived < 2, "too many fills in round");
    fills[arrived++] = (struct fill){step, (uintptr_t)out, (uintptr_t)written};
    require(pthread_mutex_unlock(&fill_lock) == 0, "fill unlock");
    meet();
    /* Both calls are in flight. Validate all output ranges before either
       writer can touch a bad (shared) range, including its own size output. */
    const struct fill a = fills[0], b = fills[1];
    require(a.step.round == b.step.round && a.step.op == b.step.op &&
            a.step.selector == b.step.selector && a.step.identity != b.step.identity,
            "wrong pair of information fills");
    require(disjoint(a.data, a.step.capacity, b.data, b.step.capacity) &&
            disjoint(a.size, sizeof(size_t), b.size, sizeof(size_t)) &&
            disjoint(a.data, a.step.capacity, a.size, sizeof(size_t)) &&
            disjoint(a.data, a.step.capacity, b.size, sizeof(size_t)) &&
            disjoint(b.data, b.step.capacity, a.size, sizeof(size_t)) &&
            disjoint(b.data, b.step.capacity, b.size, sizeof(size_t)),
            "overlapping information output buffers");
}

static void end_fill(struct step step)
{
    if (!step.round)
        return;
    /* Both writes complete before either call returns to its Ada caller.
       Publish the reset before the next round may register. */
    if (meet())
        arrived = 0;
    meet();
}

static unsigned list_identity(struct step step, size_t slot)
{
    return (step.value >> (2 * slot)) & 3;
}

static size_t slots(struct step step)
{
    size_t count = step.reported < step.capacity ? step.reported : step.capacity;
    require(count <= IDENTITIES, "fixture list too large");
    if (count && step.flag == OMIT_LAST)
        --count;
    return count;
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetPlatformIDs(
    cl_uint capacity, cl_platform_id *out, cl_uint *total)
{
    struct step step = next(PLATFORMS, NULL, 0, capacity, out, total);
    require(aligned(total, _Alignof(cl_uint)), "misaligned platform count");
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *total = (cl_uint)step.reported;
        size_t count = slots(step);
        require(aligned(out, _Alignof(cl_platform_id)), "misaligned platform storage");
        for (size_t i = 0; i < count; ++i)
            out[i] = (i + 1 == count && step.flag == NULL_LAST) ? NULL
                : &platforms[list_identity(step, i)];
    }
    return step.status;
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetDeviceIDs(
    cl_platform_id platform, cl_device_type filter, cl_uint capacity, cl_device_id *out, cl_uint *total)
{
    struct step step = next(DEVICES, platform, filter, capacity, out, total);
    require(aligned(total, _Alignof(cl_uint)), "misaligned device count");
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *total = (cl_uint)step.reported;
        size_t count = slots(step);
        require(aligned(out, _Alignof(cl_device_id)), "misaligned device storage");
        for (size_t i = 0; i < count; ++i)
            out[i] = (i + 1 == count && step.flag == NULL_LAST) ? NULL
                : &devices[list_identity(step, i)];
    }
    return step.status;
}

static void write_string(struct step step, void *out)
{
    static const char data[][80] = {
        "Ada", "", "Bad!", "A\0a", "CL",
        "platform two", "platform zero", "device three", "device two", "device one", "device zero",
        "0123456789abcdef",
        "OpenCL 1.0 vendor 9.9", "OpenCL 1.2 vendor", "OpenCL 3.0 vendor", "OpenCL 2.1 vendor",
        "OpenCL C 1.2 vendor", "OpenCL C 2.0 vendor", "OpenCL 3.0.42 vendor", "OpenCL 1024.0 vendor",
        "cl_demo  cl_demo_plus ", "cl_khr_extended_versioning_fake", "cl_khr_extended_versioning cl_demo",
        "cl_demo cl_demo", "cl_demo\tcl_demo_plus", "cl_demo", "OpenCL 3.1 vendor",
        "OpenCL 1.1 vendor", "OpenCL C 1.1 vendor", "cl_demo_plus"
    };
    require(step.value < sizeof data / sizeof data[0], "bad string fixture value");
    size_t bytes = step.reported < step.capacity ? step.reported : step.capacity;
    require(bytes <= sizeof data[0], "bad fixture string size");
    if (bytes && step.flag == OMIT_LAST)
        --bytes;
    size_t start = bytes && step.flag == OMIT_FIRST ? 1 : 0;
    memcpy((char *)out + start, data[step.value] + start, bytes - start);
}

/* The fixture encodes test cases independently using the pinned C macros. */
static void write_versions(struct step step, void *out, size_t stride, size_t alignment)
{
    static const cl_name_version data[][3] = {
        {{CL_MAKE_VERSION(0, 0, 0), "cl_demo"}, {CL_MAKE_VERSION(2, 1, 9), "cl_demo_plus"}},
        {{CL_MAKE_VERSION(2, 1, 9), "cl_demo_plus"}, {CL_MAKE_VERSION(0, 0, 0), "cl_demo"}},
        {{CL_MAKE_VERSION(1, 0, 0), "cl_khr_extended_versioning"}, {0, "cl_demo"}},
        {{CL_MAKE_VERSION(3, 0, 4), "OpenCL C"}, {CL_MAKE_VERSION(1, 2, 7), "OpenCL C"}},
        {{CL_MAKE_VERSION(3, 0, 0), "__opencl_c_images"}, {CL_MAKE_VERSION(3, 0, 0), "__opencl_c_fp64"}},
        {{CL_MAKE_VERSION(3, 0, 0), "__opencl_c_images"}, {CL_MAKE_VERSION(3, 0, 1), "__opencl_c_images"}},
        {{CL_MAKE_VERSION(3, 0, 4), "OpenCL C"}, {CL_MAKE_VERSION(3, 0, 7), "OpenCL C"}},
        {{CL_MAKE_VERSION(3, 0, 0), "Not OpenCL C"}},
        {{CL_MAKE_VERSION(3, 0, 0), "123456789012345678901234567890123456789012345678901234567890123"}}
    };
    require(stride == sizeof(cl_name_version) && step.capacity % stride == 0 && aligned(out, alignment),
            "wrong versioned array alignment or stride");
    require(step.value < sizeof data / sizeof data[0], "unknown versioned fixture value");
    size_t count = (step.capacity < step.reported ? step.capacity : step.reported) / stride;
    require(count <= 3, "versioned fixture count");
    if (count && step.flag == OMIT_LAST)
        --count;
    memcpy(out, data[step.value], count * stride);
    if (count && step.flag == OMIT_FIRST)
        memset((char *)out + offsetof(cl_name_version, name), 'z', CL_NAME_VERSION_MAX_NAME_SIZE);
}

static void write_version(struct step step, void *out)
{
    require(step.capacity == sizeof(cl_version) && aligned(out, _Alignof(cl_version)), "wrong version scalar layout");
    cl_version version = (cl_version)step.value;
    memcpy(out, &version, sizeof version);
}

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetPlatformInfo(
    cl_platform_id platform, cl_platform_info selector, size_t capacity, void *out, size_t *written)
{
    struct step step = next(PLATFORM_INFO, platform, selector, capacity, out, written);
    require(aligned(written, _Alignof(size_t)), "misaligned size pointer");
    begin_fill(step, out, written);
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *written = (size_t)step.reported;
        if (out) {
            if (selector == CL_PLATFORM_NUMERIC_VERSION)
                write_version(step, out);
            else if (selector == CL_PLATFORM_EXTENSIONS_WITH_VERSION)
                write_versions(step, out, sizeof(cl_name_version), _Alignof(cl_name_version));
            else
                write_string(step, out);
        }
    }
    end_fill(step);
    return step.status;
}

#define SCALAR(T) do { \
    require(capacity == sizeof(T) && aligned(out, _Alignof(T)), "wrong scalar layout"); \
    T value = (T)step.value; \
    memcpy(out, &value, sizeof value); \
} while (0)

static void write_device_value(struct step step, cl_device_info selector, size_t capacity, void *out);

CL_API_ENTRY cl_int CL_API_CALL __wrap_clGetDeviceInfo(
    cl_device_id device, cl_device_info selector, size_t capacity, void *out, size_t *written)
{
    struct step step = next(DEVICE_INFO, device, selector, capacity, out, written);
    require(aligned(written, _Alignof(size_t)), "misaligned size pointer");
    begin_fill(step, out, written);
    if (step.status == CL_SUCCESS) {
        if (step.flag != OMIT_COUNT)
            *written = (size_t)step.reported;
        if (out)
            write_device_value(step, selector, capacity, out);
    }
    end_fill(step);
    return step.status;
}

static void write_device_value(struct step step, cl_device_info selector, size_t capacity, void *out)
{
    switch (selector) {
    case CL_DEVICE_TYPE: SCALAR(cl_device_type); break;
    case CL_DEVICE_VENDOR_ID:
    case CL_DEVICE_MAX_COMPUTE_UNITS:
    case CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS: SCALAR(cl_uint); break;
    case CL_DEVICE_GLOBAL_MEM_SIZE: SCALAR(cl_ulong); break;
    case CL_DEVICE_COMPILER_AVAILABLE:
    case CL_DEVICE_AVAILABLE: SCALAR(cl_bool); break;
    case CL_DEVICE_NUMERIC_VERSION:
    case CL_DEVICE_OPENCL_C_NUMERIC_VERSION_KHR: write_version(step, out); break;
    case CL_DEVICE_EXTENSIONS_WITH_VERSION:
    case CL_DEVICE_OPENCL_C_ALL_VERSIONS:
    case CL_DEVICE_OPENCL_C_FEATURES:
        write_versions(step, out, sizeof(cl_name_version), _Alignof(cl_name_version)); break;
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
}