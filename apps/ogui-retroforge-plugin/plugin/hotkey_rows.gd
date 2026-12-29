extends RefCounted

## The button combos of hotkeys.gd as rows: what it does, then the buttons as OGUI draws them. For an
## emulator's page in Main menu > Apps (apps_page.gd) and the "In Emulated Games" part of OGUI's Help.

const Hotkeys := preload("hotkeys.gd")
const HELP_NODE := "RetroForgeEmulatorShortcuts"
const HELP_NOTE := "Main menu > Apps lists every button of each emulator."


## One combo ({"what", "buttons"}). The icons are always the gamepad's: after a touch OGUI would look
## for keyboard ones, and there are none. A button this pad's icon set does not draw shows its name.
static func row(combo: Dictionary) -> Control:
	var box := HBoxContainer.new()
	var what := Label.new()
	what.text = combo["what"]
	what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(what)
	for i in combo["buttons"].size():
		var button: String = combo["buttons"][i]
		if i > 0:
			var plus := Label.new()
			plus.text = "+"
			box.add_child(plus)
		var icon := InputIcon.new()
		icon.force_type = 2  # Controller
		icon.path = Hotkeys.ICONS[button]
		var name_label := Label.new()
		name_label.text = Hotkeys.button_name(button)
		name_label.visible = false
		var show_name := func() -> void: name_label.visible = icon.textures.is_empty()
		icon.ready.connect(show_name)
		icon.visibility_changed.connect(show_name)
		box.add_child(icon)
		box.add_child(name_label)
	return box


## Add the emulators' part to Help, under OGUI's own shortcuts. False when its layout is not the one
## this was written against.
static func add_to_help(tree: SceneTree) -> bool:
	var help: Node = tree.root.find_child("HelpMenu", true, false)
	var box: Node = help.find_child("HelpContainer", true, false) if help else null
	if not box:
		return false
	var part := VBoxContainer.new()
	part.name = HELP_NODE
	var title: Label = load("res://core/ui/components/subsection_label.tscn").instantiate()
	title.text = "In Emulated Games"
	part.add_child(title)
	for combo in Hotkeys.help_rows():
		part.add_child(row(combo))
	var note := Label.new()
	note.text = HELP_NOTE
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.modulate = Color(1, 1, 1, 0.7)
	part.add_child(note)
	box.add_child(part)
	return true


static func remove_from_help(tree: SceneTree) -> void:
	var part: Node = tree.root.find_child(HELP_NODE, true, false)
	if part:
		part.queue_free()
