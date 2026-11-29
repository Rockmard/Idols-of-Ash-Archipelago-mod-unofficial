extends RefCounted
## ============================================================================
## ap_menu.gd : turns the game's "difficulty select" screen into a single entry
## ============================================================================
## The game's main menu (res://scripts/main_menu_ui.gd) keeps its difficulty buttons in the
## exported array `all_difficulty_buttons`:
##   [0] Normal   [1] Nightmare   [2] First Kiln   [3] Nightmare (inverted)   [4] First Kiln (inverted)
## Button [0] starts the Normal campaign, which is the campaign the mod supports. So we:
##   - hide buttons 1 to 4 (their description labels are children of the buttons and vanish with them),
##   - rename button [0] and give it a small description under it (same look as the vanilla ones),
##   - hide the "DIFFICULTY SELECT" title with the two empty spacers around it (33 and 41 px, they would
##     push the block down) and the now empty row of "inverted" difficulties, then center the block.
## Nothing is deleted and no game function is replaced: the button keeps calling the game's own
## on_click_start_normal_difficulty(), so "Continue", saves and checkpoints behave as in vanilla.
##
## Everything is defensive: if the menu does not have the expected shape (game update), the menu is
## left untouched and the reason is written to ap_mod.log.
##
## Settings (ap_config.cfg, section [menu]):
##   replace_difficulty_menu : true/false, the master switch (checked in ap_main.gd)
##   difficulty_name         : text of the button                  (default "ARCHIPELAGO")
##   difficulty_description  : small text under the button         (default two short lines, "" = none)
##   hide_title              : hide the "DIFFICULTY SELECT" title  (default true)
##   center_vertically       : center the block on the screen      (default true)

const VBOX_PATH := "MainContainer/StartGameOptions/VBoxContainer"
const TITLE_PATH := VBOX_PATH + "/Label"
## Empty spacers above and below the title (hidden together with it).
const TITLE_SPACER_PATHS := [VBOX_PATH + "/HSeparator", VBOX_PATH + "/HSeparator2"]
## Second row of the vanilla screen: it only holds the two "inverted" difficulties.
const INVERTED_ROW_PATH := VBOX_PATH + "/HBoxContainer2"
const DESCRIPTION_NODE_NAME := "ApDescription"

var ctx = null

var _menu: Node = null
var _hidden: Array = []      # buttons we keep hidden (re-asserted every frame, see tick())


func setup(p_ctx) -> void:
	ctx = p_ctx


## Called once per menu instance, right after the menu's own _ready() has run.
func customize(menu: Node) -> void:
	if menu == null or not is_instance_valid(menu):
		return
	var buttons: Variant = menu.get("all_difficulty_buttons")
	if not (buttons is Array) or (buttons as Array).size() < 2:
		ctx.write_log("menu: all_difficulty_buttons is missing or too short, menu left unchanged")
		return
	var normal := (buttons as Array)[0] as Button
	if normal == null:
		ctx.write_log("menu: difficulty button 0 is not a Button, menu left unchanged")
		return

	_menu = menu
	_hidden.clear()

	# 1) hide every other difficulty
	for i in range(1, (buttons as Array).size()):
		var other := (buttons as Array)[i] as Control
		if other != null:
			other.visible = false
			_hidden.append(other)

	# 2) rename the remaining button and describe it
	normal.text = str(ctx.opt("menu", "difficulty_name", "ARCHIPELAGO"))
	_set_description(normal, str(ctx.opt("menu", "difficulty_description", "Harder creatures\ncheckpoints kept")))

	# 3) title, spacers, the empty row of inverted difficulties, layout
	_hide_node(menu, INVERTED_ROW_PATH, "row of inverted difficulties")
	if bool(ctx.opt("menu", "hide_title", true)):
		_hide_node(menu, TITLE_PATH, "title label")
		for path in TITLE_SPACER_PATHS:
			_hide_node(menu, path, "title spacer")
	if bool(ctx.opt("menu", "center_vertically", true)):
		var vbox := menu.get_node_or_null(VBOX_PATH)
		if vbox != null:
			vbox.set("alignment", BoxContainer.ALIGNMENT_CENTER)
		else:
			ctx.write_log("menu: container not found at %s (layout left as is)" % VBOX_PATH)

	ctx.write_log("menu: difficulty screen customized (%d element(s) hidden, button '%s')" % [_hidden.size(), normal.text])


func _hide_node(menu: Node, path: String, what: String) -> void:
	var n := menu.get_node_or_null(path) as CanvasItem
	if n == null:
		ctx.write_log("menu: %s not found at %s (left as is)" % [what, path])
		return
	n.visible = false
	_hidden.append(n)


## Called every frame by ap_main.gd: keeps the hidden elements hidden. The vanilla menu only
## sets their visibility once, in its _ready(), so this is a cheap safety net, not a fight.
func tick() -> void:
	if _menu == null:
		return
	if not is_instance_valid(_menu):
		_menu = null
		_hidden.clear()
		return
	for e in _hidden:
		if is_instance_valid(e) and (e as CanvasItem).visible:
			(e as CanvasItem).visible = false


## Small text under the button, styled like the descriptions of the vanilla difficulties
## (font size 10, 70 % opaque, black shadow). It is anchored to the button's width, so it stays
## centered under it even though "ARCHIPELAGO" makes the button wider than "NORMAL".
func _set_description(button: Button, text: String) -> void:
	var old := button.get_node_or_null(DESCRIPTION_NODE_NAME)
	if old != null:
		old.queue_free()
	if text == "":
		return
	var label := Label.new()
	label.name = DESCRIPTION_NODE_NAME
	label.text = text
	label.uppercase = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.modulate = Color(1.0, 1.0, 1.0, 0.7058824)
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 1.0))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.anchor_left = 0.0
	label.anchor_right = 1.0
	label.anchor_top = 0.0
	label.anchor_bottom = 0.0
	label.offset_left = -20.0
	label.offset_right = 20.0
	label.offset_top = 47.0
	label.offset_bottom = 86.0
	button.add_child(label)
