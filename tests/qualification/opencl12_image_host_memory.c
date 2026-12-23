/* SPDX-License-Identifier: Apache-2.0 */
/* OPENCL-019-R1 diagnostic, independent of the binding: does a blocking image
 * write deliver the same bytes from every kind of host memory?
 *
 *   opencl12_image_host_memory STORAGE OFFSET [poison|-] [DEVICE-INDEX]
 *
 * STORAGE: rodata data bss stack heap anon_rw anon_ro anon_rx anon_rwx file_ro
 * file_rx. The 192-byte source starts OFFSET bytes into a 4096-byte aligned
 * area. Linking with -Wl,-z,noseparate-code puts rodata in an executable
 * mapping, where the pinned GNAT toolchain placed the failing constant. The
 * context names its platform and the queue has no properties, as the managed
 * owners do. No kernel is used. With "poison" the image is first filled from other storage,
 * so that a write which does nothing cannot pass on stale bytes. All 192 bytes
 * are compared; exit status 1 reports a mismatch, 2 an OpenCL error.
 *
 *   cc -std=gnu11 -Wall -Wextra -Werror opencl12_image_host_memory.c -lOpenCL
 */
#define _GNU_SOURCE
#define CL_TARGET_OPENCL_VERSION 120
#define CL_USE_DEPRECATED_OPENCL_1_1_APIS
#include <CL/cl.h>
#include <stdalign.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define OK(x) do { cl_int s_ = (x); if (s_) { printf("ERROR line %d: %d\n", __LINE__, s_); exit(2); } } while (0)
enum { BYTES = 192, AREA = 8192, SENTINEL = 0xA5 };

static const alignas(4096) unsigned char rodata_area[AREA] = {[0 ... AREA - 1] = SENTINEL};
static alignas(4096) unsigned char data_area[AREA] = {[0 ... AREA - 1] = SENTINEL};
static alignas(4096) unsigned char bss_area[AREA];

/* The /proc/self/maps permissions and path holding an address. */
static void mapping(const void *address, char *out, size_t capacity)
{
    FILE *maps = fopen("/proc/self/maps", "r");
    char line[512];
    snprintf(out, capacity, "unmapped");
    while (maps && fgets(line, sizeof line, maps)) {
        uintptr_t low, high;
        char perms[5], path[400] = "(anonymous)";
        if (sscanf(line, "%lx-%lx %4s %*s %*s %*s %399s", &low, &high, perms, path) >= 3 &&
            (uintptr_t)address >= low && (uintptr_t)address < high) {
            snprintf(out, capacity, "%s %s", perms, path);
            break;
        }
    }
    if (maps) fclose(maps);
}

static const unsigned char *source(const char *storage, size_t offset, unsigned char *stack_area)
{
    if (!strcmp(storage, "rodata")) return rodata_area + offset;
    if (!strcmp(storage, "data")) return data_area + offset;
    unsigned char *area = NULL;
    if (!strcmp(storage, "bss")) area = bss_area;
    else if (!strcmp(storage, "stack")) area = stack_area;
    else if (!strcmp(storage, "heap")) area = aligned_alloc(4096, AREA);
    else if (!strncmp(storage, "anon_", 5) || !strncmp(storage, "file_", 5)) {
        area = mmap(NULL, AREA, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (area == MAP_FAILED) exit(2);
    }
    if (!area) exit(2);
    memset(area, SENTINEL, AREA);
    const int execute = strstr(storage, "x") ? PROT_EXEC : 0;
    if (!strncmp(storage, "anon_", 5)) {
        const int write_access = !strncmp(storage + 5, "rw", 2) ? PROT_WRITE : 0;
        if (mprotect(area, AREA, PROT_READ | write_access | execute)) exit(2);
    } else if (!strncmp(storage, "file_", 5)) {
        char name[] = "/tmp/opencl019-image-XXXXXX";
        int file = mkstemp(name);
        if (file < 0 || write(file, area, AREA) != AREA || unlink(name)) exit(2);
        area = mmap(NULL, AREA, PROT_READ | execute, MAP_PRIVATE, file, 0);
        if (area == MAP_FAILED) exit(2);
    }
    return area + offset;
}

int main(int argc, char **argv)
{
    if (argc < 3) {
        fprintf(stderr, "usage: %s STORAGE OFFSET [poison|-] [DEVICE-INDEX]\n", argv[0]);
        return 2;
    }
    const char *storage = argv[1];
    const size_t offset = strtoul(argv[2], NULL, 10);
    const int poison = argc > 3 && !strcmp(argv[3], "poison");
    const cl_uint index = argc > 4 ? (cl_uint)strtoul(argv[4], NULL, 10) : 1;
    alignas(4096) unsigned char stack_area[AREA];
    if (offset > AREA - BYTES || !index || index > 8) return 2;

    cl_platform_id p; cl_device_id devices[8]; cl_uint count; cl_int e;
    OK(clGetPlatformIDs(1, &p, NULL));
    OK(clGetDeviceIDs(p, CL_DEVICE_TYPE_ALL, 8, devices, &count));
    if (index > count) return 2;
    const cl_device_id d = devices[index - 1];
    char device[128], driver[128];
    OK(clGetDeviceInfo(d, CL_DEVICE_NAME, sizeof device, device, NULL));
    OK(clGetDeviceInfo(d, CL_DRIVER_VERSION, sizeof driver, driver, NULL));
    const cl_context_properties properties[] = {CL_CONTEXT_PLATFORM, (cl_context_properties)p, 0};
    cl_context c = clCreateContext(properties, 1, &d, NULL, NULL, &e); OK(e);
    cl_command_queue q = clCreateCommandQueue(c, d, 0, &e); OK(e);
    const cl_image_format f = {CL_RGBA, CL_UNSIGNED_INT8};
    const cl_image_desc desc = {.image_type = CL_MEM_OBJECT_IMAGE2D, .image_width = 8, .image_height = 6};
    cl_mem image = clCreateImage(c, CL_MEM_WRITE_ONLY, &f, &desc, NULL, &e); OK(e);
    const size_t origin[3] = {0, 0, 0}, region[3] = {8, 6, 1};
    unsigned char actual[BYTES];
    if (poison) {
        unsigned char *filler = malloc(BYTES);
        if (!filler) return 2;
        memset(filler, 0x3C, BYTES);
        OK(clEnqueueWriteImage(q, image, CL_TRUE, origin, region, 32, 0, filler, 0, NULL, NULL));
        OK(clEnqueueReadImage(q, image, CL_TRUE, origin, region, 32, 0, actual, 0, NULL, NULL));
        for (int i = 0; i < BYTES; ++i)
            if (actual[i] != 0x3C) { printf("ERROR poison readback at %d\n", i); return 2; }
        free(filler);
    }
    const unsigned char *host = source(storage, offset, stack_area);
    char map[512];
    mapping(host, map, sizeof map);
    memset(actual, 0, sizeof actual);
    OK(clEnqueueWriteImage(q, image, CL_TRUE, origin, region, 32, 0, host, 0, NULL, NULL));
    OK(clEnqueueReadImage(q, image, CL_TRUE, origin, region, 32, 0, actual, 0, NULL, NULL));
    int wrong = 0, first = -1, intact = 1;
    for (int i = 0; i < BYTES; ++i) {
        intact &= host[i] == SENTINEL;
        if (actual[i] != SENTINEL) { ++wrong; if (first < 0) first = i; }
    }
    printf("%s %s offset=%zu%s device=%s driver=%s map=[%s] source_intact=%d wrong=%d/192 first=%d\n",
           wrong ? "FAIL" : "PASS", storage, offset, poison ? " poison" : "", device, driver, map, intact, wrong, first);
    if (wrong)
        for (int row = 0; row < 6; ++row) {
            printf("  row %d:", row);
            for (int i = 0; i < 32; ++i) printf("%s%02x", i % 4 ? "" : " ", actual[row * 32 + i]);
            printf("\n");
        }
    return wrong ? 1 : 0;
}
