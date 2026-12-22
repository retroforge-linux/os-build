# chromium_setup — Chromium for the store sign-in, guest Wi-Fi logins and Xbox Cloud streams
# (/usr/lib/retroforge/store; .claude/plans/store-signin-window.plan.md, D1). The image carries it, in SYSTEM
# (user, 2026-12-22: a guest Wi-Fi's login page needs a browser before there is a network to get one from;
# ~360 MB, ~150 as the root compresses it): bake() unpacks it there at build time
# (rootfs/lib-assemble-chromium.sh) from the packages chromium.pin names (rootfs/chromium-pin.py), Debian's
# arm64 Chromium and the few libraries it links that the image lacks. An image without it, or with another
# pin's, still gets it as before the image had it: set_up() downloads each package from the first copy that
# answers, checks it, and unpacks what Chromium uses into the player's home:
#
#   <data>/chromium/<pin digest>/chromium/   usr/lib/chromium (the browser, its .pak files, locales)
#                                lib/        the packages' top-level libraries (usr/lib/aarch64-linux-gnu)
#   <data>/chromium/current -> <pin digest>
#
# Run it with LD_LIBRARY_PATH=lib (environment()). No GTK: Chromium only dlopens it, and the sign-in and
# streams need none of what it does (dialogs, IME, theme). Nothing outside <data> changes. A new pin (the
# next relock) gets its own folder at the next set_up(); the old one goes at the set-up after that (a
# Chromium may still run from it), with any killed set-up's leftovers. Each package's data is unpacked with
# tarfile's "data" filter: no absolute path, no path or link out of the folder, no setuid bit (the sandbox
# uses user namespaces).
import fcntl
import hashlib
import io
import lzma
import os
import shutil
import sys
import tarfile
import tempfile
from compression import zstd

FREE_FACTOR = 4  # free space wanted, times the download: Debian's packages unpack to ~3.3x (117/380 MB),
                 # and each .deb stays until it is unpacked
DOWNLOAD_SHARE = 95  # % of the progress the downloads take; unpacking each is in its download's share
LIB_DIRS = ("usr/lib/aarch64-linux-gnu/", "usr/lib/")
# Vulkan's validation layer and test driver ship beside Chromium for debugging: 22 MB nothing loads.
LEFT_OUT = {"libVkLayer_khronos_validation.so", "libVkICD_mock_icd.so"}
SYSTEM = os.environ.get("RETROFORGE_CHROMIUM", "/usr/lib/retroforge/chromium")  # the image's: chromium/, lib/, pin


class SetupError(Exception):
    pass


def read_pin(path):
    """(source, [(file, sha256, size, [url, ...])], digest of the pin's text)."""
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError as err:
        raise SetupError(f"no Chromium pin: {err}")
    source, packages = None, []
    for line in raw.decode("utf-8").splitlines():
        key, _, value = line.partition(":")
        if line.startswith("#") or not value:
            continue
        if key == "source":
            source = value.strip()
        elif key == "package":
            fields = value.split()
            try:
                name, sha256, size, urls = fields[0], fields[1], int(fields[2]), fields[3:]
            except (IndexError, ValueError):
                raise SetupError(f"the Chromium pin {path} has a bad line: {line}")
            if not urls or len(sha256) != 64 or "/" in name:
                raise SetupError(f"the Chromium pin {path} has a bad line: {line}")
            packages.append((name, sha256, size, urls))
    if not (source and packages):
        raise SetupError(f"the Chromium pin {path} lists no source or no package")
    return source, packages, hashlib.sha256(raw).hexdigest()[:16]


def paths(folder):
    return {"binary": os.path.join(folder, "chromium", "chromium"), "lib": os.path.join(folder, "lib")}


def installed(data, pin_path):
    """The paths of the Chromium of this pin, the image's or the one set up, else None (no network)."""
    try:
        digest = read_pin(pin_path)[2]
    except SetupError:
        return None
    if in_image(digest):
        return paths(SYSTEM)
    current = os.path.join(data, "chromium", "current")
    if os.path.realpath(current) != os.path.realpath(os.path.join(data, "chromium", digest)):
        return None
    found = paths(os.path.join(data, "chromium", digest))
    return found if os.access(found["binary"], os.X_OK) else None


def in_image(digest):
    """Whether the image carries this pin's Chromium."""
    try:
        with open(os.path.join(SYSTEM, "pin"), encoding="ascii") as f:
            return f.read().strip() == digest and os.access(paths(SYSTEM)["binary"], os.X_OK)
    except OSError:
        return False


def drop_home_copy(data, pin_path, log=None):
    """The copy an older image downloaded into the player's home goes once the image carries Chromium:
    nothing starts it any more (installed() gives the image's). Not while a set-up holds its lock."""
    root = os.path.join(data, "chromium")
    try:
        if not os.path.isdir(root) or os.path.islink(root) or not in_image(read_pin(pin_path)[2]):
            return False
        with open(os.path.join(root, ".lock"), "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            shutil.rmtree(root)
    except (OSError, SetupError):
        return False
    (log or _note)("the browser is in the image now: its copy in the home folder is deleted")
    return True


def bake(pin_path, cache, dest):
    """The pin's packages, fetched into cache (rootfs/fetch-chromium.sh), checked again and unpacked into the
    root being built. Its `pin` file is written last: a half-made one is never taken for Chromium."""
    _source, packages, digest = read_pin(pin_path)
    shutil.rmtree(dest, ignore_errors=True)
    for name, sha256, _size, _urls in packages:
        package = os.path.join(cache, name)
        with open(package, "rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != sha256:
                raise SetupError(f"{name} is not the pin's")
        unpack(package, dest, name)
    found = paths(dest)
    os.makedirs(found["lib"], exist_ok=True)
    if not os.access(found["binary"], os.X_OK):
        raise SetupError("the Chromium packages have no usr/lib/chromium/chromium")
    for folder, _dirs, files in os.walk(dest):  # every player's to read and run
        os.chmod(folder, 0o755)
        for name in files:
            path = os.path.join(folder, name)
            if not os.path.islink(path):
                os.chmod(path, 0o755 if os.stat(path).st_mode & 0o100 else 0o644)
    with open(os.path.join(dest, "pin"), "w", encoding="ascii") as f:
        f.write(digest + "\n")


def environment(found, base=None):
    """base (default os.environ) with what Chromium needs to find its libraries."""
    env = dict(os.environ if base is None else base)
    env["LD_LIBRARY_PATH"] = found["lib"]
    return env


def _placed(name):
    """Where a package's file goes in the set-up folder, or None when Chromium does not use it."""
    name = name[2:] if name.startswith("./") else name
    if name.startswith("usr/lib/chromium/"):
        rest = name[len("usr/lib/chromium/"):]
        base = os.path.basename(rest)
        if not rest or base in LEFT_OUT or base.endswith(".TOC"):
            return None
        return "chromium/" + rest
    for top in LIB_DIRS:
        rest = name[len(top):] if name.startswith(top) else ""
        if rest and "/" not in rest and ".so" in rest:
            return "lib/" + rest
    return None


def _filter(member, dest):
    new = _placed(member.name)
    if new is None:
        return None
    if member.islnk():
        target = _placed(member.linkname)
        if target is None:
            return None
        member = member.replace(linkname=target, deep=False)
    return tarfile.data_filter(member.replace(name=new, deep=False), dest)


class _Part(io.RawIOBase):
    """size bytes of f, from where it stands: one member of an ar archive."""

    def __init__(self, f, size):
        self.f, self.left = f, size

    def readable(self):
        return True

    def readinto(self, b):
        n = min(len(b), self.left)
        if n <= 0:
            return 0
        got = self.f.readinto(memoryview(b)[:n])
        self.left -= got
        return got


def _data_member(f, label):
    """Seek f (a .deb, an ar archive) to its data.tar member: (size, compression)."""
    if f.read(8) != b"!<arch>\n":
        raise SetupError(f"{label} is not a Debian package")
    while True:
        head = f.read(60)
        if len(head) < 60:
            raise SetupError(f"{label} has no data.tar")
        name = head[:16].decode("ascii", "replace").strip().rstrip("/")
        size = int(head[48:58].decode("ascii").strip())
        if name.startswith("data.tar"):
            return size, name[len("data.tar"):].lstrip(".")
        f.seek(size + size % 2, os.SEEK_CUR)


def unpack(package, folder, label=None):
    """The used files of one .deb into folder (refused: anything that would leave it)."""
    label = label or os.path.basename(package)
    try:
        with open(package, "rb") as f:
            size, compression = _data_member(f, label)
            if compression not in ("", "xz", "gz", "bz2", "zst"):
                raise SetupError(f"{label}: data.tar.{compression} is not a format this unpacks")
            stream = io.BufferedReader(_Part(f, size), 1 << 20)
            with tarfile.open(fileobj=stream, mode=f"r|{compression}") as t:
                t.extractall(folder, filter=_filter)
    except SetupError:
        raise
    except (tarfile.TarError, OSError, EOFError, ValueError, lzma.LZMAError, zstd.ZstdError) as err:
        raise SetupError(f"could not unpack {label}: {err}")


def _clean(root):
    """All but `current` and the folder it points at: a killed set-up's .setup- folder (none runs now:
    the caller holds the lock) and older pins' folders. Done before the free-space check, so a killed
    set-up's leftovers never block the retry, and at the set-up after the one that replaced a folder, so
    a Chromium still running from it keeps its files."""
    keep = os.path.basename(os.path.realpath(os.path.join(root, "current")))
    for other in os.listdir(root):
        if other not in (keep, "current", ".lock"):
            path = os.path.join(root, other)
            if os.path.islink(path) or not os.path.isdir(path):
                os.unlink(path)
            else:
                shutil.rmtree(path, ignore_errors=True)


def _note(msg):
    print(f"store: {msg}", file=sys.stderr, flush=True)


def set_up(data, pin_path, fetch, progress, log=_note):
    """Chromium from the pin, each package downloaded with fetch(url, dest, sha256, progress) (which
    refuses a mismatch) from the first of its copies that comes, checked, unpacked; progress(done,
    total), never going back. The paths, as installed() gives them."""
    _source, packages, digest = read_pin(pin_path)
    if in_image(digest):
        progress(1, 1)
        return paths(SYSTEM)
    root = os.path.join(data, "chromium")
    os.makedirs(root, mode=0o700, exist_ok=True)
    with open(os.path.join(root, ".lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)  # one set-up at a time (two stores signing in)
        _clean(root)
        found = installed(data, pin_path)
        if found:
            progress(1, 1)
            return found
        total = sum(p[2] for p in packages)
        free = shutil.disk_usage(root).free
        if free < total * FREE_FACTOR:
            raise SetupError(f"not enough free space for Chromium: {total * FREE_FACTOR // 2**20} MiB "
                             f"wanted, {free // 2**20} MiB free")
        shown = [0]

        def report(value):
            if value > shown[0]:  # a copy that broke off and the next one starting over: no step back
                shown[0] = value
                progress(value, total)

        with tempfile.TemporaryDirectory(dir=root, prefix=".setup-") as tmp:
            folder = os.path.join(tmp, digest)
            done = 0
            for name, sha256, size, urls in packages:
                pkg = os.path.join(tmp, "package")
                for i, url in enumerate(urls):
                    try:
                        fetch(url, pkg, sha256,
                              lambda d, _t, base=done, size=size: report((base + min(d, size)) * DOWNLOAD_SHARE // 100))
                        break
                    except Exception as err:  # this copy did not come: the next one; the last one's failure is the set-up's
                        if i == len(urls) - 1:
                            raise
                        log(f"{err}; trying the next copy of {name}")
                unpack(pkg, folder, name)
                os.unlink(pkg)
                done += size
            found = paths(folder)
            if not os.access(found["binary"], os.X_OK):
                raise SetupError("the Chromium packages have no usr/lib/chromium/chromium")
            os.makedirs(found["lib"], exist_ok=True)
            final = os.path.join(root, digest)
            os.rename(folder, final)  # _clean() removed any old one: it was not `current`'s
        link = os.path.join(root, ".current")
        if os.path.lexists(link):
            os.unlink(link)
        os.symlink(digest, link)
        os.replace(link, os.path.join(root, "current"))
        progress(1, 1)
        return paths(final)
