extends RefCounted
## InputPlumber's virtual pad, as the plugin needs to know it: which joypad Godot sees is it (the
## on-screen keyboard's vibration, osk_haptics.gd). Every board presents a DualSense Edge (InputPlumber
## target ds5-edge) since 2026-12-17; a game set to Xbox 360 (Game settings > Controller) gets the
## Xbox 360 pad (xb360) while it runs and until the next game. No OGUI types: a stock Godot runs it
## (tests/test-plugin.sh).

## InputPlumber's pads as Godot's SDL driver reports them (Input.get_joy_info, decimal strings), vendor
## -> products: the ds5-edge target (Sony 054c:0df2 = 1356:3570); the xb360 one (Microsoft 045e:028e =
## 1118:654), also every board's from 2026-12-12 to 12-17; the xbox-elite one (045e:0b00 = 1118:2816)
## on an image from before. (A DualSense, 054c:0ce6 = 3302, is the ds5 target, which no board
## presents.) A Play Together guest's pad (Sunshine's Series pad, 045e:0b13 = 1118:2835) is not ours.
const PADS := {"1356": ["3570"], "1118": ["654", "2816"]}


## Whether a joypad (Input.get_joy_info) is InputPlumber's pad (PADS).
static func is_ours(info: Dictionary) -> bool:
	var products: Array = PADS.get(str(info.get("vendor_id", "")), [])
	return str(info.get("product_id", "")) in products
