# Kernel: OHC linux-7.4.y against our 7.3.8 stack

Compared 2026-12-12 for the move of `kernel/SOURCE.pin` from 7.3.8 to
OpenHandheldCollective/linux `linux-7.4.y` at `66fca582bc04` (v7.4-rc3 plus 349 OHC commits).
`kernel/SOURCE.pin` ("OHC 7.4") has the method and the checks; this file has the lists.

## In short

- OHC's 349 commits: 185 we already carried (90% or more of their lines were in our 7.3.8 stack),
  47 partly, 117 not at all. The partly and not-at-all ones are listed below by area.
- Our 427 patches: 180 deleted (161 carried by OHC, 18 in v7.4-rc3, `0156` came out empty),
  247 kept, 31 of them changed. Four added: `0119`, and `0271` `0282` `1061` back.
- OHC is taken as is. Where we keep our own version of something OHC has, a patch of ours
  reverts or replaces OHC's on top (next section).
- One rename outside the kernel: OHC calls the battmgr battery `battery` instead of
  `qcom-battmgr-bat` (`bf6600ed2f7d`, `3052fb7c92e7`). The device profiles, the two LED triggers,
  `tools/check-hw-paths.py` and the hardware-map tests follow it.

## Where we override OHC

| OHC commit | Ours | Why |
|---|---|---|
| `f114b4849677` GMU rails floored before sync_state | `0119` reverts it, `0120` replaces it | `0120` is the fix upstream took, `89625a08484d` (v7.4-rc6) |
| `9c06f368` `2bf3c633` `51527f5d` `61d2b942` serial-number MACs | `1015` reverts them | ours goes through `qcom_socinfo_serial_mac()`; same addresses |
| `f1f85e6c` hci_qca BT_EN detection (Mani's earlier patch) | `1020` reverts it | it fails the probe on a pwrseq error; upstream went with Loic's v7 |
| `44839867` pmic_glink_altmode defer on every SoC | `1044` limits it to SM8750 | ungated, it blacks out the AYANEO SM8550 panels |
| `449a0c80` boot scanout quiesce v1 | `0370` (v2) | v2 replaces v1's function |
| `438f32b2` IL97680A panels, command mode | `0560` | our device trees use video mode and `il97680a,rpnova` |
| `770f2a3e` SM6115 MPM | `1170` | pin 2 is the TSENS critical interrupt on SM6115 (vendor bengal table); OHC has QCM2290's wiring |
| `b919ad3e` Eliza UFS on SM8550 data | `1095` | Eliza must not rewrite bRefClkFreq |
| OHC's rsinput, retroid, MANGMI (`648cee18`, `84759248`), singleadc, konkr_sysbtn (`0a1c0c7b`), hv-haptics, pm8150b charger (`91d99e24`) | `0745` `0750` `0755` `0760` `0762` `0765` `0780` `0910` | our driver files: joypad calibration and the patches that build on it, konkr_sysbtn's suspend gate, the charger's PD takeover and charge limit |

Not carried by us before and kept as OHC has it, worth knowing: `07b0dca0`, Richard Acayan's
ath10k in-order RX A-MSDU change, whose subject says it stalled upstream.

## What OHC has that we did not

"We had" is the share of the commit's added and removed lines that were already in our 7.3.8
stack. "Here" says what a patch of ours does with it, if anything.

### Audio

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `94cc8f41dae0` | sunshineinabox | ASoC: codecs: aw88166: make volume control usable | 0% |  |
| `19b4c715642a` | Teguh Sobirin | ASoC: codecs: lpass-tx-macro: fix SWR_MIC10/11 routes of TX SMIC MUX0 | 0% |  |
| `e35b88a9be6f` | sunshineinabox | ASoC: es8326: add optional "vdd" supply, cut it in suspend | 74% |  |
| `daab7ba79cef` | Teguh Sobirin | ASoC: es8326: add optional vdd and vddio supplies | 7% |  |
| `1d9ebaff3604` | KancyJoe | ASoC: qcom: audioreach: add dedicated WSA2 support | 0% |  |
| `c6859bfac070` | sunshineinabox | ASoC: qcom: common: enable jack detection for MI2S DAI links | 50% |  |
| `b181059980b6` | Teguh Sobirin | ASoC: qcom: common: set jack for codecs on Quaternary MI2S | 0% |  |
| `61c371b31714` | spycat88 | ASoC: qcom: sc8280xp: enable the MI2S clocks on SM8750 | 0% |  |
| `ad590ec46a47` | Philippe Simons | ASoC: qcom: sc8280xp: MI2S format on every codec and the RP Classic mono port | 77% |  |
| `f8c93083592b` | sunshineinabox | ASoC: qcom: sm8250: constrain BE format mask to S16_LE only | 8% |  |
| `50bff438b90c` | ROCKNIX Team | ASoC: qcom: sm8250: only force S16_LE for compressed playback | 80% |  |
| `bdc1409ec81a` | Teguh Sobirin | ASoC: qdsp6: q6apm-lpass: start RX port at prepare | 80% |  |
| `517cc8fb1de8` | Teguh Sobirin | soundwire: qcom: allow the highest numbered port to be allocated | 0% |  |
| `e92b4525bae0` | sunshineinabox | soundwire: qcom: use EE0 link manager so wake reaches the CPU | 33% |  |
| `f57fedaa5cc4` | Joel Selvaraj | stalled! ASoC: codecs: wcd934x: fix unbalanced micbias enable and disable | 0% |  |
| `688d727600e7` | ROCKNIX Team | treewide: silence log spam seen on the SM8250 handhelds | 0% |  |

### Bindings

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `93fb6e00d966` | spycat88 | backlight: sy7758: make the enable GPIO optional | 0% |  |
| `74cfc3b2585a` | sunshineinabox | drm/panel: chipone-icna35xx: add the MANGMI Pocket Max panel | 0% |  |
| `5c1f4cf68356` | Teguh Sobirin | drm/panel: chipwealth-ch13726a: add the SM8250 Retroid and Thor Lite panels | 13% |  |
| `7a6a550197be` | sunshineinabox | drm/panel: chipwealth-ch13726a: per-board init table, vendor timings, Retroid Pocket Classic | 76% |  |
| `a66c5005148c` | spycat88 | drm/panel: icna35xx: add the AYANEO Pocket EVO panel | 0% |  |
| `c02df3a01955` | Jacob Pyke | drm/panel: visionox-vtdr6130: add the Retroid Pocket 5 and Flip 2 panel | 4% |  |
| `a512e8cd4f0a` | spycat88 | dt-bindings: display: panel: chipone,icna3512: relax supplies for AYANEO panels | 0% |  |
| `51463552e562` | Teguh Sobirin | dt-bindings: display: panel: visionox,vtdr6130: add RetroidPocket panels | 11% |  |
| `922bd01f0b3a` | Teguh Sobirin | dt-bindings: input: add RSInput UART gamepad controller | 0% |  |
| `0f2710933f8c` | Teguh Sobirin | dt-bindings: leds: add HEROIC HTR3212 | 0% |  |
| `3df60acbc409` | Teguh Sobirin | dt-bindings: media: qcom,sm8550-iris: document Eliza compatible | 0% |  |
| `9375d29614d1` | Yassine Oudjana | dt-bindings: power: supply: Add schema for Qualcomm pmi8998 fuel gauge | 0% |  |
| `bf183c088693` | Teguh Sobirin | dt-bindings: remoteproc: qcom: sc7180-pas: add the Eliza WPSS | 0% |  |
| `cde973221309` | Teguh Sobirin | dt-bindings: vendor-prefixes: add HEROIC | 0% |  |
| `d855cf23456c` | Philippe Simons | input: rsinput: add stick auto-centering and an MCU link watchdog | 9% |  |

### Bluetooth

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `c38b9d8bd82a` | Teguh Sobirin | Bluetooth: hci_qca: add WCN7750 with host-managed supplies | 80% |  |
| `f1f85e6c8b21` | sunshineinabox | Bluetooth: hci_qca: fix BT_EN availability detection | 50% | reverted by `1020` |
| `fc4f56195d47` | sunshineinabox | Bluetooth: hci_qca: include WCN3950 in WCN family switches | 0% |  |
| `a4329136c61f` | Teguh Sobirin | Bluetooth: qca: add WCN7860 support | 82% |  |
| `9c06f3687cbd` | spycat88 | drivers: use soc serial for wifi and bluetooth | 1% | reverted by `1015` |

### Clocks, power domains, interconnect

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `b1f0479079af` | tiopex | clk: qcom: blank DSI panels before dispcc parks boot clocks | 0% |  |
| `abcf6396ed2a` | Noxwell | clk: qcom: dispcc-sm6125: fix DP link clock frequency table | 0% |  |
| `8fe1004bd67f` | Noxwell | clk: qcom: gcc-sm6125: use arbitrary rates for GP clocks | 0% |  |
| `a96167581cde` | Noxwell | clk: qcom: gcc-sm6125: use retention for the USB power domain | 0% |  |
| `63a172a988b3` | Dmitry Baryshkov | HACK! clk: qcom: dispcc-sdm845: set GENPD_FLAG_NO_STAY_ON flag for MDSS domain | 0% |  |
| `3a496b115a10` | Petr Hodina | hack! clk: qcom: rcg2: Fix hangs caused by register writes while clocks are off | 0% |  |
| `f114b4849677` | spycat88 | pmdomain: qcom: rpmhpd: floor GMU managed rails low pre sync_state | 0% | reverted by `0119` (for `0120`) |
| `686f863216ad` | Philippe Simons | qcom: dispcc-sm8550: Fix disp_cc_mdss_mdp_clk_src | 0% |  |

### Device trees

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `5353a74f3ced` | spycat88 | arm64: dts: qcom: add AYANEO Pocket S2 and KONKR Pocket FIT | 85% |  |
| `eb010ad19821` | spycat88 | arm64: dts: qcom: add AYN Odin 3 and KONKR Pocket FIT Elite | 53% |  |
| `e7272ba175cb` | spycat88 | arm64: dts: qcom: add AYN QCS8550 devices | 0% |  |
| `99641143a19a` | Teguh Sobirin | arm64: dts: qcom: add common dtsi for Eliza Retroid Pocket devices | 0% |  |
| `8c1ffcc8926a` | Teguh Sobirin | arm64: dts: qcom: add Retroid Pocket 6 | 72% |  |
| `42b67148a978` | spycat88 | arm64: dts: qcom: add Retroid Pocket 6 TOP-DPAD variant | 78% |  |
| `0bbf15b39b11` | Teguh Sobirin | arm64: dts: qcom: add Retroid Pocket Duo | 0% |  |
| `3e9a0b655903` | Anton Bambura | arm64: dts: qcom: add support for AYN Odin | 0% |  |
| `39480c8c3499` | spycat88 | arm64: dts: qcom: add the ROCKNIX SM8250 handhelds | 70% |  |
| `55084530bcbb` | Teguh Sobirin | arm64: dts: qcom: eliza: add Iris video codec node | 0% |  |
| `5f0fe98c6ff9` | Teguh Sobirin | arm64: dts: qcom: eliza: add UART10 on QUP2 SE2 | 0% |  |
| `2bcc12fc4617` | Teguh Sobirin | arm64: dts: qcom: extend Retroid Pocket Nova | 2% |  |
| `c0d02cd59c9a` | Caleb Connolly | arm64: dts: qcom: pmi8998: Add fuel gauge | 0% |  |
| `0e20eb5fd73e` | Casey Connolly | arm64: dts: qcom: pmi8998: Introduce SPMI haptics | 0% |  |
| `b76bb249029e` | spycat88 | arm64: dts: qcom: qcs8550-ayaneo: name the GENI UART node serial | 0% |  |
| `24efc4f4c0f2` | spycat88 | arm64: dts: qcom: qcs8550-ayn/ayaneo: delete the IPA node | 0% |  |
| `0df01e89ad2f` | spycat88 | arm64: dts: qcom: sm4450: add the Retroid Pocket Classic 6 | 83% |  |
| `fa035618c17d` | Philippe Simons | arm64: dts: qcom: sm6115: add the MANGMI Air X | 45% |  |
| `29fc89efe891` | sunshineinabox | arm64: dts: qcom: sm6115: add the MANGMI Air Y | 0% |  |
| `55ec30865595` | Noxwell | arm64: dts: qcom: sm6125: add the Retroid Pocket Duo Lite | 0% |  |
| `aec8c7dd2496` | sunshineinabox | arm64: dts: qcom: sm8250: tune the GPU frequency ladder, ACD and bandwidth | 60% |  |
| `fcfcc7242c35` | Anton Bambura | arm64: dts: sdm845-ayntec-odin: fix wifi/bt | 16% |  |
| `d7dff1721185` | David Heidelberg | hack! arm64: dts: qcom: sdm845: disable qcrypto | 0% |  |

### Input

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `7d4a121f9293` | Anton Bambura | input: adc-joystick: support IIO_CHAN_INFO_PROCESSED | 0% |  |
| `3bf1250ace19` | Noxwell | Input: himax_hx83112b - add HX83112A support | 0% |  |
| `74e668dca634` | Teguh Sobirin | Input: hynitron_cstxxx - specific patch for Odin2 Mini | 43% |  |
| `648cee18b912` | sunshineinabox | input: joystick: add MANGMI Pocket Max / Air Y Pro SPI joypad | 76% | replaced by `0755` |
| `ea59235002c5` | Molly Sophia | input: joystick: add Retroid Pocket gamepad driver | 55% |  |
| `d90743a1d6e8` | Philippe Simons | input: joystick: add singleadc-joypad for the Anbernic RG 55G1 | 86% |  |
| `0a1c0c7b8817` | Patrick Hennig | input: misc: add KONKR Pocket FIT Elite MCU system-button driver | 63% | replaced by `0765` |
| `44cd1fde4a8e` | spycat88 | input: qcom-hv-haptics: declare the global FF helpers in a header | 19% |  |
| `2914f07657ed` | gh123man | input: qcom-hv-haptics: defer rsinput playback bridge | 12% |  |
| `16c6bf7ef693` | gh123man | input: qcom-hv-haptics: defer rsinput playback bridge | 4% |  |
| `956807c9aa77` | spycat88 | input: qcom-hv-haptics: keep building in when remoteproc is modular | 0% |  |
| `5db25b8d0ea2` | spycat88 | Input: qcom-hv-haptics: support periodic sine effects and fixes | 75% |  |
| `33516727d4aa` | simper | Input: qcom-hv-haptics: support periodic sine effects and fixes | 82% |  |
| `ac6e4fabb755` | spycat88 | input: qcom-spmi-haptics: declare the rumble helper in a header | 0% | `0775` on top |
| `f25b11181695` | Anton Bambura | input: qcom-spmi-haptics: support ERM actuators and direct mode | 0% |  |
| `b8b9aa51d3b1` | Philippe Simons | input: rmi4: add reset-gpio | 0% |  |
| `3bcfe166f882` | Anton Bambura | input: rmi4: i2c: follow the panel power sequence | 0% |  |
| `2f72fa5a3c7a` | Teguh Sobirin | Input: rsinput - add AYN and Retroid Pocket UART gamepad driver | 73% |  |
| `c3058cecd005` | spycat88 | input: rsinput: add runtime calibration module parameters | 0% |  |
| `cb86aca24ab8` | spycat88 | input: rsinput: forward force feedback to the PMIC haptics | 46% |  |
| `909adb485f67` | Daniel Martin | input: singleadc-joypad: drive the joystick RGB LEDs | 27% |  |
| `30a7f96043f6` | Daniel Martin | input: singleadc-joypad: park the stick LEDs across suspend | 68% |  |
| `fc2a50159aea` | Patrick Hennig | input: touchscreen: add Chipone ICNL99xx TDDI driver | 0% |  |
| `5e943418a3f5` | spycat88 | input: touchscreen: synaptics_dsx: fix the unset bootloader address check | 0% |  |
| `847592481899` | Philippe Simons | input:joystick: add mangmi airx driver | 76% | replaced by `0760` |
| `b8b225e317c7` | spycat88 | rmi4: log failed irq reads at debug level | 0% |  |

### LEDs, backlight, PWM

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `7bc4b871ddc7` | Noxwell | backlight: add WL818S bridge MCU backlight | 0% |  |
| `3d80a12f69e6` | spycat88 | backlight: sy7758: reprogram the chip when the backlight comes back on | 0% |  |
| `24dc0ccf6932` | sunshineinabox | leds: aw200xx: enable an optional VDD supply | 40% |  |
| `2d4f1db41a4a` | sunshineinabox | leds: qcom-lpg: add PM6450 PWM support | 83% |  |
| `ef3fe665b199` | David Heidelberg | stalled! backlight: qcom-wled: fix unbalanced enable irq | 0% |  |

### Media

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `e0b5da0e4c55` | Teguh Sobirin | media: iris: add Eliza platform support | 0% |  |
| `4aa75f62fea3` | sunshineinabox | media: qcom: add a V4L2 mem2mem driver for the SDE r3 rotator | 0% |  |

### Panels

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `438f32b23d11` | Teguh Sobirin | drm/panel: add Ilitek IL97680A based panels | 87% | replaced by `0560` |
| `8e4cfe5ec2b9` | Noxwell | drm/panel: add Retroid Pocket Duo Lite bottom panel | 0% |  |
| `2a8afcf1e6bd` | Jacob Cook | drm/panel: icna35xx: allow calibrating the ICNA3520 frame length | 0% |  |
| `caa750b05a56` | spycat88 | drm/panel: icna35xx: restore the 120 Hz and 60 Hz modes | 5% |  |
| `68224e2acf33` | Teguh Sobirin | drm/panel: visionox-vtdr6130: add the RetroidPocket RP6 panel | 18% |  |
| `e7d47d5732bf` | Teguh Sobirin | drm/panel: visionox-vtdr6130: move the panel data into a descriptor | 12% |  |
| `8dfea2b41ce6` | Jacob Cook | drm/panel: vtdr6130: allow calibrating the RP6 frame length | 6% |  |
| `64364f0ac6c6` | Anton Bambura | drm: panel: Add Innolux TD4328 panel driver | 0% |  |

### Power

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `ad21e282c19a` | Anton Bambura | hwmon: pwm-fan: add pwm-inverted, initial-pwm and fan-supply-off-on-zero | 7% |  |
| `a8f455add04c` | spycat88 | hwmon: pwm-fan: keep the ROCKNIX boot duty cycle in initial_pwm | 0% |  |
| `0ebc6e309317` | Joel Selvaraj | power: supply: Add driver for Qualcomm PMI8998 fuel gauge | 0% |  |
| `0cac73d9d585` | Noxwell | power: supply: qcom_smbx: add PMI632 (SMB5) support | 0% |  |
| `bf6600ed2f7d` | Philippe Simons | power:supply: rename qcom battmgr sysfs | 0% | battery rename followed |
| `3052fb7c92e7` | John Williams | power:supply: rename qcom battmgr sysfs | 0% | battery rename followed |

### SoC, remoteproc

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `448398679ac8` | Patrick Hennig | soc: qcom: pmic_glink_altmode: defer until the mode-switch registers | 38% | limited to SM8750 by `1044` |
| `c6fc80d64cfe` | Bjorn Andersson | soc: qcom: qmi: Avoid splatting the "length" destination field | 0% |  |
| `a23d3bab0ef8` | Bjorn Andersson | soc: qcom: qmi: Fix "invalid data length" in encoder | 0% |  |

### USB, PCIe, PHY, UFS, serial

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `2b18337e392a` | spycat88 | ASoC: wcd939x: only call the USBSS audio switch when it is reachable | 0% |  |
| `b919ad3e7f86` | Teguh Sobirin | scsi: ufs: ufs-qcom: add Eliza match data | 0% | Eliza data by `1095` |
| `6162011ca408` | sunshineinabox | serial: qcom-geni: restart RX after the read command terminates itself | 40% |  |
| `19d691a75133` | xenocideend | usb: dwc3: qcom-legacy: don't crash in suspend when the host is gone | 50% | `1047` on top |

### Wi-Fi

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `07b0dca04d3a` | Richard Acayan | stalled! wifi: ath10k: make in-order rx amsdu buffers persistent | 0% | marked stalled upstream |
| `2bf3c6336476` | spycat88 | wifi: ath10k: derive the MAC address from the SoC serial number | 0% | reverted by `1015` |
| `51527f5dae94` | ROCKNIX Team | wifi: ath11k: derive the MAC address from the SoC serial number | 0% | reverted by `1015` |
| `4ead60c7542d` | Teguh Sobirin | wifi: ath12k: download the QDSS trace configuration | 12% |  |

### drm/msm (GPU, DPU, DSI)

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `6af8ad2da06a` | sunshineinabox | drm/msm/a6xx: avoid SPTPRAC status read on GPUs without SPTPRAC | 0% |  |
| `65a92d4df764` | Noxwell | drm/msm/dp: add SM6125 DisplayPort controller | 0% |  |
| `75f90e9f7728` | tiopex | drm/msm/dpu: enable QSEED detail enhancer and directional filter | 40% |  |
| `279cef21b144` | tiopex | drm/msm/dpu: fix DPU inline rotation checks | 89% |  |
| `b1eb4b01aa53` | sunshineinabox | drm/msm/dpu: make the detail enhancer and directional filter tunable | 85% | `0351` on top |
| `d2f7a1a76f4b` | JS Deck | drm/msm/dpu: perform setup_dither clean up the same way it was set up | 0% |  |
| `cf9181c8b469` | JS Deck | drm/msm/dpu: release topology on reservation failure to avoid persistent failure due to partial reservation | 0% |  |
| `68e324193ab4` | JS Deck | drm/msm/dpu: reset DSC_CMN_MAIN_CNF in dsc disable | 0% |  |
| `823add926eb4` | JS Deck | drm/msm/dpu: reset unassigned resource slots to NULL on topology update | 22% |  |
| `e9946f777552` | JS Deck | drm/msm/dpu: save layer mixers in encoder mode set and perform clean up on them instead of newly assigned ones | 0% |  |
| `a647b9c265cf` | Teguh Sobirin | drm/msm/dpu: split a CRTC over two mixers only when one cannot do the mode | 10% | `0400` on top |
| `449a0c80ecbd` | sunshineinabox | drm/msm/dpu: stop a timing engine the bootloader left running | 14% | replaced by `0370` (v2) |
| `361ed89a60d8` | JS Deck | drm/msm/dpu: use cached pingpongs from encoder atomic set in cwb setup | 0% |  |
| `e65cfb9962a4` | JS Deck | drm/msm/dpu: use common helper cleanup function in cmd mode disable | 0% |  |
| `996208010436` | rocknix | drm/msm/dsi: keep the link clocks running for transfers while active | 22% |  |
| `0b968c8de00b` | tiopex | drm/msm/dsi: reparent byte/pixel src clocks to XO on disable | 60% |  |
| `9d47cd2d3494` | spycat88 | drm/msm: hold the VM and object locks across put_iova_spaces | 0% |  |
| `66d7216622b4` | sunshineinabox | drm/msm: signal hw_done before sending the page-flip event | 0% |  |
| `18b20fcd3abb` | Rob Clark | stalled! hack? drm/msm/a6xx: Fix recovery vs runpm race | 0% |  |

### Other

| OHC commit | Author | Subject | We had | Here |
|---|---|---|---|---|
| `c2cb9997380c` | Harshal Dev | arm64: defconfig: Enable UefiSecApp TEE client driver for Qualcomm SoCs | 0% |  |
| `3727f40a3196` | Noxwell | drm/bridge: add WL818S DP-to-MIPI bridge | 0% |  |
| `f34c1007230d` | Harshal Dev | firmware: qcom: Add support for TEE based EFI-var client driver | 0% |  |
| `a112b82e4c72` | sunshineinabox | firmware: qcom: scm: allow QSEECOM on OpenABL's platforms | 0% |  |
| `a53704824822` | Noxwell | firmware: qcom: tzmem: disable SHM bridge on SM6125 | 0% |  |
| `2685e01cd390` | Noxwell | iio: adc: qcom-spmi-adc5: add BAT_THERM_100K_PU channel | 0% |  |
| `0cfaf20b0d9f` | Teguh Sobirin | iio: adc: qcom-spmi-adc5: add more channels needed by AYN Odin gamepad | 0% |  |
| `7af13fcdb81c` | spycat88 | Input: add Qualcomm high voltage haptics driver | 82% |  |
| `66fca582bc04` | Anton Bambura | OHC: Add CI | 0% |  |
| `addad7ce5658` | Anton Bambura | OHC: Add config fragments | 0% |  |
| `4b29ccd9040a` | Noxwell | pinctrl: qcom: sm6125: fix SDC and UFS reset register offsets | 0% |  |
| `9fb88dafa870` | Noxwell | pinctrl: qcom: sm6125: split the second QUP03 function | 0% |  |
| `15b7b97e5354` | Noxwell | regulator: add Qualcomm PMI632 LCDB driver | 0% |  |
| `19ff81e4d712` | Amirreza Zarrabi | tee: Add kernel client object invoke helper | 0% |  |
| `2bd7cda7237b` | Harshal Dev | tee: Export uuidv5 generation for TEE backends | 0% |  |
| `56fb023fca6f` | Harshal Dev | tee: qcomtee: Add support for registering QTEE services on TEE bus | 0% |  |
| `8512a5aa0d1c` | Amirreza Zarrabi | tee: qcomtee: Allow object invokes from kernel clients | 0% |  |
| `2408f2bdf3c3` | sunshineinabox | tee: qcomtee: reach uefisecapp through the QSEECom compat app loader | 0% |  |
| `786fdb38e3de` | Harshal Dev | tee: qcomtee: Track the object invocation context | 0% |  |
| `a804208e8e22` | Ashketchup | wakeup: qcom-ipcc: remove IRQF_NO_SUSPEND across system suspend | 50% |  |

## Our patches

### Added

| Patch | Why |
|---|---|
| `0119` | reverts OHC `f114b4849677` so that `0120` applies; drop both when the base has `89625a08484d` (v7.4-rc6) |
| `0271` | VM_BIND fixes: in 7.3.8's stable, not in v7.4-rc3 (merged after rc4) |
| `0282` | a8xx GMEM_BASE: in 7.3.8's stable, not in v7.4-rc3 |
| `1061` | revert of the qmp-pcie skip-reset: in 7.3.8's stable, not in v7.4-rc3 |

### Changed (an "OHC 7.4 bump" note in the header)

| Patch | What changed |
|---|---|
| `0215` | OHC 993121d6 carries the speed bin and the OPP table. Left here is SM6115's max_state at 464 (SUPER_TURBO) rather than the binning level. |
| `0288` | the CLX HFI support is in v7.4-rc3. Left here is the follow-up that asks the secure world to enable CLX. |
| `0351` | OHC b1eb4b01 makes the detail enhancer tunable. Left here is our default curve (directional on, 8/8 and its thresholds) in place of the vendor defaults OHC starts from. |
| `0370` | OHC carries v1 of this as 449a0c80 (ROCKNIX SM4450 0019). This replaces it with v2 and removes v1's function and its call. |
| `0385` | OHC b8783e82 and ec92f5d3 carry the offline rotator. Left here is the guard in dpu_plane_rot_check() for SoCs without one. |
| `0400` | the split rule is OHC a647b9c2 (Teguh Sobirin). Left here are dspp_for_dsi and taking the one mixer from the top. |
| `0560` | OHC 438f32b2 (Teguh Sobirin) drives this panel in command mode under retroidpocket,* compatibles. This turns it into ours: video mode, with the il97680a,rpnova compatible our device trees use. |
| `0737` | OHC 4072acc3 is this driver as of 2026-11-12. Left here are the lift hold and the release when the panel turns off. |
| `0745` | OHC has a later ROCKNIX rsinput.c with auto-centering, a watchdog and calibration module parameters. This keeps ours, which the joypad calibration and 0790-0799 build on. |
| `0750` | OHC's retroid.c has calibration module parameters and an SPMI rumble helper. This keeps ours, which the joypad calibration, 0775 and 0776 build on. |
| `0755` | OHC 648cee18 is this driver before joypad calibration. This keeps ours. |
| `0760` | OHC 84759248 (Philippe Simons) calibrates through GPcal module parameters. This keeps ours, with joypad calibration. |
| `0761` | OHC 052c9185 carries the driver. Left here is the spi_device_id table. |
| `0762` | OHC carries an earlier singleadc-joypad.c. This keeps ours, with joypad calibration; 0763 and 0764 apply on top as before. |
| `0765` | OHC 0a1c0c7b is all of ROCKNIX 0069, ring RGB included. This keeps ours: the suspend gate in prepare/complete, with powerd driving the rings. |
| `0775` | the haptics hunk is OHC ac6e4fab (spycat88). Left here is the force feedback in retroid.c. |
| `0780` | OHC carries its own copy. This keeps ours, which 0795 and 0796 build on, with one Kconfig entry (depends on QCOM_RPROC_COMMON); the trace header is OHC's, written for 7.4's __assign_str(). |
| `0910` | OHC 91d99e24 (Teguh Sobirin) adds the charger and the fuel gauge. The fuel gauge is the same; the charger becomes ours (PD takeover, charge limit, APSD). |
| `0943` | the SM8750 battery is named "battery", as OHC's battmgr names the others (bf6600ed2f7d). |
| `1015` | OHC carries ROCKNIX's serial-number MAC code in each driver (9c06f368, 2bf3c633, 51527f5d, 61d2b942). This reverts those and adds ours, which gives the same addresses through qcom_socinfo_serial_mac(). |
| `1017` | OHC has v1 as 246579f8 (Noxwell). On top of it, the pending flag is cleared only on success, and a re-assign with the BSS peer already there starts at once. |
| `1020` | OHC f1f85e6c is Mani's earlier patch, which fails the probe on a pwrseq error and was not taken upstream. This reverts it for Loic's v7. |
| `1037` | renamed `1037-wifi-ath12k-wcn7750-no-eht-on-6-ghz`: OHC `52e88f78` adds WCN7750; only the 6 GHz EHT flag is left |
| `1038` | renamed `1038-wifi-ath12k-ahb-wcn7750-binding-and-probe-cleanup`: OHC `9abe295c` has the transport; the binding, MSI unmap on probe failure and NAPI order are left |
| `1044` | OHC 44839867 (Patrick Hennig) defers on every SoC, which blacks out the AYANEO SM8550 panels. This limits the defer to SM8750 again. |
| `1047` | the dwc3 legacy half is OHC 19d691a7 (xenocideend). Left here is the dwc3-qcom.c half, which now checks dwc->xhci before reading its drvdata. |
| `1067` | 7.4 skips the power-off when pp.suspend_poweroff is set; force overrides that too, and pcie-rcar-gen4 passes false. |
| `1090` | OHC 65bc30a4 masks the IRQ across suspend the same way. Left here are the enable_irq() calls on the failure paths. |
| `1095` | OHC b919ad3e matches Eliza with the SM8550 data. This points it at the Eliza data instead. |
| `1140` | the SM8550 and SM8650 GPU clock controllers have their power domains in v7.4-rc3. Left here is SM8250's. |
| `1170` | OHC carries the peer's version as 770f2a3e. This rewires pin 2 to SM6115's TSENS critical interrupt. |

### Deleted: carried by OHC (161)

`0010` `0030` `0040` `0050` `0055` `0111` `0112` `0121` `0130` `0131` `0132` `0135` `0140` `0150` `0151` `0155` `0157` `0158` `0160` `0210` `0285` `0286` `0340` `0341` `0342` `0343` `0350` `0352` `0380` `0387` `0388` `0392` `0398` `0410` `0430` `0490` `0505` `0510` `0520` `0525` `0536` `0545` `0550` `0565` `0566` `0567` `0570` `0575` `0580` `0585` `0590` `0594` `0610` `0625` `0630` `0635` `0650` `0660` `0680` `0685` `0690` `0691` `0705` `0710` `0711` `0715` `0720` `0725` `0730` `0735` `0736` `0770` `0779` `0781` `0805` `0826` `0830` `0831` `0832` `0833` `0835` `0840` `0841` `0842` `0843` `0844` `0848` `0849` `0855` `0856` `0857` `0858` `0859` `0862` `0870` `0872` `0873` `0874` `0880` `0890` `0920` `0925` `0941` `0945` `0950` `0955` `0960` `0965` `0970` `0985` `0986` `0990` `0991` `0992` `0993` `0994` `0995` `1002` `1003` `1004` `1006` `1010` `1016` `1019` `1021` `1022` `1023` `1030` `1033` `1034` `1035` `1036` `1039` `1040` `1042` `1043` `1045` `1050` `1051` `1052` `1053` `1054` `1055` `1056` `1057` `1058` `1062` `1088` `1089` `1091` `1093` `1115` `1117` `1120` `1125` `1130` `1168` `1175` `1178` `1180` `1189`

### Deleted: in v7.4-rc3 (18)

`0142` `0154` `0220` `0280` `0284` `0877` `1000` `1014` `1070` `1105` `1110` `1135` `1150` `1160` `1161` `1162` `1188` `1280`

### Deleted: the pick came out empty (1)

`0156`
### Kept unchanged

The other 216 do what they did on 7.3.8: 180 files are byte-for-byte the old ones, 35 were
regenerated for new context only, and `0120` gained its note.
