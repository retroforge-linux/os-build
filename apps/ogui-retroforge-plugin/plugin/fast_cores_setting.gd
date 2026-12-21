extends "conf_toggle.gd"
## Settings > Games > "Fast cores only": how "Run on fast cores" (a game's choice on its RetroForge
## settings page, or an emulator's default in Apps) puts a game there. Off, the default: preferred, a
## uclamp.min on each of its threads, so they run on the fast cores and spill onto the slow ones only
## when every fast one is busy. On: pinned with taskset, never on a slow core, even when the fast ones
## are all busy. FAST_CORES=pin|prefer in ~/.config/retroforge/fast-cores.conf, which python/fastcores.py
## reads at each launch (retroforge-launch, retroforge-steam-direct, the store
## tool); a running game keeps how it started.

const KEY := "FAST_CORES"


func setup(scene_tree: SceneTree) -> RefCounted:
	logger = Log.get_logger("RetroForgeFastCores", Log.LEVEL.INFO)
	row_name = "RetroForgeFastCores"
	title = "Fast cores only"
	description = "How Run on fast cores works, for every game and emulator that has it on. Off: they prefer the fast CPU cores and use the slow ones only when all fast ones are busy. On: they never use the slow cores."
	general_after = "RetroForgePauseInMenus"
	return super(scene_tree)


## ~/.config/retroforge/fast-cores.conf ($XDG_CONFIG_HOME when set), as python/fastcores.py finds it.
static func conf_path() -> String:
	return conf_file("fast-cores.conf")


## Whether the conf's last FAST_CORES line says pin; anything else, or no file, is prefer.
static func pinned() -> bool:
	return last_value(conf_path(), KEY) == "pin"


func is_on() -> bool:
	return pinned()


func path() -> String:
	return conf_path()


func text(on: bool) -> String:
	return "# Settings > Games > Fast cores only (python/fastcores.py)\n%s=%s\n" % [KEY, "pin" if on else "prefer"]


func said(on: bool) -> String:
	return "Run on fast cores: " + ("pinned" if on else "preferred")
