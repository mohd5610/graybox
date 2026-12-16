extends Node3D
## A gray humanoid built from jointed rigid bodies (Roblox-style Rthro dummy model).
const Reactions := preload("res://scripts/dummy_reactions.gd")
const ReactionControllerScript := preload("res://scripts/reaction_controller.gd")
## Every body part has its own health. Hits spray blood, leave wounds and
## stagger the limb. Destroyed limbs snap off; vital parts (head, torso,
## pelvis) collapse the whole body into a ragdoll.
##
## Hit / fall reactions:
##  - light hits: the struck limb chain + upper body physically flinch, then
##    smoothly recover to the standing rest pose
##  - heavy hits (legs, gut, pelvis, head, or repeated body shots): the person
##    is knocked off their feet into a ragdoll, then gets back up if still alive
##  - death: the body is launched / toppled / twisted from the impact point,
##    and slamming into the floor thuds, splatters and pools blood
##
## The meshes and joint pivots come from res://assets/rthro/model.json (baked
## from assets/rthro/T-Pose.fbx by tools/bake_rthro.gd).

signal died(person)

const SKIN_COLOR := Color(0.5, 0.51, 0.54)
const SKIN_DARK := Color(0.36, 0.37, 0.4)
const MODEL_JSON := "res://assets/rthro/model.json"
const PARTS_DIR := "res://assets/rthro/parts/"

# Gameplay template per part type; geometry (pos, size, pivot) comes from the model.
const PART_TEMPLATE := {
	"pelvis": {"hp": 110.0, "mass": 10.0, "parent": "", "vital": true, "swing": 0.0, "twist": 0.0, "shape": "box"},
	"torso": {"hp": 150.0, "mass": 22.0, "parent": "pelvis", "vital": true, "swing": 38.0, "twist": 30.0, "shape": "box"},
	"head": {"hp": 55.0, "mass": 4.2, "parent": "torso", "vital": true, "swing": 48.0, "twist": 42.0, "shape": "box"},
	"upperarm": {"hp": 50.0, "mass": 2.4, "parent": "torso", "vital": false, "swing": 110.0, "twist": 70.0, "shape": "capsule"},
	"forearm": {"hp": 42.0, "mass": 1.6, "parent": "upperarm", "vital": false, "swing": 85.0, "twist": 40.0, "shape": "capsule"},
	"hand": {"hp": 26.0, "mass": 0.6, "parent": "forearm", "vital": false, "swing": 60.0, "twist": 25.0, "shape": "box"},
	"thigh": {"hp": 72.0, "mass": 7.0, "parent": "pelvis", "vital": false, "swing": 80.0, "twist": 35.0, "shape": "capsule"},
	"shin": {"hp": 56.0, "mass": 4.0, "parent": "thigh", "vital": false, "swing": 80.0, "twist": 25.0, "shape": "capsule"},
	"foot": {"hp": 36.0, "mass": 1.1, "parent": "shin", "vital": false, "swing": 45.0, "twist": 20.0, "shape": "box"},
}

# Fall / hit reaction tuning
const KNEE_BUCKLE_DMG := 20.0      # leg hit damage that buckles the knees
const TORSO_KNOCK_DMG := 40.0      # single torso hit that knocks down
const TORSO_KNOCK_ACCUM := 58.0    # torso damage within the decay window that knocks down
const PELVIS_KNOCK_DMG := 30.0
const HEAD_KNOCK_DMG := 25.0
const FOOT_KNOCK_DMG := 30.0
const RECENT_DECAY := 22.0         # accumulated damage fades at this rate per second
const STAGGER_TIME := 0.42         # physical flinch time before recovering
const STAGGER_RECOVER := 0.5       # blend back to standing pose
const DOWN_GETUP_DELAY := 2.6      # seconds on the floor before getting back up
const GETUP_CROUCH_TIME := 0.5     # blend from the floor into a crouch
const GETUP_TIME := 0.7            # blend from the crouch to standing
const IMPACT_MIN_SPEED := 2.4      # m/s at which a body slam makes a sound
const IMPACT_SPLAT_SPEED := 3.2    # m/s for torso/head/pelvis to splat blood
const FLAIL_TIME := 0.6            # seconds of active limb flailing during a fall
const FLAIL_ACCEL := 11.0          # angular acceleration (rad/s^2) at full flail power

static var _wound_mat: StandardMaterial3D
static var _model: Dictionary = {}
static var _part_meshes: Dictionary = {}

var part_defs: Dictionary = {}
var parts: Dictionary = {}          # name -> RigidBody3D
var part_hp: Dictionary = {}        # name -> float
var part_destroyed: Dictionary = {} # name -> bool
var part_detached: Dictionary = {}  # name -> bool
var children_of: Dictionary = {}    # name -> Array[String]
var joints: Dictionary = {}         # child name -> ConeTwistJoint3D
var ragdoll := false
var dead := false
var state := "idle"                 # idle | stagger | recover | down | dead | getup
var _loose: Dictionary = {}         # parts currently staggering (unfrozen)
var _skin_mat: StandardMaterial3D
var _tween: Tween
var _reaction_ctl: Node
var _react_serial := 0
var _recent_dmg := 0.0
var _last_speed: Dictionary = {}    # name -> speed recorded last physics frame
var _impact_cd := 0.0
var _flail_t := 0.0
var _flail_power := 1.0
static var _body_mat: PhysicsMaterial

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
			"hp": t.hp, "mass": t.mass, "vital": t.vital, "swing": t.swing, "twist": t.twist,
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

	# Parts of the same body never collide with each other.
	var names: Array = parts.keys()
	for i in names.size():
		for j in range(i + 1, names.size()):
			parts[names[i]].add_collision_exception_with(parts[names[j]])

	for pname in part_defs:
		var def: Dictionary = part_defs[pname]
		if def.parent != "":
			_make_joint(pname, def.parent, def.pivot, def.swing, def.twist)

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

	# Torque-driven muscle controller for hit reactions and injury holds.
	_reaction_ctl = ReactionControllerScript.new()
	_reaction_ctl.name = "ReactionController"
	add_child(_reaction_ctl)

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
	body.freeze = true
	body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	body.linear_damp = 0.06
	body.angular_damp = 0.75
	if _body_mat == null:
		_body_mat = PhysicsMaterial.new()
		_body_mat.friction = 0.7
		_body_mat.bounce = 0.15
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
	if def.shape == "box":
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
	body.add_child(col)

	add_child(body)
	body.body_entered.connect(_on_body_entered.bind(pname))
	return body

func _make_joint(child: String, parent: String, pivot: Vector3, swing: float, twist: float) -> void:
	var j := ConeTwistJoint3D.new()
	j.name = "joint_" + child
	add_child(j)
	j.position = pivot
	j.node_a = j.get_path_to(parts[parent])
	j.node_b = j.get_path_to(parts[child])
	j.swing_span = deg_to_rad(swing)
	j.twist_span = deg_to_rad(twist)
	j.bias = 0.3
	j.softness = 0.9
	joints[child] = j

# ---------------------------------------------------------------- state helpers

func _rest_global(n: String) -> Transform3D:
	return global_transform * Transform3D(Basis.IDENTITY, part_defs[n].pos)

func _crouch_global(n: String) -> Transform3D:
	var p: Vector3 = part_defs[n].pos
	p.y *= 0.55
	return global_transform * Transform3D(Basis.IDENTITY, p)

func _cancel_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null

func _all_attached() -> Array:
	var out: Array = []
	for n in parts:
		if not part_detached[n]:
			out.append(n)
	return out

func _physics_process(delta: float) -> void:
	_recent_dmg = maxf(0.0, _recent_dmg - delta * RECENT_DECAY)
	_impact_cd = maxf(0.0, _impact_cd - delta)
	if state == "idle" or state == "getup":
		return
	for n in parts:
		var b: RigidBody3D = parts[n]
		if not b.freeze:
			_last_speed[n] = b.linear_velocity.length()
	# active flailing: the falling body's limbs windmill and kick for a moment
	if _flail_t > 0.0:
		_flail_t -= delta
		var k := clampf(_flail_t / FLAIL_TIME, 0.0, 1.0) * _flail_power * FLAIL_ACCEL * delta
		for n in ["upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "head", "torso"]:
			if part_detached[n] or part_destroyed[n]:
				continue
			var b: RigidBody3D = parts[n]
			if b.freeze:
				continue
			b.angular_velocity += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * k

func _on_body_entered(_other: Node, pname: String) -> void:
	if state != "down" and state != "dead":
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
	var strength := clampf(spd / 7.5, 0.15, 1.0)
	var vol := clampf(remap(spd, IMPACT_MIN_SPEED, 8.0, -15.0, -1.0), -16.0, -1.0) - (4.0 if tiny else 0.0) + (2.0 if core else 0.0)
	FX.play("thud", vol, randf_range(0.82, 1.12) * (1.25 if tiny else (0.86 if core else 1.0)))
	if spd > 3.0:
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
## reaction benchmark/viewer). Does not bypass gameplay rules for the
## head:critical scenario: it runs the real hit pipeline and ragdolls.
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
	if not parts.has(part):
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
	if state != "idle":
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
	part_hp[pname] = float(part_hp[pname]) - dmg

	FX.blood_burst(world_pos, dir + Vector3(0, 0.2, 0), int(clampf(10.0 + dmg * 0.7, 10.0, 48.0)), 1.0 + minf(dmg / 120.0, 0.6))
	FX.blood_burst(world_pos, -dir + Vector3(0, 0.6, 0), int(clampf(4.0 + dmg * 0.2, 4.0, 14.0)), 0.7, 55.0)
	FX.blood_pool(world_pos + dir * 0.9)
	FX.blood_pool(world_pos)
	FX.play("squelch", randf_range(-8.0, -4.0), randf_range(0.85, 1.2))
	_add_wound(body, world_pos, dir)

	var destroyed_now := false
	if part_hp[pname] <= 0.0 and not part_destroyed[pname]:
		destroyed_now = true
		_on_part_destroyed(pname, world_pos, dir, dmg)

	if dead:
		# corpse jolt: shots still kick the ragdoll around
		if not part_detached[pname] and not body.freeze:
			body.apply_impulse((dir + Vector3(0, 0.25, 0)) * clampf(dmg * 0.06, 0.4, 2.4), world_pos - body.global_position)
		return

	if state == "down":
		# already on the floor, alive: jolt the limb
		if not part_detached[pname] and not body.freeze:
			body.apply_impulse((dir + Vector3(0, 0.2, 0)) * clampf(dmg * 0.08, 0.5, 3.0), world_pos - body.global_position)
		return

	_react(pname, world_pos, dir, dmg, destroyed_now)

func _react(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, destroyed_now: bool) -> void:
	if state == "getup":
		_knockdown(pname, world_pos, dir, dmg)
		return
	var knock := false
	var attached: bool = not part_detached[pname]
	if attached and not destroyed_now:
		var base := pname.get_slice("_", 0)
		match pname:
			"torso":
				knock = dmg >= TORSO_KNOCK_DMG or (_recent_dmg + dmg) >= TORSO_KNOCK_ACCUM
			"pelvis":
				knock = dmg >= PELVIS_KNOCK_DMG
			"head":
				knock = dmg >= HEAD_KNOCK_DMG
			_:
				if base in ["thigh", "shin"]:
					if dmg >= KNEE_BUCKLE_DMG:
						knock = true
				elif base == "foot":
					if dmg >= FOOT_KNOCK_DMG:
						knock = true
	_recent_dmg += dmg
	if knock:
		_knockdown(pname, world_pos, dir, dmg)
	else:
		_stagger(pname, world_pos, dir, dmg)

# ---------------------------------------------------------------- hit reactions (alive)

## Parts that physically react to a localized hit (still attached only).
func _reaction_set(pname: String) -> Array:
	var out: Array = []
	var base := pname.get_slice("_", 0)
	var upper := ["torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"]
	if base in ["upperarm", "forearm", "hand"]:
		out = upper.duplicate()
	elif base in ["thigh", "shin", "foot"]:
		var side := pname.get_slice("_", 1)
		out = ["thigh_" + side, "shin_" + side, "foot_" + side, "pelvis"] + upper
	else:
		out = upper.duplicate()
		if pname == "pelvis":
			out.append("pelvis")
	var res: Array = []
	for n in out:
		if parts.has(n) and not part_detached[n]:
			res.append(n)
	return res

func _choose_reaction_style(pname: String, intensity: String) -> String:
	var base := pname.get_slice("_", 0)
	if intensity in ["heavy", "critical"] and base in ["upperarm", "forearm", "thigh", "shin"]:
		return "guard"
	if intensity == "light" and base in ["hand", "foot"]:
		return "recover"
	return "flinch"

func _stagger(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, forced_plan: Dictionary = {}) -> void:
	_react_serial += 1
	var serial := _react_serial
	_cancel_tween()
	if _reaction_ctl != null:
		_reaction_ctl.cancel(true)
	state = "stagger"
	_flail_t = 0.0
	var group := _reaction_set(pname)
	for n in group:
		_loose[n] = true
		var b: RigidBody3D = parts[n]
		if b.freeze:
			var keep_v: Vector3 = b.linear_velocity
			b.freeze = false
			b.linear_velocity = keep_v
	# impulse at the hit point; the struck part's own mass scales the push so
	# heavy parts (torso) move visibly while light parts (hand) flinch hard
	var target := pname
	if part_detached[pname] or part_destroyed[pname] or not group.has(pname):
		target = "torso" if group.has("torso") else (group[0] if group.size() > 0 else "")
	if target != "":
		var body: RigidBody3D = parts[target]
		# The torque controller owns the animated reaction, so keep the initial
		# physical impulse small enough for the PD joints to track the tracks.
		var v: float = clampf(dmg * 0.05, 0.35, 1.9)
		if _reaction_ctl != null:
			v = clampf(dmg * 0.02, 0.12, 0.6)
		var imp := dir * v * maxf(body.mass, 0.8) * 1.15 + Vector3.UP * v * 0.22 * maxf(body.mass, 0.8)
		var off := world_pos - body.global_position if target == pname else Vector3.ZERO
		body.apply_impulse(imp, off)
	# the torso always gets a bit of the sway when a limb is hit
	if target != "torso" and group.has("torso"):
		var torso: RigidBody3D = parts["torso"]
		if not torso.freeze:
			var sway := clampf(dmg * 0.03, 0.15, 1.0) * torso.mass * 0.45
			if _reaction_ctl != null:
				sway = clampf(dmg * 0.012, 0.05, 0.35) * torso.mass * 0.45
			torso.apply_central_impulse(dir * sway + Vector3.UP * sway * 0.25)
	# choose the reaction plan (designed tracks or procedural fallback)
	var plan: Dictionary = forced_plan
	if plan.is_empty():
		var local_hit: Vector3 = global_transform.affine_inverse() * world_pos
		var intensity: String = Reactions.classify_intensity(dmg)
		var direction: String = Reactions.classify_direction(local_hit)
		var style: String = _choose_reaction_style(pname, intensity)
		plan = Reactions.build_plan(pname, intensity, direction, style)
	if _reaction_ctl != null and not plan.is_empty():
		var all_parts: Array = group.duplicate()
		for p in plan.get("parts", []):
			if parts.has(p) and not part_detached.get(p, true) and not part_destroyed.get(p, true) and not all_parts.has(p):
				all_parts.append(p)
		_reaction_ctl.play(plan, all_parts, dir, world_pos, dmg)
		return
	# fallback without the torque controller: original impulse + tween recovery
	await get_tree().create_timer(STAGGER_TIME).timeout
	if serial != _react_serial or state != "stagger" or dead:
		return
	state = "recover"
	_recover_pose(group, STAGGER_RECOVER, serial)

func _recover_pose(names: Array, dur: float, serial: int) -> void:
	for n in names:
		_loose.erase(n)
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		b.freeze = true
	_cancel_tween()
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	for n in names:
		if part_detached[n]:
			continue
		_tween.tween_property(parts[n], "global_transform", _rest_global(n), dur)
	await _tween.finished
	if serial == _react_serial and state == "recover":
		state = "idle"
		_tween = null

# ---------------------------------------------------------------- knockdown / launch

func _launch(deadly: bool, pname: String, world_pos: Vector3, dir: Vector3, dmg: float, leg_hit := false) -> void:
	var d := dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
	if pname.get_slice("_", 0) in ["thigh", "shin", "foot"]:
		leg_hit = true
	var power := clampf(maxf(dmg, _recent_dmg) / 55.0, 0.4, 2.2)
	if deadly:
		power *= 1.35
	# center-of-mass launch: this is what throws the body back from the impact
	var launch_v := 0.5 + 1.0 * power
	var launch_up := 0.35 + 0.65 * power
	var whip := 0.35 + power * 0.55      # extra speed for higher parts (topple whip)
	var twist := randf_range(1.5, 3.0) * (1.0 if randf() < 0.5 else -1.0)
	var somersault := randf_range(1.0, 2.0) * power
	if leg_hit:
		# knees buckle: body drops rather than flies
		launch_v *= 0.4
		launch_up *= 0.55
		whip *= 0.5
		twist *= 1.2
		somersault *= 0.5
	var center := Vector3.ZERO
	var cnt := 0.0
	for n in parts:
		if not part_detached[n]:
			center += parts[n].global_position
			cnt += 1.0
	if cnt > 0.0:
		center /= cnt
	var topple_axis := Vector3.UP.cross(d).normalized()
	var topple_omega := 0.7 + somersault
	for n in parts:
		if part_detached[n] or part_destroyed[n]:
			continue
		var b: RigidBody3D = parts[n]
		var r: Vector3 = b.global_position - center
		var hf := clampf((b.global_position.y - global_position.y) / 1.8, 0.0, 1.0)
		# whole-body launch velocity + topple whip + rigid rotation about the
		# body center so the body flips/twists as it is thrown
		var v := d * (launch_v + whip * hf) + Vector3.UP * (launch_up * (0.4 + hf * 0.6))
		v += topple_axis.cross(r) * topple_omega
		b.linear_velocity = v
		b.angular_velocity = topple_axis * topple_omega * (0.3 + hf * 0.5) \
			+ Vector3(0, twist * (0.35 + hf * 0.8), 0) \
			+ Vector3(randf_range(-0.8, 0.8), 0, randf_range(-0.8, 0.8))
	# arms fling outward/up as the body goes down
	if deadly:
		for side in ["l", "r"]:
			var sgn := 1.0 if side == "l" else -1.0
			for arm in ["upperarm_", "forearm_"]:
				var nm: String = arm + side
				if parts.has(nm) and not part_detached[nm]:
					var ab: RigidBody3D = parts[nm]
					var fling := 5.5 if arm == "upperarm_" else 3.0
					ab.angular_velocity += d * sgn * fling + Vector3(randf_range(-2.0, 2.0), randf_range(-1.0, 1.0), randf_range(-2.0, 2.0))
			# legs kick apart
			for leg in ["thigh_", "shin_"]:
				var nm2: String = leg + side
				if parts.has(nm2) and not part_detached[nm2]:
					var lb: RigidBody3D = parts[nm2]
					lb.angular_velocity += d * -sgn * 3.0 + Vector3(randf_range(-1.5, 1.5), 0, randf_range(-1.5, 1.5))
	# direct jolt on the struck part: adds spin about the impact point
	var target := pname
	if target == "" or not parts.has(target) or part_detached[target] or part_destroyed[target]:
		target = "torso" if not part_detached.get("torso", true) else ""
	if target != "":
		var hb: RigidBody3D = parts[target]
		var j: float = clampf(dmg * 0.055, 0.5, 2.6) * hb.mass
		var off := world_pos - hb.global_position if world_pos != Vector3.ZERO else Vector3.ZERO
		hb.apply_impulse(d * j + Vector3.UP * j * 0.3, off)
	# active flailing window
	_flail_t = FLAIL_TIME
	_flail_power = 1.0 if deadly else 0.65

func _knockdown(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if ragdoll:
		return
	_react_serial += 1
	var serial := _react_serial
	_cancel_tween()
	if _reaction_ctl != null:
		_reaction_ctl.cancel(false)
	state = "down"
	ragdoll = true
	_loose.clear()
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		b.freeze = false
	var base := pname.get_slice("_", 0)
	_launch(false, pname, world_pos, dir, dmg, base in ["thigh", "shin", "foot"])
	FX.play("squelch", -6.0, 0.9)
	await get_tree().create_timer(DOWN_GETUP_DELAY, false).timeout
	if not is_inside_tree() or serial != _react_serial or state != "down" or dead:
		return
	_stand_up(serial)

func _stand_up(serial: int) -> void:
	if dead or not ragdoll:
		return
	state = "getup"
	_flail_t = 0.0
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		b.freeze = true
	# phase 1: pull the body up into a crouch (feet under the body)
	_cancel_tween()
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	for n in parts:
		if part_detached[n] or part_destroyed[n]:
			continue
		_tween.tween_property(parts[n], "global_transform", _crouch_global(n), GETUP_CROUCH_TIME)
	await _tween.finished
	if serial != _react_serial or state != "getup":
		return
	# phase 2: rise from the crouch into the standing rest pose
	_cancel_tween()
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	for n in parts:
		if part_detached[n] or part_destroyed[n]:
			continue
		_tween.tween_property(parts[n], "global_transform", _rest_global(n), GETUP_TIME)
	await _tween.finished
	if serial != _react_serial or state != "getup":
		return
	ragdoll = false
	state = "idle"
	_tween = null
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO
		b.freeze = true
	if _reaction_ctl != null:
		_reaction_ctl.on_stand_up()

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
			var neck_pos := global_transform * Vector3(0, 1.555, 0)
			_sever(pname, dir, 2.6)
			FX.blood_burst(neck_pos, Vector3.UP, 46, 1.5, 50.0)
			FX.blood_pool(global_position + dir * 1.1)
			_collapse(dir, neck_pos, dmg, pname)
		"torso":
			FX.blood_burst(world_pos, Vector3.UP, 70, 1.6, 70.0)
			FX.blood_pool(world_pos + dir * 0.5)
			_collapse(dir, world_pos, dmg, pname)
		"pelvis":
			FX.blood_burst(world_pos, Vector3.UP, 50, 1.4, 70.0)
			_collapse(dir, world_pos, dmg, pname)
		_:
			_sever(pname, dir, 2.0)
			FX.blood_burst(world_pos, dir + Vector3.UP, 30, 1.3, 60.0)
			if pname.begins_with("thigh"):
				_collapse(dir, world_pos, dmg, pname)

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
	if joints.has(pname):
		var j: ConeTwistJoint3D = joints[pname]
		joints.erase(pname)
		j.queue_free()
	for n in group:
		part_detached[n] = true
		_loose.erase(n)
		var b: RigidBody3D = parts[n]
		b.freeze = false
		b.collision_mask = 3
		b.linear_velocity = dir * push * 0.55 + Vector3(randf_range(-0.3, 0.3), 0.5, randf_range(-0.3, 0.3))
	var b0: RigidBody3D = parts[pname]
	b0.apply_central_impulse(dir * push * 1.1 + Vector3.UP * push * 0.35)
	FX.play("squelch", -2.0, 0.7)

func _collapse(dir: Vector3, world_pos := Vector3.ZERO, dmg := 40.0, pname := "") -> void:
	if not dead:
		dead = true
		died.emit(self)
	_react_serial += 1
	_cancel_tween()
	if _reaction_ctl != null:
		_reaction_ctl.cancel(false)
		_reaction_ctl.clear_injuries()
	ragdoll = true
	state = "dead"
	for n in parts:
		_loose.erase(n)
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		b.freeze = false
	_launch(true, pname, world_pos, dir, dmg)
	FX.blood_pool(global_position)
	FX.play("squelch", 0.0, 0.8)
	FX.play("thud", -3.0, 0.55)
	FX.slowmo(0.28, 0.6)
	FX.slam.emit(global_position + Vector3.UP * 1.2, 0.45)
