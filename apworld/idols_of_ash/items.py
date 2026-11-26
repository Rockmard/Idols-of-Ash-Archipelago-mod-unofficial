"""
items.py: the ITEMS of the game. This is where you add your items (APWorld side).

Every item has:
  - a name (IDENTICAL to the one declared in ap_items.gd on the mod side, case sensitive)
  - a unique ID (NEVER reuse an ID after removing an item)
  - a classification: progression (required), useful, filler, trap
  - a number of FIXED copies in the pool (count): they are always present
  - a weight: used to randomly pick the FREE locations (see below)

How the pool is filled (summary; details are in __init__.py, create_items):
  game locations = 24
  - fixed items (sum of count)                 -> always present
  - free locations = 24 - fixed items
    * traps   = round(free x trap_percentage / 100), drawn according to the trap weights
    * the rest = fillers, drawn according to the filler weights
  An item can be both fixed (count > 0) AND drawable (weight > 0), but this is not recommended.

TO ADD AN ITEM:
  1. add a line to ITEM_TABLE with a NEW ID;
  2. write its effect in ap_items.gd (mod side) with the same name;
  3. regenerate the APWorld (.apworld), reinstall it, regenerate the multiworld.
"""
from dataclasses import dataclass

from BaseClasses import ItemClassification

ITEM_BASE_ID = 8_250_000


@dataclass(frozen=True)
class ItemData:
    code: int                                  # unique item ID
    classification: ItemClassification         # progression / useful / filler / trap
    count: int = 0                             # FIXED copies in the pool
    weight: int = 0                            # weight used to fill the free locations (0 = never drawn)


ITEM_TABLE: dict[str, ItemData] = {
    # ---- PERMANENT ITEMS (fixed) ----------------------------------------------------------------
    # Longer rope. Effect: +10% of the base rope per copy (configurable in ap_items.gd).
    # Examples of count: 6 (default); 3 (rarer); 10 (generous).
    "Rope Extension": ItemData(ITEM_BASE_ID + 1, ItemClassification.useful, count=6),
    # Increased max HP. Effect: +25 max HP per copy.
    "Max HP Up": ItemData(ITEM_BASE_ID + 2, ItemClassification.useful, count=4),

    # ---- FILLER BONUSES (drawn in the free non-trap locations) ----------------------------------
    # Full heal. weight 10 = drawn often.
    "Healing Ember": ItemData(ITEM_BASE_ID + 10, ItemClassification.filler, weight=10),

    # ---- TRAPS (drawn according to trap_percentage) ---------------------------------------------
    # Immediate non-lethal damage.
    "Hurt Trap": ItemData(ITEM_BASE_ID + 20, ItemClassification.trap, weight=10),
    # Reduced walk speed for 30 s.
    "Sluggish Trap": ItemData(ITEM_BASE_ID + 21, ItemClassification.trap, weight=10),
    # Damage taken x2 for 45 s.
    "Glass Trap": ItemData(ITEM_BASE_ID + 22, ItemClassification.trap, weight=5),

    # ---- TEMPLATE FOR YOUR OWN ITEM (uncomment) -------------------------------------------------
    # "Stumble Trap": ItemData(ITEM_BASE_ID + 23, ItemClassification.trap, weight=5),
}

ITEM_NAME_TO_ID: dict[str, int] = {name: data.code for name, data in ITEM_TABLE.items()}


def names_by_class(classification: ItemClassification) -> list[str]:
    """Names of the drawable items (weight > 0) of a given classification."""
    return [n for n, d in ITEM_TABLE.items() if d.classification == classification and d.weight > 0]
