extends Node3D
## Reaction quality audit: measures how good each of the 540 reaction plans
## actually is, instead of only checking that 540 exist.
##
##   godot --headless --path . res://tools/reaction_audit.tscn
##
## For every plan it samples the tracks at 60 Hz, converts each key to a joint
## rotation exactly the way body_animator.gd does, and measures:
##
##   anatomy   degrees a joint is asked to rotate past its anatomical range
##             (body_joints.gd RANGES / HINGES / CONES)
##   snap      worst single-frame change of any joint (deg/frame); a plan that
##             jumps is one that will tear instead of move
##   rest      how far the body still is from rest at the end of the plan
##   latency   when the struck part peaks vs. when the torso peaks
##   peak      total rotation amplitude (used to check intensity scaling)
##
## Then it drives the real BodyAnimator to test interruption: a second hit
## that lands while a reaction is playing. It reports the worst per-frame
## joint jump at the moment of the second hit against the largest jump the
## plan makes on its own. A ratio near 1 means the blend is clean; a large
## ratio means the body visibly snaps when it is hit twice.
##
## Prints a report and exits 1 if any hard gate fails.

const PERSON := preload("res://scripts/person.gd")
const Animator := preload("res://scripts/body_animator.gd")
const Reactions := preload("res://scripts/dummy_reactions.gd")
const Joints := preload("res://scripts/body_joints.gd")
const Rig := preload("res://scripts/body_rig.gd")

const DT := 1.0 / 60.0
const ANATOMY_LIMIT := 8.0      # deg past range a plan may ask for (soft clamp absorbs less)
const SNAP_LIMIT := 30.0        # deg/frame
const REST_LIMIT := 2.0         # deg left at the end
const INTERRUPT_LIMIT := 3.0    # x the plan's own largest per-frame step

var defs := {}

func _ready() -> void:
	var person = PERSON.new()
	person.configure(1234, 1.0, 1.0, "normal")
	add_child(person)
	defs = person.part_defs
	if defs.is_empty():
		print("REACTION_AUDIT ERROR: no part definitions")
		_finish(1)
		return
	var code := _audit_plans()
	code = _audit_interruption() or code
	person.queue_free()
	_finish(code)

# ------------------------------------------------------------------ helpers

## The joint rotation a plan actually asks for, mirroring body_animator.gd
## _track_layer (pelvis drives the root, forearms only bend on X).
func _joint_deg(part: String, deg: Vector3) -> Vector3:
	if part.begins_with("forearm"):
		return Vector3(deg.x, 0.0, 0.0)
	return deg

func _angle_between(a: Quaternion, b: Quaternion) -> float:
	var d := absf(a.normalized().dot(b.normalized()))
	return rad_to_deg(2.0 * acos(clampf(d, -1.0, 1.0)))

## max |rotation| of one track sample, in degrees
func _mag(v: Vector3) -> float:
	return maxf(absf(v.x), maxf(absf(v.y), absf(v.z)))

# ------------------------------------------------------------------ plans

func _audit_plans() -> int:
	var total := 0
	var anatomical: Array = []      # [id, part, deg]
	var snaps: Array = []           # [id, deg]
	var rests: Array = []           # [id, deg]
	var peaks := {}                 # "part:dir:style" -> {intensity: peak amplitude}
	var impulses := {}              # "part:dir:style" -> {intensity: peak deg/s}
	var by_id := {}
	for part in Reactions.PARTS:
		for intensity in Reactions.INTENSITIES:
			for direction in Reactions.DIRECTIONS:
				for style in Reactions.STYLES:
					var plan: Dictionary = Reactions.build_plan(part, intensity, direction, style)
					if plan.is_empty():
						continue
					total += 1
					var id: String = plan.id
					var dur: float = float(plan.duration)
					var tracks: Dictionary = plan.tracks
					var step := int(ceil(dur / DT))
					# per part: previous quaternion, peak magnitude, time of peak
					var prev := {}
					var peak := {}
					var peak_t := {}
					var worst_anat := 0.0
					var worst_anat_part := ""
					var worst_snap := 0.0
					for i in range(step + 1):
						var t := minf(float(i) * DT, dur)
						for n in tracks:
							var deg: Vector3 = Reactions.sample_tracks(tracks, t, n)
							var eff := _joint_deg(n, deg)
							var q := Rig.qdeg(eff)
							if prev.has(n):
								worst_snap = maxf(worst_snap, _angle_between(prev[n], q) / DT * DT)
							prev[n] = q
							var m := _mag(deg)
							if m > float(peak.get(n, 0.0)):
								peak[n] = m
								peak_t[n] = t
							# joints only: the pelvis rotation is the root, it has no parent joint
							if n != "pelvis":
								var over := Joints.overshoot(n, q)
								if over > worst_anat:
									worst_anat = over
									worst_anat_part = n
					# rest at the end
					var rest := 0.0
					for n in tracks:
						rest = maxf(rest, _mag(Reactions.sample_tracks(tracks, dur, n)))
					var body_peak := 0.0
					for n in peak:
						body_peak = maxf(body_peak, float(peak[n]))
					var key := "%s:%s:%s" % [part, direction, style]
					if not peaks.has(key):
						peaks[key] = {}
					peaks[key][intensity] = body_peak
					if not impulses.has(key):
						impulses[key] = {}
					impulses[key][intensity] = _impulse(plan)
					by_id[id] = {
						"anat": worst_anat, "anat_part": worst_anat_part, "snap": worst_snap,
						"rest": rest, "peak": body_peak, "impulse": _impulse(plan),
						"struck_t": float(peak_t.get(part, -1.0)), "torso_t": float(peak_t.get("torso", -1.0)),
						"procedural": bool(plan.get("procedural", false)),
					}
					if worst_anat > ANATOMY_LIMIT:
						anatomical.append([id, worst_anat_part, worst_anat])
					if worst_snap > SNAP_LIMIT:
						snaps.append([id, "snap", worst_snap])
					if rest > REST_LIMIT:
						rests.append([id, "rest", rest])

	print("REACTION_AUDIT plans=%d" % total)
	_report_list("anatomy", "deg past joint range", anatomical, ANATOMY_LIMIT)
	_report_list("snap", "deg in one frame", snaps, SNAP_LIMIT)
	_report_list("rest", "deg left at the end", rests, REST_LIMIT)

	# intensity scaling: light must be gentler than medium, medium than heavy
	var bad_scale := 0
	for key in peaks:
		var p: Dictionary = peaks[key]
		var a: float = float(p.get("light", 0.0))
		var b: float = float(p.get("medium", 0.0))
		var c: float = float(p.get("heavy", 0.0))
		if not (a < b + 0.5 and b < c + 0.5):
			bad_scale += 1
			print("  intensity %-40s light=%.1f medium=%.1f heavy=%.1f" % [key, a, b, c])
	print("REACTION_AUDIT intensity_scale_violations=%d/%d" % [bad_scale, peaks.size()])

	# the impact impulse is what damage should scale: a harder hit moves the
	# body faster in the first frames, whatever posture the reaction settles in
	var bad_impulse := 0
	for key in impulses:
		var p: Dictionary = impulses[key]
		var a: float = float(p.get("light", 0.0))
		var b: float = float(p.get("medium", 0.0))
		var c: float = float(p.get("heavy", 0.0))
		var d: float = float(p.get("critical", 0.0))
		if not (a <= b + 1.0 and b <= c + 1.0 and c <= d + 1.0):
			bad_impulse += 1
			print("  impulse %-40s light=%.0f medium=%.0f heavy=%.0f critical=%.0f" % [key, a, b, c, d])
	print("REACTION_AUDIT impulse_scale_violations=%d/%d" % [bad_impulse, impulses.size()])

	# direction and style differentiation: compare the actual signed motion,
	# not just its size (a mirrored animation has the same peak and is still
	# a different animation)
	var same_dir := 0
	var same_style := 0
	var groups := 0
	for part in Reactions.PARTS:
		for intensity in Reactions.INTENSITIES:
			var tf := _trajectory(part, intensity, "front", "flinch")
			var tb := _trajectory(part, intensity, "back", "flinch")
			var ts := _trajectory(part, intensity, "side", "flinch")
			var tg := _trajectory(part, intensity, "front", "guard")
			var tr := _trajectory(part, intensity, "front", "recover")
			if tf.is_empty():
				continue
			groups += 1
			var dmin := minf(_traj_diff(tf, tb), minf(_traj_diff(tf, ts), _traj_diff(tb, ts)))
			if dmin < 0.15:
				same_dir += 1
			var smin := minf(_traj_diff(tf, tg), minf(_traj_diff(tf, tr), _traj_diff(tg, tr)))
			if smin < 0.15:
				same_style += 1
	print("REACTION_AUDIT indistinguishable_direction=%d/%d indistinguishable_style=%d/%d" % [same_dir, groups, same_style, groups])

	# struck part must move before the torso finish, not after it
	var late := 0
	var early := 0
	for id in by_id:
		var r: Dictionary = by_id[id]
		var st: float = float(r.struck_t)
		var tt: float = float(r.torso_t)
		if st < 0.0 or tt < 0.0:
			continue
		early += 1
		if st > tt + 0.02:
			late += 1
			if late <= 6:
				print("  late %-40s struck=%.2f torso=%.2f" % [id, st, tt])
	print("REACTION_AUDIT struck_part_late=%d/%d" % [late, early])

	# procedural vs designed
	var proc := 0
	var proc_anat := 0
	var des := 0
	var des_anat := 0
	for id in by_id:
		var r: Dictionary = by_id[id]
		if bool(r.procedural):
			proc += 1
			if float(r.anat) > ANATOMY_LIMIT:
				proc_anat += 1
		else:
			des += 1
			if float(r.anat) > ANATOMY_LIMIT:
				des_anat += 1
	for id in by_id:
		var r: Dictionary = by_id[id]
		if not bool(r.procedural) and float(r.anat) > ANATOMY_LIMIT:
			print("  designed_past_range %-40s %-12s %.1f" % [id, str(r.anat_part), float(r.anat)])
	print("REACTION_AUDIT procedural=%d of which past_range=%d; designed=%d of which past_range=%d" % [proc, proc_anat, des, des_anat])

	var fails := 0
	fails += anatomical.size()
	fails += snaps.size()
	fails += rests.size()
	if bad_scale > 0:
		fails += 1
	print("REACTION_AUDIT_PLAN_GATE %s (%d failing plans)" % ["PASS" if fails == 0 else "FAIL", fails])
	return 0 if fails == 0 else 1

## Peak angular speed (deg/s) of any joint in the first 250 ms of a plan.
func _impulse(plan: Dictionary) -> float:
	var best := 0.0
	var prev := {}
	var dur: float = float(plan.duration)
	var t := 0.0
	while t <= minf(0.25, dur):
		for n in plan.tracks:
			var deg: Vector3 = Reactions.sample_tracks(plan.tracks, t, n)
			if prev.has(n):
				best = maxf(best, ((deg as Vector3) - (prev[n] as Vector3)).length() / DT)
			prev[n] = deg
		t += DT
	return best

## Joint rotations of a plan sampled over its duration, for comparing plans.
func _trajectory(part: String, intensity: String, direction: String, style: String) -> Dictionary:
	var plan: Dictionary = Reactions.build_plan(part, intensity, direction, style)
	if plan.is_empty():
		return {}
	var out := {}
	var dur: float = float(plan.duration)
	var n := 10
	for i in range(n + 1):
		var t := dur * float(i) / float(n)
		var row := {}
		for k in plan.tracks:
			row[k] = Reactions.sample_tracks(plan.tracks, t, k)
		out[i] = row
	return out

## Largest difference between two trajectories over every part and time, as a
## fraction of how far either one moves. Comparing raw degrees would call two
## small reactions identical simply because neither moves much, which mixes up
## "this is the same motion" with "this motion is subtle".
func _traj_diff(a: Dictionary, b: Dictionary) -> float:
	var worst := 0.0
	var peak := 2.0
	for i in a:
		if not a[i] is Dictionary:
			continue
		for k in a[i]:
			peak = maxf(peak, (a[i][k] as Vector3).length())
	for i in b:
		if not b[i] is Dictionary:
			continue
		for k in b[i]:
			peak = maxf(peak, (b[i][k] as Vector3).length())
	for i in a:
		if not b.has(i):
			continue
		var ra: Dictionary = a[i]
		var rb: Dictionary = b[i]
		var keys := {}
		for k in ra:
			keys[k] = true
		for k in rb:
			keys[k] = true
		for k in keys:
			var va: Vector3 = ra.get(k, Vector3.ZERO)
			var vb: Vector3 = rb.get(k, Vector3.ZERO)
			worst = maxf(worst, (va - vb).length())
	return worst / peak

func _report_list(label: String, unit: String, rows: Array, limit: float) -> void:
	rows.sort_custom(func(a, b): return float(a[2]) > float(b[2]))
	print("REACTION_AUDIT %s=%d (limit %.0f %s)" % [label, rows.size(), limit, unit])
	for i in mini(rows.size(), 8):
		print("  %-44s %-12s %.1f" % [rows[i][0], str(rows[i][1]), float(rows[i][2])])

# ------------------------------------------------------------------ interruption

## A second hit that lands while a reaction is playing must blend, not snap.
func _audit_interruption() -> int:
	var pairs := [
		["torso:medium:front:flinch", "head:light:back:flinch", 12],
		["upperarm_l:light:front:flinch", "torso:heavy:back:flinch", 8],
		["thigh_l:medium:front:flinch", "pelvis:medium:side:recover", 10],
		["head:light:front:flinch", "torso:medium:front:flinch", 6],
		["shin_r:heavy:side:guard", "upperarm_r:heavy:side:guard", 14],
	]
	var worst_ratio := 0.0
	var worst_name := ""
	for pair in pairs:
		var anim = Animator.new(defs)
		var a: Dictionary = Reactions.build_designed(pair[0])
		var b: Dictionary = Reactions.build_designed(pair[1])
		if a.is_empty() or b.is_empty():
			continue
		var part_a: String = String(a.part)
		var part_b: String = String(b.part)
		anim.hit(part_a, _hit_point(part_a), Vector3(0, 0, -1), 20.0, a)
		var prev: Dictionary = {}
		var own := 0.0
		var before := {}
		for i in int(pair[2]):
			var xf: Dictionary = anim.update(DT)
			var q := _pose_of(anim)
			if not prev.is_empty():
				own = maxf(own, _pose_delta(prev, q))
			prev = q
		before = prev
		# the second hit
		anim.hit(part_b, _hit_point(part_b), Vector3(0, 0, -1), 20.0, b)
		anim.update(DT)
		var jump := _pose_delta(before, _pose_of(anim))
		var ratio := jump / maxf(own, 0.5)
		if ratio > worst_ratio:
			worst_ratio = ratio
			worst_name = "%s + %s" % [pair[0], pair[1]]
		print("REACTION_AUDIT interrupt %-62s jump=%5.2f own=%5.2f ratio=%4.1f" % ["%s + %s" % [pair[0], pair[1]], jump, own, ratio])
	print("REACTION_AUDIT_INTERRUPT worst_ratio=%.2f (limit %.1f) at %s" % [worst_ratio, INTERRUPT_LIMIT, worst_name])
	var ok := worst_ratio <= INTERRUPT_LIMIT
	print("REACTION_AUDIT_INTERRUPT_GATE %s" % ["PASS" if ok else "FAIL"])
	return 0 if ok else 1

func _finish(code: int) -> void:
	get_tree().quit(code)

func _hit_point(part: String) -> Vector3:
	var d: Dictionary = defs.get(part, {})
	if d.is_empty():
		return Vector3(0.0, 1.4, -0.1)
	return (d.pos as Vector3) + Vector3(0.0, 0.0, -0.06)

func _pose_of(anim) -> Dictionary:
	# copy: the animator reuses its pose dictionary between ticks
	var out := {"root": anim.pose.root, "q": {}}
	for n in anim.pose.q:
		out.q[n] = anim.pose.q[n]
	return out

func _pose_delta(a: Dictionary, b: Dictionary) -> float:
	var worst := 0.0
	var qa: Dictionary = a.q
	var qb: Dictionary = b.q
	for n in qb:
		if not qa.has(n):
			continue
		worst = maxf(worst, _angle_between(qa[n], qb[n]))
	worst = maxf(worst, _angle_between(a.root, b.root))
	return worst
