#!/usr/bin/env bash
# Offline test for /usr/bin/retroforge-powerbuttond, the power-key dispatcher: a tap runs the short
# action (suspend), a hold opens the shell's power menu while held (user, 2026-12-21: as on Android),
# a hold to the force time runs the long action (power off) anyway, and with no shell listening for
# the menu a hold runs the long action on release, as before the menu.
#
#   tests/test-powerbuttond.sh
#
# A fake `libinput` plays each scenario's key presses as debug-events lines, in real time; the actions
# are a fake that logs its word; RETROFORGE_RUN_DIR is a scratch /run. Needs GNU date (+%3N), as the image
# has: uutils' (Ubuntu 26.04) drops %3N's leading zero, 17 ms past the second reads 174, so one time in ten
# was up to 0.9 s off and a hold could read as a tap. GNU's is gnudate there.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="$ROOT/rootfs/overlay/usr/bin/retroforge-powerbuttond"
[ -x "$D" ] || { echo "missing or not executable: $D" >&2; exit 1; }
GNU_DATE=
for d in date gnudate gdate; do
  case "$("$d" --version 2>/dev/null)" in *"GNU coreutils"*) GNU_DATE="$(command -v "$d")"; break ;; esac
done
[ -n "$GNU_DATE" ] || { echo "test-powerbuttond.sh: skipped, no GNU date (+%3N)"; exit 0; }
command -v stdbuf >/dev/null || { echo "test-powerbuttond.sh: skipped, no stdbuf"; exit 0; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
LISTENER=
trap '[ -n "$LISTENER" ] && kill "$LISTENER" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat >"$T/bin/libinput" <<'F'
#!/bin/sh
# debug-events: SCENARIO's "press", "release" and "sleep S" lines, played in order.
while read -r op arg; do
  case "$op" in
    press)   echo "-event9   KEYBOARD_KEY            +1.000s	KEY_POWER (116) pressed" ;;
    release) echo "-event9   KEYBOARD_KEY            +1.000s	KEY_POWER (116) released" ;;
    sleep)   sleep "$arg" ;;
  esac
done <"$SCENARIO"
F
cat >"$T/bin/act" <<'F'
#!/bin/sh
echo "$1" >>"$LOG"
F
# sleep: LATE_SLEEP's own takes 5 s longer (the case where the hold timer is late).
cat >"$T/bin/sleep" <<F
#!/bin/sh
[ "\$1" = "\${LATE_SLEEP:-}" ] && set -- 5
exec "$(command -v sleep)" "\$@"
F
chmod +x "$T/bin/libinput" "$T/bin/act" "$T/bin/sleep"
ln -s "$GNU_DATE" "$T/bin/date"
REQ="$T/run/retroforge/power-menu"
PIDFILE="$T/run/user/1000/retroforge/power-menu.pid"

# A shell that listens for the menu: a live process's pid in the user's runtime dir.
listen() {
  mkdir -p "${PIDFILE%/*}"
  if [ "$1" = on ]; then
    [ -n "$LISTENER" ] || { sleep 300 & LISTENER=$!; }
    echo "$LISTENER" >"$PIDFILE"
  else
    rm -f "$PIDFILE"
  fi
}

# run SCENARIO-LINES... with the environment given before it (VAR=value words).
run() {
  : >"$T/log"; rm -f "$REQ"
  local env=()
  while [ $# -gt 0 ] && [[ "$1" == *=* ]]; do env+=("$1"); shift; done
  printf '%s\n' "$@" >"$T/scenario"
  START_MS=$("$GNU_DATE" +%s%3N)
  env -i PATH="$T/bin:$PATH" LOG="$T/log" SCENARIO="$T/scenario" RETROFORGE_RUN_DIR="$T/run" \
    RETROFORGE_POWER_SHORT_CMD="act short" RETROFORGE_POWER_LONG_CMD="act long" RETROFORGE_WAKE_DEBOUNCE=0 \
    "${env[@]}" sh "$D" 2>"$T/err"
}
count() { grep -cx "$1" "$T/log"; }
asked() { [ -f "$REQ" ] && [ "$(cat "$REQ")" -ge "$START_MS" ]; }

CASE="tap"
listen on
run press "sleep 0.15" release "sleep 0.3"
check "a tap runs the short action (suspend) once" '[ "$(count short)" = 1 ]'
check "a tap neither opens the menu nor runs the long action" '! asked && [ "$(count long)" = 0 ]'

CASE="hold"
run press "sleep 1.5" release "sleep 0.3"
check "a hold past 1 s asks the listening shell for the power menu" 'asked'
check "a hold runs neither the short nor the long action" '[ ! -s "$T/log" ]'
check "the menu is asked while the key is still down" 'grep -q "held 1000ms -> power menu" "$T/err"'

CASE="no listener"
listen off
run press "sleep 1.5" release "sleep 0.3"
check "with no shell listening, a hold runs the long action (power off) on release" '[ "$(count long)" = 1 ]'
check "and asks for no menu" '! asked'
listen on
kill "$LISTENER" 2>/dev/null; wait "$LISTENER" 2>/dev/null
run press "sleep 1.5" release "sleep 0.3"
check "a listener whose process is gone counts as none" '[ "$(count long)" = 1 ] && ! asked'
LISTENER=; listen on

CASE="force"
run RETROFORGE_POWER_FORCE_MS=2000 press "sleep 2.6" release "sleep 0.3"
check "a hold to the force time opens the menu, then runs the long action once" 'asked && [ "$(count long)" = 1 ]'
check "and nothing more on release" '[ "$(count short)" = 0 ] && [ "$(wc -l <"$T/log")" -eq 1 ]'
run RETROFORGE_POWER_FORCE_MS=0 press "sleep 1.5" release "sleep 0.3"
check "force time 0: a hold never runs the long action while a shell listens" 'asked && [ ! -s "$T/log" ]'

CASE="edge"
mkdir -p "${REQ%/*}"
run RETROFORGE_WAKE_LONGPRESS_MS=300 LATE_SLEEP=0.300 press "sleep 0.6" release "sleep 0.3"
check "released past the long-press time before the timer asked, the menu is still asked" 'asked && [ ! -s "$T/log" ]'
check "and the release asked for it" '! grep -q "held 300ms" "$T/err" && grep -q "ms -> power menu" "$T/err"'

CASE="settings"
run RETROFORGE_WAKE_LONGPRESS_MS=0 press "sleep 1.2" release "sleep 0.3"
check "long-press time 0: every press is a tap" '[ "$(count short)" = 1 ] && ! asked'
run RETROFORGE_WAKE_DEBOUNCE=2 press "sleep 0.1" release "sleep 0.3" press "sleep 0.1" release "sleep 0.3"
check "a second tap within the debounce is ignored" '[ "$(count short)" = 1 ]'

echo
echo "test-powerbuttond.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
