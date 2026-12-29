extends Node3D
## Floating world-space callouts for one person.
##
## Two families, both pooled Label3D (billboard, outlined) built lazily:
##  - speech bubbles / orange pain chips above the head, driven by the voice
##    and AI (`say(text, kind)` with kind "idle" | "alarm" | "pain" | "chip")
##  - big colour-coded hit-zone popups (HEAD / CHEST / LEFT LEG ...) at the
##    impact point (`zone(text, col, world_pos, crit)`).
## Everything pops in, drifts up and fades in _process. Owned by the person,
## so freeing the body frees its text.

const POOL_BUBBLES := 3
const POOL_CHIPS := 2
const POOL_ZONES := 4

const BUBBLE_FONT := 40
const CHIP_FONT := 34
const ZONE_FONT := 40
const BUBBLE_PIXEL := 0.0030
const CHIP_PIXEL := 0.0026
const ZONE_PIXEL := 0.0029

const COL_IDLE := Color(0.96, 0.97, 0.98)
const COL_ALARM := Color(1.0, 0.86, 0.28)
const COL_PAIN := Color(1.0, 0.38, 0.34)

var p                           # the person
var _font: Font
var _bubbles: Array = []
var _chips: Array = []
var _zones: Array = []

func _init(person) -> void:
	p = person

func _ready() -> void:
	_font = ThemeDB.fallback_font
	for i in POOL_BUBBLES:
		_bubbles.append(_make_bubble(i))
	for i in POOL_CHIPS:
		_chips.append(_make_chip(i))
	for i in POOL_ZONES:
		_zones.append(_make_zone())

# ---------------------------------------------------------------- building

func _billboard_mat(col: Color, prio: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = col
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	m.render_priority = prio
	return m

func _make_label(font_size: int, pixel: float, outline: int) -> Label3D:
	var lab := Label3D.new()
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.shaded = false
	lab.double_sided = true
	lab.font_size = font_size
	lab.pixel_size = pixel
	lab.outline_size = outline
	lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.7)
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lab.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lab.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return lab

func _make_bubble(slot: int) -> Dictionary:
	var root := Node3D.new()
	root.visible = false
	add_child(root)
	var bg := MeshInstance3D.new()
	var qm := QuadMesh.new()
	bg.mesh = qm
	var bm := _billboard_mat(Color(0.025, 0.03, 0.04, 0.8), 1)
	bg.material_override = bm
	bg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(bg)
	var lab := _make_label(BUBBLE_FONT, BUBBLE_PIXEL, 6)
	lab.no_depth_test = true
	lab.render_priority = 2
	root.add_child(lab)
	return {"root": root, "label": lab, "qm": qm, "mat": bm, "t": 0.0, "dur": 1.0,
		"active": false, "slot": slot, "base": Vector3.ZERO}

func _make_chip(slot: int) -> Dictionary:
	var lab := _make_label(CHIP_FONT, CHIP_PIXEL, 10)
	lab.visible = false
	lab.no_depth_test = true
	lab.render_priority = 3
	add_child(lab)
	return {"label": lab, "t": 0.0, "dur": 1.0, "active": false, "slot": slot}

func _make_zone() -> Dictionary:
	var lab := _make_label(ZONE_FONT, ZONE_PIXEL, 11)
	lab.top_level = true
	lab.visible = false
	lab.no_depth_test = true
	lab.render_priority = 4
	add_child(lab)
	return {"label": lab, "t": 0.0, "dur": 1.0, "active": false, "base": Vector3.ZERO}

# ---------------------------------------------------------------- triggers

## kind: "idle" (white bubble), "alarm" (yellow bubble), "pain" (red bubble),
## "chip" (small orange status chip, no bubble).
func say(text: String, kind := "idle") -> void:
	if text == "":
		return
	if kind == "chip":
		_say_chip(text)
	elif kind == "alarm" or kind == "pain" or kind == "idle":
		_say_bubble(text, kind)

func _say_bubble(text: String, kind: String) -> void:
	var e: Dictionary = _pick(_bubbles)
	var col := COL_IDLE
	match kind:
		"alarm": col = COL_ALARM
		"pain": col = COL_PAIN
	var lab: Label3D = e.label
	lab.text = text
	lab.modulate = Color(col.r, col.g, col.b, 1.0)
	lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.65)
	var ts := Vector2.ZERO
	if _font != null:
		ts = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, BUBBLE_FONT)
	var w := maxf(ts.x * BUBBLE_PIXEL + 0.12, 0.16)
	var h := BUBBLE_FONT * BUBBLE_PIXEL * 1.5 + 0.07
	var qm: QuadMesh = e.qm
	qm.size = Vector2(w, h)
	e.t = 1.9 if kind != "idle" else 1.7
	e.dur = e.t
	e.active = true
	e.root.visible = true
	set_process(true)

func _say_chip(text: String) -> void:
	var e: Dictionary = _pick(_chips)
	var lab: Label3D = e.label
	lab.text = text
	lab.modulate = Color(1.0, 0.6, 0.22, 1.0)
	lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
	e.t = 1.35
	e.dur = e.t
	e.active = true
	lab.visible = true
	set_process(true)

## Big bold hit-zone popup at the impact point. Stays where it popped.
func zone(text: String, col: Color, world_pos: Vector3, crit := false) -> void:
	var e: Dictionary = _pick(_zones)
	var lab: Label3D = e.label
	lab.text = text
	lab.font_size = ZONE_FONT + (8 if crit else 0)
	lab.pixel_size = ZONE_PIXEL * (1.10 if crit else 1.0)
	lab.modulate = Color(col.r, col.g, col.b, 1.0)
	lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	lab.global_position = world_pos + Vector3(0.0, 0.14, 0.0)
	e.base = lab.global_position
	e.t = 0.85
	e.dur = 0.85
	e.active = true
	lab.visible = true
	lab.scale = Vector3.ONE * 0.62
	set_process(true)

# ---------------------------------------------------------------- runtime

func _pick(pool: Array) -> Dictionary:
	var best: Dictionary = pool[0]
	var best_t := 1e9
	for e in pool:
		if not bool(e.active):
			return e
		if float(e.t) < best_t:
			best_t = float(e.t)
			best = e
	return best

func _anchor() -> Vector3:
	if p == null or not is_instance_valid(p):
		return global_position
	var head_pos: Vector3 = p.global_position + Vector3.UP * 1.62 * float(p.height)
	if p.parts.has("head"):
		var hb: RigidBody3D = p.parts["head"]
		if not p.part_detached.get("head", false):
			head_pos = hb.global_position
	if p.parts.has("torso") and p.part_detached.get("torso", false):
		head_pos = (p.parts["torso"] as RigidBody3D).global_position
	return head_pos + Vector3.UP * (0.28 * float(p.height))

func _process(delta: float) -> void:
	var any := false
	var anchor := _anchor()
	for e in _bubbles:
		if not bool(e.active):
			continue
		any = true
		var t := float(e.t) - delta
		e.t = t
		if t <= 0.0:
			e.active = false
			e.root.visible = false
			continue
		var lab: Label3D = e.label
		var fade := clampf(t / 0.35, 0.0, 1.0)
		var col := lab.modulate
		lab.modulate = Color(col.r, col.g, col.b, fade)
		lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.65 * fade)
		(e.mat as StandardMaterial3D).albedo_color = Color(0.025, 0.03, 0.04, 0.8 * fade)
		var life := float(e.dur) - t
		var pop := clampf(life / 0.12, 0.0, 1.0)
		var sc := lerpf(0.72, 1.0, pop)
		e.root.global_position = anchor + Vector3(0.0, 0.10 + float(e.slot) * 0.23 + life * 0.05, 0.0)
		e.root.scale = Vector3.ONE * sc
	for e in _chips:
		if not bool(e.active):
			continue
		any = true
		var t := float(e.t) - delta
		e.t = t
		if t <= 0.0:
			e.active = false
			e.label.visible = false
			continue
		var lab: Label3D = e.label
		var fade := clampf(t / 0.3, 0.0, 1.0)
		lab.modulate = Color(1.0, 0.6, 0.22, fade)
		lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.85 * fade)
		var life := float(e.dur) - t
		lab.global_position = anchor + Vector3(0.0, -0.06 - float(e.slot) * 0.15 + life * 0.04, 0.0)
	for e in _zones:
		if not bool(e.active):
			continue
		any = true
		var t := float(e.t) - delta
		e.t = t
		if t <= 0.0:
			e.active = false
			e.label.visible = false
			continue
		var lab: Label3D = e.label
		var fade := clampf(t / 0.28, 0.0, 1.0)
		var col := lab.modulate
		lab.modulate = Color(col.r, col.g, col.b, fade)
		lab.outline_modulate = Color(0.0, 0.0, 0.0, 0.9 * fade)
		var life := float(e.dur) - t
		var pop := clampf(life / 0.1, 0.0, 1.0)
		lab.scale = Vector3.ONE * lerpf(0.62, 1.0, pop)
		lab.global_position = (e.base as Vector3) + Vector3(0.0, life * 0.32, 0.0)
	if not any:
		set_process(false)
	else:
		set_process(true)
