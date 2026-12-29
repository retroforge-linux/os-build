#!/usr/bin/env bash
# Offline test for python/physx.py: Multithreaded PhysX's loader in a game's folder, for a run only.
#
#   tests/test-physx.sh
#
# WHY THIS EXISTS. It changes files of the player's games. A wrong step loses the game's own
# PhysXLoader.dll (the game then does not start until it is installed again), leaves our files where an
# update finds them, or overwrites an UnhobbleX the player set up. So: where the loader goes and where it
# does not, the folder byte for byte as it was after every run, and also after a run, or its clean-up, cut
# off at any single step. The Windows files are made here: headers and a string, no program.
#
# test-steam-direct.sh and test-store.sh cover the row's choice, FEX TSO and the run through their tools.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIB="$ROOT/rootfs/overlay/usr/lib/retroforge/python"
PIN="$ROOT/packages/unhobblex/prebuilt.pin"
for f in "$LIB/physx.py" "$PIN"; do [ -f "$f" ] || { echo "missing input: $f" >&2; exit 1; }; done

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# -I: isolated (no user site, no cwd on sys.path); -B: no __pycache__ inside rootfs/overlay.
RETROFORGE_UNHOBBLEX="$T/unhobblex" RETROFORGE_CPU_ROOT="$T/cpu" python3 -I -B - "$LIB" "$T" "$PIN" <<'PY'
import errno, fnmatch, json, os, shutil, struct, sys
sys.path.insert(0, sys.argv[1])
import physx

T, PIN = sys.argv[2:4]
PASS = FAIL = 0
CASE = ""
said = []


def ok(good, what, detail=""):
    global PASS, FAIL
    if good:
        PASS += 1
        print(f"  ok   {CASE} -- {what}")
    else:
        FAIL += 1
        print(f"  FAIL {CASE} -- {what}: {detail}")


def log(msg):
    said.append(msg)


def pe(machine, body=b""):
    return b"MZ" + bytes(58) + struct.pack("<I", 64) + b"PE\0\0" + struct.pack("<H", machine) + bytes(64) + body


X86, X64 = 0x14c, 0x8664
ASKS = b"\0KERNEL32.dll\0PhysXLoader.dll\0"
OURS = pe(X86, b"UnhobbleX the loader")
STOCK = pe(X86, b"NVIDIA's loader")
os.makedirs(os.path.dirname(physx.LOADER))
with open(physx.LOADER, "wb") as f:
    f.write(OURS)


def topology(*caps):
    shutil.rmtree(os.path.join(T, "cpu"), ignore_errors=True)
    for c, cap in enumerate(caps):
        os.makedirs(os.path.join(T, "cpu", f"cpu{c}"))
        with open(os.path.join(T, "cpu", f"cpu{c}", "cpu_capacity"), "w") as f:
            f.write(str(cap))
    with open(os.path.join(T, "cpu", "online"), "w") as f:
        f.write(f"0-{len(caps) - 1}")


def game(files):
    """A new game folder holding files ({path: bytes}); its path."""
    path = os.path.join(T, "game")
    shutil.rmtree(path, ignore_errors=True)
    for rel, data in files.items():
        os.makedirs(os.path.dirname(os.path.join(path, rel)), exist_ok=True)
        with open(os.path.join(path, rel), "wb") as f:
            f.write(data)
    said.clear()
    return path


def tree(path):
    out = {}
    for folder, _, names in os.walk(path):
        for name in names:
            with open(os.path.join(folder, name), "rb") as f:
                out[os.path.relpath(os.path.join(folder, name), path)] = f.read()
    return out


topology(284, 284, 284, 284, 871, 871, 871, 1024)
SETTINGS = {"physx_par.txt": b"4\n", "par_nokeys.txt": b"", "par_overlay.txt": b"off\n"}
ADDED = {"Binaries/Game.exe": pe(X86, ASKS), "Binaries/BmLauncher.exe": pe(X86), "Data/a.upk": b"x"}
REPLACED = {"Binaries/Win32/Game.exe": pe(X86, ASKS), "Binaries/Win32/physxloader.DLL": STOCK,
            "Binaries/Win32/PhysXCore.dll": pe(X86)}
# A game with both: one program beside the game's own loader, one known to use the installed PhysX.
BOTH = {**REPLACED, "Binaries/ShippingPC-BmGame.exe": pe(X86), "Data/a.upk": b"x"}

CASE = "the row"
ok(physx.default("steam-35140") == "on" and physx.wanted("steam-35140", "default") and not physx.wanted("steam-35140", "off"),
   "a tested game: on by default, off when the player says so")
ok(physx.default("steam-5550") == "off" and not physx.wanted("steam-5550", "default") and physx.wanted("steam-5550", "on"),
   "any other game: off by default, on when the player says so")
ok(not physx.wanted("gog-35140", "default"), "tested is by store: the same number in another one is another game")

CASE = "the loader the image carries"
pin = dict(line.split(": ", 1) for line in open(PIN).read().splitlines() if ": " in line and not line.startswith("#"))
inside = [f"UnhobbleX-{pin['version']}/{p}" for p in ("LICENSE", "THIRD_PARTY_NOTICES.txt", "UnhobbleX-files/loader/PhysXLoader.dll")]
patterns = pin["only"].split(",")
ok(all(any(fnmatch.fnmatchcase(p, w) for w in patterns) for p in inside) and pin["strip"] == "1" and pin["kind"] == "zip",
   "the pin unpacks the loader and both licence files", str(patterns))
ok(pin["dest"] == "/usr/share/retroforge/unhobblex" and f'"{pin["dest"]}"' in open(physx.__file__).read()
   and os.path.relpath(physx.LOADER, os.path.join(T, "unhobblex")) == inside[2].split("/", 1)[1],
   "to where physx.py takes it from", physx.LOADER)

CASE = "where it goes"
for what, files, want in (
    ("beside the program that asks for one, when the game has none", ADDED, {"Binaries": ""}),
    ("over the game's own, under the name it has", REPLACED, {"Binaries/Win32": "physxloader.DLL"}),
    ("both, in a game with both", BOTH, {"Binaries": "", "Binaries/Win32": "physxloader.DLL"}),
    ("a program that loads it by a UTF-16 name", {"Game.exe": pe(X86, "PhysXLoader.dll".encode("utf-16-le"))}, {"": ""}),
    ("a program that asks for none: nowhere", {"Game.exe": pe(X86), "a/b.dll": pe(X86, ASKS)}, {}),
    ("a 64-bit game: nowhere", {"Game.exe": pe(X64, ASKS), "Win64/Game.exe": pe(X64), "Win64/PhysXLoader.dll": pe(X64)}, {}),
    ("Mirror's Edge: beside its program, the loader in PhysXLocal stays",
     {"Binaries/MirrorsEdge.exe": pe(X86), "Binaries/PhysXLocal/PhysXLoader.dll": STOCK}, {"Binaries": ""}),
    ("a game that keeps its loader in another folder: nowhere",
     {"Game.exe": pe(X86, ASKS), "PhysX/PhysXLoader.dll": STOCK}, {}),
    ("not in the installers a game brings", {"_CommonRedist/PhysX/PhysX_setup.exe": pe(X86, ASKS), "Redist/x.exe": pe(X86, ASKS)}, {}),
    ("files that are no programs", {"Game.exe": b"", "b/Game.exe": b"MZ", "c/Game.exe": b"#!/bin/sh\n" + ASKS + bytes(99)}, {}),
):
    got = physx.places(game(files))
    ok(got == want, what, str(got))

CASE = "a run"
for what, files, folder in (("added", ADDED, "Binaries"), ("replaced", REPLACED, "Binaries/Win32")):
    path = game(files)
    before = tree(path)
    put = physx.put(path, log, "app 1")
    during = tree(path)
    name = "physxloader.DLL" if what == "replaced" else "PhysXLoader.dll"
    want = {**before, **{f"{folder}/{k}": v for k, v in SETTINGS.items()}, f"{folder}/{name}": OURS,
            physx.NOTE: during.get(physx.NOTE)}
    if what == "replaced":
        want[f"{folder}/{physx.KEPT}"] = STOCK
    ok(put is True and during == want, f"{what}: the loader and its settings are in, nothing else changed", str(sorted(during)))
    ok(said == [f"app 1: multithreaded PhysX: 4 threads, in {folder}"], f"{what}: the log says so", str(said))
    with open(os.path.join(path, folder, "physx_loader.log"), "w") as f:
        f.write("15:36:58.711 [t480] physx_loader attach, pid 476\n15:36:59.271 [t480] par: hook installed in core 2.8.1.33 "
                "(Arkham Asylum), ENABLED, 4 threads total\n")
    open(os.path.join(path, folder, "unhobblex_working.txt"), "w").close()
    said.clear()
    physx.take_out(path, log, "app 1")
    ok(tree(path) == before, f"{what}: after it, the folder is as it was", str(sorted(tree(path))))
    ok(said == ["app 1: par: hook installed in core 2.8.1.33 (Arkham Asylum), ENABLED, 4 threads total"],
       f"{what}: and the log says what the loader made of the game's PhysX", str(said))
path = game({"Game.exe": pe(X86)})
before = tree(path)
ok(physx.put(path, log, "app 1") is False and tree(path) == before and "nothing to do" in said[-1],
   "a game without 32-bit PhysX: not touched, and the log says so", str(said))
path = game(BOTH)
before = tree(path)
os.rename(physx.LOADER, physx.LOADER + ".away")
ok(physx.put(path, log, "app 1") is False and tree(path) == before and "not set up" in said[-1],
   "an image without the loader: not touched, the game still starts", str(said))
os.rename(physx.LOADER + ".away", physx.LOADER)

CASE = "threads"
for caps, want in (((284,) * 4 + (1024,) * 4, 4), ((200,) * 3 + (800,) * 4 + (1024,), 5), ((700,) * 6 + (1024,) * 2, 4),
                   ((1024,) * 8, 4), ((300,) * 2, 2), ((100,) + (1024,) * 11, 8)):
    topology(*caps)
    ok(physx.threads() == want, f"{len(caps)} cores, {sum(c > min(caps) for c in caps)} fast: {want}", str(physx.threads()))
topology(284, 284, 284, 284, 871, 871, 871, 1024)


class Cut(BaseException):
    """The device lost power."""


def failing(at, error):
    """Every call that changes a file counts, and the at-th raises error instead: the count, and what undoes it."""
    real = {n: getattr(os, n) for n in ("rename", "replace", "remove")}
    count = [0]

    def wrap(call):
        def run(*args):
            count[0] += 1
            if count[0] == at:
                raise error
            return call(*args)
        return run
    for n, call in real.items():
        setattr(os, n, wrap(call))
    return count, lambda: [setattr(os, n, call) for n, call in real.items()]


def left(path):
    """The folder without the note's unfinished copy, the one file a cut can leave behind."""
    return {k: v for k, v in tree(path).items() if k != physx.NOTE + ".part"}


CASE = "cut off"
for what, step in (("the set-up", "put"), ("the clean-up", "take_out")):
    wrong, at = [], 0
    while True:
        at += 1
        path = game(BOTH)
        before = tree(path)
        if step == "take_out":
            physx.put(path, log, "app 1")
        count, undo = failing(at, Cut())
        try:
            getattr(physx, step)(path, log, "app 1")
            cut = False
        except Cut:
            cut = True
        finally:
            undo()
        if not cut:
            break
        physx.take_out(path, log, "app 1")
        if left(path) != before:
            wrong.append((at, sorted(set(left(path)) ^ set(before))))
    ok(at > 8 and not wrong, f"{what}, at each of its {at - 1} steps: the next start puts the folder right", str(wrong))
wrong, at = [], 0
while True:
    at += 1
    path = game(BOTH)
    before = tree(path)
    count, undo = failing(at, OSError(errno.ENOSPC, "No space left on device"))
    try:
        put = physx.put(path, log, "app 1")
    finally:
        undo()
    if count[0] < at:
        break
    if put:  # a step it can do without
        physx.take_out(path, log, "app 1")
    if (put and at > 1) or left(path) != before:
        wrong.append((at, put, sorted(set(left(path)) ^ set(before))))
ok(at > 8 and not wrong, f"a full card, at each of the {at - 1} steps: the folder is put back at once and the game starts without it", str(wrong))
path = game(REPLACED)
physx.put(path, log, "app 1")
newer = pe(X86, b"a newer loader of the game's")
with open(os.path.join(path, "Binaries/Win32/physxloader.DLL"), "wb") as f:
    f.write(newer)
physx.take_out(path, log, "app 1")
ok(tree(path) == {**REPLACED, "Binaries/Win32/physxloader.DLL": newer}, "an update came in between: its loader stays, not the older one",
   str(sorted(tree(path))))
path = game(ADDED)
physx.put(path, log, "app 1")
os.remove(os.path.join(path, "Binaries/PhysXLoader.dll"))
physx.take_out(path, log, "app 1")
ok(tree(path) == ADDED, "a check of the game's files removed the loader: the rest goes too", str(sorted(tree(path))))

CASE = "not ours"
for what, extra in (("an UnhobbleX the player installed", {"Binaries/Win32/physxloader.DLL": pe(X86, b"UnhobbleX v9"),
                                                          "Binaries/Win32/PhysXLoader.dll.orig": STOCK}),
                    ("settings of one", {"Binaries/Win32/physx_par.txt": b"8\n"})):
    path = game({**REPLACED, **extra})
    before = tree(path)
    put = physx.put(path, log, "app 1")
    during = tree(path)
    physx.take_out(path, log, "app 1")
    ok(put is True and during == before and tree(path) == before and "left alone" in said[0], f"{what}: left alone", str(said))
outside = os.path.join(T, "outside")
os.makedirs(outside)
with open(os.path.join(outside, "PhysXLoader.dll"), "wb") as f:
    f.write(OURS)
path = game(ADDED)
notes = ("{", "[]", "null", "\xff", '{"places": 3}', '{"places": null}', '{"places": {"Binaries": 3}}',
         json.dumps({"places": {"Binaries": "a\0b"}}), json.dumps({"places": {"../outside": ""}}),
         json.dumps({"places": {outside: ""}}), json.dumps({"places": {"Binaries": "../../outside/PhysXLoader.dll"}}))
wrong = []
for note in notes:
    with open(os.path.join(path, physx.NOTE), "w", encoding="latin-1") as f:
        f.write(note)
    physx.take_out(path, log, "app 1")
    if os.listdir(outside) != ["PhysXLoader.dll"] or tree(path) != ADDED:
        wrong.append(note)
ok(not wrong, "a note that is damaged, or names a file outside the game's folder: nothing but the note goes", str(wrong))

CASE = "without a note to go by"
wrong = []
for note in notes + (None,):
    path = game(BOTH)
    before = tree(path)
    physx.put(path, log, "app 1")
    os.remove(os.path.join(path, physx.NOTE))
    if note is not None:
        with open(os.path.join(path, physx.NOTE), "w", encoding="latin-1") as f:
            f.write(note)
        physx.take_out(path, log, "app 1")
    else:  # found at the next run with it on
        physx.put(path, log, "app 1")
        physx.take_out(path, log, "app 1")
    if tree(path) != before:
        wrong.append((note, sorted(set(tree(path)) ^ set(before))))
ok(not wrong, "a cut-off run whose note is damaged or gone: the folder is put right all the same", str(wrong))
for what, mixed in (("part of ours", OURS + b"and the update's"), ("no whole library", b"MZ")):
    path = game(REPLACED)
    physx.put(path, log, "app 1")
    with open(os.path.join(path, "Binaries/Win32/physxloader.DLL"), "wb") as f:
        f.write(mixed)
    physx.take_out(path, log, "app 1")
    ok(tree(path) == REPLACED, f"an update left {what} in the loader's place: the game's own comes back", str(sorted(tree(path))))
path = game(REPLACED)
physx.put(path, log, "app 1")
newer = pe(X64, b"the game went 64-bit")
with open(os.path.join(path, "Binaries/Win32/physxloader.DLL"), "wb") as f:
    f.write(newer)
physx.take_out(path, log, "app 1")
ok(tree(path) == {**REPLACED, "Binaries/Win32/physxloader.DLL": newer}, "an update brought a 64-bit loader: it stays", str(sorted(tree(path))))

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
