extends RefCounted
## A Settings switch kept as one KEY=value line in ~/.config/retroforge/<file> ($XDG_CONFIG_HOME when
## set), which RetroForge's own tools read: Game crash dumps (crash_dumps_setting.gd), Fast cores only
## (fast_cores_setting.gd), Usage data (insights_setting.gd). Each sets its row and says what its file
## holds; this adds the row, saves a change and puts the switch back when the save fails.

const GeneralBox := preload("general_box.gd")

var notification_manager := load("res://core/global/notification_manager.tres")
var toggle_scene := load("res://core/ui/components/toggle.tscn") as PackedScene
var logger: CustomLogger
var tree: SceneTree
## The row: node name, title, description.
var row_name := ""
var title := ""
var description := ""
## Where attach() puts the row when it gets no box: after this row of Settings > General ("" = last).
var general_after := ""
var _toggle: Control  # OGUI Toggle


func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	return self


## ~/.config/retroforge/<file_name> ($XDG_CONFIG_HOME when set).
static func conf_file(file_name: String) -> String:
	var config := OS.get_environment("XDG_CONFIG_HOME")
	if config == "":
		config = OS.get_environment("HOME").path_join(".config")
	return config.path_join("retroforge").path_join(file_name)


## The value of the file's last `key=` line, stripped; null with no file or no such line.
static func last_value(path: String, key: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return null
	var value: Variant = null
	for line in file.get_as_text().split("\n"):
		var parts := line.split("=", true, 1)
		if parts.size() == 2 and parts[0].strip_edges() == key:
			value = parts[1].strip_edges()
	return value


## Add the toggle at the end of `into` (its Settings tab), else to Settings > General (after
## general_after). False when the layout differs.
func attach(into: Node = null) -> bool:
	var box: Node = into if into else GeneralBox.find(tree.root.find_child("GeneralSettings", true, false))
	if not box:
		return false
	var after: Node = box.get_node_or_null(general_after) if not into and general_after != "" else null
	_toggle = toggle_scene.instantiate()
	_toggle.name = row_name
	_toggle.text = title
	_toggle.description = description
	_toggle.separator_visible = false  # as the rows around it; read in _ready, so before add_child
	box.add_child(_toggle)
	if after:
		box.move_child(_toggle, after.get_index() + 1)
	_toggle.button_pressed = is_on()  # the setter does not emit toggled
	_toggle.toggled.connect(_on_toggled)
	return true


func detach() -> void:
	if is_instance_valid(_toggle):
		_toggle.queue_free()


## Whether the file says on now.
func is_on() -> bool:
	return false


## The path of the file.
func path() -> String:
	return ""


## The file's whole text for on or off.
func text(_on: bool) -> String:
	return ""


## The log line for a saved change.
func said(on: bool) -> String:
	return "%s: %s" % [title, "on" if on else "off"]


## The Toggle only emits on the player's input. A failed save puts the toggle back and says so.
func _on_toggled(on: bool) -> void:
	var file_path := path()
	DirAccess.make_dir_recursive_absolute(file_path.get_base_dir())
	var file := FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(text(on))
		file.close()
	if is_on() == on:
		logger.info(said(on))
		return
	logger.warn("could not save " + file_path)
	notification_manager.show(Notification.new("Could not save " + title))
	if is_instance_valid(_toggle):
		_toggle.button_pressed = is_on()
