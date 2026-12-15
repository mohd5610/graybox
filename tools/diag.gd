extends Node
## Ragdoll diagnostics. Run with: godot --headless --path . --fixed-fps 60 -- --diag

var main: Node

func _ready() -> void:
	main = get_parent()
	call_deferred("_run")

func _run() -> void:
	await get_tree().physics_frame
	main.clear_people()
	await get_tree().physics_frame
	for mode in ["plain", "head", "torso", "thigh"]:
		var p: Node3D = main._spawn_person_at(Vector3(0, 0, 0))
		await get_tree().physics_frame
		match mode:
			"plain":
				p._collapse(Vector3(0, 0, -1))
			"head":
				p.take_hit("head", p.parts["head"].global_position, Vector3(0, 0, -1), 30.0)
			"torso":
				p.take_hit("torso", p.parts["torso"].global_position, Vector3(0, 0, -1), 200.0)
			"thigh":
				p.take_hit("thigh_l", p.parts["thigh_l"].global_position, Vector3(0, 0, -1), 100.0)
		var max_y := -99.0
		var max_spd := 0.0
		var max_part := ""
		for i in 180:
			await get_tree().physics_frame
			for n in p.parts:
				var b: RigidBody3D = p.parts[n]
				max_y = maxf(max_y, b.global_position.y)
				var sp := b.linear_velocity.length()
				if sp > max_spd:
					max_spd = sp
					max_part = n
		var s := ""
		for n in ["pelvis", "torso", "head", "thigh_l", "shin_l", "foot_l", "upperarm_l"]:
			var b: RigidBody3D = p.parts[n]
			s += "%s=(%.2f,%.2f,%.2f) " % [n, b.global_position.x, b.global_position.y, b.global_position.z]
		print("%-8s max_y=%.2f max_speed=%.1f (%s) | %s" % [mode, max_y, max_spd, max_part, s])
		p.queue_free()
		await get_tree().physics_frame
	get_tree().quit(0)
