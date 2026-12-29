extends RefCounted
## Standing / kinematic animation for the dummy.
##
## Produces a full-body pose every physics tick from layered motion:
##   1. a relaxed human stance (soft knees, slightly bent elbows, toes out)
##   2. breathing, postural sway and slow idle weight shifts
##   3. attention: head and chest turn toward the shooter after being hit
##   4. hit reactions: designed / procedural flinch tracks (DummyReactions)
##   5. impact springs: the struck chain is jolted by the bullet and settles
##      with damped oscillation, children whip behind their parent
##   6. injury holds: the free hand presses on the wound, the body guards it,
##      leg wounds make the dummy shift its weight off the leg and limp
##   7. leg IK keeps both feet planted on the floor through all of the above
## Everything is expressed in person space (the dummy's own frame).

const Rig := preload("res://scripts/dummy/rig.gd")
const Reactions := preload("res://scripts/dummy/reactions.gd")
const Joints := preload("res://scripts/dummy/joints.gd")

const SPRING_W := {"pelvis": 6.0, "torso": 7.0, "head": 9.0, "upperarm": 6.0, "forearm": 7.5, "hand": 9.5}
const SPRING_ZETA := 0.55
const SPRING_PEAK_GAIN := 0.52      # peak/(v0/w) of an impulse response with zeta 0.55
const SPRING_MAX_DEG := 30.0
# peak jolt in degrees of the struck joint for a 30-damage bullet
const JOLT_DEG := {"head": 14.5, "torso": 7.5, "pelvis": 4.5, "upperarm": 16.5, "forearm": 18.5, "hand": 24.0}
const ROOT_W := 5.0
const ROOT_ZETA := 0.62
const ROOT_MAX := 0.07

var rig
var t := 0.0
var _phase := Vector4.ZERO
var stance: Dictionary
var pose: Dictionary            # last full pose (person space)
var xf: Dictionary = {}         # last part transforms (person space)

# hit tracks
var _plan: Dictionary = {}
var _plan_t := 0.0
var _plan_w := 1.0
# A new hit used to replace the running reaction outright, so the body jumped
# to a different pose in a single frame. Keep the last pose the running plan
# contributed and fade it out over PLAN_FADE while the new plan fades in.
const PLAN_FADE := 0.16
var _last_add: Dictionary = {}
var _last_w := 0.0
var _fade_add: Dictionary = {}
var _fade_w := 0.0
var _fade_t := 0.0
# impact springs: part -> [theta Vector3 (parent-local rotvec), omega Vector3]
var _spring: Dictionary = {}
var _root_x := Vector3.ZERO
var _root_v := Vector3.ZERO
# attention
var look_target = null          # person-space point or null
var _attn := 0.0
var _attn_hold := 0.0
var _look_yaw := 0.0
var _look_pitch := 0.0
# idle weight shift
var _shift := 0.0
var _shift_target := 0.0
var _shift_timer := 4.0
# idle gaze: the head drifts between small saccade targets instead of staring
var _gaze_t := 0.0
var _gaze_yaw := 0.0
var _gaze_pitch := 0.0
var _gaze_ty := 0.0
var _gaze_tp := 0.0
# injuries: kind -> {sev, remaining, w, part, local, normal}
var injuries: Dictionary = {}
var _clutch_w: Dictionary = {"arm_l": 0.0, "arm_r": 0.0}
var _clutch_kind: Dictionary = {"arm_l": "", "arm_r": ""}
var missing: Dictionary = {}    # detached parts (not animated)
var foot_targets: Dictionary = {}  # s -> {p, b, swing, u}: person-space ankle targets (locomotion)
var loco_layer: Dictionary = {}    # additive whole-body layer from the locomotion (degrees)
var _heel_lift := {}                # s -> m the ankle is raised over a flexed-out foot
var _dt := 0.016
var walking := false               # the locomotion is in a gait

func _init(part_defs: Dictionary) -> void:
	rig = Rig.new(part_defs)
	_phase = Vector4(randf() * TAU, randf() * TAU, randf() * TAU, randf() * TAU)
	stance = Rig.from_deg({
		"root_pos": Vector3(0.0, -0.012, 0.0),
		"torso": Vector3(1.2, 0.0, 0.0),
		"head": Vector3(-2.5, 0.0, 0.0),
		"upperarm_l": Vector3(3.0, 0.0, 3.5), "upperarm_r": Vector3(3.0, 0.0, -3.5),
		"forearm_l": Vector3(9.0, 0.0, 0.0), "forearm_r": Vector3(9.0, 0.0, 0.0),
		"hand_l": Vector3(3.0, 6.0, 0.0), "hand_r": Vector3(3.0, -6.0, 0.0),
	})
	pose = Rig.copy_pose(stance)
	xf = rig.fk(pose)

# ---------------------------------------------------------------- events

func busy() -> bool:
	if not _plan.is_empty():
		return true
	if _root_v.length() > 0.02 or _root_x.length() > 0.004:
		return true
	for n in _spring:
		var s: Array = _spring[n]
		if (s[0] as Vector3).length() > 0.01 or (s[1] as Vector3).length() > 0.05:
			return true
	return false

## Bullet impact. hit_pos / dir are in person space.
func hit(part: String, hit_pos: Vector3, dir: Vector3, dmg: float, plan: Dictionary) -> void:
	var s := clampf(sqrt(maxf(dmg, 1.0) / 30.0), 0.45, 1.6)
	var base := part.get_slice("_", 0)
	var d := dir.normalized() if dir.length() > 0.001 else Vector3.BACK
	# struck chain: part, parent, grandparent with decreasing share
	var chain: Array = []
	var leg := base in ["thigh", "shin", "foot"]
	if leg:
		chain = [["pelvis", 0.55], ["torso", 0.25]]
	else:
		var n := part
		var share := 1.0
		while n != "" and chain.size() < 3:
			chain.append([n, share])
			share *= 0.4 if chain.size() == 1 else 0.45
			n = rig.parent.get(n, "")
	for c in chain:
		var n: String = c[0]
		var b: String = n.get_slice("_", 0)
		if not JOLT_DEG.has(b) or missing.has(n):
			continue
		var pivot: Vector3 = rig.hip_center + pose.root_pos if n == "pelvis" else _joint_world(n)
		var lever := hit_pos - pivot
		var axis := lever.cross(d)
		if axis.length() < 0.0005:
			continue
		axis = axis.normalized()
		var peak := deg_to_rad(float(JOLT_DEG[b]) * s * float(c[1]))
		var w: float = SPRING_W[b]
		var dw_world := axis * peak * w / SPRING_PEAK_GAIN
		_kick(n, dw_world)
		# children lag behind (whip): opposite relative rotation, and the whip
		# runs down the chain (chest -> arm -> forearm -> hand) instead of
		# stopping at the first joint
		for ch in _children(n):
			if JOLT_DEG.has(ch.get_slice("_", 0)) and not missing.has(ch):
				var cw := -dw_world * 0.35 * float(c[1])
				_kick(ch, cw)
				_whip_chain(ch, cw, 2)
	# whole-body push: the hips give a little along the shot direction
	var dh := Vector3(d.x, 0.0, d.z)
	if dh.length() > 0.001:
		var push := 0.012
		if base in ["torso", "pelvis"]:
			push = 0.035
		elif base == "head":
			push = 0.018
		elif leg:
			push = 0.02
		_root_v += dh.normalized() * minf(push * s, ROOT_MAX) * ROOT_W / SPRING_PEAK_GAIN
	if not plan.is_empty():
		if not _plan.is_empty() and not _last_add.is_empty():
			_fade_add = _last_add
			_fade_w = _last_w
			_fade_t = PLAN_FADE
		_plan = plan
		_plan_t = 0.0
		_plan_w = 0.75 if bool(plan.get("procedural", false)) else 1.0
	_attn_hold = 3.5

func _kick(n: String, dw_world: Vector3) -> void:
	var parent_b := _parent_basis(n)
	var dw := parent_b.inverse() * dw_world
	if n.begins_with("forearm"):
		dw = Vector3(dw.x, 0.0, 0.0)
	if not _spring.has(n):
		_spring[n] = [Vector3.ZERO, Vector3.ZERO]
	_spring[n][1] += dw

func _children(n: String) -> Array:
	var out: Array = []
	for c in rig.parent:
		if rig.parent[c] == n:
			out.append(c)
	return out

## Follow-through: grandchildren of the struck joint whip the other way with
## a decaying share, so a chest hit ripples out to the hands.
func _whip_chain(n: String, dw_world: Vector3, depth: int) -> void:
	if depth <= 0:
		return
	for ch in _children(n):
		if not JOLT_DEG.has(ch.get_slice("_", 0)) or missing.has(ch):
			continue
		var nw := -dw_world * 0.5
		_kick(ch, nw)
		_whip_chain(ch, nw, depth - 1)

func _parent_basis(n: String) -> Basis:
	if n == "pelvis":
		return Basis.IDENTITY
	var p: String = rig.parent[n]
	if xf.has(p):
		return (xf[p] as Transform3D).basis
	return Basis.IDENTITY

func _joint_world(n: String) -> Vector3:
	var p: String = rig.parent[n]
	if xf.has(p):
		return rig.joint_pos(xf[p], n)
	return rig.piv[n]

## Persistent injury: kind is arm_l/arm_r/leg_l/leg_r/torso/pelvis/head.
## local / normal are the wound position and outward normal in the part's frame.
func add_injury(kind: String, part: String, local: Vector3, normal: Vector3, sev: float, dur: float) -> void:
	var cur: Dictionary = injuries.get(kind, {})
	var new_sev := clampf(float(cur.get("sev", 0.0)) + sev, 0.0, 1.0)
	injuries[kind] = {
		"sev": new_sev, "remaining": maxf(float(cur.get("remaining", 0.0)), dur),
		"w": float(cur.get("w", 0.0)), "part": part, "local": local, "normal": normal,
	}

func clear_injuries() -> void:
	injuries.clear()

func reset_motion() -> void:
	_plan = {}
	_last_add = {}
	_fade_add = {}
	_fade_t = 0.0
	_spring.clear()
	_root_x = Vector3.ZERO
	_root_v = Vector3.ZERO

# ---------------------------------------------------------------- per tick

func update(dt: float) -> Dictionary:
	t += dt
	if dt > 0.0:
		_dt = dt
	var p := Rig.copy_pose(stance)
	_idle_layers(p, dt)
	_attention_layer(p, dt)
	_track_layer(p, dt)
	_injury_layer(p, dt)
	_spring_layer(p, dt)
	if not loco_layer.is_empty():
		Rig.add_layer(p, Rig.from_deg(loco_layer), 1.0)
	_clamp_pose(p)
	# FK for the upper body, then plant the feet and place the clutching hands
	var x: Dictionary = rig.fk(p)
	_legs(p, x)
	x = rig.fk(p)
	if _clutches(p, x, dt):
		x = rig.fk(p)
	pose = p
	xf = x
	return x

func _idle_layers(p: Dictionary, dt: float) -> void:
	var br := sin(t * TAU * 0.22 + _phase.x)
	var br2 := sin(t * TAU * 0.22 + _phase.x - 0.6)
	# quick little gaze changes with a slower dwell, like a person scanning
	_gaze_t -= dt
	if _gaze_t <= 0.0:
		_gaze_t = randf_range(1.3, 4.2)
		_gaze_ty = randf_range(-15.0, 15.0)
		_gaze_tp = randf_range(-5.0, 6.0)
	_gaze_yaw = lerpf(_gaze_yaw, _gaze_ty, 1.0 - exp(-dt * 9.0))
	_gaze_pitch = lerpf(_gaze_pitch, _gaze_tp, 1.0 - exp(-dt * 9.0))
	Rig.add_layer(p, Rig.from_deg({
		"torso": Vector3(0.8 * br, _gaze_yaw * 0.2, 0.0),
		"head": Vector3(-0.45 * br2 + _gaze_pitch, _gaze_yaw, 0.0),
		"upperarm_l": Vector3(0.0, 0.0, 0.5 * br), "upperarm_r": Vector3(0.0, 0.0, -0.5 * br),
	}), 1.0)
	# postural sway (two incommensurate slow sines per axis)
	var sx := sin(t * 0.83 + _phase.y) * 0.6 + sin(t * 0.37 + _phase.z) * 0.4
	var sz := sin(t * 0.61 + _phase.w) * 0.6 + sin(t * 0.29 + _phase.y) * 0.4
	# slow idle weight shifts from one leg to the other
	_shift_timer -= dt
	if _shift_timer <= 0.0:
		_shift_timer = randf_range(5.0, 10.0)
		_shift_target = randf_range(-1.0, 1.0)
		if absf(_shift_target) < 0.35:
			_shift_target = 0.0
	_shift = lerpf(_shift, _shift_target, 1.0 - exp(-dt * 1.1))
	p.root_pos += Vector3(sx * 0.006 + _shift * 0.022, -absf(_shift) * 0.006, sz * 0.005)
	# the unweighted hip drops a little and the chest counters it
	Rig.add_layer(p, Rig.from_deg({
		"root": Vector3(sz * 0.4, sx * 0.5, -_shift * 2.2 + sx * 0.3),
		"torso": Vector3(-sz * 0.3, -sx * 0.4, _shift * 1.6),
		"head": Vector3(0.0, 0.0, _shift * 0.6),
	}), 1.0)

func _attention_layer(p: Dictionary, dt: float) -> void:
	_attn_hold = maxf(0.0, _attn_hold - dt)
	var want := 1.0 if _attn_hold > 0.0 and look_target != null else 0.0
	_attn = lerpf(_attn, want, 1.0 - exp(-dt * (5.0 if want > _attn else 0.9)))
	if look_target != null:
		var head_pos: Vector3 = (xf["torso"] as Transform3D) * (rig.piv["head"] - rig.pos["torso"]) if xf.has("torso") else Vector3(0, 1.6, 0)
		var d: Vector3 = (look_target as Vector3) - head_pos
		var yaw := clampf(atan2(-d.x, -d.z), deg_to_rad(-65.0), deg_to_rad(65.0))
		var pitch := clampf(atan2(d.y, Vector2(d.x, d.z).length()), deg_to_rad(-25.0), deg_to_rad(20.0))
		var follow := 7.0 if _attn > 0.2 else 3.2
		_look_yaw = lerp_angle(_look_yaw, yaw, 1.0 - exp(-dt * follow))
		_look_pitch = lerpf(_look_pitch, pitch, 1.0 - exp(-dt * follow))
	# Even before a hit, a person keeps half an eye on what is around them:
	# the head and chest track the target softly, then snap to full attention
	# when something happens.
	var w := maxf(_attn, 0.22 if look_target != null else 0.0)
	if w < 0.001:
		return
	var yd := rad_to_deg(_look_yaw)
	var pd := rad_to_deg(_look_pitch)
	Rig.add_layer(p, Rig.from_deg({
		"torso": Vector3(pd * 0.15, yd * 0.28, 0.0),
		"head": Vector3(pd * 0.7, yd * 0.62, 0.0),
		"root": Vector3(0.0, yd * 0.08, 0.0),
	}), w)

func _track_layer(p: Dictionary, dt: float) -> void:
	# The previous reaction's last pose decays away here instead of vanishing
	# on the frame a new hit arrives, so a second bullet in quick succession
	# bends the body rather than teleporting it.
	if _fade_t > 0.0:
		_fade_t = maxf(0.0, _fade_t - dt)
		if not _fade_add.is_empty():
			Rig.add_layer(p, _fade_add, _fade_w * (_fade_t / PLAN_FADE))
	if _plan.is_empty():
		return
	_plan_t += dt
	var dur: float = float(_plan.get("duration", 0.8))
	if _plan_t >= dur:
		_plan = {}
		_last_add = {}
		return
	var tracks: Dictionary = _plan.get("tracks", {})
	var add := Rig.new_pose()
	var dip := 0.0
	for n in tracks:
		if missing.has(n):
			continue
		var deg: Vector3 = Reactions.sample_tracks(tracks, _plan_t, n)
		match n.get_slice("_", 0):
			"pelvis":
				add.root = Rig.qdeg(deg * 0.7)
			"thigh", "foot":
				dip += absf(deg.x) * 0.0004
			"shin":
				dip += absf(deg.x) * 0.0009
			"forearm":
				add.q[n] = Rig.qdeg(Vector3(deg.x, 0.0, 0.0))
			_:
				add.q[n] = Rig.qdeg(deg)
	add.root_pos = Vector3(0.0, -minf(dip, 0.06), 0.0)
	_last_add = add
	_last_w = _plan_w
	Rig.add_layer(p, add, _plan_w)

func _injury_layer(p: Dictionary, dt: float) -> void:
	for kind in injuries.keys():
		var inj: Dictionary = injuries[kind]
		inj.remaining = float(inj.remaining) - dt
		var target := 1.0 if inj.remaining > 1.2 else clampf(inj.remaining / 1.2, 0.0, 1.0)
		inj.w = lerpf(float(inj.w), target, 1.0 - exp(-dt * 4.0))
		if inj.remaining <= 0.0 and inj.w < 0.01:
			injuries.erase(kind)
			continue
		var w: float = inj.w * clampf(0.35 + float(inj.sev) * 0.8, 0.0, 1.0)
		var sg := 1.0 if String(kind).ends_with("_l") else -1.0
		var layer: Dictionary
		match kind:
			"arm_l", "arm_r":
				var s := "l" if sg > 0.0 else "r"
				layer = Rig.from_deg({
					"upperarm_" + s: Vector3(10.0, 0.0, -sg * 4.0),
					"forearm_" + s: Vector3(38.0, 0.0, 0.0),
					"hand_" + s: Vector3(12.0, 0.0, 0.0),
					"torso": Vector3(-5.0, sg * 4.0, -sg * 3.0),
					"head": Vector3(-9.0, -sg * 10.0, 0.0),
					"root_pos": Vector3(0.0, -0.012, 0.0),
				})
			"torso":
				layer = Rig.from_deg({
					"torso": Vector3(-11.0, 0.0, 0.0), "head": Vector3(-7.0, 0.0, 0.0),
					"root": Vector3(-3.0, 0.0, 0.0), "root_pos": Vector3(0.0, -0.035, 0.015),
					"upperarm_l": Vector3(14.0, 0.0, -4.0), "upperarm_r": Vector3(14.0, 0.0, 4.0),
					"forearm_l": Vector3(32.0, 0.0, 0.0), "forearm_r": Vector3(32.0, 0.0, 0.0),
				})
			"pelvis":
				layer = Rig.from_deg({
					"torso": Vector3(-14.0, 0.0, 0.0), "head": Vector3(-6.0, 0.0, 0.0),
					"root": Vector3(-6.0, 0.0, 0.0), "root_pos": Vector3(0.0, -0.06, 0.03),
					"upperarm_l": Vector3(12.0, 0.0, -2.0), "upperarm_r": Vector3(12.0, 0.0, 2.0),
					"forearm_l": Vector3(30.0, 0.0, 0.0), "forearm_r": Vector3(30.0, 0.0, 0.0),
				})
			"leg_l", "leg_r":
				# weight moves onto the good leg; the hurt side's hip drops and its knee bends
				layer = Rig.from_deg({
					"root_pos": Vector3(-sg * 0.045, -0.03, 0.0),
					"root": Vector3(-2.0, sg * 3.0, -sg * 3.5),
					"torso": Vector3(-5.0, -sg * 2.0, sg * 5.0),
					"head": Vector3(-3.0, 0.0, -sg * 1.5),
					"upperarm_l": Vector3(4.0, 0.0, 7.0), "upperarm_r": Vector3(4.0, 0.0, -7.0),
					"forearm_l": Vector3(16.0, 0.0, 0.0), "forearm_r": Vector3(16.0, 0.0, 0.0),
				})
			"head":
				layer = Rig.from_deg({
					"head": Vector3(-10.0, 0.0, -sg * 6.0), "torso": Vector3(-4.0, 0.0, 0.0),
				})
			_:
				continue
		Rig.add_layer(p, layer, w)

func _spring_layer(p: Dictionary, dt: float) -> void:
	# integrate (semi-implicit Euler, sub-stepped for stiff head springs)
	var steps := 2
	var h := dt / float(steps)
	for n in _spring.keys():
		var b: String = n.get_slice("_", 0)
		var w: float = SPRING_W.get(b, 7.0)
		var s: Array = _spring[n]
		var th: Vector3 = s[0]
		var om: Vector3 = s[1]
		for _i in steps:
			om += (-w * w * th - 2.0 * SPRING_ZETA * w * om) * h
			th += om * h
		var mx := deg_to_rad(SPRING_MAX_DEG)
		if th.length() > mx:
			th = th.normalized() * mx
			om *= 0.5
		s[0] = th
		s[1] = om
		if th.length() < 0.0005 and om.length() < 0.005:
			_spring.erase(n)
			continue
		var q := Quaternion(th.normalized(), th.length()) if th.length() > 1e-6 else Quaternion.IDENTITY
		if n == "pelvis":
			p.root = (q * p.root).normalized()
		else:
			p.q[n] = (q * Rig.jq(p, n)).normalized()
	for _i in steps:
		_root_v += (-ROOT_W * ROOT_W * _root_x - 2.0 * ROOT_ZETA * ROOT_W * _root_v) * h
		_root_x += _root_v * h
	if _root_x.length() > ROOT_MAX:
		_root_x = _root_x.normalized() * ROOT_MAX
	p.root_pos += _root_x
	# lean into the push a little: the chest follows the hips
	if _root_x.length() > 0.001:
		var lean := Vector3(_root_x.z, 0.0, -_root_x.x) * 1.6  # rad per m
		p.root = (Quaternion(lean.normalized(), lean.length()) * p.root).normalized() if lean.length() > 1e-5 else p.root

## Keep every joint inside its anatomical range so the physical ragdoll can
## take over from any animated frame without snapping.
func _clamp_pose(p: Dictionary) -> void:
	for n in p.q.keys():
		var lim: Array = Joints.limits_for(n)
		var e: Vector3 = Basis(p.q[n]).get_euler() * (180.0 / PI)
		var c := Vector3(clampf(e.x, lim[0], lim[1]), clampf(e.y, lim[2], lim[3]), clampf(e.z, lim[4], lim[5]))
		if not c.is_equal_approx(e):
			p.q[n] = Rig.qdeg(c)

## How far the ankle is raised over a foot flexed out of range (heel up).
func heel_lift(s: String) -> float:
	return _heel_lift.get(s, 0.0)

func _legs(p: Dictionary, x: Dictionary) -> void:
	# planted feet far apart (a wide catch step): lower the hips until every
	# foot is in reach, instead of letting the leg fall short of the floor
	if not foot_targets.is_empty():
		var extra := 0.0
		var pel0: Transform3D = x["pelvis"]
		for s in ["l", "r"]:
			if not foot_targets.has(s) or missing.has("thigh_" + s) or missing.has("shin_" + s):
				continue
			var a: Vector3 = foot_targets[s].p
			var h: Vector3 = rig.joint_pos(pel0, "thigh_" + s)
			var r: float = (float(rig.bone_len["thigh_" + s]) + float(rig.bone_len["shin_" + s])) * 0.985
			var dh := Vector2(h.x - a.x, h.z - a.z).length()
			if dh < r:
				extra = minf(extra, a.y + sqrt(r * r - dh * dh) - h.y)
		if extra < -0.0005:
			p.root_pos.y += extra
			x = rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for s in ["l", "r"]:
		if missing.has("thigh_" + s) or missing.has("shin_" + s):
			continue
		var sg := 1.0 if s == "l" else -1.0
		var ankle: Vector3 = rig.piv["foot_" + s]
		var foot_b := Basis(Vector3.UP, -sg * deg_to_rad(6.0))
		var ft: Dictionary = foot_targets.get(s, {})
		var moving := false
		if not ft.is_empty():
			ankle = ft.p
			foot_b = ft.b
			moving = bool(ft.swing) or walking
		var inj: Dictionary = injuries.get("leg_" + s, {})
		if not inj.is_empty() and not moving:
			var w: float = float(inj.w) * clampf(0.35 + float(inj.sev) * 0.8, 0.0, 1.0)
			# heel lifts, foot slides a touch forward: the leg barely takes weight
			ankle += Vector3(0.0, 0.035, -0.05) * w
			foot_b = Basis(Vector3.RIGHT, deg_to_rad(-12.0 * w)) * foot_b
		var hip: Vector3 = rig.joint_pos(pel, "thigh_" + s)
		# the knee points the way the foot does
		var toe: Vector3 = foot_b * Vector3(0, 0, -1)
		toe.y = 0.0
		toe = toe.normalized() if toe.length() > 0.01 else Vector3(0, 0, -1)
		var pole := hip + toe * 1.0 + foot_b * Vector3(sg * 0.12, 0.0, 0.0) + Vector3(0, -0.25, 0)
		rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)
		if not ft.is_empty() and not missing.has("foot_" + s):
			# a deep lunge asks the ankle to flex past its range: like a person,
			# the heel comes up and the foot rolls onto the ball / edge rather
			# than sinking into the floor. Lifts at once, settles back smoothly.
			var fx: Transform3D = rig.fk(p)["foot_" + s]
			var need: float = maxf(0.0, -rig.lowest_y({"foot_" + s: fx}) - 0.004)
			var cur: float = _heel_lift.get(s, 0.0)
			cur = need if need > cur else move_toward(cur, need, _dt * 0.35)
			_heel_lift[s] = cur
			if cur > 0.0005:
				ankle.y += cur
				rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)
				# a less-bent leg changes the clamp a little: settle it once more
				fx = rig.fk(p)["foot_" + s]
				var more: float = -rig.lowest_y({"foot_" + s: fx}) - 0.004
				if more > 0.002:
					cur += more
					_heel_lift[s] = cur
					ankle.y += more
					rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)

# ---------------------------------------------------------------- wound clutching

## Hand assignment: each injured region asks for a free hand.
func _clutches(p: Dictionary, x: Dictionary, dt: float) -> bool:
	var want := {"arm_l": "", "arm_r": ""}
	var order: Array = injuries.keys()
	order.sort_custom(func(a, b): return float(injuries[a].sev) > float(injuries[b].sev))
	for kind in order:
		var inj: Dictionary = injuries[kind]
		if float(inj.sev) < 0.2 or not x.has(inj.part) or missing.has(inj.part):
			continue
		var cand: Array = []
		match kind:
			"arm_l": cand = ["arm_r"]
			"arm_r": cand = ["arm_l"]
			"leg_l": cand = ["arm_l"] if float(inj.sev) >= 0.45 else []
			"leg_r": cand = ["arm_r"] if float(inj.sev) >= 0.45 else []
			_:
				var pxf: Transform3D = x[inj.part]
				var wp: Vector3 = pxf * (inj.local as Vector3)
				var nl: Vector3 = (x["torso"] as Transform3D).basis.inverse() * (pxf.basis * (inj.normal as Vector3))
				if kind == "torso" and absf(nl.x) > 0.55:
					# a wound on the flank of the chest: the same-side hand would have
					# to reach into its own armpit, so the other hand wraps across
					cand = ["arm_r", "arm_l"] if nl.x > 0.0 else ["arm_l", "arm_r"]
				else:
					cand = ["arm_l", "arm_r"] if wp.x >= 0.0 else ["arm_r", "arm_l"]
		for arm in cand:
			var s: String = arm.get_slice("_", 1)
			if want[arm] != "" or injuries.has(arm) or missing.has("hand_" + s) or missing.has("forearm_" + s):
				continue
			if _clutch_target(arm, inj, x).is_empty():
				continue
			want[arm] = kind
			break
	var changed := false
	for arm in ["arm_l", "arm_r"]:
		var k: String = want[arm]
		if k != _clutch_kind[arm] and _clutch_w[arm] > 0.05 and k != "":
			k = _clutch_kind[arm]   # finish releasing before switching wound
		var goal := 1.0 if k != "" else 0.0
		if k != "":
			_clutch_kind[arm] = k
		_clutch_w[arm] = move_toward(_clutch_w[arm], goal, dt * (2.6 if goal > 0.5 else 2.0))
		if _clutch_w[arm] <= 0.001:
			_clutch_kind[arm] = ""
			continue
		var kind: String = _clutch_kind[arm]
		if not injuries.has(kind):
			continue
		var inj2: Dictionary = injuries[kind]
		var tgt := _clutch_target(arm, inj2, x)
		if tgt.is_empty():
			continue
		var w: float = _clutch_w[arm]
		w = w * w * (3.0 - 2.0 * w) * clampf(float(inj2.w) * 1.4, 0.0, 1.0)
		rig.solve_limb(p, arm, x["torso"], tgt.wrist, tgt.pole, w, tgt.basis)
		# slerp the hand separately so its weight matches the arm
		changed = true
	return changed

func _clutch_target(arm: String, inj: Dictionary, x: Dictionary) -> Dictionary:
	var s: String = arm.get_slice("_", 1)
	var sg := 1.0 if s == "l" else -1.0
	var part_xf: Transform3D = x[inj.part]
	var wound: Vector3 = part_xf * (inj.local as Vector3)
	var n: Vector3 = (part_xf.basis * (inj.normal as Vector3)).normalized()
	var torso: Transform3D = x["torso"]
	var tl := torso.basis.inverse() * n
	if tl.z > 0.55 and inj.part in ["torso", "pelvis"]:
		return {}   # wound on the back: can't press it while standing
	var shoulder: Vector3 = rig.joint_pos(torso, "upperarm_" + s)
	# palm faces the wound, fingers point down and slightly across the body
	var palm_rest := Vector3(-sg, 0.0, 0.0)           # left palm faces -X (inward)
	var f := Vector3.DOWN + Vector3(-sg, 0.0, 0.0) * 0.6
	if absf(tl.x) > 0.55:
		# pressing a flank: the hand wraps around the side, fingers toward the back
		f = torso.basis * Vector3(0.0, -0.35, 1.0)
	f = f - n * f.dot(n)
	if f.length() < 0.05:
		f = Vector3.FORWARD - n * Vector3.FORWARD.dot(n)
	f = f.normalized()
	var rest_f := Basis(palm_rest, Vector3.DOWN, palm_rest.cross(Vector3.DOWN))
	var want_f := Basis(-n, f, (-n).cross(f))
	var hand_b := (want_f * rest_f.inverse()).orthonormalized()
	var half: float = (rig.size["hand_" + s] as Vector3).x * 0.5 + 0.012
	var center := wound + n * half
	var wrist: Vector3 = center - hand_b * (rig.pos["hand_" + s] - rig.piv["hand_" + s])
	var reach: float = rig.bone_len["upperarm_" + s] + rig.bone_len["forearm_" + s]
	if wrist.distance_to(shoulder) > reach * 0.98:
		return {}
	var pole := shoulder + torso.basis * Vector3(sg * 0.55, -0.45, 0.35)
	return {"wrist": wrist, "pole": pole, "basis": hand_b}
