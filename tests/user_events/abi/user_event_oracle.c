/* SPDX-License-Identifier: Apache-2.0 */
/* Independent pinned-header judge of the two user event imports. */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef cl_event (CL_API_CALL *create_fn)(cl_context, cl_int *);
typedef cl_int (CL_API_CALL *status_fn)(cl_event, cl_int);
#define SIGNATURE(fn, sig) _Static_assert(_Generic(&fn, sig: 1, default: 0), #fn " prototype")
SIGNATURE(clCreateUserEvent, create_fn);
SIGNATURE(clSetUserEventStatus, status_fn);

#define CHECK(ok, what) do { if (!(ok)) { fprintf(stderr, "user event ABI: %s\n", what); exit(1); } } while (0)
static int ids[2];
static unsigned creations, signals;
cl_context abi_context(void) { return (cl_context)&ids[0]; }
cl_event abi_event(void) { return (cl_event)&ids[1]; }

size_t abi_layout(unsigned i) {
    const size_t values[] = {sizeof(cl_event), _Alignof(cl_event), sizeof(cl_context), sizeof(cl_int),
        _Alignof(cl_int), sizeof(cl_command_type), (cl_int)-1 < 0, (cl_command_type)-1 > 0};
    CHECK(i < sizeof values / sizeof values[0], "layout index");
    return values[i];
}

cl_long abi_constant(unsigned i) {
    const cl_long values[] = {CL_COMMAND_USER, CL_SUBMITTED, CL_COMPLETE, CL_INVALID_OPERATION, CL_INVALID_EVENT,
        CL_INVALID_VALUE, CL_INVALID_CONTEXT, CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST};
    CHECK(i < sizeof values / sizeof values[0], "constant index");
    return values[i];
}

void abi_done(void) { CHECK(creations == 2 && signals == 4, "every import was called"); }

cl_event __wrap_clCreateUserEvent(cl_context context, cl_int *code) {
    CHECK(context == abi_context(), "context identity");
    ++creations;
    if (creations == 1) {
        CHECK(code && (uintptr_t)code % _Alignof(cl_int) == 0, "status storage");
        *code = INT32_C(-1879048177);
        return NULL;
    }
    CHECK(!code, "nullable status storage");
    return abi_event();
}

cl_int __wrap_clSetUserEventStatus(cl_event event, cl_int status) {
    static const cl_int expected[] = {CL_COMPLETE, INT32_MIN, INT32_C(-123456789), INT32_MAX};
    CHECK(event == abi_event(), "event identity");
    CHECK(signals < 4 && status == expected[signals], "full-width signed execution status");
    return INT32_C(-601) - (cl_int)signals++;
}
