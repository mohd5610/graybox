extends "res://scripts/person.gd"
## Experimental non-graphic fall physics. Keeps the original person.gd unchanged.
## Instead of setting velocities on every limb, push the torso/pelvis and let
## the existing joints transfer motion through the body.

const FALL_PUSH_MIN := 0.8
const FALL_PUSH_MAX := 2.5
const FALL_TORQUE_MAX := 3.0

func _launch(deadly: bool, pname: String, world_pos: Vector3, dir: Vector3, dmg: float, leg_hit := false) -> void:
	var direction := dir.normalized() if dir.length_squared() > 0.0001 else -global_basis.z
	var leg := leg_hit or pname.get_slice("_", 0) in ["thigh", "shin", "foot"]
	var power := clampf(dmg / 35.0, FALL_PUSH_MIN, FALL_PUSH_MAX)
	if deadly:
		power *= 1.15
	if leg:
		power *= 0.65

	for n in parts:
		if not part_detached.get(n, true):
			var body: RigidBody3D = parts[n]
			body.sleeping = false

	var core_name := "pelvis" if leg else "torso"
	if not parts.has(core_name) or part_detached.get(core_name, true):
		core_name = "pelvis" if parts.has("pelvis") and not part_detached.get("pelvis", true) else ""
	if core_name == "":
		return

	var core: RigidBody3D = parts[core_name]
	var impulse := (direction + Vector3.UP * (0.08 if leg else 0.16)).normalized() * core.mass * power
	var offset := Vector3.ZERO
	if pname == core_name and world_pos != Vector3.ZERO:
		offset = (world_pos - core.global_position).limit_length(0.45)
	core.apply_impulse(impulse, offset)

	# A small, bounded rotation produces a topple without a forced somersault.
	var horizontal := Vector3(direction.x, 0.0, direction.z)
	if horizontal.length_squared() > 0.0001:
		var axis := Vector3.UP.cross(horizontal.normalized())
		core.apply_torque_impulse(axis * minf(core.mass * power * 0.15, FALL_TORQUE_MAX))

	# Brief limb movement, then the joints and gravity take over.
	_flail_t = FLAIL_TIME * 0.35
	_flail_power = 0.2
