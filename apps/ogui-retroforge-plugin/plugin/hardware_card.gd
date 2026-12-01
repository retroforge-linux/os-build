extends VBoxContainer
## Quick bar > Hardware: what the board reports, live, from the standard tree /run/retroforge/hw
## (/usr/lib/retroforge/hw-map). One row per thing the board has: battery, charger, temperatures,
## fan, clocks, backlight. Rows for hardware the map did not resolve are hidden, so the card is the
## same code on every board. The LED groups and controls are on Settings > Controllers
## (led_settings.gd).
##
## The plugin hands this to the quick bar with an explicit title (add_child_menu's 4th argument), so
## the quick bar never goes looking for a SectionLabel child to read and free: that lookup crashed
## OGUI when the label was found (the label freed mid-call) and threw when it was not (null base).
## Refreshes every REFRESH_SECS while the quick bar shows it; idle otherwise.
##
## Under Backlight: the panel's measured refresh rate, through retroforge-paneld (panel_client.gd),
## and on a panel with frame_len_* knobs its calibration (docs/panel-calibration.md): which rates
## are calibrated and a Calibrate button for the rate scanning now. The button carries an OGUI
## FocusGroup on the quick bar's focus stack, built once a status says the panel is supported,
## AFTER the quick bar card has picked its focus target (the first FocusGroup in its content, which
## A hands gamepad focus to; there is none yet), so the card is handed this one explicitly.

const FOCUS_GROUP := "res://core/systems/input/focus_group.tscn"
const QB_FOCUS_STACK := "res://core/ui/card_ui/quick_bar/quick_bar_menu_focus.tres"


## An OGUI FocusGroup over `container`'s focusable children, on the quick bar's focus stack.
static func add_focus_group(container: Control) -> Node:
	var group: Node = (load(FOCUS_GROUP) as PackedScene).instantiate()
	group.set("focus_stack", load(QB_FOCUS_STACK))
	container.add_child(group)
	return group

const REFRESH_SECS := 2.0
const ROWS := [
	["battery", "Battery"],
	["charger", "Charger"],
	["thermal", "Temperatures"],
	["fan", "Fan"],
	["clocks", "Clocks"],
	["backlight", "Backlight"],
	["panel", "Refresh rate"],
	["device", "Board"],
]

var info  # hardware_info.gd
var _values := {}  # row key -> value Label
var _rows := {}    # row key -> row container
var _timer: Timer
var panel  # panel_client.gd
var _panel_box: VBoxContainer
var _panel_saved: Label
var _panel_button: Control  # OGUI CardButton
var _panel_message: Label
var _panel_timer: Timer
var _calibrating := false
const PANEL_REFRESH_SECS := 5.0  # each measured status waits ~0.5 s of vblanks in paneld

## Load the reader from the plugin's own folder (OGUI mounts the plugin zip at res://plugins/<id>).
func setup(plugin_base: String, hw_root: String = "") -> void:
	info = load(plugin_base.path_join("hardware_info.gd")).new()
	if hw_root != "":
		info.root = hw_root
	panel = load(plugin_base.path_join("panel_client.gd")).new()
	panel.status_received.connect(_on_panel_status)
	panel.calibrated.connect(_on_calibrated)


func _ready() -> void:
	name = "RetroForgeHardware"
	add_theme_constant_override("separation", 6)
	for row in ROWS:
		var box := VBoxContainer.new()
		box.name = row[0].capitalize()
		box.add_theme_constant_override("separation", 0)
		var key := Label.new()
		key.text = row[1]
		key.add_theme_font_size_override("font_size", 14)
		key.modulate = Color(1, 1, 1, 0.7)
		var value := Label.new()
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.text = "—"
		box.add_child(key)
		box.add_child(value)
		add_child(box)
		_rows[row[0]] = box
		_values[row[0]] = value
		if row[0] == "panel":
			box.visible = false  # until paneld answers
			_panel_box = VBoxContainer.new()
			_panel_box.name = "PanelControls"
			_panel_box.visible = false
			add_child(_panel_box)
	_timer = Timer.new()
	_timer.wait_time = REFRESH_SECS
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)
	visibility_changed.connect(refresh)
	_panel_timer = Timer.new()
	_panel_timer.wait_time = PANEL_REFRESH_SECS
	_panel_timer.autostart = true
	_panel_timer.timeout.connect(_request_panel)
	add_child(_panel_timer)
	visibility_changed.connect(_request_panel)
	refresh()
	_request_panel()


func refresh() -> void:
	if info == null or not is_visible_in_tree():
		return
	var d: Dictionary = info.snapshot()
	_set_row("battery", info.format_battery(d["battery"]) if d.has("battery") else "")
	var charger := ""
	if d.has("charger"):
		charger = "Connected" if d["charger"]["online"] else "Not connected"
		if d["charger"].get("status", "") not in ["", "Unknown"]:
			charger += " · " + str(d["charger"]["status"])
	_set_row("charger", charger)
	_set_row("thermal", info.format_temps(d["thermal"]) if d.has("thermal") else "")
	_set_row("fan", ("%d rpm" % d["fan_rpm"]) if d.has("fan_rpm") else "")
	_set_row("clocks", info.format_clocks(d))
	var bl := ""
	if d.has("backlight") and d["backlight"].get("brightness") != null and d["backlight"].get("max") != null and int(d["backlight"]["max"]) > 0:
		bl = "%d%% (%d / %d)" % [int(round(100.0 * float(d["backlight"]["brightness"]) / float(d["backlight"]["max"]))), d["backlight"]["brightness"], d["backlight"]["max"]]
	_set_row("backlight", bl)
	var dev: Dictionary = d.get("device", {})
	var board := str(dev.get("name", ""))
	if dev.get("soc", "") != "":
		board += " · " + str(dev["soc"])
	_set_row("device", board)


func _set_row(key: String, text: String) -> void:
	_values[key].text = text
	_rows[key].visible = text != ""


## Ask paneld for the measured status while the card shows; never during a calibration.
func _request_panel() -> void:
	if panel and is_visible_in_tree() and not _calibrating:
		panel.request_status(true)


func _on_panel_status(status: Dictionary) -> void:
	if _calibrating:
		# Calibrate was pressed while this status was in flight: the client is free now.
		panel.request_calibrate()
		return
	# No paneld (an older image) or a refused poll: keep what the row shows, hidden or not.
	if status.has("error"):
		return
	_set_row("panel", panel.format_rate(status))
	var saved: String = panel.format_saved(status)
	if saved == "":
		return
	if _panel_button == null:
		_build_panel_controls()
	_panel_box.visible = true
	_panel_saved.text = saved


func _build_panel_controls() -> void:
	_panel_saved = Label.new()
	_panel_saved.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel_box.add_child(_panel_saved)
	var buttons := VBoxContainer.new()
	_panel_box.add_child(buttons)
	# In the tree before anything is set on it: OGUI is a release export, where touching a
	# component's @onready children before they exist segfaults.
	_panel_button = (load("res://core/ui/components/card_button.tscn") as PackedScene).instantiate()
	buttons.add_child(_panel_button)
	_panel_button.text = "Calibrate panel"
	_panel_button.button_up.connect(_on_calibrate)
	_panel_message = Label.new()
	_panel_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel_message.add_theme_font_size_override("font_size", 14)
	_panel_message.text = "Trims the rate the screen runs at now; stored for this unit."
	_panel_box.add_child(_panel_message)
	var group := add_focus_group(buttons)
	var qb_card: Node = find_parent("QuickBarCard*")
	if qb_card and qb_card.get("focus_group_setter"):
		qb_card.set("focus_group", group)
		qb_card.get("focus_group_setter").set("target", group)


func _on_calibrate() -> void:
	if _calibrating:
		return
	_calibrating = true
	panel.request_calibrate()  # false while a status is in flight; _on_panel_status starts it then
	_panel_button.disabled = true
	_panel_button.text = "Calibrating…"
	_panel_message.text = "Measuring and trimming the panel: up to a minute. Keep the screen on."


func _on_calibrated(result: Dictionary) -> void:
	_calibrating = false
	_panel_button.disabled = false
	_panel_button.text = "Calibrate panel"
	_panel_message.text = panel.format_result(result)
	_request_panel()
