extends RefCounted
## Apps > <emulator> > Delete (plan emulator-cleanup D2): the steps of its dialog and the texts. The
## page first asks `retroforge-emu remove <id> --everything --dry-run` what the emulator left in the
## home (its definition's footprint, the emu_footprint module), then asks one question at a time --
## OGUI's Dialog has two buttons:
##
##   1. Delete <name>?                                              Delete / Cancel   -> remove <id>
##   2. Also remove its settings and caches (120 MB)?               Remove / Keep     -> --clean
##   3. Also remove what it keeps in its own folders (340 MB)?      Remove / Keep     -> --everything
##      naming those folders: save states, firmware, an emulated drive the player would miss.
##
## A step is asked only when the dry run found files of that kind (an emptied folder or a login link
## holds none). Saves and states in ~/saves and ~/states are never removed, at any step. A dry run
## that fails (an old tool, a definition without a footprint) leaves step 1 alone, as Delete always was.

const CLEAN_KINDS := ["retroforge", "settings", "cache", "links"]
const DATA_KIND := "data"
const KEPT_TEXT := "Saves and states in ~/saves and ~/states are kept."


## The dry run's JSON (stdout) -> {"clean_bytes", "clean_files", "data_bytes", "data_files",
## "data_paths": [<path under ~>, ...]}; {} for anything that is not a dry run's answer.
static func summarize(dry_run_json: String) -> Dictionary:
	var r = JSON.parse_string(dry_run_json) if dry_run_json != "" else null
	if not (r is Dictionary and r.get("entries") is Array):
		return {}
	var out := {"clean_bytes": 0, "clean_files": 0, "data_bytes": 0, "data_files": 0, "data_paths": []}
	for e in r["entries"]:
		if not (e is Dictionary and e.get("kind") is String):
			continue
		var bytes := int(e.get("bytes", 0)) if (e.get("bytes") is float or e.get("bytes") is int) else 0
		var files := int(e.get("files", 0)) if (e.get("files") is float or e.get("files") is int) else 0
		if e["kind"] == DATA_KIND:
			out["data_bytes"] += bytes
			out["data_files"] += files
			if files > 0 and e.get("path") is String:
				out["data_paths"].append(e["path"])
		elif e["kind"] in CLEAN_KINDS:
			out["clean_bytes"] += bytes
			out["clean_files"] += files
	return out


## The dialog's steps, in order: [{"text", "confirm", "cancel", "level"}]. Confirming a step moves the
## removal to its level and goes on to the next; cancelling step 1 deletes nothing, a later one stops
## at the level reached.
static func steps(name_text: String, summary: Dictionary) -> Array:
	var out := [{"text": "Delete %s?\n%s" % [name_text, KEPT_TEXT], "confirm": "Delete", "cancel": "Cancel",
			"level": "download"}]
	if int(summary.get("clean_files", 0)) <= 0:
		return out
	out.append({"text": "Also remove %s's settings and caches (%s)?\nThe next download starts from RetroForge's settings. %s"
			% [name_text, size_text(int(summary["clean_bytes"])), KEPT_TEXT],
			"confirm": "Remove", "cancel": "Keep", "level": "clean"})
	if int(summary.get("data_files", 0)) <= 0:
		return out
	var folders := PackedStringArray()
	for p in summary.get("data_paths", []):
		folders.append("~/" + str(p))
	out.append({"text": ("Also remove what %s keeps in its own folders (%s)?\n%s\nSave states, firmware or an emulated "
			+ "drive there are lost for good. %s") % [name_text, size_text(int(summary["data_bytes"])),
			"\n".join(folders), KEPT_TEXT],
			"confirm": "Remove", "cancel": "Keep", "level": "everything"})
	return out


## retroforge-emu's arguments for a level.
static func remove_args(id: String, level: String) -> PackedStringArray:
	var args := PackedStringArray(["remove", id])
	if level != "download":
		args.append("--" + level)
	return args


## What the player reads once retroforge-emu is done (exit 5: some paths could not be removed).
static func result_text(name_text: String, level: String, code: int) -> String:
	if code != 0 and level == "download":
		return name_text + " could not be deleted"
	if code != 0:
		return name_text + " is deleted, but some of its files could not be removed"
	match level:
		"clean":
			return name_text + " and its settings are deleted"
		"everything":
			return name_text + " and everything it kept are deleted"
	return name_text + " deleted"


## 1 decimal under 10 of a unit, whole numbers above; 1024-based, as the Apps page's sizes.
static func size_text(bytes: int) -> String:
	var units := ["KB", "MB", "GB"]
	var v := float(maxi(bytes, 0)) / 1024.0
	var i := 0
	while v >= 1024.0 and i < units.size() - 1:
		v /= 1024.0
		i += 1
	if v < 1.0:
		return "less than 1 KB" if i == 0 else "1 %s" % units[i]
	return ("%.1f %s" if v < 10.0 else "%d %s") % [v, units[i]]
