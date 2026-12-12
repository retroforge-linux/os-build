# Sega Saturn via Ymir — plan

Status: AGREED 2026-12-12 (user: "proceed, stable releases, hotkeys only for now"). Branch
`feat/ymir`. Phase 1 DONE and committed 2026-12-12; phase 2 (HW) started on the Pocket FIT
(audio and the update popup fixed, see Open / HW results), not pushed.

## Why

RetroForge has no Saturn system. Ymir (ymir-emu/Ymir, GPL-3.0, StrikerX3) is an accurate,
actively developed Saturn emulator whose every release ships a Linux AArch64 build:
`ymir-linux-AArch64-NEON-v<version>.tar.xz`, holding one self-contained `ymir-sdl3` (SDL3 static;
NEEDED only libvulkan, libstdc++, libm, libgcc_s, libc; GLIBC_2.38) beside its README, CHANGELOG,
TROUBLESHOOTING, gamecontrollerdb.txt and licenses/.

## Decisions

- **D1 — stable releases**: catalog follows `v*` releases (tag_pattern `^v[0-9]+(\.[0-9]+)+$`), not
  the in-place `latest-nightly` tag. Tested pin v0.4.1 (2026-10-18): 7389084 bytes, sha256
  30b7eab3...0678f248, measured here and equal to GitHub's digest.
- **D2 — install as one file** (catalog "extract", as DSperate): member `ymir-sdl3`, definition
  format "binary". The asset is the first `.tar.xz` the catalog installs.
- **D3 — profile**: `-u` (Ymir's user profile, SDL pref path `~/.local/share/StrikerX3/Ymir`;
  its README says ~/.local/share/Ymir, but the org folder is there, checked), never the portable
  default (the folder next to the binary, `~/emulators/ymir/`, replaced at every update). Seed `Ymir.toml` there, partial: Ymir parses only the keys present and keeps its
  defaults for the rest, then writes the whole file back. `ConfigVersion = 6` (v0.4.1's) so a
  newer Ymir migrates from it.
- **D4 — shared layout** through `[General.PathOverrides]`: IPLROMImages = ~/bios (Ymir scans it
  recursively but hashes only 512 KiB files, so the other systems' BIOS cost nothing and any file
  name works), SaveStates = ~/states/saturn, BackupMemory = ~/saves/saturn with
  InternalBackupRAMPerGame = true (each game its own internal backup RAM,
  ~/saves/saturn/games/bup-int-<game>.bin: the shared 32 KiB one fills up).
- **D5 — BIOS check**: none in the launcher. Ymir matches the IPL ROM by hash, not by name, so a
  name list would refuse working setups; without one Ymir shows its own Welcome screen.
- **D6 — keys** (Guide layer, keyboard outputs): L1 F3 QuickLoadState, R1 F2 QuickSaveState (both
  Ymir defaults), R2 F5 TurboSpeedHold (despite its name a TOGGLE: `limitSpeed ^= true`,
  input_service.cpp; `TurboSpeed` is the held one), Start Ctrl+Q ExitApp (no default key; pushes
  SDL_EVENT_QUIT, as SIGTERM does; a ComboTrigger: Ymir drops a bind without a modifier when it
  reads the file, so F4 came back `[]`). Seeded in `[Hotkeys]`; checked on the x86_64 build: every
  seeded key survives Ymir's read-and-write-back.
- **D7 — exit**: SDL's own SIGTERM handler turns OGUI's Exit into SDL_EVENT_QUIT, the main
  loop's clean end (checked on the x86_64 build: exits on SIGTERM). No SDL_NO_SIGNAL_HANDLERS.
- **D8 — options page** (changed 2026-12-12, user: "no nightly... add the emu options"; was: none
  this round): `ymir/options.json` on Ymir.toml (toml, separator ' = '): aspect (4:3, 16:9, square
  pixels), integer_scale, vsync (SyncInFullscreenMode), show_fps, threaded_sound (Audio.ThreadedSCSP)
  and cd_speed (CDBlock.ReadSpeed 2/4/8/16x). No renderer/resolution: v0.4.1 on Linux has the SDL
  renderer and the software VDP only; Vulkan arrives in 0.4.2 as a presentation backend (VDP stays
  software, hardware VDP is D3D12), so a renderer option waits for a stable 0.4.2 (no nightly, user).
  Deinterlace, transparent meshes, rotation left out. No RetroAchievements (Ymir has none).
- **D9 — pad**: Ymir's defaults on port 1 (Saturn A/B/C = pad X/A/B, X/Y/Z = LB/Y/RB, L/R =
  triggers, D-pad and left stick) on InputPlumber's one virtual pad (@0); nothing seeded.

## Phases

1. System + emulator (offline): launch.conf `saturn=ymir`; plugin SYSTEMS `saturn` (Saturn tab,
   chd/cue/ccd/mds/iso: Ymir reads no .m3u) + plugin version; scraper systems.json saturn ss 22 (ROCKNIX
   ScreenScraper.cpp SEGA_SATURN 22); tmpfiles roms/saves/states saturn; catalog.json ymir;
   emu-sources.json ymir; emulators/ymir/{emulator.json, Ymir.toml, guide-hotkeys.yaml};
   tests (launch, catalog, emu, key-drift, scrape). retroforge-emu already reads .tar.xz
   (tarfile "r:*"; the sha256 is checked before extracting, so a damaged archive never gets there). Locks: verify-lock-rows.
2. Dev card + HW: Odin 3 (SM8750) speed with threaded VDP1/VDP2; an SM6115 board (ARMv8.0: the
   binary uses outline atomics, `__aarch64_have_lse_atomics`; the rest of its ISA unchecked);
   pad, the four Guide keys, quit writes backup RAM, fullscreen without Ymir's menu bar, the
   Welcome screen with no BIOS, Open (no game).

## Verified offline (2026-12-12)

- x86_64 v0.4.1 build, headless (SDL offscreen): the seed survives Ymir's read and write-back,
  every seeded key kept (ExitApp only once it had a modifier); PathOverrides used (saves/saturn/games,
  states/saturn made); SIGTERM ends it.
- retroforge-emu installs the real v0.4.1 from the real catalog: current -> v0.4.1.AppImage, the
  bytes of the tarball's ymir-sdl3.
- Suites: launch 795/0, emu 184/0 (new: xz tarball, top-level member), catalog 242/0 (online 309/1:
  the 1 is arqn64, GitHub's digest no longer the pinned one, not this branch), key-drift 52/0 (ymir:
  11 keys, v0.4.1 -> ymir-emu/Ymir v0.4.1), scrape 119/0, plugin 253/0, achievements 88/0,
  emuopts 857/0. verify-lock-rows OK.

## Open / HW results
- 2026-12-12 Pocket FIT (dev card from the feat/ymir tree): launch gave "SDL audio 'pipewire,pulseaudio' not available". Ymir's SDL3 (vcpkg: alsa, x11, wayland, dbus, ibus) has no PipeWire/PulseAudio backend; the session exports SDL_AUDIO_DRIVER=pipewire,pulseaudio. Fix: definition env SDL_AUDIO_DRIVER=alsa (its static alsa-lib reads /usr/share/alsa, pipewire-alsa default). Throwaway headless run on the FIT showed the stream "PipeWire ALSA [v0.4.1.AppImage]". Fixed emulator.json hot-deployed to the FIT; game audio on the FIT confirmed by the user ("seems to work").
- 2026-12-12 Pocket FIT: Ymir's "Automatic update checks" popup on first start; CheckForUpdates = false does not stop it (app.cpp: it opens while state/updates/.onboarded is missing). Fix: an empty update-onboarded seed to .local/share/StrikerX3/Ymir/state/updates/.onboarded. After the user accepted the popup the FIT's profile held exactly that (0-byte .onboarded, CheckForUpdates/IncludeNightlyBuilds false) and every seeded value survived Ymir's write-back. Seed hot-deployed; a fresh profile (Reset settings) not yet launched.
- 2026-12-12 options page (host): every choice applied to the FIT's real Ymir.toml parses as TOML with
  the intended values and restores (only difference: emuopts' final newline, Ymir writes none); the
  x86_64 v0.4.1 binary read the patched file and wrote all 7 values back at exit, 16:9 too;
  emu-key-drift check: 18/18 keys in the v0.4.1 tree. Not yet seen in the plugin on HW.
