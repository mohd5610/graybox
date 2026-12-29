extends Node3D
## City Block night map: loads the rebuilt Jujutsu Shenanigans city GLB at 6x
## scale, builds trimesh collision, turns the glow surface into emissive night
## windows / neon, adds street lamps and the enterable City Office.

const OfficeScript := preload("res://scripts/city/office.gd")
const CITY_SCENE := "res://assets/maps/jujutsu_shenanigans/jujutsu_shenanigans.glb"

const OFFICE_POS := Vector3(14.703, 0.08, 8.40)
const SPAWN_POS := Vector3(10.25, 0.12, 9.5)
const SPAWN_YAW := -PI * 0.5

var map_mesh: MeshInstance3D
var map_body: StaticBody3D
var office: Node3D
var people_spawns: Array[Vector3] = []
## Anchors for the ambient crowd (CrowdDirector): walking routes, bench and
## chair seats, phone spots, idle spots and office work desks. Positions are
## x/z only; the ground height is sampled with a ray when the crowd starts.
var crowd_anchors: Dictionary = {}

func build() -> void:
	var ps: PackedScene = load(CITY_SCENE)
	if ps == null:
		push_error("City map GLB failed to load: " + CITY_SCENE)
		return
	var geo: Node3D = ps.instantiate()
	geo.name = "CityGeometry"
	add_child(geo)
	map_mesh = _find_mesh(geo)
	if map_mesh != null:
		apply_glow_materials(map_mesh)
		map_mesh.create_trimesh_collision()
		for c in map_mesh.get_children():
			if c is StaticBody3D:
				map_body = c
				map_body.name = "CityBody"
				map_body.collision_layer = 1
				map_body.collision_mask = 0

	office = OfficeScript.new()
	office.name = "Office"
	office.position = OFFICE_POS
	add_child(office)
	office.build()

	_build_street_lights()
	_build_benches()
	_build_crowd_anchors()

	people_spawns.clear()
	var local_points := [
		Vector3(-0.55, 0.10, -1.65),
		Vector3(0.05, 0.10, -0.25),
		Vector3(-0.60, 0.10, 0.50),
		Vector3(0.10, 0.10, 2.15),
		Vector3(-2.95, 0.10, -2.05),
	]
	for lp in local_points:
		people_spawns.append(OFFICE_POS + lp)

func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		return n as MeshInstance3D
	for c in n.get_children():
		var found := _find_mesh(c)
		if found != null:
			return found
	return null

func apply_glow_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform float energy = 1.45;
uniform float pulse = 0.07;
varying vec3 vcol;
void vertex() {
	vcol = COLOR.rgb;
}
void fragment() {
	float p = 1.0 + pulse * sin(TIME * 1.6 + vcol.r * 7.0 + vcol.b * 11.0);
	ALBEDO = vcol * energy * p;
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	for i in mi.mesh.get_surface_count():
		var m = mi.mesh.surface_get_material(i)
		if m != null and String(m.resource_name).to_lower().contains("glow"):
			mi.set_surface_override_material(i, sm)

func _build_street_lights() -> void:
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.12, 0.13, 0.15)
	pole_mat.roughness = 0.55
	pole_mat.metallic = 0.6
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp_mat.albedo_color = Color(1.0, 0.82, 0.55)

	# [pole position, arm direction towards the road]
	var spots := [
		[Vector3(11.25, 0.03, 5.90), Vector3(-1, 0, 0)],
		[Vector3(11.25, 0.03, 1.75), Vector3(-1, 0, 0)],
		[Vector3(-1.85, 0.03, 1.55), Vector3(1, 0, 0)],
		[Vector3(0.10, 0.03, -11.0), Vector3(-1, 0, 0)],
	]
	for s in spots:
		_add_street_light(s[0], s[1], pole_mat, lamp_mat)

func _add_street_light(pos: Vector3, arm_dir: Vector3, pole_mat: Material, lamp_mat: Material) -> void:
	var root := Node3D.new()
	root.name = "StreetLight"
	root.position = pos
	add_child(root)
	var ad := arm_dir.normalized()
	var yaw := atan2(-ad.z, ad.x)

	var pole := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.055
	cyl.bottom_radius = 0.085
	cyl.height = 4.4
	cyl.radial_segments = 10
	pole.mesh = cyl
	pole.material_override = pole_mat
	pole.position = Vector3(0, 2.2, 0)
	root.add_child(pole)

	var base := MeshInstance3D.new()
	var bcyl := CylinderMesh.new()
	bcyl.top_radius = 0.13
	bcyl.bottom_radius = 0.17
	bcyl.height = 0.28
	bcyl.radial_segments = 10
	base.mesh = bcyl
	base.material_override = pole_mat
	base.position = Vector3(0, 0.14, 0)
	root.add_child(base)

	var arm := MeshInstance3D.new()
	var abox := BoxMesh.new()
	abox.size = Vector3(0.95, 0.06, 0.06)
	arm.mesh = abox
	arm.material_override = pole_mat
	arm.position = Vector3(0, 4.35, 0) + ad * 0.42
	arm.rotation.y = yaw
	root.add_child(arm)

	var housing := MeshInstance3D.new()
	var hbox := BoxMesh.new()
	hbox.size = Vector3(0.40, 0.10, 0.22)
	housing.mesh = hbox
	housing.material_override = pole_mat
	housing.position = Vector3(0, 4.31, 0) + ad * 0.85
	housing.rotation.y = yaw
	root.add_child(housing)

	var lens := MeshInstance3D.new()
	var lbox := BoxMesh.new()
	lbox.size = Vector3(0.30, 0.03, 0.16)
	lens.mesh = lbox
	lens.material_override = lamp_mat
	lens.position = Vector3(0, 4.25, 0) + ad * 0.85
	lens.rotation.y = yaw
	lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(lens)

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.74, 0.44)
	light.light_energy = 2.4
	light.omni_range = 11.0
	light.omni_attenuation = 1.15
	light.shadow_enabled = false
	light.position = Vector3(0, 4.15, 0) + ad * 0.85
	root.add_child(light)

# ---------------------------------------------------------------- street benches

## Six benches with two seats each: four along the north avenue facing the
## street and two against the office front. Visual only (no collider), the
## crowd seats people on them with the anchor list below.
func _build_benches() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.26, 0.17, 0.10)
	wood.roughness = 0.72
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.08, 0.09, 0.10)
	metal.roughness = 0.45
	metal.metallic = 0.55
	var root := Node3D.new()
	root.name = "Benches"
	add_child(root)
	var defs := [
		[Vector3(-10.5, 0.107, -17.75), 0.0],
		[Vector3(-0.5, 0.107, -17.75), 0.0],
		[Vector3(9.5, 0.107, -17.75), 0.0],
		[Vector3(17.5, 0.107, -17.75), 0.0],
		[Vector3(12.28, 0.12, 6.0), PI * 0.5],
		[Vector3(12.28, 0.12, 7.9), PI * 0.5],
	]
	for d in defs:
		var b := Node3D.new()
		b.name = "Bench"
		b.position = d[0]
		b.rotation.y = float(d[1])
		root.add_child(b)
		# seat slats (top at ground + 0.45)
		for z in [-0.155, 0.0, 0.155]:
			_bench_box(b, Vector3(0, 0.425, z), Vector3(1.86, 0.05, 0.135), wood)
		# backrest slats leaning back
		for y in [0.64, 0.80]:
			var mi := _bench_box(b, Vector3(0, y, 0.245), Vector3(1.86, 0.13, 0.045), wood)
			mi.rotation.x = deg_to_rad(8.0)
		# metal side frames and cross bar
		for sx in [-0.80, 0.80]:
			_bench_box(b, Vector3(sx, 0.21, -0.17), Vector3(0.05, 0.42, 0.05), metal)
			_bench_box(b, Vector3(sx, 0.45, 0.21), Vector3(0.05, 0.90, 0.05), metal)
			_bench_box(b, Vector3(sx, 0.36, 0.02), Vector3(0.05, 0.04, 0.42), metal)
		_bench_box(b, Vector3(0, 0.32, 0.0), Vector3(1.60, 0.04, 0.04), metal)

func _bench_box(parent: Node3D, center: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = center
	parent.add_child(mi)
	return mi

# ---------------------------------------------------------------- crowd anchors

func _pts2d(arr: Array) -> Array:
	var out: Array = []
	for p in arr:
		out.append(Vector3(p[0], 0.0, p[1]))
	return out

func _build_crowd_anchors() -> void:
	var half_pi := PI * 0.5
	var routes := [
		{"name": "perimeter", "loop": true, "pts": _pts2d([[-19.0, -19.0], [19.0, -19.0], [19.0, 19.0], [-19.0, 19.0]])},
		{"name": "plaza", "loop": true, "pts": _pts2d([[-4.0, 4.0], [4.0, 4.0], [4.0, 0.0], [2.0, 0.0], [2.0, -3.0], [-4.0, -3.0]])},
		{"name": "office_south", "loop": true, "pts": _pts2d([[11.0, 9.5], [11.0, 4.0], [10.5, 4.0], [19.0, 4.5], [19.0, 17.0], [17.5, 18.0], [10.0, 17.0], [0.0, 17.0], [0.0, 18.0], [-3.5, 19.0], [-6.5, 17.0], [-6.5, 11.5], [0.0, 12.0], [8.0, 11.0]])},
		{"name": "west_street", "loop": false, "pts": _pts2d([[-19.0, 9.0], [-17.0, 1.5], [-4.0, 1.0], [-4.0, 4.0]])},
		{"name": "southwest", "loop": false, "pts": _pts2d([[-12.0, 1.0], [-12.0, -8.0], [-10.0, -10.0], [-8.0, -11.0], [-1.5, -11.5], [-0.5, -10.5], [2.0, -11.0], [10.0, -11.0], [10.5, 2.0]])},
	]
	var sit_spots: Array = []
	# north avenue benches (facing the street, -Z)
	for bx in [-10.5, -0.5, 9.5, 17.5]:
		for dx in [-0.42, 0.42]:
			sit_spots.append({"pos": Vector3(bx + dx, 0.0, -17.75), "yaw": 0.0, "seat": 0.45})
	# office front benches (facing the street, -X)
	for bz in [6.0, 7.9]:
		for dz in [-0.42, 0.42]:
			sit_spots.append({"pos": Vector3(12.30, 0.0, bz + dz), "yaw": half_pi, "seat": 0.45})
	var work_spots: Array = []
	for cz in [6.60, 8.10, 9.60]:
		work_spots.append({"pos": Vector3(15.383, 0.0, cz), "yaw": -half_pi, "seat": 0.475, "indoor": true})
	var phone_spots := [
		{"pos": Vector3(11.0, 0.0, 3.6), "yaw": -0.9},
		{"pos": Vector3(11.0, 0.0, 12.6), "yaw": 0.3},
		{"pos": Vector3(-1.8, 0.0, 5.5), "yaw": 2.2},
		{"pos": Vector3(6.2, 0.0, -18.3), "yaw": 0.1},
		{"pos": Vector3(-18.3, 0.0, -6.2), "yaw": -1.1},
		{"pos": Vector3(19.0, 0.0, 4.2), "yaw": 2.6},
		{"pos": Vector3(0.6, 0.0, 18.4), "yaw": -2.2},
		{"pos": Vector3(-11.4, 0.0, 0.8), "yaw": 1.0},
		{"pos": Vector3(14.6, 0.0, 0.2), "yaw": 0.7},
		{"pos": Vector3(17.4, 0.0, -18.2), "yaw": -2.8},
		{"pos": Vector3(13.45, 0.0, 7.4), "yaw": half_pi, "indoor": true},
	]
	var idle_spots := [
		{"pos": Vector3(-18.2, 0.0, 19.0), "yaw": 0.8},
		{"pos": Vector3(-19.6, 0.0, -10.0), "yaw": 1.57},
		{"pos": Vector3(19.6, 0.0, -10.0), "yaw": -1.57},
		{"pos": Vector3(11.2, 0.0, 18.6), "yaw": -2.4},
	]
	crowd_anchors = {
		"routes": routes,
		"sit_spots": sit_spots,
		"work_spots": work_spots,
		"phone_spots": phone_spots,
		"idle_spots": idle_spots,
	}
