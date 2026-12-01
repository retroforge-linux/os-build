extends RefCounted
## Settings > Developer > "Developer tools": on, retroforge-devtools.target runs Perfetto (tracebox
## traced + traced_probes), Mesa's GPU counters (pps-producer) and lets the player profile with perf;
## off, none of it runs. The choice is kept in OGUI's settings and the target is started again at
## each session start while it is on. polkit 50-retroforge-devtools.rules allows exactly start/stop.
## Dev images only: a release image has no target (rootfs/lib-assemble-devpack.sh), so no switch.

const GeneralBox := preload("general_box.gd")
const UNIT := "retroforge-devtools.target"
const SECTION := "retroforge"
const KEY := "developer_tools"

var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var notification_manager := load("res://core/global/notification_manager.tres")
var toggle_scene := load("res://core/ui/components/toggle.tscn") as PackedScene
var logger := Log.get_logger("RetroForgeDevTools", Log.LEVEL.INFO)

## Test seams.
var systemctl := "systemctl"
var unit_path := "/usr/lib/systemd/system/" + UNIT
var tree: SceneTree
var _toggle: Control  # OGUI Toggle


## Starts the target when the player left it on. Not awaited: the session does not wait for it.
func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	if available() and enabled():
		_start_at_session_start()
	return self


func available() -> bool:
	return FileAccess.file_exists(unit_path)


func enabled() -> bool:
	return settings.get_value(SECTION, KEY, false) as bool


func _start_at_session_start() -> void:
	if not await _systemctl("start"):
		notification_manager.show(Notification.new("Could not start Developer tools"))


## `systemctl start|stop retroforge-devtools.target`, off the main thread. True when it worked.
func _systemctl(verb: String) -> bool:
	var cmd := Command.create(systemctl, [verb, UNIT])
	var code := -1
	if cmd.execute() == OK:
		code = await cmd.finished as int
	if code != 0:
		logger.warn("systemctl %s %s exited %d: %s" % [verb, UNIT, code, cmd.stderr.strip_edges()])
	return code == 0


## Add the toggle at the end of `into` (Settings > Developer), else under Settings > General after
## Game crash dumps. False when the layout differs; true with no toggle on a release image.
func attach(into: Node = null) -> bool:
	if not available():
		return true
	var box: Node = into if into else GeneralBox.find(tree.root.find_child("GeneralSettings", true, false))
	if not box:
		return false
	var after: Node = null if into else box.get_node_or_null("RetroForgeCrashDumps")
	_toggle = toggle_scene.instantiate()
	_toggle.name = "RetroForgeDevTools"
	_toggle.text = "Developer tools"
	_toggle.description = "For debugging performance. On: Perfetto tracing, GPU counters and perf run, and anyone using this device or signed in to it can record what it is doing. Uses more battery while on."
	_toggle.separator_visible = false  # as the rows around it; read in _ready, so before add_child
	box.add_child(_toggle)
	if after:
		box.move_child(_toggle, after.get_index() + 1)
	_toggle.button_pressed = enabled()  # the setter does not emit toggled
	_toggle.toggled.connect(_on_toggled)
	return true


func detach() -> void:
	if is_instance_valid(_toggle):
		_toggle.queue_free()


## The Toggle only emits on the player's input. A failed start or stop puts the toggle back.
func _on_toggled(on: bool) -> void:
	settings.set_value(SECTION, KEY, on)
	if await _systemctl("start" if on else "stop"):
		logger.info("Developer tools: " + ("on" if on else "off"))
		return
	settings.set_value(SECTION, KEY, not on)
	notification_manager.show(Notification.new("Could not turn Developer tools " + ("on" if on else "off")))
	if is_instance_valid(_toggle):
		_toggle.button_pressed = not on
