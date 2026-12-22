# wine_end — a Windows game's Exit, without the two seconds Wine's helpers take over it.
#
# OGUI's Exit sends TERM to every process of the game at once, wineserver included. A winedevice.exe that
# outlives the server then waits two seconds for its answer before it goes (Hades on the MANGMI Pocket Max,
# Caveblazers, 2026-12-22), and the launch, its Cloud upload and the menus wait with it. Without its server
# no Wine process can do anything more, the registry was written as the server ended: what is left of
# them is killed. A game that quits by itself ends its helpers first and never gets here.
import ctypes
import os
import signal
import threading
import time

PR_SET_CHILD_SUBREAPER = 36
LOOK = 0.05    # s between two looks
GIVE_UP = 10   # s after the Exit: a server that still runs then is left alone


def adopt():
    """This process gets what the game's processes leave behind (its container's helpers outlive the
    container), so that `tree` finds them; False when the kernel refuses."""
    try:
        return ctypes.CDLL(None, use_errno=True).prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0) == 0
    except (OSError, AttributeError):
        return False


def tree(root):
    """{pid: its program's file name} of every process below root."""
    parents = {}
    for name in os.listdir("/proc"):
        if name.isdigit():
            try:
                with open(f"/proc/{name}/stat", encoding="utf-8", errors="replace") as f:
                    parents.setdefault(int(f.read().rsplit(")", 1)[1].split()[1]), []).append(int(name))
            except (OSError, IndexError, ValueError):
                continue
    found, todo = {}, [root]
    while todo:
        for pid in parents.get(todo.pop(), ()):
            if pid not in found:
                todo.append(pid)
                try:
                    found[pid] = os.path.basename(os.readlink(f"/proc/{pid}/exe"))
                except OSError:
                    found[pid] = ""
    return found


def finish(root=None):
    """Once the game's wineserver has gone, kill the Wine processes it left. Returns how many."""
    root = root or os.getpid()
    end = time.monotonic() + GIVE_UP
    while time.monotonic() < end:
        now = tree(root)
        wine = [pid for pid, program in now.items() if program.startswith("wine") and program != "wineserver"]
        if not wine:
            return 0
        if "wineserver" not in now.values():
            for pid in wine:
                try:
                    os.kill(pid, signal.SIGKILL)
                except OSError:
                    pass
            return len(wine)
        time.sleep(LOOK)
    return 0


def on_exit():
    """For the launch's TERM handler: `finish` beside the wait for the game. Not a daemon: a launch with
    nothing to upload ends before the helpers are killed, and Python waits for this thread then."""
    threading.Thread(target=finish).start()
