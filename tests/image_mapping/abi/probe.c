/* SPDX-License-Identifier: Apache-2.0 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>

typedef void *(CL_API_CALL *prototype)(cl_command_queue, cl_mem, cl_bool, cl_map_flags,
    const size_t *, const size_t *, size_t *, size_t *, cl_uint, const cl_event *, cl_event *, cl_int *);
_Static_assert(_Generic(&clEnqueueMapImage, prototype: 1, default: 0), "map prototype");
_Static_assert(sizeof(size_t) == 8 && sizeof(cl_map_flags) == 8, "qualified LP64");
_Static_assert(CL_COMMAND_MAP_IMAGE == 0x11fc && CL_MAP_READ == 1 && CL_MAP_WRITE == 2 &&
               CL_MAP_WRITE_INVALIDATE_REGION == 4, "mapping constants");
static unsigned char tokens[6];
void *token(unsigned i) { return &tokens[i]; }
#define CHECK(c) do { if (!(c)) { puts("ORACLE: ABI arguments"); exit(41); } } while (0)
void *CL_API_CALL clEnqueueMapImage(cl_command_queue q, cl_mem m, cl_bool b, cl_map_flags flags,
    const size_t *o, const size_t *r, size_t *row, size_t *slice, cl_uint n,
    const cl_event *wait, cl_event *event, cl_int *code)
{
    CHECK(q == token(0) && m == token(1) && b == 0xf0010002 && flags == 0x9000000040000003ULL);
    CHECK(o && r && row);
    for (unsigned j = 0; j < 3; ++j) {
        CHECK(o[j] == 0xa000000000000011ULL + j && r[j] == 0xb000000000000022ULL + j);
    }
    *row = 0xc000000000000033ULL;
    if (n) {
        CHECK(n == 2 && wait && wait[0] == token(2) && wait[1] == token(3));
        CHECK(slice && event && code);
        *slice = 0xd000000000000044ULL;
        *event = token(4);
        *code = -123456789;
    } else CHECK(!slice && !wait && !event && !code);
    return token(5);
}
