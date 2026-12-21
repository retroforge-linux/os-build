extends "conf_toggle.gd"
## Settings > Developer > "Game crash dumps": off, the default, a game that crashes leaves no core file and
## is gone at once (systemd-coredump logs the crash); on, its core is kept for coredumpctl, which holds
## the crashed game's memory until it is written (41-46 s for Ghostrunner on the MANGMI Air X).
## GAME_CORE_DUMPS=on|off in ~/.config/retroforge/game-core-dumps.conf, which python/crash_dumps.py
## (retroforge-launch, the store tool) and retroforge-steam-direct read at each launch; a running game keeps how
## it started.

const KEY := "GAME_CORE_DUMPS"


func setup(scene_tree: SceneTree) -> RefCounted:
	logger = Log.get_logger("RetroForgeCrashDumps", Log.LEVEL.INFO)
	row_name = "RetroForgeCrashDumps"
	title = "Game crash dumps"
	description = "For debugging. On: a game that crashes saves its memory to a file (coredumpctl), which can take up to a minute and space on the card. Off: it closes at once. For emulators, store games and Steam games."
	general_after = "RetroForgeFastCores"
	return super(scene_tree)


## ~/.config/retroforge/game-core-dumps.conf ($XDG_CONFIG_HOME when set), as python/crash_dumps.py finds it.
static func conf_path() -> String:
	return conf_file("game-core-dumps.conf")


## Whether the conf's last GAME_CORE_DUMPS line says on; anything else, or no file, is off.
static func enabled() -> bool:
	return last_value(conf_path(), KEY) == "on"


func is_on() -> bool:
	return enabled()


func path() -> String:
	return conf_path()


func text(on: bool) -> String:
	return "# Settings > Developer > Game crash dumps (python/crash_dumps.py)\n%s=%s\n" % [KEY, "on" if on else "off"]
