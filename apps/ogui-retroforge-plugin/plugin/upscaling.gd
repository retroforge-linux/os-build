extends RefCounted
## Quick bar > Performance, while a game runs: how the game is scaled up to the screen.
##
##   Upscaling   Display (the default): the display's own scaler, at no GPU cost. SGSR or FSR:
##               gamescope upscales every frame on the GPU.
##   Sharpness   With SGSR, its own edge sharpening; with FSR, the pass that follows it (RCAS). With
##               Display, the display's own (the DPU's detail enhancer, kernel patches 0350/0351): the board's
##               strength until it is moved. No slider where the display has none.
##
## Only a game drawn below the screen's size is scaled (Settings > Display > Game resolution, or the
## game's own). Kept per game in OGUI's settings, section "game.<its name>", not in OGUI's performance
## profile: that is one for the battery and one for the charger, so plugging in changed the picture.
## The menus, and a game with nothing kept, get Display.
##
## gamescope takes both at run time (`gamescopectl scaling_filter`, `scaling_sharpness`) and starts
## with linear and 2, so a game with nothing kept sends it nothing. The display's strength is a module
## parameter, which usr/lib/tmpfiles.d/retroforge-display.conf opens to the video group; it outlives
## the session, so the boot's is noted in XDG_RUNTIME_DIR before the first change.

const PadTypes := preload("pad_types.gd")
## The list's items: gamescope's name for each filter, and ours. The first is the default.
const FILTERS := [["linear", "Display"], ["sgsr", "SGSR"], ["fsr", "FSR"]]
const ABOUT := "How this game is scaled up when it draws below the screen's size. Display costs the GPU nothing; SGSR and FSR run on it every frame, FSR the slower."
## Measured on the Adreno 610 (docs/gamescope-adreno-guide.md): a GPU-bound game keeps a quarter of its
## frame rate with FSR. SGSR kept a third while it was two passes; the one pass is still to be measured.
const COSTLY_ABOUT := "How this game is scaled up when it draws below the screen's size. Display costs the GPU nothing; SGSR takes some of this GPU's frame rate, FSR most of it."
const COSTLY_SOCS := ["SM6115", "SM4450"]
const FILTER_KEY := "upscaling"
const GPU_KEY := "upscaling_sharpness"
const DISPLAY_KEY := "display_sharpness"
## The slider's range and default for a GPU filter. gamescope counts the other way: 0 is the sharpest.
const GPU_MAX := 20
const GPU_DEFAULT := 18
## The slider's range for the display. The boards' own strengths are 2 to 12.
const DISPLAY_MAX := 16
## The slider is kept and applied once it has rested this long.
const SETTLE_SECS := 0.25

var settings := load("res://core/global/settings_manager.tres") as SettingsManager
var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var dropdown_scene := load("res://core/ui/components/dropdown.tscn") as PackedScene
var slider_scene := load("res://core/ui/components/slider.tscn") as PackedScene
var logger := Log.get_logger("RetroForgeUpscaling", Log.LEVEL.INFO)
var tree: SceneTree
var gamescope_tool := "gamescopectl"  # seams for tests
var enhancer_dir := "/sys/module/msm/parameters"
var _list: Control  # OGUI Dropdown
var _slider: Control  # OGUI ValueSlider
var _settle: Timer
var _loading := false  # the slider announces the values it is given to show, too
var _moved := []  # the slider's last move until it is kept: [section, key, value, default]
var _display_default := -1  # the board's strength, -1 where there is no enhancer to set
var _sent := {"scaling_filter": "linear", "scaling_sharpness": str(GPU_MAX - GPU_DEFAULT)}


func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	_display_default = _read_display_default()
	_set_display(_display_default)  # an OGUI that ended during a game left that game's
	launch_manager.app_switched.connect(_on_app_switched)
	launch_manager.all_apps_stopped.connect(_on_game_changed)
	return self


## Adds the two rows under Performance Overlay. False when the card's layout differs.
func attach() -> bool:
	for menu in tree.root.find_children("Performance", "VBoxContainer", true, false):
		var overlay: Node = menu.get_node_or_null("MangoAppSlider")
		if not overlay:
			continue
		_list = dropdown_scene.instantiate()
		_list.name = "RetroForgeUpscaling"
		_list.title = "Upscaling"
		_list.description = COSTLY_ABOUT if OS.get_environment("RETROFORGE_SOC_CLASS") in COSTLY_SOCS else ABOUT
		menu.add_child(_list)
		menu.move_child(_list, overlay.get_index() + 1)
		_slider = slider_scene.instantiate()
		_slider.name = "RetroForgeSharpness"
		_slider.text = "Sharpness"
		menu.add_child(_slider)
		menu.move_child(_slider, _list.get_index() + 1)
		_settle = Timer.new()
		_settle.one_shot = true
		_settle.wait_time = SETTLE_SECS
		_settle.timeout.connect(_on_settled)
		_slider.add_child(_settle)
		_list.clear()  # the scene's "None"
		for filter in FILTERS:
			_list.add_item(filter[1])
		_list.item_selected.connect(_on_selected)
		_slider.value_changed.connect(_on_moved)
		_on_game_changed()
		return true
	return false


func detach() -> void:
	launch_manager.app_switched.disconnect(_on_app_switched)
	launch_manager.all_apps_stopped.disconnect(_on_game_changed)
	_on_settled()
	_send("scaling_filter", FILTERS[0][0])
	_set_display(_display_default)
	for node in [_list, _slider]:
		if is_instance_valid(node):
			node.queue_free()


## The running game's section of OGUI's settings, "" without a game.
func _section() -> String:
	var app := launch_manager.get_current_app()
	return PadTypes.section(app.launch_item.name) if app and app.launch_item else ""


## The game's filter, as an index into FILTERS.
func _filter(section: String) -> int:
	var kept := str(settings.get_value(section, FILTER_KEY, "")) if section != "" else ""
	for i in FILTERS.size():
		if FILTERS[i][0] == kept:
			return i
	return 0


## What the slider stands for with a filter: [key, default, maximum], [] for nothing.
func _sharpness_of(filter: int) -> Array:
	if filter > 0:
		return [GPU_KEY, GPU_DEFAULT, GPU_MAX]
	return [DISPLAY_KEY, _display_default, DISPLAY_MAX] if _display_default >= 0 else []


func _on_app_switched(_from: RunningApp, _to: RunningApp) -> void:
	_on_game_changed()


func _on_game_changed() -> void:
	_show()
	_apply()


func _show() -> void:
	if not is_instance_valid(_list):
		return
	var section := _section()
	var filter := _filter(section)
	var sharpness := _sharpness_of(filter)
	_list.visible = section != ""
	_list.select(filter)
	_slider.visible = section != "" and not sharpness.is_empty()
	if _slider.visible:
		_loading = true
		_slider.max_value = sharpness[2]
		_slider.value = clampi(settings.get_value(section, sharpness[0], sharpness[1]), 0, sharpness[2])
		_loading = false


func _apply() -> void:
	var section := _section()
	var filter := _filter(section)
	var display := _display_default
	if filter > 0:
		var level: int = settings.get_value(section, GPU_KEY, GPU_DEFAULT)
		_send("scaling_sharpness", str(GPU_MAX - clampi(level, 0, GPU_MAX)))
	elif section != "":
		display = clampi(settings.get_value(section, DISPLAY_KEY, _display_default), 0, DISPLAY_MAX)
	_send("scaling_filter", FILTERS[filter][0])
	_set_display(display)


## Enter in the open list is reported twice, the second time as -1 (screen_controls.gd _on_selected).
func _on_selected(index: int) -> void:
	var section := _section()
	if index >= 0 and section != "":
		_on_settled()  # a slider move still waiting was made for the filter before
		_keep(section, FILTER_KEY, FILTERS[index][0], FILTERS[0][0])
	_on_game_changed()


func _on_moved(value: float) -> void:
	var section := _section()
	if _loading or section == "":
		return
	var sharpness := _sharpness_of(_filter(section))
	if sharpness.is_empty():
		return
	_moved = [section, sharpness[0], int(value), sharpness[1]]
	_settle.start()


func _on_settled() -> void:
	if _moved.is_empty():
		return
	_keep(_moved[0], _moved[1], _moved[2], _moved[3])
	_moved = []
	_apply()


## The default is not kept: a game on it follows the board's when that changes.
func _keep(section: String, key: String, value: Variant, default: Variant) -> void:
	if value == default:
		settings.erase_section_key(section, key)
	else:
		settings.set_value(section, key, value)


func _send(command: String, value: String) -> void:
	if _sent[command] == value:
		return
	var out := []
	var rc := OS.execute(gamescope_tool, [command, value], out, true)
	if rc != 0:
		logger.warn("%s %s not set: %s" % [command, value, "".join(out).strip_edges()])
		return
	_sent[command] = value
	logger.info("%s %s" % [command, value])


func _enhancer(parameter: String) -> String:
	return enhancer_dir.path_join("dpu_de" + parameter)


## The strength this boot started with, -1 when the display has no enhancer, it is off, or it is not
## ours to set.
func _read_display_default() -> int:
	if not FileAccess.file_exists(_enhancer("")) or FileAccess.get_file_as_string(_enhancer("")).strip_edges() != "Y":
		return -1
	for parameter in ["_sharpen1", "_sharpen2"]:
		if not FileAccess.open(_enhancer(parameter), FileAccess.READ_WRITE):
			return -1
	var note := OS.get_environment("XDG_RUNTIME_DIR").path_join("retroforge-display-sharpness")
	var noted := FileAccess.get_file_as_string(note).strip_edges() if FileAccess.file_exists(note) else ""
	if noted.is_valid_int():
		return noted.to_int()
	# Read whole: a sysfs file read through a READ_WRITE handle comes out empty in Godot.
	var level := FileAccess.get_file_as_string(_enhancer("_sharpen1")).strip_edges()
	var f := FileAccess.open(note, FileAccess.WRITE)
	if not level.is_valid_int() or not f:
		return -1  # with no note, a restart would take a game's strength for the board's
	f.store_string(level)
	return level.to_int()


func _set_display(level: int) -> void:
	if _display_default < 0:
		return
	var now := FileAccess.get_file_as_string(_enhancer("_sharpen1")).strip_edges()
	if now == str(level):
		return
	for parameter in ["_sharpen1", "_sharpen2"]:
		var f := FileAccess.open(_enhancer(parameter), FileAccess.READ_WRITE)
		if not f:
			logger.warn("could not open %s: %s" % [_enhancer(parameter), error_string(FileAccess.get_open_error())])
			return
		f.store_string(str(level))
	logger.info("display sharpness %d" % level)
