extends SceneTree
## One-time tool: bakes the Roblox Rthro R15 dummy FBX (res://assets/rthro/T-Pose.fbx)
## into 15 rigid body-part meshes (rest pose, CPU-skinned) + joints metadata.
## Output: res://assets/rthro/parts/<part>.res + res://assets/rthro/model.json
## Usage: godot --headless --path . -s tools/bake_rthro.gd
##
## The FBX is a T-pose skinned mesh + a 41 bone mixamo-style rig whose rest pose
## has the arms down. Each RthroRig* mesh is one R15 body part. We CPU-skin each
## part into the rest pose, rotate 180 deg so the character faces -Z (Godot
## forward), scale to TARGET_HEIGHT, and store it centered on its own AABB.

const SRC := "res://assets/rthro/T-Pose.fbx"
const OUT_DIR := "res://assets/rthro/parts"
const MODEL_JSON := "res://assets/rthro/model.json"
const TARGET_HEIGHT := 1.84

# Game-side part name -> model bone name (game _l is at +X; model's Left* is at +X
# BEFORE the 180 deg flip, so after the flip game _l comes from the model's Right* bones).
const PIVOT_BONE := {
	"torso": "mixamorig_Spine",
	"head": "mixamorig_Neck",
	"upperarm_l": "mixamorig_RightArm",
	"forearm_l": "mixamorig_RightForeArm",
	"hand_l": "mixamorig_RightHand",
	"upperarm_r": "mixamorig_LeftArm",
	"forearm_r": "mixamorig_LeftForeArm",
	"hand_r": "mixamorig_LeftHand",
	"thigh_l": "mixamorig_RightUpLeg",
	"shin_l": "mixamorig_RightLeg",
	"foot_l": "mixamorig_RightFoot",
	"thigh_r": "mixamorig_LeftUpLeg",
	"shin_r": "mixamorig_LeftLeg",
	"foot_r": "mixamorig_LeftFoot",
}

func _init() -> void:
	var ps: PackedScene = load(SRC)
	if ps == null:
		print("FAILED to load ", SRC)
		quit(1)
		return
	var root: Node = ps.instantiate()
	var skel: Skeleton3D = _find_skel(root)
	var meshes: Array = []
	_collect_meshes(root, meshes)
	print("skeleton bones=", skel.get_bone_count(), " meshes=", meshes.size())

	# Scale from the skinned rest-pose bounds.
	var skinned_list: Array = []
	var top := 0.0
	for m in meshes:
		var mi: MeshInstance3D = m
		var sk := _skin_mesh(mi, skel)
		skinned_list.append(sk)
		top = maxf(top, (sk.center + sk.size * 0.5).y)
	var scale := TARGET_HEIGHT / top
	print("rest height=%.5f scale=%.4f" % [top, scale])

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	for sk in skinned_list:
		var raw_v: PackedVector3Array = sk.verts_raw
		var c0: Vector3 = sk.center
		for i in raw_v.size():
			raw_v[i] = (raw_v[i] - c0) * scale
		sk["verts"] = raw_v
		sk["normals"] = sk.normals_raw
		sk["center"] = c0 * scale
		sk["size"] = (sk.size as Vector3) * scale

	var parts_out := {}
	var placed := {}
	for sk in skinned_list:
		var pname := _classify(sk.center)
		if pname == "" or placed.has(pname):
			print("WARN skip mesh ", sk.mesh_name, " center=", sk.center, " -> ", pname)
			continue
		placed[pname] = true
		var mesh := ArrayMesh.new()
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = sk.verts
		arr[Mesh.ARRAY_NORMAL] = sk.normals
		arr[Mesh.ARRAY_INDEX] = sk.indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var err := ResourceSaver.save(mesh, OUT_DIR + "/" + pname + ".res")
		if err != OK:
			print("ERROR saving mesh ", pname, " err=", err)
		var c: Vector3 = sk.center
		var s: Vector3 = sk.size
		parts_out[pname] = {
			"pos": [c.x, c.y, c.z],
			"size": [s.x, s.y, s.z],
			"tris": sk.indices.size() / 3,
		}
		print("%-12s <- %-10s pos=(%6.3f, %6.3f, %6.3f) size=(%.3f, %.3f, %.3f) tris=%d" % [pname, sk.mesh_name, c.x, c.y, c.z, s.x, s.y, s.z, sk.indices.size() / 3])

	var joints_out := {}
	for pname in PIVOT_BONE:
		var bi := skel.find_bone(PIVOT_BONE[pname])
		if bi < 0:
			print("WARN missing bone ", PIVOT_BONE[pname])
			continue
		var p: Vector3 = _flip(skel.get_bone_global_rest(bi).origin) * scale
		joints_out[pname] = [p.x, p.y, p.z]

	var data := {"height": TARGET_HEIGHT, "scale": scale, "parts": parts_out, "joints": joints_out}
	var f := FileAccess.open(MODEL_JSON, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	print("wrote ", MODEL_JSON, " parts=", parts_out.size(), " joints=", joints_out.size())
	quit(0)

static func _flip(p: Vector3) -> Vector3:
	return Vector3(-p.x, p.y, -p.z)

func _find_skel(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skel(c)
		if r:
			return r
	return null

func _collect_meshes(n: Node, out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect_meshes(c, out)

func _classify(c: Vector3) -> String:
	# c = skinned + flipped + scaled rest-pose AABB center (game space, 1.84 m tall, faces -Z).
	# Game side _l is at +X (matches PIVOT_BONE mapping above).
	var side := "l" if c.x > 0.0 else "r"
	var ax := absf(c.x)
	if ax > 0.132:
		if c.y > 1.218:
			return "upperarm_" + side
		if c.y > 0.94:
			return "forearm_" + side
		return "hand_" + side
	if c.y > 1.526:
		return "head"
	if c.y > 1.218:
		return "torso"
	if c.y > 0.94:
		return "pelvis"
	if c.y > 0.62:
		return "thigh_" + side
	if c.y > 0.15:
		return "shin_" + side
	return "foot_" + side

func _skin_mesh(mi: MeshInstance3D, skel: Skeleton3D) -> Dictionary:
	var mesh: ArrayMesh = mi.mesh
	var skin: Skin = mi.skin
	var mats := {}
	if skin != null:
		for b in skin.get_bind_count():
			var bname := skin.get_bind_name(b)
			var sb := skel.find_bone(bname) if bname != "" else skin.get_bind_bone(b)
			if sb < 0:
				print("  WARN bind without skeleton bone ", bname, " on ", mi.name)
				continue
			mats[b] = skel.get_bone_global_rest(sb) * skin.get_bind_pose(b)

	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var raws: PackedInt32Array = arr[Mesh.ARRAY_BONES]
	var ws: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
	var bv := raws.size() / verts.size() if verts.size() > 0 else 0

	var out_v := PackedVector3Array()
	out_v.resize(verts.size())
	var out_n := PackedVector3Array()
	out_n.resize(verts.size())
	var mn := Vector3(1e9, 1e9, 1e9)
	var mx := Vector3(-1e9, -1e9, -1e9)
	for i in verts.size():
		var v := verts[i]
		var n := normals[i]
		var p := Vector3.ZERO
		var nn := Vector3.ZERO
		if bv > 0 and skin != null:
			for k in bv:
				var w := ws[i * bv + k]
				if w <= 0.0:
					continue
				var m: Transform3D = mats.get(raws[i * bv + k], Transform3D.IDENTITY)
				p += w * (m * v)
				nn += w * (m.basis * n)
		else:
			p = v
			nn = n
		out_v[i] = _flip(p)
		mn = mn.min(out_v[i])
		mx = mx.max(out_v[i])
		out_n[i] = (_flip(nn)).normalized() if nn.length() > 0.00001 else Vector3.UP

	var center_model := (mn + mx) * 0.5
	var size_model := mx - mn
	var scale := 0.0  # filled by caller? -> we do centering+scaling later
	return {
		"mesh_name": mi.name,
		"verts_raw": out_v,
		"normals_raw": out_n,
		"indices": indices,
		"center": center_model,
		"size": size_model,
	}
