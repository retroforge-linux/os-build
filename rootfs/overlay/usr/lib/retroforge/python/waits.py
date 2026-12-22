# waits — what a launch waits for, shared by the store helper (GOG, Epic, Steam sign-in) and
# retroforge-steam-direct (Steam games): the clock, a game's update lock, and a process's end.
#
# clock_set(): Steam's TLS needs the clock. A fresh card starts at systemd-timesyncd's saved clock, as
#   old as the image (Nov 28 on the Retroid Pocket Duo, 2026-12-08), until it has synced over the
#   network: a sign-in at 82 s after boot failed "invalid peer certificate: certificate not valid yet",
#   and the clock synced at 85 s. timesyncd writes <its runtime folder>/synchronized once it has; no such
#   folder: nothing to wait for. TEST SEAMS: RETROFORGE_TIMESYNC_DIR, RETROFORGE_CLOCK_WAIT (s, 30).
#
# hold(path, label, log): a game's lock (flock on path) for its launch. An update holding it (the
#   background run's, whose pid is in UPDATE_PID), or other background work (Steam's shader pre-cache,
#   fetched after a game), is stopped first: the game comes before it, and the next run finishes it.
#   Background work is frozen by then (a game starts), and a frozen process neither ends on a signal nor
#   lets go: `background end` thaws it for that. A game started again just after it was closed waited
#   the whole UPDATE_WAIT for its own frozen shader fetch (Hades, Pocket Max, 2026-12-22).
#   After UPDATE_WAIT s the game starts anyway, said; None then.
#   TEST SEAMS: RETROFORGE_BACKGROUND (the helper), RETROFORGE_LOCKS (/proc/locks).
#
# wait_exit(pid): block until pid ends, on a pidfd (no timer wakeups while a game runs); polled only
#   where there is no pidfd, or for a stand-in /proc (a test's).
import fcntl
import os
import select
import signal
import subprocess
import time

TIMESYNC_DIR = os.environ.get("RETROFORGE_TIMESYNC_DIR", "/run/systemd/timesync")
CLOCK_WAIT = float(os.environ.get("RETROFORGE_CLOCK_WAIT", "30"))
UPDATE_PID = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "retroforge", "update.pid")
UPDATE_WAIT = 60  # s for a stopped update to let go of a game started during it
POLL = 0.5
HOLD_POLL = 0.1  # s: a launch is waiting
BACKGROUND = os.environ.get("RETROFORGE_BACKGROUND", "/usr/lib/retroforge/background")
LOCKS = os.environ.get("RETROFORGE_LOCKS", "/proc/locks")
SLICE = "/retroforge-background.slice/"


def clock_set():
    """True once the clock is synced (or nothing syncs it), waiting CLOCK_WAIT s at most."""
    if not os.path.isdir(TIMESYNC_DIR):
        return True
    deadline = time.monotonic() + CLOCK_WAIT
    while not os.path.exists(os.path.join(TIMESYNC_DIR, "synchronized")):
        if time.monotonic() >= deadline:
            return False
        time.sleep(POLL)
    return True


def holder(fd):
    """The pid holding the flock on fd's file (/proc/locks: "1: FLOCK ADVISORY WRITE PID MAJ:MIN:INODE 0 EOF"),
    or None."""
    st = os.fstat(fd)
    key = f"{os.major(st.st_dev):02x}:{os.minor(st.st_dev):02x}:{st.st_ino}"
    try:
        with open(LOCKS) as f:
            for line in f:
                words = line.split()
                if len(words) > 5 and words[1] == "FLOCK" and words[5] == key:
                    return int(words[4])
    except (OSError, ValueError):
        pass
    return None


def in_background(pid):
    """Whether pid is RetroForge's own background work (/usr/lib/retroforge/background)."""
    try:
        with open(f"/proc/{pid}/cgroup") as f:
            return SLICE in f.read()
    except OSError:
        return False


def end(pid):
    """TERM to pid; background work through its helper, which thaws it so that it can end."""
    if in_background(pid):
        try:
            subprocess.Popen([BACKGROUND, "end", str(pid)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True)
            return
        except OSError:
            pass  # no helper: the signal alone
    os.kill(pid, signal.SIGTERM)


def hold(path, label, log, mode=0o600):
    """The open, flocked fd of path once had (see above); None when it cannot be had in UPDATE_WAIT s or
    cannot be opened."""
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd = os.open(path, os.O_RDWR | os.O_CREAT, mode)
    except OSError as err:
        log(f"no update lock for {label}: {err}")
        return None
    deadline = updating = None
    ended = set()
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return fd
        except BlockingIOError:
            pass
        if deadline is None:
            deadline = time.monotonic() + UPDATE_WAIT
            try:
                with open(UPDATE_PID) as f:
                    pid = int(f.read().split()[0])
                end(pid)
                updating = pid
                log(f"{label} was being updated: the update is stopped (the next one finishes it)")
            except (OSError, ValueError, IndexError):
                pass
        if updating is None or not os.path.exists(f"/proc/{updating}"):  # an update ends its own children
            pid = holder(fd)
            if pid and pid not in ended and in_background(pid):
                ended.add(pid)
                try:
                    end(pid)
                    log(f"{label} was held by background work: it is stopped (the next one finishes it)")
                except OSError:
                    pass  # gone meanwhile
            elif updating is None and not ended:
                log(f"{label} is being installed or updated: waiting for it")
                ended.add(None)
        if time.monotonic() > deadline:
            log(f"{label} is still being updated after {UPDATE_WAIT} s: starting it anyway")
            os.close(fd)
            return None
        time.sleep(HOLD_POLL)


def wait_exit(pid, proc="/proc", poll=1.0):
    """Return once pid has ended."""
    if proc == "/proc":
        try:
            fd = os.pidfd_open(pid)
        except ProcessLookupError:
            return
        except OSError:
            fd = None  # no pidfd on this kernel: poll below
        if fd is not None:
            try:
                p = select.poll()
                p.register(fd, select.POLLIN)
                p.poll()
            finally:
                os.close(fd)
            return
    while os.path.exists(os.path.join(proc, str(pid))):
        time.sleep(poll)
