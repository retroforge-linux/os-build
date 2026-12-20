extends ScrollContainer

## Game settings > RetroForge: per-ROM options, in the screen the gear on OGUI's launch menu opens.
## For Steam games: their compatibility tool (retroforge-steam-direct `set tool`, python/steam_tool.py),
## FEX TSO, launch option and resolution, which retroforge-steam-direct
## keeps and uses when it starts the game; and an x86 game's graphics driver, which retroforge-steam-direct sets
## before every launch of it. For an installed GOG
## or Epic game: its FEX TSO, Proton, game fixes, (Epic) online and resolution, which `store <s>
## launch` reads (its GAME CHOICES); and a GOG game's build, Linux or Windows, whose change OGUI's
## Install then carries out (`store gog install`: the other build downloads, progress on the card).
## A Windows build's DXVK (DXVK-Sarek or upstream; Default is the GPU's, upstream DXVK) is a
## row for Steam and store games, except where only Sarek runs (the Adreno 610/613).
## A Steam game with both builds has a Build row too (Default: the build Steam would install); a
## change downloads the other build through OGUI's Install (`store steam install`). One with more than
## one branch that needs no password (betas) has a Branch row: a change downloads that branch the same
## way (`store steam install` asks retroforge-steam-direct's `branch`). Only a Build row
## swaps builds, after an are-you-sure: a Steam game's Compatibility tool row offers only the tools of
## the build it runs.
## For both, the graphics API of a Unity, Unreal or Godot game built with more than one
## (python/graphics_api.py), Run on fast cores ("cpus": on, python/fastcores.py; how is Settings >
## Games > Fast cores only), and Controller: the pad the game sees, an Xbox 360 pad (Default since
## 2026-12-20, OGUI patch 0101: the DualSense Edge gave XInput-only, older-SDL and Rewired games no
## input) or the handheld's own DualSense Edge for a game made for it. Kept in OGUI's own settings, the
## per-game gamepad type OGUI patch 0099 applies when the game has the screen (pad_types.gd), not by
## retroforge-steam-direct or the store: no ROM gets it, since the emulators' seeds name the DualSense.
## "Run on fast cores": the emulator's default (Main menu > Apps), On or Off for this game
## (CPUS=big / all in the game's conf, which retroforge-launch reads; launch_args.gd). "Screen size"
## (SCREEN=WxH: gamescope's games display for this game, the sizes of Settings > Display > Game
## resolution), which retroforge-launch sets for the run (window_size) and puts back after. Then one
## dropdown per option of the game's emulator (options.json, emu_options.gd): "Emulator default
## (<its choice>)" or a value for this game only, rebuilt at each visit (another game may run in
## another emulator). "Box art": scrape this game's art from ScreenScraper again (scrape_runner.gd;
## the library reloads when it is done, so the card shows the new art).
##
## Wired like that screen's own sections (game_settings.tscn): the button replaces the
## game-settings state with this page's State on focus and hands the focus to the page when
## pressed; the page fades in and out with its State (as game_settings_library.tscn) and Back
## returns through the screen's shared focus stack. The button only shows for RetroForge ROMs.

const LIBRARY_ID := "retroforge-roms"
const EmuOptions := preload("emu_options.gd")
const LaunchArgs := preload("launch_args.gd")
const ScrapeRunner := preload("scrape_runner.gd")
const SCRAPER_DEVID := "/usr/share/retroforge/scraper/devid"
const ART_DESCRIPTION := "Fetch this game's box art from ScreenScraper again."
const TITLE := "RetroForge"

var game_settings_state := load("res://assets/state/states/game_settings.tres") as State
var settings_state_machine := load("res://assets/state/state_machines/game_settings_state_machine.tres") as StateMachine
var focus_stack := load("res://core/ui/card_ui/launch/game_settings_focus.tres")
var dropdown_scene := load("res://core/ui/components/dropdown.tscn") as PackedScene
var button_scene := load("res://core/ui/components/card_button.tscn") as PackedScene
var setting_button_scene := load("res://core/ui/components/card_button_setting.tscn") as PackedScene
var library_manager := load("res://core/global/library_manager.tres") as LibraryManager
var notification_manager := load("res://core/global/notification_manager.tres")
var focus_group_scene := load("res://core/systems/input/focus_group.tscn") as PackedScene
var state_updater_scene := load("res://core/systems/state/state_updater.tscn") as PackedScene
var state_watcher_scene := load("res://core/systems/state/state_watcher.tscn") as PackedScene

var logger := Log.get_logger("RetroForgeGameSettings", Log.LEVEL.INFO)
var roms  # the plugin's ROM library (library_roms.gd)
var button: Control
var _state := State.new()
var _focus_group: FocusGroup
## Dropdown entries, in order: the game override each one saves.
const CPUS_CHOICES := ["", "big", "all"]

var _fast_cores: Control  # OGUI Dropdown
var _screen: Control  # OGUI Dropdown: "Screen size"
var _screen_keys: Array = []  # "", then WxH: what each item saves
const SCREEN_ABOUT := "The size this game runs at; the display scales it to the panel. Lower is faster on this GPU. Default: the game's picture size where its emulator draws one (Picture-sized window), else Settings > Display."
var _art: Control  # OGUI CardButtonSetting: "Box art"
var _scrape := ScrapeRunner.new()  # a field: a runner must outlive its worker thread
var _rows: VBoxContainer
var _option_rows: Array = []  # this game's option dropdowns, rebuilt at each visit
var _section_label: Label
var _item: LibraryLaunchItem  # the RetroForge launch item of the game being configured
const STEAM_LIBRARY_ID := "retroforge-steam"
const STEAM_DIRECT := "/usr/bin/retroforge-steam-direct"
const TSO_CHOICES := ["default", "on", "off"]
const TOOL_ABOUT := "What this game runs with: a Proton for its Windows build, Steam Linux Runtime for its Linux build (all of it through FEX). Build picks the build."
const DXVK_ABOUT := "The DirectX 9-11 translation the game's Windows build runs with, in RetroForge's Proton. DXVK-Sarek: an older DXVK for GPUs like the Adreno 6xx. DXVK: upstream, newer. Default: this GPU's. Valve's Protons always use DXVK."
const DXVK_LABELS := {"sarek": "DXVK-Sarek", "dxvk": "DXVK"}
const BRANCH_ABOUT := "Which of the game's branches is installed: public, or a beta the developer offers to everyone. Changing it downloads that branch in place of this one."
const STEAM_BUILD_ABOUT := "Which of the game's builds is installed; at first the one Steam would install. Linux: its Linux build, through FEX. Windows: through Proton. Changing it downloads the other build in place of this one."
const TOOL_CHANGING := "Changing it..."
const TSO_ABOUT := "How closely FEX keeps x86 memory ordering between a game's threads. Off is faster on this CPU; some games then crash or glitch. Default: Valve's tested setting for the game, else On."
const DRIVER_CHOICES := ["default", "native", "x86"]
const DRIVER_ABOUT := "An x86 game's OpenGL and Vulkan driver. x86 Mesa: our x86 driver, emulated with the game. Native: the device's own, which FEX hands the game's calls to (less CPU, faster loading; a 32-bit game's Vulkan stays on x86), but some games crash on it. Default: x86 Mesa."
const STORE_TSO_ABOUT := "How closely FEX keeps x86 memory ordering between a game's threads. Off is faster on this CPU; some games then crash or glitch. Default: On."
const BUILD_ABOUT := "Which of the game's builds is installed. Linux: GOG's Linux build, run through Steam's FEX, without cloud saves. Windows: through Proton, with GOG's cloud saves. Changing it downloads the other build; this one stays until that one is in."
const BUILD_LABELS := {"linux": "Linux", "windows": "Windows"}
## The Build row's items: what runs each build (an x86 Linux build through FEX: Steam's tool, whose
## version is Settings > Games > FEX for Linux games, or the game's own FEX version row).
const FEX_ABOUT := "The FEX build this game's Linux build runs on. Default: Settings > Games > FEX for Linux games. Stable is the one Valve ships; Beta and Bleeding edge are newer and less tested. Another build downloads once (about 15 MB) before the game starts."
const FEX_TOOL := "/usr/bin/retroforge-steam-fex"
const Spawn := preload("spawn.gd")
const BUILD_ITEMS := {"linux": "Linux, through FEX", "windows": "Windows, through Proton"}
const PROTON_ABOUT := "The Proton this game runs with. Default: the one RetroForge keeps up to date for this device (Main menu > Apps > Proton)."
## A Windows build with one Proton to run (user, 2026-12-09: shown greyed out, not hidden), and why.
const ONE_PROTON_LSE := "Only one Proton runs on this device: its CPU has no LSE atomics (ARMv8.0), which the other Proton builds need."
const ONE_PROTON := "Only one Proton is installed on this device."
const FIXES_ABOUT := "Per-game fixes from umu-protonfixes and RetroForge's own, applied before the game starts. Off runs the game as it is. Default: On."
const ONLINE_ABOUT := "Online, the game starts signed in to Epic: online play, and games whose DRM needs it. A game that first asks for Epic's consent can then wait forever. Default: Offline."
const STORE_RESOLUTION_ABOUT := "The size the game draws at; the display scales it to the panel. Default: Settings > Display."
const API_ABOUT := "The graphics API the game renders with, of those its engine has. DirectX runs through DXVK or vkd3d-proton; Vulkan and OpenGL go to the device's own driver. A game built without the one picked may not start or may draw wrong: set it back to Default."
const API_STEAM := " When Steam itself starts the game, only with Proton-CachyOS."
const GAME_CPUS_ABOUT := "On: this game runs on the fast CPU cores. Helps a game the CPU holds back; uses more power. Whether it may spill onto the slow cores when the fast ones are busy is one switch for all games: Settings > Games > Fast cores only. Default: Off."
const GAME_CPUS_STEAM := " When the game starts from this library."
const PadTypes := preload("pad_types.gd")
const GyroAim := preload("gyro_aim.gd")
const GYRO_ABOUT := "Aims with the handheld's motion, as Steam Input does: turning and tilting it moves the right stick, the left stick or the mouse. Right stick suits most games; Mouse is the most precise, but some games then show keyboard buttons. Default: Off."
const GYRO_ON_ABOUT := "When the gyro aims: always, or with one of the handheld's back or extra buttons: while it is held, except while it is held, or each press turning it on or off. On the Xbox 360 pad the game never sees those buttons."
const GYRO_SPEED_ABOUT := "How far the aim moves for a turn of the handheld. Default: Medium."
const GYRO_INVERT_ABOUT := "Turns the gyro's up and down, or its left and right, the other way. Default: Off."
const CONTROLLER_ABOUT := "The pad this game sees. Xbox 360: the pad every game knows, with Xbox buttons. DualSense: the handheld's own, a DualSense Edge with its back buttons and motion, for a game made for it (PlayStation buttons). It changes when the game next has the screen: a running game sees one pad unplugged and the other plugged in. Default: Xbox 360."
const API_LABELS := {"d3d11": "DirectX 11", "d3d12": "DirectX 12", "vulkan": "Vulkan", "opengl": "OpenGL"}
const STORE_TOOL := "/usr/lib/retroforge/store"
const STORE_LIBRARY_IDS := ["retroforge-gog", "retroforge-epic"]
const DisplaySettings := preload("display_settings.gd")
const StoreChoice := preload("store_choice.gd")
const STORE_ABOUT := "Which store this game starts from, of those you own it in; its rows below are that copy's. Default: the store that installed it first. A store whose copy is not installed offers to install it."
var _ogui_settings := load("res://core/global/settings_manager.tres") as SettingsManager
var _store_row: Control  # OGUI Dropdown: "Store", for a game owned in more than one store
var _store_ids: Array = []  # the store library each of its items is
var _card: LibraryItem  # the game being configured
var _steam_app := 0  # the Steam app id of the game being configured, 0 for none
var _store := ""  # "gog" or "epic" for an installed store game being configured, else ""
var _store_game := ""  # its id in that store
var _store_item: LibraryLaunchItem  # its launch item, which a Build change installs again
var _steam_item: LibraryLaunchItem  # the Steam game's launch item, which a Build change installs again
var _steam_installed := false  # whether the Steam game is installed (a tool change then swaps builds)
var _tool: Control  # OGUI Dropdowns: the Steam or store game's own choices
var _build: Control
var _branch: Control
var _dxvk: Control
var _tso: Control
var _fex: Control  # FEX version, for a Linux build
var _proton: Control
var _fixes: Control
var _online: Control
var _launch: Control
var _resolution: Control
var _driver: Control
var _api: Control
var _game_cpus: Control  # Run on fast cores, for a Steam or store game
var _controller: Control  # Controller (OGUI's per-game gamepad type), for a Steam or store game
var _controller_values: Array = []  # what each of its items saves ("" erases: the default, Xbox 360)
var _controller_section := ""  # the OGUI settings section the row saves to
var _input_plumber := load("res://core/systems/input/input_plumber.tres") as InputPlumberInstance
var _gyro: Control  # Gyro (gyro_aim.gd), in the Controller row's section, for a pad with a gyro
var _gyro_on: Control  # Gyro on: always or a back button; these three show while Gyro is on
var _gyro_speed: Control
var _gyro_invert: Control
var _gyro_on_values: Array = []  # what each Gyro on item saves (GyroAim.activation_items())
var _values := {}  # a row's key -> what each of its items saves
var _picked := {}  # a row's key -> the index selected, put back when a change is refused or cancelled
var _builds := {}  # "build" -> the build ("linux", "windows") each item is
var _labels := {}  # a row's key -> each item's label, as the row shows it
var _game_title := ""  # the game being configured, for the notifications
var install_manager := load("res://core/global/install_manager.tres") as InstallManager
var _display := DisplaySettings.new()


## Add the page and its button to OGUI's game settings screen. False when its layout is not
## the one this was written against (then nothing is added).
func attach(menu: Node, rom_library) -> bool:
	var buttons: Node = menu.find_child("ButtonsContainer", true, false)
	var library_page: Node = menu.find_child("LibrarySettings", true, false)
	_section_label = menu.find_child("SectionLabel", true, false) as Label
	if not (buttons and library_page and _section_label):
		return false
	roms = rom_library
	_state.name = "retroforge_game_settings"
	_build_page()
	library_page.get_parent().add_child(self)
	_build_button(buttons)
	game_settings_state.state_entered.connect(_on_game_settings_entered)
	# Connected after game_settings.gd's own handler, which titles a section from its state's
	# name ("Retroforge"): ours runs second and sets the real name.
	settings_state_machine.state_changed.connect(_on_section_changed)
	return true


func detach() -> void:
	if game_settings_state.state_entered.is_connected(_on_game_settings_entered):
		game_settings_state.state_entered.disconnect(_on_game_settings_entered)
	if settings_state_machine.state_changed.is_connected(_on_section_changed):
		settings_state_machine.state_changed.disconnect(_on_section_changed)
	if is_instance_valid(button):
		button.queue_free()
	queue_free()


func _build_page() -> void:
	name = "RetroForgeGameSettings"
	visible = false
	follow_focus = true
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	var watcher = state_watcher_scene.instantiate()
	watcher.state = _state
	var fade := FadeEffect.new()
	fade.target = self
	fade.on_signal = "state_entered"
	fade.fade_out_signal = "state_exited"
	watcher.add_child(fade)
	add_child(watcher)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 4)
	add_child(margin)
	var rows := VBoxContainer.new()
	margin.add_child(rows)
	_rows = rows

	_fast_cores = dropdown_scene.instantiate()
	_fast_cores.title = "Run on fast cores"
	_fast_cores.description = "On: this game's emulator runs on the fast CPU cores. Helps demanding systems (PS2, PS3, Wii U); PS1 does not need it. Emulator default is what Apps sets for the emulator. Whether it may spill onto the slow cores: Settings > Games > Fast cores only."
	_fast_cores.item_selected.connect(_on_fast_cores_selected)
	_focus_group = focus_group_scene.instantiate() as FocusGroup
	_focus_group.focus_stack = focus_stack
	rows.add_child(_focus_group)
	rows.add_child(_fast_cores)
	_focus_group.current_focus = _fast_cores
	_screen = _rom_dropdown(rows, "Screen size", SCREEN_ABOUT, _on_screen_selected)

	_art = setting_button_scene.instantiate()
	_art.text = "Box art"
	_art.button_text = "Scrape"
	_art.description = ART_DESCRIPTION
	_art.pressed.connect(_on_scrape_art)
	rows.add_child(_art)
	_scrape.progressed.connect(func(pct: int) -> void: _art.description = "Scraping... %d%%" % pct)
	_scrape.finished.connect(_on_art_scraped)

	# In this order, so a Steam game shows Build, Compatibility tool, DXVK, FEX TSO, Launch option,
	# Resolution, Graphics driver, Graphics API, Run on fast cores, and a store game Build (GOG), DXVK, FEX
	# TSO, Proton, Game fixes, Online, Resolution, Graphics API, Run on fast cores.
	_store_row = dropdown_scene.instantiate()
	_store_row.title = "Store"
	_store_row.description = STORE_ABOUT
	_store_row.visible = false
	_store_row.item_selected.connect(_on_store_selected)
	_rows.add_child(_store_row)
	_build = _game_dropdown("Build", BUILD_ABOUT, "build")
	_branch = _game_dropdown("Branch", BRANCH_ABOUT, "branch")
	_tool = _game_dropdown("Compatibility tool", TOOL_ABOUT, "tool")
	_dxvk = _game_dropdown("DXVK", DXVK_ABOUT, "dxvk")
	_tso = _game_dropdown("FEX TSO", TSO_ABOUT, "tso")
	_fex = _game_dropdown("FEX version", FEX_ABOUT, "fex")
	_proton = _game_dropdown("Proton", PROTON_ABOUT, "proton")
	_fixes = _game_dropdown("Game fixes", FIXES_ABOUT, "protonfixes")
	_online = _game_dropdown("Online", ONLINE_ABOUT, "online")
	_launch = _game_dropdown("Launch option", "Which of the game's programs starts, when it has more than one. Default: the first the game lists.", "launch")
	_resolution = _game_dropdown("Resolution", "The size the game draws at; the display scales it to the panel. Default: its Game resolution in Steam, else Settings > Display.", "resolution")
	_driver = _game_dropdown("Graphics driver", DRIVER_ABOUT, "driver")
	_api = _game_dropdown("Graphics API", API_ABOUT, "api")
	_game_cpus = _game_dropdown("Run on fast cores", GAME_CPUS_ABOUT, "cpus")
	# Not a _game_dropdown: OGUI's settings keep it, not retroforge-steam-direct or the store.
	_controller = dropdown_scene.instantiate()
	_controller.title = "Controller"
	_controller.description = CONTROLLER_ABOUT
	_controller.visible = false
	_controller.item_selected.connect(_on_controller_selected)
	_rows.add_child(_controller)
	# Gyro aiming: OGUI's settings too, the game's section, which OGUI patch 0102 puts in the profile
	_gyro = _gyro_row("Gyro", GYRO_ABOUT, _on_gyro_selected)
	_gyro_on = _gyro_row("Gyro on", GYRO_ON_ABOUT, _on_gyro_on_selected)
	_gyro_speed = _gyro_row("Gyro sensitivity", GYRO_SPEED_ABOUT, _on_gyro_speed_selected)
	_gyro_invert = _gyro_row("Invert gyro", GYRO_INVERT_ABOUT, _on_gyro_invert_selected)


func _gyro_row(title: String, description: String, selected: Callable) -> Control:
	var row = dropdown_scene.instantiate()
	row.title = title
	row.description = description
	row.visible = false
	row.item_selected.connect(selected)
	_rows.add_child(row)
	return row


func _rom_dropdown(rows: Node, title: String, description: String, selected: Callable) -> Control:
	var dropdown = dropdown_scene.instantiate()
	dropdown.title = title
	dropdown.description = description
	dropdown.item_selected.connect(selected)
	rows.add_child(dropdown)
	return dropdown


func _game_dropdown(title: String, description: String, key: String) -> Control:
	var dropdown = dropdown_scene.instantiate()
	dropdown.title = title
	dropdown.description = description
	dropdown.set_meta("about", description)
	dropdown.visible = false
	dropdown.item_selected.connect(func(index: int) -> void: _on_game_choice(key, index))
	_rows.add_child(dropdown)
	return dropdown


func _build_button(buttons: Node) -> void:
	button = button_scene.instantiate()
	button.name = "RetroForgeButton"
	button.text = TITLE
	var show_page = state_updater_scene.instantiate()
	show_page.state_machine = settings_state_machine
	show_page.state = _state
	show_page.action = 3  # StateUpdater.ACTION.REPLACE, as the screen's own buttons
	show_page.on_signal = "focus_entered"
	button.add_child(show_page)
	var enter := FocusGroupSetter.new()
	enter.target = _focus_group
	enter.on_signal = "pressed"
	button.add_child(enter)

	var library_button := buttons.find_child("LibraryButton", false, false)
	buttons.add_child(button)
	if library_button:
		buttons.move_child(button, library_button.get_index() + 1)
	_recalculate(buttons)


## Show the button for RetroForge ROMs only, and load this game's saved choice.
func _on_game_settings_entered(_from: State) -> void:
	# Same lookup order as game_settings.gd, so the page always configures the titled game.
	var item = game_settings_state.get_meta("item") if game_settings_state.has_meta("item") \
		else game_settings_state.data.get("item")
	_item = item.get_launch_item(LIBRARY_ID) if item is LibraryItem else null
	_card = item if item is LibraryItem else null
	var steam_item = item.get_launch_item(STEAM_LIBRARY_ID) if item is LibraryItem else null
	# A game owned in more than one store: the rows are for the copy it starts from (Store).
	var active := StoreChoice.active(item, _ogui_settings) if item is LibraryItem else ""
	if active != "" and active != STEAM_LIBRARY_ID:
		steam_item = null
	_steam_app = int(steam_item.metadata.get("steam_app", 0)) if steam_item and steam_item.metadata else 0
	_steam_installed = _steam_app > 0 and steam_item.installed
	_steam_item = steam_item if _steam_app > 0 else null
	_game_title = item.name if item is LibraryItem else ""
	_store = ""
	_store_game = ""
	_store_item = null
	if item is LibraryItem and _steam_app <= 0:
		var order := STORE_LIBRARY_IDS.duplicate()
		if active in order:
			order.erase(active)
			order.push_front(active)
		for library_id in order:
			var store_item = item.get_launch_item(library_id)
			if store_item and store_item.installed:
				_store = library_id.trim_prefix("retroforge-")
				_store_game = store_item.provider_app_id
				_store_item = store_item
				break
	_fill_store_row()
	var show := _item != null or _steam_app > 0 or _store != "" or _store_row.visible
	for row in [_fast_cores, _screen, _art]:
		row.visible = _item != null
	_fill_game_rows()
	_fill_controller()  # after: _fill_game_rows hides the helper's rows until its answer
	_fill_gyro()  # after: it saves to the Controller row's section
	if button.visible != show:
		button.visible = show
		_recalculate(button.get_parent())
	if _item == null:
		_build_options("")  # no RetroForge game: no rows of the last one left behind
	else:
		# Filled on each visit: the default's label follows the emulator's current setting.
		# select() does not emit item_selected, so loading never saves.
		_fast_cores.clear()
		_fast_cores.add_item("Emulator default (%s)" % ("On" if roms.emulator_fast_cores(_item) else "Off"))
		_fast_cores.add_item("On")
		_fast_cores.add_item("Off")
		_fast_cores.select(CPUS_CHOICES.find(roms.get_cpus(_item)))
		_fill_screen()
		_art.disabled = not FileAccess.file_exists(SCRAPER_DEVID) or _scrape.running
		if not _scrape.running:
			_art.description = ART_DESCRIPTION if FileAccess.file_exists(SCRAPER_DEVID) else ScrapeRunner.failure_text(9, "")
		_build_options(roms.emulator_of(_item))


## The Steam or store game's own choices, from retroforge-steam-direct or `store <s> game` (about
## half a second, so off the UI thread); the rows stay hidden for anything else. A row shows only
## when it has a choice to make (a launch option when Steam offers more than one, a Proton when
## another one is installed, a graphics API when the game's engine has more than one).
func _fill_game_rows() -> void:
	var cmd := _rows_command()
	for row in [_build, _branch, _tool, _dxvk, _tso, _fex, _proton, _fixes, _online, _launch, _resolution, _driver, _api, _game_cpus]:
		row.visible = false
	if _item != null:
		_focus_group.current_focus = _fast_cores
	if cmd.is_empty() or not FileAccess.file_exists(cmd[0]):
		return
	var output: String = await _output_of(cmd[0], cmd.slice(1))
	var data = JSON.parse_string(output) if output != "" else null
	if cmd != _rows_command() or not data is Dictionary:
		return  # another game's page by now, or nothing to offer
	# select() does not emit item_selected, so loading never saves.
	if _steam_app > 0:
		_fill_steam(data)
	else:
		_fill_store(data)
	_fill_api(data)
	var tool: Dictionary = data.get("tool", {}) if data.get("tool") is Dictionary else {}
	if (str(tool.get("build", "")) == "linux" if _steam_app > 0 else data.get("linux", false) == true):
		_fill_fex(str((data.get("settings", {}) as Dictionary).get("fex", "default")), cmd)
	_fill_row(_game_cpus, "cpus", [["default", "Default (Off)"], ["on", "On"]],
		str((data.get("settings", {}) as Dictionary).get("cpus", "default")))
	_game_cpus.description = GAME_CPUS_ABOUT + (GAME_CPUS_STEAM if _steam_app > 0 else "")
	_game_cpus.visible = true
	_focus_group.current_focus = _store_row if _store_row.visible else _build if _build.visible else _tool if _tool.visible else _tso
	_focus_group.recalculate_focus()


## Controller, for a Steam or store game: the type saved in OGUI's settings for the launch item that
## runs it (the copy the Store row picks), the default (Xbox 360) when none. select() does not emit item_selected,
## so loading never saves.
func _fill_controller() -> void:
	var launch: LibraryLaunchItem = _steam_item if _steam_app > 0 else _store_item
	_controller.visible = launch != null
	_controller_section = PadTypes.section(launch.name) if launch else ""
	_controller_values.clear()
	_controller.clear()
	if not launch:
		return
	var saved := str(_ogui_settings.get_value(_controller_section, PadTypes.CONTROLLER_KEY, ""))
	for item in PadTypes.items(saved):
		_controller_values.append(item[0])
		_controller.add_item("Default (%s)" % item[1] if item[0] == "" else item[1])
	_controller.select(_controller_values.find(PadTypes.choice(saved)))
	# The helper's rows come later, or not at all: the focus must not wait on a hidden one.
	if not (_focus_group.current_focus is Control and (_focus_group.current_focus as Control).visible):
		_focus_group.current_focus = _controller


func _on_controller_selected(index: int) -> void:
	if _controller_section == "" or index < 0 or index >= _controller_values.size():
		return
	var value: String = _controller_values[index]
	if value == "":
		_ogui_settings.erase_section_key(_controller_section, PadTypes.CONTROLLER_KEY)
	else:
		_ogui_settings.set_value(_controller_section, PadTypes.CONTROLLER_KEY, value)
	logger.info("%s: controller %s" % [_controller_section, value if value != "" else "the default (Xbox 360)"])


## Gyro, for a Steam or store game on a pad with a gyro (gyro_aim.gd): its gyro aiming, saved in
## the Controller row's section. Gyro on offers the back buttons the pad has. The rows after Gyro show
## only while it is on. select() does not emit item_selected, so loading never saves.
func _fill_gyro() -> void:
	var capabilities := []
	for device in _input_plumber.get_composite_devices():
		capabilities.append_array(Array(device.capabilities))
	_gyro.visible = _controller_section != "" and GyroAim.has_gyro(capabilities)
	for row in [_gyro, _gyro_on, _gyro_speed, _gyro_invert]:
		row.clear()
	_gyro_on_values.clear()
	if not _gyro.visible:
		_show_gyro_rows()
		return
	var section := _controller_section
	var modes: Array = GyroAim.MODES.map(func(item: Array) -> String: return item[0])
	for item in GyroAim.MODES:
		_gyro.add_item("Default (Off)" if item[0] == "" else item[1])
	_gyro.select(maxi(0, modes.find(str(_ogui_settings.get_value(section, GyroAim.OUTPUT, "")))))
	for item in GyroAim.activation_items(GyroAim.back_buttons(capabilities)):
		_gyro_on_values.append(item[0])
		_gyro_on.add_item(item[1])
	var activation := GyroAim.activation_choice(str(_ogui_settings.get_value(section, GyroAim.ACTIVATION, "")),
		str(_ogui_settings.get_value(section, GyroAim.BUTTON, "")))
	_gyro_on.select(maxi(0, _gyro_on_values.find(activation)))
	var speeds: Array = GyroAim.SENSITIVITIES.map(func(item: Array) -> String: return item[0])
	for item in GyroAim.SENSITIVITIES:
		_gyro_speed.add_item("Default (%s)" % item[1] if item[0] == "" else item[1])
	_gyro_speed.select(maxi(0, speeds.find(str(_ogui_settings.get_value(section, GyroAim.SENSITIVITY, "")))))
	for item in GyroAim.INVERTS:
		_gyro_invert.add_item("Default (Off)" if item[2] == "Off" else item[2])
	_gyro_invert.select(GyroAim.invert_index(_ogui_settings.get_value(section, GyroAim.INVERT_X, false) == true,
		_ogui_settings.get_value(section, GyroAim.INVERT_Y, false) == true))
	_show_gyro_rows()


func _show_gyro_rows() -> void:
	var on: bool = _gyro.visible and _gyro.selected > 0
	for row in [_gyro_on, _gyro_speed, _gyro_invert]:
		row.visible = on
	_focus_group.recalculate_focus()


func _on_gyro_selected(index: int) -> void:
	if _controller_section == "" or index < 0 or index >= GyroAim.MODES.size():
		return
	GyroAim.save_value(_ogui_settings, _controller_section, GyroAim.OUTPUT, GyroAim.MODES[index][0])
	logger.info("%s: gyro %s" % [_controller_section, GyroAim.MODES[index][1]])
	_show_gyro_rows()


func _on_gyro_on_selected(index: int) -> void:
	if _controller_section == "" or index < 0 or index >= _gyro_on_values.size():
		return
	GyroAim.save_activation(_ogui_settings, _controller_section, _gyro_on_values[index])


func _on_gyro_speed_selected(index: int) -> void:
	if _controller_section == "" or index < 0 or index >= GyroAim.SENSITIVITIES.size():
		return
	GyroAim.save_value(_ogui_settings, _controller_section, GyroAim.SENSITIVITY, GyroAim.SENSITIVITIES[index][0])


func _on_gyro_invert_selected(index: int) -> void:
	if _controller_section == "" or index < 0 or index >= GyroAim.INVERTS.size():
		return
	GyroAim.save_value(_ogui_settings, _controller_section, GyroAim.INVERT_X, GyroAim.INVERTS[index][0])
	GyroAim.save_value(_ogui_settings, _controller_section, GyroAim.INVERT_Y, GyroAim.INVERTS[index][1])


## The Store row: one item per store the game is owned in, the one it starts from selected.
func _fill_store_row() -> void:
	_store_ids.clear()
	_store_row.clear()
	var copies: Array = StoreChoice.copies(_card) if _card != null else []
	_store_row.visible = copies.size() >= 2
	if not _store_row.visible:
		return
	var active := StoreChoice.active(_card, _ogui_settings)
	for launch in copies:
		_store_ids.append(launch._provider_id)
		_store_row.add_item(str(StoreChoice.LABELS.get(launch._provider_id, launch._provider_id))
			+ ("" if launch.installed else " (not installed)"))
	_store_row.select(_store_ids.find(active))
	if _item == null:
		_focus_group.current_focus = _store_row


func _on_store_selected(index: int) -> void:
	if _card == null or index < 0 or index >= _store_ids.size():
		return
	StoreChoice.choose(_card, str(_store_ids[index]), _ogui_settings)
	logger.info("%s: starts from %s" % [_card.name, _store_ids[index]])
	_on_game_settings_entered(null)  # that copy's rows


## The command that prints the game's choices: [program, args...], or [] for no Steam or store game.
func _rows_command() -> Array[String]:
	if _steam_app > 0:
		return [STEAM_DIRECT, "game", str(_steam_app)]
	if _store != "":
		return [STORE_TOOL, _store, "game", _store_game]
	return []


## row's items ([value, label] each), the one saved selected: a saved value the list no longer has
## (the display changed, a Proton was removed) stays offered, as `other`.
func _fill_row(row: Control, key: String, items: Array, mine: String, other: String = "") -> void:
	row.clear()
	var values := []
	var labels := []
	for entry in items:
		values.append(str(entry[0]))
		labels.append(str(entry[1]))
	if not mine in values:
		values.append(mine)
		labels.append(other if other != "" else mine)
	for label in labels:
		row.add_item(label)
	_values[key] = values
	_labels[key] = labels
	_picked[key] = values.find(mine)
	row.select(_picked[key])


## Default, then Settings > Display's sizes (WxH, one item per size).
func _resolution_items(default_label: String) -> Array:
	var items := [["default", default_label]]
	var keys := ["default"]
	for r in DisplaySettings.RESOLUTIONS.slice(1):
		var dims: Vector2i = _display.size_for(r[0])
		var key := "%dx%d" % [dims.x, dims.y]
		if dims.x > 0 and dims.y > 0 and not key in keys:  # no size while the screen's is unknown
			keys.append(key)
			items.append([key, "%s, %d x %d" % [r[1], dims.x, dims.y]])
	return items


## The game's Build in Steam (Linux or Windows: which tool runs it, steam_tool.py BUILD), shown when it
## has both; then its compatibility tool: Default, then the tools retroforge-steam-direct offers, only
## those of the build it runs (a tool of the other build would swap builds: the Build row's job). A tool
## the game was set to in Steam that is not among them stays offered.
func _fill_tool(data: Dictionary) -> void:
	var tool: Dictionary = data.get("tool", {}) if data.get("tool") is Dictionary else {}
	var build := str(tool.get("build", ""))
	var builds := []
	var steams := str(tool.get("default_build", ""))
	for b in tool.get("builds", []):
		builds.append([str(b), BUILD_ITEMS.get(str(b), str(b)) + (" (Steam's choice)" if str(b) == steams else "")])
	if builds.size() > 1 and build != "":
		_fill_row(_build, "build", builds, build, BUILD_ITEMS.get(build, build))
		_builds["build"] = _values["build"]
		_build.description = STEAM_BUILD_ABOUT
		_build.visible = true
	var branch := str(tool.get("branch", "public"))
	var branches := []
	for b in tool.get("branches", []):
		if b is Dictionary and str(b.get("name", "")) != "":
			var bname := str(b["name"])
			var about := str(b.get("description", ""))
			branches.append([bname, ("Public" if bname == "public" else bname) + (": " + about if about != "" else "")])
	if branches.size() > 1:
		_fill_row(_branch, "branch", branches, branch, branch)
		_builds["branch"] = _values["branch"]
		_branch.description = BRANCH_ABOUT
		_branch.visible = true
	var ours := func(b: String) -> bool: return build == "" or b == "" or b == build
	var items := []
	if ours.call(str(tool.get("default_build", ""))):
		items.append(["default", str(tool.get("default", "Default"))])
	for entry in tool.get("tools", []):
		if entry is Dictionary and ours.call(str(entry.get("build", ""))):
			items.append([str(entry.get("name", "")), str(entry.get("label", ""))])
	var mine := str(tool.get("choice", "default"))
	_fill_row(_tool, "tool", items, mine, str(tool.get("other", "")))
	var only_one: bool = items.size() == 1 and mine == "default" and build != "linux"
	_tool.description = TOOL_ABOUT + (" " + _one_proton() if only_one else "")
	_tool.visible = items.size() > 1 or mine != "default" or only_one
	_tool.disabled = only_one


## Why a Windows build has one Proton: a CPU without LSE atomics (ARMv8.0, the SM6115) runs only the
## ARMv8 build; otherwise only one is installed.
static func _one_proton() -> String:
	var cpu := FileAccess.get_file_as_string("/proc/cpuinfo")
	var features := ""
	for line in cpu.split("\n"):
		if line.begins_with("Features"):
			features = line
			break
	return ONE_PROTON_LSE if features != "" and not (" atomics" in features) else ONE_PROTON


func _fill_steam(data: Dictionary) -> void:
	_fill_tool(data)
	var tool: Dictionary = data.get("tool", {}) if data.get("tool") is Dictionary else {}
	_fill_dxvk(data, str(tool.get("build", "")) != "linux")
	var settings: Dictionary = data.get("settings", {})
	var entries: Array = data.get("launch", [])
	var hint := str(data.get("tso_hint", ""))
	_tso.set_meta("about", TSO_ABOUT + ("" if hint == "" else " Valve runs this game with it %s on the Steam Frame." % ("On" if hint == "1" else "Off")))
	_fill_row(_tso, "tso", [["default", "Default (On)"], ["on", "On"], ["off", "Off"]], str(settings.get("tso", "default")))
	var launches := [["default", "Default (the game's first)"]]
	for entry in entries:
		launches.append([str(entry.get("key", "")), str(entry.get("description", ""))])
	_fill_row(_launch, "launch", launches, str(settings.get("launch", "default")))
	var shown := _display.size_for(_display.stored_resolution())
	var mine := str(settings.get("resolution", "default"))
	_fill_row(_resolution, "resolution", _resolution_items("Default (Settings > Display, %d x %d)" % [shown.x, shown.y]),
		mine, mine.replace("x", " x "))
	_resolution.set_meta("about", "The size the game draws at; the display scales it to the panel. Default: Settings > Display > Game resolution.")
	for row in [_tso, _launch, _resolution]:
		row.description = str(row.get_meta("about"))
	_fill_row(_driver, "driver", [["default", "Default (x86 Mesa)"], ["native", "Native"], ["x86", "x86 Mesa"]], str(settings.get("driver", "default")))
	_tso.visible = true
	_driver.visible = data.get("x86", false) == true
	_launch.visible = entries.size() > 1
	_resolution.visible = (_values["resolution"] as Array).size() > 1


func _fill_store(data: Dictionary) -> void:
	var settings: Dictionary = data.get("settings", {})
	# Build: the installed one selected, whatever was chosen (a switch may have failed or be under way).
	var builds := []
	for b in data.get("builds", []):
		builds.append([str(b), BUILD_ITEMS.get(str(b), str(b))])
	var installed := str(data.get("build", "windows"))
	_fill_row(_build, "build", builds, installed, BUILD_ITEMS.get(installed, installed))
	_builds["build"] = _values["build"]
	_build.description = BUILD_ABOUT
	_build.visible = builds.size() > 1
	_fill_dxvk(data, data.get("linux", false) != true)
	_fill_row(_tso, "tso", [["default", "Default (On)"], ["on", "On"], ["off", "Off"]], str(settings.get("tso", "default")))
	_tso.description = STORE_TSO_ABOUT
	# Display names as Main menu > Apps > Proton shows them (proton_tool.gd): without " (RetroForge)".
	var default_name := str(data.get("default_proton", "")).trim_suffix(" (RetroForge)")
	var default_key := str(data.get("default_proton_key", ""))
	var mine := str(settings.get("proton", "default"))
	var protons := [["default", "Default (%s)" % default_name if default_name != "" else "Default"]]
	for p in data.get("protons", []):
		if p is Dictionary and (str(p.get("key", "")) != default_key or str(p.get("key", "")) == mine):
			protons.append([str(p.get("key", "")), str(p.get("name", "")).trim_suffix(" (RetroForge)")])
	_fill_row(_proton, "proton", protons, mine)
	_fill_row(_fixes, "protonfixes", [["default", "Default (On)"], ["off", "Off"]], str(settings.get("protonfixes", "default")))
	_fill_row(_online, "online", [["default", "Default (Offline)"], ["on", "Online"]], str(settings.get("online", "default")))
	var shown := _display.size_for(_display.stored_resolution())
	var size := str(settings.get("resolution", "default"))
	_fill_row(_resolution, "resolution", _resolution_items("Default (Settings > Display, %d x %d)" % [shown.x, shown.y]),
		size, size.replace("x", " x "))
	_resolution.description = STORE_RESOLUTION_ABOUT
	_tso.visible = true
	_fixes.visible = data.get("linux", false) != true  # a GOG Linux build has no Proton fixes
	var only_one: bool = (_values["proton"] as Array).size() == 1 and data.get("linux", false) != true
	_proton.description = PROTON_ABOUT + (" " + _one_proton() if only_one else "")
	_proton.visible = (_values["proton"] as Array).size() > 1 or only_one
	_proton.disabled = only_one
	_online.visible = data.get("online", false) == true
	_resolution.visible = (_values["resolution"] as Array).size() > 1


## FEX version for a Linux build: Default (the Settings > Games choice, named), then the branches
## retroforge-steam-fex offers (Stable, Beta, Bleeding edge, each with the day Valve built it). Filled
## after the other rows: its status can take a few seconds when it asks Steam for the branches.
func _fill_fex(mine: String, cmd: Array[String]) -> void:
	if not FileAccess.file_exists(FEX_TOOL):
		return
	var output: String = await _output_of(FEX_TOOL, ["status"] as Array[String])
	var now = JSON.parse_string(output) if output != "" else null
	if cmd != _rows_command() or not now is Dictionary:
		return
	var items := []
	var global := ""
	for b in now.get("branches", []):
		if b is Dictionary and str(b.get("name", "")) != "":
			items.append([str(b["name"]), str(b.get("label", b["name"]))])
			if str(b["name"]) == str(now.get("branch", "")):
				global = str(b.get("label", "")).get_slice(" (", 0)
	if items.is_empty():
		return
	items.push_front(["default", "Default (%s)" % global if global != "" else "Default"])
	_fill_row(_fex, "fex", items, mine)
	_fex.description = FEX_ABOUT
	_fex.visible = true


## DXVK-Sarek or upstream DXVK for a Windows build (steam_tool.dxvk_choices: both on every GPU, the Adreno
## 610/613 too since Mesa 0043); Default names the GPU's (upstream DXVK on every GPU since 2026-12-04).
## The row is hidden only where no choices come (a Linux build, an older backend).
func _fill_dxvk(data: Dictionary, windows: bool) -> void:
	var dxvk: Dictionary = data.get("dxvk", {}) if data.get("dxvk") is Dictionary else {}
	var choices: Array = dxvk.get("choices", [])
	var gpu_default := str(dxvk.get("default", "dxvk"))
	var items := [["default", "Default (%s)" % DXVK_LABELS.get(gpu_default, gpu_default)]]
	for c in choices:
		items.append([str(c), DXVK_LABELS.get(str(c), str(c))])
	var mine := str((data.get("settings", {}) as Dictionary).get("dxvk", "default"))
	_fill_row(_dxvk, "dxvk", items, mine, DXVK_LABELS.get(mine, mine))
	_dxvk.visible = windows and not choices.is_empty()


func _fill_api(data: Dictionary) -> void:
	var apis: Array = data.get("apis", [])
	var mine := str((data.get("settings", {}) as Dictionary).get("api", "default"))
	var items := [["default", "Default (the game's own)"]]
	for api in apis:
		items.append([str(api), API_LABELS.get(str(api), str(api))])
	_fill_row(_api, "api", items, mine, API_LABELS.get(mine, mine))
	_api.description = API_ABOUT + (API_STEAM if _steam_app > 0 else "")
	_api.visible = apis.size() > 1 or mine != "default"


## cmd's output when it exits 0, else "".
func _output_of(cmd_path: String, args: Array[String]) -> String:
	var cmd := Command.create(cmd_path, args)
	var code := -1
	if cmd.execute() == OK:
		code = await cmd.finished as int
	if code != 0:
		logger.warn("%s %s exited %d: %s" % [cmd_path, " ".join(PackedStringArray(args)), code, cmd.stderr])
	return cmd.stdout if code == 0 else ""


func _on_game_choice(key: String, index: int) -> void:
	var values: Array = _values.get(key, [])
	var base := _rows_command()
	if base.is_empty() or index < 0 or index >= values.size():
		return
	var question := _swap_question(key, index)
	if question != "":
		var dialog := get_tree().get_first_node_in_group("dialog") as Dialog
		var row: Control = _branch if key == "branch" else _build
		if dialog:
			dialog.open(row, question, "Switch", "Cancel")
			if not await dialog.choice_selected:
				row.select(int(_picked.get(key, 0)))
				return
		if base != _rows_command():
			return  # another game's page by now
	var args: Array[String] = base.slice(1)
	args.append_array(["set", key, str(values[index])])
	# The tool: the rows are greyed out while retroforge-steam-direct saves it, the one changing says so,
	# and a notification says when it is saved.
	var steam_tool := key == "tool"
	var changing: Control = _build if key == "build" else _tool
	if steam_tool:
		for row in [_build, _tool]:
			row.disabled = true
		changing.description = TOOL_CHANGING
	var cmd := Command.create(base[0], args)
	var code := -1
	if cmd.execute() == OK:
		code = await cmd.finished as int
	if steam_tool:
		for row in [_build, _tool]:
			row.disabled = false
		_tool.description = TOOL_ABOUT
		_build.description = STEAM_BUILD_ABOUT
	if code == 0:
		logger.info("%s: %s = %s" % [" ".join(PackedStringArray(base.slice(1))), key, values[index]])
		_picked[key] = index
		if steam_tool:
			var label := str((_labels.get(key, []) as Array)[index]) if index < (_labels.get(key, []) as Array).size() else str(values[index])
			var what := "its %s build" % BUILD_LABELS.get(str(values[index]), str(values[index])) if key == "build" else "with " + label
			notification_manager.show(Notification.new("%snow runs %s" % [_game_title + ": " if _game_title != "" else "", what]))
		if key == "build" and (_store != "" or _steam_installed):
			_install_build(str(values[index]))
		elif key == "branch" and _steam_installed:
			_install_build("", str(values[index]))
		elif key == "fex" and str(values[index]) != "default" and FileAccess.file_exists(FEX_TOOL):
			Spawn.run(FEX_TOOL, ["get", str(values[index])])  # ready before the game's next start
		elif key == "build" and base == _rows_command():
			_fill_game_rows()  # the Compatibility tool row now offers the other build's tools
		return
	logger.warn("%s set %s %s exited %d: %s" % [" ".join(PackedStringArray(base)), key, values[index], code, cmd.stderr])
	var text := "Could not save this game's " + key
	if steam_tool:
		text = "Could not set this game's " + ("build" if key == "build" else "compatibility tool")
	notification_manager.show(Notification.new(text))
	if base == _rows_command():
		_fill_game_rows()


## The are-you-sure for picking item index of the Build row, "" when it needs none: a change of an
## installed game's build (GOG: a download now; Steam: at the game's next start). Only the Build row
## swaps builds: the Compatibility tool row offers the tools of the build the game runs.
func _swap_question(key: String, index: int) -> String:
	var builds: Array = _builds.get(key, [])
	var was := int(_picked.get(key, -1))
	if not key in ["build", "branch"] or was < 0 or index >= builds.size() or was >= builds.size():
		return ""
	var from := str(builds[was])
	var to := str(builds[index])
	if from == "" or to == "" or from == to or (_steam_app > 0 and not _steam_installed):
		return ""
	if key == "branch":
		return "Switch %s to its %s branch?\nIt downloads now, in place of the %s branch." \
			% [_game_title if _game_title != "" else "this game", to, from]
	if _steam_app > 0:
		return "Switch %s to its %s build?\nIt downloads now, in place of the %s build. Steam Cloud keeps each build's saves." \
			% [_game_title if _game_title != "" else "this game", BUILD_LABELS.get(to, to), BUILD_LABELS.get(from, from)]
	var title := _store_item.name if _store_item else "this game"
	var saves := "the Linux build's stay on the device" if from == "linux" else "the Windows build's stay in its prefix and GOG's cloud"
	return "Switch %s to its %s build?\nIt downloads now; the %s build stays until it is in, then is removed. The two keep separate saves: %s." \
		% [title, BUILD_LABELS.get(to, to), BUILD_LABELS.get(from, from), saves]


## A GOG or Steam Build change, saved: the game installs again through OGUI's Install, which
## `store gog install` or `store steam install` carries out with the chosen build (its progress on the game's card, as any install). Once it is in,
## the page's rows follow the new build (a Windows build's Proton and Game fixes) if it still shows it.
func _install_build(build: String, branch := "") -> void:
	var item := _steam_item if _steam_app > 0 else _store_item
	var provider := library_manager.get_library_by_id(STEAM_LIBRARY_ID if _steam_app > 0 else "retroforge-" + _store)
	if not (provider and item):
		notification_manager.show(Notification.new("Could not start the download of the %s build" % BUILD_LABELS.get(build, build)))
		return
	var request := InstallManager.Request.new(provider, item)
	var game := _rows_command()
	request.completed.connect(func(_done: bool) -> void:
		if game == _rows_command():
			_fill_game_rows())
	install_manager.install(request)
	var what := "the %s branch" % branch if branch != "" else "the %s build" % BUILD_LABELS.get(build, build)
	notification_manager.show(Notification.new("Downloading %s: progress on the game's card" % what))


## The game's emulator options, after the fast-cores row. Removed from the tree before they are
## freed, so the FocusGroup never walks a dying row.
func _build_options(emulator: String) -> void:
	if _focus_group.current_focus in _option_rows:
		_focus_group.current_focus = _fast_cores
	for row in _option_rows:
		_rows.remove_child(row)
		row.queue_free()
	_option_rows.clear()
	if emulator != "":
		for option in EmuOptions.for_system(EmuOptions.options_for(emulator), str(_item.metadata["system"])):
			_add_option(emulator, option)
	_focus_group.recalculate_focus()


func _add_option(emulator: String, option: Dictionary) -> void:
	var dropdown = dropdown_scene.instantiate()
	dropdown.title = option["label"]
	dropdown.description = option["description"]
	_rows.add_child(dropdown)
	_option_rows.append(dropdown)
	dropdown.clear()  # dropdown.tscn ships one placeholder item, which would shift every index
	for text in EmuOptions.game_items(option, EmuOptions.emulator_choice(emulator, option)):
		dropdown.add_item(text)
	var system: String = _item.metadata["system"]
	var rom: String = _item.metadata["rom"]
	dropdown.select(EmuOptions.index_of(option, EmuOptions.game_choice(system, rom, option)))
	dropdown.item_selected.connect(_on_option_selected.bind(option, dropdown))


func _on_option_selected(index: int, option: Dictionary, dropdown: Control) -> void:
	var values := EmuOptions.values(option)
	if not _item:
		return
	if index < 0 or index >= values.size():
		logger.warn("%s: no choice at item %d" % [option["id"], index])
		return
	var system: String = _item.metadata["system"]
	var rom: String = _item.metadata["rom"]
	if EmuOptions.set_game_choice(system, rom, option, values[index]):
		logger.info("%s: %s = %s" % [_item.name, option["id"], values[index] if values[index] != "" else "(emulator default)"])
		return
	logger.warn("could not write " + LaunchArgs.game_conf_path(system, rom))
	dropdown.select(EmuOptions.index_of(option, EmuOptions.game_choice(system, rom, option)))  # what is saved


func _on_scrape_art() -> void:
	if not _item or _scrape.running:
		return
	if _scrape.start(["run", "--rom", str(_item.metadata["rom"]), "--all"]):
		_art.disabled = true
		_art.description = "Asking ScreenScraper..."


func _on_art_scraped(code: int, summary: Dictionary, error: String) -> void:
	_art.disabled = false
	_art.description = ART_DESCRIPTION
	var text := ScrapeRunner.failure_text(code, error) if code != 0 else \
		("New art saved." if int(summary.get("scraped", 0)) > 0 else "ScreenScraper does not know this game.")
	notification_manager.show(Notification.new(text))
	if code != 0:
		logger.warn("retroforge-scrape exited %d: %s" % [code, error])
	if int(summary.get("scraped", 0)) > 0:
		library_manager.load_library(LIBRARY_ID)


## Screen size: Default, then Settings > Display's sizes (WxH, one item per size); a saved size the
## list no longer has (the display changed) stays offered.
func _fill_screen() -> void:
	var mine := _game_value(LaunchArgs.SCREEN_KEY)
	_screen.clear()
	_screen_keys = [""]
	_screen.add_item("Default")
	for r in DisplaySettings.RESOLUTIONS.slice(1):
		var dims: Vector2i = _display.size_for(r[0])
		var key := "%dx%d" % [dims.x, dims.y]
		if dims.x > 0 and dims.y > 0 and not key in _screen_keys:  # no size while the screen's is unknown
			_screen_keys.append(key)
			_screen.add_item("%s, %d x %d" % [r[1], dims.x, dims.y])
	if mine != "" and not mine in _screen_keys:
		_screen_keys.append(mine)
		_screen.add_item(mine.replace("x", " x "))
	_screen.select(_screen_keys.find(mine))


func _game_value(key: String) -> String:
	return LaunchArgs.game_value(str(_item.metadata["system"]), str(_item.metadata["rom"]), key)


func _save_game_value(key: String, value: String, what: String) -> void:
	if not _item:
		return
	if LaunchArgs.set_game_value(str(_item.metadata["system"]), str(_item.metadata["rom"]), key, value):
		logger.info("%s: %s %s" % [_item.name, what, value if value != "" else "default"])
	else:
		logger.warn("could not write " + LaunchArgs.game_conf_path(str(_item.metadata["system"]), str(_item.metadata["rom"])))


func _on_screen_selected(index: int) -> void:
	if index >= 0 and index < _screen_keys.size():
		_save_game_value(LaunchArgs.SCREEN_KEY, _screen_keys[index], "screen size")


func _on_fast_cores_selected(index: int) -> void:
	if _item and index >= 0 and index < CPUS_CHOICES.size():
		roms.set_cpus(_item, CPUS_CHOICES[index])


func _on_section_changed(_from: State, to: State) -> void:
	if to == _state:
		_section_label.text = TITLE


func _recalculate(buttons: Node) -> void:
	var group := buttons.find_child("FocusGroup", false, false)
	if group:
		group.recalculate_focus()
