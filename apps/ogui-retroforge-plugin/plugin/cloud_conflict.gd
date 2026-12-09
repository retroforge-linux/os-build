extends RefCounted
## Asks which saves to keep when a Steam game's saves changed here and in Steam Cloud since the last
## sync (user, 2026-12-09: ask before launch, as Steam does). retroforge-steam-direct finds the
## conflict before the game starts, writes $XDG_RUNTIME_DIR/retroforge/cloud-conflict.json
## ({token, appid, name, local, remote, files}: each side's newest time, Unix s) and waits for
## cloud-conflict.answer ({token, side: "local" | "remote"}). The other copy is kept in
## ~/.local/share/retroforge/save-backups/steam-<appid>/. Unanswered, the launch goes on after a few
## minutes on this device's saves, nothing synced. Asked while OGUI's launch screen is up (the game has
## no window yet), so the dialog has the controller.

const POLL := 1.0  # s between looks for a question

var notification_manager := load("res://core/global/notification_manager.tres") as NotificationManager
var logger := Log.get_logger("RetroForgeCloud", Log.LEVEL.INFO)
var _tree: SceneTree
var _asking := ""  # the token being asked
var _seen := ""  # the last token handled (asked, or no dialog to ask with)


func setup(tree: SceneTree) -> RefCounted:
	_tree = tree
	_look.call_deferred()
	return self


static func ask_dir() -> String:
	var run := OS.get_environment("XDG_RUNTIME_DIR")
	return (run if run != "" else "/tmp").path_join("retroforge")


func _look() -> void:
	while is_instance_valid(_tree.root):
		await _tree.create_timer(POLL).timeout
		var path := ask_dir().path_join("cloud-conflict.json")
		if _asking != "" or not FileAccess.file_exists(path):
			continue
		var req = JSON.parse_string(FileAccess.get_file_as_string(path))
		if req is Dictionary and str(req.get("token", "")) not in ["", _seen]:
			await _ask(req)


## "2026-12-09 07:21" in this device's time zone, or "unknown" for 0.
static func when(unix: int) -> String:
	if unix <= 0:
		return "unknown"
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return Time.get_datetime_string_from_unix_time(unix + bias * 60, true).left(16)


static func question(req: Dictionary) -> String:
	var here := int(req.get("local", 0))
	var cloud := int(req.get("remote", 0))
	return "%s: your saves changed on this device and in Steam Cloud.\n\nThis device: %s%s\nSteam Cloud: %s%s\n\nThe other copy is kept as a backup." % [
		str(req.get("name", "This game")), when(here), " (newer)" if here > cloud else "",
		when(cloud), " (newer)" if cloud > here else ""]


func _ask(req: Dictionary) -> void:
	_asking = str(req["token"])
	_seen = _asking
	var dialog := _tree.get_first_node_in_group("dialog") as Dialog
	if not dialog:
		logger.warn("no OGUI dialog to ask about %s's Cloud conflict; the launch goes on after its wait" % req.get("name", ""))
		_asking = ""
		return
	logger.info("%s: Cloud conflict, asking" % req.get("name", ""))
	var cancel_was_visible := dialog.cancel_visible
	dialog.cancel_visible = true
	dialog.open(null, question(req), "Use Steam Cloud", "Use this device")
	var cloud: bool = await dialog.choice_selected
	if dialog.visible:
		await dialog.visibility_changed
	dialog.cancel_visible = cancel_was_visible
	var answer := ask_dir().path_join("cloud-conflict.answer")
	var f := FileAccess.open(answer + ".tmp", FileAccess.WRITE)
	if f == null:
		logger.warn("could not answer the Cloud conflict: %s" % error_string(FileAccess.get_open_error()))
		_asking = ""
		return
	f.store_string(JSON.stringify({"token": _asking, "side": "remote" if cloud else "local"}))
	f.close()
	DirAccess.rename_absolute(answer + ".tmp", answer)
	logger.info("%s: keeping %s's saves" % [req.get("name", ""), "Steam Cloud" if cloud else "this device"])
	notification_manager.show(Notification.new("%s: keeping %s saves; the other copy is backed up" % [
		str(req.get("name", "")), "Steam Cloud's" if cloud else "this device's"]))
	_asking = ""
