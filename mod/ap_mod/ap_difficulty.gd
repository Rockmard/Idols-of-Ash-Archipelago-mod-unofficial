extends RefCounted
## ============================================================================
## ap_difficulty.gd : the "Archipelago difficulty" (a harder Normal campaign)
## ============================================================================
## Why we modify the Normal settings instead of creating a new difficulty:
## the game only saves at shrines, loads that save, and keeps the shrines alive when
##     Game.active_balance_settings == Game.normal_balance_settings   (and the scene is FogLands)
## (see Game.is_in_normal_campaign()). The Nightmare settings are another object, which is why
## Nightmare has no checkpoints. So the harder rules are written INTO the Normal settings object
## while an Archipelago run is going on, and the original values are written back as soon as the
## player is back in the menu. The object is never saved to disk by the game, so even a crash
## cannot make the change permanent.
##
## When it applies: tick() is called every frame by ap_main.gd and applies the values as soon as
## the game is in a Normal campaign run (not in the Sandbox), which happens during the 2 seconds
## of black transition that follow a click on "Archipelago" or "Continue", i.e. BEFORE the level and
## its creatures are created (they read these values in their own _ready). It restores the original
## values when the game leaves the Normal campaign (the menu sets the active settings to null).
##
## What it changes (ap_config.cfg, section [difficulty]; the game's own presets for reference):
##                                   Normal   Nightmare   Unleashed (Sandbox)
##   additional_centipedes           0        0           0
##   centipede_speed_close           6        8           16
##   centipede_speed_far             12       16          32
##   centipede_stamina_regen_rate    0.007    0.05        0.25
##   centipede_starts_at_full_stamina false   true        true
##   centipede_can_go_after_claw     false    true        true
##   damage_multiplier               100      100         170
## EXTRA CREATURES. The game clones a creature by itself (world_environment.gd) when
##     creatures alive < creatures in the level + additional_centipedes,
## with a 0.1 % chance PER FRAME: about 8 s at 120 FPS, 17 s at 60 FPS, and every extra one arrives almost
## at once. That is far too fast and depends on the frame rate. So the mod keeps the game's
## additional_centipedes at 0 and RAISES it by one, in seconds, when it is time:
##   - the first extra is released once `extra_creature_first_delay_seconds` of the RUN have been played. The clock
##     keeps running through deaths (the level is rebuilt at each death and the extras are gone, but dying
##     must not let the player escape them); it restarts when the run restarts (main menu, pause-menu Restart);
##   - the next one `extra_creature_interval_seconds` after the previous clone has really appeared;
##   - never while the player is closer than `extra_creature_min_player_distance` to a spawn point,
##     nor while a creature is closer than `extra_creature_min_distance` to a spawn point (the game
##     puts the clone at the start position of a random creature: that would stack the two).
## The clone itself is still created and placed by the game. The per-level counters restart at each spawn (death,
## Continue) because the extras are gone; the run clock that the first delay is counted on does not.
##
## The reduced starting rope is NOT handled here, it is part of the Rope Extension item (ap_items.gd).

# [config key, property of MapBalanceSettings, kind, default value]
const SETTINGS := [
	["additional_centipedes", "additional_centipedes", "int", 2],
	["centipede_speed_close", "centipede_movement_speed_close", "float", 8.0],
	["centipede_speed_far", "centipede_movement_speed_far", "float", 16.0],
	["centipede_stamina_regen_rate", "centipede_stamina_regen_rate", "float", 0.05],
	["centipede_starts_at_full_stamina", "centipede_starts_at_full_stamina", "bool", true],
	["centipede_can_go_after_claw", "centipede_can_go_after_claw", "bool", true],
	["damage_multiplier", "damage_multiplier", "float", 100.0],
]

var ctx = null

var _enabled: bool = true
var _applied: bool = false
var _originals: Dictionary = {}     # property name -> value before we changed it
var _target = null                  # the MapBalanceSettings object we changed
var _summary: String = ""

# extra creatures (see the header)
var _extra_target: int = 0          # wanted by the configuration
var _extra_released: int = 0        # written into the game's additional_centipedes during this level
var _extra_pending: bool = false    # released, the clone has not appeared yet
var _level_active: bool = false
var _level_seconds: float = 0.0     # seconds played in THIS level (restarts at each spawn)
var _run_seconds: float = 0.0       # seconds played in the whole RUN: dying does not reset it
var _last_game_run_time: float = 0.0
var _next_release_at: float = 0.0   # in run seconds
var _base_count: int = -1           # creatures the level itself has (without clones)
var _gate_reason: String = ""       # why the next release is blocked (for F7 and the log)


func setup(p_ctx) -> void:
	ctx = p_ctx
	_enabled = bool(ctx.opt("difficulty", "enabled", true))
	ctx.write_log("difficulty: %s" % ("enabled" if _enabled else "disabled in ap_config.cfg"))


func is_applied() -> bool:
	return _applied


## One line for the log (F7).
func describe() -> String:
	if not _enabled:
		return "disabled"
	if _applied:
		return "applied (%s)" % _summary
	return "not applied (not in a Normal run)"


## Short text for the on-screen F7 report.
func describe_short() -> String:
	if not _enabled:
		return "disabled"
	if not _applied:
		return "not applied (not in a Normal run)"
	if _extra_target <= 0:
		return "applied, no extra creature"
	var text := "applied | extra creatures released %d/%d" % [_extra_released, _extra_target]
	if _extra_released >= _extra_target:
		return text
	if not _level_active:
		return text + " (waiting for the level)"
	if _extra_pending:
		return text + " (arriving)"
	if _gate_reason != "":
		return text + " (blocked: %s)" % _gate_reason
	return text + " (next in %d s)" % int(maxf(0.0, _next_release_at - _run_seconds))


## Called every frame by ap_main.gd.
func tick(delta: float) -> void:
	if not _enabled:
		return
	var g = ctx.game()
	if g == null:
		return
	var wanted := _is_normal_run(g)
	if wanted and not _applied:
		_apply(g)
	elif not wanted and _applied:
		_restore()
	if _applied:
		_watch_run_restart(g)
	if _applied and _level_active and _extra_target > 0:
		_tick_extra_creatures(g, delta)


## A new run starts without going through the main menu when the player picks "Restart" in the pause menu: the
## game then sets its own run timer (Game.active_run_time) back to 0. A timer that goes backwards means a new run,
## so the run clock of the extra creatures restarts too. (Start and Continue from the menu pass through
## _apply() / _restore(), which reset it as well.)
func _watch_run_restart(g) -> void:
	var rt := float(ctx.get_prop(g, "active_run_time", 0.0))
	if rt < _last_game_run_time - 1.0:
		ctx.write_log("difficulty: new run detected (the game's run timer went back from %d s to %d s): run clock back to 0" % [
			int(_last_game_run_time), int(rt)])
		_run_seconds = 0.0
	_last_game_run_time = rt


## The climber of a level has just been registered by the game (first level, respawn, Continue).
func on_level_started() -> void:
	_level_active = true
	_level_seconds = 0.0
	_extra_released = 0
	_extra_pending = false
	_base_count = -1
	_gate_reason = ""
	# The first delay is counted on the RUN clock, not restarted by a death: the game rebuilds the level at each
	# death (the extra creatures are gone, the level's own creature is back) but the run goes on. If the clock is
	# already past the delay, the first extra is due as soon as the level has settled (and the gates allow it).
	_next_release_at = maxf(0.0, float(ctx.opt("difficulty", "extra_creature_first_delay_seconds", 240.0)))
	_write_extra_count(0)
	if _applied and _extra_target > 0:
		ctx.write_log("difficulty: level started, run clock %d s, first extra creature in %d s (%d wanted)" % [
			int(_run_seconds), int(maxf(0.0, _next_release_at - _run_seconds)), _extra_target])


func on_level_ended() -> void:
	_level_active = false
	_extra_pending = false
	_write_extra_count(0)


func _write_extra_count(n: int) -> void:
	if _applied and _target != null and is_instance_valid(_target) and ("additional_centipedes" in _target):
		_target.set("additional_centipedes", n)


## Releases the extra creatures one by one (see the header of the file).
func _tick_extra_creatures(g, delta: float) -> void:
	if ctx.get_tree().paused:
		return
	_level_seconds += delta
	_run_seconds += delta
	var list: Variant = g.get("centipedes")
	if not (list is Array) or (list as Array).is_empty():
		return   # the game needs at least one creature to clone from
	var creatures: Array = list as Array
	if _base_count < 0:
		if _level_seconds < 3.0:
			return   # let every creature of the level register first
		_base_count = creatures.size()
		ctx.write_log("difficulty: the level has %d creature(s)" % _base_count)
	if _extra_pending:
		if creatures.size() >= _base_count + _extra_released:
			_extra_pending = false
			_next_release_at = _run_seconds + maxf(0.0, float(ctx.opt("difficulty", "extra_creature_interval_seconds", 90.0)))
			ctx.write_log("difficulty: extra creature %d/%d has appeared (%d alive)" % [_extra_released, _extra_target, creatures.size()])
		return
	if _extra_released >= _extra_target or _run_seconds < _next_release_at:
		return
	var reason := _release_blocked_reason(creatures)
	if reason != "":
		if reason != _gate_reason:
			_gate_reason = reason
			ctx.write_log("difficulty: extra creature %d/%d is waiting: %s" % [_extra_released + 1, _extra_target, reason])
		return
	_gate_reason = ""
	_extra_released += 1
	_extra_pending = true
	_write_extra_count(_extra_released)
	ctx.write_log("difficulty: releasing extra creature %d/%d (the game places it within a few seconds)" % [_extra_released, _extra_target])


## "" if a clone can be released now, else the reason. The game puts the clone at the start position
## (original_global_position) of a RANDOM creature, so every start position is checked.
func _release_blocked_reason(creatures: Array) -> String:
	var min_creature := maxf(0.0, float(ctx.opt("difficulty", "extra_creature_min_distance", 25.0)))
	var min_player := maxf(0.0, float(ctx.opt("difficulty", "extra_creature_min_player_distance", 40.0)))
	var player: Variant = ctx.climber()
	for c in creatures:
		if not is_instance_valid(c):
			continue
		var origin: Variant = c.get("original_global_position")
		if not (origin is Vector3):
			continue
		if min_player > 0.0 and player is Node3D and (origin as Vector3).distance_to((player as Node3D).global_position) < min_player:
			return "the player is near a spawn point"
		if min_creature > 0.0:
			for other in creatures:
				if is_instance_valid(other) and other is Node3D and (origin as Vector3).distance_to((other as Node3D).global_position) < min_creature:
					return "a creature is still near a spawn point"
	return ""


## True during a Normal campaign run that is not a Sandbox run.
func _is_normal_run(g) -> bool:
	if bool(ctx.get_prop(g, "in_sandbox_mode", false)):
		return false
	if not g.has_method("is_in_normal_campaign"):
		return false
	return bool(g.call("is_in_normal_campaign"))


func _read_setting(entry: Array):
	var key: String = entry[0]
	var kind: String = entry[2]
	var raw = ctx.opt("difficulty", key, entry[3])
	match kind:
		"int":
			return clampi(int(raw), 0, 20)
		"float":
			return maxf(0.0, float(raw))
		"bool":
			return bool(raw)
	return raw


func _apply(g) -> void:
	var b = ctx.get_prop(g, "normal_balance_settings", null)
	if b == null or not is_instance_valid(b):
		return
	_originals.clear()
	var parts: Array = []
	for entry in SETTINGS:
		var prop: String = entry[1]
		if not (prop in b):
			ctx.write_log("difficulty: the game has no balance property '%s' (skipped)" % prop)
			continue
		var value = _read_setting(entry)
		_originals[prop] = b.get(prop)
		if prop == "additional_centipedes":
			# Never written as is: the scheduler raises it one by one (see the header).
			_extra_target = int(value)
			b.set(prop, 0)
		else:
			b.set(prop, value)
		parts.append("%s=%s" % [entry[0], str(value)])
	_target = b
	_applied = true
	_summary = ", ".join(parts)
	_extra_released = 0
	_extra_pending = false
	_run_seconds = 0.0
	_last_game_run_time = 0.0
	ctx.write_log("difficulty: applied to the Normal settings (%s)" % _summary)
	ctx.write_log("difficulty: original values kept for restoring: %s" % str(_originals))


func _restore() -> void:
	# A timed effect (Glass Trap) that is still running holds a value derived from the settings we are
	# about to restore: end it first, so its own "undo" runs on the modified values, not on the originals.
	ctx.end_all_timed_effects()
	if _target != null and is_instance_valid(_target):
		for prop in _originals.keys():
			_target.set(prop, _originals[prop])
	ctx.write_log("difficulty: original Normal settings restored (%s)" % str(_originals))
	_originals.clear()
	_target = null
	_applied = false
	_summary = ""
	_extra_target = 0
	_extra_released = 0
	_extra_pending = false
	_run_seconds = 0.0
	_last_game_run_time = 0.0
