#!/usr/bin/env python3
# retroforge Chromium pin generator -> rootfs/overlay/usr/share/retroforge/stores/chromium.pin
#
#   rootfs/chromium-pin.py [--lock rootfs/manifest.lock] [--packages FILE] [--snapshot-api URL | --no-snapshot]
#                          [--out PIN]
#   rootfs/chromium-pin.py --check [--lock rootfs/manifest.lock] [--out PIN]
#
# The store sign-in and the Xbox Cloud streams run Chromium (.claude/plans/store-signin-window.plan.md D1,
# .claude/plans/xbox-cloud.plan.md F19). It is too big for the root, so the image ships only this pin and
# /usr/lib/retroforge/store downloads the packages when the player first presses Sign in.
#
# WHICH CHROMIUM: Debian's arm64 build (unstable, the newest it has). It is built with both VA-API and
# V4L2 decoding and with H.264 (debian/rules: use_vaapi=true use_v4l2_codec=true, ffmpeg_branding
# Chrome), so streams decode on qcom-va-driver, whose software fallback carries xCloud's 1440p start on
# the Air X. Valve's holo snapshot (the image's) stopped at Chromium 150; Arch Linux ARM's has no VA-API
# (its PKGBUILD sets use_vaapi=false), so the Air X fell back to software decoding for a whole stream
# (2026-12-04: 142% of a core on Debian's, 169% on Arch Linux ARM's 158, the same screen).
#
# WHAT IS PINNED: chromium and chromium-common, and the few libraries they link that the image does not
# have (EXTRA). Every other dependency must be a package of the image (IMAGE, by its manifest.lock row,
# counted only when the image keeps it: snapshot and retroforge rows), at least as new as Debian asks,
# or deliberately left out (SKIP, with why). A dependency in none of them fails the relock: someone has to
# decide. Debian's libva is the VA-API Chromium was built against and refuses older ones at run time
# ("Installed VAAPI version is too old"): the image's libva must be at least as new, or the relock fails.
# The pin's `needs:` line keeps what was resolved: every image package Chromium uses, with the version it
# needs. --check compares it with a lock, offline (tests/test-store-browser.sh runs it on the committed
# pair): a relock that drops, strips or downgrades one of them fails `make test`, not a player's sign-in.
#
# WHERE FROM: each package lists its copies, tried in order by the store helper, each checked against
# the sha256 here: retroforge-linux/source-mirror (tools/source-mirror/lock.py adds the rows, its sync
# uploads them), Debian's pool, and snapshot.debian.org (a permanent address: the pool drops a version
# once a newer one is in). The hashes are Debian's own (Packages: SHA256), read over HTTPS.
#
# Run by `make relock` after genmanifest.sh, and by `make chromium-pin` to move to Debian's newest
# Chromium without a relock.
import argparse
import json
import lzma
import os
import re
import sys
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.realpath(__file__))
OUT = os.path.join(HERE, "overlay/usr/share/retroforge/stores/chromium.pin")
SUITE = "sid"
POOL = "https://deb.debian.org/debian"
PACKAGES = f"{POOL}/dists/{SUITE}/main/binary-arm64/Packages.xz"
SNAPSHOT = "https://snapshot.debian.org"
MIRROR = "https://github.com/retroforge-linux/source-mirror/releases/download/chromium"
ROOTS = ("chromium", "chromium-common")
# Libraries Chromium links (DT_NEEDED) that no image package provides under Debian's soname.
EXTRA = {
    "libjpeg62-turbo": "libjpeg.so.62: Arch builds libjpeg-turbo with the jpeg8 ABI (libjpeg.so.8)",
    "libxnvctrl0": "libXNVCtrl.so.0, NVIDIA's control library: linked, unused on Adreno",
    "libminizip1t64": "libminizip.so.1: the image has no minizip",
    "libopenh264-8": "libopenh264.so.8: the image has no openh264",
}
# Debian package -> the image's package that provides it (manifest.lock names; the first one present).
IMAGE = {
    "libasound2t64": ("alsa-lib",), "libatk-bridge2.0-0t64": ("at-spi2-core",), "libatk1.0-0t64": ("at-spi2-core",),
    "libatspi2.0-0t64": ("at-spi2-core",), "libc6": ("glibc",), "libcairo2": ("cairo",), "libcups2t64": ("libcups",),
    "libdav1d7": ("dav1d",), "libdbus-1-3": ("dbus", "libdbus"), "libdouble-conversion3": ("double-conversion",),
    "libexpat1": ("expat",), "libflac14": ("flac",), "libfontconfig1": ("fontconfig",), "libfreetype6": ("freetype2",),
    "libgbm1": ("mesa",), "libgcc-s1": ("libgcc", "gcc-libs"), "libglib2.0-0t64": ("glib2",),
    "libharfbuzz-subset0": ("harfbuzz",), "libharfbuzz0b": ("harfbuzz",), "liblcms2-2": ("lcms2",),
    "libnspr4": ("nspr",), "libnss3": ("nss",), "libopenjp2-7": ("openjpeg2",), "libopus0": ("opus",),
    "libpango-1.0-0": ("pango",), "libpulse0": ("libpulse",), "libstdc++6": ("libstdc++", "gcc-libs"),
    "libudev1": ("systemd-libs",), "libx11-6": ("libx11",), "libxcb1": ("libxcb",), "libxcomposite1": ("libxcomposite",),
    "libxdamage1": ("libxdamage",), "libxext6": ("libxext",), "libxfixes3": ("libxfixes",),
    "libxkbcommon0": ("libxkbcommon",), "libxrandr2": ("libxrandr",), "libzstd1": ("zstd",),
    "zlib1g": ("zlib-ng-compat", "zlib"),
}
# Dependencies left out on purpose.
SKIP = {
    "libgtk-3-0t64": "GTK: Chromium only dlopens it (dialogs, IME, theme); the sign-in and streams need none",
    "xdg-desktop-portal-backend": "the alternative to GTK, for file dialogs: none needed",
    "x11-utils": "for Debian's /usr/bin/chromium launcher script, not run (the store runs the binary)",
    "xdg-utils": "opens links in other applications: there are none",
}
# Loaded at run time (dlopen), so no Depends names it: Debian's package -> the image's, which must be as new.
DLOPENED = {"libva2": "libva"}


def upstream(version):
    """The upstream part of a Debian or Arch version as numbers: `2:3.30-1` -> (3, 30), `2.44+r5+g7c-1` -> (2, 44)."""
    v = version.split(":", 1)[-1]
    v = re.split(r"[-+~]", v, maxsplit=1)[0]
    return tuple(int(n) for n in re.findall(r"\d+", v))


def at_least(have, want):
    a, b = upstream(have), upstream(want)
    n = max(len(a), len(b))
    return a + (0,) * (n - len(a)) >= b + (0,) * (n - len(b))


def read_lock(path):
    """{name: version} of the packages the image keeps (snapshot and retroforge rows)."""
    rows = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            cols = line.split()
            if len(cols) >= 4 and not line.startswith("#") and cols[3] in ("snapshot", "retroforge"):
                rows[cols[0]] = cols[1]
    return rows


def read_packages(text):
    """{name: fields} of a Debian Packages file (the first stanza of a name wins)."""
    pkgs = {}
    for stanza in text.split("\n\n"):
        fields, key = {}, None
        for line in stanza.splitlines():
            if line[:1] in (" ", "\t"):
                if key:
                    fields[key] += "\n" + line.strip()
                continue
            key, _, value = line.partition(":")
            fields[key] = value.strip()
        if "Package" in fields:
            pkgs.setdefault(fields["Package"], fields)
    return pkgs


def relations(fields):
    """[[(name, op, version)]]: Pre-Depends and Depends, each group's alternatives."""
    out = []
    for key in ("Pre-Depends", "Depends"):
        for group in filter(None, (g.strip() for g in fields.get(key, "").split(","))):
            alts = []
            for alt in group.split("|"):
                m = re.match(r"^\s*([a-z0-9.+-]+)(?::\w+)?\s*(?:\(\s*([<>=]+)\s*([^)\s]+)\s*\))?", alt)
                if m:
                    alts.append(m.groups())
            out.append(alts)
    return out


def resolve(pkgs, lock):
    """(the packages to pin, {image package: the version Chromium needs at least, or None}), or exit with
    what has to be decided."""
    need, todo, problems, uses = [], list(ROOTS) + sorted(EXTRA), [], {}

    def note(image, version=None):
        version = ".".join(map(str, upstream(version))) if version else None
        if version and (not uses.get(image) or not at_least(uses[image], version)):
            uses[image] = version
        else:
            uses.setdefault(image, None)
    for name in ROOTS + tuple(EXTRA):
        if name not in pkgs:
            sys.exit(f"chromium-pin: Debian {SUITE} has no {name} for arm64")
    while todo:
        name = todo.pop(0)
        if name in need:
            continue
        need.append(name)
        for alts in relations(pkgs[name]):
            for dep, op, version in alts:
                if dep in ROOTS or dep in EXTRA:
                    if op == "=" and pkgs[dep]["Version"] != version:
                        problems.append(f"{name} wants {dep} {version}, Debian has {pkgs[dep]['Version']}")
                    todo.append(dep)
                    break
                if dep in SKIP:
                    break
                image = next((p for p in IMAGE.get(dep, ()) if p in lock), None)
                if image:
                    note(image, version if op == ">=" else None)
                    if op == ">=" and not at_least(lock[image], version):
                        problems.append(f"{name} wants {dep} >= {version}; the image's {image} is {lock[image]}")
                    break
            else:
                wanted = " | ".join(d for d, _, _ in alts)
                problems.append(f"{name} depends on {wanted}: map it to the image's package (IMAGE), pin it (EXTRA) "
                                "or leave it out with a reason (SKIP)")
    for deb, image in DLOPENED.items():
        if deb in pkgs:
            note(image, pkgs[deb]["Version"])
        if deb in pkgs and (image not in lock or not at_least(lock[image], pkgs[deb]["Version"])):
            problems.append(f"Chromium uses VA-API {deb} {pkgs[deb]['Version']} and refuses an older one; the image's "
                            f"{image} is {lock.get(image, 'missing')}")
    if problems:
        sys.exit("chromium-pin: " + "\nchromium-pin: ".join(problems))
    return need, uses


def check(pin_text, lock):
    """What the pin's `needs:` line asks of the image that the lock does not give: missing, stripped or older."""
    needs = [w for line in pin_text.splitlines() if line.startswith("needs:") for w in line.split(":", 1)[1].split()]
    if not needs:
        return ["the pin has no `needs:` line (rootfs/chromium-pin.py writes it)"]
    problems = []
    for item in needs:
        name, _, version = item.partition(">=")
        if name not in lock:
            problems.append(f"Chromium needs {name}, which the image no longer keeps")
        elif version and not at_least(lock[name], version):
            problems.append(f"Chromium needs {name} >= {version}; the image's is {lock[name]}")
    return problems


def mirror_asset(filename):
    """The file's name on source-mirror (tools/source-mirror/lock.py asset())."""
    return re.sub(r"[^A-Za-z0-9._-]", "_", filename).strip(".") or "unnamed"


def snapshot_url(api, fields):
    """The package's permanent address on snapshot.debian.org, or None when it has no record of it yet."""
    filename = os.path.basename(fields["Filename"])
    url = (f"{api}/mr/binary/{urllib.parse.quote(fields['Package'], safe='')}/"
           f"{urllib.parse.quote(fields['Version'], safe='')}/binfiles?fileinfo=1")
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "retroforge-chromium-pin"}),
                                    timeout=120) as r:
            data = json.load(r)
    except (OSError, ValueError) as err:
        print(f"chromium-pin: no snapshot.debian.org address for {filename} ({err})", file=sys.stderr)
        return None
    for infos in data.get("fileinfo", {}).values():
        for info in infos:
            if info.get("name") == filename and info.get("archive_name") == "debian":
                return f"{api}/archive/debian/{info['first_seen']}{info['path']}/{filename}"
    print(f"chromium-pin: snapshot.debian.org does not list {filename} yet", file=sys.stderr)
    return None


def main():
    ap = argparse.ArgumentParser(description="Write chromium.pin from Debian's arm64 Chromium.")
    ap.add_argument("--lock", default=os.path.join(HERE, "manifest.lock"))
    ap.add_argument("--packages", help="a Packages file instead of Debian's (tests)")
    ap.add_argument("--snapshot-api", default=SNAPSHOT)
    ap.add_argument("--no-snapshot", action="store_true")
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--check", action="store_true", help="check the pin's needs against the lock, offline")
    args = ap.parse_args()

    lock = read_lock(args.lock)
    if args.check:
        with open(args.out, encoding="utf-8") as f:
            problems = check(f.read(), lock)
        for p in problems:
            print(f"chromium-pin: {p}", file=sys.stderr)
        if not problems:
            print(f"chromium-pin: every package the pinned Chromium needs is in {os.path.relpath(args.lock)}")
        sys.exit(1 if problems else 0)
    if args.packages:
        with open(args.packages, encoding="utf-8") as f:
            text = f.read()
    else:
        req = urllib.request.Request(PACKAGES, headers={"User-Agent": "retroforge-chromium-pin"})
        with urllib.request.urlopen(req, timeout=300) as r:
            text = lzma.decompress(r.read()).decode("utf-8")
    pkgs = read_packages(text)
    need, uses = resolve(pkgs, lock)

    total = sum(int(pkgs[n]["Size"]) for n in need)
    lines = [
        "# Chromium for the store sign-in and Xbox Cloud streams: GENERATED by rootfs/chromium-pin.py, do not",
        "# hand-edit. Debian's arm64 Chromium (VA-API and V4L2 built in) and the libraries it links that the image",
        "# lacks; /usr/lib/retroforge/store downloads them at the first Sign in, from the first copy that answers,",
        "# checks each against its sha256 and unpacks them into the player's home.",
        "# Fields: file, sha256, size in bytes, then its copies in the order they are tried. needs: the image's",
        "# packages it uses, at least these versions (rootfs/chromium-pin.py --check; tests/test-store-browser.sh).",
        f"# {len(need)} packages, {total / 1e6:.0f} MB to download.",
        f"source: debian {SUITE} arm64 chromium {pkgs['chromium']['Version']}",
        "needs: " + " ".join(f"{n}>={v}" if v else n for n, v in sorted(uses.items())),
    ]
    for name in need:
        f = pkgs[name]
        filename = os.path.basename(f["Filename"])
        urls = [f"{MIRROR}/{mirror_asset(filename)}", f"{POOL}/{f['Filename']}"]
        if not args.no_snapshot:
            snap = snapshot_url(args.snapshot_api.rstrip("/"), f)
            if snap:
                urls.append(snap)
        lines.append(f"package: {filename} {f['SHA256']} {f['Size']} " + " ".join(urls))
    tmp = args.out + ".part"
    with open(tmp, "w", encoding="utf-8") as out:
        out.write("\n".join(lines) + "\n")
    os.replace(tmp, args.out)
    print(f"chromium-pin: Chromium {pkgs['chromium']['Version']}, {len(need)} packages, {total / 1e6:.0f} MB -> {args.out}")


if __name__ == "__main__":
    main()
