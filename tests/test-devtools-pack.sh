#!/usr/bin/env bash
# Offline test of /usr/lib/retroforge/devtools-pack: which developer tools pack it merges, which it
# refuses, and that unmerge undoes only its own link.
#
#   tests/test-devtools-pack.sh
#
# systemd-sysext and stat are stand-ins first on PATH. The fake stat reports root as the owner of
# every path except one with a ".player" file beside it, so the owner checks run without root.
# Run via `make test`.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/rootfs/devpack/devtools-pack"
UNIT="$ROOT/rootfs/devpack/retroforge-devtools-pack.service"
LIB="$ROOT/rootfs/lib-assemble-devpack.sh"
OVERLAY="$ROOT/rootfs/overlay"
[ -x "$SCRIPT" ] || { echo "missing or not executable: $SCRIPT" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat >"$T/bin/systemd-sysext" <<'SH'
#!/bin/sh
echo "$*" >>"$SYSEXT_LOG"
SH
cat >"$T/bin/stat" <<'SH'
#!/bin/sh
# stat -c %u|%A <path>
case "$2" in
  %u) if [ -e "$3.player" ]; then echo 1000; else echo 0; fi ;;
  %A) ls -ld "$3" | cut -c1-10 ;;
esac
SH
chmod 0755 "$T/bin/systemd-sysext" "$T/bin/stat"

LEVEL=0123456789abcdef
PACKS="$T/packs"
IMG="$PACKS/$LEVEL/retroforge-devtools.raw"
LINK="$T/run/extensions/retroforge-devtools.raw"

reset_pack() {
  rm -rf "$PACKS"
  mkdir -p "$PACKS/$LEVEL"
  printf 'pack' >"$IMG"
  chmod 0755 "$PACKS" "$PACKS/$LEVEL"
  chmod 0644 "$IMG"
  printf 'ID=retroforge\nVERSION_ID=dev\nSYSEXT_LEVEL=%s\n' "$LEVEL" >"$T/os-release"
}

run() {  # <verb>: output in $T/out, exit code in $rc, systemd-sysext calls in $T/sysext.log
  : >"$T/sysext.log"
  PATH="$T/bin:$PATH" SYSEXT_LOG="$T/sysext.log" PACKS="$PACKS" OS_RELEASE="$T/os-release" \
    LINK="$LINK" sh "$SCRIPT" "$1" >"$T/out" 2>&1
  rc=$?
}

refused() {  # the merge was refused: exit 1, no link, systemd-sysext not run
  run merge
  if [ "$rc" = 1 ] && [ ! -e "$LINK" ] && [ ! -L "$LINK" ] && [ ! -s "$T/sysext.log" ]; then
    ok "refused: $(cat "$T/out")"
  else
    bad "not refused (exit $rc, link $(readlink "$LINK" 2>/dev/null || echo none), sysext '$(cat "$T/sysext.log")')"
  fi
  rm -f "$LINK"
}

# =================================================================================================
CASE="merge"
reset_pack
run merge
[ "$rc" = 0 ] && [ "$(readlink "$LINK")" = "$IMG" ] && ok "links this level's pack into /run/extensions" \
  || bad "exit $rc, link -> '$(readlink "$LINK" 2>/dev/null)': $(cat "$T/out")"
[ "$(cat "$T/sysext.log")" = "refresh --no-reload" ] && ok "then systemd-sysext refresh --no-reload" \
  || bad "systemd-sysext ran with '$(cat "$T/sysext.log")'"

CASE="unmerge"
run unmerge
[ "$rc" = 0 ] && [ ! -L "$LINK" ] && [ "$(cat "$T/sysext.log")" = "refresh --no-reload" ] \
  && ok "removes the link and refreshes" || bad "exit $rc, link still there or no refresh: $(cat "$T/out")"
[ -f "$IMG" ] && ok "the pack itself stays in /home" || bad "unmerge removed the pack"

CASE="unmerge, nothing merged"
run unmerge
[ "$rc" = 0 ] && [ ! -s "$T/sysext.log" ] && ok "does nothing" || bad "exit $rc, sysext '$(cat "$T/sysext.log")'"

# =================================================================================================
CASE="no SYSEXT_LEVEL"
reset_pack
printf 'ID=retroforge\nVERSION_ID=dev\n' >"$T/os-release"
run merge
[ "$rc" = 0 ] && [ ! -L "$LINK" ] && [ ! -s "$T/sysext.log" ] && ok "nothing to merge, not an error" \
  || bad "exit $rc: $(cat "$T/out")"

CASE="no pack for this level"
reset_pack
printf 'ID=retroforge\nSYSEXT_LEVEL=fedcba9876543210\n' >"$T/os-release"
run merge
[ "$rc" = 0 ] && [ ! -L "$LINK" ] && [ ! -s "$T/sysext.log" ] && ok "a pack for another base is left alone" \
  || bad "exit $rc: $(cat "$T/out")"

# =================================================================================================
# systemd-sysext mounts the image as root: anything the player could swap is refused.
CASE="group-writable level directory"
reset_pack; chmod 0775 "$PACKS/$LEVEL"; refused
CASE="world-writable pack"
reset_pack; chmod 0646 "$IMG"; refused
CASE="world-writable packs directory"
reset_pack; chmod 0757 "$PACKS"; refused
CASE="pack owned by the player"
reset_pack; touch "$IMG.player"; refused
CASE="level directory owned by the player"
reset_pack; touch "$PACKS/$LEVEL.player"; refused
CASE="pack is a symlink"
reset_pack; mv "$IMG" "$T/elsewhere.raw"; ln -s "$T/elsewhere.raw" "$IMG"; refused

CASE="usage"
run frobnicate
[ "$rc" = 2 ] && ok "an unknown verb exits 2" || bad "exit $rc"

# =================================================================================================
CASE="unit"
grep -qx 'ExecStart=/usr/lib/retroforge/devtools-pack merge' "$UNIT" \
  && grep -qx 'ExecStop=/usr/lib/retroforge/devtools-pack unmerge' "$UNIT" \
  && grep -qx 'RemainAfterExit=yes' "$UNIT" && grep -qx 'RequiresMountsFor=/home' "$UNIT" \
  && ok "merges on start, unmerges on stop, after /home is mounted" \
  || bad "$(basename "$UNIT") does not run merge/unmerge as a remaining oneshot after /home"

# Dev images only: the assembler's dev gate installs the script, the switch's units, rule and
# retroforge-trace; the target wants the pack, and tracebox starts once it is merged.
CASE="dev images only"
TARGET="$ROOT/rootfs/devpack/retroforge-devtools.target"
grep -qF '"$stage/usr/lib/retroforge/devtools-pack"' "$LIB" \
  && grep -qF '"$dp/retroforge-devtools.target" "$dp"/retroforge-*.service' "$LIB" \
  && grep -qF '"$stage/usr/share/polkit-1/rules.d/50-retroforge-devtools.rules"' "$LIB" \
  && grep -qF '"$stage/usr/bin/retroforge-trace"' "$LIB" \
  && ok "lib-assemble-devpack.sh installs the script, the units, the polkit rule and retroforge-trace" \
  || bad "lib-assemble-devpack.sh misses the script, a unit, the polkit rule or retroforge-trace"
grep -q '^Wants=.*retroforge-devtools-pack.service' "$TARGET" \
  && grep -qx 'After=retroforge-devtools-pack.service' "$ROOT/rootfs/devpack/retroforge-traced.service" \
  && ok "the target wants the pack, and traced starts after it is merged" \
  || bad "the target does not want the pack, or traced is not ordered after it"
for u in retroforge-traced retroforge-traced-probes; do
  grep -qx 'ConditionPathExists=/usr/bin/tracebox' "$ROOT/rootfs/devpack/$u.service" \
    && ok "$u is skipped when no pack brought tracebox (no restart loop on a missing ExecStart)" \
    || bad "$u starts without tracebox and fails five times a boot"
done
[ -z "$(find "$OVERLAY" \( -name 'devtools-pack' -o -name 'retroforge-devtools*' -o -name 'retroforge-traced*' \
         -o -name 'retroforge-pps-producer*' -o -name 'retroforge-trace' \) 2>/dev/null)" ] \
  && ok "the release overlay carries none of it" || bad "a developer-tools file is in rootfs/overlay"
awk '/^if \[ "\$\{RETROFORGE_DEV:-\}" = "1" \]; then$/ {d=1} d && /lib-assemble-devpack.sh/ {print "gated"} /^fi$/ {d=0}' \
  "$ROOT/rootfs/assemble-rootfs.sh" | grep -q gated \
  && ok "assemble-rootfs.sh sources it inside the RETROFORGE_DEV gate" \
  || bad "assemble-rootfs.sh sources lib-assemble-devpack.sh outside the RETROFORGE_DEV gate"

# The freedreno register database goes in plain: cffdump/crashdec's libxml2 opens no gzip.
CASE="register database"
REG="$(mktemp -d)"
mkdir -p "$REG/usr/share/freedreno/registers/adreno"
printf '<x/>\n' | gzip >"$REG/usr/share/freedreno/registers/adreno/a6xx.xml.gz"
LINE="$(grep -F 'usr/share/freedreno' "$LIB" | grep -F 'gzip -d')"
[ -n "$LINE" ] && (tree="$REG"; eval "$LINE")
[ -f "$REG/usr/share/freedreno/registers/adreno/a6xx.xml" ] \
  && [ ! -e "$REG/usr/share/freedreno/registers/adreno/a6xx.xml.gz" ] \
  && ok "the pack unpacks the freedreno register database" \
  || bad "the freedreno register database stays gzipped in the pack"
rm -rf "$REG"

echo "devtools-pack: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
