extends RefCounted
## Settings > Display, at the end of the Screen section: the panel's refresh rate and, on a panel
## with frame_len_* knobs, its calibration (docs/panel-calibration.md), through retroforge-paneld
## (panel_client.gd). Moved here from Quick bar > Hardware on 2026-12-01.
##
##   Refresh rate        the measured rate, "118.35 Hz · nominal 120 (-1.65)", read-only; on a
##                       panel with several rates it is the description of screen_controls.gd's list
##   Panel calibration   which rates are calibrated, and what the last run did      [Calibrate]
##
## The status is asked while the page shows, every REFRESH_SECS (each measured status waits
## ~0.5 s of vblanks in paneld, on panel_client's worker thread). Until the first answer the rows
## show the last one (STATUS_KEY), so nothing pops in after the page is up. The rows are added
## before Effects' heading right after display_settings.gd's rows, before settings_layout.gd puts
## the Screensaver section there: that leaves them last in Screen.

const PanelClient := preload("panel_client.gd")
const SECTION := "retroforge"
const STATUS_KEY := "panel_status"
const REFRESH_SECS := 5.0
const HINT := "Trims the rate the screen runs at now; stored for this unit."

var text_scene := load("res://core/ui/components/text.tscn") as PackedScene
var setting_scene := load("res://core/ui/components/card_button_setting.tscn") as PackedScene
var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var tree: SceneTree
var panel := PanelClient.new()
var screens: RefCounted  # screen_controls.gd, or null
var _page: Control
var _rate_row: Control  # OGUI SelectableText
var _calibrate_row: Control  # OGUI CardButtonSetting
var _timer: Timer
var _measured := 0.0  # Hz, 0 without a measurement
var _calibrating := false
var _saved := ""  # "120 Hz: calibrated · 60 Hz: factory"
var _message := HINT  # the line under it: the hint, the run in progress, or its result


func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	return self


## The two rows, before Effects' heading. False when Settings > Display is not the expected page.
func attach() -> bool:
	_page = tree.root.find_child("DisplaySettings", true, false) as Control
	var box: Node = _page.get_node_or_null("MarginContainer/VBoxContainer") if _page else null
	var effects: Node = box.get_node_or_null("OverlayLabel") if box else null
	if not effects:
		return false
	_rate_row = text_scene.instantiate()
	_rate_row.name = "RetroForgeRefreshRate"
	# Read-only: OGUI's SelectableText takes the focus by default. Before the tree, so the page's
	# FocusGroup never links it.
	_rate_row.focus_mode = Control.FOCUS_NONE
	_add(box, _rate_row, effects)
	_rate_row.title = "Refresh rate"
	_rate_row.description = ""
	_calibrate_row = setting_scene.instantiate()
	_calibrate_row.name = "RetroForgePanelCalibration"
	# text and separator_visible are read only in _ready: set before the row enters the tree.
	_calibrate_row.text = "Panel calibration"
	_calibrate_row.separator_visible = false  # no line under a row, as the rest of Display
	_add(box, _calibrate_row, effects)
	_calibrate_row.button_text = "Calibrate"
	_calibrate_row.pressed.connect(_on_calibrate)
	if screens:
		screens.rates_changed.connect(_on_rates_changed)
	panel.status_received.connect(_on_status)
	panel.calibrated.connect(_on_calibrated)
	var last = settings.get_value(SECTION, STATUS_KEY, {})
	_apply(last if last is Dictionary else {})
	_timer = Timer.new()
	_timer.wait_time = REFRESH_SECS
	_timer.timeout.connect(_request)
	_page.add_child(_timer)
	_page.visibility_changed.connect(_on_page_visibility)
	return true


func _add(box: Node, node: Node, before: Node) -> void:
	# In the tree FIRST: a component's @onready children only exist once it is ready.
	box.add_child(node)
	box.move_child(node, before.get_index())


func detach() -> void:
	if is_instance_valid(_page) and _page.visibility_changed.is_connected(_on_page_visibility):
		_page.visibility_changed.disconnect(_on_page_visibility)
	if screens and screens.rates_changed.is_connected(_on_rates_changed):
		screens.rates_changed.disconnect(_on_rates_changed)
	for node in [_rate_row, _calibrate_row, _timer]:
		if is_instance_valid(node):
			node.queue_free()


func _on_page_visibility() -> void:
	if _page.is_visible_in_tree():
		_request()
		_timer.start()
	else:
		_timer.stop()


## Ask paneld for the measured status; never during a calibration.
func _request() -> void:
	if not _calibrating:
		panel.request_status(true)


func _on_status(status: Dictionary) -> void:
	if _calibrating:
		# Calibrate was pressed while this status was in flight: the client is free now.
		panel.request_calibrate()
		return
	# No paneld (an older image) or a refused poll: keep what the rows show, hidden or not.
	if status.has("error"):
		return
	_apply(status)
	if settings.get_value(SECTION, STATUS_KEY, {}) != status:
		settings.set_value(SECTION, STATUS_KEY, status)


## The rows from a status; both hidden before the first one.
func _apply(status: Dictionary) -> void:
	_rate_row.text = PanelClient.format_rate(status) if not status.is_empty() else ""
	_measured = float(status["measuredHz"]) if status.get("measuredHz") != null else 0.0
	_show_rate()
	_saved = PanelClient.format_saved(status)
	_calibrate_row.visible = _saved != ""
	_describe()


func _on_rates_changed() -> void:
	_show_rate()
	if _page.is_visible_in_tree():
		_request()


## The measured rate, under the list of rates where there is one, else on its own row. The last
## measurement may be of the rate before: panels run within 2% of their nominal rates.
func _show_rate() -> void:
	var list: Control = screens.main_rate_row() if screens else null
	_rate_row.visible = _rate_row.text != "" and list == null
	if not list:
		return
	var picked := float(screens.rates["main"]["current"])
	if _measured == 0.0:
		list.description = _rate_row.text  # nothing yet, or why it could not be measured
	elif absf(_measured - picked) < 0.05 * picked:
		list.description = "Measured: " + _rate_row.text
	else:
		list.description = "Measuring…"


func _describe() -> void:
	_calibrate_row.description = "%s\n%s" % [_saved, _message] if _saved != "" else _message


func _on_calibrate() -> void:
	if _calibrating:
		return
	_calibrating = true
	panel.request_calibrate()  # false while a status is in flight; _on_status starts it then
	_calibrate_row.disabled = true
	_calibrate_row.button_text = "Calibrating…"
	_message = "Measuring and trimming the panel: up to a minute. Keep the screen on."
	_describe()


func _on_calibrated(result: Dictionary) -> void:
	_calibrating = false
	_calibrate_row.disabled = false
	_calibrate_row.button_text = "Calibrate"
	_message = PanelClient.format_result(result)
	_describe()
	_request()
