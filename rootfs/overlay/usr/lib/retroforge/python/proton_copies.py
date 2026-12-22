# proton_copies — Proton's copies into a game's prefix, made once instead of at every launch.
#
# WHY. At every launch Proton's setup_prefix deletes and copies again the DLLs it puts into the game's
# prefix as files (DXVK, vkd3d-proton, Steam's client, OpenVR): 26 files, 123 MB for Hades, each the same
# as the one it deletes. That step took 4-5 s of a launch from an SD card, 11 s once (MANGMI Pocket Max,
# 2026-12-22), and wrote the same 123 MB to the card each time.
#
# WHAT. /usr/lib/retroforge/steam-compat-tools puts this file into our Proton's folder as
# retroforge_copies.py, and our user_settings.py there, which Proton imports before it sets the prefix up,
# calls install(): Proton's try_copy then leaves a file alone when it is still the one it copied there.
#
# WHEN A FILE IS STILL THAT ONE. Not by size and date: every file of a Proton release has the build's
# date, and a rebuilt DLL often the same size. The source and the copy must both be the very files of
# the copy made then (inode, size, mtime, ctime; any write, chmod or replacement moves the ctime). So a
# DLL a game's installer or a mod replaced, a new Proton, or another DXVK is copied as before. What was
# copied is kept in the game's compatdata folder (RECORD), and only once the copies are on the disk
# (SYNC_AFTER s later, beside the game): a file a power cut left empty is never taken for a good one. A
# game that ends before that copies again next time.
#
# The sources are dropped from memory once copied: nothing reads them again, and launch_files would list
# them as something every launch needs.
import json
import os
import stat
import sys
import threading
import time

RECORD = "retroforge-copies.json"
SYNC_AFTER = 15
# try_copy's words this knows; a call with others (copy_metadata: the player's own files) is Proton's alone.
KNOWN = {"track_file", "link_debug", "optional"}


def same(st):
    """What a file is known by."""
    return [st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns]


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def drop(path):
    """path's pages out of memory."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_CLOEXEC)
    except OSError:
        return
    try:
        os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
    except OSError:
        pass
    finally:
        os.close(fd)


class Copies:
    """try_copy for one run of Proton."""

    def __init__(self, copy, log):
        self.copy, self.log = copy, log
        self.records = {}  # record file: what it held
        self.made = {}  # record file: {copy: [source, same(source), same(copy)]} of this run
        self.lock = threading.Lock()

    def known(self, record, src, source, to):
        """Whether to is still the copy made of src (source: same(src) now)."""
        if record not in self.records:
            self.records[record] = load(record)
        entry = self.records[record].get(to)
        if not entry or os.path.lexists(to + ".debug") or os.path.exists(src + ".debug"):
            return False
        st = os.lstat(to)
        return stat.S_ISREG(st.st_mode) and entry == [src, source, same(st)]

    def try_copy(self, src, dst, prefix=None, *args, **words):
        if prefix is None or args or not set(words) <= KNOWN:
            return self.copy(src, dst, prefix, *args, **words)
        to = os.path.join(prefix, dst)
        if os.path.isdir(to):
            to = os.path.join(to, os.path.basename(src))
        record = os.path.join(os.path.dirname(os.path.normpath(prefix)), RECORD)
        source = None
        try:
            source = same(os.stat(src))
            if self.known(record, src, source, to):
                return None
        except OSError:
            pass  # one of them is not there: Proton copies it, or says so
        self.copy(src, dst, prefix, **words)
        try:
            entry = [src, source, same(os.lstat(to))]
        except OSError:
            return None
        if source is None:
            return None  # an optional file this Proton does not have
        drop(src)
        with self.lock:
            first = not self.made
            self.made.setdefault(record, {})[to] = entry
        if first:
            threading.Thread(target=self.keep, daemon=True).start()
        return None

    def keep(self):
        """Write down what was copied, once it is on the disk."""
        time.sleep(SYNC_AFTER)
        with self.lock:
            made = {record: dict(entries) for record, entries in self.made.items()}
        for record, entries in made.items():
            good = {}
            for to, entry in entries.items():
                try:
                    fd = os.open(to, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
                    try:
                        os.fsync(fd)
                        if same(os.fstat(fd)) == entry[2]:  # else the game replaced it meanwhile
                            good[to] = entry
                    finally:
                        os.close(fd)
                except OSError:
                    pass
            try:
                with open(record + ".tmp", "w", encoding="utf-8") as f:
                    json.dump({**self.records.get(record, {}), **good}, f)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(record + ".tmp", record)
            except OSError as err:
                self.log(f"RetroForge: Proton's copies are made again next time: {err}")
                continue
            size = sum(entry[2][1] for entry in good.values())
            self.log(f"RetroForge: {len(good)} files ({size / 1e6:.0f} MB) copied into the prefix, kept from the next launch on")


def install(proton=None):
    """Puts Copies into Proton's script (__main__). Nothing on one without a try_copy."""
    proton = proton or sys.modules["__main__"]
    copy = getattr(proton, "try_copy", None)
    if copy is not None:
        proton.try_copy = Copies(copy, getattr(proton, "log", lambda _msg: None)).try_copy
