extends CanvasLayer
## Front end: title screen -> mode select -> map select.

signal sandbox_requested(map_id: String)
signal war_requested(map_id: String)
signal menu_requested

const GREEN = Color(0.16, 0.78, 0.36)
const GREEN_HI = Color(0.24, 0.92, 0.46)
const INK = Color(0.055, 0.062, 0.07, 0.97)
const EDGE = Color(0.75, 0.8, 0.86, 0.16)
const TEXT = Color(0.93, 0.95, 0.97)
const MUTED = Color(0.6, 0.65, 0.71)

var _screen: Control
var _page = "title"
var _mode = "war"

func _ready() -> void:
	layer = 20
	show_title()

func _sb(bg: Color, border: Color, radius = 10, bw = 1) -> StyleBoxFlat:
	var s = StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 18
	s.content_margin_right = 18
	s.content_margin_top = 12
	s.content_margin_bottom = 12
	return s

func _label(text: String, size = 14, color = TEXT) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l

func _button(text: String, size: Vector2, bg = Color(0.13, 0.15, 0.18), fg = TEXT, fs = 15) -> Button:
	var b = Button.new()
	b.text = text
	b.custom_minimum_size = size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", fs)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_stylebox_override("normal", _sb(bg, EDGE, 9))
	b.add_theme_stylebox_override("hover", _sb(bg.lightened(0.1), Color(1, 1, 1, 0.3), 9))
	b.add_theme_stylebox_override("pressed", _sb(bg.darkened(0.12), Color(1, 1, 1, 0.45), 9))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return b

func _reset() -> void:
	if is_instance_valid(_screen):
		remove_child(_screen)
		_screen.queue_free()
	_screen = Control.new()
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_screen)
	var tint = ColorRect.new()
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.color = Color(0.02, 0.03, 0.045, 0.62)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(tint)

func _centre(w: float, h: float) -> VBoxContainer:
	var panel = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -w * 0.5
	panel.offset_right = w * 0.5
	panel.offset_top = -h * 0.5
	panel.offset_bottom = h * 0.5
	panel.add_theme_stylebox_override("panel", _sb(INK, Color(0.8, 0.84, 0.9, 0.18), 14))
	_screen.add_child(panel)
	var v = VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)
	return v

func show_title() -> void:
	_page = "title"
	_reset()
	var v = _centre(560, 372)
	v.add_child(_label("GRAYBOX", 44, TEXT))
	v.add_child(_label("A physics-driven battle simulator", 14, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 16
	v.add_child(gap)

	var play = _button("PLAY", Vector2(0, 84), GREEN, Color(0.04, 0.14, 0.07), 30)
	play.add_theme_color_override("font_color", Color(0.03, 0.12, 0.05))
	play.add_theme_color_override("font_hover_color", Color(0.02, 0.1, 0.04))
	play.add_theme_stylebox_override("normal", _sb(GREEN, GREEN_HI, 10, 2))
	play.add_theme_stylebox_override("hover", _sb(GREEN_HI, Color(0.6, 1, 0.7), 10, 2))
	play.add_theme_stylebox_override("pressed", _sb(GREEN.darkened(0.15), GREEN, 10, 2))
	play.pressed.connect(show_modes)
	v.add_child(play)
	v.add_child(_label("Choose a game mode to continue", 12, MUTED))

func show_modes() -> void:
	_page = "modes"
	_reset()
	var v = _centre(600, 404)
	v.add_child(_label("CHOOSE A MODE", 30, TEXT))
	v.add_child(_label("Two ways to play on the Gray Box", 13, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 6
	v.add_child(gap)

	var war = _button("WAR", Vector2(0, 74), Color(0.24, 0.13, 0.08), Color(1, 0.88, 0.72), 20)
	war.pressed.connect(func():
		_mode = "war"
		show_maps())
	v.add_child(war)
	v.add_child(_label("Command blue and red infantry", 11, MUTED))

	var sandbox = _button("SANDBOX", Vector2(0, 74), Color(0.12, 0.16, 0.2), TEXT, 20)
	sandbox.pressed.connect(func():
		_mode = "sandbox"
		show_maps())
	v.add_child(sandbox)
	v.add_child(_label("Walk the arena in first person", 11, MUTED))

	var back = _button("BACK", Vector2(0, 36), Color(0.1, 0.11, 0.13), MUTED, 12)
	back.pressed.connect(show_title)
	v.add_child(back)

func show_maps() -> void:
	_page = "maps"
	_reset()
	var v = _centre(600, 400)
	var title = "CHOOSE A MAP" if _mode == "war" else "CHOOSE A MAP"
	v.add_child(_label(title, 30, TEXT))
	v.add_child(_label("Gray Box  ·  the arena is ready to play", 13, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 4
	v.add_child(gap)

	var card = Button.new()
	card.custom_minimum_size = Vector2(0, 158)
	card.focus_mode = Control.FOCUS_NONE
	card.add_theme_stylebox_override("normal", _sb(Color(0.115, 0.125, 0.135), EDGE, 9))
	card.add_theme_stylebox_override("hover", _sb(Color(0.16, 0.175, 0.19), Color(1, 1, 1, 0.32), 9))
	card.add_theme_stylebox_override("pressed", _sb(Color(0.1, 0.11, 0.12), GREEN, 9))
	card.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	v.add_child(card)
	var thumb = MapThumb.new()
	thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	thumb.offset_left = 12
	thumb.offset_right = -12
	thumb.offset_top = 10
	thumb.offset_bottom = -34
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(thumb)
	var cap = _label("GRAY BOX", 12, TEXT)
	cap.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	cap.offset_top = -28
	cap.offset_bottom = -6
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(cap)
	card.pressed.connect(_launch)

	var back = _button("BACK", Vector2(0, 36), Color(0.1, 0.11, 0.13), MUTED, 12)
	back.pressed.connect(show_modes)
	v.add_child(back)

func _launch() -> void:
	if _mode == "war":
		war_requested.emit("graybox")
	else:
		sandbox_requested.emit("graybox")

func hide_menu() -> void:
	visible = false

func return_to_menu() -> void:
	visible = true
	show_title()

class MapThumb extends Control:
	func _draw() -> void:
		var s = size
		var pad = 4.0
		var w = s.x - pad * 2.0
		var h = s.y - pad * 2.0
		var o = Vector2(pad, pad)
		draw_rect(Rect2(o, Vector2(w, h)), Color(0.33, 0.34, 0.35))
		# tiles
		var step = w / 11.0
		for i in range(1, 11):
			draw_line(Vector2(o.x + i * step, o.y), Vector2(o.x + i * step, o.y + h), Color(0.28, 0.29, 0.3), 1.0)
		for i in range(1, int(h / step)):
			draw_line(Vector2(o.x, o.y + i * step), Vector2(o.x + w, o.y + i * step), Color(0.28, 0.29, 0.3), 1.0)
		# walls
		draw_rect(Rect2(o, Vector2(w, h)), Color(0.12, 0.125, 0.14), false, 5.0)
		# blocks
		draw_rect(Rect2(o + Vector2(w * 0.16, h * 0.36), Vector2(w * 0.12, h * 0.13)), Color(0.66, 0.67, 0.69))
		draw_rect(Rect2(o + Vector2(w * 0.62, h * 0.6), Vector2(w * 0.16, h * 0.12)), Color(0.56, 0.14, 0.13))
		draw_rect(Rect2(o + Vector2(w * 0.4, h * 0.22), Vector2(w * 0.2, h * 0.05)), Color(0.52, 0.53, 0.55))
		draw_circle(o + Vector2(w * 0.72, h * 0.76), minf(w, h) * 0.1, Color(0.3, 0.31, 0.33))
		draw_arc(o + Vector2(w * 0.72, h * 0.76), minf(w, h) * 0.09, 0, TAU, 24, Color(0.8, 0.81, 0.8), 1.5)
