extends VBoxContainer
## The calibration wizard on Settings > Controllers (gamepad_settings.gd), for the sticks or the
## triggers of one pad (docs/gamepad-calibration.md):
##
##   1. Center: let go; the rest is averaged over a moment, its noise suggests the deadzone.
##   2. Range: rotate the sticks around their edge (a ring fills as it is covered), or press the
##      triggers all the way; the extremes are recorded.
##   3. Test: the candidate is written with Preview, and the dots (bars) show the pad's output.
##      A saves it, Y retries, B cancels (Revert).
##
## The raw values come from the pad's calibration/raw, read every frame (world readable; no D-Bus
## per sample). The output drawn is gamepad_math's copy of the kernel's mapping: OGUI's focus
## profile turns the sticks into ui_left/ui_right... while it has focus, so Godot's Input never
## sees their axes.
##
## While it runs it is a focus trap: it holds the focus (OGUI's InputManager otherwise finds a new
## one when a stick tilts past half way) and consumes every action that reaches it — the stick's
## ui_* directions, L1/R1/L2/R2, and B before the page's own Back pops the menu. A, B and Y act on
## release, so a press that started or ended the wizard never lands elsewhere. Guide, the quick bar
## and the keyboard are OGUI's InputManager's before this sees them: the main menu opens OVER the
## page (which stays visible), so what cancels the wizard is losing the focus to whatever opened,
## or the page being hidden.
##
## No OGUI types: `client` is gamepad_client.gd or anything with its methods and `replied` signal.

signal finished(saved: bool)

const GamepadMath := preload("gamepad_math.gd")
const SAMPLE_S := {"sticks": 2.0, "triggers": 1.0}
const SECTORS := 24
## A sector of the ring counts as covered past this share of the current range.
const COVER_RADIUS := 0.6
const ACCEPT := ["ogui_south", "ui_accept"]
const CANCEL := ["ogui_east", "ui_cancel"]
const RETRY := ["ogui_north"]
const LINE := Color(1, 1, 1, 0.35)
const DOT := Color(0.35, 0.7, 1.0)
const COVERED := Color(0.4, 0.9, 0.5)
const STICK_AXES := {"left": ["left_x", "left_y"], "right": ["right_x", "right_y"]}

enum Step { CENTER, SAMPLING, RANGE, WAITING, TEST }

var client
var mode := "sticks"
var active := false
var step := Step.CENTER
var device := {}
var _axes: Array = []  # the axes this run calibrates
var _current := {}  # axis -> the range in use when the wizard started
var _candidate := {}  # axis -> the range previewed
var _raw := {}  # axis -> the latest raw value
var _elapsed := 0.0
var _sum := {}
var _count := 0
var _low := {}  # axis -> lowest raw seen (sampling: at rest; range: overall)
var _high := {}
var _rest := {}
var _noise := {}
var _covered := {}  # stick -> PackedByteArray of SECTORS
var _previewed := false
var _waiting_for := ""
var _title: Label
var _text: Label
var _status: Label
var _hint: Label
var _view: Control


func _ready() -> void:
	name = "RetroForgeGamepadWizard"
	visible = false
	focus_mode = Control.FOCUS_ALL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = _label(24)
	_text = _label(18)
	_view = Control.new()
	_view.custom_minimum_size = Vector2(0, 260)
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.draw.connect(_draw_view)
	add_child(_view)
	_status = _label(16)
	_hint = _label(16)
	set_process(false)
	visibility_changed.connect(_on_visibility_changed)
	focus_exited.connect(_on_focus_exited)


func _label(font_size: int) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	add_child(label)
	return label


## Run for "sticks" or "triggers" of `pad` (a device entry of Status()).
func start(wizard_mode: String, pad: Dictionary) -> void:
	mode = wizard_mode
	device = pad
	_axes = pad.get("sticks" if mode == "sticks" else "triggers", [])
	_current = {}
	for axis in _axes:
		_current[axis] = pad.get("current", {}).get(axis, [])
	_previewed = false
	_waiting_for = ""
	if not client.replied.is_connected(_on_replied):
		client.replied.connect(_on_replied)
	active = true
	show()
	_set_step(Step.CENTER)
	set_process(true)
	grab_focus()


func _set_step(next: Step) -> void:
	step = next
	_status.text = ""
	var sticks := mode == "sticks"
	match step:
		Step.CENTER:
			_title.text = "%s · 1/3 Center" % ("Calibrate sticks" if sticks else "Calibrate triggers")
			_text.text = "Let go of both %s, then press A." % ("sticks" if sticks else "triggers")
			_hint.text = "A Start · B Cancel"
		Step.SAMPLING:
			_text.text = "Keep them still…"
			_hint.text = "B Cancel"
			_elapsed = 0.0
			_count = 0
			for axis in _axes:
				_sum[axis] = 0
				_low[axis] = GamepadMath.VALUE_LIMIT
				_high[axis] = -GamepadMath.VALUE_LIMIT
		Step.RANGE:
			_title.text = "%s · 2/3 Range" % ("Calibrate sticks" if sticks else "Calibrate triggers")
			_text.text = "Rotate both sticks slowly around their edge, three times, then press A." if sticks \
				else "Press both triggers all the way, release them, then press A."
			_hint.text = "A Next · B Cancel"
			for axis in _axes:
				_low[axis] = _rest[axis]
				_high[axis] = _rest[axis]
			for stick in STICK_AXES:
				_covered[stick] = PackedByteArray()
				_covered[stick].resize(SECTORS)
		Step.TEST:
			_title.text = "%s · 3/3 Test" % ("Calibrate sticks" if sticks else "Calibrate triggers")
			_text.text = "Move the sticks: the dots should reach the ring and rest in the middle when you let go." if sticks \
				else "Press the triggers: the bars should fill all the way and empty when you let go."
			_hint.text = "A Save · Y Retry · B Cancel"
	_view.queue_redraw()


func _process(delta: float) -> void:
	var raw := read_raw()
	if raw.is_empty():
		return
	_raw = raw
	match step:
		Step.SAMPLING:
			_sample(delta)
		Step.RANGE:
			_track_range()
	_view.queue_redraw()


## The pad's raw values now, {axis: raw}; {} when the file is gone (pad unbound).
func read_raw() -> Dictionary:
	var f := FileAccess.open(str(device.get("path", "")).path_join("raw"), FileAccess.READ)
	if f == null:
		return {}
	return GamepadMath.parse_raw(f.get_line(), device.get("axes", []))


func _sample(delta: float) -> void:
	_count += 1
	for axis in _axes:
		_sum[axis] += _raw[axis]
		_low[axis] = mini(_low[axis], _raw[axis])
		_high[axis] = maxi(_high[axis], _raw[axis])
	_elapsed += delta
	if _elapsed < SAMPLE_S[mode]:
		return
	for axis in _axes:
		_rest[axis] = roundi(float(_sum[axis]) / _count)
		_noise[axis] = maxi(_rest[axis] - _low[axis], _high[axis] - _rest[axis])
	_set_step(Step.RANGE)


func _track_range() -> void:
	for axis in _axes:
		_low[axis] = mini(_low[axis], _raw[axis])
		_high[axis] = maxi(_high[axis], _raw[axis])
	for stick in STICK_AXES:
		var pos := _stick_pos(stick, _current)
		if pos.length() >= COVER_RADIUS:
			var sector := int(fposmod(pos.angle(), TAU) / TAU * SECTORS) % SECTORS
			_covered[stick][sector] = 1


## The candidate for each axis of this run; {} and the reason in the status line when an axis
## was not moved far enough.
func build_candidate() -> Dictionary:
	var out := {}
	var short := PackedStringArray()
	for axis in _axes:
		var cur: Array = _current[axis]
		var r: Array
		if GamepadMath.is_trigger(axis):
			var extreme: int = _high[axis] if cur[1] > cur[0] else _low[axis]
			r = GamepadMath.trigger_candidate(_rest[axis], _noise[axis], extreme, cur)
		else:
			r = GamepadMath.stick_candidate(_rest[axis], _noise[axis], _low[axis], _high[axis], cur)
		if r.is_empty():
			short.append(axis.replace("_", " "))
		out[axis] = r
	if not short.is_empty():
		_status.text = "Not far enough: %s. Keep going, then press A." % ", ".join(short)
		return {}
	return out


func _input(event: InputEvent) -> void:
	if not active:
		return
	if not (event is InputEventAction or event is InputEventKey or event is InputEventJoypadButton \
			or event is InputEventJoypadMotion):
		return
	get_viewport().set_input_as_handled()
	if _released(event, CANCEL):
		cancel()
	elif _released(event, ACCEPT):
		accept()
	elif _released(event, RETRY):
		retry()


static func _released(event: InputEvent, actions: Array) -> bool:
	for action in actions:
		if InputMap.has_action(action) and event.is_action_released(action) \
				or event is InputEventAction and event.action == action and not event.pressed:
			return true
	return false


## A: the current step's action.
func accept() -> void:
	match step:
		Step.CENTER:
			_set_step(Step.SAMPLING)
		Step.RANGE:
			var candidate := build_candidate()
			if candidate.is_empty():
				return
			_candidate = candidate
			_wait("Preview", "Writing…")
			client.preview({"device": device.get("id", ""), "axes": candidate})
		Step.TEST:
			_wait("Save", "Saving…")
			client.save({"device": device.get("id", ""), "axes": _candidate})


## Y on the test step: back to the start, the previewed candidate dropped.
func retry() -> void:
	if step != Step.TEST:
		return
	_revert()
	_set_step(Step.CENTER)


## B, or the page hidden: drop what was previewed and leave.
func cancel() -> void:
	if not active:
		return
	_revert()
	_finish(false)


## A Preview still in flight lands before this Revert: the client runs calls in order.
func _revert() -> void:
	if _previewed or _waiting_for == "Preview":
		_previewed = false
		client.revert()


func _wait(method: String, text: String) -> void:
	_waiting_for = method
	step = Step.WAITING
	_status.text = text
	_hint.text = "B Cancel"


func _on_replied(method: String, result: Dictionary) -> void:
	if not active or method != _waiting_for:
		return
	_waiting_for = ""
	if method == "Preview":
		if result.has("error"):
			_resume(Step.RANGE, "Could not write it: %s" % result["error"])
			return
		_previewed = true
		_set_step(Step.TEST)
	elif method == "Save":
		if result.has("error"):
			_resume(Step.TEST, "Could not save it: %s" % result["error"])
			return
		_previewed = false
		_finish(true)


## Back to `to` after a failed call, keeping what was recorded (no new sweep needed).
func _resume(to: Step, reason: String) -> void:
	step = to
	_status.text = reason
	_hint.text = "A Save · Y Retry · B Cancel" if to == Step.TEST else "A Next · B Cancel"


func _finish(saved: bool) -> void:
	active = false
	set_process(false)
	_waiting_for = ""
	hide()
	finished.emit(saved)


func _on_visibility_changed() -> void:
	if active and not is_visible_in_tree():
		cancel()


## Guide's main menu, the quick bar, the keyboard or a tap elsewhere took the focus.
func _on_focus_exited() -> void:
	if active:
		cancel()


## A stick's position from raw, through `ranges` (axis -> range), -1..1 per axis; y down.
func _stick_pos(stick: String, ranges: Dictionary) -> Vector2:
	var pair: Array = STICK_AXES[stick]
	if not (_raw.has(pair[0]) and ranges.has(pair[0]) and ranges.has(pair[1])):
		return Vector2.ZERO
	return Vector2(GamepadMath.map_stick(ranges[pair[0]], _raw[pair[0]]),
		GamepadMath.map_stick(ranges[pair[1]], _raw[pair[1]]))


func _ranges_drawn() -> Dictionary:
	return _candidate if step == Step.TEST else _current


func _draw_view() -> void:
	if mode == "sticks":
		_draw_sticks()
	else:
		_draw_triggers()


func _draw_sticks() -> void:
	var sticks := []
	for stick in STICK_AXES:
		if STICK_AXES[stick][0] in _axes:
			sticks.append(stick)
	if sticks.is_empty():
		return
	var cell := _view.size.x / sticks.size()
	var radius := minf(cell, _view.size.y) * 0.4
	for i in sticks.size():
		var centre := Vector2(cell * (i + 0.5), _view.size.y / 2)
		_view.draw_arc(centre, radius, 0, TAU, 64, LINE, 2.0)
		if step == Step.RANGE:
			var covered: PackedByteArray = _covered.get(sticks[i], PackedByteArray())
			for s in covered.size():
				if covered[s]:
					_view.draw_arc(centre, radius, TAU * s / SECTORS, TAU * (s + 1) / SECTORS, 4, COVERED, 6.0)
		var pos := _stick_pos(sticks[i], _ranges_drawn()).limit_length(1.0)
		_view.draw_circle(centre + pos * radius, 10.0, DOT)


func _draw_triggers() -> void:
	var count := _axes.size()
	if count == 0:
		return
	var cell := _view.size.x / count
	var height := _view.size.y * 0.8
	var width := minf(cell * 0.3, 60.0)
	var ranges := _ranges_drawn()
	for i in count:
		var axis: String = _axes[i]
		var rect := Rect2(cell * (i + 0.5) - width / 2, (_view.size.y - height) / 2, width, height)
		_view.draw_rect(rect, LINE, false, 2.0)
		if not (_raw.has(axis) and ranges.has(axis)):
			continue
		var fill := GamepadMath.map_trigger(ranges[axis], _raw[axis]) * height
		_view.draw_rect(Rect2(rect.position.x, rect.end.y - fill, width, fill), DOT)
