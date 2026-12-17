extends RefCounted
## A simple brain for a standing dummy: it wanders the arena (walks to a
## random spot, stands around for a while, picks another), and when it gets
## hurt it runs away from where the shot came from for a few seconds.
## Panicky people flee sooner and longer, tough ones hardly at all.
## Steering keeps it off walls and props (rays against the world) and away
## from other people. It only sets the locomotion's wish (v_des, yaw_des,
## run); the balance / gait / limp all come from Locomotion.

const WALK_SPEED := Vector2(0.9, 1.45)
const RUN_SPEED := Vector2(2.6, 3.3)
const ARENA := 19.0
const LOOK := 1.8               # m ahead the rays probe for walls

var p                           # the person
var mode := "idle"              # idle | walk | flee
var t := 0.0                    # time left in the current mode
var goal := Vector3.ZERO
var threat := Vector3.ZERO      # where the shots came from
var fear := 0.0
var _walk_spd := 1.2
var _run_spd := 3.0
var _steer := Vector3.ZERO
var _stuck_t := 0.0

func _init(person) -> void:
	p = person
	t = p.rng.randf_range(0.5, 3.5)
	_walk_spd = p.rng.randf_range(WALK_SPEED.x, WALK_SPEED.y)
	_run_spd = p.rng.randf_range(RUN_SPEED.x, RUN_SPEED.y) * (1.06 if p.personality == "panicky" else 1.0)

func on_hit(dir: Vector3, dmg: float) -> void:
	fear += dmg * float(p.traits.flee)
	var from: Vector3 = p.global_position - Vector3(dir.x, 0.0, dir.z).normalized() * 12.0
	threat = from
	if fear >= 18.0:
		mode = "flee"
		t = p.rng.randf_range(4.0, 8.0) * clampf(float(p.traits.flee), 0.6, 1.8)

func tick(dt: float) -> void:
	var lo = p.loco
	fear = maxf(0.0, fear - dt * 4.0)
	t -= dt
	var me: Vector3 = p.global_position
	var want := Vector3.ZERO
	var spd := 0.0
	match mode:
		"idle":
			if t <= 0.0:
				_pick_goal()
		"walk":
			var to := goal - me
			to.y = 0.0
			if to.length() < 0.7 or t <= 0.0:
				mode = "idle"
				t = p.rng.randf_range(1.5, 5.0)
			else:
				want = to.normalized()
				spd = _walk_spd
		"flee":
			var away := me - threat
			away.y = 0.0
			if away.length() < 0.01:
				away = -p.global_transform.basis.z
			want = away.normalized()
			spd = _run_spd
			if t <= 0.0:
				mode = "walk"
				goal = _clamp_arena(me + want * p.rng.randf_range(3.0, 6.0))
				t = 6.0
	# too weak / hurt to run: hurry instead
	if p.blood < 0.8 or maxf(float(lo.limp.l), float(lo.limp.r)) > 0.4:
		spd = minf(spd, 1.5)
	if want == Vector3.ZERO or spd <= 0.0:
		lo.v_des = Vector3.ZERO
		lo.yaw_des = null
		lo.run = 0.0
		return
	var d := _avoid(me, want)
	_steer = _steer.lerp(d, clampf(dt * 5.0, 0.0, 1.0))
	if _steer.length() < 0.05:
		_steer = d
	var dir := _steer.normalized()
	# slow down for sharp turns
	var fwd: Vector3 = -p.global_transform.basis.z
	var turn := clampf((1.0 - fwd.dot(dir)) * 0.5, 0.0, 1.0)
	spd *= lerpf(1.0, 0.45, turn)
	lo.v_des = dir * spd
	lo.yaw_des = atan2(-dir.x, -dir.z)
	lo.run = clampf((spd - 1.5) / 1.3, 0.0, 1.0)
	# stuck against something: pick somewhere else
	if lo.speed() < 0.15 and mode != "idle":
		_stuck_t += dt
		if _stuck_t > 2.5:
			_stuck_t = 0.0
			_pick_goal()
	else:
		_stuck_t = 0.0

func _pick_goal() -> void:
	var me: Vector3 = p.global_position
	for i in 8:
		var a: float = p.rng.randf() * TAU
		var r: float = p.rng.randf_range(3.0, 9.0)
		var g := _clamp_arena(me + Vector3(sin(a), 0.0, cos(a)) * r)
		if not _blocked(me, g):
			goal = g
			mode = "walk"
			t = r / _walk_spd * 2.0 + 3.0
			return
	mode = "idle"
	t = 1.0

func _clamp_arena(v: Vector3) -> Vector3:
	return Vector3(clampf(v.x, -ARENA, ARENA), v.y, clampf(v.z, -ARENA, ARENA))

func _space():
	if not p.is_inside_tree():
		return null
	return p.get_world_3d().direct_space_state

func _blocked(a: Vector3, b: Vector3) -> bool:
	var sp = _space()
	if sp == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(a + Vector3.UP * 0.5, b + Vector3.UP * 0.5, 1)
	return not sp.intersect_ray(q).is_empty()

## Bend the wanted direction around walls (fan of rays) and other people.
func _avoid(me: Vector3, want: Vector3) -> Vector3:
	var sp = _space()
	var d := want
	if sp != null:
		var best := want
		var best_score := -INF
		for deg in [0.0, 25.0, -25.0, 50.0, -50.0, 80.0, -80.0, 120.0, -120.0]:
			var c := want.rotated(Vector3.UP, deg_to_rad(deg))
			var q := PhysicsRayQueryParameters3D.create(me + Vector3.UP * 0.5, me + Vector3.UP * 0.5 + c * LOOK, 1)
			var hit: Dictionary = sp.intersect_ray(q)
			var free := LOOK
			if not hit.is_empty():
				free = (hit.position as Vector3).distance_to(me + Vector3.UP * 0.5)
			var score := free / LOOK * 2.0 + c.dot(want)
			if free >= LOOK and deg == 0.0:
				best = c
				best_score = INF
				break
			if score > best_score:
				best_score = score
				best = c
		d = best
	# keep a personal distance to the others
	var sep := Vector3.ZERO
	for o in p.get_tree().get_nodes_in_group("people"):
		if o == p or not is_instance_valid(o):
			continue
		var off: Vector3 = me - (o as Node3D).global_position
		off.y = 0.0
		var l := off.length()
		if l < 1.4 and l > 0.01:
			sep += off / l * (1.4 - l) / 1.4
	d = d + sep * 1.6
	d.y = 0.0
	return d.normalized() if d.length() > 0.01 else want
