extends RefCounted
## The brain of a standing person.
##
## Calm, it wanders the arena. Gunfire, a round snapping past, someone
## getting shot or dropping dead nearby, or being hit itself raise its alarm.
## Alarmed, what it does depends on who it is:
##
##   smart (most people): finds real cover -- a spot behind a prop that the
##     shooter can't see -- runs there hunched over, crouches behind it, peeks
##     out now and then, and moves to new cover when it gets flanked or shot.
##   panicky: the same, but cowers with its arms over its head, bolts more and
##     rarely peeks; a really scared one just runs.
##   tough: peeks often and longer, moves cover less, walks rather than runs
##     when lightly hurt.
##   dumb (a few people): one bad habit each -- freezes in the open with its
##     hands up, runs straight away in the open, hides on the wrong side of
##     the box, runs around in circles, or walks up to see what's going on.
##
## Cover is found from the shooter's point of view: a fan of rays from the
## shooter's eye finds the props; the far side of each prop is a hiding spot
## if a ray to a crouched head there is blocked. The list is shared by
## everyone and refreshed when the shooter moves.
##
## The brain only sets the locomotion's wishes (v_des, yaw_des, run, crouch,
## cower, duck) and where the head looks; balance, gait, limp and injuries
## all come from the body.

const WALK_SPEED := Vector2(0.9, 1.45)
const RUN_SPEED := Vector2(2.6, 3.3)
const ARENA := 20.0
const LOOK := 1.8               # m ahead the rays probe for walls
const CROUCH_HEAD := 0.92       # m: head height crouched behind cover
const STAND_HEAD := 1.6
const DUMB_STYLES := ["freeze", "run_open", "wrong_side", "circles", "curious"]

# ---- shared world knowledge (static: one per game)
static var _events: Array = []          # [{kind, a, b, t, loud}]
static var _serial := 0
static var _cover_cache: Array = []
static var _cover_eye := Vector3(1e9, 0, 0)
static var _cover_t := -99.0
static var _claims: Dictionary = {}     # instance id -> Vector3 (claimed cover spot)

## A shot from `from` toward `to` (the round's path).
static func now() -> float:
	return float(Engine.get_physics_frames()) / float(Engine.physics_ticks_per_second)

static func _push(e: Dictionary) -> void:
	_serial += 1
	e.n = _serial
	e.t = now()
	_events.append(e)

static func report_shot(from: Vector3, to: Vector3) -> void:
	_push({"kind": "shot", "a": from, "b": to})
	_trim()

## A loud noise (explosion) at `pos` heard out to `radius`.
static func report_noise(pos: Vector3, radius: float) -> void:
	_push({"kind": "noise", "a": pos, "b": pos, "loud": radius})
	_trim()

## Someone was hit / died at `pos` (others see it).
static func report_casualty(pos: Vector3, died: bool) -> void:
	_push({"kind": "death" if died else "hurt", "a": pos, "b": pos})
	_trim()

static func _trim() -> void:
	while _events.size() > 64:
		_events.pop_front()

## Event log access for systems that only need what happened since they
## last looked (the ambient crowd director).
static func latest_serial() -> int:
	return _serial

static func events_since(n: int) -> Array:
	var out: Array = []
	for e in _events:
		if int(e.n) > n:
			out.append(e)
	return out

# ---- this person
var p                           # the person
var mode := "idle"              # idle | walk | flee | cover | hide | peek | freeze | circles | curious
var t := 0.0                    # time left in the current mode
var goal := Vector3.ZERO
var threat := Vector3.ZERO      # where the danger is (shooter's eye, world)
var threat_known := false
var alarm := 0.0                # 0 calm .. 1 under fire
var fear := 0.0
var smart := 1.0                # 0..1: how well it picks / uses cover
var dumb_style := ""            # one bad habit for dumb people ("" = smart)
var bravery := 0.5
var look_point = null           # world point the head looks at (null = default)
var cover = null                # current cover spot {pos, low, obstacle}
var _walk_spd := 1.2
var _run_spd := 3.0
var _steer := Vector3.ZERO
var _stuck_t := 0.0
var _seen_n := 0                # last event handled
var _think := 0.0
var _peek_t := 0.0
var _exposed_t := 0.0
var _relocate_cd := 0.0
var _circle_c := Vector3.ZERO
var _circle_a := 0.0
var _waypoint = null
var _calm_t := 0.0
var _last_hit_t := -99.0
var _clock_me := 0.0
var _spot_scan := 0.0
var _flinch_cd := 0.0
var _chat_cd := 0.0             # throttle for spoken alarm lines
var _idle_chat_t := 8.0         # countdown to the next idle line
# calm liveliness: what an idle person is glancing at / turning toward, and a
# sideways glance now and then while walking
var _idle_look_t := 0.0         # countdown to the next idle glance
var _idle_look_pt = null        # world point looked at while idle (null = the camera)
var _idle_turn := false         # turn the body toward that point this idle
var _walk_glance_t := 0.0       # countdown to the next glance while walking
var _glance_until := -1.0       # clock until which a walk glance is held
var _glance_side := 1.0
var _stride := 1.0              # per-walk pace variety
var log_modes: Array = []       # [time, mode] for tests

func _init(person) -> void:
	p = person
	t = p.rng.randf_range(0.4, 2.6)
	_walk_spd = p.rng.randf_range(WALK_SPEED.x, WALK_SPEED.y)
	_run_spd = p.rng.randf_range(RUN_SPEED.x, RUN_SPEED.y) * (1.06 if p.personality == "panicky" else 1.0)
	_walk_glance_t = p.rng.randf_range(1.2, 3.5)
	# who is this: most people are sensible, about one in four has a bad habit
	if p.rng.randf() < 0.26:
		smart = p.rng.randf_range(0.0, 0.3)
		dumb_style = DUMB_STYLES[p.rng.randi() % DUMB_STYLES.size()]
	else:
		smart = p.rng.randf_range(0.65, 1.0)
	match p.personality:
		"tough": bravery = p.rng.randf_range(0.7, 1.0)
		"panicky": bravery = p.rng.randf_range(0.0, 0.25)
		_: bravery = p.rng.randf_range(0.35, 0.7)
	_seen_n = _serial
	_chat_cd = p.rng.randf_range(0.5, 2.0)
	_idle_chat_t = p.rng.randf_range(8.0, 20.0)

## Force a type (tests / reel): "smart" or one of DUMB_STYLES.
func set_style(style: String) -> void:
	if style == "smart":
		smart = 0.95
		dumb_style = ""
	else:
		smart = 0.1
		dumb_style = style

func on_hit(dir: Vector3, dmg: float) -> void:
	fear += dmg * float(p.traits.flee)
	_last_hit_t = _clock_me
	var flat := Vector3(dir.x, 0.0, dir.z)
	if not threat_known:
		threat = p.global_position - (flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD) * 12.0 + Vector3.UP * 1.6
	var cam = _shooter_eye()
	if cam != null:
		threat = cam
		threat_known = true
	alarm = 1.0
	report_casualty(p.global_position, false)
	# hit in cover: this spot is no good
	if mode in ["hide", "peek"]:
		_relocate_cd = 0.0
		cover = null
		if fear > 45.0 and bravery < 0.4:
			_set_mode("flee", p.rng.randf_range(3.0, 5.0))
		else:
			_set_mode("cover", 0.0)
	elif mode in ["idle", "walk", "curious"]:
		_react()

## Floating speech bubble via the person's callouts (no-op when it can't talk).
func _say(text: String, kind := "idle") -> void:
	if p == null or p.dead or p.out_cold:
		return
	if p.has_method("say_bark"):
		p.say_bark(text, kind)

## A foot went out from under this person on blood.
func on_slip(severity: float) -> void:
	fear += severity * 5.0
	_flinch_cd = 0.0
	p.loco.duck = maxf(float(p.loco.duck), 0.25 * severity)
	# a bad slip in the open makes a sensible person want cover
	if severity > 0.5 and smart > 0.45 and mode in ["idle", "walk", "curious", "circles"] and p.rng.randf() < 0.5:
		_set_mode("cover", 0.0)

# ================================================================ tick

func tick(dt: float) -> void:
	_clock_me += dt
	var lo = p.loco
	fear = maxf(0.0, fear - dt * 3.0)
	_flinch_cd = maxf(0.0, _flinch_cd - dt)
	_relocate_cd = maxf(0.0, _relocate_cd - dt)
	_chat_cd = maxf(0.0, _chat_cd - dt)
	_idle_look_t -= dt
	_walk_glance_t -= dt
	# sparse idle chatter, only for someone near the camera and out of danger
	if mode == "idle" and alarm < 0.2 and not p.dead and not p.out_cold:
		_idle_chat_t -= dt
		if _idle_chat_t <= 0.0:
			_idle_chat_t = p.rng.randf_range(14.0, 30.0)
			var eye = _shooter_eye()
			if eye != null and eye.distance_to(p.global_position) < 20.0 and p.rng.randf() < 0.6:
				_say(["Did you hear that?", "I wonder what's going on.", "Quiet today...", "Hello?", "Who's there?"][p.rng.randi() % 5], "idle")
	t -= dt
	_perceive()
	if alarm > 0.0 and mode in ["hide", "peek"]:
		alarm = maxf(0.0, alarm - dt * 0.025)
	elif alarm > 0.0:
		alarm = maxf(0.0, alarm - dt * 0.04)
	var me: Vector3 = p.global_position
	var want := Vector3.ZERO
	var spd := 0.0
	var face = null           # yaw to face while standing still
	lo.crouch = 0.0
	lo.cower = 0.0
	look_point = threat if threat_known and alarm > 0.15 else null
	match mode:
		"idle":
			# calm idle is not a statue: look around, now and then shift the
			# body toward whatever caught the eye (or glance at the player)
			if alarm < 0.15:
				if _idle_look_t <= 0.0:
					_pick_idle_look()
				if _idle_look_pt != null:
					look_point = _idle_look_pt
					if _idle_turn:
						face = _yaw_to(_idle_look_pt)
			if t <= 0.0:
				_pick_goal()
		"walk":
			var to := goal - me
			to.y = 0.0
			if to.length() < 0.7 or t <= 0.0:
				_set_mode("idle", p.rng.randf_range(1.0, 3.8))
			else:
				want = to.normalized()
				spd = _walk_spd * _stride
				# a glance to the side while walking
				if _walk_glance_t <= 0.0:
					_walk_glance_t = p.rng.randf_range(2.2, 5.5)
					_glance_until = _clock_me + p.rng.randf_range(0.6, 1.2)
					_glance_side = 1.0 if p.rng.randf() < 0.5 else -1.0
				if alarm < 0.15 and _clock_me < _glance_until:
					var side: Vector3 = Vector3.UP.cross(want) * _glance_side
					look_point = me + want * 2.5 + side * 6.0 + Vector3.UP * 1.6
		"flee":
			var away := me - threat
			away.y = 0.0
			if away.length() < 0.01:
				away = -p.global_transform.basis.z
			want = away.normalized()
			spd = _run_spd
			lo.crouch = 0.15
			if p.personality == "panicky":
				lo.cower = 0.25
			look_point = null
			if t <= 0.0:
				if dumb_style == "" and alarm > 0.3:
					_set_mode("cover", 0.0)
				else:
					_set_mode("walk", 6.0)
					goal = _clamp_arena(me + want * p.rng.randf_range(3.0, 6.0))
		"cover":
			# on the way to cover: hunched run
			if cover == null:
				cover = _find_cover()
				if cover == null:
					_set_mode("flee", p.rng.randf_range(2.0, 4.0))
					_drive(dt, me, Vector3.ZERO, 0.0, null)
					return
			var tgt: Vector3 = cover.pos
			if _waypoint != null:
				var tw: Vector3 = _waypoint
				if Vector2(tw.x - me.x, tw.z - me.z).length() < 0.6 or not _blocked(me, tgt):
					_waypoint = null
				else:
					tgt = tw
			var to := tgt - me
			to.y = 0.0
			if to.length() < 0.45 and _waypoint == null:
				_set_mode("hide", p.rng.randf_range(2.0, 5.0) * lerpf(1.6, 0.7, bravery))
			else:
				want = to.normalized()
				spd = _run_spd if to.length() > 1.2 else maxf(1.0, to.length() * 1.6)
				lo.crouch = 0.3 * smart
				look_point = null if to.length() > 2.5 else threat
			if t < -12.0:
				cover = null       # can't get there: think again
				t = 0.0
		"hide", "peek":
			var hidden_low := mode == "hide"
			var c: Dictionary = cover if cover != null else {}
			if c.is_empty():
				_set_mode("cover", 0.0)
			else:
				var hold: Vector3 = c.pos
				var off := hold - me
				off.y = 0.0
				if off.length() > 0.35:
					want = off.normalized()
					spd = clampf(off.length() * 2.0, 0.4, 1.2)
				var low: bool = c.low
				if hidden_low:
					lo.crouch = 1.0 if low else 0.45
					if p.personality == "panicky" or fear > 40.0:
						lo.cower = clampf(0.5 + (1.0 - bravery) * 0.5, 0.0, 1.0)
				else:
					lo.crouch = 0.12 if low else 0.25
				face = _yaw_to(threat)
				_peek_t -= dt
				if hidden_low and t <= 0.0 and alarm > 0.05:
					# time to have a look
					if p.rng.randf() < 0.25 + bravery * 0.6 - (0.3 if p.personality == "panicky" else 0.0):
						_set_mode("peek", p.rng.randf_range(0.7, 1.4) * lerpf(0.8, 2.0, bravery) * (2.0 if dumb_style != "" else 1.0))
					else:
						t = p.rng.randf_range(2.0, 4.0)
				elif not hidden_low and t <= 0.0:
					_set_mode("hide", p.rng.randf_range(2.5, 6.0) * lerpf(1.5, 0.6, bravery))
				# flanked: the shooter can see me while I'm meant to be hidden
				_spot_scan -= dt
				if hidden_low and _spot_scan <= 0.0:
					_spot_scan = 0.35
					if _visible_from_threat(me + Vector3.UP * (CROUCH_HEAD if low else STAND_HEAD)):
						_exposed_t += 0.35
					else:
						_exposed_t = 0.0
					if _exposed_t > lerpf(1.6, 0.5, smart) and _relocate_cd <= 0.0:
						_relocate_cd = 3.0
						_exposed_t = 0.0
						_release()
						cover = null
						_set_mode("cover", 0.0)
				# calm again: stand up and go about
				if alarm <= 0.05:
					_release()
					cover = null
					_set_mode("idle", p.rng.randf_range(1.0, 3.0))
		"freeze":
			# dumb: hands up, rooted to the spot
			lo.cower = 0.8
			lo.crouch = 0.2
			face = _yaw_to(threat)
			if t <= 0.0:
				if p.rng.randf() < 0.5:
					_set_mode("run_open", p.rng.randf_range(3.0, 6.0))
				else:
					t = p.rng.randf_range(2.0, 4.0)
			if alarm <= 0.05:
				_set_mode("idle", 2.0)
		"run_open":
			# dumb: runs straight away, never mind cover
			var away := me - threat
			away.y = 0.0
			want = away.normalized() if away.length() > 0.01 else -p.global_transform.basis.z
			spd = _run_spd
			lo.cower = 0.35
			look_point = threat if p.rng.randf() < 0.02 else null
			if t <= 0.0:
				_set_mode("freeze" if dumb_style == "freeze" else "idle", p.rng.randf_range(2.0, 4.0))
		"circles":
			# dumb: running round in a panic
			_circle_a += dt * _run_spd / 2.2
			var cp := _circle_c + Vector3(cos(_circle_a), 0.0, sin(_circle_a)) * 2.2
			var to := cp - me
			to.y = 0.0
			want = to.normalized() if to.length() > 0.05 else Vector3.FORWARD
			spd = _run_spd * 0.85
			lo.cower = 0.6
			look_point = null
			if t <= 0.0:
				_set_mode("freeze", p.rng.randf_range(1.5, 3.0))
		"curious":
			# dumb: walks toward the noise to see what's going on
			var to := threat - me
			to.y = 0.0
			if to.length() > 4.0 and t > 0.0:
				want = to.normalized()
				spd = _walk_spd * 0.8
			else:
				face = _yaw_to(threat)
			if t <= -4.0:
				_set_mode("idle", 2.0)
	_drive(dt, me, want, spd, face)

func _drive(dt: float, me: Vector3, want: Vector3, spd: float, face) -> void:
	var lo = p.loco
	# hurt: can't run like that
	var hurt: float = maxf(float(lo.limp.l), float(lo.limp.r))
	if p.blood < 0.8 or hurt > 0.4:
		spd = minf(spd, 1.5)
	if lo.crouch > 0.6:
		spd = minf(spd, 1.0)
	if want == Vector3.ZERO or spd <= 0.0:
		lo.v_des = Vector3.ZERO
		lo.yaw_des = face
		lo.run = 0.0
		_stuck_t = 0.0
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
	# stuck against something: think again
	if lo.speed() < 0.15:
		_stuck_t += dt
		if _stuck_t > 2.0:
			_stuck_t = 0.0
			if mode == "cover":
				cover = null
				_release()
			elif mode in ["walk", "idle"]:
				_pick_goal()
			else:
				_set_mode("idle", 0.5)
	else:
		_stuck_t = 0.0

func _set_mode(m: String, dur: float) -> void:
	mode = m
	t = dur
	if m == "idle":
		_idle_look_t = 0.0
		_idle_look_pt = null
		_idle_turn = false
	if m == "circles":
		_circle_c = p.global_position + (p.global_transform.basis.x as Vector3) * 2.2
		_circle_a = atan2(-p.global_transform.basis.x.z, -p.global_transform.basis.x.x)
	log_modes.append([_clock_me, m])
	if log_modes.size() > 64:
		log_modes.pop_front()

## Choose what to do when danger starts.
func _react() -> void:
	if _chat_cd <= 0.0 and p.rng.randf() < 0.7:
		_chat_cd = p.rng.randf_range(1.8, 3.5)
		_say(["Take cover!", "Get down!", "Where's that coming from?!", "Did you hear that?", "What the—!"][p.rng.randi() % 5], "alarm")
	if dumb_style != "":
		match dumb_style:
			"freeze": _set_mode("freeze", p.rng.randf_range(2.5, 5.0))
			"run_open": _set_mode("run_open", p.rng.randf_range(4.0, 7.0))
			"circles": _set_mode("circles", p.rng.randf_range(3.0, 6.0))
			"curious": _set_mode("curious", p.rng.randf_range(5.0, 9.0))
			"wrong_side": _set_mode("cover", 0.0)
		return
	if p.personality == "panicky" and fear > 30.0 and p.rng.randf() < 0.5:
		_set_mode("flee", p.rng.randf_range(1.5, 3.0))
		if _chat_cd <= 0.0:
			_chat_cd = p.rng.randf_range(1.5, 3.0)
			_say("Run!", "alarm")
		return
	_set_mode("cover", 0.0)

# ================================================================ perception

func _shooter_eye():
	if not p.is_inside_tree():
		return null
	var cam: Camera3D = p.get_viewport().get_camera_3d()
	return cam.global_position if cam != null else null

func _perceive() -> void:
	var me: Vector3 = p.global_position
	var head := me + Vector3.UP * 1.55
	for e in _events:
		if int(e.n) <= _seen_n:
			continue
		if e.kind in ["hurt", "death"] and (e.a as Vector3).distance_to(me) < 0.5:
			continue    # that was me
		var a: Vector3 = e.a
		var b: Vector3 = e.b
		var dist := Vector2(a.x - me.x, a.z - me.z).length()
		var raise := 0.0
		match e.kind:
			"shot":
				# gunfire is heard across the whole arena; a round snapping
				# past the head is terrifying
				raise = 0.5 if dist < 30.0 else 0.2
				var near := _seg_dist(head, a, b)
				if near < 1.1:
					raise = 1.0
					fear += 12.0 * (1.1 - near)
					_flinch(b - a)
				threat = a
				threat_known = true
			"noise":
				if dist < 0.5:
					continue    # a noise at my own feet is my own voice
				raise = clampf(float(e.loud) * 2.5 / maxf(dist, 1.0), 0.2, 1.0)
				if not threat_known:
					threat = _shooter_eye() if _shooter_eye() != null else a
					threat_known = true
				if dist < float(e.loud) * 2.0:
					_flinch(me - a)
			"hurt", "death":
				if dist < 12.0 and dist > 0.5:
					raise = 0.7 if e.kind == "death" else 0.5
					fear += (14.0 if e.kind == "death" else 6.0) * (1.0 - dist / 12.0) * (1.6 - bravery)
					if e.kind == "death" and _chat_cd <= 0.0 and p.rng.randf() < 0.5:
						_chat_cd = p.rng.randf_range(2.5, 5.0)
						_say(["Somebody help!", "Oh god— he's dead!", "Help! Somebody!"][p.rng.randi() % 3], "alarm")
					if not threat_known:
						var eye = _shooter_eye()
						if eye != null:
							threat = eye
							threat_known = true
		if raise > 0.0:
			var was := alarm
			alarm = maxf(alarm, raise)
			if was < 0.15 and mode in ["idle", "walk"]:
				_react()
	_seen_n = _serial
	# while alarmed keep tracking where the shooter is (people do look)
	if alarm > 0.2:
		var eye = _shooter_eye()
		if eye != null and (eye - threat).length() > 0.5 and _visible_from_threat(head, eye):
			threat = eye

func _flinch(from_dir: Vector3) -> void:
	if _flinch_cd > 0.0:
		return
	_flinch_cd = 0.8
	p.loco.duck = clampf(0.55 + (1.0 - bravery) * 0.45, 0.0, 1.0)

static func _seg_dist(pt: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var tt := clampf((pt - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return pt.distance_to(a + ab * tt)

# ================================================================ cover

func _space():
	if not p.is_inside_tree():
		return null
	return p.get_world_3d().direct_space_state

func _visible_from_threat(pt: Vector3, eye = null) -> bool:
	var sp = _space()
	if sp == null:
		return false
	var e: Vector3 = threat if eye == null else eye
	var q := PhysicsRayQueryParameters3D.create(e, pt, 1)
	return sp.intersect_ray(q).is_empty()

## All hiding spots from the shooter's current position (shared, cached).
func _cover_spots() -> Array:
	var eye: Vector3 = threat
	if _cover_eye.distance_to(eye) < 0.8 and now() - _cover_t < 3.0:
		return _cover_cache
	var sp = _space()
	if sp == null:
		return []
	var out: Array = []
	var seen := {}
	for i in 96:
		var ang := float(i) / 96.0 * TAU
		var dir := Vector3(sin(ang), 0.0, cos(ang))
		var from := Vector3(eye.x, 0.65, eye.z)
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * 36.0, 1)
		var hit: Dictionary = sp.intersect_ray(q)
		if hit.is_empty():
			continue
		var n: Vector3 = hit.normal
		if absf(n.y) > 0.5:
			continue
		var hp: Vector3 = hit.position
		# the far face of the obstacle
		var q2 := PhysicsRayQueryParameters3D.create(hp + dir * 5.0, hp + dir * 0.02, 1)
		var back: Dictionary = sp.intersect_ray(q2)
		if back.is_empty():
			continue
		var far: Vector3 = back.position
		var depth := far.distance_to(hp)
		if depth > 4.5:
			continue        # a wall of the arena, nothing behind it
		var spot := far + dir * 0.5
		spot.y = 0.0
		if absf(spot.x) > ARENA or absf(spot.z) > ARENA:
			continue
		var key := Vector2i(int(round(spot.x / 0.7)), int(round(spot.z / 0.7)))
		if seen.has(key):
			continue
		seen[key] = true
		# standing ground (not on top of something) and room to crouch
		var qd := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 2.5, spot + Vector3.DOWN * 0.5, 1)
		var gd: Dictionary = sp.intersect_ray(qd)
		if gd.is_empty() or (gd.position as Vector3).y > 0.15:
			continue
		# hidden when crouched? (the eye sees the head) -- and when standing?
		var hid_low: bool = not sp.intersect_ray(PhysicsRayQueryParameters3D.create(eye, spot + Vector3.UP * CROUCH_HEAD, 1)).is_empty()
		if not hid_low:
			continue
		var hid_high: bool = not sp.intersect_ray(PhysicsRayQueryParameters3D.create(eye, spot + Vector3.UP * STAND_HEAD, 1)).is_empty()
		# the wrong side: right in front of the same box
		var front := hp - dir * 0.55
		front.y = 0.0
		out.append({"pos": spot, "low": not hid_high, "front": front, "obstacle": hp})
	_cover_cache = out
	_cover_eye = eye
	_cover_t = now()
	return out

func _find_cover():
	# drop claims left behind by people that were freed without releasing
	for id in _claims.keys():
		if not is_instance_id_valid(int(id)):
			_claims.erase(id)
	var me: Vector3 = p.global_position
	var spots := _cover_spots()
	if spots.is_empty():
		return null
	var best = null
	var best_s := INF
	var to_threat := threat - me
	to_threat.y = 0.0
	for c in spots:
		var pos: Vector3 = c.pos
		if dumb_style == "wrong_side":
			pos = c.front
		var d: float = Vector2(pos.x - me.x, pos.z - me.z).length()
		if d > 18.0:
			continue
		var s := d
		# don't run toward the shooter to get there
		var tv := pos - me
		tv.y = 0.0
		if tv.length() > 0.01 and to_threat.length() > 0.01:
			s += maxf(0.0, tv.normalized().dot(to_threat.normalized())) * d * 1.5
		# too close to the shooter is bad cover
		var dt := Vector2(pos.x - threat.x, pos.z - threat.z).length()
		if dt < 4.0:
			s += (4.0 - dt) * 4.0
		# tall cover is better than low cover
		if c.low:
			s += 1.5
		# someone is already there
		for id in _claims:
			if id != p.get_instance_id() and (_claims[id] as Vector3).distance_to(pos) < 1.0:
				s += 8.0
		# smart people judge well; others are sloppy
		s += p.rng.randf_range(0.0, 6.0) * (1.0 - smart)
		if s < best_s:
			best_s = s
			best = c
	if best == null:
		return null
	var res: Dictionary = best.duplicate()
	if dumb_style == "wrong_side":
		res.pos = best.front
		res.low = true
	_claims[p.get_instance_id()] = res.pos
	# the straight line goes through the box: go round its side
	_waypoint = null
	if _blocked(me, res.pos):
		var ob: Vector3 = res.obstacle
		var side: Vector3 = (res.pos - ob).cross(Vector3.UP).normalized()
		var best_w = null
		var bd := INF
		for sg in [-1.0, 1.0]:
			for r in [1.4, 2.0, 2.8]:
				var w: Vector3 = (ob + res.pos) * 0.5 + side * sg * r
				w.y = 0.0
				if _blocked(me, w) or _blocked(w, res.pos):
					continue
				var dd: float = me.distance_to(w) + w.distance_to(res.pos)
				if dd < bd:
					bd = dd
					best_w = w
		_waypoint = best_w
	return res

func _release() -> void:
	_claims.erase(p.get_instance_id())

# ================================================================ wander / steering

func _pick_goal() -> void:
	var me: Vector3 = p.global_position
	for i in 8:
		var a: float = p.rng.randf() * TAU
		var r: float = p.rng.randf_range(3.0, 9.0)
		var g := _clamp_arena(me + Vector3(sin(a), 0.0, cos(a)) * r)
		if _blocked(me, g) or _crowded(g):
			continue
		goal = g
		_stride = p.rng.randf_range(0.85, 1.15)
		_walk_glance_t = p.rng.randf_range(1.2, 3.5)
		_set_mode("walk", r / maxf(_walk_spd * _stride, 0.5) * 1.3 + 2.0)
		return
	_set_mode("idle", 1.0)

## Someone already stands on / next to that spot: pick another goal instead of
## letting calm people pile up on the same point.
func _crowded(g: Vector3) -> bool:
	for o in p.get_tree().get_nodes_in_group("people"):
		if o == p or not is_instance_valid(o) or (o as Node).is_queued_for_deletion():
			continue
		if (o as Node3D).global_position.distance_squared_to(g) < 4.0:
			return true
	return false

## Pick what a calm idle person looks at next: most of the time a point off to
## the side of where it stands (sometimes turning the body to face it), now and
## then the player's camera.
func _pick_idle_look() -> void:
	_idle_look_t = p.rng.randf_range(1.2, 3.8)
	if p.rng.randf() < 0.25:
		_idle_look_pt = null
		_idle_turn = false
		return
	var fwd: Vector3 = -p.global_transform.basis.z
	var ang: float = p.rng.randf_range(-1.9, 1.9)
	var dir: Vector3 = fwd.rotated(Vector3.UP, ang)
	_idle_look_pt = p.global_position + dir * p.rng.randf_range(3.5, 7.0) + Vector3.UP * p.rng.randf_range(1.3, 1.9)
	_idle_turn = absf(ang) > 0.45 and p.rng.randf() < 0.7

func _yaw_to(pt: Vector3) -> float:
	var d: Vector3 = pt - p.global_position
	return atan2(-d.x, -d.z)

func _clamp_arena(v: Vector3) -> Vector3:
	return Vector3(clampf(v.x, -ARENA + 1.0, ARENA - 1.0), v.y, clampf(v.z, -ARENA + 1.0, ARENA - 1.0))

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
		if l < 1.2 and l > 0.01:
			sep += off / l * (1.2 - l) / 1.2
	d = d + sep * 1.3
	d.y = 0.0
	return d.normalized() if d.length() > 0.01 else want
