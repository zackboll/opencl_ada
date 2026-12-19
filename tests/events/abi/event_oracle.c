/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <assert.h>
#include <stdint.h>

typedef cl_int (CL_API_CALL *reference_fn)(cl_event);
typedef cl_int (CL_API_CALL *wait_fn)(cl_uint, const cl_event *);
typedef cl_int (CL_API_CALL *info_fn)(cl_event, cl_event_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *profiling_fn)(cl_event, cl_profiling_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *enqueue_fn)(cl_command_queue, cl_uint, const cl_event *, cl_event *);
#define SIGNATURE(fn, sig) _Static_assert(_Generic(&fn, sig: 1, default: 0), #fn " prototype")
SIGNATURE(clRetainEvent, reference_fn);
SIGNATURE(clReleaseEvent, reference_fn);
SIGNATURE(clWaitForEvents, wait_fn);
SIGNATURE(clGetEventInfo, info_fn);
SIGNATURE(clGetEventProfilingInfo, profiling_fn);
SIGNATURE(clEnqueueMarkerWithWaitList, enqueue_fn);
SIGNATURE(clEnqueueBarrierWithWaitList, enqueue_fn);

static int ids[4];
static int queue_id;
cl_event abi_event(unsigned i) { assert(i < 4); return (cl_event)&ids[i]; }
cl_command_queue abi_queue(void) { return (cl_command_queue)&queue_id; }

size_t abi_layout(unsigned i) {
    const size_t values[] = {sizeof(cl_event), _Alignof(cl_event), sizeof(cl_uint),
        sizeof(cl_int), sizeof(cl_ulong), sizeof(size_t), _Alignof(size_t)};
    assert(i < sizeof(values) / sizeof(values[0]));
    return values[i];
}

cl_int abi_constant(unsigned i) {
    const cl_int values[] = {CL_EVENT_COMMAND_QUEUE, CL_EVENT_COMMAND_TYPE, CL_EVENT_REFERENCE_COUNT,
        CL_EVENT_COMMAND_EXECUTION_STATUS, CL_EVENT_CONTEXT, CL_COMMAND_MARKER, CL_COMMAND_BARRIER,
        CL_QUEUED, CL_SUBMITTED, CL_RUNNING, CL_COMPLETE, CL_INVALID_EVENT, CL_PROFILING_INFO_NOT_AVAILABLE,
        CL_PROFILING_COMMAND_QUEUED, CL_PROFILING_COMMAND_SUBMIT, CL_PROFILING_COMMAND_START,
        CL_PROFILING_COMMAND_END, CL_INVALID_EVENT_WAIT_LIST, CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST};
    assert(i < sizeof(values) / sizeof(values[0]));
    return values[i];
}

cl_int __wrap_clRetainEvent(cl_event event) { assert(event == abi_event(0)); return -301; }
cl_int __wrap_clReleaseEvent(cl_event event) { assert(event == abi_event(1)); return -302; }

static void check_list(const cl_event *list) {
    assert(list && (uintptr_t)list % _Alignof(cl_event) == 0);
    assert(list[0] == abi_event(1) && list[1] == abi_event(0));
}

cl_int __wrap_clWaitForEvents(cl_uint count, const cl_event *list) {
    /* Intentionally high count to detect narrowing; only inspect two slots. */
    assert(count == UINT32_C(0xfedc0002) && "full event count width");
    check_list(list);
    return -303;
}

cl_int __wrap_clGetEventInfo(cl_event event, cl_event_info selector, size_t size, void *data, size_t *written) {
    assert(event == abi_event(2) && data && written);
    assert(size == UINT64_C(0x1800000004) && "full size_t capacity");
    if (selector == CL_EVENT_COMMAND_EXECUTION_STATUS) {
        *(cl_int *)data = INT32_C(-1879048177);
        *written = UINT64_C(0x2000000004);
        return CL_SUCCESS;
    }
    assert(selector == CL_EVENT_REFERENCE_COUNT && "event ABI selector");
    *(cl_uint *)data = UINT32_C(0xecba9876);
    *written = sizeof(cl_uint);
    return CL_SUCCESS;
}

cl_int __wrap_clGetEventProfilingInfo(cl_event event, cl_profiling_info selector, size_t size,
                                     void *data, size_t *written) {
    assert(event == abi_event(3) && selector == CL_PROFILING_COMMAND_START);
    assert(size == sizeof(cl_ulong) && data && written && "full profiling capacity");
    *(cl_ulong *)data = UINT64_C(0xf123456789abcdef);
    *written = sizeof(cl_ulong);
    return CL_SUCCESS;
}

cl_int __wrap_clEnqueueMarkerWithWaitList(cl_command_queue queue, cl_uint count,
                                         const cl_event *list, cl_event *event) {
    assert(queue == abi_queue() && !count && !list && event);
    assert((uintptr_t)event % _Alignof(cl_event) == 0);
    *event = abi_event(2);
    return CL_SUCCESS;
}

cl_int __wrap_clEnqueueBarrierWithWaitList(cl_command_queue queue, cl_uint count,
                                          const cl_event *list, cl_event *event) {
    assert(queue == abi_queue() && count == 2 && !event);
    check_list(list);
    return -304;
}