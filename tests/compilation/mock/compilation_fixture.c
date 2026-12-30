/* SPDX-License-Identifier: Apache-2.0 */
#define _POSIX_C_SOURCE 200809L
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>

/* Both paired callers can reject at once: exit() must not race with itself. */
static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "REJECT: %s\n", reason); _exit(42); }
}
static struct _cl_platform_id { int tag; } platform;
static struct _cl_device_id { int tag; } devices[14];
static struct _cl_context { unsigned live, held; cl_device_id dev[2]; } contexts[7];
static struct _cl_program {
    cl_context parent;
    unsigned live, releases, failures, failed, abandoned;
    cl_uint count;
    cl_program_binary_type kind[2];
} pool[7][32];
/* Caller-local native call ledger, separate from the ownership pool. */
struct ledger {
    unsigned created, compiled, linked, built, released, abandoned;
    unsigned queries, attempts; /* all metadata queries and program releases */
    int mode, refuse;
};
static struct ledger calls[7];
static _Thread_local unsigned lane, fail_at, allocations;
static struct ledger *logbook(void) { return &calls[lane]; }
void select_lane(unsigned n) { lane = n; }
unsigned current_lane(void) { return lane; } /* used only by storage mutants */
static int paired(void) { return lane == 1 || lane == 2; }
cl_platform_id mock_platform(void) { return &platform; }
cl_device_id mock_device(unsigned index) { return &devices[index]; }
void scenario(int n) { logbook()->mode = n; }
void refuse(void) { logbook()->refuse = 1; }
unsigned issued(void) { return logbook()->compiled + logbook()->linked + logbook()->built; }
unsigned queries(void) { return logbook()->queries; }
unsigned release_attempts(void) { return logbook()->attempts; }
void fail_allocation(unsigned n) { fail_at = n; allocations = 0; }
unsigned allocation_count(void) { return allocations; }
void *__real___gnat_malloc(size_t);
void *__wrap___gnat_malloc(size_t n)
{
    ++allocations;
    return __real___gnat_malloc(fail_at && !--fail_at ? SIZE_MAX : n);
}
void audit(unsigned n, unsigned compiled, unsigned linked, unsigned built, unsigned acquired)
{
    struct ledger *l = &calls[n];
    check(l->compiled == compiled && l->linked == linked && l->built == built, "call ledger");
    check(l->created == acquired && l->released + l->abandoned == acquired, "ownership balance");
    for (unsigned i = 0; i < acquired; ++i) {
        cl_program p = &pool[n][i];
        if (p->abandoned) check(p->live == 1 && p->releases == 1 && p->failures == 1, "abandonment ledger");
        else check(!p->live && p->releases == 1 + p->failures, "release ledger");
    }
    check(!contexts[n].live && contexts[n].held == l->abandoned, "context balance");
}
/* Account for one refused finalization: one attempt, reference still held. */
void abandon(cl_program p)
{
    check(p->live == 1 && !p->abandoned && p->releases == 1 && p->failures == 1, "finalization release count");
    p->abandoned = 1; ++calls[p->parent - contexts].abandoned;
}
unsigned attached(void) { return contexts[lane].held; }
cl_context __wrap_clCreateContext(const cl_context_properties *pr, cl_uint n, const cl_device_id *d,
    void (CL_CALLBACK *cb)(const char *,const void *,size_t,void *), void *data, cl_int *e)
{
    cl_context c = &contexts[lane];
    check(pr && !c->live && n == 2 && d && !cb && !data && e, "context arguments");
    c->live = 1; memcpy(c->dev,d,sizeof c->dev); *e = 0; return c;
}
cl_int __wrap_clReleaseContext(cl_context c)
{
    check(c && c->live, "duplicate context release"); c->live = 0; return 0;
}
static cl_program acquire(cl_context c, cl_program_binary_type kind)
{
    check(c && c->live && logbook()->created < 32, "invalid acquisition");
    cl_program p = &pool[lane][logbook()->created++];
    p->live = 1; p->parent = c; ++c->held; p->count = 2; p->kind[0] = kind;
    return p;
}
cl_program __wrap_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s, const size_t *len, cl_int *e)
{
    check(n == 1 && s && *s && len && *len && e, "source arguments");
    *e = 0; return acquire(c, CL_PROGRAM_BINARY_TYPE_NONE);
}
cl_program __wrap_clCreateProgramWithBinary(cl_context c, cl_uint n, const cl_device_id *d, const size_t *len,
    const unsigned char **b, cl_int *status, cl_int *e)
{
    check(logbook()->mode == 13, "unexpected clCreateProgramWithBinary");
    check(n == 1 && d && len && *len && b && *b && status && e, "binary arguments");
    *status = *e = 0; return acquire(c, CL_PROGRAM_BINARY_TYPE_COMPILED_OBJECT);
}
cl_int __wrap_clReleaseProgram(cl_program p)
{
    ++logbook()->attempts;
    check(p && p != &pool[lane][31], "unowned release");
    check(p->live, "duplicate program release");
    ++p->releases;
    if (logbook()->refuse) { logbook()->refuse = 0; ++p->failures; return -815; }
    p->live = 0; --p->parent->held; ++calls[p->parent - contexts].released; return 0;
}
#define FORBID(name) cl_int __wrap_##name(void) { check(0, "unexpected " #name); return -1; }
FORBID(clRetainProgram)
FORBID(clRetainContext)
FORBID(clCreateKernel)
FORBID(clFlush)
FORBID(clFinish)
static cl_int reply(size_t cap, void *out, size_t *written, const void *src, size_t n)
{
    check(!out || cap >= n, "query capacity");
    if (written) *written = n;
    if (out) memcpy(out,src,n);
    return 0;
}
#define REPORT(value) return reply(cap,out,written,&(value),sizeof(value))
/* Device 8 really has a selected parent, but is not itself a member. */
cl_int __wrap_clGetDeviceInfo(cl_device_id id, cl_device_info key, size_t cap, void *out, size_t *written)
{
    ++logbook()->queries;
    if (key == CL_DEVICE_COMPILER_AVAILABLE || key == CL_DEVICE_LINKER_AVAILABLE) {
        cl_bool flag = key == CL_DEVICE_LINKER_AVAILABLE;
        REPORT(flag);
    }
    check(key == CL_DEVICE_PARENT_DEVICE && id == devices+8, "unexpected device query");
    cl_device_id parent = devices;
    REPORT(parent);
}
cl_int __wrap_clGetContextInfo(cl_context c, cl_context_info key, size_t cap, void *out, size_t *written)
{
    cl_uint count = 2;
    ++logbook()->queries;
    check(c && c->live, "dead context");
    if (key == CL_CONTEXT_NUM_DEVICES) REPORT(count);
    check(key == CL_CONTEXT_DEVICES, "context selector"); REPORT(c->dev);
}
cl_int __wrap_clGetProgramInfo(cl_program p, cl_program_info key, size_t cap, void *out, size_t *written)
{
    ++logbook()->queries;
    check(p && p->live, "premature program release");
    if (key == CL_PROGRAM_CONTEXT && logbook()->mode == 7) return -729;
    if (key == CL_PROGRAM_CONTEXT) REPORT(p->parent);
    if (key == CL_PROGRAM_NUM_DEVICES) REPORT(p->count);
    if (key == CL_PROGRAM_REFERENCE_COUNT) REPORT(p->live);
    check(key == CL_PROGRAM_DEVICES, "program selector");
    return reply(cap,out,written,p->parent->dev,p->count*sizeof(cl_device_id));
}
cl_int __wrap_clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info key,
                                    size_t cap, void *out, size_t *written)
{
    ++logbook()->queries;
    check(p && p->live, "dead diagnostic owner");
    unsigned index = d != p->parent->dev[0];
    check(index < p->count && d == p->parent->dev[index], "query of absent device");
    if (key == CL_PROGRAM_BINARY_TYPE) REPORT(p->kind[index]);
    if (key == CL_PROGRAM_BUILD_STATUS) {
        cl_build_status state = p->failed ? CL_BUILD_ERROR : CL_BUILD_SUCCESS;
        REPORT(state);
    }
    check(key == CL_PROGRAM_BUILD_LOG, "build selector");
    if (p->failed) REPORT("undefined: transform");
    REPORT("bad source");
}
void subset(cl_program p, unsigned n, unsigned second) { p->count = n; p->kind[1] = second; }

/* Both participants publish only the pointer values. No pointed-to byte is
 * inspected until the first barrier; both callers stay live until the last. */
struct args {
    const cl_device_id *d;
    const cl_program *p;
    const char *options;
    const char **names;
};
static struct args pending[2];
static pthread_barrier_t gate;
void start_pair(void) { check(!pthread_barrier_init(&gate,NULL,2), "barrier setup"); }
#define SHARED(what) (compile ? "shared compile " what : "shared link " what)
static int apart(const void *a, size_t n, const void *b, size_t m)
{
    uintptr_t x = (uintptr_t)a, y = (uintptr_t)b;
    return x < y ? y-x >= n : x-y >= m;
}
static void meet(struct args a, int compile)
{
    pending[lane-1] = a;
    pthread_barrier_wait(&gate);
    struct args b = pending[2-lane];
    check(apart(a.d,2*sizeof(*a.d),b.d,2*sizeof(*b.d)), SHARED("device storage"));
    if (!a.p && !b.p) return;
    check(apart(a.p,2*sizeof(*a.p),b.p,2*sizeof(*b.p)), SHARED("program storage"));
    check(apart(a.options,5,b.options,5), SHARED("option storage"));
    if (compile) {
        check(apart(a.names,2*sizeof(char *),b.names,2*sizeof(char *)), SHARED("name slots"));
        for (int i=0; i<2; ++i) for (int j=0; j<2; ++j)
            check(apart(a.names[i],4,b.names[j],4), SHARED("name bytes"));
    }
}
static void selection(cl_uint n, const cl_device_id *d)
{
    check(n == 2 && d && d[0] == &devices[2*lane+1] && d[1] == &devices[2*lane], "device identity");
}
static void text(const char *actual, const char *expected, const char *why)
{
    size_t n = strlen(expected);
    check(actual && !memcmp(actual,expected,n),why);
    check(!actual[n], "string terminator");
}
/* Ordinary programs only, and only in the scenarios that expect a build. */
cl_int __wrap_clBuildProgram(cl_program p, cl_uint n, const cl_device_id *d, const char *o,
    void (CL_CALLBACK *cb)(cl_program,void *), void *data)
{
    struct ledger *l = logbook();
    check(p && p->live, "dead build target");
    check(!p->failed, "failed link built");
    check(l->mode == 14 || l->mode == 15 || l->mode == -11, "unexpected clBuildProgram");
    ++l->built;
    check(p == &pool[lane][l->created-1], "build target identity");
    check(!cb && !data, "build notification");
    selection(n,d);
    if (l->mode == 14) check(!o, "empty build options");
    else text(o, "-DCC", "build options");
    return l->mode < 0 ? l->mode : 0;
}
cl_int __wrap_clCompileProgram(cl_program target, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, const char **h, void (CL_CALLBACK *cb)(cl_program,void *), void *data)
{
    struct ledger *l = logbook();
    ++l->compiled;
    if (paired()) meet((struct args){d,p,o,h},1);
    check(!cb && !data, "compile notification");
    check(n != 1 || d[0] != devices+8, "descendant admitted");
    check(n != 1, "unexpected single selection");
    selection(n,d);
    /* Mode 12 compiles the newest program, as after reusing an owner. */
    unsigned index = l->mode == 12 ? l->created - 1 : l->mode == 1;
    check(target == &pool[lane][index] && target->live, "target identity");
    if (l->mode == 1 || l->mode == 12) {
        check(!m && !p && !h && !o, "zero header representation");
    } else {
        check(p && p[0]->parent == target->parent, "foreign header admitted");
        check(m == 2 && p && h, "header count");
        check(p[0] == &pool[lane][2] && p[1] == &pool[lane][3], "header program order");
        text(h[0], lane == 2 ? "c.h" : "a.h", "first header name");
        text(h[1], lane == 2 ? "d.h" : "b.h", "second header name");
        text(o, lane == 2 ? "-DBB" : "-DAA", "compiler options");
    }
    if (paired()) pthread_barrier_wait(&gate);
    if (l->mode < 0) return l->mode;
    target->kind[0] = CL_PROGRAM_BINARY_TYPE_COMPILED_OBJECT;
    return 0;
}
cl_program __wrap_clLinkProgram(cl_context c, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, void (CL_CALLBACK *cb)(cl_program,void *), void *data, cl_int *e)
{
    struct ledger *l = logbook();
    ++l->linked;
    if (paired()) meet((struct args){d,p,o,NULL},0);
    check(c != &contexts[3], "foreign input admitted");
    for (cl_uint i = 0; i < m; ++i) check(!p[i]->failed, "failed link forwarded");
    check(c == &contexts[lane] && !cb && !data && e, "link context or callback");
    selection(n,d);
    check(m == (l->mode == 3 ? 3u : 2u) && p, "program count");
    check(p[0] == &pool[lane][1] && p[1] == &pool[lane][0], "link input order");
    check(p[0]->live && p[1]->live, "dead input");
    if (paired()) {
        text(o, lane == 2 ? "-LBB" : "-LAA", "linker options");
        pthread_barrier_wait(&gate);
    } else if (l->mode == 2) {
        text(o,"-create-library -enable-link-options", "library selection");
    } else {
        check(!o, "executable selection");
        if (l->mode == 3) check(p[2] == &pool[0][4] && p[2]->live, "library input");
    }
    if (l->mode == 4) return &pool[lane][31]; /* status untouched */
    if (l->mode == 9) return NULL; /* status untouched, no handle */
    if (l->mode == 8) { /* the link began and failed: a real new reference */
        cl_program failed = acquire(c, CL_PROGRAM_BINARY_TYPE_NONE);
        failed->failed = 1; *e = CL_LINK_PROGRAM_FAILURE; return failed;
    }
    if (l->mode == 10) { *e = CL_LINK_PROGRAM_FAILURE; return p[1]; }
    *e = l->mode < 0 ? l->mode : 0;
    if (l->mode == -911) return &pool[lane][31]; /* not an acquired object */
    if (l->mode == 5 || *e) return NULL;
    if (l->mode == 6) return p[0];
    return acquire(c, l->mode == 2 ? CL_PROGRAM_BINARY_TYPE_LIBRARY : CL_PROGRAM_BINARY_TYPE_EXECUTABLE);
}
