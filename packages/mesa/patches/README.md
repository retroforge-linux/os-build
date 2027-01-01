# mesa patches

retroforge patches applied on top of the upstream mesa release source (currently `26.3.1`), in
the order listed by `patches:` in [`../source.pin`](../source.pin). Each is applied with
`patch -p1` from the mesa source root (the `mesa-<version>/` tree inside makepkg's `$srcdir`)
by [`packages/build-overlay.sh`](../../build-overlay.sh), inserted right after the first `cd`
in the PKGBUILD's `prepare()`.

Numbers are not reused (except 0002, see Dropped): the gaps (0001, 0002, 0015, 0016) are patches upstream took, 0023 and 0024
ours that were dropped, 0045 one from armada that 0056 replaced; all are listed under Dropped.

## Dropped

- **0001-add-a830-chip-id.patch** — dropped at 26.3.1 (2026-11-21). 26.3 registers both msm
  chip ids it added (`0xffff44050000` and `0xffff44050001`, the latter as "830v1"). The one id
  upstream still lacks is the KGSL `0x44050000`, and this image runs the msm kernel driver, never
  KGSL, so nothing here could reach it.
- **0002-tu-implement-VK_QCOM_rotated_copy_commands.patch** — dropped at 26.3.1 (2026-11-21).
  26.3 ships Turnip's `VK_QCOM_rotated_copy_commands` (`docs/features.txt`: DONE (tu)); every hunk
  of the patch was already in the tree. gamescope's rotated blits (`packages/gamescope`) keep using
  the extension, now upstream's.
- **0015, 0016** (`tu/autotune: Track binning pass for RP duration`, `Stabilize RP hash for
  replays`) — dropped at 26.3.1 as planned: they were backports of `79e16e72329` and `af16b1ceb1e`.
- **0024-freedreno-bypass-gmem-for-uncleared-one-or-two-draw-passes.patch** — dropped 2026-11-24, a
  day after it was added: sysmem for passes that clear nothing, have one or two draws and touch each
  pixel about once saved ~2.9 ms of GPU a frame in Megabonk (Air X), but no frame rate (17.9 against
  17.9 fps), and it changes the GMEM choice for every a6xx/a7xx GL game.
- **0023-freedreno-a6xx-demote-ubwc-images-that-shaders-write.patch** — dropped 2026-12-05, added
  2026-11-24 (ours, never posted upstream). freedreno (GL) demoted an image to uncompressed at its
  first shader-write bind on every a6xx (no `supports_uav_ubwc`), as Turnip does for storage images:
  Unity's Post Processing v2 ambient obscurance pass in Megabonk (Air X, GL through FEX) went
  12.1 -> 2.0 ms and the game +20% (14.6/13.9 -> 17.4/16.7 fps). Without it, shader stores into UBWC
  R16F images are slow there again. Restore from git history if wanted back.
- **0045-freedreno-a722-skip-bv-bin-preamble.patch** — dropped 2026-12-20, added 2026-12-02 from
  armada (`0006`). It stopped Turnip registering a BV bin preamble on the A722, which has no BV pipe.
  0056 (Mesa MR 47662) does the same for the A710, A720 and A722 and also keeps their thread
  switches, BV/BR counters and concurrent binning on BR; see its section.

- **0002-freedreno-ir3-vulkan-disable-bindless-ubo-const-lowering.patch** — dropped 2026-08-19
  (this file's history has the full write-up). It was a ROCKNIX-origin workaround (added there
  2026-05-12, never upstreamed) that made ir3's UBO-range analysis treat a bindless UBO load as a
  constant range only when the offset was also constant. ROCKNIX removed it on 2026-08-11 as "no
  longer needed" (`ROCKNIX/distribution#3167`), the UBO-range analysis it patched was reworked
  between mesa 26.0.0 and 26.2.0, and this file already marked it a removal candidate.

  **HW retest still owed:** being wrong costs miscompiled shaders — a hang or corruption in a
  Vulkan title, found by a player, not by a build. On the next flashed card, play the Vulkan test
  titles (Super Meat Boy, Garage Circuit Rally, plus at least one Proton title) and watch for
  corruption. If anything reproduces, restore the patch from git history AND record what
  reproduced — the note that was always missing from it.

Patches apply `-p1` against the upstream mesa tree, in the order listed in
[`../source.pin`](../source.pin)'s `patches:` line. If a declared patch is missing or fails to
apply, `build-overlay.sh` / `makepkg` fails fast before the package is built.

## Pre-rotated presents (0003-0013), added 2026-10-09

The twelve commits sunshineinabox carries on top of upstream Mesa in ROCKNIX
(`projects/ROCKNIX/packages/graphics/mesa/patches/0001`-`0012` on `next`, which pinned the same
26.2.4 tarball we did at the time; also the fork at gitlab.freedesktop.org/sunshineinabox/mesa, `89ba0269`).
In order (the first, `tu` implementing `VK_QCOM_rotated_copy_commands`, is upstream since 26.3):
the Wayland WSI sorts surface formats, gets `vkCmdBlitImage2` in its dispatch table, supports a rotated `preTransform`, and
gains OPTIONAL pre-rotated presents (`vk_wsi_wayland_prerotate` driconf / env, 90/180/270: the
swapchain image is blitted, rotated, into a panel-oriented buffer at present time and committed
with the matching `wl_surface.set_buffer_transform`, re-sent on every present); it keeps the
modifier across feedback changes while doing so. Gallium's blit info learns a rotation, the util
blitter and freedreno implement it, DRI passes it through `dri2_blit_image`, and EGL's Wayland
platform gets the same optional pre-rotation (`egl_wayland_prerotate`).

What it is for: a board whose display plane cannot rotate (SM6115) otherwise pays a GPU composite
per frame in the compositor. With these the CLIENT rotates once at present, cheaply (a transfer
blit, `VK_QCOM_rotated_copy_commands` on Adreno), and a compositor that honours buffer transforms
(KWin, sway) scans the buffer out directly. ROCKNIX sets the two variables per board from
`prerotate_env` in its `001-functions`. Under gamescope on SM6115 the client side IS used
(`vk_wsi_wayland_prerotate=90` from `etc/retroforge/session.conf`); gamescope `0035` scans the
tagged buffer out unrotated, and gamescope's own rotated-blit patches (`packages/gamescope`) use the same
`VK_QCOM_rotated_copy_commands`, upstream in Turnip since 26.3. Off unless the variable is set, so every
other board is unaffected. Applied cleanly on 26.2.4 (checked 2026-10-09). Rebased onto 26.3.1
(2026-11-21): two doc/caps lines next to new upstream ones (`needs_split_planar_samplers`, a2xx-only
`depth_clip_disable`), and EGL now calls upstream's merged `dri_create_image` (26.3 folded
`dri_create_image_with_modifiers` into it) and `dri2_surface_get_dri_drawable()` (26.3 removed the
display vtbl's `get_dri_drawable`).

## A610 registers from the stock blob (0014), added 2026-10-23

Mesa shares one register table (`a6xx_gen1_low`) between the A605 and the A610. 0014 gives the
A610 its own entry, using what the stock Android 14 driver (`Adreno610v1`) writes when it sets up
a context on the Air X. The values come from libwrap captures of a draw, a copy and a compute
dispatch, diffed against Turnip on drm-shim. In the table, TPL1_DBG_ECO_CNTL becomes 0x8000,
SP_CHICKEN_BITS 0x400 and UCHE_UNKNOWN_0E12 0x10000001. It adds the blob's writes of
UCHE_UNKNOWN_0E11, VFD_DBG_ECO_CNTL, RB_UNKNOWN_8E09 (0x4, the same value the A710 uses with one
CCU), SP_UNKNOWN_0CE2-0CE7 and RB_UNKNOWN_8A00-8A30. Three props change: `prim_alloc_threshold`
(3, the blob's value), `has_8bpp_ubwc` (off: the blob tiles R8 without UBWC) and `highest_bank_bit` (14). The bank bit is only a fallback, since Turnip
asks the kernel, and every A610 SoC (SM6115, SM4250, SM6125) reports 14 there and in KGSL.

Left out on purpose: UCHE_CLIENT_PF, because the msm kernel sets it to 0x81 for its fault
handler and the blob's 0x4 would clear that. Also left out: values Turnip hardcodes for every A6XX
(TPL1_UNKNOWN_B605, GRAS_MODE_CNTL, TPL1_MODE_CNTL rounding), which would need code changes.
None of the new registers fall in the A610's CP protect list (`a630_protect`, kernel 7.2.11).
With 0014, Turnip's A610 init stream matches the blob for every register above.

Rebased onto 26.3.1 (2026-11-21): 26.3 dropped the `magic_regs` dict and writes `RB_DBG_ECO_CNTL`
and `RB_RBP_CNTL` through `raw_magic_regs` instead (`a6xx_gen1_low` ends with them now). The A610
table gets the same two writes at the values it inherited before (0x04100000, 0x1), and no longer
passes `magic_regs=`, which 26.3's `A6xxGPUInfo` rejects at build time.

**HW test still owed:** this was checked on drm-shim only. On the Air X, run a Vulkan title and a
GL one and watch for hangs or corruption.

## Turnip autotune (0017-0019), added 2026-11-08

The GMEM/sysmem choice from per-GPU costs, split the way it is meant to go upstream.

Built on upstream `79e16e72329` and `af16b1ceb1e` (the RP duration covers the binning pass, the RP
hash is stable across replays), which this series carried as 0015/0016 until 26.3 shipped them.

Rebased onto 26.3.1 (2026-11-21). Upstream's autotune now uses `static_cast` throughout and the
new lines follow it. The shader cache moved to one templated read/write routine
(`tu_shader_cache_process_blob`), so 0017's `nir_tex_count` is one `io.u32()` there. The msm max-clock
query sits after upstream's reworked `MSM_PARAM_GMEM_BASE` read. 0019's
`force_render_mode_reason` is upstream's rename of `gmem_disable_reason`, and its vs-params payload
count moved into upstream's rewritten `tu6_emit_vs_params`, which now loads `num_vec4` vec4s (2
with software multiview). That function still built `tu_draw_state` positionally, which would have put
the iova into the `payload_dwords` field 0019 adds first. It is designated now.
- **0017** — the bandwidth algorithm predicts both modes in microseconds instead of comparing byte
  counts. Costs come from a table per GPU (A610, A613, A630, A650, A722, A740, A750, A830) built from
  probe reports on retail devices, in cycles at the kernel's max clock and leaning cheap. The A630 row
  takes the six of nine Odin probes whose fit landed at 38-40k B/us; the other three halved bandwidth
  and every weight together, so their times agree but their figures must not be mixed. The A650 row is
  the exception for bandwidth: it takes the slower boards' 33.5k B/us (Mini V2 31.9k, Pocket Max
  33.5k) over the Flip 2's 52.5k, since too high a figure sends GMEM passes to sysmem. A GPU without a
  row borrows the closest-sized one of its generation, preferring a bigger one.
  `TU_AUTOTUNE_CALIB=off` keeps the byte-count model.
- **0018** — `TU_AUTOTUNE_FLAGS=adapt` (or drirc `tu_autotune_flags`) times every render pass and
  corrects its prediction from what was measured for that pass, kept apart by draw count since one
  pass can be 5 draws one frame and 500 the next. Close calls now and then run in the other mode. `drirc.d/02-retroforge-turnip-autotune.conf` turns it on
  for every program, and the image lays that file into the FEX x86 guest too. That file also gives
  DXVK and vkd3d-proton the bandwidth algorithm instead of upstream's forced `prefer_sysmem`. On
  SM8550/SM8650, `retroforge-launch` sets `TU_AUTOTUNE_FLAGS=preempt_optimize,adapt` for games
  (the variable replaces the drirc flags).
- **0019** — developer tool: `TU_AUTOTUNE_CALIB=force` probes the costs on the running GPU
  (0.6 s on A610/A613) and `export=<path>` writes them out, which is how table rows are made.
  Also `dump`, `log`, `payload`, `replay` and `noshade`.
- **0050** (2026-12-10) — adapt also learns the board's memory bandwidth. A table row has one
  bandwidth per GPU, but the same A650 measured 52.5k B/us on the Flip 2 and 31.9k on the Mini V2
  (33.5k on the Pocket Max, Nova-Deck's report), and on the Thor it moved 38-54k between boots. A
  timed sysmem pass whose estimate is at least 70% colour bytes gives real / table bandwidth. The
  scale follows the slow passes (half way down per lower sample, 1% up per higher one, used from
  the eighth sample), because clears and compressible content run faster than the real bandwidth. It scales the sysmem bytes and GMEM's loads and stores for modes a pass has
  not been timed in. Timed modes keep their own ratio against the table, and draws into GMEM are
  not scaled (bandwidth / `w_draw` is the same on every A650 board).
  `TU_AUTOTUNE_ADAPT=hash,probe` leaves it out; `log` prints the scale. Compiled only (Turnip,
  arm64): not run on a device yet. Checked by replaying Nova-Deck's six-pass frame through the
  model offline (pass inputs from the driver on drm-shim as an A650, their Pocket Max times as the
  truth; the replay gives their picks for the 52.4k row and for the Max's probe row). Settled
  totals over the best choice: 52.4k row 17.9%, with adapt 8.9% (gbuffer at ratio 1.53, outside
  the probe band); 33.5k row 10.8%, with adapt 0.0%; either row with adapt and 0050 0.0% (scale
  0.67 on the 52.4k row, 1.05 on the 33.5k one). A plain mean of the samples read 1.63 on the 33.5k
  row (the MRT and MSAA passes read 2.2-2.3) and put gbuffer back in sysmem.
  Bounded 2026-12-17: a pass held up by its shaders reads as slow memory too (the costs have no
  shading term), so a sample outside what boards measure against their row is left out instead of
  clamped. On the A650 that is our SM8250 boards, 0.9-1.6x of the row (Mini V2 and Pocket Max about
  1.0, Flip 2 1.56); other GPUs keep 0.25-4x. Belmont's Curse (DXVK, Pocket Max) had taken the scale
  to the 0.25 floor, which sent about half its passes to GMEM; with `hash` that mix crashed the game
  on GPU faults within minutes (issue #81), while `hash` alone, `bw` alone and adapt off ran clean.
  The offline replay above settles at 1.05 on the 33.5k row, inside the bound.

## EGL regression revert (0020), added 2026-11-21

Arch's `0002` from `mesa 1:26.3.1-2` (heftig, 2026-11-20), unchanged: it reverts upstream
`338afb32f86` ("mesa: don't advertise APIs that are not built"). In 26.3.1 that commit leaves
Wayland GL clients with "No EGL configuration available" (mesa work item 16934, reported on
radeonsi with GTK4, `gles1=disabled` as in our build too). The revert puts back 26.2's
`_mesa_get_version()`, so nothing changes compared to the mesa this image shipped before. Drop it
when a release fixes 16934 upstream, or when Arch drops it. Since 2026-12-08 (ee3a22dd) both the
host and mesa-x86 build with `gles1=enabled`, so configs keep `EGL_OPENGL_ES_BIT` after the drop
too (an empty `eglChooseConfig`, as Return to Monkey Island makes, needs it).

## A8xx GL hangs (0021, 0022), added 2026-11-21

Ported from Nova-Deck `b7585c0` (their `0003`/`0004`, renumbered: our `0003`/`0004` are the
pre-rotation series). Both are FeralAI's, armada PR #894 `0016`/`0017` (merged 2026-11-14), never
posted upstream, bodies identical to the source. A8xx only (SM8750 / A830 here), so every other
board builds the same code as before.

- **0021-freedreno-a8xx-wait-for-zpass-sample-counts.patch** — on A830 the GPU can hang at high
  clocks when it moves on after a ZPASS_DONE end event before the sample count write has landed.
  Turnip already waits there (`emit_counter_barrier()` after the occlusion-query end event in
  `tu_query_pool.cc`); freedreno had the same helper but used it only for pipeline-statistics
  queries. This calls it after every ZPASS_DONE end event: occlusion pause and resume, and the
  autotune end event. No switch: it mirrors Turnip and costs one WFI per query end. Applies at a
  90-line offset on 26.3.1 (upstream drift in `fd6_gmem.cc`, same as Nova-Deck sees).

- **0022-freedreno-a8xx-rb-done-ts-after-each-draw.patch** — on A830, freedreno GMEM rendering can
  hang the GPU during bursts of small blended draws (reported: Doom 2016 and Half-Life 2 under
  GL). An RB_DONE_TS event with a memory write after every draw prevents it. Empirical: no root
  cause.

  Nova-Deck A/B'd it 2026-11-14 on an Odin 3 with `0021` applied, in one build that carried a
  runtime switch for the event. Half-Life 2 (GL, under FEX) with the event off: `hangcheck detected
  gpu lockup` from `hl2_linux` twice in about 3½ minutes, each recovered by a GPU reset. With the
  event on: no lockup. The event costs frame rate (measured there, not quantified); the switch was
  dropped and the event is unconditional. The original commit says every 8th draw did NOT prevent
  the hang, so any cheaper variant needs the same HL2 A/B (`dmesg | grep -c hangcheck`).

**HW check owed here:** not run on our Odin 3. A GL title on it, `dmesg | grep -c hangcheck` after.

## VRAM report limit layer (0025), added 2026-11-24

- **0025-vulkan-vram-report-limit-scale-heap-usage-with-the-budget.patch** — ours, not posted
  upstream. The vram-report-limit layer (an implicit layer here, see `../PKGBUILD`) reports a smaller
  heap and scales each heap's budget down by the same ratio, but passed the driver's usage through, so
  an app comparing usage with budget saw the heap fuller than it was by the inverse of that ratio.
  The shell's report (512 MiB of Turnip's 3.3 GiB on the Air X, `retroforge-session`) reaches
  Steam's and the stores' games, and Unity, which stops using a memory type past ~92% of its budget,
  logged `Vulkan - Out of memory! (allocating memory for buffer)` and crashed: Megabonk on Vulkan
  through FEX's thunk, ~40 s in. The usage is now scaled by the same ratio. Air X, same launch, the
  image's layer against this one: out of memory at ~40 s, against still running at 165 s, none
  logged. The x86 guest's copy (`../../mesa-x86`) is built from this list too.

## 8-bit storage on the Adreno 650 (0026), added 2026-11-28

- **0026-tu-enable-8-bit-storage-on-a6xx-gen3.patch** — ours, not posted upstream (upstream turned
  down the one-line version, mesa!45995: a6xx cannot address one descriptor at 8, 16 and 32 bits).
  DXVK 3.0 made `storageBuffer8BitAccess` a hard requirement, and Turnip offered it on a7xx only, so
  on the Retroid Pocket 5 (SM8250, A650) Valve's Proton Experimental ARM64 (DXVK 3.1.1) found no
  adapter and Unity read through a NULL in dxgi (Megabonk, `0xc0000005` at `dxgi.dll+0x2e8738`).
  a6xx gen3 has no isam.v, so a storage buffer already takes a 16-bit and a 32-bit descriptor; this
  gives it a third, R8_UINT, for 8-bit loads and stores. The stride of 3 makes resource indices a
  multiply, not a shift. The A650 is our only gen3 GPU; the A610/A613 (gen1_low) and a7xx are
  untouched. First written 2026-09-27 for ROCKNIX (stash on the buildbox), ported to 26.3.1 here.
  RP5: a compute check of 8-bit loads, neighbouring-byte stores, 16-bit read-modify-write, the
  reorderable 32-bit loads, a dynamic SSBO and SSBO arrays (uniform and nonuniform indices) passed
  24 of 24 runs against the CPU; stock Turnip with `FD_DEV_FEATURES=storage_8bit=1`, 0 of 24.
  Megabonk reached a Forest run, no GPU faults. Vulkan CTS 1.4.6.2 on the RP5, stock against patched:
  the 8- and 16-bit storage groups 456 -> 498 pass; the ssbo, binding_model, descriptor_indexing,
  robustness, atomics, compute, memory_model and push_descriptor groups 152,229 -> 153,887 pass, none
  failing either way; a 1-in-10 sweep of all 3.25M tests, 571 skip -> pass and nothing else changed.

## Tessellation hang on the Adreno 650 (0027), added 2026-11-28

- **0027-tu-modify-hull-shader-programming.patch** — upstream af60682ce52 (mesa!45416, Qualcomm), after
  26.3.1; drop at the bump that carries it. Turnip set `PC_HS_PARAM_0` to the control shader's output
  vertex count; with more input control points than that, the GPU hangs. Now the larger of the two,
  as Qualcomm's driver does. Found with the Vulkan CTS on the Retroid Pocket 5 (A650):
  `dEQP-VK.tessellation.misc_draw.triangles_instances` (4 control points in, 3 out, 4 instances)
  hung the GPU in every rendering mode. With the patch, the 1,167 tessellation and patch-control-point
  tests: 727 pass, none fail (stock: 726 pass, that one crash). The same MR's freedreno (GL) half,
  63edd5e7321, is 0049 since 2026-12-08.

## 16- and 8-bit storage on the Adreno 610 and 613 (0028), added 2026-11-28

- **0028-tu-enable-16-bit-and-8-bit-storage-on-a610-and-a613.patch** — ours, not posted upstream. The
  A610 and A613 (a6xx gen1_low) offered neither 16- nor 8-bit storage buffer access, two of the features
  DXVK 3 requires (it also needs multiViewport, which gen1_low still lacks; 0043 fakes it for DXVK 2
  and later). Same three descriptors as 0026, and one more quirk: their 16-bit descriptor
  works for typed 16-bit access alone (untyped 32-bit ldib/stib/atomics through it scale the offset by
  the 16-bit texel size). With `storage_16bit_typed_only`, Turnip sends every 32-bit access through the
  32-bit descriptor and ir3 makes 16-bit stores scalar and typed. The A613 gets its own entry in
  freedreno_devices.py, split from the A608/A612 one with 26.3.1's values unchanged (26.3.1 folded that
  entry's magic_regs into raw_magic_regs, so the 26.2.2 version of this patch does not apply). Air X
  (A610), Vulkan CTS 1.4.6.2: the 8- and 16-bit storage groups 497 pass, none failing, one timeout in a
  slow compile (stock: all skipped; 0029 and 0030 take that test from 120 to 41 s); the ssbo,
  binding_model, descriptor_indexing, robustness, atomics, compute, memory_model and push_descriptor
  groups 152,989 -> 154,647 pass, none failing either way; the 8-bit compute check 24 of 24. With
  typed-only off, `8bit_storage.struct_mixed_types.storage_buffer_geom` fails. The A613 (SM4450): the
  typed-only behaviour was found on it with 26.2.2 for ROCKNIX (2026-09-27); not run on 26.3.1.

## Scheduler compile time (0029), added 2026-11-28

- **0029-ir3-sched-don-t-walk-use-sets-for-every-candidate.patch** — ours, not posted upstream yet (upstream main has
  the same code). ir3's pre-RA scheduler walked each value's use set for every ready instruction at
  every step: quadratic when a value has thousands of uses, ~60% of compiling the CTS's largest 8-bit
  storage geometry test. A count of unscheduled uses and an ip-sorted use list with a cursor replace the
  walks. The schedule is unchanged: the disassembly is byte-identical, a build that also ran the old
  walks and compared found no difference over ~181k CTS tests as an A610, A650 and A740 on drm-shim, and
  ordinary shaders compile in the same time. That test: 8.75 -> 6.5 s on drm-shim, 120.6 -> 100.6 s on
  the Air X.

## Preamble budget (0030), added 2026-11-28

- **0030-ir3-limit-the-preamble-to-the-safe-constlen-if-it-can-t-fit.patch** — ours, not posted upstream yet. When
  everything worth hoisting into the preamble does not fit in the free const space, the preamble filled
  the const file to the stage's limit; Turnip then compiles a second, safe-constlen variant (for every
  variant over 100 vec4, since 23.3), and the pipeline linked the safe one, so the first and costliest
  compile was thrown away. Now the preamble gets only the space below the safe constlen in that case,
  and the variant keeps its UBO pushes and immediates under it too, so it is the only compile. It needs
  a small NIR hook (`storage_size_cb` in `nir_opt_preamble_options`). Shaders whose preamble fits are
  unchanged: on drm-shim (A610, A650, A740), of ~36k sampled CTS tests all compile identically but two
  struct_mixed_types tessellation tests, which now compile once to their old safe variant, byte for
  byte; Megabonk's largest preamble is 8 vec4 (230 shaders, none compiled twice). The geometry test:
  7.6 -> 3.8 s on drm-shim, 102 -> 41 s on the Air X, and the 8/16-bit storage group passes with 2 jobs.

## Geometry shader input hang on 16 KB parts (0031), added 2026-11-29

- **0031-freedreno-cap-the-gs-primitive-size-at-half-of-local-memory.patch** — ours, not posted upstream
  yet. Turnip and freedreno write the previous stage's per-vertex output size in dwords to `SP_GS_CNTL_1`,
  capped at 64. On the A610 any value above 32 hangs the GPU, which a geometry shader reading more than
  32 dwords per vertex reaches (fault status `00E5D005`). The cap is now half of local memory: 32 on the
  16 KB parts (A605, A608, A610, A612, A613), 64 as before on the rest. Tested on the Air X (A610) with
  adreno-blob-captures' `vktess gs`: 1 to 32 vec4s, after tessellation and from the VS, geometry shaders
  emitting 3 and 1 vertices, 256 of 256 correct (stock hangs from 9 vec4s); CTS geometry and tessellation
  groups 698 pass, none failing. The blob's own rule (measured on Android) depends on its wave layout and
  broke 55 CTS cases when copied, so it isn't used. The GL half compiles; not run on hardware.

## Tessellation invariance flakes on the A610 (0032), added 2026-11-29

- **0032-ir3-freedreno-keep-vs-hs-data-out-of-the-first-64-bytes-on-gen1-low.patch** — ours, not posted
  upstream yet. `dEQP-VK.tessellation.invariance.*` failed now and then on the A610 (upstream sees the same
  family as CI flakes on other a6xx): for the first patch of an HS wave, the TCS read stale values for its
  first control points because the VS's stores to the first 64 bytes of the wave's local memory hadn't
  arrived. A new gen1_low property, `vs_hs_lm_offset = 64`, starts the VS->HS data 64 bytes in (ir3), and
  Turnip and freedreno count those bytes in the HS wave size. On the Air X, alternating on one boot: 0
  non-passes in 4 invariance runs against 12 for 0030's driver; earlier test builds, 0 in 10 runs (256 B)
  and 4 (64 B) against 13-21 per 4-6 without. A 16-byte offset doesn't help. Cost, `vktess tperf` at a
  pinned 820 MHz: +0.2 to +3% GPU time on tessellation draws with up to 4 vec4s per control point, under
  1% at level 8, up to +10 to +19% with 8 vec4s per control point at level 1. Why the stores go missing
  is not known yet (adreno-blob-captures a610-air-x README).

## Fragment shader wave size on the Adreno 610 (0033, 0034), added 2026-11-29

- **0033-freedreno-allow-double-threadsize-for-fragment-shaders-on-a610.patch** — ours, the pending
  branch MR_A610FsThreadsize (not in 26.3.1). The A610 was marked as having no double threadsize
  because compute cannot use it, so every fragment shader ran at THREAD64. Fragment shaders run fine
  at THREAD128, as the stock Android driver programs them (SP_PS_CNTL_0 bit 20 in the blob capture),
  and ir3 can pick it per shader: `supports_fs_double_threadsize` on the A610's entry. A fragment
  shader that uses subgroup operations or reads a subgroup value keeps the single size, since gallium
  offers ARB_shader_ballot to every stage. GL and Turnip both.
- **0034-freedreno-fix-the-compute-threadsize-explanation-for-a610.patch** — ours, the same branch. On
  the A610 compute's wave width follows SP_CS_CNTL_0/SP_CS_WGE_CNTL (THREAD64 = 32-wide, THREAD128 =
  64-wide, counted with subgroupAdd(1) and ballots), not SP_PS_WAVE_CNTL, so the compute state's
  SP_PS_WAVE_CNTL write did nothing; it goes, and the comments say what the hardware does.
  Air X (A610), GPU time per frame, 2026-11-26, against the same Mesa without them: Megabonk's title
  screen in GL 56.6 -> 53.3 ms (-5.9%), in Vulkan 56.3 -> 55.6 ms; Hollow Knight (DXVK) 51.3 -> 50.8 ms.
  The branch's own figures: God of War (ARMSX2) -8.7%, NBA 2K2 (Flycast) -7.4%.

## GMEM restores in GL on the Adreno 610 (0035), added 2026-11-29

- **0035-freedreno-weigh-gmem-restores-against-sysmem-samples-on-a610.patch** — ours, not posted
  upstream. This is freedreno's GL autotune (freedreno_autotune.c), not Turnip's (0017-0019). It sends a
  pass with more than five draws, a clear or a GMEM reason to GMEM unless its history says the pass is
  tiny, so a pass that must restore its attachments reloads and stores the whole framebuffer for every
  bin, 90 bins at 1280x720 RGBA16F + Z24S8 in the A610's 128 KiB. With `autotune_weigh_restore` (the
  A610 only), the bytes GMEM moves for the restored attachments are weighed against the bytes the
  pass's average passed samples touch, and the cheaper one wins. Megabonk (GL through FEX's thunk), its
  1280x720 forward pass: 5.45 ms in GMEM, 3.63 ms in sysmem; the title screen 56.3 -> 55.3 ms per frame,
  and the depth-only pass that is faster in GMEM stays there.

## Conditional rendering hang with a630_sqe.fw (0036), added 2026-11-29

- **0036-tu-restore-old-predicated-binning-workaround-for-a630-sqe-fw.patch** — upstream 8aa6218125a
  (mesa!45497, Igalia), after 26.3.1; drop at the bump that carries it. In newer a630_sqe.fw builds,
  linux-firmware's included, CP_DRAW_INDX skips by visibility before it skips by predicate, so a render
  pass whose draws are only partly predicated hangs the GPU under hardware binning. Turnip renders such
  a pass in sysmem again (`predicated_binning_quirk`, a6xx gen1_low, gen1 and gen2 but the A620 and
  A702): on our boards the A610 and A613; the A650 (gen3) and a7xx/a8xx are untouched. Upstream's tests:
  `dEQP-VK.conditional_rendering.draw_clear.draw.case_*_host_memory` and `.maintenance5`. Not run here.

All four together, on the Air X with the image's Mesa of 2026-11-26 underneath (before 0026-0030):
Megabonk's title screen 56.6 -> 51.8 ms per frame in GL (-8.4%) and 56.9 -> 54.8 ms in Vulkan (-3.7%);
Hollow Knight on Proton r3 47.3 -> 45.9 ms (-3.0%). Not run: the Vulkan CTS, and the
four with 0026-0030 on hardware (the patches apply on them, and on 0031-0032, without fuzz).

## Perfetto only with Developer tools on (0037), added 2026-11-29

- **0037-util-perfetto-start-only-when-a-tracing-service-is-there.patch** — ours. perfetto=true
  (packages/mesa/PKGBUILD) started Perfetto's system backend in every process that creates a Vulkan
  instance or an EGL display: a thread that retried the producer socket for the life of the process
  (Air X: 1 extra thread, about 6 context switches per 20 s). Now it starts only when
  `/tmp/perfetto-producer` exists, which is while Settings > General > Developer tools runs traced,
  or with `MESA_PERFETTO=1`; `MESA_PERFETTO=0` keeps it off. Programs started before the switch is
  turned on are not traced.
  Pocket FIT, 2026-11-30: no service, 2 threads as stock; traced running, 3 threads and
  `gpu.renderstages.msm` / `gpu.memory.msm` registered; `MESA_PERFETTO=0` with traced, 2. A
  socket left behind brings the retrying thread back, so retroforge-traced.service deletes its
  sockets on stop.

## One shared Perfetto SDK (0038), added 2026-11-30

- **0038-perfetto-sdk-build-the-sdk-once-as-a-shared-library.patch** — ours. Mesa's perfetto-sdk
  subproject is a static library, so libgallium, libEGL_mesa, libdril_dri, libvulkan_freedreno and
  the screenshot layer each carried a copy (16.9 MB more in the release image than without
  Perfetto). Now it is `libmesa_perfetto.so` (3.8 MB), packaged as `mesa-perfetto`: 4.2 MB more
  than without Perfetto. As in Perfetto's component build, the SDK is compiled with hidden
  visibility and exports only what it marks `PERFETTO_EXPORT_COMPONENT`; the drivers see the macro
  empty, and their categories and data sources (`PERFETTO_COMPONENT_EXPORT`, empty) stay their
  own. A process with GL and Vulkan now has one Perfetto producer instead of one per driver; a
  second `Tracing::Initialize` with the same arguments does nothing. mesa-x86 builds with
  perfetto off, so the patch changes nothing there.
  Air X, 2026-11-30, the drivers from /tmp with tracebox traced: no service, 4 threads as without
  Perfetto; with traced, one producer with both `gpu.renderstages.msm`, `gpu.memory.msm` and
  `track_event` from three libraries; 200 GL frames gave 847 render-stage events; deqp-vk
  `api.smoke.*` 6/6 with 20; pps-producer registers `gpu.counters.msm`.

## Lost texture uploads in GL on a6xx (0039, 0040), added 2026-11-30

- **0039-freedreno-a6xx-drop-cached-texture-state-when-a-bo-is-swapped.patch** — ours, not posted
  upstream (upstream main of 2026-11-28 still has the bug). An upload into a texture that a pending
  draw had already sampled was lost to the draws after it. A busy texture gets a new BO instead of a
  flush (`fd_try_shadow_resource()`, and `invalidate_resource()` on a discard), then
  `rebind_resource()` runs, whose a6xx hook drops cached texture state by the texture's seqno. Since
  upstream 6d14cad330a (Nov 2024) the seqno is already the new one by then, so nothing matched and
  later draws kept the descriptor of the old BO. The hook now gets the seqno from before the swap.
  Only linear textures take that path (1D, formats whose bytes per pixel are not a power of two,
  linear or shared ones), and 2D and up only when the upload covers a whole level; tiled and UBWC
  textures upload through staging. gfx's GL backend flushes before such uploads to avoid it, at
  about 2% in GL. Not compiled or run on hardware yet; the unpatched driver, built with asserts,
  trips the `view_rsc_seqno` assert in `fd6_texture_state()` on the same uploads.
- **0040-freedreno-a6xx-fix-sampler-view-indexing-in-set_sampler_views.patch** — ours, not posted
  upstream. `fd6_set_sampler_views()` read `views[i + start]`, but `views` holds one view per slot
  from `start`, so a call with `start` above 0 read past the array and skipped the format check and
  descriptor update for the views it bound. GL binds from slot 0, so nothing here is known to hit it.
  Not compiled yet.

## Wayland surfaces with Perfetto not started (0041), added 2026-11-30

- **0041-util-perfetto-don-t-name-tracks-when-perfetto-hasn-t-started.patch** — ours, fixes 0037.
  Mesa's Wayland loader names a presentation track (`util_perfetto_new_track()`) for every surface
  it wraps. With 0037 and no tracing service, Perfetto never starts, so there is no track registry
  and `SetTrackDescriptor()` crashed the process on its first Vulkan or EGL Wayland surface: OGUI
  segfaulted at startup and the session restarted it every ~13 s (2026-11-30; creating
  /tmp/perfetto-producer, which starts Perfetto, brought it up). Such a track now gets its id but
  no name. Not for upstream, which always starts Perfetto.

## Single-prim passes timed in both modes (0042), added 2026-12-01

- **0042-tu-autotune-time-single-prim-mode-passes-in-both-modes.patch** — ours, on top of 0018, not
  posted upstream. On a6xx, whose UBWC flag caches are not coherent (here the A610, A613 and A650;
  a7xx and a8xx never set the mode), a pass that reads its attachments while drawing to them (a
  feedback loop, rasterization-order access or dynamic rendering local reads) sets SINGLE_PRIM_MODE
  for sysmem, and Turnip rendered every such pass in GMEM ("Uses SINGLE_PRIM_MODE, which is expensive
  in sysmem") before reading any autotune setting, so no `TU_AUTOTUNE_*` variable or drirc option
  reached it. armN64's GL renderer on gfx (Vulkan) draws the N64 blender with framebuffer fetch, so
  OoT's frame pass always went GMEM, though it is faster in sysmem. With adapt on (drirc's default
  here), such a pass starts in GMEM, sysmem is timed for it, and then the measured times decide. The
  costs price neither mode's flushes (that pass measured 10-25x its GMEM estimate and 20-35x its
  sysmem one), so for these passes the measured/estimated ratio is not capped at 20 (the cap hid most
  of sysmem's cost, and an earlier version picked sysmem where GMEM had measured faster), and either
  mode is timed again once its time is 10 s old, whatever the estimates say: one frame in the slower
  mode per pass and draw-count bucket every 10 s. A pass adapt does not time (fewer than 5 draws, a
  simultaneous-use command buffer, `TU_AUTOTUNE_FLAGS` without adapt, another `TU_AUTOTUNE_ALGO`)
  stays in GMEM as before. DXVK's feedback loops sample textures, which sends their passes to sysmem
  before the autotune runs (`feedback_loop_may_involve_textures`), so DX games are not affected.
  Air X (A610), OoT through armN64's GL renderer, 3000 fields, interleaved runs of the same build
  with and without 0042 (2026-12-01), medians:

  | scale | before | 0042 | `TU_DEBUG=sysmem` |
  |---|---|---|---|
  | 1x (CPU-bound), 6 runs (sysmem 3) | 11.56 s | 11.57 s | 11.59 s |
  | 2x, 10 runs | 13.96 s | 13.08 s (-6.3%) | 13.10 s |
  | 4x, 3 runs | 49.08 s | 45.91 s (-6.5%) | 45.12 s |

  The first run of each new build is left out (cold shader cache). Four 2x runs were disturbed
  (sysmem 23.0, 19.2 and 14.8 s, before 18.4 s; another session's GPU benchmark was running during
  one of them); the medians include them.
  armPSX's Crash Team Racing attract mode at 2x on Vulkan, which has no such pass: 4.91 ms of GPU a
  frame and 185-188 fps before and after. Not run: the Vulkan CTS, the A613 and A650, other emulators
  that read their attachments (PPSSPP, DuckStation, Dolphin), and the x86 guest build (mesa-x86).

## multiViewport for DXVK on the Adreno 610 and 613 (0043), added 2026-12-04

- **0043-tu-optionally-fake-multiviewport-on-gpus-without-viewport-arrays.patch** — ours, not posted
  upstream. Every upstream DXVK (1.10.3, 2.x, 3.x) refuses a device without `multiViewport`, and the
  A610 and A613 (a6xx gen1_low) have no viewport arrays, so only DXVK-Sarek ran there. Until 26.3,
  `TU_DEBUG=noconform` (then in `etc/retroforge/session.conf`) reported the feature anyway, and Hades
  ran Proton 11's DXVK 2.7 on the Air X that way (2026-10); 82b868960e0 removed noconform. This adds a
  `tu_fake_multi_viewport` drirc option. On GPUs without viewport arrays it reports `multiViewport` but
  keeps `maxViewports` at 1 (the spec asks for 16 with the feature; DXVK and vkd3d-proton check only the
  feature, and whatever reads the limit sees one), programs only viewport 0 and scissor 0, and drops the
  viewport index from vertex,
  tessellation and geometry shaders, so a draw aimed at another viewport lands in viewport 0 (games
  almost always use one; a fragment shader that reads the index gets 0).
  `EXT_shader_viewport_index_layer` stays off, as do DXVK's optional `shaderOutputViewportIndex` and
  D3D11's `VPAndRTArrayIndexFromAnyShaderFeedingRasterizer`. Because it changes shader code, the option
  is one of the compiler options that make up the cache UUID. GPUs with viewport arrays ignore it.
  `rootfs/overlay/usr/share/drirc.d/01-retroforge-turnip.conf` turns it on for engine `DXVK` at
  version 2.0 and later (DXVK-Sarek reports 1.x and is left as it was) and for `vkd3d`: DXVK builds its
  D3D11-on-12 device on vkd3d-proton's VkDevice and wants the feature there, and Unity's D3D12 renderer
  needs that device. Goes when Turnip offers
  `multiViewport` on gen1_low itself, or DXVK stops requiring it. MANGMI Air X (2026-12-04): Megabonk
  starts on Proton-CachyOS's DXVK 3.1.1 (before: `d3d11: failed to create factory`), and from the start
  of a Forest run, standing still, 60 s each, interleaved, the GPU at 1050 MHz throughout, it ran 17.0
  and 15.7 fps against DXVK-Sarek's 14.2 and 14.1 (median frame 60-65 ms against 75-77; 1% lows 14.6
  and 12.6 against 12.9 and 12.7 fps); Hades (D3D11) 39.8 and 37.8 against 25.1 and 23.7. Megabonk's
  D3D12 renderer fell back to D3D11 until the `vkd3d` rule, then ran Direct3D 12 (19.6 fps, first run).
  The first version reported 16 viewports; with `maxViewports` kept at 1 Hades ran the same (39.8 fps)
  and Megabonk's D3D12 still booted (22.3 fps). Upstream DXVK is the A610/A613's Default since then
  (user, 2026-12-04).

## A722 registers from the stock blob (0044), added 2026-12-04

Mesa gives the Adreno 722 (chip 0x43020100; Qualcomm Kera, in the Retroid Pocket Duo) the A730's
register table. 0044 gives it its own, using what the stock Android 16 driver writes on the Duo. The values
come from libwrap captures of vkdraw (256x256, and 1920x1080 with depth); the driver sets these registers in
`CP_NON_CONTEXT_REG_BUNCH` packets and its BR init. They are the A720's values except UCHE_CACHE_WAYS 0,
SP_CHICKEN_BITS 0x400, SP_CHICKEN_BITS_2 0x10, SP_UNKNOWN_AB01 0 and RB_CCU_DBG_ECO_CNTL 0x80000. Against the
A730 table, most of the chicken and ECO registers change.

Two props change. `has_eolm_eogm` and `enable_tp_ubwc_flag_hint` are off: on the A722 the stock driver sets
neither SP_CHICKEN_BITS' EOLM bit nor TPL1_DBG_ECO_CNTL1's UBWC flag hint. With EOLM/EOGM off, ir3 also stops
tagging fragment and compute instructions with them.

Left out on purpose: `highest_bank_bit`. Turnip asks the kernel for it, and on the A722 it depends on the DDR
type (14 on the Duo's LPDDR4X, 15 with LPDDR5), so a table value would be wrong for some parts; the Duo's
kernel has to report 14. Also left out: registers the blob writes that Turnip already sets in its own init
(the bicubic weights, SP_PERFCTR_SHADER_MASK, VPC_LB_MODE_CNTL, SP_NC_MODE_CNTL_2,
PC_CONTEXT_SWITCH_GFX_PREEMPTION_MODE).

Checked: Turnip on drm-shim as 722 writes all 36 table registers exactly as the blob does, in default, GMEM
and sysmem. Not run on hardware yet. It only affects chip 0x43020100. It can go when upstream Mesa gives the
A722 its own table.

This replaces armada's 0043 (`freedreno-a722-blob-regs`, here from 2026-12-02), which has the A720's
UCHE_CACHE_WAYS and leaves EOLM/EOGM and the TP UBWC flag hint on, unlike the stock driver.

Numbered 0043 until 2026-12-05, when the branch moved onto main and main's multiViewport patch had 0043.

## A8xx LRZ reset and coherent-flush skip (0046, 0047), added 2026-12-08

Ported from Nova-Deck `b0af287`, where they are `0017` and `0018` (our 0017/0018 are the autotune
patches). Bodies identical; both apply at fuzz 0 on top of 0003-0045.

- **0046-tu-a8xx-reset-lrz-cntl-after-lrz-flush.patch** — Gustash, Droid-Deck/Drivers
  `patches/lrz/0001-tu-a8xx-lrz-reset-cntl-after-flush.patch` (at b3b8cd7), via armada stable `0020`
  (armada's numbering, not our 0020) and Turnip PR #1033 (merged 2026-12-06), never posted upstream.
  A workaround with no confirmed root cause: on A830 a later render pass can hang the GPU
  (`hangcheck`, `gpu lockup rb 2`), and `TU_DEBUG=nolrz` avoids it. This writes an all-default
  `LRZ_CNTL` after the LRZ flush in `tu_lrz_tiling_end()`, so no LRZ state from the finished pass
  carries over. Reported case: Persona 3 Reload hangs on save load (`vkd3d_queue` is the offending
  task). armada's test on an Odin 3: 38 map trips with no hang, where the build without it hung
  twice in 26. A8xx only.

  Not reproduced by Nova-Deck (2026-12-06, Odin 3, their `tools/mesa-synth` `lrz`): 5000 seeded
  iterations per driver, default and `TU_DEBUG=gmem`, of fast-cleared and LOADed depth passes
  followed by colour-only passes, empty passes, compute, depth-image clears and copies, with no
  hangcheck or GPU fault with or without it. Kept on the report above.

- **0047-tu-skip-flush-invalidate-of-host-coherent-memory.patch** — Dmitry Fuks, armada PR #1028
  (merged 2026-12-06), never posted upstream. `vkFlushMappedMemoryRanges` and
  `vkInvalidateMappedMemoryRanges` walk every cache line of each range (`dc cvac`/`dc civac`) even
  when the memory is `HOST_COHERENT`, which the spec says needs no maintenance. This skips any BO
  without `cached_non_coherent`. In 26.3.1 that flag is set in `tu_bo_init` for `HOST_CACHED`
  without `HOST_COHERENT`, and in `tu_bo_init_dmabuf` for every imported dma-buf, so everything
  skipped is either uncached write-combined or hardware-coherent (`MSM_BO_CACHED_COHERENT`).
  DOOM (2016, Vulkan) flushes five whole 64 MiB cached-coherent allocations every frame; on the
  Odin 3 that loop took about 5 ms each, one core on the critical path. armada's report: about 16
  to 60 fps with this. All GPUs; mesa main still walks the range.

  Nova-Deck's measurement (2026-12-06, `tools/mesa-synth` `coherent`, ms per 64 MiB flush): Odin 3
  (A830) coherent types 5.2 -> 0.000, cached non-coherent 5.2 kept; Pocket Max (A650) coherent
  types 1.9-2.2 -> 0.001, cached non-coherent 1.9 kept. On the A650 the stale-cache control loses
  ~137k of 262k words without the maintenance, and both drivers are exact with it, so the
  maintenance non-coherent memory needs stays. Not measured here.

Drop either when mesa takes an equivalent change.

## Tessellation past the tess BO on A8xx (0048), added 2026-12-08

- **0048-tu-freedreno-program-pc-tf-buffer-size-per-draw-on-a8xx.patch** — Nova-Deck's `0016`
  (#164, cab016214b), not upstream; mesa main still writes `PC_TF_BUFFER_SIZE` once. Body identical;
  applies at fuzz 0 on top of 0003-0047, and needs neither 0046/0047 nor Nova-Deck's `0015` (the
  freedreno half of the hull shader fix, which we do not carry).

  On a8xx a tess draw longer than one subdraw is split in two, and the hardware starts the second
  part's patch IDs at about `(PC_TF_BUFFER_SIZE / 2) / tess factor stride`, not at the subdraw size
  the driver programs. Turnip and freedreno write the register once, at `0x4040`, so the second
  part starts around patch 294 for quads, 411 for triangles and 685 for isolines. Times the TCS
  output stride, the TCS writes and TES reads land past the end of the `tess` BO: on the Odin 3 that
  is Turnip's GPU-read-only command-stream BO right after it (`WRITE`/`PERMISSION` faults) or
  unmapped space (`TRANSLATION`); a writable neighbour would take the writes silently. A draw that
  fits in one subdraw never faults. This writes the register with each tess draw, next to
  `CP_SET_SUBDRAW_SIZE`, as 2 × subdraw patches × factor stride, so the second part starts at the
  subdraw size. Turnip's own comment says the blob sets it per draw. A8xx only.

  Found and proved by Nova-Deck on 2026-11-29 on the Odin 3 (A830): with a subdraw forced to 200
  patches, 200 are clean and 201 fault; the first fault sits exactly on patch 294 (quads) and 685
  (isolines); with the register per draw, 0 faults in all three domains from 124 to 4096 patches and
  in the full Vulkan tess suite at 257 and 1024 patches (without it: 10 faults, +104 suppressed).
  The freedreno (GL) half is the same change: a draw whose TCS writes no outputs (Turnip computes a
  subdraw of 0 there) gets `0x4040` back, so it doesn't inherit an earlier draw's smaller size.
  Not measured here. Drop when mesa programs the register per draw.

## Hull shader programming in GL (0049), added 2026-12-08

- **0049-freedreno-modify-hs-programming-in-gallium.patch** — upstream 63edd5e7321 (mesa!45416,
  Qualcomm), after 26.3.1, unchanged (via Nova-Deck's `0015`, 1344ec751e): the freedreno (GL) half
  of 0027, the same change for GL. `PC_HS_PARAM_0` moves from `emit_vpc()` (`tcs_vertices_out`) to
  `setup_stateobj()`, as `MAX2(patch_control_points, tcs_vertices_out)`; `patch_control_points` is
  `b->key->patch_vertices`, already part of the program key. All our GPUs. Applies at fuzz 0 on top
  of 0003-0048. Not tested here; the reason to take it is the Turnip half's CTS hang on the
  A650 (4 control points in, 3 out). Drop at the bump that carries it, together with 0027.

## 16- and 8-bit storage on the Adreno 630 (0051), added 2026-12-13

- **0051-tu-enable-16-bit-and-8-bit-storage-on-a630.patch** — ours, not posted upstream. 0028's
  properties (`storage_16bit`, `storage_16bit_typed_only`, `storage_8bit`) on the A630 entry, for the
  AYN Odin (SDM845). Turnip as A630 and the Odin's stock driver (LineageOS, V@0502) both offered neither
  16- nor 8-bit storage, so DXVK 3 found no adapter; the A630 already has multiViewport. Upstream kept
  `storage_16bit` to "newer a6xx", whose 16-bit descriptor also serves 32-bit access (06000f42ede); the
  A630 is older and has no isam.v, the A610/A613 case, so typed-only is set without testing the A630
  without it. Applies at fuzz 0 on top of 0003-0050; on drm-shim Turnip as A630 reports both features.
  Not run on the GPU yet: the CTS 8- and 16-bit storage groups and the 8-bit compute check (0028's)
  are owed on the Odin once it boots Linux. Captures: `~/Documents/adreno-blob-captures/a630-odin`.

## Per-set descriptor limit with three-slot storage buffers (0052), added 2026-12-16

- **0052-tu-lower-maxPerSetDescriptors-for-three-slot-storage-descriptors.patch** — from
  armada-os/armada `11297d8e` (PR #1124, their stable `0033`), unchanged. 0026, 0028 and 0051 give a
  storage buffer a third 64-byte descriptor (192 bytes) on GPUs without isam.v, but
  `maxPerSetDescriptors` still divided the 1 GiB set size by two (8,388,608), so
  `vkGetDescriptorSetLayoutSupport` refused storage-buffer bindings of about 5.59M to 8.39M
  descriptors that the limit promised. CTS `dEQP-VK.api.maintenance3_check.descriptor_set` asks for
  exactly that. This divides by three wherever `storage_8bit` is set without `has_isam_v`: here the
  A650 (0026), the A610 and A613 (0028) and the A630 (0051), not only the a6xx gen3 its comment names.
  No game asks for a set that large. Applies at fuzz 0 on top of 0003-0051. On drm-shim Turnip with
  CTS 1.4.6.2, that test failed as A650, A610 and A630 (8,388,608 storage buffers refused) and passes
  with 0052 (limit 5,592,405); the A740 keeps 8,388,608 and passes. The shim has no A613 entry, which
  takes the same path as the A610. Drop together with 0026, 0028 and 0051.

## One wave's register file on the A613 (0053), added 2026-12-16

- **0053-ir3-keep-a-shader-s-registers-within-one-wave-s-register-file.patch** — ours (2026-12-11),
  not posted upstream. With merged registers (every a6xx and later) ir3's RA limit was RA_FULL_SIZE
  (48 vec4) on every GPU, but the A608/A612/A613 register file holds 32 vec4 for one wave
  (`reg_size_vec4`, freedreno_devices.py; 0028 keeps it): a compute shader with a 47-register
  footprint left room for no wave, the SP never started it and the submit hung (RG 55G1, SP and
  HLSQ busy, no SMMU fault; before kernel `0298` the recovery froze the SoC). The limit is now
  capped at `reg_size_vec4`, as the split-register path already is, so such a shader spills.
  Shaders whose pressure fits 32 vec4 compile as before: RA's target size already stopped there.
  Only GPUs with `reg_size_vec4` below 48 change, which here is the A613 of every SM4450 board.
  Mesa main (2026-12-16) still has the old limit. KGSL does not describe the register file; the
  size is Mesa's. Applies at fuzz 0 on top of 0003-0052. Not run under GL or Turnip yet.

## Fence deadlines unless paced (0054), added 2026-12-16

Written here 2026-12-08. msm raises the GPU clock for a fence with a near deadline (`msm_devfreq_boost`). GL waits set
one; Mesa's Vulkan syncobj waits never pass `DRM_SYNCOBJ_WAIT_FLAGS_WAIT_DEADLINE`, so a Vulkan game that
stalls the CPU on its own GPU work each frame (Dolphin) got no boost. armada PR #1056 does this in the kernel
for every blocking syncobj wait (their `0626`); we do it here instead, so capped games are left alone.

Blocking waits pass a deadline of now while the application is not paced by the swapchain. Time asleep in
acquire, present and present-wait (minus fence waits inside them) is measured per device over 250 ms windows:
above 10% the app counts as capped (vsync, gamescope's limiter) and gets no deadlines; below 5%, or with no
swapchain call for 500 ms, it gets them again. A game with its own limiter sleeps outside the swapchain and
still looks uncapped. Turnip's `tu_wait_deadline` drirc option: 0 never, 1 auto (default), 2 always.
Falls back to plain waits on a kernel or sync provider without deadlines. Deadlines are set only on fences
already submitted when the wait starts, as the kernel does.

Needs kernel `0233`: before it, msm ignored deadlines once fence numbers wrapped (after 256 submits).
Applies at fuzz 0 on top of 0003-0053; Turnip builds with it (arm64, no warnings). Not run on hardware. Test owed: Dolphin should boost, a game capped at 30 should
keep today's GPU clock, an uncapped GPU-bound game should not lose fps.

## Draws with long fragment shaders on the Adreno 650 (0055), added 2026-12-19, reworked 2026-12-20

- **0055-tu-emit-events-after-long-fragment-shaders-on-a650.patch** — ours, posted upstream as a draft (MR 47656).
  Issue #81: the Belmont's Curse demo on the Pocket Max takes SMMU faults (SP, TP) and hangs at
  random. In the devcoredumps one of the A650's three shader processors still holds an earlier,
  long fragment shader's instruction cache layout and constants after a switch.

  Turnip now does what the stock Android driver does: once the device has used a fragment shader
  of 42 instrlen units or more, it emits two DEBUG_LABEL events before every new program until the
  device is destroyed. `fs_switch_label_instrlen` (42, A650 only); `FD_DEV_FEATURES=fs_switch_label_instrlen=0`
  turns it off. The stock rule comes from libwrap captures of a test that switches between fragment
  shaders of chosen lengths on the Pocket Max (stock Android 13, driver 0x8030d000;
  `~/Documents/adreno-blob-captures/a650-pocketmax-android/vklongfs/`): 41 units never turns it on,
  42 does; constants play no part; it outlasts render passes, command buffers, submits and idle; a
  new VkDevice starts without it. In `vulkan.adreno.so` the two events are one constant written at
  the start of the fragment program state, enabled per chip for A620, A621, A622, A650 and A660.
  The first version emitted one event when the previous and the new shader added up to more than
  64 units.

  gfxreconstruct replay of the game: events on 7 of 7 passes completed with no fault, off 6 of 6
  completed with one SP fault (one rerun of the earlier rule's A/B, where the event arms completed
  19 of 19 and off 14 of 20). On a real frame the two events come before all 3266 program changes
  and before none of the other 17232 draws; fps unchanged. A play test of the game is owed.

  Not covered: GL, Turnip's clear and blit draws, the other chips the stock driver enables it for.
  Applies at fuzz 0 on top of 0003-0054.

## No BV pipe and 32x16 bins on the A710, A720 and A722 (0056, 0057), added 2026-12-20

- **0056-tu-Keep-bin-restore-and-synchronization-on-BR-on-GPU.patch**
- **0057-freedreno-Use-32x16-GMEM-tile-alignment-on-A710-A720.patch**

  Backports of Mesa MR 47662 (Artem Peshkov, open; head `6aebe0728`), replacing armada's 0045. 0056
  adds a `has_bv` prop, false on the A710, A720 and A722, and keeps Turnip on BR there: no second
  (BV) bin preamble, no BV thread switches, no BV/BR counters and no concurrent binning. 0057 lets
  the tile solver use 32x16 bins on the same three GPUs.

  These GPUs have no BV pipe. KGSL (`qualcomm-linux-kgsl` 059b0b0) puts gen7_3_0, gen7_14_0 and
  gen7_17_0 in `adreno_is_gen7_no_cb_family()` and gives them no BV setup, but still sends them a BV
  timestamp write that BR then waits on, so packets meant for BV run on BR. Turnip's reduced BV bin
  preamble so replaced the BR one, and a bin resumed after preemption without its CCU and
  RB_BUFFER_CNTL/RB_CLEAR_TARGET state (armada: CCU faults at iova 0, flickering tiles). Kernel
  `0292` is the A722's kernel side.

  The stock A722 driver on the Duo (`~/Documents/adreno-blob-captures/a722-rp-duo/README.md`, "GMEM
  bin sizes") registers one bin preamble, switches only to BR with concurrent binning off or to
  both, and bins at 160x272, 224x192, 320x272 and 320x544: widths in steps of 32, heights of 16.

  Port to 26.3.1: these GPU entries have no `gmem_size` here, and there is no
  `tu7_wait_for_rb_done()`; the BV wait that function holds on main is inline in
  `tu_clone_trace_range()` and gets the same `has_bv` check. On the A722 `has_bv = False` joins
  0044's props.

  Checked on drm-shim as 722 (`a722-rp-duo/captures/turnip-mr47662/`): one 151-dword bin preamble,
  threads only BR with concurrent binning off, no CP_BV_BR_COUNT_OPS, in default, GMEM and sysmem.
  With the MSAA/blend test the blob's 160x272 (1080p, 4x) and 224x192 (720p, 4x) bins come out the
  same; 1080p with depth bins at 320x544, as the blob does. `TU_DEBUG=forcecb` changes nothing on
  the 722; the 730 still registers both bin preambles and uses BV threads and counters.

  Not run on hardware; the A710 and A720 are untested. Still held from armada: no-LPAC (the stock
  A722 driver writes the LPAC CS registers that `has_lpac` controls), no-UAV-UBWC and the a7xx gen1
  no-early-preamble patch. Their 32-row A722 tiles (`0009`) disagree with the stock driver. Applies
  at fuzz 0 on top of 0003-0055 without 0045. Drop both when Mesa carries MR 47662.

## A735 registers from the stock blob (0058), added 2026-12-23

- **0058-freedreno-a735-registers-from-the-stock-blob.patch**

  Mesa gives FD735 (0x43030B00, the Anbernic RG DDS) the Adreno X1-45's register table. The stock driver
  (Android 16, `~/Documents/adreno-blob-captures/adreno22-rg-dds/README.md`) writes four of those registers
  differently and leaves EOLM/EOGM off:

  | | Mesa (X1-45) | stock |
  |---|---|---|
  | SP_CHICKEN_BITS | 10001402 | 10000400 |
  | TPL1_DBG_ECO_CNTL1 | 00040724 | 00040700 |
  | UCHE 0E11 | 00000000 | 00000080 |
  | UCHE 0E12 | 00000000 | 40000000 |

  0058 gives the 735 its own entry with the stock values; the X1-45 and 0x43030E01 keep theirs. 36 of the table's 38
  registers then match every capture. Stock changes the other two, RB_CCU_DBG_ECO_CNTL and PC_MODE_CNTL, within a
  frame, as on the A722, so they stay as they are.

  UCHE 0E12 is KGSL's `UCHE_DBG_CNTL_1`: KGSL sets the same bit 30 when LPAC is on, "to fix lock up issue when BR/BV event
  fifo is full" (`adreno_gen7.c:739`, and in the device's own `msm_kgsl.ko`). KGSL does not write the other three.

  EOLM/EOGM stay off: none of the shaders in 35 stock captures has either flag. The same test programs on stock drivers
  give both flags on the A740 and A830, `(eogm)` alone on the A750 and neither on the A722.

  Runs on the RG DDS. Applies at fuzz 0 on top of 0003-0057. Drop when Mesa has the 735's values.

## LRZ flush after the clear at pass start (0059), added 2027-01-01

- **0059-tu-lrz-flush-lrz-after-the-clear-at-the-start-of-a-render-pass.patch** — ours, not posted upstream yet.
  Moving Out (D3D11, DXVK) draws its scene, then clears the same depth buffer and draws the dialogue box in a
  second sysmem pass. On the Retroid Pocket 5 (A650) most of the box was missing: only 8x8 blocks along the edges of
  scene objects were drawn. Turnip sent `LRZ_CLEAR` without an LRZ flush, so the box was tested against the scene's LRZ.

  The stock drivers flush LRZ after the clear on the A650, A740, A750 and A830 (`~/Documents/adreno-blob-captures`,
  the `blob-1080p-20draws-depth` captures). Upstream flushes only in `tu6_clear_lrz_partial`.

  Tested on the Retroid Pocket 5 with a driver that switches the flush while the game runs: three rounds off and on, the
  box was broken each time without it and complete each time with it. A wait for idle on top changed nothing.

  `vklrz` (`~/Documents/adreno-blob-captures/tools/vklrz`) shows it without the game: two passes clear and reuse one
  depth buffer, and the second starts with a full-screen draw without depth test, as the game's does. On the A650 the
  old driver was wrong in 10 of 10 runs in sysmem, GMEM and GMEM with binning forced; with the patch 0 of 10. Without
  that first draw both are right. On stock Android (driver 0x802ea000) the same program is right in 20 of 20 runs: the
  blob sends `LRZ_CLEAR`, then `LRZ_FLUSH_INVALIDATE`, and keeps the LRZ test on for the draws. Its captures are sysmem
  only. Results: `a650-rp5/captures/vklrz/README.md` in the same archive.

  Cost: none measured over 100 passes per command buffer (sysmem and GMEM); with binning forced, short runs were 4-9 us
  per pass slower (of 455 us), which may be noise. Other GPUs were not run.

  CTS 1.4.6.2 on the A650 with this patch, no failures: 241,542 cases that touch render passes, depth and draws with
  binning forced (149,822 passed, the rest unsupported, one flake that then passed 40 of 40 runs with and without the
  patch), the same list without the MSRTSS cases in sysmem and with the driver choosing (148,627 passed in each), and
  every 40th case of the whole CTS (24,193 passed). The MSRTSS cases reset the device in sysmem; see 0060.
  Applies at fuzz 0 on top of 0003-0058. Drop when Mesa flushes here.

## Images that reuse memory on a6xx (0060, 0061), added 2027-01-01

Both are ours and not posted upstream yet. Vulkan lets an app bind several images to the same memory and use them in turn,
if it transitions each from UNDEFINED. MSRTSS (VK_EXT_multisampled_render_to_single_sampled) does the same inside Turnip,
with hidden images. Two things went wrong on the A650 when such a pass rendered in sysmem, which the driver also picks by
itself. The image driver has both bugs.

- **0060-tu-reset-the-ubwc-flags-of-undefined-d16-images-on-a6xx.patch** — a D16 image that starts with UBWC flags of an
  older image resets the whole device, with nothing in the kernel log. D24 and D32 do not. The patch clears the flags on
  the transition from UNDEFINED, and keeps the hidden MSRTSS D16 images uncompressed. Flushing caches without clearing the
  flags still resets; so does clearing them only on a depth clear. The stock driver gives D16 images private memory and
  never uses what the app binds.
- **0061-tu-write-back-uche-when-image-contents-become-undefined.patch** — LRZ sits in the depth image's memory and is
  written through UCHE. The old image's LRZ fast-clear data could be written back over the new image: wrong pixels on large
  images of any depth format, and the CTS failure `multi_renderpass.*_r32g32b32a32_uint_d16_unorm.random_264` with its
  dynamic_rendering twin. CACHE_CLEAN alone fixes it, CACHE_INVALIDATE alone does not. The stock driver also writes UCHE back
  around its LRZ clear.

  Test program: `~/Documents/adreno-blob-captures/tools/vkalias`, clean with both patches in sysmem and default mode, and on
  stock Android. CTS results are in its README. The CTS pair that first showed the reset is
  `...multi_renderpass.*_r16g16b16a16_sint_d32_sfloat_s8_uint.random_703`, then
  `...dynamic_rendering.clear_attachments.*_r16g16b16a16_sint_d16_unorm.2x.ds_resolve_sample_zero.whole_framebuffer`.
  Only the A650 was run. 0060 is limited to a6xx; 0061 applies to all.
  Cost in Moving Out (first level, both patches in use, switched on and off while it ran): 18.93 ms of GPU time a frame
  without and 18.92 with at 587 MHz, 16.51 and 16.51 at 800 MHz; no measurable difference.
  They apply at fuzz 0 on top of 0003-0059.
