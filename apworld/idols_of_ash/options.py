"""
options.py: the player options ("Idols of Ash:" section of the YAML file).

TO ADD AN OPTION:
  1. create a class below (Toggle = yes/no, Range = number, Choice = list of choices);
  2. add it to IdolsOfAshOptions;
  3. read it in __init__.py with self.options.option_name.value;
  4. if the MOD must know about it, add it to fill_slot_data() in __init__.py:
     the mod reads it with  client.slot_data.get("name", default_value).
"""
from dataclasses import dataclass

from Options import DeathLink, PerGameCommonOptions, Range


class TrapPercentage(Range):
    """Percentage of the FREE locations (those not taken by fixed items) filled with traps.

    0 = no traps (only bonuses). 100 = every free location is a trap.
    Examples: 0, 25 (default), 50, 100.
    """

    display_name = "Trap Percentage"
    range_start = 0
    range_end = 100
    default = 25


@dataclass
class IdolsOfAshOptions(PerGameCommonOptions):
    # DeathLink: when a player dies, the other DeathLink players die too.
    # The mod follows this option by itself (slot_data); ap_config.cfg [gameplay] death_link_mode can override it.
    death_link: DeathLink
    trap_percentage: TrapPercentage
