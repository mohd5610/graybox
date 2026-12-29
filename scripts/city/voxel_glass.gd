extends StaticBody3D
## Breakable window pane. Built as a simple static box on the world layer, so
## bullets and bodies treat it like a wall until it shatters into cube shards.
## The player script detects the "glass_pane" meta, calls shatter() and lets
## the bullet keep flying to whatever is behind the pane.

var pane_size := Vector3(1.4, 2.0, 0.06)
var broken := false
var _shape: CollisionShape3D
var _visual: MeshInstance3D

func setup(size: Vector3, tint := Color(0.55, 0.8, 0.95, 0.22)) -> void:
	pane_size = size
	collision_layer = 1
	collision_mask = 0
	set_meta("glass_pane", true)
	add_to_group("voxel_glass")

	_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	_shape.shape = box
	add_child(_shape)

	_visual = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	_visual.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.08
	m.metallic = 0.15
	m.metallic_specular = 0.9
	m.emission_enabled = true
	m.emission = Color(0.35, 0.6, 0.9)
	m.emission_energy_multiplier = 0.25
	m.rim_enabled = true
	m.rim = 0.4
	_visual.material_override = m
	_visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_visual)

## Shatter outward. `dir` is the bullet travel direction (or blast push for an
## explosion). Spawns shard particles in the parent's space and frees the pane.
func shatter(_hit_pos: Vector3, dir: Vector3, explosive := false) -> void:
	if broken:
		return
	broken = true
	remove_from_group("voxel_glass")
	collision_layer = 0
	collision_mask = 0
	if _shape != null:
		_shape.set_deferred("disabled", true)
	if _visual != null:
		_visual.visible = false
	_spawn_shards(dir, explosive)
	var parent := get_parent()
	if parent != null and is_instance_valid(parent):
		FX.play_at(parent, "glass", global_position, 0.0 if explosive else -2.0, randf_range(0.9, 1.12) if explosive else randf_range(0.96, 1.08), 34.0)
	queue_free()

func _spawn_shards(dir: Vector3, explosive: bool) -> void:
	var parent := get_parent()
	if parent == null or not parent.is_inside_tree():
		return

	var shard_mat := StandardMaterial3D.new()
	shard_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shard_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shard_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.85)
	shard_mat.vertex_color_use_as_albedo = true
	shard_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var shard_mesh := BoxMesh.new()
	shard_mesh.size = Vector3(0.11, 0.11, 0.02)
	shard_mesh.material = shard_mat

	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = 48 if explosive else 30
	p.lifetime = 1.8
	p.explosiveness = 0.95
	p.randomness = 0.42
	p.lifetime_randomness = 0.45
	p.local_coords = false
	p.mesh = shard_mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.color = Color(0.72, 0.9, 1.0, 0.86)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(pane_size.x * 0.46, pane_size.y * 0.46, pane_size.z * 0.5 + 0.01)
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.damping_min = 0.4
	p.damping_max = 1.4
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.5
	p.angular_velocity_min = -420.0
	p.angular_velocity_max = 420.0
	p.angle_min = 0.0
	p.angle_max = 360.0

	if explosive:
		p.direction = Vector3.UP
		p.spread = 180.0
		p.initial_velocity_min = 2.5
		p.initial_velocity_max = 8.5
	else:
		var d := dir
		if d.length() < 0.01:
			d = Vector3.FORWARD
		var local_dir: Vector3 = global_transform.basis.inverse() * d.normalized()
		p.direction = local_dir.normalized()
		p.spread = 48.0
		p.initial_velocity_min = 1.6
		p.initial_velocity_max = 5.5

	parent.add_child(p)
	p.global_transform = Transform3D(global_transform.basis, global_position)
	p.emitting = true
	# pause-aware: shattered shards freeze in the air with everything else on
	# sandbox pause instead of disappearing behind the pause menu
	get_tree().create_timer(p.lifetime + 0.8, false).timeout.connect(p.queue_free)
