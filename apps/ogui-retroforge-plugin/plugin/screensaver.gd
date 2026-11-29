extends RefCounted
## Settings > General > "Screensaver" and "Screensaver style": after the chosen time with no input in
## OGUI's menus, a screensaver in the manner of Steam's Big Picture one covers the screen
## (screensaver_screen.gd): the art of the games on the device, or the RetroForge logo bouncing
## around. Any input takes it away and does nothing else.
##
## Not while a game or app runs: its own screen is what the player left there. OGUI's PowerSaver is
## left as it is, so the screen still dims after 5 minutes without input and the board suspends
## after 20 on battery, under the screensaver too.
##
## Input is watched as PowerSaver watches it (0048): the root window's window_input, emitted before
## any node handles the event, and a stick resting below 0.2 is not activity.
## Stored in OGUI's settings, section "retroforge": screensaver_minutes (0 is off; default 3) and
## screensaver_style ("art", the default, or "logo").

const GeneralBox := preload("general_box.gd")
const SECTION := "retroforge"
const KEY_MINUTES := "screensaver_minutes"
const KEY_STYLE := "screensaver_style"
const DEFAULT_MINUTES := 3
const MINUTES := [0, 1, 3, 5, 10]
const STYLES := ["art", "logo"]
const STYLE_NAMES := ["Game art", "Bouncing logo"]
const STICK_ACTIVITY := 0.2

var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var dropdown_scene := load("res://core/ui/components/dropdown.tscn") as PackedScene
var logger := Log.get_logger("RetroForgeScreensaver", Log.LEVEL.INFO)
var tree: SceneTree
var _screen_script: Script
var _logo_path := ""
var _timer: Timer
var _screen: Node  # screensaver_screen.gd, while it is up
var _minutes_row: Control  # OGUI Dropdown
var _style_row: Control  # OGUI Dropdown


func setup(scene_tree: SceneTree, plugin_base: String) -> RefCounted:
	tree = scene_tree
	_screen_script = load(plugin_base.path_join("screensaver_screen.gd"))
	_logo_path = plugin_base.path_join("screensaver_logo.png")
	_timer = Timer.new()
	_timer.name = "RetroForgeScreensaverTimer"
	_timer.one_shot = true
	_timer.timeout.connect(_on_idle)
	tree.root.add_child(_timer)
	tree.root.window_input.connect(_on_input)
	launch_manager.app_launched.connect(_on_app_launched)
	launch_manager.all_apps_stopped.connect(_restart)
	_restart()
	return self


## Add both rows under Settings > General's Animated Effects. False when the layout differs; the
## screensaver still runs then, with the stored settings.
func attach() -> bool:
	var menu: Node = tree.root.find_child("GeneralSettings", true, false)
	var box: Node = GeneralBox.find(menu)
	var after: Node = box.get_node_or_null("AnimatedEffectsToggle") if box else null
	if not after:
		return false
	_minutes_row = dropdown_scene.instantiate()
	_minutes_row.name = "RetroForgeScreensaver"
	_minutes_row.title = "Screensaver"
	_minutes_row.description = "Shows your games' art after this long without input in the menus, not during a game. Any button brings the menu back."
	_style_row = dropdown_scene.instantiate()
	_style_row.name = "RetroForgeScreensaverStyle"
	_style_row.title = "Screensaver style"
	_style_row.description = "Game art: your library's games, installed or not, the last played first. Bouncing logo: the RetroForge logo."
	box.add_child(_minutes_row)
	box.add_child(_style_row)
	box.move_child(_minutes_row, after.get_index() + 1)
	box.move_child(_style_row, after.get_index() + 2)
	# Only now, in the tree: a Dropdown's items before its _ready segfault OGUI (tests/test-plugin.sh).
	_minutes_row.clear()  # dropdown.tscn ships one placeholder item
	for m in MINUTES:
		_minutes_row.add_item("Off" if m == 0 else "After %d minute%s" % [m, "" if m == 1 else "s"])
	_style_row.clear()
	for style_name in STYLE_NAMES:
		_style_row.add_item(style_name)
	_show_rows()
	_minutes_row.item_selected.connect(_on_minutes_selected)
	_style_row.item_selected.connect(_on_style_selected)
	return true


func detach() -> void:
	if tree.root.window_input.is_connected(_on_input):
		tree.root.window_input.disconnect(_on_input)
	if launch_manager.app_launched.is_connected(_on_app_launched):
		launch_manager.app_launched.disconnect(_on_app_launched)
	if launch_manager.all_apps_stopped.is_connected(_restart):
		launch_manager.all_apps_stopped.disconnect(_restart)
	for node in [_timer, _screen, _minutes_row, _style_row]:
		if is_instance_valid(node):
			node.queue_free()


## Minutes without input before it comes up; 0 is off.
func minutes() -> int:
	var m := settings.get_value(SECTION, KEY_MINUTES, DEFAULT_MINUTES) as int
	return m if m in MINUTES else DEFAULT_MINUTES


func style() -> String:
	var s := str(settings.get_value(SECTION, KEY_STYLE, STYLES[0]))
	return s if s in STYLES else STYLES[0]


func _show_rows() -> void:
	_minutes_row.select(MINUTES.find(minutes()))
	_style_row.select(STYLES.find(style()))
	_style_row.disabled = minutes() == 0


func _on_minutes_selected(index: int) -> void:
	if index >= 0 and index < MINUTES.size():
		settings.set_value(SECTION, KEY_MINUTES, MINUTES[index])
		logger.info("screensaver: " + ("off" if MINUTES[index] == 0 else "after %d min" % MINUTES[index]))
	_show_rows()
	_restart()


func _on_style_selected(index: int) -> void:
	if index >= 0 and index < STYLES.size():
		settings.set_value(SECTION, KEY_STYLE, STYLES[index])
	_show_rows()


func _on_input(event: InputEvent) -> void:
	var motion := event as InputEventJoypadMotion
	if motion and absf(motion.axis_value) < STICK_ACTIVITY:
		return
	if is_instance_valid(_screen) and _screen.showing:
		_screen.dismiss()
		logger.info("screensaver closed by input")
	_restart()


## The idle countdown starts over (or stops, when the screensaver is off).
func _restart() -> void:
	_timer.stop()
	if minutes() > 0:
		_timer.start(minutes() * 60)


func _on_idle() -> void:
	if minutes() == 0 or is_instance_valid(_screen) or not launch_manager.get_running().is_empty():
		return
	_screen = _screen_script.new()
	_screen.setup(style(), _logo_path)
	tree.root.add_child(_screen)  # the last child: its _input sees every event first
	logger.info("screensaver up (%s) after %d min without input" % [style(), minutes()])


## A launch while it is up (from another device over OGUI's socket): the game's screen, not ours.
func _on_app_launched(_app: RunningApp) -> void:
	if is_instance_valid(_screen) and _screen.showing:
		_screen.dismiss()
