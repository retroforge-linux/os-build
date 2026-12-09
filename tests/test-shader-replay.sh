#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/shader-replay and python/shader_cache.py: replaying each game's
# recorded Vulkan pipelines into its Mesa cache after the GPU or its driver changed.
#
#   tests/test-shader-replay.sh
#
# Rules: Steam's Fossilize recording is turned on for a launch only when Steam's layer and its engine
# filter are installed. Each engine identity in a game's own recordings gets one database: only that
# application entry, every object of the recordings, the pipelines of Steam's downloads of the same
# engine and major version (an engine bucket by its bucket.json, the mixed download when it holds such an
# application), and only the shared objects (set layouts, samplers, modules...) of the others; a record
# being written is read up to its last whole entry. Before a launch (`steam APPID`, `folder PATH`) a
# game's folder is replayed once per GPU and driver: a change of either makes every folder due again;
# a folder without a recording, or a game Steam already runs, is left alone. A replay past the cap is
# ended, the launch goes on, and the folder is due again. Nothing runs in the background. A DXVK identity
# is replayed only when it is the DXVK the game starts with on this board (DXVK-Sarek reports 1.x, upstream
# DXVK 2+): a Steam game's tool of Valve's means upstream DXVK; ours means the game's DXVK row, else the
# GPU's default (upstream DXVK on every GPU); any other tool, both; the store names it. Other engines
# always; a folder is done for the DXVK it was replayed for.
# The replay runs Steam's fossilize_replay with the image's loader first on LD_LIBRARY_PATH, into the
# folder's Mesa cache (MESA_SHADER_CACHE_DIR = the folder, single file). Without Steam nothing happens.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$ROOT/rootfs/overlay/usr/lib/retroforge/shader-replay"
LIB="$ROOT/rootfs/overlay/usr/lib/retroforge/python"
[ -x "$CLI" ] && [ -f "$LIB/shader_cache.py" ] || { echo "missing: $CLI or $LIB/shader_cache.py" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
BG=""
trap '[ -n "$BG" ] && kill "$BG" 2>/dev/null; rm -rf "$T"' EXIT

H="$T/home"; DATA="$H/.local/share"; S="$DATA/Steam"; P="$T/proc"
mkdir -p "$S/steamrtarm64" "$S/steamapps" "$P" "$H/.cache"
printf 'driver one\n' >"$T/libvulkan_freedreno.so"
: >"$T/libvulkan.so.1"
printf '#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM8750\necho RETROFORGE_GPU_CHIP_ID=0x44050a31\n' >"$T/device-env"; chmod +x "$T/device-env"

# A fake fossilize_replay: logs its arguments and the variables it was given, copies the database it
# replays into the Mesa cache folder, and waits while $T/hold exists.
cat >"$S/steamrtarm64/fossilize_replay" <<EOF
#!/bin/sh
db=""; for a in "\$@"; do db="\$a"; done
n=\$(ls "$T"/calls.* 2>/dev/null | wc -l)
{ echo "args: \$*"; echo "ld: \$LD_LIBRARY_PATH"; echo "link: \$(readlink "\$LD_LIBRARY_PATH/libvulkan.so.1")";
  echo "cache: \$MESA_SHADER_CACHE_DIR"; echo "single: \$MESA_DISK_CACHE_SINGLE_FILE"; } >"$T/calls.\$n"
cp "\$db" "$T/db.\$n"
while [ -e "$T/hold" ]; do sleep 0.1; done
echo "Fossilize INFO: Replayed 3 objects in 1 ms:"
EOF
chmod +x "$S/steamrtarm64/fossilize_replay"

# Fossilize databases for the tests: mkfoz OUT JSON, where JSON lists [tag, hash, payload-or-app].
mkfoz() { python3 - "$1" "$2" <<'PY'
import json, struct, sys, zlib
out, spec = sys.argv[1], json.loads(sys.argv[2])
with open(out, "wb") as f:
    f.write(b"\x81FOSSILIZEDB\x00\x00\x00\x06")
    for tag, h, body in spec:
        if isinstance(body, dict):
            body = json.dumps({"applicationInfo": body}).encode()
            payload, fmt = zlib.compress(body)[2:-4], 2
        else:
            payload, fmt = body.encode(), 1
        name = ("%024x%016x" % (tag, h)).encode()
        f.write(name + struct.pack("<IIII", len(payload), fmt, 0, len(payload)) + payload)
PY
}
DXVK3='{"engineName": "DXVK", "engineVersion": 12591104, "apiVersion": 4206592, "applicationName": "Game.exe"}'
DXVK3B='{"engineName": "DXVK", "engineVersion": 12587009, "apiVersion": 4206592}'
SAREK='{"engineName": "DXVK", "engineVersion": 4251649, "apiVersion": 4198400}'
ZINK='{"engineName": "mesa zink", "engineVersion": 0, "apiVersion": 4210688}'

G="$S/steamapps/shadercache/100"; F="$G/fozpipelinesv6"; B="$F/steamapprun_pipeline_cache.eb3c3503f5dca012"
mkdir -p "$B"
printf '{"bucket": {"EngineName": "DXVK", "EngineVersionMajor": 3}}' >"$B/bucket.json"
# the game's own recording (merged) and a fragment of a later run, cut off mid-entry
mkfoz "$B/steamapp_pipeline_cache.foz" "[[0,1,$DXVK3],[4,11,\"rec-module\"],[6,12,\"rec-pipeline\"]]"
mkfoz "$B/steamapprun_pipeline_cache.aa.1.foz" "[[0,1,$DXVK3],[6,13,\"frag-pipeline\"]]"
printf '0000000000000000000000060000000000000ffff' >>"$B/steamapprun_pipeline_cache.aa.1.foz"
# Steam's engine-bucket download (its pipelines need the mixed one's set layout 21)
mkfoz "$B/steam_pipeline_cache.foz" "[[0,2,$DXVK3B],[6,14,\"bucket-pipeline\"],[3,15,\"bucket-layout\"]]"
# Steam's mixed download: zink first, a DXVK 3 app, a set layout, a zink pipeline
mkfoz "$F/steam_pipeline_cache.foz" "[[0,3,$ZINK],[0,2,$DXVK3B],[2,21,\"mixed-setlayout\"],[7,22,\"mixed-pipeline\"]]"
# a Sarek game: its own recording only
G2="$S/steamapps/shadercache/200"; B2="$G2/fozpipelinesv6/steamapprun_pipeline_cache.904f69d2b1b44b66"
mkdir -p "$B2"; printf '{"bucket": {"EngineName": "DXVK", "EngineVersionMajor": 1}}' >"$B2/bucket.json"
mkfoz "$B2/steamapp_pipeline_cache.foz" "[[0,5,$SAREK],[6,51,\"sarek-pipeline\"]]"
cp "$F/steam_pipeline_cache.foz" "$G2/fozpipelinesv6/steam_pipeline_cache.foz"
# a game Steam only downloaded for: no recording, left alone
mkdir -p "$S/steamapps/shadercache/300/fozpipelinesv6"; cp "$F/steam_pipeline_cache.foz" "$S/steamapps/shadercache/300/fozpipelinesv6/"
# a store game, in a second Steam library too
LIB2="$T/sdcard/SteamLibrary"; mkdir -p "$LIB2/steamapps/shadercache"
printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n}\n' "$S" "$LIB2" >"$S/steamapps/libraryfolders.vdf"
cp -r "$G2" "$LIB2/steamapps/shadercache/400"
GS="$DATA/retroforge/stores/shadercache/gog-77"; mkdir -p "$(dirname "$GS")"; cp -r "$G2" "$GS"
# Which DXVK each Steam game starts with: Steam's tool for it (config.vdf), and its DXVK row.
toolmap() {  # toolmap APPID=TOOL...: Steam's config.vdf with those CompatToolMapping entries
  mkdir -p "$S/config"
  { printf '"InstallConfigStore"\n{\n"Software"\n{\n"Valve"\n{\n"Steam"\n{\n"CompatToolMapping"\n{\n'
    for kv in "$@"; do printf '"%s"\n{\n"name"\t\t"%s"\n"config"\t\t""\n"priority"\t\t"250"\n}\n' "${kv%%=*}" "${kv#*=}"; done
    printf '}\n}\n}\n}\n}\n'; } >"$S/config/config.vdf"
}
choices() { mkdir -p "$H/.config/retroforge"; printf '%s' "$1" >"$H/.config/retroforge/steam-games.json"; }
toolmap 100=proton-experimental-arm64   # Valve's Proton: upstream DXVK on every board
choices '{"200": {"dxvk": "sarek"}, "400": {"dxvk": "sarek"}}'

run() {  # run <args...>: RC, ERR (RETROFORGE_SHADER_REPLAY_CAP passes through)
  env -u XDG_RUNTIME_DIR -u RETROFORGE_STEAM_SAREK RETROFORGE_SHADER_REPLAY_CAP="${RETROFORGE_SHADER_REPLAY_CAP:-60}" HOME="$H" XDG_DATA_HOME="$DATA" XDG_CACHE_HOME="$H/.cache" XDG_CONFIG_HOME="$H/.config" RETROFORGE_STEAM_ROOT="$S" \
    RETROFORGE_DEVICE_ENV="$T/device-env" RETROFORGE_VULKAN_DRIVER="$T/libvulkan_freedreno.so" \
    RETROFORGE_VULKAN_LOADER="$T/libvulkan.so.1" RETROFORGE_PROC="$P" RETROFORGE_OWN_FOSSILIZE_REPLAY="${OWN_REPLAY:-/nonexistent}" \
    python3 "$CLI" "$@" >"$T/out" 2>"$T/err"; RC=$?
  ERR="$(cat "$T/err")"
}
calls() { ls "$T"/calls.* 2>/dev/null | wc -l | tr -d ' '; }
dbinfo() {  # dbinfo N: the app entries' engine versions and the object hashes of the N-th replayed database
  PYTHONPATH="$LIB" python3 - "$T/db.$1" <<'PY'
import sys, shader_cache as s
hdr, e = s.read(sys.argv[1])
apps = sorted(str(s.app_info(p, f).get("engineVersion")) for t, n, r, p, f in e if t == 0)
objs = sorted(int(n[24:], 16) for t, n, r, p, f in e if t != 0)
print("apps", ",".join(apps), "objs", ",".join(map(str, objs)))
PY
}

CASE="recording_env"
out="$(PYTHONPATH="$LIB" python3 -c '
import sys, shader_cache as s
print(s.recording_env(sys.argv[1], sys.argv[2], sys.argv[3]))' "$T/g1" "$S" "$DATA")"
[ "$out" = "{}" ] && [ ! -d "$T/g1/fozpipelinesv6" ] && ok "without Steam's layer or filter: nothing" || bad "$out"
mkdir -p "$T/own"; : >"$T/own/layer.json"; : >"$T/own/filters.json"
out="$(RETROFORGE_FOSSILIZE_LAYER="$T/own/layer.json" RETROFORGE_FOSSILIZE_FILTER="$T/own/filters.json" PYTHONPATH="$LIB" python3 -c '
import json, sys, shader_cache as s
print(json.dumps(s.recording_env(sys.argv[1], sys.argv[2], sys.argv[3]), sort_keys=True))' "$T/g0" "$S" "$DATA")"
want="{\"ENABLE_VK_LAYER_RETROFORGE_fossilize\": \"1\", \"FOSSILIZE_APPLICATION_INFO_FILTER_PATH\": \"$DATA/retroforge/fossilize/fossilize_engine_filters.json\", \"STEAM_FOSSILIZE_DUMP_PATH\": \"$T/g0/fozpipelinesv6/steamapprun_pipeline_cache\"}"
[ "$out" = "$want" ] && [ -d "$T/g0/fozpipelinesv6" ] && ok "no Steam client: the image's own layer (its switch, its filter copied where Steam's runtime sees it), into the same folder" || bad "$out"
[ -f "$DATA/retroforge/fossilize/fossilize_engine_filters.json" ] && ok "the filter's copy is there" || bad "no copy"
rm -rf "$T/g0" "$DATA/retroforge/fossilize"
mkdir -p "$DATA/vulkan/implicit_layer.d"; : >"$DATA/vulkan/implicit_layer.d/steamfossilize_arm64.json"; : >"$S/fossilize_engine_filters.json"
out="$(PYTHONPATH="$LIB" python3 -c '
import json, sys, shader_cache as s
print(json.dumps(s.recording_env(sys.argv[1], sys.argv[2], sys.argv[3]), sort_keys=True))' "$T/g1" "$S" "$DATA")"
want="{\"ENABLE_VK_LAYER_VALVE_steam_fossilize_1\": \"1\", \"FOSSILIZE_APPLICATION_INFO_FILTER_PATH\": \"$S/fossilize_engine_filters.json\", \"STEAM_FOSSILIZE_DUMP_PATH\": \"$T/g1/fozpipelinesv6/steamapprun_pipeline_cache\"}"
[ "$out" = "$want" ] && [ -d "$T/g1/fozpipelinesv6" ] && ok "with both: Steam's three variables, and the folder the layer writes into" || bad "$out"
out="$(RETROFORGE_FOSSILIZE_LAYER="$T/own/layer.json" RETROFORGE_FOSSILIZE_FILTER="$T/own/filters.json" PYTHONPATH="$LIB" python3 -c '
import json, sys, shader_cache as s
print(json.dumps(s.recording_env(sys.argv[1], sys.argv[2], sys.argv[3]), sort_keys=True))' "$T/g1" "$S" "$DATA")"
[ "$out" = "$want" ] && ok "Steam's and the image's both there: Steam's alone" || bad "$out"

CASE="flat recording"
# Recorded without the engine filter (the layer could not read it): one file, no bucket folder.
FL="$T/flat"; mkdir -p "$FL/fozpipelinesv6"
mkfoz "$FL/fozpipelinesv6/steamapprun_pipeline_cache.50206447ae862a27.1.foz" "[[0,1,$DXVK3],[6,13,\"frag-pipeline\"]]"
out="$(PYTHONPATH="$LIB" python3 -c 'import sys, shader_cache as s; print(len(s.folder_files(sys.argv[1])[0]))' "$FL")"
[ "$out" = 1 ] && ok "a recording outside a bucket folder counts" || bad "$out"
rm -rf "$FL"

CASE="no Steam"
mv "$S/steamrtarm64/fossilize_replay" "$T/fz.away"; run steam 100
[ "$RC" = 0 ] && [ "$(calls)" = 0 ] && [ ! -e "$H/.cache/retroforge/shader-replay.json" ] && ok "no fossilize_replay: nothing done, nothing recorded, exit 0" || bad "rc=$RC calls=$(calls) $ERR"
OWN_REPLAY="$T/fz.away" run steam 100
[ "$RC" = 0 ] && [ "$(calls)" = 1 ] && ok "no Steam client but the image's fossilize_replay: replayed with that" || bad "rc=$RC calls=$(calls) $ERR"
rm -f "$T"/calls.* "$T"/db.* "$H/.cache/retroforge/shader-replay.json"
mv "$T/fz.away" "$S/steamrtarm64/fossilize_replay"

CASE="a game started from Steam's UI"
mkdir -p "$P/900"; printf '%s\0' "$S/steamrtarm64/reaper" SteamLaunch AppId=100 -- game >"$P/900/cmdline"; run steam 100
[ "$RC" = 0 ] && [ "$(calls)" = 0 ] && ok "it already runs: no replay beside it" || bad "calls=$(calls) $ERR"
rm -rf "$P/900"

CASE="before a launch"
run steam 100
[ "$RC" = 0 ] && [ "$(calls)" = 1 ] && grep -q "done in" <<<"$ERR" && ok "a Steam game's folder is replayed, once, and said so" || bad "rc=$RC calls=$(calls) $ERR"
[ "$(dbinfo 0)" = "apps 12591104 objs 11,12,13,14,15,21,22" ] \
  && ok "the DXVK 3 game: only its own DXVK entry; its recording and fragment, the bucket download, the mixed one's DXVK 3 pipeline and set layout" \
  || bad "$(dbinfo 0)"
out="$(PYTHONPATH="$LIB" python3 -c 'import json, shader_cache as s; print(json.dumps(s.cache_env("/x"), sort_keys=True))')"
[ "$out" = '{"MESA_DISK_CACHE_SINGLE_FILE": "1", "MESA_GLSL_CACHE_DIR": "/x", "MESA_SHADER_CACHE_DIR": "/x"}' ] \
  && ok "cache_env: the shader folder as Mesa's cache, one file, as Steam's client sets it for a launch" || bad "$out"
grep -qx "args: --num-threads [0-9]* .*replay-0.foz" "$T/calls.0" && grep -qx "cache: $G" "$T/calls.0" && grep -qx "single: 1" "$T/calls.0" \
  && grep -qx "link: $T/libvulkan.so.1" "$T/calls.0" \
  && ok "Steam's fossilize_replay with the image's loader first, into the game's own Mesa cache (single file)" || bad "$(cat "$T/calls.0")"
run steam 200
[ "$(calls)" = 2 ] && [ "$(dbinfo 1)" = "apps 4251649 objs 21,51" ] \
  && ok "a DXVK-Sarek game: its own recording, the mixed download's shared objects only (no DXVK 3 pipeline)" || bad "$(dbinfo 1)"
run steam 400
[ "$(calls)" = 3 ] && grep -qx "cache: $LIB2/steamapps/shadercache/400" "$T/calls.2" && ok "a game in another Steam library is found there" || bad "calls=$(calls)"
run folder "$GS"
[ "$(calls)" = 4 ] && grep -qx "cache: $GS" "$T/calls.3" && ok "a store game's folder, by path" || bad "calls=$(calls)"
run steam 300; run steam 999
[ "$(calls)" = 4 ] && [ "$RC" = 0 ] && ok "a game with no recording of its own, or no shader folder: nothing to do" || bad "calls=$(calls)"

CASE="the same GPU and driver"
run steam 100; run steam 200
[ "$(calls)" = 4 ] && ok "a folder done for this GPU and driver starts at once" || bad "calls=$(calls)"

CASE="a newer download"
# steamcli shaders fetch brought a newer download of Steam's: the folder is due again, then done again.
touch -d "+1 min" "$F/steam_pipeline_cache.foz"; before="$(ls "$T"/calls.* 2>/dev/null)"
run steam 100; run steam 100
new="$(comm -13 <(printf '%s\n' "$before") <(ls "$T"/calls.* 2>/dev/null))"
[ "$(grep -c . <<<"$new")" = 1 ] && ok "a download newer than the replay: replayed once more, then done" || bad "new=$new $ERR"
rm -f $new

CASE="a Mesa change"
printf 'driver two\n' >"$T/libvulkan_freedreno.so"; run steam 100
[ "$(calls)" = 5 ] && grep -q "changed" <<<"$ERR" && ok "a new driver: the game is replayed again, and said why" || bad "calls=$(calls) $ERR"
run steam 200; [ "$(calls)" = 6 ] && ok "and every other game is due again at its launch" || bad "calls=$(calls)"

CASE="a card move"
printf '#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM8250\necho RETROFORGE_GPU_CHIP_ID=0x06050001\n' >"$T/device-env"; run steam 100
[ "$(calls)" = 7 ] && ok "another GPU: due again" || bad "calls=$(calls)"

CASE="the cap"
printf '#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM6115\n' >"$T/device-env"
: >"$T/hold"; t0=$(date +%s)
RETROFORGE_SHADER_REPLAY_CAP=1 run steam 100; took=$(( $(date +%s) - t0 ))
[ "$RC" = 0 ] && [ "$took" -lt 8 ] && grep -q "cut off" <<<"$ERR" && ok "a replay past the cap is ended and the launch goes on (${took} s)" || bad "rc=$RC took=$took $ERR"
pgrep -f "$S/steamrtarm64/fossilize_replay" >/dev/null && bad "the replay still runs" || ok "no replay left running"
rm -f "$T/hold"; n=$(calls); run steam 100
[ "$(calls)" = $((n+1)) ] && grep -q "done in" <<<"$ERR" && ok "the game is due again at its next launch, and done then" || bad "calls=$(calls) $ERR"

CASE="status and usage"
run status; grep -q "$G" "$T/out" && grep -q '"gpu": "SM6115"' "$T/out" && ok "status: the GPU and the folders done for it" || bad "$(cat "$T/out")"
run bogus; [ "$RC" = 2 ] && ok "a bad command is exit 2" || bad "rc=$RC"
run steam notanumber; [ "$RC" = 2 ] && ok "a Steam app id is a number" || bad "rc=$RC"

CASE="only the DXVK the game runs here"
# a game carried between boards: recordings of DXVK-Sarek, of DXVK 3 and of vkd3d-proton (another engine)
VKD3D='{"engineName": "vkd3d", "engineVersion": 11534336, "apiVersion": 4206592}'
G5="$S/steamapps/shadercache/500"; F5="$G5/fozpipelinesv6"
mkdir -p "$F5/steamapprun_pipeline_cache.904f69d2b1b44b66" "$F5/steamapprun_pipeline_cache.eb3c3503f5dca012" "$F5/steamapprun_pipeline_cache.0d3d120000000000"
mkfoz "$F5/steamapprun_pipeline_cache.904f69d2b1b44b66/steamapp_pipeline_cache.foz" "[[0,6,$SAREK],[6,61,\"sarek-pipeline\"]]"
mkfoz "$F5/steamapprun_pipeline_cache.eb3c3503f5dca012/steamapp_pipeline_cache.foz" "[[0,7,$DXVK3],[6,71,\"dxvk3-pipeline\"]]"
mkfoz "$F5/steamapprun_pipeline_cache.0d3d120000000000/steamapp_pipeline_cache.foz" "[[0,8,$VKD3D],[7,81,\"vkd3d-pipeline\"]]"
apps_since() {  # apps_since N: the app entries of the databases replayed from call N on, one per line
  local i=$1; while [ -e "$T/db.$i" ]; do dbinfo "$i" | sed 's/ objs.*//'; i=$((i+1)); done
}
# the cap's case left the board an Adreno 610 (SM6115): upstream DXVK is its Default too since 2026-12-04
n=$(calls); run steam 500
[ "$(apps_since "$n" | sort | tr '\n' ' ')" = "apps 11534336 apps 12591104 " ] && grep -q "DXVK 4251649 left out: the game runs upstream DXVK here" <<<"$ERR" \
  && ok "our Proton on the A610, no DXVK chosen: upstream DXVK, its DXVK 3 and vkd3d recordings, not the Sarek one, and said so" || bad "$(apps_since "$n") $ERR"
n=$(calls); run steam 500
[ "$(calls)" = "$n" ] && ok "done for upstream DXVK: the next launch starts at once" || bad "calls=$(calls)"
choices '{"200": {"dxvk": "sarek"}, "400": {"dxvk": "sarek"}, "500": {"dxvk": "sarek"}}'; run steam 500
[ "$(apps_since "$n" | sort | tr '\n' ' ')" = "apps 11534336 apps 4251649 " ] && grep -q "DXVK 12591104 left out: the game runs DXVK-Sarek here" <<<"$ERR" \
  && ok "the game's DXVK row set to DXVK-Sarek: due again, the Sarek and vkd3d recordings" || bad "$(apps_since "$n") $ERR"
n=$(calls); toolmap 100=proton-experimental-arm64 500=proton-experimental-arm64; run steam 500
[ "$(calls)" = "$n" ] && ok "the game set to Valve's Proton: upstream DXVK whatever its row says, already done for it" || bad "calls=$(calls) $ERR"
n=$(calls); toolmap 100=proton-experimental-arm64 500=GE-Proton9-20; run steam 500
[ "$(apps_since "$n" | wc -l | tr -d ' ')" = 3 ] && ok "a tool that is neither ours nor Valve's: every recording, as it may run either" || bad "$(apps_since "$n")"
n=$(calls); toolmap 100=proton-experimental-arm64 0=proton-cachyos-armv8-retroforge; run steam 500
[ "$(calls)" = "$n" ] && ok "Steam's default \"0\" naming ours: the game's row (DXVK-Sarek), already done" || bad "calls=$(calls) $ERR"
choices '{"200": {"dxvk": "sarek"}, "400": {"dxvk": "sarek"}}'
printf '#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM8750\necho RETROFORGE_GPU_CHIP_ID=0x44050a31\n' >"$T/device-env"
toolmap 100=proton-experimental-arm64
n=$(calls); run steam 500
[ "$(apps_since "$n" | sort | tr '\n' ' ')" = "apps 11534336 apps 12591104 " ] && grep -q "4251649 left out: the game runs upstream DXVK here" <<<"$ERR" \
  && ok "another GPU, no DXVK chosen: its default, upstream DXVK" || bad "$(apps_since "$n") $ERR"
n=$(calls); choices '{"200": {"dxvk": "sarek"}, "400": {"dxvk": "sarek"}, "500": {"dxvk": "sarek"}}'; run steam 500
[ "$(apps_since "$n" | sort | tr '\n' ' ')" = "apps 11534336 apps 4251649 " ] \
  && ok "the game's DXVK row set to DXVK-Sarek: due again, the Sarek and vkd3d recordings" || bad "$(apps_since "$n")"
n=$(calls); run folder "$GS" dxvk
[ "$(calls)" = "$n" ] && grep -q "left out" <<<"$ERR" && ok "a store game started with upstream DXVK: its Sarek recording left out" || bad "calls=$(calls) $ERR"
run folder "$GS" sarek
[ "$(calls)" = $((n+1)) ] && ok "and started with DXVK-Sarek: replayed" || bad "calls=$(calls)"
run folder "$GS" bogus; [ "$RC" = 2 ] && ok "the store's DXVK is sarek or dxvk" || bad "rc=$RC"

CASE="no timer"
[ ! -e "$ROOT/rootfs/overlay/usr/lib/systemd/system/retroforge-shader-replay.timer" ] \
  && [ ! -e "$ROOT/rootfs/overlay/etc/systemd/system/timers.target.wants/retroforge-shader-replay.timer" ] \
  && ok "nothing in the background: it runs at launch only" || bad "a timer is still shipped"

CASE="old drivers"
age() {  # age <days> <files...>: read and written that many days ago
  local d; d=$(date -d "-$1 days" +%Y%m%d%H%M.%S); shift; touch -a -m -t "$d" "$@"
}
sf() {  # sf <game folder> <key> <days>: a driver's cache folder, last used that many days ago
  local d="$1/mesa_shader_cache_sf/$2/Turnip Adreno (TM) 610"
  mkdir -p "$d"; printf x >"$d/foz_cache.foz"; printf x >"$d/foz_cache_idx.foz"; age "$3" "$d"/* "$d" "$1/mesa_shader_cache_sf/$2"
}
G="$T/prune"; sf "$G" current 0; sf "$G" recent 20; sf "$G" gone 45; sf "$G" gone2 400
run folder "$G"
[ -d "$G/mesa_shader_cache_sf/current" ] && [ -d "$G/mesa_shader_cache_sf/recent" ] \
  && ok "a driver's folder used within 30 days of the game's last use stays" || bad "$(ls "$G/mesa_shader_cache_sf")"
[ ! -e "$G/mesa_shader_cache_sf/gone" ] && [ ! -e "$G/mesa_shader_cache_sf/gone2" ] && grep -q "an old driver's Mesa cache" <<<"$ERR" \
  && ok "older ones go, and the log says so" || bad "$(ls "$G/mesa_shader_cache_sf") $ERR"
[ "$RC" = 0 ] && ok "with no recording to replay: exit 0" || bad "rc=$RC"
G="$T/idle"; sf "$G" a 400; sf "$G" b 405; sf "$G" c 380
run folder "$G"
[ "$(ls "$G/mesa_shader_cache_sf" | wc -l)" = 3 ] && ok "a game not played for a year keeps every folder (the game's own last use, not today)" || bad "$(ls "$G/mesa_shader_cache_sf")"
G="$T/moved"; sf "$G" k 0; sf "$G" old 45; d="$G/mesa_shader_cache_sf/k/Turnip Adreno (TM) 650"
mkdir -p "$d"; printf x >"$d/foz_cache.foz"; age 0 "$d"/* "$d"
age 45 "$G/mesa_shader_cache_sf/k/Turnip Adreno (TM) 610"/* "$G/mesa_shader_cache_sf/k/Turnip Adreno (TM) 610"
run folder "$G"
[ ! -e "$G/mesa_shader_cache_sf/k/Turnip Adreno (TM) 610" ] && [ -d "$d" ] \
  && ok "a card in another board: the old GPU's folder beside the new one, same driver, goes" || bad "$(ls "$G/mesa_shader_cache_sf/k")"
[ ! -e "$G/mesa_shader_cache_sf/old" ] && ok "and a key left empty goes with its last folder" || bad "$(ls "$G/mesa_shader_cache_sf")"
G="$T/one"; sf "$G" only 900
run folder "$G"
[ -d "$G/mesa_shader_cache_sf/only" ] && ok "a lone folder stays" || bad "gone"

echo "shader-replay: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
