# Play Together (Sunshine host + Moonlight join) — plan

Status: agreed in chat 2026-11-29 (branch feat/play-together). Phase 0 done; Phases 1-2 ported
(not built, no HW); overlay build + relock next, then Phase 3.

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

### Phase 3 — CLI `/usr/lib/retroforge/playtogether` (Python, JSON, runs as player)
- Host: `status | start | stop | pin | guests | disconnect | remove` (127.0.0.1:47990, `cacert.pem` pinned).
- Join: `discover | pair | forget | hosts` (`QT_QPA_PLATFORM=offscreen moonlight pair`, never bare).
- Tests: port `tests/test-streaming.sh`.

### Phase 4 — OGUI plugin
- `playtogether_page.gd` (D5), PIN dialog, confirms (Stop while streaming, Remove, Forget), search on open.
- `library_playtogether.gd` (mirrors `library_store.gd`), absent with no paired host; launch through
  `retroforge-launch`.
- Godot tests; one UI change at a time, exact placement.

### Phase 5 — guest as player 2 (RetroForge-specific)
- HW: does InputPlumber leave Sunshine's virtual pad alone (OGUI manage-all)? Do OGUI menus react to it?
- Per emulator, port 2 with a hot-plugged pad: RetroArch cores, Dolphin, ARMSX2, Flycast, RMG, RPCS3,
  Cemu, xemu; missing port-2 seeds added.
- Rejoin keeps the slot; Disconnect unplugs the pad.

### Phase 6 — HW gates (dev card)
- Gen2 host <-> SM8250 guest both ways: picture, sound both sides, player 2 in RetroArch + one
  standalone, Disconnect, rejoin without PIN.
- AR50 Lite join (Air X): VA-API decode 720p/1080p60.
- Thor dual screen as host. Phone/PC guest (Guide). Two guests on one gen2 host.

### Phase 7 — security review + docs
- Ports 47984-48010, injected input, the capability, the localhost API.
- Docs: what a guest can reach; Tailscale.

## Risks

| Risk | Level | Mitigation |
|---|---|---|
| Emulators miss a hot-plugged player 2 or slot it wrong | High | Phase 5 audit, port-2 seeds |
| InputPlumber/OGUI grabs or merges the guest pad | Medium | Measure first; pin Sunshine's pad type |
| Release card size cap | Medium | Measure in Phase 0; Moonlight as a download if needed |
| Guest drives host menus (Settings, power) | Medium, accepted on Nova-Deck | Plain-words text; Disconnect/Remove always reachable |
| SM6115 encoder no rate control | Known | Join only on AR50 Lite (D6) |
| Sunshine GPU work on gamescope's ring | Low | fps with/without hosting |
| One guest's Quit ends another's stream | Fixed by 0004 | Two-guest test |
