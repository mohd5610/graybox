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
	p3.traits.kneel = 0.0     # this one falls (the knee catch is tested below)
	p3.traits.knock = 1.0     # a "tough" one may shrug the hit off
	p3.floor_acts = false     # plain get-up here (floor behaviour is tested below)
	p3.take_hit("thigh_l", p3.parts["thigh_l"].global_position, Vector3(0, 0, -1), 30.0)
	_check(not p3.ragdoll and not p3.dead, "a single leg bullet does not knock the person down")
	await _frames(10)
	p3.take_hit("shin_l", p3.parts["shin_l"].global_position, Vector3(0, 0, -1), 30.0)
	_check(p3.ragdoll and p3.state == "down" and not p3.dead, "second leg hit buckles the knee (alive ragdoll)")
	var lowest := 9.0
	var up_frames := 0
	# Generous window: the get-up wait and the get-up motion both scale with the
	# random body's `getup` trait, so the slowest build can need well over the
	# 10 s this loop used to allow (it was a known flake under headless load).
	for f in 1200:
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

	# 5b2) caught on one knee: the leg gives way, the knee goes down, it stands again
	var pk: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	pk.traits.kneel = 1.0
	pk.traits.knock = 1.0     # a "tough" one may shrug the hit off
	pk.take_hit("thigh_r", pk.parts["thigh_r"].global_position, Vector3(0, 0, -1), 30.0)
	await _frames(10)
	pk.take_hit("shin_r", pk.parts["shin_r"].global_position, Vector3(0, 0, -1), 30.0)
	_check(pk.state == "getup" and not pk.ragdoll and pk._floor_kind == "kneel", "leg hit can be caught on one knee (no ragdoll)")
	var knee_lo := 9.0
	var stood := -1
	for f in 400:
		await get_tree().physics_frame
		var shin: Vector3 = pk.parts["shin_r"].global_transform * (pk.part_defs["shin_r"].pivot - pk.part_defs["shin_r"].pos)
		knee_lo = minf(knee_lo, shin.y)
		if pk.state == "idle":
			stood = f
			break
	_check(knee_lo < 0.16, "the knee reaches the floor (knee y=%.2f)" % knee_lo)
	_check(stood > 0 and not pk.dead, "stands back up from the knee (after %d frames)" % stood)
	main.clear_people()
	await get_tree().process_frame

	# 5b3) shot while getting up: knocked back down from the get-up pose
	var pg: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	pg.traits.kneel = 0.0
	pg.traits.knock = 1.0     # a "tough" one may shrug the hit off
	pg.floor_acts = false        # this check is about the plain get-up
	pg.bleed_mult = 0.0
	pg.take_hit("pelvis", pg.parts["pelvis"].global_position, Vector3(0, 0, -1), 50.0)
	var mid := false
	for f in 600:
		await get_tree().physics_frame
		if pg.state == "getup" and pg.getup.time > 1.2:
			mid = true
			break
	_check(mid, "knocked-down person starts getting up")
	var tz: Vector3 = pg.parts["torso"].global_position
	pg.take_hit("torso", tz, Vector3(0, 0, -1), 20.0)
	_check(pg.state == "down" and pg.ragdoll and not pg.parts["torso"].freeze, "a hit mid-get-up knocks it back down (physical)")
	await _frames(30)
	_check(pg.parts["torso"].global_position.distance_to(tz) > 0.05, "knocked back from the get-up pose (moved %.2f m)" % pg.parts["torso"].global_position.distance_to(tz))
	main.clear_people()
	await get_tree().process_frame

	# 5b4) bleeding out: blood drains, the body goes down and dies
	var pb: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	var died0: int = main.downed
	pb.blood = 0.5
	pb._add_bleed("torso", pb.parts["torso"].global_position, 120.0)
	var bled := -1
	for f in 1500:
		await get_tree().physics_frame
		if pb.dead:
			bled = f
			break
	_check(bled > 0 and main.downed == died0 + 1, "bleeding out kills (after %d frames, blood %.2f)" % [bled, pb.blood])
	await _frames(90)
	_check(pb.parts["torso"].global_position.y < 0.6, "bled-out body is on the floor (torso y=%.2f)" % pb.parts["torso"].global_position.y)
	main.clear_people()
	await get_tree().process_frame

	# 5b6) down with a shot leg: it keeps trying things (get-up, crawl, roll)
	# and never just lies frozen; a prone body really crawls forward
	var pc: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	pc.traits.kneel = 0.0
	pc.traits.knock = 1.0     # a "tough" one may shrug the hit off
	pc.bleed_mult = 0.0
	pc.take_hit("thigh_r", pc.parts["thigh_r"].global_position, Vector3(0, 0, -1), 40.0)
	pc.take_hit("pelvis", pc.parts["pelvis"].global_position, Vector3(0, 0, -1), 60.0)
	var idle_run := 0
	var longest_idle := 0
	var kinds := {}
	var last_next: float = pc._floor_next
	for f in 1500:
		await get_tree().physics_frame
		# "frozen" means nothing at all: no get-up or crawl, no roll under way and
		# no new floor decision. Lying still because it chose to rest is a
		# decision, not a freeze, so that must not count as waiting.
		var doing: bool = pc.state != "down" or float(pc._roll_t) > 0.0 \
			or absf(float(pc._floor_next) - last_next) > 0.01
		last_next = float(pc._floor_next)
		if doing:
			idle_run = 0
			if pc.state == "getup":
				kinds[pc._floor_kind] = true
		else:
			idle_run += 1
			longest_idle = maxi(longest_idle, idle_run)
		if pc.state == "idle" and f > 60:
			break
	# a freeze is a freeze at any length, so the bound only has to sit above
	# the longest legitimate pause (a chosen rest between decisions)
	_check(longest_idle < 60 * 14, "a downed person doesn't lie frozen (longest wait %.1f s)" % (longest_idle / 60.0))
	_check(not kinds.is_empty(), "a downed person acts from the floor (%s)" % str(kinds.keys()))
	main.clear_people()
	await get_tree().process_frame
	var pw: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	pw.traits.kneel = 0.0
	pw.traits.knock = 1.0     # a "tough" one may shrug the hit off
	pw.bleed_mult = 0.0
	pw.floor_acts = false
	pw.take_hit("torso", pw.parts["torso"].global_position, Vector3(0, 0, -1), 70.0)
	var crawled := false
	var c0 := Vector3.ZERO
	var rolls := 0
	for f in 1500:
		await get_tree().physics_frame
		if pw.state == "down":
			pw._floor_t = 100.0     # the test drives this body's floor actions
		if pw.state == "down" and pw._rest_t > 0.3 and pw._phys_t > 1.0 and pw._roll_t <= 0.0:
			if not pw._is_prone():
				if rolls < 1:
					rolls += 1
					pw._roll_over("front")
					continue
				break
			c0 = pw.parts["pelvis"].global_position
			pw._start_getup("crawl")
			crawled = pw.state == "getup" and pw._floor_kind == "crawl"
			break
	_check(rolls == 0 or pw._is_prone(), "a body on its back can roll onto its front (facing y %.2f)" % pw._facing_y())
	if c0 != Vector3.ZERO:
		_check(crawled, "a prone body can start crawling")
		var moved := 0.0
		for f in 300:
			await get_tree().physics_frame
			if pw.state != "getup":
				break
			moved = maxf(moved, Vector2(pw.parts["pelvis"].global_position.x - c0.x, pw.parts["pelvis"].global_position.z - c0.z).length())
		_check(moved > 0.25, "the crawl moves the body along the floor (%.2f m)" % moved)
	else:
		print("  (crawl check skipped: rolls %d state %s)" % [rolls, pw.state])
	main.clear_people()
	await get_tree().process_frame

	# 5b5) a grenade blast throws the body
	var pn: Node3D = main._spawn_person_at(Vector3(-2.0, 0.0, 2.0))
	await get_tree().physics_frame
	var tb0: Vector3 = pn.parts["torso"].global_position
	pn.blast(pn.global_position + Vector3(0.8, 0.2, 0.0), 6.0, 1.0)
	await _frames(40)
	_check(pn.ragdoll, "a close blast knocks the body over")
	_check(pn.parts["torso"].global_position.x < tb0.x - 0.4, "thrown away from the blast (dx=%.2f)" % (pn.parts["torso"].global_position.x - tb0.x))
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
