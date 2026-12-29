extends RefCounted
## Which store a game owned in more than one (Steam, GOG, Epic) launches from. OGUI keeps such
## copies on one card, by name, so per-game fixes (umu-protonfixes, winetricks) follow the game
## whatever store it came from; its Play and ogui://run start the card's "provider" (OGUI's
## game.<name> setting), else the first store that listed it. Here: the store that installed it
## first, until the player picks one in Game settings > Graphics & compatibility > Store (user, 2026-12-04).
## Xbox Cloud tiles never join such a card (library_store.gd names a clashing one "... (Cloud)").

const LIBRARIES := ["retroforge-steam", "retroforge-gog", "retroforge-epic"]
const LABELS := {"retroforge-steam": "Steam", "retroforge-gog": "GOG", "retroforge-epic": "Epic Games"}
const PINNED := "retroforge_store_pinned"  # the player picked the store: it stands
const FIRST := "retroforge_store_first"  # the store whose copy was installed first


static func section(item: LibraryItem) -> String:
	return "game.%s" % item.name.to_lower()


## The game's copies in Steam, GOG and Epic, in the card's order.
static func copies(item: LibraryItem) -> Array[LibraryLaunchItem]:
	var out: Array[LibraryLaunchItem] = []
	for launch in item.launch_items:
		if launch != null and launch._provider_id in LIBRARIES:
			out.append(launch)
	return out


## The store library the card launches from: its provider when that is one of its copies, else
## the first copy.
static func active(item: LibraryItem, settings: SettingsManager) -> String:
	var mine := copies(item)
	if mine.is_empty():
		return ""
	var provider := str(settings.get_value(section(item), "provider", ""))
	for launch in mine:
		if launch._provider_id == provider:
			return provider
	return mine[0]._provider_id


## The first-installed rule for one card: once a copy is installed, the card launches the store
## that installed it first (kept in FIRST, so a later install elsewhere does not take over); a
## FIRST copy that is gone or uninstalled gives way to an installed one. Not while PINNED.
static func apply(item: LibraryItem, settings: SettingsManager) -> void:
	var mine := copies(item)
	if mine.size() < 2:
		return
	var key := section(item)
	if settings.get_value(key, PINNED, false):
		return
	var installed: Array[String] = []
	for launch in mine:
		if launch.installed:
			installed.append(launch._provider_id)
	var first := str(settings.get_value(key, FIRST, ""))
	if not first in installed:
		if installed.is_empty():
			return
		var provider := str(settings.get_value(key, "provider", ""))
		first = provider if provider in installed else installed[0]
		settings.set_value(key, FIRST, first)
	if str(settings.get_value(key, "provider", "")) != first:
		settings.set_value(key, "provider", first)


static func apply_all(library_manager: LibraryManager, settings: SettingsManager) -> void:
	for item in library_manager.get_library_items([]):
		apply(item, settings)


## The player's pick (the Store row): it stands from now on.
static func choose(item: LibraryItem, library_id: String, settings: SettingsManager) -> void:
	var key := section(item)
	settings.set_value(key, "provider", library_id)
	settings.set_value(key, PINNED, true)
