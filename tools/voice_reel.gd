extends Node3D
## Render clip: one body taking hits, so its voice can be heard.
##
##   godot --path . --audio-driver Dummy --rendering-driver opengl3 \
##     --resolution 960x540 --write-movie /tmp/voice/f.png --fixed-fps 30 \
##     -- --clip
##
## The movie writer records the audio next to the frames, so this doubles as
## an audible check of the procedural voice. The numerical checks live in
## voice_check.gd.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const HIT_GAP := 0.75
const DMG := 7.0
const END_T := 7.0

var body
var t := 0.0
var _hit_t := 0.0
var _hits := 0

func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45.0, -35.0, 0.0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)

	var floor_body := StaticBody3D.new()
	add_child(floor_body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(60, 0.5, 60)
	col.shape = bs
	col.position.y = -0.25
	floor_body.add_child(col)

	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(60, 0.5, 60)
	mesh.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.42, 0.4)
	mat.roughness = 0.9
	mesh.material_override = mat
	mesh.position.y = -0.25
	add_child(mesh)

	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(1.1, 1.75, 3.0)
	cam.fov = 40.0
	cam.look_at(Vector3(0.0, 1.15, 0.0))

	body = PERSON.new()
	add_child(body)
	body.ai_enabled = false
	body.rotation.y = PI          # face the camera

func _physics_process(delta: float) -> void:
	t += delta
	_hit_t += delta
	if body != null and is_instance_valid(body) and not body.dead:
		if _hits == 0 or _hit_t > HIT_GAP:
			_hit_t = 0.0
			_hits += 1
			_hit()
	if t > END_T:
		get_tree().quit()

func _hit() -> void:
	var parts := ["torso", "forearm_l", "thigh_r", "torso", "upperarm_l", "torso"]
	var pname: String = parts[(_hits - 1) % parts.size()]
	if not body.parts.has(pname):
		return
	var rb: RigidBody3D = body.parts[pname]
	var dir := Vector3(0.0, 0.0, 1.0)
	body._hurt(pname, rb.global_position, dir, DMG)
