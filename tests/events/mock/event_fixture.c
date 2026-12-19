/* SPDX-License-Identifier: Apache-2.0 */
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 300
#define CL_USE_DEPRECATED_OPENCL_1_2_APIS
#include <CL/cl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(ok, what) do { if (!(ok)) { fprintf(stderr, "fixture: %s\n", what); abort(); } } while (0)
static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { int tag; } device;
static struct _cl_context { unsigned app, attached; } contexts[24];
static struct _cl_command_queue { unsigned app, attached; cl_context context; cl_command_queue_properties flags; } queues[32];
static struct _cl_event {
    unsigned app, dependency_refs, command;
    cl_context context;
    cl_command_queue queue;
    cl_command_type kind;
    cl_int state;
    cl_event dependencies[4];
    cl_uint count;
} events[96];
static unsigned nc, nq, ne, calls[10];
enum { MARKER, BARRIER, WAIT, RELEASE, RETAIN, INFO, PROFILING, CONTEXT_DROP, QUEUE_DROP, QUEUE_INFO };
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ready = PTHREAD_COND_INITIALIZER;
static unsigned overlap;
static const cl_event *other_list;
static const cl_event *other_out;
static _Thread_local struct {
    unsigned armed, kind, mode, race;
    cl_command_queue queue;
    cl_uint count;
    cl_event first, second;
} expected;
static _Thread_local unsigned info_mode, profile_mode, release_fails;
static _Thread_local cl_int wait_error;

static void lock(void) { CHECK(!pthread_mutex_lock(&mutex), "lock"); }
static void unlock(void) { CHECK(!pthread_mutex_unlock(&mutex), "unlock"); }

static void maybe_drop_queue(cl_command_queue q) {
    if (q && !q->app && !q->attached && q->context) {
        CHECK(q->context->attached, "queue context attachment");
        --q->context->attached;
        q->context = NULL;
    }
}

static void maybe_drop_event(cl_event e) {
    if (!e->app && !e->dependency_refs && !e->command && e->context) {
        CHECK(e->context->attached, "event context attachment");
        --e->context->attached;
        e->context = NULL;
        if (e->queue) {
            CHECK(e->queue->attached, "event queue attachment");
            --e->queue->attached;
            maybe_drop_queue(e->queue);
        }
    }
}

static void complete(cl_event e) {
    if (e->state > CL_COMPLETE) {
        cl_int state = CL_COMPLETE;
        for (cl_uint i = 0; i < e->count; ++i) {
            cl_event d = e->dependencies[i];
            CHECK(d->context && d->dependency_refs, "missing native dependency retention");
            complete(d);
            if (d->state < 0) state = -2199;
        }
        e->state = state;
    }
    if (e->command) {
        e->command = 0;
        for (cl_uint i = 0; i < e->count; ++i) {
            cl_event d = e->dependencies[i];
            --d->dependency_refs;
            maybe_drop_event(d);
        }
        e->count = 0;
        maybe_drop_event(e);
    }
}

static cl_event make_event(cl_context c, cl_command_queue q, cl_command_type kind) {
    CHECK(ne < sizeof(events) / sizeof(events[0]), "event capacity");
    cl_event e = &events[ne++];
    *e = (struct _cl_event){.app = 1, .command = q != NULL, .context = c, .queue = q,
                           .kind = kind, .state = q ? CL_QUEUED : CL_SUBMITTED};
    ++c->attached;
    if (q) ++q->attached;
    return e;
}

cl_event fixture_user(cl_context c) { return make_event(c, NULL, CL_COMMAND_USER); }
void fixture_state(cl_event e, cl_int state) { CHECK(e->context, "state of dead event"); e->state = state; }
void fixture_modes(unsigned info, unsigned profile, unsigned release, cl_int wait) {
    info_mode = info; profile_mode = profile; release_fails = release; wait_error = wait;
}
unsigned fixture_calls(unsigned i) { CHECK(i < 10, "counter index"); return calls[i]; }
unsigned fixture_refs(cl_event e, unsigned i) {
    return i == 0 ? e->app : i == 1 ? e->dependency_refs : e->command;
}
void fixture_expect(unsigned kind, unsigned mode, unsigned race, cl_command_queue queue, cl_uint count,
                    cl_event first, cl_event second) {
    CHECK(!expected.armed, "missing native dispatch");
    expected.armed = 1; expected.kind = kind; expected.mode = mode; expected.race = race;
    expected.queue = queue; expected.count = count; expected.first = first; expected.second = second;
}
void fixture_idle(void) { CHECK(!expected.armed, "missing native dispatch"); }
void fixture_drained(void) {
    for (unsigned i = 0; i < ne; ++i) {
        CHECK(events[i].app == 0, "leaked application event reference");
        complete(&events[i]);
    }
    for (unsigned i = 0; i < ne; ++i) CHECK(!events[i].context, "leaked native event attachment");
    for (unsigned i = 0; i < nq; ++i) CHECK(!queues[i].context, "leaked native queue attachment");
    for (unsigned i = 0; i < nc; ++i) CHECK(!contexts[i].app && !contexts[i].attached, "leaked context attachment");
    CHECK(overlap == 2, "missing native overlap");
    CHECK(calls[RETAIN] == 1, "unexpected retain while marshalling borrowed references");
    CHECK(calls[CONTEXT_DROP] == nc && calls[QUEUE_DROP] == nq, "incorrect parent release counts");
}

cl_int __wrap_clGetPlatformIDs(cl_uint n, cl_platform_id *values, cl_uint *count) {
    if (count) *count = 1;
    if (values && n) *values = &platform;
    return CL_SUCCESS;
}
cl_int __wrap_clGetDeviceIDs(cl_platform_id p, cl_device_type kind, cl_uint n, cl_device_id *values, cl_uint *count) {
    CHECK(p == &platform && kind, "discovery arguments");
    if (count) *count = 1;
    if (values && n) *values = &device;
    return CL_SUCCESS;
}
cl_context __wrap_clCreateContext(const cl_context_properties *props, cl_uint n, const cl_device_id *devs,
    void (CL_CALLBACK *callback)(const char *, const void *, size_t, void *), void *user, cl_int *status) {
    CHECK(props && n == 1 && devs && devs[0] == &device && !callback && !user && status, "context creation");
    CHECK(nc < sizeof(contexts) / sizeof(contexts[0]), "context capacity");
    contexts[nc].app = 1;
    *status = CL_SUCCESS;
    return &contexts[nc++];
}
cl_int __wrap_clReleaseContext(cl_context c) {
    CHECK(c && c->app == 1, "context release");
    ++calls[CONTEXT_DROP]; --c->app;
    return CL_SUCCESS;
}
cl_int __wrap_clRetainContext(cl_context c) { (void)c; CHECK(0, "implicit context retain"); return 0; }
cl_command_queue __wrap_clCreateCommandQueue(cl_context c, cl_device_id d, cl_command_queue_properties p, cl_int *s) {
    CHECK(c && c->app && d == &device && s && nq < sizeof(queues) / sizeof(queues[0]), "queue creation");
    queues[nq] = (struct _cl_command_queue){.app = 1, .context = c, .flags = p};
    ++c->attached;
    *s = CL_SUCCESS;
    return &queues[nq++];
}
cl_int __wrap_clReleaseCommandQueue(cl_command_queue q) {
    CHECK(q && q->app == 1, "queue release");
    ++calls[QUEUE_DROP]; --q->app;
    maybe_drop_queue(q);
    return CL_SUCCESS;
}
cl_int __wrap_clRetainCommandQueue(cl_command_queue q) { (void)q; CHECK(0, "implicit queue retain"); return 0; }
cl_int __wrap_clFlush(cl_command_queue q) { (void)q; CHECK(0, "unexpected Flush"); return 0; }
cl_int __wrap_clFinish(cl_command_queue q) { (void)q; CHECK(0, "unexpected Finish"); return 0; }

static cl_int write_value(size_t capacity, void *data, size_t *written, const void *value, size_t size, unsigned mode) {
    CHECK(data && written && capacity == size, "fixed metadata query layout");
    memcpy(data, value, size);
    *written = mode == 2 ? size - 1 : mode == 3 ? size + 1 : size;
    return CL_SUCCESS;
}
cl_int __wrap_clGetCommandQueueInfo(cl_command_queue q, cl_command_queue_info name, size_t cap, void *v, size_t *n) {
    CHECK(q && q->context && name == CL_QUEUE_CONTEXT, "queue context selector");
    lock(); ++calls[QUEUE_INFO]; unlock();
    if (info_mode == 5) return -3151;
    return write_value(cap, v, n, &q->context, sizeof(q->context), 0);
}
cl_int __wrap_clGetEventInfo(cl_event e, cl_event_info name, size_t cap, void *v, size_t *n) {
    CHECK(e && e->context && e->app, "event info identity");
    lock(); ++calls[INFO]; unlock();
    if (info_mode == 1) return -3150;
    switch (name) {
    case CL_EVENT_CONTEXT: {
        cl_context c = info_mode == 4 ? NULL : e->context;
        return write_value(cap, v, n, &c, sizeof(c), info_mode);
    }
    case CL_EVENT_COMMAND_QUEUE: return write_value(cap, v, n, &e->queue, sizeof(e->queue), info_mode);
    case CL_EVENT_COMMAND_TYPE: return write_value(cap, v, n, &e->kind, sizeof(e->kind), info_mode);
    case CL_EVENT_COMMAND_EXECUTION_STATUS: return write_value(cap, v, n, &e->state, sizeof(e->state), info_mode);
    case CL_EVENT_REFERENCE_COUNT: {
        cl_uint refs = info_mode == 6 ? UINT32_C(0xf1e2d3c4) : e->app;
        return write_value(cap, v, n, &refs, sizeof(refs), info_mode);
    }
    default: CHECK(0, "event info selector"); return CL_INVALID_VALUE;
    }
}
cl_int __wrap_clGetEventProfilingInfo(cl_event e, cl_profiling_info name, size_t cap, void *v, size_t *n) {
    const cl_ulong stamps[] = {0, UINT64_C(0x80123456789abcde), UINT64_C(0x9fedcba987654321), UINT64_MAX};
    CHECK(e && e->context && e->app, "profiling event identity");
    ++calls[PROFILING];
    if (profile_mode == 1) return -3152;
    if (profile_mode == 5 || !e->queue || !(e->queue->flags & CL_QUEUE_PROFILING_ENABLE) || e->state != CL_COMPLETE)
        return CL_PROFILING_INFO_NOT_AVAILABLE;
    CHECK(name >= CL_PROFILING_COMMAND_QUEUED && name <= CL_PROFILING_COMMAND_END, "profiling selector");
    return write_value(cap, v, n, &stamps[name - CL_PROFILING_COMMAND_QUEUED], sizeof(stamps[0]), profile_mode);
}
cl_int __wrap_clRetainEvent(cl_event e) {
    CHECK(e && e->context && e->app, "event retain identity");
    ++calls[RETAIN]; ++e->app;
    return CL_SUCCESS;
}
cl_int __wrap_clReleaseEvent(cl_event e) {
    CHECK(e && e->context && e->app, "native release identity or double release");
    ++calls[RELEASE];
    if (release_fails) return -3153;
    --e->app; maybe_drop_event(e);
    return CL_SUCCESS;
}

static void check_list(cl_uint count, const cl_event *list) {
    CHECK(count == expected.count && ((count == 0) == (list == NULL)), "dependency count/pointer");
    CHECK((count < 1 || list[0] == expected.first) && (count < 2 || list[1] == expected.second), "dependency identities/order");
}
static cl_int enqueue(unsigned kind, cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out) {
    CHECK(expected.armed, "unexpected enqueue after local rejection or duplicate enqueue");
    CHECK(expected.kind == kind && expected.queue == q, "marker/barrier dispatch and queue");
    CHECK(out != NULL, "missing event output pointer");
    CHECK(n <= sizeof(events[0].dependencies) / sizeof(cl_event), "fixture dependency capacity");
    CHECK(q && q->app && q->context, "enqueue queue identity");
    lock();
    if (expected.race) {
        if (++overlap == 1) {
            other_list = list; other_out = out;
            while (overlap == 1) CHECK(!pthread_cond_wait(&ready, &mutex), "native overlap wait");
        } else {
            CHECK(overlap == 2 && list != other_list && out != other_out, "overlapping dependency or output storage");
            CHECK(!pthread_cond_broadcast(&ready), "native overlap signal");
        }
    }
    check_list(n, list);
    ++calls[kind]; expected.armed = 0;
    cl_int code = CL_SUCCESS;
    switch (expected.mode) {
    case 1: code = -3154; break;
    case 2: *out = NULL; break;
    case 3: *out = expected.first; code = -3155; break;
    default: {
        cl_event e = make_event(q->context, q, kind == MARKER ? CL_COMMAND_MARKER : CL_COMMAND_BARRIER);
        e->count = n;
        for (cl_uint i = 0; i < n; ++i) {
            CHECK(list[i]->app && list[i]->context == q->context, "native received incompatible dependency");
            e->dependencies[i] = list[i];
            ++list[i]->dependency_refs;
        }
        *out = e;
    }
    }
    unlock();
    return code;
}
cl_int __wrap_clEnqueueMarkerWithWaitList(cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out) {
    return enqueue(MARKER, q, n, list, out);
}
cl_int __wrap_clEnqueueBarrierWithWaitList(cl_command_queue q, cl_uint n, const cl_event *list, cl_event *out) {
    return enqueue(BARRIER, q, n, list, out);
}
cl_int __wrap_clWaitForEvents(cl_uint n, const cl_event *list) {
    CHECK(expected.armed && expected.kind == WAIT, "unexpected wait");
    ++calls[WAIT]; expected.armed = 0;
    check_list(n, list);
    if (wait_error) return wait_error;
    cl_int code = CL_SUCCESS;
    for (cl_uint i = 0; i < n; ++i) {
        if (n == 65) CHECK(list[i] == expected.first, "every slot in a raised-limit dependency list");
        CHECK(list[i]->app && list[i]->context == list[0]->context, "wait identity and context");
        complete(list[i]);
        if (list[i]->state < 0) code = CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;
    }
    return code;
}