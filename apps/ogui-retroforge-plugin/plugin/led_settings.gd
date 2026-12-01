extends RefCounted
## Settings > Controllers: a Lighting section after Calibration, on boards whose retroforge-powerd
## drives LEDs (docs/hardware-map.md). Moved here from Quick bar > Hardware on 2026-12-01.
##
##   LEDs          the hardware map's LED groups ("ring-left ×4, ring-right ×2"), read-only
##   Lights        on/off
##   Brightness    0-100 %, written once the slider rests
##   colours       one swatch per colour in COLORS
##
## Everything goes through powerd's D-Bus interface (power_client.gd), which keeps the setting.
## The section follows powerd's LedCount each time the page shows; until the first answer it shows
## what the last one said (COUNT_KEY), so nothing pops in after the page is up.
##
## Focus: the page's FocusGroup links only its own focusable children, so the swatches have their
## own group, the page's bottom neighbour while the section shows (Up from a swatch goes back to
## the row it came from). The section must stay the page's last rows for that.

const HardwareInfo := preload("hardware_info.gd")
const PowerClient := preload("power_client.gd")
const FOCUS_GROUP := "res://core/systems/input/focus_group.tscn"
const SECTION := "retroforge"
const COUNT_KEY := "led_count"
## A brightness change is written once the slider rests this long.
const SAVE_DELAY_S := 0.25
const COLORS := [
	["Blue", [0, 96, 255]], ["Cyan", [0, 200, 255]], ["Green", [0, 255, 64]],
	["Purple", [160, 0, 255]], ["Red", [255, 0, 0]], ["Orange", [255, 96, 0]], ["White", [255, 255, 255]],
]

var section_scene := load("res://core/ui/components/section_label.tscn") as PackedScene
var text_scene := load("res://core/ui/components/text.tscn") as PackedScene
var toggle_scene := load("res://core/ui/components/toggle.tscn") as PackedScene
var slider_scene := load("res://core/ui/components/slider.tscn") as PackedScene
var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var tree: SceneTree
var info := HardwareInfo.new()
var power := PowerClient.new()
var _page: Control
var _box: Node
var _page_group: Node  # the page's FocusGroup
var _swatch_group: Node
var _nodes: Array[Node] = []
var _groups_row: Control  # OGUI SelectableText
var _toggle: Control  # OGUI Toggle
var _slider: Control  # OGUI ValueSlider
var _syncing := false  # setting the controls from powerd, not from the player
var _save_generation := 0


func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	return self


## "ring-left ×4, ring-right ×2" from the hardware map's leds/ groups; "" without any.
static func groups_text(hw: HardwareInfo) -> String:
	var parts := []
	for group in hw.list_dirs("leds"):
		parts.append("%s ×%d" % [group, hw.list_dirs("leds/%s" % group).size()])
	return ", ".join(parts)


## The section at the end of Settings > Controllers. False when the page is not the expected one.
func attach() -> bool:
	_page = tree.root.find_child("GeneralControllerSettings", true, false) as Control
	_box = _page.get_node_or_null("MarginContainer/VBoxContainer") if _page else null
	_page_group = _box.get_node_or_null("FocusGroup") if _box else null
	if not _page_group:
		return false
	var label = section_scene.instantiate()
	_add(label)
	label.text = "Lighting"
	_add(HSeparator.new())  # the line under the heading
	_groups_row = text_scene.instantiate()
	_groups_row.name = "RetroForgeLedGroups"
	_add(_groups_row)
	_groups_row.title = "LEDs"
	_groups_row.description = ""
	_groups_row.text = groups_text(info)
	# Toggle and Slider read `text` only in _ready: set before they enter the tree.
	_toggle = toggle_scene.instantiate()
	_toggle.name = "RetroForgeLights"
	_toggle.text = "Lights"
	_add(_toggle)
	_toggle.toggled.connect(func(on: bool):
		if not _syncing:
			power.set_led_enabled(on))
	# OGUI's slider applies its value before its range in _ready and reports the clamp as a change:
	# add it first and only listen afterwards, or merely building the page writes a brightness.
	_slider = slider_scene.instantiate()
	_slider.name = "RetroForgeLedBrightness"
	_slider.text = "Brightness"
	_add(_slider)
	_slider.min_value = 0
	_slider.max_value = 100
	_slider.step = 5
	_slider.value_changed.connect(_on_brightness_changed)
	var swatches := HFlowContainer.new()
	swatches.name = "RetroForgeLedColors"
	_add(swatches)
	for entry in COLORS:
		swatches.add_child(_swatch(entry[0], entry[1]))
	_swatch_group = (load(FOCUS_GROUP) as PackedScene).instantiate()
	swatches.add_child(_swatch_group)
	_swatch_group.set("focus_neighbor_top", _page_group)
	_show(int(settings.get_value(SECTION, COUNT_KEY, 0)) > 0)
	power.led_received.connect(_on_led)
	# powerd is asked once the page shows: nothing wakes it for this at the shell's start.
	_page.visibility_changed.connect(_on_page_visibility)
	return true


func _swatch(color_name: String, rgb: Array) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(44, 44)
	button.tooltip_text = color_name
	var style := StyleBoxFlat.new()
	style.bg_color = Color8(rgb[0], rgb[1], rgb[2])
	style.set_corner_radius_all(22)
	for state in ["normal", "hover", "pressed"]:
		button.add_theme_stylebox_override(state, style)
	button.pressed.connect(func(): power.set_led_color(rgb))
	return button


func _add(node: Node) -> void:
	# In the tree FIRST: a component's @onready children only exist once it is ready.
	_box.add_child(node)
	_nodes.append(node)


func detach() -> void:
	if is_instance_valid(_page) and _page.visibility_changed.is_connected(_on_page_visibility):
		_page.visibility_changed.disconnect(_on_page_visibility)
	if power.led_received.is_connected(_on_led):
		power.led_received.disconnect(_on_led)
	if is_instance_valid(_page_group) and _page_group.get("focus_neighbor_bottom") == _swatch_group:
		_page_group.set("focus_neighbor_bottom", null)
	for node in _nodes:
		if is_instance_valid(node):
			node.queue_free()
	_nodes.clear()


## The section and the page's hand-off to the swatches, together: a hidden swatch group as the
## bottom neighbour would take Down from the page's last row into controls nobody sees.
func _show(on: bool) -> void:
	for node in _nodes:
		node.visible = on
	_groups_row.visible = on and _groups_row.text != ""
	_page_group.set("focus_neighbor_bottom", _swatch_group if on else null)
	_page_group.call("recalculate_focus")


func _on_page_visibility() -> void:
	if _page.is_visible_in_tree():
		power.request_led()


func _on_led(led: Dictionary) -> void:
	if led.is_empty():  # no powerd (an older image): keep what the page shows
		return
	var count := int(led.get("count", 0))
	if int(settings.get_value(SECTION, COUNT_KEY, 0)) != count:
		settings.set_value(SECTION, COUNT_KEY, count)
	if (count > 0) != _toggle.visible:
		_show(count > 0)
	if count == 0:
		return
	_syncing = true
	_toggle.button_pressed = led["enabled"]
	_slider.value = clampf(round(led["brightness"] * 100.0 / 255.0), 0, 100)
	_syncing = false


func _on_brightness_changed(value: float) -> void:
	if _syncing:
		return
	_save_generation += 1
	var generation := _save_generation
	await tree.create_timer(SAVE_DELAY_S).timeout
	if generation == _save_generation:
		power.set_led_brightness(int(round(value * 255.0 / 100.0)))
