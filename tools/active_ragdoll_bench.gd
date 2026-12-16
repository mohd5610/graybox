extends Node
## Usage: godot --headless --path . res://tools/active_ragdoll_bench.tscn
## Smoke benchmark: measures balance and horizontal movement, not visual quality.
const PERSON = preload("res://scripts/person.gd")
const CONTROLLER = preload("res://scripts/active_ragdoll.gd")

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene := Node3D.new()
	add_child(scene)
	var floor_body := StaticBody3D.new()
	scene.add_child(floor_body)
	var floor_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.4, 30.0)
	floor_shape.shape = box
	floor_shape.position.y = -0.2
	floor_body.add_child(floor_shape)
	var person := PERSON.new()
	person.position = Vector3(0, 0.0, 0)
	scene.add_child(person)
	var controller := CONTROLLER.new()
	controller.enabled = true
	person.add_child(controller)
	await get_tree().physics_frame
	var max_tilt := 0.0
	var sum_speed := 0.0
	var frames := 0
	for i in 360:
		if i < 120:
			controller.set_move(Vector3(0, 0, -1))
		elif i < 240:
			controller.set_move(Vector3(0, 0, -1), true)
		else:
			controller.set_move(Vector3.ZERO)
		await get_tree().physics_frame
		var m := controller.metrics()
		max_tilt = maxf(max_tilt, float(m.tilt_deg))
		sum_speed += float(m.speed)
		frames += 1
		if person.dead:
			break
	print("ACTIVE_RAGDOLL_BENCH frames=%d max_tilt_deg=%.2f mean_speed=%.2f final_mode=%s" % [frames, max_tilt, sum_speed / maxf(frames, 1), controller.mode])
	get_tree().quit(0)
