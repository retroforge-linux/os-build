extends RefCounted
## ~/.config/retroforge/display.conf: the display choices retroforge-session reads as it starts
## gamescope and the shell. KEY=value lines; the last line of a key counts.


static func path() -> String:
	return OS.get_environment("HOME").path_join(".config/retroforge/display.conf")


## The key's value, or "" without one.
static func read(key: String) -> String:
	var value := ""
	if FileAccess.file_exists(path()):
		for line in FileAccess.get_file_as_string(path()).split("\n", false):
			if line.begins_with(key + "="):
				value = line.trim_prefix(key + "=").strip_edges()
	return value


## Stores the key's value, keeping the file's other lines.
static func write(key: String, value: String) -> Error:
	var lines := PackedStringArray()
	if FileAccess.file_exists(path()):
		for line in FileAccess.get_file_as_string(path()).split("\n", false):
			if not line.begins_with(key + "="):
				lines.append(line)
	lines.append("%s=%s" % [key, value])
	DirAccess.make_dir_recursive_absolute(path().get_base_dir())
	var f := FileAccess.open(path(), FileAccess.WRITE)
	if not f:
		return FileAccess.get_open_error()
	f.store_string("\n".join(lines) + "\n")
	return OK
