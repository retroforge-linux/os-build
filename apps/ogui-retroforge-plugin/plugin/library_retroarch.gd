extends "library_playstation.gd"
## RetroArch's card (user 2026-12-29): one card on OGUI's Installed tab and the plugin's Apps tab, off All
## Games, while RetroArch is installed (Main menu > Apps). It runs `retroforge-launch --gui retroarch`,
## RetroArch's own menu, as its Open there does. Everything else is library_playstation.gd's.

const RETROARCH := "retroarch"


func _ready() -> void:
	library_id = "retroforge-retroarch"
	store_id = "retroforge"
	supports_uninstall = false
	app = RETROARCH
	card_name = "RetroArch"
	logger = Log.get_logger("RetroForgeRetroArch", Log.LEVEL.INFO)
