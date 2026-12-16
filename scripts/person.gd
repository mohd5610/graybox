extends Node3D
## A gray humanoid built from jointed rigid bodies (Roblox-style Rthro dummy model).
##
## Every body part has its own health. Hits spray blood, leave wounds and
## make the dummy react. Destroyed limbs snap off; vital parts (head, torso,
## pelvis) kill.
##
## Motion is split in two phases:
##  - standing (kinematic): BodyAnimator poses the body every physics tick:
##    relaxed stance, breathing and sway, flinch tracks, impact springs on
##    the struck chain, attention toward the shooter, wound holding and
##    limping, with leg IK keeping the feet planted
##  - on the floor (physics): Jolt ragdoll with anatomical joint limits
##    (hinge knees and elbows) and MuscleDriver muscles: a knocked-down
##    person braces the fall with arms and tucks the head; on death the
##    muscle tone drains and the body crumples under gravity
## A survivor rolls into a get-up animation (GetupMotion) right where it lies.
##
## The meshes and joint pivots come from res://assets/rthro/model.json (baked
## from assets/rthro/T-Pose.fbx by tools/bake_rthro.gd).

signal died(person)

const Reactions := preload("res://scripts/dummy_reactions.gd")
const Rig := preload("res://scripts/body_rig.gd")
const Joints := preload("res://scripts/body_joints.gd")
const Animator := preload("res://scripts/body_animator.gd")
const Muscles := preload("res://scripts/muscle_driver.gd")
const Getup := preload("res://scripts/getup_motion.gd")

const SKIN_COLOR := Color(0.5, 0.51, 0.54)
const SKIN_DARK := Color(0.36, 0.37, 0.4)
const MODEL_JSON := "res://assets/rthro/model.json"
const PARTS_DIR := "res://assets/rthro/parts/"

# Gameplay template per part type; geometry (pos, size, pivot) comes from the model.
const PART_TEMPLATE := {
	"pelvis": {"hp": 110.0, "mass": 10.0, "parent": "", "vital": true, "shape": "box"},
	"torso": {"hp": 150.0, "mass": 22.0, "parent": "pelvis", "vital": true, "shape": "box"},
	"head": {"hp": 55.0, "mass": 4.2, "parent": "torso", "vital": true, "shape": "box"},
	"upperarm": {"hp": 50.0, "mass": 2.4, "parent": "torso", "vital": false, "shape": "capsule"},
	"forearm": {"hp": 42.0, "mass": 1.6, "parent": "upperarm", "vital": false, "shape": "capsule"},
	"hand": {"hp": 26.0, "mass": 0.6, "parent": "forearm", "vital": false, "shape": "box"},
	"thigh": {"hp": 72.0, "mass": 7.0, "parent": "pelvis", "vital": false, "shape": "capsule"},
	"shin": {"hp": 56.0, "mass": 4.0, "parent": "thigh", "vital": false, "shape": "capsule"},
	"foot": {"hp": 36.0, "mass": 1.1, "parent": "shin", "vital": false, "shape": "box"},
}

# Knockdown rules (damage after the part multiplier; one AKM round = 30 base)
const LEG_KNOCK_ACCUM := 50.0      # damage to one leg within the decay window
const LEG_KNOCK_HITS := 2          # or this many leg hits in a short time
const PELVIS_KNOCK_ACCUM := 45.0
const TORSO_KNOCK_ACCUM := 66.0    # two quick torso hits
const RECENT_DECAY := 14.0         # accumulated damage fades at this rate per second
const LEG_HIT_WINDOW := 2.5        # seconds in which leg hits count together
const DOWN_GETUP_DELAY := 2.2      # minimum seconds on the floor before getting up
const DOWN_SETTLE_SPEED := 0.35    # m/s: body counts as resting below this
const DOWN_FORCE_GETUP := 6.0      # get up even if still sliding after this long
const BRACE_TIME := 1.1            # seconds of protective reflexes while falling
const IMPACT_MIN_SPEED := 2.0      # m/s at which a body slam makes a sound
const IMPACT_SPLAT_SPEED := 3.0    # m/s for torso/head/pelvis to splat blood
const BULLET_IMPULSE := 5.6        # N*s, momentum of a 7.62x39 round (7.9 g at 715 m/s)

static var _wound_mat: StandardMaterial3D
static var _model: Dictionary = {}
static var _part_meshes: Dictionary = {}
static var _body_mat: PhysicsMaterial

var part_defs: Dictionary = {}
var parts: Dictionary = {}          # name -> RigidBody3D
var part_hp: Dictionary = {}        # name -> float
var part_destroyed: Dictionary = {} # name -> bool
var part_detached: Dictionary = {}  # name -> bool
var children_of: Dictionary = {}    # name -> Array[String]
var joints: Dictionary = {}         # child name -> Joint3D (HingeJoint3D / Generic6DOFJoint3D)
var ragdoll := false                # parts are simulated (floor phases)
var dead := false
var state := "idle"                 # idle | stagger | down | getup | dead
var can_get_up := true              # false once a leg is missing below the knee
var anim                            # BodyAnimator
var rig                             # BodyRig
var muscles                         # MuscleDriver
var getup                           # GetupMotion

var _skin_mat: StandardMaterial3D
var _recent_dmg := 0.0              # torso
var _pelvis_dmg := 0.0
var _leg_dmg := {"l": 0.0, "r": 0.0}
var _leg_hits := {"l": [], "r": []}
var _clock := 0.0
var _last_speed: Dictionary = {}
var _impact_cd := 0.0
var _prev_xf: Dictionary = {}       # kinematic transforms of the previous tick (global)
var _cur_xf: Dictionary = {}
var _phys_t := 0.0                  # time since the body went physical
var _rest_t := 0.0                  # time the body has been at rest on the floor
var _buckle := ""                   # leg that gave way
var _death_kind := ""               # "head" | "body"
var _temp_exceptions: Array = []    # [a, b] part-name pairs overlapping when going physical
var _temp_check := 0.0

func _init() -> void:
	_build_defs()

func _build_defs() -> void:
	if _model.is_empty():
		var f := FileAccess.open(MODEL_JSON, FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_model = parsed
	if _part_meshes.is_empty():
		for pname in _model.get("parts", {}):
			var res_path: String = PARTS_DIR + pname + ".res"
			if ResourceLoader.exists(res_path):
				_part_meshes[pname] = load(res_path)

	var parts_json: Dictionary = _model.get("parts", {})
	var joints_json: Dictionary = _model.get("joints", {})
	var names: Array = ["pelvis", "torso", "head"]
	for base in ["upperarm", "forearm", "hand", "thigh", "shin", "foot"]:
		for side in ["l", "r"]:
			names.append(base + "_" + side)
	var d := {}
	for pname in names:
		if not parts_json.has(pname):
			push_error("person: model.json is missing part " + pname)
			continue
		var base: String = pname.get_slice("_", 0)
		var t: Dictionary = PART_TEMPLATE[base]
		var pj: Dictionary = parts_json[pname]
		var size := Vector3(pj.size[0], pj.size[1], pj.size[2])
		var parent: String = t.parent
		if parent in ["upperarm", "forearm", "thigh", "shin"]:
			parent = parent + "_" + pname.get_slice("_", 1)
		var def := {
			"hp": t.hp, "mass": t.mass, "vital": t.vital,
			"shape": t.shape, "parent": parent, "size": size,
			"pos": Vector3(pj.pos[0], pj.pos[1], pj.pos[2]),
		}
		if t.shape == "capsule":
			var r := minf(size.x, size.z) * 0.46
			def["radius"] = r
			def["height"] = maxf(size.y * 0.96, r * 2.0 + 0.01)
		var pv: Array = joints_json.get(pname, [0.0, 0.0, 0.0])
		def["pivot"] = Vector3.ZERO if pname == "pelvis" else Vector3(pv[0], pv[1], pv[2])
		d[pname] = def
	part_defs = d

func _ready() -> void:
	_skin_mat = StandardMaterial3D.new()
	_skin_mat.albedo_color = SKIN_COLOR
	_skin_mat.roughness = 0.62
	_skin_mat.metallic_specular = 0.35
	if _wound_mat == null:
		_wound_mat = StandardMaterial3D.new()
		_wound_mat.albedo_color = Color(0.11, 0.008, 0.01)
		_wound_mat.roughness = 0.3
		_wound_mat.metallic_specular = 0.6

	for pname in part_defs:
		parts[pname] = _make_part(pname, part_defs[pname])
		part_hp[pname] = float(part_defs[pname].hp)
		part_destroyed[pname] = false
		part_detached[pname] = false

	children_of.clear()
	for pname in part_defs:
		var parent: String = part_defs[pname].parent
		if parent != "":
			if not children_of.has(parent):
				children_of[parent] = []
			children_of[parent].append(pname)

	# Jointed neighbours never collide (the joints exclude them); every other
	# pair does, so limbs can't sink through the body when it lands on them.
	for pname in part_defs:
		var def: Dictionary = part_defs[pname]
		if def.parent != "":
			joints[pname] = Joints.make(self, parts[pname], parts[def.parent], pname, def.pivot)

	# dark visor so you can tell where the head is facing (front = -Z)
	if parts.has("head"):
		var head: RigidBody3D = parts["head"]
		var hsize: Vector3 = part_defs["head"].size
		var visor := MeshInstance3D.new()
		var visor_mesh := BoxMesh.new()
		visor_mesh.size = Vector3(hsize.x * 0.62, 0.045, 0.03)
		visor.mesh = visor_mesh
		visor.material_override = _make_dark_mat()
		visor.position = Vector3(0.0, hsize.y * 0.07, -hsize.z * 0.48)
		head.add_child(visor)

	anim = Animator.new(part_defs)
	rig = anim.rig
	anim.missing = {}
	muscles = Muscles.new(rig, parts, part_detached, part_defs)
	getup = Getup.new(rig)
	# start in the animated stance right away (no pop on the first frame)
	_apply_pose(anim.update(0.0), true)

func _make_dark_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = SKIN_DARK
	m.roughness = 0.7
	return m

func _make_part(pname: String, def: Dictionary) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = pname
	body.mass = def.mass
	body.position = def.pos
	body.collision_layer = 2
	body.collision_mask = 3
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	body.linear_damp = 0.05
	body.angular_damp = 0.4
	body.can_sleep = true
	if _body_mat == null:
		_body_mat = PhysicsMaterial.new()
		_body_mat.friction = 0.8
		_body_mat.bounce = 0.02
	body.physics_material_override = _body_mat
	body.contact_monitor = true
	body.max_contacts_reported = 3
	body.set_meta("person", self)
	body.set_meta("part", pname)

	# visual: baked Rthro body-part mesh (fallback: plain box)
	var mi := MeshInstance3D.new()
	if _part_meshes.has(pname):
		mi.mesh = _part_meshes[pname]
	else:
		var bm := BoxMesh.new()
		bm.size = def.size
		mi.mesh = bm
	mi.material_override = _skin_mat
	body.add_child(mi)

	# collision: slightly smaller than the visual mesh
	var shape: Shape3D
	# Head, hands and feet are rounded (capsules): sharp box edges make the floor
	# contact flip between corners, and on a light end part that fights the
	# joint limit and pops the foot off the ankle for a frame.
	var col_xf := Transform3D.IDENTITY
	if pname.begins_with("foot"):
		var fc := CapsuleShape3D.new()
		fc.radius = minf(def.size.x, def.size.y) * 0.47
		fc.height = def.size.z * 0.96
		shape = fc
		col_xf = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO)   # along the foot
	elif pname == "head":
		# skull: rounded so it rolls on the floor instead of tipping on edges
		var hc2 := CapsuleShape3D.new()
		hc2.radius = minf(def.size.x, def.size.z) * 0.5
		hc2.height = maxf(def.size.y, hc2.radius * 2.0 + 0.01)
		shape = hc2
	elif pname.begins_with("hand"):
		var hc := CapsuleShape3D.new()
		hc.radius = minf(def.size.x, def.size.z) * 0.47
		hc.height = maxf(def.size.y * 0.96, hc.radius * 2.0 + 0.01)
		shape = hc
	elif def.shape == "box":
		var bs := BoxShape3D.new()
		bs.size = def.size * 0.95
		shape = bs
	else:
		var cs := CapsuleShape3D.new()
		cs.radius = def.radius
		cs.height = def.height
		shape = cs
	var col := CollisionShape3D.new()
	col.shape = shape
	col.transform = col_xf
	body.add_child(col)

	add_child(body)
	body.body_entered.connect(_on_body_entered.bind(pname))
	return body

# ---------------------------------------------------------------- helpers

func _attached() -> Array:
	var out: Array = []
	for n in parts:
		if not part_detached[n]:
			out.append(n)
	return out

## Person-space transforms of the attached parts.
func _local_xforms() -> Dictionary:
	var inv := global_transform.affine_inverse()
	var out := {}
	for n in parts:
		if not part_detached[n]:
			out[n] = inv * (parts[n] as RigidBody3D).global_transform
	return out

## Pose the kinematic parts. The last two frames are kept in person space
## so the motion can be handed to the physics engine when the body falls.
func _apply_pose(xf: Dictionary, snap := false) -> void:
	var gt := global_transform
	_prev_xf = _cur_xf if not snap else {}
	_cur_xf = {}
	for n in xf:
		if part_detached.get(n, true) or not parts.has(n):
			continue
		var b: RigidBody3D = parts[n]
		b.global_transform = gt * (xf[n] as Transform3D)
		_cur_xf[n] = xf[n]
	if snap:
		_prev_xf = _cur_xf.duplicate()

## Velocity of an animated part over the last tick (world space).
func _anim_velocity(n: String) -> Array:
	if not _prev_xf.has(n) or not _cur_xf.has(n):
		return [Vector3.ZERO, Vector3.ZERO]
	var inv_dt := float(Engine.physics_ticks_per_second)
	var gb := global_transform.basis
	var a: Transform3D = _prev_xf[n]
	var c: Transform3D = _cur_xf[n]
	var lv: Vector3 = gb * (c.origin - a.origin) * inv_dt
	var av := Vector3.ZERO
	var dq := (c.basis.orthonormalized() * a.basis.orthonormalized().inverse()).get_rotation_quaternion()
	if dq.w < 0.0:
		dq = -dq
	if dq.get_angle() > 0.0001:
		av = gb * (dq.get_axis() * dq.get_angle() * inv_dt)
	return [lv, av]

func _camera_local():
	var vp := get_viewport()
	if vp == null:
		return null
	var cam := vp.get_camera_3d()
	if cam == null:
		return null
	return to_local(cam.global_position)

# ---------------------------------------------------------------- per tick

func _physics_process(delta: float) -> void:
	_clock += delta
	_recent_dmg = maxf(0.0, _recent_dmg - delta * RECENT_DECAY)
	_pelvis_dmg = maxf(0.0, _pelvis_dmg - delta * RECENT_DECAY)
	for s in _leg_dmg:
		_leg_dmg[s] = maxf(0.0, _leg_dmg[s] - delta * RECENT_DECAY * 0.6)
	_impact_cd = maxf(0.0, _impact_cd - delta)
	match state:
		"idle", "stagger":
			anim.look_target = _camera_local()
			_apply_pose(anim.update(delta))
			if state == "stagger" and not anim.busy():
				state = "idle"
		"getup":
			_apply_pose(getup.update(delta))
			if getup.done:
				_finish_getup()
		"down", "dead":
			_physics_phase(delta)

func _physics_phase(delta: float) -> void:
	_phys_t += delta
	var max_spd := 0.0
	for n in parts:
		var b: RigidBody3D = parts[n]
		if b.freeze:
			continue
		var spd := b.linear_velocity.length()
		_last_speed[n] = spd
		if not part_detached[n]:
			max_spd = maxf(max_spd, spd)
	_update_temp_exceptions(delta)
	if state == "dead":
		# muscle tone drains: almost instantly for a head kill, a little
		# slower for body kills (the body sags and stumbles before it drops)
		var tau := 0.07 if _death_kind == "head" else 0.42
		var k0 := 0.3 if _death_kind == "head" else 0.75
		var tone := k0 * exp(-_phys_t / tau)
		muscles.drive(Muscles.crumple_pose(), {}, tone)
		return
	# alive on the floor
	if max_spd < DOWN_SETTLE_SPEED:
		_rest_t += delta
	else:
		_rest_t = 0.0
	var tones := {}
	var target: Dictionary
	var tone := 0.0
	if _phys_t < BRACE_TIME and _rest_t < 0.3:
		var fall := _fall_dir_pelvis()
		target = Muscles.brace_pose(fall, _buckle, clampf(_phys_t / 0.18, 0.0, 1.0))
		tone = 0.55
		if _buckle != "":
			for n in ["thigh_", "shin_", "foot_"]:
				tones[n + _buckle] = 0.03
	else:
		target = Muscles.rest_pose()
		tone = 0.12
	muscles.drive(target, tones, tone)
	if not can_get_up:
		return
	if (_phys_t > DOWN_GETUP_DELAY and _rest_t > 0.45) or _phys_t > DOWN_FORCE_GETUP:
		_start_getup()

func _fall_dir_pelvis() -> Vector3:
	var v := Vector3.ZERO
	var m := 0.0
	for n in ["torso", "head", "pelvis"]:
		if parts.has(n) and not part_detached[n]:
			var b: RigidBody3D = parts[n]
			v += b.linear_velocity * b.mass
			m += b.mass
	if m > 0.0:
		v /= m
	var pel: RigidBody3D = parts["pelvis"]
	# where the chest is relative to the hips also tells the fall direction
	if parts.has("torso") and not part_detached["torso"]:
		var lean: Vector3 = parts["torso"].global_position - pel.global_position
		v += Vector3(lean.x, 0.0, lean.z) * 3.0
	v.y = 0.0
	return pel.global_transform.basis.orthonormalized().inverse() * v

func _on_body_entered(_other: Node, pname: String) -> void:
	if state != "down" and state != "dead":
		return
	if _other is RigidBody3D and _other.get_meta("person", null) == self:
		return
	if _impact_cd > 0.0 or not parts.has(pname):
		return
	var spd: float = _last_speed.get(pname, 0.0)
	if spd < IMPACT_MIN_SPEED:
		return
	_impact_cd = 0.1
	var b: RigidBody3D = parts[pname]
	var pos := b.global_position
	var tiny := pname in ["hand_l", "hand_r", "forearm_l", "forearm_r", "foot_l", "foot_r"]
	var core := pname in ["torso", "pelvis", "head"]
	var strength := clampf(spd / 6.0, 0.15, 1.0)
	var vol := clampf(remap(spd, IMPACT_MIN_SPEED, 7.0, -15.0, -1.0), -16.0, -1.0) - (4.0 if tiny else 0.0) + (2.0 if core else 0.0)
	FX.play("thud", vol, randf_range(0.82, 1.12) * (1.25 if tiny else (0.86 if core else 1.0)))
	if spd > 2.6:
		FX.dust_burst(pos, Vector3.UP, int(remap(strength, 0.0, 1.0, 3.0, 14.0)), 0.7 + strength * 1.6)
	FX.slam.emit(pos, strength)
	if core and spd > IMPACT_SPLAT_SPEED:
		FX.blood_pool(pos)
		var slide := b.linear_velocity
		slide.y = 0.0
		if slide.length() > 0.5:
			FX.blood_pool(pos + slide.normalized() * 0.45)
		FX.blood_burst(pos, Vector3.UP, int(clampf(spd * 3.0, 8.0, 34.0)), 0.55, 80.0)

# ---------------------------------------------------------------- damage

## Play one of the 12 hand-authored reaction scenarios by id (used by the
## reaction benchmark/viewer). The head:critical scenario runs the real hit
## pipeline (it is lethal).
func play_reaction(id: String) -> bool:
	if dead or ragdoll or not parts.has("torso"):
		return false
	var plan: Dictionary = Reactions.build_designed(id)
	if plan.is_empty():
		return false
	var bits := id.split(":")
	if bits.size() != 4:
		return false
	var part: String = bits[0]
	var intensity: String = bits[1]
	var direction: String = bits[2]
	if not parts.has(part) or part_detached[part]:
		return false
	var side_x := 1.0 if part.ends_with("_l") else -1.0
	var dir_local: Vector3
	var hit_offset: Vector3
	match direction:
		"front":
			dir_local = Vector3(0, 0, 1)
			hit_offset = Vector3(0, 0, -0.12)
		"back":
			dir_local = Vector3(0, 0, -1)
			hit_offset = Vector3(0, 0, 0.12)
		_:
			dir_local = Vector3(-side_x, 0, 0)
			hit_offset = Vector3(side_x * 0.12, 0, 0)
	var hit_world: Vector3 = parts[part].global_position + global_transform.basis * hit_offset
	var dir_world: Vector3 = global_transform.basis * dir_local
	if bool(plan.get("ragdoll_priority", false)):
		take_hit(part, hit_world, dir_world, 38.0)
		return true
	if state != "idle" and state != "stagger":
		return false
	var dmg_by := {"light": 8.0, "medium": 22.0, "heavy": 40.0, "critical": 80.0}
	_stagger(part, hit_world, dir_world, float(dmg_by.get(intensity, 8.0)), plan)
	return true

func take_hit(part_name: String, world_pos: Vector3, dir: Vector3, damage: float) -> void:
	if not parts.has(part_name):
		return
	var mult := 1.0
	match part_name:
		"head": mult = 2.2
		"torso": mult = 1.15
		"pelvis": mult = 1.05
	_hurt(part_name, world_pos, dir, damage * mult)

func _hurt(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	var body: RigidBody3D = parts[pname]
	FX.blood_burst(world_pos, dir + Vector3(0, 0.2, 0), int(clampf(10.0 + dmg * 0.7, 10.0, 48.0)), 1.0 + minf(dmg / 120.0, 0.6))
	FX.blood_burst(world_pos, -dir + Vector3(0, 0.6, 0), int(clampf(4.0 + dmg * 0.2, 4.0, 14.0)), 0.7, 55.0)
	FX.blood_pool(world_pos + dir * 0.9)
	FX.blood_pool(world_pos)
	FX.play("squelch", randf_range(-8.0, -4.0), randf_range(0.85, 1.2))
	_add_wound(body, world_pos, dir)

	# a severed piece is just meat now: it bleeds and gets knocked around,
	# but the person it came off doesn't feel it
	if part_detached[pname]:
		part_hp[pname] = float(part_hp[pname]) - dmg
		_bullet_push(body, world_pos, dir, dmg)
		return

	part_hp[pname] = float(part_hp[pname]) - dmg
	var destroyed_now := false
	if part_hp[pname] <= 0.0 and not part_destroyed[pname]:
		destroyed_now = true
		_on_part_destroyed(pname, world_pos, dir, dmg)

	if dead or state == "down":
		# already on the floor: the round shoves the part it hit
		if not part_detached[pname] and not body.freeze:
			_bullet_push(body, world_pos, dir, dmg)
		return
	if destroyed_now and dead:
		return
	_react(pname, world_pos, dir, dmg, destroyed_now)

func _bullet_push(body: RigidBody3D, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if body.freeze:
		return
	var j := BULLET_IMPULSE * clampf(sqrt(maxf(dmg, 1.0) / 30.0), 0.5, 1.6)
	body.apply_impulse(dir.normalized() * j, world_pos - body.global_position)

func _react(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, destroyed_now: bool) -> void:
	if state == "getup":
		_knockdown(pname, world_pos, dir, dmg)
		return
	var base := pname.get_slice("_", 0)
	var knock := false
	if destroyed_now:
		# lost a shin/foot -> can't stand any more; lost an arm -> the shock
		# goes through the shoulder that is left
		if base in ["shin", "foot"]:
			knock = true
		else:
			var up: String = part_defs[pname].parent
			while up != "" and part_detached.get(up, true):
				up = part_defs[up].parent
			if up == "":
				return
			pname = up
			dmg *= 1.4
	else:
		match base:
			"torso":
				_recent_dmg += dmg
				knock = _recent_dmg >= TORSO_KNOCK_ACCUM
			"pelvis":
				_pelvis_dmg += dmg
				knock = _pelvis_dmg >= PELVIS_KNOCK_ACCUM
			"thigh", "shin", "foot":
				var s := pname.get_slice("_", 1)
				_leg_dmg[s] += dmg
				var hits: Array = _leg_hits[s]
				hits.append(_clock)
				while not hits.is_empty() and _clock - float(hits[0]) > LEG_HIT_WINDOW:
					hits.pop_front()
				knock = _leg_dmg[s] >= LEG_KNOCK_ACCUM or hits.size() >= LEG_KNOCK_HITS
			"head":
				knock = dmg >= 25.0
	if knock:
		_knockdown(pname, world_pos, dir, dmg)
	else:
		_stagger(pname, world_pos, dir, dmg)

# ---------------------------------------------------------------- standing reactions

func _choose_reaction_style(pname: String, intensity: String) -> String:
	var base := pname.get_slice("_", 0)
	if intensity in ["heavy", "critical"] and base in ["upperarm", "forearm", "thigh", "shin"]:
		return "guard"
	if intensity == "light" and base in ["hand", "foot"]:
		return "recover"
	return "flinch"

func _stagger(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, forced_plan: Dictionary = {}) -> void:
	if part_detached[pname]:
		return
	state = "stagger"
	var inv := global_transform.affine_inverse()
	var local_hit: Vector3 = inv * world_pos
	var local_dir: Vector3 = (inv.basis * dir).normalized()
	var plan: Dictionary = forced_plan
	if plan.is_empty():
		var intensity: String = Reactions.classify_intensity(dmg)
		var direction: String = Reactions.classify_direction(local_hit)
		plan = Reactions.build_plan(pname, intensity, direction, _choose_reaction_style(pname, intensity))
	anim.hit(pname, local_hit, local_dir, dmg, plan)
	_register_injury(pname, world_pos, dir, dmg)

func _register_injury(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	var base := pname.get_slice("_", 0)
	var s := pname.get_slice("_", 1)
	var kind := ""
	var sev := clampf(dmg / 45.0, 0.15, 0.9)
	var dur := 7.0
	match base:
		"upperarm", "forearm", "hand":
			kind = "arm_" + s
		"thigh", "shin", "foot":
			kind = "leg_" + s
			dur = 9.0
		"torso":
			kind = "torso"
		"pelvis":
			kind = "pelvis"
		"head":
			kind = "head"
			dur = 3.0
	if kind == "":
		return
	var body: RigidBody3D = parts[pname]
	var lp: Vector3 = body.to_local(world_pos)
	# outward surface normal at the wound: from the part's axis to the hit point
	var axis_p := Vector3(0.0, lp.y, 0.0)
	var nrm := lp - axis_p
	if nrm.length() < 0.01:
		nrm = body.global_transform.basis.inverse() * -dir
	nrm = nrm.normalized()
	# pin the wound onto the surface so the hand lands on skin, not inside
	var half: Vector3 = part_defs[pname].size * 0.5
	var surf := Vector3(lp.x, lp.y, lp.z)
	if absf(nrm.x) * half.z > absf(nrm.z) * half.x:
		surf.x = signf(nrm.x) * half.x * 0.92
	else:
		surf.z = signf(nrm.z) * half.z * 0.92
	anim.add_injury(kind, pname, surf, nrm, sev, dur)

# ---------------------------------------------------------------- going physical

func _go_physical() -> void:
	if ragdoll:
		return
	ragdoll = true
	_phys_t = 0.0
	_rest_t = 0.0
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		# carry the animated motion into the simulation (no freeze-frame pop)
		var vel := _anim_velocity(n)
		var lv: Vector3 = vel[0]
		var av: Vector3 = vel[1]
		# make sure the physics server has the pose the node shows (a body
		# moved together with its parent, e.g. right after spawning, may
		# still sit at its old server position and would snap there)
		var node_xf := b.global_transform
		b.freeze = false
		b.sleeping = false
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, node_xf)
		b.linear_velocity = lv.limit_length(6.0)
		b.angular_velocity = av.limit_length(20.0)
	_add_temp_exceptions()

## Parts posed into each other by the animation (a hand pressed on a wound)
## get a temporary collision exception until they have separated.
func _add_temp_exceptions() -> void:
	_temp_exceptions.clear()
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return
	for n in parts:
		if part_detached[n]:
			continue
		for other in _overlapping(space, n):
			if other == n or (part_defs[other].parent == n) or (part_defs[n].parent == other):
				continue
			var pair := [n, other]
			pair.sort()
			if _temp_exceptions.has(pair):
				continue
			parts[pair[0]].add_collision_exception_with(parts[pair[1]])
			_temp_exceptions.append(pair)

func _overlapping(space: PhysicsDirectSpaceState3D, n: String) -> Array:
	var out: Array = []
	var b: RigidBody3D = parts[n]
	for c in b.get_children():
		if c is CollisionShape3D:
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = c.shape
			q.transform = b.global_transform * c.transform
			q.collision_mask = 2
			q.margin = 0.005
			for r in space.intersect_shape(q, 16):
				var o = r.collider
				if o != b and o is RigidBody3D and o.get_meta("person", null) == self:
					out.append(String(o.get_meta("part")))
	return out

func _update_temp_exceptions(delta: float) -> void:
	if _temp_exceptions.is_empty():
		return
	_temp_check -= delta
	if _temp_check > 0.0:
		return
	_temp_check = 0.2
	var space := get_world_3d().direct_space_state
	for pair in _temp_exceptions.duplicate():
		if not _overlapping(space, pair[0]).has(pair[1]):
			parts[pair[0]].remove_collision_exception_with(parts[pair[1]])
			_temp_exceptions.erase(pair)

func _clear_temp_exceptions() -> void:
	for pair in _temp_exceptions:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].remove_collision_exception_with(parts[pair[1]])
	_temp_exceptions.clear()

# ---------------------------------------------------------------- knockdown

func _knockdown(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if ragdoll or dead:
		return
	state = "down"
	anim.reset_motion()
	var base := pname.get_slice("_", 0)
	_buckle = pname.get_slice("_", 1) if base in ["thigh", "shin", "foot"] else ""
	_go_physical()
	var d := dir.normalized() if dir.length() > 0.01 else -global_transform.basis.z
	if parts.has(pname) and not part_detached[pname]:
		_bullet_push(parts[pname], world_pos, d, dmg)
	match base:
		"thigh", "shin", "foot":
			# the knee gives way: it folds forward and the hip drops onto it
			var shin_name := "shin_" + _buckle
			if parts.has(shin_name) and not part_detached[shin_name]:
				var sh: RigidBody3D = parts[shin_name]
				sh.angular_velocity += sh.global_transform.basis.x * -4.5
				sh.linear_velocity += d * 0.6
			_nudge_upper(d, 0.25, Vector3.ZERO)
		"torso":
			# winded and staggered: the chest is driven back, the legs go soft
			_nudge_upper(d, 0.9, Vector3.ZERO)
		"pelvis":
			_nudge_upper(d, 0.35, Vector3.ZERO)
		_:
			_nudge_upper(d, 0.5, Vector3.ZERO)
	FX.play("squelch", -6.0, 0.9)

## Horizontal push on the upper body, growing with height (the hips stay put).
func _nudge_upper(d: Vector3, speed: float, extra: Vector3) -> void:
	var dh := Vector3(d.x, 0.0, d.z)
	if dh.length() < 0.01:
		return
	dh = dh.normalized()
	for n in ["pelvis", "torso", "head", "upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "hand_l", "hand_r"]:
		if not parts.has(n) or part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		var hf := clampf((b.global_position.y - global_position.y - 0.9) / 0.8, 0.0, 1.0)
		b.linear_velocity += dh * speed * (0.25 + hf * 0.75) + extra

# ---------------------------------------------------------------- get up

func _start_getup() -> void:
	if dead or not ragdoll or not can_get_up:
		return
	for leg in ["thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r", "pelvis", "torso"]:
		if part_detached.get(leg, true):
			can_get_up = false
			return
	var pel: RigidBody3D = parts["pelvis"]
	var torso: RigidBody3D = parts["torso"]
	var front: Vector3 = -torso.global_transform.basis.z
	var prone := front.y < 0.0
	# heading: prone -> toward the head, supine -> toward the feet
	var head_pos: Vector3 = parts["head"].global_position if not part_detached["head"] else torso.global_position + torso.global_transform.basis.y * 0.3
	var axis: Vector3 = head_pos - pel.global_position
	axis.y = 0.0
	if axis.length() < 0.05:
		axis = -torso.global_transform.basis.y
		axis.y = 0.0
	if axis.length() < 0.01:
		axis = -global_transform.basis.z
	axis = axis.normalized()
	var fwd := axis if prone else -axis
	var hip_center: Vector3 = (parts["thigh_l"].global_transform * (part_defs["thigh_l"].pivot - part_defs["thigh_l"].pos) \
		+ parts["thigh_r"].global_transform * (part_defs["thigh_r"].pivot - part_defs["thigh_r"].pos)) * 0.5
	var ahead: float = getup.PRONE_STAND_AHEAD if prone else getup.SUPINE_STAND_AHEAD
	var origin := Vector3(hip_center.x, global_position.y, hip_center.z) + fwd * ahead
	# move this node to the spot where the body will stand (parts stay put)
	var saved := {}
	for n in parts:
		saved[n] = (parts[n] as RigidBody3D).global_transform
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO
		b.freeze = true
	global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), origin)
	for n in parts:
		(parts[n] as RigidBody3D).global_transform = saved[n]
	_clear_temp_exceptions()
	var captured: Dictionary = rig.capture(_local_xforms())
	var miss := {}
	for n in parts:
		if part_detached[n]:
			miss[n] = true
	getup.start(captured, prone, anim.stance, miss)
	state = "getup"
	_prev_xf = {}
	_cur_xf = {}

func _finish_getup() -> void:
	ragdoll = false
	state = "idle"
	anim.reset_motion()
	anim.missing = {}
	for n in parts:
		if part_detached[n]:
			anim.missing[n] = true
	_apply_pose(anim.update(0.0))

# ---------------------------------------------------------------- destruction

func _add_wound(body: RigidBody3D, world_pos: Vector3, dir: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.026
	sm.height = 0.036
	sm.radial_segments = 8
	sm.rings = 4
	mi.mesh = sm
	mi.material_override = _wound_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	mi.position = body.to_local(world_pos - dir * 0.012)

func _on_part_destroyed(pname: String, world_pos: Vector3, dir: Vector3, dmg: float = 30.0) -> void:
	part_destroyed[pname] = true
	match pname:
		"head":
			var neck_pos: Vector3 = parts["torso"].global_transform * (part_defs["head"].pivot - part_defs["torso"].pos)
			_collapse(dir, world_pos, dmg, pname)
			_sever(pname, dir, 1.0)
			FX.blood_burst(neck_pos, Vector3.UP, 46, 1.5, 50.0)
			FX.blood_pool(neck_pos + dir * 0.6)
		"torso":
			FX.blood_burst(world_pos, Vector3.UP, 70, 1.6, 70.0)
			FX.blood_pool(world_pos + dir * 0.5)
			_collapse(dir, world_pos, dmg, pname)
		"pelvis":
			FX.blood_burst(world_pos, Vector3.UP, 50, 1.4, 70.0)
			_collapse(dir, world_pos, dmg, pname)
		_:
			if pname.begins_with("shin") or pname.begins_with("foot"):
				can_get_up = false
			if pname.begins_with("thigh"):
				_collapse(dir, world_pos, dmg, pname)
			_sever(pname, dir, 1.0)
			FX.blood_burst(world_pos, dir + Vector3.UP, 30, 1.3, 60.0)

func _group_of(pname: String) -> Array:
	# pname plus all still-attached descendants
	var out: Array = [pname]
	var i := 0
	while i < out.size():
		var n: String = out[i]
		if children_of.has(n):
			for c in children_of[n]:
				if not part_detached[c] and not out.has(c):
					out.append(c)
		i += 1
	return out

func _sever(pname: String, dir: Vector3, push: float) -> void:
	if part_detached[pname]:
		return
	var group := _group_of(pname)
	var parent: String = part_defs[pname].parent
	if joints.has(pname):
		var j: Joint3D = joints[pname]
		joints.erase(pname)
		j.queue_free()
	for n in group:
		part_detached[n] = true
		anim.missing[n] = true
		var b: RigidBody3D = parts[n]
		var lv := Vector3.ZERO
		if b.freeze:
			lv = _anim_velocity(n)[0]
		else:
			lv = b.linear_velocity
		b.freeze = false
		b.sleeping = false
		b.linear_velocity = lv + dir.normalized() * push * 0.8 + Vector3(randf_range(-0.2, 0.2), 0.3, randf_range(-0.2, 0.2))
		b.angular_velocity = Vector3(randf_range(-4, 4), randf_range(-2, 2), randf_range(-4, 4))
	# the stump and the severed piece start out touching: let them separate
	if parent != "" and parts.has(parent):
		parts[pname].add_collision_exception_with(parts[parent])
	FX.play("squelch", -2.0, 0.7)

func _collapse(dir: Vector3, world_pos := Vector3.ZERO, dmg := 40.0, pname := "") -> void:
	if not dead:
		dead = true
		died.emit(self)
	anim.reset_motion()
	anim.clear_injuries()
	var was_physical := ragdoll
	state = "dead"
	_death_kind = "head" if pname == "head" else "body"
	if not was_physical:
		_go_physical()
	else:
		_phys_t = 0.0
	var d := dir.normalized() if dir.length() > 0.01 else -global_transform.basis.z
	if pname != "" and parts.has(pname) and not part_detached[pname]:
		_bullet_push(parts[pname], world_pos, d, dmg)
	if _death_kind == "head":
		# the head snaps with the round, the body just drops where it stands
		if parts.has("torso") and not part_detached["torso"]:
			var tb: Basis = parts["torso"].global_transform.basis
			# a body is never perfectly balanced: a small random pitch and a
			# sideways lean decide which way it finally slumps
			parts["torso"].angular_velocity += tb.x * randf_range(-0.6, 0.6) + tb.z * randf_range(-1.1, 1.1)
	elif not was_physical:
		# a fatal body hit: the chest is driven back and the body folds
		_nudge_upper(d, 0.7, Vector3.ZERO)
	FX.blood_pool(global_position)
	FX.play("squelch", 0.0, 0.8)
	FX.play("thud", -3.0, 0.55)
	FX.slowmo(0.28, 0.6)
	FX.slam.emit(global_position + Vector3.UP * 1.2, 0.45)
