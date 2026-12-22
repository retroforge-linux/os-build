#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/python/wine_end.py: what Wine leaves running after a game's Exit.
#
#   tests/test-wine-end.sh     (Linux: it reads the real /proc)
#
# WHY THIS EXISTS. The rule ends processes with KILL, so it must only ever reach Wine's own, and only once
# their wineserver has gone: a helper killed before that could lose the game's registry, and a launch's
# other processes (its Cloud upload) are never touched. Not reaching them costs two seconds at every Exit.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOD="$ROOT/rootfs/overlay/usr/lib/retroforge/python/wine_end.py"
[ -f "$MOD" ] || { echo "missing: $MOD" >&2; exit 1; }
[ -r /proc/self/stat ] || { echo "SKIP: no /proc here (run it on Linux)"; exit 0; }
T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -r "$T"' EXIT
for name in wineserver wine wine-preloader upload; do cp "$(readlink -f "$(command -v sleep)")" "$T/$name"; done
# A multi-call sleep (coreutils --enable-single-binary) goes by its name: a copy of Python then, asleep.
"$T/wine" 0 2>/dev/null || for name in wineserver wine wine-preloader upload; do
  cp "$(python3 -c 'import os,sys; print(os.path.realpath(sys.executable))')" "$T/$name"; done

PYTHONDONTWRITEBYTECODE=1 python3 - "$MOD" "$T" <<'PY'
import importlib.util, os, signal, subprocess, sys, threading, time
spec = importlib.util.spec_from_file_location("wine_end", sys.argv[1]); w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
T, passed, failed = sys.argv[2], 0, 0
multi = subprocess.run([f"{T}/wine", "0"], stderr=subprocess.DEVNULL).returncode != 0

def start(name):
    args = [f"{T}/{name}", "60"] if not multi else [f"{T}/{name}", "-c", "import time; time.sleep(60)"]
    p = subprocess.Popen(args); time.sleep(0.1); return p

def check(case, good, seen=""):
    global passed, failed
    passed, failed = passed + bool(good), failed + (not good)
    print(f"  {'ok  ' if good else 'FAIL'} {case}" + ("" if good else f" -- {seen}"))

def stop(*ps):
    for p in ps:
        p.kill(); p.wait()

w.GIVE_UP = 1.5
left, pre, up = start("wine"), start("wine-preloader"), start("upload")
t = time.monotonic(); n = w.finish(); took = time.monotonic() - t
check("Wine's processes without a server are killed at once", n == 2 and left.wait(1) == pre.wait(1) == -signal.SIGKILL and took < 0.5, (n, took))
check("the launch's other processes are left alone", up.poll() is None)
check("with no Wine left there is nothing to do", w.finish() == 0)
stop(up)

server, wine = start("wineserver"), start("wine")
t = time.monotonic(); n = w.finish()
check("while the server runs its processes are left alone, for GIVE_UP s", n == 0 and wine.poll() is None and server.poll() is None and time.monotonic() - t >= 1.4, n)
w.GIVE_UP = 5
threading.Timer(0.4, lambda: (server.terminate(), server.wait())).start()
t = time.monotonic(); n = w.finish(); took = time.monotonic() - t
check("once the server has gone they are killed", n == 1 and wine.wait(1) == -signal.SIGKILL and 0.3 < took < 1.2, (n, took))

check("this process adopts what a game's processes leave", w.adopt())
arg = "['60']" if not multi else "['-c', 'import time; time.sleep(60)']"
pid = int(subprocess.run([sys.executable, "-c", f"import subprocess; print(subprocess.Popen(['{T}/wine'] + {arg}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).pid)"], capture_output=True, text=True).stdout)
time.sleep(0.1)
found = w.tree(os.getpid()); n = w.finish()
check("a helper whose parent has gone is found and killed", found.get(pid) == "wine" and n == 1, (found, n))

code = f"""import importlib.util, subprocess, sys
s = importlib.util.spec_from_file_location("wine_end", {sys.argv[1]!r}); w = importlib.util.module_from_spec(s); s.loader.exec_module(w)
run = lambda n: subprocess.Popen(["{T}/" + n] + {arg}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
server, wine = run("wineserver"), run("wine")
print(wine.pid, flush=True); w.on_exit(); server.terminate(); server.wait()"""
pid = int(subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=20).stdout)
try:
    state = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[0]
except OSError:
    state = "gone"
check("a launch that ends at once still kills them first", state in ("gone", "Z"), state)
if state not in ("gone", "Z"):
    os.kill(pid, signal.SIGKILL)
print(f"\n{passed} passed, {failed} failed"); sys.exit(1 if failed else 0)
PY
