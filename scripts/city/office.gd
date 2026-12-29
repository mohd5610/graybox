extends Node3D
## Enterable night-time office that replaces the old east-block building.
## Built in local coordinates around the building centre (the city map node
## places it at OFFICE_POS). The west wall faces the inner street and has a
## double-window, an open doorway and a third window; the south wall has two
## more breakable panes. Interior floor top is y = 0.06, ceiling at y = 3.30.

const VoxelGlass := preload("res://scripts/city/voxel_glass.gd")

const SIZE_X := 3.84
const SIZE_Z := 6.18
const HALF_Z := 3.09
const WALL_H := 3.55
const FLOOR_Y := 0.06
const CEIL_Y := 3.30
const ROOF_TOP := 3.80
const WALL_T := 0.20

const WEST_X := -1.82
const EAST_X := 1.82
const SOUTH_Z := 2.99
const NORTH_Z := -2.99

const DOOR_Z0 := 0.45
const DOOR_Z1 := 1.75
const DOOR_TOP := 2.61
const WIN_BOTTOM := 0.75
const WIN_TOP := 2.85
const SOUTH_WIN_TOP := 2.60

var _mats: Dictionary = {}
var _shell: StaticBody3D
var _furn: StaticBody3D

func build() -> void:
	_shell = StaticBody3D.new()
	_shell.name = "OfficeShell"
	_shell.collision_layer = 1
	_shell.collision_mask = 0
	add_child(_shell)
	_furn = StaticBody3D.new()
	_furn.name = "OfficeFurniture"
	_furn.collision_layer = 1
	_furn.collision_mask = 0
	add_child(_furn)

	_build_shell()
	_build_glass()
	_build_furniture()
	_build_lights()
	_build_exterior_details()

# ---------------------------------------------------------------- materials

func _mat(key: String, color: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	_mats[key] = m
	return m

func _unshaded(key: String, color: Color) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	_mats[key] = m
	return m

func _glow(key: String, color: Color, energy := 2.2) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	_mats[key] = m
	return m

# ---------------------------------------------------------------- helpers

func _vis(parent: Node3D, center: Vector3, size: Vector3, mat: Material, rot_y := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = center
	mi.rotation.y = rot_y
	parent.add_child(mi)
	return mi

func _col(body: StaticBody3D, center: Vector3, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = center
	body.add_child(cs)

func _solid(body: StaticBody3D, center: Vector3, size: Vector3, mat: Material) -> void:
	_vis(self, center, size, mat)
	_col(body, center, size)

func _cyl_vis(parent: Node3D, center: Vector3, r_top: float, r_bottom: float, height: float, mat: Material, segs := 12) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r_top
	cm.bottom_radius = r_bottom
	cm.height = height
	cm.radial_segments = segs
	mi.mesh = cm
	mi.material_override = mat
	mi.position = center
	parent.add_child(mi)
	return mi

func _sphere_vis(parent: Node3D, center: Vector3, radius: float, mat: Material, segs := 10) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = segs
	sm.rings = maxi(4, segs / 2)
	mi.mesh = sm
	mi.material_override = mat
	mi.position = center
	parent.add_child(mi)
	return mi

# ---------------------------------------------------------------- shell

func _build_shell() -> void:
	var wall := _mat("wall", Color(0.55, 0.52, 0.47), 0.92)
	var trim := _mat("trim", Color(0.075, 0.08, 0.095), 0.55, 0.35)
	var roof := _mat("roof", Color(0.15, 0.16, 0.185), 0.88)
	var ceiling := _mat("ceiling", Color(0.76, 0.73, 0.67), 0.92)
	var floor_mat := _mat("floor", Color(0.27, 0.19, 0.13), 0.55)

	# Floor slab: visual top at y = 0.06, collider top at y = 0.06.
	_vis(self, Vector3(0, FLOOR_Y - 0.015, 0), Vector3(SIZE_X, 0.03, SIZE_Z), floor_mat)
	_col(_shell, Vector3(0, FLOOR_Y - 0.15, 0), Vector3(SIZE_X, 0.30, SIZE_Z))

	# Roof slab and ceiling lining.
	_solid(_shell, Vector3(0, ROOF_TOP - 0.125, 0), Vector3(SIZE_X + 0.20, 0.25, SIZE_Z + 0.20), roof)
	_vis(self, Vector3(0, CEIL_Y + 0.025, 0), Vector3(3.64, 0.05, 5.98), ceiling).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# ---- west (front) wall, x = -1.82, faces the inner street.
	# Full-height corner columns.
	_solid(_shell, Vector3(WEST_X, WALL_H * 0.5, -2.99), Vector3(WALL_T, WALL_H, 0.20), wall)
	_solid(_shell, Vector3(WEST_X, WALL_H * 0.5, 2.99), Vector3(WALL_T, WALL_H, 0.20), wall)
	# Sill and header under/over the two windows (z -2.89 .. 0.45).
	_solid(_shell, Vector3(WEST_X, WIN_BOTTOM * 0.5, -1.22), Vector3(WALL_T, WIN_BOTTOM, 3.34), wall)
	_solid(_shell, Vector3(WEST_X, (WIN_TOP + WALL_H) * 0.5, -1.22), Vector3(WALL_T, WALL_H - WIN_TOP, 3.34), wall)
	# Door header (z 0.45 .. 1.75).
	_solid(_shell, Vector3(WEST_X, (DOOR_TOP + WALL_H) * 0.5, 1.10), Vector3(WALL_T, WALL_H - DOOR_TOP, 1.30), wall)
	# Sill and header for the south-west window (z 1.75 .. 2.89).
	_solid(_shell, Vector3(WEST_X, WIN_BOTTOM * 0.5, 2.32), Vector3(WALL_T, WIN_BOTTOM, 1.14), wall)
	_solid(_shell, Vector3(WEST_X, (WIN_TOP + WALL_H) * 0.5, 2.32), Vector3(WALL_T, WALL_H - WIN_TOP, 1.14), wall)

	# Dark frame posts: window mullion at z = -1.2 and door jambs.
	_solid(_shell, Vector3(WEST_X, (WIN_BOTTOM + WIN_TOP) * 0.5, -1.2), Vector3(0.25, WIN_TOP - WIN_BOTTOM, 0.08), trim)
	_solid(_shell, Vector3(WEST_X, (FLOOR_Y + DOOR_TOP) * 0.5, DOOR_Z0), Vector3(0.25, DOOR_TOP - FLOOR_Y, 0.08), trim)
	_solid(_shell, Vector3(WEST_X, (FLOOR_Y + DOOR_TOP) * 0.5, DOOR_Z1), Vector3(0.25, DOOR_TOP - FLOOR_Y, 0.08), trim)
	_solid(_shell, Vector3(WEST_X, DOOR_TOP + 0.04, 1.10), Vector3(0.26, 0.08, 1.38), trim)

	# Window frame trim (visual, slightly proud of the wall).
	_vis(self, Vector3(-1.94, WIN_BOTTOM - 0.02, -1.22), Vector3(0.16, 0.06, 3.38), trim)
	_vis(self, Vector3(-1.94, WIN_TOP + 0.02, -1.22), Vector3(0.16, 0.06, 3.38), trim)
	_vis(self, Vector3(-1.94, WIN_BOTTOM - 0.02, 2.32), Vector3(0.16, 0.06, 1.20), trim)
	_vis(self, Vector3(-1.94, WIN_TOP + 0.02, 2.32), Vector3(0.16, 0.06, 1.20), trim)
	_vis(self, Vector3(-1.94, (WIN_BOTTOM + WIN_TOP) * 0.5, -2.89), Vector3(0.16, WIN_TOP - WIN_BOTTOM + 0.12, 0.07), trim)
	_vis(self, Vector3(-1.94, (WIN_BOTTOM + WIN_TOP) * 0.5, 0.45), Vector3(0.16, WIN_TOP - WIN_BOTTOM + 0.12, 0.07), trim)
	_vis(self, Vector3(-1.94, (WIN_BOTTOM + WIN_TOP) * 0.5, 1.75), Vector3(0.16, WIN_TOP - WIN_BOTTOM + 0.12, 0.07), trim)
	_vis(self, Vector3(-1.94, (WIN_BOTTOM + WIN_TOP) * 0.5, 2.89), Vector3(0.16, WIN_TOP - WIN_BOTTOM + 0.12, 0.07), trim)

	# ---- east (back) wall, x = 1.82, solid.
	_solid(_shell, Vector3(EAST_X, WALL_H * 0.5, 0), Vector3(WALL_T, WALL_H, 6.18), wall)

	# ---- north wall, z = -2.99, between the west/east corner columns.
	_solid(_shell, Vector3(0, WALL_H * 0.5, NORTH_Z), Vector3(3.44, WALL_H, WALL_T), wall)

	# ---- south (window) wall, z = 2.99.
	# Corner posts, centre pillar, sill and header.
	_solid(_shell, Vector3(-1.635, WALL_H * 0.5, SOUTH_Z), Vector3(0.17, WALL_H, WALL_T), wall)
	_solid(_shell, Vector3(0, WALL_H * 0.5, SOUTH_Z), Vector3(0.30, WALL_H, WALL_T), wall)
	_solid(_shell, Vector3(1.635, WALL_H * 0.5, SOUTH_Z), Vector3(0.17, WALL_H, WALL_T), wall)
	_solid(_shell, Vector3(0, WIN_BOTTOM * 0.5, SOUTH_Z), Vector3(3.44, WIN_BOTTOM, WALL_T), wall)
	_solid(_shell, Vector3(0, (SOUTH_WIN_TOP + WALL_H) * 0.5, SOUTH_Z), Vector3(3.44, WALL_H - SOUTH_WIN_TOP, WALL_T), wall)
	# Visual frame trims around the south windows.
	for x in [-1.55, -0.15, 0.15, 1.55]:
		_vis(self, Vector3(x, (FLOOR_Y + SOUTH_WIN_TOP) * 0.5, SOUTH_Z + 0.02), Vector3(0.07, SOUTH_WIN_TOP - FLOOR_Y, 0.25), trim)
	_vis(self, Vector3(0, SOUTH_WIN_TOP + 0.02, SOUTH_Z + 0.02), Vector3(3.20, 0.06, 0.25), trim)
	_vis(self, Vector3(0, WIN_BOTTOM - 0.02, SOUTH_Z + 0.02), Vector3(3.20, 0.06, 0.25), trim)

	# Baseboards inside (visual only).
	var base := _mat("base", Color(0.12, 0.105, 0.09), 0.7)
	_vis(self, Vector3(EAST_X - WALL_T * 0.5 - 0.01, FLOOR_Y + 0.07, 0), Vector3(0.025, 0.14, 5.76), base)
	_vis(self, Vector3(0, FLOOR_Y + 0.07, NORTH_Z + WALL_T * 0.5 + 0.01), Vector3(3.42, 0.14, 0.025), base)

	# Door mat outside the doorway.
	var mat_mat := _mat("doormat", Color(0.16, 0.07, 0.06), 0.95)
	_vis(self, Vector3(-2.20, FLOOR_Y + 0.012, 1.10), Vector3(0.52, 0.024, 1.05), mat_mat).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _build_glass() -> void:
	# West panes (rotated 90 deg so box X spans Z).
	_add_pane("WestGlassA", Vector3(WEST_X, WIN_BOTTOM + 1.05, -2.045), Vector3(1.69, 2.10, 0.06), PI * 0.5)
	_add_pane("WestGlassB", Vector3(WEST_X, WIN_BOTTOM + 1.05, -0.375), Vector3(1.65, 2.10, 0.06), PI * 0.5)
	_add_pane("WestGlassC", Vector3(WEST_X, WIN_BOTTOM + 1.05, 2.32), Vector3(1.14, 2.10, 0.06), PI * 0.5)
	# South panes.
	_add_pane("SouthGlassA", Vector3(-0.85, WIN_BOTTOM + 0.925, SOUTH_Z), Vector3(1.40, 1.85, 0.06), 0.0)
	_add_pane("SouthGlassB", Vector3(0.85, WIN_BOTTOM + 0.925, SOUTH_Z), Vector3(1.40, 1.85, 0.06), 0.0)

func _add_pane(node_name: String, center: Vector3, size: Vector3, rot_y: float) -> void:
	var g: StaticBody3D = VoxelGlass.new()
	g.name = node_name
	g.position = center
	g.rotation.y = rot_y
	add_child(g)
	g.setup(size)

# ---------------------------------------------------------------- furniture

func _build_furniture() -> void:
	var wood := _mat("wood", Color(0.36, 0.24, 0.15), 0.6)
	var wood_dark := _mat("wood_dark", Color(0.19, 0.13, 0.09), 0.68)
	var metal := _mat("metal", Color(0.45, 0.47, 0.5), 0.35, 0.7)
	var black := _mat("black", Color(0.055, 0.06, 0.07), 0.5, 0.2)
	var chair := _mat("chair", Color(0.1, 0.11, 0.13), 0.8)
	var fridge := _mat("fridge", Color(0.72, 0.74, 0.76), 0.35, 0.55)
	var screen := _glow("screen", Color(0.4, 0.72, 0.92), 1.9)
	var lamp := _unshaded("lamp_panel", Color(1.0, 0.94, 0.8))
	var plant_pot := _mat("plant_pot", Color(0.33, 0.19, 0.13), 0.85)
	var leaf := _mat("leaf", Color(0.15, 0.36, 0.2), 0.82)
	var white := _mat("whiteboard", Color(0.82, 0.84, 0.84), 0.72)

	# --- Three desks along the east wall, each with chair, monitor and keyboard.
	for i in 3:
		var z: float = [-1.8, -0.3, 1.2][i]
		# Desk: top visual + full collider box.
		_vis(self, Vector3(1.28, 0.78, z), Vector3(0.70, 0.06, 1.05), wood)
		_vis(self, Vector3(1.36, 0.42, z), Vector3(0.52, 0.72, 0.90), wood_dark)
		_col(_furn, Vector3(1.28, 0.42, z), Vector3(0.70, 0.72, 1.05))
		# Drawer handles.
		_vis(self, Vector3(1.085, 0.62, z - 0.25), Vector3(0.03, 0.03, 0.18), metal)
		_vis(self, Vector3(1.085, 0.40, z + 0.22), Vector3(0.03, 0.03, 0.30), metal)
		# Chair facing the desk (+X).
		_vis(self, Vector3(0.68, 0.50, z), Vector3(0.42, 0.07, 0.42), chair)
		_vis(self, Vector3(0.48, 0.78, z), Vector3(0.06, 0.55, 0.42), chair)
		_vis(self, Vector3(0.68, 0.29, z), Vector3(0.07, 0.40, 0.07), black)
		_vis(self, Vector3(0.68, 0.10, z), Vector3(0.34, 0.05, 0.34), black)
		# Monitor facing west (-X).
		_vis(self, Vector3(1.50, 1.07, z), Vector3(0.035, 0.40, 0.62), black)
		_vis(self, Vector3(1.475, 1.07, z), Vector3(0.02, 0.34, 0.56), screen).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_vis(self, Vector3(1.54, 0.90, z), Vector3(0.05, 0.18, 0.10), black)
		_vis(self, Vector3(1.52, 0.82, z), Vector3(0.18, 0.02, 0.26), black)
		# Keyboard and mouse.
		_vis(self, Vector3(1.06, 0.83, z - 0.04), Vector3(0.22, 0.025, 0.44), black)
		_vis(self, Vector3(1.06, 0.82, z + 0.34), Vector3(0.08, 0.03, 0.12), black)
		# Little stack of papers on each desk.
		_vis(self, Vector3(1.16, 0.815, z - 0.38), Vector3(0.22, 0.015, 0.30), white)

	# --- Filing cabinets and credenza along the north wall.
	for x in [0.93, 1.38]:
		_vis(self, Vector3(x, 0.685, -2.66), Vector3(0.40, 1.25, 0.42), metal)
		_col(_furn, Vector3(x, 0.685, -2.66), Vector3(0.40, 1.25, 0.42))
		for dy in [0.36, 0.68, 1.0]:
			_vis(self, Vector3(x, dy, -2.44), Vector3(0.20, 0.035, 0.025), black)
	_vis(self, Vector3(-0.15, 0.45, -2.66), Vector3(1.40, 0.78, 0.42), wood_dark)
	_vis(self, Vector3(-0.15, 0.855, -2.66), Vector3(1.48, 0.05, 0.46), wood)
	_col(_furn, Vector3(-0.15, 0.45, -2.66), Vector3(1.40, 0.78, 0.42))
	# Printer on the credenza.
	_vis(self, Vector3(-0.42, 0.985, -2.66), Vector3(0.40, 0.21, 0.30), _mat("printer", Color(0.55, 0.57, 0.58), 0.6))
	_vis(self, Vector3(-0.42, 1.10, -2.58), Vector3(0.30, 0.02, 0.12), white)
	_vis(self, Vector3(0.10, 0.98, -2.66), Vector3(0.26, 0.20, 0.06), _mat("binder", Color(0.25, 0.36, 0.5), 0.8))

	# --- Fridge in the north-west corner.
	_vis(self, Vector3(-1.25, 0.785, -2.61), Vector3(0.56, 1.45, 0.56), fridge)
	_col(_furn, Vector3(-1.25, 0.785, -2.61), Vector3(0.56, 1.45, 0.56))
	_vis(self, Vector3(-1.25, 0.82, -2.32), Vector3(0.50, 0.015, 0.02), black)
	_vis(self, Vector3(-1.00, 1.02, -2.32), Vector3(0.03, 0.34, 0.04), metal)
	_vis(self, Vector3(-1.00, 0.62, -2.32), Vector3(0.03, 0.26, 0.04), metal)

	# --- Potted plant by the south-west window.
	_cyl_vis(self, Vector3(-1.38, 0.06 + 0.16, 2.42), 0.20, 0.16, 0.32, plant_pot, 12)
	_sphere_vis(self, Vector3(-1.38, 0.62, 2.42), 0.26, leaf, 10)
	_sphere_vis(self, Vector3(-1.50, 0.82, 2.50), 0.20, leaf, 9)
	_sphere_vis(self, Vector3(-1.26, 0.86, 2.34), 0.19, leaf, 9)
	_sphere_vis(self, Vector3(-1.40, 1.03, 2.44), 0.16, leaf, 8)
	_vis(self, Vector3(-1.38, 0.86, 2.42), Vector3(0.06, 0.55, 0.06), _mat("stem", Color(0.18, 0.26, 0.13), 0.9))

	# --- Whiteboard above the desks on the east wall.
	_vis(self, Vector3(1.708, 1.95, 0.35), Vector3(0.035, 0.95, 1.64), black)
	_vis(self, Vector3(1.692, 1.95, 0.35), Vector3(0.03, 0.85, 1.52), white)
	_vis(self, Vector3(1.68, 1.46, 0.35), Vector3(0.08, 0.03, 1.50), metal)
	# A couple of marker blobs on the tray.
	_vis(self, Vector3(1.66, 1.49, 0.05), Vector3(0.035, 0.035, 0.14), _mat("marker_red", Color(0.7, 0.15, 0.12), 0.6))
	_vis(self, Vector3(1.66, 1.49, 0.30), Vector3(0.035, 0.035, 0.14), _mat("marker_blue", Color(0.15, 0.3, 0.7), 0.6))
	# Framed poster on the north interior wall.
	_vis(self, Vector3(-0.15, 2.05, -2.885), Vector3(1.0, 0.72, 0.03), black)
	_vis(self, Vector3(-0.15, 2.05, -2.868), Vector3(0.90, 0.62, 0.02), _mat("poster", Color(0.34, 0.48, 0.42), 0.75))

	# --- Ceiling light panels.
	for z in [-1.7, 0.0, 1.7]:
		var panel := _vis(self, Vector3(0.0, CEIL_Y - 0.025, z), Vector3(0.56, 0.045, 1.05), lamp)
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# ---------------------------------------------------------------- lights

func _build_lights() -> void:
	# Two warm interior fills (no shadows for speed).
	for z in [-1.35, 1.35]:
		var inner := OmniLight3D.new()
		inner.name = "OfficeInteriorLight"
		inner.light_color = Color(1.0, 0.89, 0.74)
		inner.light_energy = 2.1
		inner.omni_range = 7.5
		inner.omni_attenuation = 1.25
		inner.shadow_enabled = false
		inner.position = Vector3(-0.15, 2.82, z)
		add_child(inner)
	# Porch lamp under the awning.
	var porch := OmniLight3D.new()
	porch.name = "OfficePorchLight"
	porch.light_color = Color(1.0, 0.72, 0.42)
	porch.light_energy = 2.4
	porch.omni_range = 7.5
	porch.omni_attenuation = 1.2
	porch.shadow_enabled = false
	porch.position = Vector3(-2.30, 2.68, 1.10)
	add_child(porch)

# ---------------------------------------------------------------- exterior

func _build_exterior_details() -> void:
	var trim := _mat("trim", Color(0.075, 0.08, 0.095), 0.55, 0.35)
	var metal := _mat("metal", Color(0.45, 0.47, 0.5), 0.35, 0.7)
	var lamp := _unshaded("porch_bulb", Color(1.0, 0.86, 0.6))

	# Rooftop AC unit and vent for a bit of silhouette.
	_vis(self, Vector3(0.85, 4.0, -1.55), Vector3(0.95, 0.42, 0.72), metal)
	_vis(self, Vector3(0.85, 4.22, -1.55), Vector3(0.72, 0.05, 0.50), trim)
	_cyl_vis(self, Vector3(-1.15, 4.08, 1.45), 0.12, 0.12, 0.58, metal, 10)
	_cyl_vis(self, Vector3(-1.15, 4.38, 1.45), 0.20, 0.20, 0.07, trim, 10)

	# Sign board and glowing text above the entrance.
	_vis(self, Vector3(-1.955, 3.20, 1.10), Vector3(0.07, 0.42, 1.95), trim)
	var label := Label3D.new()
	label.name = "OfficeSign"
	label.text = "CITY OFFICE"
	label.font_size = 64
	label.pixel_size = 0.0038
	label.modulate = Color(1.0, 0.86, 0.55)
	label.outline_size = 10
	label.outline_modulate = Color(0.04, 0.035, 0.03, 1.0)
	label.shaded = false
	label.double_sided = true
	label.position = Vector3(-1.995, 3.20, 1.10)
	label.rotation.y = -PI * 0.5
	add_child(label)

	# Porch awning with two slim posts.
	_vis(self, Vector3(-2.34, 2.92, 1.10), Vector3(0.84, 0.08, 1.78), trim)
	_vis(self, Vector3(-2.34, 2.86, 1.10), Vector3(0.72, 0.04, 1.66), _mat("awning_under", Color(0.28, 0.25, 0.22), 0.8))
	for z in [0.27, 1.93]:
		_vis(self, Vector3(-2.68, 1.44, z), Vector3(0.07, 2.88, 0.07), trim)
	# Hanging bulb under the awning.
	_cyl_vis(self, Vector3(-2.34, 2.80, 1.10), 0.012, 0.012, 0.16, trim, 6)
	_sphere_vis(self, Vector3(-2.34, 2.72, 1.10), 0.085, lamp, 10).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Two small wall sconces flanking the door.
	for z in [0.25, 1.95]:
		_vis(self, Vector3(-1.935, 2.28, z), Vector3(0.05, 0.20, 0.11), trim)
		_vis(self, Vector3(-1.91, 2.28, z), Vector3(0.035, 0.13, 0.07), lamp).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
