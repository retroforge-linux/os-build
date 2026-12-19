extends RefCounted
## The motion sensors (the Qualcomm Sensor Core's accelerometer and gyroscope, through InputPlumber's
## DualSense Edge: packages/inputplumber 0006) stream only while a game, emulator or app OGUI started
## runs. An open stream keeps the sensor DSP awake (Pocket Max, 2026-12-19: 0 % asleep streaming, 100 %
## with it closed). /usr/lib/retroforge/motion flips InputPlumber's filter; its sleep unit stops the
## stream across suspend whatever this asked for.
##
## Synced from LaunchManager's running apps at every launch and stop, and at the plugin's start (off when
## nothing runs). Spawned, never waited for: the helper's D-Bus calls must not hold OGUI's frame.

const HELPER := "/usr/lib/retroforge/motion"
const Spawn := preload("spawn.gd")

var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var logger := Log.get_logger("RetroForgeMotion", Log.LEVEL.INFO)
var helper := HELPER
var _on := -1  # -1 unknown (the first sync always says), 0 off, 1 on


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
	if _on == 1:
		Spawn.run(helper, ["off"])  # the plugin going: nothing would stop it later
		_on = 0


func _on_app(_app: RunningApp) -> void:
	_on_change()


## app_stopped comes before the app leaves the running list: the list is read a frame later.
func _on_change() -> void:
	await (Engine.get_main_loop() as SceneTree).process_frame
	var playing := 1 if not launch_manager.get_running().is_empty() else 0
	if playing == _on:
		return
	_on = playing
	logger.info("motion sensors " + ("on: a game runs" if playing else "off: no game runs"))
	Spawn.run(helper, ["on" if playing else "off"])
