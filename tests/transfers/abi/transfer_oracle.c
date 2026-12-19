/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header expectations for nonblocking buffer transfers. */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef cl_int (CL_API_CALL *read_fn)(cl_command_queue, cl_mem, cl_bool, size_t, size_t, void *, cl_uint,
                                      const cl_event *, cl_event *);
typedef cl_int (CL_API_CALL *write_fn)(cl_command_queue, cl_mem, cl_bool, size_t, size_t, const void *, cl_uint,
                                       const cl_event *, cl_event *);
typedef cl_int (CL_API_CALL *queue_ref_fn)(cl_command_queue);
#define SIGNATURE(fn, sig) _Static_assert(_Generic(&fn, sig: 1, default: 0), #fn " prototype")
SIGNATURE(clEnqueueReadBuffer, read_fn);
SIGNATURE(clEnqueueWriteBuffer, write_fn);
SIGNATURE(clRetainCommandQueue, queue_ref_fn);
SIGNATURE(clReleaseCommandQueue, queue_ref_fn);

extern __typeof__(clEnqueueReadBuffer) __wrap_clEnqueueReadBuffer;
extern __typeof__(clEnqueueWriteBuffer) __wrap_clEnqueueWriteBuffer;
extern __typeof__(clRetainCommandQueue) __wrap_clRetainCommandQueue;
extern __typeof__(clReleaseCommandQueue) __wrap_clReleaseCommandQueue;

#define HIGH ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 1))
static struct _cl_command_queue { int tag; } queue;
static struct _cl_mem { int tag; } memory;
static struct _cl_event { int tag; } events[4];
static unsigned step;
static const void *host;
static const cl_event *list;
static cl_event *output;

static void check(int ok, const char *what)
{
    if (!ok) { fprintf(stderr, "transfer ABI: %s\n", what); exit(1); }
}

cl_command_queue abi_queue(void) { return &queue; }
cl_mem abi_memory(void) { return &memory; }
cl_event abi_event(unsigned i) { check(i < 4, "event index"); return &events[i]; }
size_t abi_high(void) { return HIGH; }
void abi_expect(const void *h, const cl_event *l, cl_event *o) { host = h; list = l; output = o; }
unsigned abi_steps(void) { return step; }

void abi_constants(cl_command_type read, cl_command_type write, cl_bool no, cl_bool yes)
{
    check(read == CL_COMMAND_READ_BUFFER && write == CL_COMMAND_WRITE_BUFFER, "read/write command-type constants");
    check(read == 0x11F3 && write == 0x11F4, "pinned command-type values");
    check(no == CL_FALSE && no == 0 && yes == CL_TRUE, "native CL_FALSE blocking flag");
    check(sizeof(cl_command_type) == sizeof(cl_uint), "command-type width");
}

cl_int CL_API_CALL __wrap_clRetainCommandQueue(cl_command_queue q)
{
    check(step++ == 0 && q == &queue, "queue retain symbol/identity");
    return -401;
}
cl_int CL_API_CALL __wrap_clReleaseCommandQueue(cl_command_queue q)
{
    check(step++ == 1 && q == &queue, "queue release symbol/identity");
    return -402;
}

static void common(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset, size_t size, const void *h)
{
    check(q == &queue && m == &memory, "transfer queue/buffer identity");
    check(blocking == CL_FALSE, "nonblocking flag forwarding");
    check(h == host && h != NULL, "stable host pointer forwarding");
    check(offset == HIGH + 3 && size == HIGH + 5, "full-width size_t offset/length");
}

cl_int CL_API_CALL __wrap_clEnqueueWriteBuffer(cl_command_queue q, cl_mem m, cl_bool b, size_t offset, size_t size,
                                              const void *h, cl_uint n, const cl_event *l, cl_event *e)
{
    check(step++ == 2, "write symbol/order");
    common(q, m, b, offset, size, h);
    check(((const unsigned char *)h)[0] == 0x5A && ((const unsigned char *)h)[1] == 0xC3, "write byte direction");
    check(n == 3 && l == list && l[0] == &events[2] && l[1] == &events[0] && l[2] == &events[1],
          "multiple ordered dependencies and exact count");
    check(e == output && e && *e == NULL, "writable event output");
    *e = &events[3];
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clEnqueueReadBuffer(cl_command_queue q, cl_mem m, cl_bool b, size_t offset, size_t size,
                                             void *h, cl_uint n, const cl_event *l, cl_event *e)
{
    unsigned call = step++;
    check(call == 3 || call == 4, "read symbol/order");
    common(q, m, b, offset, size, h);
    check(n == 0 && l == NULL, "null wait-list pointer for empty dependencies");
    check(e == output && e, "writable event output");
    ((unsigned char *)h)[0] = 0x3E;
    ((unsigned char *)h)[1] = 0x81;
    return call == 3 ? CL_OUT_OF_RESOURCES : -403;
}
