extends CanvasLayer
## Front end: title screen -> mode select -> map select.

signal sandbox_requested(map_id: String)
signal war_requested(map_id: String)
signal third_person_requested(map_id: String)
signal third_person_toggled(on: bool)
signal menu_requested
signal resume_requested

const GREEN = Color(0.16, 0.78, 0.36)
const GREEN_HI = Color(0.24, 0.92, 0.46)
const INK = Color(0.055, 0.062, 0.07, 0.97)
const EDGE = Color(0.75, 0.8, 0.86, 0.16)
const TEXT = Color(0.93, 0.95, 0.97)
const MUTED = Color(0.6, 0.65, 0.71)

var _screen: Control
var _page = "title"
var _mode = "war"
var _settings_back := "title"
var _pause_third_person := false

func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	show_title()

func _unhandled_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey) or not event.pressed or event.echo or event.keycode != KEY_ESCAPE:
		return
	if _page == "pause":
		get_viewport().set_input_as_handled()
		resume_requested.emit()
	elif _page == "settings":
		get_viewport().set_input_as_handled()
		_back_from_settings()

func _back_from_settings() -> void:
	if _settings_back == "pause":
		show_pause()
	else:
		show_title()

func _sb(bg: Color, border: Color, radius = 10, bw = 1, shadow := 0, shadow_a := 0.32) -> StyleBoxFlat:
	var s = StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 18
	s.content_margin_right = 18
	s.content_margin_top = 12
	s.content_margin_bottom = 12
	s.anti_aliasing = true
	if shadow > 0:
		s.shadow_color = Color(0, 0, 0, shadow_a)
		s.shadow_size = shadow
		s.shadow_offset = Vector2(0, 5)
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
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", fs)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_stylebox_override("normal", _sb(bg, EDGE, 10))
	b.add_theme_stylebox_override("hover", _sb(bg.lightened(0.12), Color(1, 1, 1, 0.38), 10, 1, 10, 0.35))
	b.add_theme_stylebox_override("pressed", _sb(bg.darkened(0.14), Color(1, 1, 1, 0.5), 10))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_smooth_button(b)
	return b

## Hover / press motion shared by every menu button: a gentle lift on hover and
## a soft squash on click, tweened so it feels fluid instead of snapping.
func _smooth_button(b: Button) -> void:
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.mouse_entered.connect(func(): _tween_scale(b, Vector2(1.022, 1.022), 0.11))
	b.mouse_exited.connect(func(): _tween_scale(b, Vector2.ONE, 0.13))
	b.button_down.connect(func(): _tween_scale(b, Vector2(0.982, 0.982), 0.05))
	b.button_up.connect(func(): _tween_scale(b, Vector2(1.022, 1.022) if b.is_hovered() else Vector2.ONE, 0.09))
	b.resized.connect(func(): b.pivot_offset = b.size * 0.5)

func _tween_scale(c: Control, target: Vector2, secs: float) -> void:
	if c.has_meta("_st"):
		var old = c.get_meta("_st")
		if old != null:
			old.kill()
	var tw = c.create_tween()
	tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "scale", target, secs)
	c.set_meta("_st", tw)

func _pill(text: String, col: Color) -> PanelContainer:
	var st = StyleBoxFlat.new()
	st.bg_color = Color(col, 0.16)
	st.border_color = Color(col, 0.5)
	st.set_border_width_all(1)
	st.set_corner_radius_all(9)
	st.content_margin_left = 9
	st.content_margin_right = 9
	st.content_margin_top = 2
	st.content_margin_bottom = 2
	st.anti_aliasing = true
	var pill = PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_theme_stylebox_override("panel", st)
	var lbl = _label(text, 10, col)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(lbl)
	return pill

func _reset() -> void:
	if is_instance_valid(_screen):
		remove_child(_screen)
		_screen.queue_free()
	_screen = Control.new()
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_screen)
	var tint = Backdrop.new()
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(tint)
	# every page fades in softly instead of popping in
	_screen.modulate.a = 0.0
	var fade = _screen.create_tween()
	fade.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	fade.tween_property(_screen, "modulate:a", 1.0, 0.16)
	# keep the mouse-blocking layer above the faded-in content
	_screen.move_child(tint, 0)

func _centre(w: float, h: float) -> VBoxContainer:
	var panel = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -w * 0.5
	panel.offset_right = w * 0.5
	panel.offset_top = -h * 0.5
	panel.offset_bottom = h * 0.5
	panel.add_theme_stylebox_override("panel", _sb(INK, Color(0.82, 0.87, 0.94, 0.22), 18, 1, 38, 0.55))
	_screen.add_child(panel)
	# soft settle: panel grows a hair while fading in
	panel.pivot_offset = Vector2(w * 0.5, h * 0.5)
	panel.scale = Vector2(0.965, 0.965)
	panel.modulate.a = 0.0
	var tw = panel.create_tween().set_parallel(true)
	tw.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(panel, "scale", Vector2.ONE, 0.20)
	tw.tween_property(panel, "modulate:a", 1.0, 0.16)
	var v = VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)
	return v

func show_title() -> void:
	_page = "title"
	_reset()
	var v = _centre(560, 448)
	v.add_child(_label("GRAYBOX", 46, TEXT))
	var bar_wrap = CenterContainer.new()
	var bar = ColorRect.new()
	bar.color = GREEN
	bar.custom_minimum_size = Vector2(58, 3)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_wrap.add_child(bar)
	v.add_child(bar_wrap)
	v.add_child(_label("A physics-driven battle simulator", 14, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 10
	v.add_child(gap)

	var play = _button("PLAY", Vector2(0, 84), GREEN, Color(0.04, 0.14, 0.07), 30)
	play.add_theme_color_override("font_color", Color(0.03, 0.12, 0.05))
	play.add_theme_color_override("font_hover_color", Color(0.02, 0.1, 0.04))
	play.add_theme_stylebox_override("normal", _sb(GREEN, GREEN_HI, 12, 2, 16, 0.45))
	play.add_theme_stylebox_override("hover", _sb(GREEN_HI, Color(0.6, 1, 0.7), 12, 2, 22, 0.55))
	play.add_theme_stylebox_override("pressed", _sb(GREEN.darkened(0.15), GREEN, 12, 2, 10, 0.4))
	play.pressed.connect(show_modes)
	v.add_child(play)
	v.add_child(_label("Choose a game mode to continue", 12, MUTED))

	var settings = _button("SETTINGS", Vector2(0, 40), Color(0.11, 0.13, 0.16), TEXT, 13)
	settings.pressed.connect(func(): show_settings("title"))
	v.add_child(settings)

func show_modes() -> void:
	_page = "modes"
	_reset()
	var v = _centre(600, 536)
	v.add_child(_label("CHOOSE A MODE", 30, TEXT))
	v.add_child(_label("Three ways to play on the Gray Box", 13, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 6
	v.add_child(gap)

	var war = _button("WAR", Vector2(0, 74), Color(0.24, 0.13, 0.08), Color(1, 0.88, 0.72), 20)
	war.add_theme_stylebox_override("normal", _sb(Color(0.24, 0.13, 0.08), Color(1, 0.72, 0.42, 0.28), 12, 1, 10, 0.3))
	war.add_theme_stylebox_override("hover", _sb(Color(0.32, 0.17, 0.1), Color(1, 0.78, 0.5, 0.55), 12, 1, 16, 0.4))
	war.add_theme_stylebox_override("pressed", _sb(Color(0.2, 0.11, 0.07), Color(1, 0.78, 0.5, 0.6), 12, 1))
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

	var third = _button("THIRD PERSON", Vector2(0, 74), Color(0.11, 0.2, 0.18), Color(0.78, 1.0, 0.92), 20)
	third.add_theme_stylebox_override("normal", _sb(Color(0.11, 0.2, 0.18), Color(0.45, 0.95, 0.75, 0.28), 12, 1, 10, 0.3))
	third.add_theme_stylebox_override("hover", _sb(Color(0.15, 0.27, 0.24), Color(0.55, 1.0, 0.8, 0.55), 12, 1, 16, 0.4))
	third.add_theme_stylebox_override("pressed", _sb(Color(0.09, 0.17, 0.15), Color(0.55, 1.0, 0.8, 0.6), 12, 1))
	third.pressed.connect(func():
		_mode = "third_person"
		show_maps())
	v.add_child(third)
	v.add_child(_label("Third-person over-the-shoulder sandbox", 11, MUTED))

	var back = _button("BACK", Vector2(0, 36), Color(0.1, 0.11, 0.13), MUTED, 12)
	back.pressed.connect(show_title)
	v.add_child(back)

func show_maps() -> void:
	_page = "maps"
	_reset()
	var v = _centre(600, 560)
	v.add_child(_label("CHOOSE A MAP", 30, TEXT))
	v.add_child(_label("Gray Box and City Block  ·  pick where to play", 13, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 4
	v.add_child(gap)

	var card = Button.new()
	card.name = "MapCard"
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
	var ready_pill = _pill("READY", GREEN_HI)
	ready_pill.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	ready_pill.offset_left = -76
	ready_pill.offset_right = -16
	ready_pill.offset_top = 16
	ready_pill.offset_bottom = 38
	card.add_child(ready_pill)
	_smooth_button(card)
	card.pressed.connect(_launch)

	# City Block: playable in Sandbox on the night city map; War keeps it SOON.
	var city_ready: bool = _mode != "war"
	var city = Button.new()
	city.name = "CityCard"
	city.custom_minimum_size = Vector2(0, 158)
	city.focus_mode = Control.FOCUS_NONE
	city.add_theme_stylebox_override("normal", _sb(Color(0.115, 0.125, 0.135), EDGE, 9))
	city.add_theme_stylebox_override("hover", _sb(Color(0.16, 0.175, 0.19), Color(1, 1, 1, 0.32), 9))
	city.add_theme_stylebox_override("pressed", _sb(Color(0.1, 0.11, 0.12), GREEN, 9))
	city.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	v.add_child(city)
	var city_thumb = MapThumb.new()
	city_thumb.kind = "city"
	city_thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	city_thumb.offset_left = 12
	city_thumb.offset_right = -12
	city_thumb.offset_top = 10
	city_thumb.offset_bottom = -34
	city_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	city.add_child(city_thumb)
	var city_cap = _label("CITY BLOCK", 12, TEXT)
	city_cap.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	city_cap.offset_top = -28
	city_cap.offset_bottom = -6
	city_cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	city.add_child(city_cap)
	var city_pill = _pill("READY" if city_ready else "SOON", GREEN_HI if city_ready else Color(0.72, 0.78, 0.88))
	city_pill.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	city_pill.offset_left = -76
	city_pill.offset_right = -16
	city_pill.offset_top = 16
	city_pill.offset_bottom = 38
	city.add_child(city_pill)
	_smooth_button(city)
	if city_ready:
		city.pressed.connect(_launch_city)

	# City Park: playable in Sandbox on the night park map.
	var park_ready: bool = _mode != "war"
	var park = Button.new()
	park.name = "CityParkCard"
	park.custom_minimum_size = Vector2(0, 158)
	park.focus_mode = Control.FOCUS_NONE
	park.add_theme_stylebox_override("normal", _sb(Color(0.115, 0.125, 0.135), EDGE, 9))
	park.add_theme_stylebox_override("hover", _sb(Color(0.16, 0.175, 0.19), Color(1, 1, 1, 0.32), 9))
	park.add_theme_stylebox_override("pressed", _sb(Color(0.1, 0.11, 0.12), GREEN, 9))
	park.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	v.add_child(park)
	var park_thumb = MapThumb.new()
	park_thumb.kind = "city"
	park_thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	park_thumb.offset_left = 12
	park_thumb.offset_right = -12
	park_thumb.offset_top = 10
	park_thumb.offset_bottom = -34
	park_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	park.add_child(park_thumb)
	var park_cap = _label("CITY PARK", 12, TEXT)
	park_cap.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	park_cap.offset_top = -28
	park_cap.offset_bottom = -6
	park_cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	park.add_child(park_cap)
	var park_pill = _pill("READY" if park_ready else "SOON", GREEN_HI if park_ready else Color(0.72, 0.78, 0.88))
	park_pill.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	park_pill.offset_left = -76
	park_pill.offset_right = -16
	park_pill.offset_top = 16
	park_pill.offset_bottom = 38
	park.add_child(park_pill)
	_smooth_button(park)
	if park_ready:
		park.pressed.connect(_launch_city_park)

	var back = _button("BACK", Vector2(0, 36), Color(0.1, 0.11, 0.13), MUTED, 12)
	back.pressed.connect(show_modes)
	v.add_child(back)

func show_pause(third_person := false) -> void:
	_page = "pause"
	_pause_third_person = third_person
	_reset()
	var v = _centre(430, 384)
	v.add_child(_label("PAUSED", 30, TEXT))
	v.add_child(_label("Take a breather", 12, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 8
	v.add_child(gap)

	var resume = _button("RESUME", Vector2(0, 58), GREEN, Color(0.04, 0.14, 0.07), 20)
	resume.add_theme_color_override("font_color", Color(0.03, 0.12, 0.05))
	resume.add_theme_color_override("font_hover_color", Color(0.02, 0.1, 0.04))
	resume.add_theme_stylebox_override("normal", _sb(GREEN, GREEN_HI, 12, 2, 14, 0.42))
	resume.add_theme_stylebox_override("hover", _sb(GREEN_HI, Color(0.6, 1, 0.7), 12, 2, 20, 0.5))
	resume.add_theme_stylebox_override("pressed", _sb(GREEN.darkened(0.15), GREEN, 12, 2, 8, 0.38))
	resume.pressed.connect(func(): resume_requested.emit())
	v.add_child(resume)

	var view = _button("3RD PERSON: ON" if _pause_third_person else "3RD PERSON: OFF", Vector2(0, 44), Color(0.11, 0.2, 0.18) if _pause_third_person else Color(0.11, 0.13, 0.16), Color(0.78, 1.0, 0.92) if _pause_third_person else TEXT, 14)
	view.name = "ViewToggle"
	view.pressed.connect(func():
		_pause_third_person = not _pause_third_person
		view.text = "3RD PERSON: ON" if _pause_third_person else "3RD PERSON: OFF"
		third_person_toggled.emit(_pause_third_person))
	v.add_child(view)

	var settings = _button("SETTINGS", Vector2(0, 44), Color(0.11, 0.13, 0.16), TEXT, 14)
	settings.pressed.connect(func(): show_settings("pause"))
	v.add_child(settings)

	var menu = _button("MAIN MENU", Vector2(0, 44), Color(0.1, 0.11, 0.13), MUTED, 14)
	menu.pressed.connect(func(): menu_requested.emit())
	v.add_child(menu)

func show_settings(back := "title") -> void:
	_page = "settings"
	_settings_back = back
	_reset()
	var v = _centre(640, 590)
	v.add_child(_label("SETTINGS", 30, TEXT))
	v.add_child(_label("Changes save automatically", 12, MUTED))
	var gap = Control.new()
	gap.custom_minimum_size.y = 4
	v.add_child(gap)

	_slider_row(v, "MOUSE SENSITIVITY", "mouse_sensitivity", 0.0008, 0.005, 0.0001, func(x): return "%.1f" % (x * 1000.0))
	_slider_row(v, "FIELD OF VIEW", "fov", 65.0, 105.0, 1.0, func(x): return "%d°" % int(round(x)))
	_slider_row(v, "MASTER VOLUME", "master_volume", 0.0, 1.0, 0.01, func(x): return "%d%%" % int(round(x * 100.0)))

	_check_row(v, "FULLSCREEN", "fullscreen")
	_check_row(v, "VSYNC", "vsync")
	_check_row(v, "VOXEL GRAPHICS", "voxel_graphics")
	_choice_row(v, "VOXEL QUALITY", "voxel_quality", ["1/2", "1/3", "1/4"])
	_check_row(v, "SHOW HINTS", "show_hints")
	_check_row(v, "SHOW CROSSHAIR", "show_crosshair")
	_check_row(v, "SHOW FPS", "show_fps")

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	v.add_child(actions)
	var reset = _button("RESET DEFAULTS", Vector2(0, 40), Color(0.12, 0.11, 0.1), MUTED, 12)
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.pressed.connect(func():
		Settings.reset_defaults()
		show_settings(_settings_back))
	actions.add_child(reset)
	var back_btn = _button("BACK", Vector2(0, 40), Color(0.1, 0.11, 0.13), MUTED, 12)
	back_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_btn.pressed.connect(_back_from_settings)
	actions.add_child(back_btn)

func _slider_row(parent: Control, label_text: String, key: String, min_v: float, max_v: float, step: float, fmt: Callable) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var name_label := Label.new()
	name_label.text = label_text
	name_label.custom_minimum_size = Vector2(190, 28)
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.add_theme_color_override("font_color", MUTED)
	row.add_child(name_label)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = float(Settings.get_value(key))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(220, 24)
	slider.focus_mode = Control.FOCUS_NONE
	row.add_child(slider)
	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(62, 28)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_font_size_override("font_size", 13)
	value_label.add_theme_color_override("font_color", TEXT)
	value_label.text = fmt.call(slider.value)
	row.add_child(value_label)
	slider.value_changed.connect(func(val: float):
		Settings.set_value(key, val)
		value_label.text = fmt.call(val))

func _check_row(parent: Control, label_text: String, key: String) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name_label := Label.new()
	name_label.text = label_text
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.add_theme_color_override("font_color", MUTED)
	row.add_child(name_label)
	var check := CheckButton.new()
	check.button_pressed = bool(Settings.get_value(key))
	check.focus_mode = Control.FOCUS_NONE
	check.toggled.connect(func(on: bool): Settings.set_value(key, on))
	row.add_child(check)


func _choice_row(parent: Control, label_text: String, key: String, options: Array) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name_label := Label.new()
	name_label.text = label_text
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.add_theme_color_override("font_color", MUTED)
	row.add_child(name_label)
	var btn := _button("", Vector2(86, 28), Color(0.12, 0.14, 0.17), TEXT, 12)
	btn.text = String(options[clampi(int(Settings.get_value(key)), 0, options.size() - 1)])
	btn.pressed.connect(func():
		var next := (clampi(int(Settings.get_value(key)), 0, options.size() - 1) + 1) % options.size()
		Settings.set_value(key, next)
		btn.text = String(options[clampi(next, 0, options.size() - 1)]))
	row.add_child(btn)


func _launch() -> void:
	if _mode == "war":
		war_requested.emit("graybox")
	elif _mode == "third_person":
		third_person_requested.emit("graybox")
	else:
		sandbox_requested.emit("graybox")

func _launch_city() -> void:
	if _mode == "war":
		return
	if _mode == "third_person":
		third_person_requested.emit("city")
	else:
		sandbox_requested.emit("city")

func _launch_city_park() -> void:
	if _mode == "war":
		return
	if _mode == "third_person":
		third_person_requested.emit("city_park")
	else:
		sandbox_requested.emit("city_park")

func hide_menu() -> void:
	visible = false

func return_to_menu() -> void:
	visible = true
	show_title()

## Soft dark backdrop behind every menu page: vertical tint gradient plus a
## faint cool glow around the centre, replacing the flat black overlay.
class Backdrop extends Control:
	func _draw() -> void:
		var s = size
		var bands := 28
		for i in bands:
			var t := float(i) / float(bands - 1)
			var mid := 1.0 - absf(t - 0.5) * 2.0
			var c := Color(0.015, 0.022, 0.04, 0.78).lerp(Color(0.055, 0.085, 0.14, 0.52), smoothstep(0.0, 1.0, mid))
			draw_rect(Rect2(0, s.y * float(i) / bands, s.x, s.y / float(bands) + 1.0), c)
		var c0 = s * 0.5
		var m := minf(s.x, s.y)
		for i in 7:
			draw_circle(c0, m * (0.16 + i * 0.085), Color(0.3, 0.55, 0.42, 0.010))

class MapThumb extends Control:
	var kind := "graybox"

	func _draw() -> void:
		var s = size
		var pad = 4.0
		var w = s.x - pad * 2.0
		var h = s.y - pad * 2.0
		var o = Vector2(pad, pad)
		if kind == "city":
			_draw_city(o, w, h)
			return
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

	## Night-time city skyline icon: deep blue sky with stars and a moon over
	## layered dark towers with lit windows and a street with lane dashes.
	func _draw_city(o: Vector2, w: float, h: float) -> void:
		var bands := 14
		for i in bands:
			var t := float(i) / float(bands - 1)
			var c := Color(0.025, 0.04, 0.11).lerp(Color(0.14, 0.12, 0.27), t)
			draw_rect(Rect2(o.x, o.y + h * float(i) / bands, w, h / float(bands) + 1.0), c)
		# stars
		for i in 28:
			var u := fposmod(float(i) * 0.6180339 + 0.13, 1.0)
			var v := fposmod(float(i) * 0.3819660 + 0.07, 1.0) * 0.6
			var sp := o + Vector2(u * w, v * h)
			draw_circle(sp, 1.0 if i % 3 != 0 else 1.5, Color(0.85, 0.9, 1.0, 0.45 + 0.35 * float(i % 2)))
		# moon with a soft halo and two craters
		var mr := minf(w, h)
		var mp := o + Vector2(w * 0.84, h * 0.23)
		draw_circle(mp, mr * 0.135, Color(0.72, 0.8, 1.0, 0.10))
		draw_circle(mp, mr * 0.082, Color(0.96, 0.94, 0.82))
		draw_circle(mp + Vector2(-mr * 0.024, mr * 0.018), mr * 0.016, Color(0.86, 0.84, 0.72))
		draw_circle(mp + Vector2(mr * 0.022, -mr * 0.020), mr * 0.011, Color(0.86, 0.84, 0.72))
		# far skyline
		var base := o.y + h * 0.83
		var far := [
			[0.03, 0.12, 0.40], [0.13, 0.09, 0.55], [0.21, 0.14, 0.33],
			[0.34, 0.10, 0.47], [0.43, 0.13, 0.27], [0.55, 0.09, 0.50],
			[0.63, 0.14, 0.35], [0.76, 0.10, 0.45], [0.85, 0.13, 0.29],
		]
		for b in far:
			var bx: float = o.x + w * float(b[0])
			var bw: float = w * float(b[1])
			var bh: float = h * float(b[2])
			var br := Rect2(bx, base - bh, bw, bh)
			draw_rect(br, Color(0.10, 0.12, 0.25))
			# roof antenna on some towers
			if float(b[2]) > 0.44:
				draw_line(Vector2(bx + bw * 0.5, base - bh), Vector2(bx + bw * 0.5, base - bh - h * 0.07), Color(0.16, 0.18, 0.32), 1.5)
				draw_circle(Vector2(bx + bw * 0.5, base - bh - h * 0.07), 1.6, Color(1.0, 0.25, 0.22))
		# near towers with lit windows and neon signs
		var near := [
			[0.06, 0.16, 0.30, Color(0.07, 0.085, 0.17), Color(1.0, 0.82, 0.42)],
			[0.25, 0.13, 0.38, Color(0.08, 0.095, 0.19), Color(0.55, 0.9, 1.0)],
			[0.40, 0.17, 0.26, Color(0.065, 0.08, 0.16), Color(1.0, 0.78, 0.36)],
			[0.59, 0.11, 0.34, Color(0.08, 0.095, 0.19), Color(1.0, 0.55, 0.75)],
			[0.72, 0.18, 0.28, Color(0.065, 0.08, 0.16), Color(1.0, 0.82, 0.42)],
		]
		for i in near.size():
			var n = near[i]
			var nx: float = o.x + w * float(n[0])
			var nw: float = w * float(n[1])
			var nh: float = h * float(n[2])
			var nr := Rect2(nx, base - nh, nw, nh)
			draw_rect(nr, n[3])
			draw_rect(Rect2(nx, base - nh, nw, 2.0), Color(0.2, 0.24, 0.42))
			var lit: Color = n[4]
			var cols := maxi(3, int(nw / maxf(10.0, w * 0.018)))
			var rows := maxi(3, int(nh / maxf(9.0, h * 0.075)))
			var cell_w := nw / float(cols)
			var cell_h := nh / float(rows)
			for r in rows:
				for c2 in cols:
					var hsh := (r * 17 + c2 * 31 + i * 13) % 10
					if hsh < 5:
						continue
					var wc: Color = lit if hsh % 3 != 0 else Color(lit.r * 0.65, lit.g * 0.65, lit.b * 0.65, 0.9)
					var wr := Rect2(nx + c2 * cell_w + cell_w * 0.24, base - nh + r * cell_h + cell_h * 0.24, cell_w * 0.52, cell_h * 0.46)
					draw_rect(wr, Color(wc, 0.92))
			# neon sign strip on two towers
			if i == 1 or i == 3:
				var sc: Color = Color(1.0, 0.3, 0.65) if i == 1 else Color(0.35, 0.95, 1.0)
				draw_rect(Rect2(nx + nw * 0.22, base - nh + h * 0.055, nw * 0.56, maxf(3.0, h * 0.03)), Color(sc, 0.95))
				draw_rect(Rect2(nx + nw * 0.14, base - nh + h * 0.035, nw * 0.72, maxf(4.0, h * 0.05)), Color(sc, 0.16))
		# street
		draw_rect(Rect2(o.x, base, w, o.y + h - base), Color(0.05, 0.055, 0.085))
		draw_rect(Rect2(o.x, base, w, 2.0), Color(0.22, 0.24, 0.34))
		var dash_w := w * 0.055
		for i in 9:
			draw_rect(Rect2(o.x + w * (0.055 + i * 0.11), o.y + h * 0.92, dash_w, maxf(2.0, h * 0.02)), Color(0.92, 0.78, 0.3, 0.85))
		# warm lamp glows along the kerb
		for i in 5:
			var gp := o + Vector2(w * (0.12 + i * 0.19), base - h * 0.015)
			draw_circle(gp, h * 0.034, Color(1.0, 0.78, 0.4, 0.10))
			draw_circle(gp, maxf(1.2, h * 0.011), Color(1.0, 0.86, 0.55, 0.9))

# ---------------------------------------------------------------- sandbox HUD

class Hud extends Control:
	## The HUD: crosshair and hit / kill markers, weapon card (ammo pips, reload
	## ring), weapon slots, population panel, kill feed, screen blood and the
	## control hints. Everything is drawn in _draw (no scene).

	var ammo := 30
	var mag_size := 30
	var reloading := false
	var reload_frac := 1.0
	var alive := 0
	var down := 0
	var in_cover := 0
	var spread := 0.0
	var hit_flash := 0.0
	var kill_flash := 0.0
	var hint_time := 20.0
	var flying := false
	var fly_speed := 10.0
	var recording := false           # clip recording: no hints / fly banner
	var weapon := "RIFLE"
	var weapon_idx := 0
	var ai_on := true
	var gore_level := 1
	var crouching := false
	var show_hints := true
	var show_crosshair := true
	var show_fps := false
	var out_cold := 0
	var xray_on := false
	var target_person = null        # body under the crosshair (readout + vitals)
	var target_t := 0.0
	var slowmo_t := 0.0
	var slowmo_dur := 1.0
	var slowmo_sub := ""
	var _ecg_phase := 0.0

	const COL := Color(0.93, 0.95, 0.97, 0.94)
	const DIM := Color(0.72, 0.76, 0.8, 0.7)
	const RED := Color(0.94, 0.16, 0.14, 0.97)
	const ACC := Color(0.98, 0.32, 0.24, 1.0)
	const PANEL := Color(0.04, 0.05, 0.065, 0.58)
	const PANEL_EDGE := Color(1, 1, 1, 0.07)
	const SLOTS := ["RIFLE", "SHOTGUN", "GRENADE"]
	const GORE_NAMES := ["LOW", "NORMAL", "EXTREME", "ULTRA"]

	var _feed: Array = []            # [{text, sub, t, col}]
	var _splats: Array = []          # screen blood [{p, r, t, seed}]
	var _box: StyleBoxFlat
	var _rng := RandomNumberGenerator.new()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_box = StyleBoxFlat.new()
		_box.bg_color = PANEL
		_box.set_corner_radius_all(9)
		_box.border_color = PANEL_EDGE
		_box.set_border_width_all(1)
		_box.anti_aliasing = true
		var g := get_node_or_null("/root/Gore")
		if g != null:
			g.screen_blood.connect(_on_screen_blood)
		var fx := get_node_or_null("/root/FX")
		if fx != null and fx.has_signal("slowmo_started"):
			fx.slowmo_started.connect(_on_slowmo)

	func _on_slowmo(scale: float, recover_time: float) -> void:
		# the banner lasts as long as the slow-mo itself, a little longer in real time
		slowmo_dur = 0.55 + recover_time * (1.0 + (1.0 - scale))
		slowmo_t = slowmo_dur

	func flash_hit() -> void:
		hit_flash = 0.15
		hint_time = minf(hint_time, 5.0)

	func flash_kill() -> void:
		kill_flash = 0.45

	## A line in the kill feed (top right).
	func feed(text: String, sub := "", col := COL) -> void:
		_feed.push_front({"text": text, "sub": sub, "t": 5.0, "col": col})
		while _feed.size() > 6:
			_feed.pop_back()

	## Blood on the camera: `amount` 0..1, `at` screen position.
	func _on_screen_blood(amount: float, at: Vector2) -> void:
		if recording and _splats.size() > 12:
			return
		var vp := size
		var p := at
		if p.x < 0 or p.y < 0 or p.x > vp.x or p.y > vp.y:
			# away from the crosshair: around the edges of the view
			var ang := _rng.randf() * TAU
			var e := Vector2(cos(ang), sin(ang) * 0.8) * _rng.randf_range(0.55, 0.95)
			p = vp * 0.5 + e * vp * 0.5
		# keep the middle readable: blood near the crosshair slides outwards
		var off := (p - vp * 0.5) / (vp * 0.5)
		if off.length() < 0.45:
			var dir := off.normalized() if off.length() > 0.01 else Vector2(cos(_rng.randf() * TAU), sin(_rng.randf() * TAU))
			p = vp * 0.5 + dir * _rng.randf_range(0.5, 0.85) * vp * 0.5
		# stays on the lens until the blood is cleaned (clear_blood)
		_splats.append({"p": p, "r": lerpf(14.0, 46.0, amount) * _rng.randf_range(0.7, 1.3), "t": 3.5, "seed": _rng.randi()})

	## Wash the blood off the lens.
	func clear_blood() -> void:
		_splats.clear()
		queue_redraw()

	func _process(delta: float) -> void:
		hit_flash = maxf(0.0, hit_flash - delta)
		kill_flash = maxf(0.0, kill_flash - delta)
		hint_time = maxf(0.0, hint_time - delta)
		target_t = maxf(0.0, target_t - delta)
		slowmo_t = maxf(0.0, slowmo_t - delta)
		if target_person != null and (not is_instance_valid(target_person) or target_t <= 0.0):
			target_person = null
		if is_instance_valid(target_person) and target_person.has_method("heart_rate"):
			_ecg_phase += delta * float(target_person.heart_rate()) / 60.0
		for f in _feed:
			f.t = float(f.t) - delta
		while not _feed.is_empty() and float(_feed.back().t) <= 0.0:
			_feed.pop_back()
		for s in _splats:
			s.t = maxf(0.0, float(s.t) - delta)
		queue_redraw()

	func _panel(r: Rect2, col := PANEL) -> void:
		_box.bg_color = col
		draw_style_box(_box, r)

	func _text(font: Font, pos: Vector2, s: String, sz: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
		# a soft dark outline keeps text readable on bright floors
		draw_string_outline(font, pos, s, align, width, sz, 4, Color(0, 0, 0, col.a * 0.35))
		draw_string(font, pos, s, align, width, sz, col)

	func _draw() -> void:
		var vp := size
		var font := ThemeDB.fallback_font
		var c := vp * 0.5

		_draw_screen_blood()

		# ---- crosshair (with a dark outline)
		var col := Color(0.55, 0.9, 1.0, 0.95) if flying else COL
		if show_crosshair:
			var gap := 5.0 + spread * 3.2
			var ln := 8.0
			for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				draw_line(c + d * gap, c + d * (gap + ln), Color(0, 0, 0, 0.45), 4.0, true)
			for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				draw_line(c + d * gap, c + d * (gap + ln), col, 2.0, true)
			draw_circle(c, 2.0, Color(0, 0, 0, 0.45))
			draw_circle(c, 1.3, col)

		# ---- hit / kill marker
		if kill_flash > 0.0:
			var k := clampf(kill_flash / 0.3, 0.0, 1.0)
			var a := 8.0 + (1.0 - k) * 4.0
			var b := 20.0 + (1.0 - k) * 6.0
			for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_line(c + d * a, c + d * b, Color(0, 0, 0, 0.5 * k), 5.0, true)
				draw_line(c + d * a, c + d * b, Color(RED, k), 3.0, true)
		elif hit_flash > 0.0:
			var hc := Color(1, 1, 1, clampf(hit_flash / 0.1, 0.0, 1.0))
			for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_line(c + d * 7.0, c + d * 15.0, hc, 2.2, true)

		# ---- slow-motion banner
		if slowmo_t > 0.0 and not recording:
			var sa := clampf(slowmo_t / 0.35, 0.0, 1.0)
			var st := "S L O W   M O T I O N"
			var sw := font.get_string_size(st, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
			var has_sub := slowmo_sub != ""
			_panel(Rect2(c.x - sw * 0.5 - 22, 72, sw + 44, 58 if has_sub else 36), Color(PANEL, PANEL.a * sa))
			draw_rect(Rect2(c.x - sw * 0.5 - 22, 72, sw + 44, 2), Color(ACC, sa))
			draw_string_outline(font, Vector2(c.x - sw * 0.5, 97), st, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, 4, Color(0, 0, 0, 0.4 * sa))
			draw_string(font, Vector2(c.x - sw * 0.5, 97), st, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(COL, sa))
			if has_sub:
				var ssw := font.get_string_size(slowmo_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
				draw_string(font, Vector2(c.x - ssw * 0.5, 117), slowmo_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.62, 0.4, sa))

		# ---- title
		_panel(Rect2(16, 16, 200, 40))
		_text(font, Vector2(30, 44), "GRAYBOX", 22, COL)
		var tw := font.get_string_size("GRAYBOX", HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
		draw_string(font, Vector2(34 + tw, 44), "sandbox", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, DIM)
		draw_rect(Rect2(16, 26, 3, 20), ACC)
		if show_fps:
			var fps := Engine.get_frames_per_second()
			var fps_text := "FPS %d" % fps
			_panel(Rect2(16, 62, 84, 24))
			_text(font, Vector2(26, 79), fps_text, 12, COL if fps >= 45 else RED)

		# ---- population panel (top right)
		var pw := 392.0
		var px := vp.x - pw - 16.0
		_panel(Rect2(px, 16, pw, 40))
		var cells := [["ALIVE", str(alive), COL], ["DOWN", str(down), RED if down > 0 else COL], ["OUT COLD", str(out_cold), Color(1.0, 0.85, 0.3, 0.95) if out_cold > 0 else COL], ["IN COVER", str(in_cover), Color(0.55, 0.85, 1.0, 0.95)]]
		for i in cells.size():
			var cx := px + 14.0 + i * (pw - 20.0) / 4.0
			draw_string(font, Vector2(cx, 31), cells[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, DIM)
			_text(font, Vector2(cx, 50), cells[i][1], 18, cells[i][2])

		# ---- kill feed
		var fy := 72.0
		for f in _feed:
			var a := clampf(float(f.t) / 0.6, 0.0, 1.0)
			var txt: String = f.text
			var sub: String = f.sub
			var w1 := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
			var w2 := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x if sub != "" else 0.0
			var bw := w1 + w2 + (34.0 if sub != "" else 24.0)
			var bx := vp.x - 16.0 - bw
			_panel(Rect2(bx, fy, bw, 26), Color(PANEL, PANEL.a * a))
			draw_rect(Rect2(bx, fy + 5, 3, 16), Color(f.col, a))
			draw_string(font, Vector2(bx + 12, fy + 18), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(f.col, a))
			if sub != "":
				draw_string(font, Vector2(bx + 22 + w1, fy + 18), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(DIM, DIM.a * a))
			fy += 31.0

		# ---- body readout + vitals card
		_draw_readout(font, vp)
		_draw_vitals(font, vp)

		# ---- weapon card (bottom right)
		var cw := 236.0
		var ch := 86.0
		var cx0 := vp.x - cw - 16.0
		var cy0 := vp.y - ch - 16.0
		_panel(Rect2(cx0, cy0, cw, ch))
		draw_string(font, Vector2(cx0 + 16, cy0 + 24), weapon, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, DIM)
		var ammo_col := COL if ammo > 0 else RED
		if weapon == "GRENADE":
			_text(font, Vector2(cx0 + 16, cy0 + 62), "INF", 32, COL)
		else:
			var at := str(ammo)
			_text(font, Vector2(cx0 + 16, cy0 + 62), at, 34, ammo_col)
			var aw := font.get_string_size(at, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x
			draw_string(font, Vector2(cx0 + 22 + aw, cy0 + 62), "/ %d" % mag_size, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, DIM)
			# magazine pips
			var n := mini(mag_size, 30)
			var pip_w := minf(4.0, (cw - 32.0) / float(n) - 2.0)
			for i in n:
				var full := i < int(round(float(ammo) / float(mag_size) * n))
				draw_rect(Rect2(cx0 + 16 + i * (pip_w + 2.0), cy0 + ch - 14, pip_w, 5), Color(COL, 0.9) if full else Color(1, 1, 1, 0.13))
		if reloading:
			var rc := Vector2(cx0 + cw - 36, cy0 + 44)
			draw_arc(rc, 17.0, 0.0, TAU, 40, Color(1, 1, 1, 0.14), 3.0, true)
			draw_arc(rc, 17.0, -PI * 0.5, -PI * 0.5 + TAU * (1.0 - reload_frac), 40, ACC, 3.0, true)
			draw_string(font, Vector2(rc.x - 30, rc.y + 34), "RELOAD", HORIZONTAL_ALIGNMENT_CENTER, 60, 10, COL)

		# ---- weapon slots (bottom centre-left)
		var sx := 16.0
		var sy := vp.y - 16.0 - 38.0
		for i in SLOTS.size():
			var on := i == weapon_idx
			var label: String = "%d  %s" % [i + 1, SLOTS[i]]
			var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 24.0
			_panel(Rect2(sx, sy, w, 38), Color(0.12, 0.05, 0.05, 0.7) if on else PANEL)
			if on:
				draw_rect(Rect2(sx, sy + 34, w, 4), ACC)
			draw_string(font, Vector2(sx + 12, sy + 24), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL if on else DIM)
			sx += w + 6.0
		# status chips
		var chips := ["AI %s" % ("ON" if ai_on else "OFF"), "GORE %s" % GORE_NAMES[clampi(gore_level, 0, 3)]]
		if crouching:
			chips.append("CROUCH")
		if xray_on:
			chips.append("X-RAY")
		for s in chips:
			var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 20.0
			_panel(Rect2(sx + 8, sy + 8, w, 22))
			draw_string(font, Vector2(sx + 18, sy + 23), s, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, DIM)
			sx += w + 6.0

		# ---- hints
		if show_hints and hint_time > 0.0 and not recording:
			var ha := clampf(hint_time / 1.5, 0.0, 1.0)
			var rows := [
				[["WASD", "move"], ["SHIFT", "sprint"], ["CTRL", "crouch"], ["SPACE", "jump"], ["LMB", "fire"], ["RMB", "aim"], ["R", "reload"]],
				[["1 2 3", "weapons"], ["G", "spawn"], ["X", "clear people"], ["C", "clean blood"], ["B", "gore level"]],
				[["T", "AI on/off"], ["V", "fly"], ["H", "x-ray"], ["F", "revive"], ["F5", "3rd person"], ["ESC", "pause"]],
			]
			var y := vp.y - 16.0 - 38.0 - 14.0 - rows.size() * 28.0
			for row in rows:
				var x := 16.0
				for kv in row:
					var kw := font.get_string_size(kv[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 14.0
					_box.bg_color = Color(1, 1, 1, 0.12 * ha)
					draw_style_box(_box, Rect2(x, y, kw, 20))
					draw_string(font, Vector2(x + 7, y + 14), kv[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.9 * ha))
					x += kw + 6.0
					draw_string(font, Vector2(x, y + 14), kv[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.85, 0.87, 0.9, 0.75 * ha))
					x += font.get_string_size(kv[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
				y += 28.0

		# ---- fly mode banner
		if flying and not recording:
			var fl := "FLY  %.0f m/s" % fly_speed
			var fw := font.get_string_size(fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
			_panel(Rect2(c.x - fw * 0.5 - 14, c.y + 34, fw + 28, 28))
			draw_string(font, Vector2(c.x - fw * 0.5, c.y + 54), fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.6, 0.92, 1.0, 0.95))
			var sub := "SPACE up  CTRL down  SHIFT boost  WHEEL speed  V land"
			draw_string(font, Vector2(c.x - font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x * 0.5, c.y + 80), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.82, 0.88, 0.92, 0.7))

	func _has_any(anat: Dictionary, keys: Array) -> bool:
		for k in keys:
			if float(anat.get(k, 0.0)) > 0.0:
				return true
		return false

	func _ecg_g(ph: float, mu: float, w: float, a: float) -> float:
		var d := (ph - mu) / w
		return a * exp(-0.5 * d * d)

	func _ecg_shape(ph: float) -> float:
		return _ecg_g(ph, 0.14, 0.025, 0.13) + _ecg_g(ph, 0.235, 0.008, -0.16) + _ecg_g(ph, 0.26, 0.011, 1.0) + _ecg_g(ph, 0.29, 0.012, -0.28) + _ecg_g(ph, 0.42, 0.05, 0.24)

	## Bottom-centre readout for the body under the crosshair: damaged anatomy
	## (top 4, most damaged first), name, condition, blood, and F REVIVE when out cold.
	func _draw_readout(font: Font, vp: Vector2) -> void:
		if not is_instance_valid(target_person) or not target_person.has_method("condition_text"):
			return
		var p = target_person
		var anat: Dictionary = p.anatomy
		var arr: Array = []
		for k in anat:
			if float(anat[k]) > 0.0:
				arr.append([String(k), float(anat[k])])
		arr.sort_custom(func(a, b): return float(a[1]) > float(b[1]))
		var names: Array = []
		for i in mini(arr.size(), 4):
			names.append(String(arr[i][0]).to_upper())
		var line2 := "%s  ·  %s  ·  %d%% BLOOD" % [p.person_name, p.condition_text().to_lower(), int(round(clampf(float(p.blood), 0.0, 1.0) * 100.0))]
		var nt := "   ".join(names) if not names.is_empty() else "NO WOUNDS"
		var w := maxf(260.0, maxf(font.get_string_size(line2, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x, font.get_string_size(nt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x) + 44.0)
		var h := 60.0 if p.out_cold else 50.0
		var r := Rect2(vp.x * 0.5 - w * 0.5, vp.y - 210.0, w, h)
		_panel(r)
		if not names.is_empty():
			_text(font, Vector2(r.position.x + 18, r.position.y + 21), nt, 13, Color(1.0, 0.8, 0.28, 0.95))
		else:
			draw_string(font, Vector2(r.position.x + 18, r.position.y + 21), nt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, DIM)
		draw_string(font, Vector2(r.position.x + 18, r.position.y + 40), line2, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL)
		if p.out_cold:
			draw_string(font, Vector2(r.position.x + 18, r.position.y + 55), "F  REVIVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.86, 0.3, 0.95))

	## Vitals card above the weapon card: silhouette with damaged regions in
	## orange, live ECG trace + BPM, condition, wound count and blood bar.
	func _draw_vitals(font: Font, vp: Vector2) -> void:
		if not is_instance_valid(target_person) or not target_person.has_method("heart_rate"):
			return
		var p = target_person
		var cw := 236.0
		var ch := 150.0
		var x0 := vp.x - cw - 16.0
		var y0 := vp.y - 16.0 - 86.0 - 8.0 - ch
		_panel(Rect2(x0, y0, cw, ch))
		var bpm: int = p.heart_rate()
		_text(font, Vector2(x0 + 14, y0 + 20), String(p.person_name).to_upper(), 13, COL)
		var bcol := RED if (bpm <= 0 or bpm > 140) else (ACC if bpm > 105 else COL)
		var bt := "%d BPM" % bpm if bpm > 0 else "FLATLINE"
		draw_string(font, Vector2(x0 + cw - 14 - font.get_string_size(bt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x, y0 + 20), bt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, bcol)
		# silhouette with damaged regions highlighted
		var anat: Dictionary = p.anatomy
		var body_c := Color(0.42, 0.46, 0.52, 0.55)
		var hurt_c := Color(1.0, 0.52, 0.16, 0.95)
		var ox := x0 + 14.0
		var oy := y0 + 30.0
		var sw := 54.0
		var sh := 72.0
		for r in [
			[Rect2(ox + sw * 0.34, oy, sw * 0.32, sh * 0.16), ["skull", "face", "jaw"]],
			[Rect2(ox + sw * 0.24, oy + sh * 0.17, sw * 0.52, sh * 0.33), ["chest", "ribs", "heart", "left lung", "right lung", "spine", "gut"]],
			[Rect2(ox + sw * 0.28, oy + sh * 0.51, sw * 0.44, sh * 0.14), ["pelvis", "gut"]],
			[Rect2(ox + sw * 0.10, oy + sh * 0.18, sw * 0.10, sh * 0.32), ["left upper arm", "left forearm", "left hand"]],
			[Rect2(ox + sw * 0.80, oy + sh * 0.18, sw * 0.10, sh * 0.32), ["right upper arm", "right forearm", "right hand"]],
			[Rect2(ox + sw * 0.28, oy + sh * 0.66, sw * 0.18, sh * 0.34), ["left thigh", "left shin", "left foot"]],
			[Rect2(ox + sw * 0.54, oy + sh * 0.66, sw * 0.18, sh * 0.34), ["right thigh", "right shin", "right foot"]],
		]:
			draw_rect(r[0], hurt_c if _has_any(anat, r[1]) else body_c)
		# ECG strip
		var ex := x0 + 76.0
		var ey := y0 + 34.0
		var ew := cw - 92.0
		var eh := 40.0
		draw_rect(Rect2(ex, ey, ew, eh), Color(0, 0, 0, 0.28))
		draw_line(Vector2(ex, ey + eh * 0.5), Vector2(ex + ew, ey + eh * 0.5), Color(1, 1, 1, 0.08), 1.0)
		var trace_col := Color(0.45, 1.0, 0.55, 0.95) if bpm > 0 else RED
		var pts := PackedVector2Array()
		var n := 64
		for i in n:
			var u := float(i) / float(n - 1)
			var v := 0.0
			if bpm > 0:
				v = _ecg_shape(fposmod(_ecg_phase - (1.0 - u) * 2.0, 1.0))
			else:
				v = sin(u * 36.0 + _ecg_phase * 20.0) * 0.025
			pts.append(Vector2(ex + u * ew, ey + eh * 0.5 - v * eh * 0.38))
		draw_polyline(pts, trace_col, 1.6, true)
		# condition + wounds
		var cond: String = p.condition_text()
		var wc: int = int(p.wound_count)
		draw_string(font, Vector2(x0 + 14, y0 + 116), cond, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, DIM)
		var wt := "%d wound%s" % [wc, "" if wc == 1 else "s"]
		draw_string(font, Vector2(x0 + cw - 14 - font.get_string_size(wt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x, y0 + 116), wt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, DIM)
		# blood bar
		var bl: float = clampf(float(p.blood), 0.0, 1.0)
		draw_string(font, Vector2(x0 + 14, y0 + 131), "BLOOD %d%%" % int(round(bl * 100.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, DIM)
		if p.out_cold:
			draw_string(font, Vector2(x0 + 14, y0 + 144), "OUT COLD — PRESS F NEARBY", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.86, 0.3, 0.95))
		else:
			draw_rect(Rect2(x0 + 14, y0 + 136, cw - 28, 6), Color(1, 1, 1, 0.12))
			var bcol2 := RED if bl < 0.5 else (ACC if bl < 0.8 else Color(0.85, 0.25, 0.25, 0.95))
			draw_rect(Rect2(x0 + 14, y0 + 136, (cw - 28) * bl, 6), bcol2)

	## Procedural splat textures: metaball lobes + spikes + satellite drops,
	## dark rim, thin translucent middle (blood on glass), and a drip.
	var _tex: Array = []

	func _make_splat_tex(seed_: int) -> ImageTexture:
		var n := 128
		var rr := RandomNumberGenerator.new()
		rr.seed = seed_
		var balls: Array = []
		for i in 7:
			var ang := rr.randf() * TAU
			balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * rr.randf_range(0, 15), rr.randf_range(9, 17)])
		for i in 9:
			var ang := rr.randf() * TAU
			var d := rr.randf_range(24, 52)
			balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * d, rr.randf_range(1.5, 4.5)])
		for i in 5:   # spikes as chains of small balls
			var ang := rr.randf() * TAU
			for k in 6:
				var d := 14.0 + k * 5.0
				balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * d, 4.0 - k * 0.5])
		var dx := 64.0 + rr.randf_range(-10, 10)   # a drip down
		for k in 14:
			balls.append([Vector2(dx, 64 + k * 4.2), 3.6 - k * 0.12])
		var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
		for y in n:
			for x in n:
				var f := 0.0
				var pt := Vector2(x, y)
				for b in balls:
					var r: float = b[1]
					f += r * r / maxf((pt - b[0]).length_squared(), 0.5)
				var a := smoothstep(0.85, 1.15, f)
				if a <= 0.0:
					continue
				# rim darker and more opaque, middle thinner
				var rim := 1.0 - smoothstep(1.1, 3.0, f)
				var col := Color(lerpf(0.42, 0.22, rim), 0.0, 0.015, a * lerpf(0.62, 0.95, rim))
				img.set_pixel(x, y, col)
		return ImageTexture.create_from_image(img)

	func _draw_screen_blood() -> void:
		if _splats.is_empty():
			return
		if _tex.is_empty():
			for k in 4:
				_tex.append(_make_splat_tex(1000 + k * 77))
		for s in _splats:
			var life := float(s.t)
			var sd := int(s.seed)
			var r := float(s.r) * 2.3
			var run := (3.5 - life) * 0.05
			var p: Vector2 = s.p
			var tex: ImageTexture = _tex[absi(sd) % _tex.size()]
			var flip := 1.0 if (sd >> 3) & 1 == 0 else -1.0
			draw_set_transform(p, 0.0, Vector2(flip, 1.0 + run))
			draw_texture_rect(tex, Rect2(-r, -r * 0.87, r * 2.0, r * 2.0), false, Color(1, 1, 1, 1.0))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
