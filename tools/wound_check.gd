extends Node
## Close-up render check for the bullet holes punched into the skin.
## Paints holes straight onto the parts so the body does not fall over first,
## which keeps the camera framing stable.
## Run: xvfb-run godot --path . --audio-driver Dummy --resolution 960x540 \
##        --write-movie /tmp/wound/f.png --fixed-fps 30 -- --woundcheck

var main: Node
var frame := 0
var target: Node3D

func _ready() -> void:
	main = get_parent()
	main.clear_people()
	# stand the body about arm's length in front of the player camera
	var cam: Camera3D = main.player.camera
	var fwd := -cam.global_transform.basis.z
	var flat := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var spot: Vector3 = cam.global_position + flat * 1.15
	spot.y = 0.0
	target = main._spawn_person_at(spot)
	for n in main.player.find_children("*", "", true, false):
		if "base_fov" in n:
			n.base_fov = 46.0
	main.player.camera.fov = 46.0

## Cast at the body the way a weapon does, so the hole lands exactly on the
## surface point and normal a real hit would produce.
func _shoot_at(aim: Vector3, dmg: float) -> void:
	var cam: Camera3D = main.player.camera
	var from: Vector3 = cam.global_position
	var q := PhysicsRayQueryParameters3D.create(from, aim)
	q.collide_with_areas = false
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		print("WOUND_CHECK ray miss at %s" % aim)
		return
	target._add_wound(hit.collider, hit.position, -hit.normal, dmg)

func _process(_d: float) -> void:
	frame += 1
	match frame:
		6:
			_shoot_at(target.parts["torso"].global_position + Vector3(-0.05, 0.16, 0.0), 16.0)
		10:
			_shoot_at(target.parts["torso"].global_position + Vector3(0.02, 0.10, 0.0), 55.0)
		14:
			_shoot_at(target.parts["torso"].global_position + Vector3(-0.02, 0.02, 0.0), 34.0)
		18:
			_shoot_at(target.parts["torso"].global_position + Vector3(0.07, -0.06, 0.0), 22.0)
		22:
			_shoot_at(target.parts["head"].global_position + Vector3(0.02, 0.03, 0.0), 30.0)
		26:
			_shoot_at(target.parts["thigh_r"].global_position + Vector3(0.0, 0.05, 0.0), 70.0)
		26:
			pass
		40:
			# walk round behind the body so the exit wounds are on camera
			var cam0: Camera3D = main.player.camera
			var f: Vector3 = -cam0.global_transform.basis.z
			var flat0 := Vector3(f.x, 0.0, f.z).normalized()
			var body: Vector3 = target.parts["torso"].global_position
			var back: Vector3 = body - flat0 * 1.25
			main.player.global_position = Vector3(back.x, 0.0, back.z)
			main.player.rotation.y = atan2(-flat0.x, -flat0.z)
			cam0.rotation = Vector3(-0.14, 0.0, 0.0)
		100:
			print("WOUND_CHECK frames=%d wounds=%d torso_y=%.2f" % [frame, target._wounds.size(), target.parts["torso"].global_position.y])
			get_tree().quit(0)
