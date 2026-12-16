extends Node3D
## Dev helper: renders one contact sheet per designed reaction.
## Run: godot --path . --audio-driver Dummy --resolution 360x360 --fixed-fps 60 res://tools/reaction_visual_check.tscn -- [out_dir] [id_prefix]

const PERSON = preload("res://scripts/person.gd")
const Reactions = preload("res://scripts/dummy_reactions.gd")

var out_dir := "/tmp/reaction_visual"
var only_prefix := ""
var person: Node3D
var cam: Camera3D
var sheet: Image
var tile := 360
var angles: Array = [0.0, 55.0, 95.0, 145.0]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		only_prefix = args[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_build_world()
	await _run_all()
	get_tree().quit(0)

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.18, 0.22)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.68, 0.74)
	e.ambient_light_energy = 0.7
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 35, 0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(8, 8)
	floor_mi.mesh = pm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.30, 0.33, 0.36)
	floor_mi.material_override = fmat
	floor_mi.position.y = 0.0
	add_child(floor_mi)
	cam = Camera3D.new()
	cam.fov = 34.0
	add_child(cam)
	cam.current = true

func _set_view(yaw_deg: float) -> void:
	var target := Vector3(0, 1.02, 0)
	var a := deg_to_rad(yaw_deg)
	cam.position = target + Vector3(sin(a) * 3.0, 0.35, -cos(a) * 3.0)
	cam.look_at(target)

func _make_person() -> void:
	if person != null and is_instance_valid(person):
		person.queue_free()
		await get_tree().physics_frame
	person = PERSON.new()
	add_child(person)
	await get_tree().physics_frame
	await get_tree().physics_frame

func _capture_tile(col: int, row: int) -> void:
	_set_view(float(angles[col]))
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	var w: int = img.get_width()
	var h: int = img.get_height()
	var s: int = mini(w, h)
	img = img.get_region(Rect2i((w - s) / 2, (h - s) / 2, s, s))
	img.resize(tile, tile, Image.INTERPOLATE_BILINEAR)
	sheet.blit_rect(img, Rect2i(0, 0, tile, tile), Vector2i(col * tile, row * tile))

func _run_all() -> void:
	for id in Reactions.designed_ids():
		if only_prefix != "" and not str(id).begins_with(only_prefix):
			continue
		var plan: Dictionary = Reactions.build_designed(str(id))
		var dur: float = float(plan.get("duration", 0.9))
		var fracs: Array = [0.20, 0.48, 0.82]
		sheet = Image.create(tile * angles.size(), tile * fracs.size(), false, Image.FORMAT_RGB8)
		sheet.fill(Color(0.1, 0.1, 0.1))
		for row in fracs.size():
			await _make_person()
			person.play_reaction(str(id))
			var elapsed := 0.0
			var target_t: float = dur * float(fracs[row])
			while elapsed < target_t:
				await get_tree().physics_frame
				elapsed += 1.0 / 60.0
			get_tree().paused = true
			for col in angles.size():
				await _capture_tile(col, row)
			get_tree().paused = false
		var slug: String = str(id).replace(":", "_")
		var path := "%s/%s.png" % [out_dir, slug]
		sheet.save_png(path)
		print("VISUAL saved ", path)
	if person != null and is_instance_valid(person):
		person.queue_free()
