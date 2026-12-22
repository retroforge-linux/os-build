extends RefCounted
## Guest Wi-Fi: a network with a login page (a hotel's, a cafe's) joins like any other, and then answers
## every page with its own until the player has signed in there (user, 2026-12-22). NetworkManager finds
## that out by itself: its connectivity is "portal". Here:
##
##   joined on Settings > Network, or on first boot's network page: the login page opens at once (there also
##   when the page comes up on such a network: it has no Sign in row, and Settings is not to be reached yet);
##   found any other time (at startup, after a sleep, with a game running): a notification says so;
##   while it lasts: Settings > Network has "This Wi-Fi has a login page", with Sign in.
##
## The page is the network's own, in the store sign-in's window (signin_window.gd: the pad, touch and the
## on-screen keyboard work in it), run by `store wifi sign-in`, which closes it once the internet is there.

const Runner := preload("store_runner.gd")
const SigninWindow := preload("signin_window.gd")

## NetworkManager's own numbers (NMConnectivityState). OGUI's NM_CONNECTIVITY_* are each one more than
## these, and its connectivity property is NetworkManager's number as it comes.
const PORTAL := 2
const FULL := 4
const POLL_SECS := 2.0
const ROW_TEXT := "This Wi-Fi has a login page"
const ROW_ABOUT := "The internet works once you have signed in on the network's own page."

var button_scene := load("res://core/ui/components/card_button_setting.tscn") as PackedScene
var network_manager = load("res://core/systems/network/network_manager.tres")
var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var notification_manager := load("res://core/global/notification_manager.tres") as NotificationManager
var settings_manager := load("res://core/global/settings_manager.tres") as SettingsManager
var logger := Log.get_logger("RetroForgeWifiLogin", Log.LEVEL.INFO)
var tree: SceneTree

var _runner := Runner.new()
var _window: SigninWindow
var _timer: Timer
var _row: Control
var _page: Control  # Settings > Network
var _was := -1      # the connectivity last seen
var _open := false  # the login page is up, or coming
var _first_page := false  # first boot's network page was up at the last look
var _offered := false     # opened on this network already: a page the player closed does not come back by itself
var _cancelled := false


func setup(scene_tree: SceneTree) -> RefCounted:
	tree = scene_tree
	_window = SigninWindow.new()
	_window.setup(tree)
	_window.title = SigninWindow.WIFI_NAME
	_runner.event.connect(_on_event)
	_runner.finished.connect(_on_finished)
	return self


## The row on Settings > Network, under the Wi-Fi switch, and the watch. False when the layout differs:
## the login page still opens by itself and the notification still comes.
func attach() -> bool:
	_timer = Timer.new()
	_timer.name = "RetroForgeWifiLoginTimer"
	_timer.wait_time = POLL_SECS
	_timer.timeout.connect(_poll)
	tree.root.add_child.call_deferred(_timer)
	_timer.autostart = true
	var settings: Node = tree.get_first_node_in_group("settings_menu")
	_page = settings.find_child("NetworkSettings", true, false) as Control if settings else null
	var box: Node = _page.get_node_or_null("MarginContainer/VBoxContainer") if _page else null
	var after: Node = box.get_node_or_null("WirelessEnableToggle") if box else null
	if after == null:
		return false
	_row = button_scene.instantiate() as Control
	_row.name = "RetroForgeWifiLogin"
	_row.visible = false
	_row.text = ROW_TEXT
	_row.description = ROW_ABOUT
	_row.button_text = "Sign in"
	box.add_child(_row)
	box.move_child(_row, after.get_index() + 1)
	_row.button_up.connect(open)
	return true


func detach() -> void:
	_cancelled = true
	_runner.cancel()
	_window.release()
	for node in [_timer, _row]:
		if is_instance_valid(node):
			node.queue_free()


func _poll() -> void:
	var now: int = network_manager.connectivity if network_manager != null else -1
	var first := _first_boot_page() != null
	var arrived := first and not _first_page
	_first_page = first
	if now != PORTAL:
		_offered = false
	if arrived and now == PORTAL and not _open and not _offered:
		_was = now
		logger.info("first boot's network page is up, and this network has a login page")
		open()
		return
	if now == _was:
		return
	var before := _was
	_was = now
	_show_row()
	if now != PORTAL or _open:
		return
	logger.info("this network has a login page (connectivity %d, was %d)" % [now, before])
	if _joining() and launch_manager.get_running().is_empty():
		open()
	elif not _in_first_boot():
		_notify("This Wi-Fi has a login page. Sign in on Settings > Network.")


## Whether a page that joins networks is up: Settings > Network, or first boot's.
func _joining() -> bool:
	if is_instance_valid(_page) and _page.is_visible_in_tree():
		return true
	return _first_boot_page() != null


## First boot's network page while it shows, else null.
func _first_boot_page() -> Control:
	if not _in_first_boot():
		return null
	# In first boot's own menu: Settings > Logging has a row of the page's name.
	var menu := tree.root.find_child("FirstBootMenu", true, false)
	var page := menu.find_child("NetworkSelect", true, false) as Control if menu != null else null
	return page if page != null and page.is_visible_in_tree() else null


func _in_first_boot() -> bool:
	return settings_manager.get_value("general", "first_boot", true) as bool


func _show_row() -> void:
	if is_instance_valid(_row):
		_row.visible = _was == PORTAL
		_row.disabled = _open


## The network's login page, in the window.
func open() -> void:
	if _open or _runner.running:
		return
	# The window would take the game's place, and nothing gives the game its focus back after.
	if not launch_manager.get_running().is_empty():
		_notify("Close the running game first: the login page opens in its place.")
		return
	_open = true
	_offered = true
	_cancelled = false
	_show_row()
	var args := ["wifi", "sign-in"]
	var display := _window.display()
	if display != "":
		args.append_array(["--display", display])
	_runner.start(args)


func _on_event(data: Dictionary) -> void:
	match str(data.get("event", "")):
		"browser":
			match str(data.get("state", "")):
				"setup":  # an image without the browser: it downloads, which a login page may not let through
					if is_instance_valid(_row):
						_row.description = "Getting the browser ready... %d%%" % int(data.get("percent", 0))
				"open":
					_window.back_to = _row
					_window.adopt(int(data.get("pid", 0)), _on_cancel)
				"closed":
					_window.release()
		"typing":
			_window.typing(bool(data.get("on", false)), _runner.say)
		"online":
			_notify("Signed in: the internet works.")


func _on_cancel() -> void:
	_cancelled = true
	_runner.cancel()


func _on_finished(code: int, error: String) -> void:
	_window.release()
	_open = false
	if is_instance_valid(_row):
		_row.description = ROW_ABOUT
	_show_row()
	if code != 0 and not _cancelled:
		logger.warn("store wifi sign-in exited %d: %s" % [code, error])
		_notify("The login page did not open" + (": " + error if error != "" else "."))
	if is_instance_valid(_row) and _row.is_visible_in_tree():
		_row.grab_focus.call_deferred()


func _notify(text: String) -> void:
	notification_manager.show(Notification.new(text))
