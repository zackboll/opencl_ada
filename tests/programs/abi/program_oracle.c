/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 300
#include <CL/cl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern __typeof__(clCreateProgramWithSource) __wrap_clCreateProgramWithSource;
extern __typeof__(clRetainProgram) __wrap_clRetainProgram;
extern __typeof__(clReleaseProgram) __wrap_clReleaseProgram;
extern __typeof__(clBuildProgram) __wrap_clBuildProgram;
extern __typeof__(clGetProgramInfo) __wrap_clGetProgramInfo;
extern __typeof__(clGetProgramBuildInfo) __wrap_clGetProgramBuildInfo;

static struct _cl_program { int tag; } program;
static struct _cl_context { int tag; } context;
static struct _cl_device_id { int tag; } devices[2];
static int token;
static unsigned step;
static const char *first, *second;
static const char replacement[] = "C slot write";
#define LARGE ((size_t)1 << (sizeof(size_t) * CHAR_BIT - 2))

static void check(int valid, const char *message)
{
    if (!valid) { fprintf(stderr, "program ABI: %s\n", message); exit(1); }
}

void program_layout(unsigned p, unsigned pa, unsigned i, unsigned ia,
                    unsigned b, unsigned ba, unsigned s, unsigned sa,
                    unsigned cp, unsigned ca, unsigned stride, unsigned n, unsigned na,
                    unsigned u, unsigned ua)
{
#define LAYOUT(bits, alignment, type, label) \
    check((bits) == sizeof(type) * CHAR_BIT && (alignment) == _Alignof(type), label " layout")
    LAYOUT(p, pa, cl_program, "program handle");
    LAYOUT(i, ia, cl_program_info, "program selector");
    LAYOUT(b, ba, cl_program_build_info, "build selector");
    LAYOUT(s, sa, cl_build_status, "build status");
    LAYOUT(cp, ca, const char *, "source pointer");
    LAYOUT(n, na, size_t, "source length");
    LAYOUT(u, ua, cl_uint, "source and device count");
#undef LAYOUT
    check(stride == sizeof(const char *), "source pointer stride");
    _Static_assert(_Generic((cl_build_status)0, cl_int: 1, default: 0), "signed build status typedef");
    _Static_assert(_Generic((cl_program_info)0, cl_uint: 1, default: 0), "program selector typedef");
    _Static_assert(_Generic((cl_program_build_info)0, cl_uint: 1, default: 0), "build selector typedef");
}

void program_constants(cl_program null_program, cl_build_status min, cl_build_status success,
                       cl_build_status none, cl_build_status error, cl_build_status progress,
                       cl_int unavailable, cl_int failure, cl_int binary, cl_int options, cl_int invalid)
{
    check(null_program == NULL, "null program");
    check(min == INT32_MIN, "signed build status range");
    check(success == CL_BUILD_SUCCESS && none == CL_BUILD_NONE && error == CL_BUILD_ERROR &&
          progress == CL_BUILD_IN_PROGRESS, "signed build status constants");
    check(unavailable == CL_COMPILER_NOT_AVAILABLE && failure == CL_BUILD_PROGRAM_FAILURE &&
          binary == CL_INVALID_BINARY && options == CL_INVALID_BUILD_OPTIONS &&
          invalid == CL_INVALID_PROGRAM, "program error constants");
}

cl_program oracle_program(void) { return &program; }
cl_context oracle_context(void) { return &context; }
cl_device_id oracle_device(unsigned i) { return &devices[i]; }
void *oracle_token(void) { return &token; }
const char *oracle_replacement(void) { return replacement; }
void oracle_sources(const char *a, const char *b) { first = a; second = b; }
void program_abi_done(void) { check(step == 15, "incomplete call script"); }

cl_program CL_API_CALL __wrap_clCreateProgramWithSource(cl_context ctx, cl_uint count,
                                                      const char **strings, const size_t *lengths, cl_int *err)
{
    unsigned call = step++;
    check(call < 3 && ctx == &context, "source symbol/context");
    if (call == 2) {
        check(count == UINT32_C(0xF1234567) && !strings && !lengths && !err, "full-width source count");
        return NULL;
    }
    check(count == 2, "source count forwarding");
    check(strings && (uintptr_t)strings % _Alignof(const char *) == 0 &&
          strings[0] == first && strings[1] == second, "source pointer array forwarding");
    check(memcmp(strings[0], "A\0z", 3) == 0 && strcmp(strings[1], "longer") == 0, "source pointer bytes");
    if (call == 0) {
        check(lengths && (uintptr_t)lengths % _Alignof(size_t) == 0 &&
              lengths[0] == LARGE + 3 && lengths[1] == LARGE + 7, "source length width/stride");
        check(err != NULL, "source writable status");
        *err = CL_SUCCESS;
        strings[1] = replacement;
    } else {
        check(!lengths && err, "null source lengths");
        *err = CL_INVALID_VALUE;
        return NULL;
    }
    return &program;
}

cl_int CL_API_CALL __wrap_clRetainProgram(cl_program item)
{
    check(step++ == 3 && item == &program, "retain symbol/program");
    return CL_OUT_OF_RESOURCES;
}

cl_int CL_API_CALL __wrap_clReleaseProgram(cl_program item)
{
    check(step++ == 4 && item == &program, "release symbol/program");
    return CL_INVALID_PROGRAM;
}

cl_int CL_API_CALL __wrap_clBuildProgram(cl_program item, cl_uint count, const cl_device_id *list,
                                        const char *options, void (CL_CALLBACK *notify)(cl_program, void *),
                                        void *data)
{
    unsigned call = step++;
    check(item == &program && (call == 5 || call == 6 || call == 14), "build symbol/program");
    if (call == 14) {
        check(count == UINT32_C(0xE1234567) && !list && !options && !notify && !data, "full-width build count");
        return CL_INVALID_VALUE;
    }
    if (call == 5) {
        check(count == 0 && !list && !options && !notify && !data, "nullable build inputs");
        return CL_SUCCESS;
    }
    check(count == 2 && list && list[0] == &devices[1] && list[1] == &devices[0], "device list forwarding");
    check(options && strcmp(options, " -D VALUE=7  ") == 0, "read-only option bytes");
    check(notify && data == &token, "callback and user_data forwarding");
    notify(item, data);
    return CL_BUILD_PROGRAM_FAILURE;
}

static cl_int reply(size_t cap, void *data, size_t *written, const void *value, size_t bytes, size_t align)
{
    check(data && cap == bytes && (uintptr_t)data % align == 0, "information capacity/alignment");
    if (written) *written = bytes;
    memcpy(data, value, bytes);
    return CL_SUCCESS;
}

cl_int CL_API_CALL __wrap_clGetProgramInfo(cl_program item, cl_program_info selector,
                                          size_t cap, void *data, size_t *written)
{
    unsigned call = step++;
    static const cl_program_info selectors[] = {
        CL_PROGRAM_REFERENCE_COUNT, CL_PROGRAM_CONTEXT, CL_PROGRAM_NUM_DEVICES, CL_PROGRAM_DEVICES
    };
    static const cl_device_id ids[] = {&devices[1], &devices[0]};
    const cl_context ctx = &context;
    const cl_uint refs = UINT32_C(0xF0000001), count = 2;
    check(item == &program && call >= 7 && call <= 10, "program info symbol/program");
    check(selector == selectors[call - 7], "program information selector");
    check((written == NULL) == (call == 9), "program info optional size output");
    switch (selector) {
    case CL_PROGRAM_REFERENCE_COUNT: return reply(cap, data, written, &refs, sizeof refs, _Alignof(cl_uint));
    case CL_PROGRAM_CONTEXT: return reply(cap, data, written, &ctx, sizeof ctx, _Alignof(cl_context));
    case CL_PROGRAM_NUM_DEVICES: return reply(cap, data, written, &count, sizeof count, _Alignof(cl_uint));
    default: return reply(cap, data, written, ids, sizeof ids, _Alignof(cl_device_id));
    }
}

cl_int CL_API_CALL __wrap_clGetProgramBuildInfo(cl_program item, cl_device_id device, cl_program_build_info selector,
                                               size_t cap, void *data, size_t *written)
{
    unsigned call = step++;
    const cl_build_status status = CL_BUILD_IN_PROGRESS;
    static const char log[] = "line 1\nline 2";
    static const cl_program_build_info selectors[] = {CL_PROGRAM_BUILD_STATUS, CL_PROGRAM_BUILD_OPTIONS,
                                                     CL_PROGRAM_BUILD_LOG};
    check(item == &program && call >= 11 && call <= 13 && device == &devices[call % 2],
          "build info symbol/program/device");
    check(selector == selectors[call - 11], "build information selector");
    check(written != NULL, "build info writable size output");
    if (call == 11) return reply(cap, data, written, &status, sizeof status, _Alignof(cl_build_status));
    if (call == 13) return reply(cap, data, written, log, sizeof log, 1);
    check(cap == LARGE + 17 && !data, "build info full-width capacity/null value");
    *written = LARGE + 19;
    return CL_INVALID_VALUE;
}