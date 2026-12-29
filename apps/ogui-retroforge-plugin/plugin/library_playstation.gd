extends Library
## PlayStation Remote Play's card (.claude/plans/chiaki-ng.plan.md D1): one card, on OGUI's Installed tab
## and the plugin's Apps tab (tagged "app": OGUI 0077 keeps it off All Games), while chiaki-ng is
## installed (Apps > Download). It runs `retroforge-launch --gui chiaki-ng`,
## chiaki-ng's own UI, as Apps > chiaki-ng > Open does: the player pairs a console and streams from it
## there. Launched like any game, so chiaki-ng gets gamescope's focus, its gamepad profile and Exit.
## chiaki_watch.gd relists it when chiaki-ng is installed or removed. library_retroarch.gd extends this
## for RetroArch's card.

const LibraryRoms := preload("library_roms.gd")
const LaunchArgs := preload("launch_args.gd")
const LIBRARY := "retroforge-playstation"
const APP := "chiaki-ng"
const NAME := "PlayStation Remote Play"

var app := APP
var card_name := NAME
var emulators_dir := OS.get_environment("HOME").path_join("emulators")  # test seam
var launcher := LibraryRoms.LAUNCHER  # test seam


# Set in _ready, not _init: overriding _init skips Library._init, which registers the library.
func _ready() -> void:
	library_id = LIBRARY
	store_id = "retroforge"
	supports_uninstall = false
	logger = Log.get_logger("RetroForgePlayStation", Log.LEVEL.INFO)


## retroforge-launch's failures (chiaki-ng removed meanwhile...) as a popup, as ROM cards.
func get_app_lifecycle_hooks() -> Array[AppLifecycleHook]:
	var hooks: Array[AppLifecycleHook] = [LibraryRoms.LaunchFailure.new()]
	return hooks


## The app's icon on OGUI's loading screen (patch 0043), as its Open has.
func get_launcher_icon(_item: LibraryLaunchItem) -> String:
	return LaunchArgs.emulator_icon(emulators_dir, app)


func get_library_launch_items() -> Array[LibraryLaunchItem]:
	var items: Array[LibraryLaunchItem] = []
	if installed(emulators_dir, app):
		items.append(launch_item(launcher, app, card_name))
	_drop_stale(items)
	logger.info("%s: %s %s" % [card_name, app, "installed" if items else "not installed"])
	return items


## Whether the app is installed: retroforge-emu's `current` link to its AppImage.
static func installed(emulators: String, id := APP) -> bool:
	return FileAccess.file_exists(emulators.path_join(id).path_join("current"))


static func launch_item(launcher_path: String, id := APP, title := NAME) -> LibraryLaunchItem:
	var item := LibraryLaunchItem.new()
	item.name = title
	item.provider_app_id = id
	item.command = launcher_path
	item.args = PackedStringArray(["--gui", id])
	item.tags = PackedStringArray(["retroforge", "app"])
	item.categories = PackedStringArray(["game"])
	item.installed = true
	return item


## OGUI's load_library only ever adds: the card goes when the app is removed.
func _drop_stale(items: Array[LibraryLaunchItem]) -> void:
	if not items.is_empty():
		return
	for item in library_manager.get_library_items([]):
		if item.get_launch_item(library_id):
			logger.info("%s: %s removed, its card goes" % [card_name, app])
			library_manager.remove_library_launch_item(library_id, item.name)
