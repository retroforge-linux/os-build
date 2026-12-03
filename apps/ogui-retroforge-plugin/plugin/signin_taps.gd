extends Node
## Taps on a store sign-in page while the on-screen keyboard is up (signin_window.gd adds this node
## then, and frees it when the keyboard goes).
##
## OGUI's window has gamescope's input focus while the keyboard is up (signin_window.gd
## _osk_takes_touch(): a tap on a key must not blur the page's field). Every touch then comes to OGUI,
## a tap on the page above the keyboard too, and nothing there took it: Epic's Continue could not be
## tapped (Air X, 2026-12-03). A tap that starts and ends outside the keyboard goes to the sign-in
## helper as fractions of the screen, {"type": "tap", "x": fx, "y": fy}, and it clicks the page there
## (chromium_signin.py): Chromium's window spans the screen as OGUI's does. If the click leaves the
## field, the helper's typing check closes the keyboard as before.

## Says a line to the sign-in helper.
var say := Callable()
var _down := false  # a press began outside the keyboard: its release is ours


func _input(event: InputEvent) -> void:
	var mouse_button := event as InputEventMouseButton
	if mouse_button == null or mouse_button.button_index != MOUSE_BUTTON_LEFT:
		return
	if mouse_button.pressed:
		if _over_keyboard(mouse_button.position):
			return
		_down = true
		get_viewport().set_input_as_handled()
		return
	# A release ends a press that began on a key (a finger sliding off it) as the keyboard expects.
	if not _down:
		return
	_down = false
	get_viewport().set_input_as_handled()
	if _over_keyboard(mouse_button.position):
		return
	var size := get_viewport().get_visible_rect().size
	if say.is_valid() and size.x > 0 and size.y > 0:
		say.call(JSON.stringify({"type": "tap", "x": mouse_button.position.x / size.x,
			"y": mouse_button.position.y / size.y}))


## Over a keyboard that shows. The group has more than one: Settings > Controllers' button mapper
## keeps a keyboard of its own, hidden here and first in the tree, so asking only the first one sent
## every tap on a key to the page (Air X, 2026-12-03).
func _over_keyboard(at: Vector2) -> bool:
	for osk in get_tree().get_nodes_in_group("osk"):
		var panel := osk.get_node_or_null("MarginContainer/PanelContainer") as Control
		if panel != null and panel.is_visible_in_tree() and panel.get_global_rect().has_point(at):
			return true
	return false
