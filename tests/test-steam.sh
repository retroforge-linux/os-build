#!/usr/bin/env bash
# Offline test for /usr/bin/steam: how OpenGamepadUI starts a Steam game now that there is no Steam client
# (umu-steamcli-clientless). The wrapper reads the game's id from steam://rungameid/<appid>, asks
# retroforge-steam-direct whether it can start it ("built"), replays its shaders (shader-replay steam) and
# execs `retroforge-steam-direct run <appid>`. Anything else (Steam's UI, steam://open/..., a game the
# helper refuses) exits non-zero with a message, and starts nothing.
#
#   tests/test-steam.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STEAM="$ROOT/rootfs/overlay/usr/bin/steam"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  ok   $*"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL $*"; }

# retroforge-steam-direct: `check` prints $KIND (exit $CHECK_RC); `run` records itself and exits 7.
cat >"$T/direct" <<EOF2
#!/bin/sh
echo "direct \$*" >>"$T/log"
case "\$1" in
  check) [ -n "\${KIND:-}" ] && echo "\$KIND"; exit "\${CHECK_RC:-0}" ;;
  run) echo "ulimit-c=\$(ulimit -S -c)" >>"$T/log"; exit 7 ;;
esac
EOF2
cat >"$T/shader" <<EOF2
#!/bin/sh
echo "shader \$*" >>"$T/log"
EOF2
chmod +x "$T/direct" "$T/shader"
mkdir -p "$T/home/.config/retroforge"

steam() {  # steam ARGS...: RC, ERR and $T/log
  : >"$T/log"
  ERR="$(ulimit -S -c 4096 2>/dev/null; HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" RETROFORGE_STEAM_DIRECT_CLI="$T/direct" \
    RETROFORGE_SHADER_REPLAY_CLI="$T/shader" bash "$STEAM" "$@" 2>&1 >/dev/null)"; RC=$?
}

KIND=built steam -gamepadui -silent steam://rungameid/1145360
[ "$RC" = 7 ] && [ "$(grep -c . "$T/log")" -ge 3 ] && sed -n 1p "$T/log" | grep -qx "direct check 1145360" \
  && sed -n 2p "$T/log" | grep -qx "shader steam 1145360" && sed -n 3p "$T/log" | grep -qx "direct run 1145360" \
  && ok "a game: check, its shaders, then retroforge-steam-direct run (its exit status is the launch's)" \
  || bad "a game: rc=$RC log=$(cat "$T/log")"
grep -qx "ulimit-c=0" "$T/log" && ok "no core files unless Game crash dumps is on" || bad "core limit: $(cat "$T/log")"

echo "GAME_CORE_DUMPS=on" >"$T/home/.config/retroforge/game-core-dumps.conf"
KIND=built steam steam://rungameid/1145360
if [ "$(ulimit -H -c)" = 0 ]; then ok "skipped: this host allows no core files at all"
else grep -q "^ulimit-c=" "$T/log" && ! grep -qx "ulimit-c=0" "$T/log" && ok "crash dumps on: the game keeps the limit it was given" || bad "crash dumps on: $(cat "$T/log")"; fi
rm -f "$T/home/.config/retroforge/game-core-dumps.conf"

KIND=logged steam steam://rungameid/1145360
[ "$RC" = 1 ] && ! grep -q "direct run" "$T/log" && grep -q "cannot start it" <<<"$ERR" \
  && ok "a game the helper cannot build: refused, nothing started" || bad "not built: rc=$RC log=$(cat "$T/log") err=$ERR"
KIND="" CHECK_RC=1 steam steam://rungameid/1145360
[ "$RC" = 1 ] && ! grep -q "direct run" "$T/log" && ok "check refuses: nothing started" || bad "check refused: rc=$RC log=$(cat "$T/log")"

for args in "-gamepadui steam://open/bigpicture" "" "steam://rungameid/abc" "steam://rungameid/"; do
  KIND=built steam $args
  [ "$RC" = 2 ] && [ ! -s "$T/log" ] && grep -q "no Steam client" <<<"$ERR" \
    && ok "'$args': refused (exit 2), nothing asked or started" || bad "'$args': rc=$RC log=$(cat "$T/log") err=$ERR"
done

bash -n "$STEAM" && ok "syntax" || bad "syntax"
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
