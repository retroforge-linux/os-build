extends RefCounted
## The keyboard a Steam game asks Steam for (ISteamUtils::ShowGamepadTextInput: a player name, a save's
## name). `steamcli game run`, which answers the game's Steam calls, passes the request on here
## (its README, "Showing a keyboard"): retroforge-steam-direct gives it this socket in
## STEAMCLI_TEXT_INPUT. One connection is one request: a JSON line {description, text, max_chars,
## password, multiline, floating, ...}; {"shown":true} back once the keyboard is up, {"text":"..."} when
## the player presses Enter. Closing the connection instead is "cancelled", or before the first answer
## "no keyboard". steamcli closes it when the game takes its request back or ends.
##
## The game has no text field of its own for that request: a box over the game shows what is typed, with
## the game's words for it, and OGUI's keyboard types into it as into any field of ours. A floating
## keyboard (ShowFloatingGamepadTextInput) types into the game's own field, through InputPlumber's virtual
## keyboard as Guide + X does: with none to be found the game is told there is no keyboard, rather than
## shown one whose keys go nowhere.
##
## Never over another popup (the Guide menu), nor with no game in front: the game is told no.

const Xdg := preload("xdg.gd")

const POLL := 0.2       # s between looks while a game runs: the game stands still until it is answered
const POLL_IDLE := 1.0  # with none
const REQUEST_WAIT := 2.0  # s for the request's line, which comes with the connection

var gamescope := load("res://core/systems/gamescope/gamescope.tres") as GamescopeInstance
var input_plumber := load("res://core/systems/input/input_plumber.tres") as InputPlumberInstance
var osk := load("res://core/global/keyboard_instance.tres") as KeyboardInstance
var global_state_machine := load("res://assets/state/state_machines/global_state_machine.tres") as StateMachine
var popup_state_machine := load("res://assets/state/state_machines/popup_state_machine.tres") as StateMachine
var in_game_state := load("res://assets/state/states/in_game.tres") as State
var osk_state := load("res://assets/state/states/osk.tres") as State
var popup_state := load("res://assets/state/states/popup.tres") as State
var logger := Log.get_logger("RetroForgeGameKeyboard", Log.LEVEL.INFO)
var _tree: SceneTree
var _server := UDSServer.new()
var _conn: StreamPeerUDS  # the request being answered, null with none
var _context: KeyboardContext  # its keyboard, once shown
var _box: Control  # what is typed, over the game (none for a floating keyboard)
var _field: Control
var _accepted := false
var _closes_on_enter := false  # a floating keyboard for one line, as Steam's


func setup(tree: SceneTree) -> RefCounted:
	_tree = tree
	var path := socket_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	# The last session's: a socket's file stays behind, and nobody listens on it
	DirAccess.remove_absolute(path)
	var err := _server.listen(path)
	if err != OK:
		logger.warn("cannot listen on %s (%s): games get no keyboard" % [path, error_string(err)])
		return self
	_look.call_deferred()
	return self


static func socket_path() -> String:
	return Xdg.runtime_dir().path_join("retroforge/text-input.sock")


func _look() -> void:
	while is_instance_valid(_tree.root):
		await _tree.create_timer(POLL if global_state_machine.has_state(in_game_state) else POLL_IDLE).timeout
		if _conn != null and not _connected(_conn):
			logger.info("the game no longer waits for its keyboard")
			_close()
		while _server.is_connection_available():
			var conn := _server.take_connection()
			# One at a time: steamcli asks for no second one, and a leftover of ours is closed above
			if _conn != null:
				conn.disconnect_from_host()
				continue
			_conn = conn
			var req := await _request(conn)
			if not _show(req):
				_hang_up()


static func _connected(conn: StreamPeerUDS) -> bool:
	conn.poll()
	return conn.get_status() == StreamPeerSocket.STATUS_CONNECTED


## The request's JSON line, {} when none comes.
func _request(conn: StreamPeerUDS) -> Dictionary:
	var line := PackedByteArray()
	var until := Time.get_ticks_msec() + int(REQUEST_WAIT * 1000)
	while Time.get_ticks_msec() < until and not 10 in line:
		var up := _connected(conn)
		var waiting := conn.get_available_bytes() if up else 0
		if waiting > 0:
			line.append_array(conn.get_data(waiting)[1])
		elif not up:
			break
		else:
			await _tree.process_frame
	var req = JSON.parse_string(line.get_string_from_utf8())
	return req if req is Dictionary else {}


func _show(req: Dictionary) -> bool:
	if req.is_empty() or not global_state_machine.has_state(in_game_state) or popup_state_machine.current_state() != null:
		logger.info("a game asked for a keyboard, none shown: %s" % ("no request" if req.is_empty() else "no game in front, or a menu over it"))
		return false
	var floating := bool(req.get("floating", false))
	if floating and not _has_virtual_keyboard():
		logger.warn("a game asked for a keyboard to type into it: InputPlumber's virtual keyboard was not found")
		return false
	_accepted = false
	_closes_on_enter = floating and not bool(req.get("multiline", false))
	if floating:
		_context = KeyboardContext.new(KeyboardContext.TYPE.X11)
		for keyboard in _keyboards():
			if not keyboard.is_connected("key_down", _on_key_down):
				keyboard.connect("key_down", _on_key_down)
	else:
		_open_box(req)
		_context = KeyboardContext.new(KeyboardContext.TYPE.GODOT, _field)
		_context.submitted.connect(func() -> void: _accepted = true)
	_context.exited.connect(_on_closed)
	# As Guide + X opens it over a game (OGUI's input_manager.gd _osk_input)
	popup_state_machine.push_state(osk_state)
	global_state_machine.push_state(popup_state)
	osk.open(_context)
	_osk_takes_touch()
	_say({"shown": true})
	logger.info("keyboard shown for the game%s" % (", typing into it" if floating else ""))
	return true


## OGUI looks for it the same way (on_screen_keyboard.gd _handle_x11).
func _has_virtual_keyboard() -> bool:
	for device in input_plumber.get_composite_devices():
		for target in device.get_target_devices():
			if target is KeyboardDevice:
				return true
	return false


## OGUI's on-screen keyboard (one, in card_ui), with patch 0059's key_down.
func _keyboards() -> Array[Node]:
	return _tree.root.find_children("*", "Control", true, false).filter(
		func(node: Node) -> bool: return node is OnScreenKeyboard and node.has_signal("key_down"))


## OGUI's keyboard sends Enter to the game like any key and stays. Steam's closes on it, unless the game
## asked for several lines. A touch or A sends Enter as the key is let go over itself, R2 at once.
func _on_key_down(key: KeyboardKeyConfig) -> void:
	if not _closes_on_enter or _context == null or key.input == null or key.input.keycode != KEY_ENTER:
		return
	for keyboard in _keyboards():
		for button: Button in keyboard.find_children("*", "Button", true, false):
			if button.get_draw_mode() in [BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED]:
				if not button.pressed.is_connected(_on_enter):
					button.pressed.connect(_on_enter, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
				return
	_on_enter.call_deferred()


func _on_enter() -> void:
	if _closes_on_enter and _context != null:
		_close()


## gamescope gives the game the touches, except while OGUI's window has the input focus: OGUI sets that for
## its X11 keyboard only (signin_window.gd _osk_takes_touch, issue #34). Its close() puts it back.
func _osk_takes_touch() -> void:
	var xwayland := gamescope.get_xwayland(gamescope.XWAYLAND_TYPE_OGUI)
	if not xwayland:
		return
	var windows := xwayland.get_windows_for_pid(OS.get_process_id())
	if not windows.is_empty():
		xwayland.set_input_focus(windows[0], 2)


## What is typed, at the top of the screen, clear of the keyboard: the game's words for it over the field.
func _open_box(req: Dictionary) -> void:
	var text := str(req.get("text", ""))
	if bool(req.get("multiline", false)):
		var lines := TextEdit.new()
		lines.custom_minimum_size.y = 160
		lines.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		lines.text = text
		_field = lines
	else:
		var line := LineEdit.new()
		line.max_length = maxi(0, int(req.get("max_chars", 0)))
		line.secret = bool(req.get("password", false))
		line.text = text
		line.caret_column = line.text.length()
		_field = line
	_field.name = "RetroForgeGameKeyboardField"
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 12)
	var what := str(req.get("description", "")).strip_edges()
	if what != "":
		var label := Label.new()
		label.text = what
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows.add_child(label)
	rows.add_child(_field)
	var inside := _margins(20)
	inside.add_child(rows)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 640
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	panel.add_child(inside)
	_box = _margins(32)
	_box.name = "RetroForgeGameKeyboard"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_box.add_child(panel)
	# Beside OGUI's keyboard, which shows over a game while OGUI's pages do not
	var main := _tree.get_first_node_in_group("main")
	var over: Node = main.get_node_or_null("AlwaysVisibleContent") if main else null
	(over if over else _tree.root).add_child(_box)


static func _margins(px: int) -> MarginContainer:
	var box := MarginContainer.new()
	for side in ["left", "top", "right", "bottom"]:
		box.add_theme_constant_override("margin_" + side, px)
	return box


## The keyboard closed: by Enter (accepted), by B or its hide key, or by _close().
func _on_closed() -> void:
	if _field != null and is_instance_valid(_field):
		if _accepted:
			_say({"text": _field.text})
		_field.focus_mode = Control.FOCUS_NONE  # OGUI gives the target the focus back: not one that goes
	if _box != null and is_instance_valid(_box):
		_box.visible = false
		# OGUI's keyboard measures its field 0.2 s after it opens, closed again by then or not
		_tree.create_timer(0.3).timeout.connect(_box.queue_free)
	_box = null
	_field = null
	_context = null
	_closes_on_enter = false
	_hang_up()


## The game took its request back, or ended.
func _close() -> void:
	if _context != null and osk.context == _context:
		osk.close()  # _on_closed
	else:
		_hang_up()


func _say(answer: Dictionary) -> void:
	if _conn != null:
		_conn.put_data((JSON.stringify(answer) + "\n").to_utf8_buffer())


func _hang_up() -> void:
	if _conn != null:
		_conn.disconnect_from_host()
	_conn = null
