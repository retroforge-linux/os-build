extends RefCounted

## RetroForge's own button icons (buttons/*.svg, drawn by ../make-buttons.py) in every gamepad's icon set:
## one plain white set, all the same size, in place of OGUI's Xbox colours and each maker's art. A gamepad
## keeps the letters or shapes printed on its face buttons (LAYOUTS). The Guide button is a house, "Home" in
## the hints (hotkeys.gd), as nearly every board has it.
##
## While the board's own buttons were the last pad used, its menu buttons look as they do on it (device-env
## RETROFORGE_BUTTON_ICONS). A plugged-in pad can share an icon set with the board, so the two are told apart by
## the maker: the first word of the board's name and of its InputPlumber device's.
##
## A slot an icon set leaves empty stays empty: OGUI shows its fallback there (no quick bar button: Guide + A).

const Hotkeys := preload("hotkeys.gd")
const META := "retroforge_icons"  # on an icon set: the textures OGUI gave it, by slot
const META_BOARD := "retroforge_board"  # on an icon set: the plain icons the board's own took the place of
## What a sentence calls the Guide button that shows this icon
const GUIDE_NAMES := {"home": "Home", "dev_m": "M", "dev_r": "R"}
## Icon set names -> what is printed on the south, east, west and north buttons; any other set: XBOX
const XBOX := ["a", "b", "x", "y"]
const PLAYSTATION := ["cross", "circle", "square", "triangle"]
const NINTENDO := ["b", "a", "y", "x"]
const LAYOUTS := {"PS3": PLAYSTATION, "PS4": PLAYSTATION, "PS5": PLAYSTATION, "Switch": NINTENDO, "Joycon": NINTENDO}
const FACE := ["south", "east", "west", "north"]
## InputIconMapping slots whose icon has another name
const NAMES := {"guide": "home"}
const SLOTS := ["guide", "start", "select", "share", "screenshot", "quickaccess", "quickaccess_2", "keyboard",
	"dpad", "dpad_left", "dpad_right", "dpad_up", "dpad_down",
	"left_shoulder", "left_trigger", "right_shoulder", "right_trigger",
	"left_paddle_1", "left_paddle_2", "right_paddle_1", "right_paddle_2",
	"left_stick", "left_stick_left", "left_stick_right", "left_stick_up", "left_stick_down", "left_stick_click",
	"right_stick", "right_stick_left", "right_stick_right", "right_stick_up", "right_stick_down", "right_stick_click",
	"left_pad", "center_pad", "right_pad", "gyro"]

var input_icons := load("res://core/systems/input/input_icon_manager.tres") as InputIconManager
var logger := Log.get_logger("RetroForgeIcons", Log.LEVEL.INFO)
var _dir: String = (get_script() as Script).resource_path.get_base_dir().path_join("buttons")
var _drawn := {}  # icon name -> Texture2D
var _maker := OS.get_environment("RETROFORGE_DEVICE_NAME").get_slice(" ", 0)
var _board := {}  # slot -> icon name


## Reads the board's own buttons and follows the pad in use.
func setup() -> RefCounted:
	for pair in OS.get_environment("RETROFORGE_BUTTON_ICONS").split(" ", false):
		var slot := pair.get_slice("=", 0)
		if slot in SLOTS and pair.contains("=") and icon(pair.get_slice("=", 1)):
			_board[slot] = pair.get_slice("=", 1)
	if not _board.is_empty():
		input_icons.input_type_changed.connect(_on_input_changed)
	return self


## After every prompt has followed the change: one of them may have loaded its icon set just then.
func _on_input_changed(_type) -> void:
	_follow_pad.call_deferred()


func _follow_pad() -> void:
	if _sync_board(own_pad()):
		input_icons.refresh()


## Whether the board's own buttons were used last; no pad yet counts as that.
func own_pad() -> bool:
	var pad: String = input_icons.last_input_device
	return pad == "" or (_maker != "" and pad.get_slice(" ", 0) == _maker)


## The board's own menu buttons in our icon sets, or the plain ones again. True when one changed.
func _sync_board(on: bool) -> bool:
	if _board.is_empty() or not "_loaded" in input_icons:
		return false
	Hotkeys.guide_name = GUIDE_NAMES.get(_board.get("guide", "home"), "Home") if on else "Home"
	var changed := false
	for mapping in input_icons._loaded.values():
		if not mapping is InputIconMapping or not mapping.has_meta(META) or mapping.has_meta(META_BOARD) == on:
			continue
		if on:
			var plain := {}
			for slot in _board:
				plain[slot] = mapping.get(slot)
				mapping.set(slot, icon(_board[slot]))
			mapping.set_meta(META_BOARD, plain)
		else:
			var plain: Dictionary = mapping.get_meta(META_BOARD)
			for slot in plain:
				mapping.set(slot, plain[slot])
			mapping.remove_meta(META_BOARD)
		changed = true
	return changed


## The icon `name`, or null when it cannot be read (logged once).
func icon(name: String) -> Texture2D:
	if not _drawn.has(name):
		var image := Image.new()
		var svg := FileAccess.get_file_as_string(_dir.path_join(name + ".svg"))
		if svg.is_empty() or image.load_svg_from_string(svg) != OK:
			logger.warn("No button icon " + name + ": OpenGamepadUI's stays")
			_drawn[name] = null
		else:
			_drawn[name] = ImageTexture.create_from_image(image)
	return _drawn[name]


## Gives every icon set OGUI has loaded our icons. True when one changed. button_layout.gd calls it before it
## swaps A/B and X/Y, so a set it has not seen is never swapped yet.
func sync() -> bool:
	if not input_icons or not "_loaded" in input_icons:
		return false
	var changed := false
	for mapping in input_icons._loaded.values():
		if not mapping is InputIconMapping or mapping.has_meta(META):
			continue
		var wanted := {}
		var layout: Array = LAYOUTS.get(mapping.name, XBOX)
		for i in FACE.size():
			wanted[FACE[i]] = layout[i]
		for slot in SLOTS:
			wanted[slot] = NAMES.get(slot, slot)
		var shipped := {}
		for slot in wanted:
			if mapping.get(slot) == null or icon(wanted[slot]) == null:
				continue
			shipped[slot] = mapping.get(slot)
			mapping.set(slot, icon(wanted[slot]))
		mapping.set_meta(META, shipped)
		changed = true
	return _sync_board(own_pad()) or changed


## OGUI's icons again (button_layout.gd undoes its swap first).
func detach() -> void:
	if not input_icons or not "_loaded" in input_icons:
		return
	if input_icons.input_type_changed.is_connected(_on_input_changed):
		input_icons.input_type_changed.disconnect(_on_input_changed)
	_sync_board(false)
	for mapping in input_icons._loaded.values():
		if not mapping is InputIconMapping or not mapping.has_meta(META):
			continue
		var shipped: Dictionary = mapping.get_meta(META)
		for slot in shipped:
			mapping.set(slot, shipped[slot])
		mapping.remove_meta(META)
	input_icons.refresh()
