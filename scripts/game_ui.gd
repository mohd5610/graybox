extends CanvasLayer

signal sandbox_requested
signal war_requested
signal spawn_requested(team: String, weapon: String, amount: int)
signal order_requested(order: String)
signal pause_requested
signal speed_requested(speed: float)
signal menu_requested

const GREEN := Color(0.25, 0.82, 0.43)
const BLUE := Color(0.21, 0.43, 0.95)
const RED := Color(0.89, 0.24, 0.28)
const INK := Color(0.045, 0.055, 0.07, 0.97)
const PANEL_EDGE := Color(0.83, 0.86, 0.91, 0.17)
const MUTED := Color(0.67, 0.71, 0.77)

var _screen: Control
var _page := "start"
var _war_team := "blue"
var _war_order := "attack"
var _war_batch := 1
var _team_buttons: Dictionary = {}
var _order_buttons: Dictionary = {}
var _batch_buttons: Dictionary = {}
var _speed_buttons: Dictionary = {}
var _pause_button: Button
var _status_label: Label
var _blue_label: Label
var _red_label: Label
var _casualties_label: Label
var _spawn_buttons: Array[Button] = []
var _last_war_state: Dictionary = {}

func _ready() -> void:
	layer = 20
	_show_start()

func _clear_screen() -> void:
	if is_instance_valid(_screen):
		remove_child(_screen)
		_screen.queue_free()
	_screen = Control.new()
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_screen)

func _style_box(color: Color, border := PANEL_EDGE, radius := 10) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	box.content_margin_left = 14
	box.content_margin_right = 14
	box.content_margin_top = 10
	box.content_margin_bottom = 10
	return box

func _button(label: String, accent := Color(0.15, 0.17, 0.2), minimum := Vector2(100, 42)) -> Button:
	var button := Button.new()
	button.text = label
	button.custom_minimum_size = minimum
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_stylebox_override("normal", _style_box(accent, PANEL_EDGE, 7))
	button.add_theme_stylebox_override("hover", _style_box(accent.lightened(0.12), Color(1, 1, 1, 0.34), 7))
	button.add_theme_stylebox_override("pressed", _style_box(accent.darkened(0.12), Color(1, 1, 1, 0.4), 7))
	return button

func _label(text: String, font_size := 14, color := Color(0.93, 0.95, 0.98)) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label

func _center_panel(width: float, height: float) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -width * 0.5
	panel.offset_right = width * 0.5
	panel.offset_top = -height * 0.5
	panel.offset_bottom = height * 0.5
	panel.add_theme_stylebox_override("panel", _style_box(INK, Color(0.84, 0.86, 0.9, 0.27), 14))
	_screen.add_child(panel)
	return panel

func _content_box(panel: PanelContainer) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 13)
	panel.add_child(box)
	return box

func _show_start() -> void:
	_page = "start"
	_clear_screen()
	_add_backdrop()
	var content := _content_box(_center_panel(540, 376))
	_centered_heading(content, "GRAYBOX", "A physics-driven sandbox and tactical war game")
	var play := _button("PLAY", GREEN, Vector2(0, 66))
	play.add_theme_font_size_override("font_size", 22)
	content.add_child(play)
	play.pressed.connect(_show_modes)
	var hint := _label("Choose your game mode to continue", 12, MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(hint)

func _show_modes() -> void:
	_page = "modes"
	_clear_screen()
	_add_backdrop()
	var content := _content_box(_center_panel(600, 410))
	_centered_heading(content, "CHOOSE A MODE", "Two ways to play on the Graybox arena")
	var sandbox := _button("SANDBOX\nExplore, spawn and experiment", Color(0.17, 0.24, 0.3), Vector2(0, 82))
	content.add_child(sandbox)
	sandbox.pressed.connect(_show_maps)
	var war := _button("WAR\nCommand blue and red infantry", Color(0.18, 0.21, 0.26), Vector2(0, 82))
	content.add_child(war)
	war.pressed.connect(func(): war_requested.emit())
	var back := _button("BACK", Color(0.12, 0.13, 0.16), Vector2(0, 38))
	content.add_child(back)
	back.pressed.connect(_show_start)

func _show_maps() -> void:
	_page = "maps"
	_clear_screen()
	_add_backdrop()
	var content := _content_box(_center_panel(600, 390))
	_centered_heading(content, "CHOOSE A MAP", "The Graybox arena is ready to play")
	var map_button := _button("GRAYBOX ARENA\nThe original open gray map", Color(0.17, 0.24, 0.3), Vector2(0, 78))
	content.add_child(map_button)
	map_button.pressed.connect(func(): sandbox_requested.emit())
	var play := _button("PLAY GRAYBOX", GREEN, Vector2(0, 54))
	content.add_child(play)
	play.pressed.connect(func(): sandbox_requested.emit())
	var back := _button("BACK", Color(0.12, 0.13, 0.16), Vector2(0, 38))
	content.add_child(back)
	back.pressed.connect(_show_modes)

func _centered_heading(parent: VBoxContainer, title: String, subtitle: String) -> void:
	var heading := _label(title, 30, Color(0.96, 0.97, 0.99))
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(heading)
	var sub := _label(subtitle, 13, MUTED)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(sub)
	var spacer := Control.new()
	spacer.custom_minimum_size.y = 8
	parent.add_child(spacer)

func _add_backdrop() -> void:
	var tint := ColorRect.new()
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.color = Color(0.015, 0.025, 0.045, 0.56)
	tint.mouse_filter = Control.MOUSE_FILTER_STOP
	_screen.add_child(tint)
	_screen.move_child(tint, 0)

func show_war_mode() -> void:
	_page = "war"
	_last_war_state.clear()
	_war_team = "blue"
	_war_order = "attack"
	_war_batch = 1
	_team_buttons.clear()
	_order_buttons.clear()
	_batch_buttons.clear()
	_speed_buttons.clear()
	_spawn_buttons.clear()
	_clear_screen()

	var header := PanelContainer.new()
	header.set_anchors_preset(Control.PRESET_CENTER_TOP)
	header.offset_left = -285
	header.offset_top = 14
	header.offset_right = 285
	header.offset_bottom = 70
	header.add_theme_stylebox_override("panel", _style_box(INK, Color(0.8, 0.84, 0.88, 0.32), 8))
	_screen.add_child(header)
	var status := HBoxContainer.new()
	status.add_theme_constant_override("separation", 8)
	status.alignment = BoxContainer.ALIGNMENT_CENTER
	header.add_child(status)
	_blue_label = _label("BLUE 0", 16, Color(0.35, 0.58, 1.0))
	_blue_label.custom_minimum_size.x = 78
	status.add_child(_blue_label)
	_pause_button = _button("Ⅱ", Color(0.17, 0.19, 0.22), Vector2(44, 34))
	status.add_child(_pause_button)
	_pause_button.pressed.connect(func(): pause_requested.emit())
	for speed in [0.5, 1.0, 2.0]:
		var speed_label := "1x" if is_equal_approx(speed, 1.0) else "%.1fx" % speed
		var button := _button(speed_label, Color(0.17, 0.19, 0.22), Vector2(48, 34))
		status.add_child(button)
		button.pressed.connect(func(): speed_requested.emit(speed))
		_speed_buttons[speed] = button
	_red_label = _label("RED 0", 16, Color(1.0, 0.36, 0.38))
	_red_label.custom_minimum_size.x = 78
	status.add_child(_red_label)

	var casualty := PanelContainer.new()
	casualty.set_anchors_preset(Control.PRESET_CENTER_TOP)
	casualty.offset_left = -86
	casualty.offset_top = 76
	casualty.offset_right = 86
	casualty.offset_bottom = 112
	casualty.add_theme_stylebox_override("panel", _style_box(INK, Color(0.8, 0.84, 0.88, 0.25), 7))
	_screen.add_child(casualty)
	_casualties_label = _label("0 CASUALTIES", 13, Color(0.94, 0.9, 0.83))
	_casualties_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	casualty.add_child(_casualties_label)

	var footer := PanelContainer.new()
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.offset_left = 20
	footer.offset_top = -206
	footer.offset_right = -20
	footer.offset_bottom = -14
	footer.add_theme_stylebox_override("panel", _style_box(INK, Color(0.87, 0.83, 0.58, 0.62), 8))
	_screen.add_child(footer)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 7)
	footer.add_child(layout)
	var title_row := HBoxContainer.new()
	layout.add_child(title_row)
	_status_label = _label("WAR ROOM  /  SET UP YOUR INFANTRY", 14, Color(0.93, 0.92, 0.85))
	title_row.add_child(_status_label)
	var menu_button := _button("MENU", Color(0.18, 0.2, 0.23), Vector2(88, 30))
	title_row.add_child(menu_button)
	menu_button.pressed.connect(func(): menu_requested.emit())
	var helper := _label("INFANTRY  ·  2 UNIT TYPES          Click a unit, then click the ground to move · Shift-click adds units · WASD camera · wheel zoom · right-drag rotate · Space pause", 12, MUTED)
	helper.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layout.add_child(helper)

	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 8)
	layout.add_child(controls)
	_add_option_group(controls, "TEAM", [
		{"text": "BLUE", "value": "blue", "dict": _team_buttons, "color": BLUE},
		{"text": "RED", "value": "red", "dict": _team_buttons, "color": RED},
	])
	_add_option_group(controls, "ORDER", [
		{"text": "ATTACK", "value": "attack", "dict": _order_buttons, "color": Color(0.6, 0.27, 0.18)},
		{"text": "DEFEND", "value": "defend", "dict": _order_buttons, "color": Color(0.25, 0.29, 0.32)},
		{"text": "FLANK", "value": "flank", "dict": _order_buttons, "color": Color(0.25, 0.29, 0.32)},
	])
	_add_option_group(controls, "SPAWN", [
		{"text": "1x", "value": 1, "dict": _batch_buttons, "color": Color(0.25, 0.29, 0.32)},
		{"text": "5x", "value": 5, "dict": _batch_buttons, "color": Color(0.25, 0.29, 0.32)},
		{"text": "10x", "value": 10, "dict": _batch_buttons, "color": Color(0.25, 0.29, 0.32)},
	])
	_add_spawn_card(controls, "RIFLEMAN", "AK-47  ·  LONG RANGE", "rifle")
	_add_spawn_card(controls, "SHOTGUNNER", "SHOTGUN  ·  CLOSE RANGE", "shotgun")
	var exit_spacer := Control.new()
	exit_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(exit_spacer)
	_select_option("blue", _team_buttons)
	_select_option("attack", _order_buttons)
	_select_option(1, _batch_buttons)
	_update_option_styles()

func _add_option_group(parent: HBoxContainer, title: String, options: Array) -> void:
	var group := VBoxContainer.new()
	group.add_theme_constant_override("separation", 4)
	group.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	parent.add_child(group)
	group.add_child(_label(title, 10, MUTED))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	group.add_child(row)
	for option in options:
		var button := _button(option.text, option.color, Vector2(56, 38))
		row.add_child(button)
		option.dict[option.value] = button
		if option.dict == _team_buttons:
			button.pressed.connect(func(): _choose_team(option.value))
		elif option.dict == _order_buttons:
			button.pressed.connect(func(): _choose_order(option.value))
		else:
			button.pressed.connect(func(): _choose_batch(option.value))

func _add_spawn_card(parent: HBoxContainer, title: String, description: String, weapon: String) -> void:
	var button := _button(title + "\n" + description, Color(0.13, 0.18, 0.16), Vector2(190, 62))
	button.add_theme_font_size_override("font_size", 12)
	parent.add_child(button)
	button.pressed.connect(func(): spawn_requested.emit(_war_team, weapon, _war_batch))
	_spawn_buttons.append(button)

func _choose_team(team: String) -> void:
	_war_team = team
	_update_option_styles()

func _choose_order(order: String) -> void:
	_war_order = order
	order_requested.emit(order)
	_update_option_styles()

func _choose_batch(amount: int) -> void:
	_war_batch = amount
	_update_option_styles()

func _select_option(selected, buttons: Dictionary) -> void:
	if buttons.has(selected):
		(buttons[selected] as Button).set_pressed_no_signal(true)

func _update_option_styles() -> void:
	for key in _team_buttons:
		var button: Button = _team_buttons[key]
		button.add_theme_stylebox_override("normal", _style_box(Color(0.17, 0.36, 0.79) if key == _war_team else Color(0.15, 0.17, 0.2), Color(0.8, 0.84, 0.88, 0.2), 7))
	for key in _order_buttons:
		var button: Button = _order_buttons[key]
		button.add_theme_stylebox_override("normal", _style_box(Color(0.58, 0.27, 0.17) if key == _war_order else Color(0.15, 0.17, 0.2), Color(0.8, 0.84, 0.88, 0.2), 7))
	for key in _batch_buttons:
		var button: Button = _batch_buttons[key]
		button.add_theme_stylebox_override("normal", _style_box(Color(0.32, 0.38, 0.24) if key == _war_batch else Color(0.15, 0.17, 0.2), Color(0.8, 0.84, 0.88, 0.2), 7))

func update_war_status(blue_count: int, red_count: int, casualties: int, paused: bool, speed: float, selected_count: int, team: String, order: String, batch: int, running: bool) -> void:
	if _page != "war":
		return
	var snapshot := {
		"blue": blue_count, "red": red_count, "casualties": casualties,
		"paused": paused, "speed": speed, "selected": selected_count,
		"team": team, "order": order, "batch": batch, "running": running,
	}
	if snapshot == _last_war_state:
		return
	_last_war_state = snapshot
	_blue_label.text = "BLUE  %d" % blue_count
	_red_label.text = "RED  %d" % red_count
	_casualties_label.text = "%d CASUALTIES" % casualties
	_pause_button.text = "▶" if paused else "Ⅱ"
	_status_label.text = ("ENGAGEMENT LIVE" if running and not paused else "PAUSED" if paused else "WAR ROOM  /  ADD INFANTRY TO BEGIN")
	if selected_count > 0:
		_status_label.text += "  ·  %d SELECTED" % selected_count
	for key in _speed_buttons:
		var button: Button = _speed_buttons[key]
		button.add_theme_stylebox_override("normal", _style_box(Color(0.32, 0.38, 0.24) if is_equal_approx(float(key), speed) else Color(0.15, 0.17, 0.2), Color(0.8, 0.84, 0.88, 0.2), 7))

func return_to_menu() -> void:
	_show_start()
