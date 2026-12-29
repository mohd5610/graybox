extends Node3D
## One soldier on screen: the shared Rthro R15 body, tinted blue or red, posed
## procedurally from the simulation state (walk, aim, flinch, collapse). Poses
## are driven by the simulation clock, so pausing freezes the animation too.

const MODEL_JSON = "res://assets/rthro/model.json"
const AKM_SCENE = preload("res://assets/akm/akm.fbx")
const AKM_SCALE = 1.0
const PARTS_DIR = "res://assets/rthro/parts/"

## The rifle lives in the chest's frame, so it shoulders, breathes and recoils
## with the body. Positions are in the body's rest space (world units, metres).
const RIFLE_AIM_POS = Vector3(-0.116, 1.377, -0.202)
const RIFLE_AIM_ROT = Vector3(-3.0, 4.0, -7.0)
const RIFLE_LOW_POS = Vector3(-0.128, 1.268, -0.196)
const RIFLE_LOW_ROT = Vector3(-24.0, 12.0, -16.0)
## Grip and support points in rifle space: -Z points at the muzzle.
const GRIP_POINT = Vector3(0.0, -0.070, 0.012)
const FORE_POINT = Vector3(0.0, -0.020, -0.205)
const MAG_POINT = Vector3(0.002, -0.165, -0.028)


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
		# a dyed combat cloth, not a neon toy: still clearly blue / red, matte,
		# with a thin team-tinted rim so the silhouette reads on gray walls
		m.albedo_color = Color(0.13, 0.28, 0.62) if team == "blue" else Color(0.64, 0.15, 0.16)
		m.roughness = 0.78
		m.metallic = 0.0
		m.metallic_specular = 0.28
		m.rim_enabled = true
		m.rim = 0.45
		m.rim_tint = 0.55
		_mats[key] = m
	return _mats[key]

static func _mat_gear(team: String) -> StandardMaterial3D:
	var key = "gear_" + team
	if not _mats.has(key):
		var m = StandardMaterial3D.new()
		# webbing and armour: darker than the uniform, a shade of the team colour
		m.albedo_color = Color(0.075, 0.10, 0.165) if team == "blue" else Color(0.165, 0.075, 0.085)
		m.roughness = 0.86
		m.metallic = 0.0
		m.metallic_specular = 0.34
		m.rim_enabled = true
		m.rim = 0.35
		m.rim_tint = 0.40
		_mats[key] = m
	return _mats[key]

## White-painted rifle. The AKM's surfaces are named after their texture set,
## so the furniture (stock and handguard) gets a slightly warmer, matte white
## and the steel gets a cooler, glossier white: a painted rifle, not a plastic
## one. Both stay bright so the weapon reads against the gray map.
static func _mat_gun_white(kind: String) -> StandardMaterial3D:
	var key = "gunwhite_" + kind
	if not _mats.has(key):
		var m = StandardMaterial3D.new()
		if kind == "wood":
			m.albedo_color = Color(0.88, 0.86, 0.81)
			m.roughness = 0.68
			m.metallic = 0.0
			m.metallic_specular = 0.26
		else:
			m.albedo_color = Color(0.85, 0.87, 0.90)
			m.roughness = 0.40
			m.metallic = 0.28
			m.metallic_specular = 0.60
		_mats[key] = m
	return _mats[key]

static func _mat_glove() -> StandardMaterial3D:
	if not _mats.has("glove"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.13, 0.125, 0.12)
		m.roughness = 0.82
		m.metallic_specular = 0.22
		_mats["glove"] = m
	return _mats["glove"]

static func _mat_skin() -> StandardMaterial3D:
	if not _mats.has("skin"):
		var m = StandardMaterial3D.new()
		# warmer than the mannequin beige so the face / neck read as skin
		m.albedo_color = Color(0.72, 0.53, 0.41)
		m.roughness = 0.64
		m.metallic_specular = 0.3
		_mats["skin"] = m
	return _mats["skin"]

static func _mat_dark() -> StandardMaterial3D:
	if not _mats.has("dark"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.055, 0.058, 0.065)
		m.roughness = 0.5
		m.metallic_specular = 0.45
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
		# nearly black so a hole reads on a bright blue or red uniform, and
		# matte so a light cannot turn it into a white glint
		m.albedo_color = Color(0.035, 0.008, 0.006)
		m.roughness = 0.85
		m.metallic_specular = 0.04
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_texture = _hole_tex()
		_mats["wound"] = m
	return _mats["wound"]

static func _mat_blood_stain() -> StandardMaterial3D:
	if not _mats.has("stain"):
		var m = StandardMaterial3D.new()
		m.albedo_color = Color(0.30, 0.016, 0.014)
		m.roughness = 0.62
		m.metallic_specular = 0.18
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
			# gloves: bare mannequin hands are the biggest "dummy" tell
			mi.material_override = _mat_glove()
		elif n.begins_with("thigh") or n.begins_with("shin"):
			mi.material_override = gear_mat
		elif n.begins_with("foot"):
			mi.material_override = _mat_dark()
		else:
			mi.material_override = body_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)
		parts.append(mi)
	_build_gear(gear_mat)

	# rifle / shotgun: a plain stand-in the pose code carries, replaced by the
	# real AKM model up close for the AK soldier
	gun = MeshInstance3D.new()
	var gm = BoxMesh.new()
	var is_shotgun: bool = u.key == "shotgun_soldier"
	if is_shotgun:
		gm.size = Vector3(0.075, 0.1, 0.62)
	else:
		# the box spans the same length as the model so the far LOD still reads
		gm.size = Vector3(0.062, 0.085, 0.80)
	gun.mesh = gm
	gun_mesh = gm
	gun.material_override = _mat_gun_white("metal") if not is_shotgun else _mat_dark()
	gun.position = Vector3(0.16, 1.3, -0.3)
	gun.rotation = Vector3(0, 0, 0)
	add_child(gun)
	# magazine block for silhouette
	var mag = MeshInstance3D.new()
	var mm = BoxMesh.new()
	mm.size = Vector3(0.05, 0.16, 0.1) if is_shotgun else Vector3(0.044, 0.15, 0.085)
	mag.mesh = mm
	mag.material_override = _mat_dark() if is_shotgun else _mat_gun_white("metal")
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

# ---------------------------------------------------------------- gear

## Bake several primitives into one mesh so a dressed soldier still costs only
## a handful of draw calls.
static func _merged(items: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for it in items:
		var m: Mesh = it[0]
		var xf: Transform3D = it[1]
		st.append_from(m, 0, xf)
	return st.commit()

## Helmet, plate carrier, belt, shoulder pads and knee pads, all sized from the
## body parts themselves so the kit sits on the mannequin instead of floating
## around it.
func _build_gear(gear_mat: Material) -> void:
	var hw: float = _size[IDX["head"]].x
	var hh: float = _size[IDX["head"]].y
	var hd: float = _size[IDX["head"]].z
	# --- helmet: a rounded shell with a brim and a night-vision mount
	var shell := SphereMesh.new()
	shell.radius = hw * 0.60
	shell.height = hh * 0.76
	shell.radial_segments = 14
	shell.rings = 8
	var brim := BoxMesh.new()
	brim.size = Vector3(hw * 1.02, 0.016, hd * 0.26)
	var nvg := BoxMesh.new()
	nvg.size = Vector3(0.026, 0.024, 0.030)
	var helmet := MeshInstance3D.new()
	helmet.mesh = _merged([
		[shell, Transform3D(Basis.IDENTITY, Vector3(0, hh * 0.26, 0.006))],
		[brim, Transform3D(Basis.IDENTITY, Vector3(0, hh * 0.10, -hd * 0.40))],
		[nvg, Transform3D(Basis.IDENTITY, Vector3(0, hh * 0.33, -hd * 0.36))],
	])
	helmet.material_override = gear_mat
	helmet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parts[IDX["head"]].add_child(helmet)
	# --- plate carrier: chest plate, three pouches, two shoulder straps
	var tw: float = _size[IDX["torso"]].x
	var th: float = _size[IDX["torso"]].y
	var td: float = _size[IDX["torso"]].z
	var plate := BoxMesh.new()
	plate.size = Vector3(tw * 0.80, th * 0.42, td * 0.98)
	var pouch := BoxMesh.new()
	pouch.size = Vector3(tw * 0.17, th * 0.13, td * 0.16)
	var strap := BoxMesh.new()
	strap.size = Vector3(tw * 0.11, th * 0.14, td * 0.90)
	# assault pack with a radio and whip antenna on the back: reads as a
	# soldier from behind / in silhouette, merged into the carrier mesh
	var pack := BoxMesh.new()
	pack.size = Vector3(tw * 0.58, th * 0.46, td * 0.30)
	var radio := BoxMesh.new()
	radio.size = Vector3(tw * 0.17, th * 0.20, td * 0.14)
	var whip := BoxMesh.new()
	whip.size = Vector3(0.010, th * 0.60, 0.010)
	var carrier := MeshInstance3D.new()
	carrier.mesh = _merged([
		[plate, Transform3D(Basis.IDENTITY, Vector3(0, th * 0.08, 0))],
		[pouch, Transform3D(Basis.IDENTITY, Vector3(-tw * 0.24, th * 0.02, -td * 0.52))],
		[pouch, Transform3D(Basis.IDENTITY, Vector3(0.0, th * 0.02, -td * 0.53))],
		[pouch, Transform3D(Basis.IDENTITY, Vector3(tw * 0.24, th * 0.02, -td * 0.52))],
		[strap, Transform3D(Basis.IDENTITY, Vector3(-tw * 0.30, th * 0.32, 0))],
		[strap, Transform3D(Basis.IDENTITY, Vector3(tw * 0.30, th * 0.32, 0))],
		[pack, Transform3D(Basis.IDENTITY, Vector3(0.0, th * 0.10, td * 0.58))],
		[radio, Transform3D(Basis.IDENTITY, Vector3(tw * 0.20, th * 0.32, td * 0.72))],
		[whip, Transform3D(Basis.IDENTITY, Vector3(tw * 0.26, th * 0.72, td * 0.72))],
	])
	carrier.material_override = gear_mat
	carrier.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parts[IDX["torso"]].add_child(carrier)
	# --- belt with a buckle
	var pw: float = _size[IDX["pelvis"]].x
	var ph: float = _size[IDX["pelvis"]].y
	var pd: float = _size[IDX["pelvis"]].z
	var band := BoxMesh.new()
	band.size = Vector3(pw * 0.99, 0.050, pd * 0.99)
	var buckle := BoxMesh.new()
	buckle.size = Vector3(0.048, 0.038, 0.014)
	var belt := MeshInstance3D.new()
	belt.mesh = _merged([
		[band, Transform3D(Basis.IDENTITY, Vector3(0, ph * 0.40, 0))],
		[buckle, Transform3D(Basis.IDENTITY, Vector3(0, ph * 0.40, -pd * 0.50))],
	])
	belt.material_override = _mat_dark()
	belt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parts[IDX["pelvis"]].add_child(belt)
	# --- shoulder pads and knee pads
	var uw: float = _size[IDX["upperarm_r"]].x
	var uh: float = _size[IDX["upperarm_r"]].y
	var ud: float = _size[IDX["upperarm_r"]].z
	var pad := BoxMesh.new()
	pad.size = Vector3(uw * 0.82, uh * 0.14, ud * 0.78)
	var pad_mi := MeshInstance3D.new()
	pad_mi.mesh = pad
	pad_mi.material_override = gear_mat
	pad_mi.position = Vector3(0, uh * 0.32, 0)
	parts[IDX["upperarm_l"]].add_child(pad_mi)
	var pad_r := MeshInstance3D.new()
	pad_r.mesh = pad
	pad_r.material_override = gear_mat
	pad_r.position = Vector3(0, uh * 0.32, 0)
	parts[IDX["upperarm_r"]].add_child(pad_r)
	var sw: float = _size[IDX["shin_r"]].x
	var sh: float = _size[IDX["shin_r"]].y
	var sd: float = _size[IDX["shin_r"]].z
	var knee := BoxMesh.new()
	knee.size = Vector3(sw * 0.86, sh * 0.20, sd * 0.62)
	var knee_l := MeshInstance3D.new()
	knee_l.mesh = knee
	knee_l.material_override = gear_mat
	knee_l.position = Vector3(0, sh * 0.30, -sd * 0.16)
	parts[IDX["shin_l"]].add_child(knee_l)
	var knee_r := MeshInstance3D.new()
	knee_r.mesh = knee
	knee_r.material_override = gear_mat
	knee_r.position = Vector3(0, sh * 0.30, -sd * 0.16)
	parts[IDX["shin_r"]].add_child(knee_r)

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
		_paint_gun_white(node)
		gun.add_child(node)
		akm = node
		gun.mesh = null
	elif not on and akm != null:
		akm.queue_free()
		akm = null
		gun.mesh = gun_mesh

## The rifle is white, so repaint every surface of the model. The AKM names its
## surfaces after their texture set, which lets the wood furniture stay a warm
## matte white while the steel reads as painted metal.
static func _paint_gun_white(root: Node) -> void:
	for c in root.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			var mi := c as MeshInstance3D
			var kind := "metal"
			if mi.mesh.get_surface_count() > 0:
				var sm = mi.mesh.surface_get_material(0)
				if sm != null:
					var nm := String(sm.resource_name)
					if nm == "wStock" or nm == "wHg":
						kind = "wood"
			mi.material_override = _mat_gun_white(kind)
		_paint_gun_white(c)

func _apply_pose(now: float) -> void:
	var u = unit
	var t: float = u.anim_t
	var walk: float = u.walk
	var aiming: bool = (not u.dead) and u.target != null
	var phase: float = t * 7.6 + u.seed
	var breath: float = sin(t * 1.9 + u.seed) * 1.1
	# idle life: a slow weight shift while standing still (steadier when
	# aiming), and a soft head drift so a soldier at rest is never frozen
	var alive: float = (1.0 - minf(walk, 1.0)) * (1.0 - 0.55 * clampf(u.aim, 0.0, 1.0))
	var shift: float = sin(t * 0.62 + u.seed * 2.3)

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
	# hips drop over the planted foot and sway with the standing weight shift
	_root_off.y = -absf(sin(phase)) * 0.035 * walk
	_root_off.x = shift * 0.018 * alive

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
	# at ease the head drifts side to side as if scanning the street; walking
	# it mostly faces ahead with a light glance; aiming it is steady
	var look_yaw: float = sin(t * 0.41 + u.seed * 1.7) * (14.0 * alive if not aiming else 0.0)
	if not aiming and walk > 0.25:
		look_yaw = sin(t * 0.41 + u.seed * 1.7) * 5.0
	# the chest twists opposite the legs, rolls against the hips and sways
	# with the standing weight shift, so the upper body is never frozen
	_angles[IDX["torso"]] = Vector3(
		lean + breath * 0.5,
		sin(phase) * 4.0 * walk + look_yaw * 0.25,
		-sin(phase) * 1.8 * walk + shift * 1.5 * alive + breath * 0.25)
	_angles[IDX["head"]] = Vector3(-breath * 0.4 - shift * 0.6 * alive, look_yaw, -shift * 0.4 * alive)
	_root_off.y += breath * 0.0016

	# --- arms
	# arms are solved onto the rifle at the end of the pose, so nothing to do
	# here beyond keeping the chest leaning into the weapon while aiming
	var crouch_lean: float = 14.0 * clampf(u.crouch, 0.0, 1.0)
	var kick: float = 0.0
	if u.muzzle_t > 0.0:
		kick = clampf(u.muzzle_t / 0.055, 0.0, 1.4)
	if aiming:
		# breathing shows in the shoulders as a slow, small sway of the aim
		var aim_sway: float = sin(t * 0.95 + u.seed * 1.3) * u.aim
		_angles[IDX["torso"]] += Vector3(-1.2 * u.aim, u.aim * -7.0, aim_sway * 0.7)
		_angles[IDX["head"]] += Vector3(-0.6 * u.aim, u.aim * -10.0, sin(t * 1.4 + u.seed) * 0.24 + aim_sway * 0.3)
		_root_off.y -= 0.025

	# --- reload: the right hand leaves the grip for the magazine while the left
	# hand keeps the rifle up; the solver places both hands on those targets
	if u.reload_t > 0.0:
		var dur: float = maxf(0.2, u.reload_dur)
		var p: float = clampf(1.0 - u.reload_t / dur, 0.0, 1.0)
		var dip: float = sin(clampf(p * 1.1, 0.0, 1.0) * PI)
		_angles[IDX["torso"]] += Vector3(6.0 * dip, 8.0 * dip, 0)
		_angles[IDX["head"]] += Vector3(14.0 * dip, 6.0 * dip, 0)
		_root_off.y -= 0.03 * dip

	# --- hit flinch (snaps hard on the hit, eases out over a third of a second)
	var since_hit: float = now - u.hit_t
	if since_hit < 0.34:
		var hk: float = clampf(1.0 - since_hit / 0.34, 0.0, 1.0)
		var k: float = hk * sqrt(hk)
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
			_:
				# torso: the chest caves over the round and the stance dips
				_angles[IDX["torso"]] += Vector3(local.z * 8.0 * k, 0, -local.x * 5.0 * k)
				_angles[IDX["thigh_l"]] += Vector3(14.0 * k, 0, 0)
				_angles[IDX["thigh_r"]] += Vector3(8.0 * k, 0, 0)
				_angles[IDX["shin_l"]] += Vector3(-18.0 * k, 0, 0)
				_angles[IDX["shin_r"]] += Vector3(-10.0 * k, 0, 0)
				_root_off.y -= 0.06 * k

	# --- death collapse: the knees give first, then the body tips over,
	# drops onto the floor and the limbs go loose
	if u.dead:
		var k: float = clampf(u.death_t / 0.76, 0.0, 1.0)
		var ease = k * k * (3.0 - 2.0 * k)
		var drop: float = 1.0 - pow(1.0 - k, 2.2)
		var buckle: float = sin(clampf(k / 0.45, 0.0, 1.0) * PI)
		var local_fall: Vector3 = Basis(Vector3.UP, -u.yaw) * u.fall_dir
		local_fall.y = 0.0
		if local_fall.length() < 0.01:
			local_fall = Vector3.FORWARD
		local_fall = local_fall.normalized()
		var axis: Vector3 = Vector3.UP.cross(local_fall).normalized()
		var tip: float = deg_to_rad(86.0) * ease
		_root_q = Quaternion(axis, tip)
		# hips settle to the floor
		_root_off.y = -0.86 * drop
		# limbs go loose
		_angles[IDX["thigh_l"]] = Vector3(swing * 0.2 + 16.0 * ease + 10.0 * buckle, 0, 8.0 * ease)
		_angles[IDX["thigh_r"]] = Vector3(-swing * 0.2 + 8.0 * ease + 6.0 * buckle, 0, -10.0 * ease)
		_angles[IDX["shin_l"]] = Vector3(-26.0 * ease - 16.0 * buckle, 0, 0)
		_angles[IDX["shin_r"]] = Vector3(-14.0 * ease - 10.0 * buckle, 0, 0)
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
		_hold_weapon(aiming, kick)
		gun.visible = not u.dead and u.crawl <= 0.2
		_solve_and_apply()

# ---------------------------------------------------------------- weapon hold

## Shoulder the rifle (aiming) or carry it low (walking), then solve both hands
## onto it. The rifle rides in the chest's frame, so it follows the breathing,
## the crouch, the flinch and the recoil of the body it is pressed against.
func _hold_weapon(aiming: bool, kick: float) -> void:
	var u = unit
	var t: float = u.anim_t
	var phase: float = t * 7.6 + u.seed
	var w: float = 1.0 if aiming else 0.0
	var pos: Vector3 = RIFLE_LOW_POS.lerp(RIFLE_AIM_POS, w)
	var rot_e: Vector3 = RIFLE_LOW_ROT.lerp(RIFLE_AIM_ROT, w)
	# low carry: the rifle bobs with each step and sways with the breath;
	# shouldered: a small slow drift that steadies as the sight comes up
	var low_w: float = 1.0 - w
	pos.y += (sin(t * 1.9 + u.seed) * 0.005 + sin(phase * 2.0 + 0.6) * 0.009 * u.walk) * low_w
	pos.x += sin(t * 0.9 + u.seed * 1.4) * 0.004 * w
	rot_e.x += sin(phase * 2.0 + 0.6) * 1.6 * u.walk * low_w
	rot_e.z += sin(t * 0.9 + u.seed * 1.4) * 0.8 * w
	# recoil: a quick hard kick that recovers as muzzle_t decays
	pos.z += 0.024 * kick
	rot_e.x += 3.4 * kick
	var b := Basis.from_euler(Vector3(deg_to_rad(rot_e.x), deg_to_rad(rot_e.y), deg_to_rad(rot_e.z)))
	# the chest's frame maps centred part space, so a rest-space point P sits at
	# chest_origin + chest_basis * (P - chest_rest)
	var tq: Transform3D = _xf[IDX["torso"]]
	gun.transform = Transform3D(tq.basis * b, tq.origin + tq.basis * (pos - _rest[IDX["torso"]]))
	if u.crawl > 0.2:
		return
	var grip: Vector3 = gun.transform * GRIP_POINT
	var fore: Vector3 = gun.transform * FORE_POINT
	var magp: Vector3 = gun.transform * MAG_POINT
	if aiming and u.arm_hurt >= 0.5:
		# one arm is wrecked: the good hand holds the rifle alone, the other hangs
		var bad: String = "l" if u.arm_side == "l" else "r"
		var good: String = "r" if bad == "l" else "l"
		var gs: float = -1.0 if good == "r" else 1.0
		_ik_arm(good, grip if good == "r" else fore, Vector3(-0.55 * gs, -0.6, 0.18))
		_angles[IDX["upperarm_" + bad]] = Vector3(8.0, 0, 5.0 * -gs)
		_angles[IDX["forearm_" + bad]] = Vector3(14.0, 0, 0)
		_angles[IDX["hand_" + bad]] = Vector3.ZERO
		return
	if u.reload_t > 0.0:
		_ik_arm("l", fore, Vector3(0.6, -0.42, 0.2))
		_ik_arm("r", magp, Vector3(-0.6, -0.5, 0.2))
		return
	_ik_arm("r", grip, Vector3(-0.6, -0.55, 0.15))
	_ik_arm("l", fore, Vector3(0.6, -0.45, 0.2))

## Two-bone solver: put the hand of `side` on `target`, with the elbow pushed
## toward `pole_off`. Cheaper than posing arms by hand and it keeps the grip
## exact through crouches, flinches and reloads.
func _ik_arm(side: String, target: Vector3, pole_off: Vector3) -> void:
	var iu: int = IDX["upperarm_" + side]
	var ifo: int = IDX["forearm_" + side]
	var ih: int = IDX["hand_" + side]
	var shoulder: Vector3 = _xf[iu] * (_piv[iu] - _rest[iu])
	var u1: Vector3 = _piv[ifo] - _piv[iu]
	var u2: Vector3 = _rest[ih] - _piv[ifo]
	var l1: float = u1.length()
	var l2: float = u2.length()
	var to_t: Vector3 = target - shoulder
	var reach: float = clampf(to_t.length(), 0.1, l1 + l2 - 0.004)
	if to_t.length() < 0.0001:
		return
	var dir: Vector3 = to_t.normalized()
	var cos_a: float = clampf((l1 * l1 + reach * reach - l2 * l2) / (2.0 * l1 * reach), -1.0, 1.0)
	var bend_angle: float = acos(cos_a)
	var bend: Vector3 = pole_off - dir * pole_off.dot(dir)
	if bend.length() < 0.001:
		bend = dir.cross(Vector3.UP)
		if bend.length() < 0.001:
			bend = Vector3.RIGHT
	bend = bend.normalized()
	var elbow: Vector3 = shoulder + dir * (cos(bend_angle) * l1) + bend * (sin(bend_angle) * l1)
	var pb1: Basis = _xf[_parent_idx[iu]].basis
	var d1: Vector3 = (pb1.inverse() * (elbow - shoulder)).normalized()
	var q1 := Quaternion(u1.normalized(), d1)
	_angles[iu] = q1.get_euler() * (180.0 / PI)
	var pb2: Basis = pb1 * Basis(q1)
	var d2: Vector3 = (pb2.inverse() * (target - elbow)).normalized()
	var q2 := Quaternion(u2.normalized(), d2)
	_angles[ifo] = q2.get_euler() * (180.0 / PI)
	_angles[ih] = Vector3.ZERO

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

