extends Node3D
## Benchmarks the 12 hand-authored reactions against real physics + the torque
## controller. Run: godot --headless --path . res://tools/human_reaction_bench.tscn
## Measures joint-angle violations, angular velocity, tilt, settling, completion
## and multi-dummy frame cost. Does not measure visual quality.
const PERSON = preload("res://scripts/person.gd")
const Reactions = preload("res://scripts/dummy_reactions.gd")
const MAX_FRAMES := 240

func _ready() -> void:
	call_deferred("_run")

func _make_floor() -> void:
	var floor_body := StaticBody3D.new()
	add_child(floor_body)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 0.4, 40.0)
	col.shape = box
	col.position.y = -0.2
	floor_body.add_child(col)

func _spawn(pos: Vector3) -> Node3D:
	var p: Node3D = PERSON.new()
	add_child(p)
	p.position = pos
	return p

func _rest_error_deg(p: Node3D) -> float:
	var worst := 0.0
	var base: Basis = p.global_transform.basis.orthonormalized()
	for n in p.parts:
		if p.part_detached.get(n, true):
			continue
		var b: RigidBody3D = p.parts[n]
		if not b.freeze:
			continue
		var q: Quaternion = base.get_rotation_quaternion().inverse() * b.global_transform.basis.orthonormalized().get_rotation_quaternion()
		var v := Vector3(q.x, q.y, q.z)
		var s := v.length()
		var ang: float = 0.0
		if s > 0.000001:
			ang = 2.0 * atan2(s, absf(clampf(q.w, -1.0, 1.0)))
		worst = maxf(worst, rad_to_deg(ang))
	return worst

func _run() -> void:
	_make_floor()
	await get_tree().physics_frame
	var ids: Array = Reactions.DESIGNED_IDS
	var failures := 0
	for id in ids:
		var p: Node3D = _spawn(Vector3.ZERO)
		await get_tree().physics_frame
		var ctl: Node = p.get_node_or_null("ReactionController")
		if ctl == null:
			print("REACTION_BENCH id=%s ok=false reason=no_controller" % id)
			failures += 1
			p.queue_free()
			continue
		if OS.get_cmdline_user_args().has("--noff"):
			ctl.gravity_compensation = false
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--kp="):
				ctl.stiffness = float(arg.substr(5))
			elif arg.begins_with("--kd="):
				ctl.damping = float(arg.substr(5))
			elif arg.begins_with("--lim="):
				ctl.max_angular_accel = float(arg.substr(6))
		var started: bool = p.play_reaction(id)
		await get_tree().physics_frame
		var frames := 0
		var is_ragdoll_case: bool = id == "head:critical:back:guard"
		var debug_id := ""
		var debug_on: bool = OS.get_cmdline_user_args().has("--debug")
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--debugid="):
				debug_id = arg.substr(10)
		var debug: bool = debug_on and (debug_id == "" or debug_id == id) and (debug_id != "" or id == ids[0])
		if started and not is_ragdoll_case:
			while frames < MAX_FRAMES and ctl.is_reacting():
				await get_tree().physics_frame
				frames += 1
				if debug and frames % 6 == 0:
					var line := "DBG f=%d t=%.2f err=%.1f" % [frames, float(ctl.elapsed), float(ctl.debug_error_deg)]
					for pn in ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r", "thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r"]:
						var bb: RigidBody3D = p.parts[pn]
						var e: Vector3 = bb.global_transform.basis.get_euler() * (180.0 / PI)
						line += " %s=(%.0f,%.0f,%.0f)" % [pn, e.x, e.y, e.z]
					print(line)
		elif started and is_ragdoll_case:
			for i in 90:
				await get_tree().physics_frame
			frames = 90
		var m: Dictionary = ctl.metrics()
		var ok: bool = started and bool(m.completed) if not is_ragdoll_case else (started and p.ragdoll and p.dead)
		var rest_err: float = float(m.final_rest_error_deg)
		var hold_active: bool = not ctl.injury_kinds().is_empty()
		var stable: bool = float(m.max_hinge_violation_deg) <= 12.0 and float(m.max_anatomical_excess_deg) <= 25.0 and float(m.max_ang_vel_deg) <= 1400.0 and float(m.max_tilt_deg) <= 55.0
		if not ok or not stable or (not is_ragdoll_case and rest_err > 12.0):
			failures += 1
		print("REACTION_BENCH id=%s ok=%s stable=%s frames=%d comp_t=%.2f err_dur=%.1f ang=%.0f hinge=%.1f excess=%.1f tilt=%.1f rest_err=%.1f injury_hold=%s state=%s dead=%s" % [
			id, str(ok), str(stable), frames, float(m.completion_time), float(m.error_at_duration_deg), float(m.max_ang_vel_deg),
			float(m.max_hinge_violation_deg), float(m.max_anatomical_excess_deg), float(m.max_tilt_deg),
			rest_err, str(hold_active), str(p.state), str(p.dead)])
		p.queue_free()
		await get_tree().physics_frame
	# multi-dummy performance: 6 simultaneous reactions (non-ragdoll scenarios)
	var batch: Array = []
	for i in 6:
		var p: Node3D = _spawn(Vector3(-3.0 + i * 1.2, 0.0, 0.0))
		batch.append(p)
	await get_tree().physics_frame
	var t0 := Time.get_ticks_usec()
	var max_frames := 0
	for i in 6:
		batch[i].play_reaction(ids[i])
	var running := true
	var perf_frames := 0
	while running and perf_frames < 160:
		await get_tree().physics_frame
		perf_frames += 1
		running = false
		for p in batch:
			var c: Node = p.get_node_or_null("ReactionController")
			if c != null and c.is_reacting():
				running = true
		max_frames = maxi(max_frames, perf_frames)
	var dt_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	var avg_ms: float = dt_ms / maxf(float(perf_frames), 1.0)
	print("REACTION_BENCH_PERF dummies=6 frames=%d avg_frame_ms=%.2f" % [perf_frames, avg_ms])
	if perf_frames >= 160:
		failures += 1
	for p in batch:
		p.queue_free()
	print("REACTION_BENCH_RESULT designed=%d failures=%d" % [ids.size(), failures])
	get_tree().quit(0 if failures == 0 else 1)
