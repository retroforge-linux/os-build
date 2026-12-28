#!/usr/bin/env bash
# Offline test for a Steam game's compatibility tool (Game settings > Compatibility > Compatibility tool):
# python/steam_tool.py through `retroforge-steam-direct game APPID [set tool NAME]`.
#
#   tests/test-steam-tool.sh
#
# WHY THIS EXISTS. Each rule below fails as a game that starts with the wrong tool, a Steam setting
# the player did not make, or a damaged config.vdf:
#   the list: the tools in compatibilitytools.d, the Protons of Steam's arm64 list and, for a game with
#     a Linux build, the Linux runtime Steam lists; not the x86 Protons nor the tools Steam hides; a tool
#     Steam has yet to download says so, and Valve's Protons say they are slower on an ARMv8.0 CPU; the
#     same list on a GPU that needs DXVK-Sarek (Adreno 610/613), whose Valve's Protons were left out until
#     upstream DXVK ran there;
#   Default: no entry of the game's own, except where our build is Steam's tool (an ARMv8.0 CPU, a GPU
#     that needs DXVK-Sarek) for a game Steam would start with a Proton (Windows-only, or with a Linux
#     build that Valve maps to a Proton all the same: Hollow Knight, SuperTux), whose default is the
#     entry retroforge-steam-proton gives it (our build);
#   what the row shows: the game's own entry, an alias as the tool it means, a tool the list does not
#     offer as it is;
#   the change: the entry is written to config.vdf and the rest stays byte for byte; Default removes
#     it; a name is written as its tool spells it; a config.vdf that does not parse is left alone.
# The app cache is written by tests/lib-steam-appinfo.py.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIRECT="$ROOT/rootfs/overlay/usr/bin/retroforge-steam-direct"
LIBRARY="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-library"
PYLIB="$ROOT/rootfs/overlay/usr/lib/retroforge/python"
for f in "$DIRECT" "$LIBRARY" "$PYLIB/steam_tool.py"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

H="$T/home"; S="$H/.local/share/Steam"; VDF="$S/config/config.vdf"; TOOLS="$S/compatibilitytools.d"
OURS=proton-cachyos-armv8-retroforge
mkdir -p "$S/config" "$T/proc" "$T/run" "$H/.steam"
printf 'processor\t: 0\nFeatures\t: fp asimd evtstrm aes pmull sha1 sha2 crc32 cpuid\n' >"$T/v80"
printf 'processor\t: 0\nFeatures\t: fp asimd aes pmull sha1 sha2 crc32 atomics fphp cpuid\n' >"$T/v82"

acf() {  # acf <appid> <installdir> <StateFlags>
  mkdir -p "$S/steamapps"
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"%s"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"%s"\n}\n' "$1" "$2" "$3" "$2" \
    >"$S/steamapps/appmanifest_$1.acf"
}
tool() {  # tool <folder> <internal name> <display name>: a compatibilitytools.d Proton
  mkdir -p "$TOOLS/$1"; printf '#!/bin/sh\n' >"$TOOLS/$1/proton"
  printf '"compatibilitytools"\n{\n  "compat_tools"\n  {\n    "%s" // Internal name of this tool\n    {\n      "install_path" "."\n      "display_name" "%s"\n      "from_oslist"  "windows"\n      "to_oslist"    "linux"\n    }\n  }\n}\n' \
    "$2" "$3" >"$TOOLS/$1/compatibilitytool.vdf"
}
tool "$OURS" "$OURS" "Proton-CachyOS ARMv8.0 (RetroForge)"
tool GE-Proton10-1 GE-Proton10-1 "GE-Proton10-1"
acf 1145360 Hades 4; acf 413150 "Stardew Valley" 4; acf 367520 "Hollow Knight" 4; acf 1572920 SuperTux 4
acf 4628740 "Proton 11.0 (ARM64)" 4; acf 1070560 SteamLinuxRuntime 4; acf 4427310 "Proton Experimental (ARM64)" 2
mkdir -p "$S/steamapps/common/Proton 11.0 (ARM64)" "$S/steamapps/common/SteamLinuxRuntime" "$S/steamapps/common/Proton Experimental (ARM64)"

# The app cache: a Windows-only game, one with a Linux build, two with a Linux build that Valve maps to
# a Proton all the same (Hollow Knight in its list of games, SuperTux in its Steam Frame test result, which counts before its Deck one), and
# Steam's two tool lists as the client has them (MANGMI Air X, 2026-11-27), cut to one tool of each kind.
python3 - "$T/apps.json" <<'PY' && python3 "$ROOT/tests/lib-steam-appinfo.py" shards "$S" "$T/apps.json"
import json, sys
apps = {
    1145360: {"appinfo": {"appid": 1145360, "common": {"name": "Hades", "type": "Game", "oslist": "windows"}}},
    413150: {"appinfo": {"appid": 413150, "common": {"name": "Stardew Valley", "type": "Game", "oslist": "windows,macos,linux",
        "steam_deck_compatibility": {"category": 3, "configuration": {"recommended_runtime": "native"}}}}},
    367520: {"appinfo": {"appid": 367520, "common": {"name": "Hollow Knight", "type": "Game", "oslist": "windows,macos,linux",
        "steam_deck_compatibility": {"category": 3, "configuration": {"recommended_runtime": "native"}}}}},
    1572920: {"appinfo": {"appid": 1572920, "common": {"name": "SuperTux", "type": "Game", "oslist": "windows,macos,linux",
        "steam_deck_compatibility": {"category": 3, "configuration": {"recommended_runtime": "native"}},
        "steam_frame_compatibility": {"category": 2, "configuration": {"recommended_runtime": "proton-10.0-3RC"}}}}},
    3043620: {"appinfo": {"appid": 3043620, "common": {"name": "Steam Frame ARM64 Compat List", "type": "Config"}, "extended": {"compat_tools": {
        "lepton": {"aliases": "lepton-stable", "appid": 3029110, "display_name": "Lepton", "from_oslist": "android", "to_oslist": "linux"},
        "proton-experimental-arm64": {"aliases": "proton-experimental", "appid": 4427310, "display_name": "Proton Experimental (ARM64)", "from_oslist": "windows", "to_oslist": "linux"},
        "proton_11-arm64": {"aliases": "proton-stable-arm64,proton-stable", "appid": 4628740, "display_name": "Proton 11.0-3 (ARM64)", "from_oslist": "windows", "require_tool_appid": 4185400, "to_oslist": "linux"},
        "fex": {"aliases": "fex-stable", "appid": 3127680, "display_name": "fex", "from_oslist": "linux", "to_oslist": "linux", "unlisted": 1},
        "steamlinuxruntime_steamrt4-arm64": {"appid": 4185400, "display_name": "Steam Linux Runtime 4.0 for arm64", "from_oslist": "linux", "to_oslist": "linux", "unlisted": 1}}}}},
    891390: {"appinfo": {"appid": 891390, "common": {"name": "SteamPlay 2.0 Manifests", "type": "Config"}, "extended": {"app_mappings": {
        "367520": {"appid": 367520, "comment": "hk", "config": "none", "platform": "linux", "tool": "proton-stable"}}, "compat_tools": {
        "proton_experimental": {"aliases": "proton-experimental", "appid": 1493710, "display_name": "Proton Experimental", "from_oslist": "windows", "to_oslist": "linux"},
        "proton_11": {"aliases": "proton-9,proton-stable", "appid": 4628710, "display_name": "Proton 11.0-3", "from_oslist": "windows", "to_oslist": "linux"},
        "proton_9": {"aliases": "proton-9.0-4pin", "appid": 2805730, "display_name": "Proton 9.0-4", "from_oslist": "windows", "to_oslist": "linux"},
        "steamlinuxruntime_sniper": {"aliases": "sniper", "appid": 1628350, "display_name": "Steam Linux Runtime 3.0", "from_oslist": "linux", "to_oslist": "linux", "unlisted": 1},
        "steamlinuxruntime": {"aliases": "native,scout", "appid": 1070560, "display_name": "Steam Linux Runtime 1.0", "from_oslist": "linux", "to_oslist": "linux", "unlisted": 0},
        "legacysteamruntime": {"appid": 4690330, "display_name": "Legacy Steam Runtime", "from_oslist": "linux", "to_oslist": "linux", "unlisted": 2}}}}},
}
json.dump(apps, open(sys.argv[1], "w"))
PY

vdf() {  # vdf [<appid> <tool>]...: a config.vdf like the client's, each game's own tool after the default
  { printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"AutoUpdateWindowEnabled"\t\t"0"\n\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n'
    printf '\t\t\t\t\t"0"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"%s"\n\t\t\t\t\t\t"config"\t\t""\n\t\t\t\t\t\t"priority"\t\t"75"\n\t\t\t\t\t}\n' "$OURS"
    while [ $# -ge 2 ]; do
      printf '\t\t\t\t\t"%s"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"%s"\n\t\t\t\t\t\t"config"\t\t""\n\t\t\t\t\t\t"priority"\t\t"250"\n\t\t\t\t\t}\n' "$1" "$2"; shift 2
    done
    printf '\t\t\t\t}\n\t\t\t\t"Accounts"\n\t\t\t\t{\n\t\t\t\t\t"someone"\n\t\t\t\t\t{\n\t\t\t\t\t\t"SteamID"\t\t"1"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n'; } >"$VDF"
}
tool_of() {  # tool_of <key>: "name priority" of that CompatToolMapping entry, "" without one
  python3 - "$VDF" "$1" <<'PY'
import re, sys
m = re.search(r'"CompatToolMapping"\s*\{(.*)', open(sys.argv[1]).read(), re.S)
e = m and re.search(r'"%s"\s*\{\s*"name"\s*"([^"]*)"\s*"config"\s*"([^"]*)"\s*"priority"\s*"([^"]*)"' % sys.argv[2], m.group(1))
print(f"{e.group(1)} {e.group(3)}" if e else "")
PY
}

# device-env: the SoC class in $T/soc (a board whose GPU runs upstream DXVK, unless a case says otherwise)
printf '#!/bin/sh\necho "RETROFORGE_SOC_CLASS=$(cat "%s/soc")"\n' "$T" >"$T/device-env"; chmod +x "$T/device-env"; echo SM8550 >"$T/soc"
DENV=(env -u RETROFORGE_STEAM_ROOT -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u RETROFORGE_STEAM_DIRECT -u RETROFORGE_STEAM_SAREK
      -u http_proxy -u HTTP_PROXY HOME="$H" XDG_RUNTIME_DIR="$T/run" RETROFORGE_PROC="$T/proc" RETROFORGE_STEAM_LIBRARY="$LIBRARY"
      RETROFORGE_DEVICE_ENV="$T/device-env")
direct() {  # direct <cpuinfo> [VAR=value...] args...: OUT, ERR, RC
  local cpu="$1"; shift
  local -a vars=()
  while [[ "$1" == *=* ]]; do vars+=("$1"); shift; done
  OUT="$("${DENV[@]}" RETROFORGE_CPUINFO="$T/$cpu" "${vars[@]}" python3 "$DIRECT" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
tools() { python3 -c 'import json, sys; t = json.loads(sys.argv[1])["tool"]; print(t["choice"], "|", t["default"], "|", "; ".join(x["name"] + "=" + x["label"] for x in t["tools"]), "|", t.get("other", ""))' "$OUT"; }
# The build each choice runs (Game settings asks before a change that swaps them): Default's | each tool's | other's
builds() { python3 -c 'import json, sys; t = json.loads(sys.argv[1])["tool"]; print(t.get("default_build"), "|", " ".join(x["build"] for x in t["tools"]), "|", t.get("other_build", ""))' "$OUT"; }

# ================================================================================================
CASE="the list"
vdf
direct v82 game 1145360
[ "$RC" = 0 ] && [ "$(tools)" = "default | Default (Steam's choice) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), not installed; proton_11-arm64=Proton 11.0-3 (ARM64) | " ] \
  && ok "a Windows game: compatibilitytools.d's tools and the arm64 Protons, one of them yet to download; no x86 Proton" \
  || bad "rc=$RC tools=$(tools 2>&1) err=$ERR"
direct v82 game 413150
[ "$(tools)" = "default | Default (Steam's choice) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), not installed; proton_11-arm64=Proton 11.0-3 (ARM64); steamlinuxruntime=Steam Linux Runtime 1.0, the game's Linux build through FEX | " ] \
  && ok "a game with a Linux build: also the Linux runtime Steam lists, not fex nor the runtimes Steam hides" || bad "tools=$(tools 2>&1)"
direct v80 game 1145360
[ "$(tools)" = "default | Default (Proton-CachyOS ARMv8.0) | GE-Proton10-1=GE-Proton10-1; proton-experimental-arm64=Proton Experimental (ARM64), slower on this CPU, not installed; proton_11-arm64=Proton 11.0-3 (ARM64), slower on this CPU | " ] \
  && ok "ARMv8.0, a Windows-only game: Default is our build, and Valve's Protons say they are slower here" || bad "tools=$(tools 2>&1)"
[ "$(builds)" = "windows | windows windows windows | " ] && ok "there every choice runs the Windows build" || bad "builds=$(builds 2>&1)"
direct v80 game 413150
grep -q "^default | Default (Steam's choice) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; " <<<"$(tools)" \
  && ok "ARMv8.0, a game with a Linux build: Default is Steam's choice, and our build is one of the tools" || bad "tools=$(tools 2>&1)"
mv "$TOOLS/$OURS" "$T/ours.away"
direct v80 game 1145360
grep -q "^default | Default (Steam's choice) | GE-Proton10-1=" <<<"$(tools)" && ok "ARMv8.0 before our build is installed: Default is Steam's choice" || bad "tools=$(tools 2>&1)"
mv "$T/ours.away" "$TOOLS/$OURS"
# The Air X's Adreno 610 and the SM4450's 613, where our build is Steam's tool: Valve's Protons are
# offered there too (user, 2026-12-05). They were left out while upstream DXVK, the only one they carry,
# could not run there; it does since Mesa 0043 and 0028.
echo SM6115 >"$T/soc"
direct v80 game 1145360
[ "$(tools)" = "default | Default (Proton-CachyOS ARMv8.0) | GE-Proton10-1=GE-Proton10-1; proton-experimental-arm64=Proton Experimental (ARM64), slower on this CPU, not installed; proton_11-arm64=Proton 11.0-3 (ARM64), slower on this CPU | " ] \
  && ok "the Adreno 610 (SM6115): a Windows game has Default, the player's own tools and Valve's Protons, slower on this CPU" || bad "tools=$(tools 2>&1)"
direct v80 game 413150
[ "$(tools)" = "default | Default (Steam's choice) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), slower on this CPU, not installed; proton_11-arm64=Proton 11.0-3 (ARM64), slower on this CPU; steamlinuxruntime=Steam Linux Runtime 1.0, the game's Linux build through FEX | " ] \
  && ok "there a game with a Linux build chooses between our build, Valve's Protons and its Linux build" || bad "tools=$(tools 2>&1)"
[ "$(builds)" = "linux | windows windows windows windows linux | " ] \
  && ok "Default runs a game Steam leaves on its Linux build (Stardew Valley) on it; the Protons the Windows build" || bad "builds=$(builds 2>&1)"
direct v80 game 367520
[ "$(tools)" = "default | Default (Proton-CachyOS ARMv8.0) | GE-Proton10-1=GE-Proton10-1; proton-experimental-arm64=Proton Experimental (ARM64), slower on this CPU, not installed; proton_11-arm64=Proton 11.0-3 (ARM64), slower on this CPU; steamlinuxruntime=Steam Linux Runtime 1.0, the game's Linux build through FEX | " ] \
  && ok "one that Valve's list maps to a Proton (Hollow Knight): Default is our build, as for a Windows game" || bad "tools=$(tools 2>&1)"
[ "$(builds)" = "windows | windows windows windows linux | " ] && ok "there Default runs the Windows build, the Linux runtime the Linux one" || bad "builds=$(builds 2>&1)"
direct v80 game 1572920
[ "$(tools)" = "default | Default (Proton-CachyOS ARMv8.0) | GE-Proton10-1=GE-Proton10-1; proton-experimental-arm64=Proton Experimental (ARM64), slower on this CPU, not installed; proton_11-arm64=Proton 11.0-3 (ARM64), slower on this CPU; steamlinuxruntime=Steam Linux Runtime 1.0, the game's Linux build through FEX | " ] \
  && ok "and one whose Steam Frame test result names a Proton, though its Deck one says native (SuperTux)" || bad "tools=$(tools 2>&1)"
echo SM4450 >"$T/soc"
direct v82 game 1145360
[ "$(tools)" = "default | Default (Steam's choice) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), not installed; proton_11-arm64=Proton 11.0-3 (ARM64) | " ] \
  && ok "the Adreno 613 (SM4450, a CPU with LSE atomics): Valve's Protons too, at full speed" || bad "tools=$(tools 2>&1)"
tool proton-cachyos-arm64-retroforge proton-cachyos-arm64-retroforge "Proton-CachyOS arm64 (RetroForge)"
direct v82 game 1145360
[ "$(tools)" = "default | Default (Proton-CachyOS arm64) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), not installed; proton_11-arm64=Proton 11.0-3 (ARM64) | " ] \
  && ok "there Proton-CachyOS's arm64 build, once installed, is a Windows game's Default" || bad "tools=$(tools 2>&1)"
direct v82 game 367520
grep -q "^default | Default (Proton-CachyOS arm64) | GE-Proton10-1=GE-Proton10-1; $OURS=Proton-CachyOS ARMv8.0; proton-experimental-arm64=Proton Experimental (ARM64), not installed; proton_11-arm64=Proton 11.0-3 (ARM64); steamlinuxruntime=" <<<"$(tools)" \
  && ok "and Hollow Knight's" || bad "tools=$(tools 2>&1)"
rm -r "$TOOLS/proton-cachyos-arm64-retroforge"
vdf
direct v82 game 1145360 set tool proton_11-arm64
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "proton_11-arm64 250" ] && grep -q "^proton_11-arm64 | " <<<"$(tools)" \
  && ok "there a game can be set to Valve's Proton, and the row shows it as the choice" || bad "rc=$RC entry=$(tool_of 1145360) tools=$(tools 2>&1)"
vdf
echo SM8550 >"$T/soc"
direct v82 game 367520
[ "$(tools | cut -d'|' -f2)" = " Default (Steam's choice) " ] && grep -q "^windows | " <<<"$(builds)" \
  && ok "where Default is Steam's choice, it runs the Windows build of a game Valve maps to a Proton (Hollow Knight)" || bad "tools=$(tools 2>&1) builds=$(builds 2>&1)"
mv "$S/appcache" "$T/appcache.away"
direct v82 game 1145360
[ "$RC" = 0 ] && [ "$(tools)" = "default | Default (Steam's choice) |  | " ] && ok "no app cache: nothing to offer" || bad "rc=$RC tools=$(tools 2>&1)"
mv "$T/appcache.away" "$S/appcache"

CASE="what the row shows"
vdf 1145360 proton_11-arm64
direct v82 game 1145360
grep -q "^proton_11-arm64 | " <<<"$(tools)" && ok "the game's own tool" || bad "tools=$(tools 2>&1)"
vdf 1145360 proton-stable
direct v82 game 1145360
grep -q "^proton_11-arm64 | " <<<"$(tools)" && ok "an alias as the tool it means here (proton-stable: the arm64 list's)" || bad "tools=$(tools 2>&1)"
vdf 1145360 proton_9
direct v82 game 1145360
grep -q "^proton_9 | .* | Proton 9.0-4$" <<<"$(tools)" && ok "a tool set in Steam that the list does not offer, by its name there" || bad "tools=$(tools 2>&1)"
vdf 1145360 "$OURS"
direct v80 game 1145360
grep -q "^default | " <<<"$(tools)" && ok "ARMv8.0: the entry retroforge-steam-proton gives a Windows game is Default" || bad "tools=$(tools 2>&1)"
direct v82 game 1145360
grep -q "^$OURS | " <<<"$(tools)" && ok "the same entry on a CPU with LSE atomics is the player's choice" || bad "tools=$(tools 2>&1)"
vdf 367520 "$OURS"
direct v80 game 367520
grep -q "^default | " <<<"$(tools)" && ok "ARMv8.0: so is the entry it gives a game with a Linux build that Valve maps to a Proton" || bad "tools=$(tools 2>&1)"

CASE="the change"
vdf 413150 GE-Proton10-1; cp "$VDF" "$T/before.vdf"
direct v82 game 1145360 set tool proton_11-arm64
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "proton_11-arm64 250" ] && grep -q "^proton_11-arm64 | " <<<"$(tools)" \
  && ok "the game's own entry is written, at the priority Steam's page gives one, and the row shows it" || bad "rc=$RC entry=$(tool_of 1145360) err=$ERR"
[ "$(diff "$T/before.vdf" "$VDF" | grep -c '^<')" = 0 ] && [ "$(diff "$T/before.vdf" "$VDF" | grep -c '^>')" = 6 ] \
  && [ "$(tool_of 0)" = "$OURS 75" ] && [ "$(tool_of 413150)" = "GE-Proton10-1 250" ] \
  && ok "the rest of config.vdf stays: the entry's six lines are all that is new" || bad "diff: $(diff "$T/before.vdf" "$VDF")"
direct v82 game 1145360 set tool default
[ "$RC" = 0 ] && cmp -s "$VDF" "$T/before.vdf" && ok "Default removes the entry: config.vdf byte for byte as before" || bad "rc=$RC diff: $(diff "$VDF" "$T/before.vdf")"
direct v82 game 1145360 set tool default
[ "$RC" = 0 ] && cmp -s "$VDF" "$T/before.vdf" && ok "Default again changes nothing" || bad "rc=$RC"
direct v80 game 1145360 set tool default
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "$OURS 250" ] && ok "ARMv8.0: Default sets a Windows-only game's entry to our build, as retroforge-steam-proton would" \
  || bad "rc=$RC entry=$(tool_of 1145360)"
direct v80 game 413150 set tool default
[ "$RC" = 0 ] && [ -z "$(tool_of 413150)" ] && ok "ARMv8.0: Default removes the entry of a game with a Linux build" || bad "rc=$RC entry=$(tool_of 413150)"
direct v80 game 367520 set tool steamlinuxruntime
[ "$RC" = 0 ] && [ "$(tool_of 367520)" = "steamlinuxruntime 250" ] || bad "Hollow Knight's Linux build: rc=$RC entry=$(tool_of 367520) err=$ERR"
direct v80 game 367520 set tool default
[ "$RC" = 0 ] && [ "$(tool_of 367520)" = "$OURS 250" ] && grep -q "^default | " <<<"$(tools)" \
  && ok "ARMv8.0: but sets our build for one that Valve maps to a Proton, set to its Linux build before" || bad "rc=$RC entry=$(tool_of 367520)"
direct v82 game 1145360 set tool ge-proton10-1
[ "$RC" = 2 ] && ok "a name is a choice only as its tool spells it" || bad "rc=$RC"
direct v82 game 1145360 set tool GE-Proton10-1
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "GE-Proton10-1 250" ] && ok "and is written that way" || bad "rc=$RC entry=$(tool_of 1145360)"
cp "$VDF" "$T/before.vdf"
for name in proton_9 steamlinuxruntime fex nonsense; do
  direct v82 game 1145360 set tool "$name"
  [ "$RC" = 2 ] && cmp -s "$VDF" "$T/before.vdf" || bad "$name: rc=$RC"
done
ok "a tool the list does not offer this game is refused (an x86 Proton, the Linux runtime for a Windows game, fex)"
rm -f "$VDF"
direct v82 game 1145360 set tool proton_11-arm64
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "proton_11-arm64 250" ] && ok "no config.vdf yet: one with the entry" || bad "rc=$RC $(cat "$VDF" 2>&1)"
printf '"InstallConfigStore"\n{\n\t"Software" oops\n' >"$VDF"; cp "$VDF" "$T/before.vdf"
direct v82 game 1145360 set tool proton_11-arm64
[ "$RC" = 1 ] && cmp -s "$VDF" "$T/before.vdf" && grep -q "could not set its compatibility tool" <<<"$ERR" \
  && ok "a config.vdf that does not parse is left alone, and it says so" || bad "rc=$RC err=$ERR"

CASE="build"
# A game's build is ours, not Steam's tool (retroforge-steam-direct STEAM'S BUILD): Default is the build
# Steam would install, `set build` saves the player's choice in steam-games.json (Game settings then
# installs it again), and `build` names the build an install gets. No compat tool entry is written.
bb() { python3 -c 'import json, sys; t = json.loads(sys.argv[1])["tool"]; print(t.get("build"), "|", " ".join(t.get("builds", [])), "|", t.get("default_build"))' "$OUT"; }
chosen() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], {}).get("build", ""))' "$GAMES_JSON" "$1" 2>/dev/null; }
GAMES_JSON="$H/.config/retroforge/steam-games.json"
soc0="$(cat "$T/soc")"; echo SM6115 >"$T/soc"; vdf
direct v80 game 413150
[ "$RC" = 0 ] && [ "$(bb)" = "linux | linux windows | linux" ] && ok "a game Steam leaves on its Linux build (Stardew Valley) gets that one, and has both" || bad "rc=$RC bb=$(bb 2>&1)"
direct v80 build 413150
[ "$RC" = 0 ] && [ "$OUT" = linux ] && ok "build: what an install of it gets" || bad "rc=$RC out=$OUT err=$ERR"
direct v80 game 413150 set build windows
[ "$RC" = 0 ] && [ "$(chosen 413150)" = windows ] && [ -z "$(tool_of 413150)" ] && [ "$(bb)" = "linux | linux windows | linux" ] \
  && ok "Windows: saved as the game's choice, no compatibility tool set in Steam; the row shows the installed build until it is in" || bad "rc=$RC chosen=$(chosen 413150) entry=$(tool_of 413150) bb=$(bb 2>&1) err=$ERR"
direct v80 build 413150
[ "$OUT" = windows ] && ok "build: then the chosen one" || bad "out=$OUT"
direct v80 game 413150 set build default
[ "$RC" = 0 ] && [ -z "$(chosen 413150)" ] && [ "$(bb)" = "linux | linux windows | linux" ] && ok "Default: Steam's again" || bad "rc=$RC bb=$(bb 2>&1)"
direct v80 game 367520
[ "$(bb)" = "windows | linux windows | windows" ] && ok "a game Valve maps to a Proton (Hollow Knight) gets its Windows build" || bad "bb=$(bb 2>&1)"
direct v80 game 367520 set build linux
direct v80 build 367520 && [ "$OUT" = linux ] && [ -z "$(tool_of 367520)" ] && [ "$(chosen 367520)" = linux ] \
  && ok "its Linux build when chosen" || bad "rc=$RC entry=$(tool_of 367520) bb=$(bb 2>&1) err=$ERR"
direct v80 game 367520 set build default
direct v80 game 1145360
[ "$(bb)" = "windows | windows | windows" ] && ok "a Windows-only game has one build" || bad "bb=$(bb 2>&1)"
cp "$VDF" "$T/before.vdf"
direct v80 game 1145360 set build linux
[ "$RC" = 2 ] && cmp -s "$VDF" "$T/before.vdf" && [ -z "$(chosen 1145360)" ] && ok "and no Linux one to switch to" || bad "rc=$RC"
direct v80 build 999999
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "build: nothing for a game neither steamcli nor Steam knows" || bad "rc=$RC out=$OUT"
echo "$soc0" >"$T/soc"; vdf

CASE="dxvk"
# A Windows build's DXVK, per game: DXVK-Sarek or upstream DXVK, Default the GPU's (Sarek only on the Adreno 610/613).
# Kept in steam-games.json, which our Proton's user_settings.py reads by SteamAppId (steam-compat-tools).
dx() { python3 -c 'import json, sys; d = json.loads(sys.argv[1]); print(d["dxvk"]["default"], "|", " ".join(d["dxvk"]["choices"]), "|", d["settings"]["dxvk"])' "$OUT"; }
soc0="$(cat "$T/soc")"; echo SM8550 >"$T/soc"
direct v82 game 1145360
[ "$RC" = 0 ] && [ "$(dx)" = "dxvk | sarek dxvk | default" ] && ok "the A740: both offered, upstream DXVK the default" || bad "rc=$RC dx=$(dx 2>&1)"
direct v82 game 1145360 set dxvk sarek
[ "$RC" = 0 ] && [ "$(dx)" = "dxvk | sarek dxvk | sarek" ] \
  && python3 -c 'import json, sys; assert json.load(open(sys.argv[1]))["1145360"]["dxvk"] == "sarek"' "$H/.config/retroforge/steam-games.json" \
  && ok "DXVK-Sarek chosen: kept in steam-games.json, where our Proton's user_settings.py finds it" || bad "rc=$RC dx=$(dx 2>&1) err=$ERR"
echo SM8250 >"$T/soc"; direct v82 game 1145360 set dxvk default
[ "$RC" = 0 ] && [ "$(dx)" = "dxvk | sarek dxvk | default" ] && ok "the A650: upstream DXVK the default (DXVK 3 runs there since Mesa 0026)" || bad "dx=$(dx 2>&1)"
echo SM6115 >"$T/soc"; direct v80 game 1145360
[ "$RC" = 0 ] && [ "$(dx)" = "dxvk | sarek dxvk | default" ] \
  && ok "the A610: both offered, upstream DXVK the default there too (Mesa 0043)" || bad "dx=$(dx 2>&1)"
direct v80 game 1145360 set dxvk sarek
[ "$RC" = 0 ] && [ "$(dx)" = "dxvk | sarek dxvk | sarek" ] && ok "and DXVK-Sarek can be chosen there" || bad "rc=$RC dx=$(dx 2>&1)"
direct v80 game 1145360 set dxvk default
echo "$soc0" >"$T/soc"

CASE="a game running"
# No Steam client: a reaper of Steam's (a game started from an old Steam) does not hold the change back.
mkdir -p "$T/proc/8200"; echo reaper >"$T/proc/8200/comm"
printf '%s\0SteamLaunch\0AppId=413150\0--\0x\0' "$S/steamrtarm64/reaper" >"$T/proc/8200/cmdline"
direct v82 game 1145360 set tool proton_11-arm64
[ "$RC" = 0 ] && [ "$(tool_of 1145360)" = "proton_11-arm64 250" ] && ok "the entry is written" || bad "rc=$RC err=$ERR"
direct v82 game 1145360
[ "$RC" = 0 ] && grep -q "^proton_11-arm64 | " <<<"$(tools)" && ok "the row reads it" || bad "rc=$RC tools=$(tools 2>&1)"
rm -rf "$T/proc/8200"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
