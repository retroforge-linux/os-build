# gamescope against the Snapdragon Game Developer Guide

Checked 2026-11-03 against Qualcomm's Snapdragon Game Developer Guide, 80-78185-2 Rev AN (the PDF,
and the docs.qualcomm.com pages of the same guide), mainly "Adreno GPU on Mobile: Best Practices"
and the Kryo CPU guide. The tree checked is the one we build: Valve gamescope 3.17.0 plus
`packages/gamescope/patches` in `source.pin` order.

The guide is written for Qualcomm's own driver. We run Mesa turnip, so each item was checked against
turnip 26.2.6 (`packages/mesa`) before calling it a gap. Hardware advice (GMEM, UBWC, fragment over
compute, fp16 ALU) applies to us. Advice about how the proprietary driver compiles or schedules does
not always apply.

## Already in line

| Guide | Where it is in gamescope |
|---|---|
| Prefer fragment shaders to compute. Invalidate early (no GMEM loads) | `0019` `--composite-graphics` on every board: one fullscreen triangle, `LOAD_OP_DONT_CARE` / `STORE_OP_STORE`, rotation done in the shader |
| Maximize UBWC: no STORAGE, LINEAR or host access on hot images | `0019` output images are attachment-only (turnip has no UAV UBWC before a7xx), `0026` keeps the upscale cache compressed, `0050` splash takes the plane's modifiers |
| Use pre-rotation. Rotation and blits on the 2D hardware | Mesa `0002`-`0013` (client pre-rotated presents) + `0035` scanout of them, `0027`/`0028`/`0034` `VK_QCOM_rotated_copy` blits |
| Upscale: ANF, then SGSR, then blits | Valve 3.17.0 has SGSR1 (`8543837`), and `0071` makes it one pass. ANF needs A850+ and Qualcomm's SDK |
| Half precision | Valve: fp16 EASU / NIS, mediump SGSR |
| Combined image samplers | All layer slots are `COMBINED_IMAGE_SAMPLER` |
| Specialisation constants instead of uber-shader branches | Layer count, YCbCr mask, colourspaces and EOTF are spec constants |
| No `discard`, no depth writes | None in any composite shader |
| Swapchain FIFO with `minImageCount` 3 | WSI layer defaults to 3 images, and gamescope runs FIFO itself (MAILBOX goes to the driver). FIFO is forced while a frame limit is set |
| No CPU-side Vulkan allocator | Memory is allocated per image |

## Not applicable on turnip

| Guide | Why it does not apply |
|---|---|
| Image layouts as specific as possible | gamescope keeps everything in `GENERAL`. turnip derives feedback loops from input attachments, not layouts (`tu_render_pass_check_feedback_loop`) |
| Avoid `MUTABLE_FORMAT_BIT` | gamescope sets it for the UNORM/SRGB pair only, with a format list. turnip keeps UBWC for it (`tu6_mutable_format_list_ubwc_compatible`) |
| `VK_EXT_device_fault` on device lost | turnip 26.2.6 does not expose the extension |
| `LINK_TIME_OPTIMIZATION_BIT` | gamescope builds monolithic pipelines, not libraries |
| Uniform buffers rather than push constants | Already UBOs (the upload ring). The 8 KB constant-RAM figure is the blob's |
| LPAC | Needs a low-priority compute-only queue. Nothing gamescope runs should be low priority |

## Gaps, and what changed

- **Pipelines built mid-frame.** The guide wants every `vkCreate*Pipelines` at init. `0019`'s fragment
  pipelines are built lazily on the compositor thread, and the compute precompile covers part of the
  keys. **`0070`** logs every lazy build with its key and time. **`0072`** builds the keys the Air X
  logged on a thread of their own, as soon as the output format is known.
- **SGSR was two passes.** The first was compute, into a STORAGE scratch image (not UBWC before a7xx),
  and RCAS with the composite followed it. Qualcomm's own shader upscales and sharpens in one pass.
  **`0071`** does the same: SGSR samples the game inside the composite, on the graphics pipe, with no
  scratch image. It first shipped here as a fragment version of the first pass, and that is what the Air X
  results below measured.
- **The rest of the upscale and blur first passes are still compute** (EASU, NIS, blur first pass,
  RGB to NV12 for captures). Port only if a measurement shows them.

## SGSR in one pass (2026-12-22, timed on the Pocket Max 2026-12-29)

What turnip 26.3.1 compiles for the A610. Waves is how many the core can keep in flight; more is better.

| shader | instructions | texture reads | registers | waves |
|---|---|---|---|---|
| two passes: SGSR | 335 | 13 | 12 | 2 |
| two passes: RCAS + composite, game alone | 531 | 22 | 6 | 4 |
| one pass, game alone | 423 | 5 | 4 | 6 |
| two passes: RCAS + composite, one overlay | 1061 | 45 | 6 | 4 |
| one pass, one overlay | 997 | 29 | 6 | 4 |
| one pass, game alone, colours changed by the shader | 755 | 22 | 6 | 4 |

These count the whole shader. Most pixels run far less of it: a flat one stops after about 30
instructions and 2 reads, and one that no overlay covers skips the colour work. The A650 compiles to
nearly the same counts, with 16 waves for the game alone.

Explicit fp16 (`float16_t`) is not worth a shader of its own: turnip honours `mediump`
(`mediump_16bit_alu`), and the two came out at 331 and 335 instructions with the same registers.

## Pocket Max results (2026-12-29, one-pass SGSR)

MANGMI Pocket Max, SM8250 / A650, image `9b9033df`. 1280x720 to 1920x1080, the game alone, `composite_timing`, ms per
composite. Run off screen beside the session: a `--backend sdl` gamescope with the session's composite flags inside a
`--backend headless` one (headless draws nothing itself), so its output is 8-bit (format 44), not the session's 10-bit
scanout image. The clock was held by rewriting devfreq's limits, which PowerStation keeps resetting.

| picture, GPU clock | linear composite | SGSR | FSR (EASU + RCAS) |
|---|---|---|---|
| flat, 800 MHz | 1.37 | **0.38** | 3.25 (1.65 + 1.59) |
| game-like detail, 800 MHz | 1.91 | **0.54** | 3.81 (1.65 + 2.16) |
| per-pixel noise, 800 MHz | 5.88 | **0.67** | 9.74 (1.66 + 8.08) |
| game-like detail, 441 MHz | 3.4 | **0.92** | 6.72 (2.91 + 3.82) |

SGSR beats even the linear composite because the game's pixels stay raw: the other two go through the colour LUTs.
Display scaling still costs no GPU time, since the plane does it. In captures of the three outputs SGSR had Display's
shapes and colours. Not timed: overlays over the game, night mode, a real game.

First boot, empty cache: `precompiled 12 of 12 session pipelines in 1515 ms`. One was built lazily, the boot splash's
first frame (BLIT, format 58, one layer, LINEAR, 113 ms): it is asked for as the thread starts, so listing it would not
help. Warm, each took 0.3 to 1.1 ms.

## Air X results (2026-11-04, SGSR still two passes)

MANGMI Air X, A610, image `6ca5eaf`. Its gamescope inputs match `main`, so the test binary differed
only by `0070` + `0071`.

**`0071`, timed with `composite_timing`.** gamescope ran standalone with the session's flags
(`-W 1920 -H 1080 -w 1280 -h 720 --composite-graphics --composite-blit
--force-composition-rotation`) and `vkcube` at 1280x720 as the only client. The GPU was pinned at
1050 MHz. Times are the average per composite, in ms:

| pass | Valve, all compute | `0019` (stock) | `0019` + `0071` |
|---|---|---|---|
| SGSR pre-pass | 4.76 | 4.97 | **3.68** |
| RCAS after SGSR | 16.10 | 15.13 | 15.38 |
| SGSR frame | 20.86 | 20.10 | **19.05** |
| FSR frame (control) | 42.3 | 41.1 | 41.2 |

The fragment SGSR pass is 26% faster than the compute one, and the SGSR frame is 9% faster than
Valve's all-compute path. FSR, which `0071` does not touch, does not move. RCAS reading the now-UBWC
scratch image is 0.25 ms slower, which is less than the 1.3 ms saved. The image was not compared
pixel for pixel: a screenshot runs the compute path, so it cannot show the fragment pass.

**Either two-pass filter is too slow for 60 Hz on the A610.** An upscaled frame costs 19 ms (SGSR) to
41 ms (FSR). RCAS alone is 15-16 ms on either pipe, more than a 16.7 ms frame. The session already
renders at 1280x720 (`-w 1280 -h 720`) and lets the plane scale it for free (the default linear
filter, nothing composited). Keep SGSR and FSR off on this SoC, or offer them only with a warning.

**`0070`.** With `~player/.cache/mesa_shader_cache` moved aside, the one fragment pipeline `0019`
builds at startup (BLIT, format 58, LINEAR) took **323 ms** on the compositor thread. Warm, it took
0.3 ms. At OpenGamepadUI's home screen nothing else was built lazily: the base is blitted and
scanned out, and OGUI's window is not scaled, so a filter switch or a screenshot needs no new
pipeline.

**vkmark, a GPU-bound client.** `vkmark` 2025.01 from the pinned `extra` snapshot ran at 1280x720,
MAILBOX, with five 6 s scenes, under the same standalone gamescope and a fresh shader cache per run:

| filter | vkmark score, stock | vkmark score, `0071` | SGSR / FSR pre-pass | frame |
|---|---|---|---|---|
| linear (the plane scales) | 423 | 432 | none | none |
| SGSR | 143 | 147 | 4.83 to **3.25 ms** | 19.99 to **18.60 ms** |
| FSR | 100 | 107 | 26.1 ms both | 41.3 ms both |

The score moves about 5% between identical runs, so `0071`'s score gain is within noise. Its
pre-pass gain (-33% under load) is not. What the table shows on this SoC: turning on SGSR costs a
GPU-bound game two thirds of its frame rate, and FSR three quarters.

The cold-cache lazy builds of those runs are the list `0072` builds ahead:

| pipeline | when | cold |
|---|---|---|
| fragment BLIT, format 58 (A2R10G10B10), 1 layer, LINEAR | session start, `0019`'s check | 278-323 ms |
| fragment RCAS, format 58, 1 layer | first upscaled frame (SGSR or FSR) | 233-245 ms |
| fragment SGSR (`0071`), format 44 (B8G8R8A8) | first SGSR frame | 47 ms |
| compute EASU, 1 layer | first FSR frame: the precompile thread had not reached it yet | 440 ms |

Each costs this once per shader cache. The cache lives in `/home` and is keyed by the Mesa build, so
the hitch comes back once after each Mesa update.

**`0072` builds that list ahead.** The test started on the linear filter and switched 12 s in, the
way a menu toggle would. Each run had a cold cache:

| switch to | built on the compositor thread, `0071` | built on the compositor thread, `0072` |
|---|---|---|
| SGSR | SGSR 35 ms + RCAS 247 ms | none |
| FSR | EASU 326 ms + RCAS 225 ms | none |

`0072`'s thread logged `precompiled 6 of 6 session pipelines in 1726 ms` (and 1846 ms), off the
compositor thread. vkmark scored the same either way (225 / 226, 194 / 196). A real session start
on `0072` with the player's own cache logged 1579 ms. That cache never had RCAS, SGSR or EASU in it,
because stock use never builds them. It needed no other lazy build, and OpenGamepadUI came up
normally. Switching the filter at launch (`-F sgsr`) still races the thread, because the first
upscaled frame arrives about a second after start. A menu toggle never does.

**Overlays over a game** (added 2026-12-22, from the code and the Mac VM's log). The quick bar and
MangoHud are each one more layer, and the layer count is part of the key. Every 8-bit window counts as
colourspace 0, on a board as in the VM, so the keys are RCAS and BLIT with 2 and 3 layers, mask 0, and
SGSR with 1 to 3. With them on the list, `0072` builds 12 pipelines, or 14 where the overlay images have
a format of their own. A cold build of the longer list has not been timed on a board.

EASU had to be on the list because Valve's own precompile never hits for it. `compileAllPipelines()`
loops `blur_layers` from 1, and a frame asks for every non-blur compute shader with blur 0.

**Not caused by these patches: gamescope aborts on session stop.** Three of today's
`systemctl stop retroforge-session` runs ended in SIGABRT from the stock binary. seatd's connection
broke mid-shutdown (`Unexpected response: expected background event`), and then wlroots asserted:
`wlr_session_destroy: Assertion 'wl_list_empty(&session->events.active.listener_list)' failed`.
Patch `0056` fixes it by closing the KMS device under the wlserver lock (stock aborted on 7 of 32
stops, `0056` on none of 20).

**Mesa disk cache.** `~player/.cache/mesa_shader_cache` (16 MB) dates from the card's first boot,
and the image has been updated since, so the cache survives reboots and image updates.

Gotchas from the run:
- gamescope logs as `bash[<pid>]` in the PAM session scope, not under `-u retroforge-session`. Use
  `journalctl _PID=$(pgrep -x gamescope)`.
- Tagging a test window with an appid from OGUI's `GAMESCOPECTRL_BASELAYER_APPID` list (413091)
  crashed OpenGamepadUI (SIGSEGV twice, and the session restarted).
- A standalone gamescope killed with `-9` leaves root-owned `/tmp/.X*-lock` files. The next session
  then comes up on other display numbers.

## Settings in OpenGamepadUI

While a game runs, the quick bar's Performance card has an **Upscaling** list and a **Sharpness** slider
(the RetroForge plugin's `upscaling.gd`):

- **Display**, the default: the display's own scaler. Nothing is composited for it. The slider is then
  the DPU's detail enhancer (kernel patches 0350/0351, `msm.dpu_de_sharpen1/2`), 0-16, at no GPU cost.
  Until it is moved the board's own strength holds (8, or what `boot/boards.map` sets).
- **SGSR** and **FSR**: gamescope upscales on the GPU every frame. The slider is SGSR's own edge sharpening,
  or the RCAS pass that follows FSR, 20 the sharpest.

Both are kept per game, whether or not the device is charging, and end with the game. They go to
gamescope through `gamescopectl scaling_filter` and `scaling_sharpness`. `usr/lib/tmpfiles.d/retroforge-display.conf`
opens the two display parameters to the video group; the strength the boot started with is kept in
`$XDG_RUNTIME_DIR/retroforge-display-sharpness`, so a shell that restarts mid-game does not take a
game's strength for the board's. On SM6115 and SM4450 the list says that SGSR takes some of the GPU's
frame rate and FSR most of it (the vkmark table above, for FSR).

A game is scaled only when it draws below the screen's size. That size is set elsewhere: Settings >
Display > Game resolution, and per game in Game settings > RetroForge.

## Still to check

The Air X (A610) has been measured. Next come an a6xx SM8xxx board (SM8250, A650) and an a7xx board.

1. **The Upscaling list and the slider, by hand.** In a game below the screen's size, pick SGSR and FSR
   and move the slider. Relaunch the game: the choice should be kept. Leave it: the menus should be on
   Display again.
   With Display, move the slider across its range on a 720p game and look at the panel. That decides
   whether 0-16 is the right range for the enhancer, and where halos or ringing start; 0350 notes
   that the curve has never been tuned on upscaled content.
2. **What is still built lazily (`0070`), and what the longer list costs.** Clear the cache with
   `rm -rf ~player/.cache/mesa_shader_cache*` and restart the session. Read `precompiled N of M` for
   the thread's time, and check that it does not delay the shell's start. Then open the quick bar and
   the performance overlay over a game, with each filter. None of that should log a `lazily built` line
   (`journalctl _PID=$(pgrep -f '^gamescope ')`). A cursor, a video, a 10-bit game and HDR may: add
   what turns up often.
3. **The one-pass SGSR on the Air X.** Time it as in the table above (`composite_timing`, vkmark), then in a
   real game: `vkcube` is mostly flat, where SGSR skips its expensive part. Do it with the game alone, with
   the performance overlay, with the quick bar, and with night mode on. Then reword the list's note in
   `upscaling.gd` (`COSTLY_ABOUT`). Look at the picture next to Display and FSR, with the slider at both ends.
4. **The other GPUs.** SM8250 is done (above). Run the same timings (`gs-vkmark`-style, standalone, GPU pinned) on
   an a7xx board. That decides whether the cost note covers more SoCs, and whether FSR and SGSR can
   hold 60 Hz there.
5. **Why RCAS costs 15 ms at 1080p on the A610.** Only FSR runs it now. Valve measured 276 us on an A750. Try it without
   the rotated output (the landscape Air Y) and with the colour LUTs off, to see which part costs.
6. **GMEM or sysmem for the composite.** turnip's autotune picks the mode for the one-triangle pass.
   A/B `TU_DEBUG=sysmem` and `TU_DEBUG=gmem` with `composite_timing`.
7. **UBWC on the hot images.** Use `TU_DEBUG=perf` over a session, and expect no UBWC disable on
   output, splash, cursor or upscale images.
8. **Half precision in the composite.** `fs_composite_*` is fp32. Try RelaxedPrecision on the SDR
   path, and check banding on a gradient and on 10-bit output before keeping it.
9. **CPU placement (Kryo guide: the render thread on the fastest core).** Check where gamescope's
   compositor thread runs under load: `ps -L -o tid,psr,comm -p $(pgrep -f '^gamescope ')`. Check it
   again under the scx scheduler. Also check whether the `gamescope-shdr` and `gamescope-gfxp`
   builds at session start delay OpenGamepadUI's start.
10. **Unthrottled games.** A game that asks for MAILBOX or IMMEDIATE renders frames that are never
    shown. Measure power against the same game with a frame limit, which forces FIFO.
11. **Upstream.** Report Valve's precompile key bug (`blur_layers` from 1). Offer `0071`, since it
    helps any Adreno.
