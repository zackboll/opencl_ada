/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (CL_CALLBACK *notify)(cl_program, void *);
typedef cl_int (CL_API_CALL *compile_fn)(cl_program, cl_uint, const cl_device_id *, const char *,
                                       cl_uint, const cl_program *, const char **, notify, void *);
typedef cl_program (CL_API_CALL *link_fn)(cl_context, cl_uint, const cl_device_id *, const char *,
                                        cl_uint, const cl_program *, notify, void *, cl_int *);
_Static_assert(_Generic(&clCompileProgram, compile_fn: 1, default: 0), "compile prototype");
_Static_assert(_Generic(&clLinkProgram, link_fn: 1, default: 0), "link prototype");
_Static_assert(sizeof(cl_uint) == 4 && sizeof(cl_int) == 4, "count/status width");
static char ids[8];
static const void *devices, *programs, *names, *status;
static void check(int ok, const char *why)
{
    if (!ok) { fprintf(stderr, "REJECT: %s\n", why); exit(42); }
}
void *oracle_id(unsigned i) { return ids + i; }
void oracle_layout(const void *d, const void *p, const void *n, void *s, size_t ds, size_t ps, size_t ns)
{
    check(ds == sizeof(cl_device_id) && ps == sizeof(cl_program) && ns == sizeof(char *), "array stride");
    devices = d; programs = p; names = n; status = s;
}
void oracle_constants(cl_uint compiler, cl_uint linker, cl_int no_compiler, cl_int no_linker,
                      cl_int compile_failure, cl_int link_failure)
{
    check(compiler == CL_DEVICE_COMPILER_AVAILABLE && linker == CL_DEVICE_LINKER_AVAILABLE,
          "availability selectors");
    check(no_compiler == CL_COMPILER_NOT_AVAILABLE && no_linker == CL_LINKER_NOT_AVAILABLE &&
          compile_failure == CL_COMPILE_PROGRAM_FAILURE && link_failure == CL_LINK_PROGRAM_FAILURE,
          "native failure constants");
}
/* Representation of OpenCL.Raw.UInt, as measured by Ada, against cl_uint. */
void oracle_count(size_t bits, size_t alignment, unsigned long long last)
{
    check(bits == 8*sizeof(cl_uint) && alignment == _Alignof(cl_uint) && last == (cl_uint)-1,
          "cl_uint representation");
}
static void arrays(const cl_device_id *d, const cl_program *p)
{
    check(d == devices && p == programs, "native array pointers");
    check(d[0] == oracle_id(1) && d[1] == oracle_id(2), "native device order");
    check(p[0] == oracle_id(3) && p[1] == oracle_id(4), "native program order");
}
cl_int CL_API_CALL __wrap_clCompileProgram(cl_program target, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, const char **h, notify cb, void *data)
{
    /* Deliberately large counts, never dereference beyond our two sentinels. */
    check(n == 0xfedcba98u, "compile num_devices value");
    check(m == 0x81234567u, "compile num_input_headers value");
    check(target == oracle_id(5) && !cb && !data, "compile callback or target");
    arrays(d,p);
    check(h == names, "header name indirection");
    check(!strcmp(h[0], "one") && !strcmp(h[1], "two.h") && !o, "include name slots");
    return CL_INVALID_COMPILER_OPTIONS;
}
cl_program CL_API_CALL __wrap_clLinkProgram(cl_context c, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, notify cb, void *data, cl_int *e)
{
    check(n == 0xfedcba98u, "link num_devices value");
    check(m == 0x81234567u, "link num_input_programs value");
    check(c == oracle_id(6) && !cb && !data && !o, "link context or callback");
    arrays(d,p);
    check(e == status, "writable status address");
    *e = CL_INVALID_LINKER_OPTIONS;
    return oracle_id(7);
}

/* Decoys for import mutations: wrong symbols must link and be called. */
cl_int CL_API_CALL wrong_compile(cl_program target, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, const char **h, notify cb, void *data)
{
    (void)target; (void)n; (void)d; (void)o; (void)m; (void)p; (void)h; (void)cb; (void)data;
    check(0, "wrong compile import"); return -1;
}
cl_program CL_API_CALL wrong_link(cl_context c, cl_uint n, const cl_device_id *d, const char *o,
    cl_uint m, const cl_program *p, notify cb, void *data, cl_int *e)
{
    (void)c; (void)n; (void)d; (void)o; (void)m; (void)p; (void)cb; (void)data; (void)e;
    check(0, "wrong link import"); return NULL;
}
