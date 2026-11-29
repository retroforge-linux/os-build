extends RefCounted
## Stick and trigger calibration arithmetic for Settings > Controllers (docs/gamepad-calibration.md).
##
## Ranges are the kernel helper's (patch 0742), in the pad's raw units: a stick axis is
## [min, center, max, deadzone], a trigger [rest, full, deadzone] with `full` on either side of
## `rest`. map_stick()/map_trigger() are the kernel's joypad_cal_apply(), so the wizard's live test,
## drawn from calibration/raw, shows exactly what the pad reports once the candidate is written.
## No OGUI types: tested on a stock Godot (tests/test-plugin.sh).

const STICKS := ["left_x", "left_y", "right_x", "right_y"]
const TRIGGERS := ["left_trigger", "right_trigger"]
## Same bound as retroforge_gamepad.VALUE_LIMIT: the kernel's int maths cannot overflow inside it.
const VALUE_LIMIT := 1 << 30
## The deadzone slider's range, in percent of an axis' shorter side.
const DEADZONE_MAX_PCT := 15
## A recorded edge is pulled in by this much, so a stick reaches full output without being
## forced against its gate.
const EDGE_PULL := 0.97
## A side (or trigger pull) shorter than this share of the current range was not really moved.
const MIN_TRAVEL := 0.5
## The suggested deadzone covers this many times the rest noise.
const NOISE_MARGIN := 2.0


static func is_trigger(axis: String) -> bool:
	return axis in TRIGGERS


## The axis values from calibration/raw's text, in `axes` order; {} when they do not match up.
static func parse_raw(text: String, axes: Array) -> Dictionary:
	var parts := text.strip_edges().split(" ", false)
	if parts.size() != axes.size():
		return {}
	var values := {}
	for i in axes.size():
		if not parts[i].is_valid_int():
			return {}
		values[axes[i]] = parts[i].to_int()
	return values


## Whether the kernel accepts `values` for `axis` (joypad_cal_valid()).
static func valid(axis: String, values: Array) -> bool:
	var want := 3 if is_trigger(axis) else 4
	if values.size() != want:
		return false
	for v in values:
		if typeof(v) != TYPE_INT or absi(v) > VALUE_LIMIT:
			return false
	var deadzone: int = values[-1]
	if deadzone < 0:
		return false
	if is_trigger(axis):
		return values[0] != values[1] and deadzone < absi(values[1] - values[0])
	return values[0] < values[1] and values[1] < values[2] and deadzone < _shorter_side(values)


static func _shorter_side(r: Array) -> int:
	return mini(r[1] - r[0], r[2] - r[1])


static func _scale(travel: int, deadzone: int, span: int) -> float:
	if travel <= deadzone:
		return 0.0
	if travel >= span:
		return 1.0
	return float(travel - deadzone) / float(span - deadzone)


## A stick axis' output for `raw`, -1..1 (the kernel's -32767..32767).
static func map_stick(r: Array, raw: int) -> float:
	var d: int = raw - r[1]
	if d < 0:
		return -_scale(-d, r[3], r[1] - r[0])
	return _scale(d, r[3], r[2] - r[1])


## A trigger's output for `raw`, 0..1 (the kernel's 0..32767).
static func map_trigger(r: Array, raw: int) -> float:
	var d: int = raw - r[0] if r[1] > r[0] else r[0] - raw
	return _scale(d, r[2], absi(r[1] - r[0]))


## The deadzone as the slider shows it: percent of the shorter side (of the trigger's pull).
static func deadzone_pct(axis: String, r: Array) -> int:
	var side := absi(r[1] - r[0]) if is_trigger(axis) else _shorter_side(r)
	return roundi(100.0 * r[-1] / side) if side > 0 else 0


## `r` with its deadzone set to `pct` percent of the shorter side, kept valid.
static func with_deadzone_pct(axis: String, r: Array, pct: int) -> Array:
	var side := absi(r[1] - r[0]) if is_trigger(axis) else _shorter_side(r)
	var out := r.duplicate()
	out[-1] = clampi(roundi(side * clampi(pct, 0, DEADZONE_MAX_PCT) / 100.0), 0, maxi(side - 1, 0))
	return out


## The suggested deadzone: the current one, or more when the rest noise needs it.
static func _deadzone(current: int, noise: int, side: int) -> int:
	return clampi(maxi(current, ceili(noise * NOISE_MARGIN)), 0, int(side * DEADZONE_MAX_PCT / 100.0))


## A stick axis from the wizard: the averaged rest, the rest noise (largest distance from that
## rest while released) and the extremes reached; `current` is the range in use, for the
## deadzone and the travel check. [] when a side was not moved far enough.
static func stick_candidate(center: int, noise: int, lo: int, hi: int, current: Array) -> Array:
	var low_side := center - lo
	var high_side := hi - center
	if low_side < (current[1] - current[0]) * MIN_TRAVEL or high_side < (current[2] - current[1]) * MIN_TRAVEL:
		return []
	var r := [center - int(low_side * EDGE_PULL), center, center + int(high_side * EDGE_PULL), 0]
	r[3] = _deadzone(current[3], noise, _shorter_side(r))
	return r if valid("left_x", r) else []


## A trigger from the wizard: the averaged rest, its noise and the furthest raw reached in the
## direction of `current`'s full press. [] when it was not pulled far enough.
static func trigger_candidate(rest: int, noise: int, extreme: int, current: Array) -> Array:
	var direction := 1 if current[1] > current[0] else -1
	var pull := (extreme - rest) * direction
	if pull < absi(current[1] - current[0]) * MIN_TRAVEL:
		return []
	var r := [rest, rest + direction * int(pull * EDGE_PULL), 0]
	r[2] = _deadzone(current[2], noise, absi(r[1] - r[0]))
	return r if valid("left_trigger", r) else []
