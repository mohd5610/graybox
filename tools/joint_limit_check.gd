extends Node3D
## Joint range check: forces each joint of a weightless dummy (everything
## outside the tested limb frozen) toward 175 deg about each axis plus two
## diagonals, then reports where the physics joint stopped and how far past
## the anatomical range that is (Joints.overshoot). Exit code 1 if any joint
## ends more than 25 deg past its range or separates by more than 15 cm.
## Run: godot --headless --path . --fixed-fps 60 res://tools/joint_limit_check.tscn
const PERSON = preload("res://scripts/dummy/dummy.gd")
const J = preload("res://scripts/dummy/joints.gd")
var p
var cases := []
var ci := -1
var t := 0.0
var results := []
func _ready():
	for n in ["upperarm_l","upperarm_r","shin_l","hand_l","thigh_l","foot_l"]:
		var lim = J.limits_for(n)
		for ax in 3:
			if J.HINGES.has(n) and ax > 0: 
				cases.append([n, ax, 1.0]); continue
			cases.append([n, ax, -1.0]); cases.append([n, ax, 1.0])
		cases.append([n, 3, 1.0]); cases.append([n, 4, 1.0])
	_next()
func _next():
	if p: p.queue_free()
	ci += 1
	if ci >= cases.size():
		var bad := 0
		for r in results:
			print(r[0])
			if r[1] > 25.0 or r[2] > 0.15:
				bad += 1
		print("RESULT: %s (%d of %d cases out of range)" % ["PASS" if bad == 0 else "FAIL", bad, results.size()])
		get_tree().quit(1 if bad > 0 else 0); return
	p = PERSON.new()
	add_child(p)
	p.set_physics_process(false)
	p.set_process(false)
	# rebuild joints
	for c in p.joints.keys():
		p.joints[c].free()
	p.joints.clear()
	for n in p.part_defs:
		var d = p.part_defs[n]
		if d.parent != "":
			p.joints[n] = J.make(p, p.parts[n], p.parts[d.parent], n, d.pivot)
	var n = cases[ci][0]
	var sub = p._group_of(n)
	for k in p.parts:
		var b: RigidBody3D = p.parts[k]
		b.gravity_scale = 0.0
		b.freeze = not sub.has(k)
	t = 0.0
func _physics_process(delta):
	if ci >= cases.size() or p == null: return
	t += delta
	var c = cases[ci]
	var n: String = c[0]
	var b: RigidBody3D = p.parts[n]
	var par: RigidBody3D = p.parts[p.part_defs[n].parent]
	var axis = Vector3.ZERO
	if c[1] < 3: axis[c[1]] = c[2]
	elif c[1] == 3: axis = Vector3(1, 0, 1).normalized()
	else: axis = Vector3(-1, 1, 0.5).normalized()
	var ang = minf(t / 1.0, 1.0) * deg_to_rad(175.0)
	var target = Quaternion(axis, ang)
	var pb = par.global_transform.basis.orthonormalized()
	var rel = (pb.inverse() * b.global_transform.basis.orthonormalized()).get_rotation_quaternion()
	var e = target * rel.inverse()
	if e.w < 0: e = -e
	var rv = e.get_axis() * e.get_angle() if e.get_angle() > 0.0001 else Vector3.ZERO
	b.angular_velocity = pb * rv * 6.0
	b.linear_velocity = Vector3.ZERO
	if t > 1.4:
		var r2 = rel
		if r2.w < 0: r2 = -r2
		var rvec = r2.get_axis() * r2.get_angle() * 57.2958 if r2.get_angle() > 0.0001 else Vector3.ZERO
		var lim = J.limits_for(n)
		var gap = (b.global_transform * (p.part_defs[n].pivot - p.part_defs[n].pos) - par.global_transform * (p.part_defs[n].pivot - p.part_defs[p.part_defs[n].parent].pos)).length()
		results.append(["%-11s ax%d %+d -> on-axis %6.1f  off %s  want %s  gap %.3f  OVER %.1f" % [n, c[1], int(c[2]), rvec[mini(c[1], 2)], str(rvec.snapped(Vector3.ONE*0.5)), str([lim[mini(c[1],2)*2], lim[mini(c[1],2)*2+1]]), gap, J.overshoot(n, r2)], J.overshoot(n, r2), gap])
		_next()
