extends Node3D
## The Gray Box map: a flat tiled floor ringed by tall dark walls, dotted with
## light grey concrete blocks and red containers, a helipad and a ramp.

const HALF = 22.0
const WALL_H = 9.5
const WALL_T = 1.0

var _mats: Dictionary = {}
## Axis-aligned bounds of every solid prop, used by the simulation for
## deterministic collision, line of sight and bullet impacts.
var colliders: Array = []
## Sloped walkable surfaces: {x0,x1,z0,z1,h0,h1}, height linear along x.
var ramps: Array = []

func _mat(c: Color, rough = 0.9) -> StandardMaterial3D:
	var key = "%s_%s" % [c.to_html(), rough]
	if not _mats.has(key):
		var m = StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = rough
		m.metallic_specular = 0.25
		_mats[key] = m
	return _mats[key]

## A solid box. `walk` marks the top of the box as a surface a soldier can
## stand on, which is how the deck and the steps of the ramp work.
func _box(center: Vector3, size: Vector3, col: Color, rot = Vector3.ZERO, collide = true, walk = false) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var bm = BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _mat(col)
	mi.position = center
	mi.rotation = rot
	add_child(mi)
	if collide:
		var b = Basis.from_euler(rot)
		var h = size * 0.5
		var ex = Vector3(absf(b.x.x) * h.x + absf(b.y.x) * h.y + absf(b.z.x) * h.z,
			absf(b.x.y) * h.x + absf(b.y.y) * h.y + absf(b.z.y) * h.z,
			absf(b.x.z) * h.x + absf(b.y.z) * h.y + absf(b.z.z) * h.z)
		colliders.append({"min": center - ex, "max": center + ex, "walk": walk})
		var body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		body.position = center
		body.rotation = rot
		var cs = CollisionShape3D.new()
		var sh = BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		body.add_child(cs)
		add_child(body)
	return mi

# ---------------------------------------------------------------- textures

static func floor_texture() -> ImageTexture:
	var s = 256
	var img = Image.create(s, s, false, Image.FORMAT_RGBA8)
	var half = s / 2
	# two tiles per texture, each with a faint tone difference
	for ty in 2:
		for tx in 2:
			var v = 0.395 + 0.014 * float((tx + ty * 3) % 3)
			var base = Color(v, v * 1.005, v * 1.03)
			img.fill_rect(Rect2i(tx * half, ty * half, half, half), base)
	# grout
	var grout = Color(0.30, 0.305, 0.325)
	img.fill_rect(Rect2i(0, 0, s, 3), grout)
	img.fill_rect(Rect2i(0, 0, 3, s), grout)
	img.fill_rect(Rect2i(half, 0, 2, s), grout)
	img.fill_rect(Rect2i(0, half, s, 2), grout)
	# a little wear so the floor is not perfectly flat toned
	var rng = RandomNumberGenerator.new()
	rng.seed = 7
	for i in 260:
		var x = rng.randi_range(4, s - 6)
		var y = rng.randi_range(4, s - 6)
		var shade = -0.03 if rng.randf() < 0.5 else 0.028
		var c = img.get_pixel(x, y)
		img.set_pixel(x, y, Color(c.r + shade, c.g + shade, c.b + shade))
	return ImageTexture.create_from_image(img)

func _build_floor() -> void:
	var mi = MeshInstance3D.new()
	var qm = PlaneMesh.new()
	qm.size = Vector2(HALF * 2.0, HALF * 2.0)
	mi.mesh = qm
	var m = StandardMaterial3D.new()
	m.albedo_texture = floor_texture()
	m.roughness = 0.95
	m.uv1_scale = Vector3(HALF / 2.0, HALF / 2.0, 1.0)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mi.material_override = m
	add_child(mi)

	var body = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var cs = CollisionShape3D.new()
	var sh = BoxShape3D.new()
	sh.size = Vector3(HALF * 2.0, 0.6, HALF * 2.0)
	cs.shape = sh
	body.position = Vector3(0, -0.3, 0)
	body.add_child(cs)
	add_child(body)

func _build_walls() -> void:
	var dark = Color(0.115, 0.12, 0.135)
	var cap = Color(0.085, 0.09, 0.1)
	_box(Vector3(HALF + WALL_T * 0.5, WALL_H * 0.5, 0), Vector3(WALL_T, WALL_H, HALF * 2.0 + WALL_T * 2.0), dark)
	_box(Vector3(-HALF - WALL_T * 0.5, WALL_H * 0.5, 0), Vector3(WALL_T, WALL_H, HALF * 2.0 + WALL_T * 2.0), dark)
	_box(Vector3(0, WALL_H * 0.5, -HALF - WALL_T * 0.5), Vector3(HALF * 2.0 + WALL_T * 2.0, WALL_H, WALL_T), dark)
	_box(Vector3(0, WALL_H * 0.5, HALF + WALL_T * 0.5), Vector3(HALF * 2.0 + WALL_T * 2.0, WALL_H, WALL_T), dark)
	# a darker cap along the top so the wall reads as tall against the sky
	_box(Vector3(HALF + WALL_T * 0.5, WALL_H + 0.12, 0), Vector3(WALL_T + 0.3, 0.24, HALF * 2.0 + WALL_T * 2.0), cap, Vector3.ZERO, false)
	_box(Vector3(-HALF - WALL_T * 0.5, WALL_H + 0.12, 0), Vector3(WALL_T + 0.3, 0.24, HALF * 2.0 + WALL_T * 2.0), cap, Vector3.ZERO, false)
	_box(Vector3(0, WALL_H + 0.12, -HALF - WALL_T * 0.5), Vector3(HALF * 2.0 + WALL_T * 2.0, 0.24, WALL_T + 0.3), cap, Vector3.ZERO, false)
	_box(Vector3(0, WALL_H + 0.12, HALF + WALL_T * 0.5), Vector3(HALF * 2.0 + WALL_T * 2.0, 0.24, WALL_T + 0.3), cap, Vector3.ZERO, false)

# ---------------------------------------------------------------- props

const LIGHT = Color(0.55, 0.56, 0.58)
const LIGHT_D = Color(0.44, 0.45, 0.47)
const RED = Color(0.56, 0.14, 0.13)
const RED_D = Color(0.44, 0.11, 0.11)

func _build_props() -> void:
	# --- light grey concrete blocks (west side)
	_box(Vector3(-14.5, 1.1, -4.0), Vector3(5.0, 2.2, 3.2), LIGHT)
	_box(Vector3(-14.5, 2.3, -4.0), Vector3(5.1, 0.2, 3.3), LIGHT_D, Vector3.ZERO, false)
	_box(Vector3(-8.6, 0.75, -7.4), Vector3(2.6, 1.5, 2.6), LIGHT_D)
	_box(Vector3(-17.0, 0.6, 5.5), Vector3(3.4, 1.2, 6.0), LIGHT)
	_box(Vector3(-2.5, 0.55, -15.5), Vector3(7.0, 1.1, 1.0), LIGHT_D)

	# --- red containers and crates (east side)
	_box(Vector3(13.8, 1.3, 5.2), Vector3(7.0, 2.6, 2.9), RED)
	_box(Vector3(13.8, 2.65, 5.2), Vector3(7.1, 0.12, 3.0), RED_D, Vector3.ZERO, false)
	_box(Vector3(15.6, 0.9, -2.0), Vector3(3.0, 1.8, 3.0), RED_D)
	_box(Vector3(8.2, 0.5, 12.6), Vector3(1.5, 1.0, 1.5), RED)
	_box(Vector3(9.6, 0.5, 13.4), Vector3(1.4, 1.0, 1.4), RED_D)

	# --- centre cover
	_box(Vector3(0.0, 0.6, 3.2), Vector3(9.0, 1.2, 0.8), LIGHT_D)
	_box(Vector3(0.0, 1.2, 3.2), Vector3(9.1, 0.1, 0.9), LIGHT, Vector3.ZERO, false)
	_box(Vector3(-4.0, 0.45, 10.5), Vector3(1.8, 0.9, 1.8), LIGHT_D)
	_box(Vector3(4.4, 0.45, 9.3), Vector3(1.8, 0.9, 1.8), LIGHT)

	# --- corner pillars (tall dark) framing the arena
	for p in [Vector3(-19.5, 0, -19.5), Vector3(19.5, 0, -19.5), Vector3(-19.5, 0, 19.5), Vector3(19.5, 0, 19.5)]:
		_box(p + Vector3(0, 3.0, 0), Vector3(1.6, 6.0, 1.6), Color(0.16, 0.165, 0.18))

# ---------------------------------------------------------------- helipad

func _build_helipad(at: Vector3) -> void:
	var disc = MeshInstance3D.new()
	var cm = CylinderMesh.new()
	cm.top_radius = 4.2
	cm.bottom_radius = 4.2
	cm.height = 0.06
	cm.radial_segments = 48
	disc.mesh = cm
	disc.material_override = _mat(Color(0.30, 0.31, 0.33), 0.85)
	disc.position = at + Vector3(0, 0.035, 0)
	add_child(disc)

	var ring = MeshInstance3D.new()
	var tm = TorusMesh.new()
	tm.inner_radius = 3.72
	tm.outer_radius = 3.88
	tm.rings = 32
	tm.ring_segments = 8
	ring.mesh = tm
	ring.material_override = _mat(Color(0.86, 0.87, 0.86), 0.7)
	ring.position = at + Vector3(0, 0.075, 0)
	add_child(ring)

	var white = Color(0.88, 0.89, 0.88)
	# H
	_box(at + Vector3(-0.95, 0.075, 0), Vector3(0.28, 0.02, 2.2), white, Vector3.ZERO, false)
	_box(at + Vector3(0.95, 0.075, 0), Vector3(0.28, 0.02, 2.2), white, Vector3.ZERO, false)
	_box(at + Vector3(0, 0.075, 0), Vector3(1.66, 0.02, 0.28), white, Vector3.ZERO, false)

# ---------------------------------------------------------------- ramp

## Raised deck in the north-west with a ramp down to the floor. The deck top is
## a walkable surface and the ramp is an analytic slope rather than a stack of
## boxes, so the simulation has real ground height there and soldiers can take
## the high ground without a staircase's worth of collision.
const DECK = Vector3(-17.0, 0, -15.5)
const DECK_H = 1.8
const RAMP_X0 = -13.8          # top of the ramp, at the deck edge
const RAMP_X1 = -8.8           # bottom of the ramp, at the floor
const RAMP_Z0 = -17.0
const RAMP_Z1 = -14.0

func _build_ramp() -> void:
	_box(DECK + Vector3(0, DECK_H * 0.5, 0), Vector3(6.4, DECK_H, 6.4), Color(0.40, 0.41, 0.43), Vector3.ZERO, true, true)
	_box(DECK + Vector3(0, DECK_H + 0.05, 0), Vector3(6.5, 0.1, 6.5), Color(0.30, 0.31, 0.33), Vector3.ZERO, false)
	# low parapets make the deck cover instead of a diving board
	_box(DECK + Vector3(-3.1, DECK_H + 0.55, 0), Vector3(0.2, 1.1, 6.4), Color(0.30, 0.31, 0.33))
	_box(DECK + Vector3(0, DECK_H + 0.55, -3.1), Vector3(6.4, 1.1, 0.2), Color(0.30, 0.31, 0.33))
	_box(DECK + Vector3(0, DECK_H + 0.55, 3.1), Vector3(6.4, 1.1, 0.2), Color(0.30, 0.31, 0.33))

	# the ramp surface, as one slope the simulation and the mesh agree on
	ramps.append({"x0": RAMP_X0, "x1": RAMP_X1, "z0": RAMP_Z0, "z1": RAMP_Z1, "h0": DECK_H, "h1": 0.0})
	var run: float = RAMP_X1 - RAMP_X0
	var rise: float = DECK_H
	var length: float = sqrt(run * run + rise * rise)
	var angle: float = -atan2(rise, -run)
	var mid := Vector3((RAMP_X0 + RAMP_X1) * 0.5, DECK_H * 0.5, (RAMP_Z0 + RAMP_Z1) * 0.5)
	_box(mid + Vector3(0, -0.16 * cos(angle), 0), Vector3(length, 0.3, RAMP_Z1 - RAMP_Z0),
		Color(0.44, 0.45, 0.47), Vector3(0, 0, angle), false)
	# side rails trace the slope so the ramp reads as a built piece
	for side in [1.0, -1.0]:
		_box(mid + Vector3(0, 0.5, side * ((RAMP_Z1 - RAMP_Z0) * 0.5 - 0.05)),
			Vector3(length, 1.0, 0.1), Color(0.28, 0.29, 0.31), Vector3(0, 0, angle), false)

func build() -> void:
	colliders.clear()
	ramps.clear()
	_build_floor()
	_build_walls()
	_build_props()
	_build_helipad(Vector3(12.5, 0, -13.0))
	_build_ramp()

# ---------------------------------------------------------------- queries

## Flat point on the floor at `x,z` clamped inside the walls.
static func clamp_to_map(p: Vector3) -> Vector3:
	return Vector3(clampf(p.x, -HALF + 0.9, HALF - 0.9), p.y, clampf(p.z, -HALF + 0.9, HALF - 0.9))
