extends RefCounted
## The player's XDG base directories, as RetroForge's own tools resolve them: the variable when it is
## set, else its default under $HOME (the runtime directory: /tmp). Every script that keeps a file
## there asks here, instead of each repeating the lookup.


static func config_home() -> String:
	return _dir("XDG_CONFIG_HOME", ".config")


static func data_home() -> String:
	return _dir("XDG_DATA_HOME", ".local/share")


static func state_home() -> String:
	return _dir("XDG_STATE_HOME", ".local/state")


static func cache_home() -> String:
	return _dir("XDG_CACHE_HOME", ".cache")


static func runtime_dir() -> String:
	var run := OS.get_environment("XDG_RUNTIME_DIR")
	return run if run != "" else "/tmp"


static func _dir(variable: String, under_home: String) -> String:
	var dir := OS.get_environment(variable)
	return dir if dir != "" else OS.get_environment("HOME").path_join(under_home)
