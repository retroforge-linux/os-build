extends RefCounted
## RetroForge's background work (retroforge-background.slice: the scheduled store update, Steam's shader
## pre-cache after a game, the store art fetch) frozen while a game, emulator or app OGUI started runs,
## and thawed where it was once none does (user, 2026-12-09: "all these scheduled tasks are paused while
## gaming"). /usr/lib/retroforge/background does the freezing; the player's own installs and updates
## (OGUI's InstallManager, Update now) are not in that slice and keep running.
##
## Synced from LaunchManager's running apps at every launch and stop, and at the plugin's start (a thaw
## when nothing runs: a freeze left by an OGUI that ended during a game). Spawned, never waited for: the
## helper's systemctl call must not hold OGUI's frame.

const HELPER := "/usr/lib/retroforge/background"
const Spawn := preload("spawn.gd")

var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var logger := Log.get_logger("RetroForgeBackground", Log.LEVEL.INFO)
var helper := HELPER
var _frozen := -1  # -1 unknown (the first sync always says), 0 thawed, 1 frozen


func setup() -> RefCounted:
	if not FileAccess.file_exists(helper):
		return self
	launch_manager.app_launched.connect(_on_app)
	launch_manager.app_stopped.connect(_on_app)
	launch_manager.all_apps_stopped.connect(_on_change)
	_on_change()
	return self


func detach() -> void:
	if launch_manager.app_launched.is_connected(_on_app):
		launch_manager.app_launched.disconnect(_on_app)
	if launch_manager.app_stopped.is_connected(_on_app):
		launch_manager.app_stopped.disconnect(_on_app)
	if launch_manager.all_apps_stopped.is_connected(_on_change):
		launch_manager.all_apps_stopped.disconnect(_on_change)
	if _frozen == 1:
		Spawn.run(helper, ["thaw"])  # the plugin going: nothing would thaw it later
		_frozen = 0


func _on_app(_app: RunningApp) -> void:
	_on_change()


## app_stopped comes before the app leaves the running list: the list is read a frame later.
func _on_change() -> void:
	await (Engine.get_main_loop() as SceneTree).process_frame
	var playing := 1 if not launch_manager.get_running().is_empty() else 0
	if playing == _frozen:
		return
	_frozen = playing
	logger.info("background work " + ("frozen: a game runs" if playing else "thawed: no game runs"))
	Spawn.run(helper, ["freeze" if playing else "thaw"])
