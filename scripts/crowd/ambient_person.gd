extends Node3D
## Lightweight ambient crowd member (owned by CrowdDirector).
##
## Posed kinematically with the shared 15-part Rig and drawn by the director's
## per-part MultiMeshes, so a crowd of 64 costs a few degrees of freedom in
## CPU rather than 64 full Jolt ragdolls. Only two static proxy bodies exist
## (torso capsule + head sphere, layer 2) for aiming, bullets and blasts.
## A hit or a blast promotes it to a full dummy starting from the pose shown.

const Rig := preload("res://scripts/dummy/rig.gd")
const DummyScript := preload("res://scripts/dummy/dummy.gd")

const RADIUS_TORSO := 0.19
const WALK_DUTY := 0.60
const STRIDE := 0.33
const PHONE_BOX := Vector3(0.078, 0.148, 0.014)

# --- identity / look
var director = null
var slot := -1
var seed_v := 0
var height := 1.0
var build := 1.0
var personality := "normal"
var person_name := "Dummy"
var skin := Color(0.5, 0.51, 0.54)
var ai_enabled := true
var removed := false

# --- HUD / gameplay compatible surface (ambient bodies are unhurt)
var dead := false
var out_cold := false
var ai = null
var blood := 1.0
var anatomy: Dictionary = {}
var wound_count := 0

# --- rig
var part_defs: Dictionary = {}
var rig
var pose: Dictionary = {}
var xf: Dictionary = {}
var scale_basis := Basis.IDENTITY
var _torso_body: StaticBody3D
var _torso_shape: CapsuleShape3D
var _head_body: StaticBody3D
var _proxy_seated := false

# --- role / activity
var mode := "idle"            # walk | sit | phone | work | idle
var spot_kind := ""
var spot_idx := -1
var spot_pos := Vector3.ZERO
var seat_h := 0.45
var indoor := false
var yaw := 0.0
var phone_visible := false
var phone_local := Transform3D.IDENTITY
var rest_pose: Dictionary = {}

# --- personal variation
var _toe_l := 6.0
var _toe_r := 6.0
var _head_yaw := 0.0
var _seed_ang := 0.0

# --- walk
var route_i := -1
var route_s := 0.0
var route_dir := 1.0
var walk_speed := 1.2
var run_speed := 3.1
var phase := 0.0
var run_w := 0.0
var flee_t := 0.0
var _frame := 0
var _stride_n := 1

# --- cower / work
var cower_t := 0.0
var _cowering := false
var _phone_was := false
var _cower_pose: Dictionary = {}
var _cower_xf: Dictionary = {}
var typing_t := 0.0
var _typing_phase := 0.0
var _typing_frame := 0

# ---------------------------------------------------------------- setup

func setup(director_, seed_: int, h: float, b: float, pers: String) -> void:
	director = director_
	seed_v = seed_
	height = h
	build = b
	personality = pers
	# same rng sequence as Dummy.configure + Dummy._ready so the promoted
	# dummy has the identical name and skin shade
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	person_name = DummyScript.NAMES[rng.randi() % DummyScript.NAMES.size()]
	var shade: float = rng.randf_range(-0.07, 0.07)
	var base: Color = DummyScript.SKIN_COLOR
	skin = Color(base.r + shade, base.g + shade, base.b + shade * 0.8)
	_toe_l = 6.0 + rng.randf_range(-1.5, 5.0)
	_toe_r = 6.0 + rng.randf_range(-1.5, 5.0)
	_head_yaw = rng.randf_range(-14.0, 14.0)
	_seed_ang = rng.randf_range(0.0, TAU)
	walk_speed = rng.randf_range(1.08, 1.42)
	run_speed = rng.randf_range(2.7, 3.4)
	part_defs = DummyScript.build_part_defs(height, build)
	rig = Rig.new(part_defs)
	scale_basis = Basis.from_scale(Vector3(build, height, build))
	_build_proxies()

func _ready() -> void:
	add_to_group("people")

func _build_proxies() -> void:
	_torso_body = StaticBody3D.new()
	_torso_body.name = "ProxyTorso"
	_torso_body.collision_layer = 2
	_torso_body.collision_mask = 0
	_torso_body.set_meta("person", self)
	_torso_body.set_meta("part", "torso")
	_torso_shape = CapsuleShape3D.new()
	_torso_shape.radius = RADIUS_TORSO * build
	_torso_shape.height = 1.04 * height
	var cs := CollisionShape3D.new()
	cs.shape = _torso_shape
	_torso_body.add_child(cs)
	add_child(_torso_body)

	_head_body = StaticBody3D.new()
	_head_body.name = "ProxyHead"
	_head_body.collision_layer = 2
	_head_body.collision_mask = 0
	_head_body.set_meta("person", self)
	_head_body.set_meta("part", "head")
	var hs := SphereShape3D.new()
	hs.radius = 0.155 * height
	var hcs := CollisionShape3D.new()
	hcs.shape = hs
	_head_body.add_child(hcs)
	add_child(_head_body)

func cfg() -> Dictionary:
	return {"seed": seed_v, "height": height, "build": build, "personality": personality}

# ---------------------------------------------------------------- HUD surface

func condition_text() -> String:
	var seated := mode in ["sit", "work"]
	if _cowering:
		return "Unhurt, cowering" if not seated else ("Unhurt, seated" if mode == "sit" else "Unhurt, working")
	match mode:
		"sit": return "Unhurt, seated"
		"phone": return "Unhurt, on phone"
		"work": return "Unhurt, working"
		"walk": return "Unhurt, sprinting" if flee_t > 0.0 else "Unhurt, walking"
	return "Unhurt, standing"

func heart_rate() -> int:
	if flee_t > 0.0 or _cowering:
		return 104 + int(absf(_seed_ang) * 4.0) % 14
	var bpm := 66 + int(absf(_seed_ang) * 7.0) % 12
	if personality == "panicky":
		bpm += 8
	return bpm

func set_xray(_on: bool) -> void:
	pass

func revive() -> bool:
	return false

func clean_blood() -> void:
	pass

func set_ai(on: bool) -> void:
	ai_enabled = on
	if not on:
		flee_t = 0.0

func take_hit(part: String, world_pos: Vector3, dir: Vector3, damage: float, impulse := 1.0) -> void:
	if removed or director == null:
		return
	director.promote(self, part, world_pos, dir, damage, impulse)

func blast(center: Vector3, radius: float, power := 1.0) -> void:
	if removed or director == null:
		return
	director.promote_blast(self, center, radius, power)

# ---------------------------------------------------------------- pose helpers

func _stance() -> Dictionary:
	return Rig.from_deg({
		"root_pos": Vector3(0.0, -0.012 * height, 0.0),
		"torso": Vector3(1.2, 0.0, 0.0),
		"head": Vector3(-2.5, 0.0, 0.0),
		"upperarm_l": Vector3(3.0, 0.0, 3.5), "upperarm_r": Vector3(3.0, 0.0, -3.5),
		"forearm_l": Vector3(9.0, 0.0, 0.0), "forearm_r": Vector3(9.0, 0.0, 0.0),
		"hand_l": Vector3(3.0, 6.0, 0.0), "hand_r": Vector3(3.0, -6.0, 0.0),
	})

func _seated_root_y(seat: float) -> float:
	var pel: Dictionary = part_defs["pelvis"]
	return seat + float(pel.size.y) * 0.36 - float(pel.pos.y)

## Plant both feet on the floor under the current pose's pelvis.
func _plant_standing_legs(p: Dictionary, spread := 1.06) -> void:
	var x: Dictionary = rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for s: String in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var fn := "foot_" + s
		var ankle: Vector3 = rig.piv[fn]
		ankle.x *= spread
		var toe_deg := _toe_l if s == "l" else _toe_r
		var foot_b := Basis(Vector3.UP, -sg * deg_to_rad(toe_deg))
		var hip: Vector3 = rig.joint_pos(pel, "thigh_" + s)
		var toe := foot_b * Vector3(0, 0, -1)
		toe.y = 0.0
		toe = toe.normalized()
		var pole := hip + toe * height + foot_b * Vector3(sg * 0.12 * build, 0.0, 0.0) + Vector3(0.0, -0.25 * height, 0.0)
		rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)

## Seated / crouched legs: ankles on the floor ahead of the hips.
func _seated_legs(p: Dictionary, feet_fwd: float, foot_spread := 1.16) -> void:
	var x: Dictionary = rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for s: String in ["l", "r"]:
		var fn := "foot_" + s
		var ank: Vector3 = rig.piv[fn]
		var ankle := Vector3(ank.x * foot_spread, ank.y, -feet_fwd * height)
		var pole := ankle + Vector3(0.0, 0.34 * height, -0.55 * height)
		rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, Basis.IDENTITY)

func _commit() -> void:
	_update_proxies()
	if director != null:
		director.write_ambient(self)

func _update_proxies() -> void:
	if _torso_body == null:
		return
	var pel: Vector3 = (xf["pelvis"] as Transform3D).origin
	var tor: Vector3 = (xf["torso"] as Transform3D).origin
	var want_seated: bool = mode in ["sit", "work"] or _cowering
	if want_seated != _proxy_seated:
		_proxy_seated = want_seated
		_torso_shape.height = (0.84 if want_seated else 1.04) * height
	var mid := (pel + tor) * 0.5
	if not want_seated:
		mid.y += 0.02 * height
	_torso_body.position = mid
	_head_body.position = (xf["head"] as Transform3D).origin

# ---------------------------------------------------------------- static poses

func build_sit(i: int, spot: Dictionary) -> void:
	mode = "sit"
	spot_kind = "sit"
	spot_idx = i
	spot_pos = spot.pos
	seat_h = float(spot.get("seat", 0.45))
	indoor = bool(spot.get("indoor", false))
	yaw = float(spot.yaw)
	position = spot_pos
	rotation.y = yaw
	var p := _stance()
	p.root_pos = Vector3(0.0, _seated_root_y(seat_h), 0.0)
	p.root = Quaternion.IDENTITY
	p.q["torso"] = Rig.qdeg(Vector3(3.5, _head_yaw * 0.15, 0.0))
	p.q["head"] = Rig.qdeg(Vector3(-4.5, _head_yaw, 0.0))
	_seated_legs(p, 0.39)
	var x: Dictionary = rig.fk(p)
	var torso: Transform3D = x["torso"]
	var pel_y: float = (x["pelvis"] as Transform3D).origin.y
	for s: String in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var sh: Vector3 = rig.joint_pos(torso, "upperarm_" + s)
		var target := Vector3(sg * 0.125 * build, pel_y + 0.125 * height, -0.16 * height)
		var pole := Vector3(sg * 0.46 * build, sh.y - 0.30 * height, 0.12 * height)
		rig.solve_limb(p, "arm_" + s, torso, target, pole, 1.0, null)
	p.q["hand_l"] = Rig.qdeg(Vector3(10.0, 0.0, 0.0))
	p.q["hand_r"] = Rig.qdeg(Vector3(10.0, 0.0, 0.0))
	_finish_static(p)

func build_phone(i: int, spot: Dictionary) -> void:
	mode = "phone"
	spot_kind = "phone"
	spot_idx = i
	spot_pos = spot.pos
	seat_h = 0.0
	indoor = bool(spot.get("indoor", false))
	yaw = float(spot.yaw)
	position = spot_pos
	rotation.y = yaw
	var p := _stance()
	p.q["torso"] = Rig.qdeg(Vector3(-4.0, _head_yaw * 0.2, 0.0))
	p.q["head"] = Rig.qdeg(Vector3(-19.0, _head_yaw * 0.5, 0.0))
	_plant_standing_legs(p, 1.04)
	var x: Dictionary = rig.fk(p)
	var torso: Transform3D = x["torso"]
	var sh: Vector3 = rig.joint_pos(torso, "upperarm_r")
	var wrist := Vector3(-0.115 * build, sh.y + 0.10 * height, -0.215 * height)
	var pole := Vector3(-0.46 * build, sh.y - 0.26 * height, -0.08 * height)
	rig.solve_limb(p, "arm_r", torso, wrist, pole, 1.0, null)
	p.q["hand_r"] = Rig.qdeg(Vector3(8.0, 0.0, 0.0))
	pose = p
	xf = rig.fk(pose)
	rest_pose = Rig.copy_pose(p)
	var hc: Vector3 = (xf["hand_r"] as Transform3D).origin
	var sc := Vector3.ONE * (0.88 + 0.10 * height)
	phone_local = Transform3D(
		Basis(Vector3.RIGHT, deg_to_rad(-58.0)) * Basis(Vector3.UP, deg_to_rad(8.0)) * Basis.from_scale(sc),
		hc + Vector3(0.015 * build, 0.055 * height, 0.03 * build))
	phone_visible = true
	_commit()

func build_idle(i: int, spot: Dictionary) -> void:
	mode = "idle"
	spot_kind = "idle"
	spot_idx = i
	spot_pos = spot.pos
	seat_h = 0.0
	indoor = bool(spot.get("indoor", false))
	yaw = float(spot.yaw)
	position = spot_pos
	rotation.y = yaw
	var s0 := _seed_ang
	var p := _stance()
	p.q["torso"] = Rig.qdeg(Vector3(1.0, _head_yaw * 0.25, 1.2 * sin(s0)))
	p.q["head"] = Rig.qdeg(Vector3(-2.5, _head_yaw, 2.0 * cos(s0)))
	p.q["upperarm_l"] = Rig.qdeg(Vector3(3.0 + 2.0 * sin(s0), 0.0, 3.5 + 1.5 * cos(s0 * 2.0)))
	p.q["upperarm_r"] = Rig.qdeg(Vector3(3.0 + 2.0 * cos(s0), 0.0, -3.5 - 1.5 * sin(s0 * 2.0)))
	_plant_standing_legs(p, 1.07)
	_finish_static(p)

func _finish_static(p: Dictionary) -> void:
	pose = p
	xf = rig.fk(pose)
	rest_pose = Rig.copy_pose(p)
	_commit()

func build_work(i: int, spot: Dictionary) -> void:
	mode = "work"
	spot_kind = "work"
	spot_idx = i
	spot_pos = spot.pos
	seat_h = float(spot.get("seat", 0.475))
	indoor = true
	yaw = float(spot.yaw)
	position = spot_pos
	rotation.y = yaw
	typing_t = 0.0
	_typing_frame = 0
	_typing_phase = _seed_ang
	_apply_work_pose(_typing_phase)

func _apply_work_pose(t: float) -> void:
	var p := _stance()
	p.root_pos = Vector3(0.0, _seated_root_y(seat_h), 0.0)
	p.root = Quaternion.IDENTITY
	p.q["torso"] = Rig.qdeg(Vector3(-5.5, 0.0, 0.0))
	p.q["head"] = Rig.qdeg(Vector3(-2.0, _head_yaw * 0.25, 0.0))
	p.q["hand_l"] = Rig.qdeg(Vector3(16.0, 0.0, 0.0))
	p.q["hand_r"] = Rig.qdeg(Vector3(16.0, 0.0, 0.0))
	_seated_legs(p, 0.34)
	var x: Dictionary = rig.fk(p)
	var torso: Transform3D = x["torso"]
	for s: String in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var sh: Vector3 = rig.joint_pos(torso, "upperarm_" + s)
		var lag := 0.0 if s == "l" else 1.9
		var tap: float = 0.010 * height * sin(t * 9.0 + lag)
		var sweep: float = 0.012 * height * sin(t * 2.3 + lag + 0.7)
		var target := Vector3(sg * 0.105 * build, 0.783 + 0.125 * height + tap, -0.245 * height + sweep)
		var pole := Vector3(sg * 0.44 * build, sh.y - 0.32 * height, 0.04 * height)
		rig.solve_limb(p, "arm_" + s, torso, target, pole, 1.0, null)
	pose = p
	xf = rig.fk(pose)
	rest_pose = Rig.copy_pose(p)
	_commit()

# ---------------------------------------------------------------- walking

func build_walk(ri: int, s0: float, dir0: float) -> void:
	mode = "walk"
	spot_kind = ""
	spot_idx = -1
	route_i = ri
	route_s = s0
	route_dir = dir0
	phase = _seed_ang
	run_w = 0.0
	flee_t = 0.0
	phone_visible = false
	_cowering = false
	cower_t = 0.0
	_frame = 0
	_stride_n = 1
	var sm: Dictionary = director.sample_route(route_i, route_s)
	position = sm.pos
	yaw = _face_yaw((sm.dir as Vector3) * route_dir)
	rotation.y = yaw
	_tick_walk(0.0)
	_update_proxies()
	if director != null:
		director.write_ambient(self)

func begin_flee_walk(ri: int, s0: float, dir0: float, dur: float) -> void:
	if _cowering:
		_cowering = false
		cower_t = 0.0
		_phone_was = false
	phone_visible = false
	mode = "walk"
	spot_kind = ""
	spot_idx = -1
	route_i = ri
	route_s = s0
	route_dir = dir0
	flee_t = dur
	run_w = 1.0
	phase = _seed_ang
	_frame = 0
	_stride_n = 1
	var sm: Dictionary = director.sample_route(route_i, route_s)
	position = sm.pos
	yaw = _face_yaw((sm.dir as Vector3) * route_dir)
	rotation.y = yaw
	_tick_walk(0.0)
	_update_proxies()
	if director != null:
		director.write_ambient(self)

func _face_yaw(d: Vector3) -> float:
	if Vector2(d.x, d.z).length() < 0.0001:
		return yaw
	return atan2(-d.x, -d.z)

func _tick_walk(dt: float) -> void:
	if director == null:
		return
	if dt > 0.0 and flee_t > 0.0:
		flee_t = maxf(0.0, flee_t - dt)
	var want_run := 1.0 if flee_t > 0.0 else 0.0
	if dt > 0.0:
		run_w = move_toward(run_w, want_run, dt * 4.0)
	else:
		run_w = want_run
	var S := lerpf(STRIDE, 0.44, run_w) * height
	var duty := lerpf(WALK_DUTY, 0.42, run_w)
	var spd := lerpf(walk_speed, run_speed, run_w)
	var cyc := 2.0 * S / maxf(spd * duty, 0.05)
	if dt > 0.0:
		phase = fposmod(phase + TAU * spd * dt / cyc, TAU)
		route_s += route_dir * spd * dt
		var r: Dictionary = director.routes[route_i]
		var total: float = r.total
		if bool(r.loop):
			route_s = fposmod(route_s, total)
		else:
			if route_s <= 0.0:
				route_s = 0.0
				route_dir = 1.0
			elif route_s >= total:
				route_s = total
				route_dir = -1.0
		var sm: Dictionary = director.sample_route(route_i, route_s)
		var np: Vector3 = sm.pos
		var moved: Vector3 = np - position
		moved.y = 0.0
		if moved.length() > 0.0005:
			yaw = lerp_angle(yaw, _face_yaw(moved), 1.0 - exp(-dt * 9.0))
		position = np
		rotation.y = yaw
	_build_walk_pose(S, duty)

func _build_walk_pose(S: float, duty: float) -> void:
	var u_l := fposmod(phase / TAU, 1.0)
	var u_r := fposmod(u_l + 0.5, 1.0)
	var cs := cos(phase)
	var sn := sin(phase)
	var c2 := cos(phase * 2.0)
	var p := _stance()
	p.root_pos = Vector3(0.014 * build * sn, -0.022 * height - (0.012 + 0.014 * run_w) * height * c2, 0.0)
	p.root = Rig.qdeg(Vector3(1.0 * run_w, -3.5 * cs, 1.2 * sn))
	var lean := lerpf(-4.0, -13.0, run_w)
	p.q["torso"] = Rig.qdeg(Vector3(lean, 5.5 * cs, -1.2 * sn))
	p.q["head"] = Rig.qdeg(Vector3(lerpf(-2.5, 4.0, run_w), -3.0 * cs, 0.0))
	var arm_a := lerpf(22.0, 44.0, run_w)
	var la := -arm_a * cs
	var ra := arm_a * cs
	var f0 := lerpf(10.0, 18.0, run_w)
	var fb := 0.35 + 0.35 * run_w
	p.q["upperarm_l"] = Rig.qdeg(Vector3(la + 2.0, 0.0, 4.0))
	p.q["upperarm_r"] = Rig.qdeg(Vector3(ra + 2.0, 0.0, -4.0))
	p.q["forearm_l"] = Rig.qdeg(Vector3(f0 + maxf(la, 0.0) * fb + maxf(-la, 0.0) * 0.15, 0.0, 0.0))
	p.q["forearm_r"] = Rig.qdeg(Vector3(f0 + maxf(ra, 0.0) * fb + maxf(-ra, 0.0) * 0.15, 0.0, 0.0))
	p.q["hand_l"] = Rig.qdeg(Vector3(3.0, 6.0, 0.0))
	p.q["hand_r"] = Rig.qdeg(Vector3(3.0, -6.0, 0.0))
	var x: Dictionary = rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for idx in 2:
		var s := "l" if idx == 0 else "r"
		var sg := 1.0 if s == "l" else -1.0
		var u: float = u_l if idx == 0 else u_r
		var fz := 0.0
		var lift := 0.0
		var pitch := 0.0
		if u < duty:
			var su := u / duty
			fz = lerpf(-S, S, su)
			var hf := clampf((u - (duty - 0.16)) / 0.16, 0.0, 1.0)
			pitch = -0.34 * hf
		else:
			var w := (u - duty) / (1.0 - duty)
			fz = lerpf(S, -S, smoothstep(0.0, 1.0, w))
			lift = (0.075 + 0.085 * run_w) * height * sin(PI * w)
			pitch = lerpf(-0.34, 0.16, smoothstep(0.0, 0.5, w)) - 0.16 * smoothstep(0.55, 1.0, w)
		lift += 0.115 * height * absf(pitch)
		var fn := "foot_" + s
		var ank: Vector3 = rig.piv[fn]
		var toe_deg := _toe_l if s == "l" else _toe_r
		var foot_b := Basis(Vector3.UP, -sg * deg_to_rad(toe_deg)) * Basis(Vector3.RIGHT, pitch)
		var ankle := Vector3(ank.x * 1.02, ank.y + lift, ank.z + fz)
		var pole := ankle + Vector3(sg * 0.10 * build, 0.32 * height, -0.50 * height)
		rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)
	pose = p
	xf = rig.fk(pose)

# ---------------------------------------------------------------- cower / flee

## React to a shot, blast or a nearby casualty. Walkers bolt along their
## route away from the threat; standing statics close by break and run;
## everybody else (and anyone seated / working) ducks with arms over the head.
func startle(threat: Vector3, dur: float, allow_flee: bool, convert_range := 8.0) -> void:
	if not ai_enabled or removed or director == null:
		return
	if mode == "walk":
		flee_t = maxf(flee_t, dur)
		var pa: Vector3 = director.sample_route(route_i, route_s + 0.6).pos
		var pb: Vector3 = director.sample_route(route_i, route_s - 0.6).pos
		var da := Vector2(pa.x - threat.x, pa.z - threat.z).length_squared()
		var db := Vector2(pb.x - threat.x, pb.z - threat.z).length_squared()
		if da > db:
			route_dir = 1.0
		elif db > da:
			route_dir = -1.0
		return
	if allow_flee and mode in ["phone", "idle"] and not indoor:
		var d := Vector2(position.x - threat.x, position.z - threat.z).length()
		if d < convert_range:
			director.convert_to_flee(self, threat, dur)
			return
	cower_t = maxf(cower_t, dur)
	if _cowering:
		return
	_cowering = true
	_phone_was = phone_visible
	phone_visible = false
	if _cower_pose.is_empty():
		_build_cower_pose()
	pose = _cower_pose
	xf = _cower_xf
	_commit()
	if director != null:
		director.phones_dirty()

func _build_cower_pose() -> void:
	var p := Rig.copy_pose(rest_pose)
	var seated := mode in ["sit", "work"]
	if not seated:
		p.root_pos = Vector3(0.0, -0.30 * height, 0.0)
		p.root = Quaternion.IDENTITY
		p.q["torso"] = Rig.qdeg(Vector3(-28.0, 0.0, 0.0))
		p.q["head"] = Rig.qdeg(Vector3(-20.0, 0.0, 8.0))
		_plant_standing_legs(p, 1.12)
	else:
		p.root_pos = Vector3(0.0, _seated_root_y(seat_h), 0.0)
		p.root = Quaternion.IDENTITY
		p.q["torso"] = Rig.qdeg(Vector3(-26.0, 0.0, 0.0))
		p.q["head"] = Rig.qdeg(Vector3(-18.0, 0.0, 8.0))
		_seated_legs(p, 0.34 if mode == "work" else 0.39)
	var x: Dictionary = rig.fk(p)
	var torso: Transform3D = x["torso"]
	var hc: Vector3 = (x["head"] as Transform3D).origin + Vector3(0.0, -0.04 * height, -0.01 * height)
	for s: String in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var sh: Vector3 = rig.joint_pos(torso, "upperarm_" + s)
		var target := hc + Vector3(sg * 0.135 * build, 0.0, 0.0)
		var pole := Vector3(sg * 0.52 * build, sh.y - 0.12 * height, sh.z - 0.12 * height)
		rig.solve_limb(p, "arm_" + s, torso, target, pole, 1.0, null)
	p.q["hand_l"] = Rig.qdeg(Vector3(25.0, 0.0, 0.0))
	p.q["hand_r"] = Rig.qdeg(Vector3(25.0, 0.0, 0.0))
	_cower_pose = p
	_cower_xf = rig.fk(p)

func _end_cower() -> void:
	if not _cowering:
		return
	_cowering = false
	cower_t = 0.0
	if mode == "work":
		typing_t = 0.0
		_typing_frame = 0
		_apply_work_pose(_typing_phase)
	else:
		pose = Rig.copy_pose(rest_pose)
		xf = rig.fk(pose)
		_commit()
	if _phone_was:
		phone_visible = true
	_phone_was = false
	if director != null:
		director.phones_dirty()

# ---------------------------------------------------------------- per tick

## Called by the director every physics tick. Static ambients cost almost
## nothing unless they are cowering or typing; walkers tick with a distance
## LOD (every frame near, every 2nd mid-range, every 3rd far away).
func tick(dt: float, player_pos: Vector3) -> void:
	if removed or director == null:
		return
	if mode == "walk":
		_frame += 1
		var dx := position.x - player_pos.x
		var dz := position.z - player_pos.z
		var d2 := dx * dx + dz * dz
		if d2 < 144.0:
			_stride_n = 1
		elif d2 < 676.0:
			_stride_n = 2
		else:
			_stride_n = 3
		if _stride_n > 1 and (_frame % _stride_n) != 0:
			return
		# keep average speed: a far walker advanced every 3rd tick moves dt*3
		_tick_walk(dt * float(_stride_n))
		_update_proxies()
		director.write_ambient(self)
		return
	if _cowering:
		cower_t -= dt
		if cower_t <= 0.0:
			_end_cower()
		return
	if mode == "work":
		_typing_frame += 1
		if _typing_frame % 5 == 0:
			typing_t += dt * 5.0
			_apply_work_pose(_typing_phase + typing_t)
