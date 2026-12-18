extends Node3D

const UnitScript := preload("res://scripts/war_unit.gd")
const MAX_UNITS := 120

var main
var ui
var camera: Camera3D
var units: Array = []
var selected_units: Array = []
var casualties := 0
var is_running := false
var is_paused := false
var game_speed := 1.0
var current_team := "blue"
var current_order := "attack"
var current_batch := 1
var active := true
var _next_unit_id := 1
var _camera_focus := Vector3.ZERO
var _camera_yaw := 0.0
var _camera_zoom := 28.0
var _last_ui_update := 0.0
var _camera_dragging := false
var _bullets: Array = []
var _rifle_bullet_material: StandardMaterial3D
var _shotgun_bullet_material: StandardMaterial3D
var _rifle_line_material: StandardMaterial3D
var _shotgun_line_material: StandardMaterial3D

func setup(game_main, game_ui) -> void:
	main = game_main
	ui = game_ui
	_build_camera()
	_build_projectile_materials()
	_sync_ui()

func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "WarCamera"
	camera.fov = 52.0
	camera.far = 250.0
	add_child(camera)
	_update_camera()
	camera.make_current()

func _build_projectile_materials() -> void:
	_rifle_bullet_material = _glow_material(Color(1.0, 0.76, 0.28))
	_shotgun_bullet_material = _glow_material(Color(1.0, 0.42, 0.2))
	_rifle_line_material = _glow_material(Color(1.0, 0.78, 0.35, 0.82))
	_shotgun_line_material = _glow_material(Color(1.0, 0.43, 0.24, 0.82))

func _glow_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material

func spawn_units(team: String, weapon: String, amount: int) -> void:
	if team not in ["blue", "red"] or weapon not in ["rifle", "shotgun"]:
		return
	var count := mini(amount, MAX_UNITS - units.size())
	for index in count:
		var unit = UnitScript.new()
		unit.configure(team, weapon, current_order, _next_unit_id, self)
		_next_unit_id += 1
		unit.position = _spawn_position(team, index)
		unit.eliminated.connect(_on_unit_eliminated)
		add_child(unit)
		units.append(unit)
		is_running = true
	_sync_ui()

func _spawn_position(team: String, index: int) -> Vector3:
	var lane := index % 4
	var row := index / 4
	var x := float(lane) * 1.25 - 1.9
	var z := float(row) * 1.15
	if team == "blue":
		return Vector3(x, 0.0, 15.0 - z)
	return Vector3(x, 0.0, -15.0 + z)

func set_order(order: String) -> void:
	if order not in ["attack", "defend", "flank"]:
		return
	current_order = order
	for unit in selected_units:
		if is_instance_valid(unit) and not unit.dead:
			unit.set_order(order)
	_sync_ui()

func set_team(team: String) -> void:
	if team in ["blue", "red"]:
		current_team = team
	_sync_ui()

func set_batch(amount: int) -> void:
	current_batch = clampi(amount, 1, 10)
	_sync_ui()

func toggle_pause() -> void:
	is_paused = not is_paused
	_sync_ui()

func set_speed(speed: float) -> void:
	if speed in [0.5, 1.0, 2.0]:
		game_speed = speed
	_sync_ui()

func has_clear_shot(shooter, target) -> bool:
	var from: Vector3 = shooter.global_position + Vector3.UP * 1.15
	var to: Vector3 = target.global_position + Vector3.UP * 1.15
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func fire_unit(shooter, target) -> bool:
	if shooter.dead or target.dead:
		return false
	var start: Vector3 = shooter.global_position + Vector3.UP * 1.12
	var finish: Vector3 = target.global_position + Vector3.UP * 1.16
	var distance := start.distance_to(finish)
	var duration := clampf(distance / (55.0 if shooter.weapon == "rifle" else 38.0), 0.1, 0.55)
	var mesh := SphereMesh.new()
	mesh.radius = 0.055 if shooter.weapon == "rifle" else 0.075
	mesh.height = mesh.radius * 2.0
	var bullet := MeshInstance3D.new()
	bullet.mesh = mesh
	bullet.material_override = _rifle_bullet_material if shooter.weapon == "rifle" else _shotgun_bullet_material
	bullet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bullet)
	var line := MeshInstance3D.new()
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	line.material_override = _rifle_line_material if shooter.weapon == "rifle" else _shotgun_line_material
	line.mesh = ImmediateMesh.new()
	add_child(line)
	_bullets.append({
		"mesh": bullet,
		"line": line,
		"start": start,
		"finish": finish,
		"target": target,
		"elapsed": 0.0,
		"duration": duration,
		"damage": 25.0 if shooter.weapon == "rifle" else 42.0,
		"weapon": shooter.weapon,
	})
	return true

func _process(delta: float) -> void:
	if not active:
		return
	_update_camera_input(delta)
	var simulation_delta := 0.0
	if is_running and not is_paused:
		simulation_delta = minf(delta, 0.05) * game_speed
		if simulation_delta > 0.0:
			var blue: Array = []
			var red: Array = []
			for unit in units:
				if not is_instance_valid(unit) or unit.dead:
					continue
				(blue if unit.team == "blue" else red).append(unit)
			for unit in blue:
				unit.tick(simulation_delta, red)
			for unit in red:
				unit.tick(simulation_delta, blue)
	_update_bullets(simulation_delta)
	_last_ui_update += delta
	if _last_ui_update >= 0.15:
		_last_ui_update = 0.0
		_sync_ui()

func _update_bullets(delta: float) -> void:
	for index in range(_bullets.size() - 1, -1, -1):
		var shot: Dictionary = _bullets[index]
		if delta > 0.0:
			shot.elapsed = float(shot.elapsed) + delta
		var progress := clampf(float(shot.elapsed) / float(shot.duration), 0.0, 1.0)
		var start: Vector3 = shot.start
		var finish: Vector3 = shot.finish
		var current := start.lerp(finish, progress)
		var bullet: MeshInstance3D = shot.mesh
		var line: MeshInstance3D = shot.line
		bullet.global_position = current
		var immediate := line.mesh as ImmediateMesh
		immediate.clear_surfaces()
		immediate.surface_begin(Mesh.PRIMITIVE_LINES)
		immediate.surface_add_vertex(start)
		immediate.surface_add_vertex(current)
		immediate.surface_end()
		if progress >= 1.0:
			var target = shot.target
			if is_instance_valid(target) and not target.dead and target.global_position.distance_to(finish) < 2.0:
				target.take_damage(float(shot.damage))
			bullet.queue_free()
			line.queue_free()
			_bullets.remove_at(index)

func _update_camera_input(delta: float) -> void:
	var move := Vector2.ZERO
	if Input.is_key_pressed(KEY_A):
		move.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		move.x += 1.0
	if Input.is_key_pressed(KEY_W):
		move.y -= 1.0
	if Input.is_key_pressed(KEY_S):
		move.y += 1.0
	if move.length() > 0.01:
		var forward := Vector3(sin(_camera_yaw), 0.0, cos(_camera_yaw))
		var right := Vector3(forward.z, 0.0, -forward.x)
		_camera_focus += (right * move.x + forward * move.y).normalized() * _camera_zoom * 0.8 * delta
		_camera_focus.x = clampf(_camera_focus.x, -17.0, 17.0)
		_camera_focus.z = clampf(_camera_focus.z, -17.0, 17.0)
		_update_camera()

func _update_camera() -> void:
	if not is_instance_valid(camera):
		return
	var offset := Vector3(sin(_camera_yaw) * _camera_zoom * 0.72, _camera_zoom, cos(_camera_yaw) * _camera_zoom * 0.72)
	camera.global_position = _camera_focus + offset
	camera.look_at(_camera_focus, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			_handle_world_click(mouse.position)
		elif mouse.button_index == MOUSE_BUTTON_RIGHT:
			_camera_dragging = mouse.pressed
		elif mouse.pressed and mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			_camera_zoom = clampf(_camera_zoom - 2.0, 14.0, 42.0)
			_update_camera()
		elif mouse.pressed and mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_camera_zoom = clampf(_camera_zoom + 2.0, 14.0, 42.0)
			_update_camera()
	elif event is InputEventMouseMotion and _camera_dragging:
		_camera_yaw -= (event as InputEventMouseMotion).relative.x * 0.006
		_update_camera()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif event.keycode == KEY_SPACE:
			toggle_pause()

func _handle_world_click(screen_position: Vector2) -> void:
	var clicked = _unit_at_screen_position(screen_position)
	if clicked != null:
		var shift_pressed := Input.is_key_pressed(KEY_SHIFT)
		if not shift_pressed:
			_clear_selection()
		if clicked not in selected_units:
			selected_units.append(clicked)
			clicked.set_selected(true)
		_sync_ui()
		return
	if selected_units.is_empty():
		return
	var destination := _ground_position(screen_position)
	for index in selected_units.size():
		var unit = selected_units[index]
		if is_instance_valid(unit) and not unit.dead:
			var spread := Vector3(float(index % 3) * 0.9, 0.0, float(index / 3) * 0.9)
			unit.move_to(destination + spread)

func _unit_at_screen_position(screen_position: Vector2):
	var closest_unit
	var closest_distance := 30.0
	for unit in units:
		if not is_instance_valid(unit) or unit.dead:
			continue
		var projected := camera.unproject_position(unit.global_position + Vector3.UP * 0.85)
		var distance := projected.distance_to(screen_position)
		if distance < closest_distance:
			closest_distance = distance
			closest_unit = unit
	return closest_unit

func _ground_position(screen_position: Vector2) -> Vector3:
	var origin := camera.project_ray_origin(screen_position)
	var direction := camera.project_ray_normal(screen_position)
	if absf(direction.y) < 0.001:
		return _camera_focus
	var distance := -origin.y / direction.y
	if distance < 0.0:
		return _camera_focus
	var point := origin + direction * distance
	return Vector3(clampf(point.x, -20.0, 20.0), 0.0, clampf(point.z, -20.0, 20.0))

func _clear_selection() -> void:
	for unit in selected_units:
		if is_instance_valid(unit):
			unit.set_selected(false)
	selected_units.clear()

func _on_unit_eliminated(unit) -> void:
	casualties += 1
	selected_units.erase(unit)
	_sync_ui()

func _living_count(team: String = "") -> int:
	var count := 0
	for unit in units:
		if is_instance_valid(unit) and not unit.dead and (team == "" or unit.team == team):
			count += 1
	return count

func _sync_ui() -> void:
	if is_instance_valid(ui):
		ui.update_war_status(
			_living_count("blue"),
			_living_count("red"),
			casualties,
			is_paused,
			game_speed,
			selected_units.size(),
			current_team,
			current_order,
			current_batch,
			is_running
		)

func close() -> void:
	active = false
	for shot in _bullets:
		if is_instance_valid(shot.mesh):
			shot.mesh.queue_free()
		if is_instance_valid(shot.line):
			shot.line.queue_free()
	_bullets.clear()
