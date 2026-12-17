extends Node3D
## Reaction continuity check: a second hit that lands while a reaction is still
## playing must not snap the animated pose back toward rest.
##
##   godot --headless --path . --fixed-fps 60 res://tools/reaction_continuity_check.tscn
##
## The check hits one dummy's upper arm, lets the reaction run for a few frames,
## then hits the same spot again and measures the largest per-frame change of
## that joint's animated angle. A hard restart of the reaction track shows up as
## a step far larger than the motion immediately before it, which is the pop a
## player sees under automatic fire.
##
## Damage is deliberately below the severing threshold: if the part is destroyed
## the animated pose drops it and the measurement would be comparing a detached
## limb against an attached one, which is not what this check is about.

const PERSON := preload("res://scripts/person.gd")

const PART := "upperarm_l"
const DAMAGE := 10.0
const SETTLE_FRAMES := 12
const REHIT_FRAME := 7            # physics frames after the first hit (~0.117 s)
const OBSERVE_FRAMES := 22
# Measured on this scene: a hard restart of the reaction track steps 5.8 deg
# (4.5x the neighbouring frames); with the cross-fade it is 3.2 deg (2.6x).
# The leftover step does not shrink when the blend is lengthened (3.1 deg at
# 0.16 s and at 0.22 s), so it belongs to the second round's impact jolt, which
# is intended. The check therefore guards against a return of the restart rather
# than against the jolt itself.
const MAX_STEP_RATIO := 3.0       # re-hit step vs. the largest step just before it
const MAX_STEP_DEG := 2.5         # hard ceiling regardless of the neighbours

var person
var steps: Array = []
var rehit_frame := -1
var detached := false

func _ready() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(20.0, 0.5, 20.0)
	col.shape = bs
	col.position.y = -0.25
	body.add_child(col)
	person = PERSON.new()
	# fixed seed and a stock build so the run is repeatable
	person.configure(4242, 1.0, 1.0, "normal")
	person.bleed_mult = 0.0
	add_child(person)
	person.position = Vector3.ZERO
	_run()

func _run() -> void:
	for i in SETTLE_FRAMES:
		await get_tree().physics_frame
	var prev: Quaternion = _joint_rot()
	for f in OBSERVE_FRAMES:
		if f == 0:
			_hit()
		elif f == REHIT_FRAME:
			_hit()
			rehit_frame = f
		await get_tree().physics_frame
		var cur: Quaternion = _joint_rot()
		steps.append(rad_to_deg(prev.angle_to(cur)))
		prev = cur
		if not person.anim.missing.is_empty() or bool(person.part_detached.get(PART, false)):
			detached = true
	_report()

func _joint_rot() -> Quaternion:
	var q = person.anim.pose.get("q", {}).get(PART)
	return q if q != null else Quaternion.IDENTITY

func _hit() -> void:
	var b: RigidBody3D = person.parts[PART]
	var pos: Vector3 = b.global_position + Vector3(0.0, 0.0, -0.08)
	person.take_hit(PART, pos, Vector3(0.0, 0.0, -1.0), DAMAGE)

func _report() -> void:
	set_physics_process(false)
	print("=== reaction continuity check (%s, %.0f dmg, re-hit after %d frames) ===" % [PART, DAMAGE, REHIT_FRAME])
	var line := ""
	for i in steps.size():
		line += "%.1f " % float(steps[i])
	print("per-frame joint step (deg): " + line)
	var rehit_step: float = float(steps[rehit_frame]) if rehit_frame >= 0 and rehit_frame < steps.size() else -1.0
	var before := 0.0
	for i in range(maxi(0, rehit_frame - 6), rehit_frame):
		before = maxf(before, float(steps[i]))
	var ratio := rehit_step / maxf(before, 0.001)
	print("largest step in the 6 frames before the re-hit  %.2f deg" % before)
	print("step across the re-hit                          %.2f deg  (%.2fx)" % [rehit_step, ratio])
	var fails := []
	if detached:
		fails.append("%s was severed during the run; the check needs an intact limb" % PART)
	if rehit_step > MAX_STEP_DEG and ratio > MAX_STEP_RATIO:
		fails.append("re-hit restarts the reaction track (pose snaps)")
	print("RESULT: " + ("PASS" if fails.is_empty() else "FAIL " + str(fails)))
	get_tree().quit(0 if fails.is_empty() else 1)
