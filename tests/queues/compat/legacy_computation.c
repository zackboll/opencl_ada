/* SPDX-License-Identifier: Apache-2.0 */
/* A strict, single-workflow model for the Ada vector-add consumer. */
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { N = 256 };
static struct _cl_platform_id { int identity; } platform;
static struct _cl_device_id { int identity; } device;
static struct _cl_context { unsigned refs, attachments; } context;
static struct _cl_command_queue { unsigned refs; } queue;
static struct _cl_program { unsigned refs, kernels; int built; } program;
static struct _cl_mem { unsigned refs; unsigned char bytes[N]; } buffers[3];
static struct _cl_kernel { unsigned refs; cl_mem args[3]; cl_int bias; } kernel;
static unsigned next_buffer, next_arg, next_write, pending, completed;
static const char source[] =
    "__kernel void add(__global const uchar *a, __global const uchar *b,"
    " __global uchar *out, int bias) { size_t i = get_global_id(0);"
    " out[i] = (uchar)(a[i] + 3 * b[i] + bias); }";

/* The full ordered native call ledger, including query selectors and
 * ownership transitions. No relaxed matching or implicit success stubs. */
static const char *const script[] = {
    "platform count", "platform fill", "device count", "device fill", "name size", "name fill",
    "context", "legacy queue", "source", "program device count", "program device size", "program device fill",
    "build", "kernel", "buffer", "buffer", "buffer",
    "mem size", "queue context", "mem context", "write",
    "mem size", "queue context", "mem context", "write",
    "mem size", "queue context", "mem context", "write",
    "kernel args", "kernel context", "mem context", "retain mem", "set arg",
    "kernel args", "kernel context", "mem context", "retain mem", "set arg",
    "kernel args", "kernel context", "mem context", "retain mem", "set arg", "kernel args", "set arg",
    "kernel args", "queue context", "kernel context", "queue device", "kernel program", "build status", "binary type",
    "work dimensions", "address bits", "compile group", "kernel local", "device local",
    "ndrange", "finish", "mem size", "queue context", "mem context", "read",
    "release kernel", "release retained output", "release retained B", "release retained A",
    "release output", "release B", "release A", "release program", "release queue", "release context"
};
static size_t step;

static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "legacy computation: %s (step %zu)\n", reason, step); abort(); }
}

static void call(const char *operation)
{
    if (step >= sizeof(script) / sizeof(script[0]) || strcmp(script[step], operation)) {
        fprintf(stderr, "legacy computation: step %zu: got %s, expected %s\n", step, operation,
                step < sizeof(script) / sizeof(script[0]) ? script[step] : "end of ledger");
        abort();
    }
    ++step;
}

static void __attribute__((destructor)) verify_ledger(void)
{
    check(step == sizeof(script) / sizeof(script[0]), "incomplete native call ledger");
    check(!context.refs && !context.attachments && !queue.refs && !program.refs && !program.kernels &&
          !kernel.refs && !buffers[0].refs && !buffers[1].refs && !buffers[2].refs, "leaked reference or attachment");
    check(next_buffer == 3 && next_arg == 4 && next_write == 3 && !pending && completed == 1,
          "incomplete computation");
    printf("PASS: legacy computation native ledger: %zu calls, zero outstanding references\n", step);
}

static void info(size_t capacity, void *out, size_t *written, const void *value, size_t width, size_t align)
{
    check(capacity == width && out && (uintptr_t)out % align == 0 && written, "metadata storage ABI");
    memcpy(out, value, width);
    *written = width;
}

#define REPORT(op, type, value) do { \
    const type answer = (value); \
    call(op); info(size, out, written, &answer, sizeof(answer), _Alignof(type)); \
    return CL_SUCCESS; \
} while (0)

cl_int CL_API_CALL clGetPlatformIDs(cl_uint n, cl_platform_id *out, cl_uint *count)
{
    call(out ? "platform fill" : "platform count");
    check(count && n == (out ? 1u : 0u), "platform arguments");
    *count = 1;
    if (out) *out = &platform;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *out, cl_uint *count)
{
    call(out ? "device fill" : "device count");
    check(p == &platform && kind == CL_DEVICE_TYPE_CPU && count && n == (out ? 1u : 0u), "device arguments");
    *count = 1;
    if (out) *out = &device;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetDeviceInfo(cl_device_id d, cl_device_info key, size_t size, void *out, size_t *written)
{
    check(d == &device, "device info identity");
    switch (key) {
    case CL_DEVICE_NAME: {
        static const char name[] = "Legacy fixture CPU";
        call(out ? "name fill" : "name size");
        if (out) info(size, out, written, name, sizeof(name), 1);
        else { check(!size && written, "name size arguments"); *written = sizeof(name); }
        return CL_SUCCESS;
    }
    case CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS: REPORT("work dimensions", cl_uint, 3);
    case CL_DEVICE_ADDRESS_BITS: REPORT("address bits", cl_uint, 64);
    case CL_DEVICE_LOCAL_MEM_SIZE: REPORT("device local", cl_ulong, 32768);
    default: check(0, "unexpected device selector"); return CL_INVALID_VALUE;
    }
}

cl_context CL_API_CALL clCreateContext(const cl_context_properties *p, cl_uint n, const cl_device_id *d,
                                      void (CL_CALLBACK *cb)(const char *, const void *, size_t, void *),
                                      void *user, cl_int *status)
{
    call("context");
    check(p && p[0] == CL_CONTEXT_PLATFORM && p[1] == (intptr_t)&platform && !p[2] &&
          n == 1 && d && *d == &device && !cb && !user && status, "context arguments");
    context.refs = 1;
    *status = CL_SUCCESS;
    return &context;
}

cl_command_queue CL_API_CALL clCreateCommandQueue(cl_context c, cl_device_id d,
                                                  cl_command_queue_properties flags, cl_int *status)
{
    call("legacy queue");
    check(c == &context && c->refs == 1 && d == &device && !flags && status, "legacy queue arguments");
    queue.refs = 1;
    ++context.attachments;
    *status = CL_SUCCESS;
    return &queue;
}

cl_program CL_API_CALL clCreateProgramWithBinary(cl_context c, cl_uint n, const cl_device_id *d, const size_t *lengths,
                                               const unsigned char **binaries, cl_int *loaded, cl_int *status)
{
    (void)c; (void)n; (void)d; (void)lengths; (void)binaries; (void)loaded;
    if (status) *status = CL_INVALID_OPERATION;
    return NULL;
}

cl_program CL_API_CALL clCreateProgramWithSource(cl_context c, cl_uint n, const char **s,
                                                 const size_t *length, cl_int *status)
{
    call("source");
    check(c == &context && c->refs == 1 && n == 1 && s && *s && length && *length == sizeof(source) - 1 &&
          !memcmp(*s, source, *length) && status, "program source arguments");
    program.refs = 1;
    ++context.attachments;
    *status = CL_SUCCESS;
    return &program;
}

cl_int CL_API_CALL clCompileProgram(cl_program p, cl_uint n, const cl_device_id *d, const char *options,
                                   cl_uint count, const cl_program *headers, const char **names,
                                   void (CL_CALLBACK *cb)(cl_program, void *), void *user)
{
    (void)p; (void)n; (void)d; (void)options; (void)count; (void)headers; (void)names; (void)cb; (void)user;
    check(0, "unexpected separate compilation");
    return CL_INVALID_OPERATION;
}

cl_program CL_API_CALL clLinkProgram(cl_context c, cl_uint n, const cl_device_id *d, const char *options,
                                    cl_uint count, const cl_program *inputs,
                                    void (CL_CALLBACK *cb)(cl_program, void *), void *user, cl_int *status)
{
    (void)c; (void)n; (void)d; (void)options; (void)count; (void)inputs; (void)cb; (void)user;
    check(0, "unexpected separate link");
    if (status) *status = CL_INVALID_OPERATION;
    return NULL;
}

cl_int CL_API_CALL clBuildProgram(cl_program p, cl_uint n, const cl_device_id *d, const char *options,
                                 void (CL_CALLBACK *cb)(cl_program, void *), void *user)
{
    call("build");
    check(p == &program && p->refs == 1 && n == 1 && d && *d == &device && !options && !cb && !user,
          "program build arguments");
    p->built = 1;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetProgramInfo(cl_program p, cl_program_info key, size_t size, void *out, size_t *written)
{
    check(p == &program && p->refs == 1 && !p->built, "program info identity/state");
    if (key == CL_PROGRAM_NUM_DEVICES) REPORT("program device count", cl_uint, 1);
    check(key == CL_PROGRAM_DEVICES, "unexpected program selector");
    if (out) REPORT("program device fill", cl_device_id, &device);
    call("program device size");
    check(!size && written, "program devices size arguments");
    *written = sizeof(cl_device_id);
    return CL_SUCCESS;
}

cl_kernel CL_API_CALL clCreateKernel(cl_program p, const char *name, cl_int *status)
{
    call("kernel");
    check(p == &program && p->refs == 1 && p->built && name && !strcmp(name, "add") && status, "kernel arguments");
    kernel.refs = 1;
    ++p->kernels;
    *status = CL_SUCCESS;
    return &kernel;
}

cl_mem CL_API_CALL clCreateBuffer(cl_context c, cl_mem_flags flags, size_t size, void *host, cl_int *status)
{
    call("buffer");
    check(c == &context && c->refs == 1 && size == N && !host && status && next_buffer < 3 &&
          flags == (next_buffer == 2 ? CL_MEM_WRITE_ONLY : CL_MEM_READ_ONLY), "buffer arguments");
    cl_mem m = &buffers[next_buffer++];
    m->refs = 1;
    ++context.attachments;
    *status = CL_SUCCESS;
    return m;
}

static void live_queue(cl_command_queue q)
{
    check(q == &queue && q->refs == 1 && context.refs == 1, "queue/context not live");
}

static void live_mem(cl_mem m)
{
    check((m == &buffers[0] || m == &buffers[1] || m == &buffers[2]) && m->refs, "buffer not live");
}

cl_int CL_API_CALL clGetMemObjectInfo(cl_mem m, cl_mem_info key, size_t size, void *out, size_t *written)
{
    live_mem(m);
    check(m == &buffers[next_write < 3 ? next_write : (!completed && next_arg < 3 ? next_arg : 2)],
          "metadata buffer identity/order");
    switch (key) {
    case CL_MEM_CONTEXT: REPORT("mem context", cl_context, &context);
    case CL_MEM_SIZE: REPORT("mem size", size_t, N);
    default: check(0, "unexpected memory selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info key,
                                        size_t size, void *out, size_t *written)
{
    live_queue(q);
    switch (key) {
    case CL_QUEUE_CONTEXT: REPORT("queue context", cl_context, &context);
    case CL_QUEUE_DEVICE: REPORT("queue device", cl_device_id, &device);
    default: check(0, "unexpected queue selector"); return CL_INVALID_VALUE;
    }
}

static void transfer(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset, size_t size,
                     const void *bytes, cl_uint n, const cl_event *deps, cl_event *event)
{
    live_queue(q);
    live_mem(m);
    check(blocking == CL_TRUE && !offset && size == N && bytes && !n && !deps && !event, "blocking transfer ABI");
}

cl_int CL_API_CALL clEnqueueWriteBuffer(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset, size_t size,
                                        const void *bytes, cl_uint n, const cl_event *deps, cl_event *event)
{
    call("write");
    transfer(q, m, blocking, offset, size, bytes, n, deps, event);
    check(next_write < 3 && m == &buffers[next_write] && m->refs == 1, "write destination/order");
    memcpy(m->bytes, bytes, N);
    for (unsigned i = 0; i < N; ++i) {
        unsigned expected = next_write == 0 ? (11 * i + 7) % 251 :
                            next_write == 1 ? (i * i + 17 * i + 3) % 241 : 0xA5;
        check(m->bytes[i] == expected, "write payload");
    }
    ++next_write;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clEnqueueReadBuffer(cl_command_queue q, cl_mem m, cl_bool blocking, size_t offset, size_t size,
                                       void *bytes, cl_uint n, const cl_event *deps, cl_event *event)
{
    call("read");
    transfer(q, m, blocking, offset, size, bytes, n, deps, event);
    check(m == &buffers[2] && m->refs == 2 && !pending && completed == 1, "read before completion or wrong output");
    memcpy(bytes, m->bytes, N);
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetKernelArgInfo(cl_kernel k, cl_uint index, cl_kernel_arg_info key,
                                     size_t size, void *out, size_t *written)
{
    (void)k; (void)index; (void)key; (void)size; (void)out; (void)written;
    return CL_KERNEL_ARG_INFO_NOT_AVAILABLE;
}

cl_int CL_API_CALL clGetKernelInfo(cl_kernel k, cl_kernel_info key, size_t size, void *out, size_t *written)
{
    check(k == &kernel && k->refs == 1, "kernel info identity");
    switch (key) {
    case CL_KERNEL_NUM_ARGS: REPORT("kernel args", cl_uint, 4);
    case CL_KERNEL_CONTEXT: REPORT("kernel context", cl_context, &context);
    case CL_KERNEL_PROGRAM: REPORT("kernel program", cl_program, &program);
    default: check(0, "unexpected kernel selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL clRetainMemObject(cl_mem m)
{
    call("retain mem");
    check(next_arg < 3 && m == &buffers[next_arg] && m->refs == 1, "retain buffer identity/order");
    ++m->refs;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clSetKernelArg(cl_kernel k, cl_uint i, size_t size, const void *value)
{
    call("set arg");
    check(k == &kernel && k->refs == 1 && i == next_arg && i < 4 && value, "argument identity/order");
    if (i < 3) {
        check(size == sizeof(cl_mem) && (uintptr_t)value % _Alignof(cl_mem) == 0, "buffer argument storage");
        memcpy(&k->args[i], value, size);
        check(k->args[i] == &buffers[i] && buffers[i].refs == 2, "buffer argument value/ownership");
    } else {
        check(size == sizeof(cl_int) && (uintptr_t)value % _Alignof(cl_int) == 0, "scalar argument storage");
        memcpy(&k->bias, value, size);
        check(k->bias == 19, "scalar argument value");
    }
    ++next_arg;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info key,
                                         size_t size, void *out, size_t *written)
{
    check(p == &program && p->refs == 1 && p->built && p->kernels == 1 && d == &device, "build info identities");
    switch (key) {
    case CL_PROGRAM_BUILD_STATUS: REPORT("build status", cl_build_status, CL_BUILD_SUCCESS);
    case CL_PROGRAM_BINARY_TYPE: REPORT("binary type", cl_program_binary_type, CL_PROGRAM_BINARY_TYPE_EXECUTABLE);
    default: check(0, "unexpected build info selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id d, cl_kernel_work_group_info key,
                                           size_t size, void *out, size_t *written)
{
    check(k == &kernel && k->refs == 1 && d == &device, "group info identities");
    switch (key) {
    case CL_KERNEL_COMPILE_WORK_GROUP_SIZE: {
        const size_t group[] = {0, 0, 0};
        call("compile group");
        info(size, out, written, group, sizeof(group), _Alignof(size_t));
        return CL_SUCCESS;
    }
    case CL_KERNEL_LOCAL_MEM_SIZE: REPORT("kernel local", cl_ulong, 0);
    default: check(0, "unexpected group selector"); return CL_INVALID_VALUE;
    }
}

cl_int CL_API_CALL clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim, const size_t *offset,
                                          const size_t *global, const size_t *local, cl_uint n,
                                          const cl_event *deps, cl_event *event)
{
    call("ndrange");
    live_queue(q);
    check(k == &kernel && k->refs == 1 && dim == 1 && !offset && global &&
          (uintptr_t)global % _Alignof(size_t) == 0 && *global == N && !local && !n && !deps && !event &&
          next_arg == 4 && !pending && !completed, "NDRange arguments or order");
    pending = 1;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clFinish(cl_command_queue q)
{
    call("finish");
    live_queue(q);
    check(pending && !completed, "unexpected Finish");
    for (unsigned i = 0; i < N; ++i)
        kernel.args[2]->bytes[i] = (unsigned char)(kernel.args[0]->bytes[i] +
                                                   3 * kernel.args[1]->bytes[i] + kernel.bias);
    pending = 0;
    ++completed;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clReleaseKernel(cl_kernel k)
{
    call("release kernel");
    check(k == &kernel && k->refs == 1 && !pending && program.kernels == 1, "kernel release ownership");
    --k->refs;
    --program.kernels;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clReleaseMemObject(cl_mem m)
{
    static const char *const release[] = {"release retained output", "release retained B", "release retained A",
                                          "release output", "release B", "release A"};
    static const unsigned index[] = {2, 1, 0, 2, 1, 0};
    static unsigned drops;
    check(drops < 6, "extra buffer release");
    call(release[drops]);
    check(m == &buffers[index[drops]] && m->refs == (drops < 3 ? 2u : 1u) && !kernel.refs,
          "buffer release identity/reference count");
    ++drops;
    if (!--m->refs) --context.attachments;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clReleaseProgram(cl_program p)
{
    call("release program");
    check(p == &program && p->refs == 1 && !p->kernels, "program release ownership");
    --p->refs;
    --context.attachments;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clReleaseCommandQueue(cl_command_queue q)
{
    call("release queue");
    live_queue(q);
    --q->refs;
    --context.attachments;
    return CL_SUCCESS;
}

cl_int CL_API_CALL clReleaseContext(cl_context c)
{
    call("release context");
    check(c == &context && c->refs == 1 && !c->attachments, "context release ownership");
    --c->refs;
    return CL_SUCCESS;
}

/* Remaining 1.2-baseline entry points are intentionally link-only. Pinned
 * declarations independently check every definition's calling signature. */
#define REJECT(type, name, parameters, failure) \
    type CL_API_CALL name parameters { check(0, "unexpected " #name); return failure; }
REJECT(cl_context, clCreateContextFromType, (const cl_context_properties *, cl_device_type,
       void (CL_CALLBACK *)(const char *, const void *, size_t, void *), void *, cl_int *), NULL)
REJECT(cl_int, clEnqueueBarrierWithWaitList, (cl_command_queue, cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueCopyBuffer, (cl_command_queue, cl_mem, cl_mem, size_t, size_t, size_t, cl_uint,
       const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueFillBuffer, (cl_command_queue, cl_mem, const void *, size_t, size_t, size_t, cl_uint,
       const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(void *, clEnqueueMapImage, (cl_command_queue, cl_mem, cl_bool, cl_map_flags, const size_t *, const size_t *,
                                  size_t *, size_t *, cl_uint, const cl_event *, cl_event *, cl_int *), NULL)
REJECT(void *, clEnqueueMapBuffer, (cl_command_queue, cl_mem, cl_bool, cl_map_flags, size_t, size_t, cl_uint,
       const cl_event *, cl_event *, cl_int *), NULL)
REJECT(cl_int, clEnqueueMarkerWithWaitList, (cl_command_queue, cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clFlush, (cl_command_queue), CL_INVALID_OPERATION)
REJECT(cl_int, clGetContextInfo, (cl_context, cl_context_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clGetEventInfo, (cl_event, cl_event_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clGetEventProfilingInfo, (cl_event, cl_profiling_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clGetPlatformInfo, (cl_platform_id, cl_platform_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueUnmapMemObject, (cl_command_queue, cl_mem, void *, cl_uint, const cl_event *, cl_event *),
       CL_INVALID_OPERATION)
REJECT(cl_mem, clCreateImage, (cl_context, cl_mem_flags, const cl_image_format *, const cl_image_desc *, void *,
       cl_int *), NULL)
REJECT(cl_int, clGetSupportedImageFormats, (cl_context, cl_mem_flags, cl_mem_object_type, cl_uint, cl_image_format *,
       cl_uint *), CL_INVALID_OPERATION)
REJECT(cl_int, clGetImageInfo, (cl_mem, cl_image_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueReadImage, (cl_command_queue, cl_mem, cl_bool, const size_t *, const size_t *, size_t, size_t,
       void *, cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueWriteImage, (cl_command_queue, cl_mem, cl_bool, const size_t *, const size_t *, size_t, size_t,
       const void *, cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueCopyImage, (cl_command_queue, cl_mem, cl_mem, const size_t *, const size_t *, const size_t *,
       cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueCopyImageToBuffer, (cl_command_queue, cl_mem, cl_mem, const size_t *, const size_t *, size_t,
       cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueCopyBufferToImage, (cl_command_queue, cl_mem, cl_mem, size_t, const size_t *, const size_t *,
       cl_uint, const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clEnqueueFillImage, (cl_command_queue, cl_mem, const void *, const size_t *, const size_t *, cl_uint,
       const cl_event *, cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clReleaseEvent, (cl_event), CL_INVALID_OPERATION)
REJECT(cl_sampler, clCreateSampler, (cl_context, cl_bool, cl_addressing_mode, cl_filter_mode, cl_int *), NULL)
REJECT(cl_int, clRetainSampler, (cl_sampler), CL_INVALID_OPERATION)
REJECT(cl_int, clReleaseSampler, (cl_sampler), CL_INVALID_OPERATION)
REJECT(cl_int, clGetSamplerInfo, (cl_sampler, cl_sampler_info, size_t, void *, size_t *), CL_INVALID_OPERATION)
REJECT(cl_int, clRetainCommandQueue, (cl_command_queue), CL_INVALID_OPERATION)
REJECT(cl_event, clCreateUserEvent, (cl_context, cl_int *), NULL)
REJECT(cl_int, clSetUserEventStatus, (cl_event, cl_int), CL_INVALID_OPERATION)
REJECT(cl_int, clWaitForEvents, (cl_uint, const cl_event *), CL_INVALID_OPERATION)
REJECT(cl_int, clCreateSubDevices, (cl_device_id, const cl_device_partition_property *, cl_uint,
       cl_device_id *, cl_uint *), CL_INVALID_OPERATION)
REJECT(cl_int, clRetainDevice, (cl_device_id), CL_INVALID_OPERATION)
REJECT(cl_int, clReleaseDevice, (cl_device_id), CL_INVALID_OPERATION)