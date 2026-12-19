extends Node3D
## One soldier on screen: the shared Rthro R15 body, tinted blue or red, posed
## procedurally from the simulation state (walk, aim, flinch, collapse). Poses
## are driven by the simulation clock, so pausing freezes the animation too.

const MODEL_JSON = "res://assets/rthro/model.json"
const AKM_SCENE = preload("res://assets/akm/akm.fbx")
const AKM_SCALE = 1.0
const PARTS_DIR = "res://assets/rthro/parts/"

const ORDER = [
	"pelvis", "torso", "head",
	"upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r",
	"thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r",
]
const IDX = {
	"pelvis": 0, "torso": 1, "head": 2,
	"upperarm_l": 3, "forearm_l": 4, "hand_l": 5,
	"upperarm_r": 6, "forearm_r": 7, "hand_r": 8,
	"thigh_l": 9, "shin_l": 10, "foot_l": 11,
	"thigh_r": 12, "shin_r": 13, "foot_r": 14,
}

static var _model: Dictionary = {}
static var _meshes: Dictionary = {}
static var _parent_idx = PackedInt32Array()
static var _rest = PackedVector3Array()      # rest centre per part
static var _piv = PackedVector3Array()       # joint pivot per part
static var _size = PackedVector3Array()
static var _hip = Vector3.ZERO
static var _mats = {}
static var _hole: ImageTexture = null

var unit                              # sim unit
var parts: Array[MeshInstance3D] = []
var selected_ring: MeshInstance3D
var gun: MeshInstance3D
var akm: Node3D
var gun_mesh: Mesh
var dead_shown = false

var _angles = PackedVector3Array()   # euler degrees per part
var _root_q = Quaternion.IDENTITY
var _root_off = Vector3.ZERO
var _wounds: Array = []
var _last_pose_t = -1.0
var _pose_interval = 0.0

const WOUND_CAP = 12

# ---------------------------------------------------------------- shared data

static func _ensure_loaded() -> void:
	if not _model.is_empty():
		return
	var f = FileAccess.open(MODEL_JSON, FileAccess.READ)
	if f != null:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			_model = parsed
	for pname in ORDER:
		var path = PARTS_DIR + pname + ".res"
		if ResourceLoader.exists(path):
			_meshes[pname] = load(path)
	var parts_json: Dictionary = _model.get("parts", {})
	var joints: Dictionary = _model.get("joints", {})
	_parent_idx.resize(ORDER.size())
	_rest.resize(ORDER.size())
	_piv.resize(ORDER.size())
	_size.resize(ORDER.size())
	var parents = {
		"pelvis": "", "torso": "pelvis", "head": "torso",
		"upperarm_l": "torso", "forearm_l": "upperarm_l", "hand_l": "forearm_l",
		"upperarm_r": "torso", "forearm_r": "upperarm_r", "hand_r": "forearm_r",
		"thigh_l": "pelvis", "shin_l": "thigh_l", "foot_l": "shin_l",
		"thigh_r": "pelvis", "shin_r": "thigh_r", "foot_r": "shin_r",
	}
	for i in ORDER.size():
		var n: String = ORDER[i]
		var p: String = parents[n]
		_parent_idx[i] = IDX[p] if p != "" else -1
		var pj: Dictionary = parts_json.get(n, {})
		_rest[i] = Vector3(pj.get("pos", [0, 0, 0])[0], pj.get("pos", [0, 0, 0])[1], pj.get("pos", [0, 0, 0])[2])
		_size[i] = Vector3(pj.get("size", [0.2, 0.2, 0.2])[0], pj.get("size", [0.2, 0.2, 0.2])[1], pj.get("size", [0.2, 0.2, 0.2])[2])
		if n == "pelvis":
			_piv[i] = _rest[i]
		else:
			var pv: Array = joints.get(n, [0.0, 0.0, 0.0])
			_piv[i] = Vector3(pv[0], pv[1], pv[2])
	_hip = (_piv[IDX["thigh_l"]] + _piv[IDX["thigh_r"]]) * 0.5

static func _mat_team(team: String) -> StandardMaterial3D:
	var key = "body_" + team
	if not _mats.has(key):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.16, 0.36, 0.92) if team == "blue" else Color(0.86, 0.17, 0.19)
		m.roughness = 0.62
		m.metallic_specular = 0.35
		_mats[key] = m
	return _mats[key]

static func _mat_gear(team: String) -> StandardMaterial3D:
	var key = "gear_" + team
	if not _mats.has(key):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.09, 0.16, 0.34) if team == "blue" else Color(0.34, 0.08, 0.09)
		m.roughness = 0.8
		_mats[key] = m
	return _mats[key]

static func _mat_skin() -> StandardMaterial3D:
	if not _mats.has("skin"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.66, 0.55, 0.46)
		m.roughness = 0.7
		_mats["skin"] = m
	return _mats["skin"]

static func _mat_dark() -> StandardMaterial3D:
	if not _mats.has("dark"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.075, 0.08, 0.09)
		m.roughness = 0.55
		m.metallic_specular = 0.5
		_mats["dark"] = m
	return _mats["dark"]

## Round, soft-edged alpha used for both the hole and the bruise around it, so
## a bullet hole reads as a hole instead of a square patch.
static func _hole_tex() -> ImageTexture:
	if _hole != null:
		return _hole
	var n := 32
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var u := (float(x) + 0.5) / float(n) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(n) * 2.0 - 1.0
			var d: float = sqrt(u * u + v * v)
			var a: float = clampf((1.0 - d) * 5.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	_hole = ImageTexture.create_from_image(img)
	return _hole

static func _mat_wound() -> StandardMaterial3D:
	if not _mats.has("wound"):
		var m = StandardMaterial3D.new()
		# nearly black so a hole reads on a bright blue or red uniform
		m.albedo_color = Color(0.035, 0.008, 0.006)
		m.roughness = 0.55
		m.metallic_specular = 0.4
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_texture = _hole_tex()
		_mats["wound"] = m
	return _mats["wound"]

static func _mat_blood_stain() -> StandardMaterial3D:
	if not _mats.has("stain"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.30, 0.016, 0.014)
		m.roughness = 0.28
		m.metallic_specular = 0.7
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = 0.72
		m.albedo_texture = _hole_tex()
		_mats["stain"] = m
	return _mats["stain"]

# ---------------------------------------------------------------- build

func setup(u) -> void:
	unit = u
	_ensure_loaded()
	_angles.resize(ORDER.size())
	for i in ORDER.size():
		_angles[i] = Vector3.ZERO
	var body_mat = _mat_team(u.team)
	var gear_mat = _mat_gear(u.team)
	for i in ORDER.size():
		var n: String = ORDER[i]
		var mi = MeshInstance3D.new()
		if _meshes.has(n):
			mi.mesh = _meshes[n]
		else:
			var bm = BoxMesh.new()
			bm.size = _size[i]
			mi.mesh = bm
		if n == "head":
			mi.material_override = _mat_skin()
		elif n == "hand_l" or n == "hand_r":
			mi.material_override = _mat_skin()
		elif n.begins_with("thigh") or n.begins_with("shin"):
			mi.material_override = gear_mat
		elif n.begins_with("foot"):
			mi.material_override = _mat_dark()
		else:
			mi.material_override = body_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)
		parts.append(mi)
	# helmet + vest so the silhouette reads as a soldier, not a mannequin
	var helmet = MeshInstance3D.new()
	var hm = BoxMesh.new()
	hm.size = Vector3(_size[2].x * 1.14, _size[2].y * 0.62, _size[2].z * 1.12)
	helmet.mesh = hm
	helmet.material_override = gear_mat
	helmet.position = Vector3(0, _size[2].y * 0.30, 0.004)
	parts[IDX["head"]].add_child(helmet)
	var torso_size = _size[IDX["torso"]]
	var vest = MeshInstance3D.new()
	var vm = BoxMesh.new()
	vm.size = Vector3(torso_size.x * 1.06, torso_size.y * 0.52, torso_size.z * 1.08)
	vest.mesh = vm
	vest.material_override = gear_mat
	vest.position = Vector3(0, torso_size.y * 0.02, 0)
	parts[IDX["torso"]].add_child(vest)

	# rifle / shotgun
	gun = MeshInstance3D.new()
	var gm = BoxMesh.new()
	var is_shotgun: bool = u.key == "shotgun_soldier"
	gm.size = Vector3(0.075, 0.1, 0.62 if is_shotgun else 0.86)
	gun.mesh = gm
	gun_mesh = gm
	gun.material_override = _mat_dark()
	gun.position = Vector3(0.16, 1.3, -0.3)
	gun.rotation = Vector3(0, 0, 0)
	add_child(gun)
	# magazine block for silhouette
	var mag = MeshInstance3D.new()
	var mm = BoxMesh.new()
	mm.size = Vector3(0.05, 0.16, 0.1)
	mag.mesh = mm
	mag.material_override = _mat_dark()
	mag.position = Vector3(0, -0.1, 0.05)
	gun.add_child(mag)

	selected_ring = MeshInstance3D.new()
	var tm = TorusMesh.new()
	tm.inner_radius = 0.42
	tm.outer_radius = 0.52
	tm.rings = 20
	tm.ring_segments = 6
	selected_ring.mesh = tm
	var sm = StandardMaterial3D.new()
	sm.albedo_color = Color(1, 0.85, 0.3)
	sm.emission_enabled = true
	sm.emission = Color(1, 0.8, 0.25)
	sm.emission_energy_multiplier = 1.3
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	selected_ring.material_override = sm
	selected_ring.position = Vector3(0, 0.035, 0)
	selected_ring.visible = false
	add_child(selected_ring)

	_apply_pose(0.0)

func set_selected(on: bool) -> void:
	if is_instance_valid(selected_ring):
		selected_ring.visible = on and not dead_shown

# ---------------------------------------------------------------- animation

func sync(alpha: float, cam_distance: float, paused: bool, now: float) -> void:
	if unit == null:
		return
	if unit.corpse_slot == -2:
		visible = false
		return
	var p: Vector3 = unit.prev_pos.lerp(unit.pos, alpha)
	position = p
	var yaw: float = lerp_angle(unit.prev_yaw, unit.yaw, alpha)
	rotation.y = yaw
	if unit.dead:
		dead_shown = true
		if is_instance_valid(selected_ring):
			selected_ring.visible = false
	# the AK-47 soldier carries a real AKM model up close; far away the cheap
	# box keeps 100+ soldiers affordable
	if unit.key == "ak47_soldier" and not unit.dead:
		if cam_distance < 24.0:
			_show_akm(true)
		elif cam_distance > 31.0:
			_show_akm(false)
	# level of detail: distant soldiers do not need 60 Hz posing
	var interval = 0.0
	if cam_distance > 34.0:
		interval = 0.09
	elif cam_distance > 20.0:
		interval = 0.045
	if paused:
		return
	if unit.anim_t - _last_pose_t < 0.0001 and unit.death_t == 0.0:
		return
	if interval > 0.0 and unit.anim_t - _last_pose_t < interval:
		return
	_last_pose_t = unit.anim_t
	_apply_pose(now)

func _show_akm(on: bool) -> void:
	if on and akm == null:
		var node: Node3D = AKM_SCENE.instantiate()
		node.scale = Vector3.ONE * AKM_SCALE
		node.rotation_degrees = Vector3(0, 180, 0)
		node.position = Vector3(0.0, -0.05, -0.12)
		gun.add_child(node)
		akm = node
		gun.mesh = null
	elif not on and akm != null:
		akm.queue_free()
		akm = null
		gun.mesh = gun_mesh

func _apply_pose(now: float) -> void:
	var u = unit
	var t: float = u.anim_t
	var walk: float = u.walk
	var aiming: bool = (not u.dead) and u.target != null
	var phase: float = t * 7.6 + u.seed
	var breath: float = sin(t * 1.9 + u.seed) * 1.1

	for i in ORDER.size():
		_angles[i] = Vector3.ZERO
	_root_q = Quaternion.IDENTITY
	_root_off = Vector3.ZERO

	# --- legs
	var swing: float = sin(phase) * 27.0 * walk
	_angles[IDX["thigh_l"]] = Vector3(swing, 0, 0)
	_angles[IDX["thigh_r"]] = Vector3(-swing, 0, 0)
	var lift_l: float = maxf(0.0, sin(phase + 1.2)) * 34.0 * walk
	var lift_r: float = maxf(0.0, sin(phase + 1.2 + PI)) * 34.0 * walk
	_angles[IDX["shin_l"]] = Vector3(-lift_l, 0, 0)
	_angles[IDX["shin_r"]] = Vector3(-lift_r, 0, 0)
	_angles[IDX["foot_l"]] = Vector3(lift_l * 0.35 - swing * 0.18, 0, 0)
	_angles[IDX["foot_r"]] = Vector3(lift_r * 0.35 + swing * 0.18, 0, 0)
	_root_off.y = -absf(sin(phase)) * 0.035 * walk

	# --- crawl: a barely-alive soldier drags itself low, one arm pulling
	if u.crawl > 0.2:
		var cr: float = clampf(u.crawl, 0.0, 1.0)
		var pull: float = sin(phase) * 22.0 * cr
		_angles[IDX["thigh_l"]] = Vector3(14.0 * cr + pull * 0.25, 0, -4.0 * cr)
		_angles[IDX["thigh_r"]] = Vector3(10.0 * cr - pull * 0.25, 0, 4.0 * cr)
		_angles[IDX["shin_l"]] = Vector3(-20.0 * cr, 0, 0)
		_angles[IDX["shin_r"]] = Vector3(-13.0 * cr, 0, 0)
		_angles[IDX["foot_l"]] = Vector3(8.0 * cr, 0, 0)
		_angles[IDX["foot_r"]] = Vector3(5.0 * cr, 0, 0)
		_angles[IDX["torso"]] = _angles[IDX["torso"]] + Vector3(64.0 * cr, 0, 3.0 * cr)
		_angles[IDX["head"]] = _angles[IDX["head"]] + Vector3(-50.0 * cr, 0, 0)
		_angles[IDX["upperarm_l"]] = Vector3(84.0 * cr + pull, 0, 16.0 * cr)
		_angles[IDX["forearm_l"]] = Vector3(34.0 * cr, 0, -8.0 * cr)
		_angles[IDX["upperarm_r"]] = Vector3(76.0 * cr - pull, 0, -12.0 * cr)
		_angles[IDX["forearm_r"]] = Vector3(40.0 * cr, 0, 0)
		_root_off.y -= 0.84 * cr

	# --- a hurt leg drags: shorter swing, less lift, a roll in the step
	var limp: float = u.leg_hurt
	if limp > 0.01:
		var drag: float = 1.0 - 0.6 * limp
		_angles[IDX["thigh_l"]] = Vector3(swing * drag, 0.0, 3.0 * limp)
		_angles[IDX["shin_l"]] = Vector3(-lift_l * drag, 0, 0)
		_angles[IDX["foot_l"]] = Vector3(lift_l * 0.2, 0, 0)
		_angles[IDX["torso"]] = _angles[IDX["torso"]] + Vector3(6.0 * limp, 0.0, 5.0 * limp * sin(phase))

	# --- crouch: knees fold, hips drop, chest comes forward over the knees
	if u.crouch > 0.01:
		var c: float = clampf(u.crouch, 0.0, 1.0)
		_angles[IDX["thigh_l"]] = _angles[IDX["thigh_l"]] + Vector3(52.0 * c, 0, -4.0 * c)
		_angles[IDX["thigh_r"]] = _angles[IDX["thigh_r"]] + Vector3(52.0 * c, 0, 4.0 * c)
		_angles[IDX["shin_l"]] = _angles[IDX["shin_l"]] + Vector3(-76.0 * c, 0, 0)
		_angles[IDX["shin_r"]] = _angles[IDX["shin_r"]] + Vector3(-76.0 * c, 0, 0)
		_angles[IDX["foot_l"]] = _angles[IDX["foot_l"]] + Vector3(24.0 * c, 0, 0)
		_angles[IDX["foot_r"]] = _angles[IDX["foot_r"]] + Vector3(24.0 * c, 0, 0)
		_angles[IDX["torso"]] = _angles[IDX["torso"]] + Vector3(14.0 * c, 0, 0)
		_angles[IDX["head"]] = _angles[IDX["head"]] + Vector3(-12.0 * c, 0, 0)
		_root_off.y -= 0.44 * c

	# --- torso and head
	var lean: float = -5.0 if aiming else 0.0
	_angles[IDX["torso"]] = Vector3(lean + breath * 0.5, 0, sin(phase) * 1.2 * walk)
	_angles[IDX["head"]] = Vector3(-breath * 0.4, 0, 0)
	_root_off.y += breath * 0.0016

	# --- arms
	# the chest leans forward when crouched; keep the rifle level by taking
	# that lean back out of the shoulders
	var crouch_lean: float = 14.0 * clampf(u.crouch, 0.0, 1.0)
	if aiming:
		# both hands up on the weapon, rifle shouldered
		var kick: float = 0.0
		if u.muzzle_t > 0.0:
			kick = u.muzzle_t / 0.055 * 5.0
		var sway_aim: float = sin(t * 1.4 + u.seed) * 0.8
		if u.arm_hurt >= 0.5:
			# one arm is done: the good arm holds the rifle alone, the other hangs
			var bad: String = "l" if u.arm_side == "l" else "r"
			var good: String = "r" if bad == "l" else "l"
			var gs: float = -1.0 if good == "r" else 1.0
			_angles[IDX["upperarm_" + good]] = Vector3(72.0 - kick * 0.8 - crouch_lean, 8.0 * gs, -10.0 * gs)
			_angles[IDX["forearm_" + good]] = Vector3(46.0 + kick, 0, 0)
			_angles[IDX["hand_" + good]] = Vector3(0, 0, 8.0 * gs)
			_angles[IDX["upperarm_" + bad]] = Vector3(6.0, 0, 4.0 * -gs)
			_angles[IDX["forearm_" + bad]] = Vector3(10.0, 0, 0)
			_angles[IDX["hand_" + bad]] = Vector3.ZERO
		else:
			_angles[IDX["upperarm_r"]] = Vector3(78.0 - kick * 0.8 - crouch_lean, -10.0, -14.0)
			_angles[IDX["forearm_r"]] = Vector3(38.0 + kick, 0, 0)
			_angles[IDX["hand_r"]] = Vector3(0, 0, 10.0)
			_angles[IDX["upperarm_l"]] = Vector3(70.0 - kick * 0.5 - crouch_lean, 14.0, 22.0)
			_angles[IDX["forearm_l"]] = Vector3(66.0, 0, -18.0)
			_angles[IDX["hand_l"]] = Vector3(0, 0, 0)
		_angles[IDX["torso"]] += Vector3(0, u.aim * -7.0, 0)
		_angles[IDX["head"]] += Vector3(0, u.aim * -10.0, sway_aim * 0.3)
		_root_off.y -= 0.025
	else:
		var arm_swing: float = sin(phase + PI) * 18.0 * walk
		_angles[IDX["upperarm_l"]] = Vector3(arm_swing, 0, 6.0)
		_angles[IDX["upperarm_r"]] = Vector3(-arm_swing, 0, -6.0)
		_angles[IDX["forearm_l"]] = Vector3(absf(arm_swing) * 0.6 + 6.0, 0, 0)
		_angles[IDX["forearm_r"]] = Vector3(absf(arm_swing) * 0.6 + 6.0, 0, 0)

	# --- reload: the right hand leaves the grip, works the magazine and the
	# charging handle while the left hand keeps the rifle up
	if u.reload_t > 0.0:
		var dur: float = maxf(0.2, u.reload_dur)
		var p: float = clampf(1.0 - u.reload_t / dur, 0.0, 1.0)
		var dip: float = sin(clampf(p * 1.1, 0.0, 1.0) * PI)
		var rack: float = clampf((p - 0.72) / 0.28, 0.0, 1.0)
		var ratt: float = sin(rack * PI)
		_angles[IDX["upperarm_l"]] = Vector3(66.0 - 6.0 * dip - crouch_lean, 16.0, 24.0)
		_angles[IDX["forearm_l"]] = Vector3(74.0 - 4.0 * dip, 0, -20.0)
		_angles[IDX["hand_l"]] = Vector3(0, 0, 0)
		_angles[IDX["upperarm_r"]] = Vector3(44.0 + 26.0 * dip - 10.0 * ratt - crouch_lean, -14.0, -16.0)
		_angles[IDX["forearm_r"]] = Vector3(64.0 - 24.0 * dip + 18.0 * ratt, 0, 0)
		_angles[IDX["hand_r"]] = Vector3(0, -10.0 * dip, 14.0)
		_angles[IDX["torso"]] += Vector3(6.0 * dip, 8.0 * dip, 0)
		_angles[IDX["head"]] += Vector3(14.0 * dip, 6.0 * dip, 0)
		_root_off.y -= 0.03 * dip

	# --- hit flinch
	var since_hit: float = now - u.hit_t
	if since_hit < 0.28:
		var k: float = (1.0 - since_hit / 0.28)
		var local: Vector3 = Basis(Vector3.UP, -u.yaw) * u.hit_dir
		_angles[IDX["torso"]] += Vector3(local.z * 9.0 * k, 0, -local.x * 7.0 * k)
		_angles[IDX["head"]] += Vector3(local.z * 12.0 * k, 0, -local.x * 9.0 * k)
		match u.hit_zone:
			"head":
				# the head snaps away and the knees give a little
				_angles[IDX["head"]] += Vector3(local.z * 26.0 * k, local.x * 18.0 * k, -local.x * 14.0 * k)
				_root_off.y -= 0.05 * k
			"arm":
				# the hit arm flies out and the rifle dips
				var side: String = "r" if u.arm_side != "l" else "l"
				_angles[IDX["upperarm_" + side]] += Vector3(-42.0 * k, 16.0 * k, -24.0 * k if side == "r" else 24.0 * k)
				_angles[IDX["forearm_" + side]] += Vector3(-18.0 * k, 0, 0)
			"legs":
				# the leg buckles under the step
				_angles[IDX["thigh_l"]] += Vector3(26.0 * k, 0, 0)
				_angles[IDX["shin_l"]] += Vector3(-34.0 * k, 0, 0)
				_root_off.y -= 0.13 * k

	# --- death collapse
	if u.dead:
		var k: float = clampf(u.death_t / 0.72, 0.0, 1.0)
		var ease = k * k * (3.0 - 2.0 * k)
		var local_fall: Vector3 = Basis(Vector3.UP, -u.yaw) * u.fall_dir
		local_fall.y = 0.0
		if local_fall.length() < 0.01:
			local_fall = Vector3.FORWARD
		local_fall = local_fall.normalized()
		var axis: Vector3 = Vector3.UP.cross(local_fall).normalized()
		var tip: float = deg_to_rad(86.0) * ease
		_root_q = Quaternion(axis, tip)
		# hips settle to the floor
		_root_off.y = -0.86 * ease
		# limbs go loose
		_angles[IDX["thigh_l"]] = Vector3(swing * 0.2 + 16.0 * ease, 0, 8.0 * ease)
		_angles[IDX["thigh_r"]] = Vector3(-swing * 0.2 + 8.0 * ease, 0, -10.0 * ease)
		_angles[IDX["shin_l"]] = Vector3(-26.0 * ease, 0, 0)
		_angles[IDX["shin_r"]] = Vector3(-14.0 * ease, 0, 0)
		_angles[IDX["upperarm_l"]] = Vector3(40.0 * ease, 0, 34.0 * ease)
		_angles[IDX["upperarm_r"]] = Vector3(28.0 * ease, 0, -30.0 * ease)
		_angles[IDX["forearm_l"]] = Vector3(30.0 * ease, 0, 0)
		_angles[IDX["forearm_r"]] = Vector3(24.0 * ease, 0, 0)
		_angles[IDX["torso"]] = Vector3(-4.0 * ease, 0, 3.0 * ease)
		_angles[IDX["head"]] = Vector3(10.0 * ease, 12.0 * ease, 0)
		if is_instance_valid(gun):
			gun.visible = false
		_solve_and_apply()
		return

	_solve_and_apply()
	if is_instance_valid(gun):
		gun.visible = true
		# the weapon rides in the right hand and points where the soldier faces
		var one_arm: bool = aiming and u.arm_hurt >= 0.5
		var reloading: bool = u.reload_t > 0.0
		var holding: String = "hand_r"
		if reloading:
			holding = "hand_l"
		elif one_arm and u.arm_side == "r":
			holding = "hand_l"
		var side: float = 1.0 if holding == "hand_l" else -1.0
		var hand: Vector3 = _xf[IDX[holding]].origin
		var low: float = 0.0 if aiming else 0.04
		var tilt: float = -0.12 if aiming else -0.30
		var kick: float = 0.0
		if u.muzzle_t > 0.0:
			kick = u.muzzle_t / 0.055 * 0.03
		var roll: float = 0.0
		if reloading:
			var rp: float = clampf(1.0 - u.reload_t / maxf(0.2, u.reload_dur), 0.0, 1.0)
			roll = 0.55 * sin(clampf(rp * 1.1, 0.0, 1.0) * PI)
		gun.transform = Transform3D(
			Basis.from_euler(Vector3(tilt, 0.0, roll)),
			hand + Vector3(0.03 * side, 0.04 - low, -0.06 + kick))

# ---------------------------------------------------------------- forward kinematics

var _xf: Array[Transform3D] = []

func _solve_and_apply() -> void:
	if _xf.is_empty():
		_xf.resize(ORDER.size())
	var rb = Basis(_root_q)
	_xf[0] = Transform3D(rb, _hip + _root_off + rb * (_rest[0] - _hip))
	parts[0].transform = _xf[0]
	for i in range(1, ORDER.size()):
		var q = Basis.from_euler(_angles[i] * (PI / 180.0))
		var p: int = _parent_idx[i]
		var pt: Transform3D = _xf[p]
		_xf[i] = pt * Transform3D(q, _piv[i] - _rest[p] + q * (_rest[i] - _piv[i]))
		parts[i].transform = _xf[i]

# ---------------------------------------------------------------- wounds

## Punch a bullet hole into the body at `world_point`, facing `dir`.
## The hole is three layers on the part itself: a dark core, a bruised ring and
## a streak of blood running down the body, so it stays readable at gameplay
## distance instead of being a two-pixel smudge.
func add_wound(part_name: String, world_point: Vector3, dir: Vector3) -> void:
	if not IDX.has(part_name):
		return
	var idx: int = IDX[part_name]
	var part: MeshInstance3D = parts[idx]
	if part == null:
		return
	var inv: Transform3D = part.transform.affine_inverse()
	var local: Vector3 = inv * world_point
	# outward surface normal, in the part's own space
	var n: Vector3 = part.transform.basis.inverse() * -dir
	if n.length() < 0.01:
		n = Vector3.FORWARD
	n = n.normalized()
	# A shot is reported against the body capsule, not the mesh, so the raw
	# point can sit inside the limb or behind the vest. Project it onto the
	# surface of the part along the shot direction and lift it clear, so the
	# hole is always on the outside where it can be seen.
	local = _surface_point(part, local, n)
	var s := randf_range(0.05, 0.07)
	_wound_layer(part, local + n * 0.016, n, Vector2(s, s), _mat_wound())
	_wound_layer(part, local + n * 0.010, n, Vector2(s * 1.9, s * 1.9), _mat_blood_stain())
	# blood runs down from the hole; the world down vector projected onto the
	# part surface gives the streak direction
	# blood only runs on the big parts; on a forearm or a head a streak just
	# adds meshes nobody can see
	var big: bool = part_name == "torso" or part_name == "thigh_l" or part_name == "thigh_r"
	var down_world := Vector3.DOWN
	var down: Vector3 = part.transform.basis.inverse() * down_world
	down = (down - n * down.dot(n))
	if big and down.length() > 0.05:
		down = down.normalized()
		# two narrowing segments read as a run of blood rather than a painted bar
		var run := s * 0.62
		var at: Vector3 = local + n * 0.008 + down * (s * 0.9)
		for seg in 2:
			var w := MeshInstance3D.new()
			var sq := QuadMesh.new()
			var wide: float = s * (0.8 if seg == 0 else 0.55)
			sq.size = Vector2(wide, run)
			w.mesh = sq
			w.material_override = _mat_blood_stain()
			w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			w.transform = Transform3D(Basis.looking_at(-n, -down), at)
			part.add_child(w)
			_wounds.append(w)
			at += down * run
	while _wounds.size() > WOUND_CAP:
		var old = _wounds.pop_front()
		if is_instance_valid(old):
			old.queue_free()

## Push a point in part space out to the part's surface along `n`.
func _surface_point(part: MeshInstance3D, at: Vector3, n: Vector3) -> Vector3:
	var box: AABB = part.get_aabb()
	var half: Vector3 = box.size * 0.5
	var c: Vector3 = box.get_center()
	var rel: Vector3 = at - c
	var tang: Vector3 = rel - n * rel.dot(n)
	for a in 3:
		tang[a] = clampf(tang[a], -half[a] * 0.82, half[a] * 0.82)
	# how far the box surface is from the centre along n
	var reach := INF
	for a in 3:
		if absf(n[a]) > 0.0001:
			reach = minf(reach, half[a] / absf(n[a]))
	if reach == INF:
		reach = 0.0
	# lift just enough to clear the shell; a fat limb does not need the same
	# clearance as the torso, and too much makes the hole look like it floats
	var lift: float = clampf(0.006 + reach * 0.09, 0.008, 0.024)
	return c + tang + n * (reach + lift)

func _wound_layer(parent: Node3D, at: Vector3, n: Vector3, size: Vector2, mat: Material) -> void:
	var w = MeshInstance3D.new()
	var q = QuadMesh.new()
	q.size = size
	w.mesh = q
	w.material_override = mat
	w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var up = Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT
	w.transform = Transform3D(Basis.looking_at(-n, up), at)
	parent.add_child(w)
	_wounds.append(w)

