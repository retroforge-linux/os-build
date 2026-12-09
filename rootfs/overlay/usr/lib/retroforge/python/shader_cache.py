# shader_cache.py — Fossilize recordings of a game's Vulkan pipelines, and one database per engine
# identity to replay them from (/usr/lib/retroforge/shader-replay). retroforge-steam-direct and the
# store turn the recording on for their launches (recording_env).
#
# WHERE THINGS ARE, in a game's shader folder (Steam: <library>/steamapps/shadercache/<appid>; the
# store: <data>/retroforge/stores/shadercache/<store>-<game>):
#   fozpipelinesv6/steamapprun_pipeline_cache.<bucket>/   what Steam's Fossilize layer recorded of the
#       game on this device: steamapp_pipeline_cache.foz (merged by the client) and
#       steamapprun_pipeline_cache.<uuid>.<n>.foz (one per run, before a merge)
#   fozpipelinesv6/steamapprun_pipeline_cache.<hash>.<n>.foz   a recording made without the engine filter
#       (the layer could not read it): no bucket folder, every engine in one file
#   fozpipelinesv6/steam_pipeline_cache.foz               Steam's download for the game: every
#       player's recordings of it, every engine mixed
#   fozpipelinesv6/steamapprun_pipeline_cache.<bucket>/steam_pipeline_cache.foz   Steam's download for
#       one engine bucket (bucket.json names it: DXVK and its major version). Its pipelines refer to set
#       layouts and samplers that only the mixed download holds
#   mesa_shader_cache_sf/   Mesa's cache the game runs with (Proton points MESA_SHADER_CACHE_DIR here):
#       one folder per driver build and GPU (<key>/<GPU name>/foz_cache*.foz), the key Mesa's own hash
#       of the driver, so a Mesa update or another board starts new ones. Steam's client pruned the old
#       ones; prune_drivers does without it
#
# WHY ONE IDENTITY. fossilize_replay makes one Vulkan device, from the first application entry in its
# database, and Mesa keys its cache by that application's engine too (drirc), so a pipeline replayed
# under another engine is a cache entry the game never asks for. Steam's own replay ran under the
# mixed download's first entry, Wine's explorer.exe through zink: 11 of the 323 shaders Megabonk
# compiled in a cold run (3%); the same downloads merged and kept to Megabonk's DXVK entry: 143 (44%)
# (KONKR Pocket FIT Elite, 2026-12-04). So each identity in the game's own recordings gets a database
# of its own with only that application entry.
import json
import os
import shutil
import struct
import zlib

MAGIC = b"\x81FOSSILIZEDB"
APP_INFO = 0
SHARED = (1, 2, 3, 4, 5)  # samplers, set layouts, pipeline layouts, shader modules, render passes
PIPELINES = (6, 7, 9)  # graphics, compute, ray tracing
FOZ_DIR = "fozpipelinesv6"
RECORDING = "steamapprun_pipeline_cache"
DOWNLOAD = "steam_pipeline_cache.foz"
LAYER = os.path.join("vulkan", "implicit_layer.d", "steamfossilize_arm64.json")
FILTER = "fossilize_engine_filters.json"
# packages/fossilize: the same layer under Steam's variable names, with its own switch, for a card
# without Steam's client (one that only ever used steamcli).
OWN_LAYER = os.environ.get("RETROFORGE_FOSSILIZE_LAYER", "/usr/share/vulkan/implicit_layer.d/retroforge_fossilize.json")
OWN_FILTER = os.environ.get("RETROFORGE_FOSSILIZE_FILTER", "/usr/share/retroforge/fossilize/" + FILTER)


def recording_env(shader_path, steam_root, data_home):
    """The variables with which Steam's client has its Fossilize layer record a game, for a launch
    without the client: Steam's layer (registered in data_home) with its engine filter (in steam_root)
    when both are installed, else packages/fossilize's, else {}. Only one is ever switched on. The
    layer writes into <shader path>/fozpipelinesv6, made here."""
    filt = os.path.join(steam_root, FILTER)
    if os.path.isfile(os.path.join(data_home, LAYER)) and os.path.isfile(filt):
        switch = "ENABLE_VK_LAYER_VALVE_steam_fossilize_1"
    elif os.path.isfile(OWN_LAYER) and os.path.isfile(OWN_FILTER):
        # A copy in the player's data: a Windows game runs in Steam's runtime, whose /usr is its own, and
        # the layer there could not read the image's ("Failed to parse ApplicationInfoFilter": no engine
        # buckets, so neither bucket folders nor Steam's engine downloads; Megabonk, RG 55G1, 2026-12-09).
        switch, filt = "ENABLE_VK_LAYER_RETROFORGE_fossilize", os.path.join(data_home, "retroforge", "fossilize", FILTER)
        try:
            with open(OWN_FILTER, "rb") as f:
                want = f.read()
            try:
                with open(filt, "rb") as f:
                    same = f.read() == want
            except OSError:
                same = False
            if not same:
                os.makedirs(os.path.dirname(filt), exist_ok=True)
                with open(filt + ".part", "wb") as f:
                    f.write(want)
                os.replace(filt + ".part", filt)
        except OSError:
            return {}
    else:
        return {}
    try:
        os.makedirs(os.path.join(shader_path, FOZ_DIR), exist_ok=True)
    except OSError:
        return {}
    return {switch: "1",
            "STEAM_FOSSILIZE_DUMP_PATH": os.path.join(shader_path, FOZ_DIR, RECORDING),
            "FOSSILIZE_APPLICATION_INFO_FILTER_PATH": filt}


MESA_SF = "mesa_shader_cache_sf"
STALE_DAYS = 30


def prune_drivers(shader_path, days=STALE_DAYS):
    """Remove the game's Mesa cache folders of driver builds and GPUs it no longer runs with:
    [(folder, bytes)]. Mesa keeps <key>/<GPU name>/ per cache, the key its own hash of the driver build,
    which nothing outside Mesa can compute, so use decides: a driver reads its folder whenever the game
    starts (/home is relatime: the read moves the access time at least once a day), and one not read or
    written for `days` before the game's most recently used folder belongs to a build that is gone, or
    to a GPU the card has left (a move to another board with the same Mesa puts the new GPU beside the
    old one under the same key). Measured against the game's own last use, not today: a game not played
    for a year keeps every folder, a card back in its old board within `days` finds its cache, and the
    clock does not matter. A key left empty goes too."""
    root = os.path.join(shader_path, MESA_SF)
    try:
        keys = [e.path for e in os.scandir(root) if e.is_dir(follow_symlinks=False)]
    except OSError:
        return []
    used = {}
    for key in keys:
        try:
            gpus = [e.path for e in os.scandir(key) if e.is_dir(follow_symlinks=False)]
        except OSError:
            continue
        for folder in gpus:
            try:
                last = os.stat(folder, follow_symlinks=False).st_mtime_ns
            except OSError:
                continue
            size = 0
            for path, _dirs, files in os.walk(folder):
                for name in files:
                    try:
                        st = os.stat(os.path.join(path, name), follow_symlinks=False)
                    except OSError:
                        continue
                    last = max(last, st.st_atime_ns, st.st_mtime_ns)
                    size += st.st_size
            used[folder] = (last, size)
    if len(used) < 2:
        return []
    cut = max(last for last, _size in used.values()) - days * 86400 * 10**9
    gone = []
    for folder, (last, size) in sorted(used.items()):
        if last < cut:
            try:
                shutil.rmtree(folder)
            except OSError:
                continue
            gone.append((folder, size))
            try:
                os.rmdir(os.path.dirname(folder))  # its key, when nothing else is in it
            except OSError:
                pass
    return gone


def cache_env(shader_path):
    """The game's Mesa cache in its own shader folder, one Fossilize file (<shader path>/mesa_shader_cache_sf),
    as Steam's client sets it for its own launches (steamclient.so: MESA_SHADER_CACHE_DIR, MESA_GLSL_CACHE_DIR,
    MESA_DISK_CACHE_SINGLE_FILE): the cache /usr/lib/retroforge/shader-replay fills, and the one Steam's own
    pre-caching and pruning look at. The single file wins over the session's Mesa-DB (MESA_DISK_CACHE_DATABASE).
    Without these a launch without the client compiled into ~/.cache/mesa_shader_cache_db and never read what
    the replay had compiled (Megabonk, MANGMI Air X, 2026-12-04). Steam's read-only precompiled databases
    (MESA_DISK_CACHE_READ_ONLY_FOZ_DBS) are its downloads for other GPUs, and its size limits do not apply
    to a single file: neither is set."""
    return {"MESA_SHADER_CACHE_DIR": shader_path, "MESA_GLSL_CACHE_DIR": shader_path,
            "MESA_DISK_CACHE_SINGLE_FILE": "1"}


def read(path):
    """(header, [(tag, name, raw entry, payload, format)]) of a Fossilize stream database; (None, [])
    for anything else. A last entry still being written is left out."""
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        return None, []
    if not data.startswith(MAGIC) or len(data) < 16:
        return None, []
    out, i = [], 16
    while i + 56 <= len(data):
        name = data[i:i + 40]
        size, fmt = struct.unpack_from("<II", data, i + 40)
        end = i + 56 + size
        try:
            tag = int(name[:24], 16)
        except ValueError:
            break
        if end > len(data):
            break
        out.append((tag, name, data[i:end], data[i + 56:end], fmt))
        i = end
    return data[:16], out


def app_info(payload, fmt):
    """The applicationInfo of an application entry ({} when it does not read)."""
    raw = payload
    if fmt == 2:
        for wbits in (-15, 15):
            try:
                raw = zlib.decompress(payload, wbits)
                break
            except zlib.error:
                pass
    try:
        info = json.loads(raw).get("applicationInfo")
    except (ValueError, AttributeError):
        return {}
    return info if isinstance(info, dict) else {}


def identity(info):
    """(engine name, engine version) of an application, None for one without an engine name."""
    name = info.get("engineName")
    return (name, info.get("engineVersion", 0)) if name else None


def major(version):
    return (version or 0) >> 22  # VK_MAKE_VERSION's major


def runs_with(ident, dxvk):
    """Whether a game that runs dxvk ("sarek": DXVK-Sarek, "dxvk": upstream DXVK, "" not known) can use
    ident's pipelines. DXVK-Sarek reports itself as DXVK 1.x and upstream DXVK as 2 and later; their
    shaders differ, and Turnip's defaults set an option for DXVK up to 2.3 that is part of its cache key,
    so one never finds the other's in the Mesa cache. Any other engine counts either way."""
    if not dxvk or ident[0] != "DXVK":
        return True
    return (major(ident[1]) < 2) == (dxvk == "sarek")


def folder_files(folder):
    """(recordings, [(download, its engine bucket or None for the mixed one)]) under a shader folder."""
    foz = os.path.join(folder, FOZ_DIR)
    recordings, downloads = [], []
    if os.path.isfile(os.path.join(foz, DOWNLOAD)):
        downloads.append((os.path.join(foz, DOWNLOAD), None))
    try:
        subs = sorted(os.listdir(foz))
    except OSError:
        return [], []
    for sub in subs:
        d = os.path.join(foz, sub)
        if sub.startswith(RECORDING + ".") and sub.endswith(".foz") and os.path.isfile(d):
            recordings.append(d)  # recorded without the engine filter: no bucket folder
            continue
        if not (sub.startswith(RECORDING + ".") and os.path.isdir(d)):
            continue
        bucket = None
        try:
            with open(os.path.join(d, "bucket.json")) as f:
                bucket = json.load(f).get("bucket")
        except (OSError, ValueError, AttributeError):
            pass
        for name in sorted(os.listdir(d)):
            path = os.path.join(d, name)
            if not name.endswith(".foz"):
                continue
            if name == DOWNLOAD:
                downloads.append((path, bucket if isinstance(bucket, dict) else {}))
            elif name.startswith("steamapp_pipeline_cache") or name.startswith(RECORDING + "."):
                recordings.append(path)
    return recordings, downloads


def identities(recordings):
    """Every engine identity in the recordings, in the order first seen."""
    out = []
    for path in recordings:
        for tag, _name, _raw, payload, fmt in read(path)[1]:
            if tag == APP_INFO:
                ident = identity(app_info(payload, fmt))
                if ident and ident not in out:
                    out.append(ident)
    return out


def matches(ident, bucket, entries):
    """Whether a download's pipelines are ident's engine: an engine bucket by its name and major version,
    the mixed download when it holds an application of that engine and major version."""
    name, version = ident
    if bucket is not None:
        return bucket.get("EngineName") == name and bucket.get("EngineVersionMajor") == major(version)
    for tag, _name, _raw, payload, fmt in entries:
        if tag == APP_INFO:
            other = identity(app_info(payload, fmt))
            if other and other[0] == name and major(other[1]) == major(version):
                return True
    return False


def build(ident, recordings, downloads):
    """(header, entries) of one database for ident: every object of the recordings and of the downloads
    of ident's engine, the shared objects (no pipelines) of the other downloads, and no application
    entry but ident's. (None, []) when nothing reads."""
    header, seen, out = None, set(), []

    def take(entries, pipelines):
        for tag, name, raw, payload, fmt in entries:
            if name in seen:
                continue
            if tag == APP_INFO and identity(app_info(payload, fmt)) != ident:
                continue
            if tag in PIPELINES and not pipelines:
                continue
            seen.add(name)
            out.append(raw)

    for path in recordings:
        hdr, entries = read(path)
        header = header or hdr
        take(entries, True)
    for path, bucket in downloads:
        hdr, entries = read(path)
        header = header or hdr
        take(entries, matches(ident, bucket, entries))
    return header, out


def write(path, header, entries):
    with open(path, "wb") as f:
        f.write(header)
        for raw in entries:
            f.write(raw)
