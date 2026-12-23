# Printed face-button letters per board

What each board's profile sets as `RETROFORGE_FACE_LABELS` (rootfs/overlay/usr/lib/retroforge/devices/,
default `xbox`), and why. Xbox = Y top, B right, A bottom, X left; Nintendo = X top, A right, B bottom,
Y left. Linux drivers report the buttons by position and OGUI's glyphs name them the Xbox way ("A" is
the bottom one), so the plugin's button prompts (button_layout.gd) swap A/B and X/Y glyphs when exactly
one holds: the Nintendo button layout is on, the board is printed `nintendo`. Boards with no letters or
another set count as `xbox`. tests/test-device-env.sh pins each board's value.

Read off product photos and renders (not page text), 2026-12-13. "Open" at the end lists what a photo
of a retail unit would still settle.

| product | board id(s) | style | conf. | source |
|---|---|---|---|---|
| AYN Odin 3 | cq8725s-ayn-odin3 | Nintendo | high | ayntec.com/products/ayn-odin-3 (all colour renders) |
| AYN Odin 3 Portal | cq8725s-ayn-odin3portal | Xbox | high | ayntec.com/products/odin3-portal |
| AYN Odin 2 | qcs8550-ayn-odin2 | Nintendo | high | droix.net/product/ayn-odin-2/ |
| AYN Odin 2 Mini | qcs8550-ayn-odin2mini | Xbox | med-high | retrohandhelds.gg Odin 2 Mini review (black unit only) |
| AYN Odin 2 Portal | qcs8550-ayn-odin2portal, -vtdr6130 | Xbox | high | ayntec.com/products/odin2-portal |
| AYN Thor | qcs8550-ayn-thor | Nintendo | high | ayntec.com/products/ayn-thor |
| AYN Thor Lite | sm8250-ayn-thorlite | Nintendo | medium | sold as a Thor variant, same image; no Lite photo |
| AYN Odin (orig.) M0/M2 | sdm845-ayn-odin-m0/-m2 | Nintendo | high | retrohandhelds.gg Odin base/pro/lite review |
| AYANEO Pocket ACE | qcs8550-ayaneo-pocketace | Nintendo | high | ayaneo.com/product/AYANEO-Pocket-ACE |
| AYANEO Pocket DMG | qcs8550-ayaneo-pocketdmg | Nintendo | high | ayaneo.com/product/AYANEO-Pocket-DMG (limited editions unreadable) |
| AYANEO Pocket DS | qcs8550-ayaneo-pocketds | Xbox | high | droix.net/product/ayaneo-pocket-ds/ |
| AYANEO Pocket EVO | qcs8550-ayaneo-pocketevo | Xbox | high | droix.net/product/ayaneo-pocket-evo/ |
| AYANEO Pocket S (black/white) | qcs8550-ayaneo-pockets1k, -pockets2k | Xbox | high | ayaneo.com/product/AYANEO-Pocket-S |
| AYANEO Pocket S Unmarked / Sakura / Retro Power | same | unmarked | high/low | same page ("unmarked buttons") |
| AYANEO Pocket S Mini | qcs8550-ayaneo-pocketsmini | Nintendo | med-high | ayaneo.com/product/AYANEO-Pocket-S-Mini |
| AYANEO Pocket Micro 2 | sm8250-ayaneo-pocket-micro2 | Nintendo | high | retrohandhelds.gg Pocket Micro 2 review |
| AYANEO Pocket S2 / S2 Pro | sm8650-ayaneo-ps2 | Xbox | high | androidauthority S2 Pro review; ayaneo.com Pocket S2 |
| Retroid Pocket 6 (both) | qcs8550-retroidpocket-rp6, -rp6-top-dpad | Nintendo | high | goretroid.com Retroid Pocket 6 |
| Retroid Pocket Nova | qcs8550-retroidpocket-rpnova | Nintendo | high | goretroid.com Retroid Pocket Nova |
| Retroid Pocket 5 | sm8250-retroidpocket-rp5, -rp5-visionox | Nintendo | high | goretroid.com Retroid Pocket 5 |
| Retroid Pocket Mini / V2 | sm8250-retroidpocket-rpmini, -rpminiv2 | Nintendo | high | retrohandhelds.gg Mini V2 second look |
| Retroid Pocket Flip 2 | sm8250-retroidpocket-flip2, -flip2-visionox | Nintendo | high | goretroid.com Retroid Pocket Flip 2 |
| Retroid Pocket Classic (4 buttons), rev Q | sm4450-retroid-pocket-classic, -revq | Nintendo | high | goretroid.com Retroid Pocket Classic |
| Retroid Pocket Classic 6, rev Q | sm4450-retroid-pocket-classic-6, -6-revq | other: 6 buttons, A B C / X Y Z rows | high | same page |
| Retroid Pocket Duo | sm7750-retroidpocket-duo | Nintendo | high | goretroid.com Retroid Pocket Duo |
| Retroid Pocket Duo Lite / Lite Plus | (no DTS yet) | Nintendo | high | goretroid.com Retroid Pocket Duo Lite |
| Anbernic RG 47G1 | sm4450-anbernic-rg47g1 | Nintendo | low | assumed from the RG 55G1; not checked on a photo or the unit |
| Anbernic RG 55G1 | sm4450-anbernic-rg55g1 | Nintendo | high | anbernic.com/products/rg-55g1 |
| Anbernic RG DDS | sm7675-anbernic-rg-dds | Nintendo | high | shop picture of the white unit, 2026-12-23; buttons pressed on a unit |
| MANGMI Air X (MQ65/66/66B) | sm6115-mangmi-air-x-* | Nintendo | high (per-MQ low) | droix.net/product/mangmi-air-x/ |
| MANGMI Air Y | sm6115-mangmi-air-y | Nintendo | medium | official teaser render only |
| MANGMI Air Y Pro | sm8250-mangmi-air-y-pro | Nintendo | medium | official teaser render only |
| MANGMI Pocket Max (+ modules) | sm8250-mangmi-pocket-max | Xbox | high | droix.net Pocket Max + modules |
| KONKR Pocket FIT | sm8650-konkr-pf | Xbox | high | droix.net/product/konkr-pocket-fit/ |
| KONKR Pocket FIT Elite | sm8750-konkr-pf-elite | Xbox | med-high | Notebookcheck: design identical to the Pocket FIT |

Open: Pocket S special editions (real photos), Pocket DMG limited editions, Odin 2 Mini other
colours / retail units, Thor Lite own photo, Air X per-MQ, Air Y / Y Pro retail photos, Pocket FIT
Elite own photo, Pocket S Mini black unit.
