#!/usr/bin/env bash
# Offline test for python/game_upscaler.py: SGSR 2 (OptiScaler) in a game's prefix, "Upscaler in the game".
#
#   tests/test-game-upscaler.sh
#
# WHY THIS EXISTS. It writes into the player's Wine prefixes, a folder Proton and the player use for the same
# thing. A wrong step replaces an OptiScaler the player set up, leaves half a library a game then loads, or
# tells a game it runs on an NVIDIA card that would crash for it. The library here is a few bytes, no program.
#
# test-steam-direct.sh and test-store.sh cover the row's choice and the run through their tools.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIB="$ROOT/rootfs/overlay/usr/lib/retroforge/python"
[ -f "$LIB/game_upscaler.py" ] || { echo "missing input: $LIB/game_upscaler.py" >&2; exit 1; }

T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# -I: isolated (no user site, no cwd on sys.path); -B: no __pycache__ inside rootfs/overlay.
RETROFORGE_OPTISCALER="$T/optiscaler" python3 -I -B - "$LIB" "$T" <<'PY'
import configparser, errno, hashlib, os, sys
sys.path.insert(0, sys.argv[1])
import game_upscaler as gu

T = sys.argv[2]
PASS = FAIL = 0
CASE = ""
said = []
LIBRARY, NEWER = b"MZ the library", b"MZ the next image's library"
NAMES = {gu.DLL, gu.INI, gu.MARK}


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


def write(path, data=b"x"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


count = 0


def fresh(*files):
    """A new prefix path (not made yet) and a game's folder with those files."""
    global count
    count += 1
    game = os.path.join(T, f"game{count}")
    os.makedirs(game)
    for name in files:
        write(os.path.join(game, name))
    said.clear()
    return os.path.join(T, f"compat{count}", "pfx"), game


def umu(prefix):
    """{file: contents} of the folder Proton loads from."""
    out = {}
    folder = os.path.join(prefix, gu.FOLDER)
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        with open(os.path.join(folder, name), "rb") as f:
            out[name] = f.read()
    return out


def put(prefix, game, env=None, proton=None):
    return gu.put(prefix, game, proton or CACHY, env or {}, log, "app 1")


def ini(prefix):
    parser = configparser.ConfigParser(strict=True)
    parser.optionxform = str
    parser.read_string(umu(prefix)[gu.INI].decode())
    return parser


CACHY, VALVE = os.path.join(T, "cachy [arm64]"), os.path.join(T, "valve")
write(os.path.join(CACHY, "files/lib/wine/aarch64-windows/ntdll.dll"), b"MZ" + gu.VARIABLE.encode("utf-16-le") + b"\0\0")
write(os.path.join(VALVE, "files/lib/wine/aarch64-windows/ntdll.dll"), b"MZ nothing of it")

CASE = "an image without the library"
ok(gu.choices() == [], "the row offers nothing", str(gu.choices()))
prefix, game = fresh()
ok(put(prefix, game) == {} and umu(prefix) == {} and "not set up" in said[-1], "a game set to it starts as before, and says so", str(said))

write(gu.LIBRARY, LIBRARY)
CASE = "a run"
ok(gu.choices() == ["sgsr2"], "the row offers SGSR 2", str(gu.choices()))
prefix, game = fresh("Game.exe")
env = put(prefix, game)
ok(env == {"WINE_OPTISCALER_NAME": "dxgi.dll"}, "Proton is told the library's name", str(env))
ok(set(umu(prefix)) == NAMES and umu(prefix)[gu.DLL] == LIBRARY, "the library and its settings are in a prefix Proton has not made yet", str(umu(prefix)))
ok(umu(prefix)[gu.MARK] == hashlib.sha256(LIBRARY).hexdigest().encode(), "marked with the library's version", str(umu(prefix)))
ok(os.listdir(game) == ["Game.exe"], "the game's folder is as it was", str(os.listdir(game)))
s = ini(prefix)
ok(dict(s["Upscalers"]) == {"Dx11Upscaler": "sgsr2_12", "Dx12Upscaler": "sgsr2", "VulkanUpscaler": "sgsr2"}, "SGSR 2 for every graphics API", str(dict(s["Upscalers"])))
ok(all(s["Menu"][key] == "-1" for key in ("ShortcutKey", "FpsShortcutKey", "FpsCycleShortcutKey", "FGShortcutKey")) and s["Menu"]["DisableSplash"] == "true"
   and s["FrameGen"]["Enabled"] == "false" and s["Hotfix"]["CheckForUpdate"] == "false",
   "none of OptiScaler's keys, splash, made-up frames or update checks", str({k: dict(s[k]) for k in s}))

CASE = "the next runs"
folder = os.path.join(prefix, gu.FOLDER)
first = os.stat(os.path.join(folder, gu.DLL))
write(os.path.join(folder, gu.LOG), b"the last run's")
ok(put(prefix, game) == env and os.stat(os.path.join(folder, gu.DLL)).st_ino == first.st_ino, "the library is not copied again")
ok(gu.LOG not in umu(prefix), "the last run's log is gone, so what is said is this run's", str(sorted(umu(prefix))))
write(gu.LIBRARY, NEWER)
ok(put(prefix, game) == env and umu(prefix)[gu.DLL] == NEWER, "an update's library replaces it", str(umu(prefix)))
os.remove(os.path.join(folder, gu.DLL))
ok(put(prefix, game) == env and umu(prefix)[gu.DLL] == NEWER, "one that is gone is put back", str(umu(prefix)))
write(os.path.join(folder, gu.DLL), b"MZ")
ok(put(prefix, game) == env and umu(prefix)[gu.DLL] == NEWER, "and one cut short", str(umu(prefix)))
write(gu.LIBRARY, LIBRARY)

CASE = "the game's own upscalers"
for files, spoof, pattern, what in (
        (("nvngx_dlss.dll",), None, "true", "DLSS alone: OptiScaler decides about the NVIDIA card; an FSR in the program is looked for"),
        (("bin/ffx_fsr2_api_x64.dll", "bin/nvngx_dlss.dll"), None, None, "FSR 2 as a library: found without a search"),
        (("bin/amd_fidelityfx_dx12.dll",), "false", None, "FSR 3.1: the game is not shown an NVIDIA card"),
        (("Engine/Plugins/XeSS/Binaries/libXeSS.dll",), "false", "true", "XeSS: neither, in any case of letters"),
        (("Game.exe",), None, "true", "none seen: one in the program is looked for")):
    prefix, game = fresh(*files)
    put(prefix, game)
    s = ini(prefix)
    got = (s.get("Spoofing", "Dxgi", fallback=None), s.get("Inputs", "Fsr2Pattern", fallback=None), s.get("Inputs", "Fsr3Pattern", fallback=None))
    ok(got == (spoof, pattern, pattern), what, str(got))

CASE = "the game's DLSS file"
prefix, game = fresh("Plugins/DLSS/NVNGX_dlss.dll")
link = os.path.join(prefix, gu.FOLDER, gu.DLSS)
put(prefix, game)
ok(os.path.islink(link) and os.readlink(link) == os.path.join(game, "Plugins/DLSS/NVNGX_dlss.dll"), "is linked beside the library, in any case of letters", str(umu(prefix)))
first = os.lstat(link).st_ino
put(prefix, game)
ok(os.lstat(link).st_ino == first, "and not again at the next start")
os.renames(os.path.join(game, "Plugins/DLSS/NVNGX_dlss.dll"), os.path.join(game, "bin/nvngx_dlss.dll"))
put(prefix, game)
ok(os.readlink(link) == os.path.join(game, "bin/nvngx_dlss.dll"), "a game's update moved it: the link follows", os.readlink(link))
os.remove(os.path.join(game, "bin/nvngx_dlss.dll"))
put(prefix, game)
ok(not os.path.lexists(link), "or took it away: the link goes")
prefix, game = fresh("nvngx_dlss.dll")
put(prefix, game)
gu.take_out(prefix, log, "app 1")
ok(not os.path.exists(os.path.join(prefix, gu.FOLDER)) and open(os.path.join(game, "nvngx_dlss.dll"), "rb").read() == b"x", "the row off: the link goes, the game's file stays", str(os.listdir(game)))
prefix, game = fresh("nvngx_dlss.dll")
write(os.path.join(prefix, gu.FOLDER, gu.DLSS), b"Proton's")
put(prefix, game)
ok(umu(prefix)[gu.DLSS] == b"Proton's" and open(os.path.join(game, "nvngx_dlss.dll"), "rb").read() == b"x", "one Proton put there stays, and the game's too", str(umu(prefix)))

for path in ("Ghostrunner/Plugins/DLSS/Binaries/ThirdParty/Win64", "Game/Engine/Plugins/Marketplace/nvidia/DLSS/Binaries/ThirdParty/Win64"):
    prefix, game = fresh(path + "/nvngx_dlss.dll")
    put(prefix, game)
    link = os.path.join(prefix, gu.FOLDER, gu.DLSS)
    ok(os.path.islink(link) and os.readlink(link) == os.path.join(game, path, "nvngx_dlss.dll"), f"as deep as Unreal puts it: {path}", str(sorted(umu(prefix))))
prefix, game = fresh("Engine/Plugins/Runtime/Intel/XeSS/Binaries/ThirdParty/Win64/libxess.dll")
put(prefix, game)
ok(ini(prefix).get("Spoofing", "Dxgi", fallback=None) == "false", "and an XeSS library there is seen as well")
prefix, game = fresh(*(f"a/{n}" for n in range(30)), "bin/nvngx_dlss.dll")
limit, gu.LIMIT = gu.LIMIT, 20
put(prefix, game)
gu.LIMIT = limit
ok(put(prefix, game) != {} and gu.DLSS in umu(prefix), "a game of very many files: the search ends, the game starts")

CASE = "left alone"
prefix, game = fresh()
ok(put(prefix, game, proton=VALVE) == {} and umu(prefix) == {} and "Proton-CachyOS can" in said[-1], "a Proton that cannot load it", str(said))
prefix, game = fresh()
write(os.path.join(prefix, gu.FOLDER, gu.DLL), b"theirs")
write(os.path.join(prefix, gu.FOLDER, gu.INI), b"their settings")
ok(put(prefix, game) == {} and umu(prefix) == {gu.DLL: b"theirs", gu.INI: b"their settings"} and "the player's" in said[-1], "an OptiScaler of the player's", str(said))
gu.take_out(prefix, log, "app 1")
ok(umu(prefix) == {gu.DLL: b"theirs", gu.INI: b"their settings"}, "also with the row off", str(umu(prefix)))
for name, value in (("PROTON_USE_OPTISCALER", "1"), ("WINE_OPTISCALER_NAME", "winmm.dll")):
    prefix, game = fresh()
    put(prefix, game)
    ok(put(prefix, game, env={name: value}) == {} and umu(prefix) == {}, f"a run with {name}: ours is out of its way", str(umu(prefix)))
prefix, game = fresh()
ok(put(prefix, game, env={"PROTON_USE_OPTISCALER": "0"}) != {}, "PROTON_USE_OPTISCALER=0 is not one")

CASE = "off again"
prefix, game = fresh()
put(prefix, game)
write(os.path.join(prefix, gu.FOLDER, gu.LOG))
gu.take_out(prefix, log, "app 1")
ok(not os.path.exists(os.path.join(prefix, gu.FOLDER)), "nothing of ours is left", str(umu(prefix)))
prefix, game = fresh()
write(os.path.join(prefix, gu.FOLDER, "nvngx_dlss.dll"), b"Proton's")
put(prefix, game)
gu.take_out(prefix, log, "app 1")
ok(umu(prefix) == {"nvngx_dlss.dll": b"Proton's"}, "what Proton keeps there stays", str(umu(prefix)))
prefix, game = fresh()
gu.take_out(prefix, log, "app 1")
ok(not os.path.exists(prefix) and not said, "a game that never had it: nothing is touched or said", str(said))

# Cut off at each single step that changes the prefix (power loss), then what the next start makes of it.
CASE = "cut off"


class Cut(BaseException):
    pass


def cut_at(step, act):
    """act() with its step-th change to the disk not happening, nor anything after it; whether it got that far."""
    left = [step]
    real = {name: getattr(os, name) for name in ("replace", "remove", "rmdir", "makedirs", "symlink")}

    def counted(name):
        def call(*args, **kwargs):
            left[0] -= 1
            if left[0] < 0:
                raise Cut
            return real[name](*args, **kwargs)
        return call
    for name in real:
        setattr(os, name, counted(name))
    try:
        act()
        return False
    except Cut:
        return True
    finally:
        for name, func in real.items():
            setattr(os, name, func)


for what, before, act in (("placing", lambda p, g: None, lambda p, g: put(p, g)),
                          ("an update", lambda p, g: (put(p, g), write(gu.LIBRARY, NEWER)), lambda p, g: put(p, g)),
                          ("taking out", lambda p, g: put(p, g), lambda p, g: gu.take_out(p, log, "app 1"))):
    wrong, step = [], 0
    while step < 40:
        for on in (True, False):
            write(gu.LIBRARY, LIBRARY)
            prefix, game = fresh(gu.DLSS)
            before(prefix, game)
            cut = cut_at(step, lambda: act(prefix, game))
            now = open(gu.LIBRARY, "rb").read()
            if on:
                good = put(prefix, game) != {} and set(umu(prefix)) == NAMES | {gu.DLSS} and umu(prefix)[gu.DLL] == now
            else:
                gu.take_out(prefix, log, "app 1")
                good = umu(prefix) == {}
            if not good:
                wrong.append((step, on, sorted(umu(prefix)), said[-1:]))
        if not cut:
            break
        step += 1
    ok(step > 2 and not wrong, f"{what}, at each of {step} steps: the next start has it whole, or with the row off nothing of it", str(wrong))
write(gu.LIBRARY, LIBRARY)

CASE = "a full card"
prefix, game = fresh()
real = os.fsync


def full(fd):
    raise OSError(errno.ENOSPC, "No space left on device")


os.fsync = full
env = put(prefix, game)
os.fsync = real
ok(env == {} and "not set up" in said[-1] and not any(name.endswith(".part") for name in umu(prefix)), "the game starts as before, no half file stays", str((said, umu(prefix))))

CASE = "what the journal says after a run"
prefix, game = fresh()
put(prefix, game)
path = os.path.join(prefix, gu.FOLDER, gu.LOG)
for text, want in ((b"[I] InitInternal Initializing SGSR2 960x540 -> 1920x1080\n" * 2 + b"[I] InitInternal Initializing SGSR2 1280x720 -> 1920x1080\n",
                    "app 1: SGSR 2 ran: 960x540 -> 1920x1080, 1280x720 -> 1920x1080"),
                   (b"[I] OptiScaler working as dxgi.dll\n\xff\n", "app 1: SGSR 2 was not used"),
                   (None, "app 1: SGSR 2 was not loaded")):
    if text is None:
        os.remove(path)
    else:
        write(path, text)
    gu.said(prefix, log, "app 1")
    ok(said[-1].startswith(want), want.partition(": ")[2], said[-1])

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
