#!/usr/bin/env bash
# Offline test for chown_shared in packages/build-overlay.sh: how a package build's container hands
# the shared caches (/ccache, /gocache) to its builder user while the builds beside it use them.
#
#   tests/test-overlay-cache-chown.sh
#
# WHY: ccache creates and deletes lock and temp files in the shared cache all the time (Go its
# .partial and .tmp files), and the `chown -R builder /ccache` this replaced failed the whole build
# when a file it had listed was gone before it chowned it: mangohud beside mesa on an empty cache,
# 2026-12-16, "changing ownership of '/ccache/9/stats.lock': No such file or directory". A file that
# vanished needs no owner. Any other error (EPERM, a read-only mount) must still fail the build.
#
# HOW: the function is cut out of the shipped container script and sourced. find is a stub on PATH
# that records how it was called and plays back the stderr lines and exit code a case gives it. The
# race itself is GNU find's and chown's, so what is asserted here is the call (only what is not the
# builder's yet, no symlink followed, readdir races ignored, C locale for the messages) and which
# errors fail the build.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OVERLAY="$ROOT/packages/build-overlay.sh"

PASS=0; FAIL=0; CASE=""; SB=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

func=$(sed -n '/^      chown_shared() {/,/^      }$/p' "$OVERLAY")
[ -n "$func" ] || { echo "no chown_shared in $OVERLAY" >&2; exit 1; }

sandbox() {  # <find exit code> [stderr lines find prints, one per argument]
  SB="$(mktemp -d)"
  mkdir -p "$SB/bin" "$SB/cache"
  printf '%s\n' "$1" >"$SB/rc"; shift
  : >"$SB/err"; [ $# -eq 0 ] || printf '%s\n' "$@" >"$SB/err"
  cat >"$SB/bin/find" <<EOF
#!/bin/bash
printf '%s\n' "\$@" >"$SB/args"
printf '%s\n' "\${LC_ALL:-}" >"$SB/lc"
cat "$SB/err" >&2
exit \$(cat "$SB/rc")
EOF
  chmod +x "$SB/bin/find"
}

run() {  # chown_shared on the sandbox cache (or $1); stdout+stderr to $SB/out
  (
    PATH="$SB/bin:$PATH"
    eval "$func"
    chown_shared "${1:-$SB/cache}"
  ) >"$SB/out" 2>&1
}

# =================================================================================================
CASE="nothing to do"
sandbox 0
run; rc=$?
[ "$rc" -eq 0 ] && ok "returns 0" || bad "returned $rc"
[ ! -s "$SB/out" ] && ok "says nothing" || bad "output: $(cat "$SB/out")"
want="$SB/cache
-ignore_readdir_race
!
-user
builder
-exec
chown
-h
builder
{}
+"
[ "$(cat "$SB/args")" = "$want" ] \
  && ok "find walks the cache, ignores readdir races, chowns only what is not the builder's, -h" \
  || bad "find was called with: $(tr '\n' ' ' <"$SB/args")"
[ "$(cat "$SB/lc")" = C ] && ok "C locale, so the ENOENT text is the one matched" || bad "LC_ALL=$(cat "$SB/lc")"
rm -rf "$SB"

CASE="files vanished mid-walk"
sandbox 1 "chown: changing ownership of '/ccache/9/stats.lock': No such file or directory" \
          "chown: cannot access '/ccache/9/stats.alive': No such file or directory" \
          "find: '/gocache/mod/example.com/x@v1.2.3.tmp-42': No such file or directory"
run; rc=$?
[ "$rc" -eq 0 ] && ok "returns 0 (the case that failed mangohud's build)" || bad "returned $rc: $(cat "$SB/out")"
[ ! -s "$SB/out" ] && ok "prints nothing for them" || bad "output: $(cat "$SB/out")"
rm -rf "$SB"

CASE="a real error among vanished files"
sandbox 1 "chown: changing ownership of '/ccache/9/stats.lock': No such file or directory" \
          "chown: changing ownership of '/ccache/3/ab': Operation not permitted"
run; rc=$?
[ "$rc" -ne 0 ] && ok "fails" || bad "returned 0"
grep -q "/ccache/3/ab': Operation not permitted" "$SB/out" && ok "prints the real error" || bad "output: $(cat "$SB/out")"
grep -q 'stats.lock' "$SB/out" && bad "prints the vanished file too" || ok "not the vanished file"
grep -q '^\[overlay\] could not give .* to the builder (find exit 1)$' "$SB/out" \
  && ok "says which cache it could not give" || bad "output: $(cat "$SB/out")"
rm -rf "$SB"

CASE="read-only cache"
sandbox 1 "chown: changing ownership of '/ccache': Read-only file system"
run; rc=$?
[ "$rc" -ne 0 ] && ok "fails" || bad "returned 0"
rm -rf "$SB"

CASE="find fails with no message"
sandbox 137
run; rc=$?
[ "$rc" -ne 0 ] && ok "fails (a killed find is not a clean walk)" || bad "returned 0"
grep -q '(find exit 137)' "$SB/out" && ok "with find's exit code" || bad "output: $(cat "$SB/out")"
rm -rf "$SB"

CASE="a warning on success"
sandbox 0 "find: warning: something odd"
run; rc=$?
[ "$rc" -eq 0 ] && ok "returns 0" || bad "returned $rc"
grep -q 'something odd' "$SB/out" && ok "passes the warning on" || bad "output: $(cat "$SB/out")"
rm -rf "$SB"

CASE="cache not mounted"
sandbox 0
run "$SB/missing"; rc=$?
[ "$rc" -ne 0 ] && ok "fails" || bad "returned 0"
[ ! -e "$SB/args" ] && ok "without walking anything" || bad "find ran: $(tr '\n' ' ' <"$SB/args")"
rm -rf "$SB"

# =================================================================================================
CASE="the container script"
grep -q '^        chown_shared /ccache$' "$OVERLAY" && ok "/ccache goes through chown_shared" || bad "no chown_shared /ccache"
grep -q '^        chown_shared /gocache$' "$OVERLAY" && ok "/gocache goes through chown_shared" || bad "no chown_shared /gocache"
grep -Eq 'chown -R builder /(ccache|gocache)' "$OVERLAY" && bad "a chown -R of a shared cache is left" \
  || ok "no chown -R of a shared cache is left"
# The function sits inside the single-quoted `bash -c '...'` script: an apostrophe ends it early.
case "$func" in *"'"*) bad "chown_shared has an apostrophe, which ends the bash -c script" ;;
                *) ok "chown_shared has no apostrophe (it lives inside bash -c '...')" ;; esac

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
