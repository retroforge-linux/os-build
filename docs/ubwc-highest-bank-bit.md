# UBWC highest bank bit (HBB)

Kernel patches `0407` and `0408` (`kernel/patches/`). Written 2026-12-18 from the SM8250 Pocket Max
(A650, LPDDR4X), where mainline programs 16 and Qualcomm's drivers use 15.

## What it is

UBWC spreads a surface's macrotiles over DRAM banks. The GPU, the display, video and camera have to
agree on which system-address bit is the highest bank bit, or a buffer one of them writes reads back
wrong in another. Mainline keeps one value per boot in `drivers/soc/qcom/ubwc_config.c`
(`qcom_ubwc_config_get_data()`). It is programmed into Adreno (`RB/TPL1/SP/UCHE` NC mode), MDSS
`UBWC_STATIC`, DPU SSPPs, our offline rotator (`0385`) and iris on HFI gen2 firmware (not SM8250:
see "Gap: SM8250's video firmware"), and given to userspace as `MSM_PARAM_HIGHEST_BANK_BIT` (Turnip
uses it for UBWC layouts).

## The hardware rule

Qualcomm's DDR driver for SM6115/QCM2290/SM4350 computes it as:

    HBB = bank bits + channel-interleave bit + column bits + byte-address bits - 1

`BOOT.XF.4.1/QcomPkg/SocPkg/KamortaPkg/Library/DSFTargetLib/boot/ddrss/src/common/ddrss.c:312-327`
(`IOCTL_CMD_GET_HIGHEST_BANK_BIT`); the same per channel and rank in
`QcomPkg/Library/DDRLib/common/params/v4/ddr_params.c:659,664` (`BANK_BITS 3`, `ddr_params.h:45`).
LPDDR4X x16 channel, 2-channel interleave: 3 + 1 + 10 + 1 - 1 = 14 (the SM6115 table value).

What changes between DRAM types is the bank count: LPDDR4/4X have 8 banks, LPDDR5/5X 16 (one more
address bit). The column count is fixed for both. The interleave layout is fixed per SoC. So on one
SoC the LPDDR4X value is the LPDDR5 value minus one. Ranks don't enter for LPDDR4/5; LPDDR3's column
count varies with density, which is why old KGSL read a per-rank value from the DT for A610/A702 on
LPDDR3 (`lineage-qcom-sm8250/drivers/gpu/msm/adreno_a6xx.c:171-183`).

## Where Qualcomm's software gets it

1. **The bootloader publishes it** in SMEM item 603 (DDR info): v4 has `hbb[channel][rank]`,
   v5 and later `ddr_regions.highest_bank_addr_bit`. Mainline reads that since Konrad Dybcio's
   "Get HBB from SMEM" (v5, merged 2026-07) and prefers it over the table.
2. **Older bootloaders publish only the DRAM type** (v3: `manufacturer_id`, `device_type`, part
   details, frequency plan, channel count). Each Qualcomm driver then maps type to HBB per SoC. On
   SM8250 all four agree, LPDDR4X 15, LPDDR5 16:

   | Driver | Rule | Source |
   |---|---|---|
   | KGSL (A650) | `qcom,highest-bank-bit = <16>`; type 7 -> 15 | `lineage-qcom-sm8250/drivers/gpu/msm/adreno_a6xx.c:168-170`, `kona-gpu.dtsi:64` |
   | SDE | `qcom,sde-highest-bank-bit = <0x3>` (16); UBWC 4.0 and type 7 -> `0x02` (15) | `techpack/display/msm/sde/sde_hw_catalog.c:3253-3260`, `sde_hw_util.h:15`, `kona-sde.dtsi:148` |
   | vidc (kona) | 16; type 6 or 7 -> 15 | `techpack/video/msm/vidc/msm_vidc_platform.c:1865,2209-2217` |
   | UEFI display | type 6/7 -> 15, 8/9 -> 16 | `BOOT.XF.3.3/QcomPkg/Library/MDPLib/MDPLib.c:1933-1952`, `MDPSystem.c:460-505` |

   The stock Pocket Max (Android 13, 4.19) reports KGSL `HIGHEST_BANK_BIT` 15 and DT
   `ddr_device_type` 7 (`~/Documents/adreno-blob-captures/a650-pocketmax-android/`).

   Newer display DTs give the same per-SoC table explicitly, `qcom,sde-highest-bank-bit =
   <type hbb-13>, ...` (`sde_hw_catalog.c:3988-3998` in the SM8550 display-drivers):

   | SoC | LPDDR5 | LPDDR4X | File |
   |---|---|---|---|
   | waipio (SM8450), kalama (SM8550), pineapple (SM8650) | 16 | 15 | `*-sde-common.dtsi` (kalama `:155-156`, pineapple `:159-160`) |
   | kera (Eliza), crow, volcano (SM7635 = Milos) | 15 | 14 | `kera-sde-common.dtsi:158-159`, `volcano-sde-common.dtsi:122` |
   | cliffs | 16 (LPDDR5X and LPDDR5) | - | `cliffs-sde-common.dtsi:144-145` |

   KGSL keeps a per-GPU default (LPDDR5) in `adreno-gpulist.h` and overrides on type 7 only:
   A650/A660 -> 15; A660 shima, A635, A642L, A643, A662, A613 (`gen6_3_26_0`), every gen7 and gen8
   -> 14 (`lineage-qcom-sm8750-modules/.../adreno_a6xx.c:200-209`, `adreno_gen7.c:364-365`,
   `adreno_gen8.c:723-724`; QLI `qualcomm-linux/kgsl` `adreno.c:2009-2022`, unchanged 2026-12-01).
   The blanket gen7/gen8 14 disagrees with SDE on the 16-default SoCs (SDE 15), so SDE's per-SoC
   table is the better reference there.
3. **On an upstream kernel Qualcomm's own KGSL defers to `ubwc_config`**: with the UBWC API it
   takes `cfg->highest_bank_bit` (`qualcomm-linux/kgsl` `adreno.c:2055-2068`, "kgsl: Add UBWC config
   API support and refactor hbb handling", 2026-03-09). Qualcomm's kernel
   (`qualcomm-linux/kernel` main) has the same `ubwc_config.c` as mainline, TODOs included.

Plain LPDDR4 (type 6): KGSL and SDE match type 7 only; kona's vidc and SM8250's UEFI display also
take 6. The patches follow KGSL and SDE.

## Why the Pocket Max gets 16

SM8250's XBL writes the v3 layout: `DDR_DETAILS_STRUCT_VERSION 0x30000`
(`BOOT.XF.3.3/QcomPkg/Include/DDRDetails.h:28`), 14 frequency slots, no HBB
(`Library/DDRLib/common/params/v5/ddr_params.c:447-499`). Its own HBB query is commented out
(`ddr_sns_drivers.c:640`), so the RAM-partition table's `highest_bank_bit` is 0 too. Mainline parses
the 208-byte entry as "v3 with 14 frequencies". On the card (2026-12-18, read-only):
`qcom_smem/dram_frequencies` lists 11 levels up to 2092.8 MHz, `qcom_smem/hbb` gives EINVAL, and
`ubwc_config` keeps the table's 16. The DRAM type is in the same entry (byte 1); Qualcomm's ABL
copies it to the DT as `ddr_device_type` (LinuxLoader `UpdateDeviceTree.c:1453-1459`, via XBL
`DDRInfoPartitionLib.c:56`), but our boot chain's `/memory` node has no such property, so SMEM is
the only source we have.

Read on the card on 2026-12-18 without a new kernel (read-only `/dev/mem` walk along the
`qcom_smem_get()` path, `~/Documents/adreno-blob-captures/pocketmax-smem603-20261218/`): item 603 is
208 bytes in the global partition, `manufacturer_id` 0x01, `device_type` 7, four channels with both
ranks filled, the 14-slot frequency plan matching debugfs, and zero padding after `num_channels`. So
`0407` reads type 7 here and `0408` gives 15.

## The patches

- `0407` soc: qcom: smem: keep the DRAM type from every layout, `qcom_smem_dram_get_type()`, debugfs
  `qcom_smem/dram_type`; the type enum becomes public (`enum qcom_smem_dram_type`).
- `0408` soc: qcom: ubwc: optional `highest_bank_bit_lpddr4x` per SoC, used only when SMEM has no HBB
  and reports LPDDR4X. SM8250 15, Milos 14 (replaces its TODO), Eliza 14.

Unchanged: any SoC whose SMEM carries the HBB (it still wins), LPDDR5/5X, and every SoC without the
new field. Glymur/Mahua keep their TODO: mainline says 15, KGSL's gen8 rule 14, there is no Glymur
display table to settle it, and Glymur's v7 SMEM gives 16 on the CRD anyway (Konrad's "support
Glymur DRAM info" thread). The box's test-only `9901` (branch `debug-capture`) did the SM8250 part
as a one-off; `0408` replaces it.

| SoC | Table | SMEM HBB | DRAM | Before | After |
|---|---|---|---|---|---|
| SM8250 (Pocket Max, Air Y Pro, RP5) | 16 | none (v3) | LPDDR4X | 16 | **15** |
| SM8250 (RB5 etc.) | 16 | none (v3) | LPDDR5 | 16 | 16 |
| Eliza (RP Duo) | 15 | 14 | LPDDR4X | 14 | 14 |
| SM6115 (Air X) | 14 | see below | LPDDR4X | 14 | 14 |
| others | - | - | - | - | unchanged |

## Side finding: SM6115's v4 layout

SM6115's XBL (`BOOT.XF.4.1`) writes v4 with 2-channel arrays (`num_ranks[2]`, `hbb[2][2]`,
`Include/DDRDetails.h:67-68`) and 14 frequency slots: 208 bytes, the same size as mainline's
"v3 with 14 frequencies", where mainline's v4 assumes 8 channels and 13 slots. Mainline therefore
reads it as v3 and loses the HBB; the table's 14 is right for LPDDR4X, wrong only for LPDDR3 boards.
That XBL also never sets the frequency `enable` bytes, so mainline should list no frequencies there.
Left as in mainline (the user, 2026-12-18); to be checked on the Air X.

## Gap: SM8250's video firmware

Mainline's iris gives the HBB only to HFI gen2 firmware (`iris_hfi_gen2_packet_sys_init()`,
`HFI_PROP_UBWC_HBB`, `drivers/media/platform/qcom/iris/iris_hfi_gen2_packet.c:166`). SM8250 runs
gen1 firmware (`iris_platform_vpu2.c`), and the gen1 path sends no UBWC setting at all. Neither did
venus, which sends one only on SC7280 (`venus/core.c:1143,1156`). So the decoder uses the value built
into its firmware, which we don't know. Qualcomm's vidc sets it at init with the override flag:
16, or 15 on LPDDR4/4X (`kona_ubwc_data`, `UBWC_CONFIG(1, 1, 1, 0, 0, 0, 8, 32, 16, 0, 0)` at
`techpack/video/msm/vidc/msm_vidc_platform.c:1864-1866`, macro `:46-59`; the 15 at `:2209-2217`;
sent by `__set_ubwc_config()`, `venus_hfi.c:2094,4273-4299`).

After `0408` the GPU and display use 15 on an LPDDR4X SM8250, while the decoder keeps its built-in
value. That matters only for frames the decoder hands out compressed (`V4L2_PIX_FMT_QC08C`,
`iris_vdec.c:117`) and the GPU or display then reads: if the two values differ, those frames come out
garbled. Linear NV12 output is not affected, and neither are the compressed reference frames the
firmware keeps for itself, since it writes and reads them. Whether `0408` creates a mismatch or
removes one depends on the firmware's value: with 16 in every block before it, the same question
already existed. Nothing in os-build asks for QC08C (2026-12-18: no match outside
`kernel/patches/`), so our players are not affected. If a test shows a mismatch, the fix is to send
the UBWC setting from iris gen1 as vidc does: a separate media patch, not part of this series.

## Testing

Build: `make kernel RETROFORGE_KERNEL_TMPFS=1` on the box from this branch. Then, with the user's OK
for each card (install and reboot):

- **Pocket Max** (SM8250, LPDDR4X): `cat /sys/kernel/debug/qcom_smem/dram_type` -> 7, `.../hbb` still
  EINVAL; `MSM_PARAM_HIGHEST_BANK_BIT` -> 15 (small `DRM_IOCTL_MSM_GET_PARAM` reader on
  `renderD128`). Then UBWC end to end: gamescope/Steam UI and a game for display scanout of UBWC
  buffers, the `ubwcprobe` GPU tests (`gmemoob`, `gmemdraw*`) for out-of-bounds writes, a video
  decode to NV12 (what our players use).
- **Pocket Max, video firmware** (the gap above): decode one stream to QC08C and to NV12, show the
  QC08C frames on a display plane or import them into the GPU (`DRM_FORMAT_MOD_QCOM_COMPRESSED`),
  and compare with the NV12 frames. Run it on 16 (slot A) and on 15 (slot B, or `0408`): the value
  that gives clean frames is the firmware's. A display-plane test needs gamescope stopped (DRM
  master).
- **Retroid Pocket 5 or Air Y Pro** (SM8250, LPDDR4X): same checks, 15.
- **RP Duo** (Eliza): `dram_type` 7, `hbb` 14 from SMEM, GPU param 14: unchanged.
- **Air X** (SM6115): `dram_type` (expect 7), `dram_frequencies` (expect none, per the side
  finding), GPU param 14: unchanged.
- An SM8550/SM8650/SM8750 card: `dram_type` 8 or 9, value unchanged.

## Sending it upstream

Both patches are drivers/soc/qcom: `ARM/QUALCOMM SUPPORT` in MAINTAINERS, Bjorn Andersson
<andersson@kernel.org> and Konrad Dybcio <konradybcio@kernel.org>, list
linux-arm-msm@vger.kernel.org, tree `qcom/linux.git` (`scripts/get_maintainer.pl` gives those plus
linux-kernel@vger.kernel.org). There is no separate UBWC entry; since the value lands in the GPU and
display, Cc Dmitry Baryshkov <lumag@kernel.org> (drm/msm display, author of the UBWC database rework),
Rob Clark <robin.clark@oss.qualcomm.com> and Akhil P Oommen <akhilpo@oss.qualcomm.com> (Adreno),
with freedreno@lists.freedesktop.org and dri-devel@lists.freedesktop.org.

Before sending: rebase onto `qcom/linux.git` `for-next` (Eliza is `ubwc_5_0_hbb15` there without our
`0402`; Glymur's v7 parser exists and needs the type line too), add Signed-off-by, run
`checkpatch.pl --strict`, and send as a 2-patch series with a cover letter that cites the Qualcomm
sources above. Points reviewers raised on the SMEM series to expect again: keep the per-SoC data
const (it is), `-ENODATA` for missing data, and whether the DRAM type should be public API. Expect
to be asked what SM8250's video decoder does (the gap above): the cover letter should say, with the
video-firmware test result if there is one by then. Sending needs the user's explicit OK.

Checked 2026-12-18 for a competing series to take instead: none. No posting on linux-arm-msm or
dri-devel patchwork since 2026-06 exposes the DRAM type or derives HBB from it, and neither do
Bjorn's `qcom/linux.git` (`for-next`, `drivers-for-7.5`), linux-next, or Qualcomm's own
`qualcomm-linux/kernel` (`qcom-next`, `qcom-next-staging`, `qcom-7.3`) and `kernel-topics`
(`tech/bsp/soc-infra`, `tech/mm/gpu`); their `smem_dramc.c` and `ubwc_config.c` are linux-next's or
older. SMEM work in flight is unrelated: Albert Esteve's partition hardening (in-next, `smem.c`),
Dmitry Baryshkov's fix for it and Alexandre Rapaille's RPM message RAM mapping (both 2026-12-18,
`smem.c`), Troels Vognbjerg's Glymur frequency overflow (`smem_dramc.c`, Glymur parser only), and
Konrad Dybcio's RFC `qcom_smem_get_serial_no()` (USB4 series, adds to `smem.h`). For the rebase:
"soc: qcom: ubwc: Don't use swizzle-enable values as flags for Milos" (in-next) removes the `.flags`
lines next to `0408`'s Milos hunk, and the Molokai and UBWC 7 patches touch the table around it.
