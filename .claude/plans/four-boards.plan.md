# Four new boards: Odin 3 Portal, Odin 2 Portal Visionox, Pocket Micro 2, Pocket S Mini — plan

Status: agreed in chat 2026-11-30 (branch feat/four-boards). No unit of any of the four boards is
available: every commit ships build-checked only and says so (user, 2026-11-30).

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
  Visionox gets #931's values where #3664 has none.
- **D2 O2P Visionox = #3664 + #931 extras** (user, 2026-11-30): #3664's panel entry, EDID, 40-120 Hz
  frame length from the mode and backlight floor; from #931 whatever #3664 lacks (Android supply
  loads, frame_len knobs if they coexist with frame-length-from-mode — decide when porting, note it).
- **D3 Separate DTB per panel revision**, as for the RP5/Flip2 Visionox (both sources do this).
- **D4 Vendor blobs go to retroforge-linux/qcom-firmwares**, not this repo (Odin 3 Portal adsp,
  adsp_dtb, soccp, aw883xx_acf; anything else a board needs).
- **D5 Pins and hashes measured here** ([[pins-measured-not-copied]]), patch numbers fit our bands,
  README rows per patch, one commit per board after one shared vtdr6130 commit.

## Steps

1. vtdr6130-cog: per-descriptor frame_len (regenerate `0557`). make kernel.
2. Odin 3 Portal: panel (`1304` rebased off armada's Pocket Duo `1111`, `1305` into D1), DTS on our
   ayn common dtsi, firmware (qcom-firmwares), UCM, InputPlumber, gyro/SSC data, device conf,
   boards.map, device-env, tests, README rows.
3. Odin 2 Portal Visionox: D2 patches, DTB, device conf / boards.map / device-env, tests.
4. Pocket Micro 2: `0301` AR18 panel, `0302` ST7123 touch, `0303` HID FF, DTS, UCM, WirePlumber,
   InputPlumber (+ LC/RC -> L4/R4), device conf, boards.map, tests.
5. Pocket S Mini: AR16 panel, ath12k `0507`, DTS on `qcs8550-ayaneo-pocket-common.dtsi`, IP gpio map,
   quirks, device conf, boards.map, tests.
6. make kernel + make test + dev card build (with dev.env), then merge (ff) to main and push.

## Not taken

armada #944/#945 (rsinput report rate, direct controller mode): open, not asked for.
Retroid Pocket Duo (armada `1111`): not asked for.
