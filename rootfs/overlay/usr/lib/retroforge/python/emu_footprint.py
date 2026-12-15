# emu_footprint — everything an emulator writes under $HOME, and its removal at the level the player
# picks: `retroforge-emu remove <emulator> [--clean | --everything] [--dry-run]` (plan
# emulator-cleanup D1/D2). retroforge-launch checks the key with the rest of the definition.
#
#   "footprint": {                                   in emulator.json, every key optional:
#     "settings": [".config/eden"],                  the emulator's own configuration
#     "cache":    [".cache/eden",                    rebuildable; "board" says which board change
#                  {"path": "bios/arqN64/cache",     makes it useless ("gpu" or "cpu"): board-caches
#                   "board": "gpu"},                 removes it when the card moves to a board with
#                  {"path": ".cache/rpcs3/cache",    another GPU or SoC (BOARD CACHES below); "files",
#                   "board": "cpu",                  only with "board": just the files under it whose
#                   "files": "*.obj"}],              name matches (fnmatch), the rest is any board's
#     "data":     [".local/share/eden"],             the player's: save states, firmware, emulated
#                                                    drives the emulator keeps in its own folders
#     "links":    [{"at": ".local/share/eden/keys",  made at login (retroforge-home.conf) into the
#                   "to": "bios/switch/keys"}],      shared layout; `to` is never touched
#     "keep":     [".local/share/hakux/hdd/          never removed, at any level: what the player's
#                  eeprom.bin"]}                     files outside the footprint depend on (hakuX's
#                                                    saves in ~/saves/xbox are signed with keys from
#                                                    its EEPROM)
#
# LEVELS. `remove` alone: the download (retroforge-emu, unchanged). --clean adds RetroForge's own files
# for the emulator (OWN_FILES below), "settings", "cache" and "links". --everything adds "data". No
# level removes "keep": the folders holding it stay, and a reinstall finds it.
#
# THE KINDS NEST: RPCS3's settings folder holds its save states and firmware, hakuX's data folder holds
# its X/Y/Z caches. A path belongs to the DEEPEST footprint entry that contains it, and that entry's
# kind decides whether a level removes it: --clean on RPCS3 removes .config/rpcs3 except savestates/
# and dev_flash/ (data); --clean on hakuX removes the caches inside hdd/ and keeps the rest of hdd/.
#
# A LINK THAT IS NOT A LINK: tmpfiles `L` never replaces what is there, so an emulator that ran before
# the link was made may have a real folder at `at` with the player's files in it (PPSSPP's
# PSP/SAVEDATA, made by PPSSPP itself). Such an `at` is kept at every level, --everything included,
# with a warning; the folders holding it then are not empty and stay too.
#
# SAFETY. Paths are relative to $HOME, normalised, without '..', glob characters or braces, and lie
# INSIDE one of ROOTS (never a root itself): the XDG folders, or ~/bios/<a folder named after the
# emulator, any case> (arqN64's cache). Never ~/roms, ~/saves, ~/states, the rest of ~/bios,
# ~/emulators (the download, removed by retroforge-emu) or RetroForge's own folders (OWN_FILES).
# Symlinks are removed, never followed (the PPSSPP and hakuX links point into ~/saves and ~/states).
# After a removal, folders left empty above an entry are removed up to its root, not the root itself
# (Ymir's .local/share/StrikerX3). A path that cannot be removed is a warning; the others still go.
# EMPTY DATA. A level that removes the settings but keeps the data (--clean) still removes a data
# folder that holds nothing but empty folders, and the folders it leaves empty above it: the Apps page
# asks about data only when it holds a file, so .config/arq_gba/system kept .config/arq_gba forever.
# A file or a symlink anywhere inside keeps the folder whole.
#
# RETIRED EMULATORS (plan D3): /usr/share/retroforge/emulators-retired.json keeps the footprint of each
# emulator dropped from the catalog (its definition is gone), so what it left can still be found and
# removed: {"schema": 1, "emulators": {"<id>": {"name", "retired": "<date>", "replaced_by": [<ids>],
# "footprint": {...}, "shared": [<paths>]}}}. "shared" lists what it left in the shared layout under a
# folder or file of its own (RetroArch's ~/saves/n64/armN64): inside roms, saves, states or bios,
# measured for the player to see and NEVER removed -- the player deletes it by hand.
# BOARD CACHES (plan D4): `python3 emu_footprint.py board-caches gpu|cpu [<definitions folder>]` prints
# one line per "board" cache entry of that kind in every definition: <emulator> TAB <path under $HOME>
# TAB <"files" pattern, or nothing for the whole path>. /usr/lib/retroforge/board-caches removes them,
# so a new emulator's board cache is covered by its definition alone. A definition that does not load
# is skipped with a warning on stderr. Retired emulators are not read: Clean up removes their caches.
import json
import os
import shutil
import stat
import sys

KINDS = ("settings", "cache", "data", "links", "keep")
LEVELS = {"download": (), "clean": ("retroforge", "settings", "cache", "links"),
          "everything": ("retroforge", "settings", "cache", "links", "data")}
BOARDS = ("gpu", "cpu")
XDG_ROOTS = (".config", ".local/share", ".local/state", ".cache")
# RetroForge's own folders inside the XDG roots: never an emulator's footprint.
RETROFORGE_DIRS = tuple(f"{r}/retroforge" for r in XDG_ROOTS)
BAD_CHARS = set("*?[]{}\\")
SHARED_ROOTS = ("roms", "saves", "states", "bios")
RETIRED_KEYS = {"name", "retired", "replaced_by", "footprint", "shared"}


def own_files(emulator):
    """RetroForge's per-emulator files under $HOME (--clean), relative. The check cache entry
    (~/.cache/retroforge/emu-check.json) is not a file of its own: retroforge-emu edits it."""
    return [f".config/retroforge/emulators/{emulator}.conf",
            f".local/state/retroforge/restore/{emulator}.json",
            f".config/retroforge/seed-board/{emulator}"]


def root_of(path, emulator):
    """The root a footprint path lies strictly inside, or None when it lies inside none (refused)."""
    if not _safe(path):
        return None
    if any(path == d or path.startswith(d + "/") for d in RETROFORGE_DIRS):
        return None
    for r in XDG_ROOTS:
        if path.startswith(r + "/"):
            return r
    parts = path.split("/")
    if parts[0] == "bios" and len(parts) >= 2 and parts[1].casefold() == emulator.casefold():
        # ~/bios/<Emulator> itself may be listed: "bios" is then the root, never removed.
        return "bios"
    return None


def _safe(path):
    return (isinstance(path, str) and path not in ("", ".") and not any(ord(c) < 32 for c in path)
            and not path.startswith("/")
            and os.path.normpath(path) == path and ".." not in path.split("/")
            and not BAD_CHARS & set(path) and path.strip() == path)


def parse(value, emulator):
    """emulator.json's "footprint" -> [(path, kind)], sorted; None when absent. Raises ValueError
    naming what is wrong."""
    if value is None:
        return None
    if not isinstance(value, dict) or set(value) - set(KINDS):
        raise ValueError(f'footprint must be an object with only {", ".join(KINDS)}')
    entries = []
    for kind in KINDS:
        items = value.get(kind, [])
        if not isinstance(items, list):
            raise ValueError(f"footprint.{kind} must be a list")
        for item in items:
            if kind == "links":
                if not (isinstance(item, dict) and set(item) == {"at", "to"} and _safe(item["to"])):
                    raise ValueError(f'footprint.links entries are {{"at": <path>, "to": <path under $HOME>}}: {item!r}')
                path = item["at"]
            elif kind == "cache" and isinstance(item, dict):
                if not (set(item) <= {"path", "board", "files"} and "path" in item
                        and item.get("board", "gpu") in BOARDS and ("files" not in item or "board" in item)
                        and ("files" not in item or _pattern_ok(item["files"]))):
                    raise ValueError(f'footprint.cache entries are a path or {{"path", "board": '
                                     f'{" or ".join(BOARDS)}[, "files": <a file name pattern, no "/">]}}: {item!r}')
                path = item["path"]
            else:
                path = item
            if root_of(path, emulator) is None:
                raise ValueError(
                    f"footprint path {path!r} must be relative and normalised, without '..', globs or braces, "
                    f"inside {', '.join(XDG_ROOTS)} (not RetroForge's own folders) or bios/<{emulator}>, "
                    "never one of those itself")
            entries.append((path, kind))
    paths = [p for p, _ in entries]
    dup = sorted({p for p in paths if paths.count(p) > 1})
    if dup:
        raise ValueError(f"footprint lists {', '.join(dup)} more than once")
    return sorted(entries)


def _pattern_ok(pattern):
    return (isinstance(pattern, str) and pattern.strip("*") != "" and "/" not in pattern
            and not any(ord(c) < 32 for c in pattern))


def board_caches(emu_data_dir, board, log):
    """[(emulator, path, files pattern or "")]: every definition's "board" caches of that board kind."""
    out = []
    try:
        names = sorted(os.listdir(emu_data_dir))
    except OSError as err:
        log(f"warning: cannot read {emu_data_dir}: {err}")
        return out
    for emu in names:
        path = os.path.join(emu_data_dir, emu, "emulator.json")
        if not os.path.isfile(path):
            continue
        try:
            if load(emu_data_dir, emu) is None:
                continue
            with open(path) as f:
                caches = json.load(f)["footprint"].get("cache", [])
        except (OSError, ValueError, KeyError) as err:
            log(f"warning: {emu}: footprint skipped: {err}")
            continue
        out += [(emu, c["path"], c.get("files", "")) for c in caches if isinstance(c, dict) and c.get("board") == board]
    return out


def load(emu_data_dir, emulator):
    """The definition's footprint, [(path, kind)]; None when the definition has none or does not exist.
    Raises ValueError for a definition that is not readable or a footprint that is wrong."""
    path = os.path.join(emu_data_dir, emulator, "emulator.json")
    try:
        with open(path) as f:
            d = json.load(f)
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as err:
        raise ValueError(f"{path}: {err}") from None
    if not isinstance(d, dict):
        raise ValueError(f"{path}: not a JSON object")
    try:
        return parse(d.get("footprint"), emulator)
    except ValueError as err:
        raise ValueError(f"{path}: {err}") from None


def load_retired(path):
    """emulators-retired.json -> {id: {"name", "retired", "replaced_by", "footprint": [(path, kind)],
    "shared": [path]}}; {} when the file is missing. Raises ValueError naming what is wrong."""
    try:
        with open(path) as f:
            doc = json.load(f)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as err:
        raise ValueError(f"{path}: {err}") from None
    if not (isinstance(doc, dict) and doc.get("schema") == 1 and isinstance(doc.get("emulators"), dict)):
        raise ValueError(f"{path}: not a schema 1 list of retired emulators")
    out = {}
    for emu, e in doc["emulators"].items():
        def bad(why, emu=emu):
            return ValueError(f"{path}: {emu}: {why}")
        if not (isinstance(emu, str) and emu and all(c.islower() or c.isdigit() or c in "_-" for c in emu)):
            raise ValueError(f"{path}: bad emulator id {emu!r}")
        if not (isinstance(e, dict) and set(e) <= RETIRED_KEYS and {"name", "footprint"} <= set(e)
                and isinstance(e["name"], str) and e["name"]):
            raise bad(f"an entry is {{{', '.join(sorted(RETIRED_KEYS))}}} with a name and a footprint")
        replaced = e.get("replaced_by", [])
        shared = e.get("shared", [])
        if not (isinstance(replaced, list) and all(isinstance(r, str) for r in replaced)):
            raise bad("replaced_by must be a list of emulator ids")
        if not (isinstance(shared, list) and all(_safe(p) and p.split("/")[0] in SHARED_ROOTS and "/" in p
                                                 for p in shared)):
            raise bad(f"shared paths lie inside {', '.join(SHARED_ROOTS)}, relative and normalised")
        try:
            footprint = parse(e["footprint"], emu)
        except ValueError as err:
            raise bad(err) from None
        out[emu] = {"name": e["name"], "retired": e.get("retired"), "replaced_by": replaced,
                    "footprint": footprint, "shared": shared}
    return out


def measure_shared(home, shared):
    """--dry-run and list: [{"path", "bytes", "files"}] for each "shared" path that exists. Never removed."""
    seen = set()
    out = []
    for path in shared:
        full = os.path.join(home, path)
        if os.path.lexists(full):
            size, files = walk_size(full, set(), seen)
            out.append({"path": path, "bytes": size, "files": files})
    return out


def inside(path, folder):
    return path == folder or path.startswith(folder + "/")


def _is_link_entry_real(home, path):
    try:
        return not stat.S_ISLNK(os.lstat(os.path.join(home, path)).st_mode)
    except FileNotFoundError:
        return False


def plan(home, emulator, footprint, level):
    """What `level` removes and what it keeps, given the home as it is now.
    -> (remove, keep, warnings): remove = [(path, kind)], deepest first; keep = the entries inside a
    removed one that stay ([(path, kind)]); paths relative to home."""
    kinds = LEVELS[level]
    warnings = []
    entries = []
    for path, kind in footprint:
        if kind == "links" and _is_link_entry_real(home, path):
            warnings.append(f"{emulator}: {path} should be a link to the shared layout but is a real "
                            "file or folder: kept (it may hold the player's files)")
            kind = "kept"
        entries.append((path, kind))
    entries += [(p, "retroforge") for p in own_files(emulator)]
    remove = [(p, k) for p, k in entries if k in kinds]
    keep = [(p, k) for p, k in entries if k not in kinds]
    remove.sort(key=lambda e: (-e[0].count("/"), e[0]))
    return remove, keep, warnings


def _skips(path, entries):
    """The footprint entries strictly inside `path`: removing `path` leaves them to their own kind."""
    return [p for p, _ in entries if p != path and inside(p, path)]


def walk_size(top, skip, seen):
    """(bytes on disk, files) under `top`, leaving out the paths in `skip`. lstat, links not followed;
    a file is anything but a folder or a symlink, so an emptied folder or a lone login link counts 0
    files (the Apps page asks about it only when it holds something)."""
    try:
        st = os.lstat(top)
    except FileNotFoundError:
        return 0, 0
    if top in skip:
        return 0, 0
    total, files = 0, 0
    if (st.st_dev, st.st_ino) not in seen:
        seen.add((st.st_dev, st.st_ino))
        total += st.st_blocks * 512
        files += 0 if stat.S_ISDIR(st.st_mode) or stat.S_ISLNK(st.st_mode) else 1
    if stat.S_ISDIR(st.st_mode):
        try:
            names = os.listdir(top)
        except OSError:
            return total, files
        for name in names:
            b, f = walk_size(os.path.join(top, name), skip, seen)
            total, files = total + b, files + f
    return total, files


def measure(home, emulator, footprint, level):
    """--dry-run: [{"path", "kind", "bytes", "files"}] for each entry the level removes that exists, plus the
    warnings. Bytes are disk usage, each entry's own (the entries inside it are counted as their own,
    or not at all when the level keeps them)."""
    remove, keep, warnings = plan(home, emulator, footprint, level)
    every = remove + keep
    seen = set()
    out = []
    for path, kind in remove:
        full = os.path.join(home, path)
        if not os.path.lexists(full):
            continue
        skip = {os.path.join(home, p) for p in _skips(path, every)}
        size, files = walk_size(full, skip, seen)
        out.append({"path": path, "kind": kind, "bytes": size, "files": files})
    return out, warnings


def _rm_except(top, skip):
    """Remove `top` and everything under it except the paths in `skip` and the folders holding them.
    Raises OSError."""
    try:
        st = os.lstat(top)
    except FileNotFoundError:
        return
    if top in skip:
        return
    holds = [s for s in skip if s.startswith(top + "/")]
    if not stat.S_ISDIR(st.st_mode):  # a file, or a symlink: unlinked, never followed
        os.unlink(top)
        return
    if not holds:
        shutil.rmtree(top)
        return
    for name in os.listdir(top):
        _rm_except(os.path.join(top, name), holds)
    try:
        os.rmdir(top)  # empty when what it was kept for is not there
    except OSError:
        pass


def _prune(home, path, root):
    """Remove the empty folders from `path` up to `root` (exclusive), both relative to home."""
    while inside(path, root) and path != root:
        try:
            os.rmdir(os.path.join(home, path))
        except FileNotFoundError:
            pass
        except OSError:
            return
        path = os.path.dirname(path)


def _raise(err):
    raise err


def _holds_nothing(top):
    """True when `top` is a real folder with nothing but folders under it (no file, no symlink)."""
    if os.path.islink(top) or not os.path.isdir(top):
        return False
    for folder, dirs, files in os.walk(top, onerror=_raise):  # an unreadable folder: kept, a warning
        if files or any(os.path.islink(os.path.join(folder, d)) for d in dirs):
            return False
    return True


def _remove_empty_data(home, emulator, keep, log):
    """EMPTY DATA: the kept data folders that hold nothing go. -> the number that could not."""
    failed = 0
    for path, kind in sorted(keep, key=lambda e: (-e[0].count("/"), e[0])):
        full = os.path.join(home, path)
        try:
            if kind != "data" or not _holds_nothing(full):
                continue
            shutil.rmtree(full)
        except OSError as err:
            log(f"warning: {emulator}: could not remove the empty ~/{path}: {err}")
            failed += 1
            continue
        log(f"{emulator}: removed ~/{path} (data, empty)")
        _prune(home, os.path.dirname(path), root_of(path, emulator))
    return failed


def remove(home, emulator, footprint, level, log):
    """Remove what `level` removes (plan()). -> the number of paths that could not be removed."""
    remove_entries, keep, warnings = plan(home, emulator, footprint, level)
    for w in warnings:
        log(f"warning: {w}")
    every = remove_entries + keep
    failed = 0
    for path, kind in remove_entries:
        full = os.path.join(home, path)
        if not os.path.lexists(full):
            continue
        skip = {os.path.join(home, p) for p in _skips(path, every)}
        try:
            _rm_except(full, skip)
            log(f"{emulator}: removed ~/{path} ({kind})")
        except OSError as err:
            log(f"warning: {emulator}: could not remove ~/{path}: {err}")
            failed += 1
            continue
        if kind != "retroforge":  # RetroForge's own folders stay, empty or not
            _prune(home, os.path.dirname(path), root_of(path, emulator))
    if "settings" in LEVELS[level]:
        failed += _remove_empty_data(home, emulator, keep, log)
    return failed


def main(argv):
    if len(argv) in (2, 3) and argv[0] == "board-caches" and argv[1] in BOARDS:
        data_dir = argv[2] if len(argv) == 3 else os.environ.get("RETROFORGE_EMU_DATA_DIR", "/usr/share/retroforge/emulators")
        for emu, path, files in board_caches(data_dir, argv[1], lambda m: print(m, file=sys.stderr)):
            print(f"{emu}\t{path}\t{files}")
        return 0
    print("usage: emu_footprint.py board-caches gpu|cpu [<definitions folder>]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
