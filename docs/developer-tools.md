# Developer tools

Settings > General > Developer tools, off by default. Off, none of it runs and Mesa starts no
Perfetto thread. On, `retroforge-devtools.target` starts:

| Unit | What it does |
|---|---|
| `retroforge-traced`, `retroforge-traced-probes` | Perfetto's tracing service (tracebox), default sockets in `/tmp` |
| `retroforge-pps-producer` | Mesa's GPU counters (`gpu.counters.msm`) |
| `retroforge-devtools-access` | `perf_event_paranoid` -1, put back on stop |
| `retroforge-devtools-pack` | the developer tools pack over `/usr`, dev cards only (below) |

`retroforge-trace` records CPU, GPU and msm activity (`/usr/share/retroforge/perfetto/system.pbtxt`).

## Perfetto in Mesa

Mesa is built with Perfetto on every image. Patch 0037 starts it only when a tracing service is
there: `/tmp/perfetto-producer` exists, or `MESA_PERFETTO=1`. `MESA_PERFETTO=0` keeps it off.
Measured on the Pocket FIT (2026-11-30): with no service, a Vulkan client has the same 2 threads as
before Perfetto; with traced running, a third thread and Turnip's `gpu.renderstages.msm` and
`gpu.memory.msm` data sources. traced leaves its sockets behind, so its unit deletes them on stop.

## The developer tools pack

gdb, valgrind, renderdoc (`renderdoccmd`, `qrenderdoc` and the Vulkan capture layer, enabled by
`ENABLE_VULKAN_RENDERDOC_CAPTURE=1`), perf, glibc's debug symbols (valgrind will not start without
ld.so's) and the extra freedreno tools (computerator, rddecompiler, generate_rd, qrisc). About 160 MB
compressed, too big for the root slot, so it is a system extension on `/home`. All of it is dev
images only; a release image has no pack, no merge script and no `SYSEXT_LEVEL`:

1. `rootfs/customize-base.sh` (dev builds) installs `PACK_PKGS`, and whatever of their dependencies
   the base lacks, into `work/devpack/root`.
2. `rootfs/lib-assemble-devpack.sh` turns its `/usr` into `out/images/retroforge-devtools.raw`
   (squashfs), and installs the merge script and its unit (`rootfs/devpack/`). Its `SYSEXT_LEVEL`
   is a hash of the base's package marker, written into the image's `os-release` too, so a pack
   serves every image assembled from the same base and `systemd-sysext` refuses it on any other.
3. `image/make-sdcard.sh` (dev cards) puts it in `/home/.retroforge/devtools/<level>/`, root-owned.
4. With the switch on, `/usr/lib/retroforge/devtools-pack merge` links it into `/run/extensions`
   and runs `systemd-sysext refresh`; off, it unmerges. A tool still running keeps working.

Not covered:

- An OTA'd dev build with a new base has no pack: copy `out/images/retroforge-devtools.raw` to
  `/home/.retroforge/devtools/<level>/` (the level is `SYSEXT_LEVEL` in the image's
  `/etc/os-release`), owned by root and not writable by others, then turn the switch off and on.
- Internal installs and factory reset (which deletes `/home/.retroforge`) leave no pack.
- Files the packages put outside `/usr` are left out, except Vulkan layer manifests, which move to
  `/usr/share/vulkan`.
