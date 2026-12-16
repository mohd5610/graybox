extends Node
## Torque-driven muscle controller that turns DummyReactions plans into physical
## dummy motion. Attached as a child of Person by scripts/person.gd.
##
## - Never sets transforms or teleports rigid bodies: it applies bounded torques
##   (PD tracking relative to the parent's actual orientation) and soft
##   anatomical limit torques to attached, non-destroyed parts only.
## - Each part tracks relative joint rotations from a reaction plan; after the
##   plan ends the body settles to rest and the controller freezes the parts.
## - Persistent injuries are stored per dummy and drive protective idle holds
##   (holding an injured arm, favoring a leg, guarding the torso/head/pelvis).
## - Dead bodies and detached limbs are never driven.
const Reactions = preload("res://scripts/dummy_reactions.gd")

# Anatomical joint ranges in degrees: [min_x, max_x, min_y, max_y, min_z, max_z]
# x = pitch (back for upright parts, forward swing for hanging limbs),
# y = twist, z = side bend / abduction.
const ANATOMICAL := {
	"pelvis": [-25.0, 25.0, -30.0, 30.0, -25.0, 25.0],
	"torso": [-45.0, 45.0, -45.0, 45.0, -35.0, 35.0],
	"head": [-45.0, 45.0, -60.0, 60.0, -35.0, 35.0],
	"upperarm": [-120.0, 160.0, -70.0, 70.0, -100.0, 120.0],
	"forearm": [-5.0, 140.0, -35.0, 35.0, -10.0, 10.0],
	"hand": [-60.0, 60.0, -25.0, 25.0, -30.0, 30.0],
	"thigh": [-100.0, 100.0, -35.0, 35.0, -45.0, 45.0],
	"shin": [-150.0, 3.0, -15.0, 15.0, -5.0, 5.0],
	"foot": [-40.0, 40.0, -20.0, 20.0, -20.0, 20.0],
}

# Protective idle poses (degrees, same local convention as reaction tracks).
const HOLD_POSES := {
	"arm_l": {
		"parts": ["torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"],
		"targets": {
			"upperarm_l": Vector3(14, 0, -16), "forearm_l": Vector3(78, 0, 0), "hand_l": Vector3(10, 0, 0),
			"upperarm_r": Vector3(18, 0, 22), "forearm_r": Vector3(65, 0, 0), "hand_r": Vector3(8, 0, 0),
			"torso": Vector3(-5, -3, 2), "head": Vector3(-6, -5, 0),
		},
	},
	"arm_r": {
		"parts": ["torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"],
		"targets": {
			"upperarm_r": Vector3(14, 0, 16), "forearm_r": Vector3(78, 0, 0), "hand_r": Vector3(10, 0, 0),
			"upperarm_l": Vector3(18, 0, -22), "forearm_l": Vector3(65, 0, 0), "hand_l": Vector3(8, 0, 0),
			"torso": Vector3(-5, 3, -2), "head": Vector3(-6, 5, 0),
		},
	},
	"leg_l": {
		"parts": ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "upperarm_r", "forearm_r", "thigh_l", "shin_l", "foot_l"],
		"targets": {
			"thigh_l": Vector3(10, 0, 0), "shin_l": Vector3(-22, 0, 0), "foot_l": Vector3(8, 0, 0),
			"pelvis": Vector3(0, 0, 2), "torso": Vector3(-4, 1, 4), "head": Vector3(-2, 0, 1),
			"upperarm_l": Vector3(6, 0, 6), "upperarm_r": Vector3(6, 0, -6),
			"forearm_l": Vector3(22, 0, 0), "forearm_r": Vector3(22, 0, 0),
		},
	},
	"leg_r": {
		"parts": ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "upperarm_r", "forearm_r", "thigh_r", "shin_r", "foot_r"],
		"targets": {
			"thigh_r": Vector3(10, 0, 0), "shin_r": Vector3(-22, 0, 0), "foot_r": Vector3(8, 0, 0),
			"pelvis": Vector3(0, 0, -2), "torso": Vector3(-4, -1, -4), "head": Vector3(-2, 0, -1),
			"upperarm_l": Vector3(6, 0, 6), "upperarm_r": Vector3(6, 0, -6),
			"forearm_l": Vector3(22, 0, 0), "forearm_r": Vector3(22, 0, 0),
		},
	},
	"torso": {
		"parts": ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"],
		"targets": {
			"torso": Vector3(-12, 0, 0), "head": Vector3(-10, 0, 0), "pelvis": Vector3(-2, 0, 0),
			"upperarm_l": Vector3(25, 0, -18), "upperarm_r": Vector3(25, 0, 18),
			"forearm_l": Vector3(75, 0, 0), "forearm_r": Vector3(75, 0, 0),
			"hand_l": Vector3(10, 0, 0), "hand_r": Vector3(10, 0, 0),
		},
	},
	"pelvis": {
		"parts": ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "upperarm_r", "forearm_r"],
		"targets": {
			"pelvis": Vector3(-4, 0, 0), "torso": Vector3(-8, 0, 0), "head": Vector3(-4, 0, 0),
			"upperarm_l": Vector3(12, 0, -8), "upperarm_r": Vector3(12, 0, 8),
			"forearm_l": Vector3(38, 0, 0), "forearm_r": Vector3(38, 0, 0),
		},
	},
	"head": {
		"parts": ["torso", "head", "upperarm_l", "forearm_l", "upperarm_r", "forearm_r"],
		"targets": {
			"head": Vector3(-4, 0, 4), "torso": Vector3(-2, 0, 0),
			"upperarm_l": Vector3(4, 0, 4), "upperarm_r": Vector3(4, 0, -4),
			"forearm_l": Vector3(12, 0, 0), "forearm_r": Vector3(12, 0, 0),
		},
	},
}

@export var stiffness := 620.0
@export var damping := 44.0
@export var max_angular_accel := 320.0
@export var root_stiffness := 520.0
@export var root_damping := 42.0
@export var root_max_angular_accel := 220.0
@export var settle_angle_deg := 6.0
@export var settle_rest_error_deg := 11.5
@export var settle_extra_time := 0.50
@export var gravity_compensation := true
@export var gravity_accel := 9.8

var person: Node3D
var mode := "idle"          # idle | reaction | hold
var active := false
var plan: Dictionary = {}
var tracks: Dictionary = {}
var involved: Array = []
var elapsed := 0.0
var duration := 0.0
var _clock := 0.0
var _inertia: Dictionary = {}
var _warned := false

# persistent injuries: kind -> {"severity": float, "remaining": float, "kind": String}
var injuries: Dictionary = {}
var _hold_kind := ""
var _hold_parts: Array = []
var _hold_targets: Dictionary = {}
var _hold_involved: Array = []
var _hold_remaining := 0.0

# per-reaction metrics (read by benchmarks/tools)
var metric_max_ang_vel_deg := 0.0
var metric_max_tilt_deg := 0.0
var metric_max_hinge_violation_deg := 0.0
var metric_max_anatomical_excess_deg := 0.0
var metric_max_settle_error_deg := 0.0
var metric_frames := 0
var metric_completed := false
var metric_completion_time := 0.0
var metric_ragdoll := false
var metric_error_at_duration_deg := 0.0
var metric_final_rest_error_deg := 0.0
var debug_error_deg := 0.0

func _ready() -> void:
	person = get_parent() as Node3D
	set_physics_process(true)

func _reset_metrics() -> void:
	metric_max_ang_vel_deg = 0.0
	metric_max_tilt_deg = 0.0
	metric_max_hinge_violation_deg = 0.0
	metric_max_anatomical_excess_deg = 0.0
	metric_max_settle_error_deg = 0.0
	metric_frames = 0
	metric_completed = false
	metric_completion_time = 0.0
	metric_ragdoll = false
	metric_error_at_duration_deg = 0.0
	metric_final_rest_error_deg = 0.0
	debug_error_deg = 0.0

func metrics() -> Dictionary:
	return {
		"max_ang_vel_deg": metric_max_ang_vel_deg,
		"max_tilt_deg": metric_max_tilt_deg,
		"max_hinge_violation_deg": metric_max_hinge_violation_deg,
		"max_anatomical_excess_deg": metric_max_anatomical_excess_deg,
		"max_settle_error_deg": metric_max_settle_error_deg,
		"frames": metric_frames,
		"completed": metric_completed,
		"completion_time": metric_completion_time,
		"ragdoll": metric_ragdoll,
		"mode": mode,
		"error_at_duration_deg": metric_error_at_duration_deg,
		"final_rest_error_deg": metric_final_rest_error_deg,
	}

func is_busy() -> bool:
	return mode != "idle"

func is_reacting() -> bool:
	return mode == "reaction"

func injury_kinds() -> Array:
	return injuries.keys()

func clear_injuries() -> void:
	injuries.clear()

# ---------------------------------------------------------------- public control

func play(new_plan: Dictionary, extra_parts: Array = [], _dir: Vector3 = Vector3.ZERO, _pos: Vector3 = Vector3.ZERO, _dmg: float = 0.0) -> void:
	if person == null or not is_instance_valid(person) or new_plan.is_empty():
		return
	if mode == "hold":
		_abort_hold(true)
	elif mode == "reaction":
		pass # already loose; keep parts in the new plan
	plan = new_plan
	tracks = plan.get("tracks", {})
	duration = maxf(float(plan.get("duration", 0.8)), 0.1)
	elapsed = 0.0
	_reset_metrics()
	metric_error_at_duration_deg = -1.0
	var wanted: Array = []
	for p in plan.get("parts", []):
		if person.parts.has(p) and not wanted.has(p):
			wanted.append(p)
	for p in extra_parts:
		if person.parts.has(p) and not wanted.has(p):
			wanted.append(p)
	for p in tracks:
		if person.parts.has(p) and not wanted.has(p):
			wanted.append(p)
	involved = []
	for p in wanted:
		if not person.part_detached.get(p, true) and not person.part_destroyed.get(p, true):
			involved.append(p)
	if involved.is_empty():
		mode = "idle"
		active = false
		return
	for p in involved:
		var b: RigidBody3D = person.parts[p]
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		if b.freeze:
			b.freeze = false
	mode = "reaction"
	active = true

func cancel(freeze_parts := false) -> void:
	if mode == "reaction":
		if freeze_parts:
			_freeze_list(involved)
	elif mode == "hold":
		_abort_hold(freeze_parts)
	plan = {}
	tracks = {}
	involved = []
	elapsed = 0.0
	mode = "idle"
	active = false

func on_stand_up() -> void:
	# called by Person after getting back up; resume persistent injury holds
	_try_start_hold()

# ---------------------------------------------------------------- physics ticks

func _physics_process(delta: float) -> void:
	if person == null or not is_instance_valid(person):
		return
	_clock += delta
	var step: float = clampf(delta, 0.0, 0.05)
	_tick_injuries(step)
	if mode == "reaction":
		_tick_reaction(step)
	elif mode == "hold":
		_tick_hold(step)

func _tick_injuries(delta: float) -> void:
	for k in injuries.keys().duplicate():
		var inj: Dictionary = injuries[k]
		inj["remaining"] = float(inj.get("remaining", 0.0)) - delta
		if float(inj.remaining) <= 0.0 and mode != "hold":
			injuries.erase(k)

func _tick_reaction(delta: float) -> void:
	if person.dead or person.ragdoll or person.state != "stagger":
		# Another system (knockdown/death/active ragdoll) owns the bodies now.
		cancel(false)
		return
	elapsed += delta
	metric_frames += 1
	var offsets := {}
	for p in involved:
		var raw: Vector3 = Reactions.sample_tracks(tracks, elapsed, p)
		var clamped: Vector3 = _clamp_offset_deg(p, raw)
		offsets[p] = _scale_for_injury(p, clamped)
	if not injuries.is_empty() and offsets.has("torso"):
		var wob := 1.2 * sin(_clock * 6.5)
		var t: Vector3 = offsets["torso"]
		offsets["torso"] = t + Vector3(0, 0, wob)
	_apply_targets(involved, offsets)
	_update_metrics(offsets)
	var err: float = _max_error_deg(involved, offsets)
	debug_error_deg = err
	metric_max_settle_error_deg = maxf(metric_max_settle_error_deg, err)
	if elapsed >= duration and metric_error_at_duration_deg < 0.0:
		metric_error_at_duration_deg = err
	if elapsed >= duration and ((err <= settle_angle_deg and _rest_error_deg(involved) <= settle_rest_error_deg) or elapsed >= duration + settle_extra_time):
		_finish_reaction()

func _finish_reaction() -> void:
	metric_completed = true
	metric_completion_time = elapsed
	metric_ragdoll = bool(person.ragdoll)
	if metric_error_at_duration_deg < 0.0:
		metric_error_at_duration_deg = debug_error_deg
	var finished_involved: Array = involved.duplicate()
	_freeze_list(finished_involved)
	metric_final_rest_error_deg = _rest_error_deg()
	var inj: Dictionary = plan.get("injury", {})
	# Very light hits only reduce movement; they do not pin a protective hold.
	if not inj.is_empty() and float(inj.get("severity", 0.0)) >= 0.25:
		var kind := str(inj.get("kind", ""))
		if kind != "" and _hold_available(kind):
			injuries[kind] = {
				"severity": float(inj.get("severity", 0.0)),
				"remaining": float(inj.get("duration", 0.0)),
				"kind": kind,
			}
	plan = {}
	tracks = {}
	involved = []
	elapsed = 0.0
	mode = "idle"
	active = false
	if person != null and not person.dead and not person.ragdoll:
		person.state = "idle"
		_try_start_hold()

func _tick_hold(delta: float) -> void:
	if person.dead or person.ragdoll or person.state != "idle":
		cancel(false)
		return
	for p in _hold_involved:
		if not person.parts.has(p) or person.part_detached.get(p, true) or person.part_destroyed.get(p, true):
			_abort_hold(true)
			return
	if not injuries.has(_hold_kind):
		_abort_hold(true)
		return
	var remaining: float = float(injuries[_hold_kind].get("remaining", 0.0))
	if remaining <= 0.0:
		_finish_hold()
		return
	var fade: float = clampf(remaining / 0.45, 0.0, 1.0)
	var offsets := {}
	var sway: float = sin(_clock * 1.7) * 0.7
	for p in _hold_involved:
		var deg: Vector3 = _hold_targets.get(p, Vector3.ZERO)
		if p == "torso" or p == "head":
			deg += Vector3(sway * 0.7, 0, sway * 0.35)
		offsets[p] = deg * fade
	_apply_targets(_hold_involved, offsets)
	# Not part of the reaction benchmark metrics, but keep tilt bounded if queried.
	update_tilt_metric()

func _update_metrics(offsets: Dictionary) -> void:
	var max_w := 0.0
	for p in involved:
		if not person.parts.has(p) or person.part_detached.get(p, true):
			continue
		var b: RigidBody3D = person.parts[p]
		max_w = maxf(max_w, b.angular_velocity.length())
		metric_max_hinge_violation_deg = maxf(metric_max_hinge_violation_deg, _hinge_violation_deg(p))
		metric_max_anatomical_excess_deg = maxf(metric_max_anatomical_excess_deg, _anatomical_excess_deg(p))
	metric_max_ang_vel_deg = maxf(metric_max_ang_vel_deg, rad_to_deg(max_w))
	update_tilt_metric()
	# exact tracking error for settling / metrics
	metric_max_settle_error_deg = maxf(metric_max_settle_error_deg, _max_error_deg(involved, offsets))

func update_tilt_metric() -> void:
	if not person.parts.has("torso"):
		return
	var torso: RigidBody3D = person.parts["torso"]
	var up := torso.global_transform.basis.orthonormalized().y
	metric_max_tilt_deg = maxf(metric_max_tilt_deg, rad_to_deg(acos(clampf(up.dot(Vector3.UP), -1.0, 1.0))))

# ---------------------------------------------------------------- hold / injury

func _hold_available(kind: String) -> bool:
	if not HOLD_POSES.has(kind):
		return false
	var required: Array = []
	match kind:
		"arm_l":
			required = ["upperarm_l", "forearm_l", "hand_l"]
		"arm_r":
			required = ["upperarm_r", "forearm_r", "hand_r"]
		"leg_l":
			required = ["thigh_l", "shin_l", "foot_l"]
		"leg_r":
			required = ["thigh_r", "shin_r", "foot_r"]
		"torso":
			required = ["torso"]
		"pelvis":
			required = ["pelvis"]
		"head":
			required = ["head"]
	for p in required:
		if not person.parts.has(p) or person.part_detached.get(p, true) or person.part_destroyed.get(p, true):
			return false
	return true

func _try_start_hold() -> void:
	if person == null or not is_instance_valid(person):
		return
	if mode != "idle" or person.dead or person.ragdoll or person.state != "idle":
		return
	if person.has_meta("ragdoll_ctl"):
		var ctl = person.get_meta("ragdoll_ctl")
		if is_instance_valid(ctl) and bool(ctl.get("enabled")):
			return
	var best_kind := ""
	var best_sev := -1.0
	for k in injuries.keys():
		if float(injuries[k].get("remaining", 0.0)) <= 0.0:
			injuries.erase(k)
			continue
		if not _hold_available(k):
			continue
		var sev: float = float(injuries[k].get("severity", 0.0))
		if sev < 0.25:
			continue
		if sev > best_sev:
			best_sev = sev
			best_kind = k
	if best_kind == "":
		return
	var pose: Dictionary = HOLD_POSES[best_kind]
	_hold_kind = best_kind
	_hold_parts = pose.get("parts", [])
	_hold_targets = pose.get("targets", {})
	_hold_involved = []
	for p in _hold_parts:
		if person.parts.has(p) and not person.part_detached.get(p, true) and not person.part_destroyed.get(p, true):
			_hold_involved.append(p)
	for p in _hold_involved:
		var b: RigidBody3D = person.parts[p]
		b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		if b.freeze:
			b.freeze = false
	_hold_remaining = float(injuries[best_kind].get("remaining", 0.0))
	mode = "hold"
	active = true

func _abort_hold(freeze_parts: bool) -> void:
	if freeze_parts:
		_freeze_list(_hold_involved)
	_hold_kind = ""
	_hold_parts = []
	_hold_targets = {}
	_hold_involved = []
	_hold_remaining = 0.0
	if mode == "hold":
		mode = "idle"
		active = false

func _finish_hold() -> void:
	_freeze_list(_hold_involved)
	if _hold_kind != "":
		injuries.erase(_hold_kind)
	_hold_kind = ""
	_hold_parts = []
	_hold_targets = {}
	_hold_involved = []
	_hold_remaining = 0.0
	mode = "idle"
	active = false
	_try_start_hold()

# ---------------------------------------------------------------- torque math

# Diagonal inertia in the part's local frame (box formula from the baked part
# size). Keeping per-axis values avoids over-torquing thin twist axes, which
# makes an explicit 60 Hz PD loop chatter.
func _inertia_vec(name: String) -> Vector3:
	if _inertia.has(name):
		return _inertia[name]
	var def: Dictionary = person.part_defs.get(name, {})
	var mass: float = float(def.get("mass", 1.0))
	var size: Vector3 = def.get("size", Vector3(0.2, 0.3, 0.2))
	var ix: float = mass * (size.y * size.y + size.z * size.z) / 12.0
	var iy: float = mass * (size.x * size.x + size.z * size.z) / 12.0
	var iz: float = mass * (size.x * size.x + size.y * size.y) / 12.0
	var iv := Vector3(maxf(ix, 0.0004), maxf(iy, 0.0004), maxf(iz, 0.0004))
	_inertia[name] = iv
	return iv

func _inertia_along(name: String, axis_world: Vector3, body: RigidBody3D) -> float:
	var local_axis: Vector3 = body.global_transform.basis.orthonormalized().inverse() * axis_world
	var iv: Vector3 = _inertia_vec(name)
	return iv.x * local_axis.x * local_axis.x + iv.y * local_axis.y * local_axis.y + iv.z * local_axis.z * local_axis.z

func _clamp_offset_deg(n: String, deg: Vector3) -> Vector3:
	var base := n.get_slice("_", 0)
	if not ANATOMICAL.has(base):
		return deg
	var lim: Array = ANATOMICAL[base]
	return Vector3(
		clampf(deg.x, float(lim[0]), float(lim[1])),
		clampf(deg.y, float(lim[2]), float(lim[3])),
		clampf(deg.z, float(lim[4]), float(lim[5]))
	)

func _injury_kind_for_part(n: String) -> String:
	var base := n.get_slice("_", 0)
	if base in ["upperarm", "forearm", "hand"]:
		return "arm_l" if n.ends_with("_l") else "arm_r"
	if base in ["thigh", "shin", "foot"]:
		return "leg_l" if n.ends_with("_l") else "leg_r"
	if base in ["torso", "pelvis", "head"]:
		return base
	return ""

func _scale_for_injury(n: String, deg: Vector3) -> Vector3:
	var kind: String = _injury_kind_for_part(n)
	if kind != "" and injuries.has(kind):
		var sev: float = float(injuries[kind].get("severity", 0.0))
		return deg * clampf(1.0 - 0.45 * sev, 0.35, 1.0)
	return deg

func _drive_factor(n: String) -> float:
	var kind: String = _injury_kind_for_part(n)
	if kind != "" and injuries.has(kind):
		return 0.85
	return 1.0

func _quat_to_rotvec(q: Quaternion) -> Vector3:
	var qq := q.normalized()
	if qq.w < 0.0:
		qq = Quaternion(-qq.x, -qq.y, -qq.z, -qq.w)
	var v := Vector3(qq.x, qq.y, qq.z)
	var s := v.length()
	if s < 0.000001:
		return v * 2.0
	var angle: float = 2.0 * atan2(s, clampf(qq.w, -1.0, 1.0))
	return v / s * angle

# Joint-local target: the offset is always measured relative to the parent's
# ACTUAL orientation, so lag in a parent never cascades into the children.
func _desired_basis(n: String, offsets: Dictionary) -> Basis:
	var def: Dictionary = person.part_defs.get(n, {})
	var parent := str(def.get("parent", ""))
	var off: Vector3 = offsets.get(n, Vector3.ZERO)
	var off_b := Basis.from_euler(Vector3(deg_to_rad(off.x), deg_to_rad(off.y), deg_to_rad(off.z)))
	var base: Basis
	if parent != "" and person.parts.has(parent) and not person.part_detached.get(parent, true):
		base = person.parts[parent].global_transform.basis.orthonormalized()
	else:
		base = person.global_transform.basis.orthonormalized()
	return base * off_b

# World anchor of a part's joint. The pelvis is the standing root and pivots
# about the midpoint of the planted hips.
func _joint_anchor_world(n: String) -> Vector3:
	if n == "pelvis":
		if person.joints.has("thigh_l") and person.joints.has("thigh_r"):
			var jl: Node3D = person.joints["thigh_l"]
			var jr: Node3D = person.joints["thigh_r"]
			return (jl.global_position + jr.global_position) * 0.5
		return person.global_transform * Vector3(0.0, 1.022, 0.0)
	var ndef: Dictionary = person.part_defs.get(n, {})
	var parent_name := str(ndef.get("parent", ""))
	if parent_name == "" or not person.parts.has(parent_name) or not person.part_defs.has(parent_name):
		return person.global_transform.basis * Vector3.ZERO
	var parent_body: RigidBody3D = person.parts[parent_name]
	var pdef: Dictionary = person.part_defs[parent_name]
	var pivot: Vector3 = ndef.get("pivot", Vector3.ZERO)
	var ppos: Vector3 = pdef.get("pos", Vector3.ZERO)
	return parent_body.global_transform * (pivot - ppos)

# Feedforward torque cancelling this part's own weight about its joint anchor.
func _gravity_comp_torque(n: String, anchor: Vector3) -> Vector3:
	if not person.parts.has(n):
		return Vector3.ZERO
	if person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
		return Vector3.ZERO
	var b: RigidBody3D = person.parts[n]
	return -(b.global_position - anchor).cross(Vector3(0.0, -gravity_accel * b.mass, 0.0))

# The standing pelvis is held up by whichever leg is still planted. Its load
# is the whole unfrozen upper body plus the moving leg, pivoting about that
# planted hip, so the root gets full subtree weight support.
func _pelvis_support_anchor() -> Vector3:
	var l_planted: bool = person.parts.has("thigh_l") and person.parts["thigh_l"].freeze
	var r_planted: bool = person.parts.has("thigh_r") and person.parts["thigh_r"].freeze
	if l_planted and not r_planted and person.joints.has("thigh_l"):
		return person.joints["thigh_l"].global_position
	if r_planted and not l_planted and person.joints.has("thigh_r"):
		return person.joints["thigh_r"].global_position
	if person.joints.has("thigh_l") and person.joints.has("thigh_r"):
		return (person.joints["thigh_l"].global_position + person.joints["thigh_r"].global_position) * 0.5
	return person.global_transform * Vector3(0.0, 1.022, 0.0)

func _pelvis_subtree_load() -> Array:
	var out: Array = []
	var stack: Array = ["pelvis"]
	while not stack.is_empty():
		var n: String = stack.pop_back()
		if not person.parts.has(n) or person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
			continue
		var b: RigidBody3D = person.parts[n]
		if b.freeze:
			continue
		out.append(n)
		for c in person.part_defs:
			if str(person.part_defs[c].get("parent", "")) == n:
				stack.append(c)
	return out

func _pelvis_torque(err_vec: Vector3, omega: Vector3, actual_b: Basis) -> Vector3:
	var anchor: Vector3 = _pelvis_support_anchor()
	var alpha: Vector3 = (err_vec * root_stiffness - omega * root_damping).limit_length(root_max_angular_accel)
	var local_a: Vector3 = actual_b.inverse() * alpha
	var torque: Vector3 = actual_b * (local_a * _inertia_vec("pelvis"))
	if gravity_compensation:
		var load: Array = _pelvis_subtree_load()
		for sn in load:
			var sb: RigidBody3D = person.parts[sn]
			var r: Vector3 = sb.global_position - anchor
			torque += -r.cross(Vector3(0.0, -gravity_accel * sb.mass, 0.0))
	return torque

func _apply_targets(names: Array, offsets: Dictionary) -> void:
	for n in names:
		if not person.parts.has(n):
			continue
		if person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
			continue
		var b: RigidBody3D = person.parts[n]
		if b.freeze:
			continue
		var desired_b: Basis = _desired_basis(n, offsets)
		var actual_b: Basis = b.global_transform.basis.orthonormalized()
		var q_err: Quaternion = desired_b.get_rotation_quaternion() * actual_b.get_rotation_quaternion().inverse()
		var err_vec: Vector3 = _quat_to_rotvec(q_err)
		var parent_name := str(person.part_defs.get(n, {}).get("parent", ""))
		var parent_omega := Vector3.ZERO
		if parent_name != "" and person.parts.has(parent_name):
			var pb: RigidBody3D = person.parts[parent_name]
			if not pb.freeze and not person.part_detached.get(parent_name, true):
				parent_omega = pb.angular_velocity
		var rel_omega: Vector3 = b.angular_velocity - parent_omega
		var kp: float = root_stiffness if n == "pelvis" else stiffness
		var kd: float = root_damping if n == "pelvis" else damping
		var max_a: float = root_max_angular_accel if n == "pelvis" else max_angular_accel
		var alpha: Vector3 = err_vec * kp - rel_omega * kd
		alpha = alpha.limit_length(max_a * _drive_factor(n))
		var torque: Vector3
		if n == "pelvis":
			torque = _pelvis_torque(err_vec, b.angular_velocity, actual_b)
		else:
			var anchor: Vector3 = _joint_anchor_world(n)
			var inertia_vec: Vector3 = _inertia_vec(n)
			var local_alpha: Vector3 = actual_b.inverse() * alpha
			torque = actual_b * (local_alpha * inertia_vec)
			if gravity_compensation:
				torque += _gravity_comp_torque(n, anchor)
		b.apply_torque(torque)
		_apply_hinge_limit(n, b, parent_name)

func _apply_hinge_limit(n: String, b: RigidBody3D, parent_name: String) -> void:
	var base := n.get_slice("_", 0)
	if base != "forearm" and base != "shin":
		return
	if parent_name == "" or not person.parts.has(parent_name):
		return
	var pb: RigidBody3D = person.parts[parent_name]
	var parent_b: Basis = pb.global_transform.basis.orthonormalized()
	var rel_q: Quaternion = parent_b.get_rotation_quaternion().inverse() * b.global_transform.basis.orthonormalized().get_rotation_quaternion()
	var rel_deg: Vector3 = rel_q.get_euler() * (180.0 / PI)
	var push := 0.0
	if base == "forearm" and rel_deg.x < -6.0:
		push = clampf((-6.0 - rel_deg.x) / 15.0, 0.0, 1.0)
	elif base == "shin" and rel_deg.x > 4.0:
		push = clampf((rel_deg.x - 4.0) / 15.0, 0.0, 1.0)
	if push <= 0.0:
		return
	var axis: Vector3 = parent_b.x
	if base == "shin":
		axis = -axis
	var inertia: float = _inertia_along(n, axis, b)
	var rel_axis_omega: float = (b.angular_velocity - pb.angular_velocity).dot(axis)
	var torque: float = (push * 300.0 - rel_axis_omega * 18.0) * inertia
	b.apply_torque(axis * clampf(torque, -inertia * max_angular_accel, inertia * max_angular_accel))

func _max_error_deg(names: Array, offsets: Dictionary) -> float:
	var worst := 0.0
	for n in names:
		if not person.parts.has(n) or person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
			continue
		var b: RigidBody3D = person.parts[n]
		if b.freeze:
			continue
		var off: Vector3 = offsets.get(n, Vector3.ZERO)
		var parent_name := str(person.part_defs.get(n, {}).get("parent", ""))
		var parent_b: Basis
		if parent_name != "" and person.parts.has(parent_name):
			parent_b = person.parts[parent_name].global_transform.basis.orthonormalized()
		else:
			parent_b = person.global_transform.basis.orthonormalized()
		var target_b: Basis = parent_b * Basis.from_euler(Vector3(deg_to_rad(off.x), deg_to_rad(off.y), deg_to_rad(off.z)))
		var actual_b: Basis = b.global_transform.basis.orthonormalized()
		var q_err: Quaternion = target_b.get_rotation_quaternion() * actual_b.get_rotation_quaternion().inverse()
		var ang: float = rad_to_deg(_quat_to_rotvec(q_err).length())
		worst = maxf(worst, ang)
	return worst

func _rest_error_deg(names: Array = []) -> float:
	if person == null:
		return 0.0
	var worst := 0.0
	var base: Basis = person.global_transform.basis.orthonormalized()
	var base_q: Quaternion = base.get_rotation_quaternion()
	var list: Array = names if not names.is_empty() else person.parts.keys()
	for n in list:
		if not person.parts.has(n) or person.part_detached.get(n, true):
			continue
		var b: RigidBody3D = person.parts[n]
		if names.is_empty() and not b.freeze:
			continue
		var q: Quaternion = base_q.inverse() * b.global_transform.basis.orthonormalized().get_rotation_quaternion()
		if q.w < 0.0:
			q = Quaternion(-q.x, -q.y, -q.z, -q.w)
		var v := Vector3(q.x, q.y, q.z)
		var s := v.length()
		var ang := 0.0
		if s > 0.000001:
			ang = 2.0 * atan2(s, clampf(q.w, -1.0, 1.0))
		worst = maxf(worst, rad_to_deg(ang))
	return worst

func _relative_euler_deg(n: String) -> Vector3:
	var parent_name := str(person.part_defs.get(n, {}).get("parent", ""))
	if not person.parts.has(n):
		return Vector3.ZERO
	var b: RigidBody3D = person.parts[n]
	if parent_name == "" or not person.parts.has(parent_name):
		return Vector3.ZERO
	var pb: RigidBody3D = person.parts[parent_name]
	var rel_q: Quaternion = pb.global_transform.basis.orthonormalized().get_rotation_quaternion().inverse() * b.global_transform.basis.orthonormalized().get_rotation_quaternion()
	var deg: Vector3 = rel_q.get_euler() * (180.0 / PI)
	return deg

func _hinge_violation_deg(n: String) -> float:
	var base := n.get_slice("_", 0)
	if base != "forearm" and base != "shin":
		return 0.0
	if person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
		return 0.0
	var deg: Vector3 = _relative_euler_deg(n)
	if base == "forearm":
		return maxf(0.0, -6.0 - deg.x)
	return maxf(0.0, deg.x - 4.0)

func _anatomical_excess_deg(n: String) -> float:
	if person.part_detached.get(n, true) or person.part_destroyed.get(n, true):
		return 0.0
	var base := n.get_slice("_", 0)
	if not ANATOMICAL.has(base):
		return 0.0
	var deg: Vector3 = _relative_euler_deg(n)
	var lim: Array = ANATOMICAL[base]
	var ex := 0.0
	ex = maxf(ex, float(lim[0]) - deg.x)
	ex = maxf(ex, deg.x - float(lim[1]))
	ex = maxf(ex, float(lim[2]) - deg.y)
	ex = maxf(ex, deg.y - float(lim[3]))
	ex = maxf(ex, float(lim[4]) - deg.z)
	ex = maxf(ex, deg.z - float(lim[5]))
	# ignore tiny numeric noise
	return maxf(0.0, ex - 2.0)

func _freeze_body(n: String) -> void:
	if person == null or not person.parts.has(n):
		return
	if person.part_detached.get(n, true):
		return
	var b: RigidBody3D = person.parts[n]
	b.linear_velocity = Vector3.ZERO
	b.angular_velocity = Vector3.ZERO
	b.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	b.freeze = true

func _freeze_list(names: Array) -> void:
	for n in names:
		_freeze_body(n)
