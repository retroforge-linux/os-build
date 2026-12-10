extends Library

## The player's Steam games: every game the account owns, installed or not, from the Steam client
## they signed into (/usr/lib/retroforge/steam-library reads its caches), without the second sign-in
## the OGUI Steam plugin needs (steamcmd). An installed game launches as that plugin starts it,
## `steam ... -silent steam://rungameid/<appid>`: OGUI takes the Steam app id from that argument
## (LibraryLaunchItem.get_app_id), so gamescope focuses the game's window, and runs its Steam
## handling (RunningApp.is_steam_app).
##
## Signed in to Steam in Settings > Stores (steamcli, .claude/plans/umu-steamcli.plan.md), the list is
## `store steam games` (these games and the account's others, no client needed), and Install and
## Uninstall are `store steam install|uninstall <appid>`, into Steam's own library, its progress on the
## card. Otherwise, as follows, through the client.
##
## A game that is not installed gets OGUI's Install, and an installed one Uninstall. Both are handed to
## Steam (steam://install/<appid>, steam://uninstall/<appid>), whose own screen opens in Big Picture,
## started as Main menu > Apps > Steam Client starts it. The game's app manifest then says when the
## download is done, and with the client's writes how it goes (install_progressed). Steam downloads
## while its client runs: an install here ends as failed when the client is gone first, and Steam
## carries on with it at its next start.

const SteamApps := preload("steam_apps.gd")
const Runner := preload("store_runner.gd")
const InstallPause := preload("install_pause.gd")
const RomNames := preload("rom_names.gd")
const HELPER := "/usr/lib/retroforge/steam-library"
## s an install in the background may take for Steam to write the game's app manifest.
const MANIFEST_WAIT := 30.0
## s between two looks at an install's app manifest.
const POLL := 2.0

var launch_manager := load("res://core/global/launch_manager.tres") as LaunchManager
var notification_manager := load("res://core/global/notification_manager.tres")
## The store helper (store_runner.gd's), and steamcli's login (its credentials.json): test seams.
var store_tool := Runner.TOOL
var steamcli_login := ""
var _runs := {}  # provider_app_id -> Runner, an install or uninstall through steamcli
var _cancelled := {}  # provider_app_id -> true: Main menu > Downloads' Cancel, no failure shown
## provider_app_id -> installed state its card had when the install or uninstall began, while it runs
## (steamcli or the client). A rescan meanwhile keeps that card: steamcli writes the app manifest, so
## the steamapps watcher rescans, before the install has fetched what the game runs in (80-99%), and
## OGUI's install request and progress then pointed at a card that was gone: an error at every progress
## event, and OGUI crashed opening the game's settings (Retroid Pocket Duo, 2026-12-08). The rescan at
## the end (install_completed) shows the new state.
var _busy := {}
var _steps := {}  # provider_app_id -> the step an install through steamcli is at (install_step)
## The store helper's list of games with an update waiting (`store steam check`): a test seam.
var updates_path := ""
var _updates := {}  # app id (String) -> true, read again when the file changes
var _updates_stamp := -1
var _checking := false  # a check_updates run is going
var _owned_checking := false  # a refresh_owned listing is going


# Set in _ready, not _init: overriding _init skips Library._init, which is what registers the
# library with the LibraryManager (on ready). Ready handlers run before ready is emitted.
func _ready() -> void:
	library_id = "retroforge-steam"
	store_id = "retroforge"
	supports_uninstall = true
	logger = Log.get_logger("RetroForgeSteam", Log.LEVEL.INFO)


func steam_root() -> String:
	return SteamApps.steam_root()


func get_library_launch_items() -> Array[LibraryLaunchItem]:
	var games = await _games()
	var items: Array[LibraryLaunchItem] = []
	if games == null:  # a failed listing is not an empty library (as library_store.gd, issue #32)
		logger.warn("Steam library not listed: its games stay as they were")
		return items
	var installed := 0
	for game in games:
		var key := str(game["appid"])
		if _busy.has(key):
			game = game.duplicate()
			game["installed"] = _busy[key]
		items.append(_launch_item(game))
		installed += 1 if game["installed"] else 0
	_drop_stale(items)
	logger.info("Found %d Steam game(s), %d installed" % [items.size(), installed])
	return items


## Whether steamcli is signed in (no network): its saved login is there.
func steamcli_signed_in() -> bool:
	var path := steamcli_login
	if path == "":
		var config := OS.get_environment("XDG_CONFIG_HOME")
		if config == "":
			config = OS.get_environment("HOME").path_join(".config")
		path = config.path_join("steamcli/credentials.json")
	return FileAccess.file_exists(path) and FileAccess.file_exists(store_tool)


## The Steam tab was shown: the account's games listed again in the background (`store steam owned`,
## 0.9 s on the Air X), each time, one listing at a time, and the library reloaded when they changed.
## `store steam games` serves its kept list for 6 h, so a game bought meanwhile only showed after
## that (Braid, Air X 2026-12-10). Not while a game runs, nor signed out of steamcli.
func refresh_owned() -> void:
	if _owned_checking or not steamcli_signed_in() or not launch_manager.get_running().is_empty():
		return
	_owned_checking = true
	var out := []
	var task := WorkerThreadPool.add_task(func() -> void:
		var output: Array = []
		out.append(OS.execute(store_tool, ["steam", "owned"], output))
		out.append("".join(output)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_owned_checking = false
	if out.size() < 2 or out[0] != 0:
		logger.info("store steam owned failed (exit %s): the Steam tab stays as listed" % [out[0] if out.size() > 0 else "?"])
		return
	var parsed = JSON.parse_string(str(out[1]).strip_edges())
	if parsed is Dictionary and parsed.get("changed") == true:
		logger.info("The account's Steam games changed: reloading")
		library_manager.load_library.call_deferred(library_id)


## steam-library's games, or `store steam games` when steamcli is signed in (steam-library's after all
## when that fails: no network and no list kept), run on a worker thread: on a large account it reads
## tens of MB. null when it failed.
func _games() -> Variant:
	if steamcli_signed_in():
		var listed = await _run_helper(store_tool, ["steam", "games"])
		if listed != null:
			return listed
		logger.warn("store steam games failed: the client's list instead")
	return await _run_helper(HELPER, [])


func _run_helper(path: String, args: Array) -> Variant:
	var out := []
	var task := WorkerThreadPool.add_task(func() -> void:
		var output: Array = []
		out.append(OS.execute(path, args, output))
		out.append("".join(output)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if out.size() < 2 or out[0] != 0:
		logger.warn("%s failed (exit %s)" % [path, out[0] if out.size() > 0 else "?"])
		return null
	return SteamApps.parse_library(out[1])


## OGUI's load_library only ever adds: remove our cards whose game is gone (a refund, a license
## removed), or whose install state changed, before LibraryManager adds this scan's items (deferred).
func _drop_stale(items: Array[LibraryLaunchItem]) -> void:
	var wanted := {}
	for item in items:
		wanted[item.name] = "%s %s" % [item.provider_app_id, item.installed]
	var current := {}
	for app in library_manager.get_library_items([]):
		var launch := app.get_launch_item(library_id)
		if launch:
			current[app.name] = "%s %s" % [launch.provider_app_id, launch.installed]
	for name in RomNames.stale(current, wanted):
		logger.info("Steam game changed or gone: " + name)
		library_manager.remove_library_launch_item(library_id, name)


func _launch_item(game: Dictionary) -> LibraryLaunchItem:
	var item := LibraryLaunchItem.new()
	item.name = game["name"]
	item.provider_app_id = str(game["appid"])
	item.command = "steam"
	item.args = SteamApps.launch_args(game["appid"])
	item.tags = PackedStringArray(["retroforge", "steam"])
	item.categories = PackedStringArray(["game"])
	item.installed = game["installed"]
	# "art": steamcli's URLs of the game's art (boxart_retroforge.gd fetches them), {} without steamcli.
	item.metadata = {"steam_app": game["appid"], "dir": game["dir"], "art": game.get("art", {})}
	return item


## OGUI's Install (Library.install_to calls this).
func install(item: LibraryLaunchItem) -> void:
	var done := false
	_busy[item.provider_app_id] = item.installed
	if steamcli_signed_in():
		done = await _through_steamcli(item, "install")
	else:
		done = await _through_steam(item, "install")
	_busy.erase(item.provider_app_id)
	install_completed.emit(item, done)
	library_manager.load_library.call_deferred(library_id)


## OGUI's Update (InstallManager.update): the game brought up to date through steamcli, as an install of
## it is (steamcli install of an installed game fetches only what changed).
func update(item: LibraryLaunchItem) -> void:
	var done := false
	_busy[item.provider_app_id] = item.installed
	if steamcli_signed_in():
		done = await _through_steamcli(item, "install")
	_busy.erase(item.provider_app_id)
	_updates_stamp = -1
	update_completed.emit(item, done)
	library_manager.load_library.call_deferred(library_id)


## Whether the last check (`store steam check`: the scheduled run, Downloads > Updates, a game's
## page) found an update for the game. Read from the file the store helper keeps, no network.
func has_update(item: LibraryLaunchItem) -> bool:
	if not item.installed:
		return false
	_read_updates()
	return _updates.has(item.provider_app_id)


## Ask Steam whether the installed games have updates (`store steam check`, its own 10-minute limit), on a
## worker thread: OGUI's game page calls it as it opens; has_update reads the file it writes.
func check_updates() -> void:
	if _checking:
		return
	_checking = true
	var tool := store_tool
	var task := WorkerThreadPool.add_task(func() -> void:
		OS.execute(tool, ["steam", "check", "--max-age", "600"], [], false))
	var tree := Engine.get_main_loop() as SceneTree
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_checking = false


## The games with an update waiting, by app id: {app id: name}.
func updates_waiting() -> Dictionary:
	_read_updates()
	return _updates.duplicate()


func updates_file() -> String:
	if updates_path != "":
		return updates_path
	var dir := OS.get_environment("XDG_STATE_HOME")
	if dir == "":
		dir = OS.get_environment("HOME").path_join(".local/state")
	return dir.path_join("retroforge/steam-updates.json")


func _read_updates() -> void:
	var path := updates_file()
	var stamp := FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0
	if stamp == _updates_stamp:
		return
	_updates_stamp = stamp
	_updates.clear()
	if stamp == 0:
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.get("apps") is Array:
		return
	for app in data["apps"]:
		if app is Dictionary and app.get("update", false):
			_updates[str(int(app.get("app_id", 0)))] = str(app.get("name", ""))


## The step an install or update through steamcli is at, for Downloads: "preparing", "checking",
## "downloading", "finishing" (steamcli's), "setting_up" (what runs the build), else "".
func install_step(item: LibraryLaunchItem) -> String:
	return str(_steps.get(item.provider_app_id, ""))


func uninstall(item: LibraryLaunchItem) -> void:
	var done := false
	_busy[item.provider_app_id] = item.installed
	if steamcli_signed_in():
		done = await _through_steamcli(item, "uninstall")
	else:
		done = await _through_steam(item, "uninstall")
	_busy.erase(item.provider_app_id)
	uninstall_completed.emit(item, done)
	library_manager.load_library.call_deferred(library_id)


## `store steam <verb> <appid>`, its progress on the card: true once it is done. The card's installed
## state is read again either way.
func _through_steamcli(item: LibraryLaunchItem, verb: String) -> bool:
	if _runs.has(item.provider_app_id):
		return false
	InstallPause.remove(library_id, item.provider_app_id)  # started again: no longer paused
	var runner := Runner.new()
	runner.tool = store_tool
	_runs[item.provider_app_id] = runner
	runner.progressed.connect(func(pct: int) -> void: install_progressed.emit(item, pct / 100.0))
	runner.event.connect(func(ev: Dictionary) -> void:
		if ev.has("step"):
			_steps[item.provider_app_id] = str(ev["step"]))
	logger.info("%s: %s through steamcli" % [item.name, verb])
	runner.start(["steam", verb, item.provider_app_id])
	var result: Array = await runner.finished
	_runs.erase(item.provider_app_id)
	_steps.erase(item.provider_app_id)
	var code: int = result[0]
	if _cancelled.erase(item.provider_app_id):
		logger.info("%s: %s cancelled" % [item.name, verb])
	elif code != 0:
		logger.warn("store steam %s %s exited %d: %s" % [verb, item.provider_app_id, code, result[1]])
		notification_manager.show(Notification.new("%s: %s" % [item.name, Runner.failure_text("Steam", code, result[1])]))
	return code == 0


## Main menu > Downloads (downloads_page.gd): an install through steamcli can be stopped (one the
## client runs is the client's).
func can_cancel(item: LibraryLaunchItem) -> bool:
	return _runs.has(item.provider_app_id)


func cancel_install(item: LibraryLaunchItem) -> void:
	if _runs.has(item.provider_app_id):
		_cancelled[item.provider_app_id] = true
		_runs[item.provider_app_id].cancel()


## Pause (install_pause.gd): the download stopped as Cancel stops it, the game remembered; what it
## downloaded stays for the next install or update (the game page's Resume, Main menu > Downloads).
func can_pause(item: LibraryLaunchItem) -> bool:
	return can_cancel(item)


func is_paused(item: LibraryLaunchItem) -> bool:
	return InstallPause.has(library_id, item.provider_app_id)


func pause_install(item: LibraryLaunchItem) -> void:
	if not can_cancel(item):
		return
	var installs := load("res://core/global/install_manager.tres") as InstallManager
	var req := installs.get_installing()
	var update: bool = req != null and req.item == item and req.get("_type") == InstallManager.REQUEST_TYPE.UPDATE
	var percent := int(req.progress * 100.0) if req != null and req.item == item else 0
	InstallPause.add(library_id, item.provider_app_id, item.name, update, percent)
	logger.info("%s: paused at %d%%" % [item.name, percent])
	cancel_install(item)


## Hand an install or an uninstall to Steam's UI, and follow the game's app manifest until it is done: true, or false once the client
## is gone first, or once no OGUI launch goes through Steam any more (the player left Steam's UI, or
## it never came up) without the client having the install going (Steam's own install returns to OGUI
## as soon as Steam has queued the download, /usr/bin/steam).
func _through_steam(item: LibraryLaunchItem, verb: String) -> bool:
	var appid := item.provider_app_id.to_int()
	# The client's writes from here on are the download's progress (SteamApps.install_progress); a client
	# that starts, or restarts, during the install counts from its own start.
	var pid := SteamApps.client_pid()
	var base := SteamApps.written(pid)
	logger.info("%s: %s through Steam" % [item.name, verb])
	var steam := LibraryLaunchItem.new()
	steam.name = "Steam"
	steam.command = "steam"
	steam.args = SteamApps.ui_args("steam://%s/%d" % [verb, appid])
	steam.installed = true
	steam._provider_id = ""
	launch_manager.launch(steam)
	return await _follow(item, verb, appid, pid, base, true)


func _follow(item: LibraryLaunchItem, verb: String, appid: int, pid: int, base: int, launched: bool) -> bool:
	var root := SteamApps.steam_root()
	var shown := 0.0
	var waited := 0.0
	while true:
		await get_tree().create_timer(POLL).timeout
		var state := SteamApps.app_state(root, appid)
		if verb == "install" and not state.is_empty():
			var now := SteamApps.client_pid()
			if now != pid:
				pid = now
				base = 0
			var wrote := SteamApps.written(pid)
			var progress := SteamApps.install_progress(state, wrote - base if wrote >= 0 and base >= 0 else 0)
			if progress > shown:
				shown = progress
				install_progressed.emit(item, shown)
			if SteamApps.install_complete(state["flags"]):
				return true
		elif verb == "uninstall" and state.is_empty():
			return true
		if launched and _steam_in_use():
			continue
		waited += POLL
		if verb == "install" and SteamApps.client_running() and (not state.is_empty() or not launched and waited < MANIFEST_WAIT):
			continue
		logger.info("%s: Steam closed before the %s was done" % [item.name, verb])
		return false
	return false


## True while OGUI runs a launch through /usr/bin/steam: this one, Steam opened from Main menu >
## Apps > Steam Client, or a Steam game.
func _steam_in_use() -> bool:
	for app in launch_manager.get_running():
		if app.launch_item and app.launch_item.command == "steam":
			return true
	return false
