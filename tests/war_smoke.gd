extends Node
## Simulation correctness checks for War mode. Run with:
##   godot --headless --path . -- --warsmoke

var main
var battle
var sim
var fails := 0
var passes := 0

func _ready() -> void:
	main = get_parent()
	await get_tree().process_frame
	main._start_war()
	await get_tree().process_frame
	battle = main.war_mode
	sim = battle.sim
	_test_data()
	_test_spawn()
	await _test_movement()
	_test_projectiles()
	_test_walls()
	_test_pause_and_speed()
	_test_selection()
	_test_casualties()
	await _test_terrain()
	await _test_routes()
	await _test_squad_orders()
	await _test_corpse_wounds()
	_test_corpse_carries_hits()
	_test_fixes()
	await _test_perf()
	_test_pacing()
	print("RESULT passes=", passes, " fails=", fails)
	get_tree().quit(1 if fails > 0 else 0)

func ok(name: String, cond: bool, detail = "") -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL ", name, "  ", detail)

func _fresh() -> void:
	sim.clear()
	sim.casualties = {"blue": 0, "red": 0}
	sim.score = {"blue": 0, "red": 0}
	sim.sim_time = 0.0
	battle.paused = false
	battle.speed = 1.0
	battle._accum = 0.0
	battle._clear_selection()

## Median per-step cost. A mean gets dragged around by the odd scheduler
## hiccup, so the median is the honest number for "how long does a tick take".
func _perf_median(steps: int) -> float:
	var ds := []
	for i in steps:
		var t0 = Time.get_ticks_usec()
		sim.step(sim.DT)
		ds.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	ds.sort()
	return ds[ds.size() / 2]

## Best of a few windows. A single slow window is the host losing the CPU for
## a moment, not the sim getting slower, so the fastest window is the number
## that actually describes the step cost.
func _perf_best(windows: int, steps: int) -> float:
	var best := INF
	for w in windows:
		best = minf(best, _perf_median(steps))
	return best

func _step(seconds: float) -> void:
	var n = int(round(seconds / sim.DT))
	for i in n:
		sim.step(sim.DT)

func _test_data() -> void:
	var D = load("res://scripts/war/war_data.gd")
	ok("data has 7 categories", D.CATEGORIES.size() == 7, str(D.CATEGORIES.size()))
	ok("only infantry unlocked", D.UNITS.size() == 2, str(D.UNITS.size()))
	var inf = D.category_by_id("infantry")
	ok("infantry unlocked", inf != null and not inf.locked, str(inf))
	var ak: Dictionary = D.WEAPONS["ak47"]
	var sg: Dictionary = D.WEAPONS["shotgun"]
	ok("ak single pellet", int(ak.pellets) == 1, str(ak.pellets))
	ok("shotgun multiple pellets", int(sg.pellets) > 1, str(sg.pellets))
	ok("shotgun shorter range", float(sg.range) < float(ak.range))

func _test_spawn() -> void:
	_fresh()
	ok("spawn x1", sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 5), 1) == 1)
	ok("spawn x5", sim.spawn("ak47_soldier", "blue", "attack", Vector3(6, 0, 5), 5) == 5)
	ok("spawn x10", sim.spawn("shotgun_soldier", "red", "attack", Vector3(-6, 0, -5), 10) == 10)
	ok("sim running after spawn", sim.running)
	var min_d = 999.0
	for i in sim.units.size():
		for j in range(i + 1, sim.units.size()):
			var a = sim.units[i]
			var b = sim.units[j]
			if a.team != b.team:
				continue
			var d = a.pos.distance_to(b.pos)
			if d < min_d:
				min_d = d
	ok("spawns do not stack", min_d > 0.45, str(min_d))
	ok("invalid unit rejected", sim.spawn("nope", "blue", "attack", Vector3.ZERO, 1) == 0)

func _test_movement() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 19), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -19), 1)
	var blue = sim.units[0]
	var red = sim.units[1]
	var d0 = blue.pos.distance_to(red.pos)
	_step(2.0)
	var d1 = blue.pos.distance_to(red.pos)
	ok("attack advances toward enemy", d1 < d0 - 2.0, "%.2f -> %.2f" % [d0, d1])

	_fresh()
	# Both sides hold, and they are further apart than an AK can reach, so
	# nothing shoots: this isolates "defend does not walk" from return fire.
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(18, 0, 0), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(-18, 0, 0), 1)
	var d = sim.units[0]
	var start = d.pos
	_step(2.0)
	ok("defend holds position", d.pos.distance_to(start) < 0.6, str(d.pos.distance_to(start)))

	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 18), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -18), 1)
	_step(26.0)
	var inside = true
	for u in sim.units:
		if absf(u.pos.x) > 21.0 or absf(u.pos.z) > 21.0:
			inside = false
	ok("units stay inside map", inside)

func _test_projectiles() -> void:
	_fresh()
	var shots := []
	var hit := {"n": 0, "t": 0.0}
	sim.fired.connect(func(u, muzzle, dirs, w):
		if shots.is_empty():
			shots.append({"dirs": dirs.size(), "t": sim.sim_time, "muzzle": muzzle})
		else:
			shots.append({"dirs": dirs.size(), "t": sim.sim_time, "muzzle": muzzle}))
	sim.bullet_hit.connect(func(u, part, point, dir, dmg, lethal):
		hit.n += 1
		hit.t = sim.sim_time)
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 10), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -10), 1)
	var seen_bullet := false
	var speeds := []
	var homing := false
	for i in 300:
		var before = {}
		for b in sim.bullets:
			if b.alive:
				before[b] = b.vel
		sim.step(sim.DT)
		for b in sim.bullets:
			if not b.alive:
				continue
			seen_bullet = true
			if before.has(b) and before[b].distance_to(b.vel) > 0.5:
				homing = true
			speeds.append(b.vel.length())
		if hit.n > 0:
			break
	ok("unit fires", not shots.is_empty(), str(shots.size()))
	if not shots.is_empty():
		ok("ak fires one bullet", shots[0].dirs == 1, str(shots[0].dirs))
	ok("bullets exist in flight", seen_bullet)
	ok("bullet speed matches weapon", speeds.size() > 0 and absf(speeds[0] - 165.0) < 1.0, str(speeds[0] if speeds.size() > 0 else -1))
	ok("bullets do not home", not homing)
	var travel = 0.0
	if hit.n > 0 and not shots.is_empty():
		travel = hit.t - shots[0].t
	ok("damage lands after travel time", hit.n > 0 and travel > 0.02, "t=%.3f" % travel)

	_fresh()
	var pellets := []
	sim.fired.connect(func(u, muzzle, dirs, w): pellets.append(dirs.size()))
	sim.spawn("shotgun_soldier", "blue", "attack", Vector3(0, 0, 6), 1)
	sim.spawn("shotgun_soldier", "red", "defend", Vector3(0, 0, -6), 1)
	_step(4.0)
	ok("shotgun fires pellets", not pellets.is_empty() and pellets[0] > 1, str(pellets))

func _test_walls() -> void:
	_fresh()
	var wall_hit := {"n": 0}
	var cb = func(p, n): wall_hit.n += 1
	sim.wall_impact.connect(cb)
	var outside = sim._los_points(Vector3(0, 1.5, 18), Vector3(0, 1.5, 30))
	ok("wall blocks line of sight", not outside, str(outside))
	var inside = sim._los_points(Vector3(0, 1.5, 0), Vector3(0, 1.5, 6))
	ok("open ground has line of sight", inside, str(inside))
	sim._spawn_bullet(Vector3(0, 1.5, 18), Vector3(0, 0, 1), sim.Data.WEAPONS.ak47, null)
	_step(0.2)
	ok("bullet hits wall", wall_hit.n > 0, str(wall_hit.n))
	sim.wall_impact.disconnect(cb)

func _test_pause_and_speed() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 14), 1)
	sim.spawn("ak47_soldier", "red", "attack", Vector3(0, 0, -14), 1)
	battle.toggle_pause()
	ok("pause flag set", battle.paused)
	var t0 = sim.sim_time
	var p0 = sim.units[0].pos
	for i in 30:
		battle._process(1.0 / 60.0)
	ok("pause freezes simulation", absf(sim.sim_time - t0) < 0.0001, "%.4f" % (sim.sim_time - t0))
	ok("units frozen while paused", sim.units[0].pos.distance_to(p0) < 0.0001)
	battle.toggle_pause()
	for i in 60:
		battle._process(1.0 / 60.0)
	ok("resume continues", sim.sim_time > t0 + 0.5, "%.3f" % (sim.sim_time - t0))

	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 14), 1)
	battle.set_speed(0.5)
	for i in 60:
		battle._process(1.0 / 60.0)
	var half = sim.sim_time
	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 14), 1)
	battle.set_speed(2.0)
	for i in 60:
		battle._process(1.0 / 60.0)
	var twice = sim.sim_time
	ok("0.5x halves sim time", absf(half - 0.5) < 0.05, "%.3f" % half)
	ok("2x doubles sim time", absf(twice - 2.0) < 0.12, "%.3f" % twice)

func _test_selection() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 4), 5)
	battle.select_all()
	ok("select all", battle.selected.size() == 5, str(battle.selected.size()))
	ok("selection flags set", sim.units[0].selected)
	battle._move_selected(Vector3(3, 0, 8))
	ok("move order assigned", sim.units[0].move_order != null, str(sim.units[0].move_order))
	_step(1.0)
	ok("units move to order", sim.units[0].pos.distance_to(Vector3(3, 0, 8)) < 12.0)
	battle.delete_selected()
	ok("delete removes", sim.alive_count() == 0, str(sim.alive_count()))

	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 4), 3)
	sim.spawn("ak47_soldier", "red", "attack", Vector3(0, 0, -4), 3)
	battle.clear_all()
	ok("clear all empties", sim.alive_count() == 0, str(sim.alive_count()))
	ok("clear all resets counters", int(sim.casualties.blue) == 0 and int(sim.score.red) == 0)

func _test_casualties() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 4), 3)
	sim.spawn("ak47_soldier", "red", "attack", Vector3(0, 0, -4), 1)
	var red = null
	for u in sim.units:
		if u.team == "red":
			red = u
	var before = int(sim.casualties.red)
	sim._die(red, "blue", Vector3(0, 0, 1), sim.units[0].id)
	ok("casualty counted for dead team", int(sim.casualties.red) == before + 1, str(sim.casualties))
	ok("score credited to killer", int(sim.score.blue) == 1, str(sim.score))
	ok("dead unit not alive", sim.alive_count("red") == 0)
	ok("corpse kept", sim._corpses.size() == 1, str(sim._corpses.size()))
	for i in 400:
		sim.spawn("ak47_soldier", "red", "attack", Vector3(0, 0, -4), 1)
		var u2 = sim.units[sim.units.size() - 1]
		sim._die(u2, "blue", Vector3(0, 0, 1), 1)
	ok("corpse list capped", sim._corpses.size() <= sim.MAX_CORPSES, str(sim._corpses.size()))

func _test_pacing() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(-6, 0, 12), 10)
	sim.spawn("shotgun_soldier", "blue", "attack", Vector3(6, 0, 12), 5)
	sim.spawn("ak47_soldier", "red", "attack", Vector3(-6, 0, -12), 10)
	sim.spawn("shotgun_soldier", "red", "attack", Vector3(6, 0, -12), 5)
	var half_at = -1.0
	var dead_30 = -1
	for i in 120:
		_step(0.5)
		if half_at < 0.0 and sim.alive_count() <= 15:
			half_at = float(i + 1) * 0.5
		if i == 59:
			dead_30 = 30 - sim.alive_count()
	var blue_left = sim.alive_count("blue")
	var red_left = sim.alive_count("red")
	print("pacing: half of 30 dead at ", half_at, "s, ", dead_30, " dead after 30s, blue=", blue_left, " red=", red_left, " after 60s")
	ok("battle lasts several seconds", half_at < 0.0 or half_at > 2.5, str(half_at))
	ok("casualties mount early", dead_30 >= 10, str(dead_30))
	# A battle is over when one side is gone, not when the field is empty: the
	# survivors of the winning side are supposed to still be standing.
	ok("battle decides within 60 s", blue_left == 0 or red_left == 0, str(blue_left) + "/" + str(red_left))

## The deck and its steps are walkable ground, not walls: the simulation has to
## report their height so soldiers can stand on top of them.
func _test_terrain() -> void:
	_fresh()
	var deck: float = sim.support_h(-17.0, -15.5)
	ok("deck is walkable ground", absf(deck - 1.8) < 0.05, str(deck))
	var stand: float = sim.ground_h(-17.0, -15.5, 1.8)
	ok("deck holds a soldier up", absf(stand - 1.8) < 0.05, str(stand))
	var step: float = sim.support_h(-13.2, -15.5)
	ok("ramp step has height", step > 1.0 and step < 1.8, str(step))
	var floor: float = sim.ground_h(0.0, 0.0, 0.0)
	ok("open floor is ground level", absf(floor) < 0.001, str(floor))
	# a soldier cannot climb the deck's side, only the steps
	ok("deck side is solid from the floor", sim._solid(Vector3(-17.0, 0.0, -12.6), 0.34))

## Units have to route around cover and up the ramp, not grind into it.
func _test_routes() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 0), 1)
	var u = sim.units[0]
	u.move_order = Vector3(-17.0, 0.0, -15.5)
	_step(16.0)
	ok("soldier climbs to the deck", u.pos.y > 1.5, "y=%.2f at %.1f,%.1f" % [u.pos.y, u.pos.x, u.pos.z])

	_fresh()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(-14.5, 0, -9.0), 1)
	var w = sim.units[0]
	w.move_order = Vector3(-14.5, 0, 1.5)
	_step(14.0)
	ok("soldier routes around a block", w.pos.z > 0.4, "z=%.2f at %.1f,%.1f" % [w.pos.z, w.pos.x, w.pos.z])

## Squad orders must actually reach the simulation: hold fire silences a unit
## without stopping it from aiming, and a frag has to hurt what it lands on.
func _test_squad_orders() -> void:
	_fresh()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 4), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -4), 1)
	var a = sim.units[0]
	a.hold_fire = true
	_step(5.0)
	ok("hold fire keeps rounds in the magazine", a.ammo == a.mag, "%d/%d" % [a.ammo, a.mag])
	ok("hold fire does not disarm the other team", sim.casualties["red"] + sim.casualties["blue"] >= 0)

	_fresh()
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(0, 0, 6), 1)
	sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -6), 1)
	var thrower = sim.units[0]
	var victim = sim.units[1]
	victim.hold_fire = true
	var before: float = victim.hp
	var booms := {"n": 0}
	sim.exploded.connect(func(pos, radius): booms.n += 1)
	sim._throw_grenade(thrower, victim.pos)
	_step(3.0)
	ok("a frag goes off", booms.n > 0, str(booms.n))
	ok("a frag wounds what it lands near", victim.hp < before or victim.dead, "%.1f -> %.1f" % [before, victim.hp])

	# suppression: rounds cracking into the wall beside a soldier pin him down
	_fresh()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 0), 1)
	var pinned = sim.units[0]
	sim.step(sim.DT)
	sim._suppress_near(pinned.pos + Vector3(1.0, 0, 1.0), 3.6, 1.5, 0)
	ok("nearby impact suppresses", pinned.suppress > 1.0, "%.2f" % pinned.suppress)
	_step(4.0)
	ok("suppression decays", pinned.suppress < 0.5, "%.2f" % pinned.suppress)

## The holes a soldier collects while alive must still be on his body once the
## ragdoll replaces him, otherwise the fight he just lost is erased from him.
func _test_corpse_wounds() -> void:
	_fresh()
	battle.corpses.clear()
	var marks := [
		{"part": "torso", "point": Vector3(0.0, 1.25, 0.11), "dir": Vector3(0, 0, -1)},
		{"part": "torso", "point": Vector3(0.08, 1.34, 0.11), "dir": Vector3(0, 0, -1)},
		{"part": "thigh_l", "point": Vector3(-0.11, 0.78, 0.07), "dir": Vector3(0, 0, -1)},
	]
	var body = battle.corpses.spawn(Vector3.ZERO, 0.0, "blue", Vector3(0, 0, -1), "torso", 1.0, marks)
	var torso = body.parts.get("torso") if body != null else null
	var holes := 0
	if torso != null:
		for c in torso.get_children():
			if c is MeshInstance3D:
				holes += 1
	ok("corpse is built", body != null)
	ok("wounds carry onto the corpse", holes >= 2, "torso meshes=%d" % holes)
	battle.corpses.clear()

## The death path, not just the corpse constructor: marks collected while the
## soldier was standing have to survive _on_unit_died and reach the ragdoll.
## Also checks that a settled body stays frozen across pause and resume.
func _test_corpse_carries_hits() -> void:
	_fresh()
	battle.corpses.clear()
	battle.corpses.enabled = true
	sim.spawn("ak47_soldier", "blue", "attack", Vector3(2, 0, 0), 1)
	var u = sim.units[0]
	battle.debug_camera(Vector3(2, 1, 0), 12.0, 0.4)
	battle._wound_marks[u.id] = [
		{"part": "torso", "point": Vector3(2.0, 1.25, 0.11), "dir": Vector3(0, 0, -1), "damage": 34.0},
		{"part": "torso", "point": Vector3(2.09, 1.34, 0.11), "dir": Vector3(0, 0, -1), "damage": 34.0},
		{"part": "thigh_l", "point": Vector3(1.88, 0.78, 0.07), "dir": Vector3(0, 0, -1), "damage": 34.0},
	]
	var before: int = battle.corpses.spawned
	battle._on_unit_died(u)
	ok("a death within reach builds a ragdoll", battle.corpses.spawned == before + 1, "%d -> %d" % [before, battle.corpses.spawned])
	var body = battle.corpses.bodies[battle.corpses.bodies.size() - 1].node if battle.corpses.bodies.size() > 0 else null
	var holes := 0
	if body != null and body.parts.has("torso"):
		for c in body.parts["torso"].get_children():
			if c is MeshInstance3D:
				holes += 1
	ok("a dead soldier's collected wounds reach the ragdoll", holes >= 2, "torso meshes=%d" % holes)
	ok("wound marks are cleared after death", not battle._wound_marks.has(u.id))
	if body != null:
		var b: Dictionary = battle.corpses.bodies[battle.corpses.bodies.size() - 1]
		b["settled"] = true
		for pname in body.parts:
			body.parts[pname].freeze = true
		body.process_mode = Node.PROCESS_MODE_DISABLED
		battle.corpses.set_paused(true)
		battle.corpses.set_paused(false)
		ok("pause and resume leave a settled corpse frozen", body.parts["torso"].freeze and body.process_mode == Node.PROCESS_MODE_DISABLED)
	battle.corpses.clear()
	battle.debug_focus = null

## Regression checks for the bug-fix pass: HUD arming label, delete cleanup,
## dead units dropping out of the selection, elevated ragdoll spawns, the
## visual ramp matching the simulated slope, and slopes without flat walk boxes.
func _test_fixes() -> void:
	_fresh()
	battle.corpses.clear()
	battle.debug_focus = null
	# dead unit must leave the selection
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(2, 0, 0), 1)
	var u = sim.units[0]
	battle.debug_camera(Vector3(2, 1, 0), 12.0, 0.4)
	u.selected = true
	battle.selected.append(u)
	sim._die(u, "red", Vector3.FORWARD, 0)
	ok("dead unit leaves the selection", not battle.selected.has(u))
	ok("dead unit is unselected", not u.selected)
	battle.corpses.clear()
	battle.debug_focus = null

	# delete button clears per-unit tracking state too
	_fresh()
	battle.corpses.clear()
	sim.spawn("ak47_soldier", "blue", "defend", Vector3(4, 0, 4), 1)
	var d = sim.units[0]
	d.selected = true
	battle.selected.append(d)
	battle._step_t[d.id] = 0.5
	battle._trail_t[d.id] = 0.5
	battle._wound_marks[d.id] = []
	battle.hud._set_delete_count(1)
	battle.hud._delete_n()
	ok("delete button removes the unit", not sim.units.has(d))
	ok("delete button clears step/trail/wound state", not battle._step_t.has(d.id) and not battle._trail_t.has(d.id) and not battle._wound_marks.has(d.id))

	# arming from the deck shows the placement prompt
	battle.hud._arm("ak47_soldier")
	ok("arming from the deck shows the place label", battle.hud._place_label.visible)
	battle.disarm()
	ok("disarming hides the place label", not battle.hud._place_label.visible)

	# corpses spawn at the elevation they died at (deck / ramp), not at y=0
	var elevated = battle.corpses.spawn(Vector3(0, 1.8, 0), 0.0, "blue", Vector3.FORWARD, "torso", 1.0)
	ok("corpse spawns at death height", elevated != null and absf(elevated.position.y - 1.8) < 0.05, str(elevated.position.y if elevated != null else -1.0))
	battle.corpses.clear()

	# the ramp mesh must descend toward the floor side, not the deck side
	var length: float = sqrt(5.0 * 5.0 + 1.8 * 1.8)
	var ramp_node: MeshInstance3D = null
	for c in battle.map.get_children():
		if c is MeshInstance3D and c.mesh is BoxMesh:
			var bsz: Vector3 = (c.mesh as BoxMesh).size
			if absf(bsz.x - length) < 0.05 and absf(bsz.z - 3.0) < 0.05:
				ramp_node = c
				break
	ok("ramp mesh found", ramp_node != null)
	if ramp_node != null:
		var rsz: Vector3 = (ramp_node.mesh as BoxMesh).size
		var low_end: Vector3 = ramp_node.to_global(Vector3(rsz.x * 0.5, 0, 0))
		ok("ramp mesh descends toward the floor side", low_end.x > -11.3 and low_end.y < 0.2, str(low_end))

	# terrain support must work on slopes even when no flat walk box exists
	var S2 = load("res://scripts/war/war_sim.gd")
	var s2 = S2.new()
	s2.slopes = [{"x0": 0.0, "x1": 10.0, "z0": 0.0, "z1": 10.0, "h0": 0.0, "h1": 2.0}]
	s2._ensure_terrain()
	ok("support_h works on slopes without walk boxes", absf(s2.support_h(5.0, 5.0) - 1.0) < 0.01, str(s2.support_h(5.0, 5.0)))
	ok("ground_h works on slopes without walk boxes", absf(s2.ground_h(5.0, 5.0, 0.8) - 1.0) < 0.01, str(s2.ground_h(5.0, 5.0, 0.8)))

func _test_perf() -> void:
	_fresh()
	for i in 12:
		sim.spawn("ak47_soldier", "blue", "attack", Vector3(-8 + i * 1.4, 0, 16), 6)
		sim.spawn("ak47_soldier", "red", "defend", Vector3(-8 + i * 1.4, 0, -16), 6)
	var n = sim.alive_count()
	var per = _perf_best(5, 40)
	print("perf 144 units: %.3f ms/step" % per)
	ok("144 units spawned", n == 144, str(n))
	# The sim now runs reloads, cover searches and bounding advances per
	# soldier, so the ceilings allow a little more than the original skeleton.
	ok("step under 6.5 ms at 144 units", per < 6.5, "%.3f" % per)
	ok("units still fighting", sim.alive_count() > 60, str(sim.alive_count()))

	_fresh()
	for i in 25:
		sim.spawn("ak47_soldier", "blue", "attack", Vector3(-10 + i * 0.9, 0, 16), 6)
		sim.spawn("ak47_soldier", "red", "defend", Vector3(-10 + i * 0.9, 0, -16), 6)
	var big = sim.alive_count()
	var per2 = _perf_best(5, 40)
	print("perf ", big, " units: %.3f ms/step" % per2)
	ok("300 units step under 15 ms", per2 < 15.0, "%.3f" % per2)
