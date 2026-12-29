extends RefCounted
## Balance and stepping for a standing or walking dummy.
##
## The body is modelled as a linear inverted pendulum (the centre of mass at
## hip height over the feet). Its "capture point" xi = com + v / omega is where
## the feet have to be to stop it. While xi stays inside the area the feet
## cover, the ankles and hips hold the body (the ground reaction point moves
## inside the feet). When a push takes xi outside, the dummy has to step:
## the foot is placed where xi will be when it lands, exactly like a person
## catching themselves. Several quick steps in a row are a stumble; if the
## body still can't be caught it falls (fall_request).
##
## Walking and running use the same pendulum: every step lands so that the
## next step starts with the nominal capture-point offset for the wanted speed
## (divergent-component-of-motion foot placement), which keeps the gait
## stable and makes a push during a stride turn into a longer / wider step.
##
## Everything is in world space; the person node is placed from com / yaw.
## Feet are planted in the world, so they never slide while on the ground.

const G := 9.81

var rig
var scale := 1.0
var hip_h := 0.93
var omega := 3.2
var floor_y := 0.0

var com := Vector3.ZERO        # hip centre over the floor (world, y unused)
var com_v := Vector3.ZERO
var com_a := Vector3.ZERO
var yaw := 0.0
var yaw_v := 0.0               # extra spin from hits (rad/s), decays
var v_des := Vector3.ZERO      # wanted horizontal velocity (world)
var yaw_des = null             # wanted heading (rad) or null
var turn_rate := 2.4           # rad/s
var run := 0.0                 # 0 walk .. 1 run (style)
var strength := 1.0            # 0..1, from blood loss / injuries (weaker = slower, deeper)
var limp := {"l": 0.0, "r": 0.0}

# feet: s -> {p: ankle world, yaw, swing, p0, tgt, u, dur, lift, gait, pitch, land_t}
var feet: Dictionary = {}
var _rest_ank: Dictionary = {}   # person-space ankle of the stance
var _center_off: Dictionary = {} # person-space ankle -> foot centre (rest)
var _hc := Vector3.ZERO          # person-space hip centre (horizontal)
var _foot_len := 0.24
var _leg_len := 0.9
var _thigh_piv: Dictionary = {}

var gait := false
var _ds_t := 0.0                 # double support time left (gait)
var _next := "l"
var deficit := 0.0               # how far the capture point is outside the feet (m)
var stumble_steps := 0
var _stable_t := 0.0
var _settle_t := 0.0
var fall_request := false
var fall_dir := Vector3.ZERO
var steps_taken := 0
var _drop := 0.0
var _rest_need := 0.0
var _drop_v := 0.0
var _shift_to := ""              # weight is moving onto this foot before a calm step
var _shift_t := 0.0
var _ank_w := 0.19               # comfortable distance between the ankles
var _push_dir := Vector3.ZERO
var last_push_t := 99.0
var debug := false

## Optional hooks, set by the person. Both are plain Callables so a bench or
## any other host can run the locomotion without them.
var grip_at: Callable             # (world pos) -> 0..1 grip of the ground
var on_step: Callable             # (world pos, foot, speed) when a foot lands
var on_slip: Callable             # (world pos, severity, foot) when a foot slides
var slip_t := 0.0                 # >0 while a slip is still being reacted to
var slips := 0                    # count for tests
var _slip_cd := 0.0
# per-person style (vary())
var cadence := 1.0               # step-time multiplier
var arm_amp := 1.0               # arm swing amount
var posture := 0.0               # forward (+) / upright (-) lean, degrees
var stance_w := 1.0              # comfortable stance width multiplier
var _flail := 0.0                # 0..1 balance-reflex arm amount (smoothed)
var _flail_dir := Vector3.ZERO   # body-space direction the body is going (x left, z back)
var _flail_phase := randf() * 10.0
var _clock := 0.0                    # sim time (keeps runs reproducible)
# --- behaviour posture (set by the AI)
var crouch := 0.0                # 0 stand .. 1 deep crouch (hips down, chest over the knees)
var cower := 0.0                 # 0..1 arms up around the head, head ducked
var duck := 0.0                  # 0..1 quick flinch (decays by itself)
var _crouch_s := 0.0             # smoothed
var _cower_s := 0.0
# smoothed style drivers for a more natural gait
var _yaw_prev := 0.0
var _turn_s := 0.0               # actual yaw rate (rad/s), smoothed
var _arm_sw := 0.0               # smoothed arm swing phase (lags the legs)

func _init(rig_, scale_ := 1.0) -> void:
	rig = rig_
	scale = scale_
	_hc = Vector3(rig.hip_center.x, 0.0, rig.hip_center.z)
	hip_h = rig.hip_center.y
	omega = sqrt(G / maxf(hip_h, 0.5))
	for s in ["l", "r"]:
		var fn: String = "foot_" + s
		_rest_ank[s] = rig.piv[fn]
		var c: Vector3 = rig.pos[fn] - rig.piv[fn]
		_center_off[s] = Vector3(c.x, 0.0, c.z)
		_thigh_piv[s] = rig.piv["thigh_" + s]
	_foot_len = (rig.size["foot_l"] as Vector3).z
	_ank_w = absf((_rest_ank["l"] as Vector3).x - (_rest_ank["r"] as Vector3).x)
	_leg_len = float(rig.bone_len["thigh_l"]) + float(rig.bone_len["shin_l"])
	# the rest stance itself needs this much (legs near straight): it is the zero
	for s in ["l", "r"]:
		var h: Vector3 = _thigh_piv[s]
		var a: Vector3 = _rest_ank[s]
		var r := _leg_len * 0.99
		var dh := Vector2(h.x - a.x, h.z - a.z).length()
		_rest_need = minf(_rest_need, a.y + sqrt(maxf(r * r - dh * dh, 0.0)) - h.y)

# ---------------------------------------------------------------- frames

func basis() -> Basis:
	return Basis(Vector3.UP, yaw)

func fwd() -> Vector3:
	return basis() * Vector3(0, 0, -1)

func left() -> Vector3:
	return basis() * Vector3(1, 0, 0)

## Place the body and both feet in the standing stance under `xf`.
func reset(xf: Transform3D) -> void:
	var f := -xf.basis.z
	yaw = atan2(-f.x, -f.z)
	floor_y = xf.origin.y
	var b := basis()
	com = xf.origin + b * _hc
	com.y = floor_y
	com_v = Vector3.ZERO
	com_a = Vector3.ZERO
	yaw_v = 0.0
	_yaw_prev = yaw
	_turn_s = 0.0
	_arm_sw = 0.0
	gait = false
	fall_request = false
	stumble_steps = 0
	_drop = 0.0
	_drop_v = 0.0
	for s in ["l", "r"]:
		feet[s] = _new_foot(xf * (_rest_ank[s] as Vector3), yaw)

## Re-plant the feet where they are in a person-space pose (after a kneel /
## get-up), with the body at `xf`.
func reset_feet_from(xf: Transform3D, ankles_local: Dictionary) -> void:
	reset(xf)
	for s in ankles_local:
		var p: Vector3 = xf * (ankles_local[s] as Vector3)
		p.y = floor_y + (_rest_ank[s] as Vector3).y
		feet[s] = _new_foot(p, yaw)

func _new_foot(p: Vector3, y: float) -> Dictionary:
	return {"p": p, "yaw": y, "swing": false, "p0": p, "tgt": p, "u": 0.0, "dur": 0.3,
		"lift": 0.06, "gait": false, "pitch": 0.0, "land_t": 1.0, "yaw0": y, "yaw1": y}

func node_xform() -> Transform3D:
	var b := basis()
	var o := com - b * _hc
	o.y = floor_y
	return Transform3D(b, o)

## Centre of foot s on the floor plane (y = floor).
func center_of(s: String) -> Vector3:
	var f: Dictionary = feet[s]
	var c: Vector3 = (f.p as Vector3) + Basis(Vector3.UP, float(f.yaw)) * (_center_off[s] as Vector3)
	c.y = floor_y
	return c

func _stance() -> Array:
	var out: Array = []
	for s in ["l", "r"]:
		if not feet[s].swing:
			out.append(s)
	return out

# ---------------------------------------------------------------- events

## A hit / blast pushes the centre of mass (world velocity change, m/s).
func push(dv: Vector3) -> void:
	dv.y = 0.0
	com_v += dv
	if dv.length() > 0.05:
		_push_dir = dv.normalized()
		last_push_t = 0.0
	if gait and dv.length() > 0.35:
		gait = false
		_stable_t = 0.0

func spin(w: float) -> void:
	yaw_v += w

## One leg suddenly can't carry weight (shot): the hips drop toward it.
func buckle(s: String, amount: float) -> void:
	_drop_v -= amount * 0.9
	var sg := 1.0 if s == "l" else -1.0
	com_v += left() * sg * amount * 0.25

# ---------------------------------------------------------------- support

func _clamp_seg(pt: Vector3, a: Vector3, b: Vector3, r: float) -> Vector3:
	var ab := b - a
	ab.y = 0.0
	var t := 0.0
	if ab.length_squared() > 1e-8:
		t = clampf((pt - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	var c := a + ab * t
	c.y = pt.y
	var d := pt - c
	if d.length() > r:
		return c + d.normalized() * r
	return pt

## Closest point to `pt` inside the area covered by the stance feet.
func clamp_support(pt: Vector3, st: Array) -> Vector3:
	pt.y = floor_y
	if st.is_empty():
		return pt
	var hl := _foot_len * 0.28
	if st.size() == 1:
		var s: String = st[0]
		var c := center_of(s)
		var hf := Basis(Vector3.UP, float(feet[s].yaw)) * Vector3(0, 0, -hl)
		return _clamp_seg(pt, c - hf, c + hf, 0.045 * scale)
	var a := center_of("l")
	var b := center_of("r")
	# the hull of two feet: a fat segment between them, plus along each foot
	var best := _clamp_seg(pt, a, b, 0.06 * scale)
	var bd := best.distance_to(pt)
	for s in ["l", "r"]:
		var c2 := center_of(s)
		var hf2 := Basis(Vector3.UP, float(feet[s].yaw)) * Vector3(0, 0, -hl)
		var q := _clamp_seg(pt, c2 - hf2, c2 + hf2, 0.045 * scale)
		if q.distance_to(pt) < bd:
			best = q
			bd = q.distance_to(pt)
	return best

func support_mid() -> Vector3:
	var st := _stance()
	if st.is_empty():
		return com
	var m := Vector3.ZERO
	for s in st:
		m += center_of(s)
	m /= float(st.size())
	m.y = floor_y
	return m

func capture_point() -> Vector3:
	return com + com_v / omega

# ---------------------------------------------------------------- per tick

func update(dt: float) -> void:
	_clock += dt
	last_push_t += dt
	# crouching takes a moment; standing up out of it a little longer
	var cw := clampf(crouch + duck * 0.7, 0.0, 1.0)
	_crouch_s = move_toward(_crouch_s, cw, dt * (3.2 if cw > _crouch_s else 2.0))
	_cower_s = move_toward(_cower_s, clampf(cower + duck, 0.0, 1.0), dt * (5.0 if cower + duck > _cower_s else 2.2))
	duck = maxf(0.0, duck - dt * 2.2)
	_flail_tick(dt)
	slip_t = maxf(0.0, slip_t - dt)
	_slip_cd = maxf(0.0, _slip_cd - dt)
	var spd := Vector2(v_des.x, v_des.z).length()
	var want_gait := spd > 0.12
	# heading
	if yaw_des != null:
		var dy := wrapf(float(yaw_des) - yaw, -PI, PI)
		var rate := turn_rate * (0.55 if not gait and not want_gait else 1.0)
		yaw += clampf(dy, -rate * dt, rate * dt)
	yaw += yaw_v * dt
	yaw_v *= exp(-dt * 3.5)
	# what the body is actually turning at, smoothed: drives the bank into a turn
	var yr := wrapf(yaw - _yaw_prev, -PI, PI) / maxf(dt, 1e-4)
	_yaw_prev = yaw
	_turn_s = lerpf(_turn_s, clampf(yr, -3.0, 3.0), 1.0 - exp(-dt * 8.0))
	# arm swing follows the legs with a little delay (mass in the arms)
	var sw_now := 0.0
	for s0 in ["l", "r"]:
		var fs: Dictionary = feet[s0]
		if fs.swing and fs.gait:
			sw_now += (1.0 if s0 == "l" else -1.0) * sin((float(fs.u) - 0.5) * PI)
	_arm_sw = lerpf(_arm_sw, sw_now, 1.0 - exp(-dt * 13.0))

	var st := _stance()
	var xi := capture_point()
	var zmp: Vector3
	if gait:
		# walking / running: the legs drive the body at the wanted speed (with
		# human acceleration limits); feet are placed ahead of where it goes
		var tv := v_des
		var cap := lerpf(1.6, 3.4, run) * clampf(strength, 0.35, 1.0) * (1.0 - maxf(float(limp.l), float(limp.r)) * 0.45) * scale
		if tv.length() > cap:
			tv = tv.normalized() * cap
		var acc := 2.6 if tv.length() < com_v.length() else lerpf(1.7, 3.2, run)
		var nv := com_v.move_toward(tv, acc * dt)
		com_a = (nv - com_v) / maxf(dt, 1e-4)
		com_a.y = 0.0
		com_v = nv
		com += com_v * dt
		com.y = floor_y
		_update_swing(dt)
		deficit = 0.0
		_update_drop(dt)
		_gait_tick(dt, want_gait)
		return
	if st.is_empty():
		zmp = com
	elif gait and st.size() == 1:
		# rolling over the stance foot, heel to toe
		var s0: String = st[0]
		var other: Dictionary = feet["r" if s0 == "l" else "l"]
		var roll := lerpf(-0.05, 0.07, clampf(float(other.u), 0.0, 1.0)) * scale
		zmp = center_of(s0) + Basis(Vector3.UP, float(feet[s0].yaw)) * Vector3(0, 0, -roll)
		# the ankle still corrects a little inside the foot
		var want := xi + (xi - (com + v_des / omega)) * 0.6
		zmp = zmp.lerp(clamp_support(want, st), 0.35)
	else:
		var ref: Vector3 = support_mid() if not want_gait else com + v_des / omega
		if _shift_to != "" and st.size() == 2:
			ref = center_of(_shift_to)
		var zd := xi + (xi - ref) * 1.25
		zmp = clamp_support(zd, st)
	com_a = (com - zmp) * omega * omega
	com_a.y = 0.0
	# weak legs can't brake as hard
	com_v += com_a * dt
	com += com_v * dt
	com.y = floor_y
	_update_swing(dt)
	deficit = 0.0
	var st2 := _stance()
	if not st2.is_empty():
		var xi2 := capture_point()
		deficit = xi2.distance_to(clamp_support(xi2, st2))
	_update_drop(dt)
	if want_gait and _stance().size() == 2 and deficit < 0.03 and stumble_steps == 0:
		# setting off: the weight shifts briefly before the first foot lifts
		gait = true
		_ds_t = 0.12
		_next = _rear_foot()
		_shift_to = ""
	else:
		_balance_tick(dt)

## Balance-reflex arms: up fast when balance is lost, down slowly after.
func _flail_tick(dt: float) -> void:
	var fl := clampf(deficit / (0.22 * scale), 0.0, 1.0)
	if slip_t > 0.0:
		fl = maxf(fl, clampf(slip_t / 0.45, 0.0, 1.0) * 0.55)
	if stumble_steps > 0 and not gait:
		fl = maxf(fl, clampf(com_v.length() / 1.6, 0.0, 1.0) * 0.8)
	var rate := 9.0 if fl > _flail else 2.2
	_flail = move_toward(_flail, fl, rate * dt)
	var v_l: Vector3 = basis().inverse() * com_v
	v_l.y = 0.0
	if v_l.length() > 0.15 and fl > 0.05:
		_flail_dir = _flail_dir.lerp(v_l.normalized(), clampf(dt * 8.0, 0.0, 1.0))

func _rear_foot() -> String:
	var f := fwd() if v_des.length() < 0.05 else v_des.normalized()
	return "l" if center_of("l").dot(f) < center_of("r").dot(f) else "r"

# ---------------------------------------------------------------- standing balance

func _balance_tick(dt: float) -> void:
	var st := _stance()
	if st.size() < 2:
		return
	var xi := capture_point()
	if deficit > 0.012 * scale:
		_shift_to = ""
		_recovery_step(xi)
		return
	# stable
	if com_v.length() < 0.2 and deficit < 0.004:
		_stable_t += dt
	else:
		_stable_t = 0.0
	if _stable_t > 0.35:
		stumble_steps = 0
	# settle: bring the feet back to a comfortable stance once still. Like a
	# person, first move the weight over the foot that stays, then step.
	_settle_t -= dt
	if _shift_to != "":
		_shift_t += dt
		var c := center_of(_shift_to)
		var o2 := "r" if _shift_to == "l" else "l"
		var span := maxf(center_of(o2).distance_to(c), 0.01)
		# far-apart feet: weight only needs to get mostly over the stance foot
		# before the trailing one is picked up (pushing off it)
		# lift only once the capture point is over the stance foot alone
		var xs := capture_point()
		var single_def := xs.distance_to(clamp_support(xs, [_shift_to]))
		var near := single_def < 0.015 * scale and com.distance_to(c) < maxf(0.06 * scale, span * 0.45)
		if near or (_shift_t > 1.2 and single_def < 0.04 * scale):
			var s2 := "r" if _shift_to == "l" else "l"
			_shift_to = ""
			_start_swing(s2, _home_ankle(s2), yaw, 0.4, 0.045 * scale, false)
			feet[s2].settle = true
			_settle_t = 0.3
		return
	if _stable_t > 0.3 and _settle_t <= 0.0:
		var s := _worst_foot()
		if s != "":
			_shift_to = "r" if s == "l" else "l"
			_shift_t = 0.0

## The foot furthest from where it would stand comfortably (or "").
func _worst_foot() -> String:
	var worst := ""
	var wd := 0.0
	for s in ["l", "r"]:
		var d := (feet[s].p as Vector3).distance_to(_home_ankle(s))
		var dy := absf(wrapf(float(feet[s].yaw) - yaw, -PI, PI))
		# the foot further from the hips is the one carrying less weight
		var score := d + dy * 0.25 + (feet[s].p as Vector3).distance_to(com) * 0.05
		if (d > 0.1 * scale or dy > deg_to_rad(28.0)) and score > wd:
			wd = score
			worst = s
	return worst

## Comfortable stance spot for foot s: beside the other foot, square to the body.
func _home_ankle(s: String) -> Vector3:
	var o := "r" if s == "l" else "l"
	var sg := 1.0 if s == "l" else -1.0
	var b := basis()
	var po: Vector3 = feet[o].p
	# where the other foot sits along the body, and where the hips are
	var hips := com - b * _hc
	var o_fwd := (po - hips).dot(fwd())
	var rest_f := -(_rest_ank[s] as Vector3).z
	var p := po + left() * sg * _ank_w
	# keep both feet square under the hips rather than ahead / behind
	p += fwd() * ((rest_f - o_fwd) * 0.5)
	p.y = floor_y + (_rest_ank[s] as Vector3).y
	return p

func _recovery_step(xi: Vector3) -> void:
	# stand on the foot nearest to where the body is going (the ground reaction
	# there brakes it hardest) and move the other one
	# ... unless that would need a cross-over: then side-step with the near one
	var dur := (0.22 + randf() * 0.04) / clampf(strength, 0.6, 1.0)
	var best := ""
	var best_score := INF
	for c in ["l", "r"]:
		var oc_c := center_of("r" if c == "l" else "l")
		var raw_c := _recovery_target(c, dur)
		var tgt_c := _constrain(c, oc_c, raw_c, true)
		var miss := raw_c.distance_to(tgt_c)
		# prefer moving the foot far from the capture point; a cross-over
		# step is the fallback when a side-step can't reach
		var score := miss * 3.0 - center_of(c).distance_to(xi) + _cross_amount(c, oc_c, tgt_c) * 2.5
		if score < best_score:
			best_score = score
			best = c
	var s: String = best
	var o := "r" if s == "l" else "l"
	var oc := center_of(o)
	var raw := _recovery_target(s, dur)
	var need := raw.distance_to(oc)
	stumble_steps += 1
	steps_taken += 1
	var mx := 0.78 * scale * clampf(strength, 0.5, 1.0)
	var d := xi - support_mid()
	d.y = 0.0
	var dirp := d.normalized() if d.length() > 0.001 else _push_dir
	if stumble_steps >= 6 or (need > mx * 2.2 and com_v.length() > 1.6):
		fall_request = true
		fall_dir = dirp
	var tgt := _constrain(s, oc, raw, true)
	var ank := tgt - Basis(Vector3.UP, yaw) * (_center_off[s] as Vector3)
	ank.y = floor_y + (_rest_ank[s] as Vector3).y
	var lift := clampf(0.05 + need * 0.08, 0.05, 0.12) * scale
	if debug:
		print("  REC s=%s com=%s v=%s xi=%s oc=%s raw=%s tgt=%s need=%.2f" % [s, com, com_v, xi, oc, raw, tgt, need])
	var turn := clampf(wrapf(atan2(-dirp.x, -dirp.z) - yaw, -PI, PI), -0.35, 0.35) * 0.3
	_start_swing(s, ank, yaw + turn, dur, lift, false)

## Where foot s should land (foot centre) to catch the body `rem` s from now,
## standing on the other foot meanwhile.
func _recovery_target(s: String, rem: float) -> Vector3:
	var o := "r" if s == "l" else "l"
	var oc := center_of(o)
	var xi := capture_point()
	var zc := clamp_support(xi, [o])
	var xi_t := zc + (xi - zc) * exp(omega * rem)
	var d := xi_t - oc
	d.y = 0.0
	var dirp := d.normalized() if d.length() > 0.001 else _push_dir
	var sg := 1.0 if s == "l" else -1.0
	# land a little past the capture point so the body comes to rest over the feet
	return xi_t + dirp * 0.05 * scale + left() * sg * 0.04 * scale

## Keep a step target reachable and on the foot's own side of the stance foot.
## `cross`: a recovery step may cross over in front of the stance leg (how
## people catch a strong sideways shove once a side-step can't reach).
func _constrain(s: String, stance_c: Vector3, tgt: Vector3, cross := false) -> Vector3:
	var sg := 1.0 if s == "l" else -1.0
	var rel := tgt - stance_c
	rel.y = 0.0
	var l := rel.dot(left()) * sg
	var f := rel.dot(fwd())
	if cross and l < 0.13 * scale:
		# cross in front of the other leg, never too far over
		l = maxf(l, -0.3 * scale)
		f = maxf(f, lerpf(0.08, 0.2, clampf((0.13 * scale - l) / (0.3 * scale), 0.0, 1.0)) * scale)
	else:
		l = clampf(l, 0.13 * scale, 0.72 * scale)
	l = minf(l, 0.72 * scale)
	var mx := 0.78 * scale * clampf(strength, 0.5, 1.0)
	var v := Vector2(l, f)
	if v.length() > mx:
		v = v.normalized() * mx
	var out := stance_c + left() * sg * v.x + fwd() * v.y
	out.y = floor_y
	return out

## How far a target sits over on the wrong side of the stance foot (m, 0 = none).
func _cross_amount(s: String, stance_c: Vector3, tgt: Vector3) -> float:
	var sg := 1.0 if s == "l" else -1.0
	var l := (tgt - stance_c).dot(left()) * sg
	return maxf(0.0, 0.13 * scale - l)

# ---------------------------------------------------------------- gait

func step_time() -> float:
	var spd := Vector2(v_des.x, v_des.z).length()
	var t := lerpf(0.52, 0.33, clampf((spd - 1.1) / 2.0, 0.0, 1.0))
	return t * cadence / clampf(strength, 0.55, 1.0)

## Everyone walks a little differently.
func vary(r: RandomNumberGenerator) -> void:
	cadence = r.randf_range(0.93, 1.08)
	arm_amp = r.randf_range(0.75, 1.3)
	posture = r.randf_range(-2.5, 4.0)
	stance_w = r.randf_range(0.9, 1.15)
	_ank_w *= stance_w

func _gait_tick(dt: float, want_gait: bool) -> void:
	var st := _stance()
	if st.size() < 2:
		return
	# both feet down: double support, then the next swing
	_ds_t -= dt
	# speeding up: the body runs ahead of the feet, so step now
	if _ds_t > 0.0 and com_v.length() > 0.3:
		var ahead := (com - support_mid()).dot(com_v.normalized())
		if ahead > 0.1 * scale:
			_ds_t = 0.0
	if _ds_t > 0.0:
		return
	var spd := speed()
	if not want_gait and spd < 0.12 and _feet_together():
		gait = false
		_stable_t = 0.0
		_settle_t = 0.15
		com_v *= 0.5
		return
	_gait_step(_next)
	_next = "r" if _next == "l" else "l"

## Feet side by side under the body (a finished stop).
func _feet_together() -> bool:
	var d := center_of("l") - center_of("r")
	return absf(d.dot(fwd())) < 0.1 * scale

## Swing time of one step (the rest of the step period is double support).
func _swing_time(P: float) -> float:
	return P * lerpf(0.78, 0.97, run)

## Where foot s should land after `rem` more seconds of swing.
func _gait_target(s: String, rem: float, P: float) -> Vector3:
	var sg := 1.0 if s == "l" else -1.0
	var v_land := com_v.move_toward(v_des, 2.6 * rem)
	var com_land := com + (com_v + v_land) * 0.5 * rem
	var spd := Vector2(v_land.x, v_land.z).length()
	var dir := v_land.normalized() if spd > 0.05 else fwd()
	var side := dir.cross(Vector3.UP).normalized() * -1.0   # left of travel
	var W := lerpf(0.17, 0.1, run) * scale
	var stopping := Vector2(v_des.x, v_des.z).length() < 0.12 and spd < 0.45
	var ahead := 0.0 if stopping else spd * P * 0.45
	var tgt := com_land + dir * ahead + side * sg * W * 0.5
	# never cross over or overreach from the stance foot
	var o := "r" if s == "l" else "l"
	var oc := center_of(o)
	var rel := tgt - oc
	rel.y = 0.0
	var lat := rel.dot(side) * sg
	if lat < 0.08 * scale:
		rel += side * sg * (0.08 * scale - lat)
	var mx := lerpf(0.85, 1.2, run) * scale
	if rel.length() > mx:
		rel = rel.normalized() * mx
	tgt = oc + rel
	tgt.y = floor_y
	return tgt

func _gait_step(s: String) -> void:
	var o := "r" if s == "l" else "l"
	var P := step_time()
	# a hurt leg is put down sooner and carries the body for less time
	P *= 1.0 - float(limp[o]) * 0.3
	var Tsw := _swing_time(P)
	var tgt_c := _gait_target(s, Tsw, P)
	var fy := yaw if yaw_des == null else lerp_angle(yaw, float(yaw_des), 0.6)
	var ank := tgt_c - Basis(Vector3.UP, fy) * (_center_off[s] as Vector3)
	ank.y = floor_y + (_rest_ank[s] as Vector3).y
	var spd := speed()
	var lift: float = lerpf(0.045, 0.2, run) * clampf(0.4 + spd / 1.3, 0.4, 1.0) * scale * (1.0 - float(limp[s]) * 0.5)
	_start_swing(s, ank, fy, Tsw, lift, true)
	feet[s].period = P
	steps_taken += 1
	_ds_t = P - Tsw

func _start_swing(s: String, tgt: Vector3, fy: float, dur: float, lift: float, is_gait: bool) -> void:
	var f: Dictionary = feet[s]
	if debug:
		print("  SWING s=%s from %s to %s dur %.2f gait %s stable_t %.2f" % [s, f.p, tgt, dur, is_gait, _stable_t])
	f.swing = true
	f.p0 = f.p
	f.tgt = tgt
	f.u = 0.0
	f.dur = maxf(dur, 0.12)
	f.lift = lift
	f.gait = is_gait
	f.settle = false
	f.yaw0 = f.yaw
	f.yaw1 = fy

func _update_swing(dt: float) -> void:
	for s in ["l", "r"]:
		var f: Dictionary = feet[s]
		f.land_t = float(f.land_t) + dt
		if not f.swing:
			continue
		var u0: float = f.u
		f.u = minf(1.0, u0 + dt / float(f.dur))
		var u: float = f.u
		# keep aiming at where the body will be, until the foot is committed
		if bool(f.get("settle", false)) and deficit > 0.025 * scale and u < 0.6:
			f.settle = false    # the calm step turns into a catch
		if u < 0.6 and not f.gait and not bool(f.get("settle", false)):
			var o2 := "r" if s == "l" else "l"
			if not feet[o2].swing:
				var rem2 := float(f.dur) * (1.0 - u)
				var tg := _constrain(s, center_of(o2), _recovery_target(s, rem2))
				var ank2 := tg - Basis(Vector3.UP, float(f.yaw1)) * (_center_off[s] as Vector3)
				ank2.y = (f.tgt as Vector3).y
				f.tgt = (f.tgt as Vector3).lerp(ank2, 0.5)
		if u < 0.7 and f.gait:
			var rem := float(f.dur) * (1.0 - u)
			var tgt_c := _gait_target(s, rem, float(f.get("period", f.dur)))
			var ank := tgt_c - Basis(Vector3.UP, float(f.yaw1)) * (_center_off[s] as Vector3)
			ank.y = (f.tgt as Vector3).y
			f.tgt = (f.tgt as Vector3).lerp(ank, 0.3)
		var h := u * u * (3.0 - 2.0 * u)
		var p: Vector3 = (f.p0 as Vector3).lerp(f.tgt, h)
		var us := u
		if f.gait and run > 0.01:
			# running: the heel kicks up early, then the shin swings through
			us = pow(u, lerpf(1.0, 0.65, run))
		p.y = (f.tgt as Vector3).y + float(f.lift) * pow(sin(us * PI), 0.85)
		f.p = p
		f.yaw = lerp_angle(float(f.yaw0), float(f.yaw1), h)
		if u >= 1.0:
			if debug:
				print("  LAND s=%s p=%s com=%s v=%s xi=%s" % [s, f.tgt, com, com_v, capture_point()])
			f.swing = false
			f.p = f.tgt
			f.land_t = 0.0
			_land(s)

## A foot just landed: report it, and let a wet floor take it away.
func _land(s: String) -> void:
	var f: Dictionary = feet[s]
	var spd := com_v.length()
	if on_step.is_valid():
		on_step.call(f.p, s, spd)
	if not grip_at.is_valid() or _slip_cd > 0.0:
		return
	var grip := clampf(float(grip_at.call(f.p)), 0.0, 1.0)
	if grip >= 0.88:
		return
	# how badly it goes depends on how slick it is and how fast the body is
	var sev := (1.0 - grip) * clampf(spd / 1.9, 0.12, 1.25)
	if sev < 0.10:
		return
	# not every step on a wet patch slips; the foot has to land badly too
	var roll := absf(fmod(sin(_clock * 91.7 + float(steps_taken) * 2.3) * 43758.5453, 1.0))
	if roll > clampf(sev * 1.25, 0.0, 0.95):
		return
	# the foot shoots out from under the body, in the direction it was going
	var dir := com_v.normalized() if spd > 0.1 else fwd()
	var d := (0.10 + 0.17 * clampf(sev, 0.0, 1.0)) * scale
	var p_from: Vector3 = f.p
	var p_to := p_from + Vector3(dir.x, 0.0, dir.z) * d
	p_to.y = p_from.y
	f.p = p_to
	f.tgt = p_to
	# the body keeps its momentum but loses the support it expected, and the
	# slip twists it a little (people never go straight down on a slip)
	slip_t = maxf(slip_t, 0.30 + 0.25 * clampf(sev, 0.0, 1.0))
	_slip_cd = 0.35
	slips += 1
	var side := fwd().cross(Vector3.UP)
	yaw_v += (1.0 if roll > 0.5 else -1.0) * 0.45 * sev
	com_v += side * (0.12 if roll > 0.5 else -0.12) * sev
	if on_slip.is_valid():
		on_slip.call(p_to, sev, s)

func _update_drop(dt: float) -> void:
	# hips low enough that every planted foot is reachable
	var b := basis()
	var o := com - b * _hc
	var want := 0.0
	for s in ["l", "r"]:
		var f: Dictionary = feet[s]
		if gait and f.swing:
			continue    # a swinging foot is carried, it doesn't pull the hips down
		var hip: Vector3 = o + b * (_thigh_piv[s] as Vector3)
		var ank: Vector3 = f.p if not f.swing else f.tgt
		var dh := Vector2(hip.x - ank.x, hip.z - ank.z).length()
		var r := _leg_len * 0.99
		if gait:
			# a trailing foot rolls onto its toes, a leading one strikes with
			# the heel: both reach further than a flat foot
			var ahead := (center_of(s) - com).dot(fwd())
			r += 0.085 * scale * clampf(-ahead / (0.3 * scale), 0.0, 1.0) + 0.035 * scale * clampf(ahead / (0.3 * scale), 0.0, 1.0)
		var hy := ank.y + sqrt(maxf(r * r - dh * dh, 0.0))
		want = minf(want, hy - hip.y)
	want = minf(want - _rest_need, 0.0)
	var spd := Vector2(com_v.x, com_v.z).length()
	want -= clampf(spd * 0.012, 0.0, 0.035) * (1.0 - float(gait) * 0.7) + run * 0.04 * clampf(spd / 2.5, 0.0, 1.0)
	want -= (1.0 - strength) * 0.07
	want = maxf(want, -0.32 * scale)
	# crouching: the hips go down on purpose (knees bend, the IK follows)
	var cr := _crouch_s * _crouch_s * (3.0 - 2.0 * _crouch_s)
	want = minf(want, -cr * 0.42 * scale * (0.6 if gait else 1.0))
	# critically damped follow (fast down, slower up)
	var w := 22.0 if want < _drop else (16.0 if gait else 9.0)
	_drop_v += (w * w * (want - _drop) - 2.0 * w * _drop_v) * dt
	_drop += _drop_v * dt
	_drop = clampf(_drop, -0.48 * scale, 0.02)

# ---------------------------------------------------------------- output

## Person-space ankle targets and foot orientations for the leg IK.
func foot_targets(node_xf: Transform3D) -> Dictionary:
	var inv := node_xf.affine_inverse()
	var out := {}
	var f_w := fwd()
	for s in ["l", "r"]:
		var f: Dictionary = feet[s]
		var p: Vector3 = f.p
		var pitch := 0.0
		if f.swing:
			var u: float = f.u
			if f.gait:
				# toe-off, then toes up for the heel strike
				pitch = lerpf(-22.0, 0.0, clampf(u / 0.3, 0.0, 1.0)) + 12.0 * clampf((u - 0.55) / 0.45, 0.0, 1.0) * (1.0 - run * 0.5)
			else:
				pitch = 6.0 * sin(u * PI)
		elif gait:
			# heel strike flattens; a foot left behind peels its heel up
			var land: float = f.land_t
			pitch = 12.0 * (1.0 - run * 0.5) * clampf(1.0 - land / 0.12, 0.0, 1.0)
			var behind := (com - center_of(s)).dot(f_w)
			# toe-off starts while both feet are still down
			var hl := clampf((behind - 0.08 * scale) / (0.28 * scale), 0.0, 1.0)
			pitch -= 32.0 * hl * hl * (3.0 - 2.0 * hl)
		var sg := 1.0 if s == "l" else -1.0
		var fb := Basis(Vector3.UP, float(f.yaw)) * Basis(Vector3.UP, -sg * deg_to_rad(6.0))
		if pitch < 0.0:
			# heel lift pivots about the toes: the ankle rises
			var toe := _foot_len * 0.62
			p += Vector3.UP * sin(deg_to_rad(-pitch)) * toe
		fb = fb * Basis(Vector3.RIGHT, deg_to_rad(pitch))
		out[s] = {"p": inv * p, "b": inv.basis * fb, "swing": f.swing, "u": f.u if f.swing else 0.0}
	return out

## Additive whole-body layer (degrees, Rig.from_deg format) for the animator.
func body_layer() -> Dictionary:
	var b_inv := basis().inverse()
	var a_l: Vector3 = b_inv * com_a      # x = left, z = back
	var v_l: Vector3 = b_inv * com_v
	var spd := Vector2(v_l.x, v_l.z).length()
	var fwd_spd := -v_l.z
	# lean with the acceleration (the body tips over the feet) and into speed
	var pitch := rad_to_deg(atan2(a_l.z, G)) * 0.9 - clampf(fwd_spd, 0.0, 4.0) * (2.0 + run * 2.5)
	var roll := -rad_to_deg(atan2(-a_l.x, G)) * 0.7
	pitch = clampf(pitch, -24.0, 20.0)
	roll = clampf(roll, -14.0, 14.0)
	# stride: pelvis turns with the swinging leg, chest counters, arms swing
	var sw := 0.0  # +1 when the left leg is forward
	var bob := 0.0
	var land_dip := 0.0
	for s in ["l", "r"]:
		var f: Dictionary = feet[s]
		if f.swing and f.gait:
			var u: float = f.u
			var sg := 1.0 if s == "l" else -1.0
			sw += sg * sin((u - 0.5) * PI)
			bob += sin(u * PI)
		elif f.gait:
			# a foot that just took weight compresses the stride a touch
			land_dip += clampf(1.0 - float(f.land_t) / 0.14, 0.0, 1.0)
	land_dip = land_dip / 2.0
	var stride := clampf(spd / 1.4, 0.0, 1.6)
	# the hurt leg makes the gait lopsided: weight shifts onto the good side,
	# the hip drops, the trunk lists and the arms swing less to keep balance
	var lim_l := float(limp.l)
	var lim_r := float(limp.r)
	var lw := maxf(lim_l, lim_r)
	var ls := lim_l - lim_r
	var turn := clampf(_turn_s, -3.0, 3.0)
	var pel_yaw := -sw * 5.5 * stride
	var arm := 18.0 * stride * (1.0 + run * 0.6) * arm_amp * (1.0 - lw * 0.35)
	var arm_s := _arm_sw
	var elbow := lerpf(12.0, 75.0, run) * clampf(stride, 0.0, 1.0)
	var d := {
		"root_pos": Vector3(-sw * 0.012 * stride - ls * 0.045, _drop + (bob * 0.012 - land_dip * 0.018) * stride * (1.0 + run), 0.0),
		"root": Vector3(pitch * 0.55, pel_yaw, roll * 0.6 + sw * 2.0 * stride + ls * 4.5 + turn * 3.0),
		"torso": Vector3(pitch * 0.45 - posture - (1.0 - clampf(strength, 0.0, 1.0)) * 14.0 - lw * 3.0 - land_dip * 1.5, -pel_yaw * 2.1 - turn * 1.4, roll * 0.4 + sw * 1.4 * stride - ls * 3.0 + turn * 1.8),
		"head": Vector3(-pitch * 0.5 + lw * 1.5, pel_yaw * 0.6 + turn * 2.2, -roll * 0.5 - sw * 1.2 * stride - ls * 1.5),
		"upperarm_l": Vector3(-arm_s * arm, 0.0, -sw * 2.2 * stride),
		"upperarm_r": Vector3(arm_s * arm, 0.0, -sw * 2.2 * stride),
		"forearm_l": Vector3(elbow + maxf(0.0, -sw) * arm * 0.65, 0.0, 0.0),
		"forearm_r": Vector3(elbow + maxf(0.0, sw) * arm * 0.65, 0.0, 0.0),
		"hand_l": Vector3(-sw * 5.0 * stride, 0.0, 0.0),
		"hand_r": Vector3(sw * 5.0 * stride, 0.0, 0.0),
	}
	# crouch: chest over the knees, head up to keep looking ahead; the
	# arms come in front of the body
	var cr := _crouch_s * _crouch_s * (3.0 - 2.0 * _crouch_s)
	if cr > 0.001:
		d["root"] += Vector3(-16.0, 0.0, 0.0) * cr
		d["torso"] += Vector3(-18.0, 0.0, 0.0) * cr
		d["head"] += Vector3(22.0, 0.0, 0.0) * cr
		for a in ["l", "r"]:
			var sg := 1.0 if a == "l" else -1.0
			d["upperarm_" + a] += Vector3(28.0, 0.0, sg * 6.0) * cr
			d["forearm_" + a] += Vector3(40.0, 0.0, 0.0) * cr
	# cower: forearms up around the head, chin down, shoulders hunched
	var cv := _cower_s * _cower_s * (3.0 - 2.0 * _cower_s)
	if cv > 0.001:
		var tr := sin(_clock * 23.0 + _flail_phase) * 1.6 * cv    # trembling
		d["torso"] += Vector3(-12.0, 0.0, 0.0) * cv
		d["head"] += Vector3(-30.0 + tr, 0.0, 0.0) * cv
		for a in ["l", "r"]:
			var sg := 1.0 if a == "l" else -1.0
			d["upperarm_" + a] = d["upperarm_" + a].lerp(Vector3(95.0 + tr, 0.0, -sg * 18.0), cv)
			d["forearm_" + a] = d["forearm_" + a].lerp(Vector3(128.0, 0.0, 0.0), cv)
	# losing balance: the arms react to which way the body is going --
	# falling back they reach forward, falling forward they come up to
	# brace, sideways the arm on the falling side reaches out and down
	# while the other one goes up as a counterweight. Each arm moves a
	# little on its own (no symmetric T-pose).
	var fl := _flail
	if fl > 0.01:
		var dl := _flail_dir
		var back := clampf(dl.z, -1.0, 1.0)
		var wb := maxf(0.0, back)
		var wf := maxf(0.0, -back)
		var side := clampf(dl.x, -1.0, 1.0)        # + = falling toward its left
		var ws := absf(side)
		var tt := _clock + _flail_phase
		for a in ["l", "r"]:
			var sg := 1.0 if a == "l" else -1.0
			var low := side * sg > 0.0              # this arm is on the falling side
			var wob := sin(tt * (9.0 + sg * 1.7)) * 9.0 * fl
			var flex := 62.0 * wb + 48.0 * wf + (12.0 if low else 6.0) * ws + wob
			var abd := 22.0 * wb + 18.0 * wf + (48.0 if low else 82.0) * ws
			var elb := 32.0 * wb + 28.0 * wf + (18.0 if low else 42.0) * ws
			d["upperarm_" + a] += Vector3(flex, 0.0, sg * abd) * fl
			d["forearm_" + a] += Vector3(elb, 0.0, 0.0) * fl
		d["head"] += Vector3(-8.0 * back, 0.0, side * 10.0) * fl
		d["torso"] += Vector3(0.0, 0.0, side * 7.0) * fl
	return d

## Speed over the ground (m/s).
func speed() -> float:
	return Vector2(com_v.x, com_v.z).length()

func any_swing() -> bool:
	return feet["l"].swing or feet["r"].swing
