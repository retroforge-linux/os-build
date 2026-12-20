extends RefCounted
## InputPlumber's virtual pad, as the plugin needs to know it: which joypad Godot sees is it (the
## on-screen keyboard's vibration, osk_haptics.gd), and which pad a Steam or store game gets (Game
## settings > Controller, game_settings_page.gd). Every board presents a DualSense Edge (InputPlumber
## target ds5-edge) since 2026-12-17, which emulators keep. A Steam or store game gets the Xbox 360 pad
## (xb360) while it runs, unless set to DualSense (OGUI patches 0099, 0100): since 2026-12-20, when
## the Edge gave XInput-only, older-SDL and Rewired games no input. No OGUI types: a stock Godot runs
## it (tests/test-plugin.sh).

## InputPlumber's pads as Godot's SDL driver reports them (Input.get_joy_info, decimal strings), vendor
## -> products: the ds5-edge target (Sony 054c:0df2 = 1356:3570); the xb360 one (Microsoft 045e:028e =
## 1118:654), also every board's from 2026-12-12 to 12-17; the xbox-elite one (045e:0b00 = 1118:2816)
## on an image from before. (A DualSense, 054c:0ce6 = 3302, is the ds5 target, which no board
## presents.) A Play Together guest's pad (Sunshine's Series pad, 045e:0b13 = 1118:2835) is not ours.
const PADS := {"1356": ["3570"], "1118": ["654", "2816"]}

## Where a game's pad is kept: OGUI's own per-game gamepad type, section "game.<its name>", the key
## OGUI's per-game Gamepad Settings saves too and LaunchManager applies (patch 0099). None: the
## default, the Xbox 360 pad for a Steam or store game (patch 0100).
const CONTROLLER_KEY := "gamepad_profile_target"
## Game settings > Controller's items: [value, label]. "" erases the key: the default, Xbox 360.
const CONTROLLERS := [["", "Xbox 360"], ["ds5-edge", "DualSense"]]
## The other types OGUI's Gamepad Settings can save there (its Gamepad Type), as the row shows them.
const CONTROLLER_LABELS := {"ds5-edge": "DualSense", "ds5": "DualSense", "xb360": "Xbox 360",
	"xbox-elite": "Xbox One Elite", "xbox-series": "Xbox Series", "deck": "Steam Deck",
	"deck-uhid": "Steam Deck", "hori-steam": "Horipad Steam"}
## Types saved before every board was a DualSense Edge: OGUI saved the pad's type of the day beside
## every gamepad profile it saved (Settings > Gamepad, global or a game's), and kept, it would put
## those games, or with the global one Settings > Gamepad, back on an Xbox pad (migrate()).
const OLD_TYPES := ["xb360", "xbox-elite"]
## The setting that says migrate() has run (OGUI's settings, section "retroforge").
const MIGRATED_KEY := "gamepad_types_ds5"


## Whether a joypad (Input.get_joy_info) is InputPlumber's pad (PADS).
static func is_ours(info: Dictionary) -> bool:
	var products: Array = PADS.get(str(info.get("vendor_id", "")), [])
	return str(info.get("product_id", "")) in products


## The settings section of a game's pad: OGUI's, by the name of the launch item that runs it.
static func section(game_name: String) -> String:
	return "game." + game_name.to_lower()


## The Controller row's value for what is saved: "" for nothing or the default's own type (Xbox 360,
## saved before it was the default), else the type.
static func choice(saved: String) -> String:
	return "" if saved in ["", "xb360"] else saved


## The Controller row's items, [value, label] each, for what is saved: a type OGUI's own settings
## saved that the row does not offer stays offered, under its name.
static func items(saved: String) -> Array:
	var out := CONTROLLERS.duplicate(true)
	var mine := choice(saved)
	if not mine in CONTROLLERS.map(func(item: Array) -> String: return item[0]):
		out.append([mine, str(CONTROLLER_LABELS.get(mine, mine))])
	return out


## Once: the types saved before 2026-12-17 (OLD_TYPES) are erased from OGUI's settings, the global
## one and every game's, so those games get the board's DualSense Edge. A game set to Xbox 360 after
## that keeps it. Returns how many went (0 when it has run before).
static func migrate(config: ConfigFile) -> int:
	if config.get_value("retroforge", MIGRATED_KEY, false):
		return 0
	var erased := 0
	for name in config.get_sections():
		if name != "input" and not name.begins_with("game."):
			continue
		if config.has_section_key(name, CONTROLLER_KEY) and str(config.get_value(name, CONTROLLER_KEY)) in OLD_TYPES:
			config.erase_section_key(name, CONTROLLER_KEY)
			erased += 1
	config.set_value("retroforge", MIGRATED_KEY, true)
	return erased
