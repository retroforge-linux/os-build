# LSE atomics on ARMv8.0 CPUs

Valve's arm64 Steam client (and anything else built for ARMv8.1+ without outline atomics) issues
LSE atomics unconditionally. The SM6115's Cortex-A73/A53 (every ARMv8.0, A53/A73-class SoC) has none, so
such a binary dies with SIGILL on its first atomic. The fix is `kernel/patches/0025`
(`CONFIG_ARM64_LSE_EMULATION`); these are the tools around it. See `docs/steam-arm64.md`.

`kernel/patches/0026` stops a site trapping: after emulating it, the kernel rewrites the
instruction into a B to a native LDXR/STXR stub in an `[lse_stubs]` mapping (LDAPR into LDAR), so
a trap's ~280 ns (A73) / ~490 ns (A53) becomes a few instructions. The mapping goes in free space
within branch reach, or, where there is none (Valve's FEX reserves all of it), in the PROT_NONE
padding between two segments of the site's own ELF file. `kernel/patches/0027` waits for a site's
4th emulation (`/proc/sys/abi/lse_patch_after`, 1-255; 1 patches at the first, as 0026 alone
does): a patch costs ~32 µs and a private copy of the site's text page, and 37% of the sites
Proton's wineboot emulated ran once (MANGMI Air X, 2026-11-21). 0027 also has each process
remember the arenas its stubs went into last, so a site near one skips the search for a slot.
`/proc/sys/abi/lse_patch` (1) turns patching off; `abi/lse_patched` counts patched sites and
`abi/lse_patch_failed` attempts that could not patch. Sites in JIT code and SP-based forms keep
trapping.

A signal never shows a stub. The kernel first takes a thread stopped in one back to the site, or, once
the store went through, on past it (`lse_stub_leave` in `lse_stub.h`), so a handler, a debugger or a
core dump sees what it would with the one instruction the site had. Wine needs that: under ARM64EC it
took a thread stopped in a stub for one in x86 code, and FEX ran the stub as x86, which ended Hades
within a minute (MANGMI Air X, 2026-12-22). `abi/lse_stub_signals` counts them. A debugger's single
steps still go through the stub.

- **`lsetest.c`** — checks an LSE implementation: every LDADD/LDCLR/LDEOR/LDSET/LD{S,U}{MAX,MIN},
  SWP, CAS, CASP form at every size and ordering, over edge values, against a C reference
  (55,288 checks), plus 4-thread contended LDADDAL and CAS-lock counters that must come out exact,
  alone and under a storm of signals, and an atomic on a page that turns read-only or inaccessible.
  No signal handler may see an address in an `[lse_stubs]` mapping: on the Air X about half of them did
  before the kernel took threads out of the stubs, and none of 1.2 million after (2026-12-22).
  On native LSE hardware it passes; on an ARMv8.0 kernel without 0025 it dies with SIGILL; with
  0025 (or the shim below) it must pass.

  ```sh
  gcc -O2 -march=armv8.1-a -pthread -static -o lsetest lsetest.c
  ```

- **`lse_shim.c`** — the userspace twin of 0025, for a kernel without it: an `LD_PRELOAD` SIGILL
  handler with the same decoder and LDXR/STXR loops. It keeps itself first for SIGILL (interposes
  `sigaction`/`signal`, chains to the application's handler) and never lets a thread block SIGILL
  (a CPU-raised SIGILL in a thread that blocks it is fatal; libpulse starts its threads that way).
  `RETROFORGE_LSE_STATS=1` prints the emulation count per process. Slower than the kernel path
  (0.86 us per emulated atomic on an A73, measured) and per-process only; a stopgap.

  ```sh
  gcc -O2 -march=armv8-a -fPIC -shared -o lse_shim.so lse_shim.c -ldl
  ```

- **`stubtest.c`** — checks 0026's stubs against the real instructions, so it runs on a CPU that
  HAS LSE (an Apple Silicon Mac's arm64 Docker will do). Each case runs a random LSE form natively
  and through its stub on the same registers, flags and memory and compares all of them; register
  overlaps, XZR operands and the stubs' x9-x17 scratch range are covered. Then 4 threads hammer
  LDADDAL, CASAL and CASPAL stubs, and objdump must decode sample stubs. For signals, each case's
  stub is stopped at every one of its words and taken out by `lse_stub_leave`, which must give the
  state before the instruction or after it, and the threads hammer again under a storm of signals
  that does the same. `stubtest.sh` takes
  `lse_stub.h` out of the 0026 patch, so it always tests what the kernel builds.
  300,000 cases stopped at 3.9 million words, 0 mismatches (2026-12-22).

  ```sh
  docker run --rm -v "$PWD":/repo:ro debian:trixie sh -c \
    'apt-get update -qq && apt-get install -y -qq gcc binutils >/dev/null &&
     sh /repo/tools/lse/stubtest.sh 300000'
  ```

  Any arm64 Linux with gcc and binutils on an LSE CPU does; the 2026-11-21 run used a local image
  (`rf-kbuild:trixie`) that nothing in this repo builds.
