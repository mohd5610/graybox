extends RefCounted
## Kinematic get-up from the floor.
##
## The person's frame is moved to where the body lies (origin = where it will
## stand, -Z = the way it will face), the current ragdoll pose is captured and
## blended into a lying key, then a hand-authored sequence plays:
##   prone  (face down): push-up -> hands and knees -> half kneel -> stand
##   supine (face up):   sit up on the hands -> knees up -> deep crouch -> stand
## Hands, knees and feet are planted with two-bone IK so contacts don't slide;
## feet that change position are lifted on an arc (a step). Every key is
## grounded so the lowest point of the body touches the floor.

const Rig := preload("res://scripts/dummy/rig.gd")

const PRONE_STAND_AHEAD := 0.25    # stand point is this far ahead of the hips (toward the head)
const SUPINE_STAND_AHEAD := 0.45   # stand point is this far from the hips toward the feet

var rig
var keys: Array = []      # [{t, pose, ik: {limb: [target, pole]}, ground: bool}]
var time := 0.0
var duration := 0.0
var done := false
var missing: Dictionary = {}
var sc := 1.0            # body height scale: authored distances are for sc = 1

func _init(rig_) -> void:
	rig = rig_

static func key(t: float, d: Dictionary, ik: Dictionary = {}, ground := true) -> Dictionary:
	return {"t": t, "pose": Rig.from_deg(d), "ik": ik.duplicate(true), "ground": ground}

func start(captured: Dictionary, prone: bool, stance: Dictionary, missing_: Dictionary) -> void:
	missing = missing_
	time = 0.0
	done = false
	var ank_l: Vector3 = rig.piv["foot_l"]
	var ank_r: Vector3 = rig.piv["foot_r"]
	var ah: float = ank_l.y
	keys = []
	var first := {"t": 0.0, "pose": captured, "ik": {}, "ground": false}
	keys.append(first)
	if prone:
		var hz := PRONE_STAND_AHEAD
		var hand_l := Vector3(0.24, 0.05, hz - 0.44)
		var hand_r := Vector3(-0.24, 0.05, hz - 0.44)
		var elbow_up_l := Vector3(0.6, 0.6, hz - 0.25)
		var elbow_up_r := Vector3(-0.6, 0.6, hz - 0.25)
		keys.append(key(0.5, {
			"root_pos": Vector3(0, 0, hz), "root": Vector3(-88, 0, 0),
			"head": Vector3(22, 0, 0), "torso": Vector3(3, 0, 0),
			"thigh_l": Vector3(-4, 0, 4), "thigh_r": Vector3(-4, 0, -4),
			"shin_l": Vector3(-8, 0, 0), "shin_r": Vector3(-8, 0, 0),
			"foot_l": Vector3(40, 0, 0), "foot_r": Vector3(40, 0, 0),
		}, {"arm_l": [hand_l, elbow_up_l], "arm_r": [hand_r, elbow_up_r]}))
		keys.append(key(1.05, {
			"root_pos": Vector3(0, 0, hz), "root": Vector3(-64, 0, 0),
			"head": Vector3(18, 0, 0), "torso": Vector3(-6, 0, 0),
			"thigh_l": Vector3(-6, 0, 4), "thigh_r": Vector3(-6, 0, -4),
			"shin_l": Vector3(-14, 0, 0), "shin_r": Vector3(-14, 0, 0),
			"foot_l": Vector3(40, 0, 0), "foot_r": Vector3(40, 0, 0),
		}, {"arm_l": [hand_l, elbow_up_l + Vector3(0, 0, 0.3)], "arm_r": [hand_r, elbow_up_r + Vector3(0, 0, 0.3)]}))
		keys.append(key(1.75, {
			"root_pos": Vector3(0, 0, hz + 0.05), "root": Vector3(-78, 0, 0),
			"head": Vector3(26, 0, 0), "torso": Vector3(-4, 0, 0),
			"thigh_l": Vector3(80, 0, 3), "thigh_r": Vector3(80, 0, -3),
			"shin_l": Vector3(-92, 0, 0), "shin_r": Vector3(-92, 0, 0),
			"foot_l": Vector3(30, 0, 0), "foot_r": Vector3(30, 0, 0),
		}, {"arm_l": [hand_l, Vector3(0.5, 0.5, hz + 0.2)], "arm_r": [hand_r, Vector3(-0.5, 0.5, hz + 0.2)]}))
		# half kneel: left foot forward, right knee down, left hand on the left knee
		var lf := Vector3(ank_l.x + 0.02, ah, hz - 0.5)
		keys.append(key(2.45, {
			"root_pos": Vector3(0, 0, hz + 0.02), "root": Vector3(-14, 0, 0),
			"head": Vector3(6, 0, 0), "torso": Vector3(-8, 0, 0),
			"thigh_r": Vector3(12, 0, -3), "shin_r": Vector3(-92, 0, 0), "foot_r": Vector3(40, 0, 0),
			"upperarm_r": Vector3(18, 0, -10), "forearm_r": Vector3(35, 0, 0),
		}, {"leg_l": [lf, lf + Vector3(0, 0.6, -1.0)],
			"arm_l": [Vector3(ank_l.x + 0.04, 0.6, hz - 0.46), Vector3(0.7, 0.9, hz + 0.3)]}))
		keys.append(key(3.05, {
			"root_pos": Vector3(0, -0.2, 0.06), "root": Vector3(-16, 0, 0),
			"head": Vector3(0, 0, 0), "torso": Vector3(-6, 0, 0),
			"upperarm_l": Vector3(14, 0, 8), "forearm_l": Vector3(25, 0, 0),
			"upperarm_r": Vector3(14, 0, -8), "forearm_r": Vector3(25, 0, 0),
		}, {"leg_l": [lf, lf + Vector3(0, 0.6, -1.0)],
			"leg_r": [Vector3(ank_r.x, ah, ank_r.z + 0.12), Vector3(ank_r.x, 0.6, -1.0)]}, false))
	else:
		var hz := SUPINE_STAND_AHEAD
		keys.append(key(0.5, {
			"root_pos": Vector3(0, 0, hz), "root": Vector3(86, 0, 0),
			"head": Vector3(-14, 0, 0), "torso": Vector3(0, 0, 0),
			"upperarm_l": Vector3(8, 0, 16), "upperarm_r": Vector3(8, 0, -16),
			"forearm_l": Vector3(18, 0, 0), "forearm_r": Vector3(18, 0, 0),
			"thigh_l": Vector3(4, 0, 4), "thigh_r": Vector3(4, 0, -4),
			"shin_l": Vector3(-10, 0, 0), "shin_r": Vector3(-10, 0, 0),
		}))
		# sit up, propped on both hands behind the hips, knees coming up
		var bh_l := Vector3(0.25, 0.05, hz + 0.3)
		var bh_r := Vector3(-0.25, 0.05, hz + 0.3)
		keys.append(key(1.15, {
			"root_pos": Vector3(0, 0, hz), "root": Vector3(34, 0, 0),
			"head": Vector3(-14, 0, 0), "torso": Vector3(-10, 0, 0),
			"thigh_l": Vector3(66, 0, 6), "thigh_r": Vector3(66, 0, -6),
			"shin_l": Vector3(-82, 0, 0), "shin_r": Vector3(-82, 0, 0),
			"foot_l": Vector3(18, 0, 0), "foot_r": Vector3(18, 0, 0),
		}, {"arm_l": [bh_l, Vector3(0.6, 0.3, hz + 0.8)], "arm_r": [bh_r, Vector3(-0.6, 0.3, hz + 0.8)]}))
		# feet planted close to the hips, leaning forward over them, one hand pushing
		var fl := Vector3(ank_l.x + 0.03, ah, ank_l.z - 0.02)
		var fr := Vector3(ank_r.x - 0.03, ah, ank_r.z - 0.02)
		keys.append(key(1.8, {
			"root_pos": Vector3(0, 0, hz - 0.05), "root": Vector3(6, 0, 0),
			"head": Vector3(-8, 0, 0), "torso": Vector3(-24, 0, 0),
			"upperarm_l": Vector3(55, 0, 10), "forearm_l": Vector3(30, 0, 0),
		}, {"leg_l": [fl, fl + Vector3(0.3, 0.8, -1.0)], "leg_r": [fr, fr + Vector3(-0.3, 0.8, -1.0)],
			"arm_r": [Vector3(-0.27, 0.05, hz + 0.22), Vector3(-0.7, 0.4, hz + 0.6)]}))
		# deep crouch over the feet
		keys.append(key(2.45, {
			"root_pos": Vector3(0, -0.55, 0.2), "root": Vector3(-38, 0, 0),
			"head": Vector3(14, 0, 0), "torso": Vector3(-14, 0, 0),
			"upperarm_l": Vector3(58, 0, 10), "forearm_l": Vector3(28, 0, 0),
			"upperarm_r": Vector3(40, 0, -10), "forearm_r": Vector3(35, 0, 0),
		}, {"leg_l": [fl, fl + Vector3(0.3, 0.8, -1.0)], "leg_r": [fr, fr + Vector3(-0.3, 0.8, -1.0)]}, false))
		keys.append(key(3.05, {
			"root_pos": Vector3(0, -0.2, 0.06), "root": Vector3(-14, 0, 0),
			"head": Vector3(4, 0, 0), "torso": Vector3(-6, 0, 0),
			"upperarm_l": Vector3(22, 0, 8), "forearm_l": Vector3(22, 0, 0),
			"upperarm_r": Vector3(18, 0, -8), "forearm_r": Vector3(25, 0, 0),
		}, {"leg_l": [fl, fl + Vector3(0.3, 0.8, -1.0)], "leg_r": [fr, fr + Vector3(-0.3, 0.8, -1.0)]}, false))
	_finish_keys(stance, 0.65)

## Close the sequence in the standing stance (both feet at the stance spot)
## and bake every key's contacts into its joint angles.
func _finish_keys(stance: Dictionary, last: float) -> void:
	var ank_l: Vector3 = rig.piv["foot_l"]
	var ank_r: Vector3 = rig.piv["foot_r"]
	var end := {"t": keys[keys.size() - 1].t + last, "pose": Rig.copy_pose(stance), "ground": false,
		"ik": {"leg_l": [ank_l, ank_l + Vector3(0.12, 0.8, -1.0)], "leg_r": [ank_r, ank_r + Vector3(-0.12, 0.8, -1.0)]}}
	keys.append(end)
	duration = float(end.t)
	_scale_keys(keys.size() - 1)
	for i in range(1, keys.size()):
		if keys[i].ground:
			_ground_key(keys[i])
		# bake the contacts into the key's joint angles, so blending between keys
		# moves through solved poses (a limb that gains or loses a contact no
		# longer swings through a straight, floor-penetrating leg on the way)
		_solve(keys[i].pose, keys[i].ik)

## Caught on one knee: leg `s` gives way and its knee drops to the floor, the
## other foot stays planted ahead; held for `hold` seconds, then the person
## pushes up off the front knee and stands. `hold` < 0 means stay down
## (the caller decides what happens next, e.g. a collapse from blood loss).
func start_kneel(captured: Dictionary, s: String, stance: Dictionary, missing_: Dictionary, hold: float, drop_t := 0.42) -> void:
	missing = missing_
	time = 0.0
	done = false
	var o := "r" if s == "l" else "l"
	var sg := 1.0 if s == "l" else -1.0       # side of the hurt leg (+x = left)
	var ank_o: Vector3 = rig.piv["foot_" + o]
	var ank_s: Vector3 = rig.piv["foot_" + s]
	var ah: float = ank_o.y
	keys = [{"t": 0.0, "pose": captured, "ik": {}, "ground": false}]
	var front := Vector3(ank_o.x - sg * 0.02, ah, ank_o.z - 0.3)
	var front_pole := front + Vector3(-sg * 0.1, 0.6, -1.0)
	var kneel := {
		"root_pos": Vector3(0, 0, 0.12), "root": Vector3(-12, 0, sg * 3.0),
		"head": Vector3(10, 0, 0), "torso": Vector3(-10, 0, 0),
		"thigh_" + s: Vector3(12, 0, sg * 3.0), "shin_" + s: Vector3(-108, 0, 0), "foot_" + s: Vector3(25, 0, 0),
	}
	# good-side hand braces on the front knee, the other grabs the wound
	var ik := {"leg_" + o: [front, front_pole],
		"arm_" + o: [Vector3(ank_o.x - sg * 0.03, 0.58, ank_o.z - 0.22), Vector3(-sg * 0.7, 0.9, 0.3)],
		"arm_" + s: [Vector3(sg * 0.13, 0.5, 0.0), Vector3(sg * 0.7, 0.8, 0.5)]}
	keys.append(key(drop_t, kneel, ik))
	if hold < 0.0:
		var k2 := key(drop_t + 30.0, kneel, ik)
		keys.append(k2)
		duration = float(k2.t)
		_scale_keys(keys.size())
		for i in range(1, keys.size()):
			_ground_key(keys[i])
			_solve(keys[i].pose, keys[i].ik)
		return
	keys.append(key(drop_t + hold, kneel, ik))
	# push up off the front knee, the hurt leg comes under the body
	keys.append(key(drop_t + hold + 0.6, {
		"root_pos": Vector3(0, -0.2, 0.06), "root": Vector3(-16, 0, 0),
		"head": Vector3(2, 0, 0), "torso": Vector3(-6, 0, 0),
		"upperarm_" + s: Vector3(14, 0, sg * 8.0), "forearm_" + s: Vector3(25, 0, 0),
	}, {"leg_" + o: [front, front_pole],
		"leg_" + s: [Vector3(ank_s.x, ah, ank_s.z + 0.1), Vector3(ank_s.x, 0.6, -1.0)],
		"arm_" + o: [Vector3(ank_o.x - sg * 0.03, 0.6, ank_o.z - 0.2), Vector3(-sg * 0.7, 0.9, 0.3)]}, false))
	_finish_keys(stance, 0.6)

## Army crawl, face down: reach ahead with one forearm, plant it, pull the
## body up to it while the opposite knee draws up the side and pushes; then
## the other side. `drag` ("l"/"r"/"") is a leg that can't help: it stays
## straight and is dragged along. Ends lying flat (the caller goes physical).
## Node frame: origin under the hips, -Z toward the head.
func start_crawl(captured: Dictionary, cycles: int, missing_: Dictionary, drag: String) -> void:
	missing = missing_
	time = 0.0
	done = false
	keys = [{"t": 0.0, "pose": captured, "ik": {}, "ground": false}]
	var z := 0.0
	var hand := {"l": Vector3(0.24, 0.04, -0.5), "r": Vector3(-0.24, 0.04, -0.5)}
	var t := 0.5
	keys.append(key(t, _crawl_pose(z, "", "", drag, 0.0), _crawl_ik(hand, z)))
	var stride := 0.2 if drag == "" else 0.16
	for c in cycles * 2:
		var side := "l" if c % 2 == 0 else "r"
		var o := "r" if side == "l" else "l"
		var sg := 1.0 if side == "l" else -1.0
		# reach: the forearm goes ahead, the opposite knee draws up the side
		t += 0.42
		hand[side] = Vector3(sg * 0.22, 0.04, z - 0.88)
		keys.append(key(t, _crawl_pose(z, side, o, drag, 1.0), _crawl_ik(hand, z, side)))
		# pull: the body slides up to the planted forearm, the knee pushes
		t += 0.55
		z -= stride
		keys.append(key(t, _crawl_pose(z, side, o, drag, 0.2), _crawl_ik(hand, z)))
	t += 0.45
	keys.append(key(t, _crawl_pose(z, "", "", drag, 0.0), _crawl_ik(hand, z)))
	duration = t
	_scale_keys(keys.size())
	for i in range(1, keys.size()):
		_ground_key(keys[i])
		_solve(keys[i].pose, keys[i].ik)

func _crawl_pose(z: float, reach: String, knee: String, drag: String, amt: float) -> Dictionary:
	var rs := 1.0 if reach == "l" else -1.0
	var d := {
		"root_pos": Vector3(0, 0, z), "root": Vector3(-88, (rs * 6.0 * amt) if reach != "" else 0.0, (rs * 5.0 * amt) if reach != "" else 0.0),
		"head": Vector3(26, 0, 0), "torso": Vector3(4, 0, (-rs * 6.0 * amt) if reach != "" else 0.0),
		"thigh_l": Vector3(-4, 0, 6), "thigh_r": Vector3(-4, 0, -6),
		"shin_l": Vector3(-10, 0, 0), "shin_r": Vector3(-10, 0, 0),
		"foot_l": Vector3(38, 0, 0), "foot_r": Vector3(38, 0, 0),
	}
	if knee != "" and knee != drag:
		var ks := 1.0 if knee == "l" else -1.0
		d["thigh_" + knee] = Vector3(-4.0 + 38.0 * amt, 0, ks * (6.0 + 34.0 * amt))
		d["shin_" + knee] = Vector3(-10.0 - 75.0 * amt, 0, 0)
	if drag != "":
		d["thigh_" + drag] = Vector3(-2, 0, (1.0 if drag == "l" else -1.0) * 3.0)
		d["shin_" + drag] = Vector3(-4, 0, 0)
		d["foot_" + drag] = Vector3(45, 0, 0)
	return d

func _crawl_ik(hand: Dictionary, z: float, lifted := "") -> Dictionary:
	var ik := {}
	for s in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var h: Vector3 = hand[s]
		if s == lifted:
			h = h + Vector3(0, 0.1, 0.12)
		ik["arm_" + s] = [h, Vector3(sg * 0.7, 0.35, h.z + 0.35), 0.0 if s == lifted else 1.0]
	return ik

## Authored offsets are for the stock body: scale them to this one's height.
## Keys 1..n-1 (key 0 is the captured pose, the last stance key is exact).
## Foot targets keep their height (the ankle height comes from the rig).
func _scale_keys(n: int) -> void:
	if absf(sc - 1.0) < 0.001:
		return
	for i in range(1, n):
		var k: Dictionary = keys[i]
		if k.pose.has("root_pos"):
			k.pose.root_pos = (k.pose.root_pos as Vector3) * sc
		for limb in k.ik:
			var a: Array = k.ik[limb]
			var t: Vector3 = a[0]
			a[0] = Vector3(t.x * sc, t.y if limb.begins_with("leg") else t.y * sc, t.z * sc)

func _solve(p: Dictionary, ik: Dictionary, weights: Dictionary = {}) -> void:
	var x: Dictionary = rig.fk(p)
	for limb in ["leg_l", "leg_r"]:
		if ik.has(limb) and not _limb_missing(limb):
			var w: float = weights.get(limb, 1.0)
			rig.solve_limb(p, limb, x["pelvis"], ik[limb][0], ik[limb][1], w, _flat_foot(limb))
	x = rig.fk(p)
	for limb in ["arm_l", "arm_r"]:
		if ik.has(limb) and not _limb_missing(limb):
			var w2: float = weights.get(limb, 1.0)
			var tgt: Vector3 = ik[limb][0]
			# a hand that is pushing on the floor lies flat, palm down; while
			# it reaches for / leaves the floor it turns flat gradually
			var f: float = ik[limb][2] if (ik[limb] as Array).size() > 2 else (1.0 if tgt.y < 0.12 else 0.0)
			var hb = null
			if f > 0.0:
				var hn: String = Rig.LIMBS[limb][2]
				var natural: Basis = (x[hn] as Transform3D).basis.orthonormalized() if x.has(hn) else _flat_hand(limb)
				hb = natural.slerp(_flat_hand(limb), clampf(f, 0.0, 1.0))
			rig.solve_limb(p, limb, x["torso"], tgt, ik[limb][1], w2, hb)

func _flat_foot(limb: String) -> Basis:
	var sg := 1.0 if limb.ends_with("_l") else -1.0
	return Basis(Vector3.UP, -sg * deg_to_rad(6.0))

## Where the end of a limb (ankle / wrist) is in a key's baked pose.
func _end_pos(k: Dictionary, limb: String) -> Vector3:
	if not k.has("ends"):
		var x: Dictionary = rig.fk(k.pose)
		var e := {}
		for l in Rig.LIMBS:
			var n: String = Rig.LIMBS[l][2]
			e[l] = x[n] * (rig.piv[n] - rig.pos[n])
		k["ends"] = e
	return k.ends[limb]

## Palm down, fingers toward -Z, splayed a little outward. The hand hangs with
## its palm facing the thigh, so roll it about its long axis, then tip it forward.
func _flat_hand(limb: String) -> Basis:
	var sg := 1.0 if limb.ends_with("_l") else -1.0
	return Basis(Vector3.UP, -sg * deg_to_rad(14.0)) * Basis(Vector3.RIGHT, PI * 0.5) * Basis(Vector3.UP, sg * PI * 0.5)

func _limb_missing(limb: String) -> bool:
	var l: Array = Rig.LIMBS[limb]
	return missing.has(l[0]) or missing.has(l[1])

## Rest the key on the floor using only the parts that are NOT pinned by IK:
## pinned hands/feet always sit on their targets, so they must not decide how
## high the body is (otherwise a "sitting" key floats at standing height).
func _ground_key(k: Dictionary) -> void:
	var skip := missing.duplicate()
	for limb in k.ik:
		for n in (Rig.LIMBS[limb] as Array).slice(0, 3):
			skip[n] = true
	var lo: float = rig.lowest_y(rig.fk(k.pose), skip)
	if lo < INF:
		k.pose.root_pos.y -= lo

## Advance and return part transforms (person space).
func update(dt: float) -> Dictionary:
	time = minf(time + dt, duration)
	if time >= duration:
		done = true
	var i := 0
	while i < keys.size() - 2 and time > float(keys[i + 1].t):
		i += 1
	var a: Dictionary = keys[i]
	var b: Dictionary = keys[i + 1]
	var u := clampf((time - float(a.t)) / maxf(float(b.t) - float(a.t), 0.001), 0.0, 1.0)
	u = u * u * (3.0 - 2.0 * u)
	var p: Dictionary = Rig.blend(a.pose, b.pose, u)
	# IK: contacts present in both keys are interpolated (steps arc the foot),
	# contacts present in only one key fade in / out
	var ik := {}
	var wts := {}
	for limb in ["leg_l", "leg_r", "arm_l", "arm_r"]:
		var ha: bool = a.ik.has(limb)
		var hb: bool = b.ik.has(limb)
		if ha and hb:
			var ta: Vector3 = a.ik[limb][0]
			var tb: Vector3 = b.ik[limb][0]
			var tgt := ta.lerp(tb, u)
			var dist := ta.distance_to(tb)
			if dist > 0.04:
				tgt.y += sin(u * PI) * minf(0.09, dist * 0.45)
			ik[limb] = [tgt, (a.ik[limb][1] as Vector3).lerp(b.ik[limb][1], u), 1.0 if minf(ta.y, tb.y) < 0.12 else 0.0]
			wts[limb] = 1.0
		elif ha or hb:
			# the contact is gained or released: travel from where the limb end
			# is in the other key, lifting clear of the floor on the way
			var ta2: Vector3 = a.ik[limb][0] if ha else _end_pos(a, limb)
			var tb2: Vector3 = b.ik[limb][0] if hb else _end_pos(b, limb)
			var pole: Vector3 = a.ik[limb][1] if ha else b.ik[limb][1]
			var tgt2 := ta2.lerp(tb2, u)
			var d2 := ta2.distance_to(tb2)
			if d2 > 0.04:
				tgt2.y += sin(u * PI) * minf(0.16, d2 * 0.5)
			var contact: Vector3 = a.ik[limb][0] if ha else b.ik[limb][0]
			var fl := 0.0
			if contact.y < 0.12:
				fl = u if hb else 1.0 - u
			ik[limb] = [tgt2, pole, fl]
			wts[limb] = 1.0
	# never let a free (non-contact) part sink into the floor between keys
	var skip := missing.duplicate()
	for limb in ik:
		if wts[limb] > 0.5:
			for n in (Rig.LIMBS[limb] as Array).slice(0, 3):
				skip[n] = true
	var lo: float = rig.lowest_y(rig.fk(p), skip)
	if lo < 0.0:
		p.root_pos.y -= lo
	var base := p.duplicate(true)
	_solve(p, ik, wts)
	# a hand / foot still turning toward its contact can dip below its wrist /
	# ankle: lift that limb's target so it stays on the floor, and re-solve
	var xf: Dictionary = rig.fk(p)
	for _it in 3:
		var fixed := false
		for limb in ik:
			var end_n: String = Rig.LIMBS[limb][2]
			if missing.has(end_n) or not xf.has(end_n):
				continue
			var elo: float = rig.lowest_y({end_n: xf[end_n]})
			if elo < -0.003:
				var e: Array = (ik[limb] as Array).duplicate()
				e[0] = (e[0] as Vector3) + Vector3(0, -elo, 0)
				ik[limb] = e
				fixed = true
		if not fixed:
			break
		p = base.duplicate(true)
		_solve(p, ik, wts)
		xf = rig.fk(p)
	return xf
