extends ScrollContainer

## Main menu > Downloads (.claude/plans/umu-steamcli.plan.md): the right side of a screen laid out as
## Apps (apps_screen.gd), whose list has three entries.
##
## DOWNLOADING. What OGUI's InstallManager is installing (any library: Steam, GOG, Epic) with its
## progress, and what waits behind it (it installs one at a time). Cancel when the library can stop it
## (can_cancel / cancel_install: our store helper's runs, not an install Steam's client runs).
##
## STEAM UPDATES. The background update of Steam's games (store steam update, retroforge-session's
## schedule), from <state>/retroforge/steam-update.json: the game it is on and how far, with Stop; else
## how the last run went, with Update now. A "running" file without the run's pid file is a run that
## ended without saying so (a reboot): shown as interrupted.
##
## FINISHED. Installs, updates and uninstalls since OGUI started, newest first, and whether each worked.
##
## While a page is shown it is read again every POLL s; its rows are rebuilt only when what they are
## changed (a focused button keeps its focus), otherwise their texts change in place.

const Runner := preload("store_runner.gd")
const POLL := 1.0
const HISTORY := 30
const SCHEDULE := "Steam games update in the background 15 minutes after the device starts, then every 6 hours, never while a game plays."

signal activity_changed

var install_manager := load("res://core/global/install_manager.tres") as InstallManager
var notification_manager := load("res://core/global/notification_manager.tres")
var section_scene := load("res://core/ui/components/section_label.tscn") as PackedScene
var row_scene := load("res://core/ui/components/card_button_setting.tscn") as PackedScene
var focus_group_scene := load("res://core/systems/input/focus_group.tscn") as PackedScene
var state_watcher_scene := load("res://core/systems/state/state_watcher.tscn") as PackedScene
var focus_group_setter_script := load("res://core/systems/input/focus_group_setter.gd") as GDScript

var state: State
var catalog := {"now": {"name": "Downloading"}, "updates": {"name": "Steam updates"}, "done": {"name": "Finished"}}
var emulator_id := ""
var logger := Log.get_logger("RetroForgeDownloads", Log.LEVEL.INFO)
## Test seams: the store helper, the update's status and pid files, steamcli's login.
var store_tool := Runner.TOOL
var update_status_path := ""
var update_pid_path := ""
var steamcli_login := ""
## {name, what, ok, at}, newest first.
var history: Array = []
var _rows: VBoxContainer
var _focus_group: FocusGroup
var _shape := ""
var _live := {}  # key -> the node whose text a poll changes
var _timer: Timer
var _busy := false  # an update-now / update-stop is running


func setup(page_state: State, _state_machine: StateMachine) -> void:
	state = page_state
	name = "RetroForgeDownloadsMenu"
	follow_focus = true
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 5)
	add_child(margin)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 10)
	margin.add_child(_rows)
	_focus_group = focus_group_scene.instantiate() as FocusGroup
	_rows.add_child(_focus_group)
	var watcher = state_watcher_scene.instantiate()
	watcher.state = state
	var setter: Node = focus_group_setter_script.new()
	setter.target = _focus_group
	setter.on_signal = "state_entered"
	watcher.add_child(setter)
	add_child(watcher)
	install_manager.install_started.connect(_on_activity)
	install_manager.install_queued.connect(_on_activity)
	install_manager.install_completed.connect(_on_install_completed)
	install_manager.uninstall_completed.connect(_on_uninstall_completed)


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = POLL
	_timer.timeout.connect(_refresh)
	add_child(_timer)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_timer.start()
		else:
			_timer.stop())


## InstallManager is OGUI's, and outlives this page (the plugin unloaded).
func _exit_tree() -> void:
	for pair in [[install_manager.install_started, _on_activity], [install_manager.install_queued, _on_activity],
			[install_manager.install_completed, _on_install_completed],
			[install_manager.uninstall_completed, _on_uninstall_completed]]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])


func _on_activity(_req) -> void:
	activity_changed.emit()


## apps_screen.gd calls this at every visit; the three entries never change.
func load_catalog() -> void:
	pass


func show_emulator(id: String) -> void:
	emulator_id = id
	_shape = ""
	_refresh()


## Installs going or waiting, and a running Steam update: the main menu entry's count.
func active_count() -> int:
	var n := (1 if install_manager.get_installing() else 0) + _queue().size()
	return n + (1 if _update_running(_update_status()) else 0)


# -- what is going on --------------------------------------------------------------------------------

func _queue() -> Array:
	var queue = install_manager.get("_install_queue")
	return queue if queue is Array else []


func _state_dir() -> String:
	var dir := OS.get_environment("XDG_STATE_HOME")
	if dir == "":
		dir = OS.get_environment("HOME").path_join(".local/state")
	return dir.path_join("retroforge")


func _update_status() -> Dictionary:
	var path := update_status_path if update_status_path != "" else _state_dir().path_join("steam-update.json")
	if not FileAccess.file_exists(path):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


func _update_running(status: Dictionary) -> bool:
	if status.get("state", "") != "running":
		return false
	var pid := update_pid_path
	if pid == "":
		var run := OS.get_environment("XDG_RUNTIME_DIR")
		pid = (run if run != "" else "/tmp").path_join("retroforge/steam-update.pid")
	return FileAccess.file_exists(pid)


func _steam_signed_in() -> bool:
	var path := steamcli_login
	if path == "":
		var config := OS.get_environment("XDG_CONFIG_HOME")
		if config == "":
			config = OS.get_environment("HOME").path_join(".config")
		path = config.path_join("steamcli/credentials.json")
	return FileAccess.file_exists(path)


static func ago(at: int, now: int) -> String:
	var s := maxi(now - at, 0)
	if s < 60:
		return "just now"
	if s < 3600:
		return "%d min ago" % (s / 60)
	if s < 86400:
		return "%d h ago" % (s / 3600)
	return "%d days ago" % (s / 86400)


## How the last Steam update went, in one line ("" when none has run).
static func last_update_text(status: Dictionary, now: int) -> String:
	var when := ago(int(status.get("finished", status.get("started", now))), now)
	var text := ""
	match str(status.get("state", "")):
		"done":
			var updated: Array = status.get("updated", [])
			if updated.is_empty():
				text = "Last checked %s: everything was up to date." % when
			else:
				text = "Last checked %s: updated %s." % [when, ", ".join(updated)]
			var failed: Array = status.get("failed", [])
			if not failed.is_empty():
				text += " Could not update %s." % ", ".join(failed)
		"failed":
			text = "The last update (%s) failed: %s" % [when, str(status.get("message", ""))]
		"stopped":
			text = "The last update (%s) was stopped." % when
		"running":
			text = "The last update (%s) was interrupted." % when
	if status.has("skipped"):
		var skipped := "Skipped %s: %s" % [ago(int(status.get("skipped_at", now)), now), str(status["skipped"]).to_lower()]
		text = skipped if text == "" else text + " " + skipped
	return text


## The page's rows: [{key, kind (section|row|label), text, description, button, action, disabled}].
func _view(id: String) -> Array:
	var rows: Array = []
	match id:
		"now":
			var req = install_manager.get_installing()
			if req:
				var verb := "Updating" if req.get("_type") == InstallManager.REQUEST_TYPE.UPDATE else "Installing"
				var provider = req.provider
				var item = req.item
				var can: bool = provider != null and provider.has_method("can_cancel") and provider.can_cancel(item)
				rows.append({"key": "current", "kind": "row", "text": item.name,
					"description": "%s... %d%%" % [verb, int(req.progress * 100.0)], "button": "Cancel",
					"disabled": not can, "action": func() -> void: provider.cancel_install(item)})
			var queue := _queue()
			if not queue.is_empty():
				rows.append({"key": "waiting", "kind": "section", "text": "Waiting"})
				for i in queue.size():
					rows.append({"key": "q%d" % i, "kind": "label", "text": queue[i].item.name})
			if rows.is_empty():
				rows.append({"key": "none", "kind": "label", "text": "Nothing is downloading."})
		"updates":
			var status := _update_status()
			var now := int(Time.get_unix_time_from_system())
			if _update_running(status):
				var current: Dictionary = status.get("current", {})
				var on_game := current.has("name")
				rows.append({"key": "run", "kind": "row",
					"text": "Updating %s" % current.get("name", "") if on_game else "Checking for updates",
					"description": "%d%%" % int(current.get("percent", 0)) if on_game else "Asking Steam which games have updates...",
					"button": "Stop", "disabled": _busy, "action": _helper.bind(["steam", "update-stop"])})
			else:
				var signed_in := _steam_signed_in()
				var last := last_update_text(status, now)
				var said := "Sign in to Steam in Settings > Stores first."
				if signed_in:
					said = last if last != "" else "No update has run yet."
				rows.append({"key": "run", "kind": "row", "text": "Update now", "description": said,
					"button": "Update now", "disabled": _busy or not signed_in,
					"action": _helper.bind(["steam", "update-now"])})
			rows.append({"key": "schedule", "kind": "label", "text": SCHEDULE})
		"done":
			var now := int(Time.get_unix_time_from_system())
			for i in history.size():
				var h: Dictionary = history[i]
				var what: String = h["what"] if h["ok"] else h["what"] + " failed"
				rows.append({"key": "h%d" % i, "kind": "label", "text": "%s: %s, %s" % [h["name"], what, ago(h["at"], now)]})
			if rows.is_empty():
				rows.append({"key": "none", "kind": "label", "text": "Nothing has finished since the device started."})
	return rows


# -- the rows ----------------------------------------------------------------------------------------

func _refresh() -> void:
	if emulator_id == "":
		return
	var rows := _view(emulator_id)
	var keys: Array = []
	for r in rows:
		keys.append("%s:%s:%s" % [r["key"], r["kind"], r.get("button", "")])
	var shape := ";".join(keys)
	if shape != _shape:
		_build(rows)
		_shape = shape
		return
	for r in rows:
		var node = _live.get(r["key"])
		if not is_instance_valid(node):
			continue
		node.text = r["text"]
		if r["kind"] == "row":
			node.description = r["description"]
			node.disabled = r["disabled"]
			node.set_meta("action", r["action"])


func _build(rows: Array) -> void:
	for child in _rows.get_children():
		if child != _focus_group:
			_rows.remove_child(child)
			child.queue_free()
	_live.clear()
	for r in rows:
		var node: Control
		match r["kind"]:
			"section":
				node = section_scene.instantiate()
				node.text = r["text"]
			"row":
				node = row_scene.instantiate()
				node.text = r["text"]
				node.description = r["description"]
				node.button_text = r["button"]
				node.separator_visible = false
				node.disabled = r["disabled"]
				node.set_meta("action", r["action"])
				node.button_up.connect(_on_row_pressed.bind(node))
			_:
				var label := Label.new()
				label.text = r["text"]
				label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				node = label
		_rows.add_child(node)
		_live[r["key"]] = node
	_focus_group.recalculate_focus()


## The action of the latest read, not of the build: a row stays across polls.
func _on_row_pressed(row: Control) -> void:
	var action = row.get_meta("action", null)
	if action is Callable and action.is_valid():
		action.call()


## `store <args>` on a worker thread (update-now, update-stop), then the page again.
func _helper(args: Array) -> void:
	if _busy:
		return
	_busy = true
	_refresh()
	var out := []
	var task := WorkerThreadPool.add_task(func() -> void:
		var output: Array = []
		out.append(OS.execute(store_tool, args, output, true))
		out.append("".join(output)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_busy = false
	if out.size() < 2 or out[0] != 0:
		var lines: PackedStringArray = str(out[1] if out.size() > 1 else "").strip_edges().split("\n")
		var said: String = lines[-1].trim_prefix("store: ") if not lines.is_empty() else ""
		logger.warn("store %s failed: %s" % [" ".join(args), said])
		notification_manager.show(Notification.new(said.left(1).to_upper() + said.substr(1) if said != "" else "Could not start the update."))
	# The run's first status write comes a moment after its start.
	await get_tree().create_timer(0.5).timeout
	_refresh()
	activity_changed.emit()


# -- history -----------------------------------------------------------------------------------------

func _remember(item_name: String, what: String, ok: bool) -> void:
	history.push_front({"name": item_name, "what": what, "ok": ok, "at": int(Time.get_unix_time_from_system())})
	if history.size() > HISTORY:
		history.resize(HISTORY)
	activity_changed.emit()


func _on_install_completed(req) -> void:
	var what := "Updated" if req.get("_type") == InstallManager.REQUEST_TYPE.UPDATE else "Installed"
	_remember(req.item.name, what, req.success)


func _on_uninstall_completed(req) -> void:
	_remember(req.item.name, "Uninstalled", true)
