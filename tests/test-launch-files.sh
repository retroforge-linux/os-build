#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/python/launch_files.py: Proton and its runtime read ahead from Play.
#
#   tests/test-launch-files.sh     (Linux: page cache, mincore, fadvise)
#
# WHY THIS EXISTS. A mistake here shows only as a slower launch, or as a game that will not end: a list of
# the wrong files (a launch's own hard links, a Proton just unpacked, an old version's) is read for
# nothing, a request over the disk's window is silently cut, and a helper that outlives its launch keeps
# the game running for OGUI.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
U="$ROOT/rootfs/overlay/usr"; MOD="$U/lib/retroforge/python/launch_files.py"
[ -f "$MOD" ] || { echo "missing: $MOD" >&2; exit 1; }
[ -r /proc/meminfo ] || { echo "SKIP: no /proc here (run it on Linux)"; exit 0; }
T="$(mktemp -d -p /var/tmp)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }  # a disk: tmpfs is always in memory
trap 'rm -r "$T"' EXIT

PYTHONDONTWRITEBYTECODE=1 XDG_CACHE_HOME="$T/cache" python3 - "$MOD" "$T" "$U" <<'PY'
import importlib.util, json, os, subprocess, sys, time
MOD, T, U = sys.argv[1:4]
spec = importlib.util.spec_from_file_location("launch_files", MOD); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
passed = failed = 0

def check(case, good, seen=""):
    global passed, failed
    passed, failed = passed + bool(good), failed + (not good)
    print(f"  {'ok  ' if good else 'FAIL'} {case}" + ("" if good else f" -- {seen}"))

def put(path, size):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(os.urandom(size)); f.flush(); os.fsync(f.fileno())

def drop(path):
    """The file out of memory; asked again while the disk still holds on to some of it."""
    end = time.monotonic() + 5
    while True:
        fd = os.open(path, os.O_RDONLY); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
        if time.monotonic() > end or not any(p == path for p, _o, _n in m.in_memory((os.path.dirname(path),))):
            return
        time.sleep(0.05)

def read_part(path, offset, length):
    """Only this part of a file that is not in memory: no read-ahead. (Part of one can't be dropped: the
    kernel keeps files in blocks of up to 2 MB, and a block goes whole or not at all.)"""
    fd = os.open(path, os.O_RDONLY); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_RANDOM)
    os.pread(fd, length, offset); os.close(fd)

P, R, MB = f"{T}/proton", f"{T}/runtime", 1 << 20
put(f"{P}/version", 20); put(f"{R}/VERSIONS.txt", 20)
put(f"{P}/files/used.dll", 2 * MB); put(f"{P}/files/cold.dll", MB); put(f"{P}/files/half.dll", MB); put(f"{R}/lib.so", MB)
put(f"{R}/var/tmp-ABC/own", MB); os.link(f"{R}/lib.so", f"{R}/var/tmp-ABC/lib.so"); os.symlink("lib.so", f"{R}/link.so")
drop(f"{P}/files/cold.dll"); drop(f"{P}/files/half.dll"); read_part(f"{P}/files/half.dll", MB // 2, MB // 2)
meminfo = f"{T}/meminfo"
def memory(gib):
    with open(meminfo, "w") as f:
        f.write(f"MemTotal: 8000000 kB\nMemAvailable: {int(gib * MB)} kB\n")
memory(4); m.MEMINFO = meminfo

check("no list yet: nothing to read", m.load(P, R) is None and m.read(P, R) == 0)
check("what is in memory is listed", m.record(P, R))
ranges = m.load(P, R) or []
names = {os.path.relpath(p, T) for p, _o, _n in ranges}
check("the files a launch read, whole", [f"{P}/files/used.dll", 0, 2 * MB] in [list(r) for r in ranges], ranges)
check("only the part of a file that was read", [f"{P}/files/half.dll", MB // 2, MB // 2] in [list(r) for r in ranges], ranges)
check("not the files it did not read", "proton/files/cold.dll" not in names, names)
check("a file once: no links, no launch's own copies", "runtime/lib.so" in names and not any("tmp-" in n or "link.so" in n for n in names), names)

for p, _o, _n in ranges:
    drop(p)
cold = sum(n for _p, _o, n in m.in_memory((P, R)))
asked, real = [], os.posix_fadvise
def fadvise(fd, offset, length, advice):
    asked.append(length); real(fd, offset, length, advice)
os.posix_fadvise = fadvise; total = m.read(P, R); os.posix_fadvise = real
end, back = time.monotonic() + 5, []
while time.monotonic() < end and sum(n for _p, _o, n in back) < total:
    time.sleep(0.05); back = m.in_memory((R, P))
check("read ahead, all of the list is in memory again", cold < MB and sum(n for _p, _o, n in back) >= total > 3 * MB, (cold, total, back))
check("asked for in pieces no longer than the disk's window", asked and max(asked) <= 128 << 10, max(asked or [0]))
os.rename(f"{P}/files/used.dll", f"{P}/files/gone"); less = m.read(P, R); os.rename(f"{P}/files/gone", f"{P}/files/used.dll")
check("a file that is gone does not stop the rest", less == total - 2 * MB, (less, total))
memory(0.5); check("a device short of memory reads nothing ahead", m.read(P, R) == 0); memory(4)

put(f"{P}/version", 24)
check("another Proton version: its list no longer counts", m.load(P, R) is None and m.read(P, R) == 0)
m.MAX_BYTES = MB
check("more in memory than a launch reads: no list", not m.record(P, R) and m.load(P, R) is None)

def launch(call, after, quits=0.0):
    """A launch that calls play or started, then ends: (seconds it took, helpers it left)."""
    code = (f"import importlib.util, time; s = importlib.util.spec_from_file_location('launch_files', {MOD!r});"
            f" m = importlib.util.module_from_spec(s); s.loader.exec_module(m); m.{call}({P!r}, {R!r}); time.sleep({quits})")
    t = time.monotonic()
    subprocess.run([sys.executable, "-c", code], env=dict(os.environ, RETROFORGE_LAUNCH_FILES_AFTER=after), timeout=30)
    took, left = time.monotonic() - t, []
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                if b"launch_files.py\0re" in f.read():  # read, record
                    left.append(pid)
        except OSError:
            pass
    return took, left

took, left = launch("started", "30")
check("a game that ends early takes its helper along", took < 5 and not left, (took, left))
check("and leaves no list", m.load(P, R) is None)
launch("started", "0", 2.0)
check("a game that runs gets its Proton's list", bool(m.load(P, R)))
stamp = os.stat(m.list_path(P, R)).st_mtime_ns
launch("started", "0", 0.5)
check("made once per version", os.stat(m.list_path(P, R)).st_mtime_ns == stamp)
os.remove(m.list_path(P, R)); launch("started", "", 0.5)
check("turned off: no list", m.load(P, R) is None)

with open(f"{U}/bin/retroforge-steam-direct") as f:
    direct = f.read().split("def launch_game(")[1]
with open(f"{U}/lib/retroforge/store") as f:
    store = f.read().split("\ndef launch(")[1]
check("Steam games: from Play, before the shaders", 0 < direct.find("launch_files.play(") < direct.find("[SHADER_REPLAY"))
check("GOG and Epic games: from Play, before the saves", 0 < store.find("launch_files.play(") < store.find("sync_saves(gid, \"down\")"))
print(f"\n{passed} passed, {failed} failed"); sys.exit(1 if failed else 0)
PY
