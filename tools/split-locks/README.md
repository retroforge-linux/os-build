# Split-lock stress test (kernel patch 0020)

`splitlock.c` exercises the kernel's unaligned-atomic emulation (`kernel/patches/0020`) where it is
weakest: an atomic whose bytes cross a 16-byte boundary, which the kernel emulates as two halves.
Threads add to one counter and the total must come out exact.

- **Placements** (`-p`): `line` crosses 16 bytes inside one cache line, `page` crosses a page,
  `aligned` never traps. `aligned` is a control run that checks the harness itself on any arm64 or
  x86-64 machine.
- **Ops** (`-o`): `add32`/`add64` (LDADDAL; x86 `lock add`), `cas32`/`cas64` (CASAL;
  `lock cmpxchg`, in a retry loop), `casp64` (the 32-bit CASPAL pair; `lock cmpxchg8b`). Each adds
  one to both halves (0x00010001, 0x100000001), so a half applied twice shows in the total.
- **Modes** (`-m`):
  - `plain`.
  - `evict`: a thread drops the counter's page table entries (`MADV_DONTNEED` on a memfd) every
    20 µs, so the emulation hits page faults. With the split lock held, 0020 now fails those fast
    and resolves them after dropping the lock; `max` shows whether other threads stalled behind one.
  - `wp` (page placement only): a thread write-protects the page holding the half stored last,
    10 µs out of every 110 µs. The SIGSEGV handler waits for the page and returns, so the
    instruction runs again. Before the fix a rerun after a half store applied that half twice and
    the total came out high by multiples of 0x10000 (32-bit) or 0x100000000 (64-bit).

## Build

```sh
# arm64, on the device or any arm64 Linux
gcc -O2 -march=armv8.1-a -pthread -static -o splitlock splitlock.c
# x86-64, on any x86-64 Linux (e.g. the build box's retroforge-build container), for FEX
gcc -O2 -pthread -static -o splitlock-x86_64 splitlock.c
```

## Run

On a board with LSE atomics: any but the SM6115. There the arm64 build exits 77, because LSE
instructions trap as undefined (patch 0025) and never reach 0020.

```sh
./splitlock            # 4 threads x 100000 ops per case, strict split locks
./splitlock -N         # without strict split locks: totals may tear (TORN, not a failure)
FEX_STRICTINPROCESSSPLITLOCKS=1 ~/.local/share/Steam/steamapps/common/FEX-Emu/usr/bin/FEX ./splitlock-x86_64
```

The arm64 build is the direct kernel test: it turns the emulation on itself
(`PR_ARM64_SET_UNALIGN_ATOMIC`, strict split locks unless `-N`) and exits 77 on a kernel without
0020. Under FEX the same work runs as FEX's JIT output. FEX makes that prctl at start
(`strace -f -e trace=prctl` shows `prctl(0x46455849, ...) = 0`); if it fails, FEX handles split
atomics itself and the run does not test the kernel. Without `FEX_STRICTINPROCESSSPLITLOCKS=1` the
totals can tear.

`-t` sets the threads (up to 64), `-n` the ops per thread. Exit status: 0 all exact, 1 a total was
wrong, 77 skipped.

## Reading a line

```
page    add32  wp    4x100000  PASS  got 0x1a861a80 want 0x1a861a80  312.0 ms  max 0.410 ms  >1ms 0  segv 1234
```

- The time covers all threads' ops. For comparison, armada (41a7dbda) measured four threads making
  80,000 split increments on the AYN Thor at 57-59 ms with the mutex and 489-490 ms with the
  semaphore.
- `max` is the longest single op and `>1ms` how many took over 1 ms. `evict` is where faults taken
  under the semaphore showed: armada saw other threads stall up to 17 ms, 0.24 ms after the fix.
- `segv` counts the SIGSEGVs the `wp` handler took.
- `(N high)` after a FAIL is how far over the total is.

Checked off-device on 2026-12-17: the arm64 control run (`-p aligned`) in arm64 Docker, and every
case of the x86-64 build natively on the build box (a Ryzen 5800X, where split locks are atomic in
hardware). Not yet run against 0020 on a device.
