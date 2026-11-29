extends RefCounted
## ============================================================================
## ap_data.gd : tables shared between the mod and the APWorld (Python)
## ============================================================================
## This file describes the LINK between game nodes and Archipelago location names.
## The mod uses NO hard-coded ID number: it gets the numbers from the server
## (DataPackage), only the NAMES matter.
##
## GOLDEN RULE: every name below must be spelled EXACTLY as in
## idols_of_ash/locations.py (APWorld). A typo means the location is ignored
## (the mod then writes it to ap_mod.log).
##
## The "y" values are heights measured with the probe (the player descends:
## start at the top at y=855, end around y=-1248).

const GAME_NAME := "Idols of Ash"   # must be identical to `game = "..."` in __init__.py

## ---------------------------------------------------------------------------
## EMBERS: key = NAME of the "TreasurePickup*" node (direct child of the FogLands scene)
## ---------------------------------------------------------------------------
const EMBER_LOCATIONS := {
	"TreasurePickup": "Ember 1",     # y=137  (the unnumbered ember is number 1)
	"TreasurePickup2": "Ember 2",    # y=125
	"TreasurePickup3": "Ember 3",    # y=125
	"TreasurePickup4": "Ember 4",    # y=230
	"TreasurePickup5": "Ember 5",    # y=200
	"TreasurePickup6": "Ember 6",    # y=251
	"TreasurePickup7": "Ember 7",    # y=306
	"TreasurePickup8": "Ember 8",    # y=415
	"TreasurePickup9": "Ember 9",    # y=-134
	"TreasurePickup10": "Ember 10",  # y=360
	"TreasurePickup11": "Ember 11",  # y=-572
	"TreasurePickup12": "Ember 12",  # y=-414
	"TreasurePickup13": "Ember 13",  # y=-590
	"TreasurePickup14": "Ember 14",  # y=-698
	"TreasurePickup15": "Ember 15",  # y=-294
	"TreasurePickup16": "Ember 16",  # y=519
	"TreasurePickup17": "Ember 17",  # y=-42
	"TreasurePickup18": "Ember 18",  # y=715
	"TreasurePickup19": "Ember 19",  # y=-814
}

## ---------------------------------------------------------------------------
## DIALOGUES: key = path RELATIVE to the scene of the Actionable the player uses
## (`Game.climber.get_actionable()` gives it, validated in game)
## ---------------------------------------------------------------------------
const DIALOGUE_LOCATIONS := {
	"Tent2/Actionable": "Tent",      # y=855  ambient text at the start (Tent.dtl)
	"LorePoint1": "Shrine 1",        # y=767
	"LorePoint2": "Shrine 2",        # y=415
	"LorePoint3": "Shrine 3",        # y=129
	"LorePoint4": "Shrine 4",        # y=-42
	# "LorePoint5" is deliberately ABSENT: it sits inside the ending zone (y=-1430),
	# readable only after the ending trigger. If you want to add it, you must ALSO
	# add it to locations.py in the APWorld (and accept that it is "post-ending").
}

## Script paths recognised by the hooks (do not change unless the game is updated).
const SCRIPT_EMBER := "res://treasure_pickup.gd"
const SCRIPT_ENDING := "res://scripts/ending_trigger_area.gd"
const SCRIPT_CLIMBER := "res://scripts/climber.gd"
const SCRIPT_MENU := "res://scripts/main_menu_ui.gd"
