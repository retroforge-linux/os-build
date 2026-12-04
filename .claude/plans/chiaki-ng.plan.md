# Plan: PlayStation Remote Play (chiaki-ng)

**Branch**: `feat/chiaki-ng`. **Status**: agreed in chat 2026-12-04 (user: "integrate
https://github.com/chiaki-ng/chiaki-ng/releases (in a branch)", then D1-D3). **Changed 2026-12-04**
after the first HW pass (user: "the paired card doesn't really work... so creates a single card for
Chiaki NG when it's installed"): one card instead of one per console; the per-console backend
(chiaki_conf.py, `retroforge-launch --console`, `retroforge-emu consoles`, definition key `consoles`)
removed. Offline suites green (test-launch 743, test-emu 173, test-catalog 187, test-oom 23,
test-plugin under qemu Godot 964). Nothing pushed.

## Summary

chiaki-ng (chiaki-ng/chiaki-ng, AGPL-3.0), the open-source PlayStation Remote Play client, downloaded from
the Apps page like an emulator. Pairing a PS4/PS5 is done in chiaki-ng's own UI (Apps > chiaki-ng > Open).
Once it is installed a **PlayStation** tab holds one card, PlayStation Remote Play, which opens
chiaki-ng's UI (the same run as Open): the player picks a console there and streams. Modelled on Xbox
Remote Play (xbox-cloud.plan.md D8: a remote-play tile with the image's own art).

## Facts (2026-12-04, v1.10.1 source and its arm64 AppImage)

| | Finding |
|---|---|
| F1 | **Release**: `chiaki-ng.AppImage_arm64` (157,522,440 B, sha256 e5d50f61...d9674, GitHub digest present), tags `vX.Y.Z`; weekly `weekly-canary-release-<sha>` prereleases beside them. A linuxdeploy AppImage (squashfs, static runtime): AppRun -> `usr/bin/chiaki`, `usr/bin/qt.conf` (Qt 6 + QtWebEngine bundled, 325 MB of libs). |
| F2 | **What it takes from the system**: glibc (2.38 max; image 2.44), libstdc++ (GLIBCXX 3.4.32; image gcc 16), libva/libva-drm/libva-x11, libdrm, libX11, libz, libvulkan, liblcms2: every NEEDED of every bundled ELF resolves in work/base. ffmpeg is static inside `chiaki` with `h264_vaapi`/`hevc_vaapi`: hardware decode through the image's qcom-va-driver needs `LIBVA_DRIVER_NAME=qcom` (as Moonlight and the Xbox stream). Renderer libplacebo on Vulkan (Turnip), OpenGL fallback. |
| F3 | **Paired consoles**: QSettings INI `~/.config/Chiaki/Chiaki.conf` (org and app "Chiaki"), array `registered_hosts` (`[registered_hosts]` section: `N\server_nickname`, `N\server_mac` = `@ByteArray(<6 bytes>)`, `N\target` int, PS5 when >= 1000000, keys and PIN). A chiaki-ng profile (`settings/current_profile` in Chiaki.conf) moves everything to `Chiaki-<profile>.conf`, which the GUI then uses (main.cpp alt_settings). No address is stored. |
| F4 | (used by the dropped per-console cards) **Auto-connect**: `settings/auto_connect_mac` (`@ByteArray`, 6 bytes) in the active file. The GUI started with it set connects to that console when LAN discovery finds it (`updateDiscoveryHosts` -> `connectToHost`), sends Wakeup first when it is in standby, and after 5 s tries the PSN remote connection to a PSN host of the same nickname (needs chiaki-ng's PSN sign-in). It clears it in memory only, never in the file. |
| F5 | **`--exit-app-on-stream-exit`**: the GUI quits when the stream session ends. |
| F6 | **`chiaki stream <nickname> <address>`** exists but needs the address (not stored), never wakes the console and has no PSN fallback: not used. |

## Decisions

| | Decision |
|---|---|
| D1 | **One card, PlayStation Remote Play, in OpenGamepadUI's own library (Installed tab; no PlayStation tab, user 2026-12-04), while chiaki-ng is installed** (user, 2026-12-04, replacing "a card per paired console", which did not really work on HW). The card is `retroforge-launch --gui chiaki-ng`, the same run as Apps > Open. The card is listed again when `~/emulators/chiaki-ng/current` appears or goes (chiaki_watch.gd, the 5 s rescan timer). |
| D2 | **Pairing in chiaki-ng's own UI** (user, 2026-12-04), from the card or Apps > chiaki-ng > Open. No RetroForge pairing screen. |
| D6 | **No Steam-shortcut popup** (user, 2026-12-04): a seed `Chiaki.conf` (`[General] version=2`, `[settings] add_steam_shortcut_ask=false`), copied only when the player has none. chiaki-ng's "Remote Play via PSN" question stays the player's. |
| D3 | **Downloaded like the emulators** (user, 2026-12-04): catalog entry `chiaki-ng` (systems none: an app), latest by default (`tag_pattern` `^v[0-9]+(\.[0-9]+)+$`, no canaries), pin v1.10.1 = tested. Not in the image. |
| D4 | DROPPED 2026-12-04 with the per-console cards: `retroforge-launch --console chiaki-ng <mac>` (auto_connect_mac written for the run and put back, journal for a killed run). Squashed out of the branch history 2026-12-04 (reflog only: the pre-squash head 038a8788). |
| D5 | **Art**: chiaki-ng's own logo (user, 2026-12-04: `gui/res/chiaking-logo.svg` at v1.10.1, AGPL-3.0, downloaded by the script and checked by sha256, not kept in the tree; its navy parts turned white by an SVG filter for the dark card, lime kept) with "PLAYSTATION / REMOTE PLAY", drawn by `image/store-art/playstation-remoteplay.sh` in Xbox Remote Play's layout family. No Sony artwork or logo (the logo's face-button shapes are chiaki-ng's). |

## HW log

- 2026-12-04 Pocket FIT, dev card 0062b919: pairing in Open, the PlayStation card and the stream work
  (user: "it works", then "the paired card doesn't really work": D1 changed) once 0fe529f9 preloads the system glib: before it, libva could not open
  qcom_drv_video.so (the AppImage's older libglib, system libgobject 2.88 wanting g_string_copy) and
  chiaki-ng failed to create its decoder. "auto" tries Vulkan video first (Turnip has none), then VA-API.

## Open (HW, Phase 4)

- InputPlumber: does a layer's `gamepad: button: Guide` target reach chiaki-ng as SDL Guide (the PS button)?
- QtWebEngine (chiaki-ng's PSN sign-in) under gamescope: sandbox, keyboard (OGUI's OSK).
- 1440p stream sizes against Iris's 1088-line limit on SM6115/SM4450 (xbox-cloud.plan.md F12).
- The single card: appears after Apps > Download, goes after Remove; Guide > Exit from chiaki-ng's UI.

## Phases

1. Catalog entry + `emulators/chiaki-ng/emulator.json` (appimage, `usr/bin/chiaki`, env LIBVA_DRIVER_NAME=qcom,
   SDL_NO_SIGNAL_HANDLERS=1). test-catalog.
2. (dropped with D4) Launcher: an app definition with gui_args only (no args), a ROM on it refused.
3. Plugin: `library_playstation.gd` (one card while installed), the PlayStation tab, rescan on the
   install, art. Version bump. test-plugin cases.
4. HW: download from Apps, card appears, card opens chiaki-ng, pair a PS5/PS4, stream, Guide > Exit,
   hardware decode on Iris, PSN sign-in (QtWebEngine), Remove hides the card.
