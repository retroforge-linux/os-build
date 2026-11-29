extends RefCounted
## The plugin's way to retroforge-gamepadd (org.retroforge.Gamepad1 on the system bus): status,
## preview, save, revert and reset of the stick/trigger calibration (docs/gamepad-calibration.md).
## The daemon is root because the sysfs attributes and the state file are; the bus policy lets
## player (wheel) call it, and the first call starts it.
##
## busctl on a worker thread, as panel_client.gd (whose parse_reply() reads the reply). Calls run
## one at a time in the order asked; each answer comes back on the main thread as `replied`.
## Preview and Save take typed arguments (s a{sai}), so the command line carries only words and
## integers: OS.execute with captured output runs it through sh with naive quoting, which strips
## the quotes of a JSON argument. `--` keeps a negative value from reading as an option. No
## OGUI types: tested on a stock Godot (tests/test-plugin.sh) against the real daemon on a session
## bus.

## method: the Gamepad1 method; result: its JSON as a Dictionary, or {"error": ...}.
signal replied(method: String, result: Dictionary)

const PanelClient := preload("panel_client.gd")
const GamepadMath := preload("gamepad_math.gd")
const DEST := ["org.retroforge.Gamepad", "/org/retroforge/Gamepad", "org.retroforge.Gamepad1"]
const TIMEOUT_S := 15

var bus := "--system"  # the test points it at its private session bus with --user
var _queue: Array[Array] = []  # [method, request or null]
var _running := false
# Held while calls are queued: the worker's Callable does not keep this object alive, and the
# page that owns it can be freed mid-call (plugin reload).
var _keepalive: RefCounted


func busy() -> bool:
	return _running or not _queue.is_empty()


func status() -> void:
	_enqueue("Status", null)


## request: {"device": id, "axes": {axis: [values]}}.
func preview(request: Dictionary) -> void:
	_enqueue("Preview", request)


func save(request: Dictionary) -> void:
	_enqueue("Save", request)


func revert() -> void:
	_enqueue("Revert", null)


func reset() -> void:
	_enqueue("Reset", null)


func _enqueue(method: String, request) -> void:
	_queue.append([method, request])
	_keepalive = self
	if not _running:
		_next()


func _next() -> void:
	if _queue.is_empty():
		_keepalive = null
		return
	_running = true
	var item: Array = _queue.pop_front()
	var args := [bus, "--json=short", "--timeout=%d" % TIMEOUT_S, "--", "call"]
	args.append_array(DEST)
	args.append(item[0])
	if item[1] != null:
		args.append_array(typed_args(item[1]))
	WorkerThreadPool.add_task(_run.bind(args, item[0]))


## busctl's arguments for (s device, a{sai} axes) from {"device": id, "axes": {axis: [values]}}.
static func typed_args(request: Dictionary) -> Array:
	var axes: Dictionary = request.get("axes", {})
	var args := ["sa{sai}", str(request.get("device", "")), str(axes.size())]
	for axis in axes:
		var values: Array = axes[axis]
		args.append_array([str(axis), str(values.size())])
		for v in values:
			args.append(str(int(v)))
	return args


# Worker thread.
func _run(args: Array, method: String) -> void:
	var out := []
	var code := OS.execute("busctl", args, out, true)
	_end.call_deferred(method, whole_numbers(PanelClient.parse_reply(code, "".join(out))))


## `value` with every whole float as an int: JSON.parse_string reads all numbers as floats, and
## the ranges are integers (gamepad_math.valid() checks that).
static func whole_numbers(value):
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = whole_numbers(value[key])
		return out
	if value is Array:
		return value.map(func(v): return whole_numbers(v))
	if value is float and value == floorf(value) and absf(value) <= GamepadMath.VALUE_LIMIT:
		return int(value)
	return value


func _end(method: String, result: Dictionary) -> void:
	_running = false
	replied.emit(method, result)
	_next()
