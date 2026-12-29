extends CanvasLayer
## War HUD: score bar, casualty counter and the spawn panel. Built to match the
## reference layout - dark olive panels, orange highlights, tab row, control
## rows and a row of category cards that opens into a unit sub-panel.

const Data = preload("res://scripts/war/war_data.gd")

const INK = Color(0.086, 0.09, 0.078, 0.96)
const INK_SOFT = Color(0.13, 0.135, 0.115, 0.96)
const EDGE = Color(0.42, 0.43, 0.33, 0.85)
const EDGE_SOFT = Color(0.34, 0.35, 0.27, 0.55)
const TEXT = Color(0.90, 0.89, 0.80)
const MUTED = Color(0.58, 0.59, 0.50)
const DIM = Color(0.36, 0.37, 0.31)
const ORANGE = Color(0.88, 0.52, 0.16)
const ORANGE_D = Color(0.52, 0.30, 0.09)
const OLIVE = Color(0.30, 0.31, 0.22)
const BLUE = Color(0.36, 0.55, 1.0)
const RED = Color(1.0, 0.34, 0.31)

var battle
var team = "blue"
var order = "attack"
var qty = 1
var open_category = ""
var armed = ""

var _root: Control
var _blue_label: Label
var _red_label: Label
var _cas_label: Label
var _pause_btn: Button
var _speed_btns: Dictionary = {}
var _team_btns: Dictionary = {}
var _order_btns: Dictionary = {}
var _qty_btns: Dictionary = {}
var _tab_btns: Dictionary = {}
var _hold_btn: Button
var _focus_btn: Button
var _form_btn: Button
var _deck: HBoxContainer
var _hint: Label
var _place_label: Label
var _delete_count = 1
var _delete_label: Label
var _counts: Dictionary = {}
var _last_refresh = -1.0
var _stats: Dictionary = {}

# ---------------------------------------------------------------- build

func setup(b) -> void:
	battle = b
	layer = 10
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_build_score_bar()
	_build_spawn_panel()
	_build_corner()
	_refresh_counts()

func _sb(bg: Color, border: Color, radius = 6, border_w = 1) -> StyleBoxFlat:
	var s = StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(border_w)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 10
	s.content_margin_right = 10
	s.content_margin_top = 6
	s.content_margin_bottom = 6
	return s

func _label(text: String, size = 12, color = TEXT) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _button(text: String, min_size: Vector2, bg = INK_SOFT, fg = TEXT, font_size = 12) -> Button:
	var b = Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_color_override("font_pressed_color", Color(1, 1, 1))
	b.add_theme_color_override("font_disabled_color", DIM)
	b.add_theme_stylebox_override("normal", _sb(bg, EDGE_SOFT, 5))
	b.add_theme_stylebox_override("hover", _sb(bg.lightened(0.09), EDGE, 5))
	b.add_theme_stylebox_override("pressed", _sb(bg.darkened(0.1), ORANGE, 5))
	b.add_theme_stylebox_override("disabled", _sb(Color(0.10, 0.10, 0.09, 0.8), Color(0.26, 0.27, 0.21, 0.5), 5))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return b

func _mark(btn: Button, on: bool, accent = ORANGE) -> void:
	if not is_instance_valid(btn):
		return
	var bg: Color = accent.darkened(0.62) if on else INK_SOFT
	btn.add_theme_stylebox_override("normal", _sb(bg, accent if on else EDGE_SOFT, 5, 1))
	btn.add_theme_color_override("font_color", Color(1.0, 0.93, 0.82) if on else TEXT)

func _panel(bg = INK, border = EDGE) -> PanelContainer:
	var p = PanelContainer.new()
	p.add_theme_stylebox_override("panel", _sb(bg, border, 8))
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	return p

# ---------------------------------------------------------------- score bar

func _build_score_bar() -> void:
	var bar = _panel(Color(0.075, 0.078, 0.068, 0.95), EDGE)
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 0)
	bar.offset_top = 10
	bar.offset_left -= 232
	bar.offset_right += 232
	_root.add_child(bar)

	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_child(row)

	_blue_label = _label("BLUE  0", 17, BLUE)
	_blue_label.custom_minimum_size.x = 108
	_blue_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.add_child(_blue_label)

	var centre = HBoxContainer.new()
	centre.add_theme_constant_override("separation", 4)
	row.add_child(centre)

	_pause_btn = _button("II", Vector2(40, 32), Color(0.18, 0.185, 0.15), TEXT, 14)
	_pause_btn.tooltip_text = "Pause (Space)"
	_pause_btn.pressed.connect(func(): battle.toggle_pause())
	centre.add_child(_pause_btn)

	for sp in [0.5, 1.0, 2.0]:
		var txt = "1x" if is_equal_approx(sp, 1.0) else ("%.1fx" % sp)
		var b = _button(txt, Vector2(44, 32), Color(0.16, 0.165, 0.135), TEXT, 12)
		b.pressed.connect(func(): battle.set_speed(sp))
		centre.add_child(b)
		_speed_btns[sp] = b

	_red_label = _label("RED  0", 17, RED)
	_red_label.custom_minimum_size.x = 108
	_red_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_red_label)

	# casualties
	var cas = _panel(Color(0.075, 0.078, 0.068, 0.95), EDGE_SOFT)
	cas.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 0)
	cas.offset_top = 58
	cas.offset_left -= 96
	cas.offset_right += 96
	_root.add_child(cas)
	_cas_label = _label("0   CASUALTIES   0", 12, TEXT)
	_cas_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cas.add_child(_cas_label)

func _build_corner() -> void:
	var menu = _button("MENU", Vector2(70, 30), Color(0.11, 0.115, 0.10), MUTED, 11)
	menu.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 0)
	menu.offset_left -= 84
	menu.offset_right -= 14
	menu.offset_top = 12
	menu.pressed.connect(func(): battle.request_menu())
	_root.add_child(menu)

	_place_label = _label("CLICK THE GROUND TO PLACE", 13, ORANGE)
	_place_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 0)
	_place_label.offset_top -= 150
	_place_label.visible = false
	_root.add_child(_place_label)

# ---------------------------------------------------------------- spawn panel

func _build_spawn_panel() -> void:
	var panel = _panel(Color(0.075, 0.078, 0.068, 0.95), EDGE)
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 0)
	panel.offset_left = 14
	panel.offset_top = -14
	panel.offset_bottom = -14
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_root.add_child(panel)

	var col = VBoxContainer.new()
	col.add_theme_constant_override("separation", 7)
	panel.add_child(col)

	# --- tab row
	var tabs = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 3)
	col.add_child(tabs)
	var layers = Icon.new()
	layers.kind = "layers"
	layers.custom_minimum_size = Vector2(30, 28)
	tabs.add_child(layers)
	var tab_defs = [["weapons", "WEAPONS", false], ["build", "BUILD", true], ["saves", "SAVES", true]]
	for t in tab_defs:
		var b = _button(t[1], Vector2(88, 28), INK_SOFT, TEXT, 11)
		b.disabled = bool(t[2])
		var key: String = t[0]
		b.pressed.connect(func(): _pick_tab(key))
		tabs.add_child(b)
		_tab_btns[key] = b
	_mark(_tab_btns["weapons"], true)

	# --- control rows
	var row1 = HBoxContainer.new()
	row1.add_theme_constant_override("separation", 12)
	col.add_child(row1)
	_groups(row1, "TEAM", [["BLUE", "blue", BLUE], ["RED", "red", RED]], _team_btns, _pick_team)
	_groups(row1, "ORDER", [["ATTACK", "attack", ORANGE], ["DEFEND", "defend", Color(0.44, 0.52, 0.36)], ["FLANK", "flank", Color(0.36, 0.40, 0.30)]], _order_btns, _pick_order)

	var row2 = HBoxContainer.new()
	row2.add_theme_constant_override("separation", 12)
	col.add_child(row2)
	_groups(row2, "QUANTITY", [["x1", 1, ORANGE], ["x5", 5, ORANGE], ["x10", 10, ORANGE]], _qty_btns, _pick_qty)

	var actions = HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(actions)
	var sel_all = _button("SELECT ALL", Vector2(88, 34), INK_SOFT, TEXT, 11)
	sel_all.pressed.connect(func(): battle.select_all())
	actions.add_child(sel_all)
	var del = _button("DELETE", Vector2(64, 34), Color(0.26, 0.14, 0.12), Color(0.95, 0.78, 0.72), 11)
	del.pressed.connect(_delete_n)
	actions.add_child(del)
	var minus = _button("-", Vector2(26, 34), INK_SOFT, TEXT, 13)
	minus.pressed.connect(func(): _set_delete_count(_delete_count - 1))
	actions.add_child(minus)
	_delete_label = _label("1", 12, TEXT)
	_delete_label.custom_minimum_size.x = 18
	_delete_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	actions.add_child(_delete_label)
	var plus = _button("+", Vector2(26, 34), INK_SOFT, TEXT, 13)
	plus.pressed.connect(func(): _set_delete_count(_delete_count + 1))
	actions.add_child(plus)
	var clear = _button("CLEAR ALL", Vector2(84, 34), Color(0.22, 0.13, 0.11), Color(0.95, 0.76, 0.7), 11)
	clear.pressed.connect(func(): battle.clear_all())
	actions.add_child(clear)

	# --- squad orders: these act on whatever is selected
	var row3 = HBoxContainer.new()
	row3.add_theme_constant_override("separation", 12)
	col.add_child(row3)
	var squad = VBoxContainer.new()
	squad.add_theme_constant_override("separation", 3)
	row3.add_child(squad)
	squad.add_child(_label("SQUAD", 9, MUTED))
	var srow = HBoxContainer.new()
	srow.add_theme_constant_override("separation", 3)
	squad.add_child(srow)
	_form_btn = _button("LINE", Vector2(70, 30), INK_SOFT, TEXT, 11)
	_form_btn.tooltip_text = "Formation for the selection (F)"
	_form_btn.pressed.connect(func(): battle.cycle_formation())
	srow.add_child(_form_btn)
	_hold_btn = _button("HOLD FIRE", Vector2(84, 30), INK_SOFT, TEXT, 11)
	_hold_btn.tooltip_text = "Selection stops shooting (H)"
	_hold_btn.pressed.connect(func(): battle.set_hold_fire(not bool(_stats.get("hold_fire", false))))
	srow.add_child(_hold_btn)
	_focus_btn = _button("FOCUS", Vector2(64, 30), INK_SOFT, TEXT, 11)
	_focus_btn.tooltip_text = "Then click an enemy to make him the target (T)"
	_focus_btn.pressed.connect(func(): battle.set_focus_mode(not bool(_stats.get("focus", false))))
	srow.add_child(_focus_btn)

	# --- hint
	_hint = _label("Drag to select units  ·  click the ground to move them  ·  number keys pick a category  ·  F formation · H hold fire · T focus · Backspace goes back", 11, MUTED)
	col.add_child(_hint)

	# --- deck
	_deck = HBoxContainer.new()
	_deck.add_theme_constant_override("separation", 4)
	col.add_child(_deck)
	_build_category_deck()
	_mark(_team_btns["blue"], true, BLUE)
	_mark(_order_btns["attack"], true, ORANGE)
	_mark(_qty_btns[1], true, ORANGE)

func _groups(parent: HBoxContainer, title: String, opts: Array, store: Dictionary, cb: Callable) -> void:
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	parent.add_child(box)
	box.add_child(_label(title, 9, MUTED))
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	box.add_child(row)
	for o in opts:
		var b = _button(o[0], Vector2(62, 30), INK_SOFT, TEXT, 11)
		var value = o[1]
		b.pressed.connect(func(): cb.call(value))
		row.add_child(b)
		store[value] = b

func _set_delete_count(n: int) -> void:
	_delete_count = clampi(n, 1, 50)
	_delete_label.text = str(_delete_count)

func _delete_n() -> void:
	battle.delete_selected(_delete_count)
	_refresh_counts()

# ---------------------------------------------------------------- deck

func _build_category_deck() -> void:
	_clear(_deck)
	for cat in Data.CATEGORIES:
		var card = _category_card(cat)
		_deck.add_child(card)
	open_category = ""
	# The fresh cards start at "0"; push the live totals into them right away
	# instead of waiting for the next count *change* (the cache below would
	# otherwise short-circuit and leave the rebuilt labels stale).
	_refresh_counts(true)

func _category_card(cat: Dictionary) -> Control:
	var locked: bool = cat.locked
	var card = Button.new()
	card.custom_minimum_size = Vector2(103, 88)
	card.focus_mode = Control.FOCUS_NONE
	card.disabled = locked
	var bg = Color(0.11, 0.115, 0.098) if not locked else Color(0.085, 0.088, 0.078)
	card.add_theme_stylebox_override("normal", _sb(bg, EDGE_SOFT, 6))
	card.add_theme_stylebox_override("hover", _sb(bg.lightened(0.08), EDGE, 6))
	card.add_theme_stylebox_override("pressed", _sb(bg.darkened(0.1), ORANGE, 6))
	card.add_theme_stylebox_override("disabled", _sb(bg, Color(0.22, 0.23, 0.18, 0.5), 6))
	card.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	var v = VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_top = 6
	v.offset_bottom = -5
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)

	var top = HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	var badge = _label(str(cat.key), 10, MUTED if not locked else DIM)
	badge.custom_minimum_size.x = 12
	top.add_child(badge)
	var spacer = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(spacer)
	if locked:
		var lock = Icon.new()
		lock.kind = "lock"
		lock.custom_minimum_size = Vector2(14, 14)
		lock.modulate = Color(1, 1, 1, 0.35)
		top.add_child(lock)

	var icon = Icon.new()
	icon.kind = cat.icon
	icon.custom_minimum_size = Vector2(0, 30)
	icon.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	icon.modulate = Color(1, 1, 1, 1.0 if not locked else 0.3)
	v.add_child(icon)

	var name_l = _label(cat.name, 10, TEXT if not locked else DIM)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(name_l)

	var count_key = "cat_" + cat.id
	var count_l = _label("0", 10, MUTED if not locked else DIM)
	count_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_l.name = count_key
	v.add_child(count_l)

	if not locked:
		var key: String = cat.id
		card.pressed.connect(func(): pick_category_by_id(key))
	return card

func pick_category_by_key(n: int) -> void:
	var cat = Data.category_by_key(n)
	if cat.is_empty() or cat.locked:
		return
	pick_category_by_id(cat.id)

func pick_category_by_id(id: String) -> void:
	var cat = Data.category_by_id(id)
	if cat.is_empty() or cat.locked:
		return
	open_category = id
	_clear(_deck)
	var back = Button.new()
	back.custom_minimum_size = Vector2(76, 88)
	back.focus_mode = Control.FOCUS_NONE
	back.add_theme_stylebox_override("normal", _sb(Color(0.10, 0.105, 0.09), EDGE_SOFT, 6))
	back.add_theme_stylebox_override("hover", _sb(Color(0.15, 0.155, 0.13), EDGE, 6))
	back.add_theme_stylebox_override("pressed", _sb(Color(0.08, 0.08, 0.07), ORANGE, 6))
	back.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	back.pressed.connect(func(): _build_category_deck())
	_deck.add_child(back)
	var bv = VBoxContainer.new()
	bv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bv.alignment = BoxContainer.ALIGNMENT_CENTER
	back.add_child(bv)
	var arrow = _label("<", 18, MUTED)
	arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bv.add_child(arrow)
	var bl = _label("BACK", 9, MUTED)
	bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bv.add_child(bl)

	for ukey in Data.units_in(id):
		_deck.add_child(_unit_card(ukey))
	# Same as the category deck: rebuilt unit cards start at "0", so refresh
	# them from the live sim even when the counts themselves did not change.
	_refresh_counts(true)

func _unit_card(ukey: String) -> Control:
	var def: Dictionary = Data.UNITS[ukey]
	var w: Dictionary = Data.WEAPONS[def.weapon]
	var card = Button.new()
	card.custom_minimum_size = Vector2(158, 88)
	card.focus_mode = Control.FOCUS_NONE
	card.add_theme_stylebox_override("normal", _sb(Color(0.11, 0.115, 0.098), EDGE_SOFT, 6))
	card.add_theme_stylebox_override("hover", _sb(Color(0.16, 0.17, 0.14), EDGE, 6))
	card.add_theme_stylebox_override("pressed", _sb(Color(0.20, 0.16, 0.09), ORANGE, 6))
	card.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	if armed == ukey:
		card.add_theme_stylebox_override("normal", _sb(Color(0.22, 0.15, 0.06), ORANGE, 6, 2))
	var key = ukey
	card.pressed.connect(func(): _arm(key))

	var v = VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 6
	v.offset_right = -6
	v.offset_top = 5
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)
	var top = HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	var icon = Icon.new()
	icon.kind = "soldier"
	icon.custom_minimum_size = Vector2(22, 22)
	top.add_child(icon)
	var t = _label(def.short, 11, TEXT)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(t)
	var desc = _label(def.desc, 9, MUTED)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.custom_minimum_size.y = 22
	v.add_child(desc)
	var bottom = HBoxContainer.new()
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bottom)
	var wpn = _label("%s" % w.name, 9, ORANGE)
	wpn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(wpn)
	var count_l = _label("0", 10, TEXT)
	count_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count_l.name = "unit_" + ukey
	bottom.add_child(count_l)
	return card

func _arm(ukey: String) -> void:
	armed = ukey
	battle.arm_spawn(ukey, team, order, qty)
	if open_category != "":
		pick_category_by_id(open_category)
	battle._sync_hud(true)
	_refresh_counts()

# ---------------------------------------------------------------- handlers

func _pick_tab(id: String) -> void:
	if id != "weapons":
		return
	_mark(_tab_btns["weapons"], true)
	_build_category_deck()

func _pick_team(v: String) -> void:
	team = v
	_mark(_team_btns["blue"], v == "blue", BLUE)
	_mark(_team_btns["red"], v == "red", RED)
	if armed != "":
		battle.arm_spawn(armed, team, order, qty)

func _pick_order(v: String) -> void:
	order = v
	for k in _order_btns:
		_mark(_order_btns[k], k == v, ORANGE)
	battle.apply_order(v)
	if armed != "":
		battle.arm_spawn(armed, team, order, qty)

func _pick_qty(v: int) -> void:
	qty = int(v)
	for k in _qty_btns:
		_mark(_qty_btns[k], k == qty, ORANGE)
	if armed != "":
		battle.arm_spawn(armed, team, order, qty)

func pick_category(n: int) -> void:
	pick_category_by_key(n)

func go_back() -> bool:
	if open_category != "":
		_build_category_deck()
		return true
	return false

## Close the open category or cancel an armed unit. Returns true when it
## consumed the key so the battle can fall through to the menu otherwise.
func escape() -> bool:
	if open_category != "":
		_build_category_deck()
		return true
	if armed != "":
		battle.disarm()
		armed = ""
		return true
	return false

# ---------------------------------------------------------------- refresh

func refresh(stats: Dictionary, force = false) -> void:
	_stats = stats
	var now = Time.get_ticks_msec() / 1000.0
	if not force and now - _last_refresh < 0.1:
		return
	_last_refresh = now
	_blue_label.text = "BLUE  %d" % int(stats.score_blue)
	_red_label.text = "RED  %d" % int(stats.score_red)
	_cas_label.text = "%d   CASUALTIES   %d" % [int(stats.cas_blue), int(stats.cas_red)]
	_pause_btn.text = ">" if bool(stats.paused) else "II"
	for sp in _speed_btns:
		_mark(_speed_btns[sp], is_equal_approx(float(sp), float(stats.speed)), Color(0.95, 0.75, 0.3))
	_form_btn.text = String(stats.get("formation", "line")).to_upper()
	_mark(_hold_btn, bool(stats.get("hold_fire", false)), Color(0.95, 0.75, 0.3))
	_mark(_focus_btn, bool(stats.get("focus", false)), Color(0.95, 0.75, 0.3))
	if armed != stats.armed:
		armed = stats.armed
	_place_label.visible = armed != ""
	_refresh_counts()

func _refresh_counts(force := false) -> void:
	if battle == null:
		return
	var counts: Dictionary = battle.unit_counts()
	if not force and counts == _counts:
		return
	_counts = counts
	_update_deck_counts(_deck, counts)
	for cat in Data.CATEGORIES:
		var total = 0
		for ukey in Data.units_in(cat.id):
			total += int(counts.get(ukey, 0))
		var lbl = _find_named(_deck, "cat_" + cat.id)
		if lbl != null:
			lbl.text = str(total)

func _update_deck_counts(node: Node, counts: Dictionary) -> void:
	for ukey in Data.UNITS:
		var lbl = _find_named(node, "unit_" + ukey)
		if lbl != null:
			lbl.text = str(int(counts.get(ukey, 0)))

func _find_named(node: Node, target: String) -> Label:
	if node.name == target and node is Label:
		return node
	for c in node.get_children():
		var found = _find_named(c, target)
		if found != null:
			return found
	return null

func _clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()

# ---------------------------------------------------------------- icons

class Icon extends Control:
	var kind = "rifle"

	func _draw() -> void:
		var s = size
		var c = Color(0.86, 0.85, 0.76)
		var dim = Color(0.86, 0.85, 0.76, 0.85)
		var cx = s.x * 0.5
		var cy = s.y * 0.5
		var u = minf(s.x, s.y) / 26.0
		match kind:
			"rifle":
				draw_rect(Rect2(cx - 11 * u, cy - 1.2 * u, 17 * u, 2.4 * u), c)
				draw_rect(Rect2(cx - 11 * u, cy - 1.2 * u, 5 * u, 4.2 * u), c)
				draw_rect(Rect2(cx + 1 * u, cy + 1.2 * u, 3 * u, 4 * u), c)
				draw_rect(Rect2(cx + 5 * u, cy - 3.2 * u, 2 * u, 2 * u), c)
			"star":
				var pts = PackedVector2Array()
				for i in 10:
					var r: float = (9.0 if i % 2 == 0 else 4.0) * u
					var a = -PI * 0.5 + i * PI / 5.0
					pts.append(Vector2(cx + cos(a) * r, cy + sin(a) * r))
				draw_colored_polygon(pts, c)
			"rocket":
				draw_rect(Rect2(cx - 9 * u, cy - 2 * u, 15 * u, 4 * u), c)
				draw_colored_polygon(PackedVector2Array([
					Vector2(cx + 6 * u, cy - 2 * u), Vector2(cx + 11 * u, cy),
					Vector2(cx + 6 * u, cy + 2 * u)]), c)
				draw_colored_polygon(PackedVector2Array([
					Vector2(cx - 6 * u, cy - 2 * u), Vector2(cx - 9 * u, cy - 6 * u),
					Vector2(cx - 3 * u, cy - 2 * u)]), c)
			"tank":
				draw_rect(Rect2(cx - 10 * u, cy + 1 * u, 20 * u, 5 * u), c)
				draw_rect(Rect2(cx - 6 * u, cy - 3 * u, 11 * u, 4 * u), c)
				draw_rect(Rect2(cx + 3 * u, cy - 2 * u, 9 * u, 2 * u), c)
			"heli":
				draw_circle(Vector2(cx - 1 * u, cy + 1 * u), 4.6 * u, c)
				draw_rect(Rect2(cx + 3 * u, cy - 0.6 * u, 9 * u, 1.8 * u), c)
				draw_rect(Rect2(cx - 11 * u, cy - 7 * u, 20 * u, 1.6 * u), c)
			"plane":
				draw_colored_polygon(PackedVector2Array([
					Vector2(cx, cy - 8 * u), Vector2(cx + 3 * u, cy + 2 * u),
					Vector2(cx + 11 * u, cy + 6 * u), Vector2(cx + 3 * u, cy + 6 * u),
					Vector2(cx, cy + 9 * u), Vector2(cx - 3 * u, cy + 6 * u),
					Vector2(cx - 11 * u, cy + 6 * u), Vector2(cx - 3 * u, cy + 2 * u)]), c)
			"ship":
				draw_colored_polygon(PackedVector2Array([
					Vector2(cx - 10 * u, cy + 1 * u), Vector2(cx + 10 * u, cy + 1 * u),
					Vector2(cx + 6 * u, cy + 7 * u), Vector2(cx - 6 * u, cy + 7 * u)]), c)
				draw_rect(Rect2(cx - 4 * u, cy - 5 * u, 8 * u, 6 * u), dim)
				draw_rect(Rect2(cx - 0.6 * u, cy - 9 * u, 1.2 * u, 4 * u), c)
			"lock":
				draw_rect(Rect2(cx - 4 * u, cy - 1 * u, 8 * u, 7 * u), c)
				draw_arc(Vector2(cx, cy - 1 * u), 3.2 * u, PI, TAU, 12, c, 1.6 * u)
			"layers":
				for i in 3:
					var y = cy + (i - 1) * 4.2 * u
					draw_colored_polygon(PackedVector2Array([
						Vector2(cx, y - 3.4 * u), Vector2(cx + 6.4 * u, y),
						Vector2(cx, y + 3.4 * u), Vector2(cx - 6.4 * u, y)]), Color(0.86, 0.85, 0.76, 0.32 + i * 0.26))
			"soldier":
				draw_circle(Vector2(cx, cy - 5 * u), 3.4 * u, c)
				draw_colored_polygon(PackedVector2Array([
					Vector2(cx - 5.5 * u, cy + 8 * u), Vector2(cx - 4 * u, cy + 0.5 * u),
					Vector2(cx + 4 * u, cy + 0.5 * u), Vector2(cx + 5.5 * u, cy + 8 * u)]), c)
				draw_rect(Rect2(cx + 2 * u, cy + 1 * u, 10 * u, 1.8 * u), c)
