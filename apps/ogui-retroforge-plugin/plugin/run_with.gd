extends RefCounted
## "Run with": a game, or every game of a system, in RetroArch with a core the player downloaded there,
## instead of the system's own emulator (user, 2026-12-29). retroforge-launch starts it
## (python/run_with.py, whose header has the files and the rules; the same ones are here):
##   - per game, Game settings > Emulator: RUN_WITH=<choice> in the game's conf. No line = the system's.
##   - per system, Main menu > Apps > RetroArch: <system>=<choice> in ~/.config/retroforge/run-with.conf.
##     No line = the system's own emulator.
## A choice is "own" or "retroarch:<core>". A core shows for a system when its .info file, which comes with
## RetroArch's download, lists the system by the name RetroArch's emulator.json has for it ("cores").
## A chosen core that is gone stays listed, as missing: the launch says so, and here is where to change it.
## No OGUI types, so tests/test-plugin.sh can run it in a stock Godot.

const LaunchArgs := preload("launch_args.gd")
const Xdg := preload("xdg.gd")
const RETROARCH := "retroarch"
const KEY := "RUN_WITH"
const OWN := "own"
const CORE_SUFFIX := "_libretro.so"
const TITLE := "Run with"
const GET_CORES := "To play library games in RetroArch, download a core there (Online Updater > Core Downloader). Its systems then show here, and each game gets a Run with choice in its own settings, under Emulator."

## The image's emulator definitions (the tests' own copy there).
static var data_dir := "/usr/share/retroforge/emulators"


static func conf_path() -> String:
	return Xdg.config_home().path_join("retroforge/run-with.conf")


static func installed() -> bool:
	return FileAccess.file_exists(_home().path_join("emulators/retroarch/current"))


## The definition's "cores": {"folder", "info", "systems": {system: [database names]}}, {} when unreadable.
static func spec() -> Dictionary:
	var data = JSON.parse_string(LaunchArgs.read_text(data_dir.path_join("retroarch/emulator.json")))
	var cores = data.get("cores") if data is Dictionary else null
	return cores if cores is Dictionary else {}


## The downloaded cores that play a system, by name: [{"id": "snes9x", "name": "Snes9x"}].
static func cores_for(system: String) -> Array:
	var cores := spec()
	var names: Array = cores.get("systems", {}).get(system, [])
	var out: Array = []
	if names.is_empty():
		return out
	for file in DirAccess.get_files_at(_home().path_join(cores["folder"])):
		if not file.ends_with(CORE_SUFFIX):
			continue
		var id := file.trim_suffix(CORE_SUFFIX)
		var info := _info(id, cores)
		if _core_of(RETROARCH + ":" + id) != "" and Array(info.get("database", "").split("|")).any(func(name): return name in names):
			out.append({"id": id, "name": info.get("corename", id)})
	out.sort_custom(func(a, b): return a["name"].naturalnocasecmp_to(b["name"]) < 0)
	return out


## A core's name for the player: its .info's, or its file's without one.
static func core_name(id: String) -> String:
	var cores := spec()
	return _info(id, cores).get("corename", id) if not cores.is_empty() else id


## What a system is set to: "retroarch:<core>", or "" for its own emulator.
static func system_choice(system: String) -> String:
	var value := LaunchArgs.conf_value(LaunchArgs.read_text(conf_path()), system)
	return value if _core_of(value) != "" else ""


## Save it ("" = its own emulator). False when it could not be written.
static func set_system_choice(system: String, value: String) -> bool:
	return LaunchArgs.set_conf_value(conf_path(), system, value)


## What a game is set to: "" (as its system), OWN or "retroarch:<core>".
static func game_choice(system: String, rom: String) -> String:
	var value := LaunchArgs.game_value(system, rom, KEY)
	return value if value == OWN or _core_of(value) != "" else ""


static func set_game_choice(system: String, rom: String, value: String) -> bool:
	return LaunchArgs.set_game_value(system, rom, KEY, value)


## The emulator a game runs in; `own` is its system's.
static func emulator_of(system: String, rom: String, own: String) -> String:
	var value := game_choice(system, rom)
	if value == "":
		value = system_choice(system)
	return RETROARCH if _core_of(value) != "" and spec().get("systems", {}).has(system) else own


## A system's items on RetroArch's page, [{"value", "label"}]; [] when there is nothing to choose.
static func system_items(system: String, own_name: String) -> Array:
	var cores := _core_items(system, [system_choice(system)])
	return [] if cores.is_empty() else [{"value": "", "label": own_name + " (default)"}] + cores


## A game's items, the same way.
static func game_items(system: String, rom: String, own_name: String) -> Array:
	var of_system := system_choice(system)
	var cores := _core_items(system, [game_choice(system, rom), of_system])
	if cores.is_empty():
		return []
	var now := own_name
	for item in cores:
		if item["value"] == of_system:
			now = item["label"]
	return [{"value": "", "label": "System default (%s)" % now}, {"value": OWN, "label": own_name}] + cores


## What to say when a game's own emulator is not installed and a downloaded core plays its system (user,
## 2026-12-29): {"text", "value"}, value the core to offer, "" when there are several (the player picks one).
## {} without such a core.
static func instead(system: String, own_name: String, system_name: String) -> Dictionary:
	var cores := cores_for(system) if installed() else []
	if cores.is_empty():
		return {}
	var text := own_name + " is not installed.\n"
	if cores.size() > 1:
		return {"value": "", "text": text + "RetroArch can run this game: choose a core under Run with, in the game's settings under Emulator."}
	return {"value": "%s:%s" % [RETROARCH, cores[0]["id"]],
		"text": text + "Run this game in RetroArch (%s) instead?\nFor every %s game: Main menu > Apps > RetroArch." % [cores[0]["name"], system_name]}


static func about(own_name: String) -> String:
	return "RetroArch keeps its own saves, separate for each core: progress in %s does not carry over, and comes back with it." % own_name


## The downloaded cores (none while RetroArch is not installed), and a saved one that is not there.
static func _core_items(system: String, saved: Array) -> Array:
	var out: Array = []
	if not spec().get("systems", {}).has(system):
		return out
	for core in cores_for(system) if installed() else []:
		out.append({"value": "%s:%s" % [RETROARCH, core["id"]], "label": "RetroArch: " + core["name"]})
	for value in saved:
		var id := _core_of(value)
		if id != "" and not out.any(func(item): return item["value"] == value):
			out.append({"value": value, "label": "RetroArch: %s (missing)" % core_name(id)})
	return out


## The core a choice names, "" for any other value.
static func _core_of(value: String) -> String:
	var m := RegEx.create_from_string("^retroarch:([A-Za-z0-9_-]+)$").search(value)
	return m.get_string(1) if m else ""


static func _info(id: String, cores: Dictionary) -> Dictionary:
	var out := {}
	var line_re := RegEx.create_from_string("^(corename|database)\\s*=\\s*\"(.*)\"\\s*$")
	for line in LaunchArgs.read_text(_home().path_join(cores["info"]).path_join(id + "_libretro.info")).split("\n"):
		if not (line.begins_with("corename") or line.begins_with("database")):
			continue
		var m := line_re.search(line)
		if m and m.get_string(2) != "":
			out[m.get_string(1)] = m.get_string(2)
	return out


static func _home() -> String:
	return OS.get_environment("HOME")
