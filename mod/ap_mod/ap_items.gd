extends RefCounted
## ============================================================================
## ap_items.gd : YOUR FILE. The effect of every item and every trap.
## ============================================================================
## This is the only file you need to edit to add items.
## The rest of the mod (network, hooks, save data...) takes care of everything else.
##
## Two families of items:
##
##   STATE ITEMS (permanent)  -> get_state_items()
##     Examples: "Rope Extension" (longer rope), "Max HP Up" (more hit points).
##     The mod calls your function with the TOTAL NUMBER of copies received (total).
##     It is called again every time the climber spawns and every time a new item
##     arrives: it must therefore compute the FINAL value from the BASE value and
##     total, never "add 10 to the current value" (otherwise it stacks forever).
##
##   EVENT ITEMS (one-shot) -> get_event_items()
##     Examples: "Healing Ember" (heal), "Hurt Trap" (damage), temporary traps.
##     Your function is called ONCE per copy received (the mod remembers what has
##     already been processed: a trap is not replayed on reconnection).
##     It must return true when the effect has been applied, or false to say
##     "not now, try again in a moment" (e.g. the player is dead).
##
## ADDING A NEW ITEM IN 3 STEPS:
##   1. Write the function here (see the templates at the bottom of the file).
##   2. Register it in get_state_items() or get_event_items() (EXACT item name).
##   3. Add the SAME name to apworld/idols_of_ash/items.py (ITEM_TABLE), then
##      regenerate the APWorld and the multiworld (the mod warns at startup if an
##      APWorld item name has no function here: look for "NO EFFECT" in ap_mod.log).
##
## Item names are case sensitive: "Rope Extension" != "rope extension".
## ============================================================================


# ----------------------------------------------------------------------------
# SETTINGS (change the values here, no other line to touch)
# ----------------------------------------------------------------------------

## "Rope Extension" has two modes, chosen by [difficulty] rope_start_percent in ap_config.cfg:
##
##  * rope_start_percent = 100 (legacy mode): the rope starts at the game's length and each copy
##    ADDS ROPE_PERCENT_PER_COPY % of it. Game base = 25 m. Examples: 10.0 -> +2.5 m per item
##    (default); 20.0 -> +5 m; 5.0 -> +1.25 m.
##
##  * rope_start_percent < 100 (Archipelago difficulty): the rope STARTS shorter and the copies
##    give it back. After ROPE_COPIES_FOR_FULL copies the rope is back to 100 % of the game's length,
##    in equal steps. Example with 50 % and 6 copies: 12.5 m, 14.6, 16.7, 18.75, 20.8, 22.9, 25 m.
##    ROPE_COPIES_FOR_FULL must match the number of "Rope Extension" items in the world (6 in
##    the current APWorld, see apworld/idols_of_ash/items.py).
##    Copies beyond that add ROPE_BONUS_PERCENT_PER_EXTRA_COPY % each (0.0 = nothing, the rope stops
##    at the game's length).
##
## WARNING: the rope is never made SHORTER during a climb (the slack gauge would become negative):
## only the first application after a spawn may shorten it, see rope_next().
const ROPE_PERCENT_PER_COPY := 10.0
const ROPE_COPIES_FOR_FULL := 6
const ROPE_BONUS_PERCENT_PER_EXTRA_COPY := 0.0

## "Max HP Up": max hit points gained PER copy. Game base = 100.
## Examples: 25.0 (default); 10.0 (discreet); 50.0 (generous).
## The new copy also heals by the same amount, so that the gain is felt.
const HP_PER_COPY := 25.0

## "Hurt Trap": HP removed, RAW value (the game applies neither its x0.5 nor the difficulty multiplier to it).
## Never kills: leaves 1 HP minimum. Examples: 25.0 (default); 50.0 (painful); 10.0 (light).
const HURT_TRAP_DAMAGE := 25.0

## "Sluggish Trap": walk speed multiplied by SLUGGISH_FACTOR for SLUGGISH_SECONDS.
## Examples: 0.5 / 30 s (default); 0.25 / 20 s (very slow); 0.7 / 60 s (subtle nuisance).
const SLUGGISH_FACTOR := 0.5
const SLUGGISH_SECONDS := 30.0

## "Glass Trap": damage taken is multiplied by GLASS_FACTOR for GLASS_SECONDS.
## Examples: 2.0 / 45 s (default); 3.0 / 30 s (cruel); 1.5 / 90 s (long but moderate).
const GLASS_FACTOR := 2.0
const GLASS_SECONDS := 45.0

## BBCode colors of the on-screen messages. Format: [color=#RRGGBB]text[/color].
const COLOR_TRAP := "#FA8072"
const COLOR_BONUS := "#60FF60"


# ----------------------------------------------------------------------------
# ITEM DECLARATIONS
# ----------------------------------------------------------------------------

var ctx = null   # ap_main.gd: see the list of helpers at the top of ap_main.gd

# Base values of the current climber (captured when it spawns, BEFORE any change from us).
var _climber_id: int = 0
var _base_hp: float = -1.0
var _base_rope: float = -1.0
var _rope_applied: bool = false      # first application for the current climber done?
var _hp_total_applied: int = -1
var _glass_balance = null


## Called once when the mod is loaded.
func setup(p_ctx) -> void:
	ctx = p_ctx


## STATE items: "exact name" -> Callable(total) (the function receives the total number of copies).
func get_state_items() -> Dictionary:
	return {
		"Rope Extension": Callable(self, "_state_rope_extension"),
		"Max HP Up": Callable(self, "_state_max_hp_up"),
		# --- example to uncomment for a new state item: ---
		# "Jump Boost": Callable(self, "_state_jump_boost"),
	}


## EVENT items: "exact name" -> Callable() returning true (done) or false (retry later).
func get_event_items() -> Dictionary:
	return {
		"Healing Ember": Callable(self, "_event_healing_ember"),
		"Hurt Trap": Callable(self, "_event_hurt_trap"),
		"Sluggish Trap": Callable(self, "_event_sluggish_trap"),
		"Glass Trap": Callable(self, "_event_glass_trap"),
		# --- example to uncomment for a new trap: ---
		# "Stumble Trap": Callable(self, "_event_stumble_trap"),
	}


# ----------------------------------------------------------------------------
# LEVEL LIFECYCLE (called by ap_main.gd)
# ----------------------------------------------------------------------------

## The climber has just spawned and the game has registered it: we capture its starting values.
## Every spawn creates a NEW climber with the game's original values
## (this is why state items are reapplied every time).
func on_level_loaded(c) -> void:
	var id: int = c.get_instance_id()
	if id == _climber_id:
		return   # already captured for this climber: never capture twice (we would read our own values)
	_climber_id = id
	_hp_total_applied = -1
	_rope_applied = false
	_base_hp = float(ctx.get_prop(c, "healthMax", 100.0))
	_base_rope = -1.0
	var rs = _rope_settings()
	if rs != null:
		_base_rope = float(ctx.get_prop(rs, "ropeLengthMax", -1.0))
	ctx.write_log("ap_items: base HP = %.1f, base rope = %.2f" % [_base_hp, _base_rope])


## The climber goes away (level change, death, return to the menu).
## Temporary effects have already been ended by ap_main.gd before this call.
func on_level_unloaded() -> void:
	_climber_id = 0
	_base_hp = -1.0
	_base_rope = -1.0
	_hp_total_applied = -1
	_rope_applied = false


# ----------------------------------------------------------------------------
# STATE ITEMS
# ----------------------------------------------------------------------------

## Rope length (in % of the game's length) for a number of Rope Extension copies. Pure function,
## no access to the game: this is what tests/rope_table.py reproduces and checks.
func rope_percent(total: int) -> float:
	var start: float = clampf(float(ctx.opt("difficulty", "rope_start_percent", 35.0)), 10.0, 100.0)
	if start >= 100.0:
		return 100.0 + ROPE_PERCENT_PER_COPY * float(total)
	var n: int = maxi(1, ROPE_COPIES_FOR_FULL)
	var pct: float = start + (100.0 - start) * float(mini(total, n)) / float(n)
	pct += ROPE_BONUS_PERCENT_PER_EXTRA_COPY * float(maxi(0, total - n))
	return pct


## Which value the rope maximum takes when we want `target` while it currently is `current`.
## Pure function (tests/rope_table.py mirrors it):
##   - the FIRST application for a climber is free: it may shorten the rope (the climber has just
##     spawned, nothing is attached yet, and this is how the reduced starting rope is set);
##   - every later application can only LENGTHEN it: a rope is never shortened during a climb
##     (the slack gauge would go negative).
## Why not "shorten only if the rope is not in use": Rope.get_total_length_between_edges() cannot tell,
## it measures from an edge that sits at the world origin until the first throw (about 870 m at spawn).
func rope_next(current: float, target: float, first_application: bool) -> float:
	if first_application:
		return target
	return maxf(current, target)


## Rope Extension: ropeLengthMax = base x rope_percent(total) / 100.
## Example (legacy mode) with 3 copies and ROPE_PERCENT_PER_COPY = 10: 25 x 1.30 = 32.5 m.
## Example (start 50 %) with 0 copies: 12.5 m; with 6 copies: 25 m.
## The game recreates the rope settings at every spawn, so this is reapplied at every spawn.
func _state_rope_extension(total: int) -> void:
	if _base_rope <= 0.0:
		return
	var rs = _rope_settings()
	if rs == null:
		return
	var wanted: float = _base_rope * rope_percent(total) / 100.0
	var current: float = float(rs.get("ropeLengthMax"))
	var target: float = rope_next(current, wanted, not _rope_applied)
	_rope_applied = true
	if is_equal_approx(current, target):
		return
	rs.set("ropeLengthMax", target)
	ctx.write_log("ap_items: max rope = %.2f m = %.1f %% of %.2f m (x%d copies)" % [target, rope_percent(total), _base_rope, total])
	if target > wanted + 0.001:
		ctx.write_log("ap_items: (wanted %.2f m, kept the longer current rope: it is never shortened during a climb)" % wanted)


## Max HP Up: healthMax = base + HP per copy x total.
## The game resets healthMax to its original value on every spawn: hence the reapplication.
func _state_max_hp_up(total: int) -> void:
	var c = ctx.climber()
	if c == null or _base_hp <= 0.0:
		return
	var new_max: float = _base_hp + HP_PER_COPY * total
	var old_max: float = float(c.get("healthMax"))
	if not is_equal_approx(old_max, new_max):
		c.set("healthMax", new_max)
		var hp: float = float(c.get("health"))
		if _hp_total_applied >= 0 and total > _hp_total_applied:
			# New copy received during the level: heal by the same amount.
			c.set("health", minf(hp + (new_max - old_max), new_max))
		elif hp > new_max:
			c.set("health", new_max)
		ctx.write_log("ap_items: max HP = %.1f (x%d)" % [new_max, total])
	_hp_total_applied = total


# ----------------------------------------------------------------------------
# EVENT ITEMS: bonuses
# ----------------------------------------------------------------------------

## Healing Ember: heals completely (game sound and icon).
func _event_healing_ember() -> bool:
	if not _can_apply():
		return false
	var c = ctx.climber()
	ctx.heal_player(float(c.get("healthMax")))
	return true


# ----------------------------------------------------------------------------
# EVENT ITEMS: traps
# ----------------------------------------------------------------------------

## Hurt Trap: immediate damage, never lethal.
func _event_hurt_trap() -> bool:
	if not _can_apply():
		return false
	ctx.damage_player(HURT_TRAP_DAMAGE, false)
	_trap_message("Hurt Trap: -%d HP" % int(HURT_TRAP_DAMAGE))
	return true


## Sluggish Trap: reduced walk speed for a while.
## We MULTIPLY then DIVIDE (instead of remembering a value): this stays correct
## even if the game changes WalkSpeed in the meantime (e.g. "injured" state: x0.2).
func _event_sluggish_trap() -> bool:
	if not _can_apply():
		return false
	ctx.start_timed_effect("sluggish", SLUGGISH_SECONDS,
		Callable(self, "_sluggish_start"), Callable(self, "_sluggish_end"))
	_trap_message("Sluggish Trap: you are slowed for %d s" % int(SLUGGISH_SECONDS))
	return true


func _sluggish_start() -> void:
	var c = ctx.climber()
	if c != null:
		c.set("WalkSpeed", float(c.get("WalkSpeed")) * SLUGGISH_FACTOR)


func _sluggish_end() -> void:
	var c = ctx.climber()
	if c != null:
		c.set("WalkSpeed", float(c.get("WalkSpeed")) / SLUGGISH_FACTOR)
	ctx.say("[color=%s]Sluggish Trap ended[/color]" % COLOR_BONUS, 4.0)


## Glass Trap: damage taken is multiplied for a while.
## WARNING: the balance settings object is SHARED by the whole game (not copied per climber).
## It must therefore be restored at the end (ap_main.gd ends the effects when leaving the level).
func _event_glass_trap() -> bool:
	if not _can_apply():
		return false
	ctx.start_timed_effect("glass", GLASS_SECONDS,
		Callable(self, "_glass_start"), Callable(self, "_glass_end"))
	_trap_message("Glass Trap: damage x%.1f for %d s" % [GLASS_FACTOR, int(GLASS_SECONDS)])
	return true


func _glass_start() -> void:
	var b = ctx.balance()
	if b == null:
		return
	_glass_balance = b
	b.set("damage_multiplier", float(b.get("damage_multiplier")) * GLASS_FACTOR)


func _glass_end() -> void:
	if _glass_balance != null and is_instance_valid(_glass_balance):
		_glass_balance.set("damage_multiplier", float(_glass_balance.get("damage_multiplier")) / GLASS_FACTOR)
	_glass_balance = null
	ctx.say("[color=%s]Glass Trap ended[/color]" % COLOR_BONUS, 4.0)


# ----------------------------------------------------------------------------
# TOOLS
# ----------------------------------------------------------------------------

## True if an effect can be applied now: climber ready and alive.
## (Effects are already held back by ap_main.gd as long as the level is not ready.)
func _can_apply() -> bool:
	if ctx.climber() == null or not ctx.in_level():
		return false
	if bool(ctx.get_prop(ctx.game(), "player_waiting_for_respawn", false)):
		return false
	return true


func _rope_settings():
	var rope = ctx.get_prop(ctx.climber(), "Rope", null)
	return ctx.get_prop(rope, "_settings", null)


func _trap_message(text: String) -> void:
	ctx.say("[color=%s]%s[/color]" % [COLOR_TRAP, text], 6.0)


# ============================================================================
# TEMPLATES TO COPY-PASTE FOR YOUR OWN ITEMS
# ============================================================================
# (the lines start with #: remove the # from each line to enable them,
#  then register the function in get_state_items() / get_event_items() at the top of the file,
#  and add the same name to items.py on the APWorld side)
#
# --- STATE item template: "Jump Boost" (stronger jump, depending on the number of copies) ---
# Only works if you know the name of the game variable; here it is an EXAMPLE: look for the real
# variable in climber.gd (e.g. JumpVelocity) before enabling it. Principle: base captured in
# on_level_loaded(), then final value = base * (1 + 0.1 * total).
#
# var _base_jump: float = -1.0                       # (declare at the top with the other _base_...)
# # in on_level_loaded() add:  _base_jump = float(ctx.get_prop(c, "JumpVelocity", -1.0))
# func _state_jump_boost(total: int) -> void:
# 	var c = ctx.climber()
# 	if c == null or _base_jump <= 0.0:
# 		return
# 	ctx.set_prop(c, "JumpVelocity", _base_jump * (1.0 + 0.1 * total))
#
# --- Temporary TRAP template: "Stumble Trap" (jumping disabled for 15 s) ---
# func _event_stumble_trap() -> bool:
# 	if not _can_apply():
# 		return false                                  # false = "try again later"
# 	ctx.start_timed_effect("stumble", 15.0,
# 		Callable(self, "_stumble_start"), Callable(self, "_stumble_end"))
# 	_trap_message("Stumble Trap: jumping disabled for 15 s")
# 	return true
#
# func _stumble_start() -> void:
# 	ctx.set_prop(ctx.climber(), "jump_is_enabled", false)
#
# func _stumble_end() -> void:
# 	ctx.set_prop(ctx.climber(), "jump_is_enabled", true)
#
# --- Game levers already identified (all in scripts/climber.gd, to be tested one by one) ---
#   WalkSpeed (10.0)                     walk speed (NOT WalkSpeedMultiplier, overwritten every frame)
#   TerminalVelocity (50.0)              maximum fall speed
#   minDecelerationForDamage (20.0)      deceleration threshold above which a fall hurts (lower = more fragile)
#   sprint_is_enabled / jump_is_enabled / grapple_claw_is_enabled   boolean switches
#   ctx.balance(): damage_multiplier (100), rope_length_multiplier (100), centipede_movement_speed_close/far (6/12),
#                  centipede_stamina_regen_rate (0.007), additional_centipedes (0); SHARED OBJECT: always restore.
