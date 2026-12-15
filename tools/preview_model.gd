extends SceneTree
## Dev helper: renders one frame of an imported model for visual inspection.
## Usage: godot --path . --audio-driver Dummy --resolution 900x900 --write-movie /tmp/gb/prev.png --fixed-fps 30 -s tools/preview_model.gd -- [front|side|back] [yaw_deg]

var _frames := 0
var _out := "/tmp/gb/prev00000000.png"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var yaw := 0.0
	if args.size() > 0:
		match args[0]:
			"side": yaw = 90.0
			"back": yaw = 180.0
			"q": yaw = 35.0
	if args.size() > 1:
		yaw = float(args[1])
	var world := Node3D.new()
	root.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.2, 0.22, 0.25)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.7)
	e.ambient_light_energy = 0.6
	env.environment = e
	world.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 30, 0)
	sun.light_energy = 1.2
	world.add_child(sun)
	var ps: PackedScene = load("res://assets/rthro/T-Pose.fbx")
	var inst := ps.instantiate()
	var pivot := Node3D.new()
	pivot.rotation_degrees.y = yaw
	pivot.scale = Vector3.ONE * 29.07
	world.add_child(pivot)
	pivot.add_child(inst)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(6, 6)
	floor_mi.mesh = pm
	world.add_child(floor_mi)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 1.05, 3.4)
	cam.fov = 35.0
	world.add_child(cam)
	cam.look_at(Vector3(0, 0.92, 0))
	cam.current = true

func _process(_delta: float) -> bool:
	_frames += 1
	return _frames > 4
