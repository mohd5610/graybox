extends Node
## Mohdk Sandbox: deterministic procedural reaction planner.
## Attach as a child of a person and call react() from the damage pipeline.
## Does not replace the existing physics or ragdoll controller.
class_name DummyReactions

signal reaction_requested(plan: Dictionary)

const PARTS := ["head", "torso", "pelvis", "upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "hand_l", "hand_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r"]
const INTENSITIES := ["light", "medium", "heavy", "critical"]
const DIRECTIONS := ["front", "back", "side"]
const STYLES := ["flinch", "guard", "recover"]
const DURATION := {"light": 0.24, "medium": 0.46, "heavy": 0.72, "critical": 1.05}

var last_plan: Dictionary = {}
var elapsed := 0.0
var active := false

static func scenario_count() -> int:
	return PARTS.size() * INTENSITIES.size() * DIRECTIONS.size() * STYLES.size()

static func classify_intensity(damage: float) -> String:
	if damage < 12.0:
		return "light"
	if damage < 30.0:
		return "medium"
	if damage < 65.0:
		return "heavy"
	return "critical"

static func classify_direction(local_hit: Vector3) -> String:
	if absf(local_hit.x) > absf(local_hit.z):
		return "side"
	return "front" if local_hit.z < 0.0 else "back"

static func build_plan(part: String, intensity: String, direction: String, style: String) -> Dictionary:
	if not PARTS.has(part) or not INTENSITIES.has(intensity) or not DIRECTIONS.has(direction) or not STYLES.has(style):
		return {}
	var level: int = INTENSITIES.find(intensity)
	var strength: float = [0.18, 0.38, 0.68, 1.0][level]
	var side := -1.0 if part.ends_with("_l") else 1.0
	var arm := part.begins_with("upperarm") or part.begins_with("forearm") or part.begins_with("hand")
	var leg := part.begins_with("thigh") or part.begins_with("shin") or part.begins_with("foot")
	var primary := "torso" if part == "pelvis" else part
	var targets := {}
	# Relative angular targets in radians. Physics controller should treat these
	# as *soft* targets, never teleport a RigidBody3D to these rotations.
	if arm:
		targets[primary] = Vector3(-0.45 * strength, 0.0, side * 0.35 * strength)
		targets["torso"] = Vector3(0.10 * strength, 0.0, -side * 0.10 * strength)
		if style == "guard":
			targets["forearm_l"] = Vector3(-0.65 * strength, 0.0, -0.15)
			targets["forearm_r"] = Vector3(-0.65 * strength, 0.0, 0.15)
	elif leg:
		targets[primary] = Vector3(0.30 * strength, 0.0, side * 0.12 * strength)
		targets["torso"] = Vector3(0.18 * strength, 0.0, -side * 0.15 * strength)
	else:
		targets[primary] = Vector3(0.28 * strength, 0.0, side * 0.08 * strength)
		targets["head"] = Vector3(-0.12 * strength, 0.0, 0.0)
	if direction == "back":
		for key in targets:
			var v: Vector3 = targets[key]
			targets[key] = Vector3(-v.x, v.y, v.z)
	elif direction == "side":
		targets["torso"] = Vector3(0.0, side * 0.18 * strength, side * 0.22 * strength)
	if style == "recover":
		strength *= 0.45
		for key in targets:
			targets[key] *= 0.45
	return {"id": "%s:%s:%s:%s" % [part, intensity, direction, style], "part": part, "intensity": intensity, "direction": direction, "style": style, "duration": DURATION[intensity], "strength": strength, "pose_targets": targets, "hold_injured_limb": arm and style == "guard", "balance_step": leg and level >= 1, "brace": level >= 2 and style == "guard"}

func react(part: String, damage: float, local_hit: Vector3, style: String = "flinch") -> Dictionary:
	var plan := build_plan(part, classify_intensity(maxf(damage, 0.0)), classify_direction(local_hit), style)
	if plan.is_empty():
		return {}
	last_plan = plan
	elapsed = 0.0
	active = true
	reaction_requested.emit(plan)
	return plan

func _physics_process(delta: float) -> void:
	if not active:
		return
	elapsed += maxf(delta, 0.0)
	if elapsed >= float(last_plan.duration):
		active = false

func blend_weight() -> float:
	if not active or last_plan.is_empty():
		return 0.0
	var t := clampf(elapsed / maxf(float(last_plan.duration), 0.001), 0.0, 1.0)
	return sin(PI * t) * float(last_plan.strength)
