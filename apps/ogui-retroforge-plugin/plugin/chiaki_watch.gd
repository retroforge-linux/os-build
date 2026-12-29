extends "rom_watch.gd"

## Automatic relisting of PlayStation Remote Play's card (library_playstation.gd, .claude/plans/chiaki-ng.plan.md
## D1): rom_watch.gd's rules (a change counts once two polls in a row agree, never while a game runs),
## over chiaki-ng's install (~/emulators/chiaki-ng/current, retroforge-emu's link to its AppImage)
## instead of ~/roms. chiaki-ng downloaded or removed from Apps shows or hides the card. No OGUI
## types, as rom_watch.gd. plugin.gd watches RetroArch's install with it too (library_retroarch.gd).

const APP := "chiaki-ng"

var app_dir: String


## Returns self: ChiakiWatch.new().watch_chiaki(dir).
func watch_chiaki(dir_path: String) -> RefCounted:
	app_dir = dir_path
	return self


## The app's folder under ~/emulators (retroforge-emu's EMU_DIR).
static func default_dir(app := APP) -> String:
	return OS.get_environment("HOME").path_join("emulators").path_join(app)


func snapshot() -> PackedStringArray:
	var lines := PackedStringArray()
	var current := app_dir.path_join("current")
	if FileAccess.file_exists(current):  # follows the link: a dangling one is not installed
		lines.append("%s %d" % [current, FileAccess.get_modified_time(current)])
	return lines
