# Emulator cleanup: wiping what an emulator leaves behind — plan

Status: proposal, written 2026-12-12 from a read-only look at main (f6cfb89d). Nothing is built.
The per-emulator paths below come from the definitions, their seeds and their notes; none has been
checked on a device yet.

Reviewed 2026-12-13 against main (e8645672): the code cited below still matches; Ymir (1e6d1c70,
70c17e41) landed after f6cfb89d and is added. Review changes are marked *(review)*.

Progress (2026-12-14): D1, D2, D3 and D4 are built. `emu_footprint.py` holds the rules (nesting by
deepest entry, links that are real folders kept, empty vendor parents pruned); `retroforge-emu remove`
takes `--clean`, `--everything`, `--dry-run` (sizes and file counts per entry) under the install lock;
launch_def accepts and checks `footprint`; every definition has one, written from its definition and
notes (the table below), then checked against each emulator's source at its catalog pin
(2026-12-14: every default location of player data is `data`, not `settings`, even where a seed
moves it, since a seed never overwrites an existing file; uncovered caches added; no new `board`
entries) and NOT yet checked on a device; test-launch.sh checks that each named path
lies in the footprint and that no two emulators overlap, retired ones included. The Apps page's
Delete asks step by step (`emu_cleanup.gd`), refused while a game runs. D3:
`/usr/share/retroforge/emulators-retired.json` holds the ten retired footprints (rebuilt from git
history; `shared` = report-only paths in the shared layout, e.g. RetroArch's armN64 folders);
`retroforge-emu leftovers` lists those with files left (not part of `list`: it walks the home); the
Apps list ends with "Left over" entries whose page names what is left and offers Clean up. Tested
end to end in OGUI (test-plugin.sh, apps cleanup-ui). D4: board-caches removes every definition's
`"board"` cache entries (`emu_footprint.py board-caches gpu|cpu`) instead of naming arqN64, arqSNES
and RPCS3; a cache entry's optional `"files"` pattern limits it to matching files (RPCS3's `*.obj`).
Still open: the device pass.

Decided 2026-12-13: the proposed answers below (1-3), and for 4: the Apps page dialog first, then D3.
One change to answer 2 in the building: a retired emulator gets a Left over entry only while it left
something a remove can take; what only the shared layout holds is named on its page, but alone it
makes no entry (no level removes it, so the entry would never go).

## Why

Deleting an emulator from the Apps page removes only its download. Its settings, caches and some of
the player's data stay in `$HOME`, in folders that differ for every emulator. Nothing knows where
they all are, so nothing can offer to remove them. Emulators dropped from the catalog are worse off:
they have no Apps row at all, so their files can never be removed from the device.

Goal: one tool call that knows everything an emulator writes, can say how big it is, and removes it
at the level the player picks, without ever touching the shared layout (`~/roms`, `~/saves`,
`~/states`, `~/bios`).

Side goals: `board-caches` reads cache paths from the definitions instead of a hard-coded list (D4).

### Scope *(review)*

What it buys: disk space back on small cards, and a clean exit after a catalog switch
(RetroArch → Arqulation and DuckStation → armPSX each strand a folder). What it costs: a footprint
for each of the 18 emulators, filled from a device and kept right. A wrong entry deletes saves,
which is worse than a few hundred MB left on the card.

If disk space has not been an actual complaint, a smaller first step gets most of the value: D3
alone (retired emulators' footprints plus a Clean up row), then D1/D2 for current emulators later.

## What happens today

| Piece | What it removes | Where |
|---|---|---|
| `retroforge-emu remove <emu>` (Apps > Delete) | `~/emulators/<emu>` only, plus PortMaster's folder when it carries the `.retroforge-emu` marker | `rootfs/overlay/usr/bin/retroforge-emu:807` |
| Delete dialog | Tells the player: "Its settings, saves and states are kept." | `apps/ogui-retroforge-plugin/plugin/apps_page.gd:452` |
| `retroforge-launch --reset <emu>` (Apps > Reset settings) | Only the files the definition names: seeds, sign-in files, `system_settings`, options files, the `reset` list, the options journal, the seed-board record. Never searches. | `rootfs/overlay/usr/lib/retroforge/python/emu_reset.py:94` |
| `board-caches` (card moved to another GPU/SoC) | Emulator caches named in the script: `~/bios/arqN64/cache`, `~/bios/arqSNES/cache`, RPCS3's LLVM objects | `rootfs/overlay/usr/lib/retroforge/board-caches:147` |
| `retroforge-home.conf` (user tmpfiles, every login) | Removes nothing. It *recreates* per-emulator folders and links at each login. | `rootfs/overlay/usr/share/user-tmpfiles.d/retroforge-home.conf:87` |

### Emulators no longer in the catalog

Ten definitions have been deleted over the repo's history:

`armgba` · `clownmdemu` · `gopher64` · `melonds` · `mgba` · `quiver` · `retroarch` · `rmg` · `snes9x` · `xemu`

85b16b7d states the RetroArch case outright: homes updated from card v0.0.7–v0.0.18 keep
`~/emulators/retroarch` and `~/.config/retroarch`, and nothing is migrated. With no catalog entry,
the Apps page shows no Delete row for any of these.

## What a deleted emulator leaves behind

### By kind

| Kind | What it is | Examples |
|---|---|---|
| RetroForge's own files | Kept per emulator by the launcher and the tool | `~/.config/retroforge/emulators/<emu>.conf`, `~/.local/state/retroforge/restore/<emu>.json`, `~/.config/retroforge/seed-board/<emu>`, the emulator's entry in `~/.cache/retroforge/emu-check.json` |
| Settings | The emulator's own configuration | `~/.config/eden`, `~/.config/rpcs3`, `~/.local/share/duckstation` |
| Caches | Rebuildable; safe to drop | `~/.cache/rpcs3`, `~/.cache/dsperate`, `~/bios/arqN64/cache`, `~/bios/arqSNES/cache` |
| **Player data in private folders** | Things the player would miss, kept where the emulator allows no setting | Dolphin and Azahar save states, RPCS3 save states and firmware, hakuX's C: drive, Eden's `sdmc` |
| Links made at login | Point into the shared layout; recreated by tmpfiles every login | Cemu `keys.txt`, Eden `keys`, hakuX `Partition1`, PPSSPP `SAVEDATA` / `PPSSPP_STATE` |

Per-game RetroForge settings (`~/.config/retroforge/games/<system>/<rom>.conf`) belong to the system,
not the emulator: another emulator may run that system later. They stay.

### By emulator

"Shared layout" = what is already in `~/roms`, `~/saves/<system>`, `~/states/<system>` or `~/bios`;
a cleanup never removes it.

| Emulator | Settings | Caches | Player data in private folders | Links / folders made at login | Shared layout |
|---|---|---|---|---|---|
| ARMSX2 (ps2) | `~/.config/ARMSX2` | not known yet | — | — | `saves/ps2`, `states/ps2`, BIOS from `~/bios` |
| arqGBA (gb, gbc, gba) | `~/.config/arq_gba` | not known yet | — | — | `saves/<system>`, `states/<system>` |
| arqGEN (md, segacd) | `~/.config/arq_gen` | not known yet | — | — | `saves/<system>`, `states/<system>` |
| arqN64 (n64) | `~/.config/arq_n64` | `~/bios/arqN64/cache` (GPU) | `~/bios/arqN64/TransferPak<n>` | — | `saves/n64` (incl. `arqN64/ControllerPak`), `states/n64` |
| arqSNES (snes) | `~/.config/arq_snes` | `~/bios/arqSNES/cache` (GPU) | — | — | `saves/snes`, `states/snes` |
| Azahar (3ds) | `~/.config/azahar-emu` | not known yet | `~/.local/share/azahar-emu/states` | `saves/3ds/sdmc`, `saves/3ds/nand` | `saves/3ds` |
| Cemu (wiiu) | `~/.config/Cemu` | not known yet | — | `~/.local/share/Cemu/keys.txt` → `~/bios/keys.txt` | `saves/wiiu` (mlc) |
| chiaki-ng | `~/.config/Chiaki` | not known yet | — | — | — |
| Dolphin (gc, wii) | `~/.config/dolphin-emu` | not known yet | `~/.local/share/dolphin-emu` (save states, `GameSettings`) | — | `saves/wii` (NAND), `saves/gc` |
| DSperate (nds) | `~/.config/dsperate` (incl. `retroforge-cheevos.token`) | `~/.cache/dsperate` | — | — | `saves/nds`, `states/nds` |
| DuckStation (psx) | `~/.local/share/duckstation` | not known yet | — | — | `saves/psx`, `states/psx` |
| Eden (switch) | `~/.config/eden` | not known yet | `~/.local/share/eden` (`sdmc`, `load`, `dump`, `tas`, `screenshots`) | `~/.local/share/eden/keys` → `~/bios/switch/keys`; `~/bios/switch/{keys,nand}` | `saves/switch`, `bios/switch` |
| Flycast (dc) | `~/.config/flycast` | not known yet | `~/.local/share/flycast` (notes mention a stale copy there) | — | `saves/dc`, `states/dc` |
| hakuX (xbox) | — | caches X/Y/Z inside `hdd/` | `~/.local/share/hakux/hdd` (C: drive, caches) | `hdd/Partition1` → `~/saves/xbox` | `saves/xbox`, `states/xbox` |
| PortMaster (ports) | inside its folder | — | ports it installed, in `~/roms/ports` | — | `~/roms/ports/PortMaster` (already removed by Delete) |
| PPSSPP (psp) | `~/.config/ppsspp` (`PSP/SYSTEM`) | not known yet | — | `PSP/SAVEDATA` → `~/saves/psp`, `PSP/PPSSPP_STATE` → `~/states/psp` | `saves/psp`, `states/psp` |
| RPCS3 (ps3) | `~/.config/rpcs3` (incl. the fetched `GuiConfigs/config_database.dat`) | `~/.cache/rpcs3` (LLVM objects: CPU; log) | `~/.config/rpcs3/savestates`, `~/.config/rpcs3/dev_flash` (firmware) | `saves/ps3/dev_hdd0` | `saves/ps3/dev_hdd0`, `roms/ps3` |
| Ymir (saturn) *(review)* | `~/.local/share/StrikerX3/Ymir` (`Ymir.toml`, `state/`; the `-u` profile) | not known yet | not known yet (whatever Ymir keeps in its profile besides settings) | — | `saves/saturn` (incl. `games/` backup RAM), `states/saturn`, IPL ROMs from `~/bios` |

"Not known yet" means no definition or note names it. Most of these emulators probably write
something under `~/.cache`; a device check (below) settles it.

### The kinds nest *(review)*

The kinds are not side by side; some sit inside others:

- RPCS3: `~/.config/rpcs3` is settings, but `savestates/` and `dev_flash/` inside it are data.
- PPSSPP: `~/.config/ppsspp` is settings, but `PSP/SAVEDATA` and `PSP/PPSSPP_STATE` inside it are
  links into the shared layout.
- hakuX: `hdd/` is data, but the X/Y/Z caches inside it are cache.
- Ymir: one profile folder holds settings and anything else it keeps.

Removing a settings folder whole would remove the data in it. D1 and D2 below handle this.

### A link may be a real folder *(review)*

tmpfiles `L` never replaces what is already there. If an emulator ran before the link existed, the
path is a real folder with the player's files in it:

- PPSSPP creates `PSP/SAVEDATA` itself if it is missing: real saves under `~/.config/ppsspp`.
- Azahar keeps `~/.local/share/azahar-emu` if `~/saves/3ds/{sdmc,nand}` did not exist when it first
  started: older homes may have game saves there, not only states.

## Proposal

### D1. Each definition lists where its emulator writes

A new `emulator.json` key, grouped by kind:

```json
"footprint": {
  "settings": [".config/eden"],
  "cache":    [{"path": ".cache/eden", "board": "gpu"}],
  "data":     [".local/share/eden"],
  "links":    [{"at": ".local/share/eden/keys", "to": "bios/switch/keys"}]
}
```

- Paths are relative to `$HOME`, under the same safety rules as `reset`: normalised, no `..`, never
  an XDG root itself (`.config`, `.local/share`, `.cache`), never `roms`, `saves`, `states` or
  `bios` themselves. An emulator-named folder inside them (`bios/arqN64`) is allowed.
- `tests/test-launch.sh` checks that every `seed`, `sync`, `reset`, `system_settings`,
  `achievements`, options-file and catalog `data` path lies under a listed folder, so the list cannot
  fall behind the definition.
- *(review)* **Nesting:** a level removes its folders *minus* every path listed under a level it does
  not include. `--clean` on RPCS3 removes `.config/rpcs3` except `savestates/` and `dev_flash/`;
  `--clean` on hakuX removes the X/Y/Z caches inside `hdd/` and keeps the rest. A test builds such a
  tree and checks what survives each level.
- *(review)* **Links that are not links:** when a `links` entry's `at` is a real file or folder, it
  is skipped with a warning at every level, `--everything` included, and so is its parent folder. It
  holds what the shared layout would have held.
- *(review)* **Vendor parents:** a footprint path may sit under a vendor folder
  (`.local/share/StrikerX3/Ymir`); after a removal, parent folders left empty are removed up to (not
  including) the XDG root.
- *(review)* **No overlap:** a test checks that no footprint path of one emulator lies inside
  another's (current or retired, D3), and that none lies inside the shared layout except an
  emulator-named folder in `bios`.

### D2. `retroforge-emu remove` gets levels

| Call | Removes |
|---|---|
| `remove <emu>` | The download (today's behaviour, unchanged) |
| `remove <emu> --clean` | + RetroForge's own files, `settings`, `cache` |
| `remove <emu> --everything` | + `data` (save states, firmware, emulated drives in private folders) |
| `remove <emu> --dry-run [--clean\|--everything]` | Nothing; prints JSON `{path, kind, bytes}` for each entry |

- **Never removed, at any level:** `~/roms`, `~/saves/<system>`, `~/states/<system>`, shared `~/bios`
  files. Another emulator may run the same system, and they are the player's.
- **Links are removed, never followed** (as `emu_reset` does). This matters: PPSSPP's and hakuX's
  private folders hold links into `~/saves` and `~/states`.
- `--dry-run` lets the Apps page ask with real figures, e.g. *"Delete Dolphin and 1.2 GB of settings,
  caches and save states?"* (example figure), and show a size on the row.
- Refused while a game runs, as Reset is.
- *(review)* Takes the emulator's `lock_dir()` lock, as install and rollback do
  (`retroforge-emu:629`, `:792`); `cmd_remove` takes none today, and once it reaches into `$HOME` it
  must not run beside an update.
- *(review)* The emulator's entry in `~/.cache/retroforge/emu-check.json` is an edit of a shared file,
  not a path removal: it goes through the code that writes that file, so the two cannot race.
- *(review)* Apps page: the current `Dialog` has two buttons, so the choice is stepwise: *Delete
  Dolphin?* → *Also remove its settings and caches (120 MB)?* → only when the dry run found data,
  *Also remove its save states and firmware (340 MB)?* naming what the data is (example figures).
- Same exit codes as today; a path that cannot be removed is a warning, and the others still go
  (exit 5 then).

### D3. A list of retired emulators

`/usr/share/retroforge/emulators-retired.json` holds the footprint of each dropped emulator, rebuilt
from its old definition in git (the ten above). Then:

- `retroforge-emu list` reports leftovers, e.g. *"RetroArch: 480 MB left over"* (example figure).
- The Apps page offers a **Clean up** row for each, using the same `remove --clean / --everything`.
- Dropping an emulator in future means moving its footprint into this file, in the same commit.

*(review)* Limits and guards:

- **Retired footprints cannot be measured the usual way.** The catalog no longer installs them, so
  the device pass below does not apply; they come from the old definitions and notes, which miss
  most caches. For the ones that matter by size (RetroArch above all), the old pinned build can be
  fetched by hand and measured on a throwaway HOME; the rest stay best-effort.
- **A test keeps the file complete:** every emulator folder deleted in git history
  (`git log --diff-filter=D -- '…/emulators/*/emulator.json'`) has an entry, so the "same commit"
  rule is checked, not only agreed.
- **The overlap test of D1 covers it:** no retired path lies inside a current emulator's footprint.
  armgba/arqgba, melonds/dsperate, gopher64/rmg/arqn64 and retroarch/arq* run the same systems,
  and a retired Clean up must never reach a live emulator's files.
- **Shared-layout leftovers under a retired name** (`~/saves/n64/armN64/ControllerPak`) are reported
  in the dry run, never removed (see open questions).
- **The download folder is already removable:** `retroforge-emu remove retroarch` deletes
  `~/emulators/retroarch` today (it checks only the name's form, not the catalog). What is missing is
  the row to call it and everything outside `~/emulators`.

### D4. `board-caches` reads the definitions

Cache entries carry `"board": "gpu"` or `"board": "cpu"`. `board-caches` removes those on a GPU or
SoC change instead of naming arqN64, arqSNES and RPCS3 in the script, so a new emulator's cache is
covered by its definition alone.

### D5. Per-emulator folders and links move out of tmpfiles — *dropped (review)*

*(review)* Proposed to drop. Moving these to the launcher changes every launch path (`--gui`/Open
included) and touches layouts already checked on hardware (Azahar's silent fallback, RPCS3's "folder
must exist"), to stop a few empty folders and dangling links from coming back. Instead: leftover
detection (`list`, the dry run) ignores empty folders and links, so a cleaned emulator does not show
leftovers forever. tmpfiles stays as it is. The original proposal, kept for reference:

`retroforge-home.conf` recreates Cemu's, Eden's, hakuX's and PPSSPP's folders and links, and Azahar's
and RPCS3's folders, at every login. After a wipe they come back (empty, but present). The launcher
would make them before a launch instead, as it makes seeds, from the definition's `links` and folder
entries. The shared-layout folders (`~/bios/switch/keys` and the like) stay in tmpfiles: the player
needs them before the first launch.

## Alternative considered: one folder per emulator

The launcher would point `XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `XDG_CACHE_HOME` at
`~/emulators/<emu>/…` for each launch. A wipe is then one folder, and a new emulator is contained
without anyone listing its paths.

Costs:

- **Every path moves.** Every seed `to`, the absolute paths inside seeds (Eden's `sdmc_directory`,
  DSperate's `cache`, …), options files, `reset`, `board-caches` and the tmpfiles links.
- **Existing homes need a one-time move** for all 18 emulators, or players lose their settings.
- **Mesa's shader cache would split per emulator.** `session.conf` does not set
  `MESA_SHADER_CACHE_DIR`, so Mesa follows `XDG_CACHE_HOME`: each emulator would get its own Mesa-DB
  with its own 4 GB cap. Qt, fontconfig and similar caches would be duplicated too.
- **Anything that writes to `$HOME` directly still escapes**, so the folder still is not a guarantee.
- **Players and guides look in the usual places** (`~/.config/dolphin-emu`).

Recommendation: the per-emulator lists (D1–D5) first. Confinement could come later, one emulator at a
time, if the lists prove hard to keep right.

## How to fill each footprint

From a device, not from notes:

1. On a fresh home (or a test user), create a marker file, then launch the emulator: Open (`--gui`)
   once and one game per system it runs.
2. `find ~ -newer <marker>` lists everything it wrote; sort each path into settings, cache, data or
   link.
3. For an emulator that writes late (on exit, on first save state), repeat after a save state and an
   exit.

`strace -f -e trace=file` around a launch is the stricter version, if the `find` pass misses
something.

*(review)*

- Where: a throwaway HOME on a fresh dev card, never a release-build device.
- Baseline first: the same marker and `find` with no emulator launched (session start, OGUI, the
  plugin, WirePlumber state), subtracted from each emulator's list. Otherwise session noise ends up
  in footprints.
- The shared Mesa shader cache (`~/.cache/mesa_shader_cache_db`) is written by every emulator and
  belongs to none: never in a footprint.

## Open questions

- Does `--everything` belong on the Apps page at all, or only `--clean`, with private player data
  removed by hand? (Dolphin's save states staying in its own folder was a user decision on
  2026-10-05.)
- Should a dropped emulator's player data that sits in the *shared* layout under its own name
  (`~/saves/n64/armN64/ControllerPak`, which arqN64 does not read) count as a leftover?
- Where do the Clean up rows for retired emulators go: the Apps page, or a page of their own?

Decided by the user 2026-12-14: 1-3 as proposed below (as built). Left as they are, from the
source check of the footprints: emulators that switch to a `./user` folder in their working
directory (Dolphin, Azahar, Eden; the launcher sets none), Flycast's screenshots in $HOME (no
xdg-user-dir in the image), Cemu's example keys.txt written through its link into ~/bios,
DSperate's unpacked zips in ~/roms/nds/.dsperate (the player's to clean), the retired footprints
(from git history, not source-checked). The device pass (How to fill each footprint) goes with the
hardware test of the Delete dialog.

Proposed answers *(review)*:

1. `--everything` on the Apps page: yes, but only as the last step of the stepwise dialog (D2), after
   a dry run that names the data and its size.
2. `~/saves/n64/armN64/ControllerPak` and the like: reported as a leftover, never removed
   automatically (it is in the shared layout); the dry run names it for the player to delete by hand.
3. Retired rows: the Apps page, in a "Left over" section at the bottom. A page of its own is too much
   for something most homes see once.
4. Scope: full plan, or D3 alone first (see Scope)?
