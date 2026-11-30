extends ScrollContainer

## Main menu > Play Together (.claude/plans/play-together.plan.md, D5): the right side of a screen laid
## out as Apps (apps_screen.gd), whose list has two entries, Host and Join, and this page shows the
## focused one. It is the whole of Sunshine's and Moonlight's UI on the device: their own windows are
## never shown. Everything goes through /usr/lib/retroforge/playtogether (playtogether_cli.gd).
##
## HOST. A switch that starts and stops retroforge-sunshine.service (off at every boot; polkit lets the
## session do it). While hosting: who asks to join, by address (never by the name their device sends:
## every Moonlight sends the same one), each with a PIN field, an optional name and Let in / Turn away;
## the paired guests with Disconnect (ends their stream and unplugs their pad, they may come back) and
## Remove (unpair, asks first). Turning hosting off while someone plays asks first. The page says in
## plain words what a guest can do: everything a second controller can, menus included.
##
## JOIN. Hosts found on the network (a search when the page opens, and on request), a host typed by
## address (another network through Tailscale), and the hosts already joined, each with Forget (asks
## first). Joining shows a PIN to type on the host (playtogether_pair.gd); a joined host gets a tile in
## the library's Play Together tab (library_playtogether.gd), which is how a stream is started.
##
## While the host page is shown and hosting is on, the state is read again every POLL s (one read at a
## time); the rows are rebuilt only when who is asking or who is paired changed, so a PIN being typed
## is not wiped by a poll.

const Cli := preload("playtogether_cli.gd")
const Pair := preload("playtogether_pair.gd")
const POLL := 2.0
const GUEST_POWER := ("A guest controls this device like a second controller, menus included: they can quit "
	+ "your game, change settings and run programs from there. Anyone on this network can ask to join; "
	+ "only a guest you let in with their PIN can play.")

## Emitted after a join or a Forget: the library's Play Together tiles follow (plugin.gd).
signal hosts_changed

var notification_manager := load("res://core/global/notification_manager.tres")
var section_scene := load("res://core/ui/components/section_label.tscn") as PackedScene
var row_scene := load("res://core/ui/components/card_button_setting.tscn") as PackedScene
var toggle_scene := load("res://core/ui/components/toggle.tscn") as PackedScene
var input_scene := load("res://core/ui/components/text_input.tscn") as PackedScene
var focus_group_scene := load("res://core/systems/input/focus_group.tscn") as PackedScene
var state_watcher_scene := load("res://core/systems/state/state_watcher.tscn") as PackedScene
var focus_group_setter_script := load("res://core/systems/input/focus_group_setter.gd") as GDScript

## apps_screen.gd's page interface: the page's State, the list's entries (id -> {name}), the one shown.
var state: State
var catalog := {"host": {"name": "Host"}, "join": {"name": "Join"}}
var emulator_id := ""
var cli := Cli.new()
var pair := Pair.new()
var logger := Log.get_logger("RetroForgePlayTogether", Log.LEVEL.INFO)
var _rows: VBoxContainer
var _focus_group: FocusGroup
var _inside := false
var _host_state := {}
var _host_shape := ""  # who asks + who is paired, last built
var _toggle: Control
var _busy := false  # a host change is running: the switch and the rows wait
var _polling := false
var _found: Array = []
var _searching := false
var _hosts: Array = []


func setup(page_state: State, _state_machine: StateMachine) -> void:
	state = page_state
	name = "RetroForgePlayTogetherMenu"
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
	watcher.state_entered.connect(func(): _inside = true)
	watcher.state_exited.connect(func(): _inside = false)
	watcher.state_removed.connect(func(): _inside = false)
	pair.finished.connect(_on_joined)


func _ready() -> void:
	if not pair.attach(get_tree()):
		logger.warn("OGUI dialog layout not found; joining shows no PIN window")
	visibility_changed.connect(_on_visibility_changed)


func _exit_tree() -> void:
	pair.detach()


## apps_screen.gd calls this at every visit; the two entries never change.
func load_catalog() -> void:
	pass


func show_emulator(id: String) -> void:
	emulator_id = id
	_host_shape = ""
	_clear()
	if id == "host":
		_refresh_host()
	elif id == "join":
		_build_join()
		_search()


func _on_visibility_changed() -> void:
	# Leaving the screen with a PIN window up ends that join: the window would stay over what comes next.
	if not is_visible_in_tree() and pair.running():
		pair.cancel()


# -- rows ------------------------------------------------------------------------------------------

func _clear() -> void:
	for child in _rows.get_children():
		if child != _focus_group:
			_rows.remove_child(child)
			child.queue_free()


func _section(text: String) -> void:
	var label = section_scene.instantiate()
	label.text = text
	_rows.add_child(label)


## A row with a button. A row that does something gets its handler from the caller, bound to the row
## itself when it needs it (a lambda would capture the row variable before it is assigned); a row
## with nothing to do is disabled.
func _row(text: String, description: String, button: String, on_press := Callable()) -> Control:
	var row = row_scene.instantiate()
	row.text = text
	row.description = description
	row.button_text = button
	row.separator_visible = false
	if on_press.is_valid():
		row.button_up.connect(on_press)
	_rows.add_child(row)
	return row


func _input_row(title: String, description: String, placeholder: String) -> Control:
	var field = input_scene.instantiate()
	field.title = title
	field.description = description
	field.placeholder_text = placeholder
	_rows.add_child(field)
	return field


## Rebuilt rows free the focused one: give the focus back to the page while it has it.
func _settle_focus() -> void:
	_focus_group.recalculate_focus()
	if _inside:
		_focus_group.grab_focus.call_deferred()


func _notify(text: String) -> void:
	notification_manager.show(Notification.new(text))


func _confirm(from: Control, text: String, yes: String) -> bool:
	var dialog := get_tree().get_first_node_in_group("dialog") as Dialog
	if not dialog:
		return false
	dialog.open(from, text, yes, "Cancel")
	return await dialog.choice_selected


# -- host ------------------------------------------------------------------------------------------

func _refresh_host() -> void:
	var st = await cli.call_tool(["host", "status"])
	if emulator_id != "host":
		return
	_show_host(st if st is Dictionary else {"hosting": "unknown", "problem": "Play Together did not answer"})


func _show_host(st: Dictionary) -> void:
	_host_state = st
	if st.get("problem") != null:
		_notify(str(st["problem"]))
	var shape := JSON.stringify([st.get("hosting"), st.get("ready"), st.get("pending"), st.get("guests")])
	if shape != _host_shape or not is_instance_valid(_toggle):
		_host_shape = shape
		_build_host()
	else:
		_update_toggle()
	_poll()


func _build_host() -> void:
	_clear()
	_toggle = toggle_scene.instantiate()
	_toggle.text = "Host this device"  # read in _ready, so before add_child
	_toggle.separator_visible = false
	_rows.add_child(_toggle)
	_update_toggle()
	_toggle.toggled.connect(_on_host_toggled)
	if _host_state.get("hosting") == "on" and _host_state.get("ready"):
		var pending: Array = _host_state.get("pending", [])
		if not pending.is_empty():
			_section("Asking to join")
			for asking in pending:
				_add_pending(asking)
		var guests: Array = _host_state.get("guests", [])
		if not guests.is_empty():
			_section("Guests")
			for guest in guests:
				_add_guest(guest)
	_settle_focus()


func _update_toggle() -> void:
	if not is_instance_valid(_toggle):
		return
	var hosting := str(_host_state.get("hosting", "unknown"))
	_toggle.set_block_signals(true)
	_toggle.button_pressed = hosting in ["on", "starting"]
	_toggle.set_block_signals(false)
	_toggle.disabled = _busy or hosting in ["starting", "stopping"]
	_toggle.description = _host_text(hosting) + "\n" + GUEST_POWER


func _host_text(hosting: String) -> String:
	match hosting:
		"on":
			var where := ""
			if _host_state.get("address"):
				where = " (or add %s in Moonlight)" % str(_host_state["address"])
			var playing := int(_host_state.get("streaming", 0))
			var who := "Nobody is playing yet." if playing == 0 else ("1 guest is playing." if playing == 1 else "%d guests are playing." % playing)
			if not _host_state.get("ready"):
				who = "Starting..."
			return "On. Friends join from Moonlight, where this device shows up by itself%s. %s" % [where, who]
		"starting":
			return "Starting..."
		"stopping":
			return "Stopping..."
		"failed":
			return "Hosting stopped with an error. Turn it on to try again."
		"off":
			return "Off, until you turn it on. Friends on this network can then join this device with Moonlight and play as player 2."
	return "Play Together cannot tell whether this device is hosting."


func _on_host_toggled(on: bool) -> void:
	if _busy:
		return
	if not on and int(_host_state.get("streaming", 0)) > 0:
		if not await _confirm(_toggle, "Stop hosting?\nEvery guest's stream ends.", "Stop"):
			_update_toggle()
			return
	await _host_change(["host", "on" if on else "off"])


## Any host change: the whole new state comes back, with what happened in "problem".
func _host_change(args: Array) -> void:
	_busy = true
	_update_toggle()
	var st = await cli.call_tool(args)
	_busy = false
	if emulator_id == "host":
		_show_host(st if st is Dictionary else {"hosting": _host_state.get("hosting", "unknown"), "problem": "Play Together did not answer"})


func _add_pending(asking: Dictionary) -> void:
	var address := str(asking.get("address", ""))
	var id := str(asking.get("id", ""))
	var pin = _input_row("Device at %s" % address, "Type the PIN its screen shows.", "PIN")
	var who = _input_row("Their name", "How this device lists them. Optional.", "Guest at %s" % address)
	_row("Let them in", "They can then play as the next player.", "Let in",
		func() -> void: _let_in(id, pin, who))
	_row("Turn them away", "Their device stops asking.", "Turn away",
		func() -> void: await _host_change(["host", "dismiss", id]))


func _let_in(id: String, pin: Control, who: Control) -> void:
	var digits: String = pin.text.strip_edges()
	if digits.length() != 4 or not digits.is_valid_int():
		_notify("The PIN is the four digits on their screen")
		return
	var args := ["host", "pair", id, digits]
	if who.text.strip_edges() != "":
		args.append(who.text.strip_edges())
	await _host_change(args)


func _add_guest(guest: Dictionary) -> void:
	var uuid := str(guest.get("uuid", ""))
	var who := str(guest.get("name", "Guest"))
	if guest.get("enabled", true):
		_row(who, "Disconnect ends their stream and unplugs their controller; they can join again without a PIN.",
			"Disconnect", func() -> void: await _host_change(["host", "disconnect", uuid]))
	else:
		_row(who, "Kept out: they cannot join until allowed again.", "Allow",
			func() -> void: await _host_change(["host", "allow", uuid]))
	var remove := _row("Remove %s" % who, "They would need a new PIN to join again.", "Remove")
	remove.button_up.connect(_remove_guest.bind(uuid, who, remove))


func _remove_guest(uuid: String, who: String, from: Control) -> void:
	if await _confirm(from, "Remove %s?\nTheir stream ends, and joining again needs a new PIN." % who, "Remove"):
		await _host_change(["host", "remove", uuid])


## One read at a time, only while the host page is on screen and hosting is on (or on its way).
func _poll() -> void:
	if _polling:
		return
	_polling = true
	while emulator_id == "host" and is_visible_in_tree() and str(_host_state.get("hosting")) in ["on", "starting", "stopping"]:
		await get_tree().create_timer(POLL).timeout
		if _busy or emulator_id != "host" or not is_visible_in_tree():
			continue
		var st = await cli.call_tool(["host", "status"])
		if st is Dictionary and emulator_id == "host" and not _busy:
			st["problem"] = null  # a poll reports no change of ours
			_show_host(st)
	_polling = false


# -- join ------------------------------------------------------------------------------------------

func _build_join() -> void:
	_clear()
	var search := _row("Find hosts", "Looking on this network..." if _searching else _found_text(), "Search", _search)
	search.disabled = _searching
	var mine := {}
	for host in _hosts:
		mine[str(host.get("uuid"))] = true
	for host in _found:
		# A joined host stays joinable: one that removed this guest is still listed here, and joining
		# it again (a new PIN) is the way back. Moonlight asks the host, so a host that still knows this
		# guest answers "already paired" and nothing changes.
		var joined: bool = mine.has(str(host.get("uuid")))
		var row := _row(str(host.get("name", "")), "%s%s" % [str(host.get("address", "")),
			" - joined: play it from the library's Play Together tab" if joined else ""], "Join")
		row.button_up.connect(_join.bind(str(host.get("address", "")), row))
	var field = _input_row("Join by address", "A host on this network, or on your tailnet with Tailscale.", "192.168.1.20")
	var by_address := _row("Join this address", "", "Join")
	by_address.button_up.connect(_join_typed.bind(field, by_address))
	if not _hosts.is_empty():
		_section("Your hosts")
		for host in _hosts:
			_add_joined(host)
	_settle_focus()


func _found_text() -> String:
	if _found.is_empty():
		return "No host found. The host has to be hosting, on the same network."
	return "%d found. Hosts you joined are in the library's Play Together tab." % _found.size()


func _search() -> void:
	if _searching:
		return
	_searching = true
	var listed = await cli.call_tool(["join", "hosts"])
	_hosts = listed.get("hosts", []) if listed is Dictionary else []
	if emulator_id == "join":
		_build_join()
	var found = await cli.call_tool(["join", "find"])
	_found = found.get("found", []) if found is Dictionary else []
	_searching = false
	if emulator_id == "join":
		_build_join()


func _join_typed(field: Control, from: Control) -> void:
	_join(field.text.strip_edges(), from)


func _join(address: String, from: Control) -> void:
	if pair.running():
		return
	if address == "":
		_notify("Type the host's address first")
		return
	pair.start(address, from)


func _on_joined(paired: bool, problem: String, host: Dictionary) -> void:
	if paired:
		_notify("Joined %s: play it from the library's Play Together tab" % str(host.get("name", "the host")))
		hosts_changed.emit()
	elif problem != "":
		_notify(problem)
	if emulator_id == "join":
		_search()


func _add_joined(host: Dictionary) -> void:
	var who := str(host.get("name", ""))
	var uuid := str(host.get("uuid", ""))
	var forget := _row(who, "%s. Its tile is in the library's Play Together tab." % str(host.get("address", "")), "Forget")
	forget.button_up.connect(_forget.bind(uuid, who, forget))


func _forget(uuid: String, who: String, from: Control) -> void:
	if not await _confirm(from, "Forget %s?\nIts tile leaves the library. Joining it again needs no PIN." % who, "Forget"):
		return
	var answer = await cli.call_tool(["join", "forget", uuid])
	if answer is Dictionary and answer.get("problem") != null:
		_notify(str(answer["problem"]))
	hosts_changed.emit()
	_search()
