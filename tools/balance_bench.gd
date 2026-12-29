extends Node3D
## Balance & locomotion bench.
##
##   godot --headless --path . --fixed-fps 60 res://tools/balance_bench.tscn [-- seed]
##
## Part 1 (push): every dummy gets a series of pushes of growing size from a
## random direction; it must recover small ones without a step, recover medium
## ones with steps, and only fall from big ones.
## Part 2 (walk): dummies walk, turn, run and stop.
## Measured every frame on every standing dummy:
##   * planted-foot slip (a foot on the ground must not move)
##   * leg IK error (ankle not reaching its target = over-stretched leg)
##   * foot penetration below the floor
##   * speed tracking while walking / running

const PERSON := preload("res://scripts/dummy/dummy.gd")

const N := 6
const PUSHES := [0.12, 0.3, 0.55, 0.85, 1.2, 1.7, 2.6]
const MAX_SLIP := 0.004        # m per frame for a planted foot
const MAX_IK_ERR := 0.03       # m
const MAX_PEN := 0.03          # m

var people: Array = []
var runs: Array = []
var t := 0.0
var stats := {"slip": 0.0, "slip_frames": 0, "ik": 0.0, "ik_frames": 0, "pen": 0.0,
	"push": {}, "walk_speed": [], "run_speed": [], "walk_fall": 0, "frames": 0}
var mode := "push"
var _prev_foot: Dictionary = {}

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	seed(int(args[0]) if args.size() > 0 else 1234)
	if args.size() > 1:
		mode = args[1]
	var body := StaticBody3D.new()
	add_child(body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 0.5, 200)
	col.shape = bs
	col.position.y = -0.25
	body.add_child(col)
	for i in N:
		var p = PERSON.new()
		add_child(p)
		p.position = Vector3((i - N * 0.5) * 6.0, 0, 0)
		p.rotation.y = randf() * TAU
		people.append(p)
		if args.has("--trace") and i == int(args[args.find("--trace") + 1]):
			p.loco.debug = true
		runs.append({"k": 0, "t0": 0.5, "phase": "wait", "steps0": 0, "fell": false, "hit_t": 0.0})
	for m in PUSHES:
		stats.push[m] = {"n": 0, "fell": 0, "steps": [], "settle": []}

func _physics_process(delta: float) -> void:
	t += delta
	stats.frames += 1
	if OS.get_cmdline_user_args().has("--trace") and stats.frames % 3 == 0 and t > float(OS.get_cmdline_user_args()[-2]) and t < float(OS.get_cmdline_user_args()[-1]):
		var q = people[int(OS.get_cmdline_user_args()[OS.get_cmdline_user_args().find("--trace") + 1])]
		print("t=%.2f st=%s gait=%s com=%s v=%s def=%.3f sw=%s/%s stum=%d steps=%d" % [t, q.state, q.loco.gait, q.loco.com, q.loco.com_v, q.loco.deficit,
			q.loco.feet.l.swing if q.loco.feet.has("l") else "-", q.loco.feet.r.swing if q.loco.feet.has("r") else "-", q.loco.stumble_steps, q.loco.steps_taken])
	for i in N:
		if mode == "push":
			_push_step(i)
		else:
			_walk_step(i)
	_measure()
	var done := true
	for r in runs:
		if r.phase != "done":
			done = false
	if done or t > 90.0:
		_report()

func _push_step(i: int) -> void:
	var p = people[i]
	var r: Dictionary = runs[i]
	match r.phase:
		"wait":
			if t > float(r.t0) and p.state == "idle" and not p.loco.any_swing():
				var m: float = PUSHES[r.k]
				var a := randf() * TAU
				p.loco.push(Vector3(sin(a), 0, cos(a)) * m)
				r.steps0 = p.loco.steps_taken
				r.hit_t = t
				r.phase = "watch"
		"watch":
			var m2: float = PUSHES[r.k]
			var st: Dictionary = stats.push[m2]
			if p.state == "down" or p.ragdoll:
				print("  fell: dummy %d push %.2f after %.2fs, %d steps" % [i, m2, t - float(r.hit_t), p.loco.steps_taken - int(r.steps0)])
				st.n += 1
				st.fell += 1
				r.phase = "recover"
			elif t - float(r.hit_t) > 0.4 and p.loco.speed() < 0.05 and not p.loco.any_swing() and p.loco.stumble_steps == 0:
				st.n += 1
				st.steps.append(p.loco.steps_taken - int(r.steps0))
				st.settle.append(t - float(r.hit_t))
				_next(r, i)
			elif t - float(r.hit_t) > 6.0:
				st.n += 1
				st.settle.append(6.0)
				_next(r, i)
		"recover":
			if p.state == "idle":
				_next(r, i)

func _next(r: Dictionary, _i: int) -> void:
	r.k += 1
	r.t0 = t + 0.6
	r.phase = "wait" if r.k < PUSHES.size() else "done"

func _walk_step(i: int) -> void:
	var p = people[i]
	var r: Dictionary = runs[i]
	var el := t - 0.5
	var heading := float(i) * 1.1
	if el < 0.0:
		return
	var v := Vector3.ZERO
	var yd = null
	if el < 5.0:
		v = Vector3(-sin(heading), 0, -cos(heading)) * 1.35
		yd = heading
		p.loco.run = 0.0
		if el > 2.5:
			stats.walk_speed.append(p.loco.speed())
	elif el < 7.0:
		heading += PI * 0.5
		v = Vector3(-sin(heading), 0, -cos(heading)) * 1.2
		yd = heading
	elif el < 11.0:
		heading += PI * 0.5
		v = Vector3(-sin(heading), 0, -cos(heading)) * 3.0
		yd = heading
		p.loco.run = 1.0
		if el > 8.5:
			stats.run_speed.append(p.loco.speed())
	elif el < 14.0:
		v = Vector3.ZERO
		p.loco.run = 0.0
	else:
		r.phase = "done"
	p.loco.v_des = v
	p.loco.yaw_des = yd
	if p.ragdoll and r.phase != "done":
		if not r.fell:
			stats.walk_fall += 1
		r.fell = true

func _measure() -> void:
	for p in people:
		if p.ragdoll or p.state not in ["idle", "stagger"]:
			_prev_foot.erase(p)
			continue
		if p.loco.feet.is_empty():
			continue
		var gt: Transform3D = p.global_transform
		var prev: Dictionary = _prev_foot.get(p, {})
		var cur := {}
		for s in ["l", "r"]:
			var fn: String = "foot_" + s
			if p.part_detached[fn]:
				continue
			var fb: RigidBody3D = p.parts[fn]
			var ank: Vector3 = fb.global_transform * (p.rig.piv[fn] - p.rig.pos[fn])
			var ft: Dictionary = p.anim.foot_targets.get(s, {})
			if not ft.is_empty():
				# measured against the target, plus any deliberate heel-up lift
				var err := ank.distance_to(gt * ((ft.p as Vector3) + Vector3(0, p.anim.heel_lift(s), 0)))
				stats.ik = maxf(stats.ik, err)
				if err > MAX_IK_ERR:
					stats.ik_frames += 1
					if stats.ik_frames < 5:
						print("  ik %.3f %s state=%s swing=%s t=%.2f drop=%.3f" % [err, s, p.state, p.loco.feet[s].swing, t, p.loco._drop])
			var planted: bool = not p.loco.feet[s].swing and p.loco.feet[s].land_t > 0.05
			cur[s] = [ank, planted]
			if prev.has(s) and planted and prev[s][1]:
				# the ball of the foot holds the floor: a heel coming up is not a slip
				var dv: Vector3 = ank - (prev[s][0] as Vector3)
				var sl: float = Vector2(dv.x, dv.z).length()
				if true:
					stats.slip = maxf(stats.slip, sl)
					if sl > MAX_SLIP:
						stats.slip_frames += 1
						if stats.slip_frames < 6:
							print("  slip %.3f %s state=%s land_t=%.2f t=%.2f" % [sl, s, p.state, p.loco.feet[s].land_t, t])
			# penetration: lowest corner of the foot box
			var lo: float = p.rig.lowest_y({fn: fb.global_transform})
			if -lo > MAX_PEN and -lo > stats.pen + 0.01:
				print("  pen %.3f %s state=%s swing=%s u=%.2f t=%.2f gait=%s" % [-lo, s, p.state, p.loco.feet[s].swing, p.loco.feet[s].u, t, p.loco.gait])
			stats.pen = maxf(stats.pen, -lo)
		_prev_foot[p] = cur

func _avg(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += float(v)
	return s / a.size()

func _report() -> void:
	set_physics_process(false)
	var ok := true
	print("=== balance bench (", mode, ") ===")
	if mode == "push":
		for m in PUSHES:
			var st: Dictionary = stats.push[m]
			print("push %.2f m/s: n=%d fell=%d steps avg %.1f max %d settle %.2fs" % [m, st.n, st.fell, _avg(st.steps),
				0 if st.steps.is_empty() else st.steps.max(), _avg(st.settle)])
		if stats.push[PUSHES[0]].fell > 0 or stats.push[PUSHES[1]].fell > 0 or stats.push[PUSHES[2]].fell > 0:
			print("FAIL: fell from a small push")
			ok = false
		if _avg(stats.push[PUSHES[0]].steps) > 0.5:
			print("FAIL: stepped for a tiny push")
			ok = false
	else:
		print("walk speed %.2f (want 1.35)  run speed %.2f (want 3.0)  falls %d" % [_avg(stats.walk_speed), _avg(stats.run_speed), stats.walk_fall])
		if absf(_avg(stats.walk_speed) - 1.35) > 0.25 or absf(_avg(stats.run_speed) - 3.0) > 0.5 or stats.walk_fall > 0:
			ok = false
			print("FAIL: gait")
	print("planted slip max %.4f m (frames > %.3f: %d)" % [stats.slip, MAX_SLIP, stats.slip_frames])
	print("leg IK error max %.3f m (frames > %.2f: %d of %d)" % [stats.ik, MAX_IK_ERR, stats.ik_frames, stats.frames * N * 2])
	print("foot penetration max %.3f m" % stats.pen)
	if stats.slip_frames > 0 or stats.pen > MAX_PEN or stats.ik_frames > stats.frames * N * 2 * 0.01:
		ok = false
	print("RESULT: ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)
