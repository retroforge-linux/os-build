extends "rom_watch.gd"

## Automatic rescan of the installed Steam games: rom_watch.gd's rules (a change counts once two
## polls in a row agree, never while a game runs), over Steam's app manifests (steamcli writes them)
## instead of ~/roms. No OGUI types, as rom_watch.gd.

const SteamApps := preload("steam_apps.gd")

var steam_root: String


## Returns self: SteamWatch.new().watch_steam(root).
func watch_steam(root: String) -> RefCounted:
	steam_root = root
	return self


func snapshot() -> PackedStringArray:
	return SteamApps.snapshot(steam_root)
