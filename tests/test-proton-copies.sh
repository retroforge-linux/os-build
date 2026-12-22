#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/python/proton_copies.py: Proton's copies into a game's prefix made
# once, not at every launch.
#
#   tests/test-proton-copies.sh     (Linux: page cache, mincore)
#
# WHY THIS EXISTS. A file wrongly left alone is a game that breaks for good: an old DXVK under a new
# Proton, a mod's DLL Proton used to put right, a file a power cut left empty. Each must be copied again;
# only the very file of the last copy, made from the very same source, stays. And Proton must go on
# without any of this when it is not there.
# A stand-in for Proton's try_copy (delete, copy, note a new file in tracked_files) counts its copies.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
L="$ROOT/rootfs/overlay/usr/lib/retroforge"
for f in "$L/python/proton_copies.py" "$L/steam-compat-tools"; do [ -f "$f" ] || { echo "missing: $f" >&2; exit 1; }; done
[ -r /proc/meminfo ] || { echo "SKIP: no /proc here (run it on Linux)"; exit 0; }
T="$(mktemp -d -p /var/tmp)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }  # a disk: tmpfs is always in memory
trap 'rm -r "$T"' EXIT

PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$L/python" python3 - "$T" "$L" <<'PY'
import importlib.machinery, importlib.util, json, os, shutil, stat, subprocess, sys, time, types
import launch_files, proton_copies as m
T, L = sys.argv[1:3]
passed = failed = 0

def check(case, good, seen=""):
    global passed, failed
    passed, failed = passed + bool(good), failed + (not good)
    print(f"  {'ok  ' if good else 'FAIL'} {case}" + ("" if good else f" -- {seen}"))

def put(path, data, mtime=1700000000):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.lexists(path):
        os.remove(path)
    with open(path, "wb") as f:
        f.write(data); f.flush(); os.fsync(f.fileno())
    os.utime(path, (mtime, mtime))

PROTON = '''
import os, shutil, stat
calls, said = [], []
def log(msg):
    said.append(msg)
def try_copy(src, dst, prefix=None, add_write_perm=True, copy_metadata=False, optional=False,
             follow_symlinks=True, track_file=None, link_debug=False):
    if prefix is not None:
        dst = os.path.join(prefix, dst)
    if os.path.isdir(dst):
        dst = os.path.join(dst, os.path.basename(src))
    calls.append(os.path.basename(dst))
    if os.path.lexists(dst):
        os.remove(dst)
    elif track_file and prefix is not None:
        track_file.append(os.path.relpath(dst, prefix))
    try:
        shutil.copyfile(src, dst)
        shutil.copymode(src, dst)
        os.chmod(dst, os.lstat(dst).st_mode | stat.S_IWUSR)
    except FileNotFoundError:
        if not optional:
            raise
        log("Error while copying to " + dst)
'''
P, C = f"{T}/proton/dxvk", f"{T}/compatdata/1"
PFX = f"{C}/pfx/"
SYS = "drive_c/windows/system32"
MB = 1 << 20
for name in ("d3d11.dll", "d3d9.dll", "dxgi.dll"):
    put(f"{P}/{name}", os.urandom(MB))
    os.chmod(f"{P}/{name}", 0o555)
os.makedirs(PFX + SYS)
m.SYNC_AFTER = 0.3
class Tracked(list):  # a file object is true, an empty list is not
    def __bool__(self):
        return True
tracked = Tracked()

def launch(copies=None, wait=True, during=None):
    """One run of Proton: the names it copied."""
    proton = types.ModuleType("proton"); exec(PROTON, proton.__dict__)
    m.install(proton)
    for src, dst, words in copies or [(f"{P}/{n}", SYS, {}) for n in ("d3d11.dll", "d3d9.dll", "dxgi.dll")]:
        proton.try_copy(src, dst, prefix=PFX, track_file=tracked, link_debug=True, **words)
    if during:
        during()
    if wait:
        time.sleep(0.6)
    launch.said = proton.said
    return proton.calls

def content(name):
    return open(f"{PFX}{SYS}/{name}", "rb").read() == open(f"{P}/{name}", "rb").read()

ALL = ["d3d11.dll", "d3d9.dll", "dxgi.dll"]
first = launch(wait=False)
held = launch_files.in_memory((P,))  # before content() reads them again
check("a new prefix: everything is copied", first == ALL and all(map(content, ALL)))
check("and tracked, for Proton's own updates", tracked == [f"{SYS}/{n}" for n in ALL], tracked)
check("the sources are out of memory again", not held, held)
check("nothing is written down before the copies are on the disk", not os.path.exists(f"{C}/{m.RECORD}"))
time.sleep(0.6); os.remove(f"{C}/{m.RECORD}")  # the thread above was this process's: a game that ended takes its with it
check("a game that ended before that: all copied again", launch() == ALL)
check("written down then, and it says so", any("3 files (3 MB) copied into the prefix" in s for s in launch.said), launch.said)
before = [os.stat(f"{PFX}{SYS}/{n}").st_ino for n in ALL]
check("the next launch copies nothing", launch() == [])
check("the files are left alone", before == [os.stat(f"{PFX}{SYS}/{n}").st_ino for n in ALL] and len(tracked) == 3, tracked)
check("nor does the one after", launch() == [])

put(f"{PFX}{SYS}/d3d9.dll", os.urandom(MB))
check("a DLL a mod replaced, same size and date: put right", launch() == ["d3d9.dll"] and content("d3d9.dll"))
with open(f"{PFX}{SYS}/dxgi.dll", "r+b") as f:
    f.write(b"patched")
os.utime(f"{PFX}{SYS}/dxgi.dll", (1700000000, 1700000000))
check("one patched in place: put right", launch() == ["dxgi.dll"] and content("dxgi.dll"))
os.truncate(f"{PFX}{SYS}/dxgi.dll", 0)
check("one left empty: put right", launch() == ["dxgi.dll"] and content("dxgi.dll"))
os.remove(f"{PFX}{SYS}/d3d11.dll")
check("one gone: copied", launch() == ["d3d11.dll"] and content("d3d11.dll"))
os.remove(f"{PFX}{SYS}/d3d11.dll"); os.symlink(f"{P}/d3d11.dll", f"{PFX}{SYS}/d3d11.dll")
check("a link in its place: copied", launch() == ["d3d11.dll"] and not os.path.islink(f"{PFX}{SYS}/d3d11.dll"))
put(f"{P}/d3d11.dll", os.urandom(MB))
check("a new Proton's DLL, same size and date: copied", launch() == ["d3d11.dll"] and content("d3d11.dll"))
put(f"{T}/proton/sarek/d3d11.dll", os.urandom(MB))
sarek = [(f"{T}/proton/sarek/d3d11.dll", SYS, {})]
check("another DXVK chosen: copied", launch(sarek) == ["d3d11.dll"] and not content("d3d11.dll"))
check("and back: copied", launch() == ["d3d11.dll"] and content("d3d11.dll"))
check("then left alone", launch() == [])

put(f"{P}/d3d9.dll", os.urandom(MB))
swap = lambda: put(f"{PFX}{SYS}/d3d9.dll", b"the game's own")
check("a DLL the game replaces while it runs", launch(during=swap) == ["d3d9.dll"])
check("is not taken for Proton's: put right next time", launch() == ["d3d9.dll"] and content("d3d9.dll"))
gone = [(f"{P}/igdext64.dll", SYS, {"optional": True})]
check("an optional file Proton lacks: Proton's to say, every time", launch(gone) == ["igdext64.dll"] and launch(gone) == ["igdext64.dll"]
      and "Error while copying" in launch.said[0], launch.said)
try:
    launch([(f"{P}/igdext64.dll", SYS, {})]); raised = False
except FileNotFoundError:
    raised = True
check("a file it must have: its error is Proton's", raised)
check("the player's own files (copy_metadata): Proton's alone",
      launch([(f"{P}/dxgi.dll", SYS, {"copy_metadata": True})] * 2) == ["dxgi.dll"] * 2)
launch()
put(f"{P}/dxgi.dll.debug", b"symbols")
check("a DLL with debug symbols beside it: Proton's alone", launch() == ["dxgi.dll"])
os.remove(f"{P}/dxgi.dll.debug"); launch()
with open(f"{C}/{m.RECORD}", "w") as f:
    f.write("{ torn")
check("a torn record: all copied, and written anew", launch() == ALL and launch() == [])
os.chmod(C, 0o555)
os.remove(f"{PFX}{SYS}/d3d9.dll")
check("a folder it cannot write to: copied, and said", launch() == ["d3d9.dll"] and content("d3d9.dll")
      and (os.geteuid() == 0 or any("made again next time" in s for s in launch.said)), launch.said)
os.chmod(C, 0o755)
bare = types.ModuleType("bare"); m.install(bare)
check("a Proton without try_copy: left as it is", not hasattr(bare, "try_copy"))

# Through our user_settings.py, as Proton loads it: a script of the tool's folder, with both files in it.
loader = importlib.machinery.SourceFileLoader("tools", f"{L}/steam-compat-tools")
tools = importlib.util.module_from_spec(importlib.util.spec_from_loader("tools", loader)); loader.exec_module(tools)
tool = f"{T}/tool"; os.makedirs(tool)
tools.settings_on(tool, tools.settings_text(False, False))
check("steam-compat-tools puts both files into the tool", sorted(os.listdir(tool)) == ["retroforge_copies.py", "user_settings.py"], os.listdir(tool))
with open(f"{tool}/proton", "w") as f:
    f.write(PROTON + "import user_settings\nprint(type(getattr(try_copy, '__self__', None)).__name__, user_settings.user_settings)\n")
def run():
    r = subprocess.run([sys.executable, f"{tool}/proton"], capture_output=True, text=True); return r.stdout.strip(), r.stderr
out, err = run()
check("Proton's script has it once it loaded user_settings", out == "Copies {'PROTON_DXVK_SAREK': '0'}" and not err, (out, err))
os.remove(f"{tool}/retroforge_copies.py")
out, err = run()
check("the file gone: the settings still load, Proton copies as always, said",
      out == "NoneType {'PROTON_DXVK_SAREK': '0'}" and "copies as always" in err, (out, err))
print(f"{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
