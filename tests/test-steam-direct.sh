#!/usr/bin/env bash
# Offline test for /usr/bin/retroforge-steam-direct: Steam games started without any Steam client, from
# their launch entry (steamcli's app info), with our Proton in Steam Linux Runtime 4 arm64 for a Windows
# build or Valve's FEX tool in our x86 guest for a Linux one; and their Game settings.
#
#   tests/test-steam-direct.sh
#
# WHY THIS EXISTS. Each rule below fails as a game that does not start, starts with the wrong program,
# arguments, folder, Proton or settings, or loses its saves:
#   the game's choices: every Game settings row and what it may be set to; an x86 game's graphics driver
#     and FEX TSO in its FEX folder; a Windows game's graphics API, also in its protonfixes local fix;
#   check and run: the launch entry Steam's dialog would pick, the runtime and a Proton with
#     umu-protonfixes, Steam's prefix and compat variables, the variables a game needs (the player's own
#     win), the size chosen in Game settings, fast cores;
#     Steam's API through steamcli; the game's install scripts through Valve's evaluator, once per prefix
#     and again on a change, never stopping the game; a Linux build under FEX; branches; an update holding
#     the game; Steam Cloud before and after, a conflict asked about; a game with an anti-cheat asked
#     about before its first start; and every refusal saying why.
# The runtime, Proton, Valve's evaluator, FEX and steamcli are stubs that record how they were called;
# Steam's store is a folder ($T/store/<appid>);
# Steam's app cache is written by tests/lib-steam-appinfo.py.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIRECT="$ROOT/rootfs/overlay/usr/bin/retroforge-steam-direct"
LIBRARY="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-library"
for f in "$DIRECT" "$LIBRARY"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

H="$T/home"; S="$H/.local/share/Steam"
CONF="$H/.config/retroforge/steam.conf"; CACHE="$H/.cache/retroforge/steam-direct"
SLR="$S/steamapps/common/SteamLinuxRuntime_4-arm64"; PROTON="$S/steamapps/common/Proton 11.0 (ARM64)"
GAME="$S/steamapps/common/Hades"
mkdir -p "$SLR" "$PROTON" "$GAME/x64Vk" "$GAME/x64" "$T/proc"

for f in "$SLR/_v2-entry-point" "$PROTON/proton" "$GAME/x64Vk/Hades.exe" "$GAME/x64/Hades.exe"; do
  printf '#!/bin/sh\nexit 0\n' >"$f"
done
chmod +x "$SLR/_v2-entry-point" "$PROTON/proton"
printf '"manifest"\n{\n  "commandline" "/_v2-entry-point --verb=%%verb%% --"\n}\n' >"$SLR/toolmanifest.vdf"
printf '"manifest"\n{\n  "commandline" "/proton %%verb%%"\n  "require_tool_appid" "4185400"\n}\n' >"$PROTON/toolmanifest.vdf"

acf() {  # acf <library> <appid> <installdir> <StateFlags>
  mkdir -p "$1/steamapps"
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"%s"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"%s"\n\t"UserConfig"\n\t{\n\t\t"installdir"\t\t"not this"\n\t}\n}\n' \
    "$2" "$3" "$4" "$3" >"$1/steamapps/appmanifest_$2.acf"
}
acf "$S" 1145360 Hades 4
acf "$S" 4185400 SteamLinuxRuntime_4-arm64 4
acf "$S" 4628740 "Proton 11.0 (ARM64)" 4

# The app cache (mkappinfo [format]: the current client's shards, or 29 for an older client's
# appinfo.vdf; tests/lib-steam-appinfo.py): Hades's launch entries (the Vulkan one runs from x64Vk; one
# entry names a working folder that is not its executable's), Valve's per-game Proton settings (app
# 891390), and Steam's own compatibility tools (that app's list and the arm64 one, app 3043620).
mkappinfo() {
  python3 - "$T/apps.json" <<'PY' && python3 "$ROOT/tests/lib-steam-appinfo.py" "${1:-shards}" "$S" "$T/apps.json"
import json, sys
apps = {
    1145360: {"appinfo": {"appid": 1145360, "common": {"name": "Hades", "type": "Game", "oslist": "windows",
                                                       "steam_frame_compatibility": {"configuration": {"tso_enable": 0}}}, "config": {
        "installdir": "Hades", "launch": {
            "0": {"executable": "x64\\Hades.exe", "workingdir": "x64\\", "arguments": "/c=..\\ /steampowered"},
            "1": {"executable": "x64Vk\\Hades.exe", "workingdir": "x64Vk\\", "arguments": "/c=..\\ /steampowered"},
            "2": {"executable": "Odd\\x64Vk\\Hades.exe", "workingdir": "x64\\"},
            "3": {"executable": "./NoDir/Game.exe"},
            "4": {"executable": "x64\\Hades.exe", "workingdir": "Odd\\", "arguments": "/c=..\\ -dx11 \"/name=two words\""},
            "9": {"executable": "Game.app", "config": {"oslist": "macos"}},
            "10": {"executable": "Beta\\Hades.exe", "config": {"BetaKey": "nightly-qa"}},
            "11": {"executable": "None\\Hades.exe", "type": "none"},
            "12": {"executable": "x86\\Hades.exe", "config": {"oslist": "windows", "osarch": "32"}},
            "13": {"executable": "Desk\\Hades.exe", "config": {"steamdeck": "0"}},
            "15": {"executable": "Deck\\Hades.exe", "description": "Deck", "description_loc": {"english": "Hades (Steam Deck)"},
                   "config": {"oslist": "windows", "osarch": "64", "steamdeck": "1"}}}}}},
    495050: {"appinfo": {"appid": 495050, "common": {"name": "Mega Man Legacy Collection 2", "type": "Game", "oslist": "windows"},
                         "config": {"installdir": "MegaMan2", "launch": {
                             "0": {"executable": "MMLC2.exe", "type": "none", "description": "Release",
                                   "config": {"oslist": "windows", "osarch": "64"}}}}}},
    3405340: {"appinfo": {"appid": 3405340, "common": {"name": "Megabonk", "type": "Game",
                                                       "steam_frame_compatibility": {"configuration": {"tso_enable": 1}}}}},
    891390: {"appinfo": {"appid": 891390, "common": {"name": "SteamPlay 2.0 Manifests", "type": "Config"}, "extended": {
        "compat_tools": {"steamlinuxruntime": {"aliases": "native,scout", "appid": 1070560, "display_name": "Steam Linux Runtime 1.0",
                                               "from_oslist": "linux", "to_oslist": "linux", "unlisted": 0}},
        "app_compat_configs": {"2310": {"appid": 2310, "config": "oldglstr", "comment": "QUAKE"},
                               "1145360": {"appid": 1145360, "config": "gamedrive,heapdelayfree", "comment": "test"}}}}},
    3043620: {"appinfo": {"appid": 3043620, "common": {"name": "Steam Frame ARM64 Compat List", "type": "Config"}, "extended": {"compat_tools": {
        "proton-experimental-arm64": {"aliases": "proton-experimental", "appid": 4427310, "display_name": "Proton Experimental (ARM64)",
                                      "from_oslist": "windows", "to_oslist": "linux"},
        "proton_11-arm64": {"aliases": "proton-stable-arm64,proton-stable", "appid": 4628740, "display_name": "Proton 11.0-3 (ARM64)",
                            "from_oslist": "windows", "require_tool_appid": 4185400, "to_oslist": "linux"}}}}},
}
json.dump(apps, open(sys.argv[1], "w"))
PY
}
mkappinfo

printf '{"ICD": {"api_version": "1.4.363", "library_arch": "64", "library_path": "/usr/lib/libvulkan_freedreno.so"}, "file_format_version": "1.0.1"}\n' >"$T/turnip_icd.json"
DENV=(env -u RETROFORGE_STEAM_ROOT -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u RETROFORGE_STEAM_DIRECT
      -u SteamAppId -u STEAM_COMPAT_CONFIG -u STEAM_COMPAT_DATA_PATH -u DISPLAY -u RETROFORGE_GAMESCOPE_NESTED_W
      -u RETROFORGE_GAMESCOPE_NESTED_H HOME="$H" RETROFORGE_PROC="$T/proc"
      RETROFORGE_STEAM_LIBRARY="$LIBRARY" RETROFORGE_VULKAN_ICD="$T/turnip_icd.json"
      RETROFORGE_STEAM_STORE_API="file://$T/store/")
store_says() {  # store_says <appid> [category id...]: the game's page on Steam's store
  local ids=""; local app="$1"; shift
  for id in "$@"; do ids="$ids${ids:+,}{\"id\":$id,\"description\":\"x\"}"; done
  mkdir -p "$T/store"; printf '{"%s":{"success":true,"data":{"categories":[%s]}}}' "$app" "$ids" >"$T/store/$app"
}
store_says 5550 2 22
direct() {  # direct [VAR=value...] -- args...
  local -a vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  OUT="$("${DENV[@]}" "${vars[@]}" python3 "$DIRECT" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
fexdrv() {  # fexdrv [VAR=value...] APPID: fex_driver, which a Linux build's launch runs first
  local -a vars=()
  while [ $# -gt 1 ]; do vars+=("$1"); shift; done
  OUT="$("${DENV[@]}" "${vars[@]}" python3 -c 'import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("steam_direct", sys.argv[1])
module = importlib.util.module_from_spec(importlib.util.spec_from_loader("steam_direct", loader))
loader.exec_module(module)
module.fex_driver(int(sys.argv[2]))' "$DIRECT" "$1" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
GENV=(env -u FEX_X87REDUCEDPRECISION -u FEX_JITFEATURES -u FEX_MONOHACKS -u VKD3D_SHADER_MODEL -u VKD3D_FEATURE_LEVEL
      -u DOTNET_EnableWriteXorExecute -u RETROFORGE_DEVICE_ENV)
genv() {  # genv [VAR=value...] APPID FOLDER: game_env, what a Windows game's launch gets for it (JSON)
  local -a vars=()
  while [ $# -gt 2 ]; do vars+=("$1"); shift; done
  OUT="$("${GENV[@]}" "${DENV[@]}" "${vars[@]}" python3 -c 'import importlib.machinery, importlib.util, json, sys
loader = importlib.machinery.SourceFileLoader("steam_direct", sys.argv[1])
module = importlib.util.module_from_spec(importlib.util.spec_from_loader("steam_direct", loader))
loader.exec_module(module)
print(json.dumps(module.game_env(int(sys.argv[2]), sys.argv[3]), sort_keys=True))' "$DIRECT" "$1" "$2" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}

# ================================================================================================
CASE="usage"
direct -- sideways; [ "$RC" = 2 ] && ok "a bad invocation is exit 2" || bad "rc=$RC"
direct -- status; [ "$RC" = 2 ] && ok "no setting any more: status is a bad invocation too" || bad "rc=$RC"
direct -- check Hades; [ "$RC" = 2 ] && grep -q "not an app id" <<<"$ERR" && ok "an app id that is not a number is exit 2" || bad "rc=$RC err=$ERR"

CASE="game: per-game choices"
GAMES="$H/.config/retroforge/steam-games.json"
direct -- game 1145360
[ "$RC" = 0 ] && python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert d["settings"] == {"tso": "default", "launch": "default", "resolution": "default", "driver": "default", "api": "default", "cpus": "default", "dxvk": "default", "build": "default", "branch": "default", "fex": "default", "physx": "default", "upscaler": "default"}, d; assert d["physx"] == "off", d; assert d["upscaler"] == [], d; assert d["apis"] == [], d; assert d["x86"] is False, d; assert d["tso_hint"] == "0", d; assert [e["key"] for e in d["launch"]] == ["0", "1", "2", "3", "4", "15"], d; assert d["launch"][-1]["description"] == "Hades (Steam Deck)", d; assert d["steam_resolution"] == "", d; assert "direct" not in d, d' "$OUT" \
  && ok "game: every choice at its default, and the launch entries Steam's dialog offers here, in its order" || bad "rc=$RC out=$OUT err=$ERR"
[ -z "$ERR" ] && ok "game: Steam's app cache shards read without a word" || bad "err=$ERR"
mkappinfo 29; ENTRIES="$OUT"
direct -- game 1145360
[ "$RC" = 0 ] && [ "$OUT" = "$ENTRIES" ] && [ -z "$ERR" ] && ok "game: an older appinfo.vdf, the same" || bad "rc=$RC out=$OUT err=$ERR"
rm -f "$S/appcache/appinfo.vdf"
direct -- game 1145360
[ "$RC" = 0 ] && grep -q "Steam's app cache: .*appinfo.vdf" <<<"$ERR" && python3 -c 'import json, sys; assert json.loads(sys.argv[1])["launch"] == []' "$OUT" \
  && ok "game: no app info at all: no launch entries, and says so" || bad "rc=$RC out=$OUT err=$ERR"
mkappinfo
direct -- game 495050
[ "$RC" = 0 ] && python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert [(e["key"], e["description"]) for e in d["launch"]] == [("0", "Release")], d' "$OUT" \
  && ok "game: a game whose only launch entry is type none starts with it, as with Steam (Mega Man Legacy Collection 2)" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set launch 0
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.load(open(sys.argv[1])) == {"1145360": {"launch": "0"}}' "$GAMES" \
  && ok "set: saved in steam-games.json" || bad "rc=$RC $(cat "$GAMES" 2>&1)"
direct -- game 1145360 set launch 99
[ "$RC" = 2 ] && ok "set: a launch option the game does not have is refused" || bad "rc=$RC"
direct -- game 1145360 set proton experimental
[ "$RC" = 2 ] && ok "set: proton is no choice (Steam's compatibility tool row is)" || bad "rc=$RC"
direct -- game 1145360 set tso maybe
[ "$RC" = 2 ] && ok "set: a value that is not a choice is refused" || bad "rc=$RC"
direct -- game 1145360 set sarek on
[ "$RC" = 2 ] && ok "set: sarek is no choice (the DXVK row is)" || bad "rc=$RC"
direct -- game 1145360 set tso on
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.loads(sys.argv[1])["settings"]["tso"] == "on"' "$OUT" && ok "set tso on: saved" || bad "rc=$RC out=$OUT"
direct -- game 1145360 set cpus on
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.loads(sys.argv[1])["settings"]["cpus"] == "on"' "$OUT" \
  && ok "set cpus on: saved" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set cpus off
[ "$RC" = 2 ] && ok "cpus is on or default, nothing else" || bad "rc=$RC err=$ERR"
direct -- game 1145360 set physx on
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.loads(sys.argv[1])["settings"]["physx"] == "on"' "$OUT" \
  && ok "set physx on: saved" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set physx 8
[ "$RC" = 2 ] && ok "physx is on, off or default, nothing else" || bad "rc=$RC err=$ERR"
direct -- game 1145360 set physx default
direct -- game 1145360 set upscaler sgsr2
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.loads(sys.argv[1])["settings"]["upscaler"] == "sgsr2"' "$OUT" \
  && ok "set upscaler sgsr2: saved" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set upscaler fsr
[ "$RC" = 2 ] && ok "upscaler is sgsr2 or default, nothing else" || bad "rc=$RC err=$ERR"
direct -- game 1145360 set upscaler default
direct -- game 1145360 set resolution 1000x1
[ "$RC" = 2 ] && ok "set: a size that is not one is refused" || bad "rc=$RC"
direct -- game 1145360 set tool proton_11-arm64
[ "$RC" = 0 ] && grep -q "its compatibility tool is now proton_11-arm64" <<<"$ERR" && grep -q '"1145360"' "$S/config/config.vdf" \
  && ok "set tool: written to config.vdf (test-steam-tool.sh has the rest)" || bad "rc=$RC err=$ERR"
direct -- game 1145360 set tool default
for k in launch tso cpus; do direct -- game 1145360 set $k default; done
python3 -c 'import json, sys; assert json.load(open(sys.argv[1])) == {}' "$GAMES" && ok "all back to default: nothing kept" || bad "$(cat "$GAMES")"
rm -rf "$S/config" "$GAMES"

CASE="an x86 game's graphics driver"
# Megabonk's folder: two x86 programs (64- and 32-bit, an interpreter each), an x86 library and an
# arm64 program (no), a file that is not executable (no).
MB="$S/steamapps/common/Megabonk"; FX="$S/steamapps/compatdata/3405340/fex-emu"
acf "$S" 3405340 Megabonk 4
elf() {  # elf <file> <bits> <machine> <interp 0|1>: a minimal ELF header and one program header
  mkdir -p "$(dirname "$1")"
  python3 - "$@" <<'PY'
import struct, sys
path, bits, machine, interp = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4] == "1"
ident = b"\x7fELF" + bytes([2 if bits == 64 else 1, 1, 1]) + bytes(9)
if bits == 64:
    head = ident + struct.pack("<HHIQQQIHHHHHH", 2, machine, 1, 0, 64, 0, 0, 64, 56, 1, 0, 0, 0)
    ph = struct.pack("<IIQQQQQQ", 3 if interp else 1, 4, 0, 0, 0, 0, 0, 1)
else:
    head = ident + struct.pack("<HHIIIIIHHHHHH", 2, machine, 1, 0, 52, 0, 0, 52, 32, 1, 0, 0, 0)
    ph = struct.pack("<IIIIIIII", 3 if interp else 1, 0, 0, 0, 0, 0, 4, 1)
open(path, "wb").write(head + ph)
PY
  chmod +x "$1"
}
elf "$MB/Megabonk.x86_64" 64 62 1; elf "$MB/bin/tool32" 32 3 1; elf "$MB/UnityPlayer.so" 64 62 0
elf "$MB/arm/native" 64 183 1; elf "$MB/data/plain" 64 62 1; chmod -x "$MB/data/plain"
mkdir -p "$FX/AppConfig"; echo '{"ThunksDB": {"GL": 0}}' >"$FX/AppConfig/Steam_3405340_tool32.json"
direct -- built 3405340 linux  # its Linux build installed (the store's `steam install` records it)
fexdrv 3405340
cfg() { python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print(json.dumps(d.get("ThunksDB")), "ours" if d.get("RetroForge") else "theirs")' "$FX/AppConfig/Steam_3405340_$1.json" 2>&1; }
jget() { python3 -c 'import json, sys; d = json.load(open(sys.argv[1]))
for k in sys.argv[2:]: d = d.get(k, {}) if isinstance(d, dict) else {}
print(d if d != {} else "")' "$@" 2>&1; }
M="$FX/AppConfig/Steam_3405340_Megabonk.x86_64.json"
# x86 Mesa by default: FEX's thunks hand some games' callbacks to the host's driver as x86 code (Parking
# Garage Rally Circuit, verbose Godot: SIGILL on both thunks)
[ "$RC" = 0 ] && [ ! -e "$FX/ThunksDB.json" ] && [ ! -e "$FX/retroforge-vulkan-icd.json" ] && [ "$(cfg Megabonk.x86_64)" = 'null ours' ] \
  && [ "$(jget "$M" Config TSOEnabled)" = 1 ] && grep -q "through the x86 driver in FEX's guest, FEX TSO on" <<<"$ERR" \
  && ok "x86 Mesa by default: no thunks, only the game's FEX TSO (Valve's hint) in its file" || bad "rc=$RC $(ls "$FX" "$FX/AppConfig") $(cat "$M" 2>&1) err=$ERR"
[ -z "$(jget "$M" Config DiskCache)" ] && ok "no FEX fix for a game that needs none (West of Loathing's is below)" || bad "$(cat "$M")"
direct -- game 3405340
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert d["x86"] is True and d["settings"]["driver"] == "default" and d["tso_hint"] == "1", d' "$OUT" \
  && ok "game: an x86 game, its driver at its default, Valve's TSO shown" || bad "out=$OUT"
direct -- game 3405340 set driver native; fexdrv 3405340
[ "$RC" = 0 ] && [ "$(cfg Megabonk.x86_64)" = '{"GL": 1, "Vulkan": 1} ours' ] && [ "$(ls "$FX/AppConfig")" = "$(printf 'Steam_3405340_Megabonk.x86_64.json\nSteam_3405340_tool32.json')" ] \
  && ok "native when chosen: FEX's GL and Vulkan thunks on for each x86 program, by app id and program (not its library, not arm64)" || bad "rc=$RC $(ls "$FX/AppConfig") $(cfg Megabonk.x86_64) err=$ERR"
[ "$(cfg tool32)" = '{"GL": 0} theirs' ] && ok "a file of the player's own is left as it is" || bad "$(cfg tool32)"
[ "$(jget "$M" Config HostEnv)" = "VK_DRIVER_FILES=$FX/retroforge-vulkan-icd.json" ] && [ "$(jget "$M" AppOverrides '*' HostEnv)" = "VK_INSTANCE_LAYERS=" ] \
  && [ "$(jget "$FX/retroforge-vulkan-icd.json" ICD library_path)" = /usr/lib/libvulkan_freedreno.so ] \
  && ok "the host side gets the device's Turnip (its own path: a Linux build starts without Valve's container) and none of Steam's x86 layers" || bad "$(cat "$M") $(cat "$FX/retroforge-vulkan-icd.json" 2>&1)"
[ "$(jget "$M" Config TSOEnabled)" = 1 ] && ok "FEX TSO as Valve runs the game on the Steam Frame (its hint: on)" || bad "$(cat "$M")"
python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); o = d["DB"]["GL"]["Overlay"]; assert d["DB"]["GL"]["Library"] == "libGL-guest.so"; assert "/run/gfx/main/usr/lib/libGL.so.1" in o and "/usr/lib/pressure-vessel/overrides/lib/x86_64-linux-gnu/libGL.so.1" in o and "/run/gfx/main/usr/lib32/libGL.so.1" in o; assert not any("@PREFIX_LIB@" in p for p in o)
v = d["DB"]["Vulkan"]; assert v["Library"] == "libvulkan-guest.so"; assert "/usr/lib/x86_64-linux-gnu/libvulkan.so.1" in v["Overlay"]; assert not any("i386" in p or "lib32" in p for p in v["Overlay"]), v' "$FX/ThunksDB.json" \
  && ok "and a thunk database naming the container's own library paths (not @PREFIX_LIB@), Vulkan 64-bit only" || bad "$(head -c 400 "$FX/ThunksDB.json")"
grep -q "app 3405340: GL and Vulkan through the device's own driver" <<<"$ERR" && grep -q "FEX TSO on" <<<"$ERR" && ok "it says so" || bad "err=$ERR"
fexdrv 3405340
[ "$RC" = 0 ] && [ -z "$ERR" ] && ok "again: nothing to change, nothing said" || bad "rc=$RC err=$ERR"
direct -- game 3405340 set tso off; fexdrv 3405340
[ "$(jget "$M" Config TSOEnabled)" = 0 ] && ok "the player's TSO choice over Valve's" || bad "$(cat "$M")"
direct -- game 3405340 set tso default
direct -- game 3405340 set driver x86
fexdrv 3405340
[ "$(ls "$FX/AppConfig")" = "$(printf 'Steam_3405340_Megabonk.x86_64.json\nSteam_3405340_tool32.json')" ] && [ ! -e "$FX/ThunksDB.json" ] \
  && [ ! -e "$FX/retroforge-vulkan-icd.json" ] && [ "$(cfg Megabonk.x86_64)" = 'null ours' ] && [ "$(jget "$M" Config TSOEnabled)" = 1 ] \
  && grep -q "through the x86 driver in FEX's guest, FEX TSO on" <<<"$ERR" \
  && ok "x86 again: our thunk files go, the TSO setting stays (an x86 game has no other way to get it), the player's file kept" || bad "$(ls "$FX" "$FX/AppConfig") $(cat "$M" 2>&1) err=$ERR"
direct -- game 3405340 set driver vulkan
[ "$RC" = 2 ] && ok "set: a driver that is not a choice is refused" || bad "rc=$RC"
rm "$FX/AppConfig/Steam_3405340_tool32.json"; direct -- game 3405340 set driver native; fexdrv 3405340
[ "$(cfg tool32)" = '{"GL": 1, "Vulkan": 1} ours' ] || bad "tool32: $(cfg tool32)"
fexdrv RETROFORGE_VULKAN_ICD="$T/none.json" 3405340
[ "$(cfg Megabonk.x86_64)" = '{"GL": 1} ours' ] && [ -z "$(jget "$M" Config HostEnv)" ] && [ ! -e "$FX/retroforge-vulkan-icd.json" ] \
  && python3 -c 'import json, sys; assert "Vulkan" not in json.load(open(sys.argv[1]))["DB"]' "$FX/ThunksDB.json" \
  && ok "no Turnip manifest on the device: GL only, the Vulkan files gone" || bad "$(cat "$M") $(ls "$FX")"
fexdrv 3405340
rm "$MB/bin/tool32"; fexdrv 3405340
[ ! -e "$FX/AppConfig/Steam_3405340_tool32.json" ] && [ -e "$FX/AppConfig/Steam_3405340_Megabonk.x86_64.json" ] \
  && ok "a program gone from the game: our file for it goes" || bad "$(ls "$FX/AppConfig")"
rm -rf "$FX"; mkdir -p "$S/steamapps/compatdata/3405340/pfx"
fexdrv 3405340
[ -e "$FX" ] && ok "a Windows build's prefix left from before a Build change does not hide the Linux build" || bad "no $FX"
rm -rf "$FX"; direct -- built 3405340 windows; fexdrv 3405340
[ ! -e "$FX" ] && ok "a game whose Windows build is installed: left alone" || bad "$(ls -R "$FX")"
rm -rf "$S/steamapps/compatdata/3405340"
fexdrv 1145360
[ "$RC" = 0 ] && [ ! -e "$S/steamapps/compatdata/1145360" ] && ok "a game with no x86 program: nothing" || bad "rc=$RC $(ls "$S/steamapps/compatdata" 2>&1)"
fexdrv 999
[ "$RC" = 0 ] && ok "a game that is not installed: nothing, exit 0" || bad "rc=$RC err=$ERR"
rm -rf "$MB" "$S/steamapps/appmanifest_3405340.acf" "$GAMES"

CASE="an x86 game FEX needs a setting for"
# West of Loathing: FEX's disk cache off for its program (FEX #6141), whatever the driver and TSO; its
# other x86 programs, and other games, get nothing for it. Not in the app cache: no TSO hint.
WL="$S/steamapps/common/West of Loathing"; WX="$S/steamapps/compatdata/597220/fex-emu"
W="$WX/AppConfig/Steam_597220_West of Loathing.x86_64.json"; WH="$WX/AppConfig/Steam_597220_helper.json"
acf "$S" 597220 "West of Loathing" 4
elf "$WL/West of Loathing.x86_64" 64 62 1; elf "$WL/helper" 64 62 1
direct -- built 597220 linux
fexdrv 597220
[ "$RC" = 0 ] && python3 -c 'import json, sys; assert json.load(open(sys.argv[1])) == {"RetroForge": sys.argv[2], "Config": {"DiskCache": "0"}}' "$W" \
  "written by retroforge-steam-direct for the game's graphics driver (Game settings)" && [ ! -e "$WH" ] && [ ! -e "$WX/ThunksDB.json" ] \
  && grep -q "app 597220: .*, FEX DiskCache=0 for West of Loathing.x86_64" <<<"$ERR" \
  && ok "its program gets FEX's disk cache off (ours), by app id and program; its other program nothing" || bad "rc=$RC $(ls "$WX/AppConfig" 2>&1) $(cat "$W" 2>&1) err=$ERR"
fexdrv 597220
[ "$RC" = 0 ] && [ -z "$ERR" ] && ok "again: nothing to change, nothing said" || bad "rc=$RC err=$ERR"
direct -- game 597220 set tso on; fexdrv 597220
[ "$(jget "$W" Config DiskCache)" = 0 ] && [ "$(jget "$W" Config TSOEnabled)" = 1 ] && [ "$(jget "$WH" Config TSOEnabled)" = 1 ] \
  && [ -z "$(jget "$WH" Config DiskCache)" ] && ok "with the player's TSO: both in its program's file, only TSO in the other's" || bad "$(cat "$W" "$WH" 2>&1)"
direct -- game 597220 set driver native; fexdrv 597220
[ "$(jget "$W" Config DiskCache)" = 0 ] && [ "$(jget "$W" ThunksDB Vulkan)" = 1 ] && [ "$(jget "$W" Config TSOEnabled)" = 1 ] \
  && [ "$(jget "$W" Config HostEnv)" = "VK_DRIVER_FILES=$WX/retroforge-vulkan-icd.json" ] && [ -z "$(jget "$WH" Config DiskCache)" ] \
  && ok "with the native driver: thunks, TSO and the disk cache setting together" || bad "$(cat "$W" "$WH" 2>&1)"
direct -- game 597220 set driver default; direct -- game 597220 set tso default; fexdrv 597220
python3 -c 'import json, sys; assert json.load(open(sys.argv[1]))["Config"] == {"DiskCache": "0"}' "$W" && [ ! -e "$WH" ] && [ ! -e "$WX/ThunksDB.json" ] \
  && ok "back to the defaults: the disk cache setting stays, the rest of ours goes" || bad "$(ls "$WX" "$WX/AppConfig") $(cat "$W" 2>&1)"
echo '{"Config": {"DiskCache": "1"}}' >"$W"; fexdrv 597220
[ "$(jget "$W" Config DiskCache)" = 1 ] && [ -z "$(jget "$W" RetroForge)" ] && ok "a file of the player's own for it is left as it is" || bad "$(cat "$W")"
rm "$W"; fexdrv 597220; mv "$WL/West of Loathing.x86_64" "$WL/Renamed.x86_64"; fexdrv 597220
[ ! -e "$W" ] && [ ! -e "$WX/AppConfig/Steam_597220_Renamed.x86_64.json" ] && ok "its program gone: our file goes, and another name gets nothing" || bad "$(ls "$WX/AppConfig" 2>&1)"
rm -rf "$WL" "$S/steamapps/compatdata/597220" "$S/steamapps/appmanifest_597220.acf" "$GAMES"

CASE="graphics API"
LF="$H/.config/protonfixes/localfixes/1145360.py"
apis() { python3 -c 'import json, sys; print(" ".join(json.loads(sys.argv[1])["apis"]))' "$OUT"; }
# A Unity player, its build's API list in Hades_Data (tests/lib-unity-data.py; 2 Direct3D 11, 21 Vulkan).
touch "$GAME/x64Vk/UnityPlayer.dll"; mkdir -p "$GAME/x64Vk/Hades_Data"
python3 "$ROOT/tests/lib-unity-data.py" "$GAME/x64Vk/Hades_Data/globalgamemanagers" 2023 2
direct -- game 1145360
[ "$RC" = 0 ] && [ -z "$(apis)" ] && ok "game: a Unity game built for Direct3D 11 alone offers none (Megabonk)" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set api vulkan
[ "$RC" = 2 ] && [ ! -e "$LF" ] && ok "set: Vulkan refused when the build has none" || bad "rc=$RC"
python3 "$ROOT/tests/lib-unity-data.py" "$GAME/x64Vk/Hades_Data/globalgamemanagers" 2019 2 21
direct -- game 1145360
[ "$RC" = 0 ] && [ "$(apis)" = "d3d11 vulkan" ] && ok "game: one that lists Vulkan offers DirectX 11 and Vulkan" || bad "rc=$RC out=$OUT err=$ERR"
direct -- game 1145360 set api d3d12
[ "$RC" = 2 ] && [ ! -e "$LF" ] && ok "set: DirectX 12 refused without the game's D3D12 folder" || bad "rc=$RC"
direct -- game 1145360 set api vulkan
[ "$RC" = 0 ] && head -n1 "$LF" | grep -q "^# Written by retroforge-steam-direct: this game's graphics API" && grep -qF "ARGS = ['-force-vulkan']" "$LF" \
  && ok "set: saved, and the game's protonfixes local fix carries the flag" || bad "rc=$RC $(cat "$LF" 2>&1)"
PF="$T/pf/protonfixes"; mkdir -p "$PF/gamefixes-steam"; : >"$PF/__init__.py"; : >"$PF/gamefixes-steam/__init__.py"
printf 'import sys\ndef main():\n    sys.argv.append("-own")\n' >"$PF/gamefixes-steam/1145360.py"
fixed="$(python3 -c 'import runpy, sys; lf, pf = sys.argv[1], sys.argv[2]; sys.path.insert(0, pf); sys.argv = ["proton", "waitforexitandrun", "Hades.exe"]; g = runpy.run_path(lf); g["main_with_id"]("1145360"); g["main_with_id"]("1145360"); print(" ".join(sys.argv[2:]))' "$LF" "$T/pf" 2>&1)"
[ "$fixed" = "Hades.exe -own -force-vulkan -own" ] && ok "the local fix runs umu-protonfixes' own fix for the game first, and adds the flag once" || bad "argv: $fixed"
rm -f "$LF"; printf '# mine\n' >"$LF"
direct -- game 1145360 set api default
[ "$(cat "$LF")" = "# mine" ] && ok "a local fix of the player's own is left as it is" || bad "$(cat "$LF")"
rm -f "$LF"; direct -- game 1145360 set api vulkan; direct -- game 1145360 set api default
[ ! -e "$LF" ] && python3 -c 'import json, sys; assert json.load(open(sys.argv[1])) == {}' "$GAMES" \
  && ok "back to default: our local fix goes, nothing kept" || bad "$(ls "$(dirname "$LF")") $(cat "$GAMES")"
rm -f "$GAME/x64Vk/UnityPlayer.dll"; rm -rf "$GAME/x64Vk/Hades_Data" "$T/pf" "$H/.config/protonfixes" "$GAMES"

# ================================================================================================
# The launch: a game steamcli installed is started from its launch entry (steamcli's app info) with a
# Proton that has umu-protonfixes, in Steam's prefix folder, with Steam Cloud through steamcli before and
# after.
B="$S/steamapps/common/Built"; UP="$T/umuproton"; SC="$T/steamcli"
mkdir -p "$B/bin" "$UP/protonfixes" "$UP/files/lib/wine/aarch64-unix" "$H/.config/steamcli"
printf '#!/bin/sh\nexit 0\n' >"$B/bin/Game.exe"; printf '#!/bin/sh\nexit 0\n' >"$UP/proton"; chmod +x "$UP/proton"
acf "$S" 5550 Built 4
: >"$H/.config/steamcli/credentials.json"
cat >"$T/info.json" <<'JSON'
{"type":"result","command":"apps info","data":{"app_id":5550,"kind":"game","os_list":["windows","linux"],"frame_tso":"0","branches":[{"name":"public","description":"","build_id":5,"updated":9,"password_required":false},{"name":"beta","description":"Next update","build_id":6,"updated":10,"password_required":false},{"name":"qa","description":"","build_id":7,"updated":11,"password_required":true}],"launch":[{"id":"0","executable":"bin\\Game.exe","arguments":"-windowed \"-name=two words\"","working_dir":"bin","description":"Play","kind":"default","os_list":["windows"],"arch":"","beta_key":"","owns_dlc":[]},{"id":"1","executable":"bin\\Game.sh","arguments":"","working_dir":"","description":"Linux","kind":"","os_list":["linux"],"arch":"","beta_key":"","owns_dlc":[]}]}}
JSON
cat >"$SC" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$T/steamcli.calls"
case "\$*" in
  *"game run"*)  # what ~/.steam holds while the game runs, then the game
    { find "$H/.steam" -mindepth 1 | sort; cat "$H/.steam/steam.pid"; cat "$H/.steam/sdk32/steamclient.so"; echo "store=\$STEAMCLI_TOKEN_STORE"; echo "keyboard=\$STEAMCLI_TEXT_INPUT"; } >"$T/game-run.steam" 2>&1
    while [ "\$1" != -- ]; do shift; done; shift; exec "\$@" ;;
  *"apps info 5550"*)
    if [ -e "$T/sc.nolaunch" ]; then echo '{"type":"result","command":"apps info","data":{"app_id":5550,"launch":[]}}'
    else cat "$T/info.json"; fi ;;
  *"cloud sync"*)
    if [ -e "$T/sc.conflict" ]; then
      case "\$*" in
        *--dry-run*) echo '{"type":"result","command":"cloud sync","data":{"name":"Test Game","dry_run":true,"files":[{"name":"saves/slot1","action":"conflict","path":"$T/save/slot1","local":{"size":4,"time":1000},"remote":{"size":6,"time":2000}}]}}'; exit 0 ;;
        *"--prefer remote"*) printf theirs >"$T/save/slot1"; rm -f "$T/sc.conflict" ;;
        *"--prefer local"*) rm -f "$T/sc.conflict" ;;
        *) echo '{"type":"error","code":"cloud_conflict","message":"conflict","exit":1}'; exit 1 ;;
      esac
    fi
    # The real one takes the game's lock for a sync too (install/layout.rs): busy while anyone holds it
    # (Retroid Pocket Duo, 2026-12-08: the launch held it, and Megabonk's saves never came down).
    lib=\$(sed -n 's/.*--library \([^ ]*\) .*/\1/p' <<<"\$*"); app=\$(sed -n 's/.*cloud sync \([0-9]*\).*/\1/p' <<<"\$*")
    exec 9>"\$lib/steamapps/.steamcli-\$app.lock"
    if ! flock -n 9; then echo "{\"type\":\"error\",\"code\":\"busy\",\"message\":\"another steamcli is already working on app \$app\",\"exit\":1}"; exit 1; fi
    echo '{"type":"result","command":"cloud sync","data":{"files":[{"name":"a","action":"download"}]}}' ;;
esac
EOF
cat >"$T/compat-tools" <<EOF
#!/usr/bin/env bash
[ "\$1" = status ] && echo '{"path": "$UP", "run": "$UP"}'
EOF
chmod +x "$SC" "$T/compat-tools"
# Steam's runtime records each call (one line each, then the game's arguments, working folder and
# environment); a wineboot makes the prefix, as Proton does.
cp "$SLR/_v2-entry-point" "$T/entry.orig"
cat >"$SLR/_v2-entry-point" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$T/entry.calls"
case "\$*" in *wineboot*) mkdir -p "\$STEAM_COMPAT_DATA_PATH/pfx"; : >"\$STEAM_COMPAT_DATA_PATH/pfx/user.reg"; exit 0 ;; esac
case "\$*" in *iscriptevaluator.exe*)  # Valve's evaluator: what it was given, a log line, its exit status
  pwd >"$T/iscript.cwd"; env >"$T/iscript.env"; echo iscript >>"$T/steamcli.calls"; echo \$\$ >"$T/iscript.pid"
  cp "legacycompat/evaluatorscript_\$SteamAppId.vdf" "$T/iscript.vdf"
  printf 'Running install script for AppID %s\n\nDone\n' "\$SteamAppId" >>installscriptevalutor_log.txt
  if [ -e "$T/iscript.sleep" ]; then trap 'echo term >"$T/iscript.term"; exit 143' TERM; sleep 30 & wait; fi
  exit "\$(cat "$T/iscript.rc" 2>/dev/null || echo 0)" ;;
esac
printf '%s\n' "\$@" >"$T/built.args"; pwd >"$T/built.cwd"; env >"$T/built.env"; cat /proc/self/oom_score_adj >"$T/built.oom"
ulimit -S -c >"$T/built.core"; echo game >>"$T/order"
EOF
chmod +x "$SLR/_v2-entry-point"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\nexec "$@"\n' "$T/units" >"$T/unit"; chmod +x "$T/unit"
BENV=(RETROFORGE_STEAMCLI="$SC" RETROFORGE_STEAM_COMPAT_TOOLS="$T/compat-tools" RETROFORGE_STEAM_DETACH="$T/unit")
built_env() { grep -m1 "^$1=" "$T/built.env" | cut -d= -f2-; }
reset_built() { rm -f "$T/entry.calls" "$T/steamcli.calls" "$T/built.args" "$T/built.cwd" "$T/built.env" "$T/built.oom" "$T/built.core" "$T/order"; }
rm -f "$CONF"

CASE="built: check"
reset_built
direct "${BENV[@]}" -- check 5550
[ "$RC" = 0 ] && [ "$OUT" = built ] && ok "a game Steam never started, with a launch entry from steamcli: built, said on stdout" || bad "rc=$RC out=$OUT err=$ERR"
[ -f "$CACHE/5550.info.json" ] && grep -qx -- "--json apps info 5550" "$T/steamcli.calls" && ok "steamcli's app info is asked once and kept" || bad "calls=$(cat "$T/steamcli.calls" 2>&1)"
direct "${BENV[@]}" -- check 1145360
[ "$RC" = 0 ] && [ "$OUT" = built ] && ok "a game steamcli gives no info for: built from the app cache a Steam client left" || bad "rc=$RC out=$OUT err=$ERR"

CASE="built: run"
reset_built; rm -rf "$S/steamapps/compatdata/5550"
direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && ok "the game runs (exit 0)" || bad "rc=$RC err=$ERR"
[ "$(head -1 "$T/entry.calls")" = "--verb=run -- $UP/proton run wineboot --init" ] && ok "its prefix is set up first, with its Proton in the runtime" || bad "calls=$(cat "$T/entry.calls" 2>&1)"
[ "$(cat "$T/built.args")" = "$(printf '%s\n' --verb=waitforexitandrun -- "$UP/proton" waitforexitandrun "$B/bin/Game.exe" -windowed "-name=two words")" ] \
  && ok "the runtime, the Proton with protonfixes, the Windows entry's program and its arguments (a quoted one whole)" || bad "args=$(cat "$T/built.args" 2>&1)"
[ "$(cat "$T/built.cwd")" = "$B/bin" ] && ok "from the entry's working folder" || bad "cwd=$(cat "$T/built.cwd" 2>&1)"
[ "$(built_env UMU_ID)" = 5550 ] && [ "$(built_env STORE)" = steam ] && [ "$(built_env SteamGameId)" = 5550 ] \
  && ok "UMU_ID is the app id (protonfixes' gamefixes-steam, no steam.exe), with Steam's app id variables" || bad "umu=$(built_env UMU_ID) store=$(built_env STORE)"
[ "$(built_env STEAM_COMPAT_DATA_PATH)" = "$S/steamapps/compatdata/5550" ] && [ "$(built_env STEAM_COMPAT_TOOL_PATHS)" = "$UP:$SLR" ] \
  && ok "Steam's own prefix folder; Proton, then the runtime" || bad "data=$(built_env STEAM_COMPAT_DATA_PATH) tools=$(built_env STEAM_COMPAT_TOOL_PATHS)"
[ "$(cat "$T/built.oom")" = 900 ] && ok "at oom_score_adj 900" || bad "oom=$(cat "$T/built.oom" 2>&1)"
[ "$(grep -c 'cloud sync 5550' "$T/steamcli.calls")" = 2 ] && grep -q -- "--library $S cloud sync 5550 --os windows" "$T/steamcli.calls" \
  && ok "Steam Cloud synced before and after, the Windows saves in Steam's library" || bad "calls=$(cat "$T/steamcli.calls" 2>&1)"
! grep -q "apps info" "$T/steamcli.calls" && ok "the kept app info serves (no network for it)" || bad "calls=$(cat "$T/steamcli.calls")"
for _ in $(seq 50); do grep -q "shaders fetch" "$T/steamcli.calls" && break; sleep 0.1; done
grep -qx -- "--library $S shaders fetch 5550" "$T/steamcli.calls" && ok "after the game, Steam's shader pre-cache for what it recorded (in the background)" || bad "calls=$(cat "$T/steamcli.calls")"
grep -q -- "shaders fetch 5550" "$T/units" 2>/dev/null && ok "in its own unit: no waiter is left in the game's process tree" || bad "units=$(cat "$T/units" 2>&1)"
reset_built
direct "${BENV[@]}" -- run 5550
! grep -q wineboot "$T/entry.calls" && ok "a prefix already set up is not set up again" || bad "calls=$(cat "$T/entry.calls")"
# Steam's entries name files as Windows does, in any case: Braid's says Braid.exe, its depot ships
# braid.exe (Pocket FIT, 2026-12-09: refused as "not in" the folder, then sent to a client not there).
mv "$B/bin" "$B/BIN"; mv "$B/BIN/Game.exe" "$B/BIN/game.exe"
reset_built
direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && grep -qx -- "$B/BIN/game.exe" "$T/built.args" && [ "$(cat "$T/built.cwd")" = "$B/BIN" ] \
  && ok "an entry's program and working folder found whatever their case (bin\\Game.exe as BIN/game.exe)" || bad "rc=$RC err=$ERR args=$(cat "$T/built.args" 2>&1)"
mv "$B/BIN/game.exe" "$B/BIN/Game.exe"; mv "$B/BIN" "$B/bin"
# STEAM'S WORKING FOLDER: an entry that names none runs from the game's folder, not from its program's
# (Stealth Inc 2's settings/settings.exe quit before its window from settings/).
cp "$CACHE/5550.info.json" "$T/info.saved"
python3 - "$CACHE/5550.info.json" <<'PYW'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
def walk(o):
    if isinstance(o, dict):
        if o.get("executable") == "bin\\Game.exe":
            o["working_dir"] = ""
        for v in o.values(): walk(v)
    elif isinstance(o, list):
        for v in o: walk(v)
walk(d); json.dump(d, open(p, "w"))
PYW
reset_built
direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && grep -qx -- "$B/bin/Game.exe" "$T/built.args" && [ "$(cat "$T/built.cwd")" = "$B" ] \
  && ok "an entry that names no working folder runs from the game's folder, as Steam starts it (bin\\Game.exe from the top)" || bad "rc=$RC cwd=$(cat "$T/built.cwd" 2>&1) err=$ERR"
mv "$T/info.saved" "$CACHE/5550.info.json"
[ "$(built_env STEAM_FEX_TSOENABLED)" = 0 ] && [ "$(built_env PROTON_USE_XALIA)" = 0 ] && [ "$(built_env SteamDeck)" = 1 ] \
  && ok "FEX TSO as Valve's Frame test runs it (off), no xalia, SteamDeck=1" || bad "tso=$(built_env STEAM_FEX_TSOENABLED) xalia=$(built_env PROTON_USE_XALIA)"
# Game settings > Graphics API: the flag after the entry's own arguments.
touch "$B/bin/UnityPlayer.dll"; mkdir -p "$B/bin/Game_Data"
python3 "$ROOT/tests/lib-unity-data.py" "$B/bin/Game_Data/globalgamemanagers" 2019 2 21
direct "${BENV[@]}" -- game 5550 set api vulkan; reset_built
direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(tail -n1 "$T/built.args")" = -force-vulkan ] && grep -q "renders with vulkan (-force-vulkan)" <<<"$ERR" \
  && ok "the graphics API chosen: its flag after the entry's own arguments" || bad "rc=$RC args=$(tail -3 "$T/built.args" | tr '\n' '|') err=$ERR"
direct "${BENV[@]}" -- game 5550 set api default
rm -rf "$B/bin/UnityPlayer.dll" "$B/bin/Game_Data" "$H/.config/protonfixes"

CASE="built: which launch entry"
# Jurassic World Evolution 3 lists two developer builds it does not ship before its real program: the
# first entry whose program is installed starts, unless the player chose one.
cp "$CACHE/5550.info.json" "$T/info.saved"
python3 - "$CACHE/5550.info.json" <<'PYW'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
entry = lambda i, exe, text: {"id": i, "executable": exe, "arguments": "", "working_dir": "", "description": text,
                              "kind": "default", "os_list": ["windows"], "arch": "", "beta_key": "", "owns_dlc": []}
d["os_list"] = ["windows"]
d["launch"] = [entry("0", "Dev.release.exe", "Release"), entry("1", "Dev.profile.exe", "Profile"),
               entry("2", "BIN\\game.exe", "Play"), entry("3", "Other.exe", "Other")]
json.dump(d, open(p, "w"))
PYW
printf '#!/bin/sh\nexit 0\n' >"$B/Other.exe"
starts() { grep -A1 -x waitforexitandrun "$T/built.args" 2>/dev/null | tail -n1; }  # the program the launch ran
program() {  # the program game_program (the graphics API's) gives for 5550
  "${DENV[@]}" "${BENV[@]}" python3 -c 'import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("steam_direct", sys.argv[1])
module = importlib.util.module_from_spec(importlib.util.spec_from_loader("steam_direct", loader))
loader.exec_module(module)
print(module.game_program(5550, module.app_node(module.steam_library(), 5550))[1])' "$DIRECT" 2>&1
}
reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(starts)" = "$B/bin/Game.exe" ] && [ "$(program)" = "$B/bin/Game.exe" ] \
  && ok "the first entries' programs not installed: the first one that is starts (whatever its case), and the graphics API row reads it" || bad "rc=$RC starts=$(starts) program=$(program) err=$ERR"
direct "${BENV[@]}" -- game 5550
python3 -c 'import json, sys; assert [e["key"] for e in json.loads(sys.argv[1])["launch"]] == ["0", "1", "2", "3"]' "$OUT" \
  && ok "game: every entry is still offered" || bad "out=$OUT err=$ERR"
direct "${BENV[@]}" -- game 5550 set launch 3; reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(starts)" = "$B/Other.exe" ] && [ "$(program)" = "$B/Other.exe" ] \
  && ok "the player's Launch option before an earlier one that is installed" || bad "rc=$RC starts=$(starts) program=$(program) err=$ERR"
direct "${BENV[@]}" -- game 5550 set launch 1; reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && grep -qF "its program Dev.profile.exe is not in $B" <<<"$ERR" && [ "$(program)" = "$B/Dev.profile.exe" ] \
  && ok "the player's Launch option not installed: refused, naming it, no other program started" || bad "rc=$RC starts=$(starts) program=$(program) err=$ERR"
# The graphics API goes with the program: a Godot 4 game in bin/, nothing known in Other.exe's folder.
LF="$H/.config/protonfixes/localfixes/5550.py"
cp "$B/bin/Game.exe" "$T/Game.exe"
python3 - "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$B/bin" <<'PYW'
import os, struct, sys
sys.path.insert(0, sys.argv[1]); sys.dont_write_bytecode = True
import graphics_api as ga
open(os.path.join(sys.argv[2], "Game.pck"), "wb").write(b"GDPC" + struct.pack("<IIII", 2, 4, 3, 0))
open(os.path.join(sys.argv[2], "Game.exe"), "wb").write(b"MZ " + b" ".join(ga.MARKS[a] for a in ga.ARGS["godot"]))
PYW
direct "${BENV[@]}" -- game 5550 set launch default; direct "${BENV[@]}" -- game 5550 set api vulkan
[ "$RC" = 0 ] && grep -q "^ARGS = \['" "$LF" && ok "the graphics API row is the installed program's, though it is not in the first entry" || bad "rc=$RC out=$OUT $(cat "$LF" 2>&1) err=$ERR"
direct "${BENV[@]}" -- game 5550 set launch 3; gone="$([ -e "$LF" ] || echo gone)"; direct "${BENV[@]}" -- game 5550
[ "$gone" = gone ] && [ -z "$(apis)" ] && ok "set launch: another program without that API, and its local fix goes" || bad "gone=$gone out=$OUT err=$ERR"
direct "${BENV[@]}" -- game 5550 set launch default
grep -q "^ARGS = \['" "$LF" && ok "and it is back with the program" || bad "$(cat "$LF" 2>&1) err=$ERR"
direct "${BENV[@]}" -- game 5550 set api default
rm -rf "$B/bin/Game.pck" "$B/bin/Game.exe" "$B/Other.exe" "$H/.config/protonfixes"
reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && grep -qF "its program Dev.release.exe is not in $B" <<<"$ERR" && [ "$(program)" = "$B/Dev.release.exe" ] \
  && ok "none installed: refused, naming the first" || bad "rc=$RC starts=$(starts) program=$(program) err=$ERR"
mv "$T/Game.exe" "$B/bin/Game.exe"; mv "$T/info.saved" "$CACHE/5550.info.json"
reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(starts)" = "$B/bin/Game.exe" ] && [ "$(program)" = "$B/bin/Game.exe" ] \
  && ok "a game whose first entry is installed starts it, as before" || bad "rc=$RC starts=$(starts) program=$(program) err=$ERR"
CASE="built: run"
# Run on fast cores (python/fastcores.py): a fake topology (4 little at 284, 4 big at 1024), and a
# uclampset that says what it was asked and runs the rest as the real one does.
mkdir -p "$T/fbin" "$T/cpu"; echo 0-7 >"$T/cpu/online"; echo disabled >"$T/scx"
for c in 0 1 2 3 4 5 6 7; do mkdir -p "$T/cpu/cpu$c"; echo $([ $c -lt 4 ] && echo 284 || echo 1024) >"$T/cpu/cpu$c/cpu_capacity"; done
cat >"$T/fbin/uclampset" <<EOF
#!/bin/sh
echo "uclampset \$*" >>"$T/fast.log"
shift 2; exec "\$@"
EOF
chmod +x "$T/fbin/uclampset"
FAST=(RETROFORGE_CPU_ROOT="$T/cpu" RETROFORGE_SCX_STATE="$T/scx" PATH="$T/fbin:$PATH")
reset_built; rm -f "$T/fast.log"
direct "${BENV[@]}" "${FAST[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/fast.log" ] && ok "fast cores off, the default: no uclamp" || bad "rc=$RC fast=$(cat "$T/fast.log" 2>&1)"
direct "${BENV[@]}" -- game 5550 set cpus on; reset_built
direct "${BENV[@]}" "${FAST[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && grep -q "^uclampset -m 285 $SLR/_v2-entry-point --verb=waitforexitandrun " "$T/fast.log" \
  && grep -q "app 5550: prefers fast cores 4,5,6,7 (uclamp.min 285)" <<<"$ERR" \
  && ok "fast cores on: the launch starts under uclampset -m 285 (just above the little cores), and says so" || bad "rc=$RC fast=$(cat "$T/fast.log" 2>&1) err=$ERR"
direct "${BENV[@]}" -- game 5550 set cpus default
# Multithreaded PhysX (python/physx.py, tests/test-physx.sh): the loader is in the game's folder while it
# runs (the runtime's stub lists the folder), FEX TSO on whatever the hint or the player says, and out after.
UX="$T/unhobblex"; mkdir -p "$UX/UnhobbleX-files/loader"
pe32() { python3 -c 'import struct, sys; sys.stdout.buffer.write(b"MZ" + bytes(58) + struct.pack("<I", 64) + b"PE\0\0" + struct.pack("<H", 0x14c) + bytes(64) + sys.argv[1].encode())' "$1"; }
pe32 "UnhobbleX the loader" >"$UX/UnhobbleX-files/loader/PhysXLoader.dll"
cp "$B/bin/Game.exe" "$T/Game.exe.sh"; pe32 "PhysXLoader.dll" >"$B/bin/Game.exe"
PHX=(RETROFORGE_UNHOBBLEX="$UX"); sed -i.orig "s|^printf '%s|ls \"$B/bin\" >\"$T/built.ls\"\n&|" "$SLR/_v2-entry-point"
folder() { (cd "$B" && find . -type f | sort | xargs cksum); }
WAS="$(folder)"; DEF="$(direct "${BENV[@]}" -- game 5550; echo "$OUT")"
python3 -c 'import json, sys; assert json.loads(sys.argv[1])["physx"] == "off"' "$DEF" && ok "Multithreaded PhysX: off by default for a game not tested" || bad "$DEF"
reset_built; direct "${BENV[@]}" "${PHX[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(cat "$T/built.ls")" = Game.exe ] && [ "$(built_env STEAM_FEX_TSOENABLED)" = 0 ] && ! grep -qi physx <<<"$ERR" \
  && ok "off: the game's folder and its FEX TSO as before, nothing said" || bad "rc=$RC ls=$(cat "$T/built.ls") tso=$(built_env STEAM_FEX_TSOENABLED) err=$ERR"
direct "${BENV[@]}" -- game 5550 set physx on; direct "${BENV[@]}" -- game 5550 set tso off; reset_built
direct "${BENV[@]}" "${PHX[@]}" "${FAST[@]}" -- run 5550
[ "$RC" = 0 ] && grep -qx PhysXLoader.dll "$T/built.ls" && grep -qx physx_par.txt "$T/built.ls" && [ "$(built_env STEAM_FEX_TSOENABLED)" = 1 ] \
  && grep -q "app 5550: multithreaded PhysX: 4 threads, in bin" <<<"$ERR" \
  && ok "on: the loader is in while the game runs, with FEX TSO on, and the log says so" || bad "rc=$RC ls=$(cat "$T/built.ls") tso=$(built_env STEAM_FEX_TSOENABLED) err=$ERR"
[ "$(folder)" = "$WAS" ] && ok "after the run the game's folder is as it was" || bad "$(diff <(echo "$WAS") <(folder))"
reset_built; direct "${BENV[@]}" RETROFORGE_UNHOBBLEX="$T/none" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(built_env STEAM_FEX_TSOENABLED)" = 0 ] && [ "$(folder)" = "$WAS" ] \
  && ok "on, in an image without the loader: the game starts as without it" || bad "rc=$RC tso=$(built_env STEAM_FEX_TSOENABLED) err=$ERR"
"${DENV[@]}" "${PHX[@]}" python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import physx; physx.put(sys.argv[2], print, "cut")' \
  "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$B" >/dev/null
direct "${BENV[@]}" -- game 5550 set physx default; reset_built; CUT="$(folder)"
direct "${BENV[@]}" "${PHX[@]}" -- run 5550
[ "$CUT" != "$WAS" ] && [ "$RC" = 0 ] && [ "$(cat "$T/built.ls")" = Game.exe ] && [ "$(folder)" = "$WAS" ] \
  && ok "what a run cut off left is out before the next start, also with the row off" || bad "rc=$RC ls=$(cat "$T/built.ls") err=$ERR"
# Another run of the game has its lock (waits.hold gives up after UPDATE_WAIT, 1 s here): it may have the
# loader in, so this one neither places it nor puts the folder back.
"${DENV[@]}" "${PHX[@]}" python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import physx; physx.put(sys.argv[2], print, "cut")' \
  "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$B" >/dev/null
CUT="$(folder)"; reset_built
OUT="$("${DENV[@]}" "${BENV[@]}" "${PHX[@]}" python3 -B - "$ROOT/rootfs/overlay/usr" "$S/steamapps/.steamcli-5550.lock" 2>&1 <<'PY'
import fcntl, os, runpy, sys
usr, lock = sys.argv[1:]
sys.path.insert(0, usr + "/lib/retroforge/python")
import waits
waits.UPDATE_WAIT = 1
fd = os.open(lock, os.O_RDWR | os.O_CREAT, 0o644)
fcntl.flock(fd, fcntl.LOCK_EX)
sys.argv = [usr + "/bin/retroforge-steam-direct", "run", "5550"]
runpy.run_path(sys.argv[0], run_name="__main__")
PY
)"
[ -f "$T/built.args" ] && grep -q "starting it anyway" <<<"$OUT" && [ "$(folder)" = "$CUT" ] \
  && ok "without the game's lock: the folder is left to the run that has it" || bad "out=$OUT $(diff <(echo "$CUT") <(folder))"
direct "${BENV[@]}" "${PHX[@]}" -- run 5550
[ "$(folder)" = "$WAS" ] && ok "and put right at the next start" || bad "$(diff <(echo "$WAS") <(folder))"
direct "${BENV[@]}" -- game 5550 set tso default
mv "$SLR/_v2-entry-point.orig" "$SLR/_v2-entry-point"; mv "$T/Game.exe.sh" "$B/bin/Game.exe"
# Upscaler in the game (python/game_upscaler.py, tests/test-game-upscaler.sh): SGSR 2's library is in the
# game's prefix and its name in the run's variables, and neither with the row off.
OPTI=(RETROFORGE_OPTISCALER="$T/optiscaler"); UMU="$S/steamapps/compatdata/5550/pfx/drive_c/windows/system32/umu"
mkdir -p "$T/optiscaler" "$UP/files/lib/wine/aarch64-windows"; echo "MZ the library" >"$T/optiscaler/OptiScaler.dll"
python3 -c 'import sys; sys.stdout.buffer.write("WINE_OPTISCALER_NAME".encode("utf-16-le"))' >"$UP/files/lib/wine/aarch64-windows/ntdll.dll"
direct "${BENV[@]}" "${OPTI[@]}" -- game 5550
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert d["upscaler"] == ["sgsr2"] and d["settings"]["upscaler"] == "default"' "$OUT" \
  && ok "Upscaler in the game: SGSR 2 offered once the image has it, the game's own by default" || bad "$OUT"
reset_built; direct "${BENV[@]}" "${OPTI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -z "$(built_env WINE_OPTISCALER_NAME)" ] && [ ! -e "$UMU" ] && ! grep -q "SGSR 2" <<<"$ERR" \
  && ok "the game's own: its variables and its prefix as before, nothing said" || bad "rc=$RC $(ls "$UMU" 2>&1) err=$ERR"
direct "${BENV[@]}" "${OPTI[@]}" -- game 5550 set upscaler sgsr2; reset_built
direct "${BENV[@]}" "${OPTI[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(built_env WINE_OPTISCALER_NAME)" = dxgi.dll ] && cmp -s "$UMU/dxgi.dll" "$T/optiscaler/OptiScaler.dll" \
  && grep -q "app 5550: SGSR 2 in place of the game's own upscaler" <<<"$ERR" && grep -q "app 5550: SGSR 2 was not loaded" <<<"$ERR" \
  && ok "SGSR 2: in the prefix, named to Proton, and the log says what came of it" || bad "rc=$RC name=$(built_env WINE_OPTISCALER_NAME) err=$ERR"
reset_built; direct "${BENV[@]}" RETROFORGE_OPTISCALER="$T/none" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ -z "$(built_env WINE_OPTISCALER_NAME)" ] \
  && ok "SGSR 2, in an image without it: the game starts with its own" || bad "rc=$RC err=$ERR"
direct "${BENV[@]}" "${OPTI[@]}" -- game 5550 set upscaler default; reset_built
direct "${BENV[@]}" "${OPTI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -z "$(built_env WINE_OPTISCALER_NAME)" ] && [ ! -e "$UMU" ] \
  && ok "and off again: nothing of it is left in the prefix" || bad "rc=$RC $(ls "$UMU" 2>&1) err=$ERR"
rm -r "$UP/files/lib/wine/aarch64-windows"

CASE="built: what a game needs"
# A Windows game's variables by app id and by a file in its folder (the game fixes shipped); one the
# player's environment sets stays theirs. No D3D12 feature level is forced, on any SoC.
printf '#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM8250\n' >"$T/denv-SM8250"; chmod +x "$T/denv-SM8250"
NOSOC=(RETROFORGE_DEVICE_ENV="$T/none"); GF="$T/genv-game"; mkdir -p "$GF"
for want in 200260:FEX_X87REDUCEDPRECISION=0 12100:FEX_X87REDUCEDPRECISION=0 297860:FEX_JITFEATURES=enablex87fip \
            774361:FEX_MONOHACKS=0 1895880:VKD3D_SHADER_MODEL=6_0; do
  id="${want%%:*}"; kv="${want#*:}"
  genv "${NOSOC[@]}" "$id" "$GF"
  [ "$RC" = 0 ] && [ "$OUT" = "{\"${kv%%=*}\": \"${kv#*=}\"}" ] && grep -q "app $id: $kv" <<<"$ERR" \
    && ok "app $id: $kv, and the log says so" || bad "app $id: rc=$RC out=$OUT err=$ERR"
done
genv "${NOSOC[@]}" 5550 "$GF"
[ "$RC" = 0 ] && [ "$OUT" = "{}" ] && [ -z "$ERR" ] && ok "a game on no list: nothing, nothing said" || bad "rc=$RC out=$OUT err=$ERR"
for id in 1145350 1004640 292030 3035570 2909400 1771300; do
  genv RETROFORGE_DEVICE_ENV="$T/denv-SM8250" "$id" "$GF"; a="$OUT"
  genv "${NOSOC[@]}" "$id" "$GF"; c="$OUT"
  [ "$a" = "{}" ] && [ "$c" = "{}" ] \
    && ok "app $id: no D3D12 feature level forced, on an SM8250 (no sparse images) either (our vkd3d-proton grants it)" || bad "app $id: $a | $c"
done
mkdir -p "$GF/Proj/Binaries/Win64"; : >"$GF/Proj/Binaries/Win64/Install_PSPC_SDK_Runtime.bat"
genv "${NOSOC[@]}" 5550 "$GF"
[ "$OUT" = '{"FEX_X87REDUCEDPRECISION": "0"}' ] && grep -q "app 5550: FEX_X87REDUCEDPRECISION=0" <<<"$ERR" \
  && ok "the PlayStation PC SDK's installer, three levels down, in any case: full x87 precision" || bad "out=$OUT err=$ERR"
rm -r "$GF/Proj"; mkdir -p "$GF/a/b/c/d"; : >"$GF/a/b/c/d/install_pspc_sdk_runtime.bat"
genv "${NOSOC[@]}" 5550 "$GF"
[ "$OUT" = "{}" ] && ok "four levels down: not looked for" || bad "out=$OUT"
rm -r "$GF/a"; mkdir -p "$GF/data_Game_windows_x86_64"; : >"$GF/data_Game_windows_x86_64/coreclr.dll"; : >"$GF/hostfxr.dll"
genv "${NOSOC[@]}" 5550 "$GF"
[ "$OUT" = '{"DOTNET_EnableWriteXorExecute": "0"}' ] && ok ".NET's runtime in its folder (coreclr.dll, hostfxr.dll): its double mapping off" || bad "out=$OUT"
: >"$GF/install_pspc_sdk_runtime.bat"
genv "${NOSOC[@]}" 200260 "$GF"
[ "$OUT" = '{"DOTNET_EnableWriteXorExecute": "0", "FEX_X87REDUCEDPRECISION": "0"}' ] && ok "by app id and by files together" || bad "out=$OUT"
genv "${NOSOC[@]}" FEX_X87REDUCEDPRECISION=1 200260 "$GF"
[ "$OUT" = '{"DOTNET_EnableWriteXorExecute": "0"}' ] && grep -q "app 200260: FEX_X87REDUCEDPRECISION stays '1', as set (it would get 0)" <<<"$ERR" \
  && ok "a variable the player's environment sets stays theirs, and the log says so" || bad "out=$OUT err=$ERR"
genv "${NOSOC[@]}" FEX_X87REDUCEDPRECISION= DOTNET_EnableWriteXorExecute=1 200260 "$GF"
[ "$OUT" = "{}" ] && ok "also one set empty, and one set to the other value" || bad "out=$OUT"
rm -rf "$GF"
: >"$B/install_pspc_sdk_runtime.bat"; reset_built
direct "${BENV[@]}" "${NOSOC[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(built_env FEX_X87REDUCEDPRECISION)" = 0 ] && [ -z "$(built_env VKD3D_FEATURE_LEVEL)" ] && grep -q "app 5550: FEX_X87REDUCEDPRECISION=0" <<<"$ERR" \
  && ok "run: the game's launch gets what it needs, and nothing it does not" || bad "rc=$RC x87=$(built_env FEX_X87REDUCEDPRECISION) err=$ERR"
reset_built
direct "${BENV[@]}" "${NOSOC[@]}" FEX_X87REDUCEDPRECISION=1 -- run 5550
[ "$RC" = 0 ] && [ "$(built_env FEX_X87REDUCEDPRECISION)" = 1 ] && ok "run: the player's own value reaches the game" || bad "rc=$RC x87=$(built_env FEX_X87REDUCEDPRECISION)"
rm -f "$B/install_pspc_sdk_runtime.bat"

CASE="built: game fixes"
# What a game needs is data: one JSON file per fix in usr/share/retroforge/steam/game-fixes, in armada's
# format (python/game_fixes.py). A fix that cannot be used is skipped and said; two fixes that set one
# thing differently are both left out; a fix may name the program the launch entry starts.
python3 - "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$ROOT/rootfs/overlay/usr/share/retroforge/steam/game-fixes" <<'PY' 2>"$T/err" \
  && ok "every fix shipped is usable and written as json.dumps(indent=2) writes it" || bad "$(cat "$T/err")"
import json, os, sys
sys.path.insert(0, sys.argv[1])
import game_fixes
said = []
names = sorted(os.listdir(sys.argv[2]))
assert names and all(n.endswith(".json") for n in names), names
assert len(game_fixes.load(sys.argv[2], said.append)) == len(names) and not said, said
for n in names:
    text = open(os.path.join(sys.argv[2], n), encoding="utf-8").read()
    assert text == json.dumps(json.loads(text), indent=2) + "\n", n
PY
GFX="$T/fixes"; GF="$T/genv-game"; mkdir -p "$GFX" "$GF"
printf '{"id": "a", "when": {"game.steam_appid": ["5550"]}, "change": {"env": {"ONE": "1", "TWO": "2"}}}\n' >"$GFX/a.json"
printf '{"id": "b", "when": [{"game.steam_appid": ["5550"]}], "change": {"env": {"TWO": "3"}}}\n' >"$GFX/b.json"
printf '{"id": "gpu", "when": {"device.gpu": ["adreno-650"]}, "change": {"env": {"THREE": "3"}}}\n' >"$GFX/gpu.json"
printf '{"id": "named", "when": {"program.name": ["game.EXE"]}, "change": {"fex": {"MonoHacks": "0"}}}\n' >"$GFX/named.json"
printf '{"id": "other", "when": {"game.steam_appid": ["5551"]}, "change": {"env": {"FOUR": "4"}}}\n' >"$GFX/other.json"
genv RETROFORGE_GAME_FIXES="$GFX" "${NOSOC[@]}" 5550 "$GF"
[ "$RC" = 0 ] && [ "$OUT" = '{"ONE": "1"}' ] && grep -q "app 5550: ONE=1 (game fix a)$" <<<"$ERR" \
  && grep -q "game fix gpu.json skipped: unknown fact device.gpu" <<<"$ERR" \
  && grep -q "app 5550: game fixes set TWO differently, so it is left out" <<<"$ERR" \
  && ok "by app id; a fact we do not have skips the fix; a clash leaves both out; each said" || bad "rc=$RC out=$OUT err=$ERR"
rm "$GFX/a.json" "$GFX/b.json" "$GFX/gpu.json"; reset_built
direct "${BENV[@]}" "${NOSOC[@]}" RETROFORGE_GAME_FIXES="$GFX" -- run 5550
[ "$RC" = 0 ] && [ "$(built_env FEX_MONOHACKS)" = 0 ] && [ -z "$(built_env FOUR)" ] && grep -q "app 5550: FEX_MONOHACKS=0 (game fix named)" <<<"$ERR" \
  && ok "run: a fix naming the launch entry's program (any case); a FEX setting as its FEX_ variable" || bad "rc=$RC err=$ERR"
rm -rf "$GFX" "$GF"

CASE="built: launch (OGUI's command)"
# The plugin's launch: `launch steam://rungameid/<appid>` (steam_apps.gd). Shaders replayed first, no core
# files unless Settings > Game crash dumps is on; anything that is not a game is refused with exit 2.
printf '#!/bin/sh\necho "shader $*" >>"%s/order"\n' "$T" >"$T/shader"; chmod +x "$T/shader"
LENV=("${BENV[@]}" RETROFORGE_SHADER_REPLAY_CLI="$T/shader")
reset_built; rm -f "$H/.config/retroforge/game-core-dumps.conf"
OUT="$(ulimit -S -c 4096 2>/dev/null; "${DENV[@]}" "${LENV[@]}" python3 "$DIRECT" launch steam://rungameid/5550 2>"$T/err")"; RC=$?
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && ok "launch steam://rungameid/5550 starts the game" || bad "rc=$RC err=$(cat "$T/err")"
[ "$(cat "$T/order" 2>/dev/null | tr '\n' ' ')" = "shader steam 5550 game " ] && ok "its shaders are replayed before it starts" || bad "order=$(cat "$T/order" 2>&1)"
[ "$(cat "$T/built.core" 2>/dev/null)" = 0 ] && ok "no core files by default" || bad "core=$(cat "$T/built.core" 2>&1)"
[ "$(built_env RETROFORGE_STEAM_ROOT)" = "$S" ] && ok "the game's tools are told Steam's folder" || bad "root=$(built_env RETROFORGE_STEAM_ROOT)"
mkdir -p "$H/.config/retroforge"; echo "GAME_CORE_DUMPS=on" >"$H/.config/retroforge/game-core-dumps.conf"
reset_built
OUT="$(ulimit -S -c 4096 2>/dev/null; "${DENV[@]}" "${LENV[@]}" python3 "$DIRECT" launch steam://rungameid/5550 2>"$T/err")"; RC=$?
if [ "$(ulimit -H -c)" = 0 ]; then ok "skipped: this host allows no core files"
else c="$(cat "$T/built.core" 2>/dev/null)"; [ "$RC" = 0 ] && [ -n "$c" ] && [ "$c" != 0 ] && ok "crash dumps on: the game keeps the limit it was given" || bad "core=$c rc=$RC"; fi
rm -f "$H/.config/retroforge/game-core-dumps.conf"
for arg in steam://open/bigpicture steam://rungameid/ steam://rungameid/12x 5550; do
  reset_built; direct "${LENV[@]}" -- launch "$arg"
  [ "$RC" = 2 ] && [ ! -f "$T/order" ] && ok "launch $arg: refused (exit 2), nothing replayed or started" || bad "launch $arg: rc=$RC order=$(cat "$T/order" 2>&1)"
done
reset_built; direct "${LENV[@]}" -- launch steam://rungameid/424242
[ "$RC" = 1 ] && [ ! -f "$T/order" ] && grep -q "could not start app 424242" <<<"$ERR" && ok "a game it cannot start: exit 1, nothing replayed or started" || bad "rc=$RC err=$ERR"

CASE="built: resolution"
# Game settings > Resolution: given to the game's X server (gamescope's), and the old size back after.
X="$T/xwayland.json"; echo '{"display": ":1", "id": 1, "width": 1280, "height": 720}' >"$X"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$T/detached" >"$T/detach"; chmod +x "$T/detach"
size() { python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print("%dx%d" % (d["width"], d["height"]))' "$X"; }
XENV=("${BENV[@]}" DISPLAY=:1 RETROFORGE_STEAM_XWAYLAND="$X" RETROFORGE_STEAM_DETACH="$T/detach")
reset_built; rm -f "$T/detached"
direct "${XENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(size)" = 1280x720 ] && ! grep -q restore-resolution "$T/detached" 2>/dev/null \
  && ok "Default: the X server's size stays" || bad "rc=$RC size=$(size) detached=$(cat "$T/detached" 2>&1)"
direct "${XENV[@]}" -- game 5550 set resolution 800x450; reset_built; rm -f "$T/detached"
direct "${XENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(size)" = 800x450 ] && grep -q "runs at 800x450, its resolution in Game settings (the X server had 1280x720)" <<<"$ERR" \
  && ok "the size chosen: given to the game's X server before the game" || bad "rc=$RC size=$(size) err=$ERR"
grep -qE "restore-resolution [0-9]+ :1 1280x720 800x450$" "$T/detached" 2>/dev/null \
  && ok "and a watcher, outside the game, to give its old size back when the launch ends" || bad "detached: $(cat "$T/detached" 2>&1)"
direct "${XENV[@]}" -- restore-resolution 999999 :1 1280x720 800x450
[ "$RC" = 0 ] && [ "$(size)" = 1280x720 ] && ok "restore-resolution: the old size, once the launch has ended" || bad "rc=$RC size=$(size) err=$ERR"
echo '{"display": ":1", "id": 1, "width": 1920, "height": 1080}' >"$X"
direct "${XENV[@]}" -- restore-resolution 999999 :1 1280x720 800x450
[ "$(size)" = 1920x1080 ] && ok "restore-resolution: not over a size something else has set since" || bad "size=$(size)"
echo '{"display": ":1", "id": 1, "width": 800, "height": 450}' >"$X"; reset_built; rm -f "$T/detached"
direct "${XENV[@]}" -- run 5550
[ "$RC" = 0 ] && ! grep -q restore-resolution "$T/detached" 2>/dev/null && ok "a server at that size already: nothing to do" || bad "rc=$RC $(cat "$T/detached" 2>&1)"
echo '{"display": ":0", "id": 0, "width": 1280, "height": 720}' >"$X"; reset_built
direct "${XENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && grep -q "runs at the X server's size, not 800x450: :1 is not gamescope's" <<<"$ERR" \
  && ok "not a gamescope X server: the game still starts, and that is said" || bad "rc=$RC err=$ERR"
direct "${XENV[@]}" -- game 5550
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert d["steam_resolution"] == "" and d["settings"]["resolution"] == "800x450", d' "$OUT" \
  && ok "game: the choice, and no Steam client resolution (steam_resolution stays empty)" || bad "out=$OUT err=$ERR"
direct "${XENV[@]}" -- game 5550 set resolution default

CASE="built: steam api"
# STEAM'S API: signed in to steamcli with its libraries installed, the game runs under `steamcli game run`
# and ~/.steam is steamcli's for the run (Braid's steam_api wants steam.pid and sdk32/steamclient.so: "Steam
# is Required", Air X 2026-12-10); what was there (a client's link) is set aside and put back.
LIBS="$T/sclibs"; mkdir -p "$LIBS/sdk32" "$LIBS/sdkarm64"
echo ours32 >"$LIBS/sdk32/steamclient.so"; echo oursarm >"$LIBS/sdkarm64/steamclient.so"
# ~/.steam here is a client's (links into its Steam folder), with a steam.pid of a client gone
mkdir -p "$H/.steam" "$S/ubuntu12_32"; ln -sfn "$S/ubuntu12_32" "$H/.steam/sdk32"
cp -a "$H/.steam" "$T/dotsteam.orig"; echo 1234 >"$H/.steam/steam.pid"
dotsteam() { (cd "$H/.steam" && find . -mindepth 1 | sort | while read -r f; do echo "$f -> $(readlink "$f")"; done; cat steam.pid 2>&1); }
before=$(dotsteam)
# Valve's client CDN, played by a folder: its manifest names bins_misc_ubuntu12's zip and sha256.
CDN="$T/client-cdn"; mkdir -p "$CDN"
client_cdn() {  # $1: the sha256 the manifest gives ("" = the zip's own)
  python3 - "$CDN" "$1" <<'PY'
import hashlib, sys, zipfile
cdn, sha = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(f"{cdn}/pkg.zip", "w") as z:
    for name in ("steamclient.dll", "steamclient64.dll", "legacycompat/Steam.dll", "GameOverlayRenderer64.dll",
                 "legacycompat/iscriptevaluator.exe", "legacycompat/SteamService.exe", "legacycompat/other.exe"):
        z.writestr(name, "valve " + name)
data = open(f"{cdn}/pkg.zip", "rb").read()
sha = sha or hashlib.sha256(data).hexdigest()
open(f"{cdn}/bins_misc_ubuntu12.zip.0f0f", "wb").write(data)
open(f"{cdn}/steam_client_ubuntu12", "w").write(
    '"ubuntu12"\n{\n\t"version"\t\t"1"\n\t"bins_ubuntu12"\n\t{\n\t\t"file"\t\t"other.zip"\n\t}\n'
    '\t"bins_misc_ubuntu12"\n\t{\n\t\t"file"\t\t"bins_misc_ubuntu12.zip.0f0f"\n\t\t"size"\t\t"%d"\n'
    '\t\t"sha2"\t\t"%s"\n\t}\n}\n' % (len(data), sha))
PY
}
client_cdn ""
SAPI=("${BENV[@]}" RETROFORGE_STEAMCLIENT_LIBS="$LIBS" RETROFORGE_STEAM_CLIENT_CDN="file://$CDN")
reset_built; rm -f "$T/game-run.steam"
direct "${SAPI[@]}" -- run 5550
CL=$(built_env STEAM_COMPAT_CLIENT_INSTALL_PATH)
[ "$(cat "$CL/legacycompat/steamclient64.dll" 2>&1)" = "valve steamclient64.dll" ] && [ "$(cat "$CL/legacycompat/steamclient.dll")" = "valve steamclient.dll" ] \
  && [ "$(cat "$CL/legacycompat/Steam.dll")" = "valve legacycompat/Steam.dll" ] \
  && [ "$(ls -A "$CL/legacycompat" | LC_ALL=C sort | tr '\n' ' ')" = "Steam.dll SteamService.exe iscriptevaluator.exe steamclient.dll steamclient64.dll " ] \
  && [ "$(cat "$CL/legacycompat/iscriptevaluator.exe")" = "valve legacycompat/iscriptevaluator.exe" ] && [ ! -e "$CL/legacycompat.part" ] \
  && ok "a Windows game: Valve's client DLLs, install script evaluator and SteamService.exe fetched from its client CDN into the folder Proton copies from (only those, no zip kept)" \
  || bad "cl=$CL files=$(ls -A "$CL/legacycompat" 2>&1 | tr '\n' ' ') err=$ERR"
[ -z "$(built_env UMU_ID)" ] && ! grep -q "^UMU_ID=" "$T/built.env" && [ "$(built_env PROTON_SET_GAME_DRIVE)" = 1 ] \
  && [ "$(built_env SteamAppId)" = 5550 ] && [ "$(built_env STORE)" = steam ] \
  && ok "its Steam calls to steamcli: no UMU_ID (Proton's steam.exe, not umu.exe), the game drive kept, SteamAppId for protonfixes" \
  || bad "umu=$(built_env UMU_ID) drive=$(built_env PROTON_SET_GAME_DRIVE)"
grep -q -- "^game run 5550 --install-dir $B -- $SLR/_v2-entry-point " "$T/steamcli.calls" && [ -f "$T/built.args" ] \
  && [ "$(head -1 "$T/built.args")" = --verb=waitforexitandrun ] \
  && ok "the game runs under steamcli game run, with its install folder, then the runtime's command as before" || bad "rc=$RC calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
during=$(cat "$T/game-run.steam" 2>&1)
grep -qx "$H/.steam/sdk32/steamclient.so" <<<"$during" && grep -qx "$H/.steam/sdkarm64/steamclient.so" <<<"$during" \
  && grep -qx ours32 <<<"$during" && grep -qx "store=file" <<<"$during" \
  && ok "during the game: copies of steamcli's libraries in ~/.steam/<sdk> over the client's links, steamcli's login from its file" || bad "during=$during"
grep -qE '^[0-9]+$' <<<"$during" && ! grep -qx 1234 <<<"$during" && grep -qx "# .steamcli" <<<"$during" \
  && ok "and steam.pid names a live process (the launch), not the client's old one" || bad "during=$during"
[ "$(dotsteam)" = "$before" ] && ok "after it ~/.steam is as it was: ours gone, the client's links and steam.pid back" \
  || bad "$(diff <(echo "$before") <(dotsteam) | tr '\n' ' ')"
grep -q "its Steam calls answered by steamcli" <<<"$ERR" && ok "said in the log" || bad "err=$ERR"
# The keyboard a game asks Steam for: steamcli is told where the plugin listens, when it does.
mkdir -p "$T/kbd"; python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$T/kbd/text-input.sock"
reset_built; direct "${SAPI[@]}" RETROFORGE_STEAM_ASK_DIR="$T/kbd" -- run 5550
grep -qx "keyboard=$T/kbd/text-input.sock" "$T/game-run.steam" && grep -qx "keyboard=" <<<"$during" \
  && ok "steamcli gets the plugin's keyboard socket, and none when nobody listens" || bad "during=$during now=$(tail -1 "$T/game-run.steam")"
# A launch that died before putting ~/.steam back: the next one does, then lends it again.
mv "$H/.steam/sdk32" "$H/.steam/sdk32.steamcli-saved"; mkdir "$H/.steam/sdk32"; : >"$H/.steam/sdk32/.steamcli"
reset_built; rm -f "$CDN"/*
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(dotsteam)" = "$before" ] && ok "a launch that died midway: ~/.steam put back by the next one" \
  || bad "rc=$RC $(diff <(echo "$before") <(dotsteam) | tr '\n' ' ')"
grep -q "game run 5550" "$T/steamcli.calls" && [ -z "$(built_env UMU_ID)" ] \
  && ok "Valve's DLLs kept: not fetched again (the CDN gone, the game still answered by steamcli)" || bad "calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
# A package that does not match Valve's manifest (a captive portal, a broken download): nothing kept,
# and the game starts as before steamcli answered it: umu.exe, ~/.steam untouched.
rm -rf "$CL/legacycompat"; client_cdn 0000
reset_built
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ ! -e "$CL/legacycompat" ] && [ ! -e "$CL/legacycompat.part" ] && ! grep -q "game run" "$T/steamcli.calls" \
  && [ "$(built_env UMU_ID)" = 5550 ] && [ -z "$(built_env PROTON_SET_GAME_DRIVE)" ] && [ "$(dotsteam)" = "$before" ] \
  && grep -q "does not match the manifest's sha256" <<<"$ERR" \
  && ok "a package not matching Valve's sha256: not kept, said, and the game runs as before (UMU_ID, no steamcli)" \
  || bad "rc=$RC files=$(ls -A "$CL" 2>&1 | tr '\n' ' ') umu=$(built_env UMU_ID) err=$ERR"
reset_built
direct "${BENV[@]}" RETROFORGE_STEAMCLIENT_LIBS="$T/none" RETROFORGE_STEAM_CLIENT_CDN="file://$CDN" -- run 5550
! grep -q "game run" "$T/steamcli.calls" && [ -f "$T/built.args" ] && [ "$(dotsteam)" = "$before" ] \
  && [ "$(built_env UMU_ID)" = 5550 ] && ! grep -q "client DLLs" <<<"$ERR" \
  && ok "without steamcli's libraries: the game alone with UMU_ID, nothing fetched, ~/.steam untouched" || bad "calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
rm -rf "$H/.steam"; cp -a "$T/dotsteam.orig" "$H/.steam"

CASE="anti-cheat"
# A game whose Steam calls steamcli answers and that has an anti-cheat asks the player before its first
# start (ANTI-CHEAT; user, 2026-12-29: once per game): VAC from its store page, Easy Anti-Cheat and
# BattlEye from its files.
AENV=("${SAPI[@]}" RETROFORGE_STEAM_ASK_DIR="$T/ask" RETROFORGE_STEAM_CONFLICT_WAIT=5)
NOTE="$H/.local/share/retroforge/stores/notices-steam"; mkdir -p "${NOTE%/*}"
KEPT="$CACHE/5550.anticheat.json"
build_is() {  # build_is <build id>: the manifest of an update
  acf "$S" 5550 Built 4
  sed -i "s/^\t\"name\".*/\t\"name\"\t\t\"Built Game\"\n\t\"buildid\"\t\t\"$1\"/" "$S/steamapps/appmanifest_5550.acf"
}
says() {  # says start|stop: the plugin's answer, once the launch asks
  ( for _ in $(seq 100); do [ -f "$T/ask/anticheat-warning.json" ] && break; sleep 0.05; done
    python3 -c 'import json,os,sys; d=sys.argv[1]; r=json.load(open(d+"/anticheat-warning.json")); json.dump(r, open(d+"/asked", "w")); json.dump({"token": r["token"], "choice": sys.argv[2]}, open(d+"/a", "w")); os.replace(d+"/a", d+"/anticheat-warning.answer")' \
      "$T/ask" "$1" 2>/dev/null ) &
}
asked() { python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert isinstance(r["pid"], int) and r["token"].split("-")[1] == str(r["pid"]); print(r["appid"], r["name"], "+".join(r["anticheat"]), sep="|")' "$T/ask/asked" 2>&1; }
agreed() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("5550", {}).get("anticheat", ""))' "$GAMES" 2>/dev/null; }
again() { reset_built; rm -rf "$T/ask"; : >"$NOTE"; }
client_cdn ""; build_is 1; rm -f "$KEPT" "$GAMES"
again; direct "${AENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/ask" ] && ok "a game with none: it starts, nothing asked" || bad "rc=$RC err=$ERR"

build_is 2; store_says 5550 2 8 22
again; direct "${AENV[@]}" -- check 5550
[ "$RC" = 0 ] && [ "$OUT" = built ] && [ ! -e "$T/ask" ] && ok "check never asks" || bad "rc=$RC out=$OUT err=$ERR"
again; says stop; direct "${AENV[@]}" -- run 5550; wait
[ "$(asked)" = "5550|Built Game|Valve Anti-Cheat (VAC)" ] && ok "VAC on its store page: asked, with the game's name, the anti-cheat and the pid that waits" || bad "asked=$(asked) err=$ERR"
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && [ ! -e "$T/steamcli.calls" ] && [ -z "$(agreed)" ] && [ ! -s "$NOTE" ] \
  && [ ! -e "$T/ask/anticheat-warning.json" ] && [ ! -e "$T/ask/anticheat-warning.answer" ] \
  && ok "Don't start: exit 1, nothing started or synced, no error shown to the player, nothing kept" || bad "rc=$RC kept=$(agreed) note=$(cat "$NOTE") calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
again; direct "${AENV[@]}" RETROFORGE_STEAM_CONFLICT_WAIT=1 -- run 5550
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && [ -z "$(agreed)" ] && [ ! -e "$T/ask/anticheat-warning.json" ] \
  && [ "$(cat "$NOTE")" = "could not start: it uses Valve Anti-Cheat (VAC), and the warning about that was not answered" ] \
  && ok "no answer: not started, and the player is told why" || bad "rc=$RC note=$(cat "$NOTE") err=$ERR"
again; says start; direct "${AENV[@]}" -- run 5550; wait
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(agreed)" = vac ] && ok "Start anyway: it starts, and that is kept" || bad "rc=$RC kept=$(agreed) err=$ERR"
rm "$T/store/5550"
again; direct "${AENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/ask" ] && ! grep -q "store did not say" <<<"$ERR" \
  && ok "the next start goes straight in, the store not asked again for the same build" || bad "rc=$RC err=$ERR"

# An update brings another one, deep in the folder as Unreal games ship it, in any case.
build_is 3; store_says 5550 8; mkdir -p "$B/Proj/Binaries/Win64/battleye"
again; says stop; direct "${AENV[@]}" -- run 5550; wait
[ "$RC" = 1 ] && [ "$(asked)" = "5550|Built Game|Valve Anti-Cheat (VAC)+BattlEye" ] && [ "$(agreed)" = vac ] \
  && ok "an update that adds BattlEye: asked again, what was agreed to before kept" || bad "rc=$RC asked=$(asked) kept=$(agreed) err=$ERR"
again; says start; direct "${AENV[@]}" -- run 5550; wait
again; direct "${AENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/ask" ] && [ "$(agreed)" = "vac battleye" ] && ok "agreed to: both kept, not asked again" || bad "rc=$RC kept=$(agreed) err=$ERR"
rm -r "$B/Proj"; build_is 4; store_says 5550
again; direct "${AENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ ! -e "$T/ask" ] && [ "$(agreed)" = "vac battleye" ] && ok "an update that drops them: not asked" || bad "rc=$RC kept=$(agreed) err=$ERR"

# With no network the files still say it, and VAC is asked about once the store answers.
rm -f "$GAMES" "$T/store/5550"; build_is 5
again; direct "${AENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/ask" ] && grep -q "Steam's store did not say whether it uses VAC" <<<"$ERR" \
  && ok "the store out of reach: the game starts, and that is said" || bad "rc=$RC err=$ERR"
store_says 5550 8
again; says stop; direct "${AENV[@]}" -- run 5550; wait
[ "$RC" = 1 ] && [ "$(asked)" = "5550|Built Game|Valve Anti-Cheat (VAC)" ] && ok "asked at the next start, when it answers" || bad "rc=$RC asked=$(asked) err=$ERR"
rm "$T/store/5550"; build_is 6; : >"$B/start_protected_game.exe"
again; says stop; direct "${AENV[@]}" -- run 5550; wait
[ "$RC" = 1 ] && [ "$(asked)" = "5550|Built Game|Easy Anti-Cheat" ] && ok "Easy Anti-Cheat's launcher in its files: asked with no network" || bad "rc=$RC asked=$(asked) err=$ERR"

# Its shaders are not replayed before the answer, and a game whose Steam calls go nowhere is not asked about.
printf '#!/bin/sh\necho replay >>"%s"\n' "$T/ac.replay" >"$T/ac-replay"; chmod +x "$T/ac-replay"
again; says stop; direct "${AENV[@]}" RETROFORGE_SHADER_REPLAY_CLI="$T/ac-replay" -- launch steam://rungameid/5550; wait
[ "$RC" = 1 ] && [ ! -e "$T/ac.replay" ] && [ ! -e "$T/built.args" ] && [ -f "$T/ask/asked" ] && ok "launch: asked before the shaders are replayed" || bad "rc=$RC replay=$(cat "$T/ac.replay" 2>&1) err=$ERR"
again; direct "${AENV[@]}" RETROFORGE_STEAMCLIENT_LIBS="$T/none" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/ask" ] && ok "its Steam calls not answered by steamcli: not asked" || bad "rc=$RC err=$ERR"
rm -f "$B/start_protected_game.exe" "$KEPT" "$GAMES" "$NOTE"; rm -rf "$T/ask" "$H/.steam"; cp -a "$T/dotsteam.orig" "$H/.steam"
acf "$S" 5550 Built 4; store_says 5550 2 22; reset_built

CASE="built: install scripts"
# STEAM'S INSTALL SCRIPTS: the game's scripts run once per prefix with Valve's evaluator through its
# Proton in the runtime, before Steam Cloud's sync and the game; again when they, the build, the depots or
# the language change; a failure never stops the game. The runtime's stand-in evaluator (above) keeps the
# evaluatorscript it was given, writes a log line and exits with iscript.rc.
client_cdn ""
PFX="$S/steamapps/compatdata/5550/pfx"; REC="$PFX/retroforge-install-scripts.json"
acf_scripts() {  # acf_scripts <buildid> [language]: the app manifest Steam would keep for 5550; SHARED=<depot>: it uses 228980's
  printf '"AppState"\n{\n\t"appid"\t\t"5550"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Built"\n\t"buildid"\t\t"%s"\n' "$1" \
    >"$S/steamapps/appmanifest_5550.acf"
  printf '\t"InstalledDepots"\n\t{\n\t\t"5551"\n\t\t{\n\t\t\t"manifest"\t\t"111"\n\t\t}\n\t}\n' >>"$S/steamapps/appmanifest_5550.acf"
  printf '\t"InstallScripts"\n\t{\n\t\t"5551"\t\t"extra\\\\Setup.vdf"\n\t}\n' >>"$S/steamapps/appmanifest_5550.acf"
  [ -z "${SHARED:-}" ] || printf '\t"SharedDepots"\n\t{\n\t\t"%s"\t\t"228980"\n\t}\n' "$SHARED" >>"$S/steamapps/appmanifest_5550.acf"
  printf '\t"UserConfig"\n\t{\n\t\t"language"\t\t"%s"\n\t}\n}\n' "${2:-german}" >>"$S/steamapps/appmanifest_5550.acf"
}
iscript_runs() { grep -c iscriptevaluator.exe "$T/entry.calls" 2>/dev/null; }
reset_iscript() { reset_built; rm -f "$T/iscript.vdf" "$T/iscript.env" "$T/iscript.cwd" "$T/iscript.pid" "$T/iscript.term"; }
reset_iscript; rm -rf "$S/steamapps/compatdata/5550"
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(iscript_runs)" = 0 ] && [ ! -e "$REC" ] && ! grep -q "install script" <<<"$ERR" \
  && ok "a game with no install scripts: no evaluator, nothing kept, nothing said" || bad "rc=$RC calls=$(cat "$T/entry.calls") err=$ERR"
# Its scripts: a registry key with braces and backslashes in its quoted name, one a shared runtime's
# depot puts in _CommonRedist, one the app manifest lists (Steam's InstallScripts, any section name),
# one found by its name whose section is not InstallScript, and one where none is looked for.
mkdir -p "$B/_CommonRedist/vcredist/2019" "$B/extra" "$B/data"
cat >"$B/installscript.vdf" <<'VDF'
"InstallScript"
{
	"Registry"
	{
		"HKEY_LOCAL_MACHINE\\Software\\Test\\{1234-ABCD}"
		{
			"string"
			{
				"Path"		"%INSTALLDIR%\\bin\\"
			}
		}
	}
}
VDF
cat >"$B/_CommonRedist/vcredist/2019/installscript.vdf" <<'VDF'
"InstallScript"
{
	"Run Process"
	{
		"VC 2019"
		{
			"HasRunKey"		"HKEY_LOCAL_MACHINE\\Software\\Valve\\Steam\\Apps\\CommonRedist\\vcredist\\2019"
			"process 1"		"%INSTALLDIR%\\_CommonRedist\\vcredist\\2019\\VC_redist.x64.exe"
			"command 1"		"/q /norestart"
		}
	}
}
VDF
printf '"Setup"\n{\n\t"Registry"\n\t{\n\t\t"HKEY_CURRENT_USER\\\\Software\\\\Extra"\n\t\t{\n\t\t}\n\t}\n}\n' >"$B/extra/Setup.vdf"
printf '"Other"\n{\n\t"x"\t\t"y"\n}\n' >"$B/Other_install.vdf"
cp "$B/installscript.vdf" "$B/data/installscript.vdf"
printf '{"account_name": "player", "steam_id": 76561198000000001, "refresh_token": "SECRET"}\n' >"$H/.config/steamcli/credentials.json"
acf_scripts 100; reset_iscript; rm -rf "$S/steamapps/compatdata/5550"
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(iscript_runs)" = 1 ] && ok "its scripts: the evaluator runs, then the game" || bad "rc=$RC calls=$(cat "$T/entry.calls" 2>&1) err=$ERR"
[ "$(sed -n 2p "$T/entry.calls")" = "--verb=run -- $UP/proton run $CL/legacycompat/iscriptevaluator.exe legacycompat\\evaluatorscript_5550.vdf" ] \
  && [ "$(cat "$T/iscript.cwd")" = "$CL" ] && grep -q wineboot <<<"$(sed -n 1p "$T/entry.calls")" && grep -q waitforexitandrun <<<"$(sed -n 3p "$T/entry.calls")" \
  && ok "as Steam runs it: Valve's evaluator through the game's Proton in the runtime, from the client folder, the script beside it; after the prefix, before the game" \
  || bad "calls=$(cat "$T/entry.calls") cwd=$(cat "$T/iscript.cwd" 2>&1)"
[ "$(grep -m1 -E '^(iscript|.*cloud sync)' "$T/steamcli.calls")" = iscript ] && [ "$(grep -c 'cloud sync 5550' "$T/steamcli.calls")" = 2 ] \
  && ok "before Steam Cloud's sync" || bad "calls=$(cat "$T/steamcli.calls")"
[ "$(grep -m1 '^UMU_ID=' "$T/iscript.env" | cut -d= -f2)" = 5550 ] && [ "$(grep -m1 '^SteamAppId=' "$T/iscript.env" | cut -d= -f2)" = 5550 ] \
  && [ "$(grep -m1 '^STEAM_COMPAT_DATA_PATH=' "$T/iscript.env" | cut -d= -f2)" = "$S/steamapps/compatdata/5550" ] && [ -z "$(built_env UMU_ID)" ] \
  && ok "with the game's environment, UMU_ID kept (umu.exe, as proven) where the game's own launch drops it for steamcli" || bad "env=$(grep -E 'UMU_ID|SteamAppId' "$T/iscript.env")"
python3 - "$T/iscript.vdf" "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$B" <<'PY' && ok "one block per script, the shared runtime's first: appid, mode 1 (launch), the game's folder, the manifest's language, steamcli's SteamID, the script's section as written; no CD key" || bad "$(cat "$T/iscript.vdf")"
import sys
sys.path.insert(0, sys.argv[2])
import steam_tool
text = open(sys.argv[1]).read()
root = steam_tool.tree(text)["evaluatorscript"]
assert list(root) == ["0", "1", "2"], list(root)
for n, block in root.items():
    assert {k: v for k, v in block.items() if k != "compat_installscript"} == {
        "appid": "5550", "mode": "1", "install_path": sys.argv[3], "language": "german", "steamid": "76561198000000001"}, block
assert list(root["0"]["compat_installscript"]) == ["Run Process"], root["0"]
assert root["0"]["compat_installscript"]["Run Process"]["VC 2019"]["command 1"] == "/q /norestart"
assert root["1"]["compat_installscript"] == {"Registry": {"HKEY_CURRENT_USER\\Software\\Extra": {}}}, root["1"]
reg = root["2"]["compat_installscript"]["Registry"]
assert reg == {"HKEY_LOCAL_MACHINE\\Software\\Test\\{1234-ABCD}": {"string": {"Path": "%INSTALLDIR%\\bin\\"}}}, reg
assert '"HKEY_LOCAL_MACHINE\\\\Software\\\\Test\\\\{1234-ABCD}"' in text and "SECRET" not in text and "legacycdkey" not in text
PY
python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); i = d["inputs"]
assert (d["result"], d["tries"]) == ("ok", 1), d
assert sorted(i["scripts"]) == ["_CommonRedist/vcredist/2019/installscript.vdf", "extra/Setup.vdf", "installscript.vdf"], i
assert (i["build"], i["depots"], i["language"]) == ("100", {"5551": "111"}, "german"), i' "$REC" \
  && ok "kept in the prefix: each script's sha256, the build, the depots, the language, the result" || bad "$(cat "$REC" 2>&1)"
grep -q "app 5550: running its install scripts with Valve's evaluator (first in this prefix): _CommonRedist/vcredist/2019/installscript.vdf, extra/Setup.vdf, installscript.vdf" <<<"$ERR" \
  && grep -q "app 5550: evaluator: Running install script for AppID 5550" <<<"$ERR" && grep -q "app 5550: its install scripts ran ([0-9]* s): done" <<<"$ERR" \
  && grep -q "Running install script for AppID 5550" "$CL/installscriptevalutor_log.txt" \
  && ok "said, with the evaluator's own log (kept in the client folder, its lines in the journal)" || bad "err=$ERR"
reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(iscript_runs)" = 0 ] && ! grep -q "install scripts" <<<"$ERR" \
  && ok "once per prefix: not again at the next launch" || bad "rc=$RC calls=$(cat "$T/entry.calls") err=$ERR"
# The program a script runs comes later (Mirage: Ubisoft Connect's installer, from a shared depot): the
# evaluator skipped it, so the scripts run again once it is there.
: >"$B/_CommonRedist/vcredist/2019/vc_redist.x64.exe"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "(changed: programs)" <<<"$ERR" \
  && python3 -c 'import json, sys; assert json.load(open(sys.argv[1]))["inputs"]["programs"] == ["_CommonRedist/vcredist/2019/VC_redist.x64.exe"]' "$REC" \
  && ok "a program a script names, there now (in any case): run again" || bad "err=$ERR $(cat "$REC")"
printf '"InstallScript"\n{\n\t"Registry"\n\t{\n\t}\n}\n' >"$B/installscript.vdf"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "running its install scripts with Valve's evaluator (changed: scripts)" <<<"$ERR" \
  && ok "a script changed: run again" || bad "calls=$(cat "$T/entry.calls") err=$ERR"
acf_scripts 101; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "(changed: build)" <<<"$ERR" && ok "the game's build changed: run again" || bad "err=$ERR"
acf_scripts 101 french; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "(changed: language)" <<<"$ERR" && grep -q '"language"		"french"' "$T/iscript.vdf" \
  && ok "its language changed: run again, in that language" || bad "err=$ERR"
rm -f "$B/extra/Setup.vdf"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && python3 -c 'import json, sys; assert sorted(json.load(open(sys.argv[1]))["inputs"]["scripts"]) == ["_CommonRedist/vcredist/2019/installscript.vdf", "installscript.vdf"]' "$REC" \
  && ok "a script the manifest lists that is not there: left out, and the set changed" || bad "$(cat "$REC") err=$ERR"
rm -rf "$PFX"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "wineboot" "$T/entry.calls" && grep -q "(first in this prefix)" <<<"$ERR" \
  && ok "a new prefix: run again" || bad "calls=$(cat "$T/entry.calls") err=$ERR"
# A failure: the game still starts; tried again at the next launches, three times in all.
echo 1 >"$T/iscript.rc"; acf_scripts 102; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && grep -q "its install scripts ran ([0-9]* s): failed (exit 1); the game starts anyway" <<<"$ERR" \
  && python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); assert (d["result"], d["tries"]) == ("exit 1", 1), d' "$REC" \
  && ok "the evaluator failing: said, the game starts anyway" || bad "rc=$RC err=$ERR $(cat "$REC")"
tries=""; said=""
for _ in 1 2 3; do
  reset_iscript; direct "${SAPI[@]}" -- run 5550; tries="$tries$(iscript_runs)"; [ -f "$T/built.args" ] || tries="${tries}x"
  said="$said$(grep -o "(try [0-9] of 3, the last: exit 1)" <<<"$ERR")"
done
[ "$tries" = 110 ] && [ "$said" = "(try 2 of 3, the last: exit 1)(try 3 of 3, the last: exit 1)" ] \
  && ok "tried again at the next two launches, then not (three in all); the game started each time" || bad "runs=$tries said=$said err=$ERR"
rm -f "$T/iscript.rc"; acf_scripts 103; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "): done" <<<"$ERR" && ok "something changed after: run again" || bad "err=$ERR"
# No end: stopped after RETROFORGE_STEAM_ISCRIPT_WAIT s, and the game starts.
: >"$T/iscript.sleep"; acf_scripts 104; reset_iscript
direct "${SAPI[@]}" RETROFORGE_STEAM_ISCRIPT_WAIT=1 -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ -e "$T/iscript.term" ] && grep -q "failed (no end in 1 s); the game starts anyway" <<<"$ERR" \
  && ! kill -0 "$(cat "$T/iscript.pid")" 2>/dev/null && ok "an evaluator with no end: stopped after the wait, said, the game starts" || bad "rc=$RC err=$ERR"
# The launch ended (OGUI's TERM) while the scripts run: the evaluator ended too, no game, ~/.steam put back.
acf_scripts 105; reset_iscript; was=$(dotsteam)
"${DENV[@]}" "${SAPI[@]}" python3 "$DIRECT" run 5550 2>"$T/err" & LAUNCH=$!
for _ in $(seq 100); do [ -s "$T/iscript.pid" ] && break; sleep 0.1; done
sleep 0.3; kill -TERM "$LAUNCH"; wait "$LAUNCH"; RC=$?; ERR="$(cat "$T/err")"
[ "$RC" = 1 ] && [ ! -f "$T/built.args" ] && [ -e "$T/iscript.term" ] && grep -q "the launch was ended while its install scripts ran: the game is not started" <<<"$ERR" \
  && [ "$(dotsteam)" = "$was" ] && ok "the launch ended meanwhile: the evaluator ended too, no game, ~/.steam as it was" || bad "rc=$RC err=$ERR"
rm -f "$T/iscript.sleep"
# Valve's DLLs fetched before the evaluator was: the game's Steam calls still answered offline, the scripts
# wait for a launch that can fetch it.
rm -f "$CL/legacycompat/iscriptevaluator.exe" "$CL/legacycompat/SteamService.exe"; mv "$CDN" "$CDN.off"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && grep -q "game run 5550" "$T/steamcli.calls" && [ "$(iscript_runs)" = 0 ] \
  && grep -q "Steam's client DLLs not fetched (.*): its install scripts are not run" <<<"$ERR" \
  && ok "the evaluator not there and not fetchable: the game starts (its Steam calls answered), its scripts not run, said" || bad "rc=$RC err=$ERR"
mv "$CDN.off" "$CDN"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && [ -f "$CL/legacycompat/SteamService.exe" ] && ok "fetched at the next launch, and run" || bad "err=$ERR"
# No SteamID known: none given.
: >"$H/.config/steamcli/credentials.json"; acf_scripts 106; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && ! grep -q steamid "$T/iscript.vdf" && ok "no SteamID in steamcli's login: none given" || bad "$(cat "$T/iscript.vdf")"
# Shared installs (SharedDepots): a depot of the Steamworks Common Redistributables (228980) is installed
# once in that app's folder, Steamworks Shared, and its script is named in that app's own record
# (InstallScripts). It runs first, as 228980's, in that folder (its %INSTALLDIR%). A depot of it the game
# doesn't use isn't run.
SW="$S/steamapps/common/Steamworks Shared"; mkdir -p "$SW/_CommonRedist/DirectX/Jun2010" "$SW/_CommonRedist/Other"
cat >"$SW/_CommonRedist/DirectX/Jun2010/installscript.vdf" <<'VDF'
"InstallScript"
{
	"Run Process"
	{
		"DirectX"
		{
			"HasRunKey"		"HKEY_LOCAL_MACHINE\\Software\\Valve\\Steam\\Apps\\CommonRedist\\DirectX\\Jun2010"
			"process 1"		"%INSTALLDIR%\\_CommonRedist\\DirectX\\Jun2010\\DXSETUP.exe"
			"command 1"		"/silent"
		}
	}
}
VDF
printf '"InstallScript"\n{\n\t"Registry"\n\t{\n\t\t"HKEY_CURRENT_USER\\\\Software\\\\NotUsed"\n\t\t{\n\t\t}\n\t}\n}\n' >"$SW/_CommonRedist/Other/installscript.vdf"
printf '"AppState"\n{\n\t"appid"\t\t"228980"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Steamworks Shared"\n\t"InstallScripts"\n\t{\n\t\t"228990"\t\t"_CommonRedist\\\\DirectX\\\\Jun2010\\\\installscript.vdf"\n\t\t"228999"\t\t"_CommonRedist\\\\Other\\\\installscript.vdf"\n\t}\n}\n' \
  >"$S/steamapps/appmanifest_228980.acf"
SHARED=228990 acf_scripts 107; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(iscript_runs)" = 1 ] \
  && grep -q "running its install scripts with Valve's evaluator (changed: build, shared, shared_scripts): Steamworks Shared/_CommonRedist/DirectX/Jun2010/installscript.vdf, _CommonRedist/vcredist/2019/installscript.vdf, installscript.vdf" <<<"$ERR" \
  && ok "a shared install the game uses: its script runs too, first; said under its folder's name" || bad "rc=$RC err=$ERR"
python3 - "$T/iscript.vdf" "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$B" "$SW" <<'PY' && ok "its block: app 228980, its folder (Steamworks Shared), the game's language; the game's own after it; the depot the game doesn't use left out" || bad "$(cat "$T/iscript.vdf")"
import sys
sys.path.insert(0, sys.argv[2])
import steam_tool
text = open(sys.argv[1]).read()
root = steam_tool.tree(text)["evaluatorscript"]
assert list(root) == ["0", "1", "2"], list(root)
keys = lambda b: {k: v for k, v in b.items() if k != "compat_installscript"}
assert keys(root["0"]) == {"appid": "228980", "mode": "1", "install_path": sys.argv[4], "language": "german"}, root["0"]
assert root["0"]["compat_installscript"]["Run Process"]["DirectX"]["command 1"] == "/silent", root["0"]
for n in ("1", "2"):
    assert keys(root[n]) == {"appid": "5550", "mode": "1", "install_path": sys.argv[3], "language": "german"}, root[n]
assert "NotUsed" not in text
PY
python3 -c 'import json, sys; i = json.load(open(sys.argv[1]))["inputs"]
assert list(i["shared_scripts"]) == ["Steamworks Shared/_CommonRedist/DirectX/Jun2010/installscript.vdf"], i
assert i["shared"] == {"228990": "228980"} and sorted(i["scripts"]) == ["_CommonRedist/vcredist/2019/installscript.vdf", "installscript.vdf"], i' "$REC" \
  && ok "kept: its sha256, apart from the game's own scripts" || bad "$(cat "$REC")"
reset_iscript; direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 0 ] && ok "once: not again at the next launch" || bad "err=$ERR"
: >"$SW/_CommonRedist/DirectX/Jun2010/DXSETUP.exe"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$(iscript_runs)" = 1 ] && grep -q "(changed: programs)" <<<"$ERR" \
  && python3 -c 'import json, sys; p = json.load(open(sys.argv[1]))["inputs"]["programs"]; assert "Steamworks Shared/_CommonRedist/DirectX/Jun2010/DXSETUP.exe" in p, p' "$REC" \
  && ok "its installer there now (in the shared folder): run again" || bad "err=$ERR $(cat "$REC")"
rm -f "$S/steamapps/appmanifest_228980.acf"; reset_iscript
direct "${SAPI[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(iscript_runs)" = 1 ] && grep -q "(changed: programs, shared_scripts)" <<<"$ERR" && ! grep -q '"228980"' "$T/iscript.vdf" \
  && ok "the shared app's record gone (not installed): only the game's own, the change seen" || bad "err=$ERR"
rm -rf "$SW"
rm -rf "$B/installscript.vdf" "$B/_CommonRedist" "$B/extra" "$B/data" "$B/Other_install.vdf" "$S/steamapps/compatdata/5550"
acf "$S" 5550 Built 4; rm -rf "$H/.steam"; cp -a "$T/dotsteam.orig" "$H/.steam"

CASE="built: linux"
# A Linux build (STEAM'S BUILD): its entry's program under Valve's FEX tool in the x86 guest, no Proton
# nor runtime; FEX's per-game folder with the tool's config; the guest held; Steam Cloud's Linux saves.
FT="$S/steamapps/common/FEX-Emu"; GD="$T/guest"
mkdir -p "$FT/usr/bin" "$GD/root/usr/bin"; : >"$GD/root/usr/bin/bash"
printf '{"Config": {"RootFS": "@FEX_ROOTFS_PATH@/", "ThunkHostLibs": "@FEX_COMPAT_TOOL@/usr/lib"}}' >"$FT/ConfigTemplate.json"
cat >"$FT/usr/bin/FEX" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$T/linux.args"; pwd >"$T/linux.cwd"; env >"$T/linux.env"
EOF
cat >"$T/guest-helper" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$T/guest.calls"
EOF
printf '#!/bin/sh\nexit 0\n' >"$B/bin/Game.sh"; chmod +x "$FT/usr/bin/FEX" "$T/guest-helper" "$B/bin/Game.sh"
LENV=("${BENV[@]}" RETROFORGE_STEAM_X86_GUEST_DIR="$GD" RETROFORGE_STEAM_X86_GUEST_HELPER="$T/guest-helper")
# A LINUX BUILD'S PADS: InputPlumber's Elite 2 pad (the Air X's capabilities), a keyboard (not a pad), a
# pad with its D-pad as buttons (no hat, BTN_DPAD_*), and InputPlumber's DualSense Edge as hid-playstation
# makes it (its pad node; the motion sensors node beside it is no pad): event*/device as sysfs has them.
SI="$T/sys-input"
sysdev() {  # $1 event, $2 bus vendor product version, $3 name, $4 key mask, $5 abs mask
  local d="$SI/$1/device"; mkdir -p "$d/id" "$d/capabilities"; set -- "$1" $2 "$3" "$4" "$5"
  echo "$2" >"$d/id/bustype"; echo "$3" >"$d/id/vendor"; echo "$4" >"$d/id/product"; echo "$5" >"$d/id/version"
  echo "$6" >"$d/name"; echo "$7" >"$d/capabilities/key"; echo "$8" >"$d/capabilities/abs"
}
sysdev event7 "0003 045e 0b00 0001" "Microsoft X-Box One Elite 2 pad" "ff 0 0 0 0 0 0 7cdb000000000000 0 8000000000 0 0" 3003f
sysdev event9 "0006 dead beef 0001" "InputPlumber Keyboard" "ffffffff 0 0 fffffffffffffffe" 0
sysdev event5 "0003 1234 5678 0100" "Buttons, Pad" "0 0 0 f00000000 0 0 0 7cdb000000000000 0 0 0 0" 3f
sysdev event11 "0003 054c 0df2 0100" "Sony Interactive Entertainment DualSense Edge Wireless Controller" "7fdb000000000000 0 0 0 0" 3003f
sysdev event12 "0003 054c 0df2 0100" "Sony Interactive Entertainment DualSense Edge Wireless Controller Motion Sensors" 0 3f
LENV+=(RETROFORGE_SYS_INPUT="$SI")
reset_built; rm -f "$T/guest.calls"
direct "${LENV[@]}" -- built 5550 linux
direct "${LENV[@]}" -- run 5550
lenv() { grep -m1 "^$1=" "$T/linux.env" | cut -d= -f2-; }
FXD="$S/steamapps/compatdata/5550/fex-emu"
[ "$RC" = 0 ] && [ "$(cat "$T/linux.args" 2>&1)" = "$(printf '%s\n' "$GD/root/usr/bin/bash" "$B/bin/Game.sh")" ] && [ ! -e "$T/entry.calls" ] \
  && ok "the Linux entry's program (a script: through the guest's own bash) under the FEX tool, no runtime or Proton" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) entry=$(cat "$T/entry.calls" 2>&1) err=$ERR"
pads=$(sed 's/^SDL_GAMECONTROLLERCONFIG=//' "$T/linux.env")  # one mapping a line, env's dump of the value
grep -qx "030000005e040000000b000001000000,Microsoft X-Box One Elite 2 pad,a:b0,b:b1,back:b6,dpdown:h0.4,dpleft:h0.8,dpright:h0.2,dpup:h0.1,guide:b8,leftshoulder:b4,leftstick:b9,lefttrigger:a2,leftx:a0,lefty:a1,rightshoulder:b5,rightstick:b10,righttrigger:a5,rightx:a3,righty:a4,start:b7,x:b2,y:b3," <<<"$pads" \
  && ok "an SDL mapping for InputPlumber's Elite 2 pad, as SDL numbers its buttons and axes (old SDLs know only the 360 pad)" || bad "pads=$pads"
grep -qx "03000000341200007856000000010000,Buttons  Pad,a:b0,b:b1,back:b6,dpdown:b12,dpleft:b13,dpright:b14,dpup:b11,guide:b8,leftshoulder:b4,leftstick:b9,lefttrigger:a2,leftx:a0,lefty:a1,rightshoulder:b5,rightstick:b10,righttrigger:a5,rightx:a3,righty:a4,start:b7,x:b2,y:b3," <<<"$pads" \
  && ok "a pad with no hat: its D-pad buttons (numbered after the face buttons, as SDL does); a comma in its name dropped" || bad "pads=$pads"
grep -qx "030000004c050000f20d000000010000,Sony Interactive Entertainment DualSense Edge Wireless Controller,a:b0,b:b1,back:b8,dpdown:h0.4,dpleft:h0.8,dpright:h0.2,dpup:h0.1,guide:b10,leftshoulder:b4,leftstick:b11,lefttrigger:a2,leftx:a0,lefty:a1,rightshoulder:b5,rightstick:b12,righttrigger:a5,rightx:a3,righty:a4,start:b9,x:b3,y:b2," <<<"$pads" \
  && ok "InputPlumber's DualSense Edge: X on Square (BTN_WEST) and Y on Triangle (BTN_NORTH), as SDL maps a Sony pad; L2/R2 buttons counted" || bad "pads=$pads"
! grep -q "Motion Sensors" <<<"$pads" && ok "the DualSense's motion sensors node gets no mapping" || bad "pads=$pads"
! grep -q "Keyboard" <<<"$pads" && ok "a keyboard gets no mapping" || bad "pads=$pads"
[ "$(lenv SDL_AUDIODRIVER)" = pulseaudio ] && ok "SDL's audio driver one name every SDL2 knows (Braid's 2015 SDL failed the list: silent)" || bad "audio=$(lenv SDL_AUDIODRIVER)"
[ "$(lenv SDL_AUDIO_DRIVER)" = pulseaudio ] && ok "SDL3's too, pulseaudio (its PipeWire driver from the x86 guest had its stream refused: Terraria silent)" || bad "audio3=$(lenv SDL_AUDIO_DRIVER)"
[ "$(cat "$T/linux.cwd")" = "$B" ] && ok "an entry that names no working folder runs from the game's folder, as Steam starts it (not bin/)" || bad "cwd=$(cat "$T/linux.cwd" 2>&1)"
# A Linux build's names are exact (the kernel starts it; Steam would fail on a wrong case too).
mv "$B/bin/Game.sh" "$B/bin/game.sh"; reset_built; rm -f "$T/linux.args"
direct "${LENV[@]}" -- run 5550
[ ! -e "$T/linux.args" ] && grep -q "its program bin/Game.sh is not in" <<<"$ERR" \
  && ok "a Linux entry's program in another case: not found (only a Windows build's case is Windows')" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
mv "$B/bin/game.sh" "$B/bin/Game.sh"; reset_built
# With Steam's scout runtime installed (SCOUT): through its run.sh (the guest's bash runs it), which then
# execs the game; without it, the game alone, said in the log.
direct "${LENV[@]}" -- run 5550
grep -q "without Steam's scout runtime (app 1070560 is not installed)" <<<"$ERR" \
  && ok "no scout runtime: the build runs without it, and the log says so" || bad "err=$ERR"
SRT="$S/steamapps/common/SteamLinuxRuntime/steam-runtime"; mkdir -p "$SRT"; printf '#!/bin/bash\nexec "$@"\n' >"$SRT/run.sh"
rm -f "$T/linux.args"; direct "${LENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ "$(cat "$T/linux.args" 2>&1)" = "$(printf '%s\n' "$GD/root/usr/bin/bash" "$SRT/run.sh" "$GD/root/usr/bin/bash" "$B/bin/Game.sh")" ] \
  && grep -q "in Steam's scout runtime" <<<"$ERR" \
  && ok "scout installed: FEX, the guest's bash on its run.sh, then the game (a script: through the bash)" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
rm -rf "$S/steamapps/common/SteamLinuxRuntime"; reset_built
# A Unity build (its _Data folder beside its program) starts in a window of the screen's size (A LINUX
# UNITY GAME'S WINDOW); any other, or one whose screen's size is not known, as its entry says.
UX="$T/unity-xwayland.json"; echo '{"display": ":1", "id": 1, "width": 1920, "height": 1080}' >"$UX"
UENV=("${LENV[@]}" DISPLAY=:1 RETROFORGE_STEAM_XWAYLAND="$UX" RETROFORGE_STEAM_DETACH=true)
UGAME=("$GD/root/usr/bin/bash" "$B/bin/Game.sh")
ulaunch() { reset_built; rm -f "$T/linux.args"; direct "$@" -- run 5550; }
started() { [ "$RC" = 0 ] && [ "$(cat "$T/linux.args" 2>&1)" = "$(printf '%s\n' "${UGAME[@]}" "$@")" ]; }
ulaunch "${UENV[@]}"
started && ! grep -q "Linux Unity game" <<<"$ERR" && ok "not a Unity build: no window options" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
for data in globalgamemanagers mainData data.unity3d; do
  mkdir -p "$B/bin/Game_Data"; : >"$B/bin/Game_Data/$data"; ulaunch "${UENV[@]}"
  started -screen-fullscreen 0 -screen-width 1920 -screen-height 1080 && grep -q "app 5550 is a Linux Unity game: started in a 1920x1080 window" <<<"$ERR" \
    && ok "a Unity build ($data): in a window of the screen's size" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
  rm -r "$B/bin/Game_Data"
done
mkdir -p "$B/bin/Game_Data"; : >"$B/bin/Game_Data/globalgamemanagers"
direct "${UENV[@]}" -- game 5550 set resolution 1280x720; ulaunch "${UENV[@]}"
started -screen-fullscreen 0 -screen-width 1280 -screen-height 720 && ok "with a resolution in Game settings: a window of that size" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
direct "${UENV[@]}" -- game 5550 set resolution default
echo '{"display": ":0", "id": 0, "width": 1920, "height": 1080}' >"$UX"; ulaunch "${UENV[@]}"
started && ok "not one of gamescope's X servers: no window options, the game starts" || bad "rc=$RC args=$(cat "$T/linux.args" 2>&1) err=$ERR"
echo '{"display": ":1", "id": 1, "width": 1920, "height": 1080}' >"$UX"
python3 - "$DIRECT" <<'PY' && ok "a launch entry with window options of its own keeps them" || bad "the entry's own window options"
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("direct", sys.argv[1])
direct = importlib.util.module_from_spec(importlib.util.spec_from_loader("direct", loader)); loader.exec_module(direct)
direct.screen_size = lambda display: (1920, 1080)
assert direct.unity_window(1, ["-nolog"]) == ["-screen-fullscreen", "0", "-screen-width", "1920", "-screen-height", "1080"]
for own in (["-screen-fullscreen", "1"], ["-screen-width", "800"], ["-window-mode", "exclusive"], ["-popupwindow"], ["-batchmode"]):
    assert direct.unity_window(1, own) == [], own
PY
rm -r "$B/bin/Game_Data"; reset_built
# A program that starts another in the background and exits (Braid's launcher): the launch waits for
# the last of them, then syncs Steam Cloud's saves; the guest is held until then (A LINUX BUILD'S PROCESSES).
cp "$FT/usr/bin/FEX" "$T/FEX.orig"
cat >"$FT/usr/bin/FEX" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$T/linux.args"
( exec >/dev/null 2>&1; sleep 1.5; echo "orphan done" >>"$T/steamcli.calls" ) &
echo "program done" >>"$T/steamcli.calls"
EOF
direct "${LENV[@]}" -- run 5550
[ "$RC" = 0 ] && grep -E "program done|orphan done|cloud sync 5550" "$T/steamcli.calls" | tr '\n' '|' \
  | grep -q "cloud sync 5550[^|]*|program done|orphan done|[^|]*cloud sync 5550" \
  && grep -q "its program ended; 1 of its processes still run, waited for" <<<"$ERR" \
  && ok "a program that leaves a process and exits: the launch waits for it, then the saves go up" || bad "rc=$RC calls=$(cat "$T/steamcli.calls") err=$ERR"
cp "$T/FEX.orig" "$FT/usr/bin/FEX"; reset_built
direct "${LENV[@]}" -- run 5550
[ "$(lenv FEX_ROOTFS)" = "$GD/root" ] && [ "$(lenv FEX_APP_CONFIG_LOCATION)" = "$FXD/" ] && [ "$(lenv FEX_APP_DATA_LOCATION)" = "$FXD/" ] && [ "$(lenv FEX_PORTABLE)" = 1 ] \
  && ok "FEX's root is the guest; its config and data the game's FEX folder, as Valve's tool has them" || bad "$(grep FEX "$T/linux.env")"
[ "$(cat "$FXD/Config.json" 2>&1)" = "{\"Config\": {\"RootFS\": \"$GD/root/\", \"ThunkHostLibs\": \"$FT/usr/lib\"}}" ] \
  && ok "and its Config.json from the tool's template" || bad "$(cat "$FXD/Config.json" 2>&1)"
[ "$(lenv FEX_TSOENABLED)" = 0 ] && ok "FEX TSO as Valve's Frame test runs it (steamcli's frame_tso: off)" || bad "tso=$(lenv FEX_TSOENABLED)"
grep -q "^start [0-9]*$" "$T/guest.calls" && ok "the guest mounted and held for the game" || bad "guest=$(cat "$T/guest.calls" 2>&1)"
[ "$(grep -c 'cloud sync 5550 --os linux' "$T/steamcli.calls")" = 2 ] && ok "Steam Cloud's Linux saves, before and after" || bad "calls=$(cat "$T/steamcli.calls")"
direct "${LENV[@]}" -- game 5550
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); t = d["tool"]; assert d["tso_hint"] == "0", d; assert (t["build"], t["builds"]) == ("linux", ["linux", "windows"]), t; assert [e["description"] for e in d["launch"]] == ["Linux"], d' "$OUT" \
  && ok "game: its Linux build, both offered, its Linux entries, Valve's TSO hint" || bad "out=$OUT err=$ERR"
# Game settings > FEX version: another branch runs that branch's copy, which retroforge-steam-fex gives
# (path BRANCH --install); a copy it cannot give refuses the launch, saying why.
sed 's/linux.args/linux-beta.args/' "$FT/usr/bin/FEX" >"$T/FEX-beta"; chmod +x "$T/FEX-beta"
cat >"$T/fex-cli" <<EOF
#!/bin/sh
echo "\$*" >>"$T/fex-cli.calls"
[ -e "$T/fex-cli.fail" ] && { echo "retroforge-steam-fex: steamcli is not signed in (Settings > Stores > Steam): the branch comes through it" >&2; exit 4; }
echo "$T/FEX-beta"
EOF
chmod +x "$T/fex-cli"; FENV=("${LENV[@]}" RETROFORGE_STEAM_FEX_CLI="$T/fex-cli")
direct "${FENV[@]}" -- game 5550 set fex nightly
[ "$RC" = 2 ] && ok "fex: only the tool's branches" || bad "rc=$RC"
direct "${FENV[@]}" -- game 5550 set fex beta
reset_built; : >"$T/fex-cli.calls"; : >"$T/linux-beta.args"; : >"$T/linux.args"
direct "${FENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -s "$T/linux-beta.args" ] && [ ! -s "$T/linux.args" ] && [ "$(cat "$T/fex-cli.calls")" = "path beta --install" ] \
  && ok "fex beta: the game runs beta's copy, fetched when missing" || bad "rc=$RC calls=$(cat "$T/fex-cli.calls" 2>&1) err=$ERR"
: >"$T/fex-cli.fail"; reset_built
direct "${FENV[@]}" -- run 5550
[ "$RC" != 0 ] && grep -q "its FEX version (beta) is not installed: steamcli is not signed in" <<<"$ERR" \
  && ok "a copy that cannot be fetched: refused, and it says why" || bad "rc=$RC err=$ERR"
unlink "$T/fex-cli.fail"; direct "${FENV[@]}" -- game 5550 set fex default
reset_built; : >"$T/fex-cli.calls"; : >"$T/linux.args"
direct "${FENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -s "$T/linux.args" ] && [ ! -s "$T/fex-cli.calls" ] && ok "default: the tool's own FEX, no copy asked for" || bad "rc=$RC err=$ERR"
rm "$FT/usr/bin/FEX"; reset_built
direct "${LENV[@]}" -- run 5550
[ "$RC" != 0 ] && grep -q "Valve's FEX tool, which is not installed" <<<"$ERR" && ok "no FEX tool: refused, and it says why" || bad "rc=$RC err=$ERR"
direct "${LENV[@]}" -- built 5550 windows; rm -rf "$FT"

CASE="built: branch"
# Game settings > Branch: every branch without a password, public first; the choice is what `store
# steam install` asks for (branch), "" for default (the installed one stays).
rm -f "$CACHE/5550.info.json"
direct "${BENV[@]}" -- game 5550
python3 -c 'import json, sys; t = json.loads(sys.argv[1])["tool"]; assert t["branches"] == [{"name": "public", "description": ""}, {"name": "beta", "description": "Next update"}], t; assert t["branch"] == "public", t' "$OUT" \
  && ok "the branches offered: public first, none needing a password; on public" || bad "out=$OUT err=$ERR"
direct "${BENV[@]}" -- branch 5550
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "no choice: no branch asked for" || bad "rc=$RC out=$OUT"
direct "${BENV[@]}" -- game 5550 set branch qa
[ "$RC" = 2 ] && ok "a branch needing a password is refused" || bad "rc=$RC err=$ERR"
direct "${BENV[@]}" -- game 5550 set branch beta
direct "${BENV[@]}" -- branch 5550
[ "$OUT" = beta ] && ok "beta chosen: what the install asks for" || bad "out=$OUT err=$ERR"
direct "${BENV[@]}" -- game 5550 set branch default

CASE="built: update lock"
# A background update (store steam update) holds steamcli's lock on the game: the launch stops it
# (TERM to the pid it left) and starts the game once the lock is free, holding it while the game runs.
RUN="$T/xdgrun"; mkdir -p "$RUN/retroforge"; reset_built; rm -f "$T/holder.term"
python3 - "$S/steamapps/.steamcli-5550.lock" "$RUN/retroforge/update.pid" "$T/holder.term" <<'PY' &
import fcntl, os, signal, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o644)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").write(f"{os.getpid()}\n")
signal.signal(signal.SIGTERM, lambda *_: (open(sys.argv[3], "w").close(), sys.exit(0)))
time.sleep(30)
PY
HOLDER=$!
for _ in $(seq 50); do [ -s "$RUN/retroforge/update.pid" ] && break; sleep 0.1; done
direct "${BENV[@]}" XDG_RUNTIME_DIR="$RUN" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ -e "$T/holder.term" ] && grep -q "the update is stopped" <<<"$ERR" \
  && ok "an update holding the game is stopped, then the game starts" || bad "rc=$RC term=$([ -e "$T/holder.term" ] && echo y) err=$ERR"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null
python3 - "$S/steamapps/.steamcli-5550.lock" <<'PY' && ok "the lock is let go when the game ends" || bad "the game's lock is still held"
import fcntl, os, sys
fd = os.open(sys.argv[1], os.O_RDWR)
fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
PY

CASE="built: cloud"
# A conflict asks the player (user, 2026-12-09): cloud-conflict.json, answered by the plugin's dialog.
CENV=(RETROFORGE_STEAM_ASK_DIR="$T/ask" RETROFORGE_STEAM_CONFLICT_WAIT=5)
SB="$H/.local/share/retroforge/save-backups/steam-5550"
answer_with() {  # answer_with local|remote: the plugin's answer, once the launch asks
  ( for _ in $(seq 100); do [ -f "$T/ask/cloud-conflict.json" ] && break; sleep 0.1; done
    python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); json.dump({"token": r["token"], "side": sys.argv[3]}, open(sys.argv[2], "w")); open(sys.argv[2] + ".req", "w").write(json.dumps(r))' \
      "$T/ask/cloud-conflict.json" "$T/ask/cloud-conflict.answer" "$1" ) &
}
plain_syncs() { grep 'cloud sync' "$T/steamcli.calls" | grep -vc -- '--dry-run\|--prefer'; }
mkdir -p "$T/save"; printf mine >"$T/save/slot1"; rm -rf "$SB"
reset_built; : >"$T/sc.conflict"
direct "${BENV[@]}" RETROFORGE_STEAM_CONFLICT_WAIT=1 RETROFORGE_STEAM_ASK_DIR="$T/ask" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(plain_syncs)" = 1 ] && grep -q "nothing synced" <<<"$ERR" && grep -q "no answer about the Cloud conflict" <<<"$ERR" \
  && [ ! -e "$T/ask/cloud-conflict.json" ] && [ "$(cat "$T/save/slot1")" = mine ] \
  && ok "a conflict nobody answers: the game still starts on this device's saves, nothing goes up, and that is said" || bad "rc=$RC calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
reset_built; : >"$T/sc.conflict"; answer_with remote
direct "${BENV[@]}" "${CENV[@]}" -- run 5550; wait
python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if (r["appid"], r["name"], r["local"], r["remote"], r["files"]) == (5550, "Test Game", 1000, 2000, 1) and isinstance(r["pid"], int) and r["token"].split("-")[1] == str(r["pid"]) else 1)' "$T/ask/cloud-conflict.answer.req" \
  && ok "the question names the game, both sides' newest times and the pid that waits" || bad "req=$(cat "$T/ask/cloud-conflict.answer.req")"
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(cat "$T/save/slot1")" = theirs ] && [ "$(cat "$SB"/*-this-device/saves/slot1)" = mine ] \
  && grep -q -- "cloud sync 5550 --os windows --prefer remote" "$T/steamcli.calls" && [ "$(plain_syncs)" = 2 ] && [ ! -e "$T/ask/cloud-conflict.json" ] \
  && ok "Use Cloud: the Cloud's saves come down, this device's are kept aside, and the sync after the game runs" || bad "rc=$RC save=$(cat "$T/save/slot1") calls=$(cat "$T/steamcli.calls") err=$ERR"
rm -rf "$SB" "$T/ask"; printf mine >"$T/save/slot1"; reset_built; : >"$T/sc.conflict"; answer_with local
direct "${BENV[@]}" "${CENV[@]}" -- run 5550; wait
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ "$(cat "$T/save/slot1")" = mine ] && [ "$(cat "$SB"/*-cloud/saves/slot1)" = theirs ] \
  && [ "$(cat "$SB"/*-this-device/saves/slot1)" = mine ] && [ "$(plain_syncs)" = 3 ] \
  && ok "Use this device: the Cloud's copy is kept aside, this device's goes back and up" || bad "rc=$RC save=$(cat "$T/save/slot1") calls=$(cat "$T/steamcli.calls") err=$ERR"
rm -rf "$SB" "$T/ask" "$T/save"
rm -f "$T/sc.conflict" "$H/.config/steamcli/credentials.json"; reset_built
direct "${BENV[@]}" -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/steamcli.calls" ] && grep -q "steamcli is not signed in" <<<"$ERR" \
  && ok "steamcli not signed in: the game starts, no sync" || bad "rc=$RC calls=$(cat "$T/steamcli.calls" 2>&1)"
: >"$H/.config/steamcli/credentials.json"
# A fresh card's clock is wrong until timesyncd has synced it: Steam's TLS refuses it (Retroid Pocket
# Duo, 2026-12-08), so the sync waits for it, and gives up after RETROFORGE_CLOCK_WAIT s.
mkdir -p "$T/timesync"; reset_built
direct "${BENV[@]}" RETROFORGE_TIMESYNC_DIR="$T/timesync" RETROFORGE_CLOCK_WAIT=1 -- run 5550
[ "$RC" = 0 ] && [ -f "$T/built.args" ] && [ ! -e "$T/steamcli.calls" ] && grep -q "the clock is not set yet" <<<"$ERR" \
  && ok "the clock not synced: the game starts, no sync" || bad "rc=$RC calls=$(cat "$T/steamcli.calls" 2>&1) err=$ERR"
: >"$T/timesync/synchronized"; reset_built
direct "${BENV[@]}" RETROFORGE_TIMESYNC_DIR="$T/timesync" -- run 5550
[ "$RC" = 0 ] && [ "$(grep -c 'cloud sync' "$T/steamcli.calls")" = 2 ] \
  && ok "the clock synced: the sync runs before and after" || bad "rc=$RC calls=$(cat "$T/steamcli.calls" 2>&1)"

CASE="built: refused"
reset_built; rm -f "$CACHE/5550.info.json"; : >"$T/sc.nolaunch"
direct "${BENV[@]}" -- check 5550
[ "$RC" = 1 ] && grep -q "app 5550 cannot start: no Windows launch entry is known" <<<"$ERR" \
  && ok "no launch entry from steamcli nor an app cache: refused, saying why" || bad "rc=$RC err=$ERR"
rm -f "$T/sc.nolaunch"
direct "${BENV[@]}" RETROFORGE_STEAM_COMPAT_TOOLS=/nonexistent -- check 5550
[ "$RC" = 1 ] && grep -q "Proton is not installed. Download it in Apps > Proton" <<<"$ERR" && ok "no Proton: refused" || bad "rc=$RC err=$ERR"
# The player is told why: check asks only, a launch (OGUI's) leaves the line library_steam.gd shows.
NOTE="$H/.local/share/retroforge/stores/notices-steam"; mkdir -p "${NOTE%/*}"; : >"$NOTE"
direct "${BENV[@]}" RETROFORGE_STEAM_COMPAT_TOOLS=/nonexistent -- check 5550
[ ! -s "$NOTE" ] && ok "check leaves the player no notice" || bad "note=$(cat "$NOTE")"
reset_built; direct "${BENV[@]}" RETROFORGE_STEAM_COMPAT_TOOLS=/nonexistent -- launch steam://rungameid/5550
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && [ "$(cat "$NOTE" 2>&1)" = "could not start: Proton is not installed. Download it in Apps > Proton" ] \
  && ok "launch: exit 1, nothing started, and why in notices-steam for the player" || bad "rc=$RC note=$(cat "$NOTE" 2>&1) err=$ERR"
: >"$NOTE"
# A card from a device with the other kind of CPU: steam-compat-tools' status names that one's Proton.
printf '#!/bin/sh\necho "{\\"path\\": null, \\"run\\": \\"%s\\"}"\n' "$UP" >"$T/compat-moved"; chmod +x "$T/compat-moved"
reset_built; direct "${BENV[@]}" RETROFORGE_STEAM_COMPAT_TOOLS="$T/compat-moved" -- launch steam://rungameid/5550
[ "$RC" = 0 ] && grep -qx -- "$UP/proton" "$T/built.args" && grep -q "this CPU's Proton is not installed yet: $(basename "$UP") runs the game" <<<"$ERR" && [ ! -s "$NOTE" ] \
  && ok "only another device's Proton on the card: the game runs with it, said in the log" || bad "rc=$RC err=$ERR"
acf "$S" 5550 Built 1026
direct "${BENV[@]}" -- check 5550
[ "$RC" = 1 ] && grep -q "its files are not ready (StateFlags 1026)" <<<"$ERR" && ok "while it updates: refused" || bad "rc=$RC err=$ERR"
acf "$S" 5550 Built 6
direct "${BENV[@]}" -- check 5550
[ "$RC" = 0 ] && [ "$OUT" = built ] && ok "an update only queued (StateFlags 2) does not stop it" || bad "rc=$RC err=$ERR"
acf "$S" 5550 Built 68
direct "${BENV[@]}" -- check 5550
[ "$RC" = 0 ] && ok "nor does a run that did not see its end (StateFlags 64)" || bad "rc=$RC err=$ERR"
acf "$S" 5550 Built $((4 | 0x40000))
direct "${BENV[@]}" -- check 5550
[ "$RC" = 1 ] && grep -q "not ready" <<<"$ERR" && ok "any other bit (adding files): refused" || bad "rc=$RC err=$ERR"
mv "$S/steamapps/appmanifest_5550.acf" "$T/built.acf"
direct "${BENV[@]}" -- check 5550
[ "$RC" = 1 ] && grep -q "it is not installed" <<<"$ERR" && ok "not installed: refused" || bad "rc=$RC err=$ERR"
reset_built; direct "${BENV[@]}" -- run 5550
[ "$RC" = 1 ] && [ ! -e "$T/built.args" ] && grep -q "could not start app 5550: it is not installed" <<<"$ERR" \
  && ok "run: exit 1, nothing started" || bad "rc=$RC err=$ERR"
printf '"AppState"\n{\n\t"appid"\t\t"5550"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t""\n}\n' >"$S/steamapps/appmanifest_5550.acf"
direct "${BENV[@]}" -- check 5550
[ "$RC" = 1 ] && grep -q "names no folder" <<<"$ERR" && ok "an app manifest with no folder (every game would be its)" || bad "rc=$RC err=$ERR"
mv "$T/built.acf" "$S/steamapps/appmanifest_5550.acf"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
