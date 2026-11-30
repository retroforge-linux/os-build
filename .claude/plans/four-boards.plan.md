# Four new boards: Odin 3 Portal, Odin 2 Portal Visionox, Pocket Micro 2, Pocket S Mini — plan

Status: agreed in chat 2026-11-30 (branch feat/four-boards). No unit of any of the four boards is
available: every commit ships build-checked only and says so (user, 2026-11-30). Steps 1-3 DONE
2026-11-30 (0557 per-panel knobs, Odin 3 Portal, Odin 2 Portal Visionox), build- and test-checked,
not on hardware. Step 4 DONE 2026-12-01 (Pocket MICRO 2), step 5 DONE 2026-12-01 (Pocket S
Mini), both build- and test-checked, not on hardware; step 6 next.

## Sources

| board | SoC | source | upstream state |
|---|---|---|---|
| AYN Odin 3 Portal | SM8750 | armada-os/armada #857 + #862 and later o3p fixes (`79e6e57`..`32f1bc5`, `b923b01`, `f23d70f`) | merged |
| AYN Odin 2 Portal, Visionox VTDR6130 revision | SM8550 | ROCKNIX/distribution #3664 (`0510`-`0512`, TheWeaklessOne) as the base, plus what armada #931 (`1308`, Eterst) adds that it lacks | both OPEN, unmerged |
| AYANEO Pocket Micro 2 | SM8250 | armada #613 + #840 (`1b24321`, `6b92b4a`) | merged |
| AYANEO Pocket S Mini | SM8550 | ROCKNIX `next`: `qcs8550-ayaneo-pocketsmini.dts`, `0064` AR16 4" panel, `0507` ath12k 11d skip, IP gpio map, quirks | merged |

armada is read from a blobless clone at `work/armada-src` (never named refs in this repo).

## Decisions

- **D1 Per-panel frame_len knobs.** `0557` today exposes the RP6 `0xB1` writer on every
  vtdr6130-cog panel. The Portal panels lay that table out differently (ROCKNIX #3664 notes it), so
  the knobs move to the panel descriptor (writer + defaults + ranges), as `0533` does: RP6, RP5 /
  Flip2 Visionox keep theirs; the Odin 3 Portal gets armada `1305`'s writer; the Odin 2 Portal
  Visionox has none (see D2).
- **D2 O2P Visionox = #3664 + #931 extras** (user, 2026-11-30): #3664's panel entry (its own
  init: DCS writes, PPS before display on, the sequence its author tested), EDID, 40-120 Hz frame
  length from the mode and backlight floor; from #931 the four-supply list with Android's voltages
  and loads (0558's supply_config). DECIDED when porting: **no frame_len knobs on this panel** —
  its frame length follows the mode being set (gamescope's arbitrary rates), which two stored
  per-rate values cannot express; #931's 0x12 / 0x7b6 knobs are not taken. Ours: get_brightness
  maps the DBV back through the floor.
- **D3 Separate DTB per panel revision**, as for the RP5/Flip2 Visionox (both sources do this).
- **D4 No vendor blobs shipped** (user correction, 2026-11-30: qcom-firmwares is no longer used).
  Each board's DSP / SoCCP / amp-tuning firmware comes from its own partitions through
  msm-firmware-loader under the DT device folder, as for the Odin 3: the Odin 3 Portal's paths are
  qcom/sm8750/ayn/odin3portal/{adsp,adsp_dtb,cdsp,cdsp_dtb,soccp}.mbn and aw883xx_acf.bin, not
  embedded (the Odin 3 embeds nothing either). Untested: that the partitions hold those names.
- **D5 Pins and hashes measured here** ([[pins-measured-not-copied]]), patch numbers fit our bands,
  README rows per patch, one commit per board after one shared vtdr6130 commit.

## Steps

1. DONE 521fd7f2 — vtdr6130-cog: per-descriptor frame_len (`0557` regenerated, armada 1305's lock
   and ready flag).
2. DONE 3e113e52 — Odin 3 Portal: `0558` (armada `1304` + `1305`'s writer, the parts of `1111` it
   needs), `cq8725s-ayn-odin3portal.dts` from our Odin 3 board DTS plus armada's Portal
   differences, firmware via msm-firmware-loader (D4), UCM links to the Odin 3 profile (armada's
   Portal HiFi is its Odin 3 one), InputPlumber `50-ayn_odin3portal.yaml` (no IMU: our InputPlumber
   has no fastrpc source), device conf, boards.map, device-env, tests, README / hardware-map. Not
   taken: armada's SSC registry data (our hexagonrpcd tree comes from persist), gamescope-session
   quirks, HDR / backlight curve, `armada,dpu-8bpc-dither` (no counterpart).
3. DONE e8caa26c — Odin 2 Portal Visionox: `0559` (D2), `qcs8550-ayn-odin2portal-vtdr6130.dts`
   with model "AYN Odin 2 Portal Visionox" (OpenABL Device model picks it), compatible unchanged
   (InputPlumber / UCM still match), device conf, boards.map, device-env, tests.
4. DONE — Pocket MICRO 2: armada `0301`/`0302`/`0303` as `0595` (AR18 panel; 7.3.5's
   `drm_of_get_panel_orientation()` name), `0741` (ST7123 touch, =m: TDDI on the panel rails) and
   `0777` (hid-ayaneo rumble, =y); `sm8250-ayaneo-pocket-micro2.dts` = armada's + our SM8250 rules
   (SDE rotator include, crypto disabled, venus on); UCM `PocketMICRO2/` with armada's BootSequence
   gains moved into the device EnableSequences (no HDMI verb: DP is disabled), WirePlumber
   headphone-only no-suspend drop-in (armada's covered every output), InputPlumber
   `50-ayaneo_pocket_micro2.yaml` on xbox-elite with `sm8250-` maps; device conf (3:2 -> 150x100,
   no skin zone: the DTS has none), boards.map, device-env, tests, README, hardware-map,
   check-hw-paths. DECIDED: LC/RC go to LeftPaddle2/RightPaddle2, not #840's LeftTop/RightTop —
   no Xbox target carries those (only InputPlumber's unified gamepad), and the pad's BTN_Z/BTN_C
   already take the first paddle pair.
5. DONE — Pocket S Mini: ROCKNIX `0064` as `0594` (AR16 panel, body unchanged) and `0507` as `1033`
   (ath12k 11d skip, opt-in DT property; include hunk regenerated). `qcs8550-ayaneo-pocketsmini.dts`
   = ROCKNIX's on our common dtsi with the Pocket S 2K's adaptation (SY7758 enable through
   `enable-gpios`; mainline's driver needs it) and the two SoC-GPIO buttons as the EVO's `aya-keys`
   (same pins 85/169, F13/F14) instead of KEY_A / KEY_EQUAL. **Decided:** the buttons follow the
   family (AYA SPACE -> QuickAccess, = -> Keyboard via the EVO map), not ROCKNIX's Guide /
   QuickAccess; device conf `PANEL_ORIENTATION=landscape` (1280x960 native; the DT's rotation 180 is
   the connector's orientation, no swap), 120x90 fake mm like the Nova; GRUB rotation 180 (new
   `soc_grub_rotation` row, unverified); UCM long-name link to APS like every SM8550 Pocket.
   ROCKNIX's quirks are a link to the Pocket S 2K's, so the hardware map is the S 2K's. Firmware: the
   shared `qcom/sm8550/ayaneo/` loader paths of the common dtsi, nothing shipped.
6. make kernel + make test + dev card build (with dev.env), then merge (ff) to main and push.

## Not taken

armada #944/#945 (rsinput report rate, direct controller mode): open, not asked for.
Retroid Pocket Duo (armada `1111`): not asked for.
