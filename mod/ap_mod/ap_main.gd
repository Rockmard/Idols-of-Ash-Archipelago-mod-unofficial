extends Node
## ============================================================================
## ap_main.gd : conductor of the Archipelago mod for Idols of Ash
## ============================================================================
## Loads the modules, connects the network client to the game hooks, and applies
## the received items. This is the AUTOLOAD declared in override.cfg.
##
## Mod files (all in user://ap_mod/):
##   ap_main.gd    this file (orchestration, saved state, DeathLink)
##   ap_client.gd  Archipelago protocol (WebSocket)
##   ap_hooks.gd   hooks into the game (embers, dialogues, death, ending)
##   ap_ui.gd      on-screen messages
##   ap_data.gd    links between game nodes <-> location names
##   ap_items.gd   YOUR file: the effect of every item and trap
##   ap_config.cfg settings (server, slot name, messages...)
##   ap_mod.log    log (overwritten at every launch)
##   ap_state.json saved state (items already applied, pending locations)
##
## Keys (configurable in ap_config.cfg, section [hotkeys]):
##   F8  reconnect    F7  show status
##   deathlink_test (no key by default)  simulates a received DeathLink, to test the reception path
##
## ---------------------------------------------------------------------------
## HELPERS AVAILABLE TO ap_items.gd (through `ctx.xxx`):
##   ctx.climber()                    the climber (or null)
##   ctx.game()                       the Game autoload (or null)
##   ctx.balance()                    Game.active_balance_settings (SHARED OBJECT: see ap_items.gd)
##   ctx.say(bbcode, seconds=-1)      on-screen message (BBCode: [color=#ff8080]red[/color])
##   ctx.write_log(text)              writes to ap_mod.log
##   ctx.opt(section, key, default)   reads ap_config.cfg
##   ctx.get_prop(obj, "name", default) reads a property (no error if it does not exist)
##   ctx.set_prop(obj, "name", value) writes a property (returns false + logs if missing)
##   ctx.heal_player(hp)              heal with the game's sound and icon
##   ctx.damage_player(hp, lethal)    "raw" damage (non-lethal by default: leaves 1 HP)
##   ctx.kill_player()                kills the climber
##   ctx.start_timed_effect(id, seconds, on_start, on_end)   temporary effect (traps)
##   ctx.level_ready()                true if the climber is initialised (for state items)
##   ctx.in_level()                   same + loading delay elapsed (for one-shot effects)
## ---------------------------------------------------------------------------

const MOD_VERSION := "0.3.1"
const MOD_DIR := "user://ap_mod/"
const LOG_PATH := "user://ap_mod/ap_mod.log"
const STATE_PATH := "user://ap_mod/ap_state.json"
const CFG_PATH := "user://ap_mod/ap_config.cfg"

const STATUS_CLIENT_GOAL := 30       # StatusUpdate: goal reached

var data = null          # ap_data.gd (instance)
var client = null        # ap_client.gd
var hooks = null         # ap_hooks.gd
var ui = null            # ap_ui.gd
var items = null         # ap_items.gd (may stay null if the file has an error)
var menu = null          # ap_menu.gd (optional: the vanilla menu stays if it cannot load)
var difficulty = null    # ap_difficulty.gd (optional: the vanilla Normal rules stay if it cannot load)

var cfg: ConfigFile = ConfigFile.new()

var received: Array = []             # COMPLETE list of received items (NetworkItem)
var totals: Dictionary = {}          # item name -> total quantity received
var checked_names: Dictionary = {}   # names of locations already checked (server side or by us)

var _log_file: FileAccess = null
var _state: Dictionary = {}
var _session: Dictionary = {}        # entry of _state for the current seed + slot
var _session_key: String = ""
var _dirty: bool = false
var _save_in: float = 0.0
var _queue_in: float = 0.0

var _state_handlers: Dictionary = {}   # name -> Callable(total)
var _event_handlers: Dictionary = {}   # name -> Callable() -> bool
var _timed: Dictionary = {}            # id -> {"end_ms": int, "on_end": Callable}

var _level_ready_ms: int = -1
var _inactive_notice_shown: bool = false

var _deathlink_active: bool = false
var _deathlink_reason: String = "not connected yet"   # why it is active or not (F7 and log)
var _suppress_death_send_until_ms: int = 0
var _last_deathlink_sent_time: float = -1.0
var _last_deathlink_in_ms: int = -1000000
var _deathlink_sent: int = 0        # deaths sent to the other players during this launch
var _deathlink_received: int = 0    # deaths imposed by the other players during this launch
var _deathlink_echoes: int = 0      # our own packets that came back from the server (proof that the tag works)

var _key_reconnect: int = KEY_F8
var _key_status: int = KEY_F7
var _key_deathlink_test: int = 0    # 0 = disabled (a key that kills the climber is opt-in)


# --------------------------------------------------------------------------
# Startup
# --------------------------------------------------------------------------

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	DirAccess.make_dir_recursive_absolute(MOD_DIR)
	_log_file = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if _log_file == null:
		push_warning("[AP-MOD] cannot open %s (error %d)" % [LOG_PATH, FileAccess.get_open_error()])
	else:
		push_warning("[AP-MOD] mod v%s loaded, log: %s" % [MOD_VERSION, LOG_PATH])
	write_log("Archipelago mod v%s: _init" % MOD_VERSION)


func _ready() -> void:
	var v: Dictionary = Engine.get_version_info()
	write_log("Godot %s ; game %s" % [str(v.get("string", "?")), str(ProjectSettings.get_setting("application/config/version", "?"))])
	write_log("WebSocketPeer available: %s" % str(ClassDB.class_exists("WebSocketPeer")))

	_load_config()
	_load_state()

	# --- mandatory modules --------------------------------------------------
	data = _instantiate("ap_data.gd")
	ui = _instantiate("ap_ui.gd")
	client = _instantiate("ap_client.gd")
	hooks = _instantiate("ap_hooks.gd")
	if data == null or ui == null or client == null or hooks == null:
		write_log("FATAL ERROR: a mandatory module could not be loaded. The mod is inactive.")
		push_warning("[AP-MOD] mandatory module missing or invalid: see %s" % LOG_PATH)
		return

	ui.setup(
		float(opt("messages", "duration", 6.0)),
		int(opt("messages", "max_lines", 6)),
		int(opt("messages", "font_size", 13)),
		float(opt("messages", "margin_x", 8.0)),
		float(opt("messages", "pos_y", 52.0)),
		str(opt("messages", "anchor", "top_right")),
		float(opt("messages", "width_percent", 45.0)))
	add_child(ui)
	write_log("display: " + ui.describe_layout())

	# --- network client -----------------------------------------------------
	var tags: Array = []
	client.configure(self, str(opt("connection", "server", "localhost:38281")),
		str(opt("connection", "slot", "Climber")), str(opt("connection", "password", "")),
		data.GAME_NAME, tags)
	client.auto_reconnect = bool(opt("connection", "auto_reconnect", true))
	add_child(client)
	client.state_changed.connect(_on_client_state_changed)
	client.connected.connect(_on_client_connected)
	client.connection_refused.connect(_on_connection_refused)
	client.items_received.connect(_on_items_received)
	client.locations_updated.connect(_on_locations_updated)
	client.chat_message.connect(_on_chat_message)
	client.bounced.connect(_on_bounced)

	# --- hooks into the game ------------------------------------------------
	hooks.setup(self, data)
	add_child(hooks)
	hooks.climber_ready.connect(_on_climber_ready)
	hooks.climber_left.connect(_on_climber_left)
	hooks.location_triggered.connect(_on_location_triggered)
	hooks.player_died.connect(_on_player_died)
	hooks.ending_reached.connect(_on_ending_reached)
	hooks.main_menu_ready.connect(_on_main_menu_ready)

	# --- optional modules: menu and difficulty (each one has its own error domain) ---------
	_load_menu_and_difficulty()

	# --- YOUR items file (separate error domain) ----------------------------
	_load_items_module()

	_key_reconnect = OS.find_keycode_from_string(str(opt("hotkeys", "reconnect", "F8")))
	_key_status = OS.find_keycode_from_string(str(opt("hotkeys", "status", "F7")))
	_key_deathlink_test = OS.find_keycode_from_string(str(opt("hotkeys", "deathlink_test", "")))

	_refresh_status()
	say("[color=#FFE060]Archipelago mod v%s loaded[/color]  (F8: reconnect, F7: status)" % MOD_VERSION, 8.0)

	if bool(opt("connection", "auto_connect", true)):
		client.start()


func _exit_tree() -> void:
	if _dirty:
		_save_state()


func _load_config() -> void:
	var err := cfg.load(CFG_PATH)
	if err != OK:
		write_log("ap_config.cfg not found or unreadable (error %d): default values" % err)
	else:
		write_log("ap_config.cfg loaded")


## Reads a setting from ap_config.cfg. Always convert the result: bool(...), int(...), float(...), str(...).
func opt(section: String, key: String, default_value = null):
	return cfg.get_value(section, key, default_value)


func _load_script(file_name: String) -> Script:
	var path := MOD_DIR + file_name
	if not FileAccess.file_exists(path):
		write_log("file not found: %s" % path)
		return null
	var s: Variant = load(path)
	if s == null or not (s is Script) or not (s as Script).can_instantiate():
		write_log("script %s does not load (syntax error? see godot.log)" % file_name)
		return null
	return s as Script


func _instantiate(file_name: String):
	var s := _load_script(file_name)
	if s == null:
		return null
	return s.new()


func _load_menu_and_difficulty() -> void:
	if bool(opt("menu", "replace_difficulty_menu", true)):
		menu = _instantiate("ap_menu.gd")
		if menu != null:
			menu.setup(self)
		else:
			write_log("ap_menu.gd could not be loaded: the vanilla difficulty menu stays as is")
	else:
		write_log("menu: replace_difficulty_menu = false, vanilla menu kept")
	difficulty = _instantiate("ap_difficulty.gd")
	if difficulty != null:
		difficulty.setup(self)
	else:
		write_log("ap_difficulty.gd could not be loaded: the vanilla Normal rules stay as is")


func _on_main_menu_ready(m) -> void:
	write_log("menu: main menu detected")
	if menu != null:
		menu.customize(m)


func _load_items_module() -> void:
	items = _instantiate("ap_items.gd")
	if items == null:
		say("[color=#FF6060]ap_items.gd: load error. Items will have NO effect (see ap_mod.log).[/color]", 15.0)
		return
	items.setup(self)
	_state_handlers = items.get_state_items()
	_event_handlers = items.get_event_items()
	write_log("ap_items.gd loaded: %d state items, %d event items" % [_state_handlers.size(), _event_handlers.size()])


# --------------------------------------------------------------------------
# Log and messages
# --------------------------------------------------------------------------

func write_log(msg: String) -> void:
	if _log_file == null:
		return
	_log_file.store_line("[%s t=%d] %s" % [Time.get_datetime_string_from_system(), Time.get_ticks_msec(), msg])
	_log_file.flush()


## On-screen message (BBCode). seconds <= 0: default duration from ap_config.cfg.
## If [messages] enabled = false: no message at all (the "AP: connected" status line stays, it does not go through here).
func say(bbcode: String, seconds: float = -1.0) -> void:
	if not bool(opt("messages", "enabled", true)):
		return
	if ui != null:
		ui.add_message(bbcode, seconds)


func esc(s: String) -> String:
	return s.replace("[", "[lb]")


func _refresh_status() -> void:
	if ui == null or client == null:
		return
	var who := ""
	if client.is_online():
		who = " (%s)" % esc(client.slot_name)
	ui.set_status("[color=%s]AP: %s%s[/color]" % [client.status_color(), client.describe_state(), who])


# --------------------------------------------------------------------------
# Access to the game (helpers for ap_items.gd)
# --------------------------------------------------------------------------

func game() -> Node:
	return get_node_or_null("/root/Game")


func climber() -> Node:
	var g := game()
	if g == null:
		return null
	var c: Variant = g.get("climber")
	if is_instance_valid(c):
		return c as Node
	return null


func balance():
	var g := game()
	if g == null:
		return null
	var b: Variant = g.get("active_balance_settings")
	if is_instance_valid(b):
		return b
	return null


func get_prop(obj, prop: String, default_value = null):
	if obj == null or not is_instance_valid(obj):
		return default_value
	if not (prop in obj):
		return default_value
	return obj.get(prop)


func set_prop(obj, prop: String, value) -> bool:
	if obj == null or not is_instance_valid(obj):
		return false
	if not (prop in obj):
		write_log("set_prop: missing property '%s'" % prop)
		return false
	obj.set(prop, value)
	return true


## True if we are in the Normal campaign (or if ap_config.cfg allows the other modes).
func is_active() -> bool:
	var g := game()
	if g == null:
		return false
	if not bool(opt("gameplay", "only_normal_campaign", true)):
		return true
	if not g.has_method("is_in_normal_campaign"):
		return false
	return bool(g.call("is_in_normal_campaign"))


## True if a climber is fully initialised (enough for STATE items: max HP, rope...).
func level_ready() -> bool:
	return _level_ready_ms >= 0 and climber() != null


## True if the climber has been ready FOR LONG ENOUGH (black screen at the start of the level is over).
## Used for one-shot effects (heals, traps) so that they are not lost during loading.
func in_level() -> bool:
	if not level_ready():
		return false
	return Time.get_ticks_msec() - _level_ready_ms > int(float(opt("gameplay", "settle_seconds", 1.5)) * 1000.0)


func heal_player(amount: float) -> bool:
	var c := climber()
	if c == null:
		return false
	c.call("heal", amount)
	var g := game()
	if g != null:
		var audio: Variant = g.get("audio")
		if is_instance_valid(audio) and audio.has_method("play_player_healed"):
			audio.call("play_player_healed")
	var hud: Variant = c.get("hud")
	if is_instance_valid(hud) and hud.has_method("on_game_healed"):
		hud.call("on_game_healed")
	return true


## Removes `amount` HP (raw value, without the game's x0.5 nor the difficulty multiplier).
## lethal = false: always leaves at least 1 HP (a trap does not kill).
func damage_player(amount: float, lethal: bool = false) -> bool:
	var c := climber()
	if c == null:
		return false
	var hp := float(c.get("health"))
	var new_hp := hp - amount
	if not lethal:
		new_hp = maxf(1.0, new_hp)
	if lethal and new_hp <= 0.0:
		return kill_player()
	c.set("health", new_hp)
	var g := game()
	if g != null:
		var audio: Variant = g.get("audio")
		if is_instance_valid(audio) and audio.has_method("play_player_damaged_sfx_small"):
			audio.call("play_player_damaged_sfx_small")
	return true


## Kills the climber through the game's own damage code. Returns true only if the death really started.
## The game ignores a lethal blow during a scene transition or the ending (Climber.took_lethal_damage): in that
## case the health is put back, otherwise the climber would stay alive at 0 HP.
func kill_player() -> bool:
	var c := climber()
	if c == null:
		return false
	if bool(c.get("lethalDamageHandled")) or bool(c.get("prevent_player_death")):
		return false
	var hp_before := float(c.get("health"))
	c.call("take_damage", 1.0e9)
	if not bool(c.get("lethalDamageHandled")) and float(c.get("health")) > 0.0:
		# Damage multiplier too low: force it.
		c.set("health", 0.0)
		c.call("took_lethal_damage")
	if bool(c.get("lethalDamageHandled")):
		return true
	c.set("health", hp_before)
	return false


# --------------------------------------------------------------------------
# Temporary effects (traps). An effect is CANCELLED when leaving the level.
# --------------------------------------------------------------------------

## id: unique name (e.g. "weak_rope"). If the effect is already active, its duration is EXTENDED (not stacked).
## on_start / on_end: Callable without arguments. Time keeps running even if the game is paused.
func start_timed_effect(id: String, seconds: float, on_start: Callable, on_end: Callable) -> void:
	var end_ms := Time.get_ticks_msec() + int(seconds * 1000.0)
	if _timed.has(id):
		_timed[id]["end_ms"] = end_ms
		return
	on_start.call()
	_timed[id] = {"end_ms": end_ms, "on_end": on_end}


func _tick_timed_effects() -> void:
	if _timed.is_empty():
		return
	var now := Time.get_ticks_msec()
	for id in _timed.keys():
		if now >= int(_timed[id]["end_ms"]):
			var on_end: Callable = _timed[id]["on_end"]
			_timed.erase(id)
			on_end.call()


func end_all_timed_effects() -> void:
	for id in _timed.keys():
		var on_end: Callable = _timed[id]["on_end"]
		_timed.erase(id)
		on_end.call()


# --------------------------------------------------------------------------
# Saved state (ap_state.json)
# --------------------------------------------------------------------------

func _load_state() -> void:
	_state = {"version": 1, "sessions": {}, "offline_pending": []}
	if not FileAccess.file_exists(STATE_PATH):
		return
	var f := FileAccess.open(STATE_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary and parsed.get("sessions") is Dictionary:
		_state = parsed
		if not (_state.get("offline_pending") is Array):
			_state["offline_pending"] = []
	else:
		write_log("ap_state.json unreadable: starting from an empty state")


func _save_state() -> void:
	var f := FileAccess.open(STATE_PATH, FileAccess.WRITE)
	if f == null:
		write_log("cannot write ap_state.json (error %d)" % FileAccess.get_open_error())
		return
	f.store_string(JSON.stringify(_state, "\t"))
	f.close()
	_dirty = false


func _mark_dirty() -> void:
	if not _dirty:
		_dirty = true
		_save_in = 1.0


## A "session" = one seed + one slot name. Switching to another multiworld starts from scratch.
func _enter_session() -> void:
	_session_key = "%s|%s" % [client.seed_name, client.slot_name]
	var sessions: Dictionary = _state["sessions"]
	if not sessions.has(_session_key):
		sessions[_session_key] = {"processed": 0, "pending_locations": [], "goal": false}
	_session = sessions[_session_key]
	_session["processed"] = int(_session.get("processed", 0))
	if not (_session.get("pending_locations") is Array):
		_session["pending_locations"] = []
	# Locations checked offline, before any connection, join this session.
	var offline: Array = _state["offline_pending"]
	for n in offline:
		if not (_session["pending_locations"] as Array).has(n):
			(_session["pending_locations"] as Array).append(n)
	offline.clear()
	_mark_dirty()
	write_log("session: %s (items already processed: %d)" % [_session_key, int(_session["processed"])])


# --------------------------------------------------------------------------
# Main loop
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if client == null:
		return
	# every frame: both are very cheap and must react before the level is built
	if menu != null:
		menu.tick()
	if difficulty != null:
		difficulty.tick(delta)
	_queue_in -= delta
	if _queue_in <= 0.0:
		_queue_in = 0.25
		_process_received_queue()
		_tick_timed_effects()
		if client.is_retrying():
			_refresh_status()
	if _dirty:
		_save_in -= delta
		if _save_in <= 0.0:
			_save_state()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if _key_reconnect != 0 and key.keycode == _key_reconnect:
		say("[color=#FFE060]AP: reconnecting...[/color]", 3.0)
		client.start()
	elif _key_status != 0 and key.keycode == _key_status:
		_show_status()
	elif _key_deathlink_test != 0 and key.keycode == _key_deathlink_test:
		_test_deathlink()


func _show_status() -> void:
	var total_locations: int = data.EMBER_LOCATIONS.size() + data.DIALOGUE_LOCATIONS.size()
	write_log("F7: state=%s, active=%s, ready=%s, locations=%d/%d, pending=%d, received=%d, applied=%d" % [
		client.describe_state(), str(is_active()), str(in_level()), checked_names.size(), total_locations,
		_pending_count(), received.size(), int(_session.get("processed", 0))])
	say("[color=#FFE060]--- Archipelago mod status ---[/color]", 8.0)
	say("Connection: [color=%s]%s[/color]  | server: %s  | slot: %s" % [
		client.status_color(), client.describe_state(), esc(client.server_text), esc(client.slot_name)], 8.0)
	say("Mod active: %s  | climber ready: %s" % [str(is_active()), str(in_level())], 8.0)
	say("DeathLink: %s  | sent %d  | received %d  | own packets back %d" % [
		"active" if _deathlink_active else "inactive", _deathlink_sent, _deathlink_received, _deathlink_echoes], 8.0)
	write_log("F7: DeathLink: %s (%s)" % ["active" if _deathlink_active else "inactive", _deathlink_reason])
	if difficulty != null:
		say("Difficulty: %s" % esc(difficulty.describe_short()), 8.0)
		write_log("F7: difficulty: " + difficulty.describe())
	_show_world_status()
	say("Locations checked: %d / %d  | pending: %d" % [
		checked_names.size(), total_locations, _pending_count()], 8.0)
	say("Items received: %d  | applied: %d" % [received.size(), int(_session.get("processed", 0))], 8.0)


## Second half of the F7 report: what the game is really using right now (used by the in-game test plan).
## On screen it stays short (3 lines); the log has the details (creature positions).
func _show_world_status() -> void:
	var g := game()
	if g == null:
		return
	var b = balance()
	var c := climber()
	var line1 := "Creatures: "
	var centipedes: Variant = g.get("centipedes")
	if centipedes is Array:
		var list: Array = centipedes as Array
		line1 += "%d alive" % list.size()
		var closest := _log_creature_positions(list)
		if closest >= 0.0:
			line1 += " (closest pair %.1f m)" % closest
	else:
		line1 += "?"
	if b != null:
		line1 += "  | speed %s/%s  | damage x%s" % [
			str(get_prop(b, "centipede_movement_speed_close", "?")),
			str(get_prop(b, "centipede_movement_speed_far", "?")),
			str(get_prop(b, "damage_multiplier", "?"))]
	else:
		line1 += "  | no active balance settings (menu?)"
	say(line1, 8.0)
	write_log("F7: " + line1)
	if c != null:
		var rs = get_prop(get_prop(c, "Rope", null), "_settings", null)
		var max_len: float = float(get_prop(rs, "ropeLengthMax", -1.0))
		var line2 := "Rope: max %.2f m  | Rope Extension copies: %d" % [max_len, int(totals.get("Rope Extension", 0))]
		say(line2, 8.0)
		write_log("F7: " + line2)


## Writes the position of every creature to the log and returns the distance between the two closest
## ones (-1 if fewer than two). A distance close to 0 means two creatures are stacked on each other.
func _log_creature_positions(list: Array) -> float:
	var closest := -1.0
	for i in range(list.size()):
		var a: Variant = list[i]
		if not is_instance_valid(a) or not (a is Node3D):
			continue
		var pa: Vector3 = (a as Node3D).global_position
		write_log("F7: creature %d at (%.1f, %.1f, %.1f)" % [i, pa.x, pa.y, pa.z])
		for j in range(i + 1, list.size()):
			var b: Variant = list[j]
			if not is_instance_valid(b) or not (b is Node3D):
				continue
			var d: float = pa.distance_to((b as Node3D).global_position)
			if closest < 0.0 or d < closest:
				closest = d
	return closest


func _pending_count() -> int:
	var n := (_state["offline_pending"] as Array).size()
	if not _session.is_empty():
		n += (_session["pending_locations"] as Array).size()
	return n


# --------------------------------------------------------------------------
# Network client events
# --------------------------------------------------------------------------

func _on_client_state_changed(_new_state) -> void:
	_refresh_status()


func _on_connection_refused(errors) -> void:
	_refresh_status()
	say("[color=#FF6060]AP: connection refused: %s[/color]" % esc(_explain_refusal(errors)), 15.0)
	say("Check ap_config.cfg (server, slot, password), then press F8.", 15.0)


## Translates the server error codes (ConnectionRefused) into understandable sentences.
func _explain_refusal(errors) -> String:
	var out: Array = []
	for e in errors:
		match str(e):
			"InvalidSlot":
				out.append("unknown slot name (slot setting)")
			"InvalidGame":
				out.append("this slot is not a '%s' slot" % data.GAME_NAME)
			"InvalidPassword":
				out.append("wrong password (password setting)")
			"IncompatibleVersion":
				out.append("incompatible protocol version")
			"InvalidItemsHandling":
				out.append("invalid items_handling")
			_:
				out.append(str(e))
	return ", ".join(out)


func _on_client_connected() -> void:
	_refresh_status()
	if not client.has_own_datapackage():
		say("[color=#FF6060]AP: data for game '%s' is missing. Is the APWorld installed for the server?[/color]" % data.GAME_NAME, 15.0)
	_enter_session()
	_audit_items()
	# The server sends the COMPLETE item list after "Connected". Forget the list of the previous connection
	# first: if this is ANOTHER multiworld that has no item for us yet, no ReceivedItems packet comes and the
	# old items (state items such as Rope Extension, and events such as traps) would be applied again.
	# No apply_state_items() here: with zero totals it would briefly lower max HP of a same-seed reconnection.
	received.clear()
	totals.clear()
	checked_names.clear()
	for id in client.checked_locations.keys():
		var n: String = client.location_id_to_name(int(id))
		if n != "":
			checked_names[n] = true
	say("[color=#60FF60]Connected to Archipelago[/color] as [color=%s]%s[/color]" % [
		client.player_color(client.slot), esc(client.slot_name)])
	_flush_pending_locations()
	if bool(_session.get("goal", false)):
		client.send_status(STATUS_CLIENT_GOAL)
	_setup_deathlink()


## Compares the APWorld items (DataPackage) with the functions of ap_items.gd.
## An APWorld item without a function would be received but have NO effect.
func _audit_items() -> void:
	if items == null or not client.has_own_datapackage():
		return
	var dp: Dictionary = client.datapackages[data.GAME_NAME]
	var missing: Array = []
	for n in (dp["item_ids"] as Dictionary).keys():
		if not _state_handlers.has(n) and not _event_handlers.has(n):
			missing.append(str(n))
	var unknown: Array = []
	for n in _state_handlers.keys() + _event_handlers.keys():
		if not (dp["item_ids"] as Dictionary).has(n):
			unknown.append(str(n))
	if not missing.is_empty():
		write_log("AUDIT: APWorld items with NO EFFECT in ap_items.gd: %s" % str(missing))
		say("[color=#FFA040]Items without effect in ap_items.gd: %s[/color]" % esc(", ".join(missing)), 12.0)
	if not unknown.is_empty():
		write_log("AUDIT: functions in ap_items.gd whose name does not exist in the APWorld: %s" % str(unknown))


## DeathLink is decided by the YAML of the seed (slot_data["death_link"]), unless ap_config.cfg
## [gameplay] death_link_mode says otherwise:
##   "auto" (default): follow the YAML;  "off": never take part;  "on": take part even if the YAML says no
##   (to test without regenerating the multiworld).
## The decision and its reason are always written to the log: a silent "inactive" hid the cause of the
## first failed test (it needed the YAML AND a second switch in ap_config.cfg).
func _setup_deathlink() -> void:
	var mode := str(opt("gameplay", "death_link_mode", "auto")).strip_edges().to_lower()
	if mode != "auto" and mode != "on" and mode != "off":
		write_log("DeathLink: unknown death_link_mode '%s' (expected auto, on or off): using auto" % mode)
		mode = "auto"
	var in_yaml: bool = bool(client.slot_data.get("death_link", false))
	var want: bool = in_yaml
	var reason := "enabled by the YAML of this seed (death_link: true)"
	if mode == "off":
		want = false
		reason = "disabled by death_link_mode = off in ap_config.cfg"
	elif mode == "on":
		want = true
		reason = "forced by death_link_mode = on in ap_config.cfg (the YAML says %s)" % str(in_yaml)
	elif not in_yaml:
		reason = "disabled: the YAML of this seed has death_link: false (change it and regenerate the multiworld, or use death_link_mode = on to test)"
	# The server only sends us the Bounce packets of the tags we announce.
	var t: Array = client.tags.duplicate()
	var has_tag: bool = t.has("DeathLink")
	if want and not has_tag:
		t.append("DeathLink")
		client.send_connect_update(t)
	elif not want and has_tag:
		t.erase("DeathLink")
		client.send_connect_update(t)
	_deathlink_active = want
	_deathlink_reason = reason
	write_log("DeathLink: %s (mode=%s, YAML death_link=%s)" % [reason, mode, str(in_yaml)])
	if want:
		say("[color=#FA8072]DeathLink active[/color]", 8.0)
	elif mode == "off" and in_yaml:
		say("DeathLink: off (death_link_mode in ap_config.cfg)", 8.0)


func _on_locations_updated() -> void:
	# A location was checked elsewhere (release, server command...).
	for id in client.checked_locations.keys():
		var n: String = client.location_id_to_name(int(id))
		if n != "":
			checked_names[n] = true


func _on_items_received(index: int, new_items: Array) -> void:
	if _session.is_empty():
		return
	if index == 0:
		received = new_items.duplicate()
	elif index == received.size():
		received.append_array(new_items)
	else:
		write_log("ReceivedItems: unexpected index %d (I have %d): requesting Sync" % [index, received.size()])
		client.send_sync()
		return
	if int(_session["processed"]) > received.size():
		# The server has FEWER items than we already processed: it was reset
		# (.apsave file deleted). Start from zero so that new items are not ignored.
		write_log("server has fewer items (%d) than processed (%d): counter reset to 0" % [received.size(), int(_session["processed"])])
		_session["processed"] = 0
		_mark_dirty()
	_recompute_totals()
	apply_state_items()
	write_log("items received: %d in total" % received.size())


func _recompute_totals() -> void:
	totals.clear()
	for ni in received:
		var n := _item_name_of(ni)
		totals[n] = int(totals.get(n, 0)) + 1


func _item_name_of(ni: Dictionary) -> String:
	var id := int(ni.get("item", 0))
	var n: String = client.item_id_to_name(id)
	if n == "":
		n = "Item #%d" % id
	return n


# --------------------------------------------------------------------------
# Server messages (PrintJSON)
# --------------------------------------------------------------------------

func _on_chat_message(kind: String, bb: String, plain: String, packet: Dictionary) -> void:
	write_log("server[%s] %s" % [kind, plain])
	var do_show := false
	match kind:
		"ItemSend":
			var receiving := int(packet.get("receiving", -1))
			var sender := -1
			var item_info: Variant = packet.get("item", null)
			if item_info is Dictionary:
				sender = int(item_info.get("player", -1))
			if receiving == client.slot:
				do_show = false   # already announced when the item is delivered (see _deliver)
			elif sender == client.slot:
				do_show = bool(opt("messages", "show_item_sends", true))
			else:
				do_show = bool(opt("messages", "show_others_item_sends", false))
		"Chat", "ServerChat":
			do_show = bool(opt("messages", "show_chat", true))
		"Hint":
			do_show = bool(opt("messages", "show_hints", true))
		"Join", "Part", "TagsChanged":
			do_show = bool(opt("messages", "show_join_part", false))
		"CommandResult", "AdminCommandResult", "Tutorial":
			do_show = bool(opt("messages", "show_command_results", true))
		"Goal", "Release", "Collect":
			do_show = bool(opt("messages", "show_goal_release", true))
		"Countdown":
			do_show = true
		_:
			do_show = bool(opt("messages", "show_other", true))
	if do_show:
		say(bb)


# --------------------------------------------------------------------------
# Locations: game -> server
# --------------------------------------------------------------------------

func _on_location_triggered(kind: String, key: String) -> void:
	var loc_name := ""
	if kind == "ember":
		loc_name = str(data.EMBER_LOCATIONS.get(key, ""))
	else:
		loc_name = str(data.DIALOGUE_LOCATIONS.get(key, ""))
	if loc_name == "":
		write_log("location ignored (%s '%s' is not in ap_data.gd)" % [kind, key])
		return
	if not is_active():
		return
	_check_location(loc_name)


func _check_location(loc_name: String) -> void:
	if checked_names.has(loc_name):
		return   # already done (embers respawn every time the level is reloaded)
	checked_names[loc_name] = true
	if client.is_online():
		var id: int = client.location_name_to_id(loc_name)
		if id < 0:
			write_log("location unknown to the server: '%s' (APWorld different from ap_data.gd?)" % loc_name)
			say("[color=#FF6060]Location unknown to the server: %s[/color]" % esc(loc_name), 10.0)
			return
		client.send_location_checks([id])
		write_log("location sent: %s (%d)" % [loc_name, id])
		say("[color=#00FF7F]Location checked[/color]: %s" % esc(loc_name))
	else:
		_add_pending(loc_name)
		write_log("offline: location queued: %s" % loc_name)
		say("[color=#FFA040]Offline: %s will be sent on connection[/color]" % esc(loc_name))


func _add_pending(loc_name: String) -> void:
	var target: Array = _state["offline_pending"]
	if not _session.is_empty():
		target = _session["pending_locations"]
	if not target.has(loc_name):
		target.append(loc_name)
		_mark_dirty()


func _flush_pending_locations() -> void:
	var ids: Array = []
	var names: Array = []
	for n in (_session["pending_locations"] as Array):
		var id: int = client.location_name_to_id(str(n))
		if id < 0:
			write_log("pending location unknown to the server, dropped: %s" % str(n))
			continue
		checked_names[str(n)] = true
		ids.append(id)
		names.append(str(n))
	(_session["pending_locations"] as Array).clear()
	_mark_dirty()
	if not ids.is_empty():
		client.send_location_checks(ids)
		write_log("pending locations sent: %s" % str(names))
		say("[color=#00FF7F]%d location(s) sent[/color] after reconnection" % ids.size())
	# Locations already checked on the server side are resent harmlessly (duplicates are ignored).


# --------------------------------------------------------------------------
# Goal
# --------------------------------------------------------------------------

func _on_ending_reached() -> void:
	if not is_active():
		return
	write_log("GOAL: ending trigger crossed")
	say("[color=#FFE060]Goal reached![/color]", 10.0)
	if not _session.is_empty():
		_session["goal"] = true
		_mark_dirty()
	if client.is_online():
		client.send_status(STATUS_CLIENT_GOAL)
	# Offline: the status will be resent on the next connection (see _on_client_connected).


# --------------------------------------------------------------------------
# Climber: spawn and departure
# --------------------------------------------------------------------------

func _on_climber_ready(c) -> void:
	_level_ready_ms = Time.get_ticks_msec()
	if difficulty != null:
		difficulty.on_level_started()
	if not is_active():
		write_log("climber ready outside the Normal campaign: the mod stays inactive for this level")
		if not _inactive_notice_shown:
			_inactive_notice_shown = true
			say("[color=#FFA040]AP inactive: the mod only handles the Normal campaign[/color]", 8.0)
		return
	_inactive_notice_shown = false
	write_log("climber ready: applying state items")
	if items != null:
		items.on_level_loaded(c)
	apply_state_items()


func _on_climber_left() -> void:
	_level_ready_ms = -1
	if difficulty != null:
		difficulty.on_level_ended()
	end_all_timed_effects()
	if items != null:
		items.on_level_unloaded()


# --------------------------------------------------------------------------
# Received items: application
# --------------------------------------------------------------------------

## STATE items: recomputed from the received TOTAL. Idempotent: can be called as many times as you like.
func apply_state_items() -> void:
	if items == null or not level_ready() or not is_active():
		return
	for iname in _state_handlers.keys():
		var cb: Callable = _state_handlers[iname]
		if not cb.is_valid():
			write_log("invalid state handler: %s (function missing from ap_items.gd?)" % str(iname))
			continue
		cb.call(int(totals.get(iname, 0)))


## EVENT items: processed one by one, in order, EXACTLY ONCE each
## (the "processed" counter is saved: a trap is not replayed on reconnection).
func _process_received_queue() -> void:
	if _session.is_empty() or received.is_empty():
		return
	if not in_level() or not is_active():
		return
	var processed := int(_session["processed"])
	var guard := 0
	while processed < received.size() and guard < 20:
		var ni: Dictionary = received[processed]
		if not _deliver(_item_name_of(ni), ni):
			break   # the effect cannot be applied now: we will try again
		processed += 1
		guard += 1
		_session["processed"] = processed
		_mark_dirty()
	if guard > 0:
		apply_state_items()


## Returns false if the item must be retried later (the handler returned false).
func _deliver(iname: String, ni: Dictionary) -> bool:
	if _event_handlers.has(iname):
		var cb: Callable = _event_handlers[iname]
		if cb.is_valid():
			var res: Variant = cb.call()
			if res is bool and res == false:
				return false
		else:
			write_log("invalid event handler: %s (function missing from ap_items.gd?)" % iname)
	elif _state_handlers.has(iname):
		pass   # applied by apply_state_items()
	else:
		write_log("item with NO EFFECT defined in ap_items.gd: %s" % iname)
	_announce_received(iname, ni)
	return true


func _announce_received(iname: String, ni: Dictionary) -> void:
	write_log("item delivered: %s (from %s)" % [iname, client.player_name(int(ni.get("player", 0)))])
	if not bool(opt("messages", "show_received_items", true)):
		return
	var sender := int(ni.get("player", 0))
	var flags := int(ni.get("flags", 0))
	var from_text := ""
	if sender == client.slot:
		from_text = "(found by you)"
	else:
		from_text = "from [color=%s]%s[/color]" % [client.player_color(sender), esc(client.player_name(sender))]
	say("[color=#60FF60]Received:[/color] [color=%s]%s[/color] %s" % [client.flag_color(flags), esc(iname), from_text], 8.0)


# --------------------------------------------------------------------------
# Death and DeathLink (ap_config.cfg [gameplay] death_link_mode; by default the YAML of the seed decides)
# --------------------------------------------------------------------------

func _on_player_died() -> void:
	if not is_active() or not _deathlink_active:
		return
	if Time.get_ticks_msec() < _suppress_death_send_until_ms:
		# This death comes from a received DeathLink: do not send it back (anti-echo).
		_suppress_death_send_until_ms = 0
		write_log("DeathLink: this death was imposed by another player, not sent back")
		return
	if not client.is_online():
		write_log("DeathLink: death not sent, not connected to the server")
		return
	var t := Time.get_unix_time_from_system()
	_last_deathlink_sent_time = t
	var cause := "%s fell into the ash." % client.slot_name
	client.send_bounce(["DeathLink"], {"time": t, "source": client.slot_name, "cause": cause})
	_deathlink_sent += 1
	write_log("DeathLink sent: %s (time %.4f)" % [cause, t])
	say("[color=#FA8072]DeathLink sent[/color]", 5.0)


func _on_bounced(packet: Dictionary) -> void:
	var packet_tags: Variant = packet.get("tags", [])
	if not (packet_tags is Array) or not (packet_tags as Array).has("DeathLink"):
		return
	var d: Variant = packet.get("data", {})
	if not (d is Dictionary):
		write_log("DeathLink: packet without data ignored")
		return
	var t := float(d.get("time", 0.0))
	var source := str(d.get("source", "?"))
	var cause := str(d.get("cause", ""))
	# Anti-echo: the server also sends our own Bounce back to us (we carry the tag too). It is ours if the
	# source is our slot, or if its time is ours. The time alone is not trusted to the last digit: the JSON
	# of the game writes only a few decimals, and two of our own deaths can never be 50 ms apart.
	if source == client.slot_name or (_last_deathlink_sent_time >= 0.0 and absf(t - _last_deathlink_sent_time) < 0.05):
		_deathlink_echoes += 1
		write_log("DeathLink: our own packet came back from the server (ignored): the tag works and the round trip is fine")
		return
	if not _deathlink_active:
		write_log("DeathLink received from %s ignored: DeathLink is inactive here (%s)" % [source, _deathlink_reason])
		return
	if not is_active():
		write_log("DeathLink received from %s ignored: not in the Normal campaign" % source)
		return
	var now := Time.get_ticks_msec()
	var cooldown_ms := int(float(opt("gameplay", "death_link_cooldown", 10.0)) * 1000.0)
	if now - _last_deathlink_in_ms < cooldown_ms:
		write_log("DeathLink received from %s ignored (cooldown)" % source)
		return
	var c := climber()
	if c == null or not in_level():
		write_log("DeathLink received from %s ignored (no active climber)" % source)
		return
	if bool(c.get("prevent_player_death")) or bool(get_prop(game(), "player_waiting_for_respawn", false)):
		write_log("DeathLink received from %s ignored (the climber cannot die now)" % source)
		return
	if not kill_player():
		write_log("DeathLink received from %s: the game did not let the climber die (scene transition?)" % source)
		return
	# Only now: a failed kill must neither start the cooldown nor hide the next real death.
	_last_deathlink_in_ms = now
	_suppress_death_send_until_ms = now + 5000
	_deathlink_received += 1
	write_log("DeathLink received from %s: %s" % [source, cause])
	say("[color=#FA8072]DeathLink: %s[/color]" % esc(cause if cause != "" else source), 8.0)


## Test key ([hotkeys] deathlink_test): feeds the real reception path with a packet from a made-up player,
## without the network. It kills the climber, so it is disabled unless the key is set in ap_config.cfg.
func _test_deathlink() -> void:
	write_log("DeathLink test key: simulating a DeathLink received from another player")
	if not _deathlink_active:
		write_log("DeathLink test: nothing done, DeathLink is inactive (%s)" % _deathlink_reason)
		say("[color=#FFA040]DeathLink test: DeathLink is inactive, see ap_mod.log[/color]", 8.0)
		return
	_on_bounced({"cmd": "Bounced", "tags": ["DeathLink"], "data": {
		"time": Time.get_unix_time_from_system(), "source": "TEST", "cause": "Simulated DeathLink (test key)"}})
