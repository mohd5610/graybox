extends Node3D
## Gore: blood that behaves like a liquid.
##
## Droplets are simulated (gravity, air drag) and ray-tested every physics
## tick, so blood lands where it really goes: on the floor, up the walls, on
## props, on other people (it soaks into their skin) and on the camera (screen
## blood). Every landing leaves a splat whose shape depends on how the drop
## arrived: round from above, a long tear-drop for a glancing hit, a cluster of
## spray for fine mist. On walls the thick ones run down as drips.
##
## Floor blood is one MultiMesh (one draw call) using a procedural atlas:
##   0, 1  round splats with satellite drops
##   2     directional spatter (tail along +u)
##   3     fine spray cluster
##   4     pool
##   5     smear (along +u)
##   6     shoe print (toe toward +u)
##   7     wall run (blob on top, streaks down)
## Each splat stores (cell, wetness) in its custom data. Blood stays fresh and
## stays in the world until the player cleans it (clear_all): the splat buffer
## grows instead of overwriting old marks. Pools grow while a body keeps
## bleeding into them.
##
## Per-body blood (DummyPersonGore) lives in scripts/dummy/person_gore.gd:
## blood painted into the skin vertex colours, pooled bleeds, smears, footprints
## and arterial spurts. The person owns one as `gfx`.

const MAX_DROPS := 1400
const MAX_SPLATS := 9000          # initial splat buffer; it doubles as blood piles up
const GRAV := Vector3(0.0, -9.81, 0.0)
const CELL_N := Vector2(4.0, 2.0)
# per gore tier (0 LOW .. 3 ULTRA): spray drop count, drop size, gib count, mist
const SPRAY_MULT := [0.5, 1.0, 1.7, 2.4]
const DROP_SIZE := [0.85, 1.0, 1.18, 1.42]
const GIB_MULT := [0.0, 1.0, 1.45, 2.1]
const MIST_MULT := [0.0, 0.75, 1.0, 1.45]

var level := 2                    # 0 low, 1 normal, 2 extreme, 3 ultra

# droplets: parallel arrays
var _dp := PackedVector3Array()
var _dv := PackedVector3Array()
var _ds := PackedFloat32Array()   # radius (m)
var _dl := PackedFloat32Array()   # life left
var _dsrc: Array = []             # source person (excluded from hits) or null
var _drop_mm: MultiMesh
var _drop_mi: MultiMeshInstance3D

var _splat_mm: MultiMesh
var _splat_mi: MultiMeshInstance3D
var _splat_mat: ShaderMaterial
var _splat_cap := 0
var _splat_used := 0
var _splat_birth := PackedFloat32Array()
var _splat_cell := PackedInt32Array()
var _splat_xf: Array = []          # base transforms (for growth)
var _splat_wet := PackedFloat32Array()
var _splat_alpha := PackedFloat32Array()
var _growing: Dictionary = {}      # idx -> {from, to, t, dur, base: Transform3D, kind}
var _pools: Array = []             # [{pos, r, birth, idx}] for blood_at / footprints
var _pool_handles: Dictionary = {} # handle -> splat idx
var _next_handle := 1
var _time := 0.0
var _q: PhysicsRayQueryParameters3D
var _gibs: Array = []
var _gib_mats: Array = []
var _gib_meshes: Array = []
var _mist_mesh: QuadMesh
var _rng := RandomNumberGenerator.new()
var atlas: ImageTexture
var cell_materials: Array = []     # StandardMaterial3D per atlas cell (body / misc use)
var drops_hit_people := 0          # stats (tests)
var splats_made := 0

signal screen_blood(amount: float, center: Vector2)

func set_paused(on: bool) -> void:
	process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_ALWAYS

## Free a one-shot effect node once the service is running again: the cleanup
## timer pauses with the tree, and a service-only pause (War pause) is retried
## instead of dropping the effect mid-pause.
func _free_when_running(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if process_mode == Node.PROCESS_MODE_DISABLED or (is_inside_tree() and get_tree().paused):
		if is_inside_tree():
			get_tree().create_timer(0.2, false).timeout.connect(_free_when_running.bind(node))
		return
	node.queue_free()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	atlas = _make_atlas()
	_build_drops()
	_build_splats()
	_q = PhysicsRayQueryParameters3D.new()
	_q.collision_mask = 1 | 2 | 4
	_q.hit_from_inside = false
	_build_gib_res()
	_mist_mesh = QuadMesh.new()
	_mist_mesh.size = Vector2(0.18, 0.18)
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.billboard_keep_scale = true
	mm.vertex_color_use_as_albedo = true
	mm.albedo_texture = _soft_dot()
	mm.albedo_color = Color(0.42, 0.02, 0.03, 0.55)
	_mist_mesh.material = mm
	for c in 8:
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_texture = atlas
		m.albedo_color = Color(0.3, 0.012, 0.016)
		m.uv1_scale = Vector3(1.0 / CELL_N.x, 1.0 / CELL_N.y, 1.0)
		m.uv1_offset = Vector3(float(c % 4) / CELL_N.x, float(c / 4) / CELL_N.y, 0.0)
		m.roughness = 0.2
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		cell_materials.append(m)

# ================================================================ resources

func _build_drops() -> void:
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	sm.radial_segments = 6
	sm.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.02, 0.03)
	mat.roughness = 0.18
	mat.metallic_specular = 0.8
	mat.emission_enabled = true
	mat.emission = Color(0.1, 0.0, 0.003)
	sm.material = mat
	_drop_mm = MultiMesh.new()
	_drop_mm.transform_format = MultiMesh.TRANSFORM_3D
	_drop_mm.mesh = sm
	_drop_mm.instance_count = MAX_DROPS
	_drop_mm.visible_instance_count = 0
	_drop_mi = MultiMeshInstance3D.new()
	_drop_mi.multimesh = _drop_mm
	_drop_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_drop_mi.extra_cull_margin = 16384.0
	add_child(_drop_mi)

func _build_splats() -> void:
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	var sh := Shader.new()
	sh.code = SPLAT_SHADER
	_splat_mat = ShaderMaterial.new()
	_splat_mat.shader = sh
	_splat_mat.set_shader_parameter("atlas", atlas)
	qm.material = _splat_mat
	_splat_mm = MultiMesh.new()
	_splat_mm.transform_format = MultiMesh.TRANSFORM_3D
	_splat_mm.use_custom_data = true
	_splat_mm.use_colors = true
	_splat_mm.mesh = qm
	_splat_mm.instance_count = MAX_SPLATS
	_splat_mm.visible_instance_count = 0
	_splat_mi = MultiMeshInstance3D.new()
	_splat_mi.multimesh = _splat_mm
	_splat_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_splat_mi.extra_cull_margin = 16384.0
	add_child(_splat_mi)
	_splat_cap = MAX_SPLATS
	_splat_birth.resize(MAX_SPLATS)
	_splat_cell.resize(MAX_SPLATS)
	_splat_xf.resize(MAX_SPLATS)
	_splat_wet.resize(MAX_SPLATS)
	_splat_alpha.resize(MAX_SPLATS)

## Double the splat buffer so old blood is never overwritten: it stays until
## the player cleans it.
func _grow_splats() -> void:
	var new_cap := _splat_cap * 2
	var qm := QuadMesh.new()
	qm.size = Vector2(1, 1)
	qm.material = _splat_mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.use_colors = true
	mm.mesh = qm
	mm.instance_count = new_cap
	for i in _splat_used:
		mm.set_instance_transform(i, _splat_xf[i])
		mm.set_instance_color(i, Color(1, 1, 1, _splat_alpha[i]))
		mm.set_instance_custom_data(i, Color(float(_splat_cell[i]), _splat_wet[i], 0.0, 0.0))
	mm.visible_instance_count = _splat_used
	_splat_mm = mm
	_splat_mi.multimesh = mm
	_splat_cap = new_cap
	_splat_birth.resize(new_cap)
	_splat_cell.resize(new_cap)
	_splat_xf.resize(new_cap)
	_splat_wet.resize(new_cap)
	_splat_alpha.resize(new_cap)

const SPLAT_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
varying vec4 cust;
varying vec4 col;
void vertex() {
	cust = INSTANCE_CUSTOM;
	col = COLOR;
}
void fragment() {
	float c = floor(cust.x + 0.5);
	vec2 cell = vec2(mod(c, 4.0), floor(c / 4.0));
	vec2 uv = (cell + clamp(UV, vec2(0.004), vec2(0.996))) / vec2(4.0, 2.0);
	vec4 t = texture(atlas, uv);
	float wet = clamp(cust.y, 0.0, 1.0);
	float thick = t.r;
	vec3 fresh = mix(vec3(0.50, 0.02, 0.03), vec3(0.20, 0.004, 0.01), thick);
	vec3 dry = mix(vec3(0.22, 0.05, 0.035), vec3(0.075, 0.018, 0.014), thick);
	ALBEDO = mix(dry, fresh, wet) * col.rgb;
	ALPHA = t.a * col.a * mix(0.92, 1.0, wet);
	ROUGHNESS = mix(0.8, 0.08 + 0.15 * (1.0 - thick), wet);
	SPECULAR = mix(0.25, 0.75, wet);
	METALLIC = 0.0;
}
"""

# ---------------------------------------------------------------- atlas

func _make_atlas() -> ImageTexture:
	var cs := 128
	var img := Image.create(cs * 4, cs * 2, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var noise := FastNoiseLite.new()
	noise.seed = 1337
	noise.frequency = 0.045
	noise.fractal_octaves = 3
	var r := RandomNumberGenerator.new()
	r.seed = 4242
	for c in 8:
		var ox := (c % 4) * cs
		var oy := (c / 4) * cs
		var blobs: Array = []       # [cx, cy, rx, ry, thick] in -1..1 (ellipses)
		var lines: Array = []       # [x0, y0, x1, y1, w0, w1, thick]
		var edge_amp := 0.12
		match c:
			0, 1:
				blobs.append([0.0, 0.0, 0.42 if c == 0 else 0.34, 0.42 if c == 0 else 0.38, 0.85])
				var n := 14 if c == 0 else 22
				for i in n:
					var a := r.randf() * TAU
					var d := r.randf_range(0.48, 0.95)
					var rr := r.randf_range(0.02, 0.075) * (1.15 - d * 0.6)
					blobs.append([cos(a) * d, sin(a) * d, rr, rr, 0.6])
				for i in (5 if c == 0 else 9):
					var a := r.randf() * TAU
					lines.append([cos(a) * 0.3, sin(a) * 0.3, cos(a) * r.randf_range(0.6, 0.92), sin(a) * r.randf_range(0.6, 0.92), 0.07, 0.012, 0.55])
			2:
				blobs.append([-0.42, 0.0, 0.3, 0.2, 0.9])
				lines.append([-0.4, 0.0, 0.75, 0.0, 0.17, 0.02, 0.7])
				for i in 6:
					var x := r.randf_range(0.2, 0.92)
					var rr := r.randf_range(0.015, 0.05)
					blobs.append([x, r.randf_range(-0.12, 0.12) * x, rr * 1.6, rr, 0.55])
				for i in 5:
					blobs.append([r.randf_range(-0.8, -0.5), r.randf_range(-0.35, 0.35), 0.03, 0.03, 0.5])
			3:
				for i in 70:
					var a := r.randf() * TAU
					var d := absf(r.randfn(0.0, 0.42))
					var rr := r.randf_range(0.008, 0.04)
					blobs.append([cos(a) * d, sin(a) * d, rr, rr, 0.5])
				edge_amp = 0.0
			4:
				blobs.append([0.0, 0.0, 0.82, 0.78, 1.0])
				for i in 7:
					var a := r.randf() * TAU
					blobs.append([cos(a) * 0.62, sin(a) * 0.6, r.randf_range(0.18, 0.3), r.randf_range(0.16, 0.28), 0.9])
				edge_amp = 0.2
			5:
				for i in 9:
					var y := r.randf_range(-0.42, 0.42)
					lines.append([-0.9, y, r.randf_range(0.4, 0.92), y + r.randf_range(-0.05, 0.05), r.randf_range(0.03, 0.1), 0.01, r.randf_range(0.3, 0.7)])
				blobs.append([-0.75, 0.0, 0.2, 0.45, 0.6])
				edge_amp = 0.05
			6:
				blobs.append([0.38, 0.0, 0.38, 0.27, 0.55])     # toe box
				blobs.append([-0.05, 0.0, 0.3, 0.22, 0.5])
				blobs.append([-0.55, 0.0, 0.25, 0.2, 0.55])    # heel
				edge_amp = 0.06
			7:
				blobs.append([0.0, -0.62, 0.3, 0.24, 0.9])
				for i in 4:
					var x := r.randf_range(-0.2, 0.2)
					var y1 := r.randf_range(0.2, 0.92)
					lines.append([x, -0.55, x + r.randf_range(-0.03, 0.03), y1, r.randf_range(0.05, 0.09), 0.035, 0.75])
					blobs.append([x, y1, 0.05, 0.065, 0.85])
				edge_amp = 0.05
		for py in cs:
			for px in cs:
				var u := (float(px) + 0.5) / float(cs) * 2.0 - 1.0
				var v := (float(py) + 0.5) / float(cs) * 2.0 - 1.0
				var nz := noise.get_noise_2d(float(px + ox), float(py + oy))
				var best := 0.0
				var th := 0.0
				for b in blobs:
					var dx := (u - float(b[0])) / float(b[2])
					var dy := (v - float(b[1])) / float(b[3])
					var dd := sqrt(dx * dx + dy * dy) + nz * edge_amp * 2.0
					var a := clampf((1.0 - dd) * 9.0, 0.0, 1.0)
					if a > best:
						best = a
						th = float(b[4]) * clampf(1.0 - dd * 0.6, 0.3, 1.0)
				for l in lines:
					var ax := float(l[0])
					var ay := float(l[1])
					var bx := float(l[2])
					var by := float(l[3])
					var abx := bx - ax
					var aby := by - ay
					var tt := clampf(((u - ax) * abx + (v - ay) * aby) / maxf(abx * abx + aby * aby, 1e-5), 0.0, 1.0)
					var cx := ax + abx * tt
					var cy := ay + aby * tt
					var w := lerpf(float(l[4]), float(l[5]), tt)
					var dd := sqrt((u - cx) * (u - cx) + (v - cy) * (v - cy)) / w + nz * edge_amp
					var a := clampf((1.0 - dd) * 6.0, 0.0, 1.0)
					if a > best:
						best = a
						th = float(l[6])
				if c == 6 and best > 0.0:
					# tread: the print is broken up
					best *= clampf(0.55 + noise.get_noise_2d(float(px) * 7.0, float(py) * 7.0) * 1.6, 0.0, 1.0)
				# keep a clear border (mip bleed)
				var edge := minf(minf(u + 1.0, 1.0 - u), minf(v + 1.0, 1.0 - v))
				best *= clampf(edge * 20.0, 0.0, 1.0)
				if best > 0.0:
					img.set_pixel(ox + px, oy + py, Color(clampf(th, 0.0, 1.0), 0.0, 0.0, best))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _soft_dot() -> ImageTexture:
	var s := 32
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	for y in s:
		for x in s:
			var d := Vector2(x - s * 0.5 + 0.5, y - s * 0.5 + 0.5).length() / (s * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a))
	return ImageTexture.create_from_image(img)

func _build_gib_res() -> void:
	var meat := StandardMaterial3D.new()
	meat.albedo_color = Color(0.34, 0.03, 0.035)
	meat.roughness = 0.26
	meat.metallic_specular = 0.65
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.012, 0.016)
	dark.roughness = 0.35
	var bone := StandardMaterial3D.new()
	bone.albedo_color = Color(0.87, 0.81, 0.71)
	bone.roughness = 0.58
	var brain := StandardMaterial3D.new()
	brain.albedo_color = Color(0.62, 0.42, 0.4)
	brain.roughness = 0.34
	brain.metallic_specular = 0.55
	var organ := StandardMaterial3D.new()
	organ.albedo_color = Color(0.2, 0.02, 0.035)
	organ.roughness = 0.14
	organ.metallic_specular = 0.9
	var fat := StandardMaterial3D.new()
	fat.albedo_color = Color(0.8, 0.66, 0.44)
	fat.roughness = 0.42
	var gut := StandardMaterial3D.new()
	gut.albedo_color = Color(0.46, 0.2, 0.16)
	gut.roughness = 0.28
	gut.metallic_specular = 0.6
	_gib_mats = [meat, dark, bone, brain, organ, fat, gut]
	var s1 := SphereMesh.new()
	s1.radius = 0.5
	s1.height = 0.8
	s1.radial_segments = 6
	s1.rings = 3
	var b1 := BoxMesh.new()
	b1.size = Vector3(1.0, 0.6, 0.8)
	var p1 := PrismMesh.new()
	p1.size = Vector3(0.9, 0.6, 0.5)
	var br1 := SphereMesh.new()
	br1.radius = 0.5
	br1.height = 0.86
	br1.radial_segments = 8
	br1.rings = 4
	var t1 := TorusMesh.new()
	t1.inner_radius = 0.22
	t1.outer_radius = 0.5
	t1.rings = 8
	t1.ring_segments = 6
	var c1 := CapsuleMesh.new()
	c1.radius = 0.26
	c1.height = 1.0
	c1.radial_segments = 6
	c1.rings = 3
	_gib_meshes = [s1, b1, p1, br1, t1, c1]

# ================================================================ droplets

## Throw `amount` drops from `pos` in a cone around `dir`. `speed` scales
## their velocity, `size` their radius. `src` is the bleeding person (its own
## body doesn't catch them).
func spray(pos: Vector3, dir: Vector3, amount: int, speed := 1.0, spread_deg := 38.0, size := 1.0, src: Node = null) -> void:
	if not is_inside_tree():
		return
	var d := dir.normalized() if dir.length() > 0.01 else Vector3.UP
	var lv := clampi(level, 0, 3)
	var mult: float = SPRAY_MULT[lv]
	var n := int(ceil(float(amount) * mult))
	var sp := deg_to_rad(spread_deg)
	var dsz: float = DROP_SIZE[lv]
	var tb := _tangent_basis(d)
	for i in n:
		if _dp.size() >= MAX_DROPS:
			_kill_drop(_rng.randi() % _dp.size())
		# uniform in a cone
		var ca := lerpf(1.0, cos(sp), _rng.randf())
		var sa := sqrt(maxf(0.0, 1.0 - ca * ca))
		var ph := _rng.randf() * TAU
		var v := (tb.x * cos(ph) * sa + tb.y * sin(ph) * sa + d * ca)
		var s := _rng.randf_range(1.6, 6.4) * speed
		_dp.append(pos + v * 0.01)
		_dv.append(v * s)
		_ds.append(_rng.randf_range(0.0035, 0.011) * size * dsz)
		_dl.append(2.6)
		_dsrc.append(src)

## A thick stream (arterial spurt, stump): fewer, bigger, faster drops in a
## tight cone, emitted in pulses by the caller.
func spurt(pos: Vector3, dir: Vector3, strength: float, src: Node = null) -> void:
	spray(pos, dir, int(4 + strength * 10.0), 0.55 + strength * 0.6, 9.0 + (1.0 - strength) * 10.0, 1.5, src)

## Fine red mist (a cloud that hangs and fades) for heavy hits / headshots.
func mist(pos: Vector3, dir: Vector3, amount := 14, size := 1.0) -> void:
	if not is_inside_tree() or level == 0:
		return
	var lv := clampi(level, 0, 3)
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = clampi(int(round(float(amount) * float(MIST_MULT[lv]))), 2, 72)
	p.lifetime = 0.7 + 0.06 * float(lv)
	p.explosiveness = 0.95
	p.direction = dir.normalized() if dir.length() > 0.01 else Vector3.UP
	p.spread = 40.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 2.8
	p.damping_min = 4.0
	p.damping_max = 7.0
	p.gravity = Vector3(0, -0.6, 0)
	p.scale_amount_min = 0.6 * size * (1.0 + 0.08 * float(lv))
	p.scale_amount_max = 1.8 * size * (1.0 + 0.1 * float(lv))
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.9))
	g.set_color(1, Color(1, 1, 1, 0.0))
	p.color_ramp = g
	p.mesh = _mist_mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(1.2, false).timeout.connect(_free_when_running.bind(p))

func _kill_drop(i: int) -> void:
	var last := _dp.size() - 1
	_dp[i] = _dp[last]
	_dv[i] = _dv[last]
	_ds[i] = _ds[last]
	_dl[i] = _dl[last]
	_dsrc[i] = _dsrc[last]
	_dp.resize(last)
	_dv.resize(last)
	_ds.resize(last)
	_dl.resize(last)
	_dsrc.resize(last)

func _physics_process(delta: float) -> void:
	_time += delta
	_step_drops(delta)
	_step_growth(delta)
	_step_gibs(delta)

func _step_drops(dt: float) -> void:
	var world := get_world_3d()
	if world == null:
		return
	var space := world.direct_space_state
	var cam: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var cam_p := cam.global_position if cam != null else Vector3(1e9, 0, 0)
	var i := 0
	while i < _dp.size():
		var p := _dp[i]
		var v := _dv[i]
		# drag: small drops slow down faster
		var k := 0.9 / maxf(_ds[i] * 120.0, 0.4)
		v = v * maxf(0.0, 1.0 - k * dt) + GRAV * dt
		var np := p + v * dt
		_dl[i] -= dt
		if _dl[i] <= 0.0 or np.y < -5.0:
			_kill_drop(i)
			continue
		# into the camera: screen blood
		if cam != null and v.dot(cam_p - p) > 0.0:
			var seg := np - p
			var t := clampf((cam_p - p).dot(seg) / maxf(seg.length_squared(), 1e-6), 0.0, 1.0)
			if (p + seg * t).distance_to(cam_p) < 0.16:
				var sp := cam.unproject_position(p)
				screen_blood.emit(clampf(_ds[i] * 90.0, 0.25, 1.0), sp)
				_kill_drop(i)
				continue
		_q.from = p
		_q.to = np
		var src = _dsrc[i]
		if src != null and is_instance_valid(src) and src.has_method("body_rids"):
			_q.exclude = src.body_rids()
		else:
			_q.exclude = []
		var hit := space.intersect_ray(_q)
		if not hit.is_empty():
			_land(hit, v, _ds[i])
			_kill_drop(i)
			continue
		_dp[i] = np
		_dv[i] = v
		i += 1
	# draw: drops stretched along their velocity
	var n := _dp.size()
	_drop_mm.visible_instance_count = n
	for j in n:
		var v := _dv[j]
		var s := _ds[j] * 2.0
		var sp := v.length()
		var b: Basis
		if sp > 0.3:
			var z := v / sp
			b = _tangent_basis(z)
			b = Basis(b.x * s, b.y * s, z * s * clampf(1.0 + sp * 0.35, 1.0, 3.2))
		else:
			b = Basis.IDENTITY.scaled(Vector3(s, s, s))
		_drop_mm.set_instance_transform(j, Transform3D(b, _dp[j]))

## A drop arrived: leave the right kind of mark.
func _land(hit: Dictionary, v: Vector3, r: float) -> void:
	var col = hit.collider
	var pos: Vector3 = hit.position
	var nrm: Vector3 = hit.normal
	if col != null and col.has_meta("person"):
		var person = col.get_meta("person")
		if is_instance_valid(person) and person.has_method("add_stain"):
			drops_hit_people += 1
			person.add_stain(String(col.get_meta("part")), pos, clampf(r * 4.5, 0.012, 0.05), 0.0)
		return
	if col is RigidBody3D or col is CharacterBody3D:
		return
	var sp := v.length()
	var tan := v - nrm * v.dot(nrm)
	var glance := tan.length() / maxf(sp, 0.01)
	var sz := clampf(r * (5.0 + sp * 1.1), 0.02, 0.16)
	var vertical := absf(nrm.y) < 0.5
	var lv := clampi(level, 0, 3)
	if vertical and r > 0.0085 and _rng.randf() < 0.22 + 0.04 * float(lv):
		# a thick drop on a wall runs down
		add_run(pos, nrm, sz * 0.9, _rng.randf_range(0.12, 0.42) * (1.0 + 0.45 * float(lv)))
	elif glance > 0.55 and sp > 1.5:
		var len := sz * (1.0 + glance * 2.2)
		add_splat(pos, nrm, 2, Vector2(len, sz * 0.75), tan.normalized())
	elif sz < 0.035:
		add_splat(pos, nrm, 3 if _rng.randf() < 0.3 else _rng.randi_range(0, 1), Vector2(sz, sz) * 1.3, Vector3.ZERO)
	else:
		add_splat(pos, nrm, _rng.randi_range(0, 1), Vector2(sz, sz), Vector3.ZERO)
		# heavier drops kick a few satellite spatters out around the main mark
		if sz > 0.045 and _rng.randf() < 0.35 + 0.08 * float(lv):
			var tb := _tangent_basis(nrm)
			var extra := 1 + (1 if sz > 0.08 else 0)
			for _k in extra:
				var a := _rng.randf() * TAU
				var off := (tb.x * cos(a) + tb.y * sin(a)) * _rng.randf_range(0.04, 0.12) * (0.8 + 0.4 * sz / 0.16)
				var ss := sz * _rng.randf_range(0.3, 0.55)
				add_splat(pos + off, nrm, 3 if _rng.randf() < 0.35 else _rng.randi_range(0, 1), Vector2(ss, ss), Vector3.ZERO)

# ================================================================ splats

## Place a splat. `along` (optional) is the direction its +u axis points to
## (for directional / smear / print cells). Returns its index.
func add_splat(pos: Vector3, nrm: Vector3, cell: int, size: Vector2, along := Vector3.ZERO, alpha := 1.0, wet := 1.0) -> int:
	if _splat_used >= _splat_cap:
		_grow_splats()
	var n := nrm.normalized() if nrm.length() > 0.01 else Vector3.UP
	var x := along - n * along.dot(n)
	if x.length() < 0.01:
		x = _tangent_basis(n).x.rotated(n, _rng.randf() * TAU)
	x = x.normalized()
	var y := n.cross(x).normalized()
	var off := 0.004 + float(_splat_used % 7) * 0.0006
	var xf := Transform3D(Basis(x * size.x, y * size.y, n), pos + n * off)
	var idx := _splat_used
	_splat_used += 1
	_splat_mm.visible_instance_count = _splat_used
	_growing.erase(idx)
	var a := clampf(alpha, 0.0, 1.0)
	var w := clampf(wet, 0.0, 1.0)
	_splat_mm.set_instance_transform(idx, xf)
	_splat_mm.set_instance_color(idx, Color(1, 1, 1, a))
	_splat_mm.set_instance_custom_data(idx, Color(float(cell), w, 0.0, 0.0))
	_splat_birth[idx] = _time
	_splat_cell[idx] = cell
	_splat_xf[idx] = xf
	_splat_wet[idx] = w
	_splat_alpha[idx] = a
	splats_made += 1
	# pools are remembered (footprints, stains when lying in it)
	if cell == 4:
		_pools.append({"pos": pos, "r": maxf(size.x, size.y) * 0.45, "idx": idx})
	return idx

## A drip run on a wall: a blob that slides down, leaving a streak.
func add_run(pos: Vector3, nrm: Vector3, width: float, length: float) -> void:
	var n := nrm.normalized()
	var down := Vector3.DOWN - n * Vector3.DOWN.dot(n)
	if down.length() < 0.2:
		add_splat(pos, n, 0, Vector2(width, width))
		return
	down = down.normalized()
	# atlas +v (image down) = -y of the quad, so the quad's +y points up
	var y := -down
	var x := y.cross(n).normalized()
	var idx := add_splat(pos, n, 7, Vector2(width, width), x)
	var base := Transform3D(Basis(x * width, y * width, n), pos + n * 0.0045)
	# grow: stretch the streak downward over a few seconds
	var full_h := width + length
	_growing[idx] = {"t": 0.0, "dur": _rng.randf_range(1.5, 4.0) * (length / 0.3), "base": base, "w": width, "h0": width, "h1": full_h, "dir": down, "kind": "run"}

## A pool that can keep growing: returns a handle for grow_pool().
func start_pool(pos: Vector3, nrm: Vector3, size: float) -> int:
	var idx := add_splat(pos, nrm, 4, Vector2(size, size))
	var h := _next_handle
	_next_handle += 1
	_pool_handles[h] = {"idx": idx, "pos": pos, "nrm": nrm, "size": size, "xf": _splat_xf[idx]}
	return h

## Grow a pool toward `size` (m across) over `time` seconds.
func grow_pool(h: int, size: float, time := 1.5) -> void:
	if not _pool_handles.has(h):
		return
	var ph: Dictionary = _pool_handles[h]
	var idx: int = ph.idx
	if not (_splat_xf[idx] is Transform3D) or not (_splat_xf[idx] as Transform3D).is_equal_approx(ph.xf):
		_pool_handles.erase(h)      # overwritten by the ring buffer
		return
	if size <= float(ph.size) + 0.005:
		return
	var b: Basis = (ph.xf as Transform3D).basis
	var cur := float(ph.size)
	_growing[idx] = {"t": 0.0, "dur": time, "base": ph.xf, "s0": cur, "s1": size, "kind": "pool"}
	ph.size = size
	# fresh blood keeps it wet
	_splat_birth[idx] = _time
	_splat_wet[idx] = 1.0
	_splat_mm.set_instance_custom_data(idx, Color(float(_splat_cell[idx]), 1.0, 0.0, 0.0))
	for k in _pools.size():
		if int(_pools[k].idx) == idx:
			_pools[k].r = size * 0.45
	var _unused := b

func pool_valid(h: int) -> bool:
	return _pool_handles.has(h)

func _step_growth(dt: float) -> void:
	if _growing.is_empty():
		return
	var done: Array = []
	for idx in _growing:
		var g: Dictionary = _growing[idx]
		g.t = float(g.t) + dt
		var u := clampf(float(g.t) / maxf(float(g.dur), 0.01), 0.0, 1.0)
		var e := 1.0 - (1.0 - u) * (1.0 - u)
		var base: Transform3D = g.base
		var xf: Transform3D
		if g.kind == "run":
			var h := lerpf(float(g.h0), float(g.h1), e)
			var w := float(g.w)
			var bx := base.basis.x.normalized()
			var by := base.basis.y.normalized()
			var bz := base.basis.z
			# the top stays where the drop hit; the quad extends down
			var top := base.origin + by * (w * 0.5)
			xf = Transform3D(Basis(bx * w, by * h, bz), top - by * (h * 0.5))
		else:
			var s := lerpf(float(g.s0), float(g.s1), e)
			var bx := base.basis.x.normalized()
			var by := base.basis.y.normalized()
			xf = Transform3D(Basis(bx * s, by * s, base.basis.z), base.origin)
		_splat_mm.set_instance_transform(int(idx), xf)
		_splat_xf[int(idx)] = xf
		if u >= 1.0:
			done.append(idx)
	for idx in done:
		if _growing.has(idx) and _growing[idx].kind == "pool":
			# keep the pool handle in sync with the grown transform
			for h in _pool_handles:
				if int(_pool_handles[h].idx) == int(idx):
					_pool_handles[h].xf = _splat_xf[int(idx)]
		_growing.erase(idx)
	# pools still growing: their handles follow
	for h in _pool_handles:
		var idx2 := int(_pool_handles[h].idx)
		if _growing.has(idx2):
			_pool_handles[h].xf = _splat_xf[idx2]

## How much blood is on the floor at `pos` (0..1). Blood stays wet until
## cleaned, so this stays high for as long as the pool exists.
func blood_at(pos: Vector3, radius := 0.12) -> float:
	var best := 0.0
	for pl in _pools:
		var p: Vector3 = pl.pos
		var d := Vector2(p.x - pos.x, p.z - pos.z).length()
		if d < float(pl.r) + radius and absf(p.y - pos.y) < 0.4:
			best = maxf(best, _splat_wet[int(pl.idx)])
	return best

func footprint(pos: Vector3, fwd: Vector3, side: String, alpha: float, foot_len := 0.27) -> void:
	var f := Vector3(fwd.x, 0.0, fwd.z)
	if f.length() < 0.01:
		return
	f = f.normalized()
	var left := Vector3.UP.cross(f).normalized()
	var p := pos + left * (0.01 if side == "l" else -0.01)
	p.y = _floor_y(p)
	if is_nan(p.y):
		return
	add_splat(p, Vector3.UP, 6, Vector2(foot_len, foot_len * 0.42), f, alpha, 0.85)

func smear(pos: Vector3, dir: Vector3, width: float, length: float, alpha := 0.8) -> void:
	var p := pos
	p.y = _floor_y(pos)
	if is_nan(p.y):
		return
	add_splat(p, Vector3.UP, 5, Vector2(length, width), dir, alpha, 1.0)

func floor_y_at(pos: Vector3) -> float:
	return _floor_y(pos)

func _floor_y(pos: Vector3) -> float:
	var world := get_world_3d()
	if world == null:
		return NAN
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.3, pos + Vector3.DOWN * 3.0, 1)
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return (hit.position as Vector3).y

## Splat on whatever surface is under / around `pos` (ray toward `dir`).
func splat_toward(pos: Vector3, dir: Vector3, cell: int, size: float, max_dist := 3.0) -> bool:
	var world := get_world_3d()
	if world == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(pos, pos + dir.normalized() * max_dist, 1)
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return false
	add_splat(hit.position, hit.normal, cell, Vector2(size, size))
	return true

func clear_all() -> void:
	_dp.resize(0)
	_dv.resize(0)
	_ds.resize(0)
	_dl.resize(0)
	_dsrc.clear()
	_drop_mm.visible_instance_count = 0
	_splat_used = 0
	_splat_mm.visible_instance_count = 0
	_growing.clear()
	_pools.clear()
	_pool_handles.clear()
	for g in _gibs:
		if is_instance_valid(g.body):
			g.body.queue_free()
	_gibs.clear()

func drop_count() -> int:
	return _dp.size()

func splat_count() -> int:
	return _splat_used

# ================================================================ gibs

## Chunks of meat, bone and organs thrown from `pos`. `kind` picks the
## anatomy: "head" (brain, skull shards), "torso"/"pelvis" (organs, gut
## loops, ribs), "limb" (meat, bone) or "mix". They bleed while they fly
## and leave splats where they land and slide.
func gibs(pos: Vector3, dir: Vector3, count: int, speed := 4.0, bone := true, kind := "mix") -> void:
	if not is_inside_tree() or level == 0:
		return
	var lv := clampi(level, 0, 3)
	var n := int(round(float(count) * float(GIB_MULT[lv])))
	if n <= 0:
		return
	var size_k: float = [1.0, 1.0, 1.12, 1.25][lv]
	for i in n:
		var b := RigidBody3D.new()
		var s := _rng.randf_range(0.025, 0.07) * size_k
		var mesh_i := 0
		var mat_i := 0
		var extra_bleed := 0.0
		var organ := false
		var r := _rng.randf()
		match kind:
			"head":
				if r < 0.38:
					mesh_i = 3; mat_i = 3; s *= 1.25; extra_bleed = 0.7
				elif r < 0.64 and bone:
					mesh_i = _rng.randi_range(1, 2); mat_i = 2; s *= 1.05; extra_bleed = 0.3; organ = true
				elif r < 0.8:
					mesh_i = 0; mat_i = 5; s *= 0.8; extra_bleed = 0.3
				else:
					mesh_i = _rng.randi_range(0, 2); mat_i = _rng.randi_range(0, 1)
			"torso", "pelvis":
				if r < 0.22:
					mesh_i = _rng.randi_range(0, 1); mat_i = 4; s *= 1.35; extra_bleed = 1.4; organ = true
				elif r < 0.4:
					mesh_i = 4; mat_i = 6; s *= 1.15; extra_bleed = 0.8; organ = true
				elif r < 0.54 and bone:
					mesh_i = _rng.randi_range(1, 2); mat_i = 2; s *= 1.05; extra_bleed = 0.2
				elif r < 0.66:
					mesh_i = 0; mat_i = 5; s *= 0.9
				else:
					mesh_i = _rng.randi_range(0, 2); mat_i = _rng.randi_range(0, 1)
			"limb":
				if bone and r < 0.24:
					mesh_i = _rng.randi_range(1, 2); mat_i = 2; s *= 1.15; extra_bleed = 0.2
				elif r < 0.36:
					mesh_i = 0; mat_i = 5; s *= 0.8
				else:
					mesh_i = _rng.randi_range(0, 2); mat_i = _rng.randi_range(0, 1)
			_:
				if bone and r < 0.16:
					mesh_i = _rng.randi_range(1, 2); mat_i = 2; extra_bleed = 0.2
				elif lv >= 2 and r < 0.28:
					mesh_i = _rng.randi_range(0, 1) if _rng.randf() < 0.5 else 0; mat_i = 4; s *= 1.2; extra_bleed = 1.0; organ = true
				elif r < 0.36:
					mesh_i = 0; mat_i = 5; s *= 0.85
				else:
					mesh_i = _rng.randi_range(0, 2); mat_i = _rng.randi_range(0, 1)
		b.mass = s * 3.0
		b.collision_layer = 0
		b.collision_mask = 1
		b.continuous_cd = true
		b.contact_monitor = true
		b.max_contacts_reported = 1
		var pm := PhysicsMaterial.new()
		pm.bounce = 0.05
		pm.friction = 0.95
		b.physics_material_override = pm
		b.linear_damp = 0.4
		b.angular_damp = 1.5
		var cs := CollisionShape3D.new()
		var sh := SphereShape3D.new()
		sh.radius = s * 0.45
		cs.shape = sh
		b.add_child(cs)
		var mi := MeshInstance3D.new()
		mi.mesh = _gib_meshes[mesh_i]
		mi.material_override = _gib_mats[mat_i]
		match mesh_i:
			3:
				mi.scale = Vector3(s * 1.2, s * 0.95, s * 1.15)
			4:
				mi.scale = Vector3(s * 1.5, s * 1.1, s * 1.5)
			5:
				mi.scale = Vector3(s * 0.9, s * 1.2, s * 0.9)
			_:
				mi.scale = Vector3(s, s * _rng.randf_range(0.6, 1.2), s * _rng.randf_range(0.7, 1.3)) * (0.7 if mat_i == 2 else 1.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		b.add_child(mi)
		b.set_meta("organ", organ)
		b.set_meta("gib_size", s)
		add_child(b)
		b.global_position = pos + Vector3(_rng.randf_range(-0.05, 0.05), _rng.randf_range(-0.05, 0.05), _rng.randf_range(-0.05, 0.05))
		var d := (dir.normalized() + Vector3(_rng.randf_range(-0.7, 0.7), _rng.randf_range(0.1, 0.9), _rng.randf_range(-0.7, 0.7))).normalized()
		b.linear_velocity = d * speed * _rng.randf_range(0.5, 1.4)
		b.angular_velocity = Vector3(_rng.randf_range(-15, 15), _rng.randf_range(-15, 15), _rng.randf_range(-15, 15))
		b.body_entered.connect(_gib_hit.bind(b))
		_gibs.append({"body": b, "t": 0.0, "bleed": 0.0, "last": b.global_position, "smear": 0.0,
			"bleed_t": 1.5 + extra_bleed, "organ": organ})

func _gib_hit(_other: Node, b: RigidBody3D) -> void:
	if not is_instance_valid(b):
		return
	if b.linear_velocity.length() > 1.2:
		var world := get_world_3d()
		var q := PhysicsRayQueryParameters3D.create(b.global_position + Vector3.UP * 0.1, b.global_position + Vector3.DOWN * 0.4, 1)
		var hit := world.direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var organ := bool(b.get_meta("organ", false))
			var gs := float(b.get_meta("gib_size", 0.05))
			add_splat(hit.position, hit.normal, _rng.randi_range(0, 1), Vector2.ONE * _rng.randf_range(0.06, 0.14) * (1.3 if organ else 1.0))
			if organ or _rng.randf() < 0.25 + 0.07 * float(clampi(level, 0, 3)):
				for _k in (3 if organ else 1):
					var a := _rng.randf() * TAU
					var off := Vector3(cos(a), 0.0, sin(a)) * _rng.randf_range(0.04, 0.13)
					add_splat((hit.position as Vector3) + off, hit.normal, _rng.randi_range(0, 1), Vector2.ONE * gs * _rng.randf_range(0.7, 1.3))

func _step_gibs(dt: float) -> void:
	for g in _gibs:
		var b: RigidBody3D = g.body
		if not is_instance_valid(b):
			continue
		if b.freeze:
			continue
		g.t = float(g.t) + dt
		var organ := bool(g.get("organ", false))
		if float(g.t) < float(g.get("bleed_t", 1.4)) and b.linear_velocity.length() > 0.6:
			g.bleed = float(g.bleed) - dt
			if float(g.bleed) <= 0.0:
				g.bleed = 0.04 if organ else 0.06
				spray(b.global_position, -b.linear_velocity, 2 if organ else 1, 0.2, 35.0, 0.85)
		# sliding over the floor smears
		var p := b.global_position
		var moved := p.distance_to(g.last)
		g.smear = float(g.smear) + moved
		g.last = p
		if float(g.smear) > 0.065 and float(g.t) < 7.0 and b.linear_velocity.length() > 0.3 and b.linear_velocity.length() < 4.0:
			g.smear = 0.0
			var fy := _floor_y(p)
			if not is_nan(fy) and p.y - fy < 0.07:
				var v := b.linear_velocity
				smear(p, Vector3(v.x, 0.0, v.z), 0.04, 0.1, 0.75)
		if float(g.t) > 9.0 and b.sleeping == false and b.linear_velocity.length() < 0.05:
			b.freeze = true

# ================================================================ helpers

static func _tangent_basis(z: Vector3) -> Basis:
	var up := Vector3.UP if absf(z.y) < 0.95 else Vector3.RIGHT
	var x := up.cross(z).normalized()
	var y := z.cross(x).normalized()
	return Basis(x, y, z)
