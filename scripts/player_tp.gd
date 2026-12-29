extends "res://addons/JehenoThirdPersonController/PlayerCharacter/StateMachine/player_character_script.gd"
## Third-person sandbox player built on the Jeh3no Third Person Controller addon.
##
## Movement, jump/run state machine, over-shoulder camera, mouse look and the
## state machine come from the addon scene (scripts/player_tp.tscn inherits
## res://addons/JehenoThirdPersonController/PlayerCharacter/player_character_scene.tscn).
## The addon's plush bear is hidden and replaced with the same gray Rthro bot
## model/skin the sandbox dummies use (scripts/tp_bot_visual.gd). This script
## adds GRAYBOX's weapons, ammo/reload, grenades and gore hits so the sandbox
## plays the same in third person. The HUD/pause surface matches
## scripts/player.gd, so main.gd can swap between both controllers live.

const AIBrain := preload("res://scripts/dummy/ai.gd")
const TpBotVisual := preload("res://scripts/tp_bot_visual.gd")
signal hit_person

const AKM_SCENE := preload("res://assets/akm/akm.fbx")
## Full-size in third person (the first-person viewmodel uses 0.72).
const AKM_SCALE := 1.0

const FIRE_RATE := 0.105
const MAG_SIZE := 30
const RELOAD_TIME := 1.5
const DAMAGE := 30.0
const RANGE := 250.0
const BULLET_MASK := 1 | 2
const SG_PELLETS := 9
const SG_DAMAGE := 14.0
const SG_SPREAD := 3.5
const SG_MAG := 6
const SG_PUMP := 0.82
const SG_RELOAD := 2.4
const SG_IMPULSE := 0.6
const GRENADE_FUSE := 2.5
const GRENADE_RADIUS := 6.0
const GRENADE_THROW := 13.0
const GRENADE_CD := 1.1
const WEAPONS := ["RIFLE", "SHOTGUN", "GRENADE"]
## Locomotion: WASD walks, holding Shift sprints (same Shift key as the
## first-person sandbox). Speeds are matched to the retargeted UAL clips:
## the walk clip covers 1.08 m/s at rate 1, so 1.7 m/s plays at ~1.57x with a
## natural walking cadence; sprint plays at ~0.96x of its 9.4 m/s nominal.
const WALK_SPEED := 1.7
const SPRINT_SPEED := 9.0
const WALK_ACCEL := 14.0
const SPRINT_ACCEL := 9.0
const WALK_DECEL := 12.0
const SPRINT_DECEL := 10.0
const AIM_FOV := 60.0
const AIM_SPEED := 12.0
const AIM_SPREAD_MULT := 0.55
## Aiming down sights (RMB) drops out of a sprint and caps movement at a
## deliberate walk; releasing RMB restores normal walk/sprint.
const AIM_WALK_SPEED := 1.25
## Shoulder-cam offset from CameraHolder (camera pivot at player y=1).
const TP_CAM_OFFSET := Vector3(0.8, 0.32, 0.0)
const TP_AIM_CAM_OFFSET := Vector3(0.92, 0.46, 0.0)
const TP_SPRING := 4.6
const TP_AIM_SPRING := 3.0
const TP_ZOOM_MIN := 2.8
const TP_ZOOM_MAX := 7.0
## Pitch range in degrees for the shoulder camera (the addon defaults to only
## +10 up, which cannot track targets above the horizon). +up / -down.
const TP_PITCH_MIN := -75.0
const TP_PITCH_MAX := 55.0
const SIGHTS := [Vector3(-0.235, 0.14208, 0.24), Vector3(-0.24, 0.166, 0.27), Vector3.ZERO]
const MUZZLES := [Vector3(-0.005, 0.085, -0.4715), Vector3(0.0, 0.062, -0.66), Vector3(0.0, 0.0, -0.1)]

# --- HUD / main.gd contract (kept in sync with scripts/player.gd) ---
var camera: Camera3D
var flying := false
var fly_speed := 10.0
var crouching := false
var pitch := 0.0
var shake := 0.0
var ammo := MAG_SIZE
var reloading := false
var fire_cd := 0.0
var reload_t := 0.0
var flash_t := 0.0
var spread := 0.0
var aim_spread_scale := 1.0
var kick := 0.0
var kick_pitch := 0.0
var weapon := 0
var mag_size := MAG_SIZE
var base_fov := 82.0
var ads_enabled := true
var ads_blend := 0.0

var gun_root: Node3D
var _muzzle_light: OmniLight3D
var _muzzle_flash: MeshInstance3D
var _muzzle_marker: Node3D
var _akm_mats: Dictionary = {}
var _ammo := {0: MAG_SIZE, 1: SG_MAG}
var _models: Array = []
var _pump: Node3D
var _pump_t := 0.0
var _switch_t := 0.0
var _held_grenade: Node3D
var _live_grenades: Array = []
var sight_offset := SIGHTS[0]
var _tp_spring_len := TP_SPRING
var _bot_visual: Node3D
var _cam_face_t := 0.0


func _ready() -> void:
	# Override the addon's locomotion tuning before it initialises move_speed
	# from walk_speed: walk with WASD, hold Shift to sprint.
	walk_speed = WALK_SPEED
	run_speed = SPRINT_SPEED
	walk_accel = WALK_ACCEL
	run_accel = SPRINT_ACCEL
	walk_deccel = WALK_DECEL
	run_deccel = SPRINT_DECEL
	continious_run = false
	# The stock air-speed curves are sampled by current speed, so any speed
	# over 1 m/s targets 6.6 m/s in the air (a jump boost). Target the current
	# walk/sprint speed directly instead.
	in_air_move_speed = [_flat_speed_curve(WALK_SPEED), _flat_speed_curve(SPRINT_SPEED)]
	super._ready()
	camera = cam_holder.cam
	# Same collision layer as the first-person player (world stays layer 1).
	collision_layer = 4
	collision_mask = 1
	if floor_check != null:
		floor_check.collision_mask = 1
	# The addon ships a debug properties overlay; the sandbox HUD replaces it.
	var addon_hud := get_node_or_null("HUD")
	if addon_hud != null:
		addon_hud.visible = false
		addon_hud.set_process(false)
	# InputManagementComponent wires the addon's camera keys. GRAYBOX owns mouse
	# capture (the addon's mouse-release action has no events in Settings) and
	# aims by holding RMB like the first-person controller; _process writes
	# cam_holder.cam_aimed every frame, which overrides the addon's RMB toggle.
	if cam_holder != null:
		cam_holder.aim_cam_pos = TP_AIM_CAM_OFFSET
		cam_holder.min_limit_x = TP_PITCH_MIN
		cam_holder.max_limit_x = TP_PITCH_MAX
		cam_holder.min_spring_length = 1.2
		cam_holder.max_spring_length = TP_ZOOM_MAX
		cam_holder.spring_arm.spring_length = TP_SPRING
		cam_holder.spring_arm.margin = 0.25
		cam_holder.spring_arm.position = TP_CAM_OFFSET
		# CameraHolder._process would re-centre the camera every frame and fight
		# the shoulder offset / aim zoom below, so this controller drives the
		# camera placement itself. CameraHolder._input (mouse look) stays active.
		cam_holder.set_process(false)
	# The addon keeps the CharacterBody3D root unrotated (all view yaw lives on
	# CameraHolder), so start the model facing downrange with the camera.
	if visual_root != null and cam_holder != null:
		visual_root.rotation.y = PI + cam_holder.rotation.y
	# Replace the addon's plush bear with the same gray Rthro bot the sandbox
	# dummies use. Keep the GodotPlushSkin node alive but hidden: the addon
	# state scripts call set_state()/squash_and_strech() on it every frame.
	if godot_plush_skin != null:
		godot_plush_skin.visible = false
		var pb := godot_plush_skin.get_node_or_null("GodotPlushModel/Rig/Skeleton3D/PhysicalBoneSimulator3D")
		if pb is PhysicalBoneSimulator3D:
			(pb as PhysicalBoneSimulator3D).active = false
	if visual_root != null:
		_bot_visual = TpBotVisual.new()
		_bot_visual.name = "BotModel"
		visual_root.add_child(_bot_visual)
		# Rthro faces -Z; the addon model convention faces +Z inside VisualRoot.
		_bot_visual.rotation.y = PI
	base_fov = float(Settings.get_value("fov"))
	if camera != null:
		camera.fov = base_fov
		camera.near = 0.05
		camera.far = 400.0
	_build_gun()
	_build_shotgun()
	_build_grenade_model()
	weapon = -1
	select_weapon(0)
	_update_bot(0.0)


## Flat Curve used for the addon's in-air speed lookup (samples by speed).
func _flat_speed_curve(speed: float) -> Curve:
	var c := Curve.new()
	c.min_value = 0.0
	c.max_value = speed
	c.add_point(Vector2(0.0, speed))
	c.add_point(Vector2(10.0, speed))
	return c


func _build_gun() -> void:
	gun_root = Node3D.new()
	gun_root.name = "GunRoot"
	gun_root.position = Vector3(0.12, 1.35, -0.3)
	add_child(gun_root)

	var akm: Node3D = AKM_SCENE.instantiate()
	_models.append(akm)
	akm.scale = Vector3.ONE * AKM_SCALE
	akm.rotation_degrees = Vector3(0, 180, 0)
	akm.position = Vector3(-0.005, 0.0, -0.12)
	gun_root.add_child(akm)
	for c in akm.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh:
			var mi := c as MeshInstance3D
			var src_mat := mi.mesh.surface_get_material(0)
			if src_mat and src_mat.resource_name != "":
				mi.material_override = _akm_material(src_mat.resource_name)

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
	_muzzle_flash.position = Vector3(-0.005, 0.085, -0.50)
	_muzzle_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle_flash.rotation_degrees = Vector3(0, 0, 45)
	_muzzle_flash.visible = false
	gun_root.add_child(_muzzle_flash)

	_muzzle_light = OmniLight3D.new()
	_muzzle_light.light_color = Color(1.0, 0.78, 0.45)
	_muzzle_light.light_energy = 3.0
	_muzzle_light.omni_range = 8.0
	_muzzle_light.position = Vector3(-0.005, 0.085, -0.56)
	_muzzle_light.visible = false
	gun_root.add_child(_muzzle_light)

	_muzzle_marker = Node3D.new()
	_muzzle_marker.name = "Muzzle"
	_muzzle_marker.position = Vector3(-0.005, 0.085, -0.4715)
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


func _build_shotgun() -> void:
	var sg := Node3D.new()
	gun_root.add_child(sg)
	_models.append(sg)
	var steel := _mat(Color(0.12, 0.12, 0.13), 0.38, 0.85)
	var wood := _mat(Color(0.33, 0.2, 0.11), 0.7)
	var dark := _mat(Color(0.07, 0.07, 0.075), 0.5, 0.6)
	_part(sg, _box(Vector3(0.05, 0.075, 0.2)), steel, Vector3(0, 0.035, -0.02))
	_part(sg, _cyl(0.0125, 0.52), steel, Vector3(0, 0.062, -0.38), Vector3(90, 0, 0))
	_part(sg, _cyl(0.011, 0.42), dark, Vector3(0, 0.03, -0.33), Vector3(90, 0, 0))
	_part(sg, _cyl(0.0135, 0.02), dark, Vector3(0, 0.03, -0.545), Vector3(90, 0, 0))
	var bead := SphereMesh.new()
	bead.radius = 0.004
	bead.height = 0.008
	_part(sg, bead, _mat(Color(0.9, 0.85, 0.7), 0.3, 0.2), Vector3(0, 0.077, -0.63))
	_pump = Node3D.new()
	sg.add_child(_pump)
	_pump.position = Vector3(0, 0.03, -0.3)
	_part(_pump, _cyl(0.021, 0.15), wood, Vector3.ZERO, Vector3(90, 0, 0))
	for i in 5:
		_part(_pump, _box(Vector3(0.044, 0.004, 0.006)), dark, Vector3(0, -0.019, -0.055 + i * 0.027))
	_part(sg, _box(Vector3(0.012, 0.035, 0.06)), dark, Vector3(0, -0.015, 0.03))
	_part(sg, _box(Vector3(0.04, 0.095, 0.06)), wood, Vector3(0, -0.035, 0.1), Vector3(-28, 0, 0))
	_part(sg, _box(Vector3(0.042, 0.07, 0.26)), wood, Vector3(0, -0.015, 0.22), Vector3(8, 0, 0))
	_part(sg, _box(Vector3(0.044, 0.105, 0.02)), dark, Vector3(0, -0.035, 0.35), Vector3(8, 0, 0))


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
	if i == weapon and i >= 0 and i < _models.size() and _models[i].visible:
		return
	if weapon >= 0 and weapon != 2:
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
	if i == 2 and is_instance_valid(_held_grenade):
		_held_grenade.visible = true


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
	if event.is_action_pressed("reload"):
		_start_reload()
	elif event.is_action_pressed("weapon_1"):
		select_weapon(0)
	elif event.is_action_pressed("weapon_2"):
		select_weapon(1)
	elif event.is_action_pressed("weapon_3"):
		select_weapon(2)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_tp_spring_len = clampf(_tp_spring_len - 0.4, TP_ZOOM_MIN, TP_ZOOM_MAX)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_tp_spring_len = clampf(_tp_spring_len + 0.4, TP_ZOOM_MIN, TP_ZOOM_MAX)


func set_flying(_on: bool) -> void:
	# The addon controller is ground based; flying stays a first-person tool.
	pass


func add_shake(amount: float) -> void:
	shake = clampf(shake + amount, 0.0, 1.0)


## The addon turns the model toward the camera while aiming and toward the
## move direction otherwise. Also turn toward the camera briefly after firing
## or throwing so hip-fire never points away from the crosshair.
func modify_model_orientation(delta: float) -> void:
	if cam_holder != null and not cam_holder.cam_aimed and _cam_face_t > 0.0 and visual_root != null:
		var target: float = cam_holder.cam.global_rotation.y + PI
		visual_root.rotation.y = rotate_toward(visual_root.rotation.y, target, model_rot_speed * 1.6 * delta)
		return
	super.modify_model_orientation(delta)


## Drive the Rthro bot visual from the controller/camera state and place the
## weapon prop in its hands.
func _update_bot(delta: float) -> void:
	if _bot_visual == null:
		return
	_bot_visual.speed = Vector2(velocity.x, velocity.z).length()
	_bot_visual.on_floor = is_on_floor()
	_bot_visual.vel_y = velocity.y
	_bot_visual.run_state = state_machine != null and String(state_machine.curr_state_name) == "RunState"
	_bot_visual.aiming = cam_holder != null and cam_holder.cam_aimed
	_bot_visual.aim_pitch = cam_holder.rotation.x if cam_holder != null else 0.0
	_bot_visual.reloading = reloading
	if reloading:
		var total: float = RELOAD_TIME if weapon == 0 else SG_RELOAD
		_bot_visual.reload_frac = clampf(1.0 - reload_t / total, 0.0, 1.0)
	else:
		_bot_visual.reload_frac = 0.0
	_bot_visual.weapon = weapon
	_bot_visual.kick = kick
	_bot_visual.switch_w = clampf(_switch_t / 0.32, 0.0, 1.0)
	_bot_visual.update_pose(delta)
	if gun_root != null and _bot_visual.is_inside_tree():
		gun_root.global_transform = _bot_visual.global_transform * _bot_visual.get_prop_transform()


## Hold-RMB aim input, gated like the first-person controller (mouse captured,
## no reload, not grenade). Headless runs have no mouse capture, so the test
## harness can still drive RMB as an action.
func _aim_held() -> bool:
	if not ads_enabled or weapon == 2 or reloading:
		return false
	if not Input.is_action_pressed("aim"):
		return false
	if DisplayServer.get_name() == "headless":
		return true
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _process(delta: float) -> void:
	super._process(delta)
	_cam_face_t = maxf(0.0, _cam_face_t - delta)
	base_fov = float(Settings.get_value("fov"))
	fire_cd = maxf(0.0, fire_cd - delta)
	spread = maxf(0.0, spread - delta * 3.0)
	kick = lerpf(kick, 0.0, clampf(delta * 13.0, 0.0, 1.0))
	kick_pitch = lerpf(kick_pitch, 0.0, clampf(delta * 9.0, 0.0, 1.0))
	shake = maxf(0.0, shake - delta * 2.4)

	# Aim (hold RMB, like first person): tighten the spread, narrow the FOV and
	# let the addon camera swing into its over-the-shoulder aim mode.
	if cam_holder != null:
		pitch = cam_holder.rotation.x
	var aiming := _aim_held()
	if cam_holder != null:
		cam_holder.cam_aimed = aiming
	ads_blend = move_toward(ads_blend, 1.0 if aiming else 0.0, delta * AIM_SPEED)
	var at := ads_blend * ads_blend * (3.0 - 2.0 * ads_blend)
	aim_spread_scale = lerpf(1.0, AIM_SPREAD_MULT, at)

	if cam_holder != null and camera != null:
		# Pull the camera in while aiming; the mouse wheel sets the normal distance.
		var target_len: float = TP_AIM_SPRING if aiming else _tp_spring_len
		var arm: SpringArm3D = cam_holder.spring_arm
		arm.spring_length = lerpf(arm.spring_length, target_len, clampf(delta * 10.0, 0.0, 1.0))
		# Over-the-shoulder framing in both modes so the character never sits
		# under the crosshair; aim pulls the camera closer and a bit higher.
		# SpringArm3D owns the Camera3D child position, so the shoulder offset
		# is applied to the arm itself (which also moves the collision ray start).
		# Z swaps the camera to the other shoulder (aim_cam_pos_side).
		var cam_off: Vector3 = TP_AIM_CAM_OFFSET if aiming else TP_CAM_OFFSET
		if not cam_holder.aim_cam_pos_side:
			cam_off.x = -cam_off.x
		arm.position = arm.position.lerp(cam_off, clampf(delta * 12.0, 0.0, 1.0))
		camera.fov = lerpf(base_fov, AIM_FOV, at)
		# Recoil view kick (template-style transient pitch that recovers).
		# Camera3D is the SpringArm child, so rotating it here pitches the view
		# without disturbing camera collision or the bot's aim pose.
		camera.rotation = Vector3(clampf(kick_pitch, -0.15, 0.15), 0.0, 0.0)
		if shake > 0.001:
			var tt := Time.get_ticks_msec() * 0.001
			camera.h_offset = sin(tt * 83.0) * shake * 0.05
			camera.v_offset = sin(tt * 67.0 + 1.3) * shake * 0.06
		else:
			camera.h_offset = 0.0
			camera.v_offset = 0.0

	# Pose the Rthro bot visual and attach the weapon prop to its hands.
	_switch_t = maxf(0.0, _switch_t - delta)
	_update_bot(delta)

	if _pump != null:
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
	# Aiming blocks sprint in the addon state machine and slows the walk clip.
	# Runs before the state machine child updates its physics this frame.
	var aiming_now := _aim_held()
	sprint_blocked = aiming_now
	if aiming_now:
		walk_or_run = "WalkState"
	if state_machine != null and String(state_machine.curr_state_name) == "Walk":
		var at := ads_blend * ads_blend * (3.0 - 2.0 * ads_blend)
		move_speed = lerpf(WALK_SPEED, AIM_WALK_SPEED, at)
	super._physics_process(delta)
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
	_cam_face_t = maxf(_cam_face_t, 0.85)
	_kick_shot()
	FX.play("shot", -4.0, randf_range(0.94, 1.06))

	var cam_basis := camera.global_transform.basis
	var cam_origin := camera.global_position
	var cam_dir := -cam_basis.z
	var s := deg_to_rad((0.25 + spread) * aim_spread_scale)
	cam_dir = (cam_dir + cam_basis.x * randf_range(-s, s) + cam_basis.y * randf_range(-s, s)).normalized()

	var space := get_world_3d().direct_space_state
	var cam_hit := _aim_hit(space, cam_origin, cam_dir)
	var aim_point: Vector3 = cam_origin + cam_dir * RANGE
	if not cam_hit.is_empty():
		aim_point = cam_hit.position

	var muzzle_pos := cam_origin + cam_dir * 0.5
	if _muzzle_marker != null:
		muzzle_pos = _muzzle_marker.global_position
	var bullet_dir := aim_point - muzzle_pos
	if bullet_dir.length() < 0.25:
		bullet_dir = cam_dir
	bullet_dir = bullet_dir.normalized()

	var hit := _trace_bullet(space, muzzle_pos, bullet_dir)
	_report_shot(muzzle_pos, hit, bullet_dir)
	if not hit.is_empty():
		var col = hit.collider
		var hit_pos: Vector3 = hit.position
		if col != null and col.has_meta("person"):
			var person = col.get_meta("person")
			var part: String = col.get_meta("part")
			if is_instance_valid(person):
				person.take_hit(part, hit_pos, bullet_dir, DAMAGE)
			add_shake(0.16)
			hit_person.emit()
		elif col == null or not col.has_meta("glass_pane"):
			FX.wall_hit(hit_pos, hit.normal)


func _aim_hit(space: PhysicsDirectSpaceState3D, from: Vector3, dir: Vector3) -> Dictionary:
	var excl: Array = [get_rid()]
	var start := from
	for i in 4:
		var q := PhysicsRayQueryParameters3D.create(start, start + dir * RANGE, BULLET_MASK)
		q.exclude = excl
		q.collide_with_areas = false
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return hit
		var col = hit.collider
		if col != null and col.has_meta("glass_pane") and col is CollisionObject3D:
			excl.append((col as CollisionObject3D).get_rid())
			start = hit.position + dir * 0.03
			continue
		return hit
	return {}


func _trace_bullet(space: PhysicsDirectSpaceState3D, from: Vector3, dir: Vector3) -> Dictionary:
	var excl: Array = [get_rid()]
	var start := from
	for i in 4:
		var q := PhysicsRayQueryParameters3D.create(start, start + dir * RANGE, BULLET_MASK)
		q.exclude = excl
		q.collide_with_areas = false
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return hit
		var col = hit.collider
		if col != null and col.has_meta("glass_pane"):
			if col.has_method("shatter"):
				col.shatter(hit.position, dir, false)
			if col is CollisionObject3D:
				excl.append((col as CollisionObject3D).get_rid())
			start = hit.position + dir * 0.03
			continue
		return hit
	return {}


func _shoot_ray(cam_dir: Vector3, damage: float, impulse: float) -> bool:
	var space := get_world_3d().direct_space_state
	var cam_origin := camera.global_position
	var cam_hit := _aim_hit(space, cam_origin, cam_dir)
	var aim_point: Vector3 = cam_origin + cam_dir * RANGE
	if not cam_hit.is_empty():
		aim_point = cam_hit.position
	var muzzle_pos := _muzzle_marker.global_position
	var bullet_dir := aim_point - muzzle_pos
	if bullet_dir.length() < 0.25:
		bullet_dir = cam_dir
	bullet_dir = bullet_dir.normalized()
	var hit := _trace_bullet(space, muzzle_pos, bullet_dir)
	_report_shot(muzzle_pos, hit, bullet_dir)
	if hit.is_empty():
		return false
	var col = hit.collider
	if col != null and col.has_meta("person"):
		var person = col.get_meta("person")
		if is_instance_valid(person):
			person.take_hit(String(col.get_meta("part")), hit.position, bullet_dir, damage, impulse)
		return true
	if col == null or not col.has_meta("glass_pane"):
		FX.wall_hit(hit.position, hit.normal)
	return false


func _fire_shotgun() -> void:
	if ammo <= 0:
		_start_reload()
		return
	ammo -= 1
	fire_cd = SG_PUMP
	_pump_t = SG_PUMP * 0.75
	_cam_face_t = maxf(_cam_face_t, 0.85)
	_kick_shot()
	kick_pitch += deg_to_rad(2.6)
	add_shake(0.25)
	_muzzle_flash.scale *= 1.6
	FX.play("shot", 2.0, randf_range(0.6, 0.66))
	FX.play("shot", -6.0, 0.45)
	var cb := camera.global_transform.basis
	var any := false
	for i in SG_PELLETS:
		var a := randf() * TAU
		var r := sqrt(randf()) * deg_to_rad(SG_SPREAD * aim_spread_scale)
		var d := (-cb.z + cb.x * cos(a) * r + cb.y * sin(a) * r).normalized()
		if _shoot_ray(d, SG_DAMAGE, SG_IMPULSE):
			any = true
	if any:
		hit_person.emit()


func _throw_grenade() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or get_tree().paused:
		return
	if camera == null or get_parent() == null:
		return
	fire_cd = GRENADE_CD
	_switch_t = 0.0
	_cam_face_t = maxf(_cam_face_t, 0.85)
	if _bot_visual != null:
		_bot_visual.throw_t = 0.30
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
	if is_instance_valid(_held_grenade):
		_held_grenade.visible = false
	_live_grenades.append(g)
	get_tree().create_timer(0.6, false).timeout.connect(_show_held_grenade)
	get_tree().create_timer(GRENADE_FUSE, false, true).timeout.connect(_explode.bind(g))


func _show_held_grenade() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or weapon != 2:
		return
	if get_tree().paused:
		return
	if is_instance_valid(_held_grenade):
		_held_grenade.visible = true


func _explode(g: RigidBody3D) -> void:
	_live_grenades.erase(g)
	if not is_inside_tree() or is_queued_for_deletion() or not is_instance_valid(g):
		if is_instance_valid(g):
			g.queue_free()
		return
	if get_tree().paused:
		g.queue_free()
		return
	var pos := g.global_position
	g.queue_free()
	explode_at(pos)


func _exit_tree() -> void:
	# CameraHolder._ready turns accumulated input off for its mouse-look; restore
	# the engine default so the first-person controller and UI behave as before.
	Input.set_use_accumulated_input(true)
	for g in _live_grenades:
		if is_instance_valid(g):
			g.queue_free()
	_live_grenades.clear()


func explode_at(pos: Vector3, radius := GRENADE_RADIUS, power := 1.0) -> void:
	if not is_inside_tree() or is_queued_for_deletion() or get_tree().paused:
		return
	FX.explosion(pos, radius)
	AIBrain.report_noise(pos, radius * 3.0)
	for g in get_tree().get_nodes_in_group("voxel_glass"):
		if is_instance_valid(g) and g is Node3D and g.has_method("shatter"):
			var pane: Node3D = g as Node3D
			if pane.global_position.distance_to(pos) < radius + 1.2:
				var push: Vector3 = pane.global_position - pos
				if push.length() < 0.05:
					push = Vector3.UP
				g.shatter(pos, push, true)
	var any := false
	for p in get_tree().get_nodes_in_group("people"):
		if is_instance_valid(p) and (p as Node3D).global_position.distance_to(pos) < radius + 1.5:
			p.blast(pos, radius, power)
			any = true
	if any:
		hit_person.emit()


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
