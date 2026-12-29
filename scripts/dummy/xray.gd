extends Node3D
## X-ray organ overlay for one person.
##
## Built lazily the first time the scan is switched on: cyan see-through proxy
## meshes parented to the body parts (so ribs, heart, lungs, spine, skull,
## pelvis and limb bones follow the ragdoll), drawn through everything with
## no depth test. Organs whose anatomy regions are damaged turn orange.

const COL_FILL := Color(0.22, 0.82, 1.0, 0.34)
const COL_BRIGHT := Color(0.48, 0.93, 1.0, 0.85)
const COL_HURT := Color(1.0, 0.52, 0.16, 0.92)

var p
var _items: Array = []     # {mat, keys, base}
var _sphere: SphereMesh
var _cyl: CylinderMesh
var _torus: TorusMesh

func _init(person) -> void:
	p = person

func _ready() -> void:
	_build()

func _mat(col: Color, prio := 2) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = col
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	m.disable_receive_shadows = true
	m.render_priority = prio
	return m

func _add(part: String, mesh: Mesh, pos: Vector3, scl: Vector3, keys: Array, col: Color, rot := Vector3.ZERO) -> void:
	if p == null or not p.parts.has(part):
		return
	var b: RigidBody3D = p.parts[part]
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var m := _mat(col)
	mi.material_override = m
	mi.position = pos
	mi.scale = scl
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.add_child(mi)
	_items.append({"mat": m, "keys": keys, "base": col})

func _size(part: String) -> Vector3:
	return p.part_defs[part].size

func _build() -> void:
	if p == null:
		return
	_sphere = SphereMesh.new()
	_sphere.radius = 0.5
	_sphere.height = 1.0
	_sphere.radial_segments = 12
	_sphere.rings = 6
	_cyl = CylinderMesh.new()
	_cyl.top_radius = 0.5
	_cyl.bottom_radius = 0.5
	_cyl.height = 1.0
	_cyl.radial_segments = 8
	_cyl.rings = 1
	_torus = TorusMesh.new()
	_torus.inner_radius = 0.86
	_torus.outer_radius = 1.0
	_torus.rings = 20
	_torus.ring_segments = 8
	_build_torso()
	_build_head()
	_build_pelvis()
	_build_limbs()

func _build_torso() -> void:
	if not p.parts.has("torso"):
		return
	var sz := _size("torso")
	# rib hoops around the chest
	for i in 5:
		var fy := -0.36 + 0.18 * float(i)
		var rx := sz.x * (0.44 + 0.02 * float(i))
		var rz := sz.z * (0.44 + 0.02 * float(i))
		var keys := ["ribs", "chest"]
		_add("torso", _torus, Vector3(0.0, sz.y * fy, 0.01), Vector3(rx, 0.6, rz), keys, COL_BRIGHT)
	# sternum (front)
	_add("torso", _cyl, Vector3(0.0, sz.y * 0.06, -sz.z * 0.38),
		Vector3(0.028, sz.y * 0.30, 0.028), ["chest", "ribs"], COL_BRIGHT)
	# spine (back)
	for i in 4:
		var sy := -0.30 + 0.17 * float(i)
		_add("torso", _sphere, Vector3(0.0, sz.y * sy, sz.z * 0.34),
			Vector3(0.055, 0.05, 0.055), ["spine"], COL_BRIGHT)
	# heart: upper chest, slightly to the person's left (+X)
	_add("torso", _sphere, Vector3(sz.x * 0.10, sz.y * 0.14, -sz.z * 0.08),
		Vector3(0.115, 0.135, 0.105), ["heart", "chest"], COL_FILL)
	# lungs either side of the heart
	_add("torso", _sphere, Vector3(sz.x * 0.22, sz.y * 0.14, -sz.z * 0.03),
		Vector3(sz.x * 0.34, sz.y * 0.42, sz.z * 0.46), ["left lung", "chest", "ribs"], COL_FILL)
	_add("torso", _sphere, Vector3(-sz.x * 0.22, sz.y * 0.14, -sz.z * 0.03),
		Vector3(sz.x * 0.34, sz.y * 0.42, sz.z * 0.46), ["right lung", "chest", "ribs"], COL_FILL)
	# gut
	_add("torso", _sphere, Vector3(0.0, -sz.y * 0.26, 0.0),
		Vector3(sz.x * 0.56, sz.y * 0.28, sz.z * 0.62), ["gut"], COL_FILL)

func _build_head() -> void:
	if not p.parts.has("head"):
		return
	var sz := _size("head")
	_add("head", _sphere, Vector3(0.0, sz.y * 0.10, 0.0),
		Vector3(sz.x * 0.88, sz.y * 0.70, sz.z * 0.88), ["skull"], COL_FILL)
	_add("head", _sphere, Vector3(0.0, sz.y * 0.13, 0.0),
		Vector3(sz.x * 0.56, sz.y * 0.42, sz.z * 0.56), ["skull"], COL_FILL)
	_add("head", _sphere, Vector3(0.0, -sz.y * 0.27, -sz.z * 0.08),
		Vector3(sz.x * 0.58, sz.y * 0.26, sz.z * 0.48), ["jaw", "face"], COL_FILL)
	_add("head", _cyl, Vector3(0.0, -sz.y * 0.18, sz.z * 0.18),
		Vector3(0.03, sz.y * 0.30, 0.03), ["skull", "jaw"], COL_BRIGHT)

func _build_pelvis() -> void:
	if not p.parts.has("pelvis"):
		return
	var sz := _size("pelvis")
	_add("pelvis", _sphere, Vector3(sz.x * 0.26, sz.y * 0.06, 0.0),
		Vector3(sz.x * 0.40, sz.y * 0.46, sz.z * 0.52), ["pelvis"], COL_FILL)
	_add("pelvis", _sphere, Vector3(-sz.x * 0.26, sz.y * 0.06, 0.0),
		Vector3(sz.x * 0.40, sz.y * 0.46, sz.z * 0.52), ["pelvis"], COL_FILL)
	_add("pelvis", _sphere, Vector3(0.0, sz.y * 0.10, sz.z * 0.22),
		Vector3(0.06, sz.y * 0.42, 0.05), ["pelvis", "spine"], COL_BRIGHT)

func _build_limbs() -> void:
	var key_for := {
		"upperarm_l": "left upper arm", "upperarm_r": "right upper arm",
		"forearm_l": "left forearm", "forearm_r": "right forearm",
		"hand_l": "left hand", "hand_r": "right hand",
		"thigh_l": "left thigh", "thigh_r": "right thigh",
		"shin_l": "left shin", "shin_r": "right shin",
		"foot_l": "left foot", "foot_r": "right foot",
	}
	for part in key_for:
		if not p.parts.has(part):
			continue
		var sz := _size(part)
		var keys := [key_for[part]]
		if part.begins_with("foot"):
			_add(part, _cyl, Vector3(0.0, 0.0, -sz.z * 0.05),
				Vector3(minf(sz.x, sz.y) * 0.16, sz.z * 0.62, minf(sz.x, sz.y) * 0.16), keys, COL_BRIGHT,
				Vector3(PI * 0.5, 0.0, 0.0))
		elif part.begins_with("hand"):
			_add(part, _sphere, Vector3.ZERO,
				Vector3(sz.x * 0.45, sz.y * 0.6, sz.z * 0.45), keys, COL_BRIGHT)
		else:
			var rad := minf(sz.x, sz.z) * 0.16
			_add(part, _cyl, Vector3.ZERO,
				Vector3(rad, sz.y * 0.78, rad), keys, COL_BRIGHT)

## Recolour organs from the person's anatomy damage map.
func refresh(anatomy: Dictionary) -> void:
	for it in _items:
		var hurt := false
		for k in (it.keys as Array):
			if anatomy.has(k):
				hurt = true
				break
		var col: Color = it.base
		if hurt:
			col = Color(COL_HURT.r, COL_HURT.g, COL_HURT.b, maxf(col.a, 0.55))
		(it.mat as StandardMaterial3D).albedo_color = col
