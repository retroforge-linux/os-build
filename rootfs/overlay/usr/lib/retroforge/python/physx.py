# physx — "Multithreaded PhysX" (Game settings > Graphics & compatibility), for retroforge-steam-direct
# (Steam) and the store tool (GOG, Epic): a Windows game's PhysX effects on several CPU threads instead of one.
#
# WHAT. UnhobbleX (packages/unhobblex/prebuilt.pin): a 32-bit PhysXLoader.dll that loads the game's own
# PhysX and runs its particles, fluids and cloth on more threads, meant to look the same. Only for games
# with 32-bit PhysX 2.x of a build it knows; with any other it passes the game's calls on.
#
# WHO. Every Windows game has the row. Default is Off, but On for the games we measured (TESTED).
#
# HOW. For the run only. put() places the loader in the game's folder just before it starts, take_out()
# puts the folder back once it has ended, so an update or a check of the game's files finds what the store
# installed. Where it goes (places()): over the game's own 32-bit PhysXLoader.dll, which waits beside it as
# KEPT; or, for a game that uses the installed PhysX, beside the program that asks for one. NOTE, in the
# game's folder, says what was placed and is written first: a run that was cut off (power loss) is put right
# at the game's next start, on whichever device its card is then, or before the store tool installs, updates
# or removes the game (legendary builds a new file from parts of the old one, and removes only its own).
# The game's own loader goes only when a whole one that is not UnhobbleX is in its place. A game folder with
# another UnhobbleX in it, the player's own, is left alone. Nothing here keeps a game from starting.
#
# FEX TSO. The callers keep it on for a run with the loader in: with it off, Batman: Arkham Asylum crashed
# (Pocket Max, 2026-12-29), its 32-bit Wine's locks being plain x86 stores.
#
# TEST SEAM: RETROFORGE_UNHOBBLEX (the folder packages/unhobblex unpacks to).

import json
import mmap
import os
import struct

import fastcores

LOADER = os.path.join(os.environ.get("RETROFORGE_UNHOBBLEX") or "/usr/share/retroforge/unhobblex",
                      "UnhobbleX-files", "loader", "PhysXLoader.dll")
CHOICES = ("on", "off")
# On by default: the games measured, as "<store>-<id>".
TESTED = {
    "steam-35140",  # Batman: Arkham Asylum GOTY: 23.7 fps against 12.0 over a walk with debris (Pocket Max, 2026-12-29)
}
NAME = "physxloader.dll"
NOTE = "retroforge-physx.json"
KEPT = "PhysXLoader.dll.retroforge"  # the game's own, during the run
PAR, KEYS, OVERLAY, LOG = "physx_par.txt", "par_nokeys.txt", "par_overlay.txt", "physx_loader.log"
FILES = (PAR, KEYS, OVERLAY, LOG, "unhobblex_working.txt")  # its settings, and what it writes
# Programs that load the installed PhysX, as UnhobbleX's own setup knows them.
KNOWN = {"shippingpc-bmgame.exe", "metro2033.exe", "mirrorsedge.exe"}
SPELLINGS = ("PhysXLoader.dll", "physxloader.dll", "PHYSXLOADER.DLL")
DEPTH, LIMIT = 5, 50000  # folder levels searched, entries read at most
SKIP = {"_commonredist", "redist", "directx"}  # installers


def default(game):
    """What Default is for game ("<store>-<id>"): "on" or "off"."""
    return "on" if game in TESTED else "off"


def wanted(game, choice):
    return (choice if choice in CHOICES else default(game)) == "on"


def threads():
    """One for each fast core, 4 to 8, never more than the cores online."""
    fast = [c for c in fastcores.fast_cpus().split(",") if c]
    online = len(fastcores.capacities()) or os.cpu_count() or 4
    return max(2, min(max(4, len(fast)), 8, online))


def _machine(path):
    """The processor the Windows program or library at path is for, None when it is not a whole header."""
    try:
        with open(path, "rb") as f:
            head = f.read(64)
            if len(head) < 64 or head[:2] != b"MZ":
                return None
            f.seek(struct.unpack_from("<I", head, 60)[0])
            pe = f.read(6)
    except OSError:
        return None
    return struct.unpack_from("<H", pe, 4)[0] if len(pe) == 6 and pe[:4] == b"PE\0\0" else None


def _is_32bit(path):
    return _machine(path) == 0x14c


def _holds(path, words):
    try:
        with open(path, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
            return any(m.find(w) >= 0 for w in words)
    except (OSError, ValueError):  # ValueError: an empty file
        return False


def _asks(path):
    """Whether the program at path names the loader (its import table, or a string it loads it by)."""
    return _holds(path, [s.encode(e) for s in SPELLINGS for e in ("ascii", "utf-16-le")])


def _is_ours(path):
    return _holds(path, [b"UnhobbleX"])


def _folders(game):
    """{folder in the game's folder: {its files' names in lower case: as spelled}}, as deep as DEPTH."""
    out, seen, todo = {}, 0, [("", 0)]
    while todo and seen <= LIMIT:
        rel, level = todo.pop()
        files = out[rel] = {}
        try:
            with os.scandir(os.path.join(game, rel)) as entries:
                for entry in entries:
                    seen += 1
                    name = entry.name.lower()
                    if not entry.is_dir(follow_symlinks=False):
                        files[name] = entry.name
                    elif level + 1 < DEPTH and name not in SKIP:
                        todo.append((os.path.join(rel, entry.name), level + 1))
        except OSError:
            continue
    return out


def places(game, folders=None):
    """{folder in the game's folder: its own PhysXLoader.dll's file name, or "" for none}: where the loader goes."""
    folders = _folders(game) if folders is None else folders
    loaders = any(NAME in files for files in folders.values())
    found = {}
    for rel, files in folders.items():
        programs = [spelled for name, spelled in files.items() if name.endswith(".exe")]
        if programs and NAME in files:
            if _is_32bit(os.path.join(game, rel, files[NAME])):
                found[rel] = files[NAME]
            continue
        for name in programs:
            path = os.path.join(game, rel, name)
            # One that names it while the game keeps its loader in another folder finds it there itself.
            if _is_32bit(path) and (name.lower() in KNOWN or (not loaders and _asks(path))):
                found[rel] = ""
                break
    return found


def _players_own(folder, name):
    """Whether the player has an UnhobbleX of their own in folder, or what is left of one."""
    return any(os.path.lexists(os.path.join(folder, f)) for f in FILES) \
        or bool(name) and _is_ours(os.path.join(folder, name))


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


def put(game, log, what):
    """Places the loader for the run that starts now (HOW); True when it is in. A run cut off before this
    one is put right first, whatever the answer."""
    take_out(game, log, what)
    try:
        folders = _folders(game)
        if any(KEPT.lower() in files for files in folders.values()):  # the note is gone, what it named is not
            _put_right(game, folders)
            folders = _folders(game)
        found = places(game, folders)
        own = [rel for rel, name in found.items() if _players_own(os.path.join(game, rel), name)]
        if own:
            log(f"{what}: multithreaded PhysX: {own[0] or 'its folder'} has UnhobbleX files of the player's: left alone")
            return True
        if not found:
            log(f"{what}: multithreaded PhysX: no 32-bit PhysX in this game: nothing to do")
            return False
        with open(LOADER, "rb") as f:
            loader = f.read()
        _write(os.path.join(game, NOTE), json.dumps({"places": found}, indent=1).encode())
        count = threads()
        for rel, name in found.items():
            folder = os.path.join(game, rel)
            for file, text in ((PAR, f"{count}\n"), (KEYS, ""), (OVERLAY, "off\n")):
                _write(os.path.join(folder, file), text.encode())
            if name:
                os.rename(os.path.join(folder, name), os.path.join(folder, KEPT))
            _write(os.path.join(folder, name or "PhysXLoader.dll"), loader)
    except Exception as err:
        log(f"{what}: multithreaded PhysX not set up: {err}")
        take_out(game, log, what)
        return False
    log(f"{what}: multithreaded PhysX: {count} threads, in " + ", ".join(sorted(rel or "its folder" for rel in found)))
    return True


def _said(folder):
    """What the loader made of the game's PhysX, from its log, else ""."""
    try:
        with open(os.path.join(folder, LOG), encoding="utf-8", errors="replace") as f:
            lines = [line.partition("] ")[2].strip() for line in f.read(1 << 20).splitlines() if "] par: " in line]
    except OSError:
        return ""
    return next((line for line in lines if "hook installed" in line), lines[0] if lines else "its PhysX was not used")


def _remove(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def _restore(folder, name):
    """folder as the store installed it. name: its own loader's file name, "" when it had none."""
    loader, kept = os.path.join(folder, name or "PhysXLoader.dll"), os.path.join(folder, KEPT)
    # A whole library that is not UnhobbleX: ours was never placed, or an update brought it.
    theirs = _machine(loader) is not None and not _is_ours(loader)
    if os.path.exists(kept):
        if theirs:
            _remove(kept)
        else:
            os.replace(kept, loader)
    elif not name and not theirs:
        _remove(loader)
    for file in FILES:
        _remove(os.path.join(folder, file))
    for file in (PAR, KEYS, OVERLAY, os.path.basename(loader)):
        _remove(os.path.join(folder, file + ".part"))


def _put_right(game, folders):
    """Every folder of ours without a note to go by. Only where the note, or a KEPT, shows a run was cut off:
    put() places nothing in a game with UnhobbleX files of the player's, so all of them are ours."""
    for rel, files in folders.items():
        if any(name.lower() in files for name in (KEPT, NAME, *FILES)):
            _restore(os.path.join(game, rel), files.get(NAME, "") if KEPT.lower() in files else "")


def _noted(path):
    """The places the note at path names; ValueError for one put() did not write."""
    with open(path, encoding="utf-8") as f:
        note = json.load(f)
    found = note.get("places") if isinstance(note, dict) else None
    if not isinstance(found, dict) or not all(
            isinstance(name, str) and "/" not in name and "\0" not in rel + name
            and not os.path.isabs(rel) and ".." not in rel.split("/") for rel, name in found.items()):
        raise ValueError("not a list of folders")
    return found


def take_out(game, log, what):
    """The game's folder as put() found it, by NOTE; nothing to do without one."""
    path = os.path.join(game, NOTE)
    try:
        _remove(path + ".part")
        if not os.path.lexists(path):
            return
        try:
            found = _noted(path)
        except (OSError, ValueError) as err:
            log(f"{what}: multithreaded PhysX: {NOTE} is not readable ({err}): put right without it")
            _put_right(game, _folders(game))
        else:
            for rel, name in found.items():
                folder = os.path.join(game, rel)
                if os.path.isdir(folder):
                    said = _said(folder)
                    if said:
                        log(f"{what}: {said}")
                    _restore(folder, name)
        _remove(path)
    except Exception as err:
        log(f"{what}: multithreaded PhysX: not taken out of the game's folder ({err}): tried again at its next start")
