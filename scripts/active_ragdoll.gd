extends Node
## Experimental torque/impulse controller for Graybox Person nodes.
## Attach as a child of Person. Does not replace existing fall/death logic.
## Set enabled=true to activate. Requires the parent to expose parts, part_defs,
## part_detached and state (as in scripts/person.gd).
@export var enabled := false
@export var desired_velocity := Vector3.ZERO
@export var run := false
@export var walk_speed := 1.7
@export var run_speed := 3.5
@export var balance_gain := 7.0
@export var balance_damping := 2.5
@export var step_frequency := 1.6
@export var step_amplitude := 0.42
@export var recovery_threshold := 0.72

var person: Node3D
var gait_phase := 0.0
var mode := "stand"
var stumble_time := 0.0
var brace_time := 0.0
var recovery_time := 0.0
var was_enabled := false

func _ready() -> void:
	person = get_parent() as Node3D
	set_physics_process(true)

func set_move(direction: Vector3, sprint := false) -> void:
	desired_velocity = Vector3(direction.x, 0.0, direction.z).limit_length(1.0)
	run = sprint

func set_active(on: bool) -> void:
	if on == enabled:
		return
	enabled = on
	if not on and person != null and is_instance_valid(person) and person.has_method("_recover_pose"):
		if person.state in ["active", "recover"] or mode in ["stand", "walk", "run", "stumble", "falling"]:
			person._react_serial += 1
			person.state = "recover"
			person._recover_pose(person._all_attached(), 0.25, person._react_serial)
		mode = "stand"
		was_enabled = false

func _physics_process(delta: float) -> void:
	if not enabled or person == null or not person.is_inside_tree():
		was_enabled = false
		return
	if not person.parts.has("pelvis") or not person.parts.has("torso"):
		return
	if person.dead or person.state in ["dead", "down", "getup", "recover", "stagger"]:
		mode = "ragdoll"
		return
	if not was_enabled:
		# Opt-in only. All connected rigid bodies must participate in simulation.
		for n in person.parts:
			if not person.part_detached[n]:
				person.parts[n].freeze = false
		person.state = "active"
		was_enabled = true
	var pelvis: RigidBody3D = person.parts["pelvis"]
	var torso: RigidBody3D = person.parts["torso"]
	var up := torso.global_transform.basis.y.normalized()
	var tilt := acos(clampf(up.dot(Vector3.UP), -1.0, 1.0))
	var horizontal_speed := Vector2(pelvis.linear_velocity.x, pelvis.linear_velocity.z).length()
	var unstable := tilt > recovery_threshold
	if unstable:
		stumble_time += delta
		mode = "stumble"
		brace_time = minf(brace_time + delta, 0.4)
	else:
		stumble_time = maxf(stumble_time - delta * 2.0, 0.0)
		brace_time = maxf(brace_time - delta, 0.0)
		mode = "run" if run and desired_velocity.length() > 0.1 else ("walk" if desired_velocity.length() > 0.1 else "stand")
	# Apply bounded corrective torque around the centre of mass.
	var axis := up.cross(Vector3.UP)
	var correction := axis * balance_gain - torso.angular_velocity * balance_damping
	if correction.length() > 24.0:
		correction = correction.normalized() * 24.0
	torso.apply_torque(correction * torso.mass)
	# Pelvis propulsion is an impulse-controlled target, not a transform tween.
	var target := desired_velocity * (run_speed if run else walk_speed)
	var planar := Vector3(pelvis.linear_velocity.x, 0.0, pelvis.linear_velocity.z)
	var change := (target - planar).limit_length(4.0 * delta)
	if not unstable:
		pelvis.apply_central_impulse(change * pelvis.mass)
	# Swing the legs in alternating phases; equal/opposite torque reduces drift.
	gait_phase += delta * TAU * step_frequency * (1.55 if run else 1.0) * clampf(horizontal_speed / maxf(walk_speed, 0.1), 0.25, 1.8)
	var moving := desired_velocity.length() > 0.1 and not unstable
	for side in ["l", "r"]:
		var side_s: String = str(side)
		var bone_name: String = "thigh_" + side_s
		if not person.parts.has(bone_name) or person.part_detached[bone_name]:
			continue
		var thigh: RigidBody3D = person.parts[bone_name]
		var sign_side := 1.0 if side_s == "l" else -1.0
		var target_angle := sin(gait_phase + (0.0 if side_s == "l" else PI)) * step_amplitude * (1.35 if run else 1.0) if moving else 0.0
		var relative_angle: float = (pelvis.global_transform.basis.inverse() * thigh.global_transform.basis).get_euler().x
		var relative_speed: float = thigh.angular_velocity.dot(pelvis.global_transform.basis.x) - pelvis.angular_velocity.dot(pelvis.global_transform.basis.x)
		var drive := clampf((target_angle - relative_angle) * 12.0 - relative_speed * 2.5, -18.0, 18.0)
		thigh.apply_torque(pelvis.global_transform.basis.x * drive * thigh.mass)
		var arm_name: String = "upperarm_" + side_s
		if unstable and person.parts.has(arm_name):
			var arm: RigidBody3D = person.parts[arm_name]
			if not person.part_detached[arm_name]:
				arm.apply_torque(pelvis.global_transform.basis.z * sign_side * arm.mass * 3.0)
	if unstable and stumble_time > 0.65:
		# Existing Person knockdown/recovery remains the authoritative fallback.
		mode = "falling"
		if person.has_method("_knockdown"):
			person._knockdown("pelvis", pelvis.global_position, -up, 35.0)

func metrics() -> Dictionary:
	if person == null or not person.parts.has("torso"):
		return {"mode": "unavailable", "tilt_deg": 0.0, "speed": 0.0}
	var torso: RigidBody3D = person.parts["torso"]
	var pelvis: RigidBody3D = person.parts["pelvis"]
	return {"mode": mode, "tilt_deg": rad_to_deg(acos(clampf(torso.global_transform.basis.y.dot(Vector3.UP), -1.0, 1.0))), "speed": Vector2(pelvis.linear_velocity.x, pelvis.linear_velocity.z).length()}
