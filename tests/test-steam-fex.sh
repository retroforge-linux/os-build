#!/usr/bin/env bash
# Offline test for /usr/bin/retroforge-steam-fex: the branch of Steam's FEX tool, which runs x86 Linux
# games (Settings > Games > "FEX for Linux games").
#
#   tests/test-steam-fex.sh
#
# WHY THIS EXISTS. Each rule below fails as a FEX the player did not choose, a download Steam puts off
# by hours, or a row that shows what is not installed:
#   status: nothing before Steam has installed the tool; then the branch its manifest names (public when
#     it names none), the installed tool's own FEX version, and the branches on offer (Stable, Beta,
#     Bleeding edge, each with the day Valve last built it; not the ones that name Stable's build, nor a
#     locked one); a tool put on another branch in Steam shows that one; and whether Steam is still to
#     install the branch;
#   status: the branches from steamcli (`apps info 3127680`) when it is signed in, kept a while, else from
#     the client's app cache;
#   set: only a branch on offer; through steamcli (`install 3127680 --os linux --branch B` into the tool's
#     library: no client runs in the background any more); it prints the new status; the branch it is on
#     already asks nothing; steamcli's error says why it did not;
#   never: while a program runs from the tool's folder (exit 3), or without a steamcli sign-in (exit 4).
# The fake steamcli does what steamcli does with the install: the branch in the tool's manifest and its
# build installed.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLI="$ROOT/rootfs/overlay/usr/bin/retroforge-steam-fex"
LIBRARY="$ROOT/rootfs/overlay/usr/lib/retroforge/steam-library"
for f in "$CLI" "$LIBRARY"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

H="$T/home"; S="$H/.local/share/Steam"; ACF="$S/steamapps/appmanifest_3127680.acf"; FEX="$S/steamapps/common/FEX-Emu"
mkdir -p "$S/steamapps" "$T/proc" "$T/run" "$T/sc" "$H/.steam"

# The tool as Steam installs it: manifest <branch|-> <buildid> <StateFlags> <FEX version>
manifest() {
  mkdir -p "$FEX"; printf 'FEX describe\t%s\nFEX bash\t8f92e80d\n' "$4" >"$FEX/VERSIONS.txt"
  { printf '"AppState"\n{\n\t"appid"\t\t"3127680"\n\t"name"\t\t"FEX"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"FEX-Emu"\n\t"buildid"\t\t"%s"\n' "$3" "$2"
    printf '\t"InstalledDepots"\n\t{\n\t\t"3127682"\n\t\t{\n\t\t\t"manifest"\t\t"6259845671378816321"\n\t\t}\n\t}\n\t"UserConfig"\n\t{\n'
    [ "$1" = - ] || printf '\t\t"BetaKey"\t\t"%s"\n' "$1"
    printf '\t}\n\t"MountedConfig"\n\t{\n'
    [ "$1" = - ] || printf '\t\t"BetaKey"\t\t"%s"\n' "$1"
    printf '\t}\n}\n'; } >"$ACF"
}
# The app cache: the tool's branches as the client has them (MANGMI Air X, 2026-11-28), and a locked one.
python3 - "$T/apps.json" <<'PY' && python3 "$ROOT/tests/lib-steam-appinfo.py" shards "$S" "$T/apps.json"
import json, sys
apps = {3127680: {"appinfo": {"appid": 3127680, "common": {"name": "FEX", "type": "Tool"}, "depots": {"branches": {
    "public": {"buildid": 24136555, "timeupdated": 1783642605},
    "beta": {"buildid": 26467101, "description": "Beta", "timeupdated": 1793907349},
    "bleeding-edge": {"buildid": 26982779, "description": "latest build", "timeupdated": 1795812455},
    "gamma": {"buildid": 24136555, "description": "testing", "timeupdated": 1783642605},
    "previous": {"buildid": 24136555, "description": "Archived version", "timeupdated": 1783642605},
    "internal": {"buildid": 27000000, "description": "locked", "pwdrequired": 1, "timeupdated": 1795812455}}}}}}
json.dump(apps, open(sys.argv[1], "w"))
PY

# The fake steamcli, by $T/sc/do: apply (the branch in the manifest, its build installed) or fail (an
# error); `apps info 3127680` gives the branches as steamcli lists them (other days than the app cache's).
cat >"$T/steamcli" <<EOF
#!/usr/bin/env python3
import json, re, sys
a = [x for x in sys.argv[1:] if x != "--json"]
open("$T/sc/calls", "a").write(" ".join(a) + "\n")
def out(**ev): print(json.dumps(ev))
if a[:3] == ["apps", "info", "3127680"]:
    out(type="result", command="apps info", data={"app_id": 3127680, "name": "FEX", "branches": [
        {"name": "public", "build_id": 24136555, "updated": 1796428892, "description": "", "password_required": False},
        {"name": "beta", "build_id": 26467101, "updated": 1796427561, "description": "Beta", "password_required": False},
        {"name": "bleeding-edge", "build_id": 26982779, "updated": 1796603305, "description": "latest build", "password_required": False},
        {"name": "gamma", "build_id": 24136555, "updated": 1783642605, "description": "testing", "password_required": False},
        {"name": "internal", "build_id": 27000000, "updated": 1796603305, "description": "locked", "password_required": True}]})
    sys.exit(0)
if "install" in a:
    if open("$T/sc/do").read().strip() == "fail":
        out(type="error", code="network", message="no route to host"); sys.exit(1)
    branch = a[a.index("--branch") + 1]
    builds = {"public": ("24136555", "FEX-2607-76-g37265b1"), "beta": ("26467101", "FEX-2611"), "bleeding-edge": ("26982779", "FEX-2611-112-gd663eb8")}
    lib = a[a.index("--library") + 1] if "--library" in a else "$S"
    if lib.rstrip("/") != "$S":  # a branch copy: its own library
        import os
        tool = os.path.join(lib, "steamapps", "common", "FEX-Emu")
        os.makedirs(os.path.join(tool, "usr", "bin"), exist_ok=True)
        open(os.path.join(tool, "usr", "bin", "FEX"), "w").write("#!/bin/sh\n")
        os.chmod(os.path.join(tool, "usr", "bin", "FEX"), 0o755)
        open(os.path.join(tool, "VERSIONS.txt"), "w").write("FEX describe\t" + builds[branch][1] + "\n")
        out(type="result", command="install", data={"app_id": 3127680})
        sys.exit(0)
    text = open("$ACF").read()
    text = re.sub(r'("BetaKey"\s+)"[^"]*"', lambda k: k.group(1) + '"' + branch + '"', text)
    if '"BetaKey"' not in text:
        text = text.replace('"UserConfig"\n\t{\n', '"UserConfig"\n\t{\n\t\t"BetaKey"\t\t"' + branch + '"\n')
    text = re.sub(r'("buildid"\s+)"\d+"', lambda k: k.group(1) + '"' + builds[branch][0] + '"', text)
    text = re.sub(r'("StateFlags"\s+)"\d+"', lambda k: k.group(1) + '"4"', text)
    open("$FEX/VERSIONS.txt", "w").write("FEX describe\t" + builds[branch][1] + "\n")
    open("$ACF", "w").write(text)
    out(type="result", command="install", data={"app_id": 3127680})
    sys.exit(0)
out(type="error", code="usage", message="unexpected"); sys.exit(2)
EOF
chmod +x "$T/steamcli"; echo apply >"$T/sc/do"

DENV=(env -u RETROFORGE_STEAM_ROOT -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_CONFIG_HOME -u STEAMCLI_CONFIG_DIR
      -u http_proxy -u HTTP_PROXY HOME="$H" XDG_RUNTIME_DIR="$T/run"
      RETROFORGE_PROC="$T/proc" RETROFORGE_STEAM_LIBRARY="$LIBRARY" RETROFORGE_STEAMCLI="$T/steamcli" RETROFORGE_STEAM_FEX_WAIT=20)
fex() {  # fex args...: OUT, ERR, RC
  OUT="$("${DENV[@]}" python3 "$CLI" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
show() { python3 -c 'import json, sys; d = json.loads(sys.argv[1]); print(d.get("branch"), "|", d.get("version"), "|", "; ".join(b["name"] + "=" + b["label"] for b in d.get("branches", [])), "|", d.get("other", ""), "|", d.get("updating"))' "$OUT"; }
signed_in() { mkdir -p "$H/.config/steamcli"; echo '{}' >"$H/.config/steamcli/credentials.json"; }
signed_out() { rm -f "$H/.config/steamcli/credentials.json"; rm -f "$H/.cache/retroforge/steam-direct/3127680.info.json"; }
installs() { grep -c " install 3127680" "$T/sc/calls" 2>/dev/null || true; }
reset() { : >"$T/sc/calls"; echo apply >"$T/sc/do"; }
OFFER="public=Stable (10 Jul 2026); beta=Beta (5 Nov 2026); bleeding-edge=Bleeding edge (27 Nov 2026)"
SCOFFER="public=Stable (5 Dec 2026); beta=Beta (4 Dec 2026); bleeding-edge=Bleeding edge (7 Dec 2026)"

# ================================================================================================
CASE="status"
fex status
[ "$RC" = 0 ] && [ "$OUT" = '{"installed": false}' ] && ok "before Steam has installed its FEX tool: not installed" || bad "rc=$RC out=$OUT err=$ERR"
manifest beta 26467101 4 FEX-2611
fex status
[ "$RC" = 0 ] && [ "$(show)" = "beta | FEX-2611 | $OFFER |  | False" ] \
  && ok "the manifest's branch, the tool's own FEX version, and Stable, Beta and Bleeding edge with the day of each build" || bad "rc=$RC $(show 2>&1) err=$ERR"
manifest - 24136555 4 FEX-2607-76-g37265b1
fex status
[ "$(show)" = "public | FEX-2607-76-g37265b1 | $OFFER |  | False" ] && ok "a manifest that names no branch is on public (Stable)" || bad "$(show 2>&1)"
manifest gamma 24136555 4 FEX-2607-76-g37265b1
fex status
[ "$(show)" = "gamma | FEX-2607-76-g37265b1 | $OFFER | testing (10 Jul 2026) | False" ] \
  && ok "a branch chosen in Steam that is not offered (gamma, which names Stable's build) is shown by Steam's name for it" || bad "$(show 2>&1)"
grep -q "internal" <<<"$OUT" && bad "a locked branch is offered: $OUT" || ok "a locked branch is not offered"
manifest beta 24136555 4 FEX-2607-76-g37265b1
fex status
[ "$(show)" = "beta | FEX-2607-76-g37265b1 | $OFFER |  | True" ] && ok "the branch's build is not the one installed: Steam is still to install it" || bad "$(show 2>&1)"
manifest beta 26467101 1030 FEX-2611
fex status
[ "$(show)" = "beta | FEX-2611 | $OFFER |  | True" ] && ok "the tool's files are changing (StateFlags): the same" || bad "$(show 2>&1)"
manifest beta 26467101 4 FEX-2611
mv "$S/appcache" "$T/appcache.away"
fex status
[ "$RC" = 0 ] && [ "$(show)" = "beta | FEX-2611 |  | beta | False" ] && ok "no app cache: the branch it is on, and none to choose" || bad "rc=$RC $(show 2>&1)"
mv "$T/appcache.away" "$S/appcache"

CASE="steamcli"
signed_in; reset
fex status
[ "$RC" = 0 ] && [ "$(show)" = "beta | FEX-2611 | $SCOFFER |  | False" ] && [ "$(grep -c "apps info" "$T/sc/calls")" = 1 ] \
  && ok "signed in: the branches as steamcli lists them" || bad "rc=$RC $(show 2>&1) calls=$(cat "$T/sc/calls")"
fex status
[ "$(grep -c "apps info" "$T/sc/calls")" = 1 ] && ok "and kept: not asked again at once" || bad "calls=$(cat "$T/sc/calls")"
grep -q "internal" <<<"$OUT" && bad "a locked branch is offered: $OUT" || ok "a locked branch is not offered"

CASE="set"
reset; manifest beta 26467101 4 FEX-2611
fex set bleeding-edge
[ "$RC" = 0 ] && grep -q "^--library $S install 3127680 --os linux --branch bleeding-edge$" "$T/sc/calls" \
  && [ "$(show)" = "bleeding-edge | FEX-2611-112-gd663eb8 | $SCOFFER |  | False" ] \
  && ok "steamcli installs the branch into the tool's library, and the status after it is printed" || bad "rc=$RC calls=$(cat "$T/sc/calls") $(show 2>&1) err=$ERR"
grep -q "Steam's FEX tool is on bleeding-edge: FEX-2611-112-gd663eb8" <<<"$ERR" && ok "and it says what is installed now" || bad "err=$ERR"
reset
fex set public
[ "$RC" = 0 ] && grep -q -- "--branch public$" "$T/sc/calls" && [ "$(show)" = "public | FEX-2607-76-g37265b1 | $SCOFFER |  | False" ] \
  && ok "Stable is public" || bad "rc=$RC calls=$(cat "$T/sc/calls") $(show 2>&1)"
reset
fex set public
[ "$RC" = 0 ] && [ "$(installs)" = 0 ] && grep -q "^public | " <<<"$(show)" && ok "the branch it is on already: nothing installed" || bad "rc=$RC calls=$(cat "$T/sc/calls")"
manifest beta 24136555 4 FEX-2607-76-g37265b1; reset
fex set beta
[ "$RC" = 0 ] && [ "$(installs)" = 1 ] && [ "$(show)" = "beta | FEX-2611 | $SCOFFER |  | False" ] \
  && ok "the branch it is on, but another build installed: installed again" || bad "rc=$RC calls=$(cat "$T/sc/calls") $(show 2>&1)"
cp "$ACF" "$T/before.acf"
for name in gamma internal nonsense ""; do
  reset; fex set "$name"
  [ "$RC" = 2 ] && [ "$(installs)" = 0 ] && cmp -s "$ACF" "$T/before.acf" || bad "set '$name': rc=$RC calls=$(cat "$T/sc/calls")"
done
ok "a branch that is not on offer is refused (one that names Stable's build, a locked one)"
reset; echo fail >"$T/sc/do"
fex set bleeding-edge
[ "$RC" = 1 ] && [ -z "$OUT" ] && cmp -s "$ACF" "$T/before.acf" && grep -q "steamcli did not install the FEX tool's bleeding-edge branch: no route to host" <<<"$ERR" \
  && ok "steamcli's error: nothing changed, and it says why" || bad "rc=$RC out=$OUT err=$ERR"
fex; [ "$RC" = 2 ] || bad "no arguments: rc=$RC"
fex set; [ "$RC" = 2 ] || bad "set without a branch: rc=$RC"
fex nope beta; [ "$RC" = 2 ] && ok "anything else is a usage error" || bad "rc=$RC"

CASE="never"
reset; mkdir -p "$T/proc/8200" "$FEX/usr/bin"; : >"$FEX/usr/bin/FEX"; ln -s "$FEX/usr/bin/FEX" "$T/proc/8200/exe"
fex set bleeding-edge
[ "$RC" = 3 ] && [ "$(installs)" = 0 ] && cmp -s "$ACF" "$T/before.acf" && grep -q "a game is running on it" <<<"$ERR" \
  && ok "while a program runs from the tool (a Linux game on its FEX): exit 3, nothing installed" || bad "rc=$RC err=$ERR"
rm -rf "$T/proc/8200"; reset
mkdir -p "$T/proc/8300"; ln -s /usr/bin/python3 "$T/proc/8300/exe"
fex set bleeding-edge
[ "$RC" = 0 ] && ok "another program running is no reason" || bad "rc=$RC err=$ERR"
rm -rf "$T/proc/8300"; manifest beta 26467101 4 FEX-2611; cp "$ACF" "$T/before.acf"; signed_out; reset
fex set bleeding-edge
[ "$RC" = 4 ] && [ "$(installs)" = 0 ] && cmp -s "$ACF" "$T/before.acf" && grep -q "steamcli is not signed in" <<<"$ERR" \
  && ok "without a steamcli sign-in: exit 4, nothing changed" || bad "rc=$RC err=$ERR"
fex status
[ "$RC" = 0 ] && [ "$(show)" = "beta | FEX-2611 | $OFFER |  | False" ] && ok "status needs no sign-in (the client's app cache)" || bad "rc=$RC $(show 2>&1)"
rm -f "$ACF"; signed_in; reset
fex set beta
[ "$RC" = 1 ] && grep -q "FEX tool is not installed yet" <<<"$ERR" && ok "set before the tool is installed: it says so" || bad "rc=$RC err=$ERR"

# ================================================================================================
CASE="copies"  # BUILDS PER GAME: a game set to another branch runs that branch's own copy
B="$H/.local/share/retroforge/fex-builds"
manifest public 24136555 4 FEX-2607-76-g37265b1; mkdir -p "$FEX/usr/bin"; printf '#!/bin/sh\n' >"$FEX/usr/bin/FEX"; chmod +x "$FEX/usr/bin/FEX"
signed_in; reset
fex path default
[ "$RC" = 0 ] && [ "$OUT" = "$FEX/usr/bin/FEX" ] && ok "default: the tool's own FEX" || bad "rc=$RC out=$OUT err=$ERR"
fex path public
[ "$RC" = 0 ] && [ "$OUT" = "$FEX/usr/bin/FEX" ] && [ "$(installs)" = 0 ] && ok "the tool's own branch: the tool, no copy" || bad "rc=$RC out=$OUT"
fex path beta
[ "$RC" = 1 ] && [ -z "$OUT" ] && [ "$(installs)" = 0 ] && ok "another branch, not fetched: nothing, exit 1" || bad "rc=$RC out=$OUT"
fex path beta --install
[ "$RC" = 0 ] && [ "$OUT" = "$B/beta/steamapps/common/FEX-Emu/usr/bin/FEX" ] && grep -q -- "--library $B/beta install 3127680 --os linux --branch beta" "$T/sc/calls" \
  && grep -q "public" "$ACF" && ok "--install fetches the branch into its own library; Steam's tool stays on public" || bad "rc=$RC out=$OUT calls=$(cat "$T/sc/calls")"
reset; fex path beta --install
[ "$RC" = 0 ] && [ "$(installs)" = 0 ] && ok "a copy already there is used as it is" || bad "rc=$RC installs=$(installs)"
fex get public
[ "$RC" = 0 ] && [ ! -d "$B/public" ] && [ "$(installs)" = 0 ] && ok "get of the tool's own branch makes no copy" || bad "rc=$RC"
fex get internal
[ "$RC" = 2 ] && [ ! -d "$B/internal" ] && ok "a branch not on offer is refused" || bad "rc=$RC"
fex status
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if d["copies"] == [{"name": "beta", "version": "FEX-2611"}] and d["branch"] == "public" else 1)' "$OUT" \
  && ok "status lists the copies and their versions" || bad "out=$OUT"
reset; fex get bleeding-edge; fex update
[ "$RC" = 0 ] && [ "$(installs)" = 3 ] && [ "$(grep -c -- "--library $B/beta install" "$T/sc/calls")" = 1 ] && [ "$(grep -c -- "--library $B/bleeding-edge install" "$T/sc/calls")" = 2 ] \
  && ok "update refreshes every copy" || bad "rc=$RC calls=$(cat "$T/sc/calls")"
mkdir -p "$T/proc/8400"; ln -s "$B/beta/steamapps/common/FEX-Emu/usr/bin/FEX" "$T/proc/8400/exe"; reset
fex update
[ "$RC" = 0 ] && [ "$(installs)" = 1 ] && ! grep -q -- "--library $B/beta install" "$T/sc/calls" && ok "a copy a game runs on is left as it is" || bad "rc=$RC calls=$(cat "$T/sc/calls")"
unlink "$T/proc/8400/exe"; rmdir "$T/proc/8400"; signed_out; reset
fex path public-not --install; [ "$RC" = 2 ] || bad "unknown branch with --install: rc=$RC"
mv "$B/bleeding-edge" "$T/be-gone"; fex path bleeding-edge --install
[ "$RC" = 4 ] && [ -z "$OUT" ] && grep -q "not signed in" <<<"$ERR" && ok "a copy to fetch without a sign-in: exit 4" || bad "rc=$RC err=$ERR"

CASE="unused copies"  # user, 2026-12-09: a copy unused for 30 days goes
mv "$T/be-gone" "$B/bleeding-edge"; signed_in; reset
touch -d "-31 days" "$B/bleeding-edge/.last-used"; touch -d "-29 days" "$B/beta/.last-used"
fex path beta --install
[ "$RC" = 0 ] && [ ! -d "$B/bleeding-edge" ] && [ -d "$B/beta" ] && grep -q "bleeding-edge copy: unused for 30 days, removed" <<<"$ERR" \
  && ok "a launch removes a copy unused for 31 days, keeps one used 29 days ago" || bad "rc=$RC err=$ERR"
[ "$(find "$B/beta/.last-used" -mmin -1)" ] && ok "the launch marks its copy used" || bad "stamp=$(ls -l "$B/beta/.last-used")"
touch -d "-40 days" "$B/beta/.last-used"; mkdir -p "$T/proc/8500"; ln -s "$B/beta/steamapps/common/FEX-Emu/usr/bin/FEX" "$T/proc/8500/exe"
fex path default --install
[ "$RC" = 0 ] && [ -d "$B/beta" ] && ok "a copy a game runs on stays, however old its stamp" || bad "rc=$RC err=$ERR"
unlink "$T/proc/8500/exe"; rmdir "$T/proc/8500"; reset
fex update
[ "$RC" = 0 ] && [ ! -d "$B/beta" ] && [ "$(installs)" = 0 ] && ok "update removes an unused copy instead of refreshing it" || bad "rc=$RC calls=$(cat "$T/sc/calls")"
fex get beta
[ "$RC" = 0 ] && [ "$(find "$B/beta/.last-used" -mmin -1)" ] && ok "a fetched copy counts as used" || bad "rc=$RC"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
