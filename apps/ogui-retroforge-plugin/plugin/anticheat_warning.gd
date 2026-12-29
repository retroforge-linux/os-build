extends "cloud_conflict.gd"
## Warns before a Steam game with an anti-cheat starts for the first time (user, 2026-12-29: warn, once per
## game). Its Steam calls are answered by steamcli's library, not Valve's Steam client; an anti-cheat could
## take that for cheating and get the player's Steam account banned. retroforge-steam-direct (ANTI-CHEAT)
## finds the anti-cheat before the game starts, writes $XDG_RUNTIME_DIR/retroforge/anticheat-warning.json
## ({token, pid, appid, name, anticheat: [names]}) and waits for anticheat-warning.answer ({token, choice:
## "start" | "stop"}). It keeps a "start", and starts nothing on "stop" or with no answer.
##
## The same popup over the launching game as the Steam Cloud save question's (cloud_conflict.gd). "Don't
## start" is the focused button and what B answers: a ban cannot be undone.


func _file() -> String:
	return "anticheat-warning"


## "BattlEye", "Easy Anti-Cheat and BattlEye", "A, B and C".
static func listed(names: Array) -> String:
	if names.size() < 2:
		return str(names[0]) if names else "an anti-cheat"
	return "%s and %s" % [", ".join(PackedStringArray(names.slice(0, -1))), names[-1]]


func _words(req: Dictionary) -> Array:
	var names = req.get("anticheat", [])
	return ["%s uses %s.\n\nThis device runs it without Valve's Steam client. The anti-cheat could take that for cheating and ban your Steam account." % [
		str(req.get("name", "This game")), listed(names if names is Array else [])], "Don't start", "Start anyway", true]


func _reply(confirmed: bool) -> Dictionary:
	return {"choice": "stop" if confirmed else "start"}


func _answered(req: Dictionary, confirmed: bool) -> void:
	logger.info("%s: %s" % [req.get("name", ""), "not started, for its anti-cheat" if confirmed else "started with its anti-cheat"])
