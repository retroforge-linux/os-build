# anticheat — which anti-cheat a Steam game uses, for the warning retroforge-steam-direct shows before the
# game's first start (ANTI-CHEAT there).
#
#   eac, battleye: what the game ships, by name: Easy Anti-Cheat's folder, its libraries and installers and
#     the launcher its games start through (start_protected_game.exe); BattlEye's folder, client library and
#     service. Looked for near the top of the game's folder (DEPTH, ENTRIES): they sit beside the game's
#     programs (<game>/BattlEye, <game>/<project>/Binaries/Win64/EasyAntiCheat).
#   vac: nothing in the files says it. Steam lists it as a category on the game's store page ("Valve
#     Anti-Cheat enabled"), read from the store's public details, which take the app id and no sign-in. A
#     game with no store page here (no longer sold, not sold in this country) is taken as having none.
#
# Both are kept (<appid>.anticheat.json in the caller's cache folder) for the build that is installed, so a
# start looks at neither again until the game is updated. A store that did not answer is asked at the next
# start. TEST SEAM: RETROFORGE_STEAM_STORE_API (what an app id is put after; a file:// folder).

import json
import os
import re
import urllib.request

NAMES = {"vac": "Valve Anti-Cheat (VAC)", "eac": "Easy Anti-Cheat", "battleye": "BattlEye"}
FOLDERS = {"easyanticheat": "eac", "battleye": "battleye"}
FILES = (("eac", re.compile(r"start_protected_game\.exe|easyanticheat.*\.(exe|dll|so|sys)")),
         ("battleye", re.compile(r"beclient(_x64)?\.(dll|so)|beservice(_x64)?\.exe")))
DEPTH = 5  # folders below the game's own
ENTRIES = 20000  # files and folders looked at, the top ones first
STORE_API = os.environ.get("RETROFORGE_STEAM_STORE_API",
                           "https://store.steampowered.com/api/appdetails?filters=categories&appids=")
STORE_WAIT = 5  # s
VAC_CATEGORY = 8
RULES = 1  # changed with what is looked for: what an older rule found is not used


def in_files(folder):
    """The anti-cheats ("eac", "battleye") whose files are in the game's folder."""
    found, level, left = set(), [folder], ENTRIES
    for _ in range(DEPTH):
        below = []
        for path in level:
            try:
                with os.scandir(path) as entries:
                    for entry in entries:
                        left -= 1
                        if left < 0 or len(found) == len(FILES):
                            return found
                        name = entry.name.lower()
                        if entry.is_dir(follow_symlinks=False):
                            found.update([FOLDERS[name]] if name in FOLDERS else [])
                            below.append(entry.path)
                        else:
                            found.update(kind for kind, named in FILES if named.fullmatch(name))
            except OSError:
                continue
        level = below
    return found


def on_store(appid):
    """Whether Steam's store lists appid as a VAC game; None (and why) when it gave no answer."""
    try:
        with urllib.request.urlopen(f"{STORE_API}{appid}", timeout=STORE_WAIT) as answer:
            app = json.load(answer)[str(appid)]
        data = app.get("data") if app.get("success") else None
        listed = data.get("categories") if isinstance(data, dict) else None
        return any(c.get("id") == VAC_CATEGORY for c in listed or []), ""
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as err:
        return None, str(err) or type(err).__name__


def used_by(appid, folder, build, cache, log, online=True):
    """The anti-cheats (NAMES' keys, in its order) of appid, installed in folder as build (Steam's build
    id, "" when unknown: nothing kept is used). online False: the store is not asked."""
    path = os.path.join(cache, f"{appid}.anticheat.json")
    now = {"rules": RULES, "folder": folder, "build": build}
    try:
        with open(path, encoding="utf-8") as f:
            kept = json.load(f)
    except (OSError, ValueError):
        kept = None
    if not (build and isinstance(kept, dict) and isinstance(kept.get("files"), list)
            and all(kept.get(k) == v for k, v in now.items())):
        kept = now | {"files": sorted(in_files(folder)), "vac": None}
        fresh = True
    else:
        fresh = False
    if kept.get("vac") is None and online:
        kept["vac"], why = on_store(appid)
        fresh = True
        if why:
            log(f"app {appid}: Steam's store did not say whether it uses VAC ({why})")
    if fresh:
        try:
            os.makedirs(cache, exist_ok=True)
            with open(path + ".part", "w", encoding="utf-8") as f:
                json.dump(kept, f)
            os.replace(path + ".part", path)
        except OSError as err:
            log(f"app {appid}: could not keep which anti-cheat it uses: {err}")
    return [k for k in NAMES if k in kept["files"] or (k == "vac" and kept.get("vac"))]
