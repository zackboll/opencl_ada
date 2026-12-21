/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header oracle for the OPENCL-016 mapping commands. The
 * Ada driver reports its own layouts and calls each generated import; every
 * forwarded value is checked against cl.h here, never against Ada. */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern __typeof__(clEnqueueMapBuffer) __wrap_clEnqueueMapBuffer;
extern __typeof__(clEnqueueUnmapMemObject) __wrap_clEnqueueUnmapMemObject;

/* The wrapped prototypes must be exactly the pinned declarations. */
_Static_assert(__builtin_types_compatible_p(__typeof__(&__wrap_clEnqueueMapBuffer),
               void *(CL_API_CALL *)(cl_command_queue, cl_mem, cl_bool, cl_map_flags, size_t, size_t,
                                     cl_uint, const cl_event *, cl_event *, cl_int *)),
               "clEnqueueMapBuffer signature");
_Static_assert(__builtin_types_compatible_p(__typeof__(&__wrap_clEnqueueUnmapMemObject),
               cl_int (CL_API_CALL *)(cl_command_queue, cl_mem, void *, cl_uint, const cl_event *, cl_event *)),
               "clEnqueueUnmapMemObject signature");

static struct _cl_command_queue { int token; } queue;
static struct _cl_mem { int token; } memory;
static struct _cl_event { int token; } first, second, produced;
static unsigned char storage[64];
static unsigned step;
static const cl_event *waits;
static cl_event *output;
static cl_int *status;
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "map ABI: %s\n", message); exit(1); }
}

void map_layout(unsigned flag_bits, unsigned flag_align, unsigned address_bits, unsigned address_align)
{
    check(flag_bits == sizeof(cl_map_flags) * CHAR_BIT && flag_align == _Alignof(cl_map_flags),
          "map flag layout");
    check(address_bits == sizeof(void *) * CHAR_BIT && address_align == _Alignof(void *),
          "mapped pointer layout");
}

void map_constants(cl_map_flags read, cl_map_flags write, cl_map_flags invalidate, cl_mem_info count,
                   cl_int failure, cl_command_type map, cl_command_type unmap)
{
    check(read == CL_MAP_READ && write == CL_MAP_WRITE && invalidate == CL_MAP_WRITE_INVALIDATE_REGION,
          "map flag values");
    check(count == CL_MEM_MAP_COUNT, "map count selector");
    check(failure == CL_MAP_FAILURE, "map failure status");
    check(map == CL_COMMAND_MAP_BUFFER && unmap == CL_COMMAND_UNMAP_MEM_OBJECT, "map command types");
}

cl_command_queue map_queue(void) { return &queue; }
cl_mem map_memory(void) { return &memory; }
cl_event map_event(unsigned which) { return which == 0 ? &first : which == 1 ? &second : &produced; }
void *map_storage(void) { return storage + 24; }
void map_addresses(const cl_event *list, cl_event *event, cl_int *errcode)
{ waits = list; output = event; status = errcode; }
void map_done(void) { check(step == 4, "incomplete call script"); }

static void events(cl_uint count, const cl_event *list, cl_event *event)
{
    check(count == 2 && list == waits && event == output, "event pointer forwarding");
    check(list[0] == &first && list[1] == &second && *event == NULL, "event input representation");
    *event = &produced;
}

void *CL_API_CALL __wrap_clEnqueueMapBuffer(cl_command_queue q, cl_mem mem, cl_bool blocking, cl_map_flags flags,
                                            size_t offset, size_t size, cl_uint count, const cl_event *list,
                                            cl_event *event, cl_int *errcode)
{
    switch (step++) {
    case 0:
        check(q == &queue && mem == &memory, "map symbol/queue/buffer");
        check(blocking == CL_TRUE, "map blocking flag");
        check(flags == ((UINT64_C(1) << 62) | CL_MAP_READ | CL_MAP_WRITE), "map flag forwarding");
        check(offset == LARGE + 41 && size == LARGE + 42, "map offset/size ABI");
        events(count, list, event);
        check(errcode == status, "map status pointer");
        *errcode = CL_SUCCESS;
        return storage + 24;
    case 1:
        check(q == &queue && mem == &memory && blocking == CL_FALSE, "map symbol/queue/buffer");
        check(flags == CL_MAP_WRITE_INVALIDATE_REGION, "map flag forwarding");
        check(offset == LARGE + 43 && size == LARGE + 44, "map offset/size ABI");
        check(!count && !list && !event, "nullable map dependencies");
        check(errcode == status, "map status pointer");
        *errcode = CL_MAP_FAILURE;
        return NULL;
    case 2:
        check(!errcode && !count && !list && !event, "nullable map status");
        return storage + 25;
    default:
        check(0, "unexpected map call");
        return NULL;
    }
}

cl_int CL_API_CALL __wrap_clEnqueueUnmapMemObject(cl_command_queue q, cl_mem mem, void *mapped, cl_uint count,
                                                  const cl_event *list, cl_event *event)
{
    check(step++ == 3 && q == &queue && mem == &memory, "unmap symbol/queue/buffer");
    check(mapped == storage + 24, "unmap pointer identity");
    events(count, list, event);
    return CL_INVALID_VALUE;
}
