extends RefCounted

## Once a game is on screen, a notification names the buttons that open its emulator's menu (or quit it,
## where a pad cannot open one): hotkeys.gd's hint(). For each emulator's first TIMES games only; Main
## menu > Apps and Help keep the full list.

const Hotkeys := preload("hotkeys.gd")
const SECTION := "retroforge"
const KEY := "hotkey_hint_"  # + the emulator's id: how many of its games have shown it
const TIMES := 3
const SHOW_SECS := 8.0
const POLL_SECS := 1.0

var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var notification_manager := load("res://core/global/notification_manager.tres") as NotificationManager
var logger := Log.get_logger("RetroForgeHotkeys", Log.LEVEL.INFO)
var tree: SceneTree
var roms  # library_roms.gd


func setup(scene_tree: SceneTree, rom_library) -> RefCounted:
	tree = scene_tree
	roms = rom_library
	launch_manager.app_launched.connect(_on_app_launched)
	return self


func detach() -> void:
	if launch_manager.app_launched.is_connected(_on_app_launched):
		launch_manager.app_launched.disconnect(_on_app_launched)


## The hint for a launch, "" for none: not a ROM (an emulator's Open has no game to be in), nothing to
## say, or said often enough.
func text_for(item: LibraryLaunchItem) -> String:
	if item == null or item._provider_id != "retroforge-roms" or not item.metadata.has("system"):
		return ""
	var emulator: String = roms.emulator_of(item)
	if int(settings.get_value(SECTION, KEY + emulator, 0)) >= TIMES:
		return ""
	return Hotkeys.hint(emulator)


## OGUI's loading screen covers the notification, so it waits for the game's window.
func _on_app_launched(app: RunningApp) -> void:
	var text := text_for(app.launch_item)
	if text == "":
		return
	var loading: Node = tree.root.find_child("GameLoading", true, false)
	await tree.create_timer(POLL_SECS).timeout
	while is_instance_valid(loading) and loading.get("game_launching") == true:
		await tree.create_timer(POLL_SECS).timeout
	if not app in launch_manager.get_running():
		return  # it never started, or is over: not counted
	var key: String = KEY + roms.emulator_of(app.launch_item)
	settings.set_value(SECTION, key, int(settings.get_value(SECTION, key, 0)) + 1)
	var note := Notification.new(text)
	note.timeout = SHOW_SECS
	notification_manager.show(note)
	logger.info(text)
