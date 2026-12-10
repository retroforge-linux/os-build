# umu-steamcli: Steam games without Valve's client

Branch `umu-steamcli` (from main ba69d371, 2026-12-08).

## Goal (user, 2026-12-08)

Valve's Steam client is no longer what runs Steam games, nor what downloads them: it is an opt-in
download, opened on demand for what only it does (Remote Play, Steam's own UI). Launches, installs,
updates and Steam Cloud go through our umu-style launcher and
[steamcli](https://github.com/retroforge-linux/steamcli). Nothing of Steam's runs in the background.

## Decisions

| | Decision |
|---|---|
| D1 | **No client in the background**: opened on demand only. 2026-12-08 (user: "remove the steam in background buttons ... clean up old steam background stuff unless its needed for remote play"): Apps > Steam Client's keep-running and start-without-Steam toggles are gone, and with them the kept unit, the boot prestart, minimal/full parking, `steam-install-app --quiet`, `retroforge-steam-proton pending`, and the `KEEP_RUNNING` / `DIRECT_LAUNCH` settings. Starting without the client is always tried first. retroforge-steam-keep keeps games/end/pause/resume/follow/sweep. |
| D2 | **Launch without any client**: retroforge-steam-direct's *built* launch, the store's command for GOG/Epic games (`<SLR4 arm64>/_v2-entry-point --verb=waitforexitandrun -- <proton>/proton waitforexitandrun <exe> <args>`) with `UMU_ID=<appid>`, `STORE=steam` (umu-protonfixes' gamefixes-steam; Proton skips steam.exe). Tried first; then Steam's logged launch; then the client. |
| D3 | **Not umu-run itself**: it takes the program to run from its caller, so it does not answer what a Steam game runs; and docs/steam-arm64.md turned it down (second runtime copy, update check per launch, Python deps). Its conventions are used. |
| D4 | **Launch entries from steamcli** (user's pick): `apps info --json` gains `launch` (config/launch); branch `launch-entries` in ~/Documents/GitHub/downstream/steamcli, uncommitted, for the user to send upstream (Philippe Simons' project). Until a release has it, the client's app cache serves when there is one. |
| D5 | **steamcli packaged from its release binary** (packages/steamcli, sha256 from SHA256SUMS; 0 LSE atomics). |
| D6 | **Steam's own library** for steamcli installs (`--library ~/.local/share/Steam`): OGUI, compatdata, shadercache and the opt-in client share it. |
| D7 | **Steam API without a client** (achievements, stats, playtime): later. Plan: games that ship a Steam API library get Valve's minimal client beside them; longer term SteamInRust's steamclient crate (MIT) as our own steamclient + a `steamcli serve` relay. No SteamStub support either way. |
| D8 | **Steam art from steamcli** (user, 2026-12-09: "shouldn't the fix go in steamcli"; done on steamcli main, release 0.1.6): with no client there is no `appcache/librarycache`, and Valve's fixed-name CDN path had no portrait for 28 of 165 games (newer games keep art in hashed folders, old ones only a `portrait.png`). `steamcli apps list/info --json` give `art` {portrait, header, hero, logo} as `shared.akamai.steamstatic.com/store_item_assets` URLs, from the store (`StoreBrowse.GetItems`, account's country) over app info (`library_assets_full`, `header_image`); `store steam games` carries them, the cards fetch them (cached per URL hash), the fixed name stays the fallback. Pocket FIT: 161 of 166 games with a portrait (the 5 without are delisted). |
| D9 | **Linux builds in Steam's scout runtime** (user, 2026-12-09: "when switching to a linux game (or for linux only games) download 1070560 and run it through it"): a Steam game's Linux build installs Steam Linux Runtime 1.0 (scout, app 1070560, 75 MB) with Valve's FEX tool, and runs under Valve's FEX through its `steam-runtime/run.sh` (LD_LIBRARY_PATH, guest's libraries first, no container), as desktop Steam does; Valve's tool lists map no Linux game to scout (sniper x2, Lepton x2): it is Steam's default. Missing scout: runs bare, logged. Braid's Linux launcher needed i386 libXft/fontconfig/FLTK; Braid itself still needs the Steam API (D7). A Linux build's launch is the game's child subreaper and waits for its last process (Braid.bin.x86 starts its launcher and exits: the guest was released under it, saves synced early, Play hit the host's /bin/sh). HW check: Braid Linux launcher on the FIT, Megabonk unchanged. |

## Phases

1. **Launch** (this branch, done in the tree, not HW-tested): packages/steamcli; built launch in
   retroforge-steam-direct (prefix set-up, `steamcli cloud sync` before and after, conflicts sync
   nothing); /usr/bin/steam starts a built launch before the client's bootstrap; keep-running off.
   tests: test-steam-direct (199), test-steam (221).
2. **Installs and sign-in** (in the tree, not HW-tested). User 2026-12-08: the sign-in is a Steam row
   on Settings > Stores; Install goes through steamcli when it is signed in, else the client as before.
   `store steam status|sign-in|sign-out|games|install|uninstall` (the store helper): sign-in is
   `steamcli --json login`, its QR PNG under the row (`qr` events), Cancel = SIGTERM -> steamcli's
   SIGINT; `games` = steam-library + `steamcli apps list` (kept 6 h, old list kept offline); install =
   `steamcli --library <Steam> install <id> --os windows`, its progress fraction as N%, then the runtime,
   Proton, umu-database and `retroforge-steam-direct check` (launch entries cached). library_steam.gd
   routes list/install/uninstall there when steamcli's credentials.json exists.
   **Updates** (Steam, GOG and Epic the same way; user 2026-12-09): retroforge-session runs `store update
   --scheduled` 15 min after the shell, then every 6 h, in the user unit retroforge-store-update at Nice 10 /
   idle IO; skipped while a Proton game plays or no store is signed in. It checks each store (`steamcli
   update --check`, gogdl info's newest build vs the installed one, legendary list-installed
   --check-updates; <state>/retroforge/<store>-updates.json) and, unless Settings > Stores' Install updates
   automatically is off (update-settings.json), updates the games waiting. A launch holds the game's lock
   while it runs (steamcli's `steamapps/.steamcli-<id>.lock`; ours `<data>/locks/<store>-<id>.lock` for
   GOG/Epic); an update holding it is stopped (TERM to `$XDG_RUNTIME_DIR/retroforge/update.pid`) and the
   next run finishes it. One game: OGUI's Update (`store <s> update <id>`, or steamcli install for Steam),
   from a game page's Update button (OGUI 0093) or Downloads > Updates.
   **Main menu > Downloads** (user 2026-12-08: "a way to see downloads and updates ... a tab on the left
   menu"): apps_screen.gd + downloads_page.gd, under Play Together; the entry reads "Downloads (n)" while
   something runs. Downloading = OGUI's InstallManager (current with its step and %, the queue; Cancel
   through the library's can_cancel/cancel_install). Updates = update.json (running/done/checked/failed/
   stopped, a skipped run beside the last real one), Update now / Stop = `store update-now|update-stop`,
   then every store's waiting games with their own Update. Finished = installs/updates/uninstalls and the
   background run's games, kept in downloads-history.json; Clear all (row, or X) empties it.
3. **Shader caches**: `steamcli shaders fetch` (Shader.GetBucketManifest(appid, gpu_desc, driver_desc)
   -> depot manifest) into `shadercache/<appid>/fozpipelinesv6`, where shader-replay reads them; the
   gpu/driver strings captured from the client on our boards first. Replay still needs Steam's
   fossilize_replay (client installed).
4. **Client on demand** (background machinery removed 2026-12-08, D1): Remote Play / Steam UI only; its Cloud bookkeeping (remotecache.vdf) vs
   steamcli's after a session (HW check: conflict dialog?).
5. **Steam API** (D7).

6. **Client removed** (user, 2026-12-10: next, after the gaps below). Remote Play goes to Valve's Steam
   Link ARM client (`steamlink`, Raspberry Pi build), its hardware decode fixed from outside (env, shims,
   our own libraries beside it: never Valve's binaries, D-no-modification). Known from 2026-12-09: its
   closed display code crashed under gamescope; HW decode worked through drmprime. Gaps to close first:
   an achievement unlock reaching the profile; a SteamStub-wrapped game; Workshop subscriptions and
   downloads; owned DLC installed with the game; then Steam Input (Linux builds, glyphs, motion) and an
   IMU pad, parked (research 2026-12-10: InputPlumber reads IMUs only over IIO, ours are behind SSC).
7. **Background while playing** (user, 2026-12-10): Settings > Stores > Update while playing (off by
   default): off, scheduled updates wait for the game's end; on, they run during it at low priority.
   Insights and fstrim already wait for a game's end (wait-no-game).

## Open checks (hardware)

- A steamcli-installed Windows game starts from OGUI with no client installed; saves come down/up.
- A game the client used to run with Valve's Proton now runs with our default Proton in the same prefix.
- No client process after boot (no prestart since 2026-12-08).
- Remote Play: Main menu > Steam opens Big Picture, a stream starts, OGUI's Exit closes the client.
- Pause game in menus still freezes a game the client started (retroforge-steam-keep pause).
- Steam cards show art for the games that had none (PEAK, S.T.A.L.K.E.R. EE, Legend of Grimrock: D8); the screensaver shows their banners.
