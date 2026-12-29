# game_upscaler — "Upscaler in the game" (Game settings > Graphics & compatibility), for retroforge-steam-direct
# (Steam) and the store tool (GOG, Epic): SGSR 2 in place of a Windows game's own FSR, DLSS or XeSS.
#
# WHAT. SGSR 2 is Qualcomm's upscaler that builds a picture from several frames, made for Adreno. From 540p to
# 1080p on the Pocket Max (Adreno 650, 2026-12-29) it took 3.8 ms of a frame where FSR 3.1 took 14 to 15; a
# still picture came out as good, one in motion softer. OptiScaler (GPL-3.0, with Vela's changes for ARM64) is
# the library that answers the game's upscaler calls with it. The game must have an upscaler and have it
# switched on; the size it draws at stays its own quality setting's.
#
# WHO. Every Windows game has the row, once the image has the library (choices()). Default is the game's own.
#
# HOW. Proton-CachyOS loads c:\windows\system32\umu\<name> for a library named in WINE_OPTISCALER_NAME, so put()
# copies the library and its settings into that folder of the game's prefix (a copy: the game's container has
# another /usr) and returns that variable for the run. Nothing goes into the game's folder. For a game with
# DLSS, a link to the game's own nvngx_dlss.dll goes beside the library: OptiScaler shows a game the NVIDIA card
# that opens DLSS only with NVIDIA's signed file there, and Ghostrunner had DLSS greyed out without it. The files
# stay for the next start, and take_out() removes them once the row is off. MARK, written first and removed last, says
# they are ours: an OptiScaler without it is the player's own and is left alone, and so is a run that has
# Proton's PROTON_USE_OPTISCALER. Nothing here keeps a game from starting.
#
# TEST SEAM: RETROFORGE_OPTISCALER (the folder that has OptiScaler.dll).

import glob
import hashlib
import mmap
import os
import re

LIBRARY = os.path.join(os.environ.get("RETROFORGE_OPTISCALER") or "/usr/share/retroforge/optiscaler", "OptiScaler.dll")
CHOICES = ("sgsr2",)
FOLDER = os.path.join("drive_c", "windows", "system32", "umu")
DLL, INI, LOG, MARK = "dxgi.dll", "OptiScaler.ini", "OptiScaler.log", "retroforge-upscaler"
DLSS = "nvngx_dlss.dll"
VARIABLE = "WINE_OPTISCALER_NAME"
THEIRS = ("PROTON_USE_OPTISCALER", VARIABLE)  # the player's or a fix's own OptiScaler
# Libraries of a game's own upscalers, in lower case.
FSR = re.compile(r"(amd_fidelityfx_|ffx_fsr[23]).*\.dll")
NO_NVIDIA = re.compile(r"(amd_fidelityfx_.*|libxess(_dx11)?)\.dll")
# Folder levels searched and entries read at most. Unreal keeps a plugin's libraries deep, as in
# Engine/Plugins/Marketplace/DLSS/Binaries/ThirdParty/Win64.
DEPTH, LIMIT = 12, 50000
SETTINGS = """\
; Written by RetroForge at each start of the game (python/game_upscaler.py).
[Upscalers]
Dx11Upscaler=sgsr2_12
Dx12Upscaler=sgsr2
VulkanUpscaler=sgsr2
[FrameGen]
Enabled=false
[Menu]
ShortcutKey=-1
FpsShortcutKey=-1
FpsCycleShortcutKey=-1
FGShortcutKey=-1
DisableSplash=true
[fakenvapi]
ForceReflex=1
ForceLatencyFlex=false
ForceXeLL=false
[Hotfix]
CheckForUpdate=false
[Log]
LogToFile=true
LogLevel=2
"""


def choices():
    """What the row offers besides the game's own: nothing in an image without the library."""
    return list(CHOICES) if os.path.isfile(LIBRARY) else []


def _names(game):
    """{name in lower case: path} of the files in the game's folder, the least deep first."""
    names, seen, todo = {}, 0, [(game, 0)]
    while todo and seen <= LIMIT:
        folder, level = todo.pop(0)
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    seen += 1
                    if not entry.is_dir(follow_symlinks=False):
                        names.setdefault(entry.name.lower(), entry.path)
                    elif level + 1 < DEPTH:
                        todo.append((entry.path, level + 1))
        except OSError:
            continue
    return names


def settings(names):
    """OptiScaler's settings for a game with those files."""
    more = ""
    # OptiScaler shows the game an NVIDIA card, which is what opens DLSS. Not to a game that offers FSR 3.1 or
    # XeSS on any card: it would take its NVIDIA paths. For the rest OptiScaler's own list of games decides.
    if any(NO_NVIDIA.fullmatch(name) for name in names):
        more += "[Spoofing]\nDxgi=false\n"
    # An FSR built into the program is found by its code only, which makes the start slower.
    if not any(FSR.fullmatch(name) for name in names):
        more += "[Inputs]\nFsr2Pattern=true\nFsr3Pattern=true\n"
    return SETTINGS + more


def _loads(proton):
    """Whether this Proton knows VARIABLE (Proton-CachyOS does)."""
    word = VARIABLE.encode("utf-16-le")
    for path in glob.glob(os.path.join(glob.escape(proton), "files", "lib*", "wine", "*-windows", "ntdll.dll")):
        try:
            with open(path, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
                if m.find(word) >= 0:
                    return True
        except (OSError, ValueError):  # ValueError: an empty file
            continue
    return False


def _write(path, data):
    try:
        with open(path + ".part", "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(path + ".part", path)
    except OSError:  # a full card
        _remove(path + ".part")
        raise


def _remove(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


def _link(link, target):
    """The link to the game's DLSS file; none without one. A file there is Proton's (PROTON_DLSS_UPGRADE), which
    does as well."""
    if os.path.lexists(link) and not os.path.islink(link):
        return
    if target is None:
        _remove(link)
    elif not os.path.islink(link) or os.readlink(link) != target:
        _remove(link + ".part")
        os.symlink(target, link + ".part")
        os.replace(link + ".part", link)


def put(prefix, game, proton, env, log, what):
    """The library in the game's prefix for the run that starts now, and the variables that run needs: {} when
    it goes on with the game's own upscaler. env: the run's variables so far."""
    if any(env.get(name) not in (None, "", "0") for name in THEIRS):
        take_out(prefix, log, what)  # Proton puts its own there
        log(f"{what}: SGSR 2: the game is set to start with another OptiScaler: left alone")
        return {}
    folder = os.path.join(prefix, FOLDER)
    dll, mark = os.path.join(folder, DLL), os.path.join(folder, MARK)
    try:
        if not _loads(proton):
            log(f"{what}: SGSR 2: {os.path.basename(proton)} cannot load it, Proton-CachyOS can")
            return {}
        if os.path.lexists(dll) and not os.path.lexists(mark):
            log(f"{what}: SGSR 2: the game's prefix has an OptiScaler of the player's: left alone")
            return {}
        with open(LIBRARY, "rb") as f:
            library = f.read()
        version = hashlib.sha256(library).hexdigest().encode()
        os.makedirs(folder, exist_ok=True)
        if _read(mark) != version or not os.path.isfile(dll) or os.path.getsize(dll) != len(library):
            _write(mark, b"")
            _write(dll, library)
            _write(mark, version)
        names = _names(game)
        _link(os.path.join(folder, DLSS), names.get(DLSS))
        text = settings(names).encode()
        if _read(os.path.join(folder, INI)) != text:
            _write(os.path.join(folder, INI), text)
        _remove(os.path.join(folder, LOG))
    except Exception as err:
        log(f"{what}: SGSR 2 not set up: {err}")
        return {}
    log(f"{what}: SGSR 2 in place of the game's own upscaler")
    return {VARIABLE: DLL}


def said(prefix, log, what):
    """Tells the journal, after a run with the library, what the game made of it."""
    sizes, loaded = [], False
    try:
        with open(os.path.join(prefix, FOLDER, LOG), encoding="utf-8", errors="replace") as f:
            for line in f:
                loaded = True
                found = re.search(r"Initializing SGSR2 (\d+x\d+ -> \d+x\d+)", line)
                if found and found.group(1) not in sizes:
                    sizes.append(found.group(1))
    except OSError:
        pass
    if sizes:
        log(f"{what}: SGSR 2 ran: {', '.join(sizes)}")
    elif loaded:
        log(f"{what}: SGSR 2 was not used: the game's own FSR, DLSS or XeSS was off, or it has none")
    else:
        log(f"{what}: SGSR 2 was not loaded: a 32-bit game, or one that does not use DirectX 10 or later")


def take_out(prefix, log, what):
    """The prefix without our files; nothing to do without MARK, or the start of one."""
    folder = os.path.join(prefix, FOLDER)
    ours = os.path.lexists(os.path.join(folder, MARK))
    if not ours and not os.path.lexists(os.path.join(folder, MARK + ".part")):
        return
    try:
        for name in (DLL, INI, LOG) if ours else ():
            _remove(os.path.join(folder, name))
            _remove(os.path.join(folder, name + ".part"))
        if ours:
            _link(os.path.join(folder, DLSS), None)
            _remove(os.path.join(folder, DLSS + ".part"))
        _remove(os.path.join(folder, MARK + ".part"))
        _remove(os.path.join(folder, MARK))
        if not os.listdir(folder):
            os.rmdir(folder)
    except OSError as err:
        log(f"{what}: SGSR 2: not taken out of the game's prefix ({err}): tried again at its next start")
