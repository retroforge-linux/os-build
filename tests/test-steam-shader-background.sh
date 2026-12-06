#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/steam-shader-background (Steam's background processing of Vulkan
# shaders, on once per home folder).
#
#   tests/test-steam-shader-background.sh
#
# Rules: apply writes config.vdf ShaderCacheManager/EnableShaderBackgroundProcessing "1" once, whatever it
# held (absent, "0"), on every board; keeps the rest of config.vdf byte for byte; creates what is missing;
# marks it done in $XDG_STATE_HOME/retroforge/steam-shader-background, after which the player's own choice
# stays; leaves config.vdf alone and marks nothing under a running client, or when config.vdf cannot be
# read; exit 0 either way. status prints the setting and set/pending.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-shader-background"
[ -x "$CLI" ] || { echo "missing or not executable: $CLI" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

S="$T/home/.local/share/Steam"; VDF="$S/config/config.vdf"; P="$T/proc"; STATE="$T/state"
DONE="$STATE/retroforge/steam-shader-background"
mkdir -p "$T/home" "$P"
run() {  # run <args...>: OUT, ERR, RC
  OUT="$(env -u XDG_DATA_HOME HOME="$T/home" RETROFORGE_STEAM_ROOT="$S" XDG_STATE_HOME="$STATE" RETROFORGE_PROC="$P" \
         python3 "$CLI" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
fresh() { rm -rf "$S/config" "$STATE"; mkdir -p "$S/config"; [ $# -gt 0 ] && printf '%s' "$1" >"$VDF"; return 0; }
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
with() {  # with <value>: AIRX with EnableShaderBackgroundProcessing set to it
  printf '%s' "$AIRX" | python3 -c 'import sys; v = sys.argv[1]; t = sys.stdin.read()
print(t.replace("\"HasCurrentBucket\"\t\t\"1\"\n", "\"HasCurrentBucket\"\t\t\"1\"\n\t\t\t\t\t\"EnableShaderBackgroundProcessing\"\t\t\"%s\"\n" % v), end="")' "$1"
}

CASE="apply, Steam's own config.vdf"
fresh "$AIRX"; run apply
[ "$RC" = 0 ] && [ -z "$OUT" ] && ok "exit 0, nothing on stdout" || bad "rc=$RC out=$OUT err=$ERR"
[ "$(setting)" = 1 ] && ok "background processing on, in the section Steam made" || bad "setting: $(setting) $(cat "$VDF")"
[ "$(grep -c '"ShaderCacheManager"' "$VDF")" = 1 ] && ok "no second section" || bad "$(cat "$VDF")"
diff <(grep -v EnableShaderBackgroundProcessing "$VDF") <(printf '%s' "$AIRX") >/dev/null \
  && ok "the rest of config.vdf stays byte for byte" || bad "diff: $(diff <(grep -v EnableShaderBackgroundProcessing "$VDF") <(printf '%s' "$AIRX"))"
grep -qx $'\t\t\t\t\t"EnableShaderBackgroundProcessing"\t\t"1"' "$VDF" && ok "written as Steam writes its keys (tabs)" || bad "$(grep Enable "$VDF" | od -c | head -3)"
[ -f "$DONE" ] && ok "marked done in \$XDG_STATE_HOME/retroforge" || bad "no $DONE"
[ ! -e "$VDF.retroforge-tmp" ] && ok "no temp file left" || bad "temp file left"

CASE="apply, once"
cp "$VDF" "$T/before"; run apply
cmp -s "$VDF" "$T/before" && ok "a second apply changes nothing" || bad "changed again"
python3 -c 'import sys; p = sys.argv[1]; t = open(p).read()
open(p, "w").write(t.replace("\"EnableShaderBackgroundProcessing\"\t\t\"1\"", "\"EnableShaderBackgroundProcessing\"\t\t\"0\""))' "$VDF"
cp "$VDF" "$T/before"; run apply
cmp -s "$VDF" "$T/before" && [ "$(setting)" = 0 ] && ok "once done, the player's \"0\" (Steam's Settings > Downloads) stays" \
  || bad "setting=$(setting) $(diff "$T/before" "$VDF")"

CASE="apply, a value already there"
fresh "$(with 0)"; run apply
[ "$(setting)" = 1 ] && [ "$(grep -c EnableShaderBackgroundProcessing "$VDF")" = 1 ] && [ -f "$DONE" ] \
  && ok "\"0\" left by a test run becomes \"1\", the key not doubled" || bad "setting=$(setting) $(cat "$VDF")"
fresh "$(with 1)"; cp "$VDF" "$T/before"; run apply
cmp -s "$VDF" "$T/before" && [ -f "$DONE" ] && [ -z "$ERR" ] && ok "\"1\" (Adreno 7xx boards that ran 228fbc51): config.vdf untouched, marked done" \
  || bad "err=$ERR $(diff "$T/before" "$VDF")"

CASE="apply, no ShaderCacheManager yet"
fresh "$NOSECTION"; run apply
[ "$(setting)" = 1 ] && ok "the section is made, with the key" || bad "$(cat "$VDF")"
grep -q '"AutoUpdateWindowEnabled"' "$VDF" && ok "Steam's other keys stay" || bad "$(cat "$VDF")"
STEAM_LOWER="$(printf '%s' "$NOSECTION" | sed 's/"Software"/"software"/; s/"Valve"/"valve"/; s/"Steam"/"steam"/')"
fresh "$STEAM_LOWER"; run apply
[ "$(grep -ci '"steam"' "$VDF")" = 1 ] && [ "$(setting)" = 1 ] && ok "keys are matched whatever their case: no second Steam section" \
  || bad "$(cat "$VDF")"

CASE="apply, no config.vdf (before the client's first start)"
fresh; run apply
[ "$(setting)" = 1 ] && grep -q '^"InstallConfigStore"' "$VDF" && ok "config.vdf is written with only the key, which the client keeps" \
  || bad "$(cat "$VDF" 2>&1)"

CASE="apply, the client running"
fresh "$AIRX"; mkdir -p "$T/home/.steam" "$P/4242"; echo 4242 >"$T/home/.steam/steam.pid"; echo steam >"$P/4242/comm"
run apply
[ "$(setting)" = absent ] && [ ! -e "$DONE" ] && grep -q "running" <<<"$ERR" && [ "$RC" = 0 ] \
  && ok "config.vdf is the client's: left alone, not marked done, said why" || bad "setting=$(setting) err=$ERR"
run status; [ "$OUT" = "absent pending" ] && ok "status: absent pending" || bad "status: $OUT"
echo notsteam >"$P/4242/comm"; run apply
[ "$(setting)" = 1 ] && ok "a stale steam.pid (another process) does not count" || bad "stale pid: $(setting) $ERR"
run status; [ "$OUT" = "1 set" ] && ok "status: 1 set" || bad "status: $OUT"
rm -rf "$T/home/.steam" "$P/4242"

CASE="apply, a config.vdf it cannot read"
fresh '"InstallConfigStore" { "Software" '; cp "$VDF" "$T/before"; run apply
cmp -s "$VDF" "$T/before" && [ "$RC" = 0 ] && [ ! -e "$DONE" ] && grep -q "could not" <<<"$ERR" \
  && ok "left as it is, not marked done, said why, exit 0" || bad "rc=$RC err=$ERR"
run status; [ "$OUT" = "unreadable pending" ] && ok "status: unreadable pending" || bad "status: $OUT"

CASE="usage"
run bogus; [ "$RC" = 2 ] && ok "a bad command is exit 2" || bad "rc=$RC"

echo "steam-shader-background: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
