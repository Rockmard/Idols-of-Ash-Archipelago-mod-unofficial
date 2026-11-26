"""
Idols of Ash: APWorld for Archipelago 0.6.x.

Version 1: NO LOGIC. Every location is reachable from the start (the game is
short). The game is completed when the player crosses the ending trigger (the mod
then sends the "goal reached" status).

TO ADD LOGIC LATER: create several regions in create_regions(), connect them with
region.connect(other_region, rule=lambda state: state.has("Rope Extension", self.player, 3)),
then place each location in the right region.
"""
from BaseClasses import Item, ItemClassification, Location, Region
from Options import OptionError
from worlds.AutoWorld import WebWorld, World

from .items import ITEM_NAME_TO_ID, ITEM_TABLE, names_by_class
from .locations import LOCATION_TABLE, VICTORY_ITEM_NAME, VICTORY_LOCATION_NAME
from .options import IdolsOfAshOptions

GAME_NAME = "Idols of Ash"   # MUST be identical to GAME_NAME in ap_data.gd (mod side)


class IdolsOfAshWeb(WebWorld):
    # No help page: tutorials is empty (otherwise doc files would be needed inside the .apworld).
    tutorials = []


class IdolsOfAshItem(Item):
    game = GAME_NAME


class IdolsOfAshLocation(Location):
    game = GAME_NAME


class IdolsOfAshWorld(World):
    """Idols of Ash: a climbing and survival game. Climb, light the embers, reach the end."""

    game = GAME_NAME
    web = IdolsOfAshWeb()

    options_dataclass = IdolsOfAshOptions
    options: IdolsOfAshOptions

    item_name_to_id = ITEM_NAME_TO_ID
    location_name_to_id = {name: code for name, code in LOCATION_TABLE.items()}

    topology_present = False

    # ------------------------------------------------------------------
    # Items
    # ------------------------------------------------------------------
    def create_item(self, name: str) -> IdolsOfAshItem:
        data = ITEM_TABLE[name]
        return IdolsOfAshItem(name, data.classification, data.code, self.player)

    def get_filler_item_name(self) -> str:
        # Called by Archipelago when it needs an extra filler item.
        fillers = names_by_class(ItemClassification.filler)
        weights = [ITEM_TABLE[n].weight for n in fillers]
        return self.random.choices(fillers, weights=weights, k=1)[0]

    def create_items(self) -> None:
        pool: list[IdolsOfAshItem] = []

        # 1) fixed items
        for name, data in ITEM_TABLE.items():
            for _ in range(data.count):
                pool.append(self.create_item(name))

        free = len(LOCATION_TABLE) - len(pool)
        if free < 0:
            raise OptionError(
                f"Idols of Ash (player {self.player_name}): {len(pool)} fixed items for "
                f"{len(LOCATION_TABLE)} locations. Reduce the 'count' values in items.py."
            )

        # 2) traps
        traps = names_by_class(ItemClassification.trap)
        n_traps = round(free * self.options.trap_percentage.value / 100) if traps else 0
        if n_traps:
            trap_weights = [ITEM_TABLE[n].weight for n in traps]
            for name in self.random.choices(traps, weights=trap_weights, k=n_traps):
                pool.append(self.create_item(name))

        # 3) the rest is filler
        n_fillers = free - n_traps
        if n_fillers:
            fillers = names_by_class(ItemClassification.filler)
            if not fillers:
                raise OptionError("Idols of Ash: no drawable 'filler' item (weight > 0) in items.py.")
            filler_weights = [ITEM_TABLE[n].weight for n in fillers]
            for name in self.random.choices(fillers, weights=filler_weights, k=n_fillers):
                pool.append(self.create_item(name))

        assert len(pool) == len(LOCATION_TABLE), "pool and locations must have the same size"
        self.multiworld.itempool += pool

    # ------------------------------------------------------------------
    # Locations, regions, goal
    # ------------------------------------------------------------------
    def create_regions(self) -> None:
        # Version 1 without logic: a single region that contains everything.
        menu = Region("Menu", self.player, self.multiworld)

        for name, code in LOCATION_TABLE.items():
            menu.locations.append(IdolsOfAshLocation(self.player, name, code, menu))

        # "Event" location (no ID) holding the Victory item: this is what
        # completion_condition requires. The mod sends the "goal reached" status to the server.
        victory = IdolsOfAshLocation(self.player, VICTORY_LOCATION_NAME, None, menu)
        victory.place_locked_item(IdolsOfAshItem(VICTORY_ITEM_NAME, ItemClassification.progression, None, self.player))
        menu.locations.append(victory)

        self.multiworld.regions.append(menu)

    def set_rules(self) -> None:
        self.multiworld.completion_condition[self.player] = lambda state: state.has(VICTORY_ITEM_NAME, self.player)

    # ------------------------------------------------------------------
    # Data sent to the mod on connection (slot_data field of the Connected packet)
    # ------------------------------------------------------------------
    def fill_slot_data(self) -> dict:
        return {
            "death_link": bool(self.options.death_link.value),
            "trap_percentage": int(self.options.trap_percentage.value),
        }
