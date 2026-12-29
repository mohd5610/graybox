extends Node3D
## Dev-only motion lab: renders one scripted hit scenario per run for visual review.
## Run (needs a display; xvfb-run works):
##   godot --path . --rendering-driver opengl3 --audio-driver Dummy --resolution 640x360 \
##     --write-movie /tmp/lab/<name>.avi --fixed-fps 30 res://tools/motion_lab.tscn -- <scenario> [yaw_deg]
## Scenarios are listed in SCENARIOS below. Shots come from the camera side (-Z of the dummy faces camera).

const PERSON = preload("res://scripts/dummy/dummy.gd")

const SCENARIOS := {
	# name: [[frame, part, damage, from_dir("front"|"back"|"left"|"right")], ...], total_frames
	"arm_light": [[[10, "upperarm_l", 12.0, "front"]], 75],
	"arm_heavy": [[[10, "forearm_r", 30.0, "front"]], 120],
	"torso_one": [[[10, "torso", 30.0, "front"]], 90],
	"torso_burst": [[[10, "torso", 30.0, "front"], [16, "torso", 30.0, "front"], [22, "torso", 30.0, "front"]], 260],
	"leg_one": [[[10, "thigh_l", 30.0, "front"]], 150],
	"leg_two": [[[10, "thigh_l", 30.0, "front"], [18, "shin_l", 30.0, "front"]], 300],
	"head_kill": [[[10, "head", 30.0, "front"]], 120],
	"torso_kill": [[[10, "torso", 30.0, "front"], [14, "torso", 30.0, "front"], [18, "torso", 30.0, "front"], [22, "torso", 30.0, "front"], [26, "torso", 30.0, "front"], [30, "torso", 30.0, "front"]], 150],
	"back_shot": [[[10, "torso", 30.0, "back"], [17, "torso", 30.0, "back"], [24, "torso", 30.0, "back"]], 260],
	"side_shot": [[[10, "torso", 30.0, "left"], [17, "pelvis", 30.0, "left"]], 260],
	"pelvis": [[[10, "pelvis", 30.0, "front"], [18, "pelvis", 30.0, "front"]], 280],
	"head_graze": [[[10, "head", 12.0, "front"]], 80],
	"leg_back": [[[10, "thigh_r", 30.0, "back"], [18, "shin_r", 30.0, "back"]], 720],
	# commands: [frame, "@walk"/"@run", speed, heading_deg], [frame, "@stop", 0, ""],
	#           [frame, "@push", m/s, dir]
	"walk": [[[20, "@walk", 1.35, "0"], [140, "@walk", 1.35, "70"], [230, "@run", 3.0, "70"], [330, "@walk", 1.35, "160"], [400, "@stop", 0.0, ""]], 480],
	"stumble": [[[20, "@push", 0.55, "back"], [110, "@push", 0.85, "front"], [210, "@push", 0.8, "left"], [320, "@push", 1.3, "back"]], 470],
	"knock_twice": [[[10, "thigh_l", 30.0, "front"], [18, "shin_l", 30.0, "front"], [560, "thigh_r", 30.0, "back"], [568, "shin_r", 30.0, "back"]], 1100],
}

var person: Node3D
var cam: Camera3D
var frame := 0
var plan: Array = []
var total := 120
var yaw := 60.0
var total_override := 0
var cam_target := Vector3(0, 0.85, 0.3)
var cam_off := Vector3.ZERO

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var sc: String = args[0] if args.size() > 0 else "torso_one"
	if args.size() > 1:
		yaw = float(args[1])
	if args.size() > 2:
		total_override = int(args[2])
	plan = SCENARIOS[sc][0]
	total = SCENARIOS[sc][1] if total_override <= 0 else total_override
	_build_world()
	person = PERSON.new()
	add_child(person)
	person.position = Vector3.ZERO

func _build_world() -> void:
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.18, 0.22)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.68, 0.74)
	e.ambient_light_energy = 0.6
	we.environment = e
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	add_child(sun)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	add_child(body)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(20, 0.5, 20)
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.32, 0.34, 0.37)
	mi.material_override = m
	mi.position.y = -0.25
	body.add_child(mi)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = bm.size
	col.shape = bs
	col.position.y = -0.25
	body.add_child(col)
	# 1 m grid marks so drift / sliding is visible
	for i in range(-4, 5):
		for k in [0, 1]:
			var line := MeshInstance3D.new()
			var lm := BoxMesh.new()
			lm.size = Vector3(0.015, 0.002, 8.0) if k == 0 else Vector3(8.0, 0.002, 0.015)
			line.mesh = lm
			var lmat := StandardMaterial3D.new()
			lmat.albedo_color = Color(0.45, 0.47, 0.5)
			line.material_override = lmat
			line.position = Vector3(i, 0.001, 0) if k == 0 else Vector3(0, 0.001, i)
			add_child(line)
	cam = Camera3D.new()
	cam.fov = 40.0
	add_child(cam)
	var a := deg_to_rad(yaw)
	cam_off = Vector3(sin(a) * 4.6, 0.6, -cos(a) * 4.6)
	cam.position = cam_target + cam_off
	cam.look_at(cam_target)
	cam.current = true

func _dir(name: String) -> Vector3:
	match name:
		"back": return Vector3(0, 0, -1)    # shot from behind travels toward -Z (dummy faces -Z)
		"left": return Vector3(-1, 0, 0)
		"right": return Vector3(1, 0, 0)
	return Vector3(0, 0, 1)                   # from the front, bullet travels +Z

func _physics_process(_d: float) -> void:
	frame += 1
	# follow the body on the floor plane (smoothed) so falls stay in frame
	if is_instance_valid(person) and person.parts.has("torso"):
		var tp: Vector3 = person.parts["torso"].global_position
		var want := Vector3(tp.x, 0.85, tp.z + 0.3)
		cam_target = cam_target.lerp(want, 0.04)
		cam.position = cam_target + cam_off
		cam.look_at(cam_target)
	for s in plan:
		if int(s[0]) == frame and is_instance_valid(person) and String(s[1]).begins_with("@"):
			_command(s)
			continue
		if int(s[0]) == frame and is_instance_valid(person) and person.parts.has(s[1]):
			var d := _dir(s[3])
			var p: Vector3 = person.parts[s[1]].global_position - d * 0.1
			person.take_hit(s[1], p, d, float(s[2]))
	if OS.has_environment("LAB_TRACE") and frame % 4 == 0 and is_instance_valid(person) and person.loco:
		var lo = person.loco
		print("T f=%d drop=%.3f spd=%.2f gait=%s swing l=%s r=%s def=%.3f stab=%.2f shift=%s st=%s sstep=%d fd=%.2f" % [frame, lo._drop, lo.speed(), lo.gait, lo.feet.l.swing, lo.feet.r.swing, lo.deficit, lo._stable_t, lo._shift_to, person.state, lo.stumble_steps, (lo.feet.l.p as Vector3).distance_to(lo.feet.r.p)])
	if frame >= total:
		get_tree().quit(0)

func _command(s: Array) -> void:
	var lo = person.loco
	match String(s[1]):
		"@walk", "@run":
			var h := deg_to_rad(float(s[3]))
			lo.v_des = Vector3(-sin(h), 0, -cos(h)) * float(s[2])
			lo.yaw_des = h
			lo.run = 1.0 if s[1] == "@run" else 0.0
		"@stop":
			lo.v_des = Vector3.ZERO
			lo.run = 0.0
		"@push":
			lo.push(_dir(s[3]) * float(s[2]))
