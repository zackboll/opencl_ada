/* SPDX-License-Identifier: Apache-2.0 */
/* Observe real glibc calls from the Ada resolver (never wrap OpenCL calls). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void *__real_dlopen(const char *, int);
void *__real_dlsym(void *, const char *);
int __real_dlclose(void *);

static const char *mode;
static pthread_barrier_t overlap;
static atomic_uint attempts, acquired, lookups, found, released;
static _Thread_local void *held;
static _Thread_local int looked_up;

static void check(int ok, const char *reason)
{
    if (!ok) { fprintf(stderr, "resolver probe: %s\n", reason); abort(); }
}

static int is(const char *value) { return mode && !strcmp(mode, value); }

static void __attribute__((constructor)) setup_probe(void)
{
    mode = getenv("OPENCL_TEST_RESOLVER");
    check(is("legacy") || is("modern") || is("computation") || is("recovery") || is("concurrent"), "unknown mode");
    if (is("concurrent")) check(!pthread_barrier_init(&overlap, NULL, 2), "barrier initialization");
}

static void __attribute__((destructor)) verify_probe(void)
{
    unsigned n = is("legacy") ? 1 : is("concurrent") ? 2 : is("computation") ? 0 : 3;
    unsigned live = n - is("recovery");
    unsigned hits = is("legacy") ? 0 : live - is("recovery");
    check(attempts == n && acquired == live && lookups == live && found == hits && released == live && !held,
          "unbalanced temporary loader reference ledger or incorrect lookup count");
    if (is("concurrent")) check(!pthread_barrier_destroy(&overlap), "barrier teardown");
    printf("PASS: resolver %s ledger: attempts=%u acquired=%u lookups=%u found=%u released=%u\n",
           mode, n, live, live, hits, live);
}

void *__wrap_dlopen(const char *soname, int flags)
{
    check(!is("computation"), "lookup during Legacy-only computation");
    check(soname && !strcmp(soname, "libOpenCL.so.1"), "incorrect loader SONAME");
    check(flags == (RTLD_NOLOAD | RTLD_LAZY), "incorrect loader lookup flags");
    check(!held, "unbalanced temporary loader reference before next open");
    unsigned ordinal = atomic_fetch_add(&attempts, 1);
    if (is("recovery") && ordinal == 0) return NULL;
    held = __real_dlopen(soname, flags);
    check(held != NULL, "expected the linked fixture to be resident");
    ++acquired;
    looked_up = 0;
    return held;
}

void *__wrap_dlsym(void *handle, const char *name)
{
    check(held && handle == held && !looked_up, "lookup outside the acquired loader handle");
    check(name && !strcmp(name, "clCreateCommandQueueWithProperties"), "incorrect optional symbol name");
    looked_up = 1;
    unsigned ordinal = atomic_fetch_add(&lookups, 1);
    if (is("concurrent")) {
        /* Both threads must hold a real temporary reference simultaneously. */
        int rc = pthread_barrier_wait(&overlap);
        check(rc == 0 || rc == PTHREAD_BARRIER_SERIAL_THREAD, "lookup rendezvous");
    }
    if (is("recovery") && ordinal == 0) return NULL;
    void *address = __real_dlsym(handle, name);
    if (address) ++found;
    return address;
}

int __wrap_dlclose(void *handle)
{
    check(held && handle == held && looked_up, "close without a matching loader reference and lookup");
    int rc = __real_dlclose(handle);
    check(rc == 0, "glibc failed to balance the temporary loader reference");
    held = NULL;
    ++released;
    return rc;
}