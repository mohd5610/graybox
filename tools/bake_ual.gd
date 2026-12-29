extends SceneTree
## Bakes the Quaternius Universal Animation Library (CC0) clips into retargeted
## poses for the 15-part Rthro rig (assets/rthro) used by the third-person bot.
## Output: res://assets/ual/ual_clips.res
## Usage: godot --headless --path . --import        (once, imports the GLB)
##        godot --headless --path . -s tools/bake_ual.gd
##
## Source: res://assets/ual/UAL1_Standard.glb (non root-motion variant) from
## "Universal Animation Library [Standard]" by @Quaternius (CC0 1.0).
##
## Retargeting is world-space orientation deltas relative to the UAL Idle pose
## at t=0 (which matches the Rthro arms-down rest pose), mapped 180 degrees
## around Y because UAL faces +Z and the Rthro rig faces -Z. Left/right bone
## names are swapped because the Rthro asset's _l parts sit on +X (anatomical
## right when facing -Z), while UAL's _l bones sit on +X of a +Z-facing model.

const SRC := "res://assets/ual/UAL1_Standard.glb"
const OUT := "res://assets/ual/ual_clips.res"
const BankScript := preload("res://scripts/ual_clip_bank.gd")
const RigScript := preload("res://scripts/dummy/rig.gd")
const DummyScript := preload("res://scripts/dummy/dummy.gd")

const REF_ANIM := "Idle"
const REF_TIME := 0.0
const FPS := 30.0
## output name -> [UAL animation name, loop, grounded (floor-calibrated)]
const CLIPS := {
	"idle": ["Idle", true, true],
	"walk": ["Walk", true, true],
	"jog": ["Jog_Fwd", true, true],
	"sprint": ["Sprint", true, true],
	"jump_start": ["Jump_Start", false, false],
	"jump_loop": ["Jump", true, false],
	"jump_land": ["Jump_Land", false, false],
}

const PART_BONE := {
	"pelvis": "pelvis",
	"torso": "spine_03",
	"head": "Head",
	"upperarm_l": "upperarm_r",
	"forearm_l": "lowerarm_r",
	"hand_l": "hand_r",
	"upperarm_r": "upperarm_l",
	"forearm_r": "lowerarm_l",
	"hand_r": "hand_l",
	"thigh_l": "thigh_r",
	"shin_l": "calf_r",
	"foot_l": "foot_r",
	"thigh_r": "thigh_l",
	"shin_r": "calf_l",
	"foot_r": "foot_l",
}

var _sk: Skeleton3D
var _lib: AnimationLibrary
var _order: Array[int] = []
var _rest: Array[Transform3D] = []
var _bone_index: Dictionary = {}        # bone name -> index
var _track_maps: Dictionary = {}        # anim name -> {bone idx -> {rot,pos,scale}}
var _flip := Basis(Vector3.UP, PI)

var _rig
var _ref_rot: Dictionary = {}           # UAL bone name -> global rest/reference Basis
var _ref_pelvis := Vector3.ZERO
var _root_scale := Vector3.ONE


func _initialize() -> void:
	var ps: PackedScene = load(SRC)
	if ps == null:
		print("FAILED to load ", SRC)
		quit(1)
		return
	var scene: Node = ps.instantiate()
	_sk = scene.find_child("Skeleton3D", true, false) as Skeleton3D
	var ap := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _sk == null or ap == null:
		print("FAILED: missing Skeleton3D/AnimationPlayer in ", SRC)
		quit(1)
		return
	_lib = ap.get_animation_library("")
	if _lib == null:
		print("FAILED: no default animation library")
		quit(1)
		return
	_setup_skeleton()
	var defs: Dictionary = DummyScript.build_part_defs(1.0, 1.0)
	_rig = RigScript.new(defs)
	# Reference pose (UAL Idle t=0) -> Rthro rest pose (arms down, facing -Z).
	var ref_globals := _sample_globals(REF_ANIM, REF_TIME)
	for part in PART_BONE:
		var bone_name: String = PART_BONE[part]
		_ref_rot[bone_name] = (ref_globals[_bone_index[bone_name]] as Transform3D).basis.orthonormalized()
	_ref_pelvis = (ref_globals[_bone_index["pelvis"]] as Transform3D).origin
	var hip_y: float = _rig.hip_center.y
	# UAL pelvis reference y is ~0.92; our Rthro hip centre is 1.022. Scaling
	# pelvis height/bob in y by that ratio keeps the body height proportional
	# to our longer legs; horizontal sway is left at the UAL metre scale.
	var sy := hip_y / maxf(_ref_pelvis.y, 0.1)
	_root_scale = Vector3(1.0, sy, 1.0)
	print("UAL ref pelvis=%s hip_y=%.4f scale=%s" % [_ref_pelvis.snapped(Vector3.ONE * 0.001), hip_y, _root_scale.snapped(Vector3.ONE * 0.001)])

	var out := {}
	for clip_name in CLIPS:
		var spec: Array = CLIPS[clip_name]
		var ual_name: String = spec[0]
		var looped: bool = spec[1]
		var grounded: bool = spec[2]
		if not _lib.has_animation(ual_name):
			print("SKIP missing animation: ", ual_name)
			continue
		var anim := _lib.get_animation(ual_name)
		var dur := anim.length
		var count := int(round(dur * FPS)) if looped else int(ceil(dur * FPS)) + 1
		var raw: Array = []
		for fi in count:
			var t: float = minf(float(fi) / FPS, dur)
			raw.append(_retarget(_sample_globals(ual_name, t)))
		if grounded:
			_calibrate_floor(raw)
		var flat := PackedFloat32Array()
		flat.resize(count * BankScript.FRAME_FLOATS)
		for fi in count:
			_pack_pose(raw[fi], flat, fi * BankScript.FRAME_FLOATS)
		out[clip_name] = {
			"duration": dur,
			"loop": looped,
			"fps": FPS,
			"frames": flat,
		}
		_report(clip_name, ual_name, dur, count, raw, grounded)

	var bank := BankScript.new()
	bank.clips = out
	var err := ResourceSaver.save(bank, OUT)
	print("saved ", OUT, " err=", err, " clips=", out.size(), " bytes=", FileAccess.open(OUT, FileAccess.READ).get_length())
	scene.free()
	quit(0 if err == OK else 1)


func _setup_skeleton() -> void:
	var n := _sk.get_bone_count()
	_rest.resize(n)
	for i in n:
		_bone_index[String(_sk.get_bone_name(i))] = i
		_rest[i] = _sk.get_bone_rest(i)
	# parent-before-child order
	var depths: Array = []
	for i in n:
		var d := 0
		var p := _sk.get_bone_parent(i)
		while p >= 0:
			d += 1
			p = _sk.get_bone_parent(p)
		depths.append(d)
	_order.clear()
	for i in n:
		_order.append(i)
	_order.sort_custom(func(a, b): return depths[a] < depths[b])
	for an in _lib.get_animation_list():
		var anim := _lib.get_animation(an)
		var map := {}
		for ti in anim.get_track_count():
			var path := String(anim.track_get_path(ti))
			if not path.contains(":"):
				continue
			var bone_name := path.get_slice(":", 1)
			if not _bone_index.has(bone_name):
				continue
			var bi: int = _bone_index[bone_name]
			if not map.has(bi):
				map[bi] = {"rot": -1, "pos": -1, "scale": -1}
			var typ := anim.track_get_type(ti)
			if typ == Animation.TYPE_ROTATION_3D:
				map[bi]["rot"] = ti
			elif typ == Animation.TYPE_POSITION_3D:
				map[bi]["pos"] = ti
			elif typ == Animation.TYPE_SCALE_3D:
				map[bi]["scale"] = ti
		_track_maps[an] = map


func _sample_globals(anim_name: String, t: float) -> Array:
	var anim := _lib.get_animation(anim_name)
	var map: Dictionary = _track_maps[anim_name]
	var n := _rest.size()
	var local: Array[Transform3D] = []
	local.resize(n)
	for i in n:
		var rest: Transform3D = _rest[i]
		var rot := rest.basis.orthonormalized().get_rotation_quaternion()
		var pos := rest.origin
		var scl := rest.basis.get_scale()
		var m = map.get(i)
		if m != null:
			if m["rot"] >= 0:
				rot = anim.rotation_track_interpolate(m["rot"], t)
			if m["pos"] >= 0:
				pos = anim.position_track_interpolate(m["pos"], t)
			if m["scale"] >= 0:
				scl = anim.scale_track_interpolate(m["scale"], t)
		local[i] = Transform3D(Basis(rot) * Basis.from_scale(scl), pos)
	var globals: Array[Transform3D] = []
	globals.resize(n)
	for i in _order:
		var p := _sk.get_bone_parent(i)
		globals[i] = local[i] if p < 0 else globals[p] * local[i]
	return globals


func _retarget(globals: Array) -> Dictionary:
	var pose := {"root_pos": Vector3.ZERO, "root": Quaternion.IDENTITY, "q": {}}
	var world_b: Dictionary = {}
	for part in RigScript.ORDER:
		var bone_name: String = PART_BONE[part]
		var g: Transform3D = globals[_bone_index[bone_name]]
		var d_model: Basis = g.basis.orthonormalized() * (_ref_rot[bone_name] as Basis).transposed()
		var d_person: Basis = (_flip * d_model * _flip.transposed()).orthonormalized()
		world_b[part] = d_person
		if part == "pelvis":
			pose.root = d_person.get_rotation_quaternion()
		else:
			var parent: String = _rig.parent[part]
			var local_b: Basis = (world_b[parent] as Basis).transposed() * d_person
			pose.q[part] = local_b.get_rotation_quaternion().normalized()
	var p_anim: Vector3 = (globals[_bone_index["pelvis"]] as Transform3D).origin
	var dpos: Vector3 = p_anim - _ref_pelvis
	pose.root_pos = (_flip * dpos) * _root_scale
	return pose


func _calibrate_floor(frames: Array) -> void:
	# Shift the clip vertically so its lowest foot contact touches y=0.
	var skip := {}
	for part in RigScript.ORDER:
		if part != "foot_l" and part != "foot_r":
			skip[part] = true
	var min_lo := INF
	for pose in frames:
		var xf: Dictionary = _rig.fk(pose)
		var lo: float = _rig.lowest_y(xf, skip)
		min_lo = minf(min_lo, lo)
	if min_lo == INF:
		return
	for pose in frames:
		var rp: Vector3 = pose.root_pos
		rp.y -= min_lo
		pose.root_pos = rp


func _pack_pose(pose: Dictionary, flat: PackedFloat32Array, off: int) -> void:
	var rp: Vector3 = pose.root_pos
	flat[off] = rp.x
	flat[off + 1] = rp.y
	flat[off + 2] = rp.z
	var rq: Quaternion = pose.root
	flat[off + 3] = rq.x
	flat[off + 4] = rq.y
	flat[off + 5] = rq.z
	flat[off + 6] = rq.w
	var q: Dictionary = pose.q
	for j in BankScript.BONES.size():
		var name: String = BankScript.BONES[j]
		var bq: Quaternion = q.get(name, Quaternion.IDENTITY)
		var o := off + 7 + j * 4
		flat[o] = bq.x
		flat[o + 1] = bq.y
		flat[o + 2] = bq.z
		flat[o + 3] = bq.w


func _report(clip_name: String, ual_name: String, dur: float, count: int, frames: Array, grounded: bool) -> void:
	# foot z excursion in person space -> nominal cycle speed for playback rate
	var min_z := {"foot_l": INF, "foot_r": INF}
	var max_z := {"foot_l": -INF, "foot_r": -INF}
	var min_fy := INF
	var max_fy := -INF
	for pose in frames:
		var xf: Dictionary = _rig.fk(pose)
		for fn in ["foot_l", "foot_r"]:
			var t: Transform3D = xf[fn]
			var z := t.origin.z
			min_z[fn] = minf(min_z[fn], z)
			max_z[fn] = maxf(max_z[fn], z)
			min_fy = minf(min_fy, t.origin.y)
			max_fy = maxf(max_fy, t.origin.y)
	var z_range: float = maxf(max_z["foot_l"] - min_z["foot_l"], max_z["foot_r"] - min_z["foot_r"])
	# each step the planted foot sweeps z_range, two steps per cycle
	var nominal_speed := (2.0 * z_range) / maxf(dur, 0.001)
	print("BAKED %-10s <- %-11s dur=%.3f frames=%d grounded=%s foot_y=%.3f..%.3f z_range=%.3f nominal_speed=%.2f m/s (%.2f cycles/s at 5m/s / %.2f at 9m/s)" % [
		clip_name, ual_name, dur, count, str(grounded), min_fy, max_fy, z_range, nominal_speed,
		5.0 / maxf(nominal_speed, 0.01) / maxf(dur, 0.01), 9.0 / maxf(nominal_speed, 0.01) / maxf(dur, 0.01)])
