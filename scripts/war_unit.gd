extends Node3D

signal eliminated(unit)

var team := "blue"
var weapon := "rifle"
var order := "attack"
var health := 100.0
var dead := false
var selected := false
var manual_goal_active := false
var manual_goal := Vector3.ZERO
var fire_cooldown := 0.0
var unit_id := 0
var _team_color := Color(0.18, 0.44, 1.0)
var _sim
var _selection_ring: MeshInstance3D
var _body_mesh: MeshInstance3D
var _head_mesh: MeshInstance3D
var _gun_mesh: MeshInstance3D
var _walk_clock := 0.0
var _spawn_position := Vector3.ZERO

const RIFLE_RANGE := 13.0
const SHOTGUN_RANGE := 7.0
const MOVE_SPEED := 2.8

func configure(team_name: String, weapon_name: String, order_name: String, id: int, simulation) -> void:
	team = team_name
	weapon = weapon_name
	order = order_name
	unit_id = id
	_sim = simulation
	_team_color = Color(0.19, 0.43, 1.0) if team == "blue" else Color(0.92, 0.19, 0.22)
	_build_figure()

func _build_figure() -> void:
	var team_material := _material(_team_color, 0.58)
	var dark_material := _material(Color(0.12, 0.14, 0.17), 0.78)
	var skin_material := _material(Color(0.74, 0.65, 0.54), 0.8)
	var torso := CapsuleMesh.new()
	torso.radius = 0.24
	torso.height = 0.88
	_body_mesh = _mesh(torso, team_material, Vector3(0, 0.99, 0))

	var vest := BoxMesh.new()
	vest.size = Vector3(0.47, 0.42, 0.29)
	_mesh(vest, dark_material, Vector3(0, 1.0, -0.035))

	var head := SphereMesh.new()
	head.radius = 0.17
	head.height = 0.34
	_head_mesh = _mesh(head, skin_material, Vector3(0, 1.58, 0))

	var limb := CapsuleMesh.new()
	limb.radius = 0.09
	limb.height = 0.62
	for side in [-1.0, 1.0]:
		var leg := CapsuleMesh.new()
		leg.radius = 0.105
		leg.height = 0.76
		_mesh(leg, dark_material, Vector3(side * 0.13, 0.41, 0))
		_mesh(limb, team_material, Vector3(side * 0.31, 1.04, 0))

	var gun := BoxMesh.new()
	gun.size = Vector3(0.085, 0.095, 0.64 if weapon == "rifle" else 0.47)
	_gun_mesh = _mesh(gun, dark_material, Vector3(0.04, 1.04, -0.43))
	if weapon == "shotgun":
		_gun_mesh.material_override = _material(Color(0.34, 0.22, 0.12), 0.68)

	var ring := TorusMesh.new()
	ring.inner_radius = 0.36
	ring.outer_radius = 0.42
	ring.rings = 4
	ring.ring_segments = 24
	_selection_ring = _mesh(ring, _material(Color(1.0, 0.81, 0.25), 0.35), Vector3(0, 0.035, 0))
	_selection_ring.visible = false
	_spawn_position = position

func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	return material

func _mesh(mesh: Mesh, material: Material, at: Vector3) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = at
	add_child(instance)
	return instance

func set_selected(value: bool) -> void:
	selected = value
	if is_instance_valid(_selection_ring):
		_selection_ring.visible = selected and not dead

func move_to(destination: Vector3) -> void:
	if dead:
		return
	manual_goal = Vector3(clampf(destination.x, -20.0, 20.0), 0.0, clampf(destination.z, -20.0, 20.0))
	manual_goal_active = true

func set_order(new_order: String) -> void:
	if new_order in ["attack", "defend", "flank"]:
		order = new_order
		manual_goal_active = false

func tick(delta: float, enemies: Array) -> void:
	if dead:
		return
	fire_cooldown = maxf(0.0, fire_cooldown - delta)
	_walk_clock += delta

	var target: Node3D
	var closest := INF
	for enemy in enemies:
		if not is_instance_valid(enemy) or enemy.dead:
			continue
		var distance := global_position.distance_to(enemy.global_position)
		if distance < closest:
			closest = distance
			target = enemy

	var move_goal := Vector3.ZERO
	var wants_move := false
	if manual_goal_active:
		move_goal = manual_goal
		wants_move = true
		if Vector2(global_position.x - move_goal.x, global_position.z - move_goal.z).length() < 0.55:
			manual_goal_active = false
	elif is_instance_valid(target) and order != "defend":
		var offset := global_position - target.global_position
		offset.y = 0.0
		if offset.length() < 0.01:
			offset = Vector3.FORWARD
		offset = offset.normalized()
		if order == "flank":
			var side := Vector3(-offset.z, 0.0, offset.x)
			var flank_distance := 8.0 if weapon == "rifle" else 4.0
			var flank_width := 6.0 if weapon == "rifle" else 3.0
			move_goal = target.global_position + offset * flank_distance + side * flank_width * (1.0 if team == "blue" else -1.0)
		elif weapon == "rifle":
			move_goal = target.global_position + offset * 9.0
		else:
			move_goal = target.global_position + offset * 4.3
		var range := RIFLE_RANGE if weapon == "rifle" else SHOTGUN_RANGE
		wants_move = closest > range * 0.78

	if wants_move:
		var direction := move_goal - global_position
		direction.y = 0.0
		if direction.length() > 0.01:
			var desired := direction.normalized()
			var separation := _separation_vector(enemies)
			if separation.length() > 0.01:
				desired = (desired + separation * 0.65).normalized()
			global_position += desired * MOVE_SPEED * delta
			global_position.x = clampf(global_position.x, -20.0, 20.0)
			global_position.z = clampf(global_position.z, -20.0, 20.0)
			rotation.y = atan2(-desired.x, -desired.z)
			_body_mesh.position.y = 0.99 + sin(_walk_clock * 9.0) * 0.025
	else:
		_body_mesh.position.y = move_toward(_body_mesh.position.y, 0.99, delta * 0.25)

	if is_instance_valid(target):
		var aim: Vector3 = target.global_position - global_position
		aim.y = 0.0
		if aim.length() > 0.01:
			rotation.y = atan2(-aim.x, -aim.z)
		var range_to_target := global_position.distance_to(target.global_position)
		var max_range := RIFLE_RANGE if weapon == "rifle" else SHOTGUN_RANGE
		if range_to_target <= max_range and fire_cooldown <= 0.0 and _sim.has_clear_shot(self, target):
			if _sim.fire_unit(self, target):
				fire_cooldown = 0.38 if weapon == "rifle" else 0.86

func _separation_vector(enemies: Array) -> Vector3:
	var away := Vector3.ZERO
	for other in _sim.units:
		if other == self or other.dead:
			continue
		var offset: Vector3 = global_position - other.global_position
		offset.y = 0.0
		var distance: float = offset.length()
		if distance > 0.01 and distance < 0.9:
			away += offset.normalized() * (0.9 - distance)
	return away.normalized() if away.length() > 0.01 else Vector3.ZERO

func take_damage(amount: float) -> void:
	if dead:
		return
	health -= amount
	if health <= 0.0:
		dead = true
		manual_goal_active = false
		set_selected(false)
		position.y = 0.26
		rotation.z = PI * 0.5
		_body_mesh.material_override = _material(Color(0.26, 0.27, 0.29), 0.9)
		_head_mesh.material_override = _material(Color(0.39, 0.36, 0.33), 0.9)
		eliminated.emit(self)
