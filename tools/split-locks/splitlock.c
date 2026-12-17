/* Split-lock stress test for kernel patch 0020 (unaligned atomic emulation).
 *
 * Threads add to a counter that crosses a 16-byte boundary, with locked
 * add, CAS and paired CAS, and the total must come out exact. The arm64
 * build turns the kernel emulation on itself (PR_ARM64_SET_UNALIGN_ATOMIC);
 * the x86-64 build uses lock-prefixed instructions and is run under FEX.
 *
 *   arm64:  gcc -O2 -march=armv8.1-a -pthread -static -o splitlock splitlock.c
 *   x86-64: gcc -O2 -pthread -static -o splitlock-x86_64 splitlock.c
 *
 * See README.md for the modes and how to read the output. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <time.h>
#include <unistd.h>

#if defined(__aarch64__)
#include <sys/auxv.h>
#ifndef HWCAP_ATOMICS
#define HWCAP_ATOMICS (1 << 8)
#endif
#define PR_ARM64_SET_UNALIGN_ATOMIC 0x46455849
#define PR_ARM64_UNALIGN_ATOMIC_EMULATE (1UL << 0)
#define PR_ARM64_UNALIGN_ATOMIC_STRICT_SPLIT_LOCKS (1UL << 2)

static inline void op_add32(void *p, uint32_t v)
{
	uint32_t old;
	asm volatile("ldaddal %w2, %w0, [%1]" : "=&r"(old) : "r"(p), "r"(v) : "memory");
}

static inline void op_add64(void *p, uint64_t v)
{
	uint64_t old;
	asm volatile("ldaddal %2, %0, [%1]" : "=&r"(old) : "r"(p), "r"(v) : "memory");
}

static inline uint32_t op_cas32(void *p, uint32_t exp, uint32_t nv)
{
	asm volatile("casal %w0, %w2, [%1]" : "+&r"(exp) : "r"(p), "r"(nv) : "memory");
	return exp;
}

static inline uint64_t op_cas64(void *p, uint64_t exp, uint64_t nv)
{
	asm volatile("casal %0, %2, [%1]" : "+&r"(exp) : "r"(p), "r"(nv) : "memory");
	return exp;
}

/* A 64-bit value as a pair of 32-bit words: CASPAL's 32-bit form. */
static inline uint64_t op_casp(void *p, uint64_t exp, uint64_t nv)
{
	register uint64_t s0 asm("x4") = (uint32_t)exp, s1 asm("x5") = exp >> 32;
	register uint64_t t0 asm("x6") = (uint32_t)nv, t1 asm("x7") = nv >> 32;

	asm volatile("caspal %w0, %w1, %w2, %w3, [%4]"
		     : "+&r"(s0), "+&r"(s1) : "r"(t0), "r"(t1), "r"(p) : "memory");
	return s1 << 32 | (uint32_t)s0;
}
#elif defined(__x86_64__)
static inline void op_add32(void *p, uint32_t v)
{
	asm volatile("lock addl %1, %0" : "+m"(*(uint32_t *)p) : "r"(v) : "memory", "cc");
}

static inline void op_add64(void *p, uint64_t v)
{
	asm volatile("lock addq %1, %0" : "+m"(*(uint64_t *)p) : "r"(v) : "memory", "cc");
}

static inline uint32_t op_cas32(void *p, uint32_t exp, uint32_t nv)
{
	asm volatile("lock cmpxchgl %2, %1" : "+a"(exp), "+m"(*(uint32_t *)p) : "r"(nv) : "memory", "cc");
	return exp;
}

static inline uint64_t op_cas64(void *p, uint64_t exp, uint64_t nv)
{
	asm volatile("lock cmpxchgq %2, %1" : "+a"(exp), "+m"(*(uint64_t *)p) : "r"(nv) : "memory", "cc");
	return exp;
}

static inline uint64_t op_casp(void *p, uint64_t exp, uint64_t nv)
{
	uint32_t lo = exp, hi = exp >> 32;

	asm volatile("lock cmpxchg8b %0"
		     : "+m"(*(uint64_t *)p), "+a"(lo), "+d"(hi)
		     : "b"((uint32_t)nv), "c"((uint32_t)(nv >> 32)) : "memory", "cc");
	return (uint64_t)hi << 32 | lo;
}
#else
#error "arm64 or x86-64 only"
#endif

enum op { ADD32, ADD64, CAS32, CAS64, CASP, NOPS };
static const char *op_name[NOPS] = { "add32", "add64", "cas32", "cas64", "casp64" };
static const int op_size[NOPS] = { 4, 8, 4, 8, 8 };

enum place { LINE, PAGE, ALIGNED };
static const char *place_name[] = { "line", "page", "aligned" };

enum mode { PLAIN, EVICT, WP };
static const char *mode_name[] = { "plain", "evict", "wp" };

static int nthreads = 4, strict = 1;
static long iters = 100000;
static long pagesz;
static char *region;			/* two pages of a shared memfd */

static atomic_int running, writable = 1, wp_active;
static atomic_long segvs;
static pthread_barrier_t start;

struct job { enum op op; char *p; uint64_t max_ns; long slow; };

/* One in each half of the split, so a half stored twice shows in the total. */
static uint64_t addend(enum op op)
{
	return op_size[op] == 4 ? 0x00010001u : 0x0000000100000001ull;
}

static uint64_t now_ns(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (uint64_t)ts.tv_sec * 1000000000u + ts.tv_nsec;
}

static uint64_t load(const char *p, int size)
{
	uint64_t v = 0;

	memcpy(&v, p, size);
	return v;
}

#if defined(__aarch64__)
static void enable_emulation(void)
{
	unsigned long flags = PR_ARM64_UNALIGN_ATOMIC_EMULATE |
			      (strict ? PR_ARM64_UNALIGN_ATOMIC_STRICT_SPLIT_LOCKS : 0);

	if (prctl(PR_ARM64_SET_UNALIGN_ATOMIC, flags, 0, 0, 0)) {
		fprintf(stderr, "SKIP: PR_ARM64_SET_UNALIGN_ATOMIC: %s (kernel without patch 0020)\n",
			strerror(errno));
		exit(77);
	}
}
#endif

static void one_op(enum op op, char *p)
{
	uint64_t a = addend(op), cur;

	switch (op) {
	case ADD32: op_add32(p, a); return;
	case ADD64: op_add64(p, a); return;
	case CAS32:
		for (cur = load(p, 4);;) {
			uint32_t got = op_cas32(p, cur, cur + a);
			if (got == (uint32_t)cur)
				return;
			cur = got;
		}
	case CAS64:
		for (cur = load(p, 8);;) {
			uint64_t got = op_cas64(p, cur, cur + a);
			if (got == cur)
				return;
			cur = got;
		}
	case CASP:
		for (cur = load(p, 8);;) {
			uint64_t got = op_casp(p, cur, cur + a);
			if (got == cur)
				return;
			cur = got;
		}
	default:
		abort();
	}
}

static void *worker(void *arg)
{
	struct job *j = arg;

	pthread_barrier_wait(&start);
	for (long i = 0; i < iters; i++) {
		uint64_t t0 = now_ns();
		one_op(j->op, j->p);
		uint64_t dt = now_ns() - t0;
		if (dt > j->max_ns)
			j->max_ns = dt;
		if (dt > 1000000)
			j->slow++;
	}
	return NULL;
}

static void spin_ns(uint64_t ns)
{
	uint64_t end = now_ns() + ns;

	while (now_ns() < end)
		;
}

/* Drops the counter's page table entries so the next access faults; the memfd keeps the data. */
static void *evicter(void *arg)
{
	(void)arg;
	while (atomic_load(&running)) {
		madvise(region, 2 * pagesz, MADV_DONTNEED);
		spin_ns(20000);
	}
	return NULL;
}

/* Write-protects the first page, which holds the half of a page-crossing counter stored last. */
static void *protecter(void *arg)
{
	(void)arg;
	while (atomic_load(&running)) {
		atomic_store(&writable, 0);
		mprotect(region, pagesz, PROT_READ);
		spin_ns(10000);
		mprotect(region, pagesz, PROT_READ | PROT_WRITE);
		atomic_store(&writable, 1);
		spin_ns(100000);
	}
	return NULL;
}

/* A write to the protected page: wait until it is writable again and rerun the instruction. */
static void on_segv(int sig, siginfo_t *si, void *uc)
{
	char *a = si->si_addr;

	(void)uc;
	if (atomic_load(&wp_active) && a >= region && a < region + 2 * pagesz) {
		atomic_fetch_add(&segvs, 1);
		while (!atomic_load(&writable))
			sched_yield();
		return;
	}
	signal(sig, SIG_DFL);
}

static char *place_counter(enum place pl, enum op op)
{
	switch (pl) {
	case LINE: return region + 64 + 16 - op_size[op] / 2;	/* crosses 16 bytes, not the line */
	case PAGE: return region + pagesz - op_size[op] / 2;	/* crosses the page */
	default:   return region + 64;
	}
}

static int run(enum op op, enum place pl, enum mode md)
{
	pthread_t tid[64], helper;
	struct job jobs[64];
	char *p = place_counter(pl, op);
	int size = op_size[op];
	uint64_t mask = size == 4 ? 0xffffffffu : ~0ull;
	uint64_t want = (uint64_t)nthreads * (uint64_t)iters * addend(op) & mask;
	uint64_t max_ns = 0, t0, t1, got;
	long slow = 0;
	int pass;

	memset(region, 0, 2 * pagesz);
	atomic_store(&segvs, 0);
	atomic_store(&running, 1);
	atomic_store(&wp_active, md == WP);
	pthread_barrier_init(&start, NULL, nthreads + 1);
	for (int i = 0; i < nthreads; i++) {
		jobs[i] = (struct job){ .op = op, .p = p };
		pthread_create(&tid[i], NULL, worker, &jobs[i]);
	}
	if (md == EVICT)
		pthread_create(&helper, NULL, evicter, NULL);
	else if (md == WP)
		pthread_create(&helper, NULL, protecter, NULL);
	pthread_barrier_wait(&start);
	t0 = now_ns();
	for (int i = 0; i < nthreads; i++) {
		pthread_join(tid[i], NULL);
		if (jobs[i].max_ns > max_ns)
			max_ns = jobs[i].max_ns;
		slow += jobs[i].slow;
	}
	t1 = now_ns();
	atomic_store(&running, 0);
	if (md != PLAIN)
		pthread_join(helper, NULL);
	atomic_store(&wp_active, 0);
	pthread_barrier_destroy(&start);

	got = load(p, size);
	pass = got == want;
	printf("%-7s %-6s %-5s %dx%ld  %s  got %#llx want %#llx  %.1f ms  max %.3f ms  >1ms %ld",
	       place_name[pl], op_name[op], mode_name[md], nthreads, iters,
	       pass ? "PASS" : strict ? "FAIL" : "TORN", (unsigned long long)got,
	       (unsigned long long)want, (t1 - t0) / 1e6, max_ns / 1e6, slow);
	if (md == WP)
		printf("  segv %ld", atomic_load(&segvs));
	if (!pass && got > want)
		printf("  (%llu high)", (unsigned long long)(got - want));
	putchar('\n');
	fflush(stdout);
	return pass || !strict;
}

static void usage(const char *argv0)
{
	fprintf(stderr,
		"usage: %s [-t threads] [-n iterations] [-p line,page,aligned] [-m plain,evict,wp]\n"
		"          [-o add32,add64,cas32,cas64,casp64] [-N]\n"
		"  -N  arm64: emulate without strict split locks (totals may tear; not a failure)\n",
		argv0);
	exit(2);
}

static int listed(const char *list, const char *name)
{
	size_t n = strlen(name);

	for (const char *s = list; (s = strstr(s, name)); s += n)
		if ((s == list || s[-1] == ',') && (s[n] == ',' || s[n] == 0))
			return 1;
	return 0;
}

int main(int argc, char **argv)
{
	const char *places = "line,page", *modes = "plain,evict,wp", *ops = "add32,add64,cas32,cas64,casp64";
	struct sigaction sa = { .sa_sigaction = on_segv, .sa_flags = SA_SIGINFO };
	int c, ok = 1, fd;

	while ((c = getopt(argc, argv, "t:n:p:m:o:N")) != -1) {
		switch (c) {
		case 't': nthreads = atoi(optarg); break;
		case 'n': iters = atol(optarg); break;
		case 'p': places = optarg; break;
		case 'm': modes = optarg; break;
		case 'o': ops = optarg; break;
		case 'N': strict = 0; break;
		default: usage(argv[0]);
		}
	}
	if (nthreads < 1 || nthreads > 64 || iters < 1)
		usage(argv[0]);

#if defined(__aarch64__)
	if (!(getauxval(AT_HWCAP) & HWCAP_ATOMICS)) {
		fprintf(stderr, "SKIP: no LSE atomics; on this CPU they trap as undefined (patch 0025), not here\n");
		return 77;
	}
	/* The flags are per thread; the workers inherit them. */
	if (strcmp(places, "aligned"))
		enable_emulation();
	printf("arm64, strict split locks %s\n", strict ? "on" : "off");
#else
	printf("x86-64 (under FEX, set FEX_STRICTINPROCESSSPLITLOCKS=1 for exact totals)\n");
#endif

	pagesz = sysconf(_SC_PAGESIZE);
	fd = memfd_create("splitlock", 0);
	if (fd < 0 || ftruncate(fd, 2 * pagesz)) {
		perror("memfd");
		return 1;
	}
	region = mmap(NULL, 2 * pagesz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (region == MAP_FAILED) {
		perror("mmap");
		return 1;
	}
	sigaction(SIGSEGV, &sa, NULL);

	for (enum place pl = LINE; pl <= ALIGNED; pl++) {
		if (!listed(places, place_name[pl]))
			continue;
		for (enum mode md = PLAIN; md <= WP; md++) {
			/* Only a page-crossing counter has a half the protected page can stop. */
			if (!listed(modes, mode_name[md]) || (md == WP && pl == LINE))
				continue;
			for (enum op op = ADD32; op < NOPS; op++)
				if (listed(ops, op_name[op]))
					ok &= run(op, pl, md);
		}
	}
	printf("%s\n", ok ? "ALL PASS" : "FAILED");
	return ok ? 0 : 1;
}
