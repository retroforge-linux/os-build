extends Library
## Play Together's tiles (.claude/plans/play-together.plan.md, D5): one per host this device joined
## (`playtogether join hosts`). A tile streams that host's whole session: `playtogether join stream
## <host id>` runs Moonlight on the iris decoder, fullscreen. Launched like any game, so the stream
## gets gamescope's focus and the in-game menu; its own way out is Moonlight's Start+Select+L1+R1.
## Keyed by the host's id, never its name or address: those are the host owner's and change.

const Cli := preload("playtogether_cli.gd")
const LIBRARY := "retroforge-playtogether"
const TAG := "playtogether"

var cli := Cli.new()


# Set in _ready, not _init: overriding _init skips Library._init, which registers the library.
func _ready() -> void:
	library_id = LIBRARY
	store_id = "retroforge"
	logger = Log.get_logger("RetroForgePlayTogether", Log.LEVEL.INFO)


func get_library_launch_items() -> Array[LibraryLaunchItem]:
	var items: Array[LibraryLaunchItem] = []
	if not cli.available():
		return items
	var answer = await cli.call_tool(["join", "hosts"])
	# An unreadable list is not an empty one: the tiles stay as they were.
	if not answer is Dictionary or answer.get("problem") != null:
		logger.warn("Play Together hosts not listed: the tiles stay as they were")
		return items
	for host in answer.get("hosts", []):
		if host is Dictionary and str(host.get("uuid", "")) != "":
			items.append(launch_item(cli.tool, host))
	_drop_stale(items)
	logger.info("Play Together: %d host(s)" % items.size())
	return items


static func launch_item(tool_path: String, host: Dictionary) -> LibraryLaunchItem:
	var item := LibraryLaunchItem.new()
	var label := str(host.get("name", ""))
	item.name = label if label != "" else "Host at %s" % str(host.get("address", ""))
	item.provider_app_id = str(host["uuid"])
	item.command = tool_path
	item.args = PackedStringArray(["join", "stream", str(host["uuid"])])
	item.tags = PackedStringArray(["retroforge", TAG])
	item.categories = PackedStringArray(["game"])
	item.installed = true
	item.metadata = {"host": host}
	return item


## OGUI's load_library only ever adds: remove the tiles of hosts that were forgotten or renamed.
func _drop_stale(items: Array[LibraryLaunchItem]) -> void:
	var wanted := {}
	for item in items:
		wanted[item.name] = item.provider_app_id
	for app in library_manager.get_library_items([]):
		var launch := app.get_launch_item(library_id)
		if launch and wanted.get(app.name, "") != launch.provider_app_id:
			logger.info("Play Together host gone: %s" % app.name)
			library_manager.remove_library_launch_item(library_id, app.name)
