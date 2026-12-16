#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/steam-library: the installed Steam games the store's Steam list
# starts from (`store steam games` adds the account's others from steamcli).
#
#   tests/test-steam-library.sh
#
# WHY THIS EXISTS. Every rule below fails silently as a missing game or a card that is not a game: an
# installed app is told from its manifest (fully installed, in any library folder); DLC, soundtracks,
# tools and applications are not games, told from Steam's app cache when one is there, else Steam's
# tools by name; the app cache comes as 256 shards or an older appinfo.vdf in three formats, the one
# written last read; a damaged app cache must still leave the installed games. The app cache is written
# by tests/lib-steam-appinfo.py.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-library"
APPINFO="$ROOT/tests/lib-steam-appinfo.py"
[ -f "$TOOL" ] || { echo "missing: $TOOL" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
STEAM="$T/Steam"; SD="$T/sdcard/SteamLibrary"

# mkcache <appinfo format: shards, 29, 28 or 27> <spec.json>: Steam's app cache.
# spec: {"apps": {appid: [type, name]}}
mkcache() {
  python3 - "$2" "$T/apps.json" <<'PY' && python3 "$APPINFO" "$1" "$STEAM" "$T/apps.json"
import json, sys
spec = json.load(open(sys.argv[1]))
json.dump({appid: {"appinfo": {"appid": int(appid), "common": {"name": name, "type": kind, "oslist": "windows"},
                               "extended": {"developer": "x"}}}
           for appid, (kind, name) in spec["apps"].items()}, open(sys.argv[2], "w"))
PY
}
acf() {  # acf <library> <appid> <name> <StateFlags>
  mkdir -p "$1/steamapps"
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"universe"\t\t"1"\n\t"name"\t\t"%s"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"%s"\n\t"UserConfig"\n\t{\n\t\t"name"\t\t"not this"\n\t}\n}\n' \
    "$2" "$3" "$4" "$3" >"$1/steamapps/appmanifest_$2.acf"
}
run() {  # run [args...]: the tool against $STEAM
  OUT="$(env -u RETROFORGE_STEAM_ROOT HOME="$T/home" XDG_DATA_HOME="$T/data" RETROFORGE_STEAM_ROOT="$STEAM" \
         python3 "$TOOL" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
field() { python3 -c 'import json,sys; d=json.loads(sys.argv[1]); exec("print(json.dumps(" + sys.argv[2] + "))")' "$OUT" "$1"; }
names() { field '[g["name"] for g in d["games"]]'; }

cat >"$T/spec.json" <<'EOF2'
{"apps": {
   "1145360": ["game", "Hades"], "1145350": ["game", "Hades II"], "268910": ["game", "Cuphead"],
   "1117850": ["dlc", "Cuphead - The Delicious Last Course"], "2000": ["music", "Hades Soundtrack"],
   "4628740": ["tool", "Proton 11.0 (ARM64)"], "3127680": ["tool", "FEX"],
   "9000": ["application", "Wallpaper Thing"], "7777": ["game", "Shared By Family"], "8888": ["demo", "Installed Demo"]}}
EOF2

# ================================================================================================
CASE="no Steam"
run
[ "$RC" = 0 ] && [ "$(field 'd["games"]')" = "[]" ] && [ "$(field 'd["owned_known"]')" = false ] \
  && ok "no Steam folder: exit 0, no games, owned not known (steamcli's to list)" || bad "rc=$RC out=$OUT err=$ERR"
run --bogus
[ "$RC" = 2 ] && grep -q "usage: steam-library" <<<"$ERR" && ok "an argument: exit 2" || bad "rc=$RC err=$ERR"

CASE="installed, no app cache"
acf "$STEAM" 1145360 Hades 4
acf "$STEAM" 4628740 "Proton 11.0 (ARM64)" 4
acf "$STEAM" 4185400 "Steam Linux Runtime 4.0 - Arm64" 4
acf "$STEAM" 3127680 FEX 4
run
[ "$RC" = 0 ] && [ "$(names)" = '["Hades"]' ] && [ "$(field 'd["owned_known"]')" = false ] && [ -z "$ERR" ] \
  && ok "the installed games; Steam's tools told by name while there is no app cache, nothing said" || bad "out=$OUT err=$ERR"
[ "$(field 'd["games"][0]')" = "{\"appid\": 1145360, \"name\": \"Hades\", \"installed\": true, \"dir\": \"$STEAM/steamapps/common/Hades\"}" ] \
  && ok "each game: app id, name, installed, its folder" || bad "$(field 'd["games"][0]')"

CASE="installed, with the app cache (shards)"
mkcache shards "$T/spec.json"
mkdir -p "$STEAM/steamapps"
printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"%s/"\n\t}\n}\n' "$STEAM" "$SD" >"$STEAM/steamapps/libraryfolders.vdf"
acf "$SD" 268910 Cuphead 6            # installed, an update pending
acf "$SD" 1145350 "Hades II" 1026      # still downloading
acf "$STEAM" 7777 "Shared By Family" 4
acf "$STEAM" 8888 "Installed Demo" 4
acf "$STEAM" 9000 "Wallpaper Thing" 4
acf "$STEAM" 2000 "Hades Soundtrack" 4
run
WANT='["Cuphead", "Hades", "Installed Demo", "Shared By Family"]'
[ "$RC" = 0 ] && [ "$(names)" = "$WANT" ] && [ "$(field 'd["owned_known"]')" = false ] \
  && ok "installed games and demos, sorted, in any library folder; no download in progress, soundtrack, tool or application" \
  || bad "rc=$RC names=$(names) err=$ERR"
[ "$(field '[g["dir"] for g in d["games"] if g["name"] == "Cuphead"]')" = "[\"$SD/steamapps/common/Cuphead\"]" ] \
  && ok "an installed game's folder is in its own library" || bad "$OUT"
[ "$(field 'all(g["installed"] for g in d["games"])')" = true ] && ok "every game listed is installed" || bad "$OUT"

CASE="older formats"
for v in 29 28 27; do
  rm -rf "$STEAM/appcache"; mkcache $v "$T/spec.json"; run
  [ "$RC" = 0 ] && [ "$(names)" = "$WANT" ] && ok "appinfo v$v: the same 4 games" || bad "v$v: rc=$RC $(names) err=$ERR"
done

CASE="an older appinfo.vdf next to the shards"
stamp() {  # stamp <seconds since the epoch> <path...>: mtime
  python3 -c 'import os, sys; [os.utime(p, (int(sys.argv[1]), int(sys.argv[1]))) for p in sys.argv[2:]]' "$@"
}
rm -rf "$STEAM/appcache"; mkcache 29 "$T/spec.json"; mv "$STEAM/appcache/appinfo.vdf" "$T/old.vdf"
python3 - "$T/spec.json" "$T/spec2.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["apps"]["6666"] = ["music", "Only In Shards"]; json.dump(d, open(sys.argv[2], "w"))
PY
mkcache shards "$T/spec2.json"; mv "$T/old.vdf" "$STEAM/appcache/appinfo.vdf"
acf "$STEAM" 6666 "Only In Shards" 4
stamp 1700000000 "$STEAM/appcache/appinfo.vdf"
run
[ "$RC" = 0 ] && ! grep -q '"Only In Shards"' <<<"$OUT" && ok "the shards written since: read (they know 6666 is no game)" || bad "rc=$RC $(names) err=$ERR"
stamp 1600000000 "$STEAM"/appcache/appinfo/appinfo_*.vdf
run
[ "$RC" = 0 ] && grep -q '"Only In Shards"' <<<"$OUT" \
  && ok "appinfo.vdf written last: it is read (it does not know 6666: listed by its name)" || bad "rc=$RC $(names) err=$ERR"
rm -rf "$STEAM/appcache/appinfo"; mkdir "$STEAM/appcache/appinfo"
run
grep -q '"Only In Shards"' <<<"$OUT" && ! grep -q '"Wallpaper Thing"' <<<"$OUT" && ok "an empty shard folder: appinfo.vdf" || bad "$(names) err=$ERR"
rm -f "$STEAM/steamapps/appmanifest_6666.acf"

CASE="damaged app cache"
rm -rf "$STEAM/appcache"; mkcache shards "$T/spec.json"
shard="$(grep -l "Cuphead" "$STEAM"/appcache/appinfo/appinfo_*.vdf | head -1)"
head -c 200 "$shard" >"$T/cut" && mv "$T/cut" "$shard"
run
[ "$RC" = 0 ] && grep -q '"Hades"' <<<"$OUT" && grep -q "appinfo/$(basename "$shard") is cut short or damaged" <<<"$ERR" \
  && ok "a shard cut short: names it, the installed games still listed" || bad "rc=$RC out=$OUT err=$ERR"
printf 'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX' >"$shard"
run
[ "$RC" = 0 ] && grep -q "unknown appinfo/$(basename "$shard") format 0x58585858" <<<"$ERR" && grep -q '"Hades"' <<<"$OUT" \
  && ok "a shard of a format it does not know: says so" || bad "rc=$RC err=$ERR"
rm -rf "$STEAM/appcache"; mkcache 29 "$T/spec.json"
head -c 300 "$STEAM/appcache/appinfo.vdf" >"$T/cut" && mv "$T/cut" "$STEAM/appcache/appinfo.vdf"
run
[ "$RC" = 0 ] && grep -q '"Hades"' <<<"$OUT" && grep -q "appinfo.vdf is cut short or damaged" <<<"$ERR" \
  && ok "appinfo.vdf cut short: says so, the installed games still listed" || bad "rc=$RC out=$OUT err=$ERR"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
