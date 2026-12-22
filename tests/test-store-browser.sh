#!/usr/bin/env bash
# Offline test for the Chromium of the store sign-in and Xbox Cloud streams (.claude/plans/store-signin-window.plan.md
# D1, .claude/plans/xbox-cloud.plan.md F19): rootfs/chromium-pin.py, which writes chromium.pin from Debian's
# arm64 packages, and `store browser status|setup` (/usr/lib/retroforge/store, python/chromium_setup.py), which
# installs from it without a package manager.
#
#   tests/test-store-browser.sh
#
# Fake Packages file, snapshot.debian.org answers and .deb files, served for every https:// request
# (RETROFORGE_STORE_API). Rules: the pin is chromium, chromium-common and the libraries the image lacks
# (EXTRA), each dependency otherwise the image's (manifest.lock snapshot/retroforge rows) at Debian's
# minimum version, or left out on purpose; anything else fails the relock, so does an image libva older than
# Debian's; each package lists source-mirror, Debian's pool, then snapshot.debian.org when it knows the file;
# the committed pin and mirror/sources.lock agree. The pin's `needs:` line names every image package the
# pinned Chromium uses, with its minimum version, and the committed lock still keeps each one (--check: one gone,
# stripped or too old fails). Set-up takes the first copy that comes (a 404 or a dead host:
# the next one), tries a reset connection again, refuses a package whose sha256 is not the pin's, a file that is
# not a .deb, one that would write outside its folder, and too little free space, each leaving nothing set up;
# it unpacks only Chromium's folder (not Vulkan's validation layer, test driver or .TOC files) and top-level
# libraries, into the player's home (0700); a second set-up downloads nothing; a new pin gets its own folder,
# the old one goes at the set-up after (a Chromium may run from it); a killed set-up's leftovers go before the
# free-space check; a bad pin fails with the helper's `store:` line; a first `sign-in` sets Chromium up,
# reporting it, then runs it on its own libraries.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STORE="$ROOT/rootfs/overlay/usr/lib/retroforge/store"
GEN="$ROOT/rootfs/chromium-pin.py"
for f in "$STORE" "$GEN"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done
T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

python3 - "$STORE" "$GEN" "$T" "$ROOT" <<'PY'
import hashlib, http.server, io, json, os, re, socket, stat, struct, subprocess, sys, tarfile, threading

STORE, GEN, T, ROOT = sys.argv[1:5]
PASS = FAIL = 0
CASE = ""


def ok(cond, what, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"  ok   {CASE} -- {what}")
    else:
        FAIL += 1
        print(f"  FAIL {CASE} -- {what}" + (f": {detail}" if detail else ""))


def tar_bytes(mode, entries):
    """entries: (name, bytes | ("link", target) | ("hard", target), mode)."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode=mode) as t:
        for name, body, perm in entries:
            info = tarfile.TarInfo(name)
            info.mode = perm
            if isinstance(body, tuple):
                info.type = tarfile.SYMTYPE if body[0] == "link" else tarfile.LNKTYPE
                info.linkname = body[1]
                t.addfile(info)
            else:
                info.size = len(body)
                t.addfile(info, io.BytesIO(body))
    return buf.getvalue()


def ar(members):
    """An ar archive, as dpkg-deb writes one."""
    out = b"!<arch>\n"
    for name, data in members:
        out += f"{name:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(data):<10}`\n".encode() + data
        out += b"\n" if len(data) % 2 else b""
    return out


def deb(entries, comp="xz"):
    control = tar_bytes("w:xz", [("./control", b"Package: fake\n", 0o644)])
    return ar([("debian-binary", b"2.0\n"), ("control.tar.xz", control),
               (f"data.tar.{comp}", tar_bytes(f"w:{comp}", entries))])


class Api(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        SEEN.append(self.path)
        if RESETS.get(self.path, 0) > 0:
            RESETS[self.path] -= 1
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            self.connection.close()  # an RST, no answer
            self.close_connection = True
            return
        body = ROUTES.get(self.path)
        self.send_response(200 if body is not None else 404)
        if body is not None:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body is not None:
            self.wfile.write(body)


SEEN, RESETS, ROUTES = [], {}, {}
api = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Api)
threading.Thread(target=api.serve_forever, daemon=True).start()
API = f"http://127.0.0.1:{api.server_address[1]}"

# ---- the pin generator ---------------------------------------------------------------------------
CASE = "pin"


def stanza(name, version, depends=""):
    lines = [f"Package: {name}", f"Version: {version}", "Architecture: arm64",
             f"Filename: pool/main/x/{name}/{name}_{version.split(':')[-1]}_arm64.deb", "Size: 1000",
             f"SHA256: {hashlib.sha256(name.encode()).hexdigest()}"]
    if depends:
        lines.append(f"Depends: {depends}")
    return "\n".join(lines)


def packages(chromium_depends=None, common_version="156.0-1"):
    deps = chromium_depends or ("libc6 (>= 2.43), libnss3 (>= 2:3.30), libjpeg62-turbo (>= 1:1.5.0), libxnvctrl0, "
                                "libminizip1t64, libopenh264-8 (>= 2.6.0+dfsg), libgtk-3-0t64 | xdg-desktop-portal-backend, "
                                f"chromium-common (= {common_version})")
    text = "\n\n".join([
        stanza("chromium", "156.0-1", deps),
        stanza("chromium-common", "156.0-1", "libc6 (>= 2.43), zlib1g (>= 1:1.2.11.dfsg), x11-utils, xdg-utils"),
        stanza("libjpeg62-turbo", "1:3.1.3-4", "libc6 (>= 2.38)"),
        stanza("libxnvctrl0", "535.1-1+b3", "libc6 (>= 2.17), libx11-6 (>= 2:1.4.99.1), libxext6"),
        stanza("libminizip1t64", "1:1.3.dfsg+really1.3.2-4", "libc6 (>= 2.17), zlib1g (>= 1:1.1.4)"),
        stanza("libopenh264-8", "2.6.0+dfsg-2+b2", "libc6 (>= 2.34), libstdc++6 (>= 5)"),
        stanza("libva2", "2.24.1-2", "libc6 (>= 2.34)"),
        stanza("unrelated", "1-1", "libmissing"),
    ]) + "\n"
    path = os.path.join(T, "Packages")
    open(path, "w").write(text)
    return path


LOCK_ROWS = {"glibc": ("2.44+r5+g7c-1", "snapshot"), "nss": ("3.126-1", "snapshot"),
             "zlib-ng-compat": ("2.3.3-1", "snapshot"), "libx11": ("1.8.13-1", "snapshot"),
             "libxext": ("1.3.7-1", "snapshot"), "libstdc++": ("16.1.1+r595-1", "snapshot"),
             "libva": ("2.24.1-1", "snapshot"), "mesa": ("1:26.3.1-1.1", "retroforge")}


def lock(**change):
    rows = dict(LOCK_ROWS, **change)
    path = os.path.join(T, "manifest.lock")
    open(path, "w").write("# repo snapshot: https://snap.example/mash\n# name version arch source sha256\n" +
                          "".join(f"{n} {v} aarch64 {c} {hashlib.sha256(n.encode()).hexdigest()}\n"
                                  for n, (v, c) in rows.items() if v))
    return path


def gen(pkgs, lk, *extra):
    out = os.path.join(T, "chromium.pin")
    if os.path.exists(out):
        os.unlink(out)
    r = subprocess.run([sys.executable, GEN, "--lock", lk, "--packages", pkgs, "--out", out] + list(extra),
                       capture_output=True, text=True, timeout=60)
    return r, open(out).read() if os.path.exists(out) else ""


def rows(pin):
    return {l.split()[1].split("_")[0]: l.split()[1:] for l in pin.splitlines() if l.startswith("package:")}


r, pin = gen(packages(), lock(), "--no-snapshot")
got = rows(pin)
ok(r.returncode == 0 and "source: debian sid arm64 chromium 156.0-1" in pin, "written, naming Debian's Chromium", r.stderr)
ok(sorted(got) == ["chromium", "chromium-common", "libjpeg62-turbo", "libminizip1t64", "libopenh264-8", "libxnvctrl0"],
   "chromium, chromium-common and the libraries the image lacks; nothing the image has, nothing unrelated", str(sorted(got)))
row = got.get("libminizip1t64", [])
ok(row[:3] == ["libminizip1t64_1.3.dfsg+really1.3.2-4_arm64.deb", hashlib.sha256(b"libminizip1t64").hexdigest(), "1000"]
   and row[3:] == ["https://github.com/retroforge-linux/source-mirror/releases/download/chromium/"
                   "libminizip1t64_1.3.dfsg_really1.3.2-4_arm64.deb",
                   "https://deb.debian.org/debian/pool/main/x/libminizip1t64/libminizip1t64_1.3.dfsg+really1.3.2-4_arm64.deb"],
   "each row: file, Debian's sha256, size, then source-mirror's copy (its asset name), then Debian's pool", str(row))
needs = next((l for l in pin.splitlines() if l.startswith("needs:")), "")
ok(needs == "needs: glibc>=2.43 libstdc++>=5 libva>=2.24.1 libx11>=1.4.99.1 libxext nss>=3.30 zlib-ng-compat>=1.2.11",
   "needs: every image package it uses, at the highest version any package asks (libva as Debian's)", needs)

ROUTES["/mr/binary/chromium/156.0-1/binfiles?fileinfo=1"] = json.dumps(
    {"result": [{"architecture": "arm64", "hash": "ab"}],
     "fileinfo": {"ab": [{"archive_name": "debian", "first_seen": "20261128T024056Z", "path": "/pool/main/x/chromium",
                          "name": "chromium_156.0-1_arm64.deb", "size": 1000}]}}).encode()
r, pin = gen(packages(), lock(), "--snapshot-api", API)
got = rows(pin)
ok(r.returncode == 0 and got.get("chromium", [])[-1:] ==
   [f"{API}/archive/debian/20261128T024056Z/pool/main/x/chromium/chromium_156.0-1_arm64.deb"]
   and len(got.get("libxnvctrl0", [])) == 5 and "no snapshot.debian.org address" in r.stderr,
   "snapshot.debian.org's permanent copy last, where it knows the file; written without it otherwise", r.stderr + pin)

r, _ = gen(packages(chromium_depends="libc6 (>= 2.43), libnew1, chromium-common (= 156.0-1)"), lock(), "--no-snapshot")
ok(r.returncode != 0 and "depends on libnew1" in r.stderr and "SKIP" in r.stderr,
   "a dependency nobody decided on fails the relock, saying what to do", r.stderr)
r, _ = gen(packages(), lock(nss=("3.20-1", "snapshot")), "--no-snapshot")
ok(r.returncode != 0 and "wants libnss3 >= 2:3.30; the image's nss is 3.20-1" in r.stderr,
   "an image library older than Debian's minimum fails it", r.stderr)
r, _ = gen(packages(), lock(libva=("2.23.0-1", "snapshot")), "--no-snapshot")
ok(r.returncode != 0 and "VA-API" in r.stderr and "2.23.0-1" in r.stderr,
   "an image libva older than Debian's fails it (Chromium would refuse VA-API at run time)", r.stderr)
r, _ = gen(packages(common_version="157.0-1"), lock(), "--no-snapshot")
ok(r.returncode != 0 and "wants chromium-common 157.0-1" in r.stderr, "chromium and chromium-common must be one build", r.stderr)
r, _ = gen(packages(), lock(glibc=("2.44-1", "stripped")), "--no-snapshot")
ok(r.returncode != 0 and "depends on libc6" in r.stderr, "a stripped row is not the image's", r.stderr)

committed = open(os.path.join(ROOT, "rootfs/overlay/usr/share/retroforge/stores/chromium.pin")).read()
crow = [l.split()[1:] for l in committed.splitlines() if l.startswith("package:")]
ok(re.search(r"^source: debian \S+ arm64 chromium \S+$", committed, re.M) and crow
   and all(len(c) >= 5 and re.fullmatch(r"[0-9a-f]{64}", c[1]) and c[3].startswith(
       "https://github.com/retroforge-linux/source-mirror/releases/download/chromium/")
       and c[4].startswith("https://deb.debian.org/debian/pool/") for c in crow),
   "the committed pin: Debian's, each package on source-mirror first, Debian's pool second", committed)

CASE = "needs"
real_pin = os.path.join(ROOT, "rootfs/overlay/usr/share/retroforge/stores/chromium.pin")
real_lock = os.path.join(ROOT, "rootfs/manifest.lock")


def check(lock_text, pin_path=real_pin):
    path = os.path.join(T, "check.lock")
    open(path, "w").write(lock_text)
    return subprocess.run([sys.executable, GEN, "--check", "--lock", path, "--out", pin_path],
                          capture_output=True, text=True, timeout=60)


lock_text = open(real_lock).read()
r = check(lock_text)
ok(r.returncode == 0, "the committed lock keeps every package the committed Chromium needs, new enough", r.stderr)
r = check("".join(l for l in lock_text.splitlines(True) if not l.startswith("libva ")))
ok(r.returncode == 1 and "Chromium needs libva, which the image no longer keeps" in r.stderr, "a package gone: fails", r.stderr)
r = check(re.sub(r"(?m)^(nss \S+ \S+) snapshot", r"\1 stripped", lock_text))
ok(r.returncode == 1 and "Chromium needs nss, which the image no longer keeps" in r.stderr, "a package stripped: fails", r.stderr)
r = check(re.sub(r"(?m)^libva \S+", "libva 2.23.0-1", lock_text))
ok(r.returncode == 1 and "Chromium needs libva >= 2.24.1; the image's is 2.23.0-1" in r.stderr, "a package too old: fails", r.stderr)
nameless = os.path.join(T, "noneeds.pin")
open(nameless, "w").write("".join(l for l in open(real_pin) if not l.startswith("needs:")))
r = check(lock_text, nameless)
ok(r.returncode == 1 and "no `needs:` line" in r.stderr, "a pin without its needs: fails", r.stderr)

CASE = "pin"
mirror = {}
for line in open(os.path.join(ROOT, "mirror/sources.lock")):
    cols = line.split()
    if len(cols) >= 4 and cols[3].startswith("chromium/"):
        mirror[cols[3]] = cols[0]
ok(mirror == {"chromium/" + c[3].rsplit("/", 1)[1]: c[1] for c in crow},
   "mirror/sources.lock holds exactly the pin's packages, same sha256 (make mirror-lock after a pin change)",
   f"{mirror} vs {crow}")

# ---- the fake Debian -----------------------------------------------------------------------------
PKGS = {
    "chromium": deb([
        ("./usr/bin/chromium", b"#!/bin/sh\n", 0o755),
        ("./usr/lib/chromium/chromium", b"#!/bin/sh\necho \"fake chromium on $LD_LIBRARY_PATH\"\n", 0o755),
        ("./usr/lib/chromium/chrome-sandbox", b"x", 0o4755),
        ("./usr/lib/chromium/resources.pak", b"pak", 0o644),
        ("./usr/lib/chromium/locales/en-US.pak", b"pak", 0o644),
        ("./usr/lib/chromium/libVkLayer_khronos_validation.so", b"elf", 0o644),
        ("./usr/lib/chromium/libVkICD_mock_icd.so", b"elf", 0o644),
        ("./usr/lib/chromium/libvulkan.so.1.TOC", b"toc", 0o644),
        ("./usr/lib/chromium/chromium-alias", ("hard", "./usr/lib/chromium/chromium"), 0o755),
        ("./usr/share/doc/chromium/README", b"doc", 0o644)]),
    "libs": deb([
        ("./usr/lib/aarch64-linux-gnu/libjpeg.so.62.4.0", b"elf", 0o644),
        ("./usr/lib/aarch64-linux-gnu/libjpeg.so.62", ("link", "libjpeg.so.62.4.0"), 0o777),
        ("./usr/lib/aarch64-linux-gnu/dri/x_drv_video.so", b"elf", 0o644),
        ("./usr/share/doc/libjpeg62-turbo/copyright", b"doc", 0o644)], comp="gz"),
    "evil": deb([("./usr/lib/aarch64-linux-gnu/libevil.so", ("link", "/etc/passwd"), 0o777)]),
    "escape": deb([("./usr/lib/chromium/../../../../../escaped", b"x", 0o644)]),
    "notdeb": b"not an archive at all",
}
for n, b in PKGS.items():
    ROUTES[f"/pool.example/debian/pool/{n}_1_arm64.deb"] = b
HOME = os.path.join(T, "home")
DATA = os.path.join(HOME, ".local/share/retroforge/stores")
CHROMIUM = os.path.join(DATA, "chromium")
BASE_ENV = {"HOME": HOME, "PATH": os.environ["PATH"], "RETROFORGE_STORE_API": API}


def pins(name, pkgs, comment="", size=None, copies=("pool",)):
    """A pins folder whose chromium.pin lists pkgs (names in PKGS; a sha256 may be overridden), each with copies."""
    folder = os.path.join(T, "pins-" + name)
    os.makedirs(folder, exist_ok=True)
    lines = [f"# {comment}", "source: debian sid arm64 chromium 1"]
    for p in pkgs:
        p, sha = p if isinstance(p, tuple) else (p, hashlib.sha256(PKGS[p]).hexdigest())
        urls = [{"mirror": f"https://mirror.example/chromium/{p}_1_arm64.deb",
                 "dead": "https://127.0.0.1:1/nothing-listens-here.deb",
                 "pool": f"https://pool.example/debian/pool/{p}_1_arm64.deb"}[c] for c in copies]
        lines.append(f"package: {p}_1_arm64.deb {sha} {size or len(PKGS[p])} " + " ".join(urls))
    open(os.path.join(folder, "chromium.pin"), "w").write("\n".join(lines) + "\n")
    return folder


def store(*args, pin_dir):
    return subprocess.run([sys.executable, STORE] + list(args), env=dict(BASE_ENV, RETROFORGE_STORE_PINS=pin_dir),
                          text=True, capture_output=True, timeout=120)


def nothing_set_up():
    return not os.path.lexists(os.path.join(CHROMIUM, "current")) and not [
        e for e in os.listdir(CHROMIUM) if e != ".lock"] if os.path.isdir(CHROMIUM) else True


# ---- set-up --------------------------------------------------------------------------------------
CASE = "browser"
good = pins("good", ["chromium", "libs"], copies=("mirror", "pool"))
r = store("browser", "status", pin_dir=good)
ok(r.returncode == 0 and json.loads(r.stdout) == {"ready": False, "binary": None}, "not ready before setup", r.stdout + r.stderr)
r = store("browser", "setup", pin_dir=pins("badsha", ["chromium", ("libs", "0" * 64)]))
ok(r.returncode == 1 and "sha256 mismatch" in r.stderr and nothing_set_up(), "a package that is not the pin's: nothing set up", r.stderr)
r = store("browser", "setup", pin_dir=pins("evil", ["chromium", "evil"]))
ok(r.returncode == 1 and "could not unpack" in r.stderr and nothing_set_up(), "a link out of the folder: nothing set up", r.stderr)
r = store("browser", "setup", pin_dir=pins("escape", ["escape", "chromium"]))
ok(r.returncode == 1 and "could not unpack" in r.stderr and nothing_set_up() and not os.path.exists(os.path.join(T, "escaped")),
   "a path out of the folder: nothing written, nothing set up", r.stderr)
r = store("browser", "setup", pin_dir=pins("notdeb", ["chromium", "notdeb"]))
ok(r.returncode == 1 and "is not a Debian package" in r.stderr and nothing_set_up(), "a file that is not a .deb: nothing set up", r.stderr)
os.makedirs(os.path.join(CHROMIUM, ".setup-killed", "x"))
r = store("browser", "setup", pin_dir=pins("huge", ["chromium"], size=10 ** 15))
ok(r.returncode == 1 and "not enough free space" in r.stderr and nothing_set_up(),
   "too little free space: refused first, a killed set-up's leftovers gone before the check", r.stderr)

SEEN.clear()
pool_chromium = "/pool.example/debian/pool/chromium_1_arm64.deb"
RESETS[pool_chromium] = 1
r = store("browser", "setup", pin_dir=good)
cur = os.path.join(CHROMIUM, "current")
ok(r.returncode == 0 and "HTTP 404; trying the next copy of chromium_1_arm64.deb" in r.stderr
   and "trying again (2/3)" in r.stderr and SEEN.count(pool_chromium) == 2,
   "source-mirror's 404 sends it to the next copy, a reset connection there is tried again, and the set-up goes on",
   r.stderr)
ok(SEEN == ["/mirror.example/chromium/chromium_1_arm64.deb", pool_chromium, pool_chromium,
            "/mirror.example/chromium/libs_1_arm64.deb", "/pool.example/debian/pool/libs_1_arm64.deb"]
   and r.stdout.strip().splitlines()[-1] == "100%", "each package: the first copy, then the next; 100%", str(SEEN))
steps = [int(l.rstrip("%")) for l in r.stdout.split()]
ok(steps == sorted(steps), "progress never goes back", str(steps))
st = json.loads(store("browser", "status", pin_dir=good).stdout)
ok(st["ready"] and st["binary"] == os.path.join(os.path.realpath(cur), "chromium", "chromium")
   and os.access(st["binary"], os.X_OK), "status gives the executable", str(st))
files = sorted(os.path.relpath(os.path.join(d, f), os.path.realpath(cur)) for d, _, fs in os.walk(os.path.realpath(cur)) for f in fs)
ok(files == ["chromium/chrome-sandbox", "chromium/chromium", "chromium/chromium-alias", "chromium/locales/en-US.pak",
             "chromium/resources.pak", "lib/libjpeg.so.62", "lib/libjpeg.so.62.4.0"],
   "only Chromium's folder (no validation layer, test driver, .TOC) and top-level libraries", str(files))
lib = os.path.join(os.path.realpath(cur), "lib")
ok(os.readlink(os.path.join(lib, "libjpeg.so.62")) == "libjpeg.so.62.4.0", "a library's link stays relative")
ok(not stat.S_IMODE(os.stat(os.path.join(os.path.realpath(cur), "chromium/chrome-sandbox")).st_mode) & 0o6000,
   "no setuid bit kept")
ok(stat.S_IMODE(os.stat(CHROMIUM).st_mode) == 0o700, "the player's only")

SEEN.clear()
r = store("browser", "setup", pin_dir=good)
ok(r.returncode == 0 and SEEN == [], "a second setup downloads nothing", str(SEEN))
old = os.path.realpath(cur)
os.makedirs(os.path.join(CHROMIUM, ".setup-killed"))
newer = pins("newer", ["chromium", "libs"], comment="the next relock", copies=("dead", "pool"))
ok(json.loads(store("browser", "status", pin_dir=newer).stdout)["ready"] is False, "a new pin is not ready yet")
r = store("browser", "setup", pin_dir=newer)
ok(r.returncode == 0 and os.path.realpath(cur) != old and os.path.isdir(old) and not os.path.exists(os.path.join(CHROMIUM, ".setup-killed")),
   "a new pin's set-up (a first copy whose host is down) switches to its folder, keeps the old one, drops leftovers",
   r.stderr + str(sorted(os.listdir(CHROMIUM))))
r = store("browser", "setup", pin_dir=newer)
ok(r.returncode == 0 and not os.path.exists(old) and len(os.listdir(CHROMIUM)) == 3, "the set-up after that removes the old one",
   str(sorted(os.listdir(CHROMIUM))))
for name, text, why in (("bad", "source: debian sid arm64 chromium 1\npackage: x.deb\n", "bad line"),
                        ("nosource", f"package: x.deb {'0' * 64} 1 https://pool.example/x.deb\n", "lists no source")):
    os.makedirs(os.path.join(T, "pins-" + name))
    open(os.path.join(T, "pins-" + name, "chromium.pin"), "w").write(text)
    r = store("browser", "setup", pin_dir=os.path.join(T, "pins-" + name))
    ok(r.returncode == 1 and r.stderr.strip().splitlines()[-1].startswith("store: ") and why in r.stderr,
       f"a malformed pin ({why}) ends with the `store:` line, not a traceback", r.stderr)
ok(store("browser", "bogus", pin_dir=good).returncode == 2, "a bad invocation is exit 2")

CASE = "sign-in"
signin = pins("signin", ["chromium", "libs"], comment="the sign-in's own set-up")
r = subprocess.run([sys.executable, STORE, "gog", "sign-in"], input="", text=True, capture_output=True, timeout=120,
                   env=dict(BASE_ENV, RETROFORGE_STORE_PINS=signin, RETROFORGE_STORE_TOOL_GOGDL="true",
                            RETROFORGE_STORE_SCALE="1.5"))
events = [json.loads(l) for l in r.stdout.splitlines()]
steps = [e.get("percent") for e in events if e.get("state") == "setup"]
found = json.loads(store("browser", "status", pin_dir=signin).stdout)
ok(steps and steps == sorted(steps) and steps[-1] == 100 and [e["state"] for e in events[len(steps):]] == ["open", "closed"],
   "a first sign-in sets Chromium up (setup events up to 100), then opens it", r.stdout + r.stderr)
ok(found["ready"] and f"fake chromium on {os.path.join(os.path.dirname(os.path.dirname(found['binary'])), 'lib')}" in r.stderr,
   "the set-up Chromium runs on its own libraries, its output kept off the events", r.stderr)

# ---- the image's own copy ------------------------------------------------------------------------
CASE = "image"
make, flow, asm = (open(os.path.join(ROOT, f)).read() for f in ("Makefile", "rootfs/build-image.sh", "rootfs/assemble-rootfs.sh"))
rule = make[make.index("$(ROOTFS): "):]
ok(0 < rule.index("/fetch-chromium.sh") < rule.index("/assemble-rootfs.sh /src/work/base")
   and flow.index("rootfs/fetch-chromium.sh") < flow.index("rootfs/assemble-rootfs.sh \"$BASE_CTR\"")
   and "lib-assemble-chromium.sh" in asm, "both ways to build the root fetch the packages before it is assembled")
sys.path.insert(0, os.path.join(ROOT, "rootfs/overlay/usr/lib/retroforge/python"))
sys.dont_write_bytecode = True
import chromium_setup  # noqa: E402
cache, system = os.path.join(T, "prebuilt"), os.path.join(T, "system-chromium")
os.makedirs(cache)
for n in ("chromium", "libs"):
    with open(os.path.join(cache, f"{n}_1_arm64.deb"), "wb") as f:
        f.write(PKGS[n])
pin = os.path.join(good, "chromium.pin")
chromium_setup.bake(pin, cache, system)
baked = sorted(os.path.relpath(os.path.join(d, n), system) for d, _s, names in os.walk(system) for n in names)
ok("chromium/chromium" in baked and "lib/libjpeg.so.62" in baked and "pin" in baked and not [b for b in baked if "Vk" in b],
   "baked into the root as a device unpacks it", str(baked))
ok(stat.S_IMODE(os.stat(os.path.join(system, "chromium/chromium")).st_mode) == 0o755
   and stat.S_IMODE(os.stat(os.path.join(system, "chromium/resources.pak")).st_mode) == 0o644, "every player's to run")
BASE_ENV["RETROFORGE_CHROMIUM"] = system
SEEN.clear()
r = store("browser", "setup", pin_dir=good)
st = json.loads(store("browser", "status", pin_dir=good).stdout)
ok(r.returncode == 0 and SEEN == [] and st == {"ready": True, "binary": os.path.join(system, "chromium", "chromium")},
   "the image's is the one used: nothing downloaded", r.stderr + str(st))
ok(not os.path.exists(CHROMIUM), "and the copy an older image downloaded into the home folder is deleted")
other = pins("other", ["chromium", "libs"], comment="another pin")
ok(json.loads(store("browser", "status", pin_dir=other).stdout)["ready"] is False, "the image's copy of another pin is not taken for it")
with open(os.path.join(cache, "libs_1_arm64.deb"), "ab") as f:
    f.write(b"x")
try:
    chromium_setup.bake(pin, cache, system)
    refused = False
except chromium_setup.SetupError as err:
    refused = "is not the pin's" in str(err)
ok(refused and not os.path.exists(os.path.join(system, "pin")), "a package that is not the pin's stops the build, and what is there is not taken for Chromium")

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
