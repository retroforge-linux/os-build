extends RefCounted
## The plugin's one way to retroforge-powerd (org.retroforge.Power1 on the system bus): the daemon that owns
## the board's fan and LEDs, found through the hardware map (docs/hardware-map.md). The UI never
## touches sysfs for them, so it is the same on every board -- a board without LEDs reports
## LedCount 0 and the controls stay hidden.
##
## busctl, because OGUI has no generic D-Bus client. request_led() reads on a worker thread (the
## settings list shows Settings > Controllers each time the focus passes it, so a blocking read
## would stall the shell); writes run as a separate process so the UI never waits on them.

## get_led()'s answer to request_led(), on the main thread.
signal led_received(led: Dictionary)

const DEST := ["--system", "org.retroforge.Power", "/org/retroforge/Power", "org.retroforge.Power1"]
const Spawn := preload("spawn.gd")

var _reading := false
# Held while a read runs: the worker's Callable does not keep this object alive, and the page
# that owns it can be freed mid-call (plugin reload).
var _keepalive: RefCounted


## get_led() on a worker thread; the answer comes as led_received. One read at a time.
func request_led() -> void:
	if _reading:
		return
	_reading = true
	_keepalive = self
	WorkerThreadPool.add_task(_read_led)


# Worker thread.
func _read_led() -> void:
	_end_read.call_deferred(get_led())


func _end_read(led: Dictionary) -> void:
	_reading = false
	_keepalive = null
	led_received.emit(led)


## {count, enabled, color: [r, g, b], brightness}, or {} when powerd is not there.
func get_led() -> Dictionary:
	var out := []
	var args := ["--system", "get-property", "org.retroforge.Power", "/org/retroforge/Power", "org.retroforge.Power1",
		"LedCount", "LedEnabled", "LedColor", "LedBrightness"]
	if OS.execute("busctl", args, out, true) != 0 or out.is_empty():
		return {}
	return parse_led("".join(out))


## busctl prints one property per line: "u 10", "b true", "au 3 0 96 255", "u 64".
static func parse_led(text: String) -> Dictionary:
	var lines := text.strip_edges().split("\n")
	if lines.size() < 4:
		return {}
	var count := lines[0].split(" ")
	var enabled := lines[1].split(" ")
	var color := lines[2].split(" ")
	var brightness := lines[3].split(" ")
	if count.size() < 2 or enabled.size() < 2 or color.size() < 5 or brightness.size() < 2:
		return {}
	return {
		"count": int(count[1]),
		"enabled": enabled[1] == "true",
		"color": [int(color[2]), int(color[3]), int(color[4])],
		"brightness": int(brightness[1]),
	}


func set_led_enabled(on: bool) -> void:
	_write("LedEnabled", ["b", "true" if on else "false"])


func set_led_color(rgb: Array) -> void:
	_write("LedColor", ["au", "3", str(rgb[0]), str(rgb[1]), str(rgb[2])])


func set_led_brightness(level: int) -> void:
	_write("LedBrightness", ["u", str(clampi(level, 0, 255))])


func _write(prop: String, value: Array) -> void:
	var args := ["--system", "set-property", "org.retroforge.Power", "/org/retroforge/Power", "org.retroforge.Power1", prop]
	args.append_array(value)
	Spawn.run("busctl", args)
