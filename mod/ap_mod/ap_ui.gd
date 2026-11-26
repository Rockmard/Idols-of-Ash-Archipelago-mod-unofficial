extends CanvasLayer
## ============================================================================
## ap_ui.gd : on-screen messages (the game displays nothing in release builds)
## ============================================================================
## OnscreenMessage.display() renders NOTHING outside the editor, so we draw our own
## text lines (RichTextLabel, BBCode) on a CanvasLayer above everything.
##
## The block contains: the status line ("AP: connected"), then the messages, newest
## at the bottom. Its position is computed from the REAL size of the game's display
## area (get_viewport().get_visible_rect()) and recomputed if the window is resized.
##
## Usage (from ap_main.gd or ap_items.gd through ctx.say):
##   ui.add_message("text [color=#ff8080]red[/color]")
##   ui.add_message("text", 10.0)        # custom duration in seconds
##   ui.set_status("AP: connected")      # fixed line at the top of the block
##
## Settings (they come from ap_config.cfg, section [messages]):
##   duration      : how long a line stays visible            (default 6.0 ; try 4.0 to 12.0)
##   max_lines     : number of lines shown at the same time   (default 6   ; try 3 to 10)
##   font_size     : text size                                (default 13  ; try 9 to 18)
##   anchor        : "top_right" (default) | "top_left" | "top_center"
##   margin_x      : horizontal margin from the chosen edge   (default 8)
##   pos_y         : distance from the top of the screen      (default 52, below the game's ember counter)
##   width_percent : block width as a % of the screen         (default 45 ; long messages wrap)

var duration: float = 6.0
var max_lines: int = 6
var font_size: int = 13
var margin_x: float = 8.0
var pos_y: float = 52.0
var anchor: String = "top_right"
var width_percent: float = 45.0

var _box: VBoxContainer = null
var _status: RichTextLabel = null
var _entries: Array = []     # each element: {"label": RichTextLabel, "expire_ms": int}
var _last_vp: Vector2 = Vector2.ZERO
var _block_width: float = 0.0


func _init() -> void:
	layer = 128
	process_mode = Node.PROCESS_MODE_ALWAYS


func setup(p_duration: float, p_max_lines: int, p_font_size: int, p_margin_x: float, p_pos_y: float, p_anchor: String, p_width_percent: float) -> void:
	duration = p_duration
	max_lines = maxi(1, p_max_lines)
	font_size = maxi(6, p_font_size)
	margin_x = p_margin_x
	pos_y = p_pos_y
	anchor = p_anchor
	width_percent = clampf(p_width_percent, 10.0, 100.0)


func _ready() -> void:
	_box = VBoxContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", 1)
	add_child(_box)
	_status = _make_label("")
	_box.add_child(_status)
	_apply_layout()


## Diagnostic text written to ap_mod.log at startup.
func describe_layout() -> String:
	return "display area = %s ; block: anchor=%s, width=%.0f, x=%.0f, y=%.0f, font size=%d" % [
		str(_last_vp), anchor, _block_width, _box.position.x, _box.position.y, font_size]


## Recomputes the block position and width from the real screen size.
func _apply_layout() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_last_vp = vp
	_block_width = clampf(vp.x * width_percent * 0.01, 120.0, 900.0)
	var x := margin_x
	if anchor == "top_right":
		x = vp.x - margin_x - _block_width
	elif anchor == "top_center":
		x = (vp.x - _block_width) * 0.5
	_box.custom_minimum_size = Vector2(_block_width, 0.0)
	_box.size = Vector2(_block_width, _box.size.y)
	_box.position = Vector2(x, pos_y)
	for child in _box.get_children():
		var ctrl := child as Control
		if ctrl != null:
			ctrl.custom_minimum_size = Vector2(_block_width, 0.0)


## Escapes square brackets so that an item name is not mistaken for BBCode.
static func esc(s: String) -> String:
	return s.replace("[", "[lb]")


func set_status(bbcode: String) -> void:
	if _status != null:
		_status.text = _wrap(bbcode)


func add_message(bbcode: String, seconds: float = -1.0) -> void:
	if _box == null:
		return
	var life := duration if seconds <= 0.0 else seconds
	var label := _make_label(bbcode)
	label.custom_minimum_size = Vector2(_block_width, 0.0)
	_box.add_child(label)
	_entries.append({"label": label, "expire_ms": Time.get_ticks_msec() + int(life * 1000.0)})
	while _entries.size() > max_lines:
		_remove_entry(0)


func clear_messages() -> void:
	while not _entries.is_empty():
		_remove_entry(0)


func _process(_delta: float) -> void:
	if _box != null and get_viewport().get_visible_rect().size != _last_vp:
		_apply_layout()
	if _entries.is_empty():
		return
	var now := Time.get_ticks_msec()
	var i := 0
	while i < _entries.size():
		if now >= int(_entries[i]["expire_ms"]):
			_remove_entry(i)
		else:
			i += 1


func _remove_entry(index: int) -> void:
	var e: Dictionary = _entries[index]
	_entries.remove_at(index)
	var label: RichTextLabel = e["label"]
	if is_instance_valid(label):
		label.queue_free()


## Aligns the text according to the anchor (the block is stuck to the right, center or left).
func _wrap(bbcode: String) -> String:
	if bbcode == "":
		return ""
	if anchor == "top_right":
		return "[right]" + bbcode + "[/right]"
	if anchor == "top_center":
		return "[center]" + bbcode + "[/center]"
	return bbcode


func _make_label(bbcode: String) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.focus_mode = Control.FOCUS_NONE
	l.custom_minimum_size = Vector2(_block_width, 0.0)
	l.add_theme_font_size_override("normal_font_size", font_size)
	l.add_theme_font_size_override("bold_font_size", font_size)
	l.add_theme_color_override("default_color", Color(1.0, 1.0, 1.0))
	l.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
	# Outline proportional to the text size (18 -> 5, 13 -> 3, 9 -> 2): a fixed outline would clog small sizes.
	l.add_theme_constant_override("outline_size", maxi(2, roundi(font_size * 0.25)))
	l.text = _wrap(bbcode)
	return l
