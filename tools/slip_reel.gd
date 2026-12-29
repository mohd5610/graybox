extends Node3D
## Render clip: a body walking onto a pool of fresh blood and losing its feet.
##
##   godot --path . --audio-driver Dummy --rendering-driver opengl3 \
##     --resolution 960x540 --write-movie /tmp/slip/f.png --fixed-fps 30 \
##     -- --clip
##
## Purely for watching the behaviour; the assertions live in slip_bench.gd.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const WALK_SPEED := 2.4
const POOL_AT := Vector3(0.0, 0.02, 0.0)
const POOL_R := 1.0
const STOP_T := 1.9          # stop walking so it stays in frame
const END_T := 9.0

var body
var pool_h := -1
var t := 0.0
var _started := false

func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 1.0
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -38.0, 0.0)
	sun.light_energy = 1.15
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
	cam.position = Vector3(1.9, 1.9, 4.0)
	cam.fov = 50.0
	cam.look_at(Vector3(0.1, 0.7, 0.0))

	body = PERSON.new()
	add_child(body)
	body.position = Vector3(-2.0, 0.0, 0.0)
	body.ai_enabled = false
	body.rotation.y = -PI * 0.5

func _physics_process(delta: float) -> void:
	t += delta
	if not _started:
		_started = true
		_bleed_pool()
	if body == null or not is_instance_valid(body):
		return
	if t < STOP_T:
		body.loco.v_des = Vector3(WALK_SPEED, 0.0, 0.0)
	else:
		body.loco.v_des = Vector3.ZERO
	if int(t * 30.0) % 30 == 0 and t < END_T:
		print("REEL t=%.1f slips=%d state=%s pos=%s" % [t, body.loco.slips, body.state, str(body.global_position)])
	if t > END_T:
		get_tree().quit()

## Fresh blood on the floor, growing for the first couple of seconds.
func _bleed_pool() -> void:
	var g = body.gfx.gore
	if g == null:
		return
	pool_h = g.start_pool(POOL_AT, Vector3.UP, 0.45)
	if pool_h < 0:
		return
	g.grow_pool(pool_h, POOL_R * 2.0, 1.6)
	var idx: int = int(g._pool_handles[pool_h].idx)
	g._pools.append({"idx": idx, "pos": POOL_AT, "r": POOL_R, "vol": 1.0})
	g._splat_birth[idx] = g._time
