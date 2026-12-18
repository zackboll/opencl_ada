/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateBuffer) __wrap_clCreateBuffer;
extern __typeof__(clRetainMemObject) __wrap_clRetainMemObject;
extern __typeof__(clReleaseMemObject) __wrap_clReleaseMemObject;
extern __typeof__(clGetMemObjectInfo) __wrap_clGetMemObjectInfo;
extern __typeof__(clEnqueueReadBuffer) __wrap_clEnqueueReadBuffer;
extern __typeof__(clEnqueueWriteBuffer) __wrap_clEnqueueWriteBuffer;

static struct _cl_context { int token; } context;
static struct _cl_command_queue { int token; } queue;
static struct _cl_mem { int token; } memory, alternate;
static struct _cl_event { int token; } first_event, second_event, output_event;
static unsigned step;
static const void *source;
static void *destination;
static const cl_event *list;
static cl_event *output;
#define MASK ((UINT64_C(1) << 63) | CL_MEM_READ_ONLY)
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "buffer ABI: %s\n", message); exit(1); }
}

void buffer_layout(unsigned m, unsigned ma, unsigned e, unsigned ea,
                   unsigned f, unsigned fa, unsigned s, unsigned sa,
                   unsigned k, unsigned ka, unsigned n, unsigned na,
                   unsigned b, unsigned ba, unsigned stride, unsigned boolean, unsigned bool_align)
{
#define LAYOUT(bits, align, type, label) \
    check((bits) == sizeof(type) * CHAR_BIT && (align) == _Alignof(type), label " layout")
    LAYOUT(m, ma, cl_mem, "memory handle");
    LAYOUT(e, ea, cl_event, "event handle");
    LAYOUT(f, fa, cl_mem_flags, "flag mask");
    LAYOUT(s, sa, cl_mem_info, "selector");
    LAYOUT(k, ka, cl_mem_object_type, "object type");
    LAYOUT(n, na, size_t, "size_t");
    LAYOUT(b, ba, unsigned char, "host array");
    LAYOUT(boolean, bool_align, cl_bool, "blocking flag");
#undef LAYOUT
    check(stride == sizeof(unsigned char), "host array stride");
    _Static_assert(_Generic((cl_mem_flags)0, cl_ulong: 1, default: 0), "memory flags typedef");
    _Static_assert((cl_mem_flags)-1 > 0, "memory flags unsigned");
}

void buffer_constants(cl_mem_info type, cl_mem_info flags, cl_mem_info size, cl_mem_info refs,
                      cl_mem_info parent, cl_mem_object_type buffer, cl_mem_flags rw,
                      cl_mem_flags ro, cl_mem_flags wo, cl_mem_flags max, cl_bool yes, cl_bool no)
{
    check(type == CL_MEM_TYPE && flags == CL_MEM_FLAGS && size == CL_MEM_SIZE &&
          refs == CL_MEM_REFERENCE_COUNT && parent == CL_MEM_CONTEXT, "memory information selector");
    check(buffer == CL_MEM_OBJECT_BUFFER && rw == CL_MEM_READ_WRITE && ro == CL_MEM_READ_ONLY &&
          wo == CL_MEM_WRITE_ONLY && max == (cl_mem_flags)-1, "object type/access/unsigned flags");
    check(yes == CL_TRUE && no == CL_FALSE, "blocking flag values");
}

void buffer_errors(cl_int allocation, cl_int mem, cl_int host, cl_int size,
                   cl_int waits, cl_int alignment, cl_int execution)
{
    check(allocation == CL_MEM_OBJECT_ALLOCATION_FAILURE && mem == CL_INVALID_MEM_OBJECT &&
          host == CL_INVALID_HOST_PTR && size == CL_INVALID_BUFFER_SIZE &&
          waits == CL_INVALID_EVENT_WAIT_LIST && alignment == CL_MISALIGNED_SUB_BUFFER_OFFSET &&
          execution == CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST, "memory and transfer error codes");
}

void buffer_nulls(cl_mem mem, cl_event ev) { check(!mem && !ev, "null handles"); }
cl_context buffer_parent(void) { return &context; }
cl_command_queue buffer_queue(void) { return &queue; }
cl_mem buffer_expected(unsigned which) { return which ? &alternate : &memory; }
cl_event buffer_event(unsigned which) { return which == 0 ? &first_event : which == 1 ? &second_event : &output_event; }
void buffer_addresses(const void *src, void *dst, const cl_event *waits, cl_event *ev)
{ source = src; destination = dst; list = waits; output = ev; }
void buffer_abi_done(void) { check(step == 14, "incomplete call script"); }

cl_mem CL_API_CALL __wrap_clCreateBuffer(cl_context parent, cl_mem_flags flags, size_t size, void *host, cl_int *err)
{
    unsigned call = step++;
    check(call < 3 && parent == &context, "create symbol/parent");
    check(flags == MASK && size == LARGE + 5, "allocation size/flags forwarding");
    check(host == (call == 0 ? destination : NULL), "allocation host pointer");
    check((err != NULL) == (call != 1), "allocation nullable error pointer");
    if (err) *err = call == 2 ? CL_INVALID_BUFFER_SIZE : CL_SUCCESS;
    return call == 0 ? &memory : call == 1 ? &alternate : NULL;
}

cl_int CL_API_CALL __wrap_clRetainMemObject(cl_mem mem)
{
    check(step++ == 3 && mem == &alternate, "retain symbol/handle");
    return CL_OUT_OF_RESOURCES;
}

cl_int CL_API_CALL __wrap_clReleaseMemObject(cl_mem mem)
{
    check(step++ == 4 && mem == &memory, "release symbol/handle");
    return CL_INVALID_MEM_OBJECT;
}

cl_int CL_API_CALL __wrap_clGetMemObjectInfo(cl_mem mem, cl_mem_info selector, size_t cap, void *data, size_t *written)
{
    unsigned call = step++;
    check(call >= 5 && call <= 10 && mem == &alternate, "info symbol/handle");
    if (call == 5) {
        check(selector == CL_MEM_SIZE && !data && cap == LARGE + 9 && written, "native info size/optional buffer");
        *written = LARGE + 21;
        return CL_INVALID_VALUE;
    }
#define INFO(order, key, type, value) case order: { \
    const type result = (value); \
    check(selector == key && data && cap == sizeof result, "metadata selector/storage"); \
    check((uintptr_t)data % _Alignof(type) == 0, "metadata alignment"); \
    check((written == NULL) == (call == 10), "optional returned size"); \
    if (written) { *written = sizeof result; } \
    memcpy(data, &result, sizeof result); break; }
    switch (call) {
        INFO(6, CL_MEM_SIZE, size_t, LARGE + 22)
        INFO(7, CL_MEM_FLAGS, cl_mem_flags, MASK)
        INFO(8, CL_MEM_TYPE, cl_mem_object_type, CL_MEM_OBJECT_BUFFER)
        INFO(9, CL_MEM_REFERENCE_COUNT, cl_uint, UINT32_MAX - 2)
        INFO(10, CL_MEM_CONTEXT, cl_context, &context)
    }
#undef INFO
    return CL_SUCCESS;
}

static void transfer(unsigned which, cl_command_queue q, cl_mem mem, cl_bool blocking, size_t offset,
                     size_t size, const void *host, cl_uint count, const cl_event *waits, cl_event *ev)
{
    check(q == &queue && mem == (which == 0 ? &memory : &alternate), "transfer queue/memory identity");
    check(blocking == (which == 0 ? CL_FALSE : CL_TRUE), "transfer blocking flag");
    check(offset == LARGE + 17 + which && size == LARGE + 31 + which, "transfer offset/length ABI");
    check(host == (which == 0 ? source : destination), "transfer host pointer");
    if (which == 1) {
        check(count == 0 && waits == NULL && ev == NULL, "null event pointers");
    } else {
        check(count == 2 && waits == list && ev == output, "event pointer forwarding");
        check(waits[0] == &first_event && waits[1] == &second_event && *ev == NULL, "event input representation");
        *ev = &output_event;
    }
}

cl_int CL_API_CALL __wrap_clEnqueueWriteBuffer(cl_command_queue q, cl_mem mem, cl_bool block, size_t off,
                                              size_t size, const void *host, cl_uint count,
                                              const cl_event *waits, cl_event *ev)
{
    check(step++ == 11, "write symbol/order");
    transfer(0, q, mem, block, off, size, host, count, waits, ev);
    check(((const unsigned char *)host)[0] == 0x97 && ((const unsigned char *)host)[1] == 0x3c,
          "write byte layout");
    return CL_INVALID_EVENT_WAIT_LIST;
}

cl_int CL_API_CALL __wrap_clEnqueueReadBuffer(cl_command_queue q, cl_mem mem, cl_bool block, size_t off,
                                             size_t size, void *host, cl_uint count,
                                             const cl_event *waits, cl_event *ev)
{
    unsigned call = step++;
    check(call == 12 || call == 13, "read symbol/order");
    transfer(call - 11, q, mem, block, off, size, host, count, waits, ev);
    ((unsigned char *)host)[0] = 0xe1;
    ((unsigned char *)host)[1] = 0x70;
    return CL_SUCCESS;
}