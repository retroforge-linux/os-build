#!/usr/bin/env bash
# tv-commander (packages/tv-commander): what makes it start from OGUI, checked on the recipe.
#
# WHY THIS EXISTS. OGUI's desktop library lists a .desktop file only when its Categories hold Game,
# and launches its Exec split on spaces, with no shell. tv-commander builds its left pane's default
# from getenv("PWD"), which a process OGUI starts does not have: without PWD in the Exec it aborts
# at once (std::logic_error, seen under qemu with an empty environment). The build must fetch
# nothing (upstream's CMake FetchContents lunasvg at master).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG="$ROOT/packages/tv-commander/PKGBUILD"
PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }

# The .desktop and the prelude, as package() writes them.
desktop=$(sed -n '/tv-commander.desktop" <<.DESKTOP.$/,/^DESKTOP$/p' "$PKG" | sed '1d;$d')
prelude=$(sed -n '/retroforge.cfg" <<.CFG.$/,/^CFG$/p' "$PKG" | sed '1d;$d')

grep -qE '^PKGS=\(.* tv-commander( |\))' "$ROOT/rootfs/customize-base.sh" \
    && ok "in the image's PKGS" || bad "tv-commander is not in rootfs/customize-base.sh PKGS"
grep -qE '^tv-commander [^ ]+ aarch64 retroforge [0-9a-f]{64}$' "$ROOT/rootfs/manifest.lock" \
    && ok "locked as a retroforge row" || bad "no retroforge row for tv-commander in rootfs/manifest.lock"

grep -qE '^Categories=(.*;)?Game;' <<<"$desktop" \
    && ok "the .desktop is in Game, so OGUI lists it" || bad "the .desktop's Categories lack Game: OGUI skips it"
exec_line=$(grep '^Exec=' <<<"$desktop")
[[ $exec_line == "Exec=env PWD=/ tv-commander --config-prelude /usr/share/tv-commander/retroforge.cfg" ]] \
    && ok "Exec sets PWD and reads the RetroForge prelude" || bad "Exec is '$exec_line'"
grep -q 'install -Dm755 build/commander "${pkgdir}/usr/bin/tv-commander"' "$PKG" \
    && ok "the binary is installed as the name Exec runs" || bad "/usr/bin/tv-commander is not what package() installs"

grep -qx 'path_default=$HOME' <<<"$prelude" && grep -qx 'gamepad_open=A' <<<"$prelude" && grep -qx 'gamepad_parent=B' <<<"$prelude" \
    && ok "prelude: left pane in \$HOME, A opens, B goes up" || bad "prelude is: $prelude"

grep -q -- '-DFETCHCONTENT_FULLY_DISCONNECTED=ON' "$PKG" && grep -q -- '-DFETCHCONTENT_SOURCE_DIR_LUNASVG=' "$PKG" \
    && ok "lunasvg comes from the pinned tarball, nothing is fetched" || bad "the build may FetchContent lunasvg from the network"
grep -q -- '-DASAN=OFF' "$PKG" && grep -q -- '-DUBSAN=OFF' "$PKG" \
    && ok "sanitizers off (upstream turns them on outside Release)" || bad "ASAN/UBSAN not turned off"

printf '\n%s: %d passed, %d failed\n' "$(basename "$0")" "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
