"""
locations.py: the LOCATIONS (checks) of the game.

Every location has a unique ID (within the game "Idols of Ash").
The NAME must be IDENTICAL to the one in ap_data.gd on the mod side (case sensitive).

Version 1: 24 locations
  - 19 embers (Ember 1 to Ember 19)
  - 4 shrines (Shrine 1 to Shrine 4): the lore text of the shrine
  - the tent (Tent): the dialogue of the tent
Shrine 5 is deliberately absent: it is located after the end of the story.

TO ADD A LOCATION:
  1. add a line here with an ID that was NEVER used (never reuse an ID of a removed location);
  2. add the same name to ap_data.gd (EMBER_LOCATIONS or DIALOGUE_LOCATIONS);
  3. check that the number of items in the pool (items.py) stays equal to the number of locations
     (filling with fillers/traps adapts by itself).
"""

LOCATION_BASE_ID = 8_251_000

# Name -> ID. Embers have IDs BASE+1 to BASE+19, shrines BASE+101 to BASE+104, the tent BASE+201.
LOCATION_TABLE: dict[str, int] = {}

for _n in range(1, 20):
    LOCATION_TABLE[f"Ember {_n}"] = LOCATION_BASE_ID + _n

for _n in range(1, 5):
    LOCATION_TABLE[f"Shrine {_n}"] = LOCATION_BASE_ID + 100 + _n

LOCATION_TABLE["Tent"] = LOCATION_BASE_ID + 201

# Name of the "event" location (no ID) that holds the Victory item (see __init__.py).
VICTORY_LOCATION_NAME = "Victory"
VICTORY_ITEM_NAME = "Victory"
