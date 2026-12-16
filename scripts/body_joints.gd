extends RefCounted
## Anatomical physics joints for the dummy ragdoll (Jolt Physics).
##
## Ranges are written as the allowed rotation of the CHILD part relative to
## its parent, in degrees, using the same Euler convention as body_rig.gd /
## the reaction tracks:
##   +X on an upright part (torso, head) leans its top backward;
##   +X on a hanging limb swings it forward (hip flexion, arm raised forward);
##   +Y twists toward the dummy's right (seen from above: counter-clockwise);
##   +Z tilts the top toward the dummy's right, i.e. a hanging LEFT limb outward.
##
## Knees and elbows are true hinges (HingeJoint3D about the part's X axis), so
## they can no longer twist or bend sideways or backwards. Wrists and ankles
## are swing-twist cones (ConeTwistJoint3D, see CONES), which stay steady on
## those light end parts. Everything else is a Generic6DOFJoint3D with
## per-axis limits. Jolt's angular limits are the negated child rotation, so
## [a, b] becomes lower = -b, upper = -a.

# child-rotation ranges in degrees: [x_min, x_max, y_min, y_max, z_min, z_max]
const RANGES := {
	"torso":      [-60.0, 25.0, -35.0, 35.0, -30.0, 30.0],   # waist: forward flexion is -X
	"head":       [-50.0, 40.0, -70.0, 70.0, -35.0, 35.0],   # neck
	"upperarm_l": [-50.0, 170.0, -40.0, 40.0, -20.0, 160.0],  # shoulder (left abducts +Z)
	"upperarm_r": [-50.0, 170.0, -40.0, 40.0, -160.0, 20.0],
	# wrist: the elbow is a pure hinge, so forearm pronation / supination
	# (about +-80 deg in a real arm) lives in the wrist's twist (Y)
	"hand_l":     [-75.0, 75.0, -80.0, 80.0, -30.0, 30.0],
	"hand_r":     [-75.0, 75.0, -80.0, 80.0, -30.0, 30.0],
	"thigh_l":    [-20.0, 110.0, -30.0, 30.0, -20.0, 45.0],   # hip (left abducts +Z)
	"thigh_r":    [-20.0, 110.0, -30.0, 30.0, -45.0, 20.0],
	# ankle + subtalar joint; twist (Y) also carries the shin's rotation, which
	# a real knee allows when bent (the knee here is a pure hinge)
	"foot_l":     [-30.0, 68.0, -45.0, 45.0, -30.0, 30.0],
	"foot_r":     [-30.0, 68.0, -45.0, 45.0, -30.0, 30.0],
}
# swing-twist end joints: [twist axis in part space, swing cone deg, twist deg]
const CONES := {
	"foot_l": [Vector3(0, 0, -1), 42.0, 28.0],   # ankle: flex / point +-42, roll +-28
	"foot_r": [Vector3(0, 0, -1), 42.0, 28.0],
	"hand_l": [Vector3(0, -1, 0), 70.0, 80.0],   # wrist: bend +-70, forearm roll +-80
	"hand_r": [Vector3(0, -1, 0), 70.0, 80.0],
}
# hinge joints: allowed child rotation about X in degrees [min, max]
const HINGES := {
	"forearm_l": [-3.0, 145.0],   # elbow bends with +X
	"forearm_r": [-3.0, 145.0],
	"shin_l": [-150.0, 2.0],      # knee bends with -X
	"shin_r": [-150.0, 2.0],
}

static func limits_for(n: String) -> Array:
	if HINGES.has(n):
		var h: Array = HINGES[n]
		return [h[0], h[1], 0.0, 0.0, 0.0, 0.0]
	return RANGES.get(n, [-45.0, 45.0, -30.0, 30.0, -30.0, 30.0])

## Create the joint for `child` at person-space `pivot` (joint is a child of `owner`).
static func make(owner: Node3D, child_body: RigidBody3D, parent_body: RigidBody3D, child: String, pivot: Vector3) -> Joint3D:
	var j: Joint3D
	if HINGES.has(child):
		var h := HingeJoint3D.new()
		var r: Array = HINGES[child]
		h.rotation = Vector3(0.0, PI * 0.5, 0.0)   # hinge axis (joint Z) -> part X
		h.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
		# hinge angle is the negated child rotation about X
		h.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, deg_to_rad(-float(r[1])))
		h.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, deg_to_rad(-float(r[0])))
		j = h
	elif CONES.has(child):
		# ball-and-socket end joints (wrist / ankle) use Jolt's swing-twist
		# constraint: a symmetric cone around the rest pose plus a twist range
		# along the bone. Much steadier than a 6DOF on a light part that
		# carries the body's weight against the floor.
		var c := ConeTwistJoint3D.new()
		var cr: Array = CONES[child]
		var tw: Vector3 = cr[0]     # twist axis in part space (the bone)
		var up := Vector3.UP if absf(tw.y) < 0.9 else Vector3.BACK
		var bx := tw.normalized()
		var bz := bx.cross(up).normalized()
		var by := bz.cross(bx)
		c.basis = Basis(bx, by, bz)
		c.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, deg_to_rad(float(cr[1])))
		c.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, deg_to_rad(float(cr[2])))
		j = c
	else:
		var g := Generic6DOFJoint3D.new()
		var r: Array = limits_for(child)
		# Jolt treats the joint's X axis as the twist axis and Y/Z as swing.
		# Twist limits get unstable under big swings, so the twist runs along the
		# bone (part Y) and flexion / abduction (part X / Z) become the swings:
		#   joint X = part Y, joint Y = part Z, joint Z = part X
		g.basis = Basis(Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(1, 0, 0))
		var per_axis := [[r[2], r[3]], [r[4], r[5]], [r[0], r[1]]]
		for ai in 3:
			var lo: float = per_axis[ai][0]
			var hi: float = per_axis[ai][1]
			# the joint angle is the negated child rotation
			var lower := deg_to_rad(-hi)
			var upper := deg_to_rad(-lo)
			match ai:
				0:
					g.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
					g.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, lower)
					g.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, upper)
				1:
					g.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
					g.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, lower)
					g.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, upper)
				2:
					g.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
					g.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, lower)
					g.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, upper)
		j = g
	j.name = "joint_" + child
	owner.add_child(j)
	j.position = pivot
	j.exclude_nodes_from_collision = true
	j.node_a = j.get_path_to(parent_body)
	j.node_b = j.get_path_to(child_body)
	return j

## Nearest anatomically allowed rotation to `q` (child relative to parent,
## part space). Decomposed the way the joints are built: hinges about X,
## swing-twist cones about their bone axis, 6DOF as twist about part Y with
## flexion (X) and abduction (Z) as the swing.
static func clamp_rel(n: String, q: Quaternion) -> Quaternion:
	if q.w < 0.0:
		q = -q
	if HINGES.has(n):
		var h: Array = HINGES[n]
		var qt := Quaternion(q.x, 0.0, 0.0, q.w).normalized()
		var hx := clampf(2.0 * atan2(qt.x, qt.w), deg_to_rad(h[0]), deg_to_rad(h[1]))
		return Quaternion(Vector3.RIGHT, hx)
	if CONES.has(n):
		var cr: Array = CONES[n]
		var ax: Vector3 = (cr[0] as Vector3).normalized()
		var v := Vector3(q.x, q.y, q.z)
		var qt2 := Quaternion(ax.x * v.dot(ax), ax.y * v.dot(ax), ax.z * v.dot(ax), q.w)
		if qt2.length_squared() < 1e-9:
			qt2 = Quaternion.IDENTITY
		qt2 = qt2.normalized()
		var qs2 := q * qt2.inverse()
		var tw := 2.0 * atan2(Vector3(qt2.x, qt2.y, qt2.z).dot(ax), qt2.w)
		var lt := deg_to_rad(float(cr[2]))
		var ls := deg_to_rad(float(cr[1]))
		var tq := Quaternion(ax, clampf(tw, -lt, lt))
		var sa := qs2.get_angle()
		if sa > PI:
			sa -= TAU
		if absf(sa) > ls:
			qs2 = Quaternion(qs2.get_axis(), signf(sa) * ls)
		return qs2 * tq
	var r: Array = limits_for(n)
	var qt3 := Quaternion(0.0, q.y, 0.0, q.w).normalized()
	var qs3 := q * qt3.inverse()
	var twist := clampf(2.0 * atan2(qt3.y, qt3.w), deg_to_rad(r[2]), deg_to_rad(r[3]))
	var sx := clampf(2.0 * atan2(qs3.x, qs3.w), deg_to_rad(r[0]), deg_to_rad(r[1]))
	var sz := clampf(2.0 * atan2(qs3.z, qs3.w), deg_to_rad(r[4]), deg_to_rad(r[5]))
	var qs4 := Quaternion(tan(sx * 0.5), 0.0, tan(sz * 0.5), 1.0).normalized()
	return qs4 * Quaternion(Vector3.UP, twist)

## Degrees the rotation `q` is past the joint's range (0 when inside).
static func overshoot(n: String, q: Quaternion) -> float:
	var d := rad_to_deg((q * clamp_rel(n, q).inverse()).normalized().get_angle())
	return 360.0 - d if d > 180.0 else d

## Child rotation (degrees, same convention as RANGES) of child relative to parent.
static func measure(parent_b: Basis, child_b: Basis) -> Vector3:
	var rel := parent_b.orthonormalized().inverse() * child_b.orthonormalized()
	return rel.get_euler() * (180.0 / PI)
