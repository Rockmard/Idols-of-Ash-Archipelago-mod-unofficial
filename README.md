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
- Permanent items (longer rope, more maximum health), a filler item (full heal) and three timed or instant traps.
- Goal: cross the ending trigger at the bottom of the level. The mod reports it to the server, which can then release the remaining items (`release_mode` set to `auto`).
- Locations checked while offline are queued and sent on the next connection. Items already applied are remembered across game restarts, so traps are never replayed.
- Optional DeathLink (implemented, currently untested, disabled by default).
- Non-invasive: no game file is modified. The mod is enabled by a single `override.cfg` next to the game executable; delete that file and the game is vanilla again.

## How the randomization works

Picking up an ember or reading a shrine (or the tent text) in the game is a **location check**. Each check is sent to the server, and the server answers with the **items** that were placed in your world, possibly by other players. Items are applied in game by the mod.

The first version has **no logic**: every location is reachable from the start, and none of the items is required to finish the game (they are all classified as useful, filler or trap, never progression). The goal is simply to reach the end of the climb.

## Requirements

- Idols of Ash on Steam, **Normal mode**. The mod was developed against the build that uses Godot 4.6.3. A game update that renames internal scripts or nodes can break the hooks (see [Troubleshooting](#troubleshooting)).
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

2. Copy the folder `mod/ap_mod/` (the whole folder, with its 7 files) to the game's user data folder, so that you get:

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
3. Start the game and begin or continue a **Normal mode** run.
4. A status line appears at the top right of the screen: `AP: connected (your slot)`. Messages appear under it when you check locations or receive items.

### Keys

| Key | Action |
| --- | --- |
| F8 | (Re)connect to the server |
| F7 | Show the mod status (connection, locations checked, items received and applied) |

Both keys can be changed in `ap_config.cfg`, section `[hotkeys]`.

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
| | `death_link` | `false` | DeathLink (untested). Must also be enabled in the YAML. |
| `[messages]` | `enabled` | `true` | Master switch for on-screen messages (the status line stays). |
| | `show_*` | see file | Which categories are displayed (received items, chat, hints, ...). |
| | `anchor`, `pos_y`, `margin_x`, `width_percent`, `font_size`, `duration`, `max_lines` | see file | Position and look of the message block. |
| `[hotkeys]` | `reconnect`, `status` | `F8`, `F7` | Godot key names. |

The effect strength of each item (rope percentage, health per copy, trap damage and duration) is configured at the top of `ap_items.gd`, not in `ap_config.cfg`.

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
| Rope Extension | Permanent, useful | 6 | +10 % of the base rope length per copy (25 m base, so +2.5 m each) |
| Max HP Up | Permanent, useful | 4 | +25 maximum health per copy, and heals by the same amount when received |
| Healing Ember | Filler | drawn | Full heal |
| Hurt Trap | Trap | drawn | 25 raw damage, never lethal (leaves at least 1 HP) |
| Sluggish Trap | Trap | drawn | Walk speed x0.5 for 30 s |
| Glass Trap | Trap | drawn | Damage taken x2 for 45 s |

Timed traps are cancelled when the level is left (death, menu), so their effect never leaks into the next run.

### YAML options

| Option | Default | Meaning |
| --- | --- | --- |
| `death_link` | `false` | Enables DeathLink for the slot (also needs `death_link = true` in `ap_config.cfg`). |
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
