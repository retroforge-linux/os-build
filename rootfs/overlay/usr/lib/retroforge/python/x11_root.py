# x11_root — the X root window of $DISPLAY, for retroforge-launch: set or remove a string property on
# it, and count its monitors.
#
# What it is for: on a dual-screen board, gamescope (patch 0041) sends a window to the second panel
# when its title matches the regex in its Xwayland root's GAMESCOPE_SECONDARY_WINDOW_TITLE. Each
# emulator names its second screen's window its own way, so the emulator's definition says which
# (emulator.json "secondary_window_title") and the launcher sets it before the emulator starts, then
# removes it when the emulator exits. The launcher runs on the game's Xwayland ($DISPLAY), which is
# the root gamescope reads.
#
# libX11 through ctypes: the image has libX11 (gamescope, Xwayland and SDL need it) but no X tools on
# a release card (xorg-xprop is a dev package, rootfs/customize-base.sh) and no python-xlib. The value
# is UTF8_STRING, 8-bit, which gamescope reads with XGetTextProperty.
#
# Monitors: an emulator that opens one window per panel needs its X server to show both panels as
# monitors (gamescope patch 0045 gives the game's Xwayland a second output; Xwayland makes each a RandR
# monitor, which is what SDL counts as displays). DSperate exits at start in dual-window mode with fewer
# than two, so the launcher asks first (launch_def: dual_screen_args). XRRGetMonitors, libXrandr.
#
# Window size (window_size, emulator.json "window_size"): the X screen's size, and resizing the top-level
# window an emulator's process owns (_NET_WM_PID), which gamescope then fits to the panel; and the games
# display's own size, which gamescope sets on request (GAMESCOPE_XWAYLAND_MODE_CONTROL, as Steam and
# retroforge-steam-direct ask for a game's resolution).
#
# On a dual-screen board the game's X screen is [main][secondary] (0045), so its root is wider than the
# main panel. Sizes here are the main output's: the RandR monitor at 0,0 when there are two or more,
# else the root (Thor Lite: a 1920x1080 top panel next to the bottom one gave the games display a ~3:1
# shape, and every picture-sized emulator letterboxed).
#
# NEVER RAISES, NEVER EXITS: Xlib's default error handler exit()s the process, so a no-op handler is
# installed first; every failure (no libX11, no display, a server error) comes back as False (0
# monitors) with the reason passed to `warn`, and the game starts all the same (on the main panel).
#
# Test seams: RETROFORGE_LIBX11, RETROFORGE_LIBXRANDR (other library paths; the tests' stand-ins).

import ctypes
import os

LIBX11 = os.environ.get("RETROFORGE_LIBX11", "libX11.so.6")
LIBXRANDR = os.environ.get("RETROFORGE_LIBXRANDR", "libXrandr.so.2")
PROP_MODE_REPLACE = 0
_ERROR_HANDLER = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)
_ignore_errors = _ERROR_HANDLER(lambda _dpy, _event: 0)  # kept referenced: Xlib calls it later


class _Monitor(ctypes.Structure):
    """XRRMonitorInfo."""
    _fields_ = [("name", ctypes.c_ulong), ("primary", ctypes.c_int), ("automatic", ctypes.c_int),
                ("noutput", ctypes.c_int), ("x", ctypes.c_int), ("y", ctypes.c_int), ("width", ctypes.c_int),
                ("height", ctypes.c_int), ("mwidth", ctypes.c_int), ("mheight", ctypes.c_int),
                ("outputs", ctypes.c_void_p)]


def _xrandr(warn):
    """libXrandr with XRRGetMonitors bound, or None (warned)."""
    try:
        xr = ctypes.CDLL(LIBXRANDR)
        xr.XRRGetMonitors.restype = ctypes.POINTER(_Monitor)
        xr.XRRGetMonitors.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        xr.XRRFreeMonitors.argtypes = [ctypes.c_void_p]
    except (OSError, AttributeError) as err:
        warn(f"cannot load {LIBXRANDR}: {err}")
        return None
    return xr


def _main_area(dpy, root, size, warn):
    """The main output's (width, height) on a root of `size`: the monitor at 0,0 when the X server
    shows two or more (a dual-screen board's [main][secondary] screen), else `size`."""
    xr = _xrandr(warn)
    if not xr:
        return size
    n = ctypes.c_int(0)
    info = xr.XRRGetMonitors(dpy, root, 1, ctypes.byref(n))
    if not info:
        return size
    try:
        if n.value < 2:
            return size
        for i in range(n.value):
            m = info[i]
            if m.x == 0 and m.y == 0 and m.width > 0 and m.height > 0:
                return (m.width, m.height)
        return size
    finally:
        xr.XRRFreeMonitors(info)


def _xlib():
    x = ctypes.CDLL(LIBX11)
    x.XOpenDisplay.restype = ctypes.c_void_p
    x.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x.XDefaultRootWindow.restype = ctypes.c_ulong
    x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    x.XInternAtom.restype = ctypes.c_ulong
    x.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x.XChangeProperty.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong,
                                  ctypes.c_int, ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
    x.XDeleteProperty.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong]
    x.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x.XCloseDisplay.argtypes = [ctypes.c_void_p]
    x.XSetErrorHandler.argtypes = [_ERROR_HANDLER]
    x.XSetErrorHandler.restype = ctypes.c_void_p
    return x


def _with_root(display, action, warn, fail=False):
    """action(xlib, dpy, root) on `display`'s default root, and its result (True when it returns
    None); `fail` (and warn) on any failure."""
    if not display:
        warn("no DISPLAY")
        return fail
    try:
        x = _xlib()
    except (OSError, AttributeError) as err:
        warn(f"cannot load {LIBX11}: {err}")
        return fail
    x.XSetErrorHandler(_ignore_errors)
    dpy = x.XOpenDisplay(display.encode())
    if not dpy:
        warn(f"cannot open X display {display}")
        return fail
    try:
        result = action(x, dpy, x.XDefaultRootWindow(dpy))
        x.XSync(dpy, 0)
        return True if result is None else result
    finally:
        x.XCloseDisplay(dpy)


def set_string(display, name, value, warn):
    """Set root property `name` to the UTF-8 string `value`. True when done."""
    data = value.encode()

    def action(x, dpy, root):
        utf8 = x.XInternAtom(dpy, b"UTF8_STRING", 0)
        x.XChangeProperty(dpy, root, x.XInternAtom(dpy, name.encode(), 0), utf8, 8,
                          PROP_MODE_REPLACE, data, len(data))

    return _with_root(display, action, warn)


def remove(display, name, warn):
    """Remove root property `name` (nothing happens when it is not set). True when done."""
    def action(x, dpy, root):
        x.XDeleteProperty(dpy, root, x.XInternAtom(dpy, name.encode(), 0))

    return _with_root(display, action, warn)


def _window_calls(x):
    """Bind what screen_size and resize_window_of use (not every caller's libX11 needs them)."""
    x.XGetGeometry.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong)] + \
        [ctypes.POINTER(ctypes.c_int)] * 2 + [ctypes.POINTER(ctypes.c_uint)] * 4
    x.XQueryTree.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
                             ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)),
                             ctypes.POINTER(ctypes.c_uint)]
    x.XGetWindowProperty.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_long, ctypes.c_long,
                                     ctypes.c_int, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
                                     ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_ulong),
                                     ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_void_p)]
    x.XResizeWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_uint, ctypes.c_uint]
    x.XFree.argtypes = [ctypes.c_void_p]


def screen_size(display, warn):
    """`display`'s main output area as (width, height) (the root, on one output), or (0, 0) when that
    cannot be told."""
    def action(x, dpy, root):
        _window_calls(x)
        r, w, h, u = ctypes.c_ulong(), ctypes.c_uint(), ctypes.c_uint(), ctypes.c_uint()
        i = ctypes.c_int()
        if not x.XGetGeometry(dpy, root, ctypes.byref(r), ctypes.byref(i), ctypes.byref(i), ctypes.byref(w),
                              ctypes.byref(h), ctypes.byref(u), ctypes.byref(u)):
            warn(f"{display} gives no root geometry")
            return (0, 0)
        return _main_area(dpy, root, (w.value, h.value), warn)

    try:
        return _with_root(display, action, warn, fail=(0, 0))
    except AttributeError as err:
        warn(f"{LIBX11} lacks a call: {err}")
        return (0, 0)


XA_CARDINAL = 6


def resize_window_of(display, pid, width, height, warn):
    """Resize the top-level window whose _NET_WM_PID is `pid` to width x height. True when done,
    None when the process has no such window (yet), False on a failure (warned)."""
    def action(x, dpy, root):
        _window_calls(x)
        pid_atom = x.XInternAtom(dpy, b"_NET_WM_PID", 0)
        r, p, n = ctypes.c_ulong(), ctypes.c_ulong(), ctypes.c_uint()
        kids = ctypes.POINTER(ctypes.c_ulong)()
        if not x.XQueryTree(dpy, root, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
            warn(f"{display} lists no windows")
            return False
        try:
            for i in range(n.value):
                window = kids[i]
                kind, fmt, count, left = ctypes.c_ulong(), ctypes.c_int(), ctypes.c_ulong(), ctypes.c_ulong()
                data = ctypes.c_void_p()
                if x.XGetWindowProperty(dpy, window, pid_atom, 0, 1, 0, XA_CARDINAL, ctypes.byref(kind), ctypes.byref(fmt),
                                        ctypes.byref(count), ctypes.byref(left), ctypes.byref(data)) != 0:
                    continue
                owner = ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[0] if data.value and count.value else None
                if data.value:
                    x.XFree(data)
                if owner == pid:
                    x.XResizeWindow(dpy, window, width, height)
                    return True
        finally:
            if kids:
                x.XFree(kids)
        return "absent"  # not None: _with_root reads None as done

    try:
        done = _with_root(display, action, warn)
        return None if done == "absent" else done
    except AttributeError as err:
        warn(f"{LIBX11} lacks a call: {err}")
        return False


def _cardinal(x, dpy, window, atom):
    """A window's first CARDINAL of property `atom`, None when it has none."""
    kind, fmt, count, left = ctypes.c_ulong(), ctypes.c_int(), ctypes.c_ulong(), ctypes.c_ulong()
    data = ctypes.c_void_p()
    if x.XGetWindowProperty(dpy, window, atom, 0, 1, 0, XA_CARDINAL, ctypes.byref(kind), ctypes.byref(fmt),
                            ctypes.byref(count), ctypes.byref(left), ctypes.byref(data)) != 0:
        return None
    value = ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[0] if data.value and count.value and fmt.value == 32 else None
    if data.value:
        x.XFree(data)
    return value


def set_app_id_of(display, pids, app_id, warn):
    """STEAM_GAME = app_id on each top-level window whose _NET_WM_PID is in `pids` and that lacks it:
    OGUI and gamescope then take it as that app's window. For a program OGUI cannot tie its windows to
    by OGUI_ID, as Chromium overwrites its own environment (store's Xbox streams). How many windows were
    set (0: none new), or False on a failure (warned)."""
    def action(x, dpy, root):
        _window_calls(x)
        pid_atom = x.XInternAtom(dpy, b"_NET_WM_PID", 0)
        game_atom = x.XInternAtom(dpy, b"STEAM_GAME", 0)
        r, p, n = ctypes.c_ulong(), ctypes.c_ulong(), ctypes.c_uint()
        kids = ctypes.POINTER(ctypes.c_ulong)()
        if not x.XQueryTree(dpy, root, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
            warn(f"{display} lists no windows")
            return False
        done = 0
        try:
            for i in range(n.value):
                window = kids[i]
                if _cardinal(x, dpy, window, pid_atom) in pids and _cardinal(x, dpy, window, game_atom) != app_id:
                    value = (ctypes.c_ulong * 1)(app_id)  # format 32 is a C long per item
                    x.XChangeProperty(dpy, window, game_atom, XA_CARDINAL, 32, PROP_MODE_REPLACE,
                                      ctypes.cast(value, ctypes.c_char_p), 1)
                    done += 1
        finally:
            if kids:
                x.XFree(kids)
        return done or "none"  # not 0/None: _with_root reads None as done

    try:
        done = _with_root(display, action, warn)
        return 0 if done == "none" else done
    except AttributeError as err:
        warn(f"{LIBX11} lacks a call: {err}")
        return False


def xwayland_server(display, warn):
    """(gamescope server id, width, height) of `display`'s X server, the size its main output's (what
    GAMESCOPE_XWAYLAND_MODE_CONTROL sets); None when it is not one of gamescope's (no
    GAMESCOPE_XWAYLAND_SERVER_ID on its root) or cannot be read."""
    def action(x, dpy, root):
        _window_calls(x)
        atom = x.XInternAtom(dpy, b"GAMESCOPE_XWAYLAND_SERVER_ID", 1)
        kind, fmt, count, left = ctypes.c_ulong(), ctypes.c_int(), ctypes.c_ulong(), ctypes.c_ulong()
        data = ctypes.c_void_p()
        server = None
        if atom and x.XGetWindowProperty(dpy, root, atom, 0, 1, 0, XA_CARDINAL, ctypes.byref(kind), ctypes.byref(fmt),
                                         ctypes.byref(count), ctypes.byref(left), ctypes.byref(data)) == 0:
            if data.value and fmt.value == 32 and count.value == 1:
                server = ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[0]  # format 32 comes as longs
            if data.value:
                x.XFree(data)
        if server is None:
            return "none"
        r, w, h, u = ctypes.c_ulong(), ctypes.c_uint(), ctypes.c_uint(), ctypes.c_uint()
        i = ctypes.c_int()
        if not x.XGetGeometry(dpy, root, ctypes.byref(r), ctypes.byref(i), ctypes.byref(i), ctypes.byref(w),
                              ctypes.byref(h), ctypes.byref(u), ctypes.byref(u)):
            return "none"
        return (server, *_main_area(dpy, root, (w.value, h.value), warn))

    try:
        got = _with_root(display, action, warn, fail="none")
    except AttributeError as err:
        warn(f"{LIBX11} lacks a call: {err}")
        return None
    return None if got == "none" else got


def ask_xwayland_size(display, server, width, height, warn):
    """Ask gamescope for X server `server` at width x height, no larger than its output, as Steam asks
    for a game's resolution: GAMESCOPE_XWAYLAND_MODE_CONTROL on the root of `display` (one of
    gamescope's servers). True when asked; the server changes size shortly after."""
    def action(x, dpy, root):
        values = (ctypes.c_ulong * 4)(server, width, height, 0)
        x.XChangeProperty(dpy, root, x.XInternAtom(dpy, b"GAMESCOPE_XWAYLAND_MODE_CONTROL", 0), XA_CARDINAL, 32,
                          PROP_MODE_REPLACE, ctypes.cast(values, ctypes.c_char_p), 4)

    return _with_root(display, action, warn)


def monitors(display, warn):
    """How many active monitors `display`'s root has (RandR 1.5), or 0 when that cannot be told."""
    xr = _xrandr(warn)
    if not xr:
        return 0

    def action(_x, dpy, root):
        n = ctypes.c_int(0)
        info = xr.XRRGetMonitors(dpy, root, 1, ctypes.byref(n))
        if not info:
            warn(f"{display} answers no RandR monitors")
            return 0
        xr.XRRFreeMonitors(info)
        return n.value

    return _with_root(display, action, warn, fail=0)
