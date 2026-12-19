extends Node3D
## GRAYBOX: builds the big gray arena, the player, the HUD and spawns people.

const PersonScript := preload("res://scripts/person.gd")
const PlayerScript := preload("res://scripts/player.gd")
const HudScript := preload("res://scripts/hud.gd")
const GameUiScript := preload("res://scripts/game_ui.gd")
const WarBattleScript := preload("res://scripts/war/war_battle.gd")
const MapScript := preload("res://scripts/war/graybox_map.gd")

const ARENA := 22.0
const WALL_H := 10.0

var player: CharacterBody3D
var hud: Control
var hud_layer: CanvasLayer
var game_ui: CanvasLayer
var war_mode
var preview_camera: Camera3D
var preview_map: Node3D
var _arena_built := false
var world_arena: Node3D
var _env_node: WorldEnvironment
var current_mode := "menu"
var people: Array = []
var spawned_total := 0
var downed := 0
var _mats: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var ai_on := true               # people wander and flee (T toggles)

func _ready() -> void:
	_rng.randomize()
	_build_environment()
	var args := OS.get_cmdline_user_args()
	if args.has("--smoke") or args.has("--diag") or args.has("--showcase") or args.has("--reel") or args.has("--woundcheck"):
		ai_on = false

	if args.has("--smoke") or args.has("--diag") or args.has("--showcase") or args.has("--reel") or args.has("--woundcheck"):
		_build_arena()
		_start_sandbox()
	else:
		_build_preview_map()
		_create_preview_camera()
		_build_game_ui()

	if args.has("--smoke"):
		var smoke: Node = load("res://tools/smoke_test.gd").new()
		add_child(smoke)
	elif args.has("--diag"):
		var diag: Node = load("res://tools/diag.gd").new()
		add_child(diag)
	elif args.has("--showcase"):
		var show: Node = load("res://tools/showcase.gd").new()
		add_child(show)
	elif args.has("--woundcheck"):
		var wc: Node = load("res://tools/wound_check.gd").new()
		add_child(wc)
	elif args.has("--reel"):
		var reel: Node = load("res://tools/reel.gd").new()
		hud.recording = true
		add_child(reel)
	elif args.has("--warsmoke"):
		var ws: Node = load("res://tests/war_smoke.gd").new()
		add_child(ws)
	elif args.has("--vt"):
		var vt: Node = load("res://tools/visual_test.gd").new()
		add_child(vt)
	elif args.has("--menu-smoke"):
		var menu_smoke: Node = load("res://tools/menu_smoke_test.gd").new()
		add_child(menu_smoke)

func _build_game_ui() -> void:
	game_ui = GameUiScript.new()
	add_child(game_ui)
	game_ui.sandbox_requested.connect(_on_mode_selected.bind("sandbox"))
	game_ui.war_requested.connect(_on_mode_selected.bind("war"))

func _on_mode_selected(_map_id: String, mode: String) -> void:
	if mode == "war":
		_start_war()
	else:
		_start_sandbox()

func _build_preview_map() -> void:
	if is_instance_valid(preview_map):
		return
	preview_map = MapScript.new()
	preview_map.name = "MenuMap"
	add_child(preview_map)
	preview_map.build()

func _create_preview_camera() -> void:
	if is_instance_valid(preview_camera):
		preview_camera.queue_free()
	preview_camera = Camera3D.new()
	preview_camera.position = Vector3(16.0, 12.0, 20.0)
	add_child(preview_camera)
	preview_camera.look_at(Vector3(-2.0, 1.0, -2.0), Vector3.UP)
	preview_camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _start_sandbox() -> void:
	if current_mode == "sandbox":
		return
	current_mode = "sandbox"
	if is_instance_valid(preview_map):
		preview_map.queue_free()
		preview_map = null
	if not _arena_built:
		_build_arena()
		_arena_built = true
	if is_instance_valid(game_ui):
		game_ui.hide_menu()
	if is_instance_valid(preview_camera):
		preview_camera.queue_free()
		preview_camera = null
	if is_instance_valid(war_mode):
		war_mode.close()
		war_mode.queue_free()
		war_mode = null
	_spawn_player()
	player.camera.make_current()
	_build_hud()
	if people.is_empty():
		for p in [Vector2(-5.5, 0.5), Vector2(-2.8, -1.5), Vector2(0.0, -0.5), Vector2(2.8, -1.5), Vector2(4.2, 2.8)]:
			_spawn_person_at(Vector3(p.x, 0.0, p.y))
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _start_war() -> void:
	if current_mode == "war":
		return
	current_mode = "war"
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(preview_camera):
		preview_camera.queue_free()
		preview_camera = null
	if is_instance_valid(preview_map):
		preview_map.queue_free()
		preview_map = null
	if is_instance_valid(player):
		player.queue_free()
		player = null
	if is_instance_valid(hud_layer):
		hud_layer.queue_free()
		hud_layer = null
		hud = null
	clear_people()
	if is_instance_valid(game_ui):
		game_ui.hide_menu()
	war_mode = WarBattleScript.new()
	war_mode.name = "WarBattle"
	add_child(war_mode)
	war_mode.setup(game_ui)

func _return_to_menu() -> void:
	current_mode = "menu"
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(war_mode):
		war_mode.close()
		war_mode.queue_free()
		war_mode = null
	if is_instance_valid(player):
		player.queue_free()
		player = null
	if is_instance_valid(hud_layer):
		hud_layer.queue_free()
		hud_layer = null
		hud = null
	if is_instance_valid(world_arena):
		world_arena.queue_free()
		world_arena = null
		_arena_built = false
	clear_people()
	_build_preview_map()
	if is_instance_valid(game_ui):
		game_ui.return_to_menu()
	_create_preview_camera()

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
	env.ambient_light_energy = 0.30
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.16, 0.17, 0.2)
	env.fog_density = 0.004
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 32, 0)
	sun.light_energy = 0.88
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
	world_arena = body
	add_child(body)
	_arena_built = true
	for d in defs:
		_add_box(body, d[0], d[1], d[2] * 0.62)

# ---------------------------------------------------------------- player / hud

func _spawn_player() -> void:
	player = PlayerScript.new()
	add_child(player)
	player.position = Vector3(0, 0.05, 9.0)
	player.hit_person.connect(_on_hit_person)
	if not FX.slam.is_connected(_on_body_slam):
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
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HudLayer"
	add_child(hud_layer)
	hud = HudScript.new()
	hud_layer.add_child(hud)

func _process(_delta: float) -> void:
	if current_mode != "sandbox" or hud == null or player == null:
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
	if current_mode != "sandbox":
		return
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
