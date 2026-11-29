extends RefCounted
## Runs /usr/lib/retroforge/playtogether (Play Together's CLI, .claude/plans/play-together.plan.md)
## for the page and the library: one call, its JSON answer. The long one, `join pair`, streams and is
## playtogether_pair.gd's.

const TOOL := "/usr/lib/retroforge/playtogether"
## Starting or stopping the host waits for systemd (credentials before, sessions ending after), and a
## guest's Disconnect waits for Sunshine to end the session; a search browses for 4 s then resolves.
const TIMEOUT := 40.0

var tool := TOOL  # test seam
var logger := Log.get_logger("RetroForgePlayTogether", Log.LEVEL.INFO)


func available() -> bool:
	return FileAccess.file_exists(tool)


## The CLI's JSON object, or null when it did not run or did not answer with one (logged).
func call_tool(args: Array) -> Variant:
	var argv: Array[String] = []
	argv.assign(args)
	var cmd := Command.create(tool, argv)
	cmd.timeout = TIMEOUT
	var code := -1
	if cmd.execute() == OK:
		code = await cmd.finished as int
	var parsed = JSON.parse_string(cmd.stdout.strip_edges()) if code == 0 else null
	if not parsed is Dictionary:
		logger.warn("playtogether %s exited %d: %s" % [" ".join(argv), code, cmd.stderr.strip_edges().right(300)])
		return null
	return parsed
