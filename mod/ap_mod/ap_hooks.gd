extends Node
## ============================================================================
## ap_hooks.gd : NON-INTRUSIVE hooks into the game (no game script is modified)
## ============================================================================
## All these hooks were VALIDATED IN GAME with probe v3 (2026-11-24):
##   - ember picked up   : extra handler on Area3D.body_entered
##   - dialogue read     : Dialogic.timeline_started + Game.climber.get_actionable()
##   - death             : rising edge of Game.player_waiting_for_respawn
##   - ending            : extra handler on EndingTriggerArea.body_entered
##   - climber ready     : node_added of the Climber, then wait for Game.climber == that node
##
## This file ONLY emits signals. The decisions (does it count? are we connected?)
## live in ap_main.gd.
##
## You normally do not need to modify this file.

signal climber_ready(climber)        ## the climber is fully initialised (rope, position, save data)
signal climber_left()                ## the level was left (death, menu, scene change)
signal location_triggered(kind, key) ## kind = "ember" (key = node name) or "dialogue" (key = relative path)
signal player_died()                 ## the climber has just died (emitted once per death)
signal ending_reached()              ## the climber crossed the ending trigger
signal main_menu_ready(menu)         ## the main menu has just been built (its own _ready has run)

const HOOK_META := "ap_hooked"       # marker set on nodes already hooked (avoids duplicates)

var ctx = null        # ap_main.gd (for ctx.write_log)
var _data = null      # instance of ap_data.gd
var _prev_respawn_wait: bool = false


func setup(p_ctx, p_data) -> void:
	ctx = p_ctx
	_data = p_data


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().node_added.connect(_on_node_added)
	_connect_dialogic()
	_scan_existing_menu.call_deferred()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

func _game() -> Node:
	return get_node_or_null("/root/Game")


func _climber() -> Node:
	var g := _game()
	if g == null:
		return null
	var c: Variant = g.get("climber")
	if is_instance_valid(c):
		return c as Node
	return null


func _script_path(n: Node) -> String:
	var s: Script = n.get_script()
	if s == null:
		return ""
	return s.resource_path


# --------------------------------------------------------------------------
# Nodes entering the tree
# --------------------------------------------------------------------------

func _on_node_added(n: Node) -> void:
	var sp := _script_path(n)
	if sp == "":
		return
	if sp == _data.SCRIPT_EMBER:
		_hook_ember.call_deferred(n)
	elif sp == _data.SCRIPT_ENDING:
		_hook_ending.call_deferred(n)
	elif sp == _data.SCRIPT_MENU:
		_announce_menu.call_deferred(n)
	elif sp == _data.SCRIPT_CLIMBER:
		_wait_for_climber(n)


## The Climber does an `await` at the start of its _ready: it is only usable once
## it is registered in Game.climber (that is where the rope is sized and the save
## data is loaded). So we wait for Game.climber == this node, then one more frame.
func _wait_for_climber(c: Node) -> void:
	var game := _game()
	var tries := 0
	while is_instance_valid(c) and tries < 900:
		if game != null and game.get("climber") == c:
			break
		await get_tree().process_frame
		tries += 1
	if not is_instance_valid(c) or game == null or game.get("climber") != c:
		return
	await get_tree().process_frame
	if not is_instance_valid(c):
		return
	c.tree_exiting.connect(_on_climber_exiting, CONNECT_ONE_SHOT)
	climber_ready.emit(c)


func _on_climber_exiting() -> void:
	climber_left.emit()


# --------------------------------------------------------------------------
# Main menu
# --------------------------------------------------------------------------

## Catch-up for a menu that was already in the tree when the mod started (node_added missed it).
func _scan_existing_menu() -> void:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if _script_path(n) == _data.SCRIPT_MENU:
			_announce_menu(n)
			return
		stack.append_array(n.get_children())


## Deferred on purpose: the menu's own _ready() (which decides which difficulty buttons are
## visible) has finished by the time this runs, so our changes are not overwritten by it.
func _announce_menu(n) -> void:
	if not is_instance_valid(n):
		return
	var menu_node := n as Node
	if menu_node.has_meta(HOOK_META):
		return
	menu_node.set_meta(HOOK_META, true)
	main_menu_ready.emit(menu_node)


# --------------------------------------------------------------------------
# Embers
# --------------------------------------------------------------------------

func _hook_ember(n) -> void:
	if not is_instance_valid(n):
		return
	var area := (n as Node).get_node_or_null("Area3D") as Area3D
	if area == null:
		ctx.write_log("hooks: ember %s has no Area3D child (ignored)" % str((n as Node).name))
		return
	if area.has_meta(HOOK_META):
		return
	area.set_meta(HOOK_META, true)
	# Our handler is connected AFTER the game's: by the time it runs, the healing has already
	# happened and queue_free() has already been requested (verified in game).
	area.body_entered.connect(_on_ember_body_entered.bind(String((n as Node).name)))


func _on_ember_body_entered(body: Node3D, ember_id: String) -> void:
	var c := _climber()
	if c == null or body != c:
		return
	location_triggered.emit("ember", ember_id)


# --------------------------------------------------------------------------
# Dialogues: shrines and tent
# --------------------------------------------------------------------------

func _connect_dialogic() -> void:
	var d := get_node_or_null("/root/Dialogic")
	if d == null:
		ctx.write_log("hooks: Dialogic autoload not found (shrines and tent not detected)")
		return
	if not d.has_signal("timeline_started"):
		ctx.write_log("hooks: Dialogic has no timeline_started signal (shrines and tent not detected)")
		return
	# The lambda accepts 0, 1 or 2 arguments, whatever the real signature of the signal is.
	d.connect("timeline_started", func(_a = null, _b = null): _on_timeline_started())


func _on_timeline_started() -> void:
	var c := _climber()
	if c == null or not c.has_method("get_actionable"):
		return
	var act := c.call("get_actionable") as Node
	if act == null:
		ctx.write_log("hooks: dialogue started with no Actionable in range (ignored)")
		return
	var scene := get_tree().current_scene
	if scene == null:
		return
	# E.g. "LorePoint1" or "Tent2/Actionable" (validated in game: reading it immediately is correct).
	location_triggered.emit("dialogue", str(scene.get_path_to(act)))


# --------------------------------------------------------------------------
# End of the game
# --------------------------------------------------------------------------

func _hook_ending(n) -> void:
	if not is_instance_valid(n):
		return
	var area := n as Area3D
	if area == null:
		ctx.write_log("hooks: the ending trigger is not an Area3D (ignored)")
		return
	if area.has_meta(HOOK_META):
		return
	area.set_meta(HOOK_META, true)
	area.body_entered.connect(_on_ending_body_entered)


func _on_ending_body_entered(body: Node3D) -> void:
	var c := _climber()
	if c == null or body != c:
		return
	ending_reached.emit()


# --------------------------------------------------------------------------
# Death (rising edge of Game.player_waiting_for_respawn, checked every frame)
# --------------------------------------------------------------------------

func _process(_delta: float) -> void:
	var g := _game()
	if g == null:
		return
	var waiting := bool(g.get("player_waiting_for_respawn"))
	if waiting and not _prev_respawn_wait:
		player_died.emit()
	_prev_respawn_wait = waiting
