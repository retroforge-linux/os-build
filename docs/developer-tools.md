# Developer tools

Settings > Developer > Developer tools, dev images only, off by default. Off, none of it runs and
Mesa starts no Perfetto thread. On, `retroforge-devtools.target` starts:

| Unit | What it does |
|---|---|
| `retroforge-traced`, `retroforge-traced-probes` | Perfetto's tracing service (tracebox), default sockets in `/tmp` |
| `retroforge-pps-producer` | Mesa's GPU counters (`gpu.counters.msm`) |
| `retroforge-devtools-access` | `perf_event_paranoid` -1, put back on stop |
| `retroforge-devtools-pack` | the developer tools pack over `/usr` (below), which the others run from |

`retroforge-trace` records CPU, GPU and msm activity (`/usr/share/retroforge/perfetto/system.pbtxt`).

## Perfetto in Mesa

Mesa is built with Perfetto on every image. Patch 0037 starts it only when a tracing service is
there: `/tmp/perfetto-producer` exists, or `MESA_PERFETTO=1`. `MESA_PERFETTO=0` keeps it off.
Measured on the Pocket FIT (2026-11-30): with no service, a Vulkan client has the same 2 threads as
before Perfetto; with traced running, a third thread and Turnip's `gpu.renderstages.msm` and
`gpu.memory.msm` data sources. traced leaves its sockets behind, so its unit deletes them on stop.

The SDK is one shared library, `libmesa_perfetto.so` in `mesa-perfetto` (patch 0038), not a copy
in each driver: Perfetto costs the release image 4.2 MB instead of 16.9 MB.

## The developer tools pack

tracebox, gdb, valgrind, renderdoc (`renderdoccmd`, `qrenderdoc` and the Vulkan capture layer,
enabled by `ENABLE_VULKAN_RENDERDOC_CAPTURE=1`), perf, trace-cmd, nvtop, htop, strace, glibc's debug
symbols (valgrind will not start without ld.so's) and the freedreno tools (fdperf, pps-producer,
cffdump, crashdec, replay, computerator, rddecompiler, generate_rd, qrisc). Too big for the root
slot, so it is a system extension on `/home`. All of it is dev images only. A release image has
none of it: no switch, units, polkit rule, `retroforge-trace`, pack, merge script or
`SYSEXT_LEVEL`; of the developer tools it carries only Mesa's Perfetto (above).

1. `rootfs/customize-base.sh` (dev builds) installs `PACK_PKGS`, and whatever of their dependencies
   the base lacks, into `work/devpack/root`, and puts each `packages/*/pack.pin` file (tracebox)
   there too.
2. `rootfs/lib-assemble-devpack.sh` turns its `/usr` into `out/images/retroforge-devtools.raw`
   (squashfs), and installs the switch's units, polkit rule, `retroforge-trace` and the merge
   script (`rootfs/devpack/`). Its `SYSEXT_LEVEL`
   is a hash of the base's package marker, written into the image's `os-release` too, so a pack
   serves every image assembled from the same base and `systemd-sysext` refuses it on any other.
3. `image/make-sdcard.sh` (dev cards) puts it in `/home/.retroforge/devtools/<level>/`, root-owned.
4. With the switch on, `/usr/lib/retroforge/devtools-pack merge` links it into `/run/extensions`
   and runs `systemd-sysext refresh`; off, it unmerges. A tool still running keeps working.

Not covered:

- An OTA'd dev build with a new base has no pack, and so no tracebox or pps-producer: the switch
  turns on but nothing traces. Copy `out/images/retroforge-devtools.raw` to
  `/home/.retroforge/devtools/<level>/` (the level is `SYSEXT_LEVEL` in the image's
  `/etc/os-release`), owned by root and not writable by others, then turn the switch off and on.
- Internal installs and factory reset (which deletes `/home/.retroforge`) leave no pack.
- Files the packages put outside `/usr` are left out, except Vulkan layer manifests, which move to
  `/usr/share/vulkan`.
