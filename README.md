# Idols of Ash - Archipelago

An unofficial [Archipelago](https://archipelago.gg) multiworld randomizer integration for the Steam game **Idols of Ash**.

It has two parts that work together:

- **The mod** (GDScript, loaded into the game at startup): detects what the player does in the game, talks to an Archipelago server, and applies the items the server sends.
- **The APWorld** (Python, installed in Archipelago): tells Archipelago which locations and items exist in this game, so that it can generate a multiworld that includes it.

This project is not affiliated with or endorsed by the developers of Idols of Ash or by the Archipelago project. It contains **no game assets and no decompiled game code**: you need your own copy of the game.

## Table of contents

- [Features](#features)
- [How the randomization works](#how-the-randomization-works)
- [Requirements](#requirements)
- [Installation](#installation)
- [Usage](#usage)
- [Configuration](#configuration)
- [Items and locations](#items-and-locations)
- [Troubleshooting](#troubleshooting)
- [Use of AI](#use-of-ai)
- [Tools used](#tools-used)
- [License](#license)

## Features

- Connects to an Archipelago server over WebSocket from inside the game, with automatic reconnection and a cached data package.
- 24 locations: the 19 embers, 4 shrines and the tent of the Normal mode.
- Permanent items (rope length, more maximum health), a filler item (full heal) and three timed or instant traps.
- Goal: cross the ending trigger at the bottom of the level. The mod reports it to the server, which can then release the remaining items (`release_mode` set to `auto`).
- Locations checked while offline are queued and sent on the next connection. Items already applied are remembered across game restarts, so traps are never replayed.
- **Archipelago difficulty**: the difficulty screen only offers one button, "ARCHIPELAGO". It is the Normal campaign (so shrines and checkpoints keep working) with tougher creatures, released progressively, and a shorter starting rope that the Rope Extension items give back. See [How the randomization works](#how-the-randomization-works).
- Optional DeathLink, decided by the `death_link` option of the YAML (nothing else to switch on). Tested in game with another Archipelago game, in both directions.
- Non-invasive: no game file is modified. The mod is enabled by a single `override.cfg` next to the game executable; delete that file and the game is vanilla again.

## How the randomization works

Picking up an ember or reading a shrine (or the tent text) in the game is a **location check**. Each check is sent to the server, and the server answers with the **items** that were placed in your world, possibly by other players. Items are applied in game by the mod.

The first version has **no logic**: every location is reachable from the start, and none of the items is required to finish the game (they are all classified as useful, filler or trap, never progression). The goal is simply to reach the end of the climb.

The mod also replaces the difficulty screen with a single **ARCHIPELAGO** button. It is the game's Normal campaign under another name, so shrines and checkpoints keep working, but harder:

- **Creatures**: by default two extra creatures on top of the level's own. The first appears 240 seconds after the level starts, the next one 90 seconds after the previous one has appeared, and never while you or another creature is near the spot where the game places the new one. All creatures are faster, chase longer and also go after the grappling hook.
- **Starting rope**: the rope starts at 35 % of the game's 25 m (8.75 m). Each **Rope Extension** item gives back an equal part of it, and the 6 copies of the world restore the full 25 m. A rope is never shortened while it is in use.

These rules are written into the game's Normal settings only while an Archipelago run is going on, and the original values are put back as soon as you return to the main menu. No game file is modified and the Sandbox is untouched. Finishing the campaign this way counts as finishing the Normal campaign for the game (achievement, unlocked difficulties).

There is no rope logic in the generator, on purpose: in testing the short rope blocked nowhere (the descent can be done without the grappling hook, only harder), so Rope Extension items can be anywhere. Every value above is a setting of the `[difficulty]` section (see [Configuration](#configuration)), and `enabled = false` keeps the creatures and damage of the vanilla Normal campaign (the rope is then set by `rope_start_percent` alone).

## Requirements

- Idols of Ash on Steam, **Normal mode** (the "ARCHIPELAGO" button of the menu is the Normal campaign). The mod was developed against the build that uses Godot 4.6.3. A game update that renames internal scripts or nodes can break the hooks (see [Troubleshooting](#troubleshooting)).
- Windows (the paths below are the Windows ones; the mod itself is plain GDScript).
- [Archipelago](https://github.com/ArchipelagoMW/Archipelago/releases) **0.6.4 or later** (tested with 0.6.8).
- Python 3.10 or later, only if you want to build the APWorld yourself.

## Installation

### 1. Install the APWorld in Archipelago

Get `idols_of_ash.apworld` from the Releases page of this repository, or build it yourself:

```
python tools/build_apworld.py
```

(the file is written to `dist/idols_of_ash.apworld`).

Then, either:

- copy it into the `custom_worlds` folder of your Archipelago installation, or
- open the Archipelago Launcher and use **Install APWorld**.

Restart the Launcher. The game "Idols of Ash" is now available for generation.

### 2. Install the mod in the game

1. Copy `mod/override.cfg` next to the game executable, for example:

   ```
   <Steam library>\steamapps\common\IdolsOfAsh\override.cfg
   ```

   There must be only one `override.cfg` in that folder. If you already have one, add the `[autoload]` line from ours to it instead of replacing it.

2. Copy the folder `mod/ap_mod/` (the whole folder, with its 9 files) to the game's user data folder, so that you get:

   ```
   %APPDATA%\Godot\app_userdata\Idols of Ash\ap_mod\ap_main.gd
   ```

   (type `%APPDATA%\Godot\app_userdata` in the Windows Explorer address bar; the `Idols of Ash` folder already exists once you have launched the game at least once.)

3. Open `ap_mod\ap_config.cfg` and set at least `slot` (see [Configuration](#configuration)).

To uninstall, delete `override.cfg`. You can also delete the `ap_mod` folder to remove the mod's saved state.

## Usage

### Generate and host a multiworld

1. Copy `examples/idols_default.yaml` into the `Players` folder of your Archipelago installation (and remove the other `.yaml` files there if you want a solo game). The slot name is the `name:` field of the YAML.
2. In the Archipelago Launcher, click **Generate**. An archive appears in the `output` folder.
3. Click **Host** and choose that archive, or run the server directly with `ArchipelagoServer`. By default it listens on `localhost:38281`.

Hosting on the public archipelago.gg website has **not** been tested. Custom APWorlds are not guaranteed to be accepted there, so for now plan on generating and hosting yourself.

### Play

1. Make sure the `slot` in `ap_config.cfg` is exactly the `name:` of your YAML (case sensitive) and that `server` points to your server (`localhost:38281` for a local one).
2. Start the Archipelago server.
3. Start the game, click Start, then the single **ARCHIPELAGO** button, or click Continue. (With `replace_difficulty_menu = false` the vanilla difficulty screen comes back: pick Normal.)
4. A status line appears at the top right of the screen: `AP: connected (your slot)`. Messages appear under it when you check locations or receive items.

### Keys

| Key | Action |
| --- | --- |
| F8 | (Re)connect to the server |
| F7 | Show the mod status (connection, locations checked, items received and applied, difficulty, creatures, rope length, DeathLink) |
| none by default | DeathLink test: simulates a DeathLink received from another player and **kills the climber**. Set `deathlink_test` (for example `"F6"`) in `[hotkeys]` to enable it. |

The keys can be changed in `ap_config.cfg`, section `[hotkeys]`.

### Starting over for tests

The mod remembers, in `ap_state.json` (next to `ap_config.cfg`), which items it has already applied for each seed and slot. Your game save is not affected.

- A **new seed** (generating a new multiworld) automatically starts a fresh session.
- To replay the same seed from the start, close the game and delete `ap_state.json`. Event items (heals, traps) will then be delivered again at the next connection.
- If you reset the server (delete its `.apsave` file) the mod notices that the server has fewer items than it has already processed and resets its counter.

## Configuration

Everything is in `ap_config.cfg`; each setting has a comment with examples. The file is read when the game starts, so restart the game after changing it.

| Section | Setting | Default | Meaning |
| --- | --- | --- | --- |
| `[connection]` | `server` | `localhost:38281` | `host:port` of the server. For a remote host the mod tries `wss://` then `ws://`; give a full `ws://` or `wss://` address to force one. |
| | `slot` | `idols_default` | Slot name, identical to the `name:` of your YAML. |
| | `password` | empty | Room password. |
| | `auto_connect` / `auto_reconnect` | `true` | Connect at launch / retry after a failure (5 s, then 10, 20, 40, 60 s). A refused connection is never retried. |
| `[gameplay]` | `only_normal_campaign` | `true` | The mod stays inactive outside the Normal mode. |
| | `settle_seconds` | `1.5` | Delay after spawning before one-shot items are applied. |
| | `death_link_mode` | `"auto"` | DeathLink: `auto` follows the YAML of the seed, `off` never takes part, `on` takes part even if the YAML says no (for tests, no need to generate the multiworld again). |
| | `death_link_cooldown` | `10.0` | Minimum seconds between two received DeathLink deaths. |
| `[menu]` | `replace_difficulty_menu` | `true` | The difficulty screen only shows the "ARCHIPELAGO" button. `false` keeps the vanilla screen. |
| | `difficulty_name`, `difficulty_description` | `ARCHIPELAGO`, two short lines | Text of the button and of the small description under it. |
| | `hide_title`, `center_vertically` | `true` | Hide the "DIFFICULTY SELECT" title and its spacers; center the block on the screen. |
| `[difficulty]` | `enabled` | `true` | Apply the harder rules to the Normal campaign. |
| | `additional_centipedes` | `2` | Extra creatures on top of the level's own, released one at a time. |
| | `extra_creature_first_delay_seconds`, `extra_creature_interval_seconds` | `240.0`, `90.0` | Seconds before the first extra creature (the first minute is spent walking to the descent), and between two of them. |
| | `extra_creature_min_player_distance`, `extra_creature_min_distance` | `40.0`, `25.0` | A release waits while the player, or a creature, is closer than this (metres) to the spot where the game places the new creature. 0 disables the check. |
| | `centipede_speed_close` / `far` | `8.0` / `16.0` | Creature speed (vanilla Normal 6 / 12). |
| | `centipede_stamina_regen_rate`, `centipede_starts_at_full_stamina`, `centipede_can_go_after_claw` | `0.05`, `true`, `true` | Chase behaviour (the values of the game's Nightmare mode). |
| | `damage_multiplier` | `100.0` | Damage taken, in %. |
| | `rope_start_percent` | `35.0` | Starting rope length as a % of the game's 25 m (10 to 100): 8.75 m at start. 100 gives the old behaviour: the rope starts at 25 m and each Rope Extension adds 10 %. |
| `[messages]` | `enabled` | `true` | Master switch for on-screen messages (the status line stays). |
| | `show_*` | see file | Which categories are displayed (received items, chat, hints, ...). |
| | `anchor`, `pos_y`, `margin_x`, `width_percent`, `font_size`, `duration`, `max_lines` | see file | Position and look of the message block. |
| `[hotkeys]` | `reconnect`, `status` | `F8`, `F7` | Godot key names. |
| | `deathlink_test` | empty (disabled) | Key that simulates a received DeathLink and kills the climber, to test the reception without a second player. |

The effect strength of each item (health per copy, trap damage and duration) is configured at the top of `ap_items.gd`, not in `ap_config.cfg`. The starting rope length and the creatures are in `[difficulty]`.

**DeathLink**: when a player who takes part dies, the others die too. Put `death_link: true` in the YAML and generate the multiworld again: the mod reads the option from the server by itself, there is no second switch in `ap_config.cfg`. The decision and its reason are written to the log at every connection (`DeathLink: ...`) and F7 shows whether it is active, with counters. Your own death is not sent back to you, and a death imposed by another player is never sent back to the others. A received death is ignored while the climber cannot die (ending, scene change), during the cooldown, or outside the Normal campaign.

## Items and locations

### Locations (24)

| Locations | Trigger in game |
| --- | --- |
| `Ember 1` to `Ember 19` | Picking up the ember |
| `Shrine 1` to `Shrine 4` | Reading the shrine text (the `LorePoint` interactables) |
| `Tent` | Reading the tent text at the start |

The fifth shrine is deliberately excluded: it lies beyond the ending trigger.

Goal: crossing the ending trigger area.

### Items

Out of 24 locations, 10 hold fixed items; the 14 others are filled with traps and filler according to the `trap_percentage` option.

| Item | Kind | Copies | Effect (defaults, editable in `ap_items.gd`) |
| --- | --- | --- | --- |
| Rope Extension | Permanent, useful | 6 | Gives the rope back: it starts at 35 % of 25 m (8.75 m) and each copy restores an equal part, so 6 copies give the full 25 m (see [How the randomization works](#how-the-randomization-works)). With `rope_start_percent = 100`: +10 % of the base rope per copy |
| Max HP Up | Permanent, useful | 4 | +25 maximum health per copy, and heals by the same amount when received |
| Healing Ember | Filler | drawn | Full heal |
| Hurt Trap | Trap | drawn | 25 raw damage, never lethal (leaves at least 1 HP) |
| Sluggish Trap | Trap | drawn | Walk speed x0.5 for 30 s |
| Glass Trap | Trap | drawn | Damage taken x2 for 45 s |

Timed traps are cancelled when the level is left (death, menu), so their effect never leaks into the next run.

### YAML options

| Option | Default | Meaning |
| --- | --- | --- |
| `death_link` | `false` | Enables DeathLink for the slot. The mod follows it by itself; generate the multiworld again after changing it. |
| `trap_percentage` | `25` | Percentage (0 to 100) of the 14 free locations filled with traps instead of Healing Embers. |

## Troubleshooting

The mod writes a log, overwritten at every launch:

```
%APPDATA%\Godot\app_userdata\Idols of Ash\ap_mod\ap_mod.log
```

Start there. Common cases:

| Symptom | Likely cause and fix |
| --- | --- |
| No status line at all, no log file | `override.cfg` is missing, misplaced, or another `override.cfg` replaced it. It must be next to the game executable. |
| `connection refused: unknown slot name` | `slot` in `ap_config.cfg` does not match the `name:` of the YAML (case sensitive). |
| `data for game 'Idols of Ash' is missing` | The APWorld is not installed on the machine that runs the server. |
| `Items without effect in ap_items.gd` (also `NO EFFECT` in the log) | An item exists in `items.py` but has no function in `ap_items.gd`, or the names differ. |
| Connected but nothing happens when picking up embers | The Normal mode must be active (the log says `inactive` otherwise), and the hooks may have been broken by a game update (`ap_data.gd` holds the script paths). |
| The difficulty screen still shows every difficulty | `replace_difficulty_menu = false`, or a game update moved a node: look for `menu:` lines in the log. |
| DeathLink does nothing | Read the `DeathLink:` lines of the log: they say whether it is active and why. The YAML needs `death_link: true` and the multiworld must be generated again after changing it. `death_link_mode = "on"` in `[gameplay]` forces it for a test. |
| The rope or the creatures are not what you expect | Press F7: it shows the active creature speed and damage, the maximum rope length and the number of Rope Extension copies. The log has the details (`difficulty:` and `ap_items:` lines). |
| Messages hidden behind the game HUD or off screen | Adjust `anchor`, `pos_y`, `font_size` in `[messages]`. The log line `display: display area = ...` gives the real size. |
| No messages at all | `enabled = false` in `[messages]`. Errors are then hidden too, but remain in the log. |
| "Invalid or missing manifest file" when generating | Use the `.apworld` built from this repository; it contains the full `archipelago.json` manifest. |

If a game update breaks things, `ap_data.gd` (node and script names) and `ap_hooks.gd` (hook logic) are the only places that know about the game's internals.

## Use of AI

This project was built with heavy AI assistance, and that should be clear to anyone using or reviewing it.

- **Most of the code was written by Claude** (Anthropic), the AI assistant, working from the maintainer's requests: the GDScript mod, the Python APWorld, the configuration template, the development tools and this documentation. Commits that contain AI-written work carry a `Co-Authored-By` trailer.

## Tools used

- [GDRE Tools](https://github.com/GDRETools/gdsdecomp) (Godot Reverse Engineering Tools, version 2.7.4): to recover the game's GDScript and scene files for **reading only**, in order to find the nodes, scripts and signals to hook. Recovered files are not part of this repository and must not be committed.
- [Visual Studio Code](https://code.visualstudio.com/): editing, testing and reviewing the files.
- [Claude](https://claude.ai) by [Anthropic](https://www.anthropic.com): AI assistant used for design discussions, code, tests and documentation (see [Use of AI](#use-of-ai)).
- [Archipelago](https://github.com/ArchipelagoMW/Archipelago) 0.6.8: the multiworld framework, its Launcher, generator and server.
- [Godot Engine](https://godotengine.org/) (the game ships a custom 4.6.3 build): runtime of the game and of the mod's GDScript.

## License

MIT License

Copyright (c) 2026 loaf

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
