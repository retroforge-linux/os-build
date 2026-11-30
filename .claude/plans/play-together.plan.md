# Play Together (Sunshine host + Moonlight join) — plan

Status: agreed in chat 2026-11-29 (branch feat/play-together). Phase 0 done; Phases 1-4 written
2026-11-29/30 (offline tests green, nothing on HW). 2026-11-30: overlay built (10 packages), relocked
(574cd99b: 4 retroforge rows + 59 snapshot deps, 375 MiB installed before trim, Qt6 ~220 of it), `make
test` green after c7d8571b (a tile's Moonlight at oom_score_adj 900, caught by test-oom.sh). Dev card
built + verify-card OK at d2ae1c53 (out/images/sdcard.img, dev mode; root slot 909 MiB allocated of 2
GiB, was 847). Next session: flash two devices, the Phase 5/6 HW pass. Nothing pushed.
2026-11-30: rebased on main 36a5b8f4 (gamescope 0058-0060 pointer plane, ffmpeg 0004; ffmpeg lock row
re-hashed in the relock commit); the d2ae1c53 card is stale, a new dev card is built from the rebased tree.

## Why

Most retro multiplayer is local multiplayer. A RetroForge device hosts its whole session (any
emulator or game) with Sunshine; a friend joins with Moonlight from another RetroForge device, a
phone or a PC, and plays as player 2. Ported from Nova-Deck's `sunshine-streaming` branch (the
upstream remote; plan `.claude/plans/sunshine-streaming.plan.md` there, HW-passed on
Pocket FIT (gen2) and Pocket Max (SM8250) as host and guest, 2026-11-21..24).

## What we already have vs Nova-Deck

| Area | State here |
|---|---|
| Kernel (iris VA-API controls) | Done: `1390` (= their 1104, PREPEND_SPSPPS gen1), `1270` (visible size, their 1106), `1420` (= 1107, gen1 decode order), `1440` (= 1108, Radxa gen2); AR50 Lite also `1400`/`1450`/`1460` |
| mDNS | avahi-daemon is enabled (`60-retroforge-shares.preset`): Sunshine's own avahi publisher works; their `sunshine-advert` (4cbdc7fa, resolved D-Bus) not needed |
| ffmpeg | `packages/ffmpeg` 8.1.2 links libva |
| GPU-priority layer | `retroforge-gpu-priority` 0001 exports `vkGetInstanceProcAddr` = the bug that hung Moonlight on Nova-Deck; `retroforge-launch` sets `RETROFORGE_GAME_LOWPRIO=1`. Port b00472f2 |
| UI | Not portable (Decky/React, Steam tiles). Rewritten in GDScript in `apps/ogui-retroforge-plugin`; the Python backend logic (pinned-TLS Sunshine API client, offscreen `moonlight pair`) reused as a CLI |
| Root backend | None: the plugin runs as `player`, so the root-reads-a-user-file hardening is moot |

## Decisions (agreed 2026-11-29)

- **D1** Ship both sides: Sunshine (host) and Moonlight-qt (join).
- **D2** Stream the whole session (Sunshine app "Desktop"). The guest sees OGUI menus and its pad can
  drive them; the page says so in plain words.
- **D3** Hosting off at every boot; only the UI switch starts it (not remembered across boots).
- **D4** Guests bring a controller only: keyboard, mouse, touch off.
- **D5** A main-menu **Play Together** page (Host: switch, PIN entry, guests with Disconnect/Remove;
  Join: hosts found on the LAN, Pair, Forget), plus a **Play Together** library with one tile per
  paired host launching `moonlight stream <uuid> Desktop` like any game (gamescope focus, in-game
  menu). Tile key = the host's Sunshine UUID.
- **D6** Host + join on gen2 (SM8550/SM8650/SM8750) and gen1 SM8250. AR50 Lite (SM6115/SM4450): join
  only at first (the SM6115 encoder ignores rate control, fixed QP; `1400` note).
- **D7** Internet play over Tailscale (shipped): Join has "Add by address"; documented, not automated.
- **D8** (2026-11-29, after Phase 0) Moonlight-qt as Nova-Deck builds it (system ffmpeg, libplacebo,
  Qt6: 61 new packages, 360 MiB installed), with our `packages/ffmpeg` moved from `DEV_PKGS` to `PKGS`.

## Phases

### Phase 0 — check on our tree (read-only) — DONE 2026-11-29
- `1390`/`1420`/`1440` = Nova-Deck `1104`/`1107`/`1108`, changed lines identical. Our `1270` is a
  different visible-size fix from their `1106` (tested on the Air X, not SM8250): **HW owed: SM8250
  `h264_vaapi` 1920x1080 through qcom-va-driver.**
- Sunshine carries five patches upstream (0001-0005), not four. Same pinned commits as upstream, so they
  apply by construction; Moonlight 0001 dry-run on the 6.2.0 tarball here.
- Size (snapshot db vs our lock): Sunshine adds libva only (its FFmpeg and Boost are static); Moonlight
  adds 61 packages, 360 MiB installed (ffmpeg's codec tree, Qt6 base/declarative 198 MiB, libplacebo).
  The last rootfs was 847 MiB allocated in the 2 GiB slot. -> D8. Built size still to read.

### Phase 1 — packages (one commit per upstream commit, "Ported from upstream <sha>.") — PORTED 2026-11-29
- `qcom-va-driver` (7b3d9ee1 + BITRATE_PEAK-only-if-present patch), no `msm` alias.
- `sunshine` (285435a7, 5f9d0d6c, a2573758, 394fd273, 7a839347, 42e8c342 -> patches 0001-0005).
- `moonlight-qt` (d1fcdd38, c639fc5d `.desktop` env, 81145588 message -> "Play Together").
- `retroforge-gpu-priority` layer entry points renamed (b00472f2).
- Pins, ETags, lock rows measured ourselves; `PKGS` in `customize-base.sh` with justification.
- Tarball sha256s measured (qcom-va-driver, miniupnpc, MoonlightSrc: same as upstream); Sunshine tag
  checked with ls-remote. **Owed: overlay build, `make relock`, built sizes.**

### Phase 2 — host service — PORTED 2026-11-29 (c1456335, 44dca965, 394fd273, 0a36dd07, 42e8c342)
- `retroforge-sunshine.service`: `User=player`, ambient `CAP_SYS_ADMIN` (not setcap:
  `secure_getenv` + `LIBVA_DRIVER_NAME`), `XDG_RUNTIME_DIR`, syscall filter (42e8c342), no `[Install]`.
- `sunshine.conf` (localhost web UI, keyboard/mouse off, `sunshine_name` = device model),
  `sunshine-creds`, `sunshine-start`, `sunshine-apps.json` ("Desktop").
- uhid/uinput udev rule, `/dev/uhid` to `player` only while hosting.
- polkit: `player` starts/stops this unit only (`50-retroforge-tailscale.rules` pattern).
- Not ported: 4cbdc7fa `sunshine-advert` (avahi-daemon is enabled here; Sunshine publishes itself).
- Dual-screen boards (Thor): primary CRTC only (HW check).
- Tests: port `tests/test-sunshine.sh`, `tests/test-guard.sh` parts.

### Phase 3 — CLI `/usr/lib/retroforge/playtogether` (Python, JSON, runs as player) — DONE 2026-11-29 (a2bde007, 20c7c02f)
- Host: `status | start | stop | pin | guests | disconnect | remove` (127.0.0.1:47990, `cacert.pem` pinned).
- Join: `discover | pair | forget | hosts` (`QT_QPA_PLATFORM=offscreen moonlight pair`, never bare).
- Tests: port `tests/test-streaming.sh` -> `tests/test-playtogether.sh` (162 checks).
- Modules = Nova-Deck's Decky backend minus its root-only layer (setpriv, PyInstaller env); `hosts.py`
  rewritten (uuid -> name + address, not a Steam appid); `join stream <uuid>` = upstream's stream-host.
- Security review 2026-11-29: no critical/high. Fixed: Moonlight orphaned when the CLI is killed
  (PR_SET_PDEATHSIG, SIGINT/SIGHUP), a guest left blocked by a cancelled Disconnect or failed Remove,
  a corrupt hosts file locking the list (moved to .bad), fsync. **Accepted (as Nova-Deck):** anything
  running as player can read the web UI password and approve a pairing; the web UI answers localhost only.

### Phase 4 — OGUI plugin — DONE 2026-11-30 (55b0b779), not on HW
- `playtogether_page.gd` (D5), PIN dialog, confirms (Stop while streaming, Remove, Forget), search on open.
- `library_playtogether.gd` (mirrors `library_store.gd`) + a "Play Together" library tab, absent with no
  joined host. The tile runs `playtogether join stream <uuid>` directly, not through retroforge-launch
  (so the game-priority layer is not even loaded; b00472f2 ported anyway).
- Built as: Main menu > Play Together under Apps/Steam, `apps_screen.gd` reused (titled) with two
  entries, Host and Join (`playtogether_page.gd`); the PIN window `playtogether_pair.gd`.
- test-plugin.sh: Nova-Deck's panel checks adapted (13); all plugin scripts parse against OGUI 0.47.0
  with its core extension (844 passed).
- Godot tests; one UI change at a time, exact placement.

### Phase 5 — guest as player 2 (RetroForge-specific)
- Offline audit 2026-11-30: OGUI sets InputPlumber `manage_all_devices = true` (OGUI 0024), so IP most
  likely takes Sunshine's pad and gives the guest its own composite pad, named like the host's
  ("Xbox One Elite 2 Controller", SDL index 1). RetroArch (sdl2, autoconfig by name, player 2 index 1)
  should need nothing. Port 1 only in the seeds: Dolphin `[GCPad1]`, ARMSX2 `[Pad1]`, RPCS3 `Player 1
  Input`, Cemu `controller0.xml`; Flycast assigns ports itself. Seeds for port 2 wait for the HW name.
- HW: does InputPlumber take Sunshine's virtual pad (name, index)? Do OGUI menus react to it? A PC
  guest's Guide: does it open the host's menu?
- Per emulator, port 2 with a hot-plugged pad: RetroArch cores, Dolphin, ARMSX2, Flycast, RMG, RPCS3,
  Cemu, xemu; missing port-2 seeds added.
- Rejoin keeps the slot; Disconnect unplugs the pad.
- HW 2026-11-30, FIT host / Max guest (card 9e2ac2b4): InputPlumber does NOT take Sunshine's pad (the
  offline guess was wrong). CompositeDevice0 "KONKR Pocket FIT" keeps only the built-in pad (event4/5);
  the guest arrives raw as js3/event17 "Sunshine (libvirtualhid) X-Box Series Controller" (Xbox Series,
  picked from the client's type), next to js1 = IP's "Microsoft X-Box One Elite 2 pad". Sunshine also
  makes js2 "libvirtualhid Mouse (Absolute)" although mouse = disabled: check it never takes a
  player slot. Port-2 seeds key on the Sunshine name. The guest pad does not drive OGUI (it only reads
  InputPlumber's composite): user, 2026-11-30: "not really an issue".
- Later the same day: InputPlumber DID try to claim the pad. With OGUI's manage_all_devices, upstream's
  65-generic_gamepad.yaml matches any joystick. It added the pad twice, the second grab failed (EBUSY),
  and the pad was left hidden (event/js mode 000). RetroArch still read it through hidraw. Fixed in
  aa502785: `/etc/inputplumber/devices.d/10-retroforge-sunshine-ignore.yaml` ignores
  "Sunshine (libvirtualhid)*" by name (not 045e:0b13, which a real Bluetooth Xbox Series pad also has),
  sorted before 65-. HW: a fresh pad is `crw-rw---- root:input`, IP logs nothing, and the Max is
  player 2 in RetroArch (SNES).
- Dolphin, from source 2026-11-30 (not on HW): Sunshine's Xbox Series pad is Bluetooth 045e:0b13, which
  Dolphin 2609's SDL (3.4.12, submodule f87239e7) names "Xbox Series X Controller" (controller_list.h,
  the same table that gives our 0b00 its HW-verified "Xbox One Elite 2 Controller"); Dolphin numbers
  devices per name from 0. Seeds: GameCube ports 2-4 (`SIDevice1-3 = 6`, `[GCPad2-4]` on
  `SDL/0-2/Xbox Series X Controller`, port 1's bindings) and Wii Remotes 2-4 (`Source = 1`, same pads,
  remote 1's layout). GameCube ports follow their device ("Always Connected" off: GCPadEmu.cpp
  GetInput, SI_DeviceGCController.cpp give no response without it, and every hot-plug refreshes it),
  so solo games see one pad and a guest plugs in mid-game. Emulated Wii Remotes do not: Dolphin
  connects all four at boot (WiimoteDevice.cpp SetSource -> Activate); user 2026-11-30: accepted.
  The seeds are first-run only, so existing installs need Apps > Dolphin > Reset settings. A guest
  whose client sends another pad type (DualSense) gets another name and no binding.
  HW 2026-11-30, FIT host / Max guest (card e97bc72a, fresh Dolphin home): Super Mario Strikers, the
  Max is player 2 (user). Dolphin's CI log: `Added device: SDL/0/Xbox Series X Controller` next to
  `SDL/0/Xbox One Elite 2 Controller`; only PAD 0 and PAD 1 answer "Get Origin" (ports 3-4 seeded
  but give no response, so the game saw two pads).
  Wii, same session: New Super Mario Bros. Wii, the Max is player 2 (user). Remote 2 on
  `SDL/0/Xbox Series X Controller`; as the source said, all four emulated remotes come up at boot
  (Motion Plus attached on Wiimote 0-3), and the game later re-attached remotes 2 and 3 (nothing failed).
  "Bluetooth not found" is Dolphin's real-remote scan only.
  Two guests, same day (Max + Air X on the FIT, NSMBW): both rejoined mid-game as
  `SDL/0/Xbox Series X Controller` and `SDL/1/...` (Wii Remotes 2 and 3) and played (user).
- Other standalones, from source 2026-11-30 (not on HW). Key fact: Sunshine's udev rule lets the player
  read the guest's hidraw node, so SDL's HIDAPI driver opens it, and HIDAPI devices are added before
  evdev ones: in emulators that number pads by SDL index, a guest already streaming at start became
  SDL-0 (player 1). Fix per emulator (user): `SDL_HIDAPI_IGNORE_DEVICES=0x045e/0x0b13` keeps it on
  evdev, in js order after InputPlumber's pad (which has no hidraw). Empty ports: always on (user).
  - RPCS3 (1b90d1c1, system SDL 3.4.14 in the AppImage): Players 2-4 on `Xbox Series X Controller 1-3`,
    by name; an absent pad stays DISCONNECTED ("Keep pads connected" off), attaches mid-game.
    HW 2026-11-30 (FIT host, Max joined first): the Max is player 2 (user). RPCS3.log: SDL found the
    guest FIRST through HIDAPI (guid ...000000006800, /dev/hidraw2) and the host second (evdev), yet
    `Pad 0: device='Xbox One Elite 2 Controller 1'`, `Pad 1: device='Xbox Series X Controller 1'`:
    binding by name ignores the order, so no hint is needed; Pads 2-3 are empty placeholders.
  - ARMSX2 2.9 (bundled SDL 3.4.16): `[SDLHints]` + `[Pad2]` DualShock2 on SDL-1 (Pad1's bindings);
    port 2 always connected (HasConnectedPad checks the type). No multitap.
    HW 2026-11-30 (FIT host, Max joined before ARMSX2's first run, Soulcalibur II): the Max is
    player 2 (user); emulog: `Opened gamepad 1 (... player id 0): Microsoft Xbox One Elite 2` (SDL-0),
    `Opened gamepad 2 (... player id 1): Xbox Series Controller` (SDL-1, 16 buttons = the evdev
    node, so the hint held), and "Rumble is supported" on both: evdev keeps the guest's rumble.
  - DuckStation latest (2c79bd36, SDL 3.4.20): `[SDLHints]` + `[Pad2]` AnalogController on SDL-1.
    HW 2026-11-30 (FIT host, Max joined BEFORE the game started; the player's settings.ini merged
    by hand): the Max is player 2 (user); log `Device 'SDL-0' connected: 'Microsoft Xbox One Elite 2'`,
    `Device 'SDL-1' connected: 'Xbox Series Controller'` (names from DuckStation's own
    gamecontrollerdb.txt; SDL's controller_list is unchanged in 3.4.20).
  - Cemu nightly (2f49c079, SDL3 3.4.20 directly since f3fecba3): controller1.xml, Wii U Pro
    Controller, uuid `0_05004d885e040000130b000013050000` = SDL's evdev GUID (bus 0005, CRC16 0x884d
    of the Sunshine name, version 0513 read on HW; the method reproduces controller0's GUID), env
    hint keeps HIDAPI's other GUID away. Player 2 always connected (padscore checks the type only).
    HW 2026-11-30 (FIT host, Max joined first, Super Mario 3D World): Cemu works (user). The FIT's
    SDL3 reads `030010f85e040000000b000001000000` (controller0) and, with the hint,
    `05004d885e040000130b000013050000` (controller1), both gamepads; without it the guest is listed
    FIRST with the HIDAPI GUID `...000000006800`, the ordering the hint prevents.
  - Flycast 2.7: port = SDL device index; `[input] device2 = 0` (port B, built at game start), env hint.
    Guest mapping pad-guest.cfg on the guest's raw numbers (measured, below), no menu combo.
    HW 2026-11-30 (FIT host, Max joined before the first Flycast run, Dead or Alive 2): the Max is
    player 2 (user); `Opened joystick 0 on port 0: 'Xbox One Elite 2 Controller'`, `Opened joystick 1
    on port 1: 'Xbox Series X Controller'`; both mappings seeded, emu.cfg keeps `device2 = 0`.
  - hakuX: the front end ORs every pad into player 1 (linux_main.c:503-509) and reads no config, so a
    seed cannot do it; the core supports 4 players and live plug (nc_pad_plug). Needs a change in
    sunshineinabox/hakux: 045e:0b13 pads take players 2-4, fed per player (not ours to make).
- Sunshine 0007 (2026-11-30): `keyboard`/`mouse = disabled` also create no virtual keyboard, mouse,
  touchscreen or pen tablet (upstream only drops the events; the mouse's js node took a pad slot).
  HW 2026-11-30, FIT (hot-deployed): with a guest streaming, Sunshine's only input device is
  "Sunshine (libvirtualhid) X-Box Series Controller" (js2). Its evdev node: the whole BTN_A..BTN_THUMBR
  block (SDL raw A0 B1 X3 Y4 Select10 Start11 Guide12) and the host's axes (abs 3003f): Flycast's
  pad-guest.cfg uses those numbers.
- Host screen vs a guest's pad (2026-11-30): Godot's joypad driver (SDL3 in Godot 4.7.1) holds the
  guest's hidraw open, so a guest's buttons closed the host's screensaver and kept it lit (window_input,
  as OGUI 0048). Menus were never driven: InputManager drops raw joypad events while InputPlumber runs.
  User: ignore the guest. 207ffe25: screensaver.gd and PowerSaver (0048) skip 045e:0b13 joypad events
  (Input.get_joy_info vendor_id "1118", product_id "2835"), plugin 0.1.146. HW 2026-11-30, FIT host
  with the Max joined (OGUI pck + plugin hot-deployed): screensaver up at 18:46:27, the Max's buttons
  did not close it, the FIT's did at 18:46:55 (user + log). Hot-deploy note: a bumped plugin must go
  to /usr/share/retroforge/opengamepadui/retroforge.zip, or install-ogui-plugin puts the image's back.
- OPEN, Sunshine crash with two guests (HW 2026-11-30 16:24:20, FIT): NSMBW started while both
  streamed; the plane changed (939x528), both sessions rebuilt capture + encoder at once, and Sunshine
  died with SIGBUS (BUS_ADRALN, pc 0x2) in libgallium `st_init_limits` (st_extensions.c:498,
  `screen->get_disk_shader_cache` read as 0x2) while creating a GL context: the freedreno
  pipe_screen was already freed or overwritten. systemd restarted it (both streams ended, both pads
  unplugged); the guests rejoined without a PIN. A lone guest went through the same rebuild cleanly
  several times. Likely one session's EGL display teardown racing the other's context creation on
  the shared screen (unconfirmed: the core holds only the crashing thread, no gdb on the card). Next:
  Developer tools on (gdb), reproduce, all-thread backtrace; then serialize Sunshine's per-session
  EGL setup/teardown or keep one EGL display.

### Phase 6 — HW gates (dev card)
- HW 2026-11-30, FIT -> Max: joined and streaming. Host: HEVC (hevc_vaapi, Iris) at 14.99 Mbps,
  KMS capture followed the rotated bottom plane (one reinit, 0001/0002), sunshine ~18% CPU, OGUI up;
  mDNS service name is the hostname "retroforge" (serverinfo carries "KONKR Pocket FIT", which the
  join side reads). No CAP_SYS_NICE: setpriority -10/-15 and the HIGH EGL priority are refused
  (harmless so far; decide after a load test). Guest: VA-API HEVC decode, EGL/GLES renderer on x11,
  frame pacing off (144 Hz panel, 60 fps stream). This card needs `touch /tmp/perfetto-producer` +
  a session restart per boot (main's Mesa 0037/0038 OGUI segfault, not ours, left to its author).
  Sound on both sides: the Max plays the stream's, the FIT's speaker keeps playing (0003) (user).
  Disconnect from the FIT's panel (~14:04:40) with SNES running: the Max's stream ended, its pad left
  the FIT, and Sunshine logged nothing (as on Nova-Deck). The Max rejoined without a PIN 15 s later:
  `Executing [Desktop]` again (the only guest's Disconnect ends the app), a new pad (event16/js3
  `crw-rw----+ root:input`), and InputPlumber's only composite device is still the FIT's own pad.
  Remove (asks first): the FIT's guest list emptied, the pad went, and the Max's requests were refused
  ("Client certificate identity is not paired"). The Max's tile then refused with "has not been paired.
  Please join it in Play Together first." (Moonlight 0001). Joining again was blocked: the Join row was
  disabled for a host the guest still lists. Fixed in f4173fc0 (as on Nova-Deck). HW: Join, PIN on the
  FIT, the Max streams again.
- HW 2026-11-30, Max -> FIT (the Max hosting, card e97bc72a, no 0007): the FIT joined (PIN) and streams;
  HEVC 8-bit (hevc_vaapi; Main10 refused) at 14.99 Mbps, capture followed the Max's rotated bottom plane
  (`Reinitializing capture: bottom plane [53] is rotated unlike plane [59]`, 0001/0002), the FIT's pad
  is js3, Sunshine ~30% CPU. Both cards' hostname is "retroforge": the Max's mDNS service became
  "retroforge #2" while the FIT still hosted (the join side shows serverinfo's name, so harmless).
- Gen2 host <-> SM8250 guest both ways: picture, sound both sides, player 2 in RetroArch + one
  standalone, Disconnect, Remove, rejoin without PIN; a guest's quit ends only its own stream (0005).
- SM8250 hosting: h264_vaapi 1080p encode on our kernel 1270 (not Nova-Deck's 1106).
- AR50 Lite join (Air X): VA-API decode 720p/1080p60.
- Thor dual screen as host. Phone/PC guest (Guide). Two guests on one gen2 host.
- Pointer on a rotated host (open gap, below): Air X or Retroid Pocket 5 hosting, a mouse on the host,
  the pointer moved to each corner; where the guest's stream shows it, and which way it points.

#### Stream picture vs gamescope's planes (HW 2026-11-30, FIT host, Max guest)
Sunshine 0001 streams the CRTC's bottom plane, and gamescope's planes broke that twice:
- **After a game exits, the guest kept its last frame:** gamescope painted the last focused window's
  held frame as the base layer under OGUI (a Steam overlay that never takes focus). Fixed in gamescope
  0062 (a3c45a4a; 0061 before the rebase onto main e35c3cc7, whose 0061 is pixel shift): the held frame is dropped while nothing is focused, and a frame holding only a
  shown overlay is presented. HW: FIT panel back to OGUI at once, the Max shows OGUI live.
- **In a game, the guest saw a small picture top left:** gamescope scans the game's own buffer
  out (SNES in RetroArch: 597x448 XR24) and the DPU scales it to `1080x1439+0+240`; Sunshine took
  the stream size from the CRTC, so the small frame landed unscaled in the 1920x1080 stream. User
  decisions 2026-11-30: no forced composite on the host, no composition in Sunshine; Moonlight cannot
  scale (fixed stream size per session, no region info); launchers sizing games to the panel is out
  (hosting can start with a game already running). Fixed in Sunshine 0006: it captures the plane's
  SRC rectangle, and the per-client conversion already scales it to that client's stream with the
  aspect kept. HW: FIT logs `Capturing the plane's 597x448+0+0 for a 1920x1080 output`, the Max
  shows the game full screen.

#### Leaving keeps the guest's pad (deliberate, as on Nova-Deck)
The tile runs `moonlight stream <uuid> Desktop` without `--quit-after`, so a guest leaving the stream
only disconnects; Moonlight sends no Quit. Sunshine keeps that guest's pads per paired client while
its app runs, and our "Desktop" runs no command, so it never ends by itself. On rejoin Moonlight sends
`resume`, Sunshine hands back the same pad (`ControllerNumber already allocated [0]` is that reuse,
harmless), and the game keeps the guest as the same player. HW 2026-11-30, FIT -> Max: leave and
rejoin gave the same `event17`/`js3` pad. Nova-Deck chose this with its user ("the tile never uses
`--quit-after`"). Their reason then, a Quit ending every guest's stream, is gone with 0005. Two
reasons still hold:
- A game never sees player 2 vanish and come back when a guest steps away.
- When the last streaming guest quits, Sunshine ends its app and unplugs the pads of every guest who
  had only stepped away.
The cost, accepted: a guest who leaves for good leaves an idle player 2 behind. The host's Disconnect
(or stopping hosting) unplugs it. User 2026-11-30: keep it; a `--quit-after` change was reverted.

#### Open gap: the pointer on a rotated panel (Nova-Deck left it open too)
Sunshine 0001 captures the CRTC's bottom plane and skips the cursor plane; upstream kmsgrab then
blends the cursor plane in itself, at its CRTC_X/CRTC_Y. On a quarter-turned panel those are panel
coordinates while the captured framebuffer is upright (0002 only swaps the stream's sides), so the
pointer lands in the wrong place; 180 is unhandled entirely. Nova-Deck's plan says the same ("Not done:
the cursor plane's position on a rotated panel ... the 270 path has the same gap, and 180"), and its
later step (blend the upper planes in Sunshine's EGL RGB->NV12 pass, replaying the DPU's position, alpha
and rotation) was never written. Main's gamescope 0059 (drm_cursor_plane on, 2026-11-29) makes it
reachable: before, a visible pointer forced a composite, so it was already in the bottom plane; now it
always rides the cursor plane. 0060 also stores the cursor image pre-turned, so Sunshine would draw it
turned as well. If liftoff ever puts the pointer on an overlay plane instead, 0001 drops it from the
stream. Since 0006 a game's plane frame is scaled too, so a blended pointer is even further off in games. Pad-only guests may never see a pointer: fix (a Sunshine patch mapping the cursor's position
and image back onto the upright frame) only if the HW check shows it in a real session.

### Phase 7 — security review + docs
- Ports 47984-48010, injected input, the capability, the localhost API.
- Docs: what a guest can reach; Tailscale.
- Review 2026-11-30 (security-reviewer, read-only; H1/M1/M2 checked against the files). No CRITICAL.
  User 2026-11-30: no fixes needed; recorded as accepted.
  - HIGH H1: no bind_address/address_family in sunshine.conf and no firewall in the image, so while
    hosting is on every Sunshine port listens on every interface (Wi-Fi, USB-net, tailscale0) for a
    process holding CAP_SYS_ADMIN. Off at boot (no [Install]). Possible fix if revisited: the unit's
    IPAddressDeny=any + IPAddressAllow= private ranges, 100.64/10, Tailscale's fd7a:115c:a1e0::/48.
  - MEDIUM M1: any peer can start a pairing (32 pending max, nvhttp.h:57; 10 s); no brute force (the
    guest picks the PIN, the host types it, a wrong PIN spends the id), but the pending row shows only
    an address, so a stranger could be paired by a host expecting a friend.
  - MEDIUM M2: CAP_SYS_ADMIN ambient with NoNewPrivileges, ProtectSystem=full, RestrictNamespaces and
    a syscall denylist; no ProtectKernel*/ProtectControlGroups/ProtectClock/LockPersonality/
    RestrictAddressFamilies/PrivateTmp.
  - MEDIUM M3: tailscale --operator=player lets player-level code use serve/funnel (by design).
  - LOW: web UI password random per start in a 0700 runtime dir (player-readable, no boundary); the
    CLI pins Sunshine's own cert; no argument injection (argv arrays, validated ids/PIN/addresses); the
    /dev/uhid ACL only while running.
  - What a guest can reach: the host's picture and sound, and one gamepad as the next player in the
    open game or emulator. No keyboard, mouse or touch (sunshine.conf + 0007), no OGUI menus/Settings/
    power (InputManager drops raw joypad events; the screensaver/PowerSaver ignore the pad), no app
    launch (sunshine-apps.json: one "Desktop" with no command; the web UI needs the password and a
    local origin), only its own stream ends (0004/0005). Docs should add: hosting off on public Wi-Fi,
    tailnet peers can try to pair, tailnet ACLs are the user's.

## Risks

| Risk | Level | Mitigation |
|---|---|---|
| Emulators miss a hot-plugged player 2 or slot it wrong | High | Phase 5 audit, port-2 seeds |
| InputPlumber/OGUI grabs or merges the guest pad | Medium | Measure first; pin Sunshine's pad type |
| Release card size cap | Medium | Measure in Phase 0; Moonlight as a download if needed |
| Guest drives host menus (Settings, power) | Medium, accepted on Nova-Deck | Plain-words text; Disconnect/Remove always reachable |
| SM6115 encoder no rate control | Known | Join only on AR50 Lite (D6) |
| Sunshine GPU work on gamescope's ring | Low | fps with/without hosting |
| Host pointer misplaced/turned in the stream on rotated panels | Low (pad-only guests) | Phase 6 pointer check; a Sunshine patch if seen |
| One guest's Quit ends another's stream | Fixed by 0004 | Two-guest test |
