extends RefCounted
## The motion sensors (the Qualcomm Sensor Core's accelerometer and gyroscope, through InputPlumber:
## packages/inputplumber 0006) stream only while a game, emulator or app OGUI started runs that can use
## them: not a PC game on the Xbox 360 pad with gyro aiming off, a pad with no motion of its own
## (pad_types.gd uses_motion). An open stream keeps the sensor DSP awake (Pocket Max, 2026-12-19: 0 %
## asleep streaming, 100 % with it closed). /usr/lib/retroforge/motion flips InputPlumber's filter;
## its sleep unit stops the stream across suspend whatever this asked for.
##
## Synced from LaunchManager's running apps at every launch and stop, when a game's Controller or Gyro
## row changes, and at the plugin's start (off when nothing runs). Spawned, never waited for: the
## helper's D-Bus calls must not hold OGUI's frame.

const HELPER := "/usr/lib/retroforge/motion"
const Spawn := preload("spawn.gd")
const PadTypes := preload("pad_types.gd")
const GyroAim := preload("gyro_aim.gd")

var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var settings_manager := load("res://core/global/settings_manager.tres") as SettingsManager
var logger := Log.get_logger("RetroForgeMotion", Log.LEVEL.INFO)
var helper := HELPER
var _on := -1  # -1 unknown (the first sync always says), 0 off, 1 on


func setup() -> RefCounted:
	if not FileAccess.file_exists(helper):
		return self
	launch_manager.app_launched.connect(_on_app)
	launch_manager.app_stopped.connect(_on_app)
	launch_manager.all_apps_stopped.connect(_on_change)
	settings_manager.setting_changed.connect(_on_setting)
	_on_change()
	return self


func detach() -> void:
	if launch_manager.app_launched.is_connected(_on_app):
		launch_manager.app_launched.disconnect(_on_app)
	if launch_manager.app_stopped.is_connected(_on_app):
		launch_manager.app_stopped.disconnect(_on_app)
	if launch_manager.all_apps_stopped.is_connected(_on_change):
		launch_manager.all_apps_stopped.disconnect(_on_change)
	if settings_manager.setting_changed.is_connected(_on_setting):
		settings_manager.setting_changed.disconnect(_on_setting)
	if _on == 1:
		Spawn.run(helper, ["off"])  # the plugin going: nothing would stop it later
		_on = 0


func _on_app(_app: RunningApp) -> void:
	_on_change()


func _on_setting(section: String, key: String, _value: Variant) -> void:
	if section.begins_with("game.") and key in [PadTypes.CONTROLLER_KEY, GyroAim.OUTPUT]:
		_on_change()


## Whether a running app can use the motion sensors (pad_types.gd uses_motion), by its launch item's
## library and its settings. One OGUI knows nothing of can.
func _uses_motion(app: RunningApp) -> bool:
	var item := app.launch_item
	if not item:
		return true
	var section := PadTypes.section(item.name)
	return PadTypes.uses_motion(item._provider_id, str(settings_manager.get_value(section, PadTypes.CONTROLLER_KEY, "")),
		str(settings_manager.get_value(section, GyroAim.OUTPUT, "")))


## app_stopped comes before the app leaves the running list: the list is read a frame later.
func _on_change() -> void:
	await (Engine.get_main_loop() as SceneTree).process_frame
	var playing := 0
	for app: RunningApp in launch_manager.get_running():
		if _uses_motion(app):
			playing = 1
			break
	if playing == _on:
		return
	_on = playing
	logger.info("motion sensors " + ("on: a game that can use them runs" if playing else "off: no game that uses them runs"))
	Spawn.run(helper, ["on" if playing else "off"])
