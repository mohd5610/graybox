extends CharacterBody3D

const AIBrain := preload("res://scripts/dummy_ai.gd")
## First-person controller with an AKM rifle viewmodel.

signal hit_person

const AKM_SCENE := preload("res://assets/akm/akm.fbx")
const AKM_SCALE := 0.72

const SPEED := 5.2
const SPRINT_SPEED := 8.0
const ACCEL := 42.0
const JUMP_VELOCITY := 5.4
const GRAVITY := 19.0
const MOUSE_SENS := 0.0022
const FIRE_RATE := 0.105
const MAG_SIZE := 30
const RELOAD_TIME := 1.5
const DAMAGE := 30.0
const RANGE := 250.0
const BULLET_MASK := 1 | 2
# shotgun: 12-gauge buckshot, 9 pellets
const SG_PELLETS := 9
const SG_DAMAGE := 14.0
const SG_SPREAD := 3.5          # degrees
const SG_MAG := 6
const SG_PUMP := 0.82           # s between shots (pump)
const SG_RELOAD := 2.4
const SG_IMPULSE := 0.6         # push of one pellet relative to a rifle round
# grenade
const GRENADE_FUSE := 2.5
const GRENADE_RADIUS := 6.0
const GRENADE_THROW := 13.0
const GRENADE_CD := 1.1
const WEAPONS := ["RIFLE", "SHOTGUN", "GRENADE"]
const GUN_BASE := Vector3(0.24, -0.24, -0.42)
const FLY_MIN := 2.0
const FLY_MAX := 40.0
const FLY_BOUNDS_XZ := 21.4
const FLY_BOUNDS_Y_MIN := 0.3
const FLY_BOUNDS_Y_MAX := 9.5

var camera: Camera3D
var flying := false
var fly_speed := 10.0
var shake := 0.0
var gun_root: Node3D
var ammo := MAG_SIZE
var reloading := false
var fire_cd := 0.0
var reload_t := 0.0
var flash_t := 0.0
var spread := 0.0
var aim_spread_scale := 1.0
var kick := 0.0
var kick_pitch := 0.0
var pitch := 0.0
var _muzzle_light: OmniLight3D
var _muzzle_flash: MeshInstance3D
var _muzzle_marker: Node3D
var _akm_mats: Dictionary = {}
var weapon := 0                  # 0 rifle, 1 shotgun, 2 grenade
var mag_size := MAG_SIZE
var _ammo := {0: MAG_SIZE, 1: SG_MAG}
var _models: Array = []          # view models per weapon
var _pump: Node3D
var _pump_t := 0.0
var _switch_t := 0.0
var _held_grenade: Node3D
var sight_offset := Vector3(-0.235, 0.14208, 0.24)   # gun_ads uses this
const SIGHTS := [Vector3(-0.235, 0.14208, 0.24), Vector3(-0.24, 0.166, 0.27), Vector3.ZERO]
const MUZZLES := [Vector3(-0.005, 0.0612, -0.3731), Vector3(0.0, 0.062, -0.66), Vector3(0.0, 0.0, -0.1)]

func _ready() -> void:
	collision_layer = 4
	collision_mask = 1
	floor_max_angle = deg_to_rad(46.0)
	_register_actions()

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.8
	col.shape = cap
	col.position = Vector3(0, 0.9, 0)
	add_child(col)

	camera = Camera3D.new()
	camera.fov = 82.0
	camera.near = 0.05
	camera.far = 400.0
	camera.position = Vector3(0, 1.62, 0)
	add_child(camera)

	_build_gun()
	_build_shotgun()
	_build_grenade_model()
	add_child(preload("res://scripts/gun_ads.gd").new())
	weapon = -1
	select_weapon(0)

func _register_actions() -> void:
	_keys("move_forward", [KEY_W])
	_keys("move_back", [KEY_S])
	_keys("move_left", [KEY_A])
	_keys("move_right", [KEY_D])
	_keys("jump", [KEY_SPACE])
	_keys("sprint", [KEY_SHIFT])
	_keys("reload", [KEY_R])
	_keys("fly", [KEY_V])
	_keys("fly_down", [KEY_CTRL])
	if not InputMap.has_action("fire"):
		InputMap.add_action("fire", 0.2)
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		InputMap.action_add_event("fire", mb)

func _keys(action: String, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)

func _build_gun() -> void:
	gun_root = Node3D.new()
	gun_root.position = GUN_BASE
	gun_root.rotation_degrees = Vector3(0, -1.5, 0)
	camera.add_child(gun_root)

	# AKM model: every mesh surface is named after its texture set.
	var akm: Node3D = AKM_SCENE.instantiate()
	_models.append(akm)
	akm.scale = Vector3.ONE * AKM_SCALE
	akm.rotation_degrees = Vector3(0, 180, 0)  # model muzzle points +Z; Godot forward is -Z
	akm.position = Vector3(-0.005, 0.0, -0.12)
	gun_root.add_child(akm)
	for c in akm.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh:
			var mi := c as MeshInstance3D
			var src_mat := mi.mesh.surface_get_material(0)
			if src_mat and src_mat.resource_name != "":
				mi.material_override = _akm_material(src_mat.resource_name)

	# muzzle flash quad (billboard)
	_muzzle_flash = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.26, 0.26)
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	fm.albedo_texture = _make_flash_texture()
	fm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_muzzle_flash.mesh = qm
	_muzzle_flash.material_override = fm
	# AKM muzzle brake tip in gun_root space: model (0, 0.085, 0.351) rotated 180°,
	# scaled 0.72 and offset by (-0.005, 0, -0.12).
	_muzzle_flash.position = Vector3(-0.005, 0.061, -0.40)
	_muzzle_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle_flash.rotation_degrees = Vector3(0, 0, 45)
	_muzzle_flash.visible = false
	gun_root.add_child(_muzzle_flash)

	_muzzle_light = OmniLight3D.new()
	_muzzle_light.light_color = Color(1.0, 0.78, 0.45)
	_muzzle_light.light_energy = 3.0
	_muzzle_light.omni_range = 8.0
	_muzzle_light.position = Vector3(-0.005, 0.061, -0.46)
	_muzzle_light.visible = false
	gun_root.add_child(_muzzle_light)

	# Bullet origin marker at the AKM muzzle brake tip (model (0, 0.085, 0.3515)
	# rotated 180°, scaled 0.72, offset (-0.005, 0, -0.12) inside gun_root).
	_muzzle_marker = Node3D.new()
	_muzzle_marker.name = "Muzzle"
	_muzzle_marker.position = Vector3(-0.005, 0.0612, -0.3731)
	gun_root.add_child(_muzzle_marker)

func _mat(c: Color, rough := 0.6, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot
	parent.add_child(mi)
	return mi

func _cyl(r: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	c.radial_segments = 14
	return c

func _box(sz: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = sz
	return b

## Pump-action 12 gauge, built from primitives (muzzle toward -Z).
func _build_shotgun() -> void:
	var sg := Node3D.new()
	gun_root.add_child(sg)
	_models.append(sg)
	var steel := _mat(Color(0.12, 0.12, 0.13), 0.38, 0.85)
	var wood := _mat(Color(0.33, 0.2, 0.11), 0.7)
	var dark := _mat(Color(0.07, 0.07, 0.075), 0.5, 0.6)
	# receiver
	_part(sg, _box(Vector3(0.05, 0.075, 0.2)), steel, Vector3(0, 0.035, -0.02))
	# barrel + magazine tube
	_part(sg, _cyl(0.0125, 0.52), steel, Vector3(0, 0.062, -0.38), Vector3(90, 0, 0))
	_part(sg, _cyl(0.011, 0.42), dark, Vector3(0, 0.03, -0.33), Vector3(90, 0, 0))
	_part(sg, _cyl(0.0135, 0.02), dark, Vector3(0, 0.03, -0.545), Vector3(90, 0, 0))
	# front bead
	var bead := SphereMesh.new()
	bead.radius = 0.004
	bead.height = 0.008
	_part(sg, bead, _mat(Color(0.9, 0.85, 0.7), 0.3, 0.2), Vector3(0, 0.077, -0.63))
	# pump (slides on the tube)
	_pump = Node3D.new()
	sg.add_child(_pump)
	_pump.position = Vector3(0, 0.03, -0.3)
	_part(_pump, _cyl(0.021, 0.15), wood, Vector3.ZERO, Vector3(90, 0, 0))
	for i in 5:
		_part(_pump, _box(Vector3(0.044, 0.004, 0.006)), dark, Vector3(0, -0.019, -0.055 + i * 0.027))
	# trigger guard / grip and stock
	_part(sg, _box(Vector3(0.012, 0.035, 0.06)), dark, Vector3(0, -0.015, 0.03))
	_part(sg, _box(Vector3(0.04, 0.095, 0.06)), wood, Vector3(0, -0.035, 0.1), Vector3(-28, 0, 0))
	_part(sg, _box(Vector3(0.042, 0.07, 0.26)), wood, Vector3(0, -0.015, 0.22), Vector3(8, 0, 0))
	_part(sg, _box(Vector3(0.044, 0.105, 0.02)), dark, Vector3(0, -0.035, 0.35), Vector3(8, 0, 0))

## A frag grenade held in the hand.
func _build_grenade_model() -> void:
	var g := Node3D.new()
	gun_root.add_child(g)
	_models.append(g)
	_held_grenade = _grenade_mesh()
	g.add_child(_held_grenade)
	_held_grenade.position = Vector3(0.0, 0.0, -0.1)

func _grenade_mesh() -> Node3D:
	var root := Node3D.new()
	var body := SphereMesh.new()
	body.radius = 0.034
	body.height = 0.078
	_part(root, body, _mat(Color(0.22, 0.26, 0.16), 0.75), Vector3.ZERO)
	_part(root, _cyl(0.012, 0.026), _mat(Color(0.3, 0.3, 0.3), 0.45, 0.8), Vector3(0, 0.043, 0))
	_part(root, _box(Vector3(0.01, 0.06, 0.004)), _mat(Color(0.34, 0.34, 0.34), 0.45, 0.8), Vector3(0.016, 0.03, 0), Vector3(0, 0, -14))
	var ring := TorusMesh.new()
	ring.inner_radius = 0.008
	ring.outer_radius = 0.011
	_part(root, ring, _mat(Color(0.6, 0.6, 0.6), 0.3, 0.9), Vector3(-0.016, 0.052, 0), Vector3(0, 0, 90))
	return root

func select_weapon(i: int) -> void:
	if i == weapon and _models[i].visible:
		return
	if weapon != 2:
		_ammo[weapon] = ammo
	weapon = i
	for k in _models.size():
		_models[k].visible = k == i
	mag_size = MAG_SIZE if i == 0 else (SG_MAG if i == 1 else 1)
	ammo = int(_ammo.get(i, 1))
	reloading = false
	fire_cd = maxf(fire_cd, 0.3)
	_switch_t = 0.32
	sight_offset = SIGHTS[i]
	_muzzle_marker.position = MUZZLES[i]
	_muzzle_flash.position = MUZZLES[i] + Vector3(0, 0, -0.03)
	_muzzle_light.position = MUZZLES[i] + Vector3(0, 0, -0.09)

func _akm_material(set_name: String) -> StandardMaterial3D:
	if _akm_mats.has(set_name):
		return _akm_mats[set_name]
	var base := "res://assets/akm/textures/%s_" % set_name
	var mat := StandardMaterial3D.new()
	mat.resource_name = set_name
	mat.albedo_texture = load(base + "BaseColor.png")
	mat.metallic = 1.0
	mat.metallic_texture = load(base + "Metallic.png")
	mat.roughness = 1.0
	mat.roughness_texture = load(base + "Roughness.png")
	var normal_path := base + "Normal.png"
	if ResourceLoader.exists(normal_path):
		mat.normal_enabled = true
		mat.normal_texture = load(normal_path)
	var ao_path := base + "AO.png"
	if ResourceLoader.exists(ao_path):
		mat.ao_enabled = true
		mat.ao_texture = load(ao_path)
	_akm_mats[set_name] = mat
	return mat

func _make_flash_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var p := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5) / (size * 0.5)
			var r := p.length()
			var star := maxf(0.0, 1.0 - absf(p.x) * 7.0) * maxf(0.0, 1.0 - r) + maxf(0.0, 1.0 - absf(p.y) * 7.0) * maxf(0.0, 1.0 - r)
			var core := clampf(1.0 - r * 1.6, 0.0, 1.0)
			var a := clampf(core * 1.2 + star * 0.9, 0.0, 1.0)
			var col := Color(1.0, lerpf(0.75, 0.97, core), lerpf(0.35, 0.8, core), a)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm: InputEventMouseMotion = event
		rotation.y -= mm.relative.x * MOUSE_SENS
		pitch = clampf(pitch - mm.relative.y * MOUSE_SENS, -1.5, 1.5)
	elif event.is_action_pressed("reload"):
		_start_reload()
	elif event is InputEventKey and event.pressed and not event.echo and event.physical_keycode in [KEY_1, KEY_2, KEY_3]:
		select_weapon([KEY_1, KEY_2, KEY_3].find(event.physical_keycode))
	elif event.is_action_pressed("fly"):
		set_flying(not flying)
	elif event is InputEventMouseButton and event.pressed and flying:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			fly_speed = clampf(fly_speed * 1.15, FLY_MIN, FLY_MAX)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			fly_speed = clampf(fly_speed / 1.15, FLY_MIN, FLY_MAX)

func set_flying(on: bool) -> void:
	flying = on
	velocity = Vector3.ZERO

func add_shake(amount: float) -> void:
	shake = clampf(shake + amount, 0.0, 1.0)

func _process(delta: float) -> void:
	fire_cd = maxf(0.0, fire_cd - delta)
	spread = maxf(0.0, spread - delta * 3.0)
	kick = lerpf(kick, 0.0, clampf(delta * 13.0, 0.0, 1.0))
	kick_pitch = lerpf(kick_pitch, 0.0, clampf(delta * 9.0, 0.0, 1.0))
	shake = maxf(0.0, shake - delta * 2.4)
	if camera:
		var sh := Vector3.ZERO
		if shake > 0.001:
			var tt := Time.get_ticks_msec() * 0.001
			sh = Vector3(sin(tt * 83.0) * shake * 0.035, 0.0, sin(tt * 67.0 + 1.3) * shake * 0.042)
		camera.rotation = Vector3(clampf(pitch + kick_pitch, -1.52, 1.52) + sh.x, 0.0, sh.z)
	_switch_t = maxf(0.0, _switch_t - delta)
	if gun_root:
		var sw := sin(clampf(_switch_t / 0.32, 0.0, 1.0) * PI * 0.5)
		var kz := 0.05 if weapon == 0 else 0.09
		gun_root.position = GUN_BASE + Vector3(0, kick * 0.010 - sw * 0.22, kick * kz)
		gun_root.rotation.x = -kick * (0.06 if weapon == 0 else 0.16) - sw * 0.6
	if _pump != null:
		# rack the pump: back and forward again after the shot
		_pump_t = maxf(0.0, _pump_t - delta)
		var u := clampf(1.0 - (_pump_t - 0.12) / 0.45, 0.0, 1.0) if _pump_t > 0.12 else 1.0
		var back := sin(u * PI) if _pump_t > 0.0 else 0.0
		_pump.position.z = -0.3 + back * 0.085
	if flash_t > 0.0:
		flash_t -= delta
		if flash_t <= 0.0:
			_muzzle_flash.visible = false
			_muzzle_light.visible = false
	if reloading:
		reload_t -= delta
		if reload_t <= 0.0:
			reloading = false
			ammo = mag_size

func _physics_process(delta: float) -> void:
	if flying:
		var finput := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		var cbasis := camera.global_transform.basis
		var fmove := cbasis * Vector3(finput.x, 0.0, finput.y)
		if Input.is_action_pressed("jump"):
			fmove += Vector3.UP
		if Input.is_action_pressed("fly_down"):
			fmove -= Vector3.UP
		var fspd := fly_speed * (2.5 if Input.is_action_pressed("sprint") else 1.0)
		velocity = fmove.normalized() * fspd if fmove.length() > 0.01 else Vector3.ZERO
		var p := global_position + velocity * delta
		p.x = clampf(p.x, -FLY_BOUNDS_XZ, FLY_BOUNDS_XZ)
		p.z = clampf(p.z, -FLY_BOUNDS_XZ, FLY_BOUNDS_XZ)
		p.y = clampf(p.y, FLY_BOUNDS_Y_MIN, FLY_BOUNDS_Y_MAX)
		global_position = p
		if Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_try_fire()
		return

	if is_on_floor():
		if velocity.y < 0.0:
			velocity.y = 0.0
		if Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_VELOCITY
	else:
		velocity.y -= GRAVITY * delta

	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var dir := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized()
	var target_speed := SPRINT_SPEED if Input.is_action_pressed("sprint") and input.y < 0.0 else SPEED
	velocity.x = move_toward(velocity.x, dir.x * target_speed, ACCEL * delta)
	velocity.z = move_toward(velocity.z, dir.z * target_speed, ACCEL * delta)
	move_and_slide()

	if Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_fire()

func _start_reload() -> void:
	if reloading or ammo == mag_size or weapon == 2:
		return
	reloading = true
	reload_t = RELOAD_TIME if weapon == 0 else SG_RELOAD

func _try_fire() -> void:
	if reloading or fire_cd > 0.0 or _switch_t > 0.05:
		return
	if weapon == 2:
		_throw_grenade()
		return
	if weapon == 1:
		_fire_shotgun()
		return
	if ammo <= 0:
		_start_reload()
		return
	ammo -= 1
	fire_cd = FIRE_RATE
	_kick_shot()
	FX.play("shot", -4.0, randf_range(0.94, 1.06))

	var cam_basis := camera.global_transform.basis
	var cam_origin := camera.global_position
	var cam_dir := -cam_basis.z
	var s := deg_to_rad((0.25 + spread) * aim_spread_scale)
	cam_dir = (cam_dir + cam_basis.x * randf_range(-s, s) + cam_basis.y * randf_range(-s, s)).normalized()

	var space := get_world_3d().direct_space_state
	# 1) Camera-centre ray: exactly where the crosshair lands.
	var cam_q := PhysicsRayQueryParameters3D.create(cam_origin, cam_origin + cam_dir * RANGE, BULLET_MASK)
	cam_q.exclude = [get_rid()]
	cam_q.collide_with_areas = false
	var cam_hit := space.intersect_ray(cam_q)
	var aim_point: Vector3 = cam_origin + cam_dir * RANGE
	if not cam_hit.is_empty():
		aim_point = cam_hit.position

	# 2) Bullet leaves the muzzle and travels toward that same point, so the
	#    trajectory matches the crosshair at any distance without parallax.
	var muzzle_pos := cam_origin + cam_dir * 0.5
	if _muzzle_marker != null:
		muzzle_pos = _muzzle_marker.global_position
	var bullet_dir := aim_point - muzzle_pos
	if bullet_dir.length() < 0.25:
		bullet_dir = cam_dir
	bullet_dir = bullet_dir.normalized()

	var q := PhysicsRayQueryParameters3D.create(muzzle_pos, muzzle_pos + bullet_dir * RANGE, BULLET_MASK)
	q.exclude = [get_rid()]
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	_report_shot(muzzle_pos, hit, bullet_dir)
	if not hit.is_empty():
		var col = hit.collider
		var hit_pos: Vector3 = hit.position
		if col != null and col.has_meta("person"):
			var person = col.get_meta("person")
			var part: String = col.get_meta("part")
			if is_instance_valid(person):
				person.take_hit(part, hit_pos, bullet_dir, DAMAGE)
			hit_person.emit()
		else:
			FX.wall_hit(hit_pos, hit.normal)

## The camera-ray / muzzle-ray pair of one projectile (see _try_fire).
func _shoot_ray(cam_dir: Vector3, damage: float, impulse: float) -> bool:
	var space := get_world_3d().direct_space_state
	var cam_origin := camera.global_position
	var cam_q := PhysicsRayQueryParameters3D.create(cam_origin, cam_origin + cam_dir * RANGE, BULLET_MASK)
	cam_q.exclude = [get_rid()]
	var cam_hit := space.intersect_ray(cam_q)
	var aim_point: Vector3 = cam_origin + cam_dir * RANGE
	if not cam_hit.is_empty():
		aim_point = cam_hit.position
	var muzzle_pos := _muzzle_marker.global_position
	var bullet_dir := aim_point - muzzle_pos
	if bullet_dir.length() < 0.25:
		bullet_dir = cam_dir
	bullet_dir = bullet_dir.normalized()
	var q := PhysicsRayQueryParameters3D.create(muzzle_pos, muzzle_pos + bullet_dir * RANGE, BULLET_MASK)
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	_report_shot(muzzle_pos, hit, bullet_dir)
	if hit.is_empty():
		return false
	var col = hit.collider
	if col != null and col.has_meta("person"):
		var person = col.get_meta("person")
		if is_instance_valid(person):
			person.take_hit(String(col.get_meta("part")), hit.position, bullet_dir, damage, impulse)
		return true
	FX.wall_hit(hit.position, hit.normal)
	return false

func _fire_shotgun() -> void:
	if ammo <= 0:
		_start_reload()
		return
	ammo -= 1
	fire_cd = SG_PUMP
	_pump_t = SG_PUMP * 0.75
	_kick_shot()
	kick_pitch += deg_to_rad(2.6)
	add_shake(0.25)
	_muzzle_flash.scale *= 1.6
	FX.play("shot", 2.0, randf_range(0.6, 0.66))
	FX.play("shot", -6.0, 0.45)
	var cb := camera.global_transform.basis
	var any := false
	for i in SG_PELLETS:
		# uniform over a cone (sqrt for an even disc)
		var a := randf() * TAU
		var r := sqrt(randf()) * deg_to_rad(SG_SPREAD * aim_spread_scale)
		var d := (-cb.z + cb.x * cos(a) * r + cb.y * sin(a) * r).normalized()
		if _shoot_ray(d, SG_DAMAGE, SG_IMPULSE):
			any = true
	if any:
		hit_person.emit()

func _throw_grenade() -> void:
	fire_cd = GRENADE_CD
	_switch_t = 0.0
	var g := RigidBody3D.new()
	g.mass = 0.4
	g.collision_layer = 0
	g.collision_mask = 1 | 2
	g.continuous_cd = true
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.35
	pm.friction = 0.8
	g.physics_material_override = pm
	g.angular_damp = 1.5
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.036
	cs.shape = sh
	g.add_child(cs)
	g.add_child(_grenade_mesh())
	g.set_meta("grenade", true)
	get_parent().add_child(g)
	var cb := camera.global_transform.basis
	g.global_position = camera.global_position - cb.z * 0.45 + cb.x * 0.15 - cb.y * 0.08
	g.linear_velocity = (-cb.z * GRENADE_THROW + Vector3.UP * 2.4) + Vector3(velocity.x, 0.0, velocity.z)
	g.angular_velocity = cb.x * -9.0
	kick = 0.6
	_held_grenade.visible = false
	get_tree().create_timer(0.6).timeout.connect(_show_held_grenade)
	get_tree().create_timer(GRENADE_FUSE, false, true).timeout.connect(_explode.bind(g))

func _show_held_grenade() -> void:
	if is_instance_valid(_held_grenade):
		_held_grenade.visible = true

func _explode(g: RigidBody3D) -> void:
	if not is_instance_valid(g):
		return
	var pos := g.global_position
	g.queue_free()
	explode_at(pos)

## Blast at `pos`: every person in range is hit (falloff with distance).
func explode_at(pos: Vector3, radius := GRENADE_RADIUS, power := 1.0) -> void:
	FX.explosion(pos, radius)
	AIBrain.report_noise(pos, radius * 3.0)
	var any := false
	for p in get_tree().get_nodes_in_group("people"):
		if is_instance_valid(p) and (p as Node3D).global_position.distance_to(pos) < radius + 1.5:
			p.blast(pos, radius, power)
			any = true
	if any:
		hit_person.emit()

## Tell the people's brains a round flew along this path (they hear it, and
## one that snaps past close makes them flinch).
func _report_shot(from: Vector3, hit: Dictionary, dir: Vector3) -> void:
	var to: Vector3 = hit.position if not hit.is_empty() else from + dir * 60.0
	AIBrain.report_shot(from, to)

func _kick_shot() -> void:
	_muzzle_flash.visible = true
	_muzzle_flash.rotation.z = randf_range(0.0, TAU)
	_muzzle_flash.scale = Vector3.ONE * randf_range(0.8, 1.3)
	_muzzle_light.visible = true
	_muzzle_light.light_energy = randf_range(2.2, 3.6)
	flash_t = 0.045
	kick = 1.0
	kick_pitch += deg_to_rad(randf_range(0.45, 0.85))
	spread = minf(spread + 0.32, 2.4)
