/*
 * x86-64 guest check for qemu-user patch 1000 on a host whose address space
 * ends below the guest's 2^47 (omacom/omarchy-pkgs#3602, Greptile's P1). An
 * x86-64 host stands in for a 39- or 42-bit arm64 one with -B: guest_base
 * 0x7f8000000000 leaves the guest its lowest 512 GiB (2^39), 0x7c0000000000
 * its lowest 4 TiB (2^42). Compare with stock QEMU under the same -B, which
 * places mappings the same way. Build static on x86-64: cc -O2 -static.
 * Exit status is the failure count.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/mman.h>
static int fails;
static void *anon(void *hint, size_t len, int extra) {
    return mmap(hint, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | extra, -1, 0);
}
int main(void) {
    void *p, *first = NULL, *last = NULL;
    int i, ok = 0;
    for (i = 0; i < 200; i++) {
        p = anon(NULL, 1 << 20, 0);
        if (p == MAP_FAILED) { printf("FAIL 1MiB #%d: %s\n", i, strerror(errno)); fails++; break; }
        memset(p, 1, 4096); if (!first) first = p; last = p; ok++;
    }
    printf("%s 200 x 1 MiB: %d mapped, %p .. %p\n", ok == 200 ? "PASS" : "FAIL", ok, first, last);
    p = anon(NULL, 64UL << 30, MAP_NORESERVE);
    printf("%s 64 GiB NORESERVE: %p %s\n", p != MAP_FAILED ? "PASS" : "FAIL", p, p == MAP_FAILED ? strerror(errno) : "");
    if (p == MAP_FAILED) fails++; else munmap(p, 64UL << 30);
    p = anon(first, 1 << 20, 0);  /* a hint that is taken */
    printf("%s taken hint: %p %s\n", p != MAP_FAILED ? "PASS" : "FAIL", p, p == MAP_FAILED ? strerror(errno) : "");
    if (p == MAP_FAILED) fails++;
    void *m = malloc(256 << 20);
    printf("%s malloc 256 MiB: %p\n", m ? "PASS" : "FAIL", m); if (!m) fails++;
    return fails;
}
