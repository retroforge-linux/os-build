extends RefCounted
## Joining a host (Play Together > Join): `playtogether join pair <address>`, streamed. Its first line
## carries the PIN, shown in a window of our own for the player to type on the host (its Play Together
## > Host page); its last line says whether the host let this device in. Cancel in the window, or
## leaving the screen, ends the CLI (SIGTERM), which stops Moonlight's pairing.
##
## The CLI runs through OS.execute_with_pipe on a thread of its own (as tailscale_settings.gd's sign-in):
## OGUI's Command hands stdout over only once the process ends, and the PIN is needed at once.

signal finished(paired: bool, problem: String, host: Dictionary)

var dialog_scene := load("res://core/ui/components/dialog.tscn") as PackedScene
var tool := "/usr/lib/retroforge/playtogether"  # test seam
var logger := Log.get_logger("RetroForgePlayTogether", Log.LEVEL.INFO)
var _dialog: Control  # our own instance of OGUI's dialog.tscn
var _dialog_open := false
var _thread: Thread
var _pid := -1
var _running := false
var _cancelled := false
var _host := {}
var _focus_return: Control


## Our window beside OGUI's dialog (its holder), out of the groups OGUI looks its own dialog up by.
func attach(tree: SceneTree) -> bool:
	var holder: Node = tree.get_first_node_in_group("dialog")
	holder = holder.get_parent() if holder else null
	if not holder:
		return false
	_dialog = dialog_scene.instantiate()
	_dialog.name = "RetroForgePlayTogetherPin"
	_dialog.visible = false
	_dialog.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_dialog.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	holder.add_child(_dialog)  # in the tree first: its @onready children exist only then
	for group in ["dialog", "popup"]:
		if _dialog.is_in_group(group):
			_dialog.remove_from_group(group)
	_dialog.cancel_visible = false
	_dialog.confirm_text = "Cancel"
	_dialog.choice_selected.connect(func(_accepted: bool) -> void:
		_dialog_open = false
		cancel())
	return true


func detach() -> void:
	cancel()
	if is_instance_valid(_dialog):
		_dialog.queue_free()


func running() -> bool:
	return _running


func start(address: String, focus_return: Control) -> void:
	if _running:
		return
	_running = true
	_cancelled = false
	_pid = -1
	_host = {}
	_focus_return = focus_return
	_thread = Thread.new()
	_thread.start(_run.bind(PackedStringArray(["join", "pair", address])))


## Ends a pairing in progress: the CLI stops Moonlight on its way out.
func cancel() -> void:
	if not _running or _cancelled:
		return
	_cancelled = true
	logger.info("join cancelled")
	if _pid > 0:
		OS.execute("kill", ["-TERM", str(_pid)])


# Its own thread.
func _run(args: PackedStringArray) -> void:
	var pipe := OS.execute_with_pipe(tool, args, true)
	if pipe.is_empty():
		_on_finished.call_deferred({}, "could not start " + tool)
		return
	_pid = pipe["pid"]
	var io: FileAccess = pipe["stdio"]
	var errors: Array[String] = []
	var err_thread := Thread.new()
	err_thread.start(_drain.bind(pipe["stderr"], errors))
	var last := {}
	while true:
		var line := io.get_line()
		if line == "" and io.get_error() != OK:
			break
		var event = JSON.parse_string(line)
		if not event is Dictionary:
			continue
		if event.has("pin"):
			_on_pin.call_deferred(event)
		last = event
	err_thread.wait_to_finish()
	while OS.is_process_running(_pid):
		OS.delay_msec(10)
	_on_finished.call_deferred(last, "" if errors.is_empty() else errors[-1])


static func _drain(err: FileAccess, lines: Array[String]) -> void:
	while true:
		var line := err.get_line()
		if line == "" and err.get_error() != OK:
			return
		if line.strip_edges() != "":
			lines.append(line.strip_edges())


func _on_pin(event: Dictionary) -> void:
	if event.get("pin") == null or _cancelled or not is_instance_valid(_dialog):
		return
	_host = event.get("host", {}) if event.get("host") is Dictionary else {}
	_dialog.text = ("Join %s\n\nOn %s, open Play Together > Host and type this PIN:\n\n%s\n\nThis waits until it is typed there, or for three minutes."
		% [_host_name(), _host_name(), str(event["pin"])])
	_dialog_open = true
	_dialog.open(_focus_return)


func _on_finished(last: Dictionary, error: String) -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	_pid = -1
	_running = false
	_close_dialog()
	if _cancelled:
		finished.emit(false, "", _host)
		return
	var paired: bool = last.get("paired", false) == true
	var problem := str(last.get("problem")) if last.get("problem") != null else ""
	if not paired and problem == "":
		problem = "Joining stopped: " + (error if error != "" else "the helper ended early")
		logger.warn("join pair: " + problem)
	finished.emit(paired, problem, _host)


func _close_dialog() -> void:
	if _dialog_open and is_instance_valid(_dialog):
		_dialog_open = false
		_dialog.closed.emit()
		if is_instance_valid(_focus_return):
			_focus_return.grab_focus.call_deferred()


func _host_name() -> String:
	var text := str(_host.get("name", ""))
	return text if text != "" else "the host"
