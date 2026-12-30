/* SPDX-License-Identifier: Apache-2.0 */
/* Protected-memory profile. The unmodified sentinel fixture still checks every
 * call, identity and balance; this file only relocates its mapped pointer.
 *
 * Pages: guard, row 0, guard, row 1, ..., guard. Guards are PROT_NONE, so the
 * pitch is two pages. A row is shorter than its page: TRAILING rows end at the
 * next guard, LEADING rows start right after the previous one. The accessible
 * remainder holds canaries. Each padding byte is in a guard in at least one
 * placement, so running both detects a read of any of them.
 *
 * Only a fault in a registered view exits 43. Others keep their signal. */
#define _GNU_SOURCE
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <signal.h>
#include <sys/mman.h>
#include <ucontext.h>
#include <unistd.h>

#define clEnqueueMapImage sentinel_map
#define clEnqueueUnmapMemObject sentinel_unmap
#define clFinish sentinel_finish
#define clReleaseMemObject sentinel_release
#include "../mock/fixture.c"
#undef clEnqueueMapImage
#undef clEnqueueUnmapMemObject
#undef clFinish
#undef clReleaseMemObject

enum { CANARY = 0xc7, UNDEFINED = 0x3a };
enum placement { TRAILING, LEADING };
enum state { ABSENT, LIVE, ENDED, WRITTEN_BACK };
struct view {
    enum state state;
    unsigned char *base, *first;
    size_t row, rows, x, y;
    cl_map_flags flags;
};
static struct view views[128];
static unsigned placement;
static size_t page;

static struct view *view_of(cl_mem m) { return &views[m - images]; }
static size_t extent(const struct view *v) { return (2*v->rows + 1)*page; }
static unsigned char *row_page(const struct view *v, size_t y) { return v->base + (2*y + 1)*page; }
static unsigned char *row_start(const struct view *v, size_t y) { return v->first + 2*y*page; }

static const char *access_kind(const ucontext_t *context)
{
#if defined __x86_64__
    return context->uc_mcontext.gregs[REG_ERR] & 2 ? "write" : "read";
#elif defined __aarch64__
    /* The kernel appends tagged records; ESR_EL1.WnR (bit 6) marks a write. */
    const unsigned char *at = (const unsigned char *)context->uc_mcontext.__reserved;
    const unsigned char *end = at + sizeof context->uc_mcontext.__reserved;
    while ((size_t)(end - at) >= sizeof(struct esr_context)) {
        struct esr_context record;
        memcpy(&record, at, sizeof record);
        if (record.head.magic == ESR_MAGIC) return record.esr & 0x40 ? "write" : "read";
        if (!record.head.magic || !record.head.size || record.head.size > (size_t)(end - at)) break;
        at += record.head.size;
    }
    return "unclassified access";
#else
#error "no fault access decoding for this architecture"
#endif
}

static void on_fault(int number, siginfo_t *info, void *context)
{
    const uintptr_t at = (uintptr_t)info->si_addr;
    for (size_t i = 0; info->si_code == SEGV_ACCERR && i < sizeof views/sizeof *views; ++i) {
        const struct view *v = &views[i];
        if (v->state == ABSENT || at < (uintptr_t)v->base || at - (uintptr_t)v->base >= extent(v)) continue;
        const size_t slot = (at - (uintptr_t)v->base)/page;
        const char *access = access_kind(context);
        const char *where = v->state != LIVE ? " after unmap\n" :
                            slot == 0 || slot == 2*v->rows ? " outside region\n" :
                            slot % 2 == 0 ? " in padding\n" : " to read-only mapping\n";
        char line[80] = "GUARD: ";
        strcat(strcat(line, access), where);
        const size_t length = strlen(line);
        _exit(write(STDOUT_FILENO, line, length) == (ssize_t)length ? 43 : 44);
    }
    /* Not ours: die from the original signal, never as a detection. */
    signal(number, SIG_DFL);
    raise(number);
}

void guard_setup(unsigned where)
{
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_sigaction = on_fault;
    action.sa_flags = SA_SIGINFO;
    sigemptyset(&action.sa_mask);
    check(!sigaction(SIGSEGV, &action, NULL), "fault handler");
    page = (size_t)sysconf(_SC_PAGESIZE);
    check(where <= LEADING && page > W*16, "placement");
    placement = where;
}

static void protect_rows(const struct view *v, int mode)
{
    for (size_t y = 0; y < v->rows; ++y) check(!mprotect(row_page(v,y), page, mode), "row protection");
}

/* Rows must be readable. Writes that miss every guard still hit a canary. */
static void check_canaries(const struct view *v)
{
    for (size_t y = 0; y < v->rows; ++y)
        for (unsigned char *p = row_page(v,y); p < row_page(v,y) + page; ++p)
            check((p >= row_start(v,y) && p < row_start(v,y) + v->row) || *p == CANARY, "padding canary");
}

void guard_storage(unsigned expected)
{
    unsigned held = 0;
    for (size_t i = 0; i < sizeof views/sizeof *views; ++i) held += views[i].state != ABSENT;
    check(held == expected, "protected storage lifetime");
}

void *clEnqueueMapImage(cl_command_queue q, cl_mem m, cl_bool block, cl_map_flags flags,
    const size_t *o, const size_t *r, size_t *row, size_t *slice, cl_uint n,
    const cl_event *wait, cl_event *event, cl_int *code)
{
    check(!fault, "no scripted map faults in this profile");
    check(sentinel_map(q,m,block,flags,o,r,row,slice,n,wait,event,code) != NULL, "sentinel map");
    struct view *v = view_of(m);
    check(v->state == ABSENT, "one view per image");
    *v = (struct view){ .row = r[0]*m->bpp, .rows = r[1], .x = o[0], .y = o[1], .flags = flags };
    v->base = mmap(NULL, extent(v), PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    check(v->base != MAP_FAILED, "guarded pages");
    v->first = v->base + page + (placement == TRAILING ? page - v->row : 0);
    protect_rows(v, PROT_READ | PROT_WRITE);
    for (size_t y = 0; y < v->rows; ++y) {
        memset(row_page(v,y), CANARY, page);
        if (flags == CL_MAP_WRITE_INVALIDATE_REGION) memset(row_start(v,y), UNDEFINED, v->row);
        else memcpy(row_start(v,y), m->bytes + offset(m,v->x,v->y+y), v->row);
    }
    if (flags == CL_MAP_READ) protect_rows(v, PROT_READ);
    v->state = LIVE;
    m->ptr = v->first;
    *row = 2*page;
    return m->ptr;
}

/* Acceptance ends host access; the pages stay reserved for the command. */
cl_int clEnqueueUnmapMemObject(cl_command_queue q, cl_mem m, void *ptr, cl_uint n,
                               const cl_event *wait, cl_event *event)
{
    const cl_int code = sentinel_unmap(q,m,ptr,n,wait,event);
    if (!code) {
        struct view *v = view_of(m);
        check(v->state == LIVE, "view");
        check_canaries(v);
        protect_rows(v, PROT_NONE);
        v->state = ENDED;
    }
    return code;
}

/* The accepted command executes here: only now do pixels reach the image. */
cl_int clFinish(cl_command_queue q)
{
    const cl_int code = sentinel_finish(q);
    struct view *v = view_of(active);
    if (!code && v->state == ENDED) {
        protect_rows(v, PROT_READ);
        for (size_t y = 0; v->flags != CL_MAP_READ && y < v->rows; ++y)
            memcpy(active->bytes + offset(active,v->x,v->y+y), row_start(v,y), v->row);
        protect_rows(v, PROT_NONE);
        v->state = WRITTEN_BACK;
    }
    return code;
}

/* Unmap the pages only with the last image reference, after completion. */
cl_int clReleaseMemObject(cl_mem m)
{
    const cl_int code = sentinel_release(m);
    struct view *v = view_of(m);
    if (!m->refs && v->state != ABSENT) {
        check(v->state == WRITTEN_BACK, "storage released before completion");
        check(!munmap(v->base, extent(v)), "release pages");
        v->state = ABSENT;
    }
    return code;
}

/* Deliberate accesses to the bytes adjacent to a guard in this placement. */
enum control { PIXELS, PADDING_READ, PADDING_WRITE, OUTSIDE_READ, OUTSIDE_WRITE,
               READ_ONLY_WRITE, AFTER_UNMAP, CANARY_WRITE, FOREIGN_FAULT };
void guard_control(unsigned which)
{
    const struct view *v = view_of(active);
    volatile unsigned char *first = v->first, *padding, *outside, *slack;
    if (placement == TRAILING) {
        padding = first + v->row;                          /* first after row 0 */
        outside = row_start(v, v->rows-1) + v->row;        /* one past the last pixel */
        slack = first - 1;
    } else {
        padding = row_start(v,1) - 1;                      /* last before row 1 */
        outside = first - 1;                               /* one before the first */
        slack = first + v->row;
    }
    switch ((enum control)which) {
    case PIXELS:
        for (size_t y = 0; y < v->rows; ++y)
            for (size_t b = 0; b < v->row; ++b) {
                volatile unsigned char *p = row_start(v,y) + b;
                const unsigned char value = *p;
                check(value == active->bytes[offset(active,v->x,v->y+y) + b], "pixel value");
                *p = value;
            }
        break;
    case PADDING_READ: (void)*padding; break;
    case PADDING_WRITE: *padding = 0; break;
    case OUTSIDE_READ: (void)*outside; break;
    case OUTSIDE_WRITE: *outside = 0; break;
    case READ_ONLY_WRITE: *first = 0; break;
    case AFTER_UNMAP: (void)*first; break;
    case CANARY_WRITE: *slack = 0; check_canaries(v); break;
    case FOREIGN_FAULT: {
        volatile unsigned char *other = mmap(NULL, page, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        check(other != MAP_FAILED, "foreign page");
        (void)*other;
        break;
    }
    }
}
