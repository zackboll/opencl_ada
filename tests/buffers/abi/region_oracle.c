/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header oracle for the OPENCL-015 buffer commands. The
 * Ada driver reports its own layouts and calls each generated import once;
 * every forwarded value is checked against cl.h here, never against Ada. */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern __typeof__(clCreateSubBuffer) __wrap_clCreateSubBuffer;
extern __typeof__(clEnqueueCopyBuffer) __wrap_clEnqueueCopyBuffer;
extern __typeof__(clEnqueueFillBuffer) __wrap_clEnqueueFillBuffer;
extern __typeof__(clEnqueueReadBufferRect) __wrap_clEnqueueReadBufferRect;
extern __typeof__(clEnqueueWriteBufferRect) __wrap_clEnqueueWriteBufferRect;
extern __typeof__(clEnqueueCopyBufferRect) __wrap_clEnqueueCopyBufferRect;

static struct _cl_command_queue { int token; } queue;
static struct _cl_mem { int token; } parent, child, other;
static struct _cl_event { int token; } first, second, produced;
static unsigned step;
static const void *pattern, *host_in;
static void *host_out;
static const cl_event *waits;
static cl_event *output;
static const size_t *origin_a, *origin_b, *extent;
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "buffer region ABI: %s\n", message); exit(1); }
}

/* Size, alignment and field offsets of cl_buffer_region as seen by Ada. */
void region_layout(unsigned bits, unsigned align, unsigned origin_offset, unsigned size_offset,
                   unsigned origin_bits, unsigned size_bits, unsigned type_bits, unsigned type_align)
{
    check(bits == sizeof(cl_buffer_region) * CHAR_BIT && align == _Alignof(cl_buffer_region),
          "buffer region layout");
    check(origin_offset == offsetof(cl_buffer_region, origin) &&
          size_offset == offsetof(cl_buffer_region, size), "buffer region field offsets");
    check(origin_bits == sizeof(size_t) * CHAR_BIT && size_bits == sizeof(size_t) * CHAR_BIT,
          "buffer region field widths");
    check(type_bits == sizeof(cl_buffer_create_type) * CHAR_BIT &&
          type_align == _Alignof(cl_buffer_create_type), "create type layout");
    _Static_assert(sizeof(cl_buffer_region) == 2 * sizeof(size_t), "no padding in cl_buffer_region");
}

void region_constants(cl_buffer_create_type region, cl_int overlap, cl_mem_info associated, cl_mem_info offset,
                      cl_device_info align, cl_command_type copy, cl_command_type read_rect,
                      cl_command_type write_rect, cl_command_type copy_rect, cl_command_type fill)
{
    check(region == CL_BUFFER_CREATE_TYPE_REGION, "create type region value");
    check(overlap == CL_MEM_COPY_OVERLAP, "copy overlap status");
    check(associated == CL_MEM_ASSOCIATED_MEMOBJECT && offset == CL_MEM_OFFSET, "sub-buffer selectors");
    check(align == CL_DEVICE_MEM_BASE_ADDR_ALIGN, "base alignment selector");
    check(copy == CL_COMMAND_COPY_BUFFER && read_rect == CL_COMMAND_READ_BUFFER_RECT &&
          write_rect == CL_COMMAND_WRITE_BUFFER_RECT && copy_rect == CL_COMMAND_COPY_BUFFER_RECT &&
          fill == CL_COMMAND_FILL_BUFFER, "command type values");
}

cl_command_queue region_queue(void) { return &queue; }
cl_mem region_memory(unsigned which) { return which == 0 ? &parent : which == 1 ? &child : &other; }
cl_event region_event(unsigned which) { return which == 0 ? &first : which == 1 ? &second : &produced; }
void region_addresses(const void *fill_pattern, const void *source, void *destination,
                      const cl_event *list, cl_event *event,
                      const size_t *a, const size_t *b, const size_t *r)
{
    pattern = fill_pattern; host_in = source; host_out = destination; waits = list; output = event;
    origin_a = a; origin_b = b; extent = r;
}
void region_done(void) { check(step == 6, "incomplete call script"); }

static void events(cl_uint count, const cl_event *list, cl_event *event)
{
    check(count == 2 && list == waits && event == output, "event pointer forwarding");
    check(list[0] == &first && list[1] == &second && *event == NULL, "event input representation");
    *event = &produced;
}

static void triples(const size_t *a, const size_t *b, const size_t *r)
{
    check(a == origin_a && b == origin_b && r == extent, "origin/region pointer forwarding");
    check((uintptr_t)a % _Alignof(size_t) == 0 && (uintptr_t)b % _Alignof(size_t) == 0 &&
          (uintptr_t)r % _Alignof(size_t) == 0, "origin/region alignment");
    check(a[0] == LARGE + 1 && a[1] == LARGE + 2 && a[2] == LARGE + 3, "first origin values");
    check(b[0] == LARGE + 4 && b[1] == LARGE + 5 && b[2] == LARGE + 6, "second origin values");
    check(r[0] == LARGE + 7 && r[1] == LARGE + 8 && r[2] == LARGE + 9, "region values");
}

static void pitches(size_t a, size_t b, size_t c, size_t d)
{
    check(a == LARGE + 11 && b == LARGE + 12 && c == LARGE + 13 && d == LARGE + 14, "rect pitch forwarding");
}

cl_mem CL_API_CALL __wrap_clCreateSubBuffer(cl_mem buffer, cl_mem_flags flags, cl_buffer_create_type kind,
                                            const void *info, cl_int *err)
{
    check(step++ == 0 && buffer == &parent, "sub-buffer symbol/parent");
    check(flags == ((UINT64_C(1) << 62) | CL_MEM_READ_ONLY), "sub-buffer flags");
    check(kind == CL_BUFFER_CREATE_TYPE_REGION && info, "sub-buffer create type/info");
    const cl_buffer_region *region = info;
    check((uintptr_t)info % _Alignof(cl_buffer_region) == 0, "sub-buffer region alignment");
    check(region->origin == LARGE + 64 && region->size == LARGE + 96, "sub-buffer region fields");
    check(err != NULL, "sub-buffer error pointer");
    *err = CL_MISALIGNED_SUB_BUFFER_OFFSET;
    return &child;
}

cl_int CL_API_CALL __wrap_clEnqueueCopyBuffer(cl_command_queue q, cl_mem src, cl_mem dst, size_t src_offset,
                                              size_t dst_offset, size_t size, cl_uint count,
                                              const cl_event *list, cl_event *event)
{
    check(step++ == 1 && q == &queue, "copy symbol/queue");
    check(src == &parent && dst == &other, "copy source/destination order");
    check(src_offset == LARGE + 21 && dst_offset == LARGE + 22 && size == LARGE + 23, "copy offset/length ABI");
    events(count, list, event);
    return CL_MEM_COPY_OVERLAP;
}

cl_int CL_API_CALL __wrap_clEnqueueFillBuffer(cl_command_queue q, cl_mem mem, const void *p, size_t width,
                                              size_t offset, size_t size, cl_uint count,
                                              const cl_event *list, cl_event *event)
{
    check(step++ == 2 && q == &queue && mem == &child, "fill symbol/queue/buffer");
    check(p == pattern && width == 4, "fill pattern pointer/size");
    const unsigned char *bytes = p;
    check(bytes[0] == 0xd1 && bytes[1] == 0x02 && bytes[2] == 0xe3 && bytes[3] == 0x44, "fill pattern bytes");
    check(offset == LARGE + 32 && size == LARGE + 48, "fill offset/length ABI");
    events(count, list, event);
    return CL_INVALID_VALUE;
}

cl_int CL_API_CALL __wrap_clEnqueueReadBufferRect(cl_command_queue q, cl_mem mem, cl_bool blocking,
                                                  const size_t *buffer_origin, const size_t *host_origin,
                                                  const size_t *region, size_t brp, size_t bsp, size_t hrp,
                                                  size_t hsp, void *ptr, cl_uint count,
                                                  const cl_event *list, cl_event *event)
{
    check(step++ == 3 && q == &queue && mem == &other, "read rect symbol/queue/buffer");
    check(blocking == CL_TRUE, "read rect blocking flag");
    triples(buffer_origin, host_origin, region);
    pitches(brp, bsp, hrp, hsp);
    check(ptr == host_out, "read rect host pointer");
    ((unsigned char *)ptr)[0] = 0x6b;
    events(count, list, event);
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clEnqueueWriteBufferRect(cl_command_queue q, cl_mem mem, cl_bool blocking,
                                                   const size_t *buffer_origin, const size_t *host_origin,
                                                   const size_t *region, size_t brp, size_t bsp, size_t hrp,
                                                   size_t hsp, const void *ptr, cl_uint count,
                                                   const cl_event *list, cl_event *event)
{
    check(step++ == 4 && q == &queue && mem == &parent, "write rect symbol/queue/buffer");
    check(blocking == CL_FALSE, "write rect blocking flag");
    triples(buffer_origin, host_origin, region);
    pitches(brp, bsp, hrp, hsp);
    check(ptr == host_in && ((const unsigned char *)ptr)[0] == 0x3e, "write rect host pointer");
    events(count, list, event);
    return CL_OUT_OF_RESOURCES;
}

cl_int CL_API_CALL __wrap_clEnqueueCopyBufferRect(cl_command_queue q, cl_mem src, cl_mem dst,
                                                  const size_t *src_origin, const size_t *dst_origin,
                                                  const size_t *region, size_t srp, size_t ssp, size_t drp,
                                                  size_t dsp, cl_uint count, const cl_event *list, cl_event *event)
{
    check(step++ == 5 && q == &queue, "copy rect symbol/queue");
    check(src == &child && dst == &other, "copy rect source/destination order");
    triples(src_origin, dst_origin, region);
    pitches(srp, ssp, drp, dsp);
    events(count, list, event);
    return CL_MEM_COPY_OVERLAP;
}
