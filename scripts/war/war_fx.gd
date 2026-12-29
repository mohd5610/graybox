extends Node3D
## Battle effects: tracers, blood, muzzle flashes, wall hits and blood pools.
## Every particle advances on the simulation clock so pause freezes it, and
## everything is drawn from a handful of MultiMeshes to keep draw calls flat.

const MAX_TRACERS = 600
const MAX_BLOOD = 260
const MAX_FLASH = 80
const MAX_HOLES = 200
const MAX_POOLS = 70

var tracers: MultiMeshInstance3D
var blood: MultiMeshInstance3D
var flashes: MultiMeshInstance3D
var holes: MultiMeshInstance3D
var pools: MultiMeshInstance3D

var _drops: Array = []       # {pos, vel, life, size, ice}
var _flash: Array = []       # {pos, life, size}
var _hole: Array = []        # {pos, basis, age}
var _pool: Array = []        # {pos, age, max}
var _free_flash: Array = []
var _free_drop: Array = []
var _rng = RandomNumberGenerator.new()

func setup() -> void:
	_rng.randomize()
	tracers = _multimesh(_box_tracer(), _emissive(Color(1.0, 0.85, 0.45)), MAX_TRACERS, false)
	blood = _multimesh(_quad(), _flat(Color(0.45, 0.03, 0.03)), MAX_BLOOD, true)
	flashes = _multimesh(_quad(), _emissive(Color(1.0, 0.82, 0.4)), MAX_FLASH, true)
	holes = _multimesh(_quad(), _hole_mat(), MAX_HOLES, false)
	pools = _multimesh(_disc(), _blood_mat(), MAX_POOLS, false)

func _box_tracer() -> Mesh:
	var bm = BoxMesh.new()
	bm.size = Vector3(0.035, 0.035, 1.0)
	return bm

func _quad() -> Mesh:
	var q = QuadMesh.new()
	q.size = Vector2(1, 1)
	return q

func _hole_mat() -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.10, 0.09, 0.085, 0.92)
	m.albedo_texture = _soft_disc_tex()
	return m

func _blood_mat() -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.30, 0.025, 0.03, 0.88)
	m.albedo_texture = _soft_disc_tex()
	return m

## Soft-edged radial splat so pools fade out instead of ending in a hard rim.
func _soft_disc_tex() -> Texture2D:
	var n = 64
	var img = Image.create(n, n, false, Image.FORMAT_RGBA8)
	var half = (n - 1) * 0.5
	for y in range(n):
		for x in range(n):
			var dx = (float(x) - half) / half
			var dy = (float(y) - half) / half
			var r = sqrt(dx * dx + dy * dy)
			# slightly irregular radius so the splat is not a perfect circle
			var wobble = 0.88 + 0.12 * sin(float(x) * 0.7) * cos(float(y) * 0.6)
			var a = clampf(1.0 - r / wobble, 0.0, 1.0)
			a = pow(a, 1.35)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)

func _disc() -> Mesh:
	var cm = CylinderMesh.new()
	cm.top_radius = 0.5
	cm.bottom_radius = 0.5
	cm.height = 0.01
	cm.radial_segments = 12
	cm.rings = 1
	return cm

func _multimesh(mesh: Mesh, mat: Material, count: int, billboard_sized: bool) -> MultiMeshInstance3D:
	var mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	var mmi = MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-60, -10, -60), Vector3(120, 40, 120))
	mmi.set_meta("billboard", billboard_sized)
	add_child(mmi)
	return mmi

func _flat(c: Color) -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.albedo_color = c
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = false
	return m

func _emissive(c: Color) -> StandardMaterial3D:
	var m = _flat(c)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	# a soft radial mask: without it the muzzle flash is a hard white square
	m.albedo_texture = _soft_disc_tex()
	return m

# ---------------------------------------------------------------- emission

func blood_burst(pos: Vector3, dir: Vector3, amount: int, power = 1.0) -> void:
	for i in amount:
		if _drops.size() >= MAX_BLOOD:
			return
		var spread = Vector3(_rng.randf_range(-0.5, 0.5), _rng.randf_range(-0.2, 0.7), _rng.randf_range(-0.5, 0.5))
		var v: Vector3 = (dir.normalized() + spread).normalized() * _rng.randf_range(1.6, 4.2) * power
		_drops.append({
			"pos": pos,
			"vel": v,
			"life": _rng.randf_range(0.35, 0.8),
			"age": 0.0,
			"size": _rng.randf_range(0.012, 0.032),
		})

func blood_mist(pos: Vector3, dir: Vector3) -> void:
	for i in 3:
		if _drops.size() >= MAX_BLOOD:
			return
		var spread = Vector3(_rng.randf_range(-0.8, 0.8), _rng.randf_range(-0.1, 0.9), _rng.randf_range(-0.8, 0.8))
		_drops.append({
			"pos": pos,
			"vel": (dir.normalized() + spread).normalized() * _rng.randf_range(0.6, 1.6),
			"life": _rng.randf_range(0.5, 0.9),
			"age": 0.0,
			"size": _rng.randf_range(0.04, 0.075),
		})

func muzzle(pos: Vector3, dir: Vector3, scale = 1.0) -> void:
	for i in 2:
		if _flash.size() >= MAX_FLASH:
			return
		_flash.append({
			"pos": pos + dir.normalized() * (0.12 + i * 0.1),
			"life": 0.055 + i * 0.012,
			"age": 0.0,
			"size": (0.30 - i * 0.1) * scale,
			"dir": dir,
		})

func wall_hit(pos: Vector3, normal: Vector3) -> void:
	var n = normal.normalized()
	var up = Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT
	var b = Basis.looking_at(-n, up).rotated(n, _rng.randf_range(0.0, TAU))
	_hole.append({
		"t": Transform3D(b, pos + n * 0.015),
		"age": 0.0,
		"size": _rng.randf_range(0.075, 0.115),
	})
	while _hole.size() > MAX_HOLES:
		_hole.pop_front()
	for i in 2:
		if _drops.size() >= MAX_BLOOD:
			break
		var sp = Vector3(_rng.randf_range(-0.9, 0.9), _rng.randf_range(0.2, 0.9), _rng.randf_range(-0.9, 0.9))
		_drops.append({
			"pos": pos,
			"vel": (n + sp * 0.5).normalized() * _rng.randf_range(0.5, 1.4),
			"life": _rng.randf_range(0.2, 0.4),
			"age": 0.0,
			"size": _rng.randf_range(0.012, 0.028),
		})

func blood_pool(pos: Vector3, size = 1.0) -> void:
	_pool.append({"pos": Vector3(pos.x, 0.012, pos.z), "age": 0.0, "max": size})
	while _pool.size() > MAX_POOLS:
		_pool.pop_front()

## A wounded soldier dragging himself along leaves a drip trail: a couple of
## small drops fall from his body and settle on the ground he is crawling on.
func blood_drip(pos: Vector3, size = 0.12) -> void:
	for i in 2:
		if _drops.size() >= MAX_BLOOD:
			break
		_drops.append({
			"pos": Vector3(pos.x + _rng.randf_range(-0.18, 0.18), pos.y + _rng.randf_range(0.18, 0.42), pos.z + _rng.randf_range(-0.18, 0.18)),
			"vel": Vector3(_rng.randf_range(-0.15, 0.15), -0.3, _rng.randf_range(-0.15, 0.15)),
			"life": _rng.randf_range(0.5, 0.85),
			"age": 0.0,
			"size": size * _rng.randf_range(0.55, 1.0),
			"floor": pos.y + 0.02,
		})

func clear() -> void:
	_drops.clear()
	_flash.clear()
	_hole.clear()
	_pool.clear()

# ---------------------------------------------------------------- simulate

func step(dt: float) -> void:
	for i in range(_drops.size() - 1, -1, -1):
		var d: Dictionary = _drops[i]
		d.age = float(d.age) + dt
		if float(d.age) >= float(d.life):
			_drops.remove_at(i)
			continue
		var v: Vector3 = d.vel
		v.y -= 9.8 * dt
		d.vel = v
		var floor_y: float = float(d.get("floor", 0.02))
		var p: Vector3 = d.pos + v * dt
		if p.y < floor_y:
			p.y = floor_y
			# settle into a small splat on the floor
			d.vel = Vector3.ZERO
		d.pos = p
	for i in range(_flash.size() - 1, -1, -1):
		var f: Dictionary = _flash[i]
		f.age = float(f.age) + dt
		if float(f.age) >= float(f.life):
			_flash.remove_at(i)
	for h in _hole:
		h.age = float(h.age) + dt
	for p in _pool:
		p.age = float(p.age) + dt

# ---------------------------------------------------------------- draw

func sync(bullets: Array, alpha: float, cam_basis: Basis) -> void:
	_draw_tracers(bullets, alpha)
	_draw_drops(cam_basis)
	_draw_flashes(cam_basis)
	_draw_holes()
	_draw_pools()

func _draw_tracers(bullets: Array, alpha: float) -> void:
	var mm = tracers.multimesh
	var n = 0
	for b in bullets:
		if not b.alive or n >= MAX_TRACERS:
			continue
		var head: Vector3 = b.prev.lerp(b.pos, alpha)
		var dir: Vector3 = b.vel.normalized()
		var length: float = clampf(b.vel.length() * 0.016, 0.5, 3.0)
		if b.weapon_id == "shotgun_soldier":
			length *= 0.6
		var tail: Vector3 = head - dir * length
		var mid: Vector3 = (head + tail) * 0.5
		var up = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
		var basis = Basis.looking_at(dir, up)
		basis = basis.scaled(Vector3(1, 1, length))
		mm.set_instance_transform(n, Transform3D(basis, mid))
		n += 1
	mm.visible_instance_count = n

func _draw_drops(cam_basis: Basis) -> void:
	var mm = blood.multimesh
	var n = 0
	for d in _drops:
		if n >= MAX_BLOOD:
			break
		var age: float = d.age
		var life: float = d.life
		var fade: float = clampf(1.0 - age / life, 0.0, 1.0)
		var s: float = float(d.size) * (0.55 + 0.75 * fade)
		var b = cam_basis.scaled(Vector3(s, s, 1))
		mm.set_instance_transform(n, Transform3D(b, d.pos))
		n += 1
	mm.visible_instance_count = n

func _draw_flashes(cam_basis: Basis) -> void:
	var mm = flashes.multimesh
	var n = 0
	for f in _flash:
		if n >= MAX_FLASH:
			break
		var k: float = clampf(1.0 - float(f.age) / float(f.life), 0.0, 1.0)
		var s: float = float(f.size) * (0.5 + k * 0.9)
		var b = cam_basis.scaled(Vector3(s, s, 1))
		mm.set_instance_transform(n, Transform3D(b, f.pos))
		n += 1
	mm.visible_instance_count = n

func _draw_holes() -> void:
	var mm = holes.multimesh
	var n = 0
	for h in _hole:
		if n >= MAX_HOLES:
			break
		var t: Transform3D = h.t
		var s: float = h.size
		mm.set_instance_transform(n, Transform3D(t.basis.scaled(Vector3(s, s, 1)), t.origin))
		n += 1
	mm.visible_instance_count = n

func _draw_pools() -> void:
	var mm = pools.multimesh
	var n = 0
	for p in _pool:
		if n >= MAX_POOLS:
			break
		var grow: float = clampf(float(p.age) / 9.0, 0.0, 1.0)
		var s: float = float(p.max) * (0.35 + 0.65 * grow) * 1.15
		mm.set_instance_transform(n, Transform3D(Basis.from_scale(Vector3(s, 1, s)), p.pos))
		n += 1
	mm.visible_instance_count = n
