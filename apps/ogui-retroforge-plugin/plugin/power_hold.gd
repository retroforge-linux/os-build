extends RefCounted
## A hold of the power key opens OGUI's power menu, as on Android (user, 2026-12-21); a tap still
## suspends. The key is read by retroforge-powerbuttond (root), which suspends on a tap: held past its
## long-press time (1 s), it writes the time of the hold (Unix ms) to REQUEST, and this opens the power
## menu on it, over a game too, as the main menu's Power does. Held on to 10 s, the daemon powers off
## anyway, for a screen that no longer answers.
##
## The daemon asks only while this listens: listening_path() holds OGUI's pid. With no live listener
## (the boot splash, a shell that crashed) a hold powers off on release, as before the menu.
##
## The hold reaches OGUI as input of its own (HOLD_ACTION, bound to no key), so what wakes on input
## wakes with it: the screensaver and OGUI's dimmed screen (PowerSaver), both watching window_input.

const Xdg := preload("xdg.gd")
const REQUEST := "/run/retroforge/power-menu"
const HOLD_ACTION := "retroforge_power_hold"
const POLL := 0.2  # s between looks at REQUEST
const FRESH_MS := 3000  # an ask older than this (OGUI was frozen, or started after it) opens nothing

var popup_state_machine := load("res://assets/state/state_machines/popup_state_machine.tres") as StateMachine
var power_state := load("res://assets/state/states/power_menu.tres") as State
var logger := Log.get_logger("RetroForgePowerHold", Log.LEVEL.INFO)
var request_path := REQUEST  # a seam for tests
var _timer: Timer
var _seen := 0  # REQUEST's modified time at the last look: the daemon asks at most once in 2 s


func setup(scene_tree: SceneTree) -> RefCounted:
	if not InputMap.has_action(HOLD_ACTION):
		InputMap.add_action(HOLD_ACTION)
	_seen = _modified()
	_timer = Timer.new()
	_timer.name = "RetroForgePowerHoldTimer"
	_timer.wait_time = POLL
	_timer.timeout.connect(_look)
	scene_tree.root.add_child(_timer)
	_timer.start()
	_listen(true)
	return self


func detach() -> void:
	_listen(false)
	if is_instance_valid(_timer):
		_timer.queue_free()


## Where OGUI's pid tells retroforge-powerbuttond that a hold opens the menu here.
static func listening_path() -> String:
	return Xdg.runtime_dir().path_join("retroforge").path_join("power-menu.pid")


func _listen(on: bool) -> void:
	var path := listening_path()
	if not on:
		DirAccess.remove_absolute(path)
		return
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		logger.warn("cannot write %s: a power key hold powers off instead of opening the menu" % path)
		return
	f.store_string("%d\n" % OS.get_process_id())


func _modified() -> int:
	return FileAccess.get_modified_time(request_path) if FileAccess.file_exists(request_path) else 0


func _look() -> void:
	var modified := _modified()
	if modified == _seen:
		return
	_seen = modified
	var asked := FileAccess.get_file_as_string(request_path).strip_edges()
	var age := int(Time.get_unix_time_from_system() * 1000.0) - asked.to_int()
	if not asked.is_valid_int() or absi(age) > FRESH_MS:
		return
	open_menu()


## The power menu over whatever is up, after the hold's input; already open, it stays as it is.
func open_menu() -> void:
	for pressed in [true, false]:
		var hold := InputEventAction.new()
		hold.action = HOLD_ACTION
		hold.pressed = pressed
		Input.parse_input_event(hold)
	if popup_state_machine.current_state() == power_state:
		return
	logger.info("power key held: power menu")
	popup_state_machine.push_state(power_state)
