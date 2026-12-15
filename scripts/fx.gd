extends Node
## Autoload "FX": blood particles, blood pools, bullet holes, synthesized sounds.

signal slam(pos: Vector3, strength: float)

const MAX_POOLS := 180
const MAX_HOLES := 140

var _blood_mesh: SphereMesh
var _blood_tex: ImageTexture
var _pool_mat: StandardMaterial3D
var _hole_mesh: QuadMesh
var _hole_mat: StandardMaterial3D
var _dust_mesh: QuadMesh
var _dust_mat: StandardMaterial3D
var _pools: Array[Node3D] = []
var _holes: Array[Node3D] = []
var _sounds: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _slowmo_tween: Tween

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	_build_resources()

func _build_resources() -> void:
	var drop_mat := StandardMaterial3D.new()
	drop_mat.albedo_color = Color(0.42, 0.012, 0.018)
	drop_mat.roughness = 0.25
	drop_mat.metallic_specular = 0.7
	drop_mat.emission_enabled = true
	drop_mat.emission = Color(0.12, 0.0, 0.004)
	drop_mat.emission_energy_multiplier = 0.6
	_blood_mesh = SphereMesh.new()
	_blood_mesh.radius = 0.017
	_blood_mesh.height = 0.04
	_blood_mesh.radial_segments = 6
	_blood_mesh.rings = 3
	_blood_mesh.material = drop_mat

	_blood_tex = _make_blood_texture()
	_pool_mat = StandardMaterial3D.new()
	_pool_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_pool_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_pool_mat.albedo_texture = _blood_tex
	_pool_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_pool_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

	_hole_mesh = QuadMesh.new()
	_hole_mesh.size = Vector2(1, 1)
	_hole_mat = StandardMaterial3D.new()
	_hole_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hole_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_hole_mat.albedo_texture = _make_hole_texture()
	_hole_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_dust_mat = StandardMaterial3D.new()
	_dust_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dust_mat.albedo_color = Color(0.6, 0.6, 0.63, 0.4)
	_dust_mat.albedo_texture = _make_dust_texture()
	_dust_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_dust_mat.billboard_keep_scale = true
	_dust_mat.vertex_color_use_as_albedo = true
	_dust_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_dust_mat.proximity_fade_enabled = false
	_dust_mesh = QuadMesh.new()
	_dust_mesh.size = Vector2(0.3, 0.3)
	_dust_mesh.material = _dust_mat

	_sounds["shot"] = _make_shot_sound()
	_sounds["squelch"] = _make_squelch_sound()
	_sounds["thud"] = _make_thud_sound()

func _make_blood_texture() -> ImageTexture:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var blobs: Array = []
	for i in 24:
		blobs.append({
			"p": Vector2(_rng.randf_range(0.24, 0.76), _rng.randf_range(0.24, 0.76)) * float(size),
			"r": _rng.randf_range(size * 0.08, size * 0.2),
		})
	for i in 34:
		var ang := _rng.randf_range(0.0, TAU)
		var dist := _rng.randf_range(0.3, 0.47) * size
		blobs.append({
			"p": Vector2(size * 0.5, size * 0.5) + Vector2(cos(ang), sin(ang)) * dist,
			"r": _rng.randf_range(1.5, 4.5),
		})
	for y in size:
		for x in size:
			var v := 0.0
			for b in blobs:
				var d: float = Vector2(x, y).distance_to(b.p) / b.r
				if d < 1.0:
					v = maxf(v, 1.0 - d * d)
			var edge := 1.0 - Vector2(x - size * 0.5, y - size * 0.5).length() / (size * 0.5)
			v *= clampf(edge * 3.0, 0.0, 1.0)
			var a := clampf((v - 0.06) * 3.4, 0.0, 1.0)
			var shade := lerpf(0.5, 1.0, clampf(v * 2.0, 0.0, 1.0))
			img.set_pixel(x, y, Color(0.33 * shade, 0.010 * shade, 0.014 * shade, a * 0.94))
	return ImageTexture.create_from_image(img)

func _make_dust_texture() -> ImageTexture:
	var size := 32
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5).length() / (size * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)

func _make_hole_texture() -> ImageTexture:
	var size := 32
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5).length() / (size * 0.5)
			var a := clampf((0.55 - d) * 4.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.03, 0.03, 0.035, a))
	return ImageTexture.create_from_image(img)

func _make_shot_sound() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.3)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 1337
	var lp := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.32)
		var env := exp(-t * 20.0)
		var thump := sin(TAU * (95.0 - t * 260.0) * t) * exp(-t * 26.0)
		var s := (noise * 0.55 + lp * 0.5) * env + thump * 0.75
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_squelch_sound() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.16)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 991
	var lp := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.08)
		var env := exp(-t * 28.0) * (1.0 - exp(-t * 400.0))
		var wob := 0.7 + 0.3 * sin(TAU * 38.0 * t)
		var s := lp * env * 1.6 * wob
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 26000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_thud_sound() -> AudioStreamWAV:
	# heavy body-slam: low thump + soft noise slap
	var rate := 22050
	var n := int(rate * 0.34)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 4242
	var lp := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.06)
		var thump := sin(TAU * (82.0 - t * 110.0) * t) * exp(-t * 21.0)
		var slap := lp * exp(-t * 17.0) * 0.85 * (1.0 - exp(-t * 280.0))
		var s := thump * 0.95 + slap
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func play(sound: String, volume_db := 0.0, pitch := 1.0) -> void:
	if not _sounds.has(sound):
		return
	var pl := AudioStreamPlayer.new()
	pl.stream = _sounds[sound]
	pl.volume_db = volume_db
	pl.pitch_scale = pitch
	add_child(pl)
	pl.finished.connect(pl.queue_free)
	pl.play()

# ---------------------------------------------------------------- blood

func blood_burst(pos: Vector3, dir: Vector3, amount: int, speed := 1.0, spread := 38.0) -> void:
	if not is_inside_tree() or amount <= 0:
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = clampi(amount, 1, 90)
	p.lifetime = 0.75
	p.explosiveness = 0.93
	p.randomness = 0.45
	var d := dir
	if d.length() < 0.01:
		d = Vector3.UP
	p.direction = d.normalized()
	p.spread = spread
	p.initial_velocity_min = 1.8 * speed
	p.initial_velocity_max = 6.2 * speed
	p.gravity = Vector3(0.0, -11.0, 0.0)
	p.damping_min = 1.0
	p.damping_max = 3.5
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.7
	p.mesh = _blood_mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(1.4).timeout.connect(p.queue_free)

func blood_pool(pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var world := get_viewport().world_3d
	if world == null:
		return
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.35, pos + Vector3.DOWN * 3.0, 1)
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	_add_pool(hit.position, hit.normal)

func _add_pool(hit_pos: Vector3, normal: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _hole_mesh
	mi.material_override = _pool_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var size := _rng.randf_range(0.45, 1.1)
	mi.global_transform = Transform3D(_surface_basis(normal, _rng.randf_range(0.0, TAU)).scaled(Vector3(size, size, size)), hit_pos + normal * 0.008)
	_pools.append(mi)
	if _pools.size() > MAX_POOLS:
		var old: Node3D = _pools.pop_front()
		if is_instance_valid(old):
			old.queue_free()

static func _surface_basis(normal: Vector3, angle: float) -> Basis:
	var up := Vector3.UP if absf(normal.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
	var x_axis := up.cross(normal).normalized()
	var y_axis := normal.cross(x_axis).normalized()
	var b := Basis(x_axis, y_axis, normal)
	return Basis(normal, angle) * b

# ---------------------------------------------------------------- feel

func slowmo(scale := 0.3, recover_time := 0.5) -> void:
	if not is_inside_tree():
		return
	if _slowmo_tween != null and _slowmo_tween.is_valid():
		_slowmo_tween.kill()
	Engine.time_scale = scale
	_slowmo_tween = create_tween()
	_slowmo_tween.set_ignore_time_scale(true)
	_slowmo_tween.tween_property(Engine, "time_scale", 1.0, recover_time).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)

func dust_burst(pos: Vector3, normal: Vector3, amount := 10, speed := 1.4) -> void:
	if not is_inside_tree():
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = clampi(amount, 1, 36)
	p.lifetime = 0.55
	p.explosiveness = 0.9
	p.direction = normal if normal.length() > 0.01 else Vector3.UP
	p.spread = 75.0
	p.initial_velocity_min = 0.4 * speed
	p.initial_velocity_max = 1.7 * speed
	p.gravity = Vector3(0, 0.2, 0)
	p.damping_min = 1.6
	p.damping_max = 3.2
	p.scale_amount_min = 0.9
	p.scale_amount_max = 2.2
	p.mesh = _dust_mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.global_position = pos + (normal if normal.length() > 0.01 else Vector3.UP) * 0.05
	p.emitting = true
	get_tree().create_timer(1.3).timeout.connect(p.queue_free)

# ---------------------------------------------------------------- impacts

func wall_hit(pos: Vector3, normal: Vector3) -> void:
	if not is_inside_tree():
		return
	# bullet hole
	var mi := MeshInstance3D.new()
	mi.mesh = _hole_mesh
	mi.material_override = _hole_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var s := _rng.randf_range(0.05, 0.075)
	mi.global_transform = Transform3D(_surface_basis(normal, _rng.randf_range(0.0, TAU)).scaled(Vector3(s, s, s)), pos + normal * 0.006)
	_holes.append(mi)
	if _holes.size() > MAX_HOLES:
		var old: Node3D = _holes.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	# dust puff
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = 8
	p.lifetime = 0.35
	p.explosiveness = 0.95
	p.direction = normal
	p.spread = 35.0
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 2.6
	p.gravity = Vector3(0, -2.0, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.4
	p.mesh = _dust_mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.global_position = pos + normal * 0.02
	p.emitting = true
	get_tree().create_timer(0.8).timeout.connect(p.queue_free)
