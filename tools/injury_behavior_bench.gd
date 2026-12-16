extends SceneTree
const Behavior = preload("res://scripts/injury_behavior.gd")

func _initialize() -> void:
	var failures: int = 0
	var b = Behavior.new()
	b.on_hit("upperarm_l", 45.0, Vector3(1, 0, 0), 7)
	var r: Dictionary = b.step(0.016, true, true, 1.0, true, true)
	if r.phase != "stagger": failures += 1
	for i in 80:
		r = b.step(0.02, true, true, 1.0, true, true)
	if r.phase != "flee" or not r.hold_injured_arm or r.support_hand != "hand_r": failures += 1
	r = b.step(0.02, true, true, 0.1, true, true)
	if r.phase != "brace" or r.run_away: failures += 1
	r = b.step(0.02, true, false, 0.1, true, true)
	if r.phase != "down": failures += 1
	r = b.step(0.02, true, true, 1.0, true, true)
	if r.phase != "recover": failures += 1
	r = b.step(0.02, false, true, 1.0, true, true)
	if r.phase != "dead" or r.hold_injured_arm or r.run_away: failures += 1
	var leg = Behavior.new()
	leg.on_hit("shin_r", 60.0, Vector3.ZERO)
	r = leg.step(0.016, true, true, 1.0, true, true)
	if r.gait_scale >= 1.0 or r.hold_injured_arm: failures += 1
	print("INJURY_BEHAVIOR_BENCH failures=%d" % failures)
	quit(0 if failures == 0 else 1)
