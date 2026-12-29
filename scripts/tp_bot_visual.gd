extends Node3D
## Visual-only Rthro bot for the third-person player.
##
## Built from the same baked model parts and gray skin material as the sandbox
## dummies (scripts/dummy/dummy.gd), and posed with the shared 15-part Rig.
## Idle/walk/jog/sprint and the jump/land cycle are retargeted clips from the
## Quaternius Universal Animation Library (CC0, assets/ual/ual_clips.res, baked
## by tools/bake_ual.gd); the procedural gait in this file is the fallback.
## Weapon carry, aim, reload, recoil and the arm IK stay procedural on top.
## It replaces the addon's plush bear inside VisualRoot while leaving the addon
## scene/state machine intact.
##
## This node's local space is "person space": the body stands at the origin
## with its feet on y = 0 and faces -Z. player_tp rotates it by PI inside
## VisualRoot so the addon's +Z-facing model convention still holds.

const DummyScript := preload("res://scripts/dummy/dummy.gd")
const Rig := preload("res://scripts/dummy/rig.gd")

const PARTS_DIR := "res://assets/rthro/parts/"
const HEIGHT := 1.0
const BUILD := 1.0
const SKIN_COLOR := Color(0.5, 0.51, 0.54)
const FACE_COLOR := Color(0.065, 0.07, 0.08)

## Two-handed rifle hold in person space. +X is the shoulder the over-the-
## shoulder camera looks over; -Z is downrange. Mirrors the war soldier hold
## (scripts/war/war_soldier_view.gd) onto the camera-side shoulder.
## Held in the +X shoulder pocket (shoulder joint is at x ~ 0.18, torso edge
## ~ 0.21) so the rifle clears the torso silhouette from the shoulder camera
## instead of disappearing behind the chest.
const RIFLE_AIM_POS := Vector3(0.200, 1.385, -0.215)
const RIFLE_LOW_POS := Vector3(0.195, 1.270, -0.205)
const RIFLE_LOW_ROT := Vector3(-24.0, -12.0, 16.0)
## Grip, support and magazine points in rifle space: -Z points at the muzzle.
const GRIP_POINT := Vector3(0.0, -0.070, 0.012)
const FORE_POINT := Vector3(0.0, -0.020, -0.205)
const MAG_POINT := Vector3(0.002, -0.165, -0.028)
## Grenade ready position (held grenade centre, person space).
const GRENADE_CENTER := Vector3(0.200, 1.190, -0.230)
## Offset of the addon's held grenade mesh inside GunRoot.
const GRENADE_CHILD_OFFSET := Vector3(0.0, 0.0, -0.1)
## Hand centre sits this far past the wrist joint; the IK target is the wrist.
const HAND_REACH := 0.065
## AimModifier-style upper-body bend (adapted from the RE4-style third-person
## template): while aiming, distribute the camera pitch over the torso and head
## so the shoulders and rifle follow the crosshair instead of the arms alone.
const AIM_TORSO_GAIN := 0.55
const AIM_TORSO_MAX := 28.0
const AIM_HEAD_GAIN := 0.85
const AIM_HEAD_MAX := 45.0

## Retargeted Quaternius Universal Animation Library clips (tools/bake_ual.gd).
const UAL_CLIPS_PATH := "res://assets/ual/ual_clips.res"
## Ground speed each baked loco clip covers at playback rate 1 (m/s), measured
## from planted-foot motion, and the speed bands where idle -> walk -> jog ->
## sprint crossfades happen. Walking (1.7 m/s) plays the walk clip at ~1.57x;
## sprinting (9.0 m/s) plays the sprint clip at ~0.96x; the jog band only
## carries the acceleration between them.
const UAL_WALK_NOMINAL := 1.08
const UAL_JOG_NOMINAL := 6.3
const UAL_SPRINT_NOMINAL := 9.4
const UAL_WALK_MAX_RATE := 2.05
const UAL_IDLE_OUT := Vector2(0.10, 0.55)
const UAL_WALK_OUT := Vector2(2.8, 4.2)
const UAL_JOG_OUT := Vector2(5.9, 7.5)
## Jump_Start covers crouch/launch/air/land (airborne from ~0.08 s to ~1.0 s).
const UAL_AIR_START_T := 0.08
const UAL_AIR_END_T := 1.0
const UAL_AIR_RATE := 1.35
## Jump_Land: upright on touchdown, deepest crouch ~0.2 s, recovered by ~0.8 s.
## It only plays as a full crouch when landing (nearly) in place; a moving
## landing crossfades from the air pose straight into the gait.
const UAL_LAND_START_T := 0.04
const UAL_LAND_RATE := 1.5
const UAL_LAND_TOTAL := 0.68
const UAL_LAND_BLEND := 0.50
const UAL_LAND_SPEED_OUT := Vector2(0.6, 2.4)
const UAL_AIR_FADE := 0.14

# --- inputs written by player_tp every frame before update_pose() ---
var speed := 0.0
var on_floor := true
var vel_y := 0.0
var run_state := false
var aiming := false
var aim_pitch := 0.0
var reloading := false
var reload_frac := 0.0
var weapon := 0
var kick := 0.0
var throw_t := 0.0
var switch_w := 0.0

var _rig
var _defs: Dictionary = {}
var _parts: Dictionary = {}
var _skin_mat: StandardMaterial3D
var _scale_vec := Vector3(BUILD, HEIGHT, BUILD)
var _t := 0.0
var _phase := 0.0
var _run_w := 0.0
var _aim_w := 0.0
var _prop_xf := Transform3D.IDENTITY
var _bank: Resource
var _idle_t := 0.0
var _loc_phase := 0.0
var _airborne := false
var _air_t := 0.0
var _air_clip_t := 0.0
var _prev_vel_y := 0.0
var _land_t := -1.0
var _last_air_pose: Dictionary = {}
var _land_from: Dictionary = {}


func _ready() -> void:
	_build()


func _build() -> void:
	_defs = DummyScript.build_part_defs(HEIGHT, BUILD)
	_rig = Rig.new(_defs)
	if ResourceLoader.exists(UAL_CLIPS_PATH):
		_bank = load(UAL_CLIPS_PATH)
	_skin_mat = StandardMaterial3D.new()
	_skin_mat.albedo_color = SKIN_COLOR
	_skin_mat.roughness = 0.62
	_skin_mat.metallic_specular = 0.35
	for pname in Rig.ORDER:
		if not _defs.has(pname):
			continue
		var mi := MeshInstance3D.new()
		mi.name = pname
		var res_path: String = PARTS_DIR + pname + ".res"
		if ResourceLoader.exists(res_path):
			mi.mesh = load(res_path)
		else:
			var bm := BoxMesh.new()
			bm.size = _defs[pname].size
			mi.mesh = bm
		mi.material_override = _skin_mat
		add_child(mi)
		_parts[pname] = mi
	if _parts.has("head"):
		_build_face(_parts["head"], _defs["head"].size)
	update_pose(0.0)


## Same simple dark box face as the sandbox dummies: two eyes, brows, mouth on
## the front (-Z) of the head.
func _build_face(head: MeshInstance3D, hsize: Vector3) -> void:
	var face_mat := StandardMaterial3D.new()
	face_mat.albedo_color = FACE_COLOR
	face_mat.roughness = 0.55
	var zf := -hsize.z * 0.48
	for s in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var em := BoxMesh.new()
		em.size = Vector3(hsize.x * 0.17, hsize.y * 0.075, 0.02)
		eye.mesh = em
		eye.material_override = face_mat
		eye.position = Vector3(s * hsize.x * 0.22, hsize.y * 0.07, zf)
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(eye)
		var brow := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(hsize.x * 0.24, hsize.y * 0.035, 0.02)
		brow.mesh = bm
		brow.material_override = face_mat
		brow.position = Vector3(s * hsize.x * 0.22, hsize.y * 0.18, zf)
		brow.rotation.z = s * 0.12
		brow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(brow)
	var mouth := MeshInstance3D.new()
	var mm := BoxMesh.new()
	mm.size = Vector3(hsize.x * 0.34, hsize.y * 0.04, 0.02)
	mouth.mesh = mm
	mouth.material_override = face_mat
	mouth.position = Vector3(0.0, -hsize.y * 0.24, zf)
	mouth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	head.add_child(mouth)


# ---------------------------------------------------------------- prop

## Person-space transform of the weapon prop (GunRoot) for this frame.
func get_prop_transform() -> Transform3D:
	return _prop_xf


# ---------------------------------------------------------------- animation

func update_pose(delta: float) -> void:
	_t += delta
	throw_t = maxf(0.0, throw_t - delta)
	_run_w = move_toward(_run_w, 1.0 if run_state else 0.0, delta * 4.0)
	_aim_w = move_toward(_aim_w, 1.0 if aiming else 0.0, delta * 10.0)
	var p: Dictionary
	if _bank != null:
		p = _ual_pose(delta)
	else:
		p = _stance()
		if on_floor and speed > 0.25:
			_apply_gait(p, delta, speed)
		else:
			_apply_idle(p)
		if not on_floor:
			_apply_air(p)
	if _aim_w > 0.001:
		_apply_aim_stance(p)
	if reloading:
		_apply_reload_dip(p)
	var fx: Dictionary = _rig.fk(p)
	if weapon == 2:
		_prop_xf = _grenade_transform()
	else:
		_prop_xf = _rifle_transform(fx)
	_solve_arms(p, fx)
	var out: Dictionary = _rig.fk(p)
	for pname in _parts:
		var mi: MeshInstance3D = _parts[pname]
		var t: Transform3D = out[pname]
		mi.transform = Transform3D(t.basis * Basis.from_scale(_scale_vec), t.origin)


func _stance() -> Dictionary:
	return Rig.from_deg({
		"root_pos": Vector3(0.0, -0.012, 0.0),
		"torso": Vector3(1.2, 0.0, 0.0),
		"head": Vector3(-2.5, 0.0, 0.0),
		"upperarm_l": Vector3(3.0, 0.0, 3.5), "upperarm_r": Vector3(3.0, 0.0, -3.5),
		"forearm_l": Vector3(9.0, 0.0, 0.0), "forearm_r": Vector3(9.0, 0.0, 0.0),
		"hand_l": Vector3(3.0, 6.0, 0.0), "hand_r": Vector3(3.0, -6.0, 0.0),
	})


func _apply_idle(p: Dictionary) -> void:
	var breath := sin(_t * 1.7)
	var shift := sin(_t * 0.62)
	p.root_pos = Vector3(shift * 0.008, -0.012 - 0.003 * (0.5 + 0.5 * breath), 0.0)
	var look_yaw := sin(_t * 0.41) * 6.0 * (1.0 - 0.85 * _aim_w)
	p.q["torso"] = Rig.qdeg(Vector3(1.2 + breath * 0.5, look_yaw * 0.15, shift * 1.1 + breath * 0.2))
	p.q["head"] = Rig.qdeg(Vector3(-2.5 - breath * 0.4, look_yaw, -shift * 0.4))
	_plant_legs(p, 1.06)


func _apply_air(p: Dictionary) -> void:
	var rise := clampf((vel_y + 4.0) / 10.0, 0.0, 1.0)
	p.root_pos = Vector3(0.0, -0.01, 0.0)
	p.q["torso"] = Rig.qdeg(Vector3(-6.0 - 3.0 * rise, 0.0, 0.0))
	p.q["head"] = Rig.qdeg(Vector3(-2.0 + 4.0 * rise, 0.0, 0.0))
	p.q["thigh_l"] = Rig.qdeg(Vector3(lerpf(14.0, 36.0, rise), 0.0, 3.0))
	p.q["shin_l"] = Rig.qdeg(Vector3(lerpf(-24.0, -58.0, rise), 0.0, 0.0))
	p.q["foot_l"] = Rig.qdeg(Vector3(lerpf(6.0, 14.0, rise), 0.0, 0.0))
	p.q["thigh_r"] = Rig.qdeg(Vector3(lerpf(4.0, 14.0, rise), 0.0, -3.0))
	p.q["shin_r"] = Rig.qdeg(Vector3(lerpf(-16.0, -32.0, rise), 0.0, 0.0))
	p.q["foot_r"] = Rig.qdeg(Vector3(lerpf(4.0, 10.0, rise), 0.0, 0.0))


func _apply_aim_stance(p: Dictionary) -> void:
	var w := _aim_w
	# +X on upright torso/head pitches the chest and face up, matching the
	# camera's rotation.x (+ = looking up). The torso carries a damped share of
	# the aim pitch; the head adds the remainder so the face still tracks the
	# reticle without over-bending the neck.
	var pitch_deg := rad_to_deg(aim_pitch)
	var torso_pitch := clampf(pitch_deg * AIM_TORSO_GAIN, -AIM_TORSO_MAX, AIM_TORSO_MAX)
	var head_pitch := clampf(pitch_deg * AIM_HEAD_GAIN, -AIM_HEAD_MAX, AIM_HEAD_MAX)
	p.root_pos.y -= 0.022 * w
	p.q["torso"] = Rig.qdeg(Vector3((-4.0 + torso_pitch) * w, -8.0 * w, 0.0)) * (p.q["torso"] as Quaternion)
	p.q["head"] = Rig.qdeg(Vector3((2.0 + head_pitch - torso_pitch) * w, 7.0 * w, 0.0)) * (p.q["head"] as Quaternion)


func _apply_reload_dip(p: Dictionary) -> void:
	var dip := sin(clampf(reload_frac * 1.1, 0.0, 1.0) * PI)
	p.root_pos.y -= 0.025 * dip
	p.q["torso"] = Rig.qdeg(Vector3(5.0 * dip, -4.0 * dip, 0.0)) * (p.q["torso"] as Quaternion)
	p.q["head"] = Rig.qdeg(Vector3(13.0 * dip, 4.0 * dip, 0.0)) * (p.q["head"] as Quaternion)


## Planted standing legs, same IK setup as the ambient crowd.
func _plant_legs(p: Dictionary, spread: float) -> void:
	var x: Dictionary = _rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for s: String in ["l", "r"]:
		var sg := 1.0 if s == "l" else -1.0
		var fn := "foot_" + s
		var ankle: Vector3 = _rig.piv[fn]
		ankle.x *= spread
		var foot_b := Basis(Vector3.UP, -sg * deg_to_rad(6.0))
		var hip: Vector3 = _rig.joint_pos(pel, "thigh_" + s)
		var toe := foot_b * Vector3(0, 0, -1)
		toe.y = 0.0
		toe = toe.normalized()
		var pole := hip + toe + foot_b * Vector3(sg * 0.12, 0.0, 0.0) + Vector3(0.0, -0.25, 0.0)
		_rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)


## Speed-driven walk/run cycle; feet are solved onto the ground with IK so
## the gait matches the ambient crowd's stride.
func _apply_gait(p: Dictionary, delta: float, spd: float) -> void:
	var run_w := _run_w
	var S := lerpf(0.42, 0.66, run_w)
	var duty := lerpf(0.60, 0.42, run_w)
	var cyc := 2.0 * S / maxf(spd * duty, 0.05)
	_phase = fposmod(_phase + TAU * delta * spd / cyc, TAU)
	var u_l := fposmod(_phase / TAU, 1.0)
	var u_r := fposmod(u_l + 0.5, 1.0)
	var cs := cos(_phase)
	var sn := sin(_phase)
	var c2 := cos(_phase * 2.0)
	var aim_damp := 1.0 - 0.5 * _aim_w
	p.root_pos = Vector3(0.014 * sn, -0.022 - (0.012 + 0.014 * run_w) * c2, 0.0)
	p.root = Rig.qdeg(Vector3(1.0 * run_w, -3.5 * cs * aim_damp, 1.2 * sn * aim_damp))
	var lean := lerpf(-4.0, -13.0, run_w) - 3.0 * _aim_w
	p.q["torso"] = Rig.qdeg(Vector3(lean, 5.5 * cs * aim_damp, -1.2 * sn * aim_damp))
	p.q["head"] = Rig.qdeg(Vector3(lerpf(-2.5, 4.0, run_w), -3.0 * cs * (1.0 - 0.7 * _aim_w), 0.0))
	var x: Dictionary = _rig.fk(p)
	var pel: Transform3D = x["pelvis"]
	for idx in 2:
		var s := "l" if idx == 0 else "r"
		var sg := 1.0 if s == "l" else -1.0
		var u: float = u_l if idx == 0 else u_r
		var fz := 0.0
		var lift := 0.0
		var pitch := 0.0
		if u < duty:
			var su := u / duty
			fz = lerpf(-S, S, su)
			var hf := clampf((u - (duty - 0.16)) / 0.16, 0.0, 1.0)
			pitch = -0.34 * hf
		else:
			var w := (u - duty) / (1.0 - duty)
			fz = lerpf(S, -S, smoothstep(0.0, 1.0, w))
			lift = (0.075 + 0.085 * run_w) * sin(PI * w)
			pitch = lerpf(-0.34, 0.16, smoothstep(0.0, 0.5, w)) - 0.16 * smoothstep(0.55, 1.0, w)
		lift += 0.115 * absf(pitch)
		var fn := "foot_" + s
		var ank: Vector3 = _rig.piv[fn]
		var foot_b := Basis(Vector3.UP, -sg * deg_to_rad(6.0)) * Basis(Vector3.RIGHT, pitch)
		var ankle := Vector3(ank.x * 1.02, ank.y + lift, ank.z + fz)
		var pole := ankle + Vector3(sg * 0.10, 0.32, -0.50)
		_rig.solve_limb(p, "leg_" + s, pel, ankle, pole, 1.0, foot_b)


# ---------------------------------------------------------------- UAL clips

## Full-body pose for this frame from the retargeted UAL clip bank: grounded
## locomotion blends idle/walk/jog/sprint by speed, airborne plays Jump_Start
## (rising + early fall) then Jump_Loop, touchdown crossfades Jump_Land in and
## back out to the locomotion pose.
func _ual_pose(delta: float) -> Dictionary:
	_idle_t += delta
	# Floor hysteresis: a couple of frames of is_on_floor() flicker while
	# running over seams must not pop the jump clips in and out.
	if not on_floor:
		_air_t += delta
	else:
		_air_t = 0.0
	var air_now := not on_floor and (vel_y > 0.5 or _air_t > 0.05 or _airborne)
	if air_now and not _airborne:
		_air_clip_t = UAL_AIR_START_T if vel_y > 0.5 else UAL_AIR_END_T + 0.01
	elif air_now and vel_y > 3.0 and _prev_vel_y < 1.0:
		# Double jump: replay the launch part of Jump_Start.
		_air_clip_t = UAL_AIR_START_T
	if air_now:
		_air_clip_t += delta * UAL_AIR_RATE
	elif _airborne:
		_land_t = 0.0
		_land_from = _last_air_pose
	_airborne = air_now
	_prev_vel_y = vel_y

	if air_now:
		if _air_clip_t <= UAL_AIR_END_T and _bank.has_clip("jump_start"):
			_last_air_pose = _bank.sample("jump_start", _air_clip_t)
		else:
			_last_air_pose = _bank.sample("jump_loop", _air_t)
		return _last_air_pose
	var pose := _sample_ground(delta)
	if _land_t >= 0.0:
		pose = _blend_landing(pose, delta)
	return pose


## Grounded locomotion: weight-blended idle/walk/jog/sprint sampled on one
## shared cycle phase, so crossfades keep footfalls aligned.
func _sample_ground(delta: float) -> Dictionary:
	var spd := maxf(speed, 0.0)
	var a := smoothstep(UAL_IDLE_OUT.x, UAL_IDLE_OUT.y, spd)
	var b := smoothstep(UAL_WALK_OUT.x, UAL_WALK_OUT.y, spd)
	var c := smoothstep(UAL_JOG_OUT.x, UAL_JOG_OUT.y, spd)
	var w_idle := 1.0 - a
	var w_walk := a * (1.0 - b)
	var w_jog := a * b * (1.0 - c)
	var w_sprint := a * b * c

	# Each clip plays at the rate matching its nominal ground speed to the
	# actual speed (clamped so extreme speeds do not turn into a blur).
	var r_walk := clampf(spd / UAL_WALK_NOMINAL, 0.7, UAL_WALK_MAX_RATE)
	var r_jog := clampf(spd / UAL_JOG_NOMINAL, 0.8, 1.4)
	var r_sprint := clampf(spd / UAL_SPRINT_NOMINAL, 0.85, 1.25)
	var dur_walk: float = maxf(_bank.clip_duration("walk"), 0.05)
	var dur_jog: float = maxf(_bank.clip_duration("jog"), 0.05)
	var dur_sprint: float = maxf(_bank.clip_duration("sprint"), 0.05)
	var cadence := 0.0
	if w_walk > 0.0001:
		cadence += w_walk * r_walk / dur_walk
	if w_jog > 0.0001:
		cadence += w_jog * r_jog / dur_jog
	if w_sprint > 0.0001:
		cadence += w_sprint * r_sprint / dur_sprint
	_loc_phase = fposmod(_loc_phase + cadence * delta, 1.0)
	# Keep the procedural rifle bob in step with the animated stride.
	_phase = _loc_phase * TAU

	var idle_pose: Dictionary = _bank.sample("idle", _idle_t)
	var move_w := 1.0 - w_idle
	if move_w <= 0.0001:
		return idle_pose
	var gait: Dictionary = _bank.sample("walk", _loc_phase * dur_walk)
	var w_tail := w_jog + w_sprint
	if w_tail > 0.0001:
		var jpose: Dictionary = _bank.sample("jog", _loc_phase * dur_jog)
		if w_sprint > 0.0001:
			jpose = Rig.blend(jpose, _bank.sample("sprint", _loc_phase * dur_sprint), w_sprint / w_tail)
		gait = Rig.blend(gait, jpose, w_tail / move_w)
	return Rig.blend(idle_pose, gait, move_w)


## Touchdown recovery: crossfade the airborne pose into the ground pose, then
## (when landing roughly in place) absorb the impact with the Jump_Land crouch
## and fade back into the locomotion pose.
func _blend_landing(ground_pose: Dictionary, delta: float) -> Dictionary:
	var out := ground_pose
	if _land_t < UAL_AIR_FADE and not _land_from.is_empty():
		var k := _land_t / UAL_AIR_FADE
		out = Rig.blend(_land_from, out, k * k * (3.0 - 2.0 * k))
	var w := 1.0 - smoothstep(UAL_LAND_SPEED_OUT.x, UAL_LAND_SPEED_OUT.y, maxf(speed, 0.0))
	if w > 0.0001 and _bank.has_clip("jump_land"):
		if _land_t > UAL_LAND_BLEND:
			w *= clampf(1.0 - (_land_t - UAL_LAND_BLEND) / (UAL_LAND_TOTAL - UAL_LAND_BLEND), 0.0, 1.0)
		if w > 0.0001:
			var lp: Dictionary = _bank.sample("jump_land", UAL_LAND_START_T + _land_t * UAL_LAND_RATE)
			out = Rig.blend(out, lp, w * w * (3.0 - 2.0 * w))
	_land_t += delta
	if _land_t >= UAL_LAND_TOTAL:
		_land_t = -1.0
		_land_from = {}
	return out


# ---------------------------------------------------------------- weapon

func _rifle_transform(fx: Dictionary) -> Transform3D:
	var w := _aim_w
	var tq: Transform3D = fx["torso"]
	var torso_rest: Vector3 = _rig.pos["torso"]
	var sw := smoothstep(0.0, 1.0, clampf(switch_w, 0.0, 1.0))
	# --- low-ready carry: rides in the chest's frame, so it follows breathing,
	# lean and sway, and bobs with the gait
	var gait := 1.0 if (on_floor and speed > 0.25) else 0.0
	var bob := 0.4 + 0.6 * _run_w
	var low_pos := RIFLE_LOW_POS
	low_pos.y += sin(_t * 1.9) * 0.004 + sin(_phase * 2.0 + 0.6) * 0.009 * gait * bob
	low_pos.y -= 0.18 * sw
	var low_rot := RIFLE_LOW_ROT
	low_rot.x += sin(_phase * 2.0 + 0.6) * 1.6 * gait - 22.0 * sw
	var low_b := Basis.from_euler(Vector3(deg_to_rad(low_rot.x), deg_to_rad(low_rot.y), deg_to_rad(low_rot.z)))
	var xf := Transform3D(
		tq.basis * low_b,
		tq.origin + tq.basis * (low_pos - torso_rest)
	)
	# --- shouldered aim: the torso is bladed and swaying, so the rifle's
	# orientation is locked to the camera (person-space -Z), while its origin
	# still rides the chest. That keeps the barrel on the crosshair.
	if w > 0.0001:
		var aim_pos := RIFLE_AIM_POS
		aim_pos.y -= 0.17 * sw
		var aim_origin := tq.origin + tq.basis * (aim_pos - torso_rest)
		var aim_deg := rad_to_deg(aim_pitch) + sin(_t * 0.95) * 0.3 - 20.0 * sw
		var aim_b := Basis.from_euler(Vector3(deg_to_rad(aim_deg), 0.0, 0.0))
		xf.basis = xf.basis.orthonormalized().slerp(aim_b, w)
		xf.origin = xf.origin.lerp(aim_origin, w)
	# --- recoil kick and reload dip in the rifle's own frame
	if kick > 0.0001:
		xf.basis = xf.basis * Basis(Vector3.RIGHT, deg_to_rad(3.0 * kick))
		xf.origin += xf.basis * Vector3(0.0, 0.0, 0.025 * kick)
	if reloading:
		var dip := sin(clampf(reload_frac * 1.1, 0.0, 1.0) * PI)
		xf.basis = xf.basis * Basis(Vector3.RIGHT, deg_to_rad(-16.0 * dip))
		xf.origin += xf.basis * Vector3(0.0, -0.05 * dip, 0.0)
	return xf


func _grenade_transform() -> Transform3D:
	var center := GRENADE_CENTER
	center.y -= 0.12 * smoothstep(0.0, 1.0, clampf(switch_w, 0.0, 1.0))
	if throw_t > 0.0:
		var u := clampf(1.0 - throw_t / 0.30, 0.0, 1.0)
		var swing := sin(u * PI)
		center += Vector3(-0.02, 0.06, -0.26) * swing
	return Transform3D(Basis.IDENTITY, center - GRENADE_CHILD_OFFSET)


func _wrist_target(target: Vector3, shoulder: Vector3) -> Vector3:
	var to_sh := shoulder - target
	if to_sh.length() > 0.001:
		return target + to_sh.normalized() * HAND_REACH
	return target


func _solve_arms(p: Dictionary, fx: Dictionary) -> void:
	var torso_xf: Transform3D = fx["torso"]
	var sh_plus: Vector3 = _rig.joint_pos(torso_xf, "upperarm_l")
	var sh_minus: Vector3 = _rig.joint_pos(torso_xf, "upperarm_r")
	if weapon == 2:
		var center: Vector3 = _prop_xf * (-GRENADE_CHILD_OFFSET)
		_rig.solve_limb(
			p, "arm_l", torso_xf,
			_wrist_target(center, sh_plus),
			sh_plus + Vector3(0.55, -0.50, 0.30), 1.0, null
		)
		return
	var grip: Vector3 = _prop_xf * GRIP_POINT
	var fore: Vector3 = _prop_xf * FORE_POINT
	var magp: Vector3 = _prop_xf * MAG_POINT
	var support_tgt := fore
	if reloading:
		var dip := sin(clampf(reload_frac * 1.1, 0.0, 1.0) * PI)
		support_tgt = fore.lerp(magp + Vector3(0.0, -0.02, 0.02), dip)
	# camera-side (+X) arm is the trigger hand; the other arm supports the fore-end
	_rig.solve_limb(
		p, "arm_l", torso_xf,
		_wrist_target(grip, sh_plus),
		sh_plus + Vector3(0.60, -0.45, 0.35), 1.0, null
	)
	_rig.solve_limb(
		p, "arm_r", torso_xf,
		_wrist_target(support_tgt, sh_minus),
		sh_minus + Vector3(-0.50, -0.55, 0.15), 1.0, null
	)
