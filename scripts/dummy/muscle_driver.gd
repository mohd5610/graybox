extends RefCounted
## Muscles for the physical (ragdoll) phases: knockdowns and deaths.
##
## Every joint is driven by an internal PD torque toward a target pose,
## applied equal and opposite to the child and the parent, so muscles can
## shape a fall but never push the body around (no "puppet strings").
## Strength is per-joint `tone` (0 = dead limp, 1 = fully tensed) times a
## realistic torque limit for that joint. A small passive joint friction is
## always present so limbs don't swing like noodles.
##
## Pose behaviours:
##   brace_pose()   reflexes of a person losing their footing: arms reach
##                  toward the ground they fall onto, the chin tucks,
##                  hips and knees fold (built from the fall direction)
##   crumple_pose() what gravity does to a body whose muscles let go

const Rig := preload("res://scripts/dummy/rig.gd")

const KP := 196.0     # 14 rad/s natural frequency
const KD := 22.0
const PASSIVE := 1.6  # joint friction (1/s), scaled by inertia
# realistic peak joint torques (N*m)
const MAX_TORQUE := {
	"torso": 220.0, "head": 35.0, "upperarm": 75.0, "forearm": 50.0, "hand": 12.0,
	"thigh": 210.0, "shin": 150.0, "foot": 90.0,
}

var rig
var parts: Dictionary
var detached: Dictionary
var inertia: Dictionary = {}   # joint child -> effective scalar inertia about its pivot

func _init(rig_, parts_: Dictionary, detached_: Dictionary, defs: Dictionary) -> void:
	rig = rig_
	parts = parts_
	detached = detached_
	# subtree inertia about each joint pivot from the rest layout
	for n in Rig.ORDER:
		if n == "pelvis" or not defs.has(n):
			continue
		var tot := 0.0
		var stack: Array = [n]
		while not stack.is_empty():
			var c: String = stack.pop_back()
			var d: Dictionary = defs[c]
			var r: float = (d.pos as Vector3).distance_to(rig.piv[n])
			var sz: Vector3 = d.size
			tot += float(d.mass) * (r * r + (sz.length_squared() / 12.0))
			for k in defs:
				if defs[k].parent == c:
					stack.append(k)
		inertia[n] = maxf(tot, 0.002)

## tone: Dictionary part -> float (missing keys use `default_tone`).
func drive(target: Dictionary, tone: Dictionary, default_tone: float) -> void:
	for n in Rig.ORDER:
		if n == "pelvis" or not parts.has(n) or detached.get(n, true):
			continue
		var pn: String = rig.parent[n]
		if detached.get(pn, true):
			continue
		var c: RigidBody3D = parts[n]
		var p: RigidBody3D = parts[pn]
		if c.freeze or p.freeze:
			continue
		var pb: Basis = p.global_transform.basis.orthonormalized()
		var cb: Basis = c.global_transform.basis.orthonormalized()
		var rel := (pb.inverse() * cb).get_rotation_quaternion()
		var w_rel: Vector3 = c.angular_velocity - p.angular_velocity
		var I: float = inertia.get(n, 0.05)
		var k: float = tone.get(n, default_tone)
		var tau := -w_rel * (PASSIVE * I)
		if k > 0.001:
			var tq: Quaternion = Rig.jq(target, n)
			var e := tq * rel.inverse()
			if e.w < 0.0:
				e = -e
			var ang := e.get_angle()
			var ev := Vector3.ZERO
			if ang > 0.0001:
				ev = pb * (e.get_axis() * ang)
			tau += (ev * KP - w_rel * KD) * (I * k)
		var mx: float = MAX_TORQUE.get(n.get_slice("_", 0), 60.0) * maxf(k, 0.08)
		if tau.length() > mx:
			tau = tau.normalized() * mx
		c.apply_torque(tau)
		p.apply_torque(-tau)

# ---------------------------------------------------------------- poses

## fall: horizontal fall direction in the PELVIS frame (x = dummy's left, z = back).
## buckle: "l"/"r"/"" leg that gave way. amount 0..1 blends from upright.
static func brace_pose(fall: Vector3, buckle: String, amount := 1.0) -> Dictionary:
	var f := Vector3(fall.x, 0.0, fall.z)
	if f.length() < 0.05:
		f = Vector3(0, 0, 1)
	f = f.normalized()
	var fwd := maxf(0.0, -f.z)
	var back := maxf(0.0, f.z)
	var left := maxf(0.0, f.x)
	var right := maxf(0.0, -f.x)
	var d := {}
	# arms: reach toward the ground on the side we're falling to
	for s in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var toward := left if sg > 0.0 else right    # falling onto this side
		var away := right if sg > 0.0 else left
		var ua := Vector3(75.0, 0.0, sg * 14.0) * fwd \
			+ Vector3(-35.0, 0.0, sg * 40.0) * back \
			+ Vector3(25.0, 0.0, sg * 70.0) * toward \
			+ Vector3(45.0, 0.0, -sg * 5.0) * away
		var fa := 22.0 * fwd + 18.0 * back + 15.0 * toward + 60.0 * away
		d["upperarm_" + s] = ua
		d["forearm_" + s] = Vector3(fa, 0.0, 0.0)
		d["hand_" + s] = Vector3(-25.0 * (fwd + toward), 0.0, 0.0)
	# head: face up when falling forward, chin tucked when falling back,
	# tilted away from the side we land on
	d["head"] = Vector3(18.0 * fwd - 32.0 * back, 0.0, 16.0 * left - 16.0 * right)
	d["torso"] = Vector3(-8.0 * fwd - 22.0 * back, 0.0, 8.0 * left - 8.0 * right)
	# hips and knees fold; more when falling backward (sitting into it)
	for s in ["l", "r"]:
		var hip := 18.0 + 38.0 * back
		var knee := 30.0 + 40.0 * back
		if s == buckle:
			hip += 25.0
			knee += 55.0
		d["thigh_" + s] = Vector3(hip, 0.0, 0.0)
		d["shin_" + s] = Vector3(-knee, 0.0, 0.0)
		d["foot_" + s] = Vector3(10.0, 0.0, 0.0)
	var p: Dictionary = Rig.from_deg(d)
	if amount < 0.999:
		p = Rig.blend(Rig.new_pose(), p, amount)
	return p

## Just after landing on the hands: elbows bend to soak up the fall, the
## chest comes down between them, the face turns away from the floor.
static func absorb_pose(fall: Vector3) -> Dictionary:
	var f := Vector3(fall.x, 0.0, fall.z)
	if f.length() < 0.05:
		f = Vector3(0, 0, 1)
	f = f.normalized()
	var fwd := maxf(0.0, -f.z)
	var back := maxf(0.0, f.z)
	var left := maxf(0.0, f.x)
	var right := maxf(0.0, -f.x)
	var d := {}
	for s in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var toward := left if sg > 0.0 else right
		d["upperarm_" + s] = Vector3(55.0 * fwd - 20.0 * back + 20.0 * toward, 0.0, sg * (30.0 * fwd + 35.0 * back + 50.0 * toward))
		d["forearm_" + s] = Vector3(85.0 * fwd + 40.0 * back + 60.0 * toward, 0.0, 0.0)
		d["hand_" + s] = Vector3(-35.0 * fwd, 0.0, 0.0)
		d["thigh_" + s] = Vector3(25.0 + 30.0 * back, 0.0, 0.0)
		d["shin_" + s] = Vector3(-(45.0 + 30.0 * back), 0.0, 0.0)
	# face down: the head lifts and turns aside; on the back: chin tucked
	d["head"] = Vector3(30.0 * fwd - 35.0 * back, 35.0 * fwd * (1.0 if left >= right else -1.0), 20.0 * left - 20.0 * right)
	d["torso"] = Vector3(-6.0 * fwd - 18.0 * back, 0.0, 6.0 * left - 6.0 * right)
	return Rig.from_deg(d)

static func crumple_pose() -> Dictionary:
	return Rig.from_deg({
		"torso": Vector3(-22.0, 0.0, 0.0), "head": Vector3(-28.0, 0.0, 0.0),
		"thigh_l": Vector3(50.0, 0.0, 4.0), "thigh_r": Vector3(50.0, 0.0, -4.0),
		"shin_l": Vector3(-80.0, 0.0, 0.0), "shin_r": Vector3(-80.0, 0.0, 0.0),
		"foot_l": Vector3(15.0, 0.0, 0.0), "foot_r": Vector3(15.0, 0.0, 0.0),
		"upperarm_l": Vector3(12.0, 0.0, 6.0), "upperarm_r": Vector3(12.0, 0.0, -6.0),
		"forearm_l": Vector3(35.0, 0.0, 0.0), "forearm_r": Vector3(35.0, 0.0, 0.0),
	})

## Lying relaxed (used once the body has come to rest while alive).
static func rest_pose() -> Dictionary:
	return Rig.from_deg({
		"thigh_l": Vector3(12.0, 0.0, 3.0), "thigh_r": Vector3(12.0, 0.0, -3.0),
		"shin_l": Vector3(-18.0, 0.0, 0.0), "shin_r": Vector3(-18.0, 0.0, 0.0),
		"upperarm_l": Vector3(10.0, 0.0, 12.0), "upperarm_r": Vector3(10.0, 0.0, -12.0),
		"forearm_l": Vector3(30.0, 0.0, 0.0), "forearm_r": Vector3(30.0, 0.0, 0.0),
	})
