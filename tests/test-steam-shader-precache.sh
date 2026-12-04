#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/steam-shader-precache (Steam's shader pre-caching where Turnip
# reports Vulkan 1.4) and the loader folder the image ships for it.
#
#   tests/test-steam-shader-precache.sh
#
# Rules: on the SM8550, SM8650 and SM8750 classes (Adreno 7xx and newer) apply turns on Steam's background
# shader processing (config.vdf ShaderCacheManager/EnableShaderBackgroundProcessing "1") when the key is not
# there, keeps the rest of config.vdf byte for byte, creates what is missing, leaves a value the player set
# (0 or 1) and leaves config.vdf alone under a running client; it prints the loader folder when that holds
# libvulkan.so.1. Every other board: nothing printed, nothing written. RETROFORGE_STEAM_SHADER_PRECACHE=on|off
# decides instead of the SoC class. The image's folder holds only a link to /usr/lib/libvulkan.so.1.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-shader-precache"
IMAGE_DIR="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-vulkan"
[ -x "$CLI" ] || { echo "missing or not executable: $CLI" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

S="$T/home/.local/share/Steam"; VDF="$S/config/config.vdf"; P="$T/proc"; VK="$T/vk"
mkdir -p "$T/home" "$P" "$VK"; : >"$VK/libvulkan.so.1"
soc() { printf '#!/bin/sh\necho "RETROFORGE_SOC_CLASS=%s"\n' "$1" >"$T/device-env"; chmod +x "$T/device-env"; }
run() {  # run <args...>: OUT, ERR, RC
  OUT="$(env -u RETROFORGE_STEAM_SHADER_PRECACHE -u XDG_DATA_HOME HOME="$T/home" RETROFORGE_STEAM_ROOT="$S" \
         RETROFORGE_DEVICE_ENV="$T/device-env" RETROFORGE_STEAM_VULKAN_DIR="$VK" RETROFORGE_PROC="$P" \
         ${FORCE:+RETROFORGE_STEAM_SHADER_PRECACHE="$FORCE"} python3 "$CLI" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
fresh() { rm -rf "$S/config"; mkdir -p "$S/config"; [ $# -gt 0 ] && printf '%s' "$1" >"$VDF"; return 0; }
setting() { python3 - "$VDF" <<'EOF'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'"ShaderCacheManager"\s*\{(.*?)\}', text, re.S | re.I)
v = re.search(r'"EnableShaderBackgroundProcessing"\s+"([^"]*)"', m.group(1)) if m else None
print(v.group(1) if v else "absent")
EOF
}

# Steam's own shape: the section holds the bucket keys (MANGMI Air X's config.vdf, 2026-12-03, shortened).
AIRX='"InstallConfigStore"
{
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"ShaderCacheManager"
				{
					"HasCurrentBucket"		"1"
					"ProcessingQueue"		"367520;1145360;3405340;"
				}
				"CompatToolMapping"
				{
				}
			}
		}
	}
}
'
NOSECTION='"InstallConfigStore"
{
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"AutoUpdateWindowEnabled"		"0"
			}
		}
	}
}
'

CASE="status"
soc SM8650; FORCE= run status; [ "$OUT" = on ] && ok "SM8650 (Adreno 750): on" || bad "SM8650: $OUT $ERR"
soc SM8550; FORCE= run status; [ "$OUT" = on ] && ok "SM8550 (Adreno 740): on" || bad "SM8550: $OUT"
soc SM8750; FORCE= run status; [ "$OUT" = on ] && ok "SM8750 (Adreno 830): on" || bad "SM8750: $OUT"
for c in SM6115 SM4450 SM8250 ""; do
  soc "$c"; FORCE= run status; [ "$OUT" = off ] && ok "${c:-no SoC class}: off (Turnip says Vulkan 1.3)" || bad "$c: $OUT"
done
soc SM6115; FORCE=on run status; [ "$OUT" = on ] && ok "RETROFORGE_STEAM_SHADER_PRECACHE=on decides" || bad "forced on: $OUT"
soc SM8650; FORCE=off run status; [ "$OUT" = off ] && ok "RETROFORGE_STEAM_SHADER_PRECACHE=off decides" || bad "forced off: $OUT"

CASE="apply, A7xx, Steam's own config.vdf"
soc SM8650; fresh "$AIRX"; FORCE= run apply
[ "$RC" = 0 ] && [ "$OUT" = "$VK" ] && ok "prints the loader folder" || bad "rc=$RC out=$OUT err=$ERR"
[ "$(setting)" = 1 ] && ok "background processing on, in the section Steam made" || bad "setting: $(setting) $(cat "$VDF")"
[ "$(grep -c '"ShaderCacheManager"' "$VDF")" = 1 ] && ok "no second section" || bad "$(cat "$VDF")"
diff <(grep -v EnableShaderBackgroundProcessing "$VDF") <(printf '%s' "$AIRX") >/dev/null \
  && ok "the rest of config.vdf stays byte for byte" || bad "diff: $(diff <(grep -v EnableShaderBackgroundProcessing "$VDF") <(printf '%s' "$AIRX"))"
grep -qx $'\t\t\t\t\t"EnableShaderBackgroundProcessing"\t\t"1"' "$VDF" && ok "written as Steam writes its keys (tabs)" || bad "$(grep Enable "$VDF" | od -c | head -3)"
cp "$VDF" "$T/before"; FORCE= run apply
cmp -s "$VDF" "$T/before" && ok "a second apply changes nothing" || bad "changed again"

CASE="apply, A7xx, no ShaderCacheManager yet"
fresh "$NOSECTION"; FORCE= run apply
[ "$(setting)" = 1 ] && ok "the section is made, with the key" || bad "$(cat "$VDF")"
grep -q '"AutoUpdateWindowEnabled"' "$VDF" && ok "Steam's other keys stay" || bad "$(cat "$VDF")"
STEAM_LOWER="$(printf '%s' "$NOSECTION" | sed 's/"Software"/"software"/; s/"Valve"/"valve"/; s/"Steam"/"steam"/')"
fresh "$STEAM_LOWER"; FORCE= run apply
[ "$(grep -ci '"steam"' "$VDF")" = 1 ] && [ "$(setting)" = 1 ] && ok "keys are matched whatever their case: no second Steam section" \
  || bad "$(cat "$VDF")"

CASE="apply, A7xx, no config.vdf (before the client's first start)"
fresh; FORCE= run apply
[ "$(setting)" = 1 ] && grep -q '^"InstallConfigStore"' "$VDF" && ok "config.vdf is written with only the key, which the client keeps" \
  || bad "$(cat "$VDF" 2>&1)"

CASE="apply, A7xx, the player's choice"
for v in 0 1; do
  fresh "$(printf '%s' "$AIRX" | sed "s/\"HasCurrentBucket\"\t\t\"1\"/\"EnableShaderBackgroundProcessing\"\t\t\"$v\"/")"
  cp "$VDF" "$T/before"; FORCE= run apply
  cmp -s "$VDF" "$T/before" && [ "$OUT" = "$VK" ] && ok "\"$v\" already there: config.vdf untouched, the folder still printed" \
    || bad "$v: out=$OUT $(diff "$T/before" "$VDF")"
done

CASE="apply, A7xx, the client running"
fresh "$AIRX"; mkdir -p "$T/home/.steam" "$P/4242"; echo 4242 >"$T/home/.steam/steam.pid"; echo steam >"$P/4242/comm"
FORCE= run apply
[ "$(setting)" = absent ] && grep -q "running" <<<"$ERR" && ok "config.vdf is the client's: left alone, said why" || bad "setting=$(setting) err=$ERR"
[ "$OUT" = "$VK" ] && ok "the folder is still printed" || bad "out=$OUT"
echo notsteam >"$P/4242/comm"; FORCE= run apply
[ "$(setting)" = 1 ] && ok "a stale steam.pid (another process) does not count" || bad "stale pid: $(setting) $ERR"
rm -rf "$T/home/.steam" "$P/4242"

CASE="apply, A7xx, a config.vdf it cannot read"
fresh '"InstallConfigStore" { "Software" '; cp "$VDF" "$T/before"; FORCE= run apply
cmp -s "$VDF" "$T/before" && [ "$RC" = 0 ] && grep -q "could not" <<<"$ERR" && ok "left as it is, said why, exit 0" || bad "rc=$RC err=$ERR"

CASE="apply, A7xx, no loader in the folder"
rm "$VK/libvulkan.so.1"; fresh "$AIRX"; FORCE= run apply
[ -z "$OUT" ] && grep -q "no Vulkan loader" <<<"$ERR" && ok "nothing printed: the client keeps its own LD_LIBRARY_PATH" || bad "out=$OUT err=$ERR"
[ "$(setting)" = 1 ] && ok "the setting is still turned on" || bad "setting: $(setting)"
: >"$VK/libvulkan.so.1"

CASE="apply, A6xx"
for c in SM6115 SM8250; do
  soc "$c"; fresh "$AIRX"; cp "$VDF" "$T/before"; FORCE= run apply
  [ -z "$OUT" ] && [ -z "$ERR" ] && cmp -s "$VDF" "$T/before" && ok "$c: nothing printed, nothing written" || bad "$c: out=$OUT err=$ERR"
done

CASE="usage"
FORCE= run bogus; [ "$RC" = 2 ] && ok "a bad command is exit 2" || bad "rc=$RC"

CASE="the image's folder"
[ "$(ls -A "$IMAGE_DIR")" = libvulkan.so.1 ] && ok "holds libvulkan.so.1 and nothing else" || bad "$(ls -la "$IMAGE_DIR")"
[ -L "$IMAGE_DIR/libvulkan.so.1" ] && [ "$(readlink "$IMAGE_DIR/libvulkan.so.1")" = /usr/lib/libvulkan.so.1 ] \
  && ok "a link to the image's loader, /usr/lib/libvulkan.so.1" || bad "$(ls -la "$IMAGE_DIR")"

echo "steam-shader-precache: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
