extends Node
## Deterministic gore / fall sequence for render checks.
## Run: godot --path . --audio-driver Dummy --resolution 1280x720 \
##          --write-movie /tmp/gb/frame.png --fixed-fps 30 -- --showcase

var main: Node
var frame := 0
var target: Node3D
var dir := Vector3(0, 0, -1)

func _ready() -> void:
	main = get_parent()
	target = main._spawn_person_at(Vector3(0.0, 0.0, 4.6))

func _hit(part: String, dmg: float) -> void:
	if not is_instance_valid(target):
		return
	var pos: Vector3 = target.parts[part].global_position
	pos += Vector3(randf_range(-0.03, 0.03), randf_range(-0.03, 0.03), 0.06)
	target.take_hit(part, pos, dir, dmg)

func _process(_delta: float) -> void:
	frame += 1
	match frame:
		4:
			_hit("upperarm_l", 12.0)   # light stagger
		26:
			_hit("forearm_l", 46.0)    # sever forearm
		50:
			_hit("thigh_l", 30.0)      # knee buckle -> knockdown ragdoll
		120:
			_hit("torso", 30.0)        # shot while getting up / down
		160:
			_hit("head", 30.0)         # lethal -> launched collapse
		215:
			get_tree().quit(0)
