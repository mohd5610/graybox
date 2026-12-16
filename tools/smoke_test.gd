extends Node
## Headless logic smoke test. Run with:
##   godot --headless --path . --fixed-fps 60 -- --smoke

var main: Node
var fails := 0

func _ready() -> void:
	main = get_parent()
	call_deferred("_run")

func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  " + label)
	else:
		fails += 1
		print("FAIL  " + label)

func _run() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame

	# 1) structure
	var p: Node3D = main._spawn_person_at(Vector3(0.0, 0.0, 0.0))
	await get_tree().physics_frame
	_check(p.parts.size() == 15, "person has 15 body parts (got %d)" % p.parts.size())
	_check(p.joints.size() == 14, "person has 14 joints (got %d)" % p.joints.size())

	# 2) limb hit + stagger and recovery
	p.take_hit("upperarm_l", p.parts["upperarm_l"].global_position, Vector3(0, 0, -1), 10.0)
	_check(not p.part_destroyed["upperarm_l"], "light arm hit does not destroy arm")
	_check(p.part_hp["upperarm_l"] < 50.0, "arm hp reduced after hit")
	_check(not p.ragdoll, "person stays standing after light arm hit")
	await _frames(50)
	_check(p.parts["upperarm_l"].freeze, "arm re-freezes after stagger")
	_check(not p.ragdoll and not p.dead, "person alive after arm hit")

	# 3) sever forearm: forearm + hand detach, body stands
	var hand_before: Vector3 = p.parts["hand_l"].global_position
	p.take_hit("forearm_l", p.parts["forearm_l"].global_position, Vector3(0, 0, -1), 60.0)
	_check(p.part_detached["forearm_l"], "forearm severed")
	_check(p.part_detached["hand_l"], "hand comes off with forearm")
	_check(not p.part_detached["upperarm_l"], "upper arm stays attached")
	_check(not p.ragdoll, "body still standing after losing forearm")
	await _frames(45)
	var hand_after: Vector3 = p.parts["hand_l"].global_position
	_check(hand_after.distance_to(hand_before) > 0.3, "severed hand fell / moved (%.2f m)" % hand_after.distance_to(hand_before))

	# 4) headshot destroys head, decapitates and collapses the ragdoll
	var head_pos: Vector3 = p.parts["head"].global_position
	p.take_hit("head", head_pos, Vector3(0, 0, -1), 30.0)
	_check(p.part_destroyed["head"], "head destroyed by one bullet (headshot x2.2)")
	_check(p.part_detached["head"], "head detached")
	_check(p.ragdoll, "body collapsed into ragdoll")
	_check(p.dead, "person marked dead")
	_check(main.downed == 1, "main counted the death")
	await _frames(90)
	_check(p.parts["torso"].global_position.y < 0.9, "ragdoll fell to floor (torso y=%.2f)" % p.parts["torso"].global_position.y)

	# 5) thigh destruction collapses a fresh person
	var p2: Node3D = main._spawn_person_at(Vector3(3.0, 0.0, 2.0))
	await get_tree().physics_frame
	p2.take_hit("thigh_r", p2.parts["thigh_r"].global_position, Vector3(1, 0, 0), 100.0)
	_check(p2.part_detached["thigh_r"], "thigh severed")
	_check(p2.ragdoll, "thigh loss collapses the body")

	# 6) spawn in front + clear
	var before: int = main.people.size()
	main.spawn_in_front()
	_check(main.people.size() == before + 1, "G spawns a person in front of the player")
	main.clear_people()
	await get_tree().process_frame
	_check(main.people.is_empty() and main.spawned_total == 0, "X clears everyone")

	# 5b) one leg bullet staggers; a second one buckles the knee -> fall ->
	# lies there a moment -> gets back up alive
	var p3: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	p3.take_hit("thigh_l", p3.parts["thigh_l"].global_position, Vector3(0, 0, -1), 30.0)
	_check(not p3.ragdoll and not p3.dead, "a single leg bullet does not knock the person down")
	await _frames(10)
	p3.take_hit("shin_l", p3.parts["shin_l"].global_position, Vector3(0, 0, -1), 30.0)
	_check(p3.ragdoll and p3.state == "down" and not p3.dead, "second leg hit buckles the knee (alive ragdoll)")
	var lowest := 9.0
	var up_frames := 0
	for f in 600:
		await get_tree().physics_frame
		lowest = minf(lowest, p3.parts["torso"].global_position.y)
		if p3.state == "idle":
			up_frames = f
			break
	_check(lowest < 0.6, "knocked-down body fell to the floor (lowest torso y=%.2f)" % lowest)
	_check(not p3.ragdoll and not p3.dead and p3.state == "idle", "knocked-down person got back up alive (after %d frames)" % up_frames)
	await _frames(20)
	_check(p3.parts["torso"].global_position.y > 1.1, "back on feet at standing height (torso y=%.2f)" % p3.parts["torso"].global_position.y)
	_check(main.downed == 0, "knockdown survivor is not counted as downed (downed=%d)" % main.downed)
	main.clear_people()
	await get_tree().process_frame

	# 5c) a headshot drops the body where it stands (no movie launch)
	var p4: Node3D = main._spawn_person_at(Vector3(4.0, 0.0, 2.0))
	await get_tree().physics_frame
	var t0: Vector3 = p4.parts["torso"].global_position
	p4.take_hit("head", p4.parts["head"].global_position + Vector3(0, 0, 0.05), Vector3(0, 0, -1), 30.0)
	await _frames(120)
	var t1: Vector3 = p4.parts["torso"].global_position
	var travel := Vector2(t1.x - t0.x, t1.z - t0.z).length()
	_check(travel < 1.2, "headshot collapses in place (torso moved %.2f m)" % travel)
	_check(t1.y < 0.9, "headshot body is on the floor (torso y=%.2f)" % t1.y)
	main.clear_people()
	await get_tree().process_frame

	# 6b) fly mode toggles and moves without gravity, bounded to the arena
	main.player.set_flying(true)
	main.player.global_position = Vector3(0, 5, 0)
	var before_pos: Vector3 = main.player.global_position
	main.player.velocity = Vector3(0, 0, -10)
	for i in 10:
		await get_tree().physics_frame
	_check(main.player.flying, "fly mode active")
	_check(main.player.global_position.y > 4.5, "fly mode ignores gravity (y=%.2f)" % main.player.global_position.y)
	main.player.global_position = Vector3(500, 500, 500)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(main.player.global_position.x <= 21.5 and main.player.global_position.y <= 9.6, "fly mode clamps to arena")
	main.player.set_flying(false)
	main.player.global_position = Vector3(0, 0.05, 9.0)
	await get_tree().physics_frame
	_check(main.player.flying == false, "fly mode toggles off")

	# 7) world raycast from the player camera should hit something
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var cam: Camera3D = main.player.camera
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, cam.global_position - cam.global_transform.basis.z * 100.0, 1 | 2)
	var hit := space.intersect_ray(q)
	_check(not hit.is_empty(), "player camera ray hits the arena")

	print("SMOKE RESULT: %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame
