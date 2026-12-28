extends RefCounted

## What a system's subfolders hold: games that ARE folders (marker, scan), and disc images kept in a
## folder of their own (discs), as ~/roms/dreamcast/Crazy Taxi (USA)/Crazy Taxi (USA).cue with its
## tracks. library_roms.gd SYSTEMS "subfolders" says which systems have the second kind. One level
## only. retroforge-scrape has the same rule (disc_files); keep the two in step.

## Games that are FOLDERS, not files: a PlayStation 3 disc dump is a folder holding
## PS3_GAME/USRDIR/EBOOT.BIN, and RPCS3 boots the folder itself. A system lists the files inside a
## game folder that make it one (library_roms.gd SYSTEMS "dirs"); any other subfolder of
## ~/roms/<system> is ignored. No OGUI types, so tests/test-plugin.sh runs it in a stock headless
## Godot.


## The first marker file present in a folder (its full path), or "" when the folder is no game.
static func marker(dir_path: String, markers: Array) -> String:
	for m in markers:
		var path := dir_path.path_join(str(m))
		if FileAccess.file_exists(path):
			return path
	return ""


## The game folders of a system folder (full paths), sorted. Hidden folders are skipped.
static func scan(system_path: String, markers: Array) -> PackedStringArray:
	var found := PackedStringArray()
	if markers.is_empty():
		return found
	var dir := DirAccess.open(system_path)
	if not dir:
		return found
	for sub in dir.get_directories():
		var path := system_path.path_join(sub)
		if marker(path, markers) != "":
			found.append(path)
	found.sort()
	return found


## Files that only say where a disc's data is, and the data files they come with: Game.ccd is the
## game, not the Game.img beside it.
const SHEETS := ["ccd", "cue", "gdi", "mds"]
const SHEET_DATA := ["bin", "img", "iso", "mdf"]


## A disc file named after nothing: "disc.gdi", "Disc 2.cue", "game.iso" (GameCube loaders' layout).
const GENERIC := "(?i)^(game|disc|disk|cd|image|track)[ _-]?[0-9]*$"


## What to call a disc in a subfolder: its file name, or the folder's when the file's says nothing
## (GENERIC, or the game id the folder has in brackets: "Title [RMCE01]/RMCE01.wbfs"). Not alone in
## the folder, it keeps both: "Title (disc2)".
static func disc_name(folder: String, file: String, alone: bool) -> String:
	var stem := file.get_basename()
	if not RegEx.create_from_string(GENERIC).search(stem) and not ("[%s]" % stem).to_lower() in folder.to_lower():
		return stem
	return folder if alone else "%s (%s)" % [folder, stem]


## The entries of an .m3u playlist (comments and blank lines skipped).
static func m3u_lines(path: String) -> PackedStringArray:
	var entries := PackedStringArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if not f:
		return entries
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line != "" and not line.begins_with("#"):
			entries.append(line)
	return entries


## The discs in the subfolders of a system folder: [{"path": file, "name": disc_name}], sorted. A
## playlist in the system folder itself ("FF7.m3u" listing "FF7/Disc 1.cue") hides those it lists.
static func scan_discs(system_path: String, exts: Array) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var dir := DirAccess.open(system_path)
	if not dir:
		return found
	var listed := {}
	if "m3u" in exts:
		for file in dir.get_files():
			if file.get_extension().to_lower() == "m3u":
				for entry in m3u_lines(system_path.path_join(file)):
					listed[_entry_path(system_path, entry)] = true
	var subs := dir.get_directories()
	subs.sort()
	for sub in subs:
		var folder := system_path.path_join(sub)
		var files := discs(folder, exts)
		for file in files:
			var path := folder.path_join(file)
			if not path.simplify_path().to_lower() in listed:
				found.append({"path": path, "name": disc_name(sub, file, files.size() == 1)})
	return found


## Where a playlist's entry is (lower-cased): relative to the playlist's folder, or absolute.
static func _entry_path(folder: String, entry: String) -> String:
	var path := entry.replace("\\", "/")
	return (path if path.is_absolute_path() else folder.path_join(path)).simplify_path().to_lower()


## The games among the files of one folder (names, sorted): the system's extensions, less the members
## of an .m3u playlist there and the data a sheet of the same name describes.
static func discs(folder: String, exts: Array) -> PackedStringArray:
	var games := PackedStringArray()
	var skip := {}
	for file in DirAccess.get_files_at(folder):
		var ext := file.get_extension().to_lower()
		if ext in SHEETS:
			for data in SHEET_DATA:
				skip[(file.get_basename() + "." + data).to_lower()] = true
		if not ext in exts:
			continue
		games.append(file)
		if ext == "m3u":
			for entry in m3u_lines(folder.path_join(file)):
				skip[entry.replace("\\", "/").get_file().to_lower()] = true
	var kept := PackedStringArray()
	for file in games:
		if not file.to_lower() in skip:
			kept.append(file)
	kept.sort()
	return kept
