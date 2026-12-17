extends Node
## Scripted feature clips in the real game scene (player view, weapons, HUD),
## for render checks of the dummy behaviour. One clip per run:
##   godot --path . --audio-driver Dummy --resolution 960x540 \
##     --write-movie /tmp/reel/<clip>.avi --fixed-fps 30 -- --reel <clip>
## Clips: stumble, floor, bleed, getup_hit, weapons, ai, variety

const PersonScript := preload("res://scripts/person.gd")

var main: Node
var player: Node
var clip := "stumble"
var t := 0.0                 # seconds into the clip
var _done := {}              # event keys already fired
var _aim := Vector3.ZERO     # world point the camera turns toward
var _aim_rate := 6.0
var a: Node3D                # the main dummy of the clip
var crowd: Array = []

func _ready() -> void:
	main = get_parent()
	player = main.player
	var args := OS.get_cmdline_user_args()
	var i := args.find("--reel")
	if i >= 0 and i + 1 < args.size():
		clip = args[i + 1]
	main.clear_people()
	call_deferred("_setup")
	call_deferred("_zoom", 58.0)

## narrower view than the game's 82 deg, so the bodies fill the frame
func _zoom(fov: float) -> void:
	for n in player.find_children("*", "", true, false):
		if "base_fov" in n:
			n.base_fov = fov
	player.camera.fov = fov

func _spawn(pos: Vector3, seed_: int, h := -1.0, b := -1.0, pers := "normal", face_player := true) -> Node3D:
	var p: Node3D = PersonScript.new()
	p.configure(seed_, h, b, pers)
	add_sibling(p)
	p.position = pos
	if face_player:
		var d: Vector3 = player.global_position - pos
		p.rotation.y = atan2(-d.x, -d.z)
	p.died.connect(main._on_person_died)
	main.people.append(p)
	main.spawned_total += 1
	return p

func _place_player(pos: Vector3, look: Vector3, fly := false) -> void:
	player.set_flying(fly)
	player.global_position = pos
	_aim = look
	_snap_aim()

func _cam() -> Camera3D:
	return player.camera

func _angles_to(pt: Vector3) -> Vector2:
	var d: Vector3 = pt - _cam().global_position
	var yaw := atan2(-d.x, -d.z)
	var pitch := atan2(d.y, Vector2(d.x, d.z).length())
	return Vector2(yaw, pitch)

func _snap_aim() -> void:
	var ang := _angles_to(_aim)
	player.rotation.y = ang.x
	player.pitch = ang.y
	_cam().rotation = Vector3(ang.y, 0.0, 0.0)    # player._process applies it a frame later

func _part(p: Node3D, n: String) -> Vector3:
	if p == null or not is_instance_valid(p) or not p.parts.has(n) or p.part_detached.get(n, true):
		return Vector3.ZERO
	return (p.parts[n] as RigidBody3D).global_position

## Aim at a spot of the part the camera can actually see (an arm can hang in
## front of a thigh) and fire the current weapon once.
func _shoot(p: Node3D, n: String) -> void:
	var pt := _part(p, n)
	if pt == Vector3.ZERO:
		return
	var b: RigidBody3D = p.parts[n]
	var sz: Vector3 = p.part_defs[n].size
	var space: PhysicsDirectSpaceState3D = b.get_world_3d().direct_space_state
	for k in 30:
		var off := Vector3.ZERO
		if k > 0:
			off = Vector3(randf_range(-0.4, 0.4) * sz.x, randf_range(-0.42, 0.42) * sz.y, randf_range(-0.4, 0.4) * sz.z)
		var cand: Vector3 = b.global_transform * off
		_aim = cand
		_snap_aim()
		# the bullet flies from the muzzle to the crosshair point
		var from: Vector3 = player._muzzle_marker.global_position if player._muzzle_marker != null else _cam().global_position
		var q := PhysicsRayQueryParameters3D.create(from, from + (cand - from) * 1.5, 1 | 2)
		q.exclude = [player.get_rid()]
		var hit := space.intersect_ray(q)
		var q2 := PhysicsRayQueryParameters3D.create(_cam().global_position, _cam().global_position + (cand - _cam().global_position) * 1.5, 1 | 2)
		q2.exclude = [player.get_rid()]
		var hit2 := space.intersect_ray(q2)
		if not hit.is_empty() and hit.collider == b and not hit2.is_empty() and hit2.collider == b:
			pt = cand
			break
	_aim = pt
	_snap_aim()
	player.fire_cd = 0.0
	player.spread = 0.0
	player.aim_spread_scale = 0.0
	player._try_fire()

func _at(time: float, key: String) -> bool:
	if t >= time and not _done.has(key):
		_done[key] = true
		return true
	return false

func _setup() -> void:
	match clip:
		"stumble":
			_place_player(Vector3(0.6, 0.05, 3.6), Vector3(0, 1.0, 0))
			a = _spawn(Vector3(0, 0, 0), 11, 1.0, 1.0)
			a.traits.kneel = 1.0
		"floor":
			_place_player(Vector3(1.2, 0.05, 4.2), Vector3(0, 0.6, 0))
			a = _spawn(Vector3(0, 0, 0), 23, 1.0, 1.0)
			a.traits.kneel = 0.0
			a.bleed_mult = 0.0
		"bleed":
			_place_player(Vector3(0, 1.6, 5.0), Vector3(0, 1.0, 0), true)
			a = _spawn(Vector3(0, 0, 0), 31, 1.02, 1.0)
			a.set_ai(true)
		"getup_hit":
			_place_player(Vector3(0.8, 0.05, 4.5), Vector3(0, 0.6, 0))
			a = _spawn(Vector3(0, 0, 0), 47, 1.0, 1.0)
			a.traits.kneel = 0.0
			a.bleed_mult = 0.0
			a.floor_acts = false
		"weapons":
			_place_player(Vector3(0, 0.05, 6.0), Vector3(0, 1.0, 0))
			a = _spawn(Vector3(-1.6, 0, 1.0), 51)
			crowd = [_spawn(Vector3(1.8, 0, 0.5), 52), _spawn(Vector3(-1.0, 0, -4.0), 53),
				_spawn(Vector3(0.6, 0, -4.6), 54), _spawn(Vector3(2.0, 0, -3.8), 55)]
			for p in [a] + crowd:
				p.bleed_mult = 0.3
		"ai":
			_place_player(Vector3(0, 4.2, 9.0), Vector3(0, 0.0, -1.0), true)
			var spots := [Vector2(-4, -2), Vector2(-1.5, 1), Vector2(1.5, -3), Vector2(4, 0.5), Vector2(-3, 3.5), Vector2(3, 4)]
			var pers := ["normal", "panicky", "tough", "normal", "panicky", "normal"]
			for k in spots.size():
				var p := _spawn(Vector3(spots[k].x, 0, spots[k].y), 60 + k, -1.0, -1.0, pers[k], false)
				p.rotation.y = float(k) * 1.3
				p.set_ai(true)
				crowd.append(p)
		"variety":
			_place_player(Vector3(0, 0.05, 6.5), Vector3(0, 1.0, 0))
			var hs := [0.92, 1.06, 0.97, 1.08, 0.94, 1.01, 1.04]
			var bs := [0.9, 1.12, 1.0, 0.95, 1.15, 0.88, 1.05]
			for k in hs.size():
				var p := _spawn(Vector3(-3.3 + 1.1 * k, 0, 0), 80 + k, hs[k], bs[k])
				crowd.append(p)

func _physics_process(dt: float) -> void:
	if a == null and crowd.is_empty():
		return          # set up next frame
	t += dt
	match clip:
		"stumble": _stumble()
		"floor": _floor()
		"bleed": _bleed()
		"getup_hit": _getup_hit()
		"weapons": _weapons()
		"ai": _ai()
		"variety": _variety()
	# smooth camera follow
	var ang := _angles_to(_aim)
	var k := clampf(dt * _aim_rate, 0.0, 1.0)
	player.rotation.y = lerp_angle(player.rotation.y, ang.x, k)
	player.pitch = lerpf(player.pitch, ang.y, k)

func _follow(p: Node3D, y_off := 0.0) -> void:
	var pt := _part(p, "pelvis")
	if pt != Vector3.ZERO:
		_aim = Vector3(pt.x, maxf(0.55, pt.y) + y_off, pt.z)

## Pushes of growing size: small sway, a recovery step, several steps; then a
## leg hit that it catches on one knee.
func _stumble() -> void:
	_follow(a, 0.2)
	var fwd: Vector3 = -(a.global_transform.basis.z as Vector3)
	var side: Vector3 = a.global_transform.basis.x
	if _at(1.0, "p1"): a.loco.push(-fwd * 0.45)
	if _at(3.0, "p2"): a.loco.push(-fwd * 0.9)
	if _at(5.3, "p3"): a.loco.push(side * 0.85)
	if _at(7.6, "p4"): a.loco.push(fwd * 1.25)
	if _at(10.5, "s1"):
		player.select_weapon(0)
	if _at(11.0, "h1"): _shoot(a, "thigh_r")
	if _at(11.25, "h2"): _shoot(a, "shin_r")
	if t > 18.5:
		get_tree().quit(0)

## Down with a shot leg: rolls onto the front, crawls dragging the leg, a
## failed get-up, then gets up.
func _floor() -> void:
	_follow(a)
	if a.state == "down":
		a._floor_t = 100.0          # this clip drives the floor actions
	if _at(1.0, "h1"): _shoot(a, "thigh_l")
	if _at(1.25, "h2"): _shoot(a, "shin_l")
	if _at(1.5, "h3"): _shoot(a, "thigh_l")
	if t > 4.0 and not _done.has("roll") and a.state == "down" and a._phys_t > 2.2:
		_done["roll"] = true
		if not a._is_prone():
			a._roll_over("front")
	if _done.has("roll") and not _done.has("crawl") and t > 5.0 and a.state == "down" and a._roll_t <= 0.0:
		if a._is_prone():
			_done["crawl"] = true
			a._start_getup("crawl")
		elif not _done.has("roll2"):
			_done["roll2"] = true
			a._roll_over("front")
	if _done.has("crawl") and not _done.has("fail") and a.state == "down" and a._phys_t > 1.6:
		_done["fail"] = true
		a._start_getup("fail")
	if _done.has("fail") and not _done.has("up") and a.state == "down" and a._phys_t > 1.8:
		_done["up"] = true
		a._start_getup("getup")
	if (_done.has("up") and a.state == "idle" and not _done.has("end")):
		_done["end"] = true
		_done["end_t"] = t
	if (_done.has("end") and t > float(_done["end_t"]) + 2.0) or t > 40.0:
		get_tree().quit(0)

## Two torso wounds; it walks around dripping a trail, weakens, sways, goes
## to one knee, collapses and dies.
func _bleed() -> void:
	_follow(a, 0.25)
	# a camera operator: keeps ~4.5 m away, a little raised, so boxes don't hide it
	var pp := _part(a, "pelvis")
	if pp != Vector3.ZERO:
		var me: Vector3 = player.global_position
		var flat := Vector3(me.x - pp.x, 0.0, me.z - pp.z)
		if flat.length() > 0.01:
			var want := Vector3(pp.x, 1.9, pp.z) + flat.normalized() * 4.5
			player.global_position = me.lerp(want, clampf(get_physics_process_delta_time() * 1.2, 0.0, 1.0))
			player.velocity = Vector3.ZERO
	if _at(1.0, "h1"):
		_shoot(a, "upperarm_l")
		a.bleed_mult = 1.7
		a._add_bleed("torso", _part(a, "torso"), 55.0)   # a bad internal one, to keep the clip short
	if a.dead and not _done.has("dead"):
		_done["dead"] = true
		_done["dead_t"] = t
	if (_done.has("dead") and t > float(_done["dead_t"]) + 3.0) or t > 70.0:
		get_tree().quit(0)

## Knocked down, starts to get up, shot mid-get-up, back down, up again.
func _getup_hit() -> void:
	_follow(a)
	if _at(1.0, "h1"): _shoot(a, "pelvis")
	if _at(1.15, "h2"): _shoot(a, "pelvis")
	if not _done.has("mid") and a.state == "getup" and a.getup.time > 1.5:
		_done["mid"] = true
		_shoot(a, "torso")
	if _done.has("mid") and a.state == "idle" and not _done.has("end"):
		_done["end"] = true
		_done["end_t"] = t
	if (_done.has("end") and t > float(_done["end_t"]) + 2.0) or t > 30.0:
		get_tree().quit(0)

## Hit direction (shoulder shot spins), a shotgun blast, a grenade into a group.
func _weapons() -> void:
	if t < 4.0:
		_follow(a, 0.35)
	elif t < 8.5:
		_follow(crowd[0], 0.35)
	else:
		_aim = Vector3(0.5, 0.8, -4.3)
	if _at(1.0, "w0"): player.select_weapon(0)
	if _at(1.6, "h1"): _shoot(a, "upperarm_r")
	if _at(1.75, "h1b"): _shoot(a, "torso")
	if _at(4.3, "w1"): player.select_weapon(1)
	if _at(5.6, "sg"):
		_shoot(crowd[0], "torso")
	if _at(8.0, "w2"): player.select_weapon(2)
	if _at(9.0, "gr"):
		_aim = Vector3(0.5, 2.6, -4.3)
		_snap_aim()
		player.fire_cd = 0.0
		player._try_fire()
	if t > 16.0:
		get_tree().quit(0)

## Six wanderers with different temperaments; a few hits: one flees, one
## limps, a running one trips.
func _ai() -> void:
	_aim = Vector3(0, 0.0, 0.5)
	if _at(6.0, "w"): player.select_weapon(0)
	if _at(7.0, "h1"): _shoot(crowd[1], "upperarm_l")      # panicky: runs
	if _at(9.0, "h2"): _shoot(crowd[3], "thigh_r")         # limps
	if _at(9.2, "h3"): _shoot(crowd[2], "torso")           # tough: shrugs
	if t > 11.0 and not _done.has("trip"):
		for p in crowd:
			if is_instance_valid(p) and p.state == "idle" and p.loco.speed() > 2.2:
				_done["trip"] = true
				_shoot(p, "shin_l" if randf() < 0.5 else "shin_r")
				break
	if t > 26.0:
		get_tree().quit(0)

## A line-up of different bodies; then they all walk toward the camera.
func _variety() -> void:
	_aim = Vector3(0, 1.0, 0.0) if t < 6.0 else Vector3(0, 0.9, 2.0)
	if _at(4.5, "go"):
		for k in crowd.size():
			var p: Node3D = crowd[k]
			p.loco.v_des = Vector3(0, 0, 1.0 + 0.08 * float(k % 3))
			p.loco.yaw_des = PI
	if _at(7.3, "stop"):
		for p in crowd:
			p.loco.v_des = Vector3.ZERO
	if t > 10.0:
		get_tree().quit(0)
