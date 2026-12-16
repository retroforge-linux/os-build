#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/python/waits.py: what the store helper and retroforge-steam-direct
# wait for before and during a launch.
#
#   tests/test-waits.sh
#
# WHY THIS EXISTS. Each wait fails quietly on a device:
#   - wait_exit: a pidfd, so nothing wakes while a game runs; it must still return when the process ends
#     (or at once when it is gone), and a stand-in /proc (the suites' RETROFORGE_PROC) is polled.
#   - hold: a launch takes the game's lock from a background update by stopping it (update.pid), and
#     starts anyway, said, when it never gets it.
#   - clock_set: no timesyncd folder is nothing to wait for; a clock that never syncs gives up.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$ROOT/rootfs/overlay/usr/lib/retroforge/python"
T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

PYTHONPATH="$PY" XDG_RUNTIME_DIR="$T/run" RETROFORGE_TIMESYNC_DIR="$T/timesync" RETROFORGE_CLOCK_WAIT=1 \
  python3 - "$T" <<'PY'
import os, subprocess, sys, time
import waits

T = sys.argv[1]
passed = failed = 0
def check(case, cond, what, got=""):
    global passed, failed
    if cond:
        passed += 1; print(f"  ok   {case} -- {what}")
    else:
        failed += 1; print(f"  FAIL {case} -- {what}: {got}")

# wait_exit
p = subprocess.Popen(["sleep", "0.6"])
t = time.monotonic(); waits.wait_exit(p.pid); took = time.monotonic() - t; p.wait()
check("wait_exit", 0.4 < took < 3, "returns once the process ends", f"{took:.2f} s")
t = time.monotonic(); waits.wait_exit(p.pid); took = time.monotonic() - t
check("wait_exit", took < 0.5, "a process already gone: at once", f"{took:.2f} s")
proc = os.path.join(T, "proc"); os.makedirs(os.path.join(proc, "4242"))
subprocess.Popen(["sh", "-c", f"sleep 0.5; rmdir {proc}/4242"])
t = time.monotonic(); waits.wait_exit(4242, proc, poll=0.1); took = time.monotonic() - t
check("wait_exit", 0.3 < took < 3, "a stand-in /proc is polled until the pid's folder goes", f"{took:.2f} s")

# hold
logs = []
lock = os.path.join(T, "locks", "game.lock")
fd = waits.hold(lock, "app 1", logs.append)
check("hold", fd is not None and not logs, "a free lock: taken at once, nothing said", logs)
holder = subprocess.Popen([sys.executable, "-c",
    "import fcntl,os,signal,sys,time; fd=os.open(sys.argv[1], os.O_RDWR); fcntl.flock(fd, fcntl.LOCK_EX);"
    "signal.signal(signal.SIGTERM, lambda *a: sys.exit(0)); open(sys.argv[2],'w').write('ready'); time.sleep(30)",
    lock, os.path.join(T, "ready")])
os.close(fd)
while not os.path.exists(os.path.join(T, "ready")):
    time.sleep(0.05)
os.makedirs(os.path.dirname(waits.UPDATE_PID), exist_ok=True)
with open(waits.UPDATE_PID, "w") as f:
    f.write(f"{holder.pid} store-update\n")
logs.clear(); t = time.monotonic()
fd = waits.hold(lock, "app 1", logs.append); took = time.monotonic() - t
check("hold", fd is not None and holder.wait(5) == 0 and took < 5,
      "an update holding it is stopped (SIGTERM to update.pid) and the lock taken", f"{logs} {took:.1f} s")
check("hold", any("app 1 was being updated: the update is stopped" in m for m in logs), "and it says so", logs)
os.unlink(waits.UPDATE_PID)
waits.UPDATE_WAIT = 1
logs.clear(); t = time.monotonic()
fd2 = waits.hold(lock, "app 1", logs.append); took = time.monotonic() - t
check("hold", fd2 is None and 0.9 < took < 4 and any("starting it anyway" in m for m in logs)
      and any("is being installed or updated: waiting" in m for m in logs),
      "held by something else with no update.pid: waits UPDATE_WAIT s, then None, said", f"{logs} {took:.1f} s")
os.close(fd)
logs.clear()
check("hold", waits.hold("/proc/1/no/such/lock", "app 2", logs.append) is None
      and any(m.startswith("no update lock for app 2") for m in logs), "a lock it cannot open: None, said", logs)

# clock_set
check("clock_set", waits.clock_set(), "no timesyncd folder: nothing to wait for")
os.makedirs(waits.TIMESYNC_DIR)
t = time.monotonic(); r = waits.clock_set(); took = time.monotonic() - t
check("clock_set", r is False and 0.9 < took < 3, "never synced: False after RETROFORGE_CLOCK_WAIT s", f"{r} {took:.1f} s")
open(os.path.join(waits.TIMESYNC_DIR, "synchronized"), "w").close()
check("clock_set", waits.clock_set(), "synced: True")

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
