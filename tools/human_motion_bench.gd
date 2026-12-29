extends Node3D
## Human motion bench: many dummies, many random knockdowns, get-ups and deaths.
##
##   godot --headless --path . --fixed-fps 60 res://tools/human_motion_bench.tscn [-- seed]
##
## Per dummy it runs:  leg knockdown -> get up -> torso-burst knockdown -> get up
## -> second leg knockdown (checks the joints survive re-rooting) -> get up -> kill.
## Hit directions and sides are random. It measures, every physics frame while
## a body is physical:
##   * joint separation (pivot seen from the child vs. from the parent)
##   * NaN / exploding parts
##   * joint-limit overshoot (degrees beyond the anatomical range)
##   * time from the knockdown hit until the torso is on the floor
##   * horizontal travel of the torso during the fall (no sliding / launching)
##   * get-up success (back to idle, standing, torso high) and its duration
##   * floor penetration while animated (get-up keys)
##   * physics time per dummy
## Prints a report and exits with code 1 if any hard limit is broken.

const PERSON := preload("res://scripts/dummy/dummy.gd")
const Joints := preload("res://scripts/dummy/joints.gd")

const N := 8
const SPACING := 3.5
const ROUND_LIMIT := 14.0         # seconds a round may take before it counts as stuck

# hard limits
# joints are solved iteratively, so a hard impact can stretch one for a frame
const MAX_GAP := 0.15             # m, worst single frame
const MAX_GAP_FRAMES := 3         # frames (all dummies) with a joint gap > 5 cm
const MAX_LIMIT_OVER := 90.0      # deg, worst single frame
# the swing/twist split used here differs from Jolt's internal one by up to
# ~20 deg at extreme swings (checked against held limits), so only clearly
# broken frames count
const OVER_NOISE := 25.0          # deg
const MAX_OVER_RATE := 0.002      # share of ragdoll joint-frames > OVER_NOISE past range
const MAX_FALL_TRAVEL := 1.6      # m
const MAX_FALL_TIME := 2.5        # s until the torso is low (a slow buckle onto a knee first)
const MAX_PENETRATION := 0.06     # m below the floor while animated

var people: Array = []
var runs: Array = []
var t := 0.0
var phys_us := 0.0
var phys_frames := 0
var eng_ms := 0.0
var over_frames := {}
var over_rounds := {}
var joint_frames := 0
var gap_frames := 0

var stats := {
	"max_gap": 0.0, "nan": 0, "max_over": 0.0, "over_joint": "",
	"falls": [], "fall_travel": [], "getups": [], "getup_fail": 0,
	"penetration": 0.0, "deaths": 0, "death_travel": [], "prone": 0, "supine": 0,
}

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	seed(int(args[0]) if args.size() > 0 else 1234)
	var body := StaticBody3D.new()
	add_child(body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(80, 0.5, 80)
	col.shape = bs
	col.position.y = -0.25
	body.add_child(col)
	for i in N:
		var p = PERSON.new()
		# random body sizes (the motion must hold for all of them); bleeding
		# off: this bench measures falls and get-ups, not blood loss
		p.configure(randi(), -1.0, -1.0, "normal")
		p.bleed_mult = 0.0
		p.floor_acts = false
		p.traits.kneel = 0.0     # knee catches have their own smoke check
		add_child(p)
		p.position = Vector3((i - N * 0.5) * SPACING, 0, 0)
		p.rotation.y = randf() * TAU
		people.append(p)
		runs.append({"round": 0, "phase": "wait", "t0": 0.0, "hit_t": -1.0, "start": Vector3.ZERO,
			"floor_t": -1.0, "was_down": false, "plan": [], "pi": 0, "getup_t0": -1.0, "side": "l"})

func _rand_dir() -> Vector3:
	var a := randf() * TAU
	return Vector3(sin(a), randf_range(-0.15, 0.05), cos(a)).normalized()

func _plan_for(round_i: int, r: Dictionary) -> Array:
	var d := _rand_dir()
	var s := "l" if randf() < 0.5 else "r"
	if round_i == 0:
		r.side = s
	elif round_i == 2:
		s = "r" if r.side == "l" else "l"   # the other leg (a shin shot twice is lost)
	match round_i:
		0, 2:
			return [[0.0, "thigh_" + s, 30.0, d], [0.13, "shin_" + s, 30.0, d]]
		1:
			return [[0.0, "torso", 30.0, d], [0.1, "torso", 30.0, d], [0.2, "torso", 30.0, d]]
		_:
			if randf() < 0.5:
				return [[0.0, "head", 40.0, d]]
			var out := []
			for k in 6:
				out.append([k * 0.07, "torso", 30.0, d])
			return out

func _torso(p) -> Vector3:
	return p.parts["torso"].global_position

func _physics_process(delta: float) -> void:
	t += delta
	var t_start := Time.get_ticks_usec()
	for i in N:
		_step(i, delta)
	_measure()
	phys_us += Time.get_ticks_usec() - t_start
	eng_ms += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	phys_frames += 1
	var all_done := true
	for r in runs:
		if r.phase != "done":
			all_done = false
	if all_done or t > 120.0:
		_report()

func _step(i: int, _delta: float) -> void:
	var p = people[i]
	var r: Dictionary = runs[i]
	match r.phase:
		"wait":
			if t - float(r.t0) > 1.0 + i * 0.1:
				r.plan = _plan_for(r.round, r)
				r.pi = 0
				r.hit_t = t
				r.start = _torso(p)
				r.floor_t = -1.0
				r.was_down = false
				r.getup_t0 = -1.0
				r.phase = "hitting"
		"hitting":
			while int(r.pi) < r.plan.size() and t - float(r.hit_t) >= float(r.plan[r.pi][0]):
				var h: Array = r.plan[r.pi]
				if p.parts.has(h[1]) and not p.part_detached[h[1]]:
					var d: Vector3 = h[3]
					p.take_hit(h[1], p.parts[h[1]].global_position - d * 0.1, d, float(h[2]))
				r.pi = int(r.pi) + 1
			if int(r.pi) >= r.plan.size():
				r.phase = "watch"
		"watch":
			var tp := _torso(p)
			# on the floor: chest down, or the hips down (landed on the knees /
			# hands / sitting -- also a finished fall)
			var hips_y: float = p.parts["pelvis"].global_position.y
			if r.floor_t < 0.0 and (tp.y < 0.45 or (hips_y < 0.4 * float(p.height) and p.state != "idle")):
				r.floor_t = t - float(r.hit_t)
				var travel := Vector2(tp.x - r.start.x, tp.z - r.start.z).length()
				if p.state == "dead":
					stats.death_travel.append(travel)
				else:
					stats.falls.append(r.floor_t)
					if r.floor_t > 2.0:
						print("SLOW FALL dummy %d round %d %.2f s h=%.2f b=%.2f pers=%s kind=%s" % [i, r.round, r.floor_t, p.height, p.build, p.personality, p._floor_kind])
					stats.fall_travel.append(travel)
			if p.state in ["down", "getup"]:
				r.was_down = true
			if p.state == "getup" and r.getup_t0 < 0.0:
				r.getup_t0 = t
				# which way did it land? (the person decides; read the torso front)
				var fwd: Vector3 = -p.parts["torso"].global_transform.basis.z
				if fwd.y < 0.0:
					stats.prone += 1
				else:
					stats.supine += 1
			if p.state == "dead":
				if t - float(r.hit_t) > 4.0:
					stats.deaths += 1
					r.phase = "done"
				return
			if r.was_down and p.state == "idle" and t - float(r.hit_t) > 1.0:
				var ok := _torso(p).y > 1.15 * float(p.height)
				if ok and r.getup_t0 > 0.0:
					stats.getups.append(t - float(r.getup_t0))
				else:
					stats.getup_fail += 1
				_next_round(r)
			elif not r.was_down and p.state == "idle" and t - float(r.hit_t) > 3.0:
				# no knockdown happened (e.g. a hit was absorbed) -- still fine, move on
				_next_round(r)
			elif t - float(r.hit_t) > ROUND_LIMIT:
				stats.getup_fail += 1
				print("STUCK dummy %d round %d state %s kind %s torso %s" % [i, r.round, p.state, p._floor_kind, _torso(p)])
				_next_round(r)

func _next_round(r: Dictionary) -> void:
	r.round = int(r.round) + 1
	r.t0 = t
	r.phase = "wait"

func _measure() -> void:
	for p in people:
		for n in p.parts:
			var b: RigidBody3D = p.parts[n]
			var o := b.global_position
			if is_nan(o.x) or is_nan(o.y) or is_nan(o.z) or o.length() > 500.0:
				stats.nan += 1
				continue
			if p.state == "getup" and p.getup.time > 0.1 and not p.part_detached[n]:
				var pen := -_lowest(b, p.part_defs[n].size)
				if pen > stats.penetration:
					stats.penetration = pen
					stats["pen_where"] = "%s t_getup=%.2f" % [n, p.getup.time]
			if n == "pelvis" or p.part_detached[n]:
				continue
			var par: String = p.part_defs[n].parent
			if not p.parts.has(par) or p.part_detached[par]:
				continue
			var pb: RigidBody3D = p.parts[par]
			var piv: Vector3 = p.part_defs[n].pivot
			var from_child := b.global_transform * (piv - (p.part_defs[n].pos as Vector3))
			var from_parent := pb.global_transform * (piv - (p.part_defs[par].pos as Vector3))
			var gap := from_child.distance_to(from_parent)
			if gap > 0.05:
				gap_frames += 1
			if gap > 0.05 and not p.has_meta("gap_logged"):
				p.set_meta("gap_logged", true)
				print("GAP %.3f %s state=%s round=%d t=%.2f rel=%s prev=%s v=%.2f w=%.1f" % [gap, n, p.state, runs[people.find(p)].round, t, Joints.measure(pb.global_transform.basis, b.global_transform.basis).snapped(Vector3.ONE * 0.1), p.get_meta("prev_" + n, Vector3.ZERO), b.linear_velocity.length(), b.angular_velocity.length()])
			p.set_meta("prev_" + n, Joints.measure(pb.global_transform.basis, b.global_transform.basis).snapped(Vector3.ONE * 0.1))
			if gap > stats.max_gap:
				stats.max_gap = gap
				stats["gap_where"] = "%s state=%s ragdoll=%s frozen=%s" % [n, p.state, p.ragdoll, b.freeze]
			if p.ragdoll and p.state != "getup":
				var e: Vector3 = Joints.measure(pb.global_transform.basis, b.global_transform.basis)
				joint_frames += 1
				var over := _overshoot(n, pb.global_transform.basis, b.global_transform.basis)
				if over > OVER_NOISE:
					over_frames[n] = int(over_frames.get(n, 0)) + 1
					var rk := "round%d_%s" % [runs[people.find(p)].round, p.state]
					over_rounds[rk] = int(over_rounds.get(rk, 0)) + 1
				if over > stats.max_over:
					stats.max_over = over
					stats.over_joint = "%s e=%s state=%s" % [n, e.snapped(Vector3.ONE * 0.1), p.state]

## Degrees beyond the joint's anatomical range (shared with the ligaments).
func _overshoot(n: String, pbas: Basis, cbas: Basis) -> float:
	var rel := (pbas.orthonormalized().inverse() * cbas.orthonormalized()).get_rotation_quaternion()
	return Joints.overshoot(n, rel)

func _lowest(b: RigidBody3D, size: Vector3) -> float:
	var lo := INF
	var h := size * 0.5 * Vector3(0.82, 0.92, 0.82)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				lo = minf(lo, (b.global_transform * Vector3(h.x * sx, h.y * sy, h.z * sz)).y)
	return lo

func _stat(a: Array) -> String:
	if a.is_empty():
		return "n=0"
	var s := 0.0
	var mx := -INF
	for v in a:
		s += v
		mx = maxf(mx, v)
	return "n=%d mean=%.2f max=%.2f" % [a.size(), s / a.size(), mx]

func _maxv(a: Array) -> float:
	var mx := 0.0
	for v in a:
		mx = maxf(mx, v)
	return mx

func _report() -> void:
	set_physics_process(false)
	var fails := []
	print("=== human motion bench (%d dummies, %.1f s simulated) ===" % [N, t])
	print("joint gap max        %.4f m  %s" % [stats.max_gap, stats.get("gap_where", "")])
	print("NaN / exploded       %d" % stats.nan)
	var over_total := 0
	for k in over_frames:
		over_total += int(over_frames[k])
	var over_rate := float(over_total) / maxf(1.0, float(joint_frames))
	print("over by round        %s" % [over_rounds])
	print("frames >5cm gap      %d" % gap_frames)
	print("frames >25deg over   %d of %d (%.3f%%) %s" % [over_total, joint_frames, over_rate * 100.0, over_frames])
	print("joint-limit overshoot %.1f deg (%s)" % [stats.max_over, stats.over_joint])
	print("time to floor        " + _stat(stats.falls))
	print("fall travel          " + _stat(stats.fall_travel))
	print("death travel         " + _stat(stats.death_travel))
	print("get-up duration      " + _stat(stats.getups) + "  (prone %d, supine %d)" % [stats.prone, stats.supine])
	print("get-up failures      %d" % stats.getup_fail)
	print("get-up penetration   %.3f m  %s" % [stats.penetration, stats.get("pen_where", "")])
	print("deaths               %d / %d" % [stats.deaths, N])
	print("bench physics time   %.3f ms per dummy per frame (incl. measuring)" % (phys_us / maxf(phys_frames, 1) / 1000.0 / N))
	print("engine physics time  %.3f ms per frame avg for %d dummies (%.3f ms each)" % [eng_ms / maxf(phys_frames, 1), N, eng_ms / maxf(phys_frames, 1) / N])
	if stats.max_gap > MAX_GAP or gap_frames > MAX_GAP_FRAMES: fails.append("joint gap")
	if stats.nan > 0: fails.append("NaN")
	if stats.max_over > MAX_LIMIT_OVER or over_rate > MAX_OVER_RATE: fails.append("joint limits")
	if _maxv(stats.fall_travel) > MAX_FALL_TRAVEL: fails.append("fall travel")
	if _maxv(stats.falls) > MAX_FALL_TIME: fails.append("fall time")
	if stats.getup_fail > 0: fails.append("get-up")
	if stats.penetration > MAX_PENETRATION: fails.append("penetration")
	if stats.deaths < N: fails.append("deaths")
	if stats.getups.size() < N * 2: fails.append("too few get-ups")
	print("RESULT: " + ("PASS" if fails.is_empty() else "FAIL " + str(fails)))
	get_tree().quit(0 if fails.is_empty() else 1)
