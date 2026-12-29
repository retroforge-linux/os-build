extends RefCounted

## The button combos of each emulator, as the player reads them: on its page in Main menu > Apps
## (apps_page.gd), in Help (hotkey_help.gd), and named once its first games have started
## (hotkey_hint.gd). No OGUI types, so tests/test-plugin.sh runs it in a stock Godot.
##
## Written here, not read from the emulators' files: the Guide combos are InputPlumber mappings to keys
## (guide-hotkeys.yaml), whose names say which key is sent, and Select + Start is bound in each
## emulator's own seeded settings. tests/test-plugin.sh holds "guide" to every guide-hotkeys.yaml and
## the names to catalog.json. Guide + A (quick bar) and Guide + X (keyboard) work everywhere and are in
## Help already, so they are left out. These are the defaults: an emulator's own settings can change them.

const LOAD := "Load state"
const SAVE := "Save state"
const HOLD_FAST := "Fast-forward (hold)"
const TOGGLE_FAST := "Fast-forward on or off"
## Guide + Select in every emulator with a menu a pad can open. In the five whose own menu buttons are
## Select + Start those still work, but only the shared combo is shown.
const MENU := "Emulator menu"
const QUIT := "Quit the game"
const ARQ := {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": HOLD_FAST, "Start": "Quit the game (press twice)"}

## Emulator id -> its name, what Guide + a button does ("guide"), and what Select + Start does ("both").
const EMULATORS := {
	"armsx2": {"name": "ARMSX2", "guide": {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": HOLD_FAST, "Start": QUIT}},
	"arqgba": {"name": "arqGBA", "guide": ARQ},
	"arqgen": {"name": "arqGEN", "guide": ARQ},
	"arqn64": {"name": "arqN64", "guide": ARQ},
	"arqnes": {"name": "arqNES", "guide": ARQ},
	"arqsnes": {"name": "arqSNES", "guide": ARQ},
	"azahar": {"name": "Azahar", "both": QUIT, "guide": {"L1": LOAD, "R1": SAVE, "R2": TOGGLE_FAST,
		"L2": "Swap the screens", "Y": "Next screen layout", "Start": QUIT}},
	"cemu": {"name": "Cemu", "guide": {"R2": TOGGLE_FAST, "Start": QUIT}},
	"chiaki-ng": {"name": "chiaki-ng", "guide": {"Y": "PS button"}},
	"dolphin": {"name": "Dolphin", "both": QUIT, "guide": {"L1": LOAD, "R1": SAVE, "R2": HOLD_FAST, "Start": QUIT}},
	"dsperate": {"name": "DSperate", "guide": {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": HOLD_FAST,
		"L2": "Swap the screens", "Y": "Next screen layout", "R3": "Microphone (hold)", "Start": QUIT}},
	"duckstation": {"name": "DuckStation", "guide": {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": HOLD_FAST, "Start": QUIT}},
	"eden": {"name": "Eden", "guide": {"R2": TOGGLE_FAST, "Start": QUIT}},
	"flycast": {"name": "Flycast", "guide": {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": TOGGLE_FAST, "Start": QUIT}},
	"hakux": {"name": "hakuX", "guide": {"L1": LOAD, "R1": SAVE, "Start": QUIT}},
	"portmaster": {"name": "PortMaster", "guide": {}},
	"ppsspp": {"name": "PPSSPP", "guide": {"Select": MENU, "L1": LOAD, "R1": SAVE, "R2": HOLD_FAST, "Start": QUIT}},
	"retroarch": {"name": "RetroArch", "guide": ARQ},
	"rpcs3": {"name": "RPCS3", "guide": {"Select": MENU, "L1": "Load the newest savestate", "R1": "Create a savestate",
		"R2": "Frame limit on or off", "Start": QUIT}},
	"steamlink": {"name": "Steam Link", "guide": {}},
	"ymir": {"name": "Ymir", "guide": {"L1": LOAD, "R1": SAVE, "R2": TOGGLE_FAST, "Start": QUIT}},
}

## A button's OGUI icon (input_icon.gd's path).
const ICONS := {"Guide": "joypad/guide", "Select": "joypad/select", "Start": "joypad/start", "Y": "joypad/y",
	"L1": "joypad/lb", "R1": "joypad/rb", "L2": "joypad/lt", "R2": "joypad/rt", "R3": "joypad/r_stick_click"}


## What a sentence calls the Guide button: what its icon shows (button_icons.gd).
static var guide_name := "Home"


static func button_name(button: String) -> String:
	return guide_name if button == "Guide" else button


## Buttons as a sentence says them: "Home + Select".
static func spoken(buttons: Array) -> String:
	return " + ".join(buttons.map(button_name))


static func display_name(emulator: String) -> String:
	return EMULATORS[emulator]["name"] if EMULATORS.has(emulator) else emulator


## An emulator's combos, its menu first: [{"what", "buttons"}]. [] for none, or one not listed.
static func rows(emulator: String) -> Array:
	var entry: Dictionary = EMULATORS.get(emulator, {})
	var out: Array = []
	if entry.has("both"):
		out.append({"what": entry["both"], "buttons": ["Select", "Start"]})
	var guide: Dictionary = entry.get("guide", {})
	for button in guide:
		out.append({"what": guide[button], "buttons": ["Guide", button]})
	return out


## The buttons that open an emulator's own menu during a game; [] when a pad cannot.
static func menu_buttons(emulator: String) -> Array:
	for row in rows(emulator):
		if row["what"] == MENU:
			return row["buttons"]
	return []


## What a starting game says: how to reach the emulator's menu, else how to quit. "" for nothing to say.
static func hint(emulator: String) -> String:
	var buttons := menu_buttons(emulator)
	if not buttons.is_empty():
		return "%s: %s opens the emulator's menu" % [display_name(emulator), spoken(buttons)]
	if EMULATORS.get(emulator, {}).get("guide", {}).has("Start"):
		return "%s: %s quits the game" % [display_name(emulator), spoken(["Guide", "Start"])]
	return ""


## Help's rows: the menu, with the emulators each combo opens it in, then what most emulators share.
static func help_rows() -> Array:
	var by_combo := {}
	for emulator in EMULATORS:
		var buttons := menu_buttons(emulator)
		if not buttons.is_empty():
			by_combo.get_or_add(buttons, []).append(display_name(emulator))
	var out: Array = []
	for buttons in by_combo:
		out.append({"what": "%s: %s" % [MENU, ", ".join(by_combo[buttons])], "buttons": buttons})
	for row in [[LOAD, "L1"], [SAVE, "R1"], ["Fast-forward", "R2"], [QUIT, "Start"]]:
		out.append({"what": row[0], "buttons": ["Guide", row[1]]})
	return out
