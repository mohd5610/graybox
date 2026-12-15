extends CharacterBody3D
## First-person controller with a blocky rifle.

signal hit_person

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
var kick := 0.0
var kick_pitch := 0.0
var pitch := 0.0
var _muzzle_light: OmniLight3D
var _muzzle_flash: MeshInstance3D
var _barrel: MeshInstance3D
var _mat_dark: StandardMaterial3D
var _mat_mid: StandardMaterial3D
var _mat_red: StandardMaterial3D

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
	_mat_dark = StandardMaterial3D.new()
	_mat_dark.albedo_color = Color(0.11, 0.115, 0.125)
	_mat_dark.roughness = 0.5
	_mat_dark.metallic = 0.55
	_mat_mid = StandardMaterial3D.new()
	_mat_mid.albedo_color = Color(0.2, 0.21, 0.22)
	_mat_mid.roughness = 0.6
	_mat_mid.metallic = 0.4

	gun_root = Node3D.new()
	gun_root.position = GUN_BASE
	gun_root.rotation_degrees = Vector3(0, -1.5, 0)
	camera.add_child(gun_root)

	# receiver
	_box(gun_root, Vector3(0.06, 0.085, 0.42), Vector3(0, 0, -0.05), Vector3.ZERO, _mat_mid)
	# handguard
	_box(gun_root, Vector3(0.05, 0.06, 0.24), Vector3(0, 0.005, -0.27), Vector3.ZERO, _mat_dark)
	# stock
	_box(gun_root, Vector3(0.045, 0.075, 0.22), Vector3(0, -0.015, 0.24), Vector3.ZERO, _mat_dark)
	# magazine
	_box(gun_root, Vector3(0.035, 0.14, 0.06), Vector3(0, -0.105, -0.02), Vector3(-12, 0, 0), _mat_dark)
	# grip
	_box(gun_root, Vector3(0.04, 0.1, 0.05), Vector3(0, -0.09, 0.1), Vector3(14, 0, 0), _mat_dark)
	# sight
	_box(gun_root, Vector3(0.02, 0.03, 0.09), Vector3(0, 0.062, -0.05), Vector3.ZERO, _mat_dark)

	# barrel
	_barrel = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.011
	cyl.bottom_radius = 0.013
	cyl.height = 0.34
	cyl.radial_segments = 12
	_barrel.mesh = cyl
	_barrel.material_override = _mat_dark
	_barrel.position = Vector3(0, 0.02, -0.4)
	_barrel.rotation_degrees = Vector3(90, 0, 0)
	gun_root.add_child(_barrel)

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
	_muzzle_flash.position = Vector3(0, 0.02, -0.62)
	_muzzle_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle_flash.rotation_degrees = Vector3(0, 0, 45)
	_muzzle_flash.visible = false
	gun_root.add_child(_muzzle_flash)

	_muzzle_light = OmniLight3D.new()
	_muzzle_light.light_color = Color(1.0, 0.78, 0.45)
	_muzzle_light.light_energy = 3.0
	_muzzle_light.omni_range = 8.0
	_muzzle_light.position = Vector3(0, 0.02, -0.7)
	_muzzle_light.visible = false
	gun_root.add_child(_muzzle_light)

func _box(parent: Node3D, size: Vector3, pos: Vector3, rot_deg: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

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
	if gun_root:
		gun_root.position = GUN_BASE + Vector3(0, kick * 0.010, kick * 0.05)
		gun_root.rotation.x = -kick * 0.06
	if flash_t > 0.0:
		flash_t -= delta
		if flash_t <= 0.0:
			_muzzle_flash.visible = false
			_muzzle_light.visible = false
	if reloading:
		reload_t -= delta
		if reload_t <= 0.0:
			reloading = false
			ammo = MAG_SIZE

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
	if reloading or ammo == MAG_SIZE:
		return
	reloading = true
	reload_t = RELOAD_TIME

func _try_fire() -> void:
	if reloading or fire_cd > 0.0:
		return
	if ammo <= 0:
		_start_reload()
		return
	ammo -= 1
	fire_cd = FIRE_RATE
	_kick_shot()
	FX.play("shot", -4.0, randf_range(0.94, 1.06))

	var cam_basis := camera.global_transform.basis
	var origin := camera.global_position
	var dir := -cam_basis.z
	var s := deg_to_rad(0.25 + spread)
	dir = (dir + cam_basis.x * randf_range(-s, s) + cam_basis.y * randf_range(-s, s)).normalized()

	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * RANGE, BULLET_MASK)
	q.exclude = [get_rid()]
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var col = hit.collider
		var hit_pos: Vector3 = hit.position
		if col != null and col.has_meta("person"):
			var person = col.get_meta("person")
			var part: String = col.get_meta("part")
			if is_instance_valid(person):
				person.take_hit(part, hit_pos, dir, DAMAGE)
			hit_person.emit()
		else:
			FX.wall_hit(hit_pos, hit.normal)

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
