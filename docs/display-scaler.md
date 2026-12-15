# Display scaler (QSEED)

The display controller (DPU) scales planes with its QSEED scaler, for example a game rendered at 720x1280
and upscaled to the panel. RetroForge programs it the way stock Android does on each SoC. The rules and
values below were read from the stock Android composer on each device (its `scaler_v2` and `lut_sep` plane
properties), not taken from the downstream kernel: the downstream SDE driver programs whatever the composer
hands it and has no defaults of its own.

| SoC | QSEED | Read on | Kernel patch |
|---|---|---|---|
| SDM845 | 1.3 | AYN Odin M0 (LineageOS), 2026-12-13 | 0353 |
| SM6115 | 3.0 | MANGMI Air X, 2026-12-15 | 0354 |
| SM8250 | 3.0 | MANGMI Pocket Max, 2026-12-15 (rules used for every SM8250 board) | 0354 |
| SM4450 | 3.1 | Anbernic RG 55G1, 2026-12-15 | 0354 |
| SM8550 | 3.2 | AYN Odin 2 Portal, 2026-12-15 | 0354 |
| SM8650 | 3.3 | KONKR Pocket FIT, 2026-12-15 | 0354 |
| SM8750 | 3.4 | KONKR Pocket FIT Elite, 2026-11-16 | 0354 |
| SM7750 (Eliza) | 3.4 | Retroid Pocket Duo, 2026-12-15 | 0354 |

## Rules on QSEED3 3.x (0354)

| | Upscale (no axis shrinks) | Downscale |
|---|---|---|
| Filter | 2D edge-directed over table 0; 45 degree and corner detection from 3.3 on | separable |
| Table | 0 | by ratio: 1 below 1.25x, then 2, 3, 4, 5, 6, 7, 8 from 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5x |
| Detail enhancer | on, with the profile below | off |
| Preload x/y | 6/2 from 3.2 on, 4/2 before | 7/3 from 3.2 on, 5/3 before; one more past 3x |
| Alpha filter | 3 on layers with alpha, 1 on opaque ones | the same |
| Low-pass blend | 0x3FF00000 from 3.2 on, not written before | the same |

The table set is the composer's `lut_sep` blob, byte-identical on all seven 3.x SoCs. Preload and initial
phase go per axis, so a plane that upscales one way and not the other gets each axis's own values.

Not modelled:

- **Split planes.** When a plane is split across two pipes (2x+ downscales on SM8250, SM8550 and later, and
  dual-mixer panels), stock starts the right-hand pipe 3 (SM8250) or 5 (SM8550 and later) source columns early
  and adds that to its preload. msm splits at the middle with no overlap.
- **Rotated pipes.** Stock had no reads behind the inline rotator. A rotated pipe keeps the phase 0 and
  preload 7 that kernel 0341 measured with a writeback capture.
- **Past 3x.** Stock composes 3x and larger downscales on the GPU (SM4450 from 2.5x, SM6115 from 2x). We let
  the DPU scale them, with table 7 or 8.

## Detail enhancer and direction filter

All of these are `msm` module parameters. msm is built in, so they are `msm.<name>=` on the kernel command line
(per board in `boot/boards.map`) or `/sys/module/msm/parameters/<name>` at runtime, applied on the next
commit that programs the scaler. The defaults are stock's values, the same on every SoC read. The
descriptions are those of the stock header (`sde_drm.h`).

| Parameter | Default (stock) | Range | What it is |
|---|---|---|---|
| `dpu_de` | on | bool | Detail enhancer on scaled planes |
| `dpu_de_unscaled` | off | bool | Also sharpen 1:1 planes. Stock never does. |
| `dpu_de_dir` | on | bool | Edge-directed filter on upscales |
| `dpu_de_dir_weight` | 217 | 0-255 | Directional weight (QSEED 2.4 and later) |
| `dpu_de_sharpen1` | 12 | -256-255 | Sharpening strength for noise |
| `dpu_de_sharpen2` | 12 | -256-255 | Sharpening strength for context |
| `dpu_de_clip` | 4 | 0-7 | Clip coefficient |
| `dpu_de_limit` | 3 | 0-15 | Limit factor |
| `dpu_de_thr_quiet` | 0 | 0-255 | Quiet zone threshold |
| `dpu_de_thr_dieout` | 1023 | 0-1023 | Die-out zone threshold |
| `dpu_de_thr_low` | 40 | 0-1023 | Linear zone left threshold |
| `dpu_de_thr_high` | 512 | 0-1023 | Linear zone right threshold |
| `dpu_de_prec_shift` | 4 | 0-7 | Precision |
| `dpu_de_blend` | 15 | 0-15 | Ratio of the two unsharp mask filters. Not on SDM845: its stock driver has no such field, so 0353 keeps it at 0. |
| `dpu_de_adjust_a` | 102,0,-8 | 3 x -512-511 | Mapping curves A coefficients |
| `dpu_de_adjust_b` | 0,16,32 | 3 x -512-511 | Mapping curves B coefficients |
| `dpu_de_adjust_c` | 0,0,-2 | 3 x -512-511 | Mapping curves C coefficients |
| `dpu_filter_lut` | on | bool | Stock's filters and tables. Off: bilinear, with the enhancer on every scaled plane. |
| `dpu_nearest` | off | bool | Nearest-neighbour table on QSEED 2.4 and later, in place of stock's rules |

Values are clamped to their register fields. Stock leaves the enhancer off on downscales (SDM845 from a
1.25x downscale), and so do 0353 and 0354, whatever these parameters say.

## Per-board values

Only exceptions go in `boot/boards.map`:

| Board | Args | Why |
|---|---|---|
| MANGMI Air X (MQ65, MQ66, MQ66B) | `msm.dpu_de_sharpen1=2 msm.dpu_de_sharpen2=2` | Games reach the panel as a 720x1280 plane upscaled 1.5x, and stronger sharpening looked overdone. Picked on the MQ66 by eye (2026-12-09); kept at 2/2 with the rest of the profile stock's (2026-12-15). |
