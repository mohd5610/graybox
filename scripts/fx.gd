extends Node
## Autoload "FX": blood particles, blood pools, bullet holes, synthesized sounds.

signal slam(pos: Vector3, strength: float)
signal slowmo_started(scale: float, recover_time: float)

const MAX_POOLS := 420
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

## Core pause contract: modes freeze effects through this, never by touching
## process_mode directly.
func set_paused(on: bool) -> void:
	process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_ALWAYS

## Free a one-shot effect node once the service is actually running again.
## The cleanup timer itself already pauses with the tree (process_always=false);
## this also covers a service-only pause (War pause does not pause the tree) so
## a transient never vanishes behind a frozen frame.
func _free_when_running(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if process_mode == Node.PROCESS_MODE_DISABLED or (is_inside_tree() and get_tree().paused):
		if is_inside_tree():
			get_tree().create_timer(0.2, false).timeout.connect(_free_when_running.bind(node))
		return
	node.queue_free()

## Remove persistent world effects (blood pools, bullet holes) on a mode switch.
func clear_all() -> void:
	for p in _pools:
		if is_instance_valid(p):
			p.queue_free()
	_pools.clear()
	for h in _holes:
		if is_instance_valid(h):
			h.queue_free()
	_holes.clear()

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
	_sounds["impact"] = _make_impact_sound()
	_sounds["ricochet"] = _make_ricochet_sound()
	_sounds["crack"] = _make_crack_sound()
	_sounds["grunt"] = _make_grunt_sound()
	_sounds["step"] = _make_step_sound()
	_sounds["glass"] = _make_glass_sound()
	_sounds["ambience"] = _make_ambience_sound()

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


func _make_impact_sound() -> AudioStreamWAV:
	# a round biting concrete: dry tick, then a little grit and a dull knock
	var rate := 22050
	var n := int(rate * 0.13)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 7311
	var lp := 0.0
	var hp_prev := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.5)
		var hp := lp - hp_prev
		hp_prev = lp
		var tick := hp * exp(-t * 190.0)
		var grit := lp * exp(-t * 44.0) * 0.35
		var knock := sin(TAU * (140.0 - t * 300.0) * t) * exp(-t * 55.0) * 0.5
		var s := tick * 0.9 + grit + knock
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_ricochet_sound() -> AudioStreamWAV:
	# the classic falling whine of a round skipping off stone
	var rate := 22050
	var n := int(rate * 0.36)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 5150
	var phase := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var f: float = lerpf(2600.0, 620.0, clampf(t / 0.3, 0.0, 1.0))
		phase += TAU * f / float(rate)
		var wave := sin(phase) + 0.35 * sin(phase * 2.02)
		var env := exp(-t * 7.5) * (1.0 - exp(-t * 900.0))
		var noise := r.randf_range(-1.0, 1.0) * 0.18 * exp(-t * 26.0)
		var s := wave * env * 0.32 + noise
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 26000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_crack_sound() -> AudioStreamWAV:
	# the supersonic snap of a round passing close: almost all transient
	var rate := 22050
	var n := int(rate * 0.09)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 3117
	var lp := 0.0
	var hp_prev := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.62)
		var hp := lp - hp_prev
		hp_prev = lp
		lp2 = lerpf(lp2, hp, 0.1)
		var env := exp(-t * 150.0)
		var thump := sin(TAU * (170.0 - t * 900.0) * t) * exp(-t * 70.0) * 0.55
		var s := hp * env * 1.5 + lp2 * exp(-t * 40.0) * 0.5 + thump
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 31000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_glass_sound() -> AudioStreamWAV:
	# a sharp pane shatter: noise burst plus a scatter of bright high partials
	var rate := 22050
	var n := int(rate * 0.55)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 6621
	var hp_prev := 0.0
	var lp := 0.0
	var freqs := [2380.0, 3120.0, 4210.0, 5340.0, 6790.0]
	var starts := [0.0, 0.015, 0.035, 0.06, 0.09]
	var gains := [0.5, 0.4, 0.32, 0.25, 0.18]
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.55)
		var hp := lp - hp_prev
		hp_prev = lp
		var s := hp * exp(-t * 42.0) * 1.3
		for k in freqs.size():
			var start_t: float = starts[k]
			var dt: float = t - start_t
			if dt > 0.0:
				s += sin(TAU * freqs[k] * dt) * exp(-dt * 14.0) * gains[k] * 0.35
				s += sin(TAU * freqs[k] * 1.47 * dt) * exp(-dt * 22.0) * gains[k] * 0.16
		s += sin(TAU * 190.0 * t) * exp(-t * 32.0) * 0.22
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 26000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_grunt_sound() -> AudioStreamWAV:
	# a short voiced exhale with a formant, the sound a body makes going down
	var rate := 22050
	var n := int(rate * 0.42)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 8123
	var ph1 := 0.0
	var ph2 := 0.0
	var lp := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var f0: float = lerpf(172.0, 96.0, clampf(t / 0.36, 0.0, 1.0))
		ph1 += TAU * f0 / float(rate)
		ph2 += TAU * f0 * 2.4 / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.16)
		var voice := sin(ph1) * 0.62 + sin(ph2) * 0.22 * (0.6 + 0.4 * sin(TAU * 5.0 * t))
		var breath := lp * 0.45
		var env := sin(PI * clampf(t / 0.42, 0.0, 1.0)) * (1.0 - exp(-t * 90.0))
		var s := (voice * 0.75 + breath) * env * 0.9
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 27000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_step_sound() -> AudioStreamWAV:
	# boot on packed dirt and grit
	var rate := 22050
	var n := int(rate * 0.11)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 9182
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.28)
		lp2 = lerpf(lp2, lp, 0.06)
		var env := exp(-t * 46.0) * (1.0 - exp(-t * 600.0))
		var scuff := lp * 0.5 + lp2 * 0.9
		var s := scuff * env * 1.4
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 22000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_ambience_sound() -> AudioStreamWAV:
	# four seconds of distant war: a low wind bed with slow swells and the
	# occasional far-off rumble, looped so the battlefield never goes silent
	var rate := 16000
	var n := int(rate * 4.0)
	var data := PackedByteArray()
	data.resize(n * 2)
	var r := RandomNumberGenerator.new()
	r.seed = 2024
	var lp := 0.0
	var lp2 := 0.0

	for i in n:
		var t := float(i) / float(rate)
		var noise := r.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.02)
		lp2 = lerpf(lp2, lp, 0.05)
		var swell := 0.6 + 0.4 * sin(TAU * t / 4.0)
		var wind := lp2 * swell
		# two rumbles per loop, each a soft low thud far away
		var thump := 0.0
		for k in [1.1, 2.9]:
			var dt2: float = t - k
			if dt2 > 0.0 and dt2 < 0.6:
				thump += sin(TAU * (46.0 - dt2 * 30.0) * dt2) * exp(-dt2 * 7.0) * 0.5
		var s := wind * 0.85 + thump
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 18000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	st.loop_begin = 0
	st.loop_end = n
	return st

## Play a sound in the world so the stereo field and distance come from where it
## happened. Falls back to the flat player if there is no 3D parent to hang it on.
func play_at(parent: Node, sound: String, pos: Vector3, volume_db := 0.0, pitch := 1.0, max_dist := 70.0) -> void:
	if not _sounds.has(sound):
		return
	if not (parent is Node3D) or not parent.is_inside_tree():
		play(sound, volume_db, pitch)
		return
	var pl := AudioStreamPlayer3D.new()
	pl.stream = _sounds[sound]
	pl.volume_db = volume_db
	pl.pitch_scale = pitch
	pl.max_distance = max_dist
	pl.unit_size = 9.0
	pl.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	pl.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	(parent as Node3D).add_child(pl)
	pl.global_position = pos
	pl.finished.connect(pl.queue_free)
	pl.play()

## A looped bed for the battle, returned so the caller can stop it.
func make_ambience(parent: Node, volume_db := -16.0) -> AudioStreamPlayer:
	if not _sounds.has("ambience"):
		return null
	var pl := AudioStreamPlayer.new()
	pl.stream = _sounds["ambience"]
	pl.volume_db = volume_db
	parent.add_child(pl)
	pl.play()
	return pl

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
	get_tree().create_timer(1.4, false).timeout.connect(_free_when_running.bind(p))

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

## A drop / small puddle of blood on the floor under `pos` (size in m).
func blood_drip(pos: Vector3, size := 0.12) -> void:
	if not is_inside_tree():
		return
	var world := get_viewport().world_3d
	if world == null:
		return
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.05, pos + Vector3.DOWN * 3.0, 1)
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	_add_pool(hit.position, hit.normal, size)

func _add_pool(hit_pos: Vector3, normal: Vector3, fixed_size := -1.0) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _hole_mesh
	mi.material_override = _pool_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var size := _rng.randf_range(0.45, 1.1) if fixed_size <= 0.0 else fixed_size * _rng.randf_range(0.85, 1.15)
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

# ---------------------------------------------------------------- explosions

## Grenade going off: flash, fireball, smoke and dust, a scorch on the floor,
## a deep bang and a screen shake (FX.slam).
func explosion(pos: Vector3, radius := 6.0) -> void:
	if not is_inside_tree():
		return
	# light flash
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.72, 0.4)
	l.light_energy = 14.0
	l.omni_range = radius * 2.2
	l.shadow_enabled = false
	add_child(l)
	l.global_position = pos + Vector3.UP * 0.4
	var tw := create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_callback(l.queue_free)
	# fireball: a quick expanding, fading sphere
	var fb := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	sm.radial_segments = 16
	sm.rings = 8
	fb.mesh = sm
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.albedo_color = Color(1.0, 0.62, 0.25, 0.9)
	fm.cull_mode = BaseMaterial3D.CULL_DISABLED
	fb.material_override = fm
	fb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(fb)
	fb.global_position = pos + Vector3.UP * 0.25
	fb.scale = Vector3.ONE * 0.3
	var tw2 := create_tween().set_parallel(true)
	tw2.tween_property(fb, "scale", Vector3.ONE * 2.6, 0.28).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw2.tween_property(fm, "albedo_color", Color(0.35, 0.3, 0.28, 0.0), 0.32)
	tw2.chain().tween_callback(fb.queue_free)
	# smoke and dust
	var sp := CPUParticles3D.new()
	sp.one_shot = true
	sp.emitting = false
	sp.amount = 40
	sp.lifetime = 2.4
	sp.explosiveness = 0.95
	sp.direction = Vector3.UP
	sp.spread = 80.0
	sp.initial_velocity_min = 1.5
	sp.initial_velocity_max = 6.5
	sp.gravity = Vector3(0, 0.6, 0)
	sp.damping_min = 2.5
	sp.damping_max = 4.0
	sp.scale_amount_min = 3.0
	sp.scale_amount_max = 7.0
	sp.mesh = _dust_mesh
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sp)
	sp.global_position = pos + Vector3.UP * 0.2
	sp.emitting = true
	get_tree().create_timer(3.0, false).timeout.connect(_free_when_running.bind(sp))
	dust_burst(pos, Vector3.UP, 36, 4.5)
	# scorch mark
	var world := get_viewport().world_3d
	if world != null:
		var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.4, pos + Vector3.DOWN * 2.0, 1)
		var hit := world.direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var mi := MeshInstance3D.new()
			mi.mesh = _hole_mesh
			var scm := StandardMaterial3D.new()
			scm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			scm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			scm.albedo_texture = _dust_tex_ref()
			scm.albedo_color = Color(0.03, 0.03, 0.03, 0.85)
			mi.material_override = scm
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			var sz := 2.6
			mi.global_transform = Transform3D(_surface_basis(hit.normal, _rng.randf_range(0.0, TAU)).scaled(Vector3(sz, sz, sz)), hit.position + hit.normal * 0.006)
			_pools.append(mi)
			while _pools.size() > MAX_POOLS:
				var old: Node3D = _pools.pop_front()
				if is_instance_valid(old):
					old.queue_free()
	play("shot", 8.0, 0.38)
	play("thud", 4.0, 0.42)
	play("shot", 2.0, 0.27)
	slam.emit(pos, 1.0)

func _dust_tex_ref() -> Texture2D:
	var m = _dust_mesh.material
	if m is StandardMaterial3D and (m as StandardMaterial3D).albedo_texture != null:
		return (m as StandardMaterial3D).albedo_texture
	return _blood_tex

# ---------------------------------------------------------------- feel

func slowmo(scale := 0.3, recover_time := 0.5, hold := 0.0) -> void:
	if not is_inside_tree():
		return
	if _slowmo_tween != null and _slowmo_tween.is_valid():
		_slowmo_tween.kill()
	Engine.time_scale = scale
	slowmo_started.emit(scale, recover_time)
	_slowmo_tween = create_tween()
	_slowmo_tween.set_ignore_time_scale(true)
	if hold > 0.0:
		_slowmo_tween.tween_interval(hold)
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
	get_tree().create_timer(1.3, false).timeout.connect(_free_when_running.bind(p))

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
	get_tree().create_timer(0.8, false).timeout.connect(_free_when_running.bind(p))
