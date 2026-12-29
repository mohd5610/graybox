extends RefCounted
## Kinematic rig for the 15-part dummy.
##
## A pose is a Dictionary:
##   "root_pos": Vector3     offset of the hip centre from its rest position (person space, m)
##   "root":     Quaternion  pelvis rotation about the hip centre (person space)
##   "q":        {part: Quaternion}  joint-local rotation of each part relative to its parent
## Every part's rest basis is identity in person space (the baked Rthro dummy
## stands upright facing -Z), so a pose of identities is the rest pose.
##
## Angle convention used for authoring (degrees, Basis.from_euler / YXZ):
##   +X on an upright part (torso, head, pelvis) leans its top BACKWARD (+Z);
##   +X on a hanging limb swings it FORWARD (-Z): forearm +X bends the elbow,
##   shin -X bends the knee, thigh +X flexes the hip, upperarm +X raises the arm forward.
##   +Z on the left arm/leg moves it outward (+X); on the right side use -Z.
##   +Y twists toward the dummy's left (counter-clockwise seen from above).

const Joints := preload("res://scripts/dummy/joints.gd")

const ORDER := [
	"pelvis", "torso", "head",
	"upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r",
	"thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r",
]
const LIMBS := {
	# limb: [upper, lower, end, hinge sign]  (hinge axis of the rest frame, +X for legs, -X for arms)
	"leg_l": ["thigh_l", "shin_l", "foot_l", 1.0],
	"leg_r": ["thigh_r", "shin_r", "foot_r", 1.0],
	"arm_l": ["upperarm_l", "forearm_l", "hand_l", -1.0],
	"arm_r": ["upperarm_r", "forearm_r", "hand_r", -1.0],
}

var pos: Dictionary = {}       # rest centre of each part (person space)
var piv: Dictionary = {}       # rest joint pivot of each part (person space)
var parent: Dictionary = {}
var size: Dictionary = {}
var hip_center := Vector3.ZERO
var bone_len: Dictionary = {}  # limb part -> rest distance to the next joint
var bone_dir: Dictionary = {}  # limb part -> rest unit direction to the next joint

func _init(part_defs: Dictionary) -> void:
	for n in part_defs:
		var d: Dictionary = part_defs[n]
		pos[n] = d.pos
		piv[n] = d.pivot if n != "pelvis" else d.pos
		parent[n] = d.parent
		size[n] = d.size
	if piv.has("thigh_l") and piv.has("thigh_r"):
		hip_center = (piv["thigh_l"] + piv["thigh_r"]) * 0.5
	else:
		hip_center = pos.get("pelvis", Vector3(0, 1.0, 0))
	piv["pelvis"] = hip_center
	for limb in LIMBS:
		var l: Array = LIMBS[limb]
		for i in 2:
			var a: String = l[i]
			var b: String = l[i + 1]
			if piv.has(a) and piv.has(b):
				var v: Vector3 = piv[b] - piv[a]
				bone_len[a] = v.length()
				bone_dir[a] = v.normalized()

# ---------------------------------------------------------------- pose helpers

static func new_pose() -> Dictionary:
	return {"root_pos": Vector3.ZERO, "root": Quaternion.IDENTITY, "q": {}}

static func qdeg(v: Vector3) -> Quaternion:
	return Basis.from_euler(v * (PI / 180.0)).get_rotation_quaternion()

## Build a pose from authoring data: {"root_pos": Vector3, "root": Vector3 deg, part: Vector3 deg ...}
static func from_deg(d: Dictionary) -> Dictionary:
	var p := new_pose()
	p.root_pos = d.get("root_pos", Vector3.ZERO)
	p.root = qdeg(d.get("root", Vector3.ZERO))
	for k in d:
		if k == "root_pos" or k == "root":
			continue
		p.q[k] = qdeg(d[k])
	return p

static func copy_pose(p: Dictionary) -> Dictionary:
	return {"root_pos": p.root_pos, "root": p.root, "q": p.q.duplicate()}

static func jq(p: Dictionary, n: String) -> Quaternion:
	return p.q.get(n, Quaternion.IDENTITY)

## Spherical blend of two poses (t = 0 -> a, 1 -> b).
static func blend(a: Dictionary, b: Dictionary, t: float) -> Dictionary:
	var out := new_pose()
	out.root_pos = a.root_pos.lerp(b.root_pos, t)
	out.root = _slerp(a.root, b.root, t)
	for n in ORDER:
		if n == "pelvis":
			continue
		var qa: Quaternion = jq(a, n)
		var qb: Quaternion = jq(b, n)
		if qa.is_equal_approx(Quaternion.IDENTITY) and qb.is_equal_approx(Quaternion.IDENTITY):
			continue
		out.q[n] = _slerp(qa, qb, t)
	return out

## Additive layer: rotations of `add` are applied on top of `base` with weight w.
static func add_layer(base: Dictionary, add: Dictionary, w: float) -> void:
	if w <= 0.0001:
		return
	base.root_pos += add.get("root_pos", Vector3.ZERO) * w
	base.root = (base.root * _slerp(Quaternion.IDENTITY, add.get("root", Quaternion.IDENTITY), w)).normalized()
	for n in add.q:
		base.q[n] = (jq(base, n) * _slerp(Quaternion.IDENTITY, add.q[n], w)).normalized()

static func _slerp(a: Quaternion, b: Quaternion, t: float) -> Quaternion:
	if a.dot(b) < 0.0:
		b = -b
	return a.slerp(b, clampf(t, 0.0, 1.0)).normalized()

# ---------------------------------------------------------------- forward kinematics

## Person-space transform of every part for `pose`. Parts missing from
## `skip` are still computed (cheap) so children stay consistent.
func fk(pose: Dictionary) -> Dictionary:
	var out := {}
	var rb := Basis(pose.root)
	out["pelvis"] = Transform3D(rb, hip_center + pose.root_pos + rb * (pos["pelvis"] - hip_center))
	for n in ORDER:
		if n == "pelvis" or not pos.has(n):
			continue
		out[n] = local_xform(out[parent[n]], n, jq(pose, n))
	return out

## Transform of part n given its parent's transform and its joint rotation.
func local_xform(parent_xf: Transform3D, n: String, q: Quaternion) -> Transform3D:
	var p: String = parent[n]
	var b := Basis(q)
	return parent_xf * Transform3D(b, piv[n] - pos[p] + b * (pos[n] - piv[n]))

## Person-space position of part n's joint given the parent transform.
func joint_pos(parent_xf: Transform3D, n: String) -> Vector3:
	return parent_xf * (piv[n] - pos[parent[n]])

## Reconstruct a pose from person-space part transforms (e.g. a ragdoll).
func capture(xf: Dictionary) -> Dictionary:
	var p := new_pose()
	var pel: Transform3D = xf["pelvis"]
	var rb := pel.basis.orthonormalized()
	p.root = rb.get_rotation_quaternion()
	p.root_pos = pel.origin - rb * (pos["pelvis"] - hip_center) - hip_center
	for n in ORDER:
		if n == "pelvis" or not xf.has(n) or not xf.has(parent[n]):
			continue
		var bp: Basis = (xf[parent[n]] as Transform3D).basis.orthonormalized()
		var bn: Basis = (xf[n] as Transform3D).basis.orthonormalized()
		p.q[n] = (bp.inverse() * bn).get_rotation_quaternion()
	return p

## Lowest point (person-space y) of the posed body, using each part's box
## (slightly shrunk so rounded meshes rest on the floor instead of hovering).
func lowest_y(xf: Dictionary, skip: Dictionary = {}) -> float:
	var lo := INF
	for n in xf:
		if skip.has(n) or not size.has(n):
			continue
		var t: Transform3D = xf[n]
		var h: Vector3 = size[n] * 0.5
		h *= Vector3(0.82, 0.92, 0.82) if n.begins_with("foot") == false else Vector3(0.9, 0.98, 0.95)
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					lo = minf(lo, (t * Vector3(h.x * sx, h.y * sy, h.z * sz)).y)
	return lo

# ---------------------------------------------------------------- inverse kinematics

## Frame whose Y axis is -bone_dir and X axis is the hinge (orthogonalised).
static func _bone_frame(hinge: Vector3, bone: Vector3) -> Basis:
	var y := -bone.normalized()
	var x := hinge - y * hinge.dot(y)
	if x.length() < 0.0001:
		x = Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.FORWARD
	x = x.normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z)

## Two-bone IK for a limb. Writes the joint-local rotations of the upper and
## lower bone (and optionally the end effector) into pose.q so that the end
## joint reaches `target` (person space) with the knee/elbow toward `pole`.
## `parent_xf` is the transform of the limb's parent (pelvis or torso) from FK.
## `end_basis`, when given, is the desired person-space basis of the end part
## (planted foot); otherwise the end keeps its pose rotation.
## `weight` blends the IK result with the existing FK rotations.
func solve_limb(pose: Dictionary, limb: String, parent_xf: Transform3D, target: Vector3, pole: Vector3, weight := 1.0, end_basis = null) -> void:
	if weight <= 0.0001:
		return
	var l: Array = LIMBS[limb]
	var up: String = l[0]
	var lo: String = l[1]
	var en: String = l[2]
	if not bone_len.has(up) or not bone_len.has(lo):
		return
	var hinge_rest := Vector3(float(l[3]), 0.0, 0.0)
	var a: Vector3 = joint_pos(parent_xf, up)
	var l1: float = bone_len[up]
	var l2: float = bone_len[lo]
	var d := target - a
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, (l1 + l2) * 0.9995)
	var dn := d.normalized() if d.length() > 0.0001 else Vector3.DOWN
	var pv := pole - a
	var perp := pv - dn * pv.dot(dn)
	if perp.length() < 0.0001:
		perp = Vector3.FORWARD.cross(dn)
	perp = perp.normalized()
	# Strict hinge: the lower bone only rotates about the limb's local X axis
	# (exactly like the physical HingeJoint3D), so solve that bend angle first.
	var s := float(l[3])
	var m0: Vector3 = bone_dir[up] * l1
	var v2: Vector3 = bone_dir[lo] * l2
	var lo_a := 0.0
	var hi_a := deg_to_rad(165.0)
	var straight := (m0 + v2).length()
	var theta := 0.0
	if dist < straight:
		for _i in 22:
			var mid_a := (lo_a + hi_a) * 0.5
			var e := m0 + Basis(Vector3.RIGHT, -s * mid_a) * v2
			if e.length() > dist:
				lo_a = mid_a
			else:
				hi_a = mid_a
		theta = -s * (lo_a + hi_a) * 0.5
	var r_lo := Basis(Vector3.RIGHT, theta)
	var e_local := m0 + r_lo * v2
	# Swing the whole limb so the end lands on the target and the bend plane
	# faces the pole. Bend-plane normal: +X for legs (knee toward -Z), -X for arms.
	var hinge := dn.cross(perp).normalized()
	var bu: Basis = _bone_frame(hinge, -dn) * _bone_frame(hinge_rest, -e_local.normalized()).inverse()
	var bl: Basis = bu * r_lo
	var pb: Basis = parent_xf.basis.orthonormalized()
	var q_up: Quaternion = (pb.inverse() * bu).get_rotation_quaternion()
	var q_lo: Quaternion = r_lo.get_rotation_quaternion()
	pose.q[up] = _slerp(jq(pose, up), q_up, weight)
	pose.q[lo] = _slerp(jq(pose, lo), q_lo, weight)
	if end_basis != null:
		var q_en: Quaternion = (bl.inverse() * (end_basis as Basis)).get_rotation_quaternion()
		# keep the wrist / ankle inside its anatomical range (an IK target
		# orientation can ask for more than a real joint gives)
		pose.q[en] = Joints.clamp_rel(en, _slerp(jq(pose, en), q_en, weight))
