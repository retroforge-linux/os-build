#!/usr/bin/env bash
# Offline test for /usr/lib/retroforge/store (GOG and Epic, .claude/plans/stores.plan.md).
#
#   tests/test-store.sh
#
# Fake legendary and gogdl (RETROFORGE_STORE_TOOL_*), a fake runtime, Proton and game runner, and a
# local server for every https:// request (RETROFORGE_STORE_API): GOG's APIs, the tools' releases and
# the runtime's channel. Rules: a tool is set up only from its pinned sha256, unpacked and compiled;
# sign-in (a fake Chromium on the DevTools pipe) opens the store's own page with the plan's flags in a
# private profile deleted after, takes a code only from the store's https end page, closes the window
# (killing what does not close, also on Cancel and SIGTERM) and then signs in; tokens are the player's
# only (0600); the libraries list owned Windows games with art and their install state; installs report
# N% and fail on what the tool logs (legendary exits 0 either way); a launch sets the prefix up once,
# syncs saves down, runs the game through Proton in the runtime (both at oom_score_adj 900, the store at
# the session's), syncs them up, and does not upload after a failed download; a GOG conflict keeps the
# last sync time; the game's environment names its umu id and store for protonfixes, from the
# umu-database cached at install and fetched again only when a day old (kept when that fails), or turns
# protonfixes off when the player did, and the Steam app id in that umu id as its SteamAppId, SteamGameId
# and STEAM_COMPAT_APP_ID (0 without one); RetroForge's own fixes (game-fixes.json) set their INI keys in the
# prefix before the game starts, keeping the file's other lines, and go off with protonfixes. A Windows
# build's first launch runs, once per prefix and before the saves, what its store's client would have set
# up: a GOG build's runtimes (fetched at install into one folder for every game, at a launch when one is
# missing; never .NET Framework) and then its script interpreter, temp_executable or support commands; an
# Epic game's prerequisite installer. A failed step is said and tried 3 times, and never keeps the game
# from starting; a TERM during one stops it and starts no game. With Steam's
# FEX tool and a downloaded x86 guest, a GOG game's Linux build is the one installed (a Linux-only game
# is listed then), into a folder of its own id, and runs start.sh with the guest's bash under that FEX,
# the guest held for the run, with no prefix, Proton or cloud saves. Xbox Cloud Gaming lists the Game Pass
# cloud catalog (titled products a browser can stream, posters resized), asked again only when a day old
# and kept when it cannot be had; its sign-in keeps its profile, ends back on xbox.com's /play, and its
# launch becomes Chromium on the game's stream in that profile, with no DevTools pipe.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STORE="$ROOT/rootfs/overlay/usr/lib/retroforge/store"
[ -f "$STORE" ] || { echo "missing: $STORE" >&2; exit 1; }
T="$(mktemp -d)" && [ -d "$T" ] || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

python3 - "$STORE" "$T" "$ROOT" <<'PY'
import hashlib, http.server, io, json, os, re, resource, runpy, shutil, signal, stat, subprocess, sys, tarfile, threading, time
import urllib.error, urllib.parse, urllib.request, zipfile

STORE, T, ROOT = sys.argv[1:4]
PASS = FAIL = 0
CASE = ""


def ok(cond, what, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"  ok   {CASE} -- {what}")
    else:
        FAIL += 1
        print(f"  FAIL {CASE} -- {what}" + (f": {detail}" if detail else ""))


# ---- the fake world --------------------------------------------------------------------------------
HOME = os.path.join(T, "home")
FAKE = os.path.join(T, "fake")
for d in (HOME, FAKE):
    os.makedirs(d)
DATA = os.path.join(HOME, ".local/share/retroforge/stores")
CONF = os.path.join(HOME, ".config/retroforge/stores")
CALLS = os.path.join(FAKE, "calls")

buf = io.BytesIO()
with zipfile.ZipFile(buf, "w") as z:
    z.writestr("__main__.py", "import sys\nprint('fake tool', sys.argv[1:])\n")
    z.writestr("pkg/__init__.py", "X = 1\n")
ZIPAPP = b"#!/usr/bin/env python3\n" + buf.getvalue()
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w:xz") as tar:
    body = b"#!/bin/sh\nexit 0\n"
    info = tarfile.TarInfo("SteamLinuxRuntime_4-arm64/_v2-entry-point")
    info.size, info.mode = len(body), 0o755
    tar.addfile(info, io.BytesIO(body))
RT = buf.getvalue()
UMU_ROUTE = "/raw.githubusercontent.com/Open-Wine-Components/umu-database/main/umu-database.csv"
UMU_HEAD = "TITLE,STORE,CODENAME,UMU_ID,COMMON ACRONYM (Optional),NOTE (Optional),EXE_STRINGS (Optional)\n"
# GOG 1 and Epic's Fortnite2 (its app name in another case), each also listed under the other store.
UMU_CSV = (UMU_HEAD + "Game One,gog,1,umu-1001,,,\nElsewhere,egs,1,umu-9999,,,\nGame Two,egs,fortnite2,umu-2002,g2,,\n"
           "Misfiled,gog,Fortnite2,umu-8888,,,\n").encode()
ROUTES = {
    UMU_ROUTE: UMU_CSV,
    "/github.com/x/tool": ZIPAPP,
    "/repo.steampowered.com/rt/VERSION.txt": b"4.0.1\n",
    "/repo.steampowered.com/rt/SHA256SUMS": (hashlib.sha256(RT).hexdigest() + " *SteamLinuxRuntime_4-arm64.tar.xz\n").encode(),
    "/repo.steampowered.com/rt/SteamLinuxRuntime_4-arm64.tar.xz": RT,
    "/users.gog.com/users/u1": {"username": "gogtester"},
    "/galaxy-library.gog.com/users/u1/releases": {"items": [{"platform_id": "gog", "external_id": "1"},
                                                            {"platform_id": "steam", "external_id": "9"}],
                                                  "next_page_token": "p2"},
    "/galaxy-library.gog.com/users/u1/releases?page_token=p2": {"items": [{"platform_id": "gog", "external_id": "2"},
                                                                          {"platform_id": "gog", "external_id": "3"}]},
    "/gamesdb.gog.com/platforms/gog/external_releases/1": {
        "type": "game", "title": {"*": "Game One"}, "supported_operating_systems": [{"slug": "windows"}],
        "game": {"visible_in_library": True, "vertical_cover": {"url_format": "https://images.gog.com/v1{formatter}.{ext}"},
                 "logo": {"url_format": "https://images.gog.com/l1{formatter}.{ext}"}}},
    "/gamesdb.gog.com/platforms/gog/external_releases/2": {"type": "dlc", "title": {"*": "A DLC"},
                                                           "supported_operating_systems": [{"slug": "windows"}]},
    "/gamesdb.gog.com/platforms/gog/external_releases/3": {"type": "game", "title": {"*": "Linux Only"},
                                                           "supported_operating_systems": [{"slug": "linux"}]},
    "/images.gog.com/v1_glx_vertical_cover.jpg": b"\xff\xd8\xff gog cover",
    "/cdn.epic/tall.jpg?w=360&resize=1&quality=medium": b"\xff\xd8\xff epic cover",
    "/remote-config.gog.com/components/galaxy_client/clients/c1?component_version=2.0.45": {
        "content": {"Windows": {"cloudStorage": {"enabled": True, "locations": [
            {"name": "saves", "location": "<?APPLICATION_DATA_LOCAL?>/Game One/Saves"}]}}}},
}
SEEN = []


class Api(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        SEEN.append((self.path, self.headers.get("Authorization", "")))
        body = ROUTES.get(self.path)
        if body is None:
            self.send_response(404)
            self.end_headers()
            return
        body = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        SEEN.append((self.path, body.decode()))
        route = POST_ROUTES.get(self.path)
        if route is None or not (self.headers.get("MS-CV") and self.headers.get("calling-app-name")):
            self.send_response(404 if route is None else 400)
            self.end_headers()
            return
        out = json.dumps(route(json.loads(body))).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


# Xbox's catalog (xbox-cloud.plan.md F3, F4): ids, then a product's details for each asked; P3 does not
# stream in a browser, P4 has no title.
XBOX_IDS = ["9AAAAAAAAAA1", "9AAAAAAAAAA2", "9AAAAAAAAAA3", "9AAAAAAAAAA4"]
XBOX_SIGL = ("/catalog.gamepass.com/sigls/v3?id=29a81209-df6f-41fd-a528-2ae6b91f719c&market=US&language=en-US"
             "&subscriptionContext=none&platformContext=Cloud%3AXGPUWEB")
XBOX_PRODUCTS = "/catalog.gamepass.com/v3/products?market=US&language=en-US&hydration=RemoteHighSapphire0"
WEB = {"XGPUWEB": {"Programs": ["GPULTIMATE"]}}
XBOX_DETAILS = {
    "9AAAAAAAAAA1": {"ProductTitle": "Cloud One: Deluxe", "XCloudOfferings": WEB, "Image_Poster": {"URL": "//img.ms/p1"},
                     "Image_Hero": {"URL": "//img.ms/h1"}, "Image_TitledHero": {"URL": "https://img.ms/t1"}},
    "9AAAAAAAAAA2": {"ProductTitle": "Cloud Two", "XCloudOfferings": WEB, "Image_Poster": {"URL": "//img.ms/p2"}},
    "9AAAAAAAAAA3": {"ProductTitle": "Console Only", "XCloudOfferings": {"XGPUCONSOLE": {}}},
    "9AAAAAAAAAA4": {"ProductTitle": "", "XCloudOfferings": WEB},
}
ROUTES[XBOX_SIGL] = [{"siglId": "x", "title": "All games"}] + [{"id": i} for i in XBOX_IDS] + [{"id": "not-an-id"}]
POST_ROUTES = {XBOX_PRODUCTS: lambda body: {"Products": {i: XBOX_DETAILS[i] for i in body["Products"] if i in XBOX_DETAILS}}}


api = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Api)
threading.Thread(target=api.serve_forever, daemon=True).start()
API = f"http://127.0.0.1:{api.server_address[1]}"

PINS = os.path.join(T, "pins")
os.makedirs(PINS)
for name in ("legendary", "gogdl"):
    with open(os.path.join(PINS, f"{name}.pin"), "w") as f:
        f.write(f"name: {name}\ntag: 1.0\nurl: https://github.com/x/tool\nsha256: {hashlib.sha256(ZIPAPP).hexdigest()}\n")
OWN_FIXES = os.path.join(ROOT, "rootfs/overlay/usr/share/retroforge/stores/game-fixes.json")
shutil.copy(OWN_FIXES, PINS)
with open(os.path.join(PINS, "steamrt4.pin"), "w") as f:
    f.write("name: rt\nbase: https://repo.steampowered.com/rt\nasset: SteamLinuxRuntime_4-arm64.tar.xz\n")


def script(name, body):
    path = os.path.join(FAKE, name)
    with open(path, "w") as f:
        f.write("#!/usr/bin/env python3\nimport json, os, sys\n"
                f"CALLS = {CALLS!r}\n"
                "def call(*extra):\n"
                "    with open(CALLS, 'a') as f:\n"
                "        f.write(json.dumps([os.path.basename(sys.argv[0])] + sys.argv[1:] + list(extra)) + '\\n')\n"
                + body)
    os.chmod(path, 0o755)
    return path


LEGENDARY = script("legendary", r'''
cfg = os.environ["LEGENDARY_CONFIG_PATH"]
os.makedirs(cfg, exist_ok=True)
a = [x for x in sys.argv[1:] if x != "-y"]
inst = os.path.join(cfg, "installed.json")
installed = json.load(open(inst)) if os.path.exists(inst) else {}
call(os.environ.get("STEAM_COMPAT_DATA_PATH", ""))
once = os.environ.get("FAKE_FAIL_ONCE")  # a marker path: the first list fails (a network stall), later ones do not
if once and a[0] == "list" and not os.path.exists(once):
    open(once, "w").close()
    print("requests.exceptions.ReadTimeout: HTTPSConnectionPool(host='launcher-public-service-prod06.ol.epicgames.com')", file=sys.stderr)
    print("[cli] ERROR: could not list games", file=sys.stderr)
    sys.exit(1)
refresh = os.environ.get("FAKE_EPIC_REFRESH")
if refresh and a[0] != "auth":  # legendary 0.21.1 core._login, then the command's own line
    if refresh == "refused":
        print("[Core] ERROR: Stored credentials are no longer valid! Please login again.", file=sys.stderr)
        os.remove(os.path.join(cfg, "user.json"))  # lock.clear()
    else:
        print("[Core] ERROR: HTTP request for login failed: ConnectionError(), please try again later.", file=sys.stderr)
    print("[cli] ERROR: Login failed, cannot continue!", file=sys.stderr)
    sys.exit(1)
def see_folder(app):  # the game's files as legendary finds them
    if os.environ.get("FAKE_SEE"):
        g = installed[app]["install_path"]
        json.dump(sorted(os.path.relpath(os.path.join(d, f), g) for d, _, fs in os.walk(g) for f in fs), open(os.environ["FAKE_SEE"], "w"))

if a[:2] == ["auth", "--delete"]:
    if os.path.exists(os.path.join(cfg, "user.json")): os.remove(os.path.join(cfg, "user.json"))
elif a[:2] == ["auth", "--code"]:
    if a[2] == "0123456789abcdef0123456789abcdef":
        json.dump({"displayName": "Tester", "refresh_token": "r", "account_id": "a"}, open(os.path.join(cfg, "user.json"), "w"))
        print('[cli] INFO: Successfully logged in as "Tester"', file=sys.stderr)
    else:
        print("[Core] ERROR: Logging in failed with InvalidCredentialsError(), please try again.", file=sys.stderr)
elif a[0] == "list":
    print(json.dumps([{"app_name": "Fortnite2", "app_title": "Game Two", "metadata": {"keyImages": [
        {"type": "DieselGameBoxTall", "url": "https://cdn.epic/tall.jpg"}, {"type": "DieselGameBox", "url": "https://cdn.epic/wide.jpg"}]}},
        {"app_name": "Plain", "app_title": "Plain Game", "metadata": {}},
        {"app_name": "Extras", "app_title": "Game Two Content", "metadata": {"categories": [
            {"path": "public"}, {"path": "digitalextras"}, {"path": "games"}, {"path": "applications"}]}},
        {"app_name": "Asset", "app_title": "An Unreal asset", "metadata": {"categories": [{"path": "assets"}]}}]))
elif a[0] == "list-installed":  # --check-updates --csv: legendary 0.21.1's columns
    new = os.environ.get("FAKE_EPIC_NEW")  # Epic has v2 of every installed game
    print("App name,App title,Installed version,Available version,Update available,Install size,Install path,Platform")
    for app, g in installed.items():
        have = g.get("version", "v1")
        print(f"{app},{g.get('title', 'Game Two')},{have},{'v2' if new else have},{new is not None and have != 'v2'},1,{g['install_path']},Windows")
elif a[0] == "info":
    if os.environ.get("FAKE_EPIC_SIZE"):
        print(json.dumps({"game": {}, "manifest": {"disk_size": int(os.environ["FAKE_EPIC_SIZE"])}, "install": {}}))
elif a[0] == "install" and os.environ.get("FAKE_TOOL_NO_SPACE"):  # 0.21.1's own refusal
    print("Installation requirements check returned the following results:\n"
          " ! Failure: Not enough available disk space! 29.80 GiB < 61.47 GiB", flush=True)
    print("[cli] CRITICAL: Installation cannot proceed, exiting.", file=sys.stderr)
    sys.exit(1)
elif a[0] == "install" and "--update-only" in a:
    app = a[1]
    see_folder(app)
    print("[DLManager] INFO: = Progress: 40.00% (1/2), Running for 00:00:01, ETA: 00:00:01", file=sys.stderr, flush=True)
    if os.environ.get("FAKE_EPIC_UPDATE_FAIL"):
        print("[DLManager] ERROR: Installation failed after 3 seconds.", file=sys.stderr)
    elif os.environ.get("FAKE_EPIC_UPDATE_EMPTY"):  # a new version that changed no file (Air X, 2026-12-09)
        installed[app]["version"] = "v2"
        json.dump(installed, open(inst, "w"))
        json.dump({"Windows": [{"app_name": app, "build_version": "v2"}]}, open(os.path.join(cfg, "assets.json"), "w"))
        print("[cli] INFO: Download size is 0, the game is either already up to date or has not changed. Exiting...", file=sys.stderr)
        sys.exit(1)
    else:
        installed[app]["version"] = "v2"
        json.dump(installed, open(inst, "w"))
elif a[0] == "install":
    app = a[1]
    base = a[a.index("--base-path") + 1]
    if os.environ.get("FAKE_INSTALL_SLOW"):  # a download under way, for the cancel
        print("[DLManager] INFO: = Progress: 5.00% (1/2)", file=sys.stderr, flush=True)
        import time
        time.sleep(30)
    crash = os.environ.get("FAKE_INSTALL_CRASH")  # a marker path, or "always": a traceback, exit 1, no ERROR line
    if crash and (crash == "always" or not os.path.exists(crash)):
        if crash != "always":
            open(crash, "w").close()
        print("Traceback (most recent call last):", file=sys.stderr)
        print("requests.exceptions.ReadTimeout: HTTPSConnectionPool(host='egdownload.fastly-edge.com'): Read timed out.", file=sys.stderr)
        sys.exit(1)
    for pct in ("10.00", "55.50", "100.00"):
        print(f"[DLManager] INFO: = Progress: {pct}% (1/2), Running for 00:00:01, ETA: 00:00:01", file=sys.stderr, flush=True)
    if app == "broken":
        print("[DLManager] ERROR: Installation failed after 3 seconds.", file=sys.stderr)
    else:
        os.makedirs(os.path.join(base, app, "Bin"), exist_ok=True)
        installed[app] = {"app_name": app, "install_path": os.path.join(base, app), "is_dlc": False}
        if os.environ.get("FAKE_EPIC_PREREQ"):  # the manifest's prerequisite, as legendary 0.21.1 records it
            redist = os.path.join(base, app, "Engine", "Extras", "Redist", "en-us")
            os.makedirs(redist, exist_ok=True)
            open(os.path.join(redist, "UE4PrereqSetup_x64.exe"), "w").write("x" * 10)
            installed[app]["prereq_info"] = {"ids": ["UE4"], "name": "UE4 Prerequisites",
                                             "path": "engine\\Extras\\Redist\\en-us\\UE4PrereqSetup_x64.exe", "args": "/quiet /norestart"}
        json.dump(installed, open(inst, "w"))
elif a[0] == "uninstall":
    see_folder(a[1])
    installed.pop(a[1], None)
    json.dump(installed, open(inst, "w"))
elif a[0] == "launch":
    g = installed[a[1]]["install_path"]
    print(json.dumps({"game_executable": "Bin\\Game.exe", "game_directory": g, "working_directory": g + "/Bin",
                      "game_parameters": ["-x"], "user_parameters": [], "egl_parameters": ["-AUTH_PASSWORD=xc"]}))
elif a[0] == "sync-saves":
    if os.environ.get("FAKE_SYNC_FAIL"):
        print("[cli] ERROR: could not reach the cloud", file=sys.stderr)
''')
GOGDL = script("gogdl", r'''
a = sys.argv[1:]
auth = a[a.index("--auth-config-path") + 1]
a = a[a.index("--auth-config-path") + 2:]
call()
creds = {"access_token": "tok", "refresh_token": "r", "user_id": "u1", "expires_in": 3600, "loginTime": 1}
if a[:2] == ["auth", "--code"]:
    if a[2] == "goodcode123":
        json.dump({"46899977096215655": creds}, open(auth, "w"))
        print(json.dumps(creds))
    else:
        print(json.dumps({"error": True}))
elif a == ["auth"]:
    refresh = os.environ.get("FAKE_GOG_REFRESH")  # gogdl 1.3.1 auth.py: null either way, a log line offline
    once = os.environ.get("FAKE_FAIL_ONCE")
    if once and not os.path.exists(once):
        open(once, "w").close()
        refresh = "unreached"
    if refresh == "unreached":
        print("[AUTH] ERROR: Failed to refresh credentials", file=sys.stderr)
    print(json.dumps(creds) if os.path.exists(auth) and not refresh else "null")
elif a[0] == "info" and a[a.index("--os") + 1] == "linux":
    # gogdl's Linux manager names the folder from the Windows build: UnknownGame without one (game 3)
    print(json.dumps({"folder_name": "UnknownGame" if a[1] == "3" else f"Game {a[1]}", "versionName": "1.0 linux",
                      "disk_size": int(os.environ.get("FAKE_GOG_SIZE", "0"))}))
elif a[0] == "info":
    print(json.dumps({"folder_name": "Game One" if a[1] == "1" else f"Game {a[1]}", "buildId": os.environ.get("FAKE_GOG_BUILD", "b1"),
                      "versionEtag": "e1", "versionName": "1.2", "size": {
                          "*": {"download_size": 1, "disk_size": int(os.environ.get("FAKE_GOG_SIZE", "0"))},
                          "en-US": {"download_size": 1, "disk_size": 3 * 10**6}, "de-DE": {"download_size": 1, "disk_size": 10**12}}}))
elif a[0] == "download" and os.environ.get("FAKE_TOOL_NO_SPACE"):  # 1.3.1's own refusal
    print("Unable to proceed, Not enough disk space", flush=True)
    sys.exit(2)
elif a[0] == "redist":  # GOG's dependency repository: the installers under __redist, a manifest naming what is there
    path, ids = a[a.index("--path") + 1], a[a.index("--ids") + 1].split(",")
    if os.environ.get("FAKE_REDIST_FAIL"):
        print("[REDIST] ERROR: could not reach content-system.gog.com", file=sys.stderr)
        sys.exit(1)
    print("[PROGRESS] INFO: = Progress: 50.00 1/2, Running for: 00:00:01, ETA: 00:00:01", file=sys.stderr, flush=True)
    import shutil
    repo = json.load(open(os.path.join(os.path.dirname(CALLS), "gog-redist-repo.json")))
    have = [d["dependencyId"] for d in repo if d["dependencyId"] in ids and d["executable"]["path"].startswith("__redist")]
    for d in repo:
        folder = os.path.join(path, "__redist", d["dependencyId"])
        if d["dependencyId"] in have:
            os.makedirs(folder, exist_ok=True)
            open(os.path.join(path, d["executable"]["path"]), "w").close()
        else:  # one the list leaves out goes
            shutil.rmtree(folder, ignore_errors=True)
    json.dump({"depots": repo, "build_id": "r1", "HGLInstalled": have}, open(os.path.join(path, ".gogdl-redist-manifest"), "w"))
elif a[0] == "download" and os.environ.get("FAKE_DL_FAIL"):
    print("[DOWNLOAD] ERROR: connection reset", file=sys.stderr)
    sys.exit(1)
elif a[0] == "download" and a[a.index("--platform") + 1] == "linux":
    base = a[a.index("--path") + 1]
    print("[PROGRESS] INFO: = Progress: 50.00 1/2, Running for: 00:00:01, ETA: 00:00:01", file=sys.stderr, flush=True)
    d = os.path.join(base, "UnknownGame" if a[1] == "3" else f"Game {a[1]}")  # the installer's data/noarch
    os.makedirs(os.path.join(d, "game"), exist_ok=True)
    open(os.path.join(d, "start.sh"), "w").write("#!/bin/bash\n")
    open(os.path.join(d, ".gogdl-linux-manifest"), "w").write("{}")
elif a[0] == "download":
    base = a[a.index("--path") + 1]
    for p in ("12.50", "99.00"):
        print(f"[PROGRESS] INFO: = Progress: {p} 1/8, Running for: 00:00:01, ETA: 00:00:01", file=sys.stderr, flush=True)
    d = os.path.join(base, "Game One" if a[1] == "1" else f"Game {a[1]}")
    os.makedirs(os.path.join(d, "BIN"), exist_ok=True)
    json.dump({"clientId": "c1", "playTasks": [{"type": "FileTask", "path": "bin\\game.exe", "isPrimary": True,
               "arguments": "-a \"two words\"", "workingDir": "bin"}]}, open(os.path.join(d, f"goggame-{a[1]}.info"), "w"))
    open(os.path.join(d, "BIN", "game.exe"), "w").close()
    m = os.path.join(os.environ["GOGDL_CONFIG_PATH"], "heroic_gogdl", "manifests")  # as gogdl keeps one a game
    os.makedirs(m, exist_ok=True)
    metas = os.path.join(os.path.dirname(CALLS), "gog-manifests.json")  # GOG's build meta of a game, else {}
    meta = (json.load(open(metas)) if os.path.exists(metas) else {}).get(a[1], {})
    json.dump(meta, open(os.path.join(m, a[1]), "w"))
    support = a[a.index("--support") + 1] if "--support" in a else ""
    files = [f"{p['productId']}/{p['temp_executable']}" for p in meta.get("products", []) if p.get("temp_executable")]
    files += [f"{c['gameID']}/{c['executable'].lstrip('/')}" for c in meta.get("product", {}).get("support_commands", [])]
    files += meta.get("support_files", [])  # a Galaxy 2 build's own support files (its script), as GOG flags them
    for f in files:  # the support files gogdl puts in --support, under their product
        os.makedirs(os.path.dirname(os.path.join(support, f)), exist_ok=True)
        open(os.path.join(support, f), "w").close()
elif a[0] == "save-sync":
    if os.environ.get("FAKE_CONFLICT"):
        print("[SAVES] WARNING: Files in conflict force downloading or uploading of files", file=sys.stderr)
        sys.stdout.write("1800000000.0")
    else:
        sys.stdout.write("1700000000.5")
''')
RUNNER = script("runner", r'''
with open(os.path.join(os.path.dirname(CALLS), "oom"), "a") as f:
    f.write(json.dumps(["boot" if "wineboot" in sys.argv else "game", open("/proc/self/oom_score_adj").read().strip(),
                        open(f"/proc/{os.getppid()}/oom_score_adj").read().strip(),
                        __import__("resource").getrlimit(__import__("resource").RLIMIT_CORE)]) + "\n")
w = os.environ.get("FAKE_WATCH")
with open(os.path.join(os.path.dirname(CALLS), "vram"), "w") as f:
    f.write(" ".join(k for k in os.environ if "VRAM_REPORT_LIMIT" in k))
with open(os.path.join(os.path.dirname(CALLS), "fexenv"), "w") as f:
    json.dump({k: os.environ.get(k) for k in ("FEX_ROOTFS", "FEX_TSOENABLED")}, f)
with open(os.path.join(os.path.dirname(CALLS), "dxvk"), "w") as f:
    f.write(os.environ.get("PROTON_DXVK_SAREK", "-"))
with open(os.path.join(os.path.dirname(CALLS), "mesacache"), "w") as f:
    json.dump({k: os.environ.get(k) for k in ("MESA_SHADER_CACHE_DIR", "MESA_GLSL_CACHE_DIR", "MESA_DISK_CACHE_SINGLE_FILE", "PROTON_USE_XALIA")}, f)
with open(os.path.join(os.path.dirname(CALLS), "steamids"), "w") as f:
    json.dump({k: os.environ.get(k) for k in ("SteamAppId", "SteamGameId", "STEAM_COMPAT_APP_ID")}, f)
call({**{k: os.environ.get(k) for k in ("UMU_ID", "STORE", "PROTONFIXES_DISABLE")}, **({"watch": os.path.exists(w)} if w else {})}, os.environ.get("STEAM_FEX_TSOENABLED", ""), os.environ.get("STEAM_COMPAT_INSTALL_PATH", ""), os.environ.get("STEAM_COMPAT_LIBRARY_PATHS", ""),
     os.getcwd(), os.environ.get("STEAM_COMPAT_DATA_PATH", ""), os.environ.get("STEAM_COMPAT_CLIENT_INSTALL_PATH", ""),
     os.environ.get("STEAM_COMPAT_TOOL_PATHS", ""))
if "wineboot" in sys.argv:
    pfx = os.path.join(os.environ["STEAM_COMPAT_DATA_PATH"], "pfx")
    os.makedirs(pfx, exist_ok=True)
    open(os.path.join(pfx, "user.reg"), "w").close()
elif "--verb=run" in sys.argv:  # a first-launch set-up step
    if os.environ.get("FAKE_SETUP_SLEEP"):
        open(os.path.join(os.path.dirname(CALLS), "setup.pid"), "w").write(str(os.getpid()))
        __import__("time").sleep(float(os.environ["FAKE_SETUP_SLEEP"]))
    sys.exit(int(os.environ.get("FAKE_SETUP_RC", "0")))
sys.exit(int(os.environ.get("FAKE_GAME_RC", "0")))
''')
PROTON = os.path.join(FAKE, "proton-x")
os.makedirs(PROTON)
open(os.path.join(PROTON, "proton"), "w").close()
COMPAT_LOG = os.path.join(FAKE, "compat-tools.log")  # its arguments, a line a run
COMPAT = script("compat-tools", f"""
open({COMPAT_LOG!r}, "a").write(" ".join(sys.argv[1:]) + "\\n")
if sys.argv[1:] == ["status"]:  # what is installed, from the card: FAKE_NO_PROTON, none
    have = not os.environ.get("FAKE_NO_PROTON")
    print(json.dumps({{"name": "proton-cachyos-arm64", "installed": "x" if have else None, "path": {PROTON!r} if have else None,
                      "run": {PROTON!r} if have or os.environ.get("FAKE_MOVED") else None}}))
else:
    print({PROTON!r})
""")
RUNTIME = os.path.join(FAKE, "runtime")
os.makedirs(RUNTIME)

BASE_ENV = dict(os.environ, HOME=HOME, XDG_CONFIG_HOME=os.path.join(HOME, ".config"),
                XDG_DATA_HOME=os.path.join(HOME, ".local/share"), RETROFORGE_STORE_PINS=PINS,
                RETROFORGE_STORE_API=API, RETROFORGE_STORE_TOOL_LEGENDARY=LEGENDARY, RETROFORGE_STORE_TOOL_GOGDL=GOGDL,
                RETROFORGE_STORE_RUNTIME=RUNTIME, RETROFORGE_STEAM_COMPAT_TOOLS=COMPAT, RETROFORGE_STORE_RUN=RUNNER,
                RETROFORGE_STORE_CHROMIUM=os.path.join(FAKE, "chromium"), RETROFORGE_STORE_SCALE="1.5",
                RETROFORGE_STEAM_ROOT=os.path.join(HOME, "no-steam"), RETROFORGE_GAME_PROFILE=os.path.join(FAKE, "game_profile"))


def store(*args, env=None, unset=()):
    e = dict(BASE_ENV, **(env or {}))
    for k in unset:
        e.pop(k, None)
    return subprocess.run([sys.executable, STORE] + list(args), env=e, text=True, capture_output=True, timeout=60)


def calls():
    try:
        return [json.loads(line) for line in open(CALLS)]
    except FileNotFoundError:
        return []


def reset_calls():
    if os.path.exists(CALLS):
        os.remove(CALLS)


def mode(path):
    return stat.S_IMODE(os.stat(path).st_mode)


def game_run(cs):
    """The runner call that ran the game (not the prefix's wineboot)."""
    return next((c for c in cs if c[0] == "runner" and "waitforexitandrun" in c), None)


# ---- setup ---------------------------------------------------------------------------------------
CASE = "setup"
r = store("epic", "status", unset=["RETROFORGE_STORE_TOOL_LEGENDARY"])
ok(r.returncode == 0 and json.loads(r.stdout)["ready"] is False, "not ready before setup", r.stdout + r.stderr)
bad_pins = os.path.join(T, "badpins")
os.makedirs(bad_pins)
for f in os.listdir(PINS):
    text = open(os.path.join(PINS, f)).read()
    open(os.path.join(bad_pins, f), "w").write(re.sub(r"sha256: \w+", "sha256: " + "0" * 64, text))
r = store("epic", "setup", env={"RETROFORGE_STORE_PINS": bad_pins}, unset=["RETROFORGE_STORE_TOOL_LEGENDARY"])
ok(r.returncode == 1 and "sha256 mismatch" in r.stderr and not os.path.exists(os.path.join(DATA, "tools", "legendary-1.0")),
   "a download whose sha256 is not the pin's is refused, nothing set up", r.stderr)
r = store("epic", "setup", unset=["RETROFORGE_STORE_TOOL_LEGENDARY"])
tool = os.path.join(DATA, "tools", "legendary-1.0")
pycs = [os.path.join(d, f) for d, _, fs in os.walk(tool) for f in fs if f.endswith(".pyc")]
ok(r.returncode == 0 and r.stdout.strip().endswith("100%") and os.path.isfile(os.path.join(tool, "__main__.py")) and pycs,
   "the pinned zipapp is unpacked and compiled", r.stdout + r.stderr)
ok(pycs and all(int.from_bytes(open(p, "rb").read(8)[4:8], "little") == 3 for p in pycs), "its bytecode is checked-hash")
r = store("epic", "status", unset=["RETROFORGE_STORE_TOOL_LEGENDARY"])
ok(json.loads(r.stdout)["ready"] is True, "ready after setup")
r = subprocess.run([sys.executable, tool, "x"], text=True, capture_output=True)
ok("fake tool ['x']" in r.stdout, "it runs unpacked", r.stdout + r.stderr)


# ---- sign-in -------------------------------------------------------------------------------------
# A fake Chromium on the DevTools pipe (fds 3 and 4): FAKE_CHROMIUM picks how the store's pages go.
# It records its command line, its profile, its pid and the gamepad profile declared when it started, and
# leaves a cookie in the profile. The focused-field asks (TYPING) are logged as "typing", not as the
# Runtime.evaluate of a page read, and answer "" (no field) unless the mode is "typing".
EPIC_REDIRECT = "https://www.epicgames.com/id/api/redirect?clientId=34a02cf8f4414e29b15921876da36f9a&responseType=code"
CHROME_LOG = os.path.join(FAKE, "chromium.json")
CHROMIUM = os.path.join(FAKE, "chromium")
with open(CHROMIUM, "w") as f:
    f.write(r'''#!/usr/bin/env python3
import json, os, signal, subprocess, sys, time
mode = os.environ.get("FAKE_CHROMIUM", "gog")
argv = sys.argv[1:]
profile = next(a.split("=", 1)[1] for a in argv if a.startswith("--user-data-dir="))
child = subprocess.Popen(["sleep", "300"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) if mode == "stubborn" else None
decl = os.environ.get("RETROFORGE_GAME_PROFILE", "")
json.dump({"argv": argv, "profile": profile, "profile_mode": os.stat(profile).st_mode & 0o777, "pid": os.getpid(),
           "own_session": os.getsid(0) == os.getpid(), "display": os.environ.get("DISPLAY"), "child": child.pid if child else None,
           "declared": open(decl).read() if decl and os.path.exists(decl) else None, "methods": []},
          open(sys.argv[0] + ".json", "w"))
# what the page's focused field is at each ask, in mode "typing": none, a field, the same one, another, none
fields = ["", "login.gog.com|0|username", "login.gog.com|0|username", "login.gog.com|1|password", ""]
open(os.path.join(profile, "Cookies"), "w").write("session")
print("chromium noise", flush=True)
if "--remote-debugging-pipe" not in argv:  # an Xbox stream: no pipe to drive it over
    import resource
    log = json.load(open(sys.argv[0] + ".json"))
    log.update(oom=open("/proc/self/oom_score_adj").read().strip(), core=resource.getrlimit(resource.RLIMIT_CORE)[0],
               va=os.environ.get("LIBVA_DRIVER_NAME"), copy=os.environ.get("IRIS_VAAPI_COPY"),
               parent=[x.decode() for x in open(f"/proc/{os.getppid()}/cmdline", "rb").read().split(b"\0")[1:4]])
    json.dump(log, open(sys.argv[0] + ".json", "w"))
    sys.exit(0)
if mode == "stubborn":
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
methods, buf, reads = [], b"", 0
def send(m):
    os.write(4, json.dumps(m).encode() + b"\0")
def target(url, kind="page", tid="T1"):
    send({"method": "Target.targetInfoChanged", "params": {"targetInfo": {"targetId": tid, "type": kind, "url": url}}})
while True:
    chunk = os.read(3, 65536)
    if not chunk:
        break
    buf += chunk
    *msgs, buf = buf.split(b"\0")
    for raw in msgs:
        m = json.loads(raw)
        asks = m["method"] == "Runtime.evaluate" and "activeElement" in m.get("params", {}).get("expression", "")
        methods.append("typing" if asks else m["method"])
        if m["method"].startswith("Input.") or m["method"] == "Emulation.setUserAgentOverride":  # what the helper typed, in order
            methods.append(m["method"] + " " + json.dumps(m.get("params", {}), sort_keys=True))
        if m.get("sessionId", "S1") != "S1":  # a held frame's or worker's (the page's session is S1)
            methods.append(m["method"] + "@" + m["sessionId"])
        log = json.load(open(sys.argv[0] + ".json"))
        log["methods"] = methods
        json.dump(log, open(sys.argv[0] + ".json", "w"))
        if m["method"] == "Target.setDiscoverTargets":
            send({"id": m["id"], "result": {}})
            os.write(4, b"not json\0")
            start = next(a.split("=", 1)[1] for a in argv if a.startswith("--app="))
            send({"method": "Target.targetCreated", "params": {"targetInfo": {"targetId": "T1", "type": "page", "url": start}}})
            if mode == "gog":
                target("https://embed.gog.com/on_login_success?origin=client&code=workercode123", kind="service_worker", tid="W")
                target("https://evil.example/on_login_success?code=evilcode123")
                target("http://embed.gog.com/on_login_success?origin=client&code=httpcode1234")
                target("https://embed.gog.com/on_login_success?origin=client&code=x")
                target("https://embed.gog.com/on_login_success?origin=client&code=goodcode123")
            elif mode.startswith("epic"):
                target("https://www.epicgames.com/id/api/redirect?clientId=x&responseType=code")
            elif mode.startswith("xbox"):  # Microsoft's sign-in, look-alikes, then back on xbox.com
                target("https://login.live.com/oauth20_authorize.srf?redirect_uri=https://www.xbox.com/en-US/play")
                target("https://www.xbox.com.evil.example/en-US/play")
                target("https://play.xbox.com.evil.example/")
                target("http://www.xbox.com/en-US/play")
                target("https://www.xbox.com/en-US/play/games/x/9AAAAAAAAAA1")
                target("https://play.xbox.com/stream/9AAAAAAAAAA1/x")
                # xbox.com redirects its /play to play.xbox.com on the server (Air X, 2026-12-03)
                target("https://play.xbox.com/" if mode == "xbox-play" else "https://www.xbox.com/en-us/play")
            elif mode == "close":
                sys.exit(0)
            elif mode == "replace":  # another launcher declares its profile over ours, then the window closes
                open(decl, "w").write("/other/profile.yaml\n1\n")
                sys.exit(0)
        elif m["method"] == "Target.attachToTarget":
            send({"id": m["id"], "result": {"sessionId": "S1"}})
        elif m["method"] == "Target.setAutoAttach" and mode == "typing":
            # the phone page holds Cloudflare's frame, which holds a worker; a page attached is not held here
            held = {"S1": [("SF", "iframe", "https://challenges.cloudflare.com/x"), ("SP", "page", "https://login.gog.com/")],
                    "SF": [("SW", "worker", "https://challenges.cloudflare.com/w.js")]}.get(m.get("sessionId"), [])
            for sid, kind, url in held:
                send({"method": "Target.attachedToTarget", "sessionId": m.get("sessionId"),
                      "params": {"sessionId": sid, "waitingForDebugger": True,
                                 "targetInfo": {"targetId": sid, "type": kind, "url": url}}})
        elif m["method"].startswith("Input."):
            send({"id": m["id"], "sessionId": m.get("sessionId"), "result": {}})
            if mode == "type" and m["params"].get("key") == "Enter" and m["params"].get("type") == "keyUp":
                time.sleep(0.3)
                sys.exit(0)
        elif m["method"] == "Runtime.evaluate" and "innerWidth" in m.get("params", {}).get("expression", ""):
            send({"id": m["id"], "sessionId": "S1", "result": {"result": {"type": "object", "value": [1280, 720]}}})
        elif asks and mode == "type":  # one field keeps the focus until Enter is typed into it
            send({"id": m["id"], "sessionId": "S1", "result": {"result": {"type": "string", "value": "login.gog.com|0|username"}}})
        elif asks:
            field = fields.pop(0) if mode == "typing" and fields else ""
            send({"id": m["id"], "sessionId": "S1", "result": {"result": {"type": "string", "value": field}}})
            if mode == "typing" and not fields:
                time.sleep(0.3)
                sys.exit(0)
        elif m["method"] == "Runtime.evaluate":
            reads += 1
            code = os.environ.get("FAKE_EPIC_CODE", "0123456789abcdef0123456789abcdef")
            page = json.dumps({"redirectUrl": "x", "authorizationCode": code})
            if mode == "epic-error":  # the target went: an error, then the window closes
                send({"id": m["id"], "error": {"code": -32000, "message": "target closed"}})
                time.sleep(1.5)
                sys.exit(0)
            if mode == "epic-foreign":  # navigated elsewhere before the read: a page of another origin
                send({"id": m["id"], "sessionId": "S1", "result": {"result": {"type": "string", "value": json.dumps(
                    ["https://evil.example/id/api/redirect", page])}}})
                time.sleep(1.5)
                sys.exit(0)
            text = ["", json.dumps({"authorizationCode": None}), page][min(reads, 3) - 1]
            send({"id": m["id"], "sessionId": "S1", "result": {"result": {"type": "string", "value": json.dumps(
                ["https://www.epicgames.com/id/api/redirect?clientId=x&responseType=code", text])}}})
        elif m["method"] == "Browser.getVersion":
            send({"id": m["id"], "result": {"product": "Chrome/150.0.7871.46", "userAgent":
                  "Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36"}})
        elif m["method"] == "Browser.close" and mode != "stubborn":
            sys.exit(0)
''')
os.chmod(CHROMIUM, 0o755)


def chromium_log():
    try:
        return json.load(open(CHROME_LOG))
    except (FileNotFoundError, ValueError):
        return {}


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    try:  # a zombie of ours is gone as far as the player is concerned
        return open(f"/proc/{pid}/stat").read().split(")")[-1].split()[0] != "Z"
    except FileNotFoundError:
        return False


def sign_in(name, mode, env=None, stop=None, args=()):
    """`store <name> sign-in` with the fake Chromium in mode; (events, the process's exit status,
    stderr). stop(proc) runs once Chromium is open (the plugin's Cancel, a SIGTERM)."""
    if os.path.exists(CHROME_LOG):
        os.remove(CHROME_LOG)
    proc = subprocess.Popen([sys.executable, STORE, name, "sign-in", *args], env=dict(BASE_ENV, FAKE_CHROMIUM=mode, **(env or {})),
                            text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    events = []
    if stop:
        line = proc.stdout.readline()
        events.append(json.loads(line) if line else {})
        for _ in range(50):
            if chromium_log().get("methods"):
                break
            time.sleep(0.1)
        stop(proc)
    # stdin stays open (closing it is the Cancel) until the helper is done.
    timer = threading.Timer(60, proc.kill)
    timer.start()
    out, err = proc.stdout.read(), proc.stderr.read()
    proc.wait()
    timer.cancel()
    if not proc.stdin.closed:
        proc.stdin.close()
    try:
        events += [json.loads(l) for l in out.splitlines()]
    except ValueError:
        events.append({"not json": out})
    return events, proc.returncode, err


def kinds(events):
    return [e.get("state") or e.get("event") for e in events]


def wifi(answers, page, stop=None, mode="wait", env=None):
    """`store wifi sign-in` on a guest network whose web server answers page(path) = (status, headers, body) at
    /check, with nmcli saying answers in turn (the last one for good); (events, exit status, stderr, asked)."""
    asked = []

    class Net(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            asked.append(self.path)
            status, headers, body = page(self.path)
            self.send_response(status)
            for k, v in headers.items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body.encode())

        def log_message(self, *_a):
            pass

    net = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Net)
    threading.Thread(target=net.serve_forever, daemon=True).start()
    turns = os.path.join(T, "nm-answers")
    with open(turns, "w") as f:
        f.write("\n".join(answers) + "\n")
    nmcli = os.path.join(FAKE, "nmcli")
    with open(nmcli, "w") as f:
        f.write(f'''#!/bin/sh
[ "$*" = "networking connectivity check" ] || exit 9
head -1 {turns}; [ "$(wc -l < {turns})" -le 1 ] || sed -i 1d {turns}
''')
    os.chmod(nmcli, 0o755)
    try:
        return sign_in("wifi", mode, env=dict({"RETROFORGE_NMCLI": nmcli,
                       "RETROFORGE_WIFI_CHECK": f"http://127.0.0.1:{net.server_port}/check"}, **(env or {})), stop=stop) + (asked,)
    finally:
        net.shutdown()


CASE = "sign-in gog"
events, rc, err = sign_in("gog", "gog")
log = chromium_log()
ok(kinds(events) == ["open", "closed", "code", "signed_in"] and events[0].get("pid") == log.get("pid")
   and events[-1].get("account") == "gogtester", "Chromium opens, closes, then the code signs in as the account's name",
   str(events) + err[-300:])
ok(rc == 0, "exit 0", err[-300:])
argv = log.get("argv", [])
gog_url = "https://auth.gog.com/auth?client_id=46899977096215655&redirect_uri=https%3A%2F%2Fembed.gog.com%2Fon_login_success%3Forigin%3Dclient&response_type=code&layout=galaxy"
ok(f"--app={gog_url}" in argv, "on GOG's own sign-in page, in app mode", str(argv))
ok("--remote-debugging-pipe" in argv and not [a for a in argv if a.startswith("--remote-debugging-port")],
   "driven over the pipe, no port")
ok("--disable-blink-features=AutomationControlled" in argv, "not marked automation-controlled (Cloudflare, F2)")
ok("--force-device-scale-factor=1.5" in argv and "--start-fullscreen" in argv, "fullscreen, at the screen's scale (F3)")
ok(log.get("profile_mode") == 0o700 and not os.path.exists(log.get("profile", "/")), "its profile is private, and gone after",
   str(log.get("profile")))
ok(log.get("own_session") is True and log.get("methods", [])[-1:] == ["Browser.close"], "its own session, closed by us",
   str(log.get("methods")))
gog_codes = [c for c in calls() if c[0] == "gogdl" and "--code" in c]
ok([c[c.index("--code") + 1] for c in gog_codes][-1:] == ["goodcode123"] and len(gog_codes) == 1,
   "only the https embed.gog.com page's code is used (not a worker's, another host's, http, or a malformed one)",
   str(gog_codes))
ok(("/users.gog.com/users/u1", "Bearer tok") in SEEN, "the name comes from GOG's users API with the token")
ok(mode(os.path.join(CONF, "gog-auth.json")) == 0o600 and mode(os.path.join(CONF, "gog-account.json")) == 0o600,
   "the tokens and the account are the player's only")
r = store("gog", "status")
ok(json.loads(r.stdout) == {"ready": True, "signed_in": True, "account": "gogtester"}, "status", r.stdout)

CASE = "sign-in epic"
events, rc, err = sign_in("epic", "epic", env={"FAKE_EPIC_CODE": "ffffffffffffffffffffffffffffffff"})
ok(kinds(events) == ["open", "closed", "code", "error"] and "Logging in failed" in events[-1].get("message", "")
   and rc == 1 and err.strip().splitlines()[-1].startswith("store: "), "a code Epic refuses: an error, exit 1",
   str(events) + err[-300:])
reset_calls()
events, rc, err = sign_in("epic", "epic")
log = chromium_log()
epic_url = "https://www.epicgames.com/id/login?redirectUrl=" + urllib.parse.quote(EPIC_REDIRECT, safe="")
ok(kinds(events) == ["open", "closed", "code", "signed_in"] and events[-1].get("account") == "Tester" and rc == 0,
   "the code on Epic's redirect page signs in", str(events) + err[-300:])
ok(f"--app={epic_url}" in log.get("argv", []), "on Epic's sign-in, redirecting to legendary's client's code page",
   str(log.get("argv")))
ok(log.get("methods", []).count("Runtime.evaluate") == 3 and "Target.attachToTarget" in log.get("methods", []),
   "the page is read until its JSON has the code", str(log.get("methods")))
legend = [c for c in calls() if c[0] == "legendary"]
ok([c[1:3] for c in legend] == [["auth", "--delete"], ["auth", "--code"]],
   "an earlier sign-in is dropped first (legendary keeps it over a new code)", str(legend))
r = store("epic", "status")
ok(json.loads(r.stdout)["account"] == "Tester", "status reads the account without the network", r.stdout)
events, rc, err = sign_in("epic", "epic-foreign")
ok(kinds(events) == ["open", "closed"] and chromium_log().get("methods", []).count("Runtime.evaluate") == 1,
   "Epic's JSON on a page of another origin is not a code, and is not read again", str(events) + str(chromium_log().get("methods")))
events, rc, err = sign_in("epic", "epic-error")
ok(kinds(events) == ["open", "closed"] and chromium_log().get("methods", []).count("Runtime.evaluate") == 1,
   "an error answer stops the reading", str(chromium_log().get("methods")))

CASE = "sign-in keyboard and gamepad"
GAME_PROFILE = os.path.join(FAKE, "game_profile")
events, rc, err = sign_in("gog", "typing")
log = chromium_log()
ok([e.get("on") for e in events if e.get("event") == "typing"] == [True, True, False]
   and kinds(events)[:1] == ["open"] and kinds(events)[-1:] == ["closed"] and rc == 0,
   "a text field takes the focus, then another one, then none: typing on, on, off", str(events) + err[-300:])
ok("typing" in log.get("methods", []) and not {"Runtime.enable", "Page.addScriptToEvaluateOnNewDocument",
                                               "Runtime.addBinding"} & set(log.get("methods", [])),
   "the page is asked by evaluation alone: no Runtime domain, no binding, nothing injected", str(log.get("methods")))
ok("--enable-spatial-navigation" in log.get("argv", []), "spatial navigation: the D-pad's arrow keys move between fields")
ok("Emulation.setEmitTouchEventsForMouse" in log.get("methods", []),
   "each page makes touches of the mouse (gamescope's touches): a finger's drag scrolls it", str(log.get("methods")))
agents = [json.loads(x.split(" ", 1)[1]) for x in log.get("methods", []) if x.startswith("Emulation.setUserAgentOverride ")]
ua = agents[0] if agents else {}
ok(ua.get("userAgent") == "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) "
   "Chrome/150.0.0.0 Mobile Safari/537.36" and ua.get("userAgentMetadata", {}).get("mobile") is True
   and ua["userAgentMetadata"]["fullVersionList"][0] == {"brand": "Chromium", "version": "150.0.7871.46"},
   "each page is asked for as a phone's: an Android user agent and client hints of this Chromium's own version",
   str(agents))
methods = log.get("methods", [])
ok("Page.reload" in methods and methods.index("Page.reload") > methods.index("Emulation.setDeviceMetricsOverride"),
   "then reloaded once, so it is served as a phone's", str(methods))
# Cloudflare's check runs in a frame of its own: a desktop's under a phone's page, GOG's box failed to
# "Troubleshooting" (Air X, 2026-12-10). The page holds its frames and workers until they are phones too.
ok(methods.index("Target.setAutoAttach") < methods.index("Page.reload")
   and "Emulation.setUserAgentOverride@SF" in methods and "Emulation.setTouchEmulationEnabled@SF" in methods
   and methods.index("Emulation.setUserAgentOverride@SF") < methods.index("Runtime.runIfWaitingForDebugger@SF")
   and "Target.setAutoAttach@SF" in methods,
   "a frame the page starts is held, made a phone (user agent, touch), then let go; its own frames held in turn", str(methods))
ok(methods.index("Network.setUserAgentOverride@SW") < methods.index("Runtime.runIfWaitingForDebugger@SW")
   and "Emulation.setUserAgentOverride@SW" not in methods,
   "a worker the same, through Network (it has no Emulation)", str(methods))
ok(not any(x.endswith("@SP") for x in methods), "a page among them is left to its own attach", str(methods))
ua_frame = [json.loads(x.split(" ", 1)[1]) for x in methods if x.startswith("Emulation.setUserAgentOverride ")]
ok(len(ua_frame) == 2 and ua_frame[0] == ua_frame[1], "the frame's user agent is the page's", str(ua_frame))
decl = (log.get("declared") or "").split("\n")
ok(decl[:1] == [os.path.join(PINS, "signin-gamepad.yaml")] and decl[1:2] and decl[1].isdigit()
   and int(decl[1]) != log.get("pid"), "the sign-in's gamepad profile is declared to OGUI while the window is up, as the helper's",
   str(decl))
ok(not os.path.exists(GAME_PROFILE), "and withdrawn after")
# The on-screen keyboard types into the plugin, not into an X11 window (OGUI's X11 path finds no
# InputPlumber keyboard after a fresh boot): the plugin says each edit on the helper's stdin, and the
# helper types it into the focused field over the pipe. Lines before a field has the focus, broken
# lines and unknown ones are dropped.
def type_in(proc):
    proc.stdin.write("not json\n" + json.dumps({"type": "text", "delete": 0, "insert": "early"}) + "\n")
    proc.stdin.flush()
    while True:
        line = proc.stdout.readline()
        if not line or json.loads(line).get("event") == "typing":
            break
    for cmd in ({"type": "text", "delete": 0, "insert": "ab"}, {"type": "text", "delete": 1, "insert": "c\u00e9"},
                {"type": "bogus"}, {"type": "tap", "x": 0.5, "y": 0.25}, {"type": "tap", "x": 1.5, "y": 0.5}):
        proc.stdin.write(json.dumps(cmd) + "\n")
    proc.stdin.flush()
    time.sleep(0.5)  # the click follows the page's answer about its size; the fake stops reading at Enter
    proc.stdin.write(json.dumps({"type": "key", "key": "Enter"}) + "\n")
    proc.stdin.flush()
events, rc, err = sign_in("gog", "type", stop=type_in)
typed = [x for x in chromium_log().get("methods", []) if x.startswith("Input.") and " " in x]
clicks = [x for x in typed if x.startswith("Input.dispatchMouseEvent")]
typed = [x for x in typed if not x.startswith("Input.dispatchMouseEvent")]
mouse = lambda t, **kw: "Input.dispatchMouseEvent " + json.dumps(dict({"type": t, "x": 640, "y": 180}, **kw), sort_keys=True)
ok(clicks == [mouse("mouseMoved"), mouse("mousePressed", button="left", clickCount=1),
              mouse("mouseReleased", button="left", clickCount=1)],
   "a tap on the page above the keyboard clicks it there (a quarter down the middle of 1280x720: 640,180); "
   "a tap off the screen is dropped", str(clicks))
key = lambda t, k, code, **kw: "Input.dispatchKeyEvent " + json.dumps(dict(
    {"type": t, "key": k, "code": k, "windowsVirtualKeyCode": code, "nativeVirtualKeyCode": code}, **kw), sort_keys=True)
ok(typed == ['Input.insertText {"text": "ab"}', key("rawKeyDown", "Backspace", 8), key("keyUp", "Backspace", 8),
             'Input.insertText {"text": "c\\u00e9"}', key("rawKeyDown", "Enter", 13), key("char", "Enter", 13, text="\r"),
             key("keyUp", "Enter", 13)],
   "the keyboard's edits are typed into the focused field: text, a backspace per deleted character, Enter",
   str(typed) + err[-300:])
events, rc, err = sign_in("gog", "replace")
ok(os.path.exists(GAME_PROFILE) and open(GAME_PROFILE).read() == "/other/profile.yaml\n1\n",
   "a declaration another launcher made over ours since is not withdrawn by us")
if os.path.exists(GAME_PROFILE):
    os.remove(GAME_PROFILE)
events, rc, err = sign_in("gog", "gog")
ok(not [e for e in events if e.get("event") == "typing"], "no field ever focused: no typing event", str(events))
profile = open(os.path.join(ROOT, "rootfs/overlay/usr/share/retroforge/stores/signin-gamepad.yaml")).read()
rows = {b: re.search(rf"button: {b}\n\s+target_events:\n\s+- (\w+: \w+)", profile) for b in
        ["DPadUp", "DPadDown", "DPadLeft", "DPadRight", "South", "East", "West", "North"]}
ok({b: m.group(1) if m else None for b, m in rows.items()} == {
    "DPadUp": "keyboard: KeyUp", "DPadDown": "keyboard: KeyDown", "DPadLeft": "keyboard: KeyLeft",
    "DPadRight": "keyboard: KeyRight", "South": "keyboard: KeyEnter", "East": "keyboard: KeyEsc",
    "West": "keyboard: KeySpace", "North": "dbus: ui_osk"},
   "the pad: D-pad = arrow keys, A Enter, B Escape, Y Space, X the keyboard", str(rows))
ok(re.search(r"button: Guide\n\s+target_events:\n\s+- layer:\n\s+name: guide\n\s+on_deactivation:\n"
             r"\s+only_when_unused: true\n\s+emit_events:\n\s+- dbus: ui_guide", profile)
   and profile.count("dbus: ui_quick") == 2 and profile.count("dbus: ui_osk") == 2
   and re.search(r"button: QuickAccess\n\s+target_events:\n\s+- dbus: ui_quick", profile),
   "Guide keeps OGUI's menu, Guide+A and the quick bar button its quick bar and Guide+X its keyboard")

CASE = "sign-in ends"
events, rc, err = sign_in("gog", "close")
ok(kinds(events) == ["open", "closed"] and rc == 0, "the player closing the window: no sign-in, exit 0", str(events) + err[-300:])
events, rc, err = sign_in("gog", "hang", stop=lambda p: p.stdin.close())
log = chromium_log()
ok(kinds(events) == ["open", "closed"] and rc == 0 and log.get("methods", [])[-1:] == ["Browser.close"],
   "closing stdin (the plugin's Cancel) closes the window", str(events) + err[-300:])
ok(not os.path.exists(log.get("profile", "/")), "its profile is gone")
events, rc, err = sign_in("gog", "stubborn", stop=lambda p: p.stdin.close())
log = chromium_log()
ok(kinds(events) == ["open", "closed"] and not alive(log.get("pid", 0)) and not alive(log.get("child") or 0),
   "a Chromium that does not close is killed, with what it started", str(log))
events, rc, err = sign_in("gog", "hang", stop=lambda p: p.send_signal(signal.SIGTERM))
log = chromium_log()
ok(kinds(events) == ["open", "closed"] and not alive(log.get("pid", 0)) and not os.path.exists(log.get("profile", "/")),
   "SIGTERM closes the window and deletes the profile first", str(events) + err[-300:])
events, rc, err = sign_in("gog", "stubborn", stop=lambda p: (p.send_signal(signal.SIGTERM), time.sleep(0.3),
                                                                p.send_signal(signal.SIGTERM), p.send_signal(signal.SIGHUP)))
log = chromium_log()
ok(kinds(events) == ["open", "closed"] and not alive(log.get("pid", 0)) and not alive(log.get("child") or 0)
   and not os.path.exists(log.get("profile", "/")), "more signals while it closes do not cut the cleanup short",
   str(events) + err[-300:])
events, rc, err = sign_in("gog", "close", args=("--display", ":7"))
ok(rc == 0 and chromium_log().get("display") == ":7", "--display puts the window on that X display (OGUI's game one)",
   str(chromium_log().get("display")) + err[-200:])
r = store("gog", "sign-in", "--display", "evil:0")
ok(r.returncode == 2 and chromium_log().get("display") == ":7", "a display that is not :N is a bad invocation", r.stderr)
r = store("gog", "sign-in", env={"RETROFORGE_STORE_SCALE": "nan"})
ok(r.returncode == 1 and "not a scale" in r.stderr, "a scale that is not one is refused", r.stderr)
events, rc, err = sign_in("gog", "gog", env={"RETROFORGE_STORE_CHROMIUM": os.path.join(FAKE, "missing")})
ok(rc == 1 and "could not open Chromium" in err and events == [], "a Chromium that cannot start: exit 1", err[-300:])
r = store("gog", "sign-in", unset=["RETROFORGE_STORE_TOOL_GOGDL"])
ok(r.returncode == 3, "the store's tool not set up: exit 3", r.stderr)


CASE = "games gog"
r = store("gog", "games")
games = json.loads(r.stdout or "[]")
ok(r.returncode == 0 and [g["id"] for g in games] == ["1"], "owned Windows games only (no DLC, no Linux-only, no other platform)", r.stdout + r.stderr)
ok(games and games[0]["title"] == "Game One" and games[0]["art"].get("portrait") == "https://images.gog.com/v1_glx_vertical_cover.jpg"
   and "logo" not in games[0]["art"] and games[0]["installed"] is False,
   "title, art sized by GOG's suffixes, no logo (GOG's is the key art), not installed", str(games))
r = store("gog", "games", env={"RETROFORGE_STORE_API": "http://127.0.0.1:9"})
ok(r.returncode == 0 and [g["id"] for g in json.loads(r.stdout or "[]")] == ["1"] and "as last listed" in r.stderr,
   "offline: the library as last listed", r.stderr)

CASE = "games epic"
r = store("epic", "games")
games = {g["id"]: g for g in json.loads(r.stdout or "[]")}
ok(set(games) == {"Fortnite2", "Plain"} and games["Fortnite2"]["art"] == {
   "portrait": "https://cdn.epic/tall.jpg?w=360&resize=1&quality=medium",
   "landscape": "https://cdn.epic/wide.jpg?w=800&resize=1&quality=medium",
   "hero": "https://cdn.epic/wide.jpg?w=1600&resize=1&quality=medium"}, "games and their art, resized by Epic's CDN", r.stdout + r.stderr)
ok("Extras" not in games and "Asset" not in games,
   "a game's digital extras and an item that is not a game are not listed", str(sorted(games)))
kept = os.path.join(DATA, "epic-library.json")
ok(open(kept).read() == r.stdout.strip(), "the list as printed is kept: OGUI shows it at its next start (library_store.gd)")
r = store("epic", "games", env={"XDG_CONFIG_HOME": os.path.join(T, "nobody")})
ok(r.returncode == 3, "not signed in: exit 3", r.stderr)
ok(not os.path.exists(kept), "not signed in: the kept list goes, no game of that account shows at the next start")
store("epic", "games")

CASE = "art"
CACHE = os.path.join(T, "cache")
art_env = {"XDG_CACHE_HOME": CACHE}


def cached(store_name, gid, url):
    return os.path.join(CACHE, "retroforge", "store-art", store_name, gid, "portrait-" + hashlib.sha1(url.encode()).hexdigest()[:12])


store("gog", "games", env=art_env)
store("epic", "games", env=art_env)
r1, r2 = store("gog", "art", env=art_env), store("epic", "art", env=art_env)
gog_cover = cached("gog", "1", "https://images.gog.com/v1_glx_vertical_cover.jpg")
epic_cover = cached("epic", "Fortnite2", "https://cdn.epic/tall.jpg?w=360&resize=1&quality=medium")
ok(r1.returncode == 0 and os.path.isfile(gog_cover) and open(gog_cover, "rb").read() == b"\xff\xd8\xff gog cover",
   "the listed games' covers, where the cards look for them (library_store.gd: <key>-<url sha1>)", r1.stderr)
ok(r2.returncode == 0 and os.path.isfile(epic_cover) and "1 fetched" in r2.stderr, "epic too; a game with no cover is skipped", r2.stderr)
before = len(SEEN)
r = store("gog", "art", env=art_env)
ok(r.returncode == 0 and len(SEEN) == before and r.stderr == "", "a cached cover is not fetched again", r.stderr)
# Epic's CDN names some covers with spaces (GTA V: ".../Portrait Store Banner-1200x1600-....jpg"):
# http.client refuses a request line with a space, so they "failed" on every library load (issue #31).
SPACED = "https://cdn.epic/Portrait Store Banner-1200x1600.jpg?w=360&resize=1&quality=medium"
ROUTES["/cdn.epic/Portrait%20Store%20Banner-1200x1600.jpg?w=360&resize=1&quality=medium"] = b"\xff\xd8\xff spaced"
lib = os.path.join(DATA, "epic-library.json")
listed = json.load(open(lib))
json.dump(listed + [{"id": "Spaced", "title": "Spaced", "art": {"portrait": SPACED}}], open(lib, "w"))
r = store("epic", "art", env=art_env)
spaced = cached("epic", "Spaced", SPACED)
ok(r.returncode == 0 and os.path.isfile(spaced) and open(spaced, "rb").read() == b"\xff\xd8\xff spaced" and "1 fetched" in r.stderr,
   "a cover whose URL has spaces is fetched (percent-encoded), cached under the URL as listed", r.stderr)
json.dump(listed, open(lib, "w"))
ROUTES["/images.gog.com/v1_glx_vertical_cover.jpg"] = None
os.remove(gog_cover)
store("gog", "art", env=art_env)
ok(os.path.isfile(gog_cover + ".missing"), "one the store does not have is marked missing (not asked again for a day)")


# ---- install -------------------------------------------------------------------------------------
def compat_calls():
    try:
        return open(COMPAT_LOG).read().splitlines()
    except FileNotFoundError:
        return []


def percents(out):
    return [int(line[:-1]) for line in out.split() if line.endswith("%")]


CASE = "install epic"
r = store("epic", "install", "Fortnite2")
p = percents(r.stdout)
ok(r.returncode == 0 and p == sorted(p) and p[-1] == 100 and all(x <= 90 for x in p[:-1]), "N% as it goes, 100% once ready", r.stdout + r.stderr)
inst = [c for c in calls() if c[0] == "legendary" and "install" in c]
ok(inst and "--skip-dlcs" in inst[-1] and "--skip-sdl" in inst[-1] and inst[-1][inst[-1].index("--max-shared-memory") + 1] == "512",
   "no DLC, no prompts, 512 MiB of shared memory", str(inst[-1:]))
ok(os.path.isfile(os.path.join(DATA, "umu-database.csv")) and [s[0] for s in SEEN].count(UMU_ROUTE) == 1,
   "the umu-database is cached, for a first launch offline")
r = store("epic", "games")
ok({g["id"]: g["installed"] for g in json.loads(r.stdout)}["Fortnite2"] is True, "installed in the library")
open(COMPAT_LOG, "w").close()
store("epic", "install", "Fortnite4")
ok(compat_calls() == ["install --wait"], "an install brings Proton to its newest release", str(compat_calls()))

CASE = "install, the first one downloads Proton"
COMPAT_SLOW = script("compat-tools-slow", f"""
import time
prog = os.path.join(os.environ["XDG_DATA_HOME"], "retroforge", "steam-compat-tools.progress")
os.makedirs(os.path.dirname(prog), exist_ok=True)
for v in ("40", "unpacking"):
    open(prog, "w").write(v + "\\n")
    time.sleep(1.4)
os.unlink(prog)
print({PROTON!r})
""")
r = store("epic", "install", "Fortnite3", env={"RETROFORGE_STEAM_COMPAT_TOOLS": COMPAT_SLOW})
p = percents(r.stdout)
ok(r.returncode == 0 and p == sorted(p) and p[-1] == 100 and any(85 < x < 99 for x in p),
   "Proton's download moves the bar between the runtime's end (85%) and 99%", r.stdout + r.stderr)
CASE = "install epic"
r = store("epic", "install", "broken")
ok(r.returncode == 1 and "Installation failed" in (r.stderr.splitlines() or [""])[-1], "legendary's logged failure fails the install (it exits 0)", r.stderr)
reset_calls()
r = store("epic", "install", "Crashy", env={"FAKE_INSTALL_CRASH": os.path.join(T, "crashed-once")})
ok(r.returncode == 0 and "trying again (2/3)" in r.stderr and len([c for c in calls() if c[0] == "legendary" and "install" in c]) == 2,
   "an install that crashes once (a network stall) is tried again, and installs", r.stderr)
store("epic", "uninstall", "Crashy")
r = store("epic", "install", "Crashy2", env={"FAKE_INSTALL_CRASH": "always"})
ok(r.returncode == 1 and "Read timed out" in (r.stderr.splitlines() or [""])[-1],
   "one that keeps crashing fails with the traceback's last line, not just an exit status", r.stderr[-300:])
reset_calls()
proc = subprocess.Popen([sys.executable, STORE, "epic", "install", "Slow"], env=dict(BASE_ENV, FAKE_INSTALL_SLOW="1"),
                        text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
proc.stdout.readline()  # its first N%: the download is under way
proc.terminate()
out, err = proc.communicate(timeout=60)
ok(proc.returncode != 0 and "trying again" not in err and len([c for c in calls() if c[0] == "legendary" and "install" in c]) == 1,
   "a cancelled install is not tried again", err[-300:])

CASE = "no room (epic)"
# A game that does not fit is refused before its download, with the figures, and not tried again. 2 GB stay
# free after an install, 256 MB after an update.
GB, MB = 10**9, 10**6


def said(r):
    return (r.stderr.splitlines() or [""])[-1]


def tool_runs(tool, verb):
    return [c for c in calls() if c[0] == tool and verb in c]


def room(size, free, **env):
    return dict({"FAKE_EPIC_SIZE": str(size), "FAKE_GOG_SIZE": str(size), "RETROFORGE_STORE_FREE": str(free)}, **env)


reset_calls()
r = store("epic", "install", "Big", env=room(120 * GB + 400 * MB, 31 * GB + 800 * MB))
ok(r.returncode == 1 and said(r) == "store: not enough space: it needs 120.4 GB plus 2 GB kept free for saves, and 31.8 GB is free",
   "120 GB on a card with 32 GB free: how much it needs and how much is free", r.stderr)
ok(not tool_runs("legendary", "install") and "trying again" not in r.stderr and not os.path.exists(os.path.join(DATA, "games", "epic", "Big")),
   "nothing downloaded, no folder left, not tried again", str(calls()) + r.stderr)
r = store("epic", "install", "Big", env=room(30 * GB + 1, 32 * GB))
ok(r.returncode == 1 and not tool_runs("legendary", "install"), "one byte too many for the 2 GB to stay free: refused", r.stderr)
r = store("epic", "install", "Big", env=room(30 * GB, 32 * GB))
ok(r.returncode == 0 and len(tool_runs("legendary", "install")) == 1, "just fitting: installed", r.stderr)
store("epic", "uninstall", "Big")
big = os.path.join(DATA, "games", "epic", "Big Game")  # where legendary puts it: its FolderName
os.makedirs(os.path.join(CONF, "legendary", "metadata"), exist_ok=True)
json.dump({"metadata": {"customAttributes": {"FolderName": {"type": "STRING", "value": "Big Game"}}}},
          open(os.path.join(CONF, "legendary", "metadata", "Big.json"), "w"))
os.makedirs(os.path.join(big, "Data"))
with open(os.path.join(big, "Data", "a.pak"), "wb") as f:  # 4 MiB of it written, its length 100 MiB
    f.write(b"x" * (4 << 20))
    f.flush()
    os.fsync(f.fileno())
    f.truncate(100 << 20)
reset_calls()
r = store("epic", "install", "Big", env=room(10 << 20, 2 * GB + (5 << 20)))
ok(r.returncode == 1 and "it needs 6 MB plus 2 GB" in said(r) and not tool_runs("legendary", "install"),
   "resumed: what is on disk is not counted again, by its blocks and not its length", r.stderr)
r = store("epic", "install", "Big", env=room(10 << 20, 2 * GB + (7 << 20)))
ok(r.returncode == 0, "resumed, with room for the rest only: installed", r.stderr)
store("epic", "uninstall", "Big")
store("epic", "install", "Upd")
reset_calls()
r = store("epic", "update", "Upd", env=room(GB, GB + 255 * MB))
ok(r.returncode == 1 and "it needs 1 GB plus 256 MB kept free for saves, and 1.3 GB is free" in said(r) and not tool_runs("legendary", "install")
   and "version" not in json.load(open(os.path.join(CONF, "legendary", "installed.json")))["Upd"],
   "an update that does not fit: refused, the game installed as it was", r.stderr)
r = store("epic", "update", "Upd", env=room(GB, GB + 256 * MB))
ok(r.returncode == 0 and len(tool_runs("legendary", "--update-only")) == 1, "an update leaves 256 MB, not 2 GB", r.stderr)
store("epic", "uninstall", "Upd")
reset_calls()
r = store("epic", "install", "Own", env={"FAKE_TOOL_NO_SPACE": "1"})
ok(r.returncode == 1 and said(r) == "store: not enough space: it needs 66 GB, and 32 GB is free" and len(tool_runs("legendary", "install")) == 1,
   "legendary's own refusal (on its stdout) is the reason, and is not tried again", r.stderr)
ok("its size is not known" in r.stderr, "no size from legendary: said, and left to its own check", r.stderr)
# A download in another process (the update run) keeps its space.
ROOM_RUN = os.path.join(T, "room-run")
NOTES = os.path.join(ROOM_RUN, "retroforge", "downloading")
os.makedirs(NOTES)
other = subprocess.Popen(["sleep", "60"])
open(os.path.join(NOTES, f"{other.pid}-steam"), "w").write(str(10 * GB))
r = store("epic", "install", "Big", env=room(21 * GB, 32 * GB, XDG_RUNTIME_DIR=ROOM_RUN))
ok(r.returncode == 1 and "it needs 21 GB, 10 GB for the download already running plus 2 GB kept free" in said(r),
   "what a running download still has to write counts", r.stderr)
other.kill()
other.wait()
r = store("epic", "install", "Big", env=room(21 * GB, 32 * GB, XDG_RUNTIME_DIR=ROOM_RUN))
ok(r.returncode == 0, "one that was killed no longer does", r.stderr)
store("epic", "uninstall", "Big")
for name in os.listdir(NOTES):
    os.remove(os.path.join(NOTES, name))
proc = subprocess.Popen([sys.executable, STORE, "epic", "install", "Slow"], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                        env=dict(BASE_ENV, FAKE_INSTALL_SLOW="1", **room(10 * GB, 32 * GB, XDG_RUNTIME_DIR=ROOM_RUN)))
proc.stdout.readline()  # 5% of the game
notes = {n: open(os.path.join(NOTES, n)).read() for n in os.listdir(NOTES)}
proc.terminate()
proc.communicate(timeout=60)
ok(notes == {f"{proc.pid}-epic": str(95 * GB // 10)} and os.listdir(NOTES) == [],
   "a download says what it still has to write while it runs, and nothing after", str(notes) + str(os.listdir(NOTES)))

CASE = "no room (gog)"
reset_calls()
r = store("gog", "install", "8", env=room(60 * GB - 3 * MB, 32 * GB))
ok(r.returncode == 1 and said(r) == "store: not enough space: it needs 60 GB plus 2 GB kept free for saves, and 32 GB is free"
   and not tool_runs("gogdl", "download") and not os.path.exists(os.path.join(DATA, "games", "gog", "Game 8")),
   "a Windows build: every language's files and the English ones counted, nothing downloaded", r.stderr)
r = store("gog", "install", "8", env={"FAKE_TOOL_NO_SPACE": "1", "RETROFORGE_STORE_FREE": str(32 * GB)})
ok(r.returncode == 1 and said(r) == "store: not enough space: it does not fit in the 32 GB that is free" and len(tool_runs("gogdl", "download")) == 1,
   "gogdl's own refusal (on its stdout, exit 2) is the reason, and is not tried again", r.stderr)

CASE = "install gog"
r = store("gog", "install", "1")
rec = json.load(open(os.path.join(DATA, "gog-installed.json")))
ok(r.returncode == 0 and percents(r.stdout)[-1] == 100 and rec["1"]["path"].endswith("games/gog/Game One"),
   "installed and recorded (gogdl keeps no record)", r.stdout + r.stderr)
ok(json.loads(store("gog", "games").stdout)[0]["installed"] is True, "installed in the library")

CASE = "runtime"
r = store("gog", "install", "1", unset=["RETROFORGE_STORE_RUNTIME"])
ours = os.path.join(DATA, "runtime", "SteamLinuxRuntime_4-arm64", "_v2-entry-point")
ok(r.returncode == 0 and os.path.isfile(ours) and open(os.path.join(DATA, "runtime", ".version")).read().strip() == "4.0.1",
   "without Steam's, the runtime's channel is downloaded and checked", r.stderr)
steam_rt = os.path.join(HOME, "steam", "steamapps", "common", "SteamLinuxRuntime_4-arm64")
os.makedirs(steam_rt)
open(os.path.join(steam_rt, "_v2-entry-point"), "w").close()
reset_calls()
store("gog", "launch", "1", env={"RETROFORGE_STEAM_ROOT": os.path.join(HOME, "steam")}, unset=["RETROFORGE_STORE_RUNTIME"])
run = game_run(calls())
ok(run and run[1] == os.path.join(steam_rt, "_v2-entry-point"), "Steam's runtime when it has one", str(run))
shutil.rmtree(steam_rt)

# Valve's channel folder half moved on: a newer build's tarball under the old build's SHA256SUMS.
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w:xz") as tar:
    for name, body, perm in (("_v2-entry-point", b"#!/bin/sh\nexit 0\n", 0o755),
                             ("VERSIONS.txt", b"#Name\tVersion\ndepot\t4.0.2\t\t\t# Overall version number\n", 0o644)):
        info = tarfile.TarInfo(f"SteamLinuxRuntime_4-arm64/{name}")
        info.size, info.mode = len(body), perm
        tar.addfile(info, io.BytesIO(body))
RT2 = buf.getvalue()
ROUTES["/repo.steampowered.com/rt/SteamLinuxRuntime_4-arm64.tar.xz"] = RT2
ROUTES["/repo.steampowered.com/rt/VERSION.txt"] = b"4.0.1b\n"
ROUTES["/repo.steampowered.com/4.0.2/SHA256SUMS"] = (hashlib.sha256(RT2).hexdigest() + " *SteamLinuxRuntime_4-arm64.tar.xz\n").encode()
r = store("gog", "install", "1", unset=["RETROFORGE_STORE_RUNTIME"])
ok(r.returncode == 0 and os.path.isfile(os.path.join(DATA, "runtime", "SteamLinuxRuntime_4-arm64", "VERSIONS.txt"))
   and "is build 4.0.2" in r.stderr,
   "a channel tarball newer than its SHA256SUMS: checked against its build's own sums, and set up", r.stderr[-400:])
ROUTES["/repo.steampowered.com/rt/VERSION.txt"] = b"4.0.1c\n"
ROUTES["/repo.steampowered.com/4.0.2/SHA256SUMS"] = ("0" * 64 + " *SteamLinuxRuntime_4-arm64.tar.xz\n").encode()
r = store("gog", "install", "1", unset=["RETROFORGE_STORE_RUNTIME"])
ok(r.returncode != 0 and "sha256 mismatch" in r.stderr
   and os.path.isfile(os.path.join(DATA, "runtime", "SteamLinuxRuntime_4-arm64", "VERSIONS.txt")),
   "and its build's sums not matching either: refused, the runtime set up before kept", r.stderr[-400:])
ROUTES["/repo.steampowered.com/rt/SteamLinuxRuntime_4-arm64.tar.xz"] = RT
ROUTES["/repo.steampowered.com/rt/VERSION.txt"] = b"4.0.1\n"

# ---- launch --------------------------------------------------------------------------------------
CASE = "launch gog"
shutil.rmtree(os.path.join(DATA, "prefixes"), ignore_errors=True)
for f in ("gog-saves.json", "notices-gog"):
    if os.path.exists(os.path.join(DATA, f)):
        os.remove(os.path.join(DATA, f))
reset_calls()
OOMS = os.path.join(FAKE, "oom")
if os.path.exists(OOMS):
    os.remove(OOMS)
CORE = resource.getrlimit(resource.RLIMIT_CORE)
resource.setrlimit(resource.RLIMIT_CORE, (CORE[1], CORE[1]))  # the session's limit up, so 0 is the store's
r = store("gog", "launch", "1", env={"FAKE_GAME_RC": "7"})
resource.setrlimit(resource.RLIMIT_CORE, CORE)
cs = calls()
ooms = [json.loads(line) for line in open(OOMS)] if os.path.exists(OOMS) else []
ok(ooms and all(o[3] == [0, 0] for o in ooms), "the prefix's set-up and the game leave no core file (RLIMIT_CORE 0)", str(ooms))
ok([o[:2] for o in ooms] == [["boot", "900"], ["game", "900"]],
   "the prefix's set-up and the game start at oom_score_adj 900, the OOM killer's first choice", str(ooms))
session = open("/proc/self/oom_score_adj").read().strip()
ok(ooms and all(o[2] == session for o in ooms), "the store keeps the session's, to upload the saves after the game",
   f"session {session}: {ooms}")
order = []
for c in cs:
    if c[0] == "runner":
        order.append("boot" if "wineboot" in c else "game")
    elif c[0] == "gogdl" and "save-sync" in c:
        order.append("sync " + ("down" if "--skip-upload" in c else "up"))
ok(r.returncode == 7, "the game's exit status", r.stderr)
ok(order == ["boot", "sync down", "game", "sync up"], "prefix set up, saves down, the game, saves up", str(order))
boot = next((c for c in cs if c[0] == "runner" and "wineboot" in c), None)
ok(boot and boot[-8].get("UMU_ID") == "umu-default" and boot[-8].get("PROTONFIXES_DISABLE") == "1",
   "the prefix's set-up names an umu id (else Proton's steam.exe asserts on our empty Steam client), no fixes",
   str(boot[-8] if boot else None))
syncs = [c for c in cs if c[0] == "gogdl" and "save-sync" in c]
pfx_saves = os.path.join(DATA, "prefixes", "gog-1", "pfx", "drive_c", "users", "steamuser", "AppData", "Local", "Game One", "Saves")
ok(syncs and syncs[0][syncs[0].index("save-sync") + 1] == pfx_saves, "the save folder inside the prefix", str(syncs[:1]))
run = game_run(cs)
i = run.index("waitforexitandrun")
gamedir = os.path.join(DATA, "games", "gog", "Game One")
ok(run[1:4] == [os.path.join(RUNTIME, "_v2-entry-point"), "--verb=waitforexitandrun", "--"] and run[4] == os.path.join(PROTON, "proton")
   and run[i + 1] == os.path.join(gamedir, "BIN", "game.exe") and run[i + 2:i + 4] == ["-a", "two words"],
   "Proton in the runtime, the primary task's program (case-insensitive) and arguments", str(run))
ok(run[-4:] == [os.path.join(gamedir, "BIN"), os.path.join(DATA, "prefixes", "gog-1"), os.path.join(DATA, "steam-client"),
                f"{PROTON}:{RUNTIME}"], "its folder, prefix, empty client folder, tools", str(run[-4:]))
ok(run[-6:-4] == [gamedir, os.path.join(DATA, "games", "gog")],
   "the install folder is the game's, its library the store's (drive S: has room above the program: GRIP)", str(run[-6:-4]))
ok(json.load(open(os.path.join(DATA, "gog-saves.json"))) == {"1.saves": "1700000000.5"}, "the sync time is kept per location")
ok(run[-7] == "1", "x86 memory ordering (FEX TSO) on by default", str(run[-7:]))
choices = os.path.join(HOME, ".config", "retroforge", "store-games.json")
json.dump({"gog-1": {"tso": "off"}}, open(choices, "w"))
reset_calls()
store("gog", "launch", "1")
ok(game_run(calls())[-7] == "0", "off when the player turned it off for the game", str(game_run(calls())[-7:]))
reset_calls()
store("gog", "launch", "1", env={"ENABLE_MESA_VRAM_REPORT_LIMIT": "1", "VK_VRAM_REPORT_LIMIT_HEAP_SIZE": "512",
                                 "VK_VRAM_REPORT_LIMIT_DEVICE_ID": "0x5143:0x06010000"})
vram = open(os.path.join(os.path.dirname(CALLS), "vram")).read()
ok(game_run(calls()) and sorted(vram.split()) == ["ENABLE_MESA_VRAM_REPORT_LIMIT", "VK_VRAM_REPORT_LIMIT_DEVICE_ID",
                                                  "VK_VRAM_REPORT_LIMIT_HEAP_SIZE"],
   "with the shell's VRAM report limit, as Steam's games (mesa patch 0025)", repr(vram))
valve = os.path.join(HOME, "no-steam", "steamapps", "common", "Proton Experimental (ARM64)")
os.makedirs(valve)
open(os.path.join(valve, "proton"), "w").close()
json.dump({"gog-1": {"proton": "Proton Experimental (ARM64)"}}, open(choices, "w"))
reset_calls()
store("gog", "launch", "1")
run = game_run(calls())
ok(run[4] == os.path.join(valve, "proton") and run[-1] == f"{valve}:{RUNTIME}", "the Proton the player chose for the game", str(run[4:5]))
json.dump({"gog-1": {"proton": "../../etc"}}, open(choices, "w"))
reset_calls()
r = store("gog", "launch", "1")
ok(game_run(calls())[4] == os.path.join(PROTON, "proton") and "no Proton" in r.stderr, "one that is not there: the default", r.stderr)
os.remove(choices)
reset_calls()
store("gog", "launch", "1")
ok(not [c for c in calls() if c[0] == "runner" and "wineboot" in c], "the prefix is set up once")

CCONF = os.path.join(HOME, ".config", "retroforge", "game-core-dumps.conf")  # Settings > Developer > Game crash dumps
with open(CCONF, "w") as f:
    f.write("GAME_CORE_DUMPS=on\n")
os.remove(OOMS)
reset_calls()
resource.setrlimit(resource.RLIMIT_CORE, (CORE[1], CORE[1]))
store("gog", "launch", "1")
resource.setrlimit(resource.RLIMIT_CORE, CORE)
os.remove(CCONF)
cores = [json.loads(line)[3] for line in open(OOMS)] if os.path.exists(OOMS) else []
ok(cores and all(c == [CORE[1], CORE[1]] for c in cores), "Game crash dumps on: the game keeps the session's core limit", str(cores))

CASE = "launch, Proton as installed"
open(COMPAT_LOG, "w").close()
reset_calls()
store("gog", "launch", "1")
ok(compat_calls() == ["status"] and game_run(calls())[4] == os.path.join(PROTON, "proton"),
   "the installed one: no update check, no download before the game", str(compat_calls()))
open(COMPAT_LOG, "w").close()
reset_calls()
store("gog", "launch", "1", env={"FAKE_NO_PROTON": "1"})
ok(compat_calls() == ["status", "install --wait"] and game_run(calls())[4] == os.path.join(PROTON, "proton"),
   "none installed: installed first", str(compat_calls()))
open(COMPAT_LOG, "w").close()
reset_calls()
store("gog", "launch", "1", env={"FAKE_NO_PROTON": "1", "FAKE_MOVED": "1"})
ok(compat_calls() == ["status"] and game_run(calls())[4] == os.path.join(PROTON, "proton"),
   "only another device's on the card: the game runs with it, no download before it", str(compat_calls()))
open(COMPAT_LOG, "w").close()
reset_calls()
store("gog", "launch", "1", env={"RETROFORGE_STEAM_COMPAT_TOOLS": script("compat-tools-old", f"""
print(json.dumps({{"installed": "x"}}) if sys.argv[1:] == ["status"] else {PROTON!r})
""")})
ok(game_run(calls())[4] == os.path.join(PROTON, "proton"), "a status without the folder: install finds it")

CASE = "game settings"
def game(*args, env=None):
    r = store("gog", "game", "1", *args, env=env)
    try:
        return r, json.loads(r.stdout)
    except ValueError:
        return r, None
if os.path.exists(choices):
    os.remove(choices)
r, g = game()
ok(r.returncode == 0 and g and set(g["settings"].values()) == {"default"} and g["apis"] == [] and g["online"] is False,
   "every choice at its default, no graphics API for a game whose engine it does not know, no Online for GOG", r.stdout + r.stderr)
ok(g and g["default_proton_key"] == os.path.basename(PROTON) and g["protons"] == [],
   "the default Proton named; Valve's (no umu-protonfixes) is not one a store game can choose", str(g))
cachy = os.path.join(HOME, "no-steam", "compatibilitytools.d", "cachy-test")
os.makedirs(os.path.join(cachy, "protonfixes"))
os.makedirs(os.path.join(cachy, "files", "lib", "wine", "aarch64-unix"))
open(os.path.join(cachy, "proton"), "w").close()
open(os.path.join(cachy, "compatibilitytool.vdf"), "w").write('"compatibilitytools"\n{\n "compat_tools"\n {\n  "cachy-test"\n  {\n   "display_name" "Cachy Test"\n  }\n }\n}\n')
r, g = game()
ok(g and g["protons"] == [{"key": "cachy-test", "name": "Cachy Test"}], "an arm64 Proton with umu-protonfixes, by its display name", str(g))
r, g = game("set", "proton", "cachy-test")
ok(r.returncode == 0 and json.load(open(choices)) == {"gog-1": {"proton": "cachy-test"}}, "a choice is saved", r.stderr)
r, _ = game("set", "proton", "Proton Experimental (ARM64)")
ok(r.returncode == 2 and json.load(open(choices)) == {"gog-1": {"proton": "cachy-test"}}, "one it does not offer is refused", r.stderr)
for key, value in (("tso", "off"), ("protonfixes", "off"), ("resolution", "1280x720")):
    game("set", key, value)
r, _ = game("set", "online", "on")
ok(r.returncode == 2, "Online is Epic's only", r.stderr)
r, _ = game("set", "resolution", "big")
ok(r.returncode == 2, "a resolution is WxH", r.stderr)
r, _ = game("set", "api", "vulkan")
ok(r.returncode == 2, "no graphics API the game does not offer", r.stderr)
# A Unity player beside the program, its build's API list in game_Data (tests/lib-unity-data.py).
unity_data = runpy.run_path(os.path.join(ROOT, "tests", "lib-unity-data.py"))["write"]
bindir = os.path.join(gamedir, "BIN")
open(os.path.join(bindir, "UnityPlayer.dll"), "w").close()
os.makedirs(os.path.join(bindir, "game_Data"))
unity_data(os.path.join(bindir, "game_Data", "globalgamemanagers"), "2023", [2])
r, g = game()
ok(g and g["apis"] == [], "a Unity game built for Direct3D 11 alone: no row", str(g))
os.makedirs(os.path.join(bindir, "D3D12"))
r, g = game()
ok(g and g["engine"] == "unity" and g["apis"] == ["d3d11", "d3d12"],
   "with a D3D12 folder (Megabonk): DirectX 11 and 12, no Vulkan", str(g))
r, _ = game("set", "api", "vulkan")
ok(r.returncode == 2, "Vulkan refused: the build has none", r.stderr)
unity_data(os.path.join(bindir, "game_Data", "globalgamemanagers"), "2023", [2, 21])
r, g = game("set", "api", "vulkan")
ok(r.returncode == 0 and g["apis"] == ["d3d11", "d3d12", "vulkan"] and g["settings"]["api"] == "vulkan",
   "a build that lists Vulkan offers it; the choice saved", str(g))
ok(g and g["settings"] == {"tso": "off", "proton": "cachy-test", "protonfixes": "off", "online": "default",
                           "resolution": "1280x720", "api": "vulkan", "cpus": "default", "build": "default", "dxvk": "default", "fex": "default", "physx": "default", "upscaler": "default"}, "every choice as saved", str(g))
reset_calls()
r = store("gog", "launch", "1", unset=["DISPLAY"])
run = game_run(calls())
ok(run and run[run.index("waitforexitandrun") + 2:run.index("waitforexitandrun") + 5] == ["-a", "two words", "-force-vulkan"],
   "the launch adds the API's flag after the game's own arguments", str(run))
ok(run and run[4] == os.path.join(cachy, "proton") and "no DISPLAY" in r.stderr,
   "with the chosen Proton; without a games display to size, the game still starts", r.stderr)
for key in ("tso", "proton", "protonfixes", "resolution", "api"):
    game("set", key, "default")
ok(not os.path.exists(choices) or json.load(open(choices)) == {}, "Default removes each, and the emptied game's entry")
# Run on fast cores (python/fastcores.py), on a fake topology: 4 little cores at 284, 4 big at 1024.
cpu = os.path.join(T, "cpu")
for c in range(8):
    os.makedirs(os.path.join(cpu, f"cpu{c}"), exist_ok=True)
    with open(os.path.join(cpu, f"cpu{c}", "cpu_capacity"), "w") as f:
        f.write("284" if c < 4 else "1024")
with open(os.path.join(cpu, "online"), "w") as f:
    f.write("0-7")
with open(os.path.join(T, "scx"), "w") as f:
    f.write("disabled")
fast_env = {"RETROFORGE_CPU_ROOT": cpu, "RETROFORGE_SCX_STATE": os.path.join(T, "scx")}
r, g = game("set", "cpus", "on")
ok(r.returncode == 0 and g and g["settings"]["cpus"] == "on", "Run on fast cores: On saved", r.stderr)
r, g = game("set", "cpus", "off")
ok(r.returncode != 0, "cpus is on or default, nothing else", r.stderr)
reset_calls()
r = store("gog", "launch", "1", env=fast_env, unset=["DISPLAY"])
run = game_run(calls())
ok(run and run[1:4] == ["uclampset", "-m", "285"] and run[4].endswith("_v2-entry-point"),
   "On: the game starts under uclampset -m 285 (just above the little cores)", str(run))
ok("gog 1: prefers fast cores 4,5,6,7 (uclamp.min 285)" in r.stderr, "and says so", r.stderr)
game("set", "cpus", "default")
reset_calls()
r = store("gog", "launch", "1", env=fast_env, unset=["DISPLAY"])
run = game_run(calls())
ok(run and run[1].endswith("_v2-entry-point"), "Default: started as before, no uclamp", str(run))
# Multithreaded PhysX (python/physx.py, tests/test-physx.sh): FEX TSO on for a run with the loader in, the
# game's folder as it was after it.
ux = os.path.join(T, "unhobblex", "UnhobbleX-files", "loader")
os.makedirs(ux)
pe32 = b"MZ" + bytes(58) + (64).to_bytes(4, "little") + b"PE\0\0\x4c\x01" + bytes(64)
with open(os.path.join(ux, "PhysXLoader.dll"), "wb") as f:
    f.write(pe32 + b"UnhobbleX the loader")
with open(os.path.join(bindir, "old.exe"), "wb") as f:
    f.write(pe32 + b"PhysXLoader.dll")
physx_env = dict(fast_env, RETROFORGE_UNHOBBLEX=os.path.join(T, "unhobblex"))
r, g = game()
ok(g and g["physx"] == "off" and g["settings"]["physx"] == "default", "Multithreaded PhysX: off by default", str(g))
r, g = game("set", "physx", "8")
ok(r.returncode == 2, "it is on, off or default, nothing else", r.stderr)
r, g = game("set", "physx", "on")
game("set", "tso", "off")
ok(r.returncode == 0 and g and g["settings"]["physx"] == "on", "On saved", r.stderr)
was = sorted(os.listdir(bindir))
r = store("gog", "launch", "1", env=physx_env, unset=["DISPLAY"])
ok(r.returncode == 0 and "gog 1: multithreaded PhysX: 4 threads, in BIN" in r.stderr, "On: the loader is in for the run", r.stderr)
ok(sorted(os.listdir(bindir)) == was and not os.path.exists(os.path.join(gamedir, "retroforge-physx.json")),
   "after it the game's folder is as it was", str(sorted(os.listdir(bindir))))
os.remove(os.path.join(bindir, "old.exe"))
for key in ("physx", "tso"):
    game("set", key, "default")
# Upscaler in the game (python/game_upscaler.py, tests/test-game-upscaler.sh): SGSR 2's library in the
# game's prefix for a run that has it on.
r, g = game()
ok(g and g["upscaler"] == [] and g["settings"]["upscaler"] == "default", "Upscaler in the game: nothing to offer in an image without SGSR 2", str(g))
opti = os.path.join(T, "optiscaler")
os.makedirs(opti)
with open(os.path.join(opti, "OptiScaler.dll"), "wb") as f:
    f.write(b"MZ the library")
os.makedirs(os.path.join(cachy, "files", "lib", "wine", "aarch64-windows"))
with open(os.path.join(cachy, "files", "lib", "wine", "aarch64-windows", "ntdll.dll"), "wb") as f:
    f.write("WINE_OPTISCALER_NAME".encode("utf-16-le"))
opti_env = dict(fast_env, RETROFORGE_OPTISCALER=opti)
r = store("gog", "game", "1", env=opti_env)
ok(r.returncode == 0 and json.loads(r.stdout)["upscaler"] == ["sgsr2"], "SGSR 2 with it", r.stdout + r.stderr)
r, g = game("set", "upscaler", "fsr")
ok(r.returncode == 2, "it is sgsr2 or default, nothing else", r.stderr)
game("set", "proton", "cachy-test")
r, g = game("set", "upscaler", "sgsr2")
ok(r.returncode == 0 and g and g["settings"]["upscaler"] == "sgsr2", "SGSR 2 saved", r.stderr)
r = store("gog", "launch", "1", env=opti_env, unset=["DISPLAY"])
found = [os.path.join(d, f) for d, _, files in os.walk(T) for f in files if d.endswith("gog-1/pfx/drive_c/windows/system32/umu")]
ok(r.returncode == 0 and "gog 1: SGSR 2 in place of the game's own upscaler" in r.stderr and "gog 1: SGSR 2 was not loaded" in r.stderr
   and "dxgi.dll" in [os.path.basename(f) for f in found], "a run with it: in the prefix, and the log says what came of it", str(found) + r.stderr)
for key in ("upscaler", "proton"):
    game("set", key, "default")
r = store("gog", "launch", "1", env=opti_env, unset=["DISPLAY"])
ok(r.returncode == 0 and "SGSR 2" not in r.stderr and not any(os.path.exists(f) for f in found), "off again: nothing of it is left", r.stderr)
shutil.rmtree(cachy)
shutil.rmtree(os.path.join(bindir, "D3D12"))
shutil.rmtree(os.path.join(bindir, "game_Data"))
os.remove(os.path.join(bindir, "UnityPlayer.dll"))
r = store("epic", "game", "Fortnite2")
ok(r.returncode == 0 and json.loads(r.stdout)["online"] is True, "an Epic game offers Online", r.stderr)
r = store("gog", "game", "999")
ok(r.returncode == 1, "a game that is not installed has no settings", r.stderr)

CASE = "gog conflict"
store("gog", "launch", "1", env={"FAKE_CONFLICT": "1"})
ok(json.load(open(os.path.join(DATA, "gog-saves.json"))) == {"1.saves": "1700000000.5"}, "a conflict keeps the last sync time")
note = open(os.path.join(DATA, "notices-gog")).read()
ok("changed both here and in GOG's cloud" in note, "and the player is told", note)

CASE = "launch epic"
reset_calls()
r = store("epic", "launch", "Fortnite2")
cs = calls()
run = game_run(cs)
i = run.index("waitforexitandrun") if run else 0
ok(run and run[i + 1:i + 4] == [os.path.join(DATA, "games", "epic", "Fortnite2", "Bin/Game.exe"), "-x", "-AUTH_PASSWORD=xc"],
   "the program with the game's and Epic's parameters", str(run))
syncs = [c for c in cs if c[0] == "legendary" and "sync-saves" in c]
ok(len(syncs) == 2 and "--accept-path" in syncs[0] and "--skip-upload" in syncs[0] and "--skip-download" in syncs[1]
   and syncs[0][-1] == os.path.join(DATA, "prefixes", "epic-Fortnite2"), "saves down (their path from the prefix), then up", str(syncs))
reset_calls()
r = store("epic", "launch", "Fortnite2", env={"FAKE_SYNC_FAIL": "1"})
syncs = [c for c in calls() if c[0] == "legendary" and "sync-saves" in c]
ok(r.returncode == 0 and len(syncs) == 1 and game_run(calls()), "no upload after a failed download, and the game still runs", str(syncs))
ok("cloud copy stays as it was" in open(os.path.join(DATA, "notices-epic")).read(), "the player is told")
reset_calls()
store("epic", "launch", "Fortnite2")
launches = [c for c in calls() if c[0] == "legendary" and "launch" in c]
ok(len(launches) == 1 and "--offline" in launches[0] and game_run(calls()),
   "an Epic game starts offline by default, without Epic's token (DOOM 64 waits forever on an EOS consent it cannot get)",
   str(launches))
json.dump({"epic-Fortnite2": {"online": "on"}}, open(choices, "w"))
reset_calls()
store("epic", "launch", "Fortnite2")
launches = [c for c in calls() if c[0] == "legendary" and "launch" in c]
ok(len(launches) == 1 and "--offline" not in launches[0] and "--skip-version-check" in launches[0],
   "online when the player turned it on for the game", str(launches))
os.remove(choices)

# ---- first launch: what the store's client would have set up (the store's FIRST LAUNCH) ------------
CASE = "first launch gog"
REDIST = os.path.join(DATA, "gog-redist")
json.dump([{"dependencyId": i, "readableName": n, "manifest": "m-" + i, "executable": {"path": p, "arguments": args}}
           for i, n, p, args in (("MSVC2017", "Visual C++ Redist 2017", "__redist/MSVC2017/VC_redist.x86.exe", "/install /quiet /norestart"),
                                 ("MSVC2008", "Visual C++ Redist 2008", "__redist/MSVC2008/vcredist_x86.exe", "/q"),
                                 ("DirectX", "DirectX 9.0c", "__redist/DirectX/DXSETUP.exe", "/silent"),
                                 ("dotNet4", ".NET 4.0", "__redist/dotNet4/dotNetFx40_Full_x86_x64.exe", "/q /norestart"),
                                 ("DOSBox074", "DOX Box 74", "", ""),
                                 ("XNA_40", "XNA 4.0", "__redist/XNA_40/xnafx40_redist.msi", "/qn"),
                                 ("ISI", "Install Script Interpreter", "__redist/ISI/scriptinterpreter.exe", ""))],
          open(os.path.join(FAKE, "gog-redist-repo.json"), "w"))
# 5: Galaxy 2 scripts and runtimes (one .NET Framework, one installed into the game's folder, an MSI), a DLC
# not installed; 6: a temp_executable and DirectX; 7: a build from before Galaxy 2, its support_commands.
json.dump({"5": {"version": 2, "buildId": "b1", "scriptInterpreter": True, "dependencies": ["MSVC2017", "dotNet4", "DOSBox074", "XNA_40"],
                 "products": [{"productId": "5", "name": "Five"}, {"productId": "55", "name": "Five: DLC"}],
                 "support_files": ["5/goggame-5.script"]},
           "6": {"version": 2, "dependencies": ["DirectX", "NoSuchRuntime"], "products": [{"productId": "6", "temp_executable": "setup_helper.exe"}]},
           "7": {"version": 1, "product": {"timestamp": "77", "depots": [{"redist": "MSVC2008"}, {"size": 1}], "support_commands": [
               {"languages": ["Neutral"], "executable": "/fix.exe", "gameID": "7"},
               {"languages": ["Deutsch"], "executable": "/de.exe", "gameID": "7"}]}}},
          open(os.path.join(FAKE, "gog-manifests.json"), "w"))


def setup_runs(cs):
    """The set-up steps' programs and arguments: the runner's calls with Proton's run verb, not the
    prefix's wineboot ([..., "--", proton, "run", program, args..., then the runner's 8 fields])."""
    return [c[c.index("run") + 1:-8] for c in cs if c[0] == "runner" and "--verb=run" in c and "wineboot" not in c]


def redists(cs):
    return [c[c.index("--ids") + 1] for c in cs if c[0] == "gogdl" and "redist" in c]


def winp(path):
    return "Z:" + path.replace("/", "\\")


def record(gid):
    return read_record(os.path.join(DATA, "prefixes", f"gog-{gid}", "pfx", "retroforge-store-setup.json"))


def read_record(path):
    try:
        return json.load(open(path))["steps"]
    except (OSError, ValueError, KeyError):
        return None


reset_calls()
r = store("gog", "install", "5")
p = percents(r.stdout)
ok(r.returncode == 0 and p == sorted(p) and p[-1] == 100, "installed, N% as it goes", r.stdout + r.stderr)
ok(redists(calls()) == ["DOSBox074,ISI,MSVC2017,XNA_40"],
   "the install fetches the runtimes it names, and the script interpreter, not .NET Framework", str(redists(calls())))
red = [c for c in calls() if c[0] == "gogdl" and "redist" in c]
ok(red and red[0][red[0].index("--path") + 1] == REDIST and os.path.isfile(os.path.join(REDIST, "__redist", "ISI", "scriptinterpreter.exe")),
   "into one folder for every game", str(red))
ok(json.load(open(os.path.join(DATA, "gog-installed.json")))["5"]["version"] == "1.2", "the build's version is recorded")
reset_calls()
r = store("gog", "launch", "5")
cs = calls()
game5 = os.path.join(DATA, "games", "gog", "Game 5")
want = [[os.path.join(REDIST, "__redist", "MSVC2017", "VC_redist.x86.exe"), "/install", "/quiet", "/norestart"],
        ["msiexec", "/i", winp(os.path.join(REDIST, "__redist", "XNA_40", "xnafx40_redist.msi")), "/qn"],
        [os.path.join(REDIST, "__redist", "ISI", "scriptinterpreter.exe"), "/VERYSILENT", f"/DIR={winp(game5)}",
         "/Language=English", "/LANG=English", "/ProductId=5", "/galaxyclient", "/buildId=b1", "/versionName=1.2",
         "/lang-code=en-US", f"/supportDir={winp(os.path.join(DATA, 'gog-support', '5'))}", "/nodesktopshorctut", "/nodesktopshortcut"]]
ok(setup_runs(cs) == want, "its runtimes (an MSI through msiexec), then GOG's script interpreter for the game, not its DLC",
   json.dumps(setup_runs(cs), indent=1))
order = ["boot" if "wineboot" in c else "step" if "--verb=run" in c else "game" if c[0] == "runner" else "sync"
         for c in cs if c[0] == "runner" or (c[0] == "gogdl" and "save-sync" in c and "--skip-upload" in c)]
ok(order == ["boot", "step", "step", "step", "sync", "game"] and r.returncode == 0,
   "after the prefix's set-up, before the saves and the game", str(order))
steps = [c for c in cs if c[0] == "runner" and "--verb=run" in c and "wineboot" not in c]
ok(steps and all(c[-8].get("PROTONFIXES_DISABLE") == "1" and c[-8].get("UMU_ID") for c in steps)
   and steps[0][-4] == os.path.dirname(want[0][0]) and steps[2][-4] == game5,
   "each through Proton's run verb with no fixes, from the program's folder (the script's: the game's)", str([c[-8:] for c in steps]))
ok(not redists(cs), "nothing fetched at the launch: the install did")
rec5 = record("5")
ok(rec5 and len(rec5) == 3 and all(v["result"] == "ok" and v["tries"] == 1 for v in rec5.values()), "kept in the prefix", str(rec5))
reset_calls()
store("gog", "launch", "5")
ok(setup_runs(calls()) == [] and game_run(calls()), "not again at the next launch")

os.remove(os.path.join(DATA, "prefixes", "gog-5", "pfx", "retroforge-store-setup.json"))
for n in range(1, 4):
    reset_calls()
    r = store("gog", "launch", "5", env={"FAKE_SETUP_RC": "3"})
    ok(len(setup_runs(calls())) == 3 and game_run(calls()) and "failed (exit 3); the game starts anyway" in r.stderr,
       f"a step that fails is said, and the game starts (try {n})", r.stderr[-400:])
reset_calls()
store("gog", "launch", "5")
ok(setup_runs(calls()) == [] and all(v["tries"] == 3 for v in record("5").values()), "after 3 tries, not again", str(record("5")))
os.remove(os.path.join(DATA, "prefixes", "gog-5", "pfx", "retroforge-store-setup.json"))
reset_calls()
r = store("gog", "launch", "5", env={"FAKE_SETUP_SLEEP": "30", "RETROFORGE_STORE_SETUP_WAIT": "1"})
ok(len(setup_runs(calls())) == 3 and "failed (no end in 1 s)" in r.stderr and game_run(calls()),
   "one with no end in its time is stopped, and the game starts", r.stderr[-400:])
os.remove(os.path.join(DATA, "prefixes", "gog-5", "pfx", "retroforge-store-setup.json"))
store("gog", "launch", "5")
reset_calls()
r = store("gog", "update", "5", env={"FAKE_GOG_BUILD": "b2"})
reset_calls()
store("gog", "launch", "5")
runs = setup_runs(calls())
ok(r.returncode == 0 and len(runs) == 1 and runs[0][0].endswith("scriptinterpreter.exe") and "/buildId=b2" in runs[0],
   "a new build runs its script again, not the runtimes", json.dumps(runs))
# A build GOG marks for its script interpreter whose product has no support files (Berserk Boy): no
# script to run, and the interpreter would stop on the missing support path, so it is not run.
support5 = os.path.join(DATA, "gog-support", "5", "5")
shutil.rmtree(support5)
os.remove(os.path.join(DATA, "prefixes", "gog-5", "pfx", "retroforge-store-setup.json"))
reset_calls()
r = store("gog", "launch", "5")
runs = setup_runs(calls())
ok(r.returncode == 0 and runs and not any(run[0].endswith("scriptinterpreter.exe") for run in runs) and game_run(calls()),
   "the script interpreter but no support files of the product: no script; its runtimes and the game run", json.dumps(runs))
os.makedirs(support5, exist_ok=True)
open(os.path.join(support5, "goggame-5.script"), "w").close()

os.remove(os.path.join(DATA, "prefixes", "gog-5", "pfx", "retroforge-store-setup.json"))
pid_file = os.path.join(FAKE, "setup.pid")
if os.path.exists(pid_file):
    os.remove(pid_file)
reset_calls()
proc = subprocess.Popen([sys.executable, STORE, "gog", "launch", "5"], env=dict(BASE_ENV, FAKE_SETUP_SLEEP="30"),
                        text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
for _ in range(200):
    if os.path.exists(pid_file) and open(pid_file).read():
        break
    time.sleep(0.05)
proc.terminate()
out, err = proc.communicate(timeout=60)
step_pid = int(open(pid_file).read() or 0) if os.path.exists(pid_file) else 0
try:
    os.kill(step_pid, 0)
    step_alive = step_pid != 0
except OSError:
    step_alive = False
ok(proc.returncode == 1 and not game_run(calls()) and "the game is not started" in err and not step_alive,
   "the launch ended during a step (OGUI's TERM): the step is stopped, no game", err[-300:])

CASE = "first launch gog: runtimes fetched at the launch"
reset_calls()
r = store("gog", "install", "6", env={"FAKE_REDIST_FAIL": "1"})
ok(r.returncode == 0 and "its first launch tries again" in r.stderr, "a fetch that fails does not fail the install", r.stderr[-300:])
reset_calls()
r = store("gog", "launch", "6")
cs = calls()
ok(redists(cs) == ["DOSBox074,DirectX,ISI,MSVC2017,NoSuchRuntime,XNA_40"], "the launch fetches them, for every installed game", str(redists(cs)))
ok(setup_runs(cs) == [[os.path.join(REDIST, "__redist", "DirectX", "DXSETUP.exe"), "/silent"],
                      [os.path.join(DATA, "gog-support", "6", "6", "setup_helper.exe"), "/VERYSILENT",
                       f"/DIR={winp(os.path.join(DATA, 'games', 'gog', 'Game 6'))}", "/Language=english", "/LANG=english",
                       "/lang-code=en-US", "/ProductId=6", "/galaxyclient", "/buildId=b1", "/versionName=1.2",
                       "/nodesktopshorctut", "/nodesktopshortcut"]],
   "then DirectX, then the game's temp_executable from its support files", json.dumps(setup_runs(cs), indent=1))
reset_calls()
store("gog", "launch", "6")
ok(not redists(calls()) and setup_runs(calls()) == [],
   "a runtime GOG's repository does not have is not fetched again at each launch", str(redists(calls())))
reset_calls()
store("gog", "install", "7", env={"FAKE_REDIST_FAIL": "1"})
reset_calls()
r = store("gog", "launch", "7", env={"FAKE_REDIST_FAIL": "1"})
runs = setup_runs(calls())
ok(len(redists(calls())) == 1 and "not set up this time: MSVC2008" in r.stderr and game_run(calls())
   and runs == [[os.path.join(DATA, "gog-support", "7", "7", "fix.exe"), "/VERYSILENT",
                 f"/DIR={winp(os.path.join(DATA, 'games', 'gog', 'Game 7'))}", "/Language=english", "/LANG=english",
                 "/ProductId=7", "/galaxyclient", "/buildId=77", "/versionName=1.2", "/nodesktopshorctut", "/nodesktopshortcut"]],
   "offline: a build from before Galaxy 2 runs its English or neutral support command, the game starts, the runtime waits",
   r.stderr[-400:] + json.dumps(runs))
ok(not any("vcredist" in k or "MSVC2008" in k for k in (record("7") or {})), "and the runtime is not counted as tried", str(record("7")))
reset_calls()
store("gog", "launch", "7")
runs = setup_runs(calls())
ok(runs == [[os.path.join(REDIST, "__redist", "MSVC2008", "vcredist_x86.exe"), "/q"]], "online again: the runtime, once", json.dumps(runs))

CASE = "first launch gog: uninstall"
store("gog", "uninstall", "5")
store("gog", "uninstall", "6")
ok(os.path.isdir(REDIST), "the runtimes stay while an installed game names one")
store("gog", "uninstall", "7")
ok(not os.path.exists(REDIST), "and go with the last one that does")
os.remove(os.path.join(FAKE, "gog-manifests.json"))

CASE = "first launch epic"
store("epic", "install", "Prereq", env={"FAKE_EPIC_PREREQ": "1"})
reset_calls()
r = store("epic", "launch", "Prereq")
redist_dir = os.path.join(DATA, "games", "epic", "Prereq", "Engine", "Extras", "Redist", "en-us")
steps = [c for c in calls() if c[0] == "runner" and "--verb=run" in c and "wineboot" not in c]
ok(setup_runs(calls()) == [[os.path.join(redist_dir, "UE4PrereqSetup_x64.exe"), "/quiet", "/norestart"]]
   and steps[0][-4] == redist_dir and game_run(calls()),
   "the prerequisite installer the game's manifest names (found ignoring case), from its folder, then the game",
   r.stderr[-300:] + str(setup_runs(calls())))
reset_calls()
store("epic", "launch", "Prereq")
ok(setup_runs(calls()) == [], "once")
store("epic", "uninstall", "Prereq")
reset_calls()
store("epic", "launch", "Fortnite2")
ok(setup_runs(calls()) == [] and game_run(calls()), "a game without one: nothing")

CASE = "protonfixes"
UMU_CACHE = os.path.join(DATA, "umu-database.csv")
DEAD_API = {"RETROFORGE_STORE_API": "http://127.0.0.1:9"}


def fetches():
    return [s[0] for s in SEEN].count(UMU_ROUTE)


def pf_run(name, gid, env=None):
    """(what the game's environment says to protonfixes, the TSO setting, the launch's stderr)."""
    reset_calls()
    r = store(name, "launch", gid, env=env)
    run = game_run(calls())
    return (run[-8], run[-7], r.stderr) if run else (None, None, r.stderr)


def steamids():
    """The Steam app ids the last game's Proton had, all three the same: that one, else what they were."""
    with open(os.path.join(os.path.dirname(CALLS), "steamids")) as f:
        ids = json.load(f)
    return ids["SteamAppId"] if len(set(ids.values())) == 1 else ids


def stale():
    if os.path.exists(UMU_CACHE):
        old = time.time() - 2 * 86400
        os.utime(UMU_CACHE, (old, old))


if os.path.exists(UMU_CACHE):
    os.remove(UMU_CACHE)
n = fetches()
pf, _, err = pf_run("gog", "1")
ok(pf == {"UMU_ID": "umu-1001", "STORE": "gog", "PROTONFIXES_DISABLE": None},
   "a GOG game: its umu id by its GOG id (not another store's same id), store gog", str(pf))
ok(fetches() == n + 1 and os.path.isfile(UMU_CACHE) and open(UMU_CACHE, "rb").read() == UMU_CSV and mode(UMU_CACHE) == 0o600,
   "the umu-database is fetched once and cached in the store data folder", str(fetches() - n))
ok("protonfixes umu-1001" in err, "the launch logs it", err)
ok(steamids() == "1001" and "Steam app id 1001" in err,
   "SteamAppId, SteamGameId and STEAM_COMPAT_APP_ID are the Steam app id in its umu id, as umu-run sets them", str(steamids()))
pf, _, _ = pf_run("epic", "Fortnite2")
ok(pf == {"UMU_ID": "umu-2002", "STORE": "egs", "PROTONFIXES_DISABLE": None} and fetches() == n + 1,
   "an Epic game by its app name (in any case), store egs, from the cache", str(pf))
stale()
ROUTES[UMU_ROUTE] = UMU_CSV.replace(b"umu-1001", b"umu-1002")
pf, _, _ = pf_run("gog", "1")
ok(pf["UMU_ID"] == "umu-1002" and fetches() == n + 2, "a day old, it is fetched again", str(pf))
stale()
ROUTES[UMU_ROUTE] = b"<html>rate limited</html>"
pf, _, err = pf_run("gog", "1")
ok(pf["UMU_ID"] == "umu-1002" and os.path.isfile(UMU_CACHE) and b"umu-1002" in open(UMU_CACHE, "rb").read()
   and "as last fetched" in err,
   "what is not the umu-database does not replace the cached one", err)
ok(os.path.isfile(UMU_CACHE) and time.time() - os.path.getmtime(UMU_CACHE) < 600, "and it is not asked again for a day")
stale()
pf, _, _ = pf_run("gog", "1", env=DEAD_API)
ok(pf["UMU_ID"] == "umu-1002" and os.path.isfile(UMU_CACHE) and time.time() - os.path.getmtime(UMU_CACHE) < 600, "offline: the cached one, not asked again for a day", str(pf))
ROUTES[UMU_ROUTE] = UMU_HEAD.encode()
stale()
pf, _, _ = pf_run("gog", "1")
ok(pf == {"UMU_ID": "umu-default", "STORE": "gog", "PROTONFIXES_DISABLE": None},
   "a game the database does not list is umu-default (the store's defaults), as umu-run names it", str(pf))
ok(steamids() == "0", "and its Steam app ids are 0", str(steamids()))
ROUTES[UMU_ROUTE] = UMU_CSV.replace(b"umu-1001", b"umu-dauntless")
stale()
pf, _, _ = pf_run("gog", "1")
ok(pf["UMU_ID"] == "umu-dauntless" and steamids() == "0", "an umu id without a Steam app id (umu-<name>): 0", str(steamids()))
if os.path.exists(UMU_CACHE):
    os.remove(UMU_CACHE)
pf, _, err = pf_run("gog", "1", env=DEAD_API)
ok(pf == {"UMU_ID": "umu-default", "STORE": "gog", "PROTONFIXES_DISABLE": None} and "no umu-database" in err,
   "offline without a cached database: umu-default, and the game runs", err)
ROUTES[UMU_ROUTE] = UMU_CSV
n = fetches()
json.dump({"gog-1": {"tso": "off", "protonfixes": "off"}}, open(choices, "w"))
pf, tso, err = pf_run("gog", "1")
ok(pf == {"UMU_ID": "umu-default", "STORE": "gog", "PROTONFIXES_DISABLE": "1"} and tso == "0" and "protonfixes off" in err,
   "off for the game: PROTONFIXES_DISABLE, still an umu id (not Steam's game to Proton), beside its TSO choice", str(pf))
ok(fetches() == n, "and the umu-database is not fetched for it")
ok(steamids() == "0", "nor are its Steam app ids looked up: 0", str(steamids()))
pf, _, _ = pf_run("epic", "Fortnite2")
ok(pf["UMU_ID"] == "umu-2002" and fetches() == n + 1, "another game keeps its fixes", str(pf))
os.remove(choices)

CASE = "own fixes"
fixes = json.load(open(OWN_FIXES))
ok(fixes and all(re.fullmatch(r"(gog|epic)-\S+", k) and v.get("why") and v.get("ini") and
                 all({"file", "section", "key", "value"} <= set(i) for i in v["ini"]) for k, v in fixes.items()),
   "game-fixes.json: entries keyed <store>-<id>, each with why and its INI keys", str(list(fixes)))
GRIP = "1342466874"
r = store("gog", "install", GRIP)
ok(r.returncode == 0, "GRIP installs", r.stderr)
grip_local = os.path.join(DATA, "prefixes", f"gog-{GRIP}", "pfx", "drive_c", "users", "steamuser", "AppData", "Local")
ini = os.path.join(grip_local, "GRIP", "Saved", "Config", "WindowsNoEditor", "Engine.ini")


def text_of(path):
    return open(path).read() if os.path.isfile(path) else ""


pf, _, err = pf_run("gog", GRIP, env={"FAKE_WATCH": ini})
ok(pf and pf.get("watch") is True and text_of(ini) == "[HTTP]\nbUseNullHttp=True\n",
   "GRIP: no UE4 HTTP, in its prefix's user Engine.ini, before it starts", str(pf) + err)
ok("RetroForge fix: Engine.ini [HTTP] bUseNullHttp=True" in err and pf["UMU_ID"] == "umu-default" and pf["STORE"] == "gog",
   "logged, and umu-protonfixes runs too", err)
pf, _, err = pf_run("gog", GRIP)
ok(text_of(ini) == "[HTTP]\nbUseNullHttp=True\n" and "RetroForge fix" not in err, "a fix in place is left as it is", err)
saved = "[Core.System]\r\nPaths=../../../Engine/Content\r\n\r\n[HTTP]\r\nHttpTimeout=30\r\nbUseNullHttp=False\r\n\r\n[Audio]\r\nVolume=1\r\n"
os.makedirs(os.path.dirname(ini), exist_ok=True)
open(ini, "wb").write(saved.encode("utf-16"))
pf_run("gog", GRIP)
raw = open(ini, "rb").read() if os.path.isfile(ini) else b""
ok(raw[:2] == b"\xff\xfe" and raw.decode("utf-16") == saved.replace("bUseNullHttp=False", "bUseNullHttp=True"),
   "an Engine.ini as the game saved it (UTF-16, CRLF): the key set in place, the rest as it was", repr(raw[:80]))
for before, after in (("[HTTP]\nHttpTimeout=30\n\n[Audio]\nVolume=1\n", "[HTTP]\nHttpTimeout=30\nbUseNullHttp=True\n\n[Audio]\nVolume=1\n"),
                      ("[Audio]\nVolume=1\n", "[Audio]\nVolume=1\n\n[HTTP]\nbUseNullHttp=True\n")):
    os.makedirs(os.path.dirname(ini), exist_ok=True)
    open(ini, "w").write(before)
    pf_run("gog", GRIP)
    ok(text_of(ini) == after, "added to its section, or the section added: " + before.split("\n")[0], repr(text_of(ini)))
shutil.rmtree(os.path.join(grip_local, "GRIP"), ignore_errors=True)
other_case = os.path.join(grip_local, "Grip", "Saved", "Config", "WindowsNoEditor")
os.makedirs(other_case)
pf_run("gog", GRIP)
ok(os.path.isfile(os.path.join(other_case, "Engine.ini")) and not os.path.exists(os.path.join(grip_local, "GRIP")),
   "into the game's folder as Windows matches it (any case)")
shutil.rmtree(os.path.join(grip_local, "Grip"))
json.dump({f"gog-{GRIP}": {"protonfixes": "off"}}, open(choices, "w"))
pf, _, _ = pf_run("gog", GRIP)
ok(not os.path.exists(os.path.join(grip_local, "GRIP")) and pf["PROTONFIXES_DISABLE"] == "1",
   "off with umu-protonfixes when the player turned them off for the game", str(pf))
os.remove(choices)
ok(not os.path.exists(os.path.join(DATA, "prefixes", "gog-1", "pfx", "drive_c", "users", "steamuser", "AppData", "Local", "GRIP")),
   "a game without an entry gets none")

# ---- DXVK: DXVK-Sarek or upstream DXVK for a Windows build (GAME CHOICES dxvk) --------------------
CASE = "dxvk"
dxvk_env = lambda: open(os.path.join(FAKE, "dxvk")).read()
socdir = os.path.join(T, "soc")
os.makedirs(socdir, exist_ok=True)
A650 = {"RETROFORGE_DEVICE_ENV": os.path.join(socdir, "device-env")}
with open(A650["RETROFORGE_DEVICE_ENV"], "w") as f:
    f.write("#!/bin/sh\necho RETROFORGE_SOC_CLASS=SM8250\n")
os.chmod(A650["RETROFORGE_DEVICE_ENV"], 0o755)
OTHER, LOW = {"RETROFORGE_STEAM_SAREK": "off"}, {"RETROFORGE_STEAM_SAREK": "on"}
r, g = game(env=OTHER)
ok(g and g["dxvk"] == {"choices": ["sarek", "dxvk"], "default": "dxvk"} and g["settings"]["dxvk"] == "default",
   "beyond the Adreno 6xx: both offered, upstream DXVK the default", str(g))
store("gog", "launch", "1", env=OTHER)
ok(dxvk_env() == "0", "and the game runs upstream DXVK (PROTON_DXVK_SAREK=0)", dxvk_env())
r, g = game("set", "dxvk", "sarek", env=OTHER)
store("gog", "launch", "1", env=OTHER)
ok(r.returncode == 0 and g["settings"]["dxvk"] == "sarek" and dxvk_env() == "1", "DXVK-Sarek chosen for the game: it runs Sarek", r.stderr)
r, g = game("set", "dxvk", "default", env=A650)
store("gog", "launch", "1", env=A650)
ok(g and g["dxvk"]["default"] == "dxvk" and dxvk_env() == "0", "the A650 (SM8250): upstream DXVK by default (DXVK 3 runs there since Mesa 0026)", str(g))
game("set", "dxvk", "sarek", env=A650)
store("gog", "launch", "1", env=A650)
ok(dxvk_env() == "1", "and DXVK-Sarek when the player picks it there")
game("set", "dxvk", "dxvk", env=A650)  # saved upstream DXVK, which the A610/A613 below follow too
r, g = game(env=LOW)
store("gog", "launch", "1", env=LOW)
ok(g and g["dxvk"]["choices"] == ["sarek", "dxvk"] and g["dxvk"]["default"] == "dxvk" and dxvk_env() == "0",
   "the Adreno 610/613: both offered, upstream DXVK the default there too, and the saved choice runs (Mesa 0043)", str(g))
game("set", "dxvk", "default", env=LOW)
store("gog", "launch", "1", env=LOW)
ok(dxvk_env() == "0", "and upstream DXVK there when nothing is chosen", dxvk_env())
game("set", "dxvk", "sarek", env=LOW)
store("gog", "launch", "1", env=LOW)
ok(dxvk_env() == "1", "and DXVK-Sarek when the player picks it there", dxvk_env())
game("set", "dxvk", "default", env=OTHER)
# Before a Windows build starts: shader-replay for the game's shader folder (it decides whether a replay is due).
REPLAY = script("shader-replay", "call()\n")
before = len(calls())
store("gog", "launch", "1", env=dict(OTHER, RETROFORGE_SHADER_REPLAY_CLI=REPLAY))
game("set", "dxvk", "sarek", env=LOW)
store("gog", "launch", "1", env=dict(LOW, RETROFORGE_SHADER_REPLAY_CLI=REPLAY))
game("set", "dxvk", "default", env=OTHER)
sr = [c for c in calls()[before:] if c[0] == "shader-replay"]
folder = os.path.join(HOME, ".local/share", "retroforge", "stores", "shadercache", "gog-1")
ok(sr == [["shader-replay", "folder", folder, "dxvk"], ["shader-replay", "folder", folder, "sarek"]],
   "a GOG game's launch asks shader-replay about its own shader folder first, with the DXVK it starts with", str(sr))
with open(os.path.join(os.path.dirname(CALLS), "mesacache")) as f:
    mc = json.load(f)
ok({k: mc[k] for k in ("MESA_SHADER_CACHE_DIR", "MESA_GLSL_CACHE_DIR", "MESA_DISK_CACHE_SINGLE_FILE")}
   == {"MESA_SHADER_CACHE_DIR": folder, "MESA_GLSL_CACHE_DIR": folder, "MESA_DISK_CACHE_SINGLE_FILE": "1"},
   "and the game's Mesa cache is that folder, one file, as Steam's client sets it (what the replay fills)", str(mc))
ok(mc.get("PROTON_USE_XALIA") == "0", "and no xalia, Proton's launcher navigator", str(mc))

# ---- GOG Linux builds (the store's LINUX BUILDS) -------------------------------------------------
CASE = "gog linux builds"
GUEST_DIR = os.path.join(T, "guest")
FEX_DIR = os.path.join(FAKE, "FEX-Emu")
os.makedirs(os.path.join(FEX_DIR, "usr", "bin"))
fexbin = os.path.join(FEX_DIR, "usr", "bin", "FEX")
open(fexbin, "w").write("#!/bin/sh\n")
os.chmod(fexbin, 0o755)
GUEST_HELPER = script("x86-guest", r'''
call()
if not os.environ.get("FAKE_NO_GUEST"):  # steam-x86-guest start: the guest mounted on <dir>/root
    b = os.path.join(os.environ["RETROFORGE_STEAM_X86_GUEST_DIR"], "root", "usr", "bin")
    os.makedirs(b, exist_ok=True)
    open(os.path.join(b, "bash"), "w").close()
''')
LINUX = {"RETROFORGE_STEAM_FEX": FEX_DIR, "RETROFORGE_STEAM_X86_GUEST_HELPER": GUEST_HELPER,
         "RETROFORGE_STEAM_X86_GUEST_DIR": GUEST_DIR}
# Game 4 has both builds: its gamesdb entry, as a listing caches it.
json.dump({"type": "game", "supported_operating_systems": [{"slug": "windows"}, {"slug": "linux"}]},
          open(os.path.join(DATA, "gog-meta", "4.json"), "w"))
r = store("gog", "games", env=LINUX)
ok(r.returncode == 0 and [g["id"] for g in json.loads(r.stdout or "[]")] == ["1"],
   "Steam's FEX tool but no x86 guest downloaded yet: no Linux-only game", r.stdout + r.stderr)
os.makedirs(GUEST_DIR)
os.symlink("fex-rootfs.sqsh", os.path.join(GUEST_DIR, "current"))
r = store("gog", "games", env=LINUX)
ok(r.returncode == 0 and [g["id"] for g in json.loads(r.stdout or "[]")] == ["1", "3"],
   "with both: the Linux-only game is listed", r.stdout + r.stderr)
open(COMPAT_LOG, "w").close()
reset_calls()
r = store("gog", "install", "3", env=LINUX)
rec = json.load(open(os.path.join(DATA, "gog-installed.json"))).get("3", {})
linux_dir = os.path.join(DATA, "games", "gog-linux", "3", "UnknownGame")
dl = [c for c in calls() if c[0] == "gogdl" and "download" in c]
ok(r.returncode == 0 and percents(r.stdout)[-1] == 100 and rec.get("platform") == "linux" and rec.get("path") == linux_dir,
   "its Linux build, in a folder of its own id (gogdl names every Linux-only game UnknownGame)", r.stdout + r.stderr + str(rec))
ok(dl and dl[-1][dl[-1].index("--platform") + 1] == "linux" and "--support" not in dl[-1] and compat_calls() == [],
   "gogdl downloads it for linux; no Proton or runtime with it", str(dl[-1:]) + str(compat_calls()))
json.dump({"type": "game", "supported_operating_systems": [{"slug": "linux"}]}, open(os.path.join(DATA, "gog-meta", "31.json"), "w"))
reset_calls()
r = store("gog", "install", "31", env=dict(LINUX, **room(60 * GB, 32 * GB)))
ok(r.returncode == 1 and "it needs 60 GB plus 2 GB kept free" in said(r) and not tool_runs("gogdl", "download")
   and not os.path.exists(os.path.join(DATA, "games", "gog-linux", "31")),
   "a Linux build that does not fit: refused before its download (gogdl ignores its own check there)", r.stderr)
r = store("gog", "install", "4")
ok(r.returncode == 0 and json.load(open(os.path.join(DATA, "gog-installed.json")))["4"]["platform"] == "windows",
   "a game with both builds, without Steam's FEX tool: the Windows one", r.stderr)
store("gog", "uninstall", "4")
r = store("gog", "install", "4", env=LINUX)
ok(r.returncode == 0 and json.load(open(os.path.join(DATA, "gog-installed.json")))["4"]["platform"] == "linux",
   "with the tool and the guest: the Linux one", r.stderr)
reset_calls()
r = store("gog", "launch", "3", env=LINUX)
cs = calls()
run = next((c for c in cs if c[0] == "runner"), None)
fexenv = json.load(open(os.path.join(FAKE, "fexenv")))
guest_root = os.path.join(GUEST_DIR, "root")
ok(r.returncode == 0 and run and run[1:4] == [fexbin, os.path.join(guest_root, "usr", "bin", "bash"), os.path.join(linux_dir, "start.sh")]
   and run[8] == linux_dir, "start.sh, in its folder, with the guest's bash under Steam's FEX", str(run) + r.stderr)
ok(fexenv == {"FEX_ROOTFS": guest_root, "FEX_TSOENABLED": "1"}, "FEX's root is the guest; TSO on by default", str(fexenv))
held = [c for c in cs if c[0] == "x86-guest"]
ok(held and held[0][1] == "start" and held[0][2].isdigit(), "the guest mounted and held for the run (steam-x86-guest start <pid>)", str(held))
ok(not os.path.exists(os.path.join(DATA, "prefixes", "gog-3")) and not [c for c in cs if "save-sync" in c or "wineboot" in c],
   "no Wine prefix, no cloud saves (GOG has none for Linux builds)", str(cs))
r = store("gog", "game", "3", env=LINUX)
g = json.loads(r.stdout or "{}")
ok(r.returncode == 0 and g.get("linux") is True and g.get("protons") == [] and g.get("apis") == [] and g["dxvk"]["choices"] == [],
   "settings: a Linux build, no Proton, graphics API or DXVK to choose", r.stdout + r.stderr)
ok(store("gog", "game", "3", "set", "protonfixes", "off", env=LINUX).returncode == 2, "nor Proton's fixes")
# Game settings > FEX version: another branch runs that branch's copy (retroforge-steam-fex path --install).
fexbeta = os.path.join(FAKE, "FEX-beta")
open(fexbeta, "w").write("#!/bin/sh\n")
os.chmod(fexbeta, 0o755)
FEX_CLI = script("fex-cli", r'''
call()
if os.path.exists(os.environ["FAKE_FEX_FAIL"]):
    sys.stderr.write("retroforge-steam-fex: steamcli is not signed in\n")
    sys.exit(4)
print(os.environ["FAKE_FEX_BETA"])
''')
FENV = dict(LINUX, RETROFORGE_STEAM_FEX_CLI=FEX_CLI, FAKE_FEX_BETA=fexbeta, FAKE_FEX_FAIL=os.path.join(T, "fex-fail"))
ok(store("gog", "game", "3", "set", "fex", "nightly", env=FENV).returncode == 2, "fex: only the tool's branches")
r = store("gog", "game", "3", "set", "fex", "beta", env=FENV)
ok(r.returncode == 0 and json.loads(r.stdout)["settings"]["fex"] == "beta", "fex beta saved", r.stdout + r.stderr)
reset_calls()
r = store("gog", "launch", "3", env=FENV)
run = next((c for c in calls() if c[0] == "runner"), None)
ok(r.returncode == 0 and run and run[1] == fexbeta and ["fex-cli", "path", "beta", "--install"] in calls(),
   "fex beta: the game runs beta's copy, fetched when missing", str(calls()) + r.stderr)
open(os.path.join(T, "fex-fail"), "w").close()
r = store("gog", "launch", "3", env=FENV)
ok(r.returncode != 0 and "its FEX version (beta) is not installed: steamcli is not signed in" in r.stderr,
   "a copy that cannot be fetched: not started, and it says why", r.stderr)
os.remove(os.path.join(T, "fex-fail"))
store("gog", "game", "3", "set", "fex", "default", env=FENV)
reset_calls()
r = store("gog", "launch", "3", env=FENV)
run = next((c for c in calls() if c[0] == "runner"), None)
ok(r.returncode == 0 and run and run[1] == fexbin and not [c for c in calls() if c[0] == "fex-cli"],
   "default: Steam's tool, no copy asked for", str(calls()) + r.stderr)
store("gog", "game", "3", "set", "tso", "off", env=LINUX)
store("gog", "launch", "3", env=LINUX)
ok(json.load(open(os.path.join(FAKE, "fexenv")))["FEX_TSOENABLED"] == "0", "the player's TSO choice reaches FEX")
store("gog", "game", "3", "set", "tso", "default", env=LINUX)
shutil.rmtree(guest_root)
r = store("gog", "launch", "3", env=dict(LINUX, FAKE_NO_GUEST="1"))
ok(r.returncode == 3 and "x86 guest is not in place" in r.stderr, "no guest mounted: not started, and why (exit 3)", r.stderr)
r = store("gog", "launch", "3")
ok(r.returncode == 3 and "Steam's FEX tool" in r.stderr, "no FEX tool any more: not started, and why", r.stderr)

# Game settings' Build row switches an installed GOG game: `game set build`, then OGUI's Install.
CASE = "gog build switch"
installed = lambda: json.load(open(os.path.join(DATA, "gog-installed.json")))
linux4 = os.path.join(DATA, "games", "gog-linux", "4", "Game 4")
win4 = os.path.join(DATA, "games", "gog", "Game 4")
manifest4 = os.path.join(DATA, "gogdl", "heroic_gogdl", "manifests", "4")
r = store("gog", "game", "4", env=LINUX)
g = json.loads(r.stdout or "{}")
ok(r.returncode == 0 and g.get("build") == "linux" and g.get("builds") == ["linux", "windows"] and g["settings"]["build"] == "default",
   "both builds, the Linux one installed: the row offers both", r.stdout + r.stderr)
r = store("gog", "game", "4", "set", "build", "windows", env=LINUX)
g = json.loads(r.stdout or "{}")
ok(r.returncode == 0 and g["settings"]["build"] == "windows" and g["build"] == "linux" and os.path.isfile(os.path.join(linux4, "start.sh")),
   "choosing Windows only saves the choice: the Linux build stays until the install", r.stdout + r.stderr)
r = store("gog", "install", "4", env=dict(LINUX, **room(30 * GB, 32 * GB)))
ok(r.returncode == 1 and "plus 2 GB" in said(r) and installed()["4"]["platform"] == "linux" and os.path.isfile(os.path.join(linux4, "start.sh")),
   "a switch to a build that does not fit beside it leaves the Linux build as it was", r.stderr)
r = store("gog", "install", "4", env=dict(LINUX, FAKE_DL_FAIL="1"))
ok(r.returncode == 1 and installed()["4"]["platform"] == "linux" and os.path.isfile(os.path.join(linux4, "start.sh")),
   "a switch whose download fails leaves the Linux build as it was", r.stderr)
reset_calls()
r = store("gog", "install", "4", env=LINUX)
rec = installed()["4"]
dl = [c for c in calls() if c[0] == "gogdl" and "download" in c]
ok(r.returncode == 0 and rec["platform"] == "windows" and rec["path"] == win4 and os.path.isfile(os.path.join(win4, "goggame-4.info"))
   and not os.path.exists(os.path.join(DATA, "games", "gog-linux", "4")) and "removing its Linux build" in r.stderr,
   "the install switches it: the Windows build in, then the Linux build's folder gone", r.stderr + str(rec))
ok(dl and dl[-1][dl[-1].index("--platform") + 1] == "windows" and "--support" in dl[-1] and os.path.isfile(manifest4),
   "gogdl downloads the Windows build, with its support files, and its manifest stays", str(dl[-1:]))
r = store("gog", "game", "4", env=LINUX)
g = json.loads(r.stdout or "{}")
ok(g.get("build") == "windows" and g.get("builds") == ["linux", "windows"] and g.get("linux") is False,
   "the row now shows the Windows build, and still offers Linux", r.stdout + r.stderr)
store("gog", "game", "4", "set", "build", "linux", env=LINUX)
r = store("gog", "install", "4", env=LINUX)
ok(r.returncode == 0 and installed()["4"]["platform"] == "linux" and os.path.isfile(os.path.join(linux4, "start.sh"))
   and not os.path.exists(win4) and not os.path.exists(manifest4),
   "and back: the Windows build's folder and gogdl's manifest of it go (left, a later Windows install would skip files)", r.stderr)
store("gog", "game", "4", "set", "build", "windows", env=LINUX)
store("gog", "uninstall", "4", env=LINUX)
r = store("gog", "install", "4", env=LINUX)
ok(r.returncode == 0 and installed()["4"]["platform"] == "windows", "the choice outlives an uninstall: a new install gets Windows", r.stderr)
store("gog", "game", "4", "set", "build", "default", env=LINUX)
store("gog", "uninstall", "4", env=LINUX)
store("gog", "install", "4", env=LINUX)
ok(installed()["4"]["platform"] == "linux", "with the choice back to default, a new install gets Linux again")
r = store("gog", "game", "1")
ok(r.returncode == 0 and json.loads(r.stdout or "{}").get("builds") == ["windows"]
   and store("gog", "game", "1", "set", "build", "linux").returncode == 2,
   "without Steam's FEX tool: only the Windows build, Linux refused", r.stdout + r.stderr)
r = store("epic", "game", "Fortnite2")
ok(r.returncode == 0 and json.loads(r.stdout or "{}").get("builds") == [], "Epic: no Build row (Windows builds only)", r.stdout + r.stderr)
for gid in ("3", "4"):
    store("gog", "uninstall", gid, env=LINUX)
ok(os.listdir(os.path.join(DATA, "games", "gog-linux")) == []
   and not {"3", "4"} & set(json.load(open(os.path.join(DATA, "gog-installed.json")))), "uninstall: each Linux build's folder and record go")

# ---- updates ---------------------------------------------------------------------------------------
CASE = "gog and epic updates"
# As Steam's (user, 2026-12-09: "updates are handled the same across all the stores (except cloud)"):
# `<store> check` lists the installed games with whether one waits, `<store> update <id>` updates one
# (OGUI's Update), `store update` all of them, a scheduled run with automatic updates off only checks.
STATE_RF = os.path.join(HOME, ".local", "state", "retroforge")
URUN = os.path.join(T, "run-u")
os.makedirs(URUN, exist_ok=True)
GENV = {"XDG_RUNTIME_DIR": URUN, "RETROFORGE_STEAM_GAME_PATTERN": "rf-test-no-game-zz9"}
r = store("gog", "check", env=dict(GENV, FAKE_GOG_BUILD="b2"))
g = json.loads(r.stdout or "{}")
gu = {a["app_id"]: a for a in json.load(open(os.path.join(STATE_RF, "gog-updates.json")))["apps"]}
ok(r.returncode == 0 and ("1", True) in [(a["app_id"], a["update"]) for a in g.get("apps", [])]
   and gu["1"]["name"] == "Game One" and set(gu) == set(json.load(open(os.path.join(DATA, "gog-installed.json")))),
   "gog: a newer build than the installed one waits (gog-updates.json)", r.stdout + r.stderr)
r = store("epic", "check", env=dict(GENV, FAKE_EPIC_NEW="1"))
g = json.loads(r.stdout or "{}")
ok(r.returncode == 0 and ("Fortnite2", True) in [(a["app_id"], a["update"]) for a in g.get("apps", [])]
   and {a["app_id"] for a in g["apps"]} == set(json.load(open(os.path.join(CONF, "legendary", "installed.json")))),
   "epic: legendary's check-updates, installed games only", r.stdout + r.stderr)
reset_calls()
r = store("check", "--max-age", "3600", env=GENV)
g = json.loads(r.stdout or "{}")
ok(r.returncode == 0 and set(g) == {"gog", "epic"} and not [c for c in calls() if c[0] in ("gogdl", "legendary")],
   "store check: every store signed in, a recent check kept (no network)", r.stdout + r.stderr + str(calls()))
r = store("xbox", "check", env=GENV)
ok(r.returncode == 2, "Xbox Cloud Gaming installs nothing: no check", r.stderr)
r = store("gog", "update", "1", env=dict(GENV, FAKE_GOG_BUILD="b2"))
rec = json.load(open(os.path.join(DATA, "gog-installed.json")))["1"]
ok(r.returncode == 0 and "100%" in r.stdout and rec["build"] == "b2" and rec["platform"] == "windows"
   and not {a["app_id"]: a for a in json.load(open(os.path.join(STATE_RF, "gog-updates.json")))["apps"]}["1"]["update"],
   "gog update: the same build, brought to the newest; no longer waiting", r.stdout + r.stderr + str(rec))
import fcntl
lock = os.path.join(DATA, "locks", "epic-Fortnite2.lock")
os.makedirs(os.path.dirname(lock), exist_ok=True)
held = os.open(lock, os.O_RDWR | os.O_CREAT)
fcntl.flock(held, fcntl.LOCK_EX)  # the game is running (its launch holds it)
r = store("epic", "update", "Fortnite2", env=dict(GENV, FAKE_EPIC_NEW="1"))
os.close(held)
ok(r.returncode == 1 and "it is running" in r.stderr, "a running game is not updated under it", r.stderr)
r = store("epic", "update", "Fortnite2", env=dict(GENV, FAKE_EPIC_NEW="1", FAKE_EPIC_UPDATE_FAIL="1"))
ok(r.returncode == 1 and "Installation failed" in r.stderr, "legendary's failure (it exits 0) is a failure", r.stderr)
r = store("epic", "update", "Fortnite2", env=dict(GENV, FAKE_EPIC_NEW="1", FAKE_EPIC_UPDATE_EMPTY="1"))
linst = os.path.join(CONF, "legendary", "installed.json")
ok(r.returncode == 0 and json.load(open(linst))["Fortnite2"]["version"] == "v2",
   "a new version that changes no file (legendary: Download size is 0, exit 1) is updated", r.stderr)
# Multithreaded PhysX: what a cut-off run left is out before a store's tool changes or removes the game.
def cut_off(folder):
    files = {"PhysXLoader.dll": b"UnhobbleX", "PhysXLoader.dll.retroforge": b"the game's", "physx_par.txt": b"4\n"}
    for name, body in files.items():
        with open(os.path.join(folder, "Bin", name), "wb") as f:
            f.write(pe32 + body)
    with open(os.path.join(folder, "retroforge-physx.json"), "w") as f:
        json.dump({"places": {"Bin": "PhysXLoader.dll"}}, f)
seen = os.path.join(T, "seen.json")
store("epic", "install", "Phys1")
physdir = json.load(open(linst))["Phys1"]["install_path"]
for verb in ("update", "uninstall"):
    cut_off(physdir)
    r = store("epic", verb, "Phys1", env=dict(GENV, FAKE_EPIC_NEW="1", FAKE_SEE=seen))
    with open(os.path.join(physdir, "Bin", "PhysXLoader.dll"), "rb") as f:
        ok(r.returncode == 0 and json.load(open(seen)) == ["Bin/PhysXLoader.dll"] and f.read() == pe32 + b"the game's",
           f"epic {verb}: legendary finds the folder as it installed it, with the game's own PhysX loader", r.stderr + str(json.load(open(seen))))
os.makedirs(os.path.join(gamedir, "Bin"), exist_ok=True)
cut_off(gamedir)
r = store("gog", "update", "1", env=dict(GENV, FAKE_GOG_BUILD="b2"))
ok(r.returncode == 0 and "PhysXLoader.dll.retroforge" not in os.listdir(os.path.join(gamedir, "Bin"))
   and not os.path.exists(os.path.join(gamedir, "retroforge-physx.json")), "gog update: the same", r.stderr)
os.remove(os.path.join(gamedir, "Bin", "PhysXLoader.dll"))
back = json.load(open(linst))
back["Fortnite2"]["version"] = "v1"  # waiting again, for the store-wide update below
json.dump(back, open(linst, "w"))
store("auto-update", "off", env=GENV)
reset_calls()
r = store("update", "--scheduled", env=dict(GENV, FAKE_EPIC_NEW="1"))
st = json.load(open(os.path.join(STATE_RF, "update.json")))
ok(r.returncode == 0 and st.get("state") == "checked" and "Game Two" in st.get("waiting", [])
   and not [c for c in calls() if c[0] == "legendary" and "--update-only" in c],
   "automatic updates off: the scheduled run checks every store, installs nothing", str(st) + r.stderr)
store("auto-update", "on", env=GENV)
reset_calls()
r = store("update", env=dict(GENV, FAKE_EPIC_NEW="1"))
st = json.load(open(os.path.join(STATE_RF, "update.json")))
up = [c for c in calls() if c[0] == "legendary" and "--update-only" in c]
ok(r.returncode == 0 and st.get("state") == "done" and "Game Two" in st.get("updated", []) and st.get("waiting") == [] and up,
   "store update: Epic's waiting game updated, said in update.json", str(st) + r.stderr)
ok(json.load(open(os.path.join(CONF, "legendary", "installed.json")))["Fortnite2"]["version"] == "v2",
   "installed at Epic's newest version")

# ---- uninstall, sign-out -------------------------------------------------------------------------
CASE = "uninstall"
r = store("epic", "uninstall", "Fortnite2")
ok(r.returncode == 0 and {g["id"]: g["installed"] for g in json.loads(store("epic", "games").stdout)}["Fortnite2"] is False, "epic", r.stderr)
r = store("gog", "discard", "1")
ok(r.returncode == 1 and "Uninstall removes it" in r.stderr and os.path.isdir(gamedir), "gog discard: an installed game is not", r.stderr)
r = store("epic", "discard", "Fortnite2")
ok(r.returncode == 2 and "has no discard" in r.stderr, "epic has no discard (legendary keeps no unfinished install to name)", r.stderr)
r = store("gog", "uninstall", "1")
ok(r.returncode == 0 and not os.path.exists(gamedir) and json.loads(store("gog", "games").stdout)[0]["installed"] is False,
   "gog: the folder and the record go", r.stderr)
gog_support = os.path.join(DATA, "gog-support", "1")
gog_manifest = os.path.join(DATA, "gogdl", "heroic_gogdl", "manifests", "1")
for d in (os.path.join(gamedir, "BIN"), gog_support, os.path.dirname(gog_manifest)):
    os.makedirs(d, exist_ok=True)
open(os.path.join(gamedir, "BIN", "part.bin"), "w").close()
open(gog_manifest, "w").write("{}")
r = store("gog", "discard", "1")
ok(r.returncode == 0 and os.path.isdir(gamedir) and not os.path.exists(gog_support) and not os.path.exists(gog_manifest),
   "gog discard: a folder without gogdl's resume file is not taken for a partial download", r.stderr)
open(os.path.join(gamedir, ".gogdl-resume"), "w").close()
r = store("gog", "discard", "1")
ok(r.returncode == 0 and not os.path.exists(gamedir), "gog discard: the paused download's folder goes", r.stderr)
CASE = "listing retried"
for name in ("epic", "gog"):
    marker = os.path.join(T, f"failed-once-{name}")
    r = store(name, "games", env={"FAKE_FAIL_ONCE": marker})
    ok(r.returncode == 0 and "trying again (2/3)" in r.stderr and "as last listed" not in r.stderr
       and os.path.exists(marker) and json.loads(r.stdout or "[]"),
       f"{name}: a listing that fails once (a network stall) is tried again, and lists the library", r.stderr)

CASE = "refresh"
# The stored refresh token: GOG or Epic refusing it signs the store out (the Stores row then says
# Sign in) and is exit 3 (the library empties, an install says sign in); not reaching the store to
# use it is offline, and the library is the last one listed.
r = store("gog", "games", env={"FAKE_GOG_REFRESH": "unreached"})
ok(r.returncode == 0 and "as last listed" in r.stderr and json.loads(store("gog", "status").stdout)["signed_in"],
   "gog unreachable: the library as last listed, still signed in", r.stderr)
r = store("epic", "games", env={"FAKE_EPIC_REFRESH": "unreached"})
ok(r.returncode == 0 and "as last listed" in r.stderr and json.loads(store("epic", "status").stdout)["signed_in"],
   "epic unreachable: the library as last listed, still signed in", r.stderr)
r = store("gog", "games", env={"FAKE_GOG_REFRESH": "refused"})
ok(r.returncode == 3 and "sign in again" in r.stderr and r.stdout.strip() == "", "gog refuses the token: exit 3, no library", r.stderr)
ok(json.loads(store("gog", "status").stdout) == {"ready": True, "signed_in": False, "account": ""}
   and not os.path.exists(os.path.join(CONF, "gog-auth.json")), "and it is signed out here too")
ok(not os.path.exists(os.path.join(DATA, "gog-library.json")), "and the list kept for OGUI's next start is gone")
r = store("epic", "games", env={"FAKE_EPIC_REFRESH": "refused"})
ok(r.returncode == 3 and "sign in again" in r.stderr and r.stdout.strip() == "", "epic refuses the token: exit 3, no library", r.stderr)
ok(json.loads(store("epic", "status").stdout)["signed_in"] is False, "and it reads signed out (legendary cleared it)")
r = store("epic", "games")
ok(r.returncode == 3, "a signed-out store lists nothing: exit 3", r.stderr)

CASE = "guest Wi-Fi"
PORT_LOGIN = "http://localhost:1/login?mac=00&x=1"  # another host than the asked page's


def aruba(path):  # as the guest network the Pocket Max was on: a page that refreshes to itself, which redirects
    if "cmd=redirect" in path:
        return 302, {"Location": PORT_LOGIN}, ""
    return 200, {}, "<html><head>\n<meta http-equiv='refresh' content='1; url=/check?cmd=redirect&amp;arubalp=1'>\n</head></html>"


events, rc, err, asked = wifi(["portal", "portal", "full"], aruba)
log = chromium_log()
ok(rc == 0 and kinds(events) == ["open", "closed", "online"], "the login page opens, and closes once the internet is there", err)
ok(asked == ["/check", "/check?cmd=redirect&arubalp=1"] and f"--app={PORT_LOGIN}" in log["argv"],
   "Chromium opens the login page's own address, found behind the network's refresh and redirect", str(asked) + str(log.get("argv")))
ok("--disable-background-networking" in log["argv"] and [x for x in log["argv"] if x.startswith("--disable-features=")][-1].count("Https") == 3
   and not os.path.exists(log["profile"]), "no request of Chromium's own, no HTTPS tried first, and the profile is deleted", str(log["argv"]))
events, rc, err, asked = wifi(["full"], aruba)
ok(rc == 0 and kinds(events) == ["online"] and asked == [], "online already: nothing opens", str(events) + err)
events, rc, err, asked = wifi(["portal"], lambda _p: (200, {}, "<h1>Sign in here</h1>"), stop=lambda p: p.stdin.close())
ok(rc == 0 and kinds(events) == ["open", "closed"] and "--app=http://detectportal.firefox.com/canonical.html" in chromium_log()["argv"],
   "a login page put in place of any address opens at one that is never HTTPS-only; Cancel closes it, still offline", str(events) + err)
events, rc, err, asked = wifi(["portal"], lambda _p: (302, {"Location": "javascript:alert(1)"}, ""), stop=lambda p: p.stdin.close())
ok(rc == 0 and "--app=http://detectportal.firefox.com/canonical.html" in chromium_log()["argv"], "a redirect to no web address is not opened", err)

CASE = "sign-out"
with open(os.path.join(DATA, "gog-library.json"), "w") as f:
    f.write("[]")
ok(store("gog", "sign-out").returncode == 0 and json.loads(store("gog", "status").stdout)["signed_in"] is False, "gog")
ok(not os.path.exists(os.path.join(DATA, "gog-library.json")), "gog: the list kept for OGUI's next start goes")
ok(store("epic", "sign-out").returncode == 0 and json.loads(store("epic", "status").stdout)["signed_in"] is False, "epic")
CASE = "usage"
ok(store("nope", "games").returncode == 2 and store("gog", "install").returncode == 2, "a bad invocation is exit 2")

CASE = "concurrent writers"
# OGUI loads a store's library twice at once at startup; both `games` runs write <store>-games.json and
# <store>-library.json. Through one shared <file>.part, the second rename found it gone
# (FileNotFoundError, exit 1), and the plugin dropped every card of that store (issue #32).
WRITER = f"""
import importlib.machinery, importlib.util, sys, time
loader = importlib.machinery.SourceFileLoader("store", {STORE!r})
spec = importlib.util.spec_from_loader("store", loader); m = importlib.util.module_from_spec(spec); loader.exec_module(m)
start = float(sys.argv[2])
while time.time() < start:  # both at once: imported, then writing together
    pass
for i in range(3000):
    m.write_private(sys.argv[1], "x" * 4096)
"""
target = os.path.join(T, "race", "lib.json")
start = str(time.time() + 1.5)
procs = [subprocess.Popen([sys.executable, "-c", WRITER, target, start], env=BASE_ENV, stderr=subprocess.PIPE, text=True)
         for _ in range(2)]
errs = [(p.wait(timeout=60), p.stderr.read()) for p in procs]
ok(all(rc == 0 for rc, _ in errs) and open(target).read() == "x" * 4096
   and not [f for f in os.listdir(os.path.dirname(target)) if f.endswith(".part")],
   "two writers of one file at once both succeed, and leave no .part behind", " / ".join(e[-300:] for _, e in errs))

# ---- Xbox Cloud Gaming (xbox-cloud.plan.md) -------------------------------------------------------
NO_IRIS = os.path.join(T, "no-video-dec0")
XENV = {"LANG": "en_US.UTF-8", "LC_ALL": "", "LC_MESSAGES": "", "RETROFORGE_STORE_VIDEO_DECODER": NO_IRIS}
XPROFILE = os.path.join(DATA, "xbox", "profile")
XCATALOG = os.path.join(DATA, "xbox-catalog.json")

CASE = "xbox signed out"
r = store("xbox", "status", env=XENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"ready": True, "signed_in": False, "account": ""},
   "ready with no tool, not signed in", r.stdout + r.stderr)
r = store("xbox", "games", env=XENV)
ok(r.returncode == 3, "no library signed out (exit 3)", r.stderr)
r = store("xbox", "launch", "9AAAAAAAAAA1", env=XENV)
ok(r.returncode == 3 and "Settings > Stores" in r.stderr, "no stream signed out", r.stderr)
for verb in (["install", "9AAAAAAAAAA1"], ["uninstall", "9AAAAAAAAAA1"], ["game", "9AAAAAAAAAA1"]):
    r = store("xbox", *verb, env=XENV)
    ok(r.returncode == 2, f"no {verb[0]} (exit 2)", r.stderr)
r = store("xbox", "setup", env=XENV)
ok(r.returncode == 0 and r.stdout == "", "setup has nothing to do", r.stdout + r.stderr)

CASE = "xbox sign-in"
events, rc, err = sign_in("xbox", "xbox", env=XENV)
log = chromium_log()
argv = log.get("argv", [])
ok(kinds(events) == ["open", "closed", "code", "signed_in"] and events[-1].get("account") == "" and rc == 0,
   "done back on xbox.com's /play: not on a look-alike, plain http or a game page", str(events) + err[-300:])
events, rc, _ = sign_in("xbox", "xbox-play", env=XENV)
ok(kinds(events) == ["open", "closed", "code", "signed_in"] and rc == 0, "or on play.xbox.com, where xbox.com sends it on",
   str(events))
ok("--app=https://www.xbox.com/en-US/auth/msa?action=logIn&returnUrl=https%3A%2F%2Fwww.xbox.com%2Fen-US%2Fplay" in argv,
   "on xbox.com's own sign-in, back to /play", str(argv))
ok(log.get("profile") == XPROFILE and mode(XPROFILE) == 0o700 and os.path.exists(os.path.join(XPROFILE, "Cookies")),
   "in the kept profile, private, its cookies still there after", str(log.get("profile")))
account = os.path.join(CONF, "xbox-account.json")
ok(os.path.exists(account) and mode(account) == 0o600, "signed in is remembered, the player's only")
r = store("xbox", "status", env=XENV)
ok(json.loads(r.stdout).get("signed_in") is True, "status: signed in", r.stdout)

CASE = "xbox games"
del SEEN[:]
r = store("xbox", "games", env=XENV)
games = json.loads(r.stdout) if r.returncode == 0 else []
ok([g["id"] for g in games] == ["remoteplay", "9AAAAAAAAAA1", "9AAAAAAAAAA2"],
   "Remote Play first, then titled products a browser streams, in the catalog's order",
   r.stdout + r.stderr[-300:])
ok(games and all(g["installed"] is True and g["cloud"] is True for g in games), "each played from the cloud: installed, cloud")
ok(len(games) == 3 and games[1]["art"] == {"portrait": "https://img.ms/p1?w=360", "landscape": "https://img.ms/t1?w=800",
                                 "hero": "https://img.ms/h1?w=1600"} and games[2]["art"] == {"portrait": "https://img.ms/p2?w=360"},
   "art as https at the card's size, only what the product has", str(games[:2]))
shipped = (games[0]["art"] if games else {})
ok(sorted(shipped) == ["hero", "landscape", "logo", "portrait"]
   and all(p.startswith("/usr/share/retroforge/stores/art/") and os.path.isfile(os.path.join(ROOT, "rootfs/overlay" + p))
           for p in shipped.values()),
   "Remote Play: the image's own art for every layout, in the folder the plugin reads in place", str(shipped))
posted = [b for path, b in SEEN if path == XBOX_PRODUCTS]
ok(len(posted) == 1 and json.loads(posted[0])["Products"] == XBOX_IDS, "details asked once, for every listed id", str(SEEN))
ok(mode(XCATALOG) == 0o600 and os.path.exists(os.path.join(DATA, "xbox-library.json")), "catalog cached, the library for `art`")
del SEEN[:]
r = store("xbox", "games", env=XENV)
ok(r.returncode == 0 and json.loads(r.stdout) == games and SEEN == [], "within a day: from the cache, nothing asked", str(SEEN))
cache = json.load(open(XCATALOG))
cache["listed"] -= 2 * 86400
json.dump(cache, open(XCATALOG, "w"))
ROUTES[XBOX_SIGL] = [{"id": i} for i in XBOX_IDS + ["9AAAAAAAAAA5"]]
XBOX_DETAILS["9AAAAAAAAAA5"] = {"ProductTitle": "Cloud Five", "XCloudOfferings": WEB}
del SEEN[:]
r = store("xbox", "games", env=XENV)
posted = [json.loads(b)["Products"] for path, b in SEEN if path == XBOX_PRODUCTS]
ok(r.returncode == 0 and [g["id"] for g in json.loads(r.stdout)][-1] == "9AAAAAAAAAA5" and posted == [["9AAAAAAAAAA5"]],
   "a day old: listed again, details only for the new id", str(posted) + r.stderr[-300:])
cache = json.load(open(XCATALOG))
cache["listed"] -= 2 * 86400
json.dump(cache, open(XCATALOG, "w"))
r = store("xbox", "games", env=dict(XENV, RETROFORGE_STORE_API="http://127.0.0.1:9"))
ok(r.returncode == 0 and len(json.loads(r.stdout)) == 4 and "cached one stays" in r.stderr, "unreachable: the cached catalog",
   r.stderr[-300:])
r = store("xbox", "games", env=dict(XENV, LANG="en_GB.UTF-8", RETROFORGE_STORE_API="http://127.0.0.1:9"))
ok(r.returncode == 4, "another market is not served from this one's cache", r.stderr[-300:])

CASE = "xbox launch"
if os.path.exists(CHROME_LOG):
    os.remove(CHROME_LOG)
r = store("xbox", "launch", "9AAAAAAAAAA1", env=XENV)
log = chromium_log()
argv = log.get("argv", [])
ok(r.returncode == 0 and "--app=https://play.xbox.com/stream/9AAAAAAAAAA1/cloud-one-deluxe" in argv,
   "Chromium on the game's stream page on play.xbox.com, its title as the slug", str(argv) + r.stderr[-300:])
ok(f"--user-data-dir={XPROFILE}" in argv and "--remote-debugging-pipe" not in argv
   and "--disable-blink-features=AutomationControlled" not in argv, "in the signed-in profile, not driven", str(argv))
ok("--autoplay-policy=no-user-gesture-required" in argv and "--start-fullscreen" in argv
   and "--force-device-scale-factor=1.5" in argv, "fullscreen, sound without a tap, at the screen's scale", str(argv))
ok(log.get("oom") == "900" and log.get("core") == 0, "as a store game: the OOM killer's first choice, no core file", str(log))
ok(log.get("parent", [None])[0] != "SteamLaunch" and "as app" not in r.stderr,
   "outside OGUI the helper becomes Chromium", str(log.get("parent")))
os.remove(CHROME_LOG)
REAPER = "import subprocess, sys; sys.exit(subprocess.call(sys.argv[4:]))"
r = subprocess.run([sys.executable, "-c", REAPER, "SteamLaunch", "AppId=4242", "--", sys.executable, STORE, "xbox", "launch",
                    "9AAAAAAAAAA1"], env=dict(BASE_ENV, **XENV), text=True, capture_output=True, timeout=60)
log = chromium_log()
ok(r.returncode == 0 and "as app 4242" in r.stderr and log.get("parent", [""])[-2:] == ["xbox", "launch"],
   "launched by OGUI's reaper: Chromium is the helper's child, to give its windows the reaper's app id",
   str(log.get("parent")) + r.stderr[-300:])
ok(log.get("oom") == "900" and r.stderr.count("windows not given app") <= 1, "still the OOM killer's first; no X: said once",
   r.stderr[-300:])
ok(not [a for a in log.get("argv", []) if a.startswith(("--render-node-override", "--use-angle"))] and log.get("va") is None,
   "no Iris decoder: no hardware decode", str(log.get("argv")))
IRIS = os.path.join(T, "video-dec0")
NODES = os.path.join(T, "dri")
os.makedirs(NODES)
for f in (IRIS, os.path.join(NODES, "renderD129"), os.path.join(NODES, "renderD128")):
    open(f, "w").close()
os.remove(CHROME_LOG)
r = store("xbox", "launch", "9AAAAAAAAAA1", env=dict(XENV, RETROFORGE_STORE_VIDEO_DECODER=IRIS,
                                                     RETROFORGE_STORE_RENDER_NODES=os.path.join(NODES, "renderD*")))
log = chromium_log()
argv = log.get("argv", [])
ok(r.returncode == 0 and f"--render-node-override={NODES}/renderD128" in argv and "--use-angle=vulkan" in argv
   and any(a.startswith("--enable-features=") and "VulkanFromANGLE" in a and "VaapiIgnoreDriverChecks" in a for a in argv)
   and "hardware decode" in r.stderr, "an Iris decoder: VA-API decode on the first render node, drawn with Vulkan",
   str(argv) + r.stderr[-200:])
ok(log.get("va") == "qcom" and log.get("copy") == "cpu", "through qcom-va-driver, copying on the CPU", str(log))
os.remove(CHROME_LOG)
r = store("xbox", "launch", "9AAAAAAAAAA1", env=dict(XENV, RETROFORGE_STORE_VIDEO_DECODER=IRIS,
                                                     RETROFORGE_STORE_RENDER_NODES=os.path.join(T, "none", "renderD*")))
ok(r.returncode == 0 and "--use-angle=vulkan" not in chromium_log().get("argv", []), "no render node: no hardware decode")
os.remove(CHROME_LOG)
r = store("xbox", "launch", "remoteplay", env=XENV)
ok(r.returncode == 0 and "--app=https://play.xbox.com/remoteplay" in chromium_log().get("argv", []),
   "Remote Play: play.xbox.com's Remote Play page", r.stderr[-200:])
r = store("xbox", "launch", "../../etc", env=XENV)
ok(r.returncode == 2, "an id that is not a product's is refused", r.stderr)

CASE = "xbox sign-out"
r = store("xbox", "sign-out", env=XENV)
ok(r.returncode == 0 and not os.path.exists(XPROFILE) and not os.path.exists(account), "the profile and the sign-in are gone")
r = store("xbox", "status", env=XENV)
ok(json.loads(r.stdout).get("signed_in") is False, "status: signed out", r.stdout)

# ---- Steam, through steamcli -----------------------------------------------------------------------
STEAM_ROOT_T = os.path.join(T, "steamroot")
SC_CONF = os.path.join(HOME, ".config", "steamcli")
SC_HANG = os.path.join(FAKE, "steamcli.hang")
SC_OFFLINE = os.path.join(FAKE, "steamcli.offline")
SC_CERT = os.path.join(FAKE, "steamcli.cert")
SC_ANSWERS = os.path.join(FAKE, "steamcli.answers")
STEAMCLI = script("steamcli", r'''
import signal, time
call(os.environ.get("STEAMCLI_TOKEN_STORE", ""))
a = sys.argv[1:]
lib = a[a.index("--library") + 1] if "--library" in a else None
a = [x for i, x in enumerate(a) if x not in ("--json", "--library") and (i == 0 or sys.argv[1:][i - 1] != "--library")]
conf = os.path.join(os.environ["XDG_CONFIG_HOME"], "steamcli")
def out(**ev):
    print(json.dumps(ev), flush=True)
def fail(code, msg, **more):
    out(type="error", code=code, message=msg, exit=1, **more)
    sys.exit(1)
space = os.environ.get("FAKE_SC_SPACE")  # "app id,needed,free,others": what of it does not fit
if space:
    app, *space = [int(n) for n in space.split(",")]
    space = dict(zip(("needed", "free", "others"), space), keep_free=int(os.environ["STEAMCLI_KEEP_FREE"]))
if os.path.exists(''' + repr(SC_CERT) + r'''):
    fail("network", "could not reach Steam: websocket: IO error: invalid peer certificate: certificate not valid yet")
if a[0] == "login":
    for png in ("UE5HMQ==", "UE5HMQ==", "UE5HMg=="):
        out(type="login", url="http://127.0.0.1:1/", qr_url="https://s.team/q/1/1", qr_png=png,
            status={"state": "waiting", "qr_url": "https://s.team/q/1/1", "error": None})
    out(type="login", status={"state": "approve", "email": False})
    if os.path.exists(''' + repr(SC_HANG) + r'''):
        signal.signal(signal.SIGINT, lambda *_: fail("cancelled", "cancelled"))
        time.sleep(30)
        sys.exit(9)
    os.makedirs(conf, exist_ok=True)
    json.dump({"account_name": "player", "steam_id": 7, "refresh_token": "secret"}, open(os.path.join(conf, "credentials.json"), "w"))
    out(type="result", command="login", data={"account_name": "player", "steam_id": 7, "saved_to": conf})
elif a[0] == "logout":
    try:
        os.remove(os.path.join(conf, "credentials.json"))
    except OSError:
        pass
    out(type="result", command="logout", data={"removed": True})
elif a[:2] == ["apps", "list"]:
    if os.path.exists(''' + repr(SC_OFFLINE) + r'''):
        fail("network", "no route to host")
    answers = ''' + repr(SC_ANSWERS) + r'''
    if os.path.exists(answers):  # the next answers' app ids, one list a call
        left = json.load(open(answers))
        ids = left.pop(0)
        json.dump(left, open(answers, "w"))
        out(type="result", command="apps list", data=[{"app_id": i, "name": f"Game {i}", "kind": "game"} for i in ids])
        sys.exit(0)
    out(type="result", command="apps list", data=[
        {"app_id": 10, "name": "Owned One", "kind": "game", "os_list": ["windows"],
         "art": {"portrait": "https://cdn.example/steam/apps/10/portrait.png?t=1", "header": "", "hero": "file:///etc/x",
                 "logo": 7}},
        {"app_id": 20, "name": "Owned Two", "kind": "Game", "os_list": ["windows", "linux"]},
        {"app_id": 30, "name": "Some Tool", "kind": "tool", "os_list": ["windows"]},
        {"app_id": 440, "name": "Installed", "kind": "game", "os_list": ["windows"],
         "art": {"portrait": "https://cdn.example/steam/apps/440/abc/library_600x900.jpg"}}])
elif a[0] == "install":
    if a[1] == "99":
        fail("unknown_app", "app 99 is not in your library")
    if space and a[1] == str(app):
        fail("no_space", "not enough disk space: as steamcli says it", space=space)
    if os.path.exists(os.environ.get("FAKE_SC_LOCK", "/nonexistent")):  # the update run holds the game
        fail("busy", f"another steamcli is already working on app {a[1]}")
    if os.environ.get("FAKE_SC_CHECKING"):  # a resumed download: its files checked first
        out(type="progress", app_id=int(a[1]), name="g", phase="checking", fraction=0.9, downloaded=0,
            download_total=0, written=0, write_total=0, bytes_per_sec=0)
    for f in (0.25, 0.5, 1.0):
        out(type="progress", app_id=int(a[1]), name="g", phase="downloading", fraction=f, downloaded=0,
            download_total=0, written=0, write_total=0, bytes_per_sec=0)
    os.makedirs(os.path.join(lib, "steamapps"), exist_ok=True)
    acf = os.path.join(lib, "steamapps", f"appmanifest_{a[1]}.acf")
    want = a[a.index("--os") + 1] if "--os" in a else "windows"
    have = open(acf).read().split("// os ")[-1].strip() if os.path.exists(acf) and "// os " in open(acf).read() else want
    if have != want and "--replace" not in a:
        fail("os_change", f"the {have} version is installed")
    open(acf, "w").write('"AppState"\n{\n"StateFlags" "4"\n}\n// os ' + want + '\n')
    if a[1] == "1070560" and os.environ.get("RETROFORGE_STEAM_SCOUT"):
        if os.path.exists(os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])), "steamcli.noscout")):
            fail("network", "could not reach Steam")
        run = os.path.join(os.environ["RETROFORGE_STEAM_SCOUT"], "steam-runtime", "run.sh")
        os.makedirs(os.path.dirname(run), exist_ok=True)
        open(run, "w").close()
    if a[1] == "3127680" and os.environ.get("RETROFORGE_STEAM_FEX"):
        fex = os.path.join(os.environ["RETROFORGE_STEAM_FEX"], "usr", "bin", "FEX")
        os.makedirs(os.path.dirname(fex), exist_ok=True)
        open(fex, "w").close()
        os.chmod(fex, 0o755)
    out(type="result", command="install", data={"app_id": int(a[1])})
elif a[0] == "update" and "--check" in a:
    if os.path.exists(os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])), "steamcli.nocheck")):
        out(type="error", code="usage", message="unexpected argument '--check' found", exit=2)
        sys.exit(2)
    out(type="result", command="update", data=[{"app_id": 10, "name": "Owned One", "update": True},
                                               {"app_id": 11, "name": "Owned Two", "update": False}])
elif a[0] == "update":
    pidfile = os.path.join(os.environ["XDG_RUNTIME_DIR"], "retroforge", "update.pid")
    call("pid=" + open(pidfile).read().strip())
    if space:  # refused before any progress; the command's own error follows its result
        out(type="result", command="update", data=[{"app_id": app, "error": "not enough disk space: as steamcli says it", "space": space}])
        fail("failed", "1 of 1 updates failed")
    out(type="progress", app_id=10, name="Owned One", phase="done", fraction=1.0, downloaded=0,
        download_total=0, written=0, write_total=0, bytes_per_sec=0)
    out(type="result", command="update", data=[{"app_id": 10, "outcome": {"up_to_date": False}}])
elif a[0] == "uninstall":
    os.remove(os.path.join(lib, "steamapps", f"appmanifest_{a[1]}.acf"))
    out(type="result", command="uninstall", data={"app_id": int(a[1])})
''')
STEAM_LIB = script("steam-library", 'call()\nprint(json.dumps({"games": [{"appid": 440, "name": "Installed", "installed": True, "dir": "/lib/Installed"}], "owned_known": False}))\n')
SD_BUILD = os.path.join(FAKE, "steam-direct.build")  # what the fake's `build` prints
SD_BRANCH = os.path.join(FAKE, "steam-direct.branch")  # what the fake's `branch` prints
STEAM_DIRECT = script("steam-direct", "call()\nif sys.argv[1] == 'build' and os.path.exists(" + repr(SD_BUILD) + "):\n"
                      "    print(open(" + repr(SD_BUILD) + ").read().strip())\n"
                      "if sys.argv[1] == 'branch' and os.path.exists(" + repr(SD_BRANCH) + "):\n"
                      "    print(open(" + repr(SD_BRANCH) + ").read().strip())\n")
SENV = {"RETROFORGE_STEAMCLI": STEAMCLI, "RETROFORGE_STEAM_LIBRARY_CLI": STEAM_LIB, "RETROFORGE_STEAM_DIRECT_CLI": STEAM_DIRECT,
        "RETROFORGE_STEAM_ROOT": STEAM_ROOT_T, "XDG_CACHE_HOME": os.path.join(HOME, ".cache")}
OWNED = os.path.join(HOME, ".cache", "retroforge", "steamcli-owned.json")


def steamcli_calls():
    return [c[1:] for c in calls() if c[0] == "steamcli"]


CASE = "steam status"
r = store("steam", "status", env=SENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"ready": True, "signed_in": False, "account": ""}, "steamcli there, signed out", r.stdout + r.stderr)
r = store("steam", "status", env=dict(SENV, RETROFORGE_STEAMCLI=os.path.join(FAKE, "none")))
ok(json.loads(r.stdout).get("ready") is False, "no steamcli: not ready", r.stdout)
r = store("steam", "games", env=SENV)
ok(r.returncode == 3, "games signed out: not signed in (3)", r.stderr)
r = store("steam", "owned", env=SENV)
ok(r.returncode == 3, "owned signed out: not signed in (3)", r.stderr)

CASE = "steam: the clock"
# A fresh card's clock is as old as the image until timesyncd has synced it (Retroid Pocket Duo,
# 2026-12-08): Steam's TLS refused it ("certificate not valid yet").
TSD = os.path.join(T, "timesync")
os.makedirs(TSD, exist_ok=True)
reset_calls()
start = time.monotonic()
r = store("steam", "sign-in", env=dict(SENV, RETROFORGE_TIMESYNC_DIR=TSD, RETROFORGE_CLOCK_WAIT="1"))
took = time.monotonic() - start
ok(r.returncode == 4 and "the clock is not set yet" in r.stderr and not steamcli_calls() and took < 10,
   "not synced within RETROFORGE_CLOCK_WAIT s: offline (4), the clock named, steamcli not run", f"rc={r.returncode} {r.stderr}")
open(os.path.join(TSD, "synchronized"), "w").close()
open(SC_CERT, "w").close()
proc = subprocess.Popen([sys.executable, STORE, "steam", "sign-in"], env=dict(BASE_ENV, **SENV, RETROFORGE_TIMESYNC_DIR=TSD),
                        text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
out, err = proc.stdout.read(), proc.stderr.read()  # stdin held open until it ends: closed is the plugin's Cancel
proc.wait()
proc.stdin.close()
ok(proc.returncode == 4 and "the clock is not set yet" in err and steamcli_calls(),
   "synced, steamcli runs; its certificate-not-valid-yet error reads as the clock too", f"rc={proc.returncode} {err}")
os.remove(SC_CERT)

CASE = "steam sign-in"
reset_calls()
proc = subprocess.Popen([sys.executable, STORE, "steam", "sign-in"], env=dict(BASE_ENV, **SENV), text=True,
                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
out, err = proc.stdout.read(), proc.stderr.read()
proc.wait()
proc.stdin.close()
ev = [json.loads(l) for l in out.splitlines()]
ok(proc.returncode == 0 and ev == [{"event": "qr", "png": "UE5HMQ=="}, {"event": "qr", "png": "UE5HMg=="}, {"event": "approve"},
                                   {"event": "signed_in", "account": "player"}],
   "each new QR code once, the phone's approval, then whom it signed in", out + err)
ok(steamcli_calls() == [["--json", "login", "file"]], "steamcli's login, kept in its file (no keyring)", str(steamcli_calls()))
r = store("steam", "status", env=SENV)
ok(json.loads(r.stdout) == {"ready": True, "signed_in": True, "account": "player"} and "secret" not in r.stdout,
   "status: signed in as the account (the token never printed)", r.stdout)

CASE = "steam sign-in cancel"
open(SC_HANG, "w").close()
proc = subprocess.Popen([sys.executable, STORE, "steam", "sign-in"], env=dict(BASE_ENV, **SENV), text=True,
                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
first = proc.stdout.readline()
time.sleep(0.5)
proc.stdin.close()  # the plugin's Cancel
timer = threading.Timer(20, proc.kill)
timer.start()
rest, err = proc.stdout.read(), proc.stderr.read()
proc.wait()
timer.cancel()
ok(json.loads(first).get("event") == "qr" and proc.returncode == 1 and "signed_in" not in rest and "cancelled" in err,
   "stdin closed: steamcli stopped, no sign-in", f"rc={proc.returncode} {rest} {err}")
os.remove(SC_HANG)

CASE = "steam games"
reset_calls()
r = store("steam", "games", env=SENV)
g = {x["appid"]: x for x in json.loads(r.stdout)["games"]} if r.returncode == 0 else {}
ok(sorted(g) == [10, 20, 440] and g[440]["installed"] is True and g[10]["installed"] is False and g[20]["name"] == "Owned Two",
   "the installed games, then the account's others; no tools", r.stdout + r.stderr)
ok(json.loads(r.stdout).get("owned_known") is True and mode(OWNED) == 0o600, "owned known, the list kept (0600)")
ok(g.get(10, {}).get("art") == {"portrait": "https://cdn.example/steam/apps/10/portrait.png?t=1"} and g.get(20, {}).get("art") == {},
   "each game with steamcli's art: its https URLs only, {} without any", r.stdout)
ok(g.get(440, {}).get("art") == {"portrait": "https://cdn.example/steam/apps/440/abc/library_600x900.jpg"},
   "an installed game (steam-library's) gets the account list's art too", r.stdout)
with open(OWNED, "w") as f:
    json.dump([{"appid": 10, "name": "Owned One"}], f)
reset_calls()
r = store("steam", "games", env=SENV)
g = {x["appid"]: x for x in json.loads(r.stdout)["games"]} if r.returncode == 0 else {}
ok(any("apps" in c for c in steamcli_calls()) and g.get(10, {}).get("art", {}).get("portrait", "").endswith("10/portrait.png?t=1"),
   "a list kept before steamcli gave art: listed again, within 6 h too", str(steamcli_calls()) + r.stdout)
reset_calls()
store("steam", "games", env=SENV)
ok(not any("apps" in c for c in steamcli_calls()), "listed again within 6 h: from the kept list", str(steamcli_calls()))
os.utime(OWNED, (time.time() - 7 * 3600,) * 2)
open(SC_OFFLINE, "w").close()
r = store("steam", "games", env=SENV)
ok(r.returncode == 0 and 10 in {x["appid"] for x in json.loads(r.stdout)["games"]} and "stay as last listed" in r.stderr,
   "an old list and no network: the old list", r.stderr)
os.remove(OWNED)
r = store("steam", "games", env=SENV)
ok(r.returncode == 4, "no list and no network: offline (4)", r.stderr)
os.remove(SC_OFFLINE)

CASE = "steam owned"
# A game bought while the kept list is fresh: `games` serves the kept list for 6 h, so the Steam tab,
# opened, runs `owned` in the background and reloads when it says changed (Braid, Air X 2026-12-10).
store("steam", "games", env=SENV)
kept = [g for g in json.load(open(OWNED)) if g["appid"] != 20]  # Owned Two not yet bought
with open(OWNED, "w") as f:
    json.dump(kept, f)
reset_calls()
r = store("steam", "owned", env=SENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"changed": True} and any("apps" in c for c in steamcli_calls()),
   "a game bought since the kept list: listed again, changed", r.stdout + r.stderr)
r = store("steam", "games", env=SENV)
ok(20 in {x["appid"] for x in json.loads(r.stdout)["games"]} and mode(OWNED) == 0o600,
   "games then has it, from the kept list (0600)", r.stdout)
r = store("steam", "owned", env=SENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"changed": False}, "listed again, nothing new: not changed", r.stdout)
open(SC_OFFLINE, "w").close()
before = open(OWNED).read()
r = store("steam", "owned", env=SENV)
ok(r.returncode == 4 and open(OWNED).read() == before, "no network: offline (4), the kept list as it was", r.stderr)
os.remove(SC_OFFLINE)

CASE = "steam owned, a short answer"
# An empty answer to the listing the Steam tab starts as it opens dropped every game and the tab
# (reproduced with a fake 1,600-game account, 2026-12-24).
ALL = list(range(1000, 2600))


def listing(verb, kept, *answers):
    """(result, app ids kept after, answers not asked for) of `store steam <verb>` over a kept list."""
    if kept is None:
        if os.path.exists(OWNED):
            os.remove(OWNED)
    else:
        with open(OWNED, "w") as f:
            json.dump([{"appid": i, "name": f"Game {i}", "art": {}} for i in kept], f)
    json.dump(answers, open(SC_ANSWERS, "w"))
    res = store("steam", verb, env=SENV)
    left = json.load(open(SC_ANSWERS))
    os.remove(SC_ANSWERS)
    return res, [g["appid"] for g in json.load(open(OWNED))] if os.path.exists(OWNED) else None, left


r, now, left = listing("owned", ALL, [], [])
ok(r.returncode == 1 and now == ALL and not left, "none, twice: failed, the kept list as it was", r.stdout + r.stderr)
r, now, left = listing("owned", ALL, ALL[:10], ALL)
ok(r.returncode == 0 and json.loads(r.stdout) == {"changed": False} and now == ALL, "10 of 1,600, then all: all", r.stdout + r.stderr)
r, now, left = listing("owned", ALL, ALL[:10], ALL[5:30])
ok(r.returncode == 1 and now == ALL, "two short answers that differ: failed, the kept list as it was", r.stdout + r.stderr)
r, now, left = listing("owned", ALL, ALL[:10], ALL[:10])
ok(r.returncode == 0 and now == ALL[:10], "the same short answer twice: taken", r.stdout + r.stderr)
r, now, left = listing("owned", ALL, ALL[1:], [])
ok(r.returncode == 0 and now == ALL[1:] and left == [[]], "a game refunded: taken, asked once", r.stdout + r.stderr)
r, now, left = listing("games", None, [])
ok(r.returncode == 0 and now is None, "a first answer with none is not kept", r.stdout + r.stderr)
r, now, left = listing("games", [], ALL)
ok(r.returncode == 0 and now == ALL, "an empty kept list: listed again within 6 h", r.stdout[:200] + r.stderr)
os.remove(OWNED)

CASE = "steam install"
reset_calls()
open(COMPAT_LOG, "w").close()
r = store("steam", "install", "10", env=SENV)
p = percents(r.stdout)
ok(r.returncode == 0 and p == sorted(p) and p[-1] == 100 and 20 in p and 40 in p and 80 in p, "N% from steamcli's progress, 100% once ready", r.stdout + r.stderr)
sc = steamcli_calls()
ok(["--json", "--library", STEAM_ROOT_T, "install", "10", "--os", "windows", "--replace", "file"] in sc,
   "the Windows build, into Steam's own library", str(sc))
ok(["--json", "--library", STEAM_ROOT_T, "shaders", "fetch", "10", "file"] in sc, "with Steam's shader pre-cache", str(sc))
ok(os.path.isfile(os.path.join(STEAM_ROOT_T, "steamapps", "appmanifest_10.acf")), "Steam's app manifest written")
ok(compat_calls() == ["install --wait"] and ["steam-direct", "check", "10"] in calls() and ["steam-direct", "build", "10"] in calls(),
   "then Proton, and its launch entries cached", str(compat_calls()) + str(calls()[-2:]))
open(SD_BRANCH, "w").write("beta\n")
reset_calls()
r = store("steam", "install", "10", env=SENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "install", "10", "--os", "windows", "--replace", "--branch", "beta", "file"] in steamcli_calls(),
   "the branch picked in Game settings, asked of steamcli", str(steamcli_calls()))
os.remove(SD_BRANCH)
r = store("steam", "install", "99", env=SENV)
ok(r.returncode == 1 and "not in your library" in r.stderr.splitlines()[-1], "steamcli's error is the reason", r.stderr)
def no_room(needed, free, others=0):
    return dict(SENV, FAKE_SC_SPACE=f"10,{needed},{free},{others}", XDG_RUNTIME_DIR=ROOM_RUN)


acf10 = os.path.join(STEAM_ROOT_T, "steamapps", "appmanifest_10.acf")
os.remove(acf10)
reset_calls()
open(COMPAT_LOG, "w").close()
r = store("steam", "install", "10", env=no_room(120 * GB + 400 * MB, 31 * GB + 800 * MB))
ok(r.returncode == 1 and said(r) == "store: not enough space: it needs 120.4 GB plus 2 GB kept free for saves, and 31.8 GB is free",
   "a game that does not fit: steamcli told to leave 2 GB, its figures said", r.stderr)
ok(len([c for c in steamcli_calls() if "install" in c]) == 1 and "trying again" not in r.stderr and compat_calls() == [],
   "not tried again, no Proton with it", str(steamcli_calls()) + r.stderr)
open(acf10, "w").write('"AppState"\n{\n"StateFlags" "1026"\n}\n')
r = store("steam", "install", "10", env=no_room(20 * GB, 10 * GB))
ok("it needs 20 GB plus 2 GB" in said(r), "an unfinished install resumed: 2 GB stay free too", r.stderr)
open(acf10, "w").write('"AppState"\n{\n"StateFlags" "1030"\n}\n')
r = store("steam", "install", "10", env=no_room(20 * GB, 10 * GB, 3 * GB))
ok("it needs 20 GB, 3 GB for the download already running plus 256 MB" in said(r), "an installed game's update: 256 MB; Steam's running download said", r.stderr)
other = subprocess.Popen(["sleep", "60"])
open(os.path.join(NOTES, f"{other.pid}-gog"), "w").write(str(5 * GB))
open(os.path.join(NOTES, f"{other.pid}-steam"), "w").write(str(7 * GB))  # steamcli counts Steam's itself
r = store("steam", "install", "10", env=no_room(20 * GB, 10 * GB))
other.kill()
other.wait()
ok("it needs 20 GB, 5 GB for the download already running plus 256 MB" in said(r), "and a GOG or Epic download steamcli cannot see", r.stderr)
open(acf10, "w").write('"AppState"\n{\n"StateFlags" "4"\n}\n// os windows\n')
r = store("steam", "install", "../1", env=SENV)
ok(r.returncode == 2, "an id that is not a number is refused")

CASE = "steam build"
# The build `steam-direct build` names (Steam's, or the player's choice), which steamcli puts in place of the
# other one; a Linux build brings Valve's FEX tool and the x86 guest.
GUEST_T = os.path.join(HOME, "guest-t")
FEX_T = os.path.join(STEAM_ROOT_T, "steamapps", "common", "FEX-Emu")
GUEST_HELPER = script("steam-x86-guest", "call()\nd = os.environ['RETROFORGE_STEAM_X86_GUEST_DIR']\nos.makedirs(d, exist_ok=True)\n"
                      "os.path.lexists(os.path.join(d, 'current')) or os.symlink('image', os.path.join(d, 'current'))\n")
SCOUT_T = os.path.join(STEAM_ROOT_T, "steamapps", "common", "SteamLinuxRuntime")
LENV = dict(SENV, RETROFORGE_STEAM_X86_GUEST_DIR=GUEST_T, RETROFORGE_STEAM_X86_GUEST_HELPER=GUEST_HELPER, RETROFORGE_STEAM_FEX=FEX_T,
            RETROFORGE_STEAM_SCOUT=SCOUT_T)
BUILDS_T = os.path.join(HOME, ".config", "retroforge", "steam-builds.json")
os.makedirs(os.path.dirname(BUILDS_T), exist_ok=True)
open(BUILDS_T, "w").write('{"10": "windows"}')
reset_calls()
open(COMPAT_LOG, "w").close()
open(SD_BUILD, "w").write("linux\n")
r = store("steam", "install", "10", env=dict(LENV, **no_room(60 * GB, 10 * GB)))
sc = steamcli_calls()
ok(r.returncode == 1 and said(r) == "store: not enough space: it needs 60 GB plus 2 GB kept free for saves, and 10 GB is free"
   and not any("uninstall" in c for c in sc) and len(sc) == 1 and open(acf10).read().endswith("// os windows\n")
   and not any("built" in c for c in calls()),
   "a build that does not fit in place of the one installed: an install's 2 GB, and that one stays", r.stderr + str(sc))
reset_calls()
r = store("steam", "install", "10", env=LENV)
sc = steamcli_calls()
ok(r.returncode == 0 and not any("uninstall" in c for c in sc) and "in place of the one installed" in r.stderr
   and ["--json", "--library", STEAM_ROOT_T, "install", "10", "--os", "linux", "--replace", "file"] in sc,
   "the Windows build in: steamcli puts the Linux one in its place", r.stderr + str(sc))
ok(["--json", "--library", STEAM_ROOT_T, "install", "3127680", "--os", "linux", "file"] in sc
   and ["steam-x86-guest", "fetch", "--wait"] in calls() and compat_calls() == [],
   "with Valve's FEX tool and the x86 guest, and no Proton", str(sc) + str(calls()))
ok(["--json", "--library", STEAM_ROOT_T, "install", "1070560", "--os", "linux", "file"] in sc
   and os.path.isfile(os.path.join(SCOUT_T, "steam-runtime", "run.sh")),
   "and Steam's scout runtime (app 1070560), which the Linux build runs in", str(sc))
ok(["steam-direct", "built", "10", "linux"] in calls(), "the build recorded", str(calls()))
ok(not any("shaders" in c for c in sc), "no shader pre-cache for a Linux build (FEX)", str(sc))
reset_calls()
r = store("steam", "install", "10", env=LENV)
sc = steamcli_calls()
ok(r.returncode == 0 and not any("uninstall" in c for c in sc) and not any("3127680" in c for c in sc)
   and not any("1070560" in c for c in sc),
   "again (an update): nothing removed, the FEX tool and the scout runtime kept", str(sc))
shutil.rmtree(SCOUT_T)
NOSCOUT = os.path.join(FAKE, "steamcli.noscout")
open(NOSCOUT, "w").close()
reset_calls()
r = store("steam", "install", "10", env=LENV)
ok(r.returncode == 0 and "did not install" in r.stderr and "runs without it" in r.stderr
   and ["steam-direct", "built", "10", "linux"] in calls(),
   "a scout runtime that does not download: said, and the game still installed", r.stderr)
os.remove(NOSCOUT)
open(SD_BUILD, "w").write("\n")
reset_calls()
r = store("steam", "install", "10", env=LENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "install", "10", "--os", "windows", "--replace", "file"] in steamcli_calls()
   and ["steam-direct", "built", "10", "windows"] in calls(), "a game steam-direct knows nothing of: Windows", r.stderr)
os.remove(SD_BUILD)
os.remove(BUILDS_T)

CASE = "steam uninstall"
reset_calls()
r = store("steam", "uninstall", "10", env=SENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "uninstall", "10", "--yes", "file"] in steamcli_calls()
   and not os.path.exists(os.path.join(STEAM_ROOT_T, "steamapps", "appmanifest_10.acf")), "removed from Steam's library", r.stderr)

CASE = "steam update"
RUNDIR = os.path.join(T, "run")
os.makedirs(RUNDIR, exist_ok=True)
UENV = dict(SENV, XDG_RUNTIME_DIR=RUNDIR, RETROFORGE_STEAM_GAME_PATTERN="rf-test-no-game-zz9")
reset_calls()
r = store("update", env=UENV)
up = [c for c in steamcli_calls() if "update" in c]
ok(r.returncode == 0 and up[:2] == [["--json", "--library", STEAM_ROOT_T, "update", "--check", "--all", "file"],
                                    ["--json", "--library", STEAM_ROOT_T, "update", "10", "file"]]
   and "updated: Owned One" in r.stderr, "checked first, then only the games with an update, in Steam's library; what it updated is said",
   str(up) + r.stderr)
UPDATES = os.path.join(HOME, ".local", "state", "retroforge", "steam-updates.json")
uw = json.load(open(UPDATES))
ok(uw.get("checked") and [(a["app_id"], a["update"]) for a in uw["apps"]] == [(10, False), (11, False)],
   "steam-updates.json: what was checked; the game updated no longer waiting", str(uw))
ok(any(c[-1].startswith("pid=") and c[-1] != "pid=" for c in steamcli_calls() if "update" in c)
   and not os.path.exists(os.path.join(RUNDIR, "retroforge", "update.pid")),
   "its pid is there while it runs (a game started then stops it), gone after")
UPDATE_STATUS = os.path.join(HOME, ".local", "state", "retroforge", "update.json")
st = json.load(open(UPDATE_STATUS))
ok(st.get("state") == "done" and st.get("updated") == ["Owned One"] and st.get("failed") == [] and st.get("finished", 0) >= st.get("started", 1),
   "update.json: done, what it updated (Main menu > Downloads)", str(st))
r = store("update", env=dict(UENV, FAKE_SC_SPACE=f"10,{20 * GB},{10 * GB},0"))
st = json.load(open(UPDATE_STATUS))
ok(r.returncode == 0 and st.get("state") == "done" and st.get("failed") == ["Owned One"] and st.get("reasons") == {
       "Owned One": "not enough space: it needs 20 GB plus 256 MB kept free for saves, and 10 GB is free"} and "steam 10: could not update" in r.stderr,
   "an update that does not fit: update.json and the log say why, and the run goes on", str(st) + r.stderr)
r = store("update", env=UENV)
st = json.load(open(UPDATE_STATUS))
ok(st.get("updated") == ["Owned One"] and st.get("reasons") == {}, "with room again: updated", str(st) + r.stderr)
game = subprocess.Popen(["sleep", "30"])  # stands in for a playing game
reset_calls()
r = store("update", env=dict(UENV, RETROFORGE_STEAM_GAME_PATTERN="^sleep 30$"))
game.kill()
ok(r.returncode == 0 and not steamcli_calls() and "a game is running" in r.stderr, "a game playing: no update", r.stderr)
st = json.load(open(UPDATE_STATUS))
ok(st.get("state") == "done" and st.get("updated") == ["Owned One"] and st.get("skipped") == "A game was running."
   and st.get("skipped_at"), "a skipped run is said beside the last one, which stays", str(st))
NOCHECK = os.path.join(FAKE, "steamcli.nocheck")
open(NOCHECK, "w").close()
reset_calls()
r = store("update", env=UENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "update", "--all", "file"] in steamcli_calls(),
   "a steamcli without --check: every game updated, as before", str(steamcli_calls()) + r.stderr)
os.remove(NOCHECK)
reset_calls()
r = store("auto-update", "off", env=UENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"auto": False}, "automatic updates turned off", r.stdout + r.stderr)
r = store("update", "--scheduled", env=UENV)
st = json.load(open(UPDATE_STATUS))
ok(r.returncode == 0 and not any(c[3:4] == ["update"] and "--check" not in c for c in steamcli_calls())
   and st.get("state") == "checked" and st.get("waiting") == ["Owned One"],
   "off: a scheduled run only checks, and says what waits", str(steamcli_calls()) + str(st))
reset_calls()
r = store("update", env=UENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "update", "10", "file"] in steamcli_calls(),
   "Update now still installs them", str(steamcli_calls()))
r = store("auto-update", "on", env=UENV)
ok(json.loads(r.stdout) == {"auto": True}, "and on again", r.stdout)
# Update while playing (user, 2026-12-10): off unless turned on; on, a scheduled run goes on beside a game.
r = store("play-updates", env=UENV)
ok(r.returncode == 0 and json.loads(r.stdout) == {"while_playing": False}, "Update while playing: off unless turned on", r.stdout + r.stderr)
mark = os.path.join(RUNDIR, "retroforge", "playing")
os.makedirs(os.path.dirname(mark), exist_ok=True)
open(mark, "w").close()  # a game OGUI started (the background mark)
game = subprocess.Popen(["sleep", "30"])
reset_calls()
r = store("update", "--scheduled", env=dict(UENV, RETROFORGE_STEAM_GAME_PATTERN="^sleep 30$"))
ok(r.returncode == 0 and not any(c[3:4] == ["update"] for c in steamcli_calls()) and "a game is running" in r.stderr,
   "off: a scheduled run waits for the game", str(steamcli_calls()) + r.stderr)
r = store("play-updates", "on", env=UENV)
ok(json.loads(r.stdout) == {"while_playing": True} and json.load(open(os.path.join(HOME, ".config", "retroforge", "update-settings.json"))) == {"auto": True, "while_playing": True},
   "on: saved beside Install updates automatically, which stays", r.stdout)
reset_calls()
r = store("update", "--scheduled", env=dict(UENV, RETROFORGE_STEAM_GAME_PATTERN="^sleep 30$"))
ok(r.returncode == 0 and any(c[3:4] == ["update"] and "--check" not in c for c in steamcli_calls()) and "a game is running" not in r.stderr,
   "on: a scheduled run updates while a game plays (steamcli's lock passes over the game itself)", str(steamcli_calls()) + r.stderr)
reset_calls()
r = store("update", env=dict(UENV, RETROFORGE_STEAM_GAME_PATTERN="^sleep 30$"))
ok(r.returncode == 0 and "a game is running" in r.stderr, "Update now is the player's own: as before", r.stderr)
game.kill()
os.remove(mark)
r = store("play-updates", "off", env=UENV)
ok(json.loads(r.stdout) == {"while_playing": False}, "and off again", r.stdout)
reset_calls()
r = store("steam", "check", "--max-age", "3600", env=UENV)
ok(r.returncode == 0 and not steamcli_calls() and json.loads(r.stdout).get("apps"), "a check younger than --max-age: no network",
   str(steamcli_calls()))
r = store("steam", "check", env=UENV)
ok(r.returncode == 0 and len(steamcli_calls()) == 1, "without it: asked of Steam", str(steamcli_calls()))

CASE = "steam paused downloads"
ACF10 = os.path.join(STEAM_ROOT_T, "steamapps", "appmanifest_10.acf")
os.makedirs(os.path.dirname(ACF10), exist_ok=True)
open(ACF10, "w").write('"AppState"\n{\n"StateFlags" "1026"\n}\n// os windows\n')
r = store("steam", "check", env=UENV)
ok(r.returncode == 0 and [a["app_id"] for a in json.loads(r.stdout)["apps"]] == [11],
   "a first download never finished (no FullyInstalled bit): an install, not an update", r.stdout + r.stderr)
reset_calls()
r = store("steam", "discard", "10", env=UENV)
ok(r.returncode == 0 and ["--json", "--library", STEAM_ROOT_T, "uninstall", "10", "--yes", "file"] in steamcli_calls()
   and not os.path.exists(ACF10), "discard: what the unfinished install downloaded is removed", r.stderr + str(steamcli_calls()))
reset_calls()
r = store("steam", "discard", "10", env=UENV)
ok(r.returncode == 0 and not steamcli_calls(), "nothing of it on disk: nothing to do", r.stderr + str(steamcli_calls()))
open(ACF10, "w").write('"AppState"\n{\n"StateFlags" "4"\n}\n// os windows\n')
r = store("steam", "discard", "10", env=UENV)
ok(r.returncode == 1 and "Uninstall removes it" in r.stderr and os.path.exists(ACF10), "an installed game is not discarded", r.stderr)
PAUSED_F = os.path.join(STATE_RF, "downloads-paused.json")
json.dump([{"library": "retroforge-steam", "id": "10", "name": "Owned One", "update": True, "percent": 30, "at": 1},
           {"library": "retroforge-gog", "id": "11", "name": "Other", "update": False, "percent": 5, "at": 1}], open(PAUSED_F, "w"))
reset_calls()
r = store("update", env=UENV)
ok(r.returncode == 0 and not any(c[3:4] == ["update"] and "--check" not in c for c in steamcli_calls())
   and "steam 10: paused by the player" in r.stderr, "a game the player paused: the update run leaves it for its Resume",
   r.stderr + str(steamcli_calls()))
os.remove(PAUSED_F)
reset_calls()
r = store("steam", "install", "10", env=dict(UENV, FAKE_SC_CHECKING="1"))
p = percents(r.stdout)
ok(r.returncode == 0 and 72 not in p and p == sorted(p) and p[-1] == 100,
   "Resume: no percent from checking the files on disk (a fraction of the files, not of the game)", r.stdout)
LOCK = os.path.join(FAKE, "steamcli.locked")
open(LOCK, "w").close()
run_pid = os.path.join(RUNDIR, "retroforge", "update.pid")
os.makedirs(os.path.dirname(run_pid), exist_ok=True)
holder = subprocess.Popen([sys.executable, "-c", "import os, signal, sys, time\n"
                           "def bye(*_):\n    os.remove(sys.argv[1])\n    sys.exit(0)\n"
                           "signal.signal(signal.SIGTERM, bye)\nprint('ready', flush=True)\ntime.sleep(30)\n", LOCK],
                          stdout=subprocess.PIPE, text=True)
holder.stdout.readline()
open(run_pid, "w").write(str(holder.pid))
r = store("steam", "install", "10", env=dict(UENV, FAKE_SC_LOCK=LOCK))
holder.wait(timeout=10)
ok(r.returncode == 0 and "the update is stopped" in r.stderr and '{"step": "waiting"}' in r.stdout and holder.returncode == 0,
   "an update run holding the game: stopped, the player's install goes on", r.stdout + r.stderr)
os.remove(run_pid)
CASE = "steam update"
START_LOG = os.path.join(FAKE, "update-start.log")
START = script("update-start", f"""
open({START_LOG!r}, "a").write(" ".join(sys.argv[1:]) + "\\n")
if os.environ.get("FAKE_RUNNING"):
    print("Failed to start transient service unit: Unit retroforge-store-update.service was already loaded", file=sys.stderr)
    sys.exit(1)
""")
STOP = script("update-stop", f"open({START_LOG!r}, 'a').write('stop\\n')\n")
NENV = dict(UENV, RETROFORGE_UPDATE_START=START, RETROFORGE_UPDATE_STOP=STOP)
r = store("update-now", env=NENV)
ok(r.returncode == 0 and open(START_LOG).read().split() == [STORE, "update"],
   "Update now: the update, in the background unit", r.stderr + open(START_LOG).read())
r = store("update-now", env=dict(NENV, FAKE_RUNNING="1"))
ok(r.returncode == 1 and "an update is already running" in r.stderr, "one already running: said", r.stderr)
r = store("update-stop", env=NENV)
ok(r.returncode == 0 and open(START_LOG).read().splitlines()[-1] == "stop", "Stop: the unit is stopped", r.stderr)

CASE = "steam sign-out"
store("steam", "games", env=SENV)
r = store("steam", "sign-out", env=SENV)
ok(r.returncode == 0 and not os.path.exists(os.path.join(SC_CONF, "credentials.json")) and not os.path.exists(OWNED),
   "the login and the account's list are gone", r.stderr)
ok(json.loads(store("steam", "status", env=SENV).stdout)["signed_in"] is False, "status: signed out")
reset_calls()
r = store("update", env=UENV)
ok(r.returncode == 0 and not steamcli_calls() and "not signed in" in r.stderr, "signed out: no update", r.stderr)

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
