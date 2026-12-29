extends Node3D
## Handcrafted City Park night/dusk map for GrayBox Sandbox mode.
## Separate from scripts/city/city_map.gd (City Block).
##
## Layout (world metres, Y-up):
## - Road top: y = 0.00 | Sidewalks/Park: y = 0.08 | Building floors: y = 0.14
## - Central Park (26 x 26 m) with crossing paths, plaza fountain, trees, benches, lamps
## - Street & sidewalk loop surrounding the park
## - 4 storefronts (Corner Cafe is enterable with VoxelGlass + interior props)
## - Reused scripts/city/office.gd standalone Park Office on the east side
## - 2 distinct grand offices: Meridian Tower (5 storeys, north) & Westgate Plaza (4 storeys, west)
##   with dogleg stairs (~0.18 m rise / ~0.28 m run + smooth ramp colliders), railings,
##   furnished floors 0 & 1, VoxelGlass facades/partitions, glowing screens, and seat points.
##
## Compatibility renderer budget:
## - Static geometry is batched into ArrayMesh surfaces by material.
## - Most glowing surfaces (screens, windows, signs, lamp lenses) use unshaded/emissive materials.
## - Only a small, spaced set of shadowless OmniLight3D nodes illuminate key dark zones.

const OfficeScript := preload("res://scripts/city/office.gd")
const VoxelGlass := preload("res://scripts/city/voxel_glass.gd")

const ROAD_Y := 0.00
const WALK_Y := 0.08
const FLOOR_Y := 0.14
const FLOOR_H := 3.60
const WALL_T := 0.24

const PARK_HALF := 13.0
const INNER_WALK_HALF := 15.0
const ROAD_OUTER_HALF := 22.0
const OUTER_WALK_HALF := 25.0

# Existing small office (office.gd) sits on the east outer sidewalk facing west (-X).
# office.gd FLOOR_Y is 0.06, so y = 0.08 aligns its interior floor to 0.14.
const SMALL_OFFICE_POS := Vector3(27.55, 0.08, -7.50)

# Clear spawn on the south park sidewalk facing north (-Z) toward fountain & Meridian Tower.
const SPAWN_POS := Vector3(0.0, 0.14, 14.0)
const SPAWN_YAW := 0.0

var office: Node3D
var people_spawns: Array[Vector3] = []
var seat_points: Array[Dictionary] = []

var _static_body: StaticBody3D
var _glass_root: Node3D
var _lights_root: Node3D
var _mats: Dictionary = {}
var _batches: Dictionary = {} # mat_key -> SurfaceTool

func build() -> void:
	people_spawns.clear()
	seat_points.clear()
	_mats.clear()
	_batches.clear()

	_static_body = StaticBody3D.new()
	_static_body.name = "CityParkStaticBody"
	_static_body.collision_layer = 1
	_static_body.collision_mask = 0
	add_child(_static_body)

	_glass_root = Node3D.new()
	_glass_root.name = "VoxelGlassPanes"
	add_child(_glass_root)

	_lights_root = Node3D.new()
	_lights_root.name = "KeyLights"
	add_child(_lights_root)

	_init_materials()
	_build_ground_and_streets()
	_build_central_park()
	_build_small_office()
	_build_storefronts()
	_build_meridian_tower()
	_build_westgate_plaza()
	_build_street_lights()
	_finalize_batches()
	_populate_spawns()

# ---------------------------------------------------------------- materials

func _init_materials() -> void:
	_make_std("asphalt", Color(0.11, 0.115, 0.125), 0.92, 0.0)
	_make_std("road_line", Color(0.72, 0.68, 0.52), 0.85, 0.0)
	_make_std("sidewalk", Color(0.36, 0.355, 0.34), 0.90, 0.0)
	_make_std("curb", Color(0.45, 0.44, 0.42), 0.88, 0.0)
	_make_std("grass", Color(0.14, 0.25, 0.13), 0.95, 0.0)
	_make_std("path_stone", Color(0.43, 0.40, 0.36), 0.86, 0.0)
	_make_std("water", Color(0.16, 0.42, 0.56), 0.12, 0.2, true, Color(0.18, 0.48, 0.68), 0.45)

	_make_std("bark", Color(0.24, 0.16, 0.10), 0.95, 0.0)
	_make_std("foliage", Color(0.14, 0.30, 0.15), 0.88, 0.0)
	_make_std("foliage_alt", Color(0.19, 0.34, 0.17), 0.88, 0.0)
	_make_std("wood", Color(0.38, 0.25, 0.15), 0.62, 0.0)
	_make_std("wood_dark", Color(0.20, 0.13, 0.09), 0.72, 0.0)
	_make_std("metal", Color(0.22, 0.24, 0.27), 0.42, 0.65)
	_make_std("rail_metal", Color(0.46, 0.49, 0.53), 0.35, 0.75)

	# Building exteriors & interiors
	_make_std("limestone", Color(0.62, 0.58, 0.52), 0.85, 0.0)
	_make_std("slate", Color(0.22, 0.25, 0.29), 0.68, 0.25)
	_make_std("trim_dark", Color(0.08, 0.09, 0.105), 0.48, 0.4)
	_make_std("brick_warm", Color(0.48, 0.25, 0.20), 0.90, 0.0)
	_make_std("stucco_cream", Color(0.68, 0.64, 0.56), 0.88, 0.0)
	_make_std("stucco_teal", Color(0.24, 0.36, 0.38), 0.86, 0.0)
	_make_std("roof", Color(0.15, 0.16, 0.18), 0.90, 0.0)
	_make_std("office_floor", Color(0.27, 0.25, 0.23), 0.68, 0.0)
	_make_std("lobby_floor", Color(0.50, 0.48, 0.44), 0.35, 0.1)
	_make_std("cafe_floor", Color(0.32, 0.22, 0.14), 0.58, 0.0)
	_make_std("interior_wall", Color(0.68, 0.66, 0.62), 0.88, 0.0)
	_make_std("desk_top", Color(0.46, 0.33, 0.21), 0.58, 0.0)
	_make_std("chair_fabric", Color(0.12, 0.14, 0.18), 0.82, 0.0)
	_make_std("black_plastic", Color(0.055, 0.06, 0.07), 0.48, 0.2)
	_make_std("white_prop", Color(0.84, 0.85, 0.84), 0.72, 0.0)

	# Unshaded / emissive lighting surfaces (no extra OmniLights needed)
	_make_unshaded("lamp_warm", Color(1.0, 0.84, 0.56))
	_make_unshaded("ceil_panel", Color(0.95, 0.92, 0.84))
	_make_unshaded("screen_blue", Color(0.28, 0.68, 0.98))
	_make_unshaded("screen_green", Color(0.24, 0.85, 0.56))
	_make_unshaded("screen_amber", Color(0.98, 0.68, 0.28))
	_make_unshaded("screen_purple", Color(0.66, 0.46, 0.98))
	_make_unshaded("win_lit_warm", Color(0.92, 0.78, 0.52))
	_make_unshaded("win_lit_cool", Color(0.62, 0.78, 0.92))
	_make_unshaded("sign_cafe", Color(1.0, 0.74, 0.38))
	_make_unshaded("sign_books", Color(0.62, 0.90, 0.74))
	_make_unshaded("sign_market", Color(0.98, 0.46, 0.38))
	_make_unshaded("sign_bistro", Color(0.98, 0.86, 0.62))

func _make_std(key: String, color: Color, rough: float, metal: float, emissive := false, em_col := Color.BLACK, em_energy := 0.0) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if emissive:
		m.emission_enabled = true
		m.emission = em_col
		m.emission_energy_multiplier = em_energy
	_mats[key] = m

func _make_unshaded(key: String, color: Color) -> void:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	_mats[key] = m

# ---------------------------------------------------------------- geometry batching

func _get_st(mat_key: String) -> SurfaceTool:
	if not _batches.has(mat_key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_batches[mat_key] = st
	return _batches[mat_key]

func _add_box_vis(center: Vector3, size: Vector3, mat_key: String, rot_y := 0.0) -> void:
	var bm := BoxMesh.new()
	bm.size = size
	var st := _get_st(mat_key)
	var xform := Transform3D(Basis(Vector3.UP, rot_y), center)
	st.append_from(bm, 0, xform)

func _add_cyl_vis(center: Vector3, r_top: float, r_bottom: float, height: float, mat_key: String, segs := 10) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bottom
	cm.height = height
	cm.radial_segments = segs
	cm.rings = 1
	var st := _get_st(mat_key)
	st.append_from(cm, 0, Transform3D(Basis.IDENTITY, center))

func _add_sphere_vis(center: Vector3, radius: float, mat_key: String, segs := 10, rings := 6) -> void:
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = segs
	sm.rings = rings
	var st := _get_st(mat_key)
	st.append_from(sm, 0, Transform3D(Basis.IDENTITY, center))

func _add_col_box(center: Vector3, size: Vector3, rot_y := 0.0, rot_x := 0.0, rot_z := 0.0) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	var b := Basis.from_euler(Vector3(rot_x, rot_y, rot_z))
	cs.transform = Transform3D(b, center)
	_static_body.add_child(cs)

func _add_solid_box(center: Vector3, size: Vector3, mat_key: String, rot_y := 0.0) -> void:
	_add_box_vis(center, size, mat_key, rot_y)
	_add_col_box(center, size, rot_y)

func _add_pane(node_name: String, center: Vector3, size: Vector3, rot_y := 0.0, tint := Color(0.55, 0.80, 0.95, 0.24)) -> void:
	var g: StaticBody3D = VoxelGlass.new()
	g.name = node_name
	g.position = center
	g.rotation.y = rot_y
	_glass_root.add_child(g)
	g.setup(size, tint)

func _add_sign(text: String, pos: Vector3, rot_y: float, color: Color, pixel_size := 0.0055, font_size := 64) -> void:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.font_size = font_size
	lbl.pixel_size = pixel_size
	lbl.modulate = color
	lbl.outline_size = 10
	lbl.outline_modulate = Color(0.03, 0.03, 0.04, 1.0)
	lbl.shaded = false
	lbl.double_sided = true
	lbl.position = pos
	lbl.rotation.y = rot_y
	add_child(lbl)

func _add_omni(node_name: String, pos: Vector3, color: Color, energy: float, range_m: float, atten := 1.2) -> void:
	var l := OmniLight3D.new()
	l.name = node_name
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = range_m
	l.omni_attenuation = atten
	l.shadow_enabled = false
	_lights_root.add_child(l)

func _finalize_batches() -> void:
	var batch_root := Node3D.new()
	batch_root.name = "StaticGeometry"
	add_child(batch_root)
	for mat_key in _batches.keys():
		var st: SurfaceTool = _batches[mat_key]
		st.generate_normals()
		var mesh := st.commit()
		var mi := MeshInstance3D.new()
		mi.name = "Batch_" + String(mat_key)
		mi.mesh = mesh
		mi.material_override = _mats[mat_key]
		if String(mat_key).begins_with("screen_") or String(mat_key).begins_with("lamp_") or String(mat_key).begins_with("ceil_") or String(mat_key).begins_with("win_lit_") or String(mat_key).begins_with("sign_") or mat_key == "water":
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batch_root.add_child(mi)
	_batches.clear()

# ---------------------------------------------------------------- ground & streets

func _build_ground_and_streets() -> void:
	# Wide base asphalt apron extending under outer sidewalks & buildings (top at y = 0.00).
	_add_solid_box(Vector3(0, -0.25, 0), Vector3(92.0, 0.50, 92.0), "asphalt")

	# Inner park sidewalk ring (top at y = 0.08).
	_add_solid_box(Vector3(0, WALK_Y * 0.5, 0), Vector3(INNER_WALK_HALF * 2.0, WALK_Y, INNER_WALK_HALF * 2.0), "sidewalk")

	# Outer sidewalks around the 4 sides of the street loop (22..38 m apron, top at y = 0.08).
	var outer_d := 16.0
	var outer_mid := ROAD_OUTER_HALF + outer_d * 0.5
	var full_span := 92.0
	_add_solid_box(Vector3(0, WALK_Y * 0.5, -outer_mid), Vector3(full_span, WALK_Y, outer_d), "sidewalk")
	_add_solid_box(Vector3(0, WALK_Y * 0.5, outer_mid), Vector3(full_span, WALK_Y, outer_d), "sidewalk")
	_add_solid_box(Vector3(-outer_mid, WALK_Y * 0.5, 0), Vector3(outer_d, WALK_Y, ROAD_OUTER_HALF * 2.0), "sidewalk")
	_add_solid_box(Vector3(outer_mid, WALK_Y * 0.5, 0), Vector3(outer_d, WALK_Y, ROAD_OUTER_HALF * 2.0), "sidewalk")

	# Subtle dashed road lane dividers centered at ±18.5 m (y = 0.006, avoids z-fighting).
	var lane_off := (INNER_WALK_HALF + ROAD_OUTER_HALF) * 0.5
	for i in range(-14, 15, 4):
		_add_box_vis(Vector3(i, 0.006, -lane_off), Vector3(1.8, 0.01, 0.14), "road_line")
		_add_box_vis(Vector3(i, 0.006, lane_off), Vector3(1.8, 0.01, 0.14), "road_line")
		_add_box_vis(Vector3(-lane_off, 0.006, i), Vector3(0.14, 0.01, 1.8), "road_line")
		_add_box_vis(Vector3(lane_off, 0.006, i), Vector3(0.14, 0.01, 1.8), "road_line")

	# Crosswalk stripes on all 4 sides connecting park paths to building entrances.
	for s in [-1.0, 1.0]:
		for k in [-1.0, -0.4, 0.2, 0.8]:
			_add_box_vis(Vector3(k * 1.6, 0.006, s * lane_off), Vector3(0.45, 0.01, 5.4), "white_prop")
			_add_box_vis(Vector3(s * lane_off, 0.006, k * 1.6), Vector3(5.4, 0.01, 0.45), "white_prop")

# ---------------------------------------------------------------- central park

func _build_central_park() -> void:
	# Grass lawn slightly above inner sidewalk to prevent z-fighting (top y = 0.095).
	_add_box_vis(Vector3(0, 0.0875, 0), Vector3(PARK_HALF * 2.0, 0.015, PARK_HALF * 2.0), "grass")

	# Crossing stone walkways (width 3.2 m, top y = 0.105).
	_add_box_vis(Vector3(0, 0.0925, 0), Vector3(INNER_WALK_HALF * 2.0 - 0.4, 0.025, 3.2), "path_stone")
	_add_box_vis(Vector3(0, 0.0925, 0), Vector3(3.2, 0.025, INNER_WALK_HALF * 2.0 - 0.4), "path_stone")

	# Central plaza pad (9 x 9 m, top y = 0.11).
	_add_box_vis(Vector3(0, 0.095, 0), Vector3(9.0, 0.03, 9.0), "path_stone")

	# Small decorative fountain at (0, 0).
	_add_cyl_vis(Vector3(0, 0.36, 0), 2.15, 2.25, 0.50, "curb", 12)
	_add_col_box(Vector3(0, 0.36, 0), Vector3(4.1, 0.50, 4.1))
	_add_cyl_vis(Vector3(0, 0.52, 0), 1.85, 1.85, 0.12, "water", 12)
	_add_cyl_vis(Vector3(0, 0.92, 0), 0.24, 0.34, 0.84, "curb", 10)
	_add_cyl_vis(Vector3(0, 1.32, 0), 0.68, 0.46, 0.18, "curb", 10)
	_add_sphere_vis(Vector3(0, 1.54, 0), 0.16, "water", 8, 5)
	_add_omni("FountainLight", Vector3(0, 1.45, 0), Color(0.55, 0.85, 1.0), 1.6, 10.0, 1.25)

	# Four park benches facing the fountain.
	var bench_spots := [
		[Vector3(0, WALK_Y, 3.65), 0.0],
		[Vector3(0, WALK_Y, -3.65), PI],
		[Vector3(3.65, WALK_Y, 0), -PI * 0.5],
		[Vector3(-3.65, WALK_Y, 0), PI * 0.5],
	]
	for b in bench_spots:
		_add_bench(b[0], b[1])

	# Trees in the 4 grass quadrants (kept well clear of paths and player spawn).
	var trees := [
		Vector3(-7.2, WALK_Y, -7.2), Vector3(-10.2, WALK_Y, -5.2), Vector3(-5.8, WALK_Y, -10.5),
		Vector3(7.2, WALK_Y, -7.2), Vector3(10.0, WALK_Y, -5.8), Vector3(6.0, WALK_Y, -10.4),
		Vector3(-7.4, WALK_Y, 7.2), Vector3(-10.4, WALK_Y, 5.5),
		Vector3(7.4, WALK_Y, 7.2), Vector3(10.2, WALK_Y, 5.5),
	]
	for i in trees.size():
		_add_tree(trees[i], 0.92 + float(i % 3) * 0.14, (i % 2) == 1)

	# Four decorative park lamps near the plaza corners.
	for sx in [-4.0, 4.0]:
		for sz in [-4.0, 4.0]:
			_add_park_lamp(Vector3(sx, WALK_Y, sz))

func _add_bench(pos: Vector3, rot_y: float) -> void:
	var b := Basis(Vector3.UP, rot_y)
	_add_solid_box(pos + b * Vector3(0, 0.44, 0), Vector3(1.65, 0.07, 0.48), "wood", rot_y)
	_add_box_vis(pos + b * Vector3(0, 0.72, 0.22), Vector3(1.65, 0.42, 0.06), "wood", rot_y)
	for lx in [-0.68, 0.68]:
		_add_box_vis(pos + b * Vector3(lx, 0.22, 0), Vector3(0.08, 0.44, 0.42), "metal", rot_y)

func _add_tree(pos: Vector3, sc: float, alt: bool) -> void:
	var th := 2.9 * sc
	_add_cyl_vis(pos + Vector3(0, th * 0.5, 0), 0.16 * sc, 0.24 * sc, th, "bark", 8)
	_add_col_box(pos + Vector3(0, 1.1 * sc, 0), Vector3(0.42 * sc, 2.2 * sc, 0.42 * sc))
	var fkey := "foliage_alt" if alt else "foliage"
	_add_sphere_vis(pos + Vector3(0, th + 0.85 * sc, 0), 1.55 * sc, fkey, 9, 6)
	_add_sphere_vis(pos + Vector3(0.85 * sc, th + 0.45 * sc, 0.55 * sc), 1.05 * sc, fkey, 8, 5)
	_add_sphere_vis(pos + Vector3(-0.78 * sc, th + 0.52 * sc, -0.45 * sc), 1.10 * sc, fkey, 8, 5)

func _add_park_lamp(pos: Vector3) -> void:
	_add_cyl_vis(pos + Vector3(0, 0.16, 0), 0.11, 0.15, 0.32, "metal", 8)
	_add_cyl_vis(pos + Vector3(0, 1.65, 0), 0.05, 0.075, 3.0, "metal", 8)
	_add_cyl_vis(pos + Vector3(0, 3.22, 0), 0.22, 0.16, 0.26, "lamp_warm", 8)
	_add_cyl_vis(pos + Vector3(0, 3.40, 0), 0.08, 0.28, 0.14, "metal", 8)

# ---------------------------------------------------------------- reused office.gd

func _build_small_office() -> void:
	office = OfficeScript.new()
	office.name = "ParkOffice"
	office.position = SMALL_OFFICE_POS
	add_child(office)
	office.build()

# ---------------------------------------------------------------- storefronts

func _build_storefronts() -> void:
	# 1. Enterable Park Cafe (east side, south of ParkOffice, front faces -X toward park).
	_build_enterable_cafe(Vector3(29.2, 0.0, 4.2))

	# 2. Corner Market (south-east, faces north -Z toward park).
	_build_simple_storefront(Vector3(11.5, 0.0, 29.2), Vector3(10.0, 4.1, 8.0), 0.0,
		"stucco_cream", "sign_market", "CORNER MARKET", Color(0.98, 0.48, 0.40))

	# 3. Park Books (south-west, 2 storeys, faces north -Z toward park).
	_build_simple_storefront(Vector3(-11.5, 0.0, 29.2), Vector3(10.0, 7.6, 8.0), 0.0,
		"brick_warm", "sign_books", "PARK BOOKS", Color(0.68, 0.94, 0.78), 2)

	# 4. Bistro Bakery (north-east corner, faces south +Z toward park).
	_build_simple_storefront(Vector3(18.5, 0.0, -29.2), Vector3(8.2, 4.3, 8.0), PI,
		"stucco_teal", "sign_bistro", "BISTRO BAKERY", Color(1.0, 0.86, 0.62))

func _build_enterable_cafe(origin: Vector3) -> void:
	var sx := 8.0
	var sz := 9.0
	var h := 4.0
	var fy: float = FLOOR_Y
	var half_x := sx * 0.5
	var half_z := sz * 0.5

	# Floor slab & roof
	_add_solid_box(origin + Vector3(0, fy * 0.5, 0), Vector3(sx, fy, sz), "cafe_floor")
	_add_solid_box(origin + Vector3(0, fy + h + 0.15, 0), Vector3(sx + 0.3, 0.30, sz + 0.3), "roof")

	# Back (east), north, south walls
	_add_solid_box(origin + Vector3(half_x - WALL_T * 0.5, fy + h * 0.5, 0), Vector3(WALL_T, h, sz), "brick_warm")
	_add_solid_box(origin + Vector3(0, fy + h * 0.5, -half_z + WALL_T * 0.5), Vector3(sx, h, WALL_T), "brick_warm")
	_add_solid_box(origin + Vector3(0, fy + h * 0.5, half_z - WALL_T * 0.5), Vector3(sx, h, WALL_T), "brick_warm")

	# Front (west) wall with wide doorway (z ∈ [-0.8, 0.8], top y = 2.54) and 2 VoxelGlass windows.
	var fx := origin.x - half_x + WALL_T * 0.5
	_add_solid_box(Vector3(fx, fy + h * 0.5, origin.z - half_z + 0.35), Vector3(WALL_T, h, 0.7), "trim_dark")
	_add_solid_box(Vector3(fx, fy + h * 0.5, origin.z + half_z - 0.35), Vector3(WALL_T, h, 0.7), "trim_dark")
	_add_solid_box(Vector3(fx, fy + 2.40 + (h - 2.40) * 0.5, origin.z), Vector3(WALL_T, h - 2.40, sz - 1.4), "trim_dark")
	# Low sill under the two front windows
	_add_solid_box(Vector3(fx, fy + 0.38, origin.z - 2.30), Vector3(WALL_T, 0.76, 3.0), "brick_warm")
	_add_solid_box(Vector3(fx, fy + 0.38, origin.z + 2.30), Vector3(WALL_T, 0.76, 3.0), "brick_warm")
	# Door jambs
	_add_solid_box(Vector3(fx, fy + 1.20, origin.z - 0.82), Vector3(WALL_T, 2.40, 0.14), "trim_dark")
	_add_solid_box(Vector3(fx, fy + 1.20, origin.z + 0.82), Vector3(WALL_T, 2.40, 0.14), "trim_dark")
	# Breakable VoxelGlass storefront windows
	_add_pane("CafeGlassN", Vector3(fx, fy + 1.58, origin.z - 2.30), Vector3(2.90, 1.64, 0.06), PI * 0.5)
	_add_pane("CafeGlassS", Vector3(fx, fy + 1.58, origin.z + 2.30), Vector3(2.90, 1.64, 0.06), PI * 0.5)

	# Awning & glowing sign
	_add_box_vis(Vector3(origin.x - half_x - 0.55, fy + 2.90, origin.z), Vector3(1.1, 0.10, sz - 0.4), "trim_dark")
	_add_sign("PARK CAFE", Vector3(origin.x - half_x - 0.18, fy + 3.45, origin.z), -PI * 0.5, Color(1.0, 0.78, 0.42), 0.006, 64)

	# Interior counter, ceiling panels, and 2 café tables
	_add_solid_box(origin + Vector3(2.3, fy + 0.50, 0), Vector3(0.85, 1.0, 5.2), "wood_dark")
	_add_box_vis(origin + Vector3(2.3, fy + 1.03, 0), Vector3(0.95, 0.06, 5.35), "desk_top")
	_add_box_vis(origin + Vector3(0, fy + h - 0.08, -1.8), Vector3(0.6, 0.05, 1.2), "ceil_panel")
	_add_box_vis(origin + Vector3(0, fy + h - 0.08, 1.8), Vector3(0.6, 0.05, 1.2), "ceil_panel")
	for tz in [-2.3, 2.3]:
		_add_solid_box(origin + Vector3(-1.3, fy + 0.37, tz), Vector3(0.9, 0.74, 0.9), "desk_top")
		_add_chair(origin + Vector3(-2.1, fy, tz), PI * 0.5, false, "")
		_add_chair(origin + Vector3(-0.5, fy, tz), -PI * 0.5, false, "")

	_add_omni("CafeLight", origin + Vector3(0.0, fy + 3.1, 0.0), Color(1.0, 0.84, 0.62), 2.3, 12.0, 1.2)

func _build_simple_storefront(origin: Vector3, size: Vector3, rot_y: float, wall_mat: String, _sign_mat: String, label_text: String, sign_col: Color, storeys := 1) -> void:
	var b := Basis(Vector3.UP, rot_y)
	# Solid building mass
	_add_solid_box(origin + Vector3(0, size.y * 0.5, 0), size, wall_mat, rot_y)
	_add_box_vis(origin + Vector3(0, size.y + 0.14, 0), Vector3(size.x + 0.25, 0.28, size.z + 0.25), "roof", rot_y)

	# Front facade details face local -Z (north when rot_y == 0, south when rot_y == PI).
	var fz := -size.z * 0.5 - 0.05
	_add_box_vis(origin + b * Vector3(0, 2.85, fz - 0.45), Vector3(size.x - 0.5, 0.12, 1.0), "trim_dark", rot_y)
	_add_sign(label_text, origin + b * Vector3(0, 3.45, fz - 0.08), rot_y + PI, sign_col, 0.006, 56)

	# Ground-floor lit display windows & central door recess
	_add_box_vis(origin + b * Vector3(0, 1.20, fz), Vector3(1.5, 2.4, 0.10), "trim_dark", rot_y)
	for wx in [-size.x * 0.30, size.x * 0.30]:
		_add_box_vis(origin + b * Vector3(wx, 1.55, fz), Vector3(size.x * 0.28, 1.65, 0.06), "win_lit_warm", rot_y)
	if storeys >= 2:
		for wx in [-size.x * 0.30, 0.0, size.x * 0.30]:
			_add_box_vis(origin + b * Vector3(wx, 5.25, fz), Vector3(1.8, 1.75, 0.06), "win_lit_cool", rot_y)

# ---------------------------------------------------------------- grand office buildings

func _build_meridian_tower() -> void:
	# North side, 5 storeys, limestone/classic architectural facade, faces South (+Z).
	_build_grand_office(
		"MeridianTower",
		Vector3(0.0, 0.0, -32.5),
		18.0, 13.0, 5,
		"limestone", "trim_dark",
		0.0, # South entrance faces +Z
		"MERIDIAN TOWER",
		Color(0.98, 0.86, 0.56)
	)

func _build_westgate_plaza() -> void:
	# West side, 4 storeys, slate modern facade, faces East (+X).
	_build_grand_office(
		"WestgatePlaza",
		Vector3(-32.0, 0.0, 0.0),
		18.0, 12.0, 4,
		"slate", "rail_metal",
		PI * 0.5, # Rotated so local +Z faces +X (toward the park)
		"WESTGATE PLAZA",
		Color(0.62, 0.86, 1.0)
	)

func _build_grand_office(prefix: String, origin: Vector3, sx: float, sz: float, storeys: int, wall_mat: String, trim_mat: String, rot_y: float, sign_text: String, sign_col: Color) -> void:
	var b := Basis(Vector3.UP, rot_y)
	var half_x := sx * 0.5
	var half_z := sz * 0.5
	var total_h := storeys * FLOOR_H
	var stair_x := half_x - 3.6 # Stairs sit in the east/right bay (local x ∈ [half_x-4.2, half_x-0.6])
	var stair_z0 := -half_z + 1.2 # Back/north edge of stairwell

	# Helper closures in building-local space
	var to_world := func(lp: Vector3) -> Vector3:
		return origin + b * lp
	var add_solid := func(lp: Vector3, sz_v: Vector3, mk: String) -> void:
		_add_solid_box(to_world.call(lp), sz_v, mk, rot_y)
	var add_vis := func(lp: Vector3, sz_v: Vector3, mk: String) -> void:
		_add_box_vis(to_world.call(lp), sz_v, mk, rot_y)
	var add_pane := func(name_sfx: String, lp: Vector3, sz_v: Vector3, local_ry: float) -> void:
		_add_pane(prefix + "_" + name_sfx, to_world.call(lp), sz_v, rot_y + local_ry)

	# --- Floors & Stairwell cutouts ---
	for f in storeys:
		var fy: float = FLOOR_Y + f * FLOOR_H
		var fmat := "lobby_floor" if f == 0 else "office_floor"
		if f == 0:
			# Ground floor slab is full footprint
			add_solid.call(Vector3(0, fy * 0.5, 0), Vector3(sx, fy, sz), fmat)
		else:
			# Leave stairwell opening at local x ∈ [stair_x - 1.55, half_x - 0.25], z ∈ [stair_z0, stair_z0 + 4.9]
			var slab_t := 0.22
			var sy := fy - slab_t * 0.5
			var hole_x0 := stair_x - 1.60
			var hole_z1 := stair_z0 + 4.95
			# Main floor west of stairwell
			var w_left := hole_x0 - (-half_x)
			add_solid.call(Vector3(-half_x + w_left * 0.5, sy, 0), Vector3(w_left, slab_t, sz), fmat)
			# Floor strip south of stairwell (in front of landing)
			var w_right := half_x - hole_x0
			var d_front := half_z - hole_z1
			add_solid.call(Vector3(hole_x0 + w_right * 0.5, sy, hole_z1 + d_front * 0.5), Vector3(w_right, slab_t, d_front), fmat)
			# Railings along the open stairwell edge
			add_vis.call(Vector3(hole_x0, fy + 0.50, stair_z0 + 2.45), Vector3(0.06, 1.0, 4.9), "rail_metal")
			_add_col_box(to_world.call(Vector3(hole_x0, fy + 0.50, stair_z0 + 2.45)), Vector3(0.06, 1.0, 4.9), rot_y)

		# Ceiling light strips (emissive/unshaded, no OmniLight spam)
		for lx in [-5.0, -1.0, 2.5]:
			add_vis.call(Vector3(lx, fy + FLOOR_H - 0.26, 1.8), Vector3(0.65, 0.05, 1.4), "ceil_panel")

	# Roof slab
	add_solid.call(Vector3(0, FLOOR_Y + total_h + 0.18, 0), Vector3(sx + 0.4, 0.36, sz + 0.4), "roof")
	# Decorative roof parapet trim
	add_vis.call(Vector3(0, FLOOR_Y + total_h + 0.50, half_z + 0.05), Vector3(sx + 0.4, 0.38, 0.24), trim_mat)
	add_vis.call(Vector3(0, FLOOR_Y + total_h + 0.50, -half_z - 0.05), Vector3(sx + 0.4, 0.38, 0.24), trim_mat)

	# --- Outer walls with large VoxelGlass windows & wide front lobby entrance ---
	# Back (north) wall solid with decorative pilasters
	add_solid.call(Vector3(0, FLOOR_Y + total_h * 0.5, -half_z + WALL_T * 0.5), Vector3(sx, total_h, WALL_T), wall_mat)

	# Side walls (west & east) with tall window bands on floors 0 & 1, lit windows higher up
	for side_s in [-1.0, 1.0]:
		var wx: float = side_s * (half_x - WALL_T * 0.5)
		for f in storeys:
			var fy: float = FLOOR_Y + f * FLOOR_H
			# Sill & header
			add_solid.call(Vector3(wx, fy + 0.45, 0), Vector3(WALL_T, 0.90, sz), wall_mat)
			add_solid.call(Vector3(wx, fy + FLOOR_H - 0.40, 0), Vector3(WALL_T, 0.80, sz), wall_mat)
			# Corner & middle piers
			for pz in [-half_z + 0.6, -1.8, 1.8, half_z - 0.6]:
				add_solid.call(Vector3(wx, fy + FLOOR_H * 0.5, pz), Vector3(WALL_T, FLOOR_H, 0.9), wall_mat)
			if f <= 1:
				for wz in [-3.4, 0.0, 3.4]:
					if side_s > 0.0 and wz < -1.0:
						continue # Keep stairwell back side solid
					add_pane.call("Side_f%d_%s_%.0f" % [f, "E" if side_s > 0 else "W", wz],
						Vector3(wx, fy + 1.85, wz), Vector3(2.2, 1.9, 0.06), PI * 0.5)
			else:
				for wz in [-3.4, 0.0, 3.4]:
					add_vis.call(Vector3(wx + side_s * 0.04, fy + 1.85, wz), Vector3(0.08, 1.9, 2.2), "win_lit_warm" if ((f + int(wz)) % 2 == 0) else "win_lit_cool")

	# Front (+Z) facade with grand lobby entrance (x ∈ [-1.6, 1.6], height 2.8 m) & columns
	var fz := half_z - WALL_T * 0.5
	for f in storeys:
		var fy: float = FLOOR_Y + f * FLOOR_H
		# Floor header band
		add_solid.call(Vector3(0, fy + FLOOR_H - 0.40, fz), Vector3(sx, 0.80, WALL_T), wall_mat)
		if f == 0:
			# Ground floor sills flanking entrance
			add_solid.call(Vector3(-5.3, fy + 0.45, fz), Vector3(7.4, 0.90, WALL_T), wall_mat)
			add_solid.call(Vector3(5.3, fy + 0.45, fz), Vector3(7.4, 0.90, WALL_T), wall_mat)
			# Entrance columns & lintel
			for cx in [-1.85, 1.85]:
				add_solid.call(Vector3(cx, fy + 1.60, fz + 0.45), Vector3(0.55, 3.20, 0.55), wall_mat)
			add_vis.call(Vector3(0, fy + 3.20, fz + 0.55), Vector3(4.9, 0.35, 1.4), trim_mat)
			# Breakable front lobby VoxelGlass panes
			for wx in [-6.8, -3.9, 3.9, 6.8]:
				add_pane.call("Front_f0_%.0f" % wx, Vector3(wx, fy + 1.85, fz), Vector3(2.4, 1.9, 0.06), 0.0)
			# Piers between windows
			for px in [-8.4, -5.35, -2.0, 2.0, 5.35, 8.4]:
				add_solid.call(Vector3(px, fy + 1.85, fz), Vector3(0.65, 2.1, WALL_T + 0.08), wall_mat)
		else:
			add_solid.call(Vector3(0, fy + 0.45, fz), Vector3(sx, 0.90, WALL_T), wall_mat)
			for px in [-8.4, -5.35, -2.0, 2.0, 5.35, 8.4]:
				add_solid.call(Vector3(px, fy + 1.85, fz), Vector3(0.65, 2.1, WALL_T + 0.08), wall_mat)
			if f == 1:
				for wx in [-6.8, -3.9, 0.0, 3.9, 6.8]:
					add_pane.call("Front_f1_%.0f" % wx, Vector3(wx, fy + 1.85, fz), Vector3(2.4, 1.9, 0.06), 0.0)
			else:
				for wx in [-6.8, -3.9, 0.0, 3.9, 6.8]:
					add_vis.call(Vector3(wx, fy + 1.85, fz + 0.04), Vector3(2.4, 1.9, 0.08), "win_lit_warm" if ((f + int(wx)) % 2 == 0) else "win_lit_cool")

	# Building Sign above the entrance portico
	_add_sign(sign_text, to_world.call(Vector3(0, FLOOR_Y + 3.85, half_z + 0.22)), rot_y, sign_col, 0.007, 68)

	# --- Dogleg Staircase from ground floor to top floor (0.18 m rise / 0.28 m run) ---
	var rise := 0.18
	var run := 0.28
	var steps_per_flight := 10 # 10 * 0.18 = 1.80 m per half-flight
	var flight_len := steps_per_flight * run # 2.80 m
	var flight_w := 1.40
	var ramp_len := sqrt(1.80 * 1.80 + flight_len * flight_len)
	var ramp_pitch := atan2(1.80, flight_len)

	for f in range(storeys - 1):
		var fy: float = FLOOR_Y + f * FLOOR_H
		# Flight 1 (west lane, climbs toward -Z from z = stair_z0 + 4.4 to stair_z0 + 1.6)
		var f1_x := stair_x - 0.78
		for s in steps_per_flight:
			var sy: float = fy + (s + 0.5) * rise
			var sz_p: float = (stair_z0 + 4.4) - (s + 0.5) * run
			add_vis.call(Vector3(f1_x, sy, sz_p), Vector3(flight_w, rise, run), "curb")
		# Smooth ramp collider for Flight 1 (zero snagging)
		_add_col_box(
			to_world.call(Vector3(f1_x, fy + 0.85, stair_z0 + 4.4 - flight_len * 0.5)),
			Vector3(flight_w, 0.16, ramp_len),
			rot_y, ramp_pitch, 0.0
		)
		# Mid-landing at fy + 1.80 spanning both lanes
		add_solid.call(Vector3(stair_x, fy + 1.72, stair_z0 + 0.75), Vector3(3.1, 0.16, 1.55), "curb")
		# Back railing on landing
		add_vis.call(Vector3(stair_x, fy + 2.30, stair_z0 + 0.02), Vector3(3.1, 1.0, 0.06), "rail_metal")
		_add_col_box(to_world.call(Vector3(stair_x, fy + 2.30, stair_z0 + 0.02)), Vector3(3.1, 1.0, 0.06), rot_y)

		# Flight 2 (east lane, climbs toward +Z from z = stair_z0 + 1.55 to stair_z0 + 4.35)
		var f2_x := stair_x + 0.78
		for s in steps_per_flight:
			var sy: float = fy + 1.80 + (s + 0.5) * rise
			var sz_p: float = (stair_z0 + 1.55) + (s + 0.5) * run
			add_vis.call(Vector3(f2_x, sy, sz_p), Vector3(flight_w, rise, run), "curb")
		_add_col_box(
			to_world.call(Vector3(f2_x, fy + 2.65, stair_z0 + 1.55 + flight_len * 0.5)),
			Vector3(flight_w, 0.16, ramp_len),
			rot_y, -ramp_pitch, 0.0
		)

	# --- Interior Furnishing on floors 0 & 1 ---
	var screen_keys := ["screen_blue", "screen_green", "screen_amber", "screen_purple"]
	for f in [0, 1]:
		var fy: float = FLOOR_Y + f * FLOOR_H
		# Interior VoxelGlass partition separating lobby/work area
		add_pane.call("Part_f%d" % f, Vector3(-1.2, fy + 1.25, -0.8), Vector3(4.6, 2.5, 0.06), 0.0)

		# Reception desk on ground floor lobby
		if f == 0:
			add_solid.call(Vector3(-2.6, fy + 0.50, 2.4), Vector3(2.8, 1.0, 0.75), "wood_dark")
			add_vis.call(Vector3(-2.6, fy + 1.03, 2.4), Vector3(2.9, 0.06, 0.85), "desk_top")

		# 3 furnished desks with glowing PC screens and usable chair seat_points
		for i in 3:
			var dx: float = -5.8 + i * 2.7
			var dz := -3.2
			add_solid.call(Vector3(dx, fy + 0.37, dz), Vector3(1.5, 0.74, 0.80), "desk_top")
			# Monitor + stand
			add_vis.call(Vector3(dx, fy + 0.84, dz - 0.18), Vector3(0.06, 0.20, 0.06), "black_plastic")
			add_vis.call(Vector3(dx, fy + 1.08, dz - 0.22), Vector3(0.68, 0.42, 0.04), "black_plastic")
			add_vis.call(Vector3(dx, fy + 1.08, dz - 0.19), Vector3(0.62, 0.36, 0.02), screen_keys[(f + i) % screen_keys.size()])
			# Keyboard
			add_vis.call(Vector3(dx, fy + 0.76, dz + 0.12), Vector3(0.42, 0.025, 0.16), "black_plastic")
			# Office chair facing the desk (-Z local)
			var chair_local := Vector3(dx, fy, dz + 0.82)
			var chair_world: Vector3 = to_world.call(chair_local)
			_add_chair(chair_world, rot_y, true, "%s_f%d_d%d" % [prefix, f, i], to_world.call(Vector3(dx, fy + 0.74, dz)))

	# Key real OmniLights (kept sparse for Compatibility 8-lights-per-object limit)
	_add_omni(prefix + "_LobbyLight", to_world.call(Vector3(-0.5, FLOOR_Y + 3.0, 2.2)), Color(1.0, 0.88, 0.70), 2.5, 13.0, 1.2)
	_add_omni(prefix + "_F1Light", to_world.call(Vector3(-2.5, FLOOR_Y + FLOOR_H + 3.0, -1.5)), Color(0.92, 0.94, 1.0), 2.0, 12.0, 1.25)
	_add_omni(prefix + "_EntranceLight", to_world.call(Vector3(0.0, FLOOR_Y + 2.9, half_z + 1.2)), Color(1.0, 0.78, 0.48), 2.2, 11.0, 1.2)

func _add_chair(world_pos: Vector3, rot_y: float, register_seat: bool, seat_id: String, desk_world := Vector3.ZERO) -> void:
	var b := Basis(Vector3.UP, rot_y)
	# Seat cushion (top y = 0.48)
	_add_solid_box(world_pos + b * Vector3(0, 0.445, 0), Vector3(0.46, 0.07, 0.46), "chair_fabric", rot_y)
	# Backrest (+Z local behind seated dummy)
	_add_box_vis(world_pos + b * Vector3(0, 0.76, 0.21), Vector3(0.44, 0.56, 0.06), "chair_fabric", rot_y)
	# Pedestal & base
	_add_cyl_vis(world_pos + b * Vector3(0, 0.23, 0), 0.04, 0.05, 0.36, "black_plastic", 8)
	_add_box_vis(world_pos + b * Vector3(0, 0.04, 0), Vector3(0.46, 0.04, 0.46), "black_plastic", rot_y)
	if register_seat:
		seat_points.append({
			"id": seat_id,
			"pos": world_pos + b * Vector3(0, 0.48, 0.0),
			"floor_pos": world_pos,
			"yaw": rot_y, # Faces local -Z (toward desk/keyboard)
			"desk_pos": desk_world,
		})

# ---------------------------------------------------------------- street lights

func _build_street_lights() -> void:
	# Spaced around the outer edge of the park sidewalk loop so dark areas are well lit
	# without exceeding Compatibility's 8-lights-per-object limit.
	var spots := [
		[Vector3(-13.8, WALK_Y, -13.8), Vector3(-1, 0, -1)],
		[Vector3(13.8, WALK_Y, -13.8), Vector3(1, 0, -1)],
		[Vector3(-13.8, WALK_Y, 13.8), Vector3(-1, 0, 1)],
		[Vector3(13.8, WALK_Y, 13.8), Vector3(1, 0, 1)],
		[Vector3(0.0, WALK_Y, -14.2), Vector3(0, 0, -1)],
		[Vector3(0.0, WALK_Y, 14.2), Vector3(0, 0, 1)],
		[Vector3(-14.2, WALK_Y, 0.0), Vector3(-1, 0, 0)],
		[Vector3(14.2, WALK_Y, 0.0), Vector3(1, 0, 0)],
	]
	for i in spots.size():
		var pos: Vector3 = spots[i][0]
		var ad: Vector3 = (spots[i][1] as Vector3).normalized()
		var yaw := atan2(-ad.z, ad.x)
		_add_cyl_vis(pos + Vector3(0, 0.14, 0), 0.13, 0.17, 0.28, "metal", 8)
		_add_cyl_vis(pos + Vector3(0, 2.20, 0), 0.055, 0.085, 4.40, "metal", 8)
		_add_box_vis(pos + Vector3(0, 4.35, 0) + ad * 0.42, Vector3(0.95, 0.06, 0.06), "metal", yaw)
		_add_box_vis(pos + Vector3(0, 4.31, 0) + ad * 0.85, Vector3(0.40, 0.10, 0.22), "metal", yaw)
		_add_box_vis(pos + Vector3(0, 4.24, 0) + ad * 0.85, Vector3(0.30, 0.03, 0.16), "lamp_warm", yaw)
		# Add real OmniLight3D on alternating poles (4 corner lights + 4 mid lights would overlap; keep 4 corner lights).
		if i < 4:
			_add_omni("StreetLamp_%d" % i, pos + Vector3(0, 4.10, 0) + ad * 0.85,
				Color(1.0, 0.76, 0.46), 2.8, 16.0, 1.1)

# ---------------------------------------------------------------- dummy spawns

func _populate_spawns() -> void:
	# 16 grounded spawns: park (4), cafe (2), reused ParkOffice (2),
	# MeridianTower (4), WestgatePlaza (4).
	people_spawns.append_array([
		# Central Park
		Vector3(-2.6, 0.12, 5.4),
		Vector3(2.8, 0.12, 5.0),
		Vector3(-5.0, 0.12, -2.5),
		Vector3(5.2, 0.12, -2.2),
		# Enterable Cafe
		Vector3(27.8, FLOOR_Y + 0.02, 1.9),
		Vector3(27.8, FLOOR_Y + 0.02, 6.5),
		# Reused ParkOffice (matches office.gd local floor coordinates)
		SMALL_OFFICE_POS + Vector3(-0.55, 0.08, -1.65),
		SMALL_OFFICE_POS + Vector3(-0.55, 0.08, 0.50),
	])
	# Add standing/seated desk positions from the two grand offices (first 4 seats per tower = 8 total).
	var added := 0
	for sp in seat_points:
		if added >= 8:
			break
		people_spawns.append(sp["floor_pos"])
		added += 1
