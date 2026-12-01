/*
 * x86-64 guest checks for the two review findings on qemu-user's Linux AIO
 * passthrough (omacom/omarchy-pkgs#3603). Build static on x86-64:
 * cc -O2 -static -pthread. Usage: aiorace HOSTADDR|-  (as aiotest).
 *
 * iocb-swap: a guest thread flips a submitted iocb's buffer between a good
 *   buffer and QEMU's own memory while another submits it. The host kernel
 *   must only ever write the good buffer.
 * retry-fd-reuse: a read whose buffer QEMU write-protects again (code on its
 *   page) fails with EFAULT in the kernel and is retried when collected. The
 *   guest has meanwhile closed its descriptor and opened another file under
 *   the same number. The retry must read the submitted file, not the new one.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/aio_abi.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static aio_context_t ctx;
static int failures;
static struct iocb swap_cb;
static volatile int stop;
static uintptr_t good_addr, host_addr;

static long submit1(struct iocb *cb)
{
    struct iocb *l[1] = { cb };
    long r = syscall(SYS_io_submit, ctx, 1, l);
    return r < 0 ? -errno : r;
}

static long reap1(struct io_event *ev)
{
    struct timespec ts = { 5, 0 };
    long r = syscall(SYS_io_getevents, ctx, 1, 1, ev, &ts);
    return r < 0 ? -errno : r;
}

static void *flipper(void *arg)
{
    (void)arg;
    while (!stop) {
        __atomic_store_n(&swap_cb.aio_buf, host_addr, __ATOMIC_RELAXED);
        __atomic_store_n(&swap_cb.aio_buf, good_addr, __ATOMIC_RELAXED);
    }
    return NULL;
}

static void iocb_swap(int fd)
{
    static char buf[64];
    pthread_t t;
    long i, ok = 0, efault = 0, wrong = 0, other = 0;
    struct io_event ev;

    good_addr = (uintptr_t)buf;
    memset(&swap_cb, 0, sizeof(swap_cb));
    swap_cb.aio_lio_opcode = IOCB_CMD_PREAD;
    swap_cb.aio_fildes = fd;
    swap_cb.aio_buf = good_addr;
    swap_cb.aio_nbytes = sizeof(buf);
    pthread_create(&t, NULL, flipper, NULL);
    for (i = 0; i < 200000; i++) {
        long r;

        memset(buf, 0, sizeof(buf));
        r = submit1(&swap_cb);
        if (r == -EFAULT) {
            efault++;
            continue;
        }
        if (r != 1 || reap1(&ev) != 1) {
            other++;
            continue;
        }
        if (ev.res == -EFAULT) {
            efault++;
        } else if (ev.res == 64 && memcmp(buf, "abcdefghij", 10) == 0) {
            ok++;
        } else {
            /* res says done, yet the good buffer is empty: written elsewhere */
            wrong++;
        }
    }
    stop = 1;
    pthread_join(t, NULL);
    printf("%s iocb-swap                  ok=%ld efault=%ld wrong=%ld other=%ld\n",
           wrong || other ? "FAIL" : "PASS", ok, efault, wrong, other);
    failures += wrong || other;
}

static int pipe_r, pipe_w;
static unsigned char *page;
static struct iocb pipe_cb;
static volatile long submit_ret = 1000;

static void *pipe_submitter(void *arg)
{
    (void)arg;
    submit_ret = submit1(&pipe_cb);  /* blocks in the kernel until data */
    return NULL;
}

static void retry_fd_reuse(void)
{
    int (*fn)(void);
    int pfd[2], other, i;
    pthread_t t;
    struct io_event ev;
    long r;
    struct timespec pause = { 0, 200 * 1000 * 1000 };

    page = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC,
                MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    fn = (int (*)(void))page;
    memcpy(page, "\xb8\x07\x00\x00\x00\xc3", 6); /* mov $7, %eax; ret */
    fn();
    if (pipe(pfd)) {
        perror("pipe");
        exit(100);
    }
    pipe_r = pfd[0];
    pipe_w = pfd[1];
    memset(&pipe_cb, 0, sizeof(pipe_cb));
    pipe_cb.aio_lio_opcode = IOCB_CMD_PREAD;
    pipe_cb.aio_fildes = pipe_r;
    pipe_cb.aio_buf = (uintptr_t)(page + 2048);
    pipe_cb.aio_nbytes = 16;
    pthread_create(&t, NULL, pipe_submitter, NULL);
    nanosleep(&pause, NULL);
    /* Change and run the code: QEMU translates it again and protects the page. */
    page[1] = 0x09;
    fn();
    /* Another file under the pipe's number. */
    close(pipe_r);
    other = open("/proc/self/cmdline", O_RDONLY);
    if (write(pipe_w, "PIPE-DATA-0123456", 16) != 16) {
        perror("write");
    }
    pthread_join(t, NULL);
    r = submit_ret == 1 ? reap1(&ev) : submit_ret;
    i = r == 1 && ev.res == 16 && memcmp(page + 2048, "PIPE-DATA-012345", 16) == 0;
    printf("%s retry-fd-reuse             fd=%d other=%d submit=%ld res=%lld data=%.16s\n",
           i ? "PASS" : "FAIL", pipe_r, other, submit_ret, r == 1 ? ev.res : r,
           (char *)page + 2048);
    failures += !i;
    close(other);
}

int main(int argc, char **argv)
{
    char path[] = "/tmp/aiorace-XXXXXX", line[64] = "";
    int fd = mkstemp(path);
    const char *arg = argc > 1 ? argv[1] : "";

    setvbuf(stdout, NULL, _IONBF, 0);
    unlink(path);
    if (write(fd, "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijkl", 64) != 64) {
        return 100;
    }
    if (syscall(SYS_io_setup, 64, &ctx) != 0) {
        printf("FAIL io_setup errno=%d\n", errno);
        return 1;
    }
    if (strcmp(arg, "-") == 0) {
        printf("waiting for HOSTADDR on stdin\n");
        fflush(stdout);
        if (!fgets(line, sizeof(line), stdin)) {
            line[0] = 0;
        }
        arg = line;
    }
    host_addr = strtoull(arg, NULL, 16);
    retry_fd_reuse();
    if (host_addr) {
        iocb_swap(fd);
    } else {
        printf("SKIP iocb-swap (no HOSTADDR)\n");
    }
    return failures;
}
