# run_with — which emulator a game runs in: launch.conf's, or RetroArch with a core the player downloaded
# (user, 2026-12-29). The player's choice, first one set wins:
#
#   game    ~/.config/retroforge/games/<system>/<rom key>.conf   RUN_WITH=<choice>   Game settings > Emulator
#   system  ~/.config/retroforge/run-with.conf                   <system>=<choice>   Main menu > Apps > RetroArch
#
#   <choice> = own                  the system's own emulator, launch.conf's
#            | retroarch:<core>     RetroArch with <core>_libretro.so
#
# With neither, launch.conf's. A choice nothing here reads is a warning and the next level decides. A core
# that is gone is NOT replaced by the system's emulator: that one has other saves, so the launch says what is
# missing (missing-core). The plugin's run_with.gd writes both files and has the same rules.
#
# RetroArch's emulator.json says where its cores are and what a system is called in their .info files:
#   "cores": {"folder": <under $HOME>, "info": <under $HOME>, "systems": {"snes": ["<database name>", ...]}}
# and its args carry "{core}". A system not listed there never runs in it.

import re

KEY = "RUN_WITH"
OWN = "own"
RETROARCH = "retroarch"
CORE = "{core}"  # in the definition's args
CHOICE = re.compile(RETROARCH + r":([A-Za-z0-9_-]+)")


def cores_ok(spec, safe_relative):
    """The definition's "cores" (the header)."""
    return (isinstance(spec, dict) and set(spec) == {"folder", "info", "systems"}
            and safe_relative(spec["folder"]) and safe_relative(spec["info"])
            and isinstance(spec["systems"], dict) and bool(spec["systems"])
            and all(isinstance(k, str) and re.fullmatch(r"[a-z0-9_]+", k) and isinstance(v, list) and v
                    and all(isinstance(n, str) and n for n in v) for k, v in spec["systems"].items()))


def core_file(spec, core):
    """The core's path under $HOME."""
    return f"{spec['folder']}/{core}_libretro.so"


def chosen_core(system, game_conf, system_conf, warn):
    """The core this game runs in, in RetroArch, or None: the system's own emulator."""
    for where, value in (("the game's settings", game_conf.get(KEY, "")), ("run-with.conf", system_conf.get(system, ""))):
        if value == OWN:
            return None
        m = CHOICE.fullmatch(value)
        if m:
            return m.group(1)
        if value:
            warn(f"{system}: {where} say to run with {value!r}, which is no choice: ignored")
    return None
