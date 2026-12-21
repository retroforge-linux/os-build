# game_fixes — what a game is known to need, read from /usr/share/retroforge/steam/game-fixes: one JSON
# file per fix, in armada's format (packages/armada-proton/game-fixes in armada-os/armada), so a fix can
# be copied between the two:
#   {"id": "<the file's name>", "title": ..., "why": ...,
#    "when": {"<fact>": ["<value>", ...], ...}, or a list of such conditions that must all hold,
#    "change": {"env": {"VAR": "value"}} and/or {"fex": {"<FEX setting>": "value"}}}
# Facts: game.steam_appid (exact), game.files (a file name in the game's folder or the levels below it,
# GAME_FILES_DEPTH), program.name (a pattern for the program's file name). Any case. A fix with a key,
# fact or change not listed here is skipped, never half applied.
# A Windows build gets env and fex (as FEX_<SETTING>); an x86 Linux build's programs get fex in their
# FEX app config. Two fixes that set the same thing differently are both left out.
# TEST SEAM: RETROFORGE_GAME_FIXES (the folder of fixes).
import fnmatch
import json
import os
import re

FIXES = os.environ.get("RETROFORGE_GAME_FIXES") or os.path.normpath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "share", "retroforge", "steam", "game-fixes"))
FACTS = ("game.steam_appid", "game.files", "program.name")
CHANGES = ("env", "fex")
KEYS = {"id", "title", "why", "when", "change"}
FEX_NAME = re.compile(r"[A-Za-z0-9]+")
GAME_FILES_DEPTH, GAME_FILES_LIMIT = 4, 50000  # folder levels searched, entries read at most


def _strings(value):
    return isinstance(value, list) and value and all(isinstance(v, str) and v for v in value)


def _table(value):
    return isinstance(value, dict) and value and all(isinstance(k, str) and k and isinstance(v, str)
                                                     for k, v in value.items())


def _problem(fix, name):
    """Why the fix in file name cannot be used, else None."""
    if not isinstance(fix, dict):
        return "not a JSON object"
    if set(fix) - KEYS:
        return "unknown keys " + ", ".join(sorted(set(fix) - KEYS))
    if fix.get("id") != name:
        return "its id is not its file's name"
    when = fix.get("when")
    conds = when if isinstance(when, list) else [when]
    if not conds or not all(isinstance(c, dict) and c for c in conds):
        return "when must be a condition or a list of them"
    for cond in conds:
        for fact, values in cond.items():
            if fact not in FACTS:
                return f"unknown fact {fact}"
            if not _strings(values):
                return f"{fact} must be a list of strings"
    change = fix.get("change")
    if not isinstance(change, dict) or not change or set(change) - set(CHANGES):
        return "change must have env or fex, and nothing else"
    if not all(_table(change[key]) for key in change):
        return "env and fex must map names to strings"
    if not all(FEX_NAME.fullmatch(name) for name in change.get("fex", {})):
        return "a FEX setting is named by its config name"
    return None


def load(folder=None, log=None):
    """The usable fixes in folder, by file name; each one that is not usable is said in the log."""
    folder = folder or FIXES
    try:
        names = sorted(n for n in os.listdir(folder) if n.endswith(".json"))
    except OSError:
        return []
    fixes = []
    for name in names:
        try:
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                fix = json.load(f)
        except (OSError, ValueError) as e:
            fix, problem = None, f"unreadable ({e})"
        else:
            problem = _problem(fix, name[:-len(".json")])
        if problem:
            if log:
                log(f"game fix {name} skipped: {problem}")
            continue
        fix["when"] = fix["when"] if isinstance(fix["when"], list) else [fix["when"]]
        fixes.append(fix)
    return fixes


def game_files(game, names):
    """Which of names (lower case) are files in the game's folder or the levels below it (GAME_FILES_DEPTH)."""
    found, todo, seen = set(), [(game, 0)], 0
    while todo and found != names:
        folder, level = todo.pop()
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    seen += 1
                    if seen > GAME_FILES_LIMIT:
                        return found
                    if entry.is_dir(follow_symlinks=False):
                        if level + 1 < GAME_FILES_DEPTH:
                            todo.append((entry.path, level + 1))
                    elif entry.name.lower() in names:
                        found.add(entry.name.lower())
        except OSError:
            continue
    return found


def _holds(cond, appid, files, program):
    for fact, values in cond.items():
        if fact == "game.steam_appid" and str(appid) not in values:
            return False
        if fact == "game.files" and not files() & {v.lower() for v in values}:
            return False
        if fact == "program.name" and not (program and any(fnmatch.fnmatchcase(program.lower(), v.lower())
                                                           for v in values)):
            return False
    return True


def _files(fixes, game):
    """A function giving the files of game the fixes look for, read once and only when asked."""
    seen = []

    def files():
        if not seen:
            names = {v.lower() for fix in fixes for cond in fix["when"] for v in cond.get("game.files", [])}
            seen.append(game_files(game, names) if game and names else set())
        return seen[0]
    return files


def _merged(fixes, settings, log, what):
    """({name: value}, [ids of the fixes that gave any]) of the fixes' settings (fix -> {name: value}),
    less those two fixes set differently."""
    merged, clash = {}, set()
    for fix in fixes:
        for name, value in settings(fix).items():
            if merged.setdefault(name, value) != value:
                clash.add(name)
    for name in sorted(clash):
        merged.pop(name)
        if log:
            log(f"{what}: game fixes set {name} differently, so it is left out")
    return merged, [fix["id"] for fix in fixes if set(settings(fix)) & set(merged)]


def windows_env(appid, game, program=None, fixes=None, log=None):
    """({variable: value}, [fix ids]) a Windows build's launch gets: env, and fex as FEX_<SETTING>."""
    fixes = load(log=log) if fixes is None else fixes
    files = _files(fixes, game)
    hit = [fix for fix in fixes if all(_holds(c, appid, files, program) for c in fix["when"])]

    def settings(fix):
        change = dict(fix["change"].get("env", {}))
        change.update({"FEX_" + name.upper(): value for name, value in fix["change"].get("fex", {}).items()})
        return change
    return _merged(hit, settings, log, f"app {appid}")


def fex_settings(appid, game, programs, fixes=None, log=None):
    """{program: ({FEX setting: value}, [fix ids])} for an x86 Linux build's programs, those with any."""
    fixes = [f for f in (load(log=log) if fixes is None else fixes) if "fex" in f["change"]]
    files = _files(fixes, game)
    out = {}
    for program in programs:
        hit = [fix for fix in fixes if all(_holds(c, appid, files, program) for c in fix["when"])]
        merged, ids = _merged(hit, lambda fix: fix["change"]["fex"], log, f"app {appid} {program}")
        if merged:
            out[program] = (merged, ids)
    return out
