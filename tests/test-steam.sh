#!/usr/bin/env bash
# Offline test for /usr/bin/steam and /usr/lib/retroforge/steam-bootstrap: how the image provides the
# `steam` the OpenGamepadUI Steam plugin launches games with.
#
#   tests/test-steam.sh
#
# WHY THIS EXISTS. Neither is exercised before a player picks a Steam game, and each rule below fails
# as a game that never starts, a black screen, a half-set-up client that looks ready, or a ~631 MB
# surprise download:
#   the pin (steam.pin): names CHANNELS, not versions; the client channel is a steamdeck_ line,
#     because the plugin starts the client with -steamdeck.
#   bootstrap, client:
#   - reads steam_client_<client_channel>_linuxarm64 and installs Valve's arm64 client binaries,
#     refusing them unless the manifest's sha256 matches;
#   - writes package/beta = the channel when it installs the client and when the file is missing,
#     and otherwise leaves it to the client;
#   - unpacks Valve's zips correctly: '\' separators, no execute bits in the zip, Unix symlinks;
#   - a failed download leaves no half-set-up client and no temp files, and never touches the
#     player's other files in the Steam folder;
#   - refuses a zip path or symlink that leaves its folder;
#   - downloads no Steam Runtime, and removes the one earlier builds installed.
#   wrapper:
#   - runs steamrtarm64/steam raw on the host (no runtime container: games' pressure-vessel cannot
#     start nested in it) with the plugin's arguments, from steamrtarm64 with its own libraries first
#     on LD_LIBRARY_PATH, and starts it again on exit 42 (after an update); a game's launch asks
#     shader-replay about the game first (not Steam Client's install's run of the client);
#   - points ~/.steam/steam and ~/.steam/root at the client, and the links Valve's steam.sh makes;
#   - drops a D-Bus address that is not ours, and the STEAM_RUNTIME variables;
#   - runs steam-shader-background apply before the client starts (the install's run too), and
#     not before a game started without the client;
#   - a failed bootstrap is exit 1 without running anything.
#   Steam's launches (retroforge-steam-keep): a game's launch is Steam's own reaper for its app id
#   (never OGUI's reaper, which takes the same arguments); end, pause and resume reach it and
#   everything under it, and `ui` the games started from Steam's own UI. Nothing of Steam's runs in
#   the background: the client runs with its launch only.
#   sweep: with no client running, the shared memory earlier clients left in /dev/shm goes, before the
#   wrapper starts a client; segments a process maps or holds open, other files, and everything
#   while a client runs, stay.
#   Steam Client's install (steam-install) through the wrapper: the client's update runs in the
#   install's own process tree, its lines on the install's bar; and not at all while a client runs
#   (Steam opened during the install), which updates itself. While the install holds its lock, the wrapper
#   starts nothing but the install's own run of the client.
# Valve's servers are replaced by file:// URLs: $CDN for the client.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOOT="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-bootstrap"
WRAP="$ROOT/rootfs/overlay/usr/bin/steam"
PIN_REAL="$ROOT/rootfs/overlay/usr/share/retroforge/steam/steam.pin"
for f in "$BOOT" "$WRAP" "$PIN_REAL"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

mode() { python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$1"; }
sha()  { python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$1"; }
zeros() { printf '0%.0s' {1..64}; }

CDN="$T/cdn"; mkdir -p "$CDN"            # media.steampowered.com/client
DATA="$T/home/.local/share"
STEAM_ROOT="$DATA/Steam"
CLIENT="$STEAM_ROOT/steamrtarm64/steam"
BETA="$STEAM_ROOT/package/beta"
OLD_RT="$DATA/retroforge/steam-runtime"   # where earlier builds kept the Steam Runtime
PIN="$T/steam.pin"
CHAN=steamdeck_rftest

mkpin() {  # mkpin [extra lines...]
  { printf '# a test pin\nclient_channel: %s\n' "$CHAN"
    [ $# -gt 0 ] && printf '%s\n' "$@"
  } >"$PIN"
}
mkclient() {  # mkclient <zip> [extra member] : the client binaries as Valve zips them
  python3 - "$1" "${2:-}" <<'PY'
import stat, sys, zipfile
path, extra = sys.argv[1:3]
def add(z, name, data=b"", mode=stat.S_IFREG | 0o666, system=0):
    i = zipfile.ZipInfo(name); i.create_system = system; i.external_attr = mode << 16
    z.writestr(i, data)
with zipfile.ZipFile(path, "w") as z:
    add(z, "steamrtarm64\\libs/", mode=stat.S_IFDIR)
    add(z, "steamrtarm64/builddate.txt", b"Oct 13 2026\n")
    add(z, "steamrtarm64/steam", b"\x7fELF arm64 steam\n")
    add(z, "steamrtarm64/steamwebhelper.sh", b"#!/bin/bash\nexec ./steamwebhelper\n")
    add(z, "steamrtarm64\\libs\\libcurl.so", b"libcurl.so.4.8.0", stat.S_IFLNK | 0o755, 3)
    add(z, "steamrtarm64/libs/libcurl.so.4.8.0", b"\x7fELF arm64 libcurl\n")
    if extra:
        add(z, extra, b"evil\n")
PY
}
mkmanifest() {  # mkmanifest <client zip> [sha2] [channel]: a channel's manifest, with a decoy package first
  local file="bins_linuxarm64_linuxarm64.zip.$(basename "$1")"
  cp "$1" "$CDN/$file"
  cat >"$CDN/steam_client_${3:-$CHAN}_linuxarm64" <<EOF
"linuxarm64"
{
	"version"		"1791918634"
	"bins_sdk_linuxarm64_linuxarm64"
	{
		"file"		"bins_sdk_linuxarm64_linuxarm64.zip.decoy"
		"size"		"1"
		"sha2"		"0000000000000000000000000000000000000000000000000000000000000000"
	}
	"bins_linuxarm64_linuxarm64"
	{
		"file"		"$file"
		"size"		"$(wc -c <"$1" | tr -d ' ')"
		"sha2"		"${2:-$(sha "$1")}"
	}
}
EOF
}
boot() {  # boot [VAR=value...]: `steam-bootstrap --install`, as steam-install runs it
  OUT="$(env -u RETROFORGE_STEAM_PROGRESS HOME="$T/home" XDG_DATA_HOME="$DATA" \
         RETROFORGE_STEAM_PIN="$PIN" RETROFORGE_STEAM_CDN="file://$CDN" "$@" python3 "$BOOT" --install 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
bootn() {  # bootn [VAR=value...]: plain `steam-bootstrap`, as /usr/bin/steam runs it on every start
  OUT="$(env -u RETROFORGE_STEAM_PROGRESS HOME="$T/home" XDG_DATA_HOME="$DATA" \
         RETROFORGE_STEAM_PIN="$PIN" RETROFORGE_STEAM_CDN="file://$CDN" "$@" python3 "$BOOT" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
leftovers() { find "$DATA" -name '.retroforge-bootstrap-*' | head -3; }

# ================================================================================================
CASE="the real pin"
python3 - "$PIN_REAL" <<'PY' && ok "a channel only: a steamdeck_ client line, no version, no runtime" \
  || bad "the image's steam.pin is malformed"
import re, sys
t = open(sys.argv[1]).read()
field = lambda k: (re.search(rf"^{k}:[ \t]*(\S+)", t, re.M) or [None, None])[1]
# -steamdeck (the plugin's flag) keeps a steamdeck_ line; any other gets repointed at ~631 MB.
assert re.fullmatch(r"steamdeck_[a-z0-9_]+", field("client_channel") or ""), field("client_channel")
for k in ("version", "url", "sha256"):
    assert field(k) is None, f"{k} pins a version"
for k in ("runtime_base", "runtime_channel", "runtime_snapshot"):
    assert field(k) is None, f"{k}: the client runs without a Steam Runtime"
PY

CASE="fresh card, not installed"
mkpin
mkclient "$T/client.zip"; mkmanifest "$T/client.zip"
bootn
[ "$RC" = 10 ] && [ -z "$OUT" ] && grep -q "Steam Client is not installed: install it from Main menu > Emulators > Steam Client" <<<"$ERR" \
  && ok "without --install: exit 10, says where Steam Client is installed" || bad "rc=$RC out=$OUT err=$ERR"
[ ! -e "$STEAM_ROOT/steamrtarm64" ] && ok "and downloads nothing" || bad "$(ls -la "$STEAM_ROOT" 2>&1 | head)"
OUT="$(python3 "$BOOT" --bogus 2>"$T/err")"; RC=$?
[ "$RC" = 2 ] && grep -q "usage: steam-bootstrap \[--install\]" "$T/err" && ok "an unknown argument: exit 2" || bad "rc=$RC $(cat "$T/err")"

CASE="fresh card"
boot RETROFORGE_STEAM_PROGRESS=1
[ "$RC" = 0 ] && [ "$OUT" = "$CLIENT" ] && ok "exit 0, prints the client's path" || bad "rc=$RC out=$OUT err=$ERR"
[ -f "$CLIENT" ] && [ "$(mode "$CLIENT")" = 755 ] \
  && ok "the client binary is in place, 0755 although the zip says 0666" || bad "steam: $(ls -la "$STEAM_ROOT/steamrtarm64" 2>&1)"
[ "$(mode "$STEAM_ROOT/steamrtarm64/steamwebhelper.sh")" = 755 ] && [ "$(mode "$STEAM_ROOT/steamrtarm64/builddate.txt")" = 644 ] \
  && ok "#! scripts 0755, data 0644" || bad "modes: sh=$(mode "$STEAM_ROOT/steamrtarm64/steamwebhelper.sh") txt=$(mode "$STEAM_ROOT/steamrtarm64/builddate.txt")"
[ -d "$STEAM_ROOT/steamrtarm64/libs" ] && [ "$(readlink "$STEAM_ROOT/steamrtarm64/libs/libcurl.so")" = libcurl.so.4.8.0 ] \
  && ok "'\\' separators become folders, and link entries become symlinks" || bad "libs: $(ls -la "$STEAM_ROOT/steamrtarm64/libs" 2>&1)"
[ -z "$(find "$STEAM_ROOT" -name '*\\*')" ] && ok "no file has a '\\' in its name" || bad "$(find "$STEAM_ROOT" -name '*\\*')"
[ "$(cat "$BETA" 2>/dev/null)" = "$CHAN" ] && ok "package/beta names the pinned channel" || bad "beta: $(cat "$BETA" 2>&1)"
[ -z "$(leftovers)" ] && ok "no temporary folders left" || bad "left: $(leftovers)"
[ ! -e "$OLD_RT" ] && ok "no Steam Runtime is downloaded" || bad "$(ls -la "$OLD_RT")"
grep -q "Steam client from $CHAN" <<<"$ERR" && ok "says on stderr what it downloads, and from which channel" || bad "stderr: $ERR"
CZ="$(wc -c <"$T/client.zip" | tr -d ' ')"
grep -qx "steam-bootstrap: progress $CZ $CZ" <<<"$ERR" && [ "$(grep -c "^steam-bootstrap: progress " <<<"$ERR")" -ge 1 ] \
  && ok "RETROFORGE_STEAM_PROGRESS=1: progress lines, ending at the download's total" || bad "stderr: $ERR"
bootn
[ "$RC" = 0 ] && [ "$OUT" = "$CLIENT" ] && ok "installed: a plain start (steam's) prints the client's path" || bad "rc=$RC out=$OUT err=$ERR"
! grep -q "progress" <<<"$ERR" && ok "and no progress lines without the variable" || bad "stderr: $ERR"

CASE="installed, offline"
mv "$CDN" "$CDN.off"
bootn
[ "$RC" = 0 ] && [ "$OUT" = "$CLIENT" ] && [ -z "$ERR" ] && ok "a start reads nothing from the network, and says nothing" || bad "rc=$RC out=$OUT err=$ERR"
boot
[ "$RC" = 0 ] && [ "$OUT" = "$CLIENT" ] && [ -z "$ERR" ] && ok "nor does --install once the client is there" || bad "rc=$RC out=$OUT err=$ERR"
mv "$CDN.off" "$CDN"

CASE="a Steam Runtime from an earlier build"
mkdir -p "$OLD_RT/3c.0.20260824.1/steam-runtime-steamrt-arm64"
printf '#!/bin/sh\n' >"$OLD_RT/3c.0.20260824.1/steam-runtime-steamrt-arm64/run"
bootn
[ "$RC" = 0 ] && [ "$OUT" = "$CLIENT" ] && [ ! -e "$OLD_RT" ] && grep -q "removed $OLD_RT: the client runs without it now" <<<"$ERR" \
  && ok "removed on the next start, and said so" || bad "rc=$RC out=$OUT err=$ERR $(ls -la "$OLD_RT" 2>&1)"
bootn
[ "$RC" = 0 ] && [ -z "$ERR" ] && ok "and nothing said after that" || bad "rc=$RC err=$ERR"

CASE="package/beta"
echo steamdeck_publicbeta >"$BETA"   # the client repointed itself
boot
[ "$RC" = 0 ] && [ "$(cat "$BETA")" = steamdeck_publicbeta ] && ok "left alone when present: the client owns it" || bad "rc=$RC beta=$(cat "$BETA") err=$ERR"
rm -f "$BETA"
bootn
[ "$RC" = 0 ] && [ "$(cat "$BETA" 2>/dev/null)" = "$CHAN" ] && ok "written again when missing, without a client download" \
  || bad "rc=$RC beta=$(cat "$BETA" 2>&1) err=$ERR"

CASE="the pin"
printf '# a test pin\n' >"$PIN"
boot
[ "$RC" = 1 ] && [ -z "$OUT" ] && grep -q "needs client_channel" <<<"$ERR" && ok "a pin without client_channel: exit 1" || bad "rc=$RC out=$OUT err=$ERR"
printf 'client_channel: ../evil\n' >"$PIN"
boot
[ "$RC" = 1 ] && grep -q "not a client channel" <<<"$ERR" && ok "a channel that is not a line name is refused" || bad "rc=$RC err=$ERR"
mkpin

CASE="client channel"
rm -rf "$STEAM_ROOT"; rm -f "$CDN"/steam_client_*
mkmanifest "$T/client.zip" "" steamdeck_otherline
boot
[ "$RC" = 1 ] && grep -q "steam_client_${CHAN}_linuxarm64" <<<"$ERR" && [ ! -e "$STEAM_ROOT/steamrtarm64" ] \
  && ok "only the pinned channel's manifest is read; a missing one is an error naming it" || bad "rc=$RC err=$ERR"
CHAN=steamdeck_otherline; mkpin
boot
[ "$RC" = 0 ] && [ -x "$STEAM_ROOT/steamrtarm64/steam" ] && [ "$(cat "$BETA" 2>/dev/null)" = steamdeck_otherline ] \
  && ok "steam_client_<channel>_linuxarm64 is built from the pin, and package/beta follows it" || bad "rc=$RC beta=$(cat "$BETA" 2>&1) err=$ERR"
CHAN=steamdeck_rftest; mkpin; mkmanifest "$T/client.zip"

CASE="client download, bad checksum"
rm -rf "$STEAM_ROOT/steamrtarm64"
mkdir -p "$STEAM_ROOT/steamapps/common/Game"; echo data >"$STEAM_ROOT/steamapps/common/Game/data"
mkclient "$T/client.zip"; mkmanifest "$T/client.zip" "$(printf 'f%.0s' {1..64})"
boot
[ "$RC" = 1 ] && grep -q "sha256 mismatch" <<<"$ERR" && ok "refused (exit 1)" || bad "rc=$RC err=$ERR"
[ ! -e "$STEAM_ROOT/steamrtarm64" ] && ok "no half-set-up client left" || bad "steamrtarm64 exists"
[ -f "$STEAM_ROOT/steamapps/common/Game/data" ] && ok "the player's games are untouched" || bad "games gone"
[ -z "$(leftovers)" ] && ok "no temporary folders left" || bad "left: $(leftovers)"

CASE="leftover from a failed attempt"
mkdir -p "$STEAM_ROOT/steamrtarm64"; echo stale >"$STEAM_ROOT/steamrtarm64/builddate.txt"
echo steamdeck_publicbeta >"$BETA"
mkmanifest "$T/client.zip"
boot
[ "$RC" = 0 ] && [ -x "$STEAM_ROOT/steamrtarm64/steam" ] && ! grep -q stale "$STEAM_ROOT/steamrtarm64/builddate.txt" \
  && ok "a steamrtarm64/ without the client is replaced" || bad "rc=$RC err=$ERR"
[ "$(cat "$BETA")" = "$CHAN" ] && ok "installing the client sets package/beta to the channel" || bad "beta: $(cat "$BETA")"
[ -f "$STEAM_ROOT/steamapps/common/Game/data" ] && ok "the player's games are untouched" || bad "games gone"

CASE="manifest without the package"
rm -rf "$STEAM_ROOT/steamrtarm64"
printf '"linuxarm64"\n{\n\t"version"\t\t"1"\n}\n' >"$CDN/steam_client_${CHAN}_linuxarm64"
boot
[ "$RC" = 1 ] && grep -q "lists no bins_linuxarm64_linuxarm64" <<<"$ERR" && ok "an error that names the package" || bad "rc=$RC err=$ERR"

CASE="unsafe zip"
mkclient "$T/evil.zip" "../../escaped"; mkmanifest "$T/evil.zip"
boot
[ "$RC" = 1 ] && grep -q "unsafe path" <<<"$ERR" && ok "a path leaving the folder is refused" || bad "rc=$RC err=$ERR"
[ -z "$(find "$T" -name escaped)" ] && [ ! -e "$STEAM_ROOT/steamrtarm64" ] && ok "and nothing was written" || bad "$(find "$T" -name escaped)"

CASE="offline on a fresh card"
rm -rf "$CDN" "$DATA"
boot
[ "$RC" = 1 ] && [ -z "$OUT" ] && grep -q "could not download" <<<"$ERR" && ok "exit 1, says what it could not fetch" || bad "rc=$RC out=$OUT err=$ERR"

# ================================================================================================
# The wrapper, with the bootstrap stubbed: it puts a fake client where the real one is, and that
# records how it was called.
W="$T/w"; mkdir -p "$W"
cat >"$W/client" <<EOF
#!/usr/bin/env bash
n=\$(( \$(cat "$W/count" 2>/dev/null || echo 0) + 1 )); echo "\$n" >"$W/count"
{ echo "args: \$*"; echo "cwd: \$PWD"; echo "dbus: \${DBUS_SESSION_BUS_ADDRESS-unset}"; echo "rt: \${STEAM_RUNTIME-unset}"
  echo "ld: \${LD_LIBRARY_PATH-unset}"; echo "core: \$(ulimit -c)"; } >"$W/call\$n"
codes=(\$(cat "$W/codes")); c="\${codes[\$((n-1))]:-0}"
[ -e "$W/say" ] && cat "$W/say"   # the real client's lines, for steam-install's cases
if [ "\$c" = S ]; then   # S: run until TERMed, like the real client
  trap 'echo term >"$W/term"; exit 143' TERM; echo \$\$ >"$W/runpid"
  while :; do sleep 0.1; done
fi
exit "\$c"
EOF
cat >"$W/bootstrap" <<EOF
#!/usr/bin/env bash
[ -e "$W/boot-fails" ] && { echo "steam-bootstrap: no network" >&2; exit 1; }
mkdir -p "\$RETROFORGE_STEAM_ROOT/steamrtarm64"
cp "$W/client" "\$RETROFORGE_STEAM_ROOT/steamrtarm64/steam"; echo "\$RETROFORGE_STEAM_ROOT/steamrtarm64/steam"
EOF
chmod +x "$W/client" "$W/bootstrap"
# The x86 guest and the DXVK-Sarek block have their own suites (test-steam-x86-guest.sh,
# test-steam-compat-tools.sh). Here they would reach the real helpers, and on a device start real
# downloads into the test's home (1.4 GB): RETROFORGE_STEAM_X86_GUEST=0 turns the guest off. Starting a
# game without the client
# has its own suite too (test-steam-direct.sh): RETROFORGE_STEAM_DIRECT_CLI names no such file, so every
# launch here goes to the client.
# Steam's launches: the real retroforge-steam-keep, over a fake /proc ($P: a process is its folder
# there) and stub systemctl, systemd-run and kill in $W/bin.
KEEP="$ROOT/rootfs/overlay/usr/bin/retroforge-steam-keep"
P="$W/proc"; SHMD="$W/shm"; mkdir -p "$P" "$W/bin" "$SHMD"
unset RETROFORGE_STEAM_INSTALL_RUN XDG_CONFIG_HOME OGUI_ID
cat >"$W/bin/systemctl" <<EOF
#!/usr/bin/env bash
echo "systemctl \$*" >>"$W/sysd.log"
case "\$*" in
  *is-active*retroforge-fexserver-*) [ -e "$W/fexunit-active" ] ;;
  *is-active*) [ -e "$W/unit-active" ] ;;
  *" stop "*) rm -f "$W/unit-active" ;;
esac
EOF
cat >"$W/bin/systemd-run" <<EOF
#!/usr/bin/env bash
case "\$*" in *--unit=retroforge-fexserver-*) printf '%s\n' "\$@" >"$W/fexrun.args"; touch "$W/fexunit-active"; exit 0 ;; esac
printf '%s\n' "\$@" >"$W/sdrun.args"
[ -e "$W/sdrun-fails" ] && { echo "Failed to connect to bus: No medium found" >&2; exit 1; }
touch "$W/unit-active"
EOF
cat >"$W/bin/fakekill" <<EOF
#!/usr/bin/env bash
sig=\$1; shift; echo "\$sig \$*" >>"$W/kills"
if [ "\$sig" = -TERM ]; then for p in "\$@"; do rm -rf "$P/\${p:?}"; done; fi
EOF
cat >"$W/bin/prlimit" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$W/prlimit.args"
EOF
chmod +x "$W/bin/systemctl" "$W/bin/systemd-run" "$W/bin/fakekill" "$W/bin/prlimit"
fakeproc() {  # fakeproc <pid> <ppid> <comm> <argv...>
  local pid=$1 ppid=$2 comm=$3; shift 3
  mkdir -p "$P/$pid"; echo "$comm" >"$P/$pid/comm"; printf '%s\0' "$@" >"$P/$pid/cmdline"
  echo "$pid ($comm) S $ppid $pid $pid 0 -1" >"$P/$pid/stat"
}
gone() { rm -rf "${P:?}/${1:?}"; }
until_true() { local _; for _ in $(seq 60); do eval "$1" && return 0; sleep 0.1; done; return 1; }
WENV=(env -u RETROFORGE_STEAM_ROOT -u XDG_DATA_HOME -u LD_LIBRARY_PATH HOME="$W/home" RETROFORGE_STEAM_BOOTSTRAP="$W/bootstrap"
      RETROFORGE_CPUINFO="$W/cpuinfo" RETROFORGE_STEAM_X86_GUEST=0 RETROFORGE_STEAM_DIRECT_CLI="$W/no-direct-cli"
      RETROFORGE_SHADER_REPLAY_CLI="$W/no-shader-cli" RETROFORGE_STEAM_SHADER_BG_CLI="$W/no-shader-bg-cli"
      PATH="$W/bin:$PATH" RETROFORGE_STEAM_KEEP_CLI="$KEEP" RETROFORGE_PROC="$P" RETROFORGE_STEAM_KEEP_KILL="$W/bin/fakekill"
      XDG_RUNTIME_DIR="$W/run" RETROFORGE_SHM="$SHMD")
KENV=(env HOME="$W/home" PATH="$W/bin:$PATH" RETROFORGE_PROC="$P" RETROFORGE_STEAM_KEEP_KILL="$W/bin/fakekill" XDG_RUNTIME_DIR="$W/run"
      RETROFORGE_SHM="$SHMD")
wrap() {  # wrap <exit codes of successive runs> [args...]
  echo "$1" >"$W/codes"; shift; rm -f "$W/count" "$W"/call*
  WOUT="$("${WENV[@]}" RETROFORGE_SHADER_REPLAY_CLI="${SHADER_CLI:-$W/no-shader-cli}" \
         RETROFORGE_STEAM_SHADER_BG_CLI="${SHADER_BG_CLI:-$W/no-shader-bg-cli}" bash "$WRAP" "$@" 2>"$W/err")"; WRC=$?
  WERR="$(cat "$W/err")"
}
WROOT="$W/home/.local/share/Steam"

CASE="wrapper: launch"
touch "$W/mybus"
DBUS_SESSION_BUS_ADDRESS="unix:path=$W/mybus" STEAM_RUNTIME=1 wrap 0 -gamepadui -silent steam://rungameid/42
[ "$WRC" = 0 ] && grep -qx "args: -noverifyfiles -gamepadui -silent steam://rungameid/42" "$W/call1" \
  && ok "runs steamrtarm64/steam itself, no runtime container, with the plugin's arguments and -noverifyfiles" \
  || bad "rc=$WRC $(cat "$W/call1" 2>&1) $WERR"
grep -qx "cwd: $WROOT/steamrtarm64" "$W/call1" && ok "from steamrtarm64 in the Steam folder (XDG default)" || bad "$(grep cwd "$W/call1")"
grep -qx "ld: $WROOT/steamrtarm64:$WROOT/steamrtarm64/video" "$W/call1" \
  && ok "LD_LIBRARY_PATH is the client's own libraries (libav*, libvpx)" || bad "$(grep ld: "$W/call1")"
[ "$(readlink "$W/home/.steam/steam")" = "$WROOT" ] && [ "$(readlink "$W/home/.steam/root")" = "$WROOT" ] \
  && ok "~/.steam/steam and ~/.steam/root point at it" || bad "links: $(ls -la "$W/home/.steam")"
grep -qx "dbus: unix:path=$W/mybus" "$W/call1" && ok "our own D-Bus address is kept" || bad "$(grep dbus "$W/call1")"
grep -qx "rt: unset" "$W/call1" && ok "STEAM_RUNTIME is unset" || bad "$(grep rt: "$W/call1")"
( ulimit -c unlimited 2>/dev/null; wrap 0 -gamepadui -silent steam://rungameid/42 )
grep -qx "core: 0" "$W/call1" && ok "no core files from the client or what it starts, whatever the session's limit" \
  || bad "$(grep core: "$W/call1")"
CCONF="$W/home/.config/retroforge/game-core-dumps.conf"; mkdir -p "$(dirname "$CCONF")"; echo "GAME_CORE_DUMPS=on" >"$CCONF"
( ulimit -c unlimited 2>/dev/null; wrap 0 -gamepadui -silent steam://rungameid/42 )
grep -qx "core: unlimited" "$W/call1" && ok "Settings > Developer > Game crash dumps on: the session's core limit" \
  || bad "Game crash dumps on: $(grep core: "$W/call1")"
rm -f "$CCONF"
[ -z "$WERR" ] && ok "nothing on stderr" || bad "stderr: $WERR"
[ "$(readlink "$W/home/.steam/bin64")" = "$WROOT/ubuntu12_64" ] && [ "$(readlink "$W/home/.steam/bin32")" = "$WROOT/ubuntu12_32" ] \
  && ok "~/.steam/bin64 and bin32 point at ubuntu12_64 and ubuntu12_32 (the overlay's preload paths)" || bad "links: $(ls -la "$W/home/.steam")"
[ "$(readlink "$W/home/.steam/sdkarm64")" = "$WROOT/linuxarm64" ] \
  && ok "~/.steam/sdkarm64 points at linuxarm64 (every game launches through its steam-launch-wrapper)" || bad "links: $(ls -la "$W/home/.steam")"

CASE="wrapper: Steam Client not installed"
cp "$W/bootstrap" "$W/bootstrap.real"
printf '#!/usr/bin/env bash\necho "steam-bootstrap: Steam Client is not installed: install it from Main menu > Emulators > Steam Client" >&2\nexit 10\n' >"$W/bootstrap"
wrap 0 steam://rungameid/42
[ "$WRC" = 1 ] && [ ! -e "$W/count" ] && ok "exit 1, the client is not started" || bad "rc=$WRC runs=$(cat "$W/count" 2>/dev/null)"
[ "$(grep -c . <<<"$WERR")" = 1 ] && grep -q "Main menu > Emulators > Steam Client" <<<"$WERR" \
  && ok "the bootstrap's one line says where to install it, and nothing more" || bad "stderr: $WERR"
mv "$W/bootstrap.real" "$W/bootstrap"

CASE="wrapper: LD_LIBRARY_PATH set"
echo 0 >"$W/codes"; rm -f "$W/count" "$W"/call*
"${WENV[@]}" LD_LIBRARY_PATH=/opt/x bash "$WRAP" 2>"$W/err"   # WENV unsets it, so it goes after
grep -qx "ld: $WROOT/steamrtarm64:$WROOT/steamrtarm64/video:/opt/x" "$W/call1" \
  && ok "the client's libraries come first, the caller's stay after them" || bad "$(grep ld: "$W/call1")"

CASE="wrapper: shader replay before a game"
printf '#!/usr/bin/env bash\necho "$*" >>"%s/shader.log"\n' "$W" >"$W/bin/shader-replay"; chmod +x "$W/bin/shader-replay"
rm -f "$W/shader.log"; SHADER_CLI="$W/bin/shader-replay" wrap 0 -gamepadui -silent steam://rungameid/42
[ "$(cat "$W/shader.log" 2>/dev/null)" = "steam 42" ] && grep -q "steam://rungameid/42" "$W/call1" \
  && ok "a game's launch asks shader-replay about it first, then starts as before" || bad "log: $(cat "$W/shader.log" 2>&1)"
rm -f "$W/shader.log"; SHADER_CLI="$W/bin/shader-replay" wrap 0 -gamepadui -silent
[ ! -e "$W/shader.log" ] && ok "no game in the launch: not asked" || bad "log: $(cat "$W/shader.log")"
rm -f "$W/shader.log"; RETROFORGE_STEAM_INSTALL_RUN=1 SHADER_CLI="$W/bin/shader-replay" wrap 0 -gamepadui -silent steam://rungameid/42
[ ! -e "$W/shader.log" ] && ok "Steam Client's install's run of the client: not asked" || bad "log: $(cat "$W/shader.log")"

CASE="wrapper: Steam's background shader processing"
# The stub says whether the client had started (call1) when it ran.
printf '#!/usr/bin/env bash\n[ -e "%s/call1" ] && w=after || w=before; echo "$* $w" >>"%s/shader-bg.log"\n' "$W" "$W" >"$W/bin/shader-bg"
chmod +x "$W/bin/shader-bg"
rm -f "$W/shader-bg.log"; SHADER_BG_CLI="$W/bin/shader-bg" wrap 0 -gamepadui -silent
[ "$(cat "$W/shader-bg.log" 2>/dev/null)" = "apply before" ] && [ -e "$W/call1" ] \
  && ok "steam-shader-background apply runs once, before the client starts" || bad "log: $(cat "$W/shader-bg.log" 2>&1)"
rm -f "$W/shader-bg.log"; RETROFORGE_STEAM_INSTALL_RUN=1 SHADER_BG_CLI="$W/bin/shader-bg" wrap 0 -gamepadui -silent
[ "$(cat "$W/shader-bg.log" 2>/dev/null)" = "apply before" ] && ok "Steam Client's install's run too" || bad "log: $(cat "$W/shader-bg.log" 2>&1)"

CASE="wrapper: foreign D-Bus"
DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/0/bus" wrap 0
grep -qx "dbus: unset" "$W/call1" && ok "a bus socket that is not ours is dropped" || bad "$(grep dbus "$W/call1")"

CASE="wrapper: client checksums"
wrap 0 -steamdeck -exitsteam
grep -qx "args: -steamdeck -exitsteam" "$W/call1" \
  && ok "Steam Client's install (-exitsteam) still verifies the files it installed: no -noverifyfiles" \
  || bad "$(cat "$W/call1" 2>&1)"
wrap 0 -verifyfiles steam://rungameid/1
grep -qx "args: -verifyfiles steam://rungameid/1" "$W/call1" && ok "nor a run asked to verify (-verifyfiles)" \
  || bad "$(cat "$W/call1" 2>&1)"

CASE="wrapper: update restart"
wrap "42 42 7" steam://rungameid/1
[ "$(cat "$W/count")" = 3 ] && [ "$WRC" = 7 ] && ok "exit 42 starts the client again; the final status is returned" || bad "runs=$(cat "$W/count") rc=$WRC"
grep -qx "args: -noverifyfiles steam://rungameid/1" "$W/call3" && ok "with the same arguments" || bad "$(cat "$W/call3")"

CASE="wrapper: stopped by a signal"
echo S >"$W/codes"; rm -f "$W/count" "$W"/call* "$W/term" "$W/runpid"
"${WENV[@]}" bash "$WRAP" steam://rungameid/1 2>"$W/err" &
wpid=$!
for _ in $(seq 50); do [ -s "$W/runpid" ] && break; sleep 0.1; done
kill -TERM "$wpid"; wait "$wpid"; WRC=$?
[ -e "$W/term" ] && ok "a TERM to the wrapper reaches the client" || bad "the client never got TERM"
[ "$WRC" = 143 ] && [ "$(cat "$W/count")" = 1 ] && ok "and the wrapper exits with its status, without restarting" \
  || bad "rc=$WRC runs=$(cat "$W/count")"
pid="$(cat "$W/runpid" 2>/dev/null)"
[ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && ok "nothing is left running" || { bad "client still running"; kill "$pid" 2>/dev/null; }

CASE="wrapper: bootstrap fails"
touch "$W/boot-fails"
wrap 0
[ "$WRC" = 1 ] && [ ! -e "$W/count" ] && grep -q "could not be set up" <<<"$WERR" && ok "exit 1, nothing run" || bad "rc=$WRC err=$WERR"
rm -f "$W/boot-fails"

CASE="wrapper: ~/.steam/steam is a real folder"
rm -f "$W/home/.steam/steam"; mkdir -p "$W/home/.steam/steam"
wrap 0
[ -d "$W/home/.steam/steam" ] && [ ! -L "$W/home/.steam/steam" ] && grep -q "leaving it alone" <<<"$WERR" \
  && ok "left alone, and said so" || bad "$(ls -la "$W/home/.steam")"
rmdir "$W/home/.steam/steam"

CASE="wrapper: SIGILL"
echo "Features	: fp asimd evtstrm crc32 cpuid" >"$W/cpuinfo"
wrap 132
[ "$WRC" = 132 ] && grep -q "kernel/patches/0025" <<<"$WERR" && ok "on a CPU without LSE it names the kernel patch" || bad "rc=$WRC err=$WERR"
echo "Features	: fp asimd evtstrm aes crc32 atomics fphp" >"$W/cpuinfo"
wrap 132
! grep -q "0025" <<<"$WERR" && ok "with LSE it does not" || bad "err=$WERR"

CASE="wrapper: the client fails"
wrap 1
[ "$WRC" = 1 ] && grep -q "the client exited with status 1" <<<"$WERR" && ok "a failed start is said" || bad "rc=$WRC err=$WERR"
wrap 0
! grep -q "exited with status" <<<"$WERR" && ok "a clean exit says nothing" || bad "err=$WERR"

# ================================================================================================
# Steam's launches (retroforge-steam-keep).
STEAM_REAPER="$WROOT/linuxarm64/reaper"
SLOG="$WROOT/logs/console_log.txt"   # Steam's own log: one line per step of a launch
reset_keep() {
  rm -f "$W/unit-active" "$W/sdrun.args" "$W/sdrun-fails" "$W/kills" "$W/sysd.log" "$W/count" "$W"/call* "$SLOG" "$WROOT/logs/webhelper.txt" "$W/fexrun.args" "$W/fexunit-active"
  rm -rf "$W/run/retroforge-steam-follow"
  local d; for d in "$P"/*; do [ -d "$d" ] && gone "${d##*/}"; done
  echo 0 >"$W/codes"
}
step() {  # step <appid> <step> [stamp]: a line of Steam's log, now unless stamped
  mkdir -p "${SLOG%/*}"
  printf '[%s] GameAction [AppID %s, ActionID 1] : LaunchApp changed task to %s with ""\n' "${3:-$(date '+%F %T')}" "$1" "$2" >>"$SLOG"
}
bg_wrap() {  # bg_wrap [VAR=value...] -- args...: the wrapper in the background, as OGUI's launch
  local -a vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  "${WENV[@]}" "${vars[@]}" bash "$WRAP" "$@" 2>"$W/err" &
  wpid=$!
}
finish() { until_true '! kill -0 "$wpid" 2>/dev/null'; wait "$wpid"; WRC=$?; }

CASE="keep: usage"
"${KENV[@]}" bash "$KEEP" sideways >/dev/null 2>&1; [ $? = 2 ] && ok "a bad invocation is exit 2" || bad "bad invocation"

CASE="keep: Steam's launches"
reset_keep
fakeproc 4242 1 reaper "$STEAM_REAPER" SteamLaunch AppId=42 -- "$WROOT/linuxarm64/steam-launch-wrapper" -- game
fakeproc 4343 1 reaper "$STEAM_REAPER" SteamLaunch AppId=43 -- game
fakeproc 5000 1 reaper /usr/share/opengamepadui/reaper SteamLaunch AppId=42 -- env steam steam://rungameid/42
fakeproc 5100 1 reaper "$STEAM_REAPER" SteamLaunch -- game AppId=42
fakeproc 5200 1 bash bash -c "reaper SteamLaunch AppId=42"
[ "$("${KENV[@]}" bash "$KEEP" games 42)" = 4242 ] \
  && ok "app 42's launch is Steam's reaper with AppId=42, not OGUI's reaper with the same arguments" \
  || bad "games 42: $("${KENV[@]}" bash "$KEEP" games 42 | tr '\n' ' ')"
[ "$("${KENV[@]}" bash "$KEEP" games | sort | tr '\n' ' ')" = "4242 4343 " ] \
  && ok "without an app id, every Steam launch; an AppId= after -- (the game's own argument) is none" \
  || bad "games: $("${KENV[@]}" bash "$KEEP" games | tr '\n' ' ')"

CASE="keep: ending a launch"
fakeproc 4244 4242 steam-launch-wr x; fakeproc 4245 4244 "game (main)" x; fakeproc 4300 1 other x
"${KENV[@]}" bash "$KEEP" end 42 2>"$W/kerr"
[ "$(cat "$W/kills" 2>/dev/null)" = "-TERM 4242 4244 4245" ] \
  && ok "TERM to Steam's reaper and everything under it, a command name with spaces and parens too" \
  || bad "kills: $(cat "$W/kills" 2>&1) $(cat "$W/kerr")"
[ -d "$P/4300" ] && [ -d "$P/4343" ] && [ -d "$P/5000" ] && ok "nothing else: another game, OGUI's reaper" || bad "$(ls "$P")"

CASE="keep: pausing a launch"
reset_keep
PQ="$W/run/retroforge-steam-pause"
fakeproc 4242 1 reaper "$STEAM_REAPER" SteamLaunch AppId=42 -- "$WROOT/linuxarm64/steam-launch-wrapper" -- game
fakeproc 4244 4242 steam-launch-wr x; fakeproc 4245 4244 "game (main)" x
fakeproc 4343 1 reaper "$STEAM_REAPER" SteamLaunch AppId=43 -- game
fakeproc 5000 1 reaper /usr/share/opengamepadui/reaper SteamLaunch AppId=42 -- env steam steam://rungameid/42
"${KENV[@]}" bash "$KEEP" pause 42 2>"$W/kerr"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$W/kills" 2>/dev/null)" = "-STOP 4242 4244 4245" ] \
  && ok "pause STOPs Steam's reaper and everything under it, not another game or OGUI's reaper" \
  || bad "rc=$rc kills: $(cat "$W/kills" 2>&1) $(cat "$W/kerr")"
rm -f "$W/kills"
"${KENV[@]}" bash "$KEEP" resume 42 2>"$W/kerr"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$W/kills" 2>/dev/null)" = "-CONT 4242 4244 4245" ] && [ ! -e "$PQ/42" ] \
  && ok "resume CONTs the same processes and clears the request" \
  || bad "rc=$rc kills: $(cat "$W/kills" 2>&1) $(ls "$PQ" 2>&1) $(cat "$W/kerr")"
rm -f "$W/kills"
"${KENV[@]}" bash "$KEEP" pause 44 2>"$W/kerr"; rc=$?
[ "$rc" = 1 ] && [ ! -e "$W/kills" ] && [ ! -e "$PQ/44" ] \
  && ok "exit 1 for an app with no launch running, and nothing is signalled" \
  || bad "rc=$rc kills: $(cat "$W/kills" 2>&1) $(ls "$PQ" 2>&1)"
# OGUI starts both in the background: hold the lock while a pause and then a resume are asked for.
exec 8>>"$PQ/lock"; flock 8
"${KENV[@]}" bash "$KEEP" pause 42 2>/dev/null & p1=$!
until_true '[ "$(cat "$PQ/42" 2>/dev/null)" = STOP ]'
"${KENV[@]}" bash "$KEEP" resume 42 2>/dev/null & p2=$!
until_true '[ "$(cat "$PQ/42" 2>/dev/null)" = CONT ]'
flock -u 8; exec 8>&-
wait "$p1" "$p2"
[ "$(cat "$W/kills" 2>/dev/null)" = "-CONT 4242 4244 4245" ] && [ ! -e "$PQ/42" ] \
  && ok "a pause and a resume started together end in the state asked for last, whichever ran first" \
  || bad "kills: $(cat "$W/kills" 2>&1) $(ls "$PQ" 2>&1)"

CASE="keep: games started from Steam's UI"
reset_keep
FQ="$W/run/retroforge-steam-follow"
fakeproc 4242 1 reaper "$STEAM_REAPER" SteamLaunch AppId=42 -- game
fakeproc 4244 4242 "game (main)" x
fakeproc 4343 1 reaper "$STEAM_REAPER" SteamLaunch AppId=43 -- game
fakeproc 4345 4343 "game (main)" x
fakeproc 6000 1 bash bash /usr/bin/steam steam://rungameid/42   # OGUI's launch of 42, still running
"${KENV[@]}" bash "$KEEP" follow 42 6000 2>"$W/kerr" && "${KENV[@]}" bash "$KEEP" follow 43 6999 2>>"$W/kerr"
[ "$(cat "$FQ/6000" 2>/dev/null)" = 42 ] && ok "follow records the app id under the launch's PID" || bad "$(ls "$FQ" 2>&1) $(cat "$W/kerr")"
[ "$("${KENV[@]}" bash "$KEEP" games ui | tr '\n' ' ')" = "4343 " ] && [ ! -e "$FQ/6999" ] \
  && ok "ui: the launches no live launch follows (a record of a gone launch does not count, and goes)" \
  || bad "games ui: $("${KENV[@]}" bash "$KEEP" games ui | tr '\n' ' ') $(ls "$FQ" 2>&1)"
"${KENV[@]}" bash "$KEEP" pause ui 2>"$W/kerr"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$W/kills" 2>/dev/null)" = "-STOP 4343 4345" ] && grep -q "paused the games started from Steam's UI (app 43)" "$W/kerr" \
  && ok "pause ui STOPs those, not the game OGUI follows" || bad "rc=$rc kills: $(cat "$W/kills" 2>&1) $(cat "$W/kerr")"
rm -f "$W/kills"
"${KENV[@]}" bash "$KEEP" resume ui 2>"$W/kerr"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$W/kills" 2>/dev/null)" = "-CONT 4343 4345" ] && ok "resume ui CONTs them" || bad "rc=$rc kills: $(cat "$W/kills" 2>&1)"
rm -f "$W/kills"
"${KENV[@]}" bash "$KEEP" end ui 2>"$W/kerr"
[ "$(cat "$W/kills" 2>/dev/null)" = "-TERM 4343 4345" ] && [ -d "$P/4242" ] && [ -d "$P/4244" ] \
  && ok "end ui ends them; the followed game runs on" || bad "kills: $(cat "$W/kills" 2>&1) $(cat "$W/kerr")"
rm -f "$W/kills"
"${KENV[@]}" bash "$KEEP" pause ui 2>"$W/kerr"; rc=$?
[ "$rc" = 1 ] && [ ! -e "$W/kills" ] && [ ! -s "$W/kerr" ] && ok "none left: exit 1, no signal and no line (asked at every menu over Steam's UI)" \
  || bad "rc=$rc kills: $(cat "$W/kills" 2>&1) err: $(cat "$W/kerr")"
"${KENV[@]}" bash "$KEEP" follow 42 x >/dev/null 2>&1; rc1=$?
"${KENV[@]}" bash "$KEEP" end uix >/dev/null 2>&1; rc2=$?
[ "$rc1" = 2 ] && [ "$rc2" = 2 ] && ok "a bad PID or app id is exit 2" || bad "follow rc=$rc1 end rc=$rc2"

CASE="wrapper: no unit"
reset_keep
wrap 0 -gamepadui -silent steam://rungameid/42
[ "$(cat "$W/count")" = 1 ] && [ ! -e "$W/sdrun.args" ] && [ "$WRC" = 0 ] \
  && ok "the client runs with the launch; no user unit" || bad "rc=$WRC runs=$(cat "$W/count" 2>&1) $WERR"

CASE="FEX: the game's FEXServer first"
reset_keep
mkdir -p "$W/fex/usr/bin" "$WROOT/steamapps/compatdata/42/fex-emu/AppConfig"; : >"$WROOT/steamapps/compatdata/42/fex-emu/Config.json"
FAC="$WROOT/steamapps/compatdata/42/fex-emu/AppConfig"; echo '{"Config": {"Multiblock": "1"}}' >"$FAC/bash.json"
printf '#!/bin/sh\n' >"$W/fex/usr/bin/FEXServer"; chmod +x "$W/fex/usr/bin/FEXServer"
fakeproc 4242 1 reaper "$STEAM_REAPER" SteamLaunch AppId=42 -- game
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -silent steam://rungameid/42
until_true '[ -e "$W/call1" ]'
A="$(cat "$W/fexrun.args" 2>/dev/null)"
grep -qx -- "--unit=retroforge-fexserver-42" <<<"$A" && grep -qx -- "--setenv=STEAM_COMPAT_DATA_PATH=$WROOT/steamapps/compatdata/42" <<<"$A" \
  && grep -qx -- "--setenv=FEX_PORTABLE=1" <<<"$A" && grep -qx -- "--user" <<<"$A" && grep -qx -- "SuccessExitStatus=1" <<<"$A" \
  && [ "$(tail -4 <<<"$A" | tr '\n' ' ')" = "$W/fex/usr/bin/FEXServer -f -p 60 " ] \
  && ok "a game FEX's tool has set up: its FEXServer starts first, a user unit, 60 s after its last client" || bad "$A"
[ -e "$W/fexunit-active" ] && [ -e "$W/call1" ] && ok "and the client still gets the launch" || bad "$(cat "$W/call1" 2>&1)"
[ "$(ls "$FAC" | wc -l)" = 54 ] && [ "$(cat "$FAC/x86_64-linux-gnu-capsule-capture-libs.json")" = '{"Config": {"Multiblock": "0"}}' ] \
  && [ "$(cat "$FAC/ld-linux-x86-64.so.2.json")" = '{"Config": {"Multiblock": "0"}}' ] \
  && ok "the runtime's x86 helpers run without Multiblock, a file each in the game's FEX folder" || bad "$(ls "$FAC")"
[ "$(cat "$FAC/bash.json")" = '{"Config": {"Multiblock": "1"}}' ] && ok "one already there (the player's own) is left as it is" || bad "$(cat "$FAC/bash.json")"
finish
rm -f "$W/fexrun.args" "$W/count" "$W"/call*
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -silent steam://rungameid/42
until_true '[ -e "$W/call1" ]'
[ ! -e "$W/fexrun.args" ] && ok "one already running is left as it is" || bad "started again: $(cat "$W/fexrun.args")"
finish
reset_keep; printf 'FEX describe\tFEX-2607\nFEX bash\t1cc4b93\n' >"$W/fex/VERSIONS.txt"
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -silent steam://rungameid/42
until_true '[ -e "$W/call1" ]'
[ -e "$W/fexrun.args" ] && ok "FEX-2607 (the tool's public branch): its FEXServer starts first" || bad "not started: $(cat "$W/err")"
finish
# From FEX 2611, Steam's FEX server manager deletes the server's socket at the session's end: one of
# ours stayed up, unreachable, and the next launch could not connect
reset_keep; rm -r "$FAC"; printf 'FEX describe\tFEX-2611.1\nFEX bash\t8f92e80\n' >"$W/fex/VERSIONS.txt"
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -silent steam://rungameid/42
until_true '[ -e "$W/call1" ]'
[ ! -e "$W/fexrun.args" ] && ok "FEX 2611 on: none (Steam's FEX server manager runs the server and deletes its socket)" || bad "started: $(cat "$W/fexrun.args")"
[ "$(cat "$FAC/ld-linux-x86-64.so.2.json" 2>/dev/null)" = '{"Config": {"Multiblock": "0"}}' ] \
  && ok "and the runtime's helpers still run without Multiblock" || bad "$(ls "$FAC" 2>&1)"
finish
rm -f "$W/fex/VERSIONS.txt"
reset_keep; rm -f "$WROOT/steamapps/compatdata/42/fex-emu/Config.json"; rm -r "$FAC"
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -silent steam://rungameid/42
until_true '[ -e "$W/call1" ]'
[ ! -e "$W/fexrun.args" ] && [ ! -e "$FAC" ] && ok "a game FEX's tool has not set up (a native one, Proton, a first launch): none, nor files" || bad "$(cat "$W/fexrun.args"; ls "$FAC")"
finish
reset_keep; : >"$WROOT/steamapps/compatdata/42/fex-emu/Config.json"
bg_wrap RETROFORGE_STEAM_FEX="$W/fex" -- -gamepadui -steamos3 steam://open/bigpicture
until_true '[ -e "$W/call1" ]'
[ ! -e "$W/fexrun.args" ] && [ ! -e "$FAC" ] && ok "nor for Steam's UI" || bad "$(cat "$W/fexrun.args"; ls "$FAC")"
finish
gone 4242; rm -rf "$WROOT/steamapps/compatdata/42/fex-emu"

# Sweep: four of Steam's segments in a stand-in /dev/shm, one mapped by process 8000 and one open in
# process 8100, beside a file of someone else's and one that is not Steam's.
SU=$(id -u)
reset_sweep() {
  reset_keep; rm -f "$W/home/.steam/steam.pid" "$SHMD"/*
  local n; for n in a1 b2 c3 d4; do head -c 4096 /dev/zero >"$SHMD/u$SU-Shm_$n"; done
  echo x >"$SHMD/u$((SU + 1))-Shm_e5"; echo x >"$SHMD/other"
  fakeproc 8000 1 steamwebhelper x; echo "7f00-7f01 rw-s 00000000 00:1a 77 $SHMD/u$SU-Shm_b2" >"$P/8000/maps"
  fakeproc 8100 1 reaper x; mkdir -p "$P/8100/fd"; ln -s "$SHMD/u$SU-Shm_c3" "$P/8100/fd/5"
}
left() { (cd "$SHMD" && LC_ALL=C ls | tr '\n' ' '); }

CASE="keep: sweep"
reset_sweep
"${KENV[@]}" bash "$KEEP" sweep 2>"$W/kerr"; RC=$?
[ "$RC" = 0 ] && [ "$(left)" = "other u$SU-Shm_b2 u$SU-Shm_c3 u$((SU + 1))-Shm_e5 " ] \
  && ok "no client: the segments no process uses go; mapped, open, someone else's and other files stay" || bad "rc=$RC left=$(left) $(cat "$W/kerr")"
grep -q "removed 2 segments of shared memory" "$W/kerr" && ok "and it is said" || bad "$(cat "$W/kerr")"
"${KENV[@]}" bash "$KEEP" sweep 2>"$W/kerr"
[ ! -s "$W/kerr" ] && ok "nothing left to remove: nothing said" || bad "$(cat "$W/kerr")"
reset_sweep; mkdir -p "$W/home/.steam"; echo 7000 >"$W/home/.steam/steam.pid"; fakeproc 7000 1 steam "$WROOT/steamrtarm64/steam"
"${KENV[@]}" bash "$KEEP" sweep 2>/dev/null
[ "$(left)" = "other u$SU-Shm_a1 u$SU-Shm_b2 u$SU-Shm_c3 u$SU-Shm_d4 u$((SU + 1))-Shm_e5 " ] \
  && ok "a client runs: nothing goes (it maps some of its own again later)" || bad "left=$(left)"
reset_sweep; fakeproc 7000 1 steam "$WROOT/steamrtarm64/steam"
"${KENV[@]}" bash "$KEEP" sweep 2>/dev/null
[ "$(left)" = "other u$SU-Shm_a1 u$SU-Shm_b2 u$SU-Shm_c3 u$SU-Shm_d4 u$((SU + 1))-Shm_e5 " ] \
  && ok "nor while a process called steam runs that steam.pid does not name" || bad "left=$(left)"

CASE="sweep: before the wrapper starts a client"
reset_sweep; gone 8000; gone 8100
wrap 0 -gamepadui
[ "$WRC" = 0 ] && [ "$(cat "$W/count")" = 1 ] && [ "$(left)" = "other u$((SU + 1))-Shm_e5 " ] \
  && ok "what earlier clients left is gone when the client starts" || bad "rc=$WRC left=$(left) $WERR"

# ================================================================================================
# Steam Client's install (steam-install install client) with this wrapper for its last stage, the
# client's own update (`steam -steamdeck -exitsteam`). On an ARMv8.0 CPU, so Steam's default Proton
# is applied after it. The other stages and their bar have their own suite (test-steam-install.sh).
INSTALL="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-install"
printf 'processor\t: 0\nFeatures\t: fp asimd evtstrm aes pmull sha1 sha2 crc32 cpuid\n' >"$W/v80"
printf '#!/usr/bin/env bash\necho "$*" >>"%s/proton.log"\n' "$W" >"$W/bin/proton"
printf '#!/usr/bin/env bash\necho "$*" >>"%s/steam-proton.log"; echo armv8\n' "$W" >"$W/bin/steam-proton"
chmod +x "$W/bin/proton" "$W/bin/steam-proton"
inst() {  # inst [VAR=value...]: the install, with an hour's UPDATE_TIMEOUT as 8 s
  local start=$SECONDS
  rm -rf "$W/proton.log" "$W/steam-proton.log" "$W/cache"
  IOUT="$("${WENV[@]}" RETROFORGE_STEAM_ROOT="$WROOT" XDG_CACHE_HOME="$W/cache" RETROFORGE_STEAM_WRAPPER="$WRAP" \
          RETROFORGE_CPUINFO="$W/v80" RETROFORGE_PROTON_CLI="$W/bin/proton" RETROFORGE_STEAM_PROTON_CLI="$W/bin/steam-proton" \
          RETROFORGE_STEAM_UPDATE_TIMEOUT=8 RETROFORGE_STEAM_DONE_GRACE=1 "$@" python3 "$INSTALL" install client 2>"$W/ierr")"; IRC=$?
  IERR="$(cat "$W/ierr")"; ITOOK=$((SECONDS - start))
}

CASE="install: Steam opened during the install"
reset_keep; mkdir -p "$W/home/.steam"; echo 7000 >"$W/home/.steam/steam.pid"
fakeproc 7000 1 steam "$WROOT/steamrtarm64/steam" -gamepadui
inst
[ "$IRC" = 0 ] && [ "$ITOOK" -lt 5 ] && [ ! -e "$W/call1" ] \
  && ok "a client a launch runs (~/.steam/steam.pid): no update run beside it either" || bad "rc=$IRC took $ITOOK s err=$IERR"
gone 7000; rm -f "$W/home/.steam/steam.pid"

CASE="install: no Steam running"
reset_keep
printf '[ 50%%] Downloading update (500 of 1,000 KB)...\n[2026-11-21 12:00:00] Update complete, launching...\n' >"$W/say"
inst
[ "$IRC" = 0 ] && grep -qx "args: -steamdeck -exitsteam" "$W/call1" 2>/dev/null && [ ! -e "$W/sdrun.args" ] \
  && ok "the update runs the client here, no user unit" \
  || bad "rc=$IRC took $ITOOK s systemd-run: $(cat "$W/sdrun.args" 2>&1) err=$IERR"
grep -q "Update complete" <<<"$IERR" && grep -qx "74%" <<<"$IOUT" \
  && ok "its lines reach the install: the bar follows its download (74% at half of it)" || bad "out=$(tr '\n' ' ' <<<"$IOUT")"
rm -f "$W/say"

# Steam started while the install runs (it holds ~/.cache/retroforge/steam-install.lock): $W/held
# exists while a stand-in holds it.
CASE="wrapper: during Steam Client's install"
LOCK="$W/cache/retroforge/steam-install.lock"
reset_keep; rm -rf "$W/cache"; mkdir -p "${LOCK%/*}"
python3 -c 'import fcntl, os, sys, time
f = open(sys.argv[1], "w"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close()
while os.path.exists(sys.argv[2]): time.sleep(0.05)' "$LOCK" "$W/held" &
hp=$!
until_true '[ -e "$W/held" ]'
XDG_CACHE_HOME="$W/cache" wrap 0 -gamepadui steam://open/bigpicture
[ "$WRC" = 1 ] && [ ! -e "$W/count" ] \
  && grep -q "Steam Client is still being installed: Main menu > Apps > Steam Client shows its progress" <<<"$WERR" \
  && ok "refused while the install holds its lock: exit 1, no client, and it says where the install is" \
  || bad "rc=$WRC runs=$(cat "$W/count" 2>/dev/null) err=$WERR"
XDG_CACHE_HOME="$W/cache" RETROFORGE_STEAM_INSTALL_RUN=1 wrap 0 -steamdeck -exitsteam
[ "$WRC" = 0 ] && grep -qx "args: -steamdeck -exitsteam" "$W/call1" 2>/dev/null \
  && ok "but the install's own run of the client goes on (RETROFORGE_STEAM_INSTALL_RUN=1)" || bad "rc=$WRC err=$WERR"
rm -f "$W/held"; wait "$hp"
XDG_CACHE_HOME="$W/cache" wrap 0 -gamepadui
[ "$WRC" = 0 ] && [ -e "$W/call1" ] && ok "once it is done (its lock file left, not held), Steam starts" || bad "rc=$WRC err=$WERR"
rm -rf "$W/cache"


echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
