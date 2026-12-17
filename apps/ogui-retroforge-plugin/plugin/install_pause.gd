extends RefCounted
## Paused downloads (user, 2026-12-09: "Can we add a pause install button?"), shared by the store
## libraries (library_store.gd, library_steam.gd: pause_install), Main menu > Downloads (its Paused
## section, Resume) and the game page (OGUI patch 0095: Pause / Resume on its button).
##
## A pause stops the download the way Cancel does (the store helper's run gets TERM) and remembers the
## game. What it downloaded stays on disk: steamcli keeps a resume record, gogdl its .gogdl-resume,
## legendary its resume file, so the next install or update of the game goes on from there. Resume is
## that install or update, queued again, shown from the percent it was paused at until the store's tool
## says how far it is. A game leaves the list when its install or update starts again (from Resume, its
## card's Install or an update), or when the player drops it (Downloads, X: a paused Steam or GOG install
## is deleted, `store <s> discard`; an update or an Epic install only leaves the list). The background
## update (store update) leaves the paused games alone.
##
## Kept in <state>/retroforge/downloads-paused.json: [{library, id, name, update, percent, at}], newest
## first. Static, so every script that preloads this shares one list, read from the file once.

const FILE := "downloads-paused.json"

## Test seam: the file (else <state>/retroforge/FILE).
static var path := ""
static var _entries: Array = []
static var _loaded := false


static func _file() -> String:
	if path != "":
		return path
	var state := OS.get_environment("XDG_STATE_HOME")
	if state == "":
		state = OS.get_environment("HOME").path_join(".local/state")
	return state.path_join("retroforge").path_join(FILE)


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	_entries.clear()
	var file := _file()
	if not FileAccess.file_exists(file):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not data is Array:
		return
	for e in data:
		if e is Dictionary and str(e.get("library", "")) != "" and str(e.get("id", "")) != "":
			_entries.append({"library": str(e["library"]), "id": str(e["id"]), "name": str(e.get("name", "")),
				"update": bool(e.get("update", false)), "percent": int(e.get("percent", 0)), "at": int(e.get("at", 0))})


static func _save() -> void:
	var file := _file()
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	var f := FileAccess.open(file + ".part", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_entries))
	f.close()
	DirAccess.rename_absolute(file + ".part", file)


## The paused games, newest first (copies).
static func entries() -> Array:
	_load()
	return _entries.duplicate(true)


static func has(library: String, id: String) -> bool:
	_load()
	for e in _entries:
		if e["library"] == library and e["id"] == id:
			return true
	return false


## Remember a pause: the game, whether it was an update, and how far it had got.
static func add(library: String, id: String, game: String, update: bool, percent: int) -> void:
	_load()
	_drop(library, id)
	_entries.push_front({"library": library, "id": id, "name": game, "update": update, "percent": percent,
		"at": int(Time.get_unix_time_from_system())})
	_save()


## How far it had got when paused (0..100), -1 when it is not paused.
static func percent_of(library: String, id: String) -> int:
	_load()
	for e in _entries:
		if e["library"] == library and e["id"] == id:
			return e["percent"]
	return -1


## Forget it (its download started again, or the player dropped it): true when it was there.
static func remove(library: String, id: String) -> bool:
	_load()
	if not _drop(library, id):
		return false
	_save()
	return true


static func _drop(library: String, id: String) -> bool:
	for i in _entries.size():
		if _entries[i]["library"] == library and _entries[i]["id"] == id:
			_entries.remove_at(i)
			return true
	return false


## Test seam: read the file again at the next call.
static func reread() -> void:
	_loaded = false
