# window_size — the games display the size of the picture a fullscreen emulator shows, for
# retroforge-launch (emulator.json "window_size").
#
# Why: gamescope fits any window to the panel, and where it pre-rotates (--composite-blit) the copy it
# makes is the WINDOW's size, which the DPU plane then scales up for free: a 600x446 window scanned out
# as a 446x600 plane stretched to 1080x1452 (HW, Air X, 2026-11-18). A window as big as the
# game display (1280x720) has the emulator scale the picture up on the GPU first, and gamescope copy the
# bigger frame. So the window is the picture's size, and gamescope and the DPU do the rest.
#
# For an emulator that runs fullscreen, the games DISPLAY is sized to its picture for the run,
# and the emulator fills it. {"lines": {"psx": 240}, "scale": SCALE}: the picture's lines at 1x per
# system, times the emulator's resolution scale as its settings stand once the player's options are
# applied (a change in its own menu counts from its next start):
#
#   SCALE = {"file": "main", "section": "GPU", "key": "ResolutionScale",   a setting in a file its
#            "per": 1, "default": "1", "auto": ["0"]}                       options.json names
#         | {"arg": "scale", "per": 1, "default": "1"}                      a name=value argument
#
# scale = value / per (Flycast's rend.Resolution counts lines: per 480; RPCS3 percent: per 100). A value
# in "auto", or none and no default, leaves the display alone: the emulator fits its picture to the
# screen it finds. The display keeps its shape (the games display's own, 16:9) and gets the picture's
# height, stepped up to MIN_HEIGHT (the smallest whole-number multiple that reaches it): the emulator
# fits a 4:3 or 16:9 picture into it as it fits one into the normal display, only 1:1 in height, and no aspect has to be known here (Dolphin's auto
# is the game's own). gamescope keeps it no larger than its output.
#
# The launcher asks gamescope (x11_root.ask_xwayland_size, GAMESCOPE_XWAYLAND_MODE_CONTROL, as Steam and
# retroforge-steam-direct do for a game's resolution) before the start, waits for the X screen to
# change, and gives the old size back when the emulator exits. A journal (STATE_DIR/restore/
# games-display.json, written BEFORE the change, naming the launcher's PID and the size it set) covers a
# run that never got to (a double Exit SIGKILLs the launcher): a watcher started detached, outside the
# game's process tree (systemd-run, as retroforge-steam-direct's restore-resolution), gives the size
# back once that launcher is gone, and the next launch of any emulator does it too should the watcher
# not have. Only from the size the run set: a size someone asked for since stays. A journal is only
# ever restored by its own launcher, its watcher, or a launch after its launcher died, so a late
# watcher never undoes the next run's size. A ROM launch only: Open keeps the
# normal display for the emulator's own menus. Proven on the Air X 2026-11-18: asked for 960x544, the
# game's X server became 960x544, a fullscreen app opened at that size and the DPU plane scaled a
# 544x960 copy to the panel.
#
# THE PLAYER CAN TURN IT OFF (options.json picture_window, per emulator and per game, on by default;
# emuopts.window_size): shaders are drawn at the window's size, too few pixels for a CRT or LCD mask, and
# then scaled up. Off, the launcher never comes here and the emulator fills the games display.
#
# A GAME'S OWN SCREEN SIZE (Game settings > RetroForge > Screen size: SCREEN=WxH in its conf, the sizes of
# Settings > Display > Game resolution): the games display gets that size for the run, the same way and
# with the same journal and watcher, in place of the picture's size. A fullscreen emulator then fills it as
# with picture_window off. Without the line the
# display is sized as above, or left at Settings > Display's size.
#
# NEVER RAISES: an X11 failure is a warning, and the game runs on the display as it was.

import json
import os
import re
import time

import emuopts
import waits  # a launcher's end, on a pidfd
import x11_root

MIN_HEIGHT = 430  # lines: smaller pictures go up by whole steps
SCREEN_KEY = "SCREEN"  # a game conf's own games display size
SCREEN_VALUE = re.compile(r"([1-9][0-9]{1,4})x([1-9][0-9]{1,4})")


# --------------------------------------------------------------------- the games display (object) --

SCALE_KEYS = {"file", "section", "key", "arg", "per", "default", "auto"}
ARG_NAME = re.compile(r"[a-z][a-z0-9_]*")
MAX_LINES = 4320
SETTLE = 2.0  # s to wait for the X screen to take a new size


def check_display(spec):
    """Why a window_size object is wrong, or None when it is right."""
    if set(spec) != {"lines", "scale"}:
        return 'an object must have exactly "lines" and "scale"'
    lines, scale = spec["lines"], spec["scale"]
    if not (isinstance(lines, dict) and lines and all(isinstance(k, str) and type(v) is int and 0 < v <= MAX_LINES
                                                      for k, v in lines.items())):
        return f'"lines" must map systems to whole numbers of lines, 1 to {MAX_LINES}'
    if not (isinstance(scale, dict) and set(scale) <= SCALE_KEYS):
        return f'"scale" must be an object with some of {sorted(SCALE_KEYS)}'
    by_arg, by_file = "arg" in scale, "file" in scale or "key" in scale
    if by_arg == by_file:
        return '"scale" takes either "arg" or "file" and "key"'
    if by_arg and not (isinstance(scale["arg"], str) and ARG_NAME.fullmatch(scale["arg"])):
        return '"scale" "arg" must be a lowercase name'
    if by_file and not all(isinstance(scale.get(k), str) and scale.get(k) and "\n" not in scale[k] for k in ("file", "key")):
        return '"scale" "file" and "key" must be one-line strings'
    if not isinstance(scale.get("section", ""), str):
        return '"scale" "section" must be a string'
    per = scale.get("per", 1)
    if not (isinstance(per, (int, float)) and not isinstance(per, bool) and per > 0):
        return '"scale" "per" must be a number above 0'
    if scale.get("default") is not None and not isinstance(scale["default"], str):
        return '"scale" "default" must be a string'
    auto = scale.get("auto", [])
    if not (isinstance(auto, list) and all(isinstance(a, str) for a in auto)):
        return '"scale" "auto" must be a list of strings'
    return None


def _scale_value(scale, system, args, files, home, warn):
    """The scale setting's text as the emulator will read it, or None."""
    if "arg" in scale:
        value = None
        for a in args:
            name, eq, rest = a.partition("=")
            if eq and name == scale["arg"]:
                value = rest
        return value
    f = (files or {}).get(scale["file"])
    if not f:
        warn(f"window_size names file {scale['file']!r}, which options.json does not declare")
        return None
    path = os.path.join(home, f["path"].replace(emuopts.SYSTEM, system))
    try:
        with open(path, errors="replace") as fh:
            text = fh.read()
    except FileNotFoundError:
        return None
    except OSError as err:
        warn(f"cannot read {path}: {err}")
        return None
    try:
        return emuopts.get_setting(f["format"], text, scale.get("section", ""), scale["key"])
    except Exception as err:  # a settings file the emulator mangled must not stop the game
        warn(f"cannot read {scale['key']} from {path}: {err}")
        return None


def display_lines(spec, system, args, files, home, warn, chosen=None):
    """How many lines the emulator's picture has this run, or None to leave the display alone. chosen: the
    lines at 1x the player's options ask for (emuopts.window_lines), in the system's place."""
    lines = spec["lines"].get(system)
    if lines is None:
        return None
    lines = chosen or lines
    scale = spec["scale"]
    value = _scale_value(scale, system, args, files, home, warn)
    if value is None:
        value = scale.get("default")
    if value is None or value.strip() in scale.get("auto", []):
        return None
    try:
        k = float(value.strip()) / scale.get("per", 1)
    except ValueError:
        warn(f"window_size: {value!r} is not a number: the display keeps its size")
        return None
    return max(1, round(lines * k)) if k > 0 else None


def chosen_screen(game_conf, warn):
    """(width, height) a game's conf asks for its games display (SCREEN=WxH), or None for its default."""
    value = game_conf.get(SCREEN_KEY, "")
    if not value:
        return None
    m = SCREEN_VALUE.fullmatch(value)
    if not m:
        warn(f"game setting {SCREEN_KEY}={value} is not WIDTHxHEIGHT: ignored")
        return None
    return int(m.group(1)), int(m.group(2))


def display_size(lines, current):
    """The games display for a picture of `lines`: that height stepped up to MIN_HEIGHT, the current
    display's shape."""
    cw, ch = current
    h = lines * max(1, -(-MIN_HEIGHT // lines))
    return max(1, round(h * cw / ch)) if cw and ch else h * 16 // 9, h


def _journal(state_dir):
    return os.path.join(state_dir, "restore", "games-display.json")


def _settle(display, before, asked, warn):
    """Wait for `display`'s X screen to leave `before` (gamescope may give less than asked: its output's
    size); its size then, or None."""
    deadline = time.monotonic() + SETTLE
    while True:
        now = x11_root.xwayland_server(display, warn)
        if now and (now[1], now[2]) != before:
            return now[1], now[2]
        if time.monotonic() > deadline:
            return None
        time.sleep(0.05)


def _ask(display, server, size, before, warn):
    if not x11_root.ask_xwayland_size(display, server, size[0], size[1], warn):
        return None
    return _settle(display, before, size, warn)


def _alive(pid):
    return os.path.exists(f"/proc/{pid}")


def _write_journal(path, record):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.tmp"
    with open(tmp, "w") as f:
        json.dump(record, f)
    os.replace(tmp, path)


def restore_display(state_dir, warn, owner=None, say=None):
    """Give back the games display size a run changed (its journal), if any: the journal of launcher
    `owner`, or with no owner one whose launcher is gone. Only while the display still has the size that
    run set: a size someone has asked for since stays."""
    path = _journal(state_dir)
    try:
        with open(path) as f:
            j = json.load(f)
        display, server = j["display"], int(j["server"])
        size, set_to, pid = (int(j["width"]), int(j["height"])), tuple(int(n) for n in j["set"]), int(j["pid"])
    except FileNotFoundError:
        return
    except (OSError, ValueError, KeyError, TypeError) as err:
        warn(f"dropping an unreadable {path}: {err}")
        display = None
    else:
        if owner is not None and pid != owner:
            return  # another launch's
        if owner is None and pid != os.getpid() and _alive(pid):
            return  # its launcher still runs, and gives it back itself
    if display:
        now = x11_root.xwayland_server(display, warn)
        if now and (now[1], now[2]) == set_to and set_to != size:
            if _ask(display, server, size, set_to, warn) and say:
                say(f"games display {size[0]}x{size[1]} again")
    try:
        os.unlink(path)
    except OSError:
        pass


def size_display(display, lines, state_dir, say, warn, size=None):
    """Size `display` (one of gamescope's X servers) for a picture of `lines`, or to `size` (a game's own
    screen size); a callable that gives the old size back, or None when nothing changed. The journal names
    this process and, once gamescope has answered, the size it gave: restore_display gives the old one
    back only from that size."""
    if not display:
        warn("no DISPLAY: the games display keeps its size")
        return None
    now = x11_root.xwayland_server(display, warn)
    if not now:
        warn(f"{display} is not one of gamescope's X servers: the games display keeps its size")
        return None
    server, before = now[0], (now[1], now[2])
    size = size or display_size(lines, before)
    if size == before:
        return None
    path = _journal(state_dir)
    record = {"display": display, "server": server, "width": before[0], "height": before[1], "set": list(size),
              "pid": os.getpid()}
    try:
        _write_journal(path, record)  # before the change: a run killed from here on is put right
    except OSError as err:
        warn(f"cannot write {path} ({err}): the games display keeps its size")
        return None
    got = _ask(display, server, size, before, warn)
    if not got:
        warn(f"gamescope did not resize {display} to {size[0]}x{size[1]}: it stays {before[0]}x{before[1]}")
        try:
            os.unlink(path)
        except OSError:
            pass
        return None
    if got != size:  # gamescope keeps it no larger than its output
        record["set"] = list(got)
        try:
            _write_journal(path, record)
        except OSError as err:
            warn(f"cannot update {path}: {err}")
    why = f"the {lines}-line picture" if lines else "this game's screen size"
    say(f"games display {got[0]}x{got[1]} for {why} (it was {before[0]}x{before[1]})")
    pid = os.getpid()
    return lambda: restore_display(state_dir, warn, owner=pid)


def watch_display(pid, state_dir, say, warn, poll=0.5):
    """Wait for launcher `pid` to end, then give back the size its run left (its journal, if it is still
    there): run detached, outside the game's process tree, so a SIGKILLed launch (OGUI's double Exit)
    still gets the normal size back before anything else starts."""
    waits.wait_exit(pid, poll=poll)
    restore_display(state_dir, warn, owner=pid, say=say)
