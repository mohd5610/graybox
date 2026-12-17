extends Node3D
## GRAYBOX: builds the big gray arena, the player, the HUD and spawns people.

const PersonScript := preload("res://scripts/person.gd")
const PlayerScript := preload("res://scripts/player.gd")
const HudScript := preload("res://scripts/hud.gd")

const ARENA := 22.0
const WALL_H := 10.0

var player: CharacterBody3D
var hud: Control
var people: Array = []
var spawned_total := 0
var downed := 0
var _mats: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var ai_on := true               # people wander and flee (T toggles)

func _ready() -> void:
	_rng.randomize()
	_build_environment()
	_build_arena()
	_spawn_player()
	_build_hud()
	var args := OS.get_cmdline_user_args()
	if args.has("--smoke") or args.has("--diag") or args.has("--showcase") or args.has("--reel") or args.has("--woundcheck"):
		ai_on = false

	for p in [Vector2(-5.5, 0.5), Vector2(-2.8, -1.5), Vector2(0.0, -0.5), Vector2(2.8, -1.5), Vector2(4.2, 2.8)]:
		_spawn_person_at(Vector3(p.x, 0.0, p.y))

	if OS.get_cmdline_user_args().has("--smoke"):
		var smoke: Node = load("res://tools/smoke_test.gd").new()
		add_child(smoke)
	elif OS.get_cmdline_user_args().has("--diag"):
		var diag: Node = load("res://tools/diag.gd").new()
		add_child(diag)
	elif OS.get_cmdline_user_args().has("--showcase"):
		var show: Node = load("res://tools/showcase.gd").new()
		add_child(show)
	elif OS.get_cmdline_user_args().has("--woundcheck"):
		var wc: Node = load("res://tools/wound_check.gd").new()
		add_child(wc)
	elif OS.get_cmdline_user_args().has("--reel"):
		var reel: Node = load("res://tools/reel.gd").new()
		hud.recording = true
		add_child(reel)

# ---------------------------------------------------------------- world

func _gray(v: float) -> StandardMaterial3D:
	var key := snappedf(v, 0.01)
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(v, v, v * 1.04)
		m.roughness = 0.92
		m.metallic_specular = 0.2
		_mats[key] = m
	return _mats[key]

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.055, 0.06, 0.07)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.56, 0.59, 0.66)
	env.ambient_light_energy = 0.38
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.16, 0.17, 0.2)
	env.fog_density = 0.004
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 32, 0)
	sun.light_energy = 1.0
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 70.0
	add_child(sun)

func _add_box(parent: Node3D, center: Vector3, size: Vector3, gray: float) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _gray(gray)
	mi.position = center
	parent.add_child(mi)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	col.position = center
	parent.add_child(col)

func _build_arena() -> void:
	var defs: Array = []

	defs.append([Vector3(0, -0.25, 0), Vector3(ARENA * 2.0, 0.5, ARENA * 2.0), 0.42])
	# walls
	defs.append([Vector3(ARENA + 0.5, WALL_H * 0.5, 0), Vector3(1.0, WALL_H, ARENA * 2.0 + 2.0), 0.3])
	defs.append([Vector3(-ARENA - 0.5, WALL_H * 0.5, 0), Vector3(1.0, WALL_H, ARENA * 2.0 + 2.0), 0.3])
	defs.append([Vector3(0, WALL_H * 0.5, -ARENA - 0.5), Vector3(ARENA * 2.0 + 2.0, WALL_H, 1.0), 0.32])
	defs.append([Vector3(0, WALL_H * 0.5, ARENA + 0.5), Vector3(ARENA * 2.0 + 2.0, WALL_H, 1.0), 0.32])
	# cover / props
	defs.append([Vector3(-5.0, 0.6, -1.0), Vector3(1.2, 1.2, 1.2), 0.5])
	defs.append([Vector3(-4.2, 0.45, -2.3), Vector3(0.9, 0.9, 0.9), 0.46])
	defs.append([Vector3(6.0, 0.9, 1.5), Vector3(1.8, 1.8, 1.8), 0.5])
	defs.append([Vector3(7.4, 0.5, 3.0), Vector3(1.0, 1.0, 1.0), 0.44])
	defs.append([Vector3(0.0, 0.55, -9.0), Vector3(8.0, 1.1, 0.6), 0.36])
	defs.append([Vector3(-12.0, 1.5, -6.0), Vector3(1.2, 3.0, 1.2), 0.38])
	defs.append([Vector3(12.0, 1.5, -6.0), Vector3(1.2, 3.0, 1.2), 0.38])
	defs.append([Vector3(-12.0, 1.5, 8.0), Vector3(1.2, 3.0, 1.2), 0.38])
	defs.append([Vector3(12.0, 1.5, 8.0), Vector3(1.2, 3.0, 1.2), 0.38])
	defs.append([Vector3(-16.0, 0.4, 2.0), Vector3(3.0, 0.8, 6.0), 0.35])
	defs.append([Vector3(16.0, 0.4, 2.0), Vector3(3.0, 0.8, 6.0), 0.35])
	defs.append([Vector3(-8.0, 0.5, 14.0), Vector3(2.5, 1.0, 1.0), 0.4])
	defs.append([Vector3(8.5, 0.5, 14.0), Vector3(2.5, 1.0, 1.0), 0.4])

	var body := StaticBody3D.new()
	body.name = "Arena"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	for d in defs:
		_add_box(body, d[0], d[1], d[2] * 0.62)

# ---------------------------------------------------------------- player / hud

func _spawn_player() -> void:
	player = PlayerScript.new()
	add_child(player)
	player.position = Vector3(0, 0.05, 9.0)
	player.hit_person.connect(_on_hit_person)
	FX.slam.connect(_on_body_slam)

func _on_body_slam(pos: Vector3, strength: float) -> void:
	if player == null:
		return
	var dist: float = player.global_position.distance_to(pos)
	var fall := clampf(1.0 - dist / 16.0, 0.0, 1.0)
	if fall > 0.02:
		player.add_shake(strength * fall * 0.9)

func _on_hit_person() -> void:
	if hud:
		hud.flash_hit()

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	add_child(layer)
	hud = HudScript.new()
	layer.add_child(hud)

func _process(_delta: float) -> void:
	if hud == null or player == null:
		return
	hud.ammo = player.ammo
	hud.mag_size = player.mag_size
	hud.weapon = player.WEAPONS[player.weapon]
	hud.ai_on = ai_on
	hud.reloading = player.reloading
	hud.reload_frac = player.reload_t / (player.RELOAD_TIME if player.weapon == 0 else player.SG_RELOAD) if player.reloading else 0.0
	hud.alive = spawned_total - downed
	hud.down = downed
	hud.spread = player.spread
	hud.flying = player.flying
	hud.fly_speed = player.fly_speed
	hud.weapon_idx = player.weapon
	hud.gore_level = Gore.level
	var cov := 0
	for p in people:
		if is_instance_valid(p) and not p.dead and p.ai != null and p.ai.mode in ["cover", "hide", "peek"]:
			cov += 1
	hud.in_cover = cov

# ---------------------------------------------------------------- people

func _spawn_person_at(pos: Vector3) -> Node3D:
	if player == null:
		return null
	var person: Node3D = PersonScript.new()
	# everyone is a little different: height, build, temperament
	person.configure(_rng.randi())
	person.ai_enabled = ai_on
	add_child(person)
	person.position = pos
	var d: Vector3 = player.global_position - pos
	person.rotation.y = atan2(-d.x, -d.z)
	person.died.connect(_on_person_died)
	person.gore_event.connect(_on_gore_event)
	people.append(person)
	spawned_total += 1
	return person

func _on_person_died(person) -> void:
	downed += 1
	if hud:
		hud.flash_kill()
		# a kill at arm's length paints the lens
		if player != null and is_instance_valid(person):
			var d: float = player.global_position.distance_to(person.global_position)
			if d < 2.6:
				var n := int(lerpf(5.0, 1.0, d / 2.6))
				for i in n:
					Gore.screen_blood.emit(lerpf(1.0, 0.4, d / 2.6), Vector2(-1, -1))

func _on_gore_event(text: String, sub: String) -> void:
	if hud == null:
		return
	var col: Color = hud.RED if text in ["HEADSHOT", "BLOWN APART", "TORSO DESTROYED"] else hud.COL
	hud.feed(text, sub, col)

func spawn_in_front() -> Node3D:
	if player == null:
		return null
	var dir: Vector3 = -player.camera.global_transform.basis.z
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = Vector3(0, 0, -1)
	dir = dir.normalized()
	var p: Vector3 = player.global_position + dir * 4.2
	p.x = clampf(p.x, -ARENA + 1.5, ARENA - 1.5)
	p.z = clampf(p.z, -ARENA + 1.5, ARENA - 1.5)
	p.y = 0.0
	return _spawn_person_at(p)

func clear_people() -> void:
	for p in people:
		if is_instance_valid(p):
			p.queue_free()
	people.clear()
	spawned_total = 0
	downed = 0

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_G:
				spawn_in_front()
			KEY_X:
				clear_people()
			KEY_C:
				Gore.clear_all()
				if hud:
					hud.feed("BLOOD CLEANED", "", hud.DIM)
			KEY_B:
				Gore.level = (Gore.level + 1) % 3
				if hud:
					hud.feed("GORE " + hud.GORE_NAMES[Gore.level], "", hud.ACC)
			KEY_T:
				ai_on = not ai_on
				for p in people:
					if is_instance_valid(p):
						p.set_ai(ai_on)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
