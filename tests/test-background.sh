#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/background (RetroForge's background work frozen while a game runs)
# and the places that start work through it.
#
#   tests/test-background.sh
#
# Rules: freeze writes the playing mark and freezes retroforge-background.slice; thaw removes both; run
# waits while the mark is there, then execs systemd-run in the slice with the options given. Runs on the
# host with no systemd: RETROFORGE_BACKGROUND_CTL and _RUN are fakes that log their words.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$ROOT/rootfs/overlay/usr/lib/retroforge/background"
[ -x "$CLI" ] || { echo "missing or not executable: $CLI" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export XDG_RUNTIME_DIR="$T/run" RETROFORGE_BACKGROUND_POLL=0.1
LOG="$T/log"
cat > "$T/fake" <<'F'
#!/bin/sh
echo "$*" >> "$LOG"
F
chmod +x "$T/fake"; export LOG
export RETROFORGE_BACKGROUND_CTL="$T/fake ctl" RETROFORGE_BACKGROUND_RUN="$T/fake run"
MARK="$XDG_RUNTIME_DIR/retroforge/playing"

CASE=freeze
"$CLI" freeze
check "mark written" '[ -e "$MARK" ]'
check "slice frozen" 'grep -qx "ctl freeze retroforge-background.slice" "$LOG"'
check "playing says yes" '"$CLI" playing'

CASE=run-waits
: > "$LOG"
"$CLI" run --wait -p Nice=10 -- echo hi &
pid=$!
sleep 0.5
check "nothing started while a game runs" '! grep -q "^run" "$LOG"'
"$CLI" thaw
wait "$pid"
check "mark gone" '[ ! -e "$MARK" ]'
check "slice thawed" 'grep -qx "ctl thaw retroforge-background.slice" "$LOG"'
check "started after the thaw, options passed" 'grep -qx "run --wait -p Nice=10 -- echo hi" "$LOG"'
check "playing says no" '! "$CLI" playing'

CASE=run-default
: > "$LOG"
unset RETROFORGE_BACKGROUND_RUN
PATH="$T/bin:$PATH"; mkdir -p "$T/bin"; cp "$T/fake" "$T/bin/systemd-run"
"$CLI" run -- true
check "systemd-run in the slice" 'grep -qx -- "--user --quiet --collect --slice=retroforge-background.slice -- true" "$LOG"'

CASE=end
# A fake systemctl whose thaw lets a stopped process go on and whose freeze is only logged: TERM reaches a
# frozen process no other way.
cat > "$T/ctl" <<'F'
#!/bin/sh
echo "$*" >> "$LOG"
[ "$1" != thaw ] || kill -CONT "$HELD" 2>/dev/null || true
F
chmod +x "$T/ctl"
end_held() {  # a frozen process that notes its TERM and ends
  bash -c 'trap "echo term >> \"$0\"; exit 0" TERM; echo up > "$0.up"; while :; do sleep 0.05; done' "$T/held" &
  HELD=$!; export HELD
  while [ ! -e "$T/held.up" ]; do sleep 0.05; done
  rm -f "$T/held.up"; kill -STOP "$HELD"; : > "$LOG"
  ( RETROFORGE_BACKGROUND_CTL="$T/ctl" timeout 10 "$CLI" end "$HELD"; echo "$?" > "$T/rc" ) &
  END=$!; wait "$HELD" 2>/dev/null; wait "$END"
}
mkdir -p "${MARK%/*}"; : > "$MARK"
end_held
check "frozen work is thawed, so its TERM ends it" '[ "$(cat "$T/rc")" = 0 ] && [ "$(cat "$T/held")" = term ]'
check "frozen again after, as a game runs" '[ "$(tail -1 "$LOG")" = "freeze retroforge-background.slice" ] && head -1 "$LOG" | grep -q "^thaw "'
rm -f "$MARK" "$T/held"
end_held
check "no game runs: left thawed" '[ "$(cat "$T/held")" = term ] && ! grep -q "^freeze" "$LOG"'
: > "$LOG"
check "a pid already gone: nothing done" 'RETROFORGE_BACKGROUND_CTL="$T/ctl" "$CLI" end "$HELD" && [ ! -s "$LOG" ]'
check "end with no pid refused" '! "$CLI" end 2>/dev/null && ! "$CLI" end 12x 2>/dev/null'

CASE=usage
check "run with no command refused" '! "$CLI" run --wait -- 2>/dev/null'
check "unknown verb refused" '! "$CLI" nope 2>/dev/null'

CASE=wiring
S="$ROOT/rootfs/overlay"
check "session thaws at start" 'grep -q "\"\$BACKGROUND\" thaw" "$S/usr/bin/retroforge-session"'
check "offline (exit 4) is no failed scheduled update" '[[ $(grep -c "unit=retroforge-store-update -p SuccessExitStatus=4 " "$S/usr/bin/retroforge-session") == 2 ]]'
check "scheduled update through it" 'grep -q "\$BACKGROUND run --wait --unit=retroforge-store-update" "$S/usr/bin/retroforge-session"'
check "shader fetch through it" 'grep -q "\[BACKGROUND, \"run\", \"--\"\]" "$S/usr/bin/retroforge-steam-direct"'
check "a launch ends what holds its game through it" 'grep -q "\[BACKGROUND, \"end\", str(pid)\]" "$S/usr/lib/retroforge/python/waits.py"'
check "store art through it" 'grep -q "Spawn.run(BACKGROUND, \[\"run\", \"--\", tool, store, \"art\"\])" "$ROOT/apps/ogui-retroforge-plugin/plugin/library_store.gd"'
check "plugin freezes on launches" 'grep -q "background_freeze.gd" "$ROOT/apps/ogui-retroforge-plugin/plugin/plugin.gd"'
check "scheduled run waits for the mark" 'grep -q "scheduled and os.path.exists(PLAYING)" "$S/usr/lib/retroforge/store"'

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
