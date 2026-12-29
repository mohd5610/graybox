extends Node3D
## Crowd bench: the ambient 64-person City Block crowd end to end.
##
##   godot --headless --path . --fixed-fps 60 res://tools/crowd_bench.tscn
##
## Boots the real game through main.tscn, opens the City Block sandbox, waits
## for the CrowdDirector to fill, then checks poses, proxies, MultiMeshes,
## movement, startle/cower/flee reactions, promotion to full dummies, death
## counting, corpse cap, blast promotion, demotion cap, clear/refill, pause,
## the AI toggle, graybox fallback and returning to the menu. Also measures
## the real physics-tick cost of the crowd with and without promoted dummies.

const AIBrain := preload("res://scripts/dummy/ai.gd")
const DummyScript := preload("res://scripts/dummy/dummy.gd")

const TARGET := 64

var main: Node3D
var crowd = null
var passes := 0
var fails := 0
var measuring := false
var samples: Array = []
var _last_us := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	main = load("res://main.tscn").instantiate()
	main.name = "Main"
	add_child(main)
	main.process_mode = Node.PROCESS_MODE_PAUSABLE
	main._start_sandbox("city")
	main._on_setting_changed("ai_on", true)
	_run()

func _physics_process(_delta: float) -> void:
	if not measuring:
		return
	var now := Time.get_ticks_usec()
	if _last_us != 0:
		samples.append(float(now - _last_us) / 1000000.0)
	_last_us = now

func _wait(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func _check(ok: bool, name: String, detail := "") -> bool:
	if ok:
		passes += 1
		print("PASS ", name, (" — " + detail) if detail != "" else "")
	else:
		fails += 1
		print("FAIL ", name, (" — " + detail) if detail != "" else "")
	return ok

func _measure(frames: int) -> Dictionary:
	measuring = false
	await _wait(2)
	samples.clear()
	_last_us = 0
	measuring = true
	await _wait(10)
	samples.clear()
	await _wait(frames)
	measuring = false
	var ms: Array = []
	for s in samples:
		ms.append(float(s) * 1000.0)
	ms.sort()
	if ms.is_empty():
		return {"med": 0.0, "p90": 0.0, "n": 0}
	return {
		"med": ms[int(ms.size() * 0.5)],
		"p90": ms[mini(int(ms.size() * 0.9), ms.size() - 1)],
		"n": ms.size(),
	}

func _finite(v: Vector3) -> bool:
	return not (is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z))

func _all_xf_finite(a) -> bool:
	for n in a.xf:
		var t: Transform3D = a.xf[n]
		if not _finite(t.origin) or not _finite(t.basis.x) or not _finite(t.basis.y) or not _finite(t.basis.z):
			return false
	return true

func _counts() -> Dictionary:
	var out := {"walk": 0, "sit": 0, "work": 0, "phone": 0, "idle": 0}
	for a in crowd.ambients:
		out[a.mode] = int(out.get(a.mode, 0)) + 1
	return out

func _find_mode(m: String, outdoor := false):
	for a in crowd.ambients:
		if a.mode == m and (not outdoor or not a.indoor):
			return a
	return null

func _shoot_near(pos: Vector3) -> void:
	var from: Vector3 = pos + Vector3(2.0, 1.4, 0.0)
	AIBrain.report_shot(from, pos + Vector3(0.0, 1.2, 0.0))

func _promote_walker(dmg: float):
	var a = _find_mode("walk")
	if a == null:
		return null
	var pos: Vector3 = a.position
	var hp: Vector3 = pos + Vector3(0.0, a.height * 1.15, 0.0)
	var before_prom: int = crowd.promoted.size()
	var before_amb: int = crowd.ambients.size()
	a.take_hit("torso", hp, Vector3.FORWARD, dmg, 0.6)
	if crowd.promoted.size() != before_prom + 1:
		return null
	return crowd.promoted.back()

func _run() -> void:
	# ---------------------------------------------------------- 1. boot + fill
	for i in 240:
		await get_tree().physics_frame
		if main.crowd != null and main.crowd._started and main.crowd.ambients.size() >= TARGET:
			break
	crowd = main.crowd
	_check(crowd != null, "crowd director created")
	if crowd == null:
		_finish()
		return
	await _wait(3)
	_check(crowd.routes.size() == 5, "routes loaded", "routes=%d" % crowd.routes.size())
	_check(crowd.sit_spots.size() == 12, "sit spots", "n=%d" % crowd.sit_spots.size())
	_check(crowd.work_spots.size() == 3, "work spots", "n=%d" % crowd.work_spots.size())
	_check(crowd.phone_spots.size() == 11, "phone spots", "n=%d" % crowd.phone_spots.size())
	_check(crowd.idle_spots.size() == 4, "idle spots", "n=%d" % crowd.idle_spots.size())
	var n_amb: int = crowd.ambients.size()
	_check(n_amb == TARGET, "ambient count 64", "n=%d" % n_amb)
	var c0: Dictionary = _counts()
	_check(int(c0.walk) == 34 and int(c0.sit) == 12 and int(c0.work) == 3 and int(c0.phone) == 11 and int(c0.idle) == 4,
		"mode split 34/12/3/11/4", str(c0))
	_check(main.people.size() == TARGET and main.spawned_total == TARGET,
		"people registered", "people=%d spawned=%d" % [main.people.size(), main.spawned_total])
	_check(get_tree().get_nodes_in_group("people").size() == TARGET,
		"group people size 64", "n=%d" % get_tree().get_nodes_in_group("people").size())
	await _wait(2)
	_check(main.hud.alive == TARGET, "hud alive 64", "alive=%d" % main.hud.alive)

	# MultiMeshes
	var mm_ok := true
	var mm_detail := ""
	for n in crowd.PART_NAMES:
		var mm: MultiMesh = crowd.parts_mm[n]
		if mm.visible_instance_count != TARGET:
			mm_ok = false
			mm_detail = "%s visible=%d" % [n, mm.visible_instance_count]
			break
		var t0: Transform3D = mm.get_instance_transform(0)
		var t_last: Transform3D = mm.get_instance_transform(TARGET - 1)
		if not _finite(t0.origin) or not _finite(t_last.origin) or not _finite(t0.basis.x) or not _finite(t_last.basis.y):
			mm_ok = false
			mm_detail = "%s bad transform" % n
			break
	_check(mm_ok, "15 part MultiMeshes visible 64 + finite", mm_detail)
	_check(crowd.mm_phone.visible_instance_count == 11, "phone MultiMesh visible 11",
		"visible=%d" % crowd.mm_phone.visible_instance_count)
	# multimesh child nodes really in the tree
	var mmi_count := 0
	for ch in crowd.get_children():
		if ch is MultiMeshInstance3D:
			mmi_count += 1
	_check(mmi_count == 16, "16 MultiMeshInstance3D nodes", "n=%d" % mmi_count)

	# ambients: names, skin, proxies, xf finite, world y sane
	var bad_proxy := 0
	var bad_xf := 0
	var bad_y := 0
	var bad_out := 0
	var names := {}
	for a in crowd.ambients:
		names[a.person_name] = true
		if not _all_xf_finite(a):
			bad_xf += 1
		if a.position.y < 0.05 or a.position.y > 0.25:
			bad_y += 1
		if absf(a.position.x) > 21.5 or absf(a.position.z) > 21.5:
			bad_out += 1
		var bodies: Array = []
		for ch in a.get_children():
			if ch is StaticBody3D:
				bodies.append(ch)
		if bodies.size() != 2:
			bad_proxy += 1
			continue
		var parts_seen := {}
		for b in bodies:
			var meta_ok: bool = b.has_meta("person") and b.get_meta("person") == a and b.has_meta("part")
			if not meta_ok or b.collision_layer != 2 or b.collision_mask != 0:
				bad_proxy += 1
			else:
				parts_seen[b.get_meta("part")] = true
			if not _finite(b.position):
				bad_proxy += 1
		if not (parts_seen.has("torso") and parts_seen.has("head")):
			bad_proxy += 1
		if a.is_in_group("people") == false:
			bad_proxy += 1
	_check(bad_xf == 0, "all ambient xf finite", "bad=%d" % bad_xf)
	_check(bad_y == 0, "all ambient heights on ground", "bad=%d" % bad_y)
	_check(bad_out == 0, "all ambient positions in bounds", "bad=%d" % bad_out)
	_check(bad_proxy == 0, "2 proxies each (layer 2, meta person/part)", "bad=%d" % bad_proxy)
	_check(names.size() >= 18, "varied names", "unique=%d" % names.size())

	# ---------------------------------------------------------- 2. poses
	var ph = _find_mode("phone", true)
	_check(ph != null, "phone ambient found")
	if ph != null:
		var h: float = ph.height
		var ank_y: float = (ph.xf["foot_l"] as Transform3D).origin.y
		_check(absf(ank_y - 0.1021 * h) < 0.06, "phone feet planted (ankle y)", "ank=%.3f expect=%.3f" % [ank_y, 0.1021 * h])
		var hr: Vector3 = (ph.xf["hand_r"] as Transform3D).origin
		var hd: Vector3 = (ph.xf["head"] as Transform3D).origin
		_check(hr.z < hd.z - 0.08 and hr.y > hd.y - 0.28, "phone hand raised in front of face",
			"hand=(%.2f,%.2f,%.2f) head=(%.2f,%.2f,%.2f)" % [hr.x, hr.y, hr.z, hd.x, hd.y, hd.z])
		_check(ph.phone_visible and ph.phone_local.origin.distance_to(hr) < 0.25, "phone box attached to hand")
		_check(String(ph.condition_text()).to_lower().contains("phone"), "phone condition text", ph.condition_text())
	var st = _find_mode("sit")
	_check(st != null, "sit ambient found")
	if st != null:
		var pel: Vector3 = (st.xf["pelvis"] as Transform3D).origin
		var tor: Vector3 = (st.xf["torso"] as Transform3D).origin
		var hl: Vector3 = (st.xf["hand_l"] as Transform3D).origin
		var fl: Vector3 = (st.xf["foot_l"] as Transform3D).origin
		var kz: float = (st.xf["shin_l"] as Transform3D).origin.z
		_check(hl.y > pel.y and hl.y < tor.y + 0.15 * st.height, "seated hands on lap",
			"hand.y=%.2f pelvis.y=%.2f torso.y=%.2f" % [hl.y, pel.y, tor.y])
		_check(fl.z < pel.z - 0.25 * st.height, "seated feet forward", "foot.z=%.2f pelvis.z=%.2f" % [fl.z, pel.z])
		_check(kz < -0.1 * st.height, "seated knees ahead", "knee.z=%.2f" % kz)
		_check(absf(pel.y - (st.seat_h + 0.36 * float(st.part_defs["pelvis"].size.y))) < 0.02, "pelvis at seat height",
			"pelvis.y=%.3f seat=%.3f" % [pel.y, st.seat_h])
		_check(String(st.condition_text()).to_lower().contains("seat"), "sit condition text", st.condition_text())
	var wk = _find_mode("work")
	_check(wk != null, "work ambient found")
	if wk != null:
		var hwr: Vector3 = (wk.xf["hand_r"] as Transform3D).origin
		var want_y: float = 0.783 + 0.125 * wk.height
		_check(absf(hwr.y - want_y) < 0.10 and hwr.z < -0.05, "worker hands at keyboard",
			"hand=(%.2f,%.2f,%.2f) want_y=%.2f" % [hwr.x, hwr.y, hwr.z, want_y])
		_check(wk.indoor, "worker marked indoor")
		_check(String(wk.condition_text()).to_lower().contains("working"), "work condition text", wk.condition_text())

	# ---------------------------------------------------------- 3. movement + pause
	var wm = _find_mode("walk")
	_check(wm != null, "walker found")
	var wm_p0: Vector3 = wm.position if wm != null else Vector3.ZERO
	await _wait(60)
	if wm != null:
		var moved: float = Vector2(wm.position.x - wm_p0.x, wm.position.z - wm_p0.z).length()
		_check(moved > 0.2, "walker moves along route", "moved=%.2fm in 1s" % moved)
		var sp: Vector3 = crowd.sample_route(wm.route_i, wm.route_s).pos
		_check(sp.distance_to(wm.position) < 0.4, "walker stays on route", "off=%.3fm" % sp.distance_to(wm.position))
	var st_p0: Vector3 = st.position if st != null else Vector3.ZERO
	await _wait(20)
	if st != null:
		_check(st.position.distance_to(st_p0) < 0.001, "sitter stays on bench")
	# pause freezes the crowd
	main.pause_game()
	var clock0: float = crowd._clock
	await _wait(2)
	var pz: Vector3 = wm.position if wm != null else Vector3.ZERO
	await _wait(12)
	_check(crowd._clock == clock0, "pause freezes crowd clock", "%.3f vs %.3f" % [crowd._clock, clock0])
	if wm != null:
		_check(wm.position.distance_to(pz) < 0.0001, "pause freezes walker position")
	main.resume_game()
	await _wait(10)
	_check(crowd._clock > clock0, "resume advances crowd clock")

	# ---------------------------------------------------------- 4. base timing
	var t_base: Dictionary = await _measure(240)
	var bud := float(t_base.med) / (1000.0 / 60.0) * 100.0
	print("CROWD_BENCH timing ambient=64 frames=%d med_ms=%.2f p90_ms=%.2f budget=%.1f%%" % [
		int(t_base.n), float(t_base.med), float(t_base.p90), bud])
	_check(float(t_base.med) < 33.0 and float(t_base.p90) < 60.0, "ambient crowd tick budget (med<33ms p90<60ms)",
		"med=%.2f p90=%.2f" % [float(t_base.med), float(t_base.p90)])

	# long stability run: 300 frames
	var nan_bad := 0
	var out_bad := 0
	for i in 300:
		await get_tree().physics_frame
		if i % 30 == 0:
			for a in crowd.ambients:
				if not _all_xf_finite(a) or not _finite(a.position):
					nan_bad += 1
				if absf(a.position.x) > 22.0 or absf(a.position.z) > 22.0 or a.position.y < 0.0 or a.position.y > 0.4:
					out_bad += 1
	_check(nan_bad == 0, "5s run: no NaN in ambients", "bad=%d" % nan_bad)
	_check(out_bad == 0, "5s run: ambients stay in bounds", "bad=%d" % out_bad)
	_check(crowd.ambients.size() == TARGET and main.people.size() == TARGET, "crowd still 64 after 5s",
		"amb=%d people=%d" % [crowd.ambients.size(), main.people.size()])

	# ---------------------------------------------------------- 5. startle / cower / flee
	var ph2 = _find_mode("phone", true)
	if ph2 != null:
		var old_idx: int = ph2.spot_idx
		_shoot_near(ph2.position)
		await _wait(3)
		_check(ph2.mode == "walk" and not ph2.phone_visible, "outdoor phone ambient bolts from gunfire",
			"mode=%s phone=%s" % [ph2.mode, str(ph2.phone_visible)])
		_check(ph2.flee_t > 0.0 and ph2.route_i >= 0, "flee timer + route", "flee=%.2f route=%d" % [ph2.flee_t, ph2.route_i])
		var used: Array = crowd._spot_used["phone"]
		_check(old_idx >= 0 and old_idx < used.size() and not bool(used[old_idx]), "vacated phone spot released")
	var fleeing_walker = null
	for a in crowd.ambients:
		if a.mode == "walk" and a.flee_t > 0.0 and a != ph2:
			fleeing_walker = a
			break
	_check(fleeing_walker != null, "walkers startle to nearby shot")
	if fleeing_walker != null:
		await _wait(25)
		_check(fleeing_walker.run_w > 0.45, "startled walker ramps to run", "run_w=%.2f" % fleeing_walker.run_w)
	var wk2 = _find_mode("work")
	if wk2 != null:
		_shoot_near(wk2.position)
		await _wait(3)
		_check(wk2._cowering and not wk2.phone_visible, "indoor worker cowers")
		var chl: Vector3 = (wk2.xf["hand_l"] as Transform3D).origin
		var ctor: Vector3 = (wk2.xf["torso"] as Transform3D).origin
		_check(chl.y > ctor.y + 0.12 * wk2.height, "cower hands up by head",
			"hand.y=%.2f torso.y=%.2f" % [chl.y, ctor.y])
		_check(wk2.heart_rate() >= 100, "cower heart rate elevated", "bpm=%d" % wk2.heart_rate())
		_check(String(wk2.condition_text()).to_lower().contains("seat") or String(wk2.condition_text()).to_lower().contains("working"),
			"cower condition text", wk2.condition_text())
		wk2.cower_t = 0.02
		await _wait(8)
		_check(not wk2._cowering and wk2.mode == "work", "cower ends back at work")
		var hwr2: Vector3 = (wk2.xf["hand_r"] as Transform3D).origin
		_check(absf(hwr2.y - (0.783 + 0.125 * wk2.height)) < 0.12, "worker hands back on keyboard",
			"hand.y=%.2f" % hwr2.y)
		_check(String(wk2.condition_text()).to_lower().contains("working"), "work condition restored", wk2.condition_text())
	# an idle ambient near a loud noise
	var idl = _find_mode("idle", true)
	if idl != null and not crowd.routes.is_empty():
		AIBrain.report_noise(idl.position + Vector3(1.0, 1.0, 0.0), 4.0)
		await _wait(3)
		_check(idl.mode == "walk", "noise spot startles nearby idle ambient", "mode=%s" % idl.mode)
	# HUD surface no-ops
	var sample_a = crowd.ambients[0]
	sample_a.set_xray(true)
	sample_a.clean_blood()
	sample_a.set_xray(false)
	_check(sample_a.revive() == false, "ambient revive() returns false")
	_check(sample_a.heart_rate() >= 60 and sample_a.heart_rate() <= 130, "ambient heart rate in range", str(sample_a.heart_rate()))
	_check(sample_a.cfg().has("seed") and sample_a.cfg().has("height") and sample_a.cfg().has("build"), "ambient cfg()")

	# wait for the startle wave to settle a bit
	await _wait(60)

	# ---------------------------------------------------------- 6. promotion by hit
	var wa = _find_mode("walk")
	_check(wa != null, "walker for hit test")
	if wa != null:
		var w_name: String = wa.person_name
		var w_h: float = wa.height
		var w_b: float = wa.build
		var w_pos: Vector3 = wa.position
		var w_sp: int = main.spawned_total
		var w_people: int = main.people.size()
		var prom_before: int = crowd.promoted.size()
		var amb_before: int = crowd.ambients.size()
		var hit_pos: Vector3 = w_pos + Vector3(0.0, w_h * 1.15, 0.0)
		wa.take_hit("torso", hit_pos, Vector3.FORWARD, 12.0, 0.6)
		_check(wa.removed and wa.slot == -1, "hit ambient marked removed")
		_check(crowd.ambients.size() == amb_before - 1, "ambient removed from pool", "amb=%d" % crowd.ambients.size())
		_check(crowd.promoted.size() == prom_before + 1, "promoted dummy added", "promoted=%d" % crowd.promoted.size())
		var d = crowd.promoted.back() if crowd.promoted.size() > prom_before else null
		_check(d != null and main.people.has(d) and d.is_in_group("people"), "promoted dummy in people + group")
		_check(main.spawned_total == w_sp and main.people.size() == w_people,
			"spawned_total unchanged by promotion", "spawned=%d people=%d" % [main.spawned_total, main.people.size()])
		await _wait(4)
		if d != null and is_instance_valid(d):
			_check(String(d.person_name) == w_name, "promoted keeps name", "%s vs %s" % [d.person_name, w_name])
			_check(absf(float(d.height) - w_h) < 0.001 and absf(float(d.build) - w_b) < 0.001, "promoted keeps height/build")
			_check(d.state != "hold", "hit leaves frozen hold pose", "state=%s" % d.state)
			_check(float(d.blood) < 1.0 and int(d.wound_count) >= 1, "hit damage forwarded",
				"blood=%.2f wounds=%d" % [d.blood, d.wound_count])
			_check(String(d.person_name) == w_name and d.has_method("condition_text"), "dummy HUD surface present")
			await _wait(60)
			var parts_finite := true
			for pn in d.parts:
				var rb = d.parts[pn]
				if is_instance_valid(rb) and not _finite((rb as Node3D).global_position):
					parts_finite = false
			_check(is_instance_valid(d) and parts_finite, "promoted dummy stable after hit")
			_check(main.crowd.ambients.size() + main.crowd.promoted.size() == TARGET, "ambient+promoted stays 64",
				"amb=%d prom=%d" % [crowd.ambients.size(), crowd.promoted.size()])

	# ---------------------------------------------------------- 7. death + corpse cap
	var kill_base: int = main.downed
	var spawned_before_kills: int = main.spawned_total
	var killed := 0
	for k in 7:
		var ka = _find_mode("walk")
		if ka == null:
			break
		var kp: Vector3 = ka.position + Vector3(0.0, ka.height * 1.62, 0.0)
		ka.take_hit("head", kp, Vector3.FORWARD, 1000.0, 0.6)
		killed += 1
		await _wait(8)
	_check(killed == 7, "killed 7 walkers", "killed=%d" % killed)
	await _wait(120)
	_check(main.downed == kill_base + 7, "downed counted exactly", "downed=%d expect=%d" % [main.downed, kill_base + 7])
	var dead_live := 0
	var dead_finite := true
	for d in crowd.promoted:
		if is_instance_valid(d) and d.dead:
			dead_live += 1
			for pn in d.parts:
				var rb = d.parts[pn]
				if is_instance_valid(rb) and not _finite((rb as Node3D).global_position):
					dead_finite = false
	_check(dead_live <= 5, "dead bodies capped at 5", "dead=%d" % dead_live)
	_check(dead_finite, "dead bodies finite transforms")
	_check(crowd.ambients.size() + crowd.promoted.size() == TARGET, "crowd refilled to 64 after deaths",
		"amb=%d prom=%d" % [crowd.ambients.size(), crowd.promoted.size()])
	_check(main.people.size() == TARGET, "people list 64 after deaths", "people=%d" % main.people.size())
	var alive_prom0 := 0
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			alive_prom0 += 1
	_check(main.spawned_total - main.downed == crowd.ambients.size() + alive_prom0,
		"HUD alive accounting consistent", "spawned=%d downed=%d amb=%d prom_alive=%d" % [main.spawned_total, main.downed, crowd.ambients.size(), alive_prom0])
	_check(main.spawned_total > spawned_before_kills, "replacements raised spawned_total",
		"%d -> %d" % [spawned_before_kills, main.spawned_total])

	# ---------------------------------------------------------- 8. blasts
	var fa = _find_mode("walk")
	if fa != null:
		var prom_n: int = crowd.promoted.size()
		fa.blast(fa.position + Vector3(15.0, 1.0, 0.0), 3.0, 1.0)
		await _wait(2)
		_check(not fa.removed and crowd.promoted.size() == prom_n, "far blast does not promote")
	var ba = _find_mode("walk")
	if ba != null:
		var prom_n2: int = crowd.promoted.size()
		ba.blast(ba.position + Vector3(0.0, 0.7, 0.0), 3.0, 0.6)
		_check(ba.removed and crowd.promoted.size() == prom_n2 + 1, "near blast promotes ambient")
		var bd = crowd.promoted.back()
		await _wait(60)
		var bf := true
		if is_instance_valid(bd):
			for pn in bd.parts:
				var rb = bd.parts[pn]
				if is_instance_valid(rb) and not _finite((rb as Node3D).global_position):
					bf = false
		_check(is_instance_valid(bd) and bf, "blasted dummy finite")
		_check(crowd.ambients.size() + crowd.promoted.size() == TARGET, "crowd 64 after blast",
			"amb=%d prom=%d" % [crowd.ambients.size(), crowd.promoted.size()])
	# real player.explode_at through group("people")
	await _wait(20)
	var ea = _find_mode("walk")
	if ea != null and main.player != null:
		var down_before: int = main.downed
		var center: Vector3 = ea.position + Vector3(0.0, 0.6, 0.0)
		main.player.explode_at(center, 3.0, 0.8)
		await _wait(40)
		var ef := true
		for a in crowd.ambients:
			if not _all_xf_finite(a):
				ef = false
		for d in crowd.promoted:
			if is_instance_valid(d):
				for pn in d.parts:
					var rb = d.parts[pn]
					if is_instance_valid(rb) and not _finite((rb as Node3D).global_position):
						ef = false
		_check(ef, "player.explode_at leaves finite crowd")
		_check(main.downed >= down_before, "explode_at death accounting")
		_check(crowd.ambients.size() <= TARGET, "ambient count stays bounded after explode_at",
			"amb=%d" % crowd.ambients.size())

	# ---------------------------------------------------------- 9. clear + refill
	await _wait(30)
	crowd.target = 0
	main.clear_people()
	await _wait(8)
	_check(crowd.ambients.is_empty(), "clear_people empties ambients", "n=%d" % crowd.ambients.size())
	_check(crowd.promoted.is_empty(), "clear_people drops promoted", "n=%d" % crowd.promoted.size())
	_check(main.people.is_empty() and main.spawned_total == 0, "clear_people resets host counts")
	crowd.target = TARGET
	var refill_frames := 0
	for i in 360:
		await get_tree().physics_frame
		refill_frames += 1
		if crowd.ambients.size() >= TARGET:
			break
	_check(crowd.ambients.size() == TARGET, "crowd refills to 64", "n=%d in %d frames" % [crowd.ambients.size(), refill_frames])
	_check(refill_frames <= 240, "refill within 4s", "%d frames" % refill_frames)
	await _wait(3)
	var c1: Dictionary = _counts()
	_check(int(c1.walk) == 34 and int(c1.sit) == 12 and int(c1.work) == 3 and int(c1.phone) == 11 and int(c1.idle) == 4,
		"refilled mode split", str(c1))
	_check(main.people.size() == TARGET and main.spawned_total == TARGET and main.downed == 0,
		"refilled host counts", "people=%d spawned=%d downed=%d" % [main.people.size(), main.spawned_total, main.downed])
	_check(crowd.mm_phone.visible_instance_count == 11, "phone MultiMesh rebuilt after refill",
		"visible=%d" % crowd.mm_phone.visible_instance_count)
	var spot_ok := true
	for k in ["sit", "work", "phone", "idle"]:
		for used in crowd._spot_used[k]:
			if not bool(used):
				spot_ok = false
	_check(spot_ok, "all static spots occupied after refill")

	# ---------------------------------------------------------- 10. promoted timing + demotion
	var made := 0
	for k in 8:
		var pd = _promote_walker(5.0)
		if pd != null:
			made += 1
		await _wait(3)
	_check(made == 8 and crowd.promoted.size() == 8, "8 promoted alive dummies", "made=%d prom=%d" % [made, crowd.promoted.size()])
	await _wait(90)
	var alive_prom := 0
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			alive_prom += 1
	_check(alive_prom == 8, "all 8 alive after 1.5s", "alive=%d" % alive_prom)
	_check(crowd.ambients.size() + crowd.promoted.size() == TARGET, "56 ambient + 8 promoted",
		"amb=%d prom=%d" % [crowd.ambients.size(), crowd.promoted.size()])
	var t_prom: Dictionary = await _measure(240)
	var bud2 := float(t_prom.med) / (1000.0 / 60.0) * 100.0
	print("CROWD_BENCH timing ambient=%d promoted=8 frames=%d med_ms=%.2f p90_ms=%.2f budget=%.1f%%" % [
		crowd.ambients.size(), int(t_prom.n), float(t_prom.med), float(t_prom.p90), bud2])
	_check(float(t_prom.med) < 33.0 and float(t_prom.p90) < 60.0, "mixed crowd tick budget",
		"med=%.2f p90=%.2f" % [float(t_prom.med), float(t_prom.p90)])
	# make them calm so the cap can demote them
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			if d.ai != null:
				d.ai.alarm = 0.0
				d.ai.fear = 0.0
	# wait until every alive promoted dummy is in a calm state the cap accepts
	for i in 240:
		var ready := 0
		for d in crowd.promoted:
			if is_instance_valid(d) and not d.dead and not d.ragdoll and d.state in ["idle", "stagger"] and d.blood >= 0.75:
				ready += 1
		if ready >= 8:
			break
		await get_tree().physics_frame
	crowd.max_active = 2
	await _wait(4)
	var cap_alive := 0
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			cap_alive += 1
	_check(cap_alive <= 2, "max_active caps alive promoted dummies", "alive=%d" % cap_alive)
	crowd.max_active = 0
	await _wait(80)
	var alive_left := 0
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			alive_left += 1
	_check(alive_left == 0, "max_active=0 demotes all survivors", "alive=%d" % alive_left)
	crowd.max_active = 14
	for i in 120:
		await get_tree().physics_frame
		if crowd.ambients.size() + crowd.promoted.size() >= TARGET:
			break
	await _wait(4)
	_check(crowd.ambients.size() + crowd.promoted.size() == TARGET, "demotion top-up restores 64",
		"amb=%d prom=%d" % [crowd.ambients.size(), crowd.promoted.size()])
	var alive_prom1 := 0
	for d in crowd.promoted:
		if is_instance_valid(d) and not d.dead:
			alive_prom1 += 1
	_check(main.spawned_total - main.downed == crowd.ambients.size() + alive_prom1, "accounting after demotion",
		"spawned=%d downed=%d amb=%d prom_alive=%d" % [main.spawned_total, main.downed, crowd.ambients.size(), alive_prom1])

	# ---------------------------------------------------------- 11. AI toggle
	main._on_setting_changed("ai_on", false)
	await _wait(2)
	var off_ok := true
	for a in crowd.ambients:
		if a.ai_enabled:
			off_ok = false
			break
	_check(off_ok, "ai_on=false disables every ambient")
	var any_flee := false
	var before_pos: Array = []
	for a in crowd.ambients:
		if a.mode == "walk":
			before_pos.append([a, a.flee_t, a.position])
	if not crowd.ambients.is_empty():
		_shoot_near(crowd.ambients[0].position)
		await _wait(4)
		for a in crowd.ambients:
			if a.flee_t > 0.0 or a._cowering:
				any_flee = true
	_check(not any_flee, "ai off ignores gunfire")
	main._on_setting_changed("ai_on", true)
	await _wait(2)
	var on_ok := true
	for a in crowd.ambients:
		if not a.ai_enabled:
			on_ok = false
			break
	_check(on_ok, "ai_on=true re-enables every ambient")

	# ---------------------------------------------------------- 12. graybox fallback
	main._start_sandbox("graybox")
	await _wait(30)
	_check(main.crowd == null, "graybox has no crowd director")
	_check(main.get_node_or_null("CrowdDirector") == null, "no CrowdDirector node in graybox")
	_check(main.people.size() == 5 and main.spawned_total == 5, "graybox spawns 5 dummies",
		"people=%d spawned=%d" % [main.people.size(), main.spawned_total])
	var all_dummy := true
	for p in main.people:
		if not (p is Node3D) or not ("parts" in p):
			all_dummy = false
	_check(all_dummy, "graybox people are full dummies")
	_check(get_tree().get_nodes_in_group("people").size() == 5, "graybox group people 5")

	# ---------------------------------------------------------- 13. city again + menu
	main._start_sandbox("city")
	for i in 180:
		await get_tree().physics_frame
		if main.crowd != null and main.crowd.ambients.size() >= TARGET:
			break
	_check(main.crowd != null and main.crowd.ambients.size() == TARGET, "city restart fills crowd again",
		"n=%d" % (main.crowd.ambients.size() if main.crowd != null else -1))
	await _wait(10)
	main.return_to_menu()
	await _wait(3)
	_check(main.crowd == null and main.get_node_or_null("CrowdDirector") == null, "return_to_menu stops/frees crowd")
	_check(main.people.is_empty() and main.spawned_total == 0, "return_to_menu clears people")
	_check(get_tree().get_nodes_in_group("people").is_empty(), "no people left in group after menu")
	await _wait(20)
	_check(main.crowd == null and get_tree().get_nodes_in_group("people").is_empty(), "crowd does not respawn in menu")
	_check(main.preview_map != null and is_instance_valid(main.preview_map), "menu preview map restored")

	_finish()

func _finish() -> void:
	print("CROWD_BENCH RESULT passes=%d fails=%d" % [passes, fails])
	get_tree().quit(0 if fails == 0 else 1)
