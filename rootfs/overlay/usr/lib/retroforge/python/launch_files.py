# launch_files — what every Windows game's launch reads of Proton and its runtime, read ahead from Play.
#
# WHY. The first Windows game after a boot reads the same ~290 MB of the two, in ~3700 small reads one
# after the other: most of its 15 s on an SD card (Mac VM with a card's timing, 2026-12-22). Asked for all
# at once as Play is pressed, while the launch does its shaders, saves and container, it took 11 s.
# Nothing more is read than the launch reads anyway, and once it is in memory asking again costs nothing.
#
# WHAT. The list is made here, once per Proton and runtime version: RECORD_AFTER s into a game, the
# ranges of the two folders' files that are in memory (mincore). Over MAX_BYTES is no launch's: Proton
# was just unpacked, or a prefix was made of it, and the next game's launch lists it instead. Kept in
# ~/.cache/retroforge/launch-files, one file per Proton and runtime, for the versions it was made for. Lists
# of before MADE_BY 2 held the DLLs that Proton copied at every launch, which it now reads only when they
# changed (proton_copies.py): they are made again.
#
# HOW. Both run beside the launch as processes of their own (`launch_files.py read|record PROTON
# RUNTIME`), not threads: the launchers fork with a preexec_fn. The launch ends them as it ends, since OGUI
# ends a game only once every process of it has gone. fadvise reads no more per call than the disk's read-ahead
# window (force_page_cache_ra) and drops the rest, hence STEP: the kernel's default window, which a USB stick
# has. SD cards have 256 KB here, and 150 MB take 1.9 s in these steps, 1.8 s in 256 KB ones (Pocket Max,
# 2026-12-22). A device with little memory free is left alone.
#
# TEST SEAMS (tests/test-launch-files.sh): XDG_CACHE_HOME, RETROFORGE_LAUNCH_FILES_AFTER (s, 40; "" for no
# read-ahead and no list), RETROFORGE_MEMINFO.
import atexit
import ctypes
import hashlib
import json
import mmap
import os
import subprocess
import sys
import time

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "retroforge", "launch-files")
RECORD_AFTER = os.environ.get("RETROFORGE_LAUNCH_FILES_AFTER", "40")
MEMINFO = os.environ.get("RETROFORGE_MEMINFO", "/proc/meminfo")
MAX_BYTES = 400 << 20
MIN_FREE = 1 << 30
STEP = 128 << 10
MADE_BY = 2


def log(msg):
    print(f"launch-files: {msg}", file=sys.stderr, flush=True)


def versions(proton, runtime):
    """What a list is good for: both folders at their versions; None when either says none."""
    out = [["launch_files", MADE_BY]]
    for path in (os.path.join(proton, "version"), os.path.join(runtime, "VERSIONS.txt")):
        try:
            st = os.stat(path)
        except OSError:
            return None
        out.append([path, st.st_size, st.st_mtime_ns])
    return out


def list_path(proton, runtime):
    return os.path.join(CACHE, hashlib.sha256(f"{proton}\0{runtime}".encode()).hexdigest()[:16] + ".json")


def load(proton, runtime):
    """The list's ranges, [path, offset, length] each; None without one for these versions."""
    try:
        with open(list_path(proton, runtime), encoding="utf-8") as f:
            data = json.load(f)
        if data["versions"] == versions(proton, runtime):
            return [(str(p), int(o), int(n)) for p, o, n in data["ranges"]]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return None


def free_memory():
    """MemAvailable in bytes; 0 when it cannot be read."""
    try:
        with open(MEMINFO, encoding="ascii") as f:
            return next(int(line.split()[1]) << 10 for line in f if line.startswith("MemAvailable:"))
    except (OSError, ValueError, IndexError, StopIteration):
        return 0


def read(proton, runtime):
    """Ask for every range of the list, STEP by STEP. Returns the bytes asked for."""
    ranges = load(proton, runtime)
    if not ranges or free_memory() < MIN_FREE:
        return 0
    asked, path, fd = 0, None, -1
    for p, offset, length in ranges:
        if p != path:
            if fd >= 0:
                os.close(fd)
            path = p
            try:
                fd = os.open(p, os.O_RDONLY | os.O_CLOEXEC)
            except OSError:
                fd = -1  # gone since: the rest still counts
        if fd < 0:
            continue
        for at in range(offset, offset + length, STEP):
            os.posix_fadvise(fd, at, min(STEP, offset + length - at), os.POSIX_FADV_WILLNEED)
        asked += length
    if fd >= 0:
        os.close(fd)
    return asked


def in_memory(tops):
    """[[path, offset, length], ...] of every range of the files below tops that is in memory."""
    libc, page = ctypes.CDLL(None, use_errno=True), mmap.PAGESIZE
    libc.mmap.restype = ctypes.c_void_p
    libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
    libc.munmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
    libc.mincore.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_char_p]
    out, seen = [], set()
    for top in tops:
        for folder, subs, files in os.walk(top):
            # The runtime's var/tmp-*: each launch's own hard links to its files, gone after it.
            subs[:] = sorted(d for d in subs if not (os.path.basename(folder) == "var" and d.startswith("tmp-")))
            for name in sorted(files):
                path = os.path.join(folder, name)
                try:
                    fd = os.open(path, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW | os.O_NOATIME | os.O_NONBLOCK)
                except OSError:
                    continue
                st = os.fstat(fd)
                size = st.st_size
                at = libc.mmap(None, size, mmap.PROT_READ, mmap.MAP_SHARED, fd, 0) if size and st.st_ino not in seen else None
                os.close(fd)
                seen.add(st.st_ino)
                if at in (None, ctypes.c_void_p(-1).value):
                    continue
                pages = (size + page - 1) // page
                vec = ctypes.create_string_buffer(pages)
                known = libc.mincore(at, size, vec) == 0
                libc.munmap(at, size)
                held = bytes(b & 1 for b in vec.raw[:pages]) if known else b""
                start = held.find(1)
                while start >= 0:
                    end = held.find(0, start)
                    end = pages if end < 0 else end
                    out.append([path, start * page, (end - start) * page])
                    start = held.find(1, end)
    return out


def record(proton, runtime):
    """Write the list for these versions; False when what is in memory is no launch's."""
    made_for = versions(proton, runtime)
    ranges = in_memory((runtime, proton))
    total = sum(n for _p, _o, n in ranges)
    if made_for is None or not total or total > MAX_BYTES:
        log(f"no list yet: {total >> 20} MiB of Proton and its runtime are in memory (at most {MAX_BYTES >> 20})")
        return False
    path = list_path(proton, runtime)
    os.makedirs(CACHE, exist_ok=True)
    with open(f"{path}.tmp", "w", encoding="utf-8") as f:
        json.dump({"versions": made_for, "ranges": ranges}, f)
    os.replace(f"{path}.tmp", path)
    log(f"a launch reads {total >> 20} MiB of Proton and its runtime ({len(ranges)} ranges): read ahead from the next Play")
    return True


def beside(verb, proton, runtime):
    """verb in a process of its own, ended with this one."""
    try:
        proc = subprocess.Popen([sys.executable, "-I", os.path.realpath(__file__), verb, proton, runtime],
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    except OSError as err:
        log(f"not started: {err}")
        return

    def end():
        proc.kill()
        proc.wait()
    atexit.register(end)


def play(proton, runtime):
    """Play was pressed on a game this Proton runs."""
    if RECORD_AFTER and load(proton, runtime):
        beside("read", proton, runtime)


def started(proton, runtime):
    """The game is being started: list what its launch reads, unless that is known."""
    if RECORD_AFTER and versions(proton, runtime) and not load(proton, runtime):
        beside("record", proton, runtime)


def main(argv):
    if len(argv) != 4 or argv[1] not in ("read", "record"):
        log("usage: launch_files.py read|record PROTON RUNTIME")
        return 2
    if argv[1] == "read":
        read(*argv[2:])
        return 0
    time.sleep(float(RECORD_AFTER))
    os.nice(19)  # the game runs
    return 0 if record(*argv[2:]) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
