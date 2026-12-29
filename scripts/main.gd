extends Node3D
## GRAYBOX core host: builds the big gray arena, the player, the HUD and spawns people.
##
## Mode contract (duck-typed on the node stored in `war_mode`):
##   setup(game_ui)      build the mode after being added to the tree
##   set_paused(on)      freeze/unfreeze the mode; core FX/Gore follow via set_paused()
##   close()             release simulation state before being freed
##   menu_requested      signal: mode asks the host to return to the main menu

const PersonScript := preload("res://scripts/dummy/dummy.gd")
const PlayerScript := preload("res://scripts/player.gd")
const PlayerTPScene := preload("res://scripts/player_tp.tscn")
const GameUiScript := preload("res://scripts/game_ui.gd")
const WarBattleScript := preload("res://scripts/war/war_battle.gd")
const MapScript := preload("res://scripts/war/graybox_map.gd")
const CityMapScript := preload("res://scripts/city/city_map.gd")
const CityParkMapScript := preload("res://scripts/city/city_park_map.gd")
const CrowdDirectorScript := preload("res://scripts/crowd/crowd_director.gd")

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
var city_map: Node3D
var crowd = null
var _arena_size := ARENA
var current_map := "graybox"
var _env_node: WorldEnvironment
var _env: Environment
var _sun: DirectionalLight3D
var current_mode := "menu"
var third_person := false       # sandbox camera/controller: V / F5 or pause-menu button
var people: Array = []
var spawned_total := 0
var downed := 0
var _mats: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var ai_on := true               # people wander and flee (T toggles)
var paused := false
var _test_mode := false
var xray_on := false             # H: organ scan on the aimed body
var _aim_target = null           # body under the crosshair (readout + vitals)
var _aim_t := 0.0

func _ready() -> void:
	_rng.randomize()
	_build_environment()
	Settings.changed.connect(_on_setting_changed)
	var args := OS.get_cmdline_user_args()
	_test_mode = args.has("--smoke") or args.has("--diag") or args.has("--showcase") or args.has("--reel") or args.has("--woundcheck") or args.has("--core-smoke")
	if _test_mode:
		ai_on = false
	else:
		ai_on = bool(Settings.get_value("ai_on"))

	if _test_mode:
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
	elif args.has("--tp-smoke"):
		var tp_smoke: Node = load("res://tools/third_person_smoke.gd").new()
		add_child(tp_smoke)
	elif args.has("--core-smoke"):
		var core_smoke: Node = load("res://tools/core_smoke_test.gd").new()
		add_child(core_smoke)

func _build_game_ui() -> void:
	game_ui = GameUiScript.new()
	add_child(game_ui)
	game_ui.sandbox_requested.connect(_on_mode_selected.bind("sandbox"))
	game_ui.war_requested.connect(_on_mode_selected.bind("war"))
	game_ui.third_person_requested.connect(_on_mode_selected.bind("third_person"))
	game_ui.third_person_toggled.connect(set_third_person)
	game_ui.menu_requested.connect(return_to_menu)
	game_ui.resume_requested.connect(resume_game)

func _on_mode_selected(map_id: String, mode: String) -> void:
	if mode == "war":
		_start_war()
	else:
		third_person = mode == "third_person"
		_start_sandbox(map_id)

func _build_preview_map() -> void:
	if is_instance_valid(preview_map) and not preview_map.is_queued_for_deletion():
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

## Tear down whatever mode is currently running. Every step is guarded, so the
## same helper is safe for menu -> sandbox, sandbox -> war, war -> menu and a
## direct sandbox map swap, and safe to call twice in a row.
func _release_active_mode() -> void:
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
	_stop_crowd()
	clear_people()
	_clear_world_effects()
	paused = false
	if get_tree() != null:
		get_tree().paused = false
	FX.set_paused(false)
	Gore.set_paused(false)
	xray_on = false
	_aim_target = null
	_aim_t = 0.0

func _start_sandbox(map_id := "graybox") -> void:
	if current_mode == "sandbox" and current_map == map_id:
		return
	_release_active_mode()
	if current_mode == "sandbox":
		# Switching maps directly (tests / hot swap): the shared run state was
		# released above, so only the old world has to go.
		if is_instance_valid(world_arena):
			world_arena.queue_free()
			world_arena = null
			_arena_built = false
		if is_instance_valid(city_map):
			city_map.queue_free()
			city_map = null
	current_mode = "sandbox"
	current_map = map_id
	if not _test_mode:
		ai_on = bool(Settings.get_value("ai_on"))
	if is_instance_valid(preview_map):
		preview_map.queue_free()
		preview_map = null
	_apply_environment(map_id)
	if map_id == "city" or map_id == "city_park":
		if is_instance_valid(city_map):
			city_map.queue_free()
		if not _arena_built or not is_instance_valid(world_arena) or world_arena.is_queued_for_deletion():
			_build_arena(map_id)
		if map_id == "city":
			city_map = CityMapScript.new()
		else:
			city_map = CityParkMapScript.new()
		city_map.name = "CityMap"
		add_child(city_map)
		city_map.build()
	else:
		if is_instance_valid(city_map):
			city_map.queue_free()
			city_map = null
		if not _arena_built or not is_instance_valid(world_arena) or world_arena.is_queued_for_deletion():
			_build_arena("graybox")
	if is_instance_valid(game_ui):
		game_ui.hide_menu()
	if is_instance_valid(preview_camera):
		preview_camera.queue_free()
		preview_camera = null
	_spawn_player()
	if is_instance_valid(player) and player.camera != null:
		player.camera.make_current()
	_build_hud()
	if people.is_empty():
		if map_id == "city" and is_instance_valid(city_map):
			var anchors = city_map.get("crowd_anchors")
			if anchors != null and not anchors.is_empty():
				_start_crowd(anchors)
				anchors = null
			else:
				for p in city_map.people_spawns:
					_spawn_person_at(p)
		elif map_id == "city_park" and is_instance_valid(city_map):
			for p in city_map.people_spawns:
				_spawn_person_at(p)
		else:
			for p in [Vector2(-5.5, 0.5), Vector2(-2.8, -1.5), Vector2(0.0, -0.5), Vector2(2.8, -1.5), Vector2(4.2, 2.8)]:
				_spawn_person_at(Vector3(p.x, 0.0, p.y))
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _start_war() -> void:
	if current_mode == "war":
		return
	_release_active_mode()
	current_mode = "war"
	current_map = "graybox"
	_apply_environment("graybox")
	if is_instance_valid(city_map):
		city_map.queue_free()
		city_map = null
	# War builds its own map: a sandbox arena left in the tree would double the
	# colliders and geometry underneath the battle.
	if is_instance_valid(world_arena):
		world_arena.queue_free()
		world_arena = null
		_arena_built = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(preview_camera):
		preview_camera.queue_free()
		preview_camera = null
	if is_instance_valid(preview_map):
		preview_map.queue_free()
		preview_map = null
	if is_instance_valid(game_ui):
		game_ui.hide_menu()
	war_mode = WarBattleScript.new()
	war_mode.name = "WarBattle"
	add_child(war_mode)
	if not war_mode.menu_requested.is_connected(return_to_menu):
		war_mode.menu_requested.connect(return_to_menu)
	war_mode.setup(game_ui)

func pause_game() -> void:
	if current_mode != "sandbox" or paused or not is_instance_valid(player):
		return
	paused = true
	get_tree().paused = true
	FX.set_paused(true)
	Gore.set_paused(true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(game_ui):
		game_ui.visible = true
		game_ui.show_pause(third_person)

func resume_game() -> void:
	if not paused:
		return
	paused = false
	get_tree().paused = false
	FX.set_paused(false)
	Gore.set_paused(false)
	if is_instance_valid(game_ui):
		game_ui.visible = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func return_to_menu() -> void:
	# Idempotent: a second menu request (double ESC, duplicate signal) while the
	# menu is already up must not rebuild the preview camera or reset the UI twice.
	if current_mode == "menu" and not is_instance_valid(war_mode) and not is_instance_valid(player):
		return
	_release_active_mode()
	current_mode = "menu"
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(world_arena):
		world_arena.queue_free()
		world_arena = null
	_arena_built = false
	if is_instance_valid(city_map):
		city_map.queue_free()
		city_map = null
	current_map = "graybox"
	_apply_environment("graybox")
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
	_env_node = we
	_env = env

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 32, 0)
	sun.light_energy = 0.88
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 70.0
	add_child(sun)
	_sun = sun
	_apply_environment(current_map)

## Night city mood for City Block; the original studio gray for Gray Box and War.
func _apply_environment(map_id: String) -> void:
	if _env == null or _sun == null:
		return
	if map_id == "city" or map_id == "city_park":
		_env.background_color = Color(0.008, 0.012, 0.028)
		_env.ambient_light_color = Color(0.20, 0.27, 0.48)
		_env.ambient_light_energy = 0.42
		_env.fog_light_color = Color(0.03, 0.045, 0.09)
		_env.fog_density = 0.007
		_sun.light_color = Color(0.55, 0.68, 1.0)
		_sun.light_energy = 0.24
		_sun.rotation_degrees = Vector3(-40, 145, 0)
	else:
		_env.background_color = Color(0.055, 0.06, 0.07)
		_env.ambient_light_color = Color(0.56, 0.59, 0.66)
		_env.ambient_light_energy = 0.30
		_env.fog_light_color = Color(0.16, 0.17, 0.2)
		_env.fog_density = 0.004
		_sun.light_color = Color(1.0, 0.96, 0.9)
		_sun.light_energy = 0.88
		_sun.rotation_degrees = Vector3(-52, 32, 0)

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

func _build_arena(map_id := "graybox") -> void:
	var defs: Array = []
	var city := map_id == "city" or map_id == "city_park"
	var arena_size := ARENA
	if map_id == "city_park":
		arena_size = 40.0
	_arena_size = arena_size

	defs.append([Vector3(0, -0.25, 0), Vector3(arena_size * 2.0, 0.5, arena_size * 2.0), 0.20 if city else 0.42])
	# walls
	defs.append([Vector3(arena_size + 0.5, WALL_H * 0.5, 0), Vector3(1.0, WALL_H, arena_size * 2.0 + 2.0), 0.18 if city else 0.3])
	defs.append([Vector3(-arena_size - 0.5, WALL_H * 0.5, 0), Vector3(1.0, WALL_H, arena_size * 2.0 + 2.0), 0.18 if city else 0.3])
	defs.append([Vector3(0, WALL_H * 0.5, -arena_size - 0.5), Vector3(arena_size * 2.0 + 2.0, WALL_H, 1.0), 0.18 if city else 0.32])
	defs.append([Vector3(0, WALL_H * 0.5, arena_size + 0.5), Vector3(arena_size * 2.0 + 2.0, WALL_H, 1.0), 0.18 if city else 0.32])
	# cover / props only belong to the Gray Box arena; the city supplies its own
	# buildings, collision and set dressing.
	if not city:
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

func _spawn_player(at = null, yaw = null, weapon_idx := -1, view_pitch = null) -> void:
	if third_person:
		player = PlayerTPScene.instantiate()
	else:
		player = PlayerScript.new()
	add_child(player)
	var spawn_pos := Vector3(0, 0.05, 9.0)
	var spawn_yaw := 0.0
	if current_map == "city":
		spawn_pos = CityMapScript.SPAWN_POS
		spawn_yaw = CityMapScript.SPAWN_YAW
	elif current_map == "city_park":
		spawn_pos = CityParkMapScript.SPAWN_POS
		spawn_yaw = CityParkMapScript.SPAWN_YAW
	if at is Vector3:
		spawn_pos = at
	if yaw is float or yaw is int:
		spawn_yaw = float(yaw)
	player.position = spawn_pos
	if third_person:
		# The addon controller keeps the body root unrotated and puts all view
		# yaw/pitch on CameraHolder, which its state machine and model turning
		# assume. Rotate the camera holder instead of the body.
		player.rotation.y = 0.0
		var holder = player.get_node_or_null("CameraHolder")
		if holder != null:
			holder.rotation.y = spawn_yaw
			if view_pitch is float or view_pitch is int:
				holder.rotation.x = clampf(float(view_pitch), deg_to_rad(holder.min_limit_x), deg_to_rad(holder.max_limit_x))
		var vr = player.get("visual_root")
		if vr != null:
			vr.rotation.y = PI + spawn_yaw
	else:
		player.rotation.y = spawn_yaw
		if view_pitch is float or view_pitch is int:
			player.pitch = clampf(float(view_pitch), -1.5, 1.5)
	if weapon_idx >= 0 and player.has_method("select_weapon"):
		player.select_weapon(weapon_idx)
	player.hit_person.connect(_on_hit_person)
	if not FX.slam.is_connected(_on_body_slam):
		FX.slam.connect(_on_body_slam)

## Switch the sandbox between the first-person controller (scripts/player.gd)
## and the third-person controller built on the Jeh3no addon
## (scripts/player_tp.tscn). War mode is not touched.
func set_third_person(on: bool) -> void:
	on = bool(on)
	if third_person == on:
		return
	third_person = on
	if current_mode != "sandbox" or not is_instance_valid(player):
		return
	var at: Vector3 = player.global_position
	var yaw: float = 0.0
	var view_pitch := 0.0
	if player.camera != null and is_instance_valid(player.camera):
		yaw = player.camera.global_rotation.y
	else:
		yaw = player.global_rotation.y
	var holder = player.get_node_or_null("CameraHolder")
	if holder != null:
		view_pitch = holder.rotation.x
	elif player.get("pitch") != null:
		view_pitch = float(player.pitch)
	var weapon_idx: int = int(player.weapon) if player.get("weapon") != null else 0
	player.queue_free()
	player = null
	_spawn_player(at, yaw, weapon_idx, view_pitch)
	if is_instance_valid(player) and player.camera != null:
		player.camera.make_current()
	if paused:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if is_instance_valid(hud):
		hud.feed("THIRD PERSON" if third_person else "FIRST PERSON", "", hud.DIM)

func _on_body_slam(pos: Vector3, strength: float) -> void:
	if not is_instance_valid(player):
		return
	var dist: float = player.global_position.distance_to(pos)
	var fall := clampf(1.0 - dist / 16.0, 0.0, 1.0)
	if fall > 0.02:
		player.add_shake(strength * fall * 0.9)

func _on_hit_person() -> void:
	if is_instance_valid(hud):
		hud.flash_hit()

func _build_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HudLayer"
	add_child(hud_layer)
	hud = GameUiScript.Hud.new()
	hud_layer.add_child(hud)

func _on_setting_changed(key: String, value) -> void:
	if key == "ai_on":
		ai_on = bool(value)
		for p in people:
			if is_instance_valid(p):
				p.set_ai(ai_on)

func _clear_world_effects() -> void:
	FX.clear_all()
	Gore.clear_all()

## Clean every trace of blood: floor splats, pools, gibs, lens blood and the
## paint on the people (only the sandbox clean-blood action calls this).
func clean_blood() -> void:
	Gore.clear_all()
	FX.clear_all()
	if is_instance_valid(hud) and hud.has_method("clear_blood"):
		hud.clear_blood()
	for p in people:
		if is_instance_valid(p) and p.has_method("clean_blood"):
			p.clean_blood()

func _process(delta: float) -> void:
	if current_mode != "sandbox" or not is_instance_valid(hud) or not is_instance_valid(player):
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
	hud.crouching = player.crouching
	hud.show_hints = bool(Settings.get_value("show_hints"))
	hud.show_crosshair = bool(Settings.get_value("show_crosshair"))
	hud.show_fps = bool(Settings.get_value("show_fps"))
	var cov := 0
	var cold := 0
	# Walk backwards so a body freed behind the roster's back (crowd retire,
	# teardown, scripted clear) is dropped here instead of lingering as a dead
	# reference the HUD or aim code could trip over.
	for i in range(people.size() - 1, -1, -1):
		var p = people[i]
		if not is_instance_valid(p):
			people.remove_at(i)
			continue
		if not p.dead and p.out_cold:
			cold += 1
		if not p.dead and p.ai != null and p.ai.mode in ["cover", "hide", "peek"]:
			cov += 1
	hud.in_cover = cov
	hud.out_cold = cold
	_update_aim(delta)

func _update_aim(delta: float) -> void:
	_aim_t = maxf(0.0, _aim_t - delta)
	# A crowd promotion/retire can free the body under the crosshair between
	# frames; drop the stale reference before it reaches the HUD or xray.
	if _aim_target != null and not is_instance_valid(_aim_target):
		_aim_target = null
		_aim_t = 0.0
	var prev = _aim_target
	var hit_p = null
	if is_instance_valid(player) and player.camera != null and is_instance_valid(player.camera):
		var cam: Camera3D = player.camera
		var from: Vector3 = cam.global_position
		var dir: Vector3 = -cam.global_transform.basis.z
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * 32.0, 1 | 2)
		q.exclude = [player.get_rid()]
		q.collide_with_areas = false
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var col = hit.collider
			if col != null and col.has_meta("person"):
				var per = col.get_meta("person")
				if is_instance_valid(per):
					hit_p = per
	if hit_p != null:
		_aim_target = hit_p
		_aim_t = 0.35
	elif _aim_t <= 0.0:
		_aim_target = null
	if _aim_target != prev:
		# only one body is scanned at a time
		if prev != null and is_instance_valid(prev) and prev.has_method("set_xray"):
			prev.set_xray(false)
		if _aim_target != null and is_instance_valid(_aim_target) and _aim_target.has_method("set_xray"):
			_aim_target.set_xray(xray_on)
	if is_instance_valid(hud):
		hud.target_person = _aim_target
		hud.target_t = _aim_t

func _try_revive() -> void:
	if not is_instance_valid(player) or player.camera == null or not is_instance_valid(player.camera):
		return
	var best = null
	var best_d := 3.5
	if _aim_target != null and is_instance_valid(_aim_target) and _aim_target.out_cold:
		best = _aim_target
	else:
		var fwd: Vector3 = -player.camera.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
		for p in people:
			if not is_instance_valid(p) or p.dead or not p.out_cold:
				continue
			var dv: Vector3 = p.global_position - player.global_position
			dv.y = 0.0
			var d := dv.length()
			if d < best_d and (d < 1.2 or fwd.dot(dv / maxf(d, 0.001)) > -0.2):
				best = p
				best_d = d
	if best != null and best.has_method("revive") and best.revive():
		if hud:
			hud.feed("REVIVED", String(best.person_name).to_upper(), Color(0.5, 0.95, 0.6, 0.95))
	elif hud:
		hud.feed("NOBODY TO REVIVE", "", hud.DIM)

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
	# A body that bleeds out or is finished off after the mode was torn down
	# (queued for deletion) must not touch the next run's counters.
	if current_mode != "sandbox":
		return
	downed += 1
	if is_instance_valid(hud):
		hud.flash_kill()
		if is_instance_valid(person) and person.has_method("condition_text"):
			hud.slowmo_sub = "%s  —  %s" % [String(person.person_name).to_upper(), String(person.condition_text()).replace("Dead: ", "").to_upper()]
		# a kill at arm's length paints the lens
		if is_instance_valid(player) and is_instance_valid(person):
			var d: float = player.global_position.distance_to(person.global_position)
			if d < 2.6:
				var n := int(lerpf(5.0, 1.0, d / 2.6))
				for i in n:
					Gore.screen_blood.emit(lerpf(1.0, 0.4, d / 2.6), Vector2(-1, -1))
			player.add_shake(clampf(0.22 * (1.0 - d / 18.0), 0.05, 0.22))

func _on_gore_event(text: String, sub: String) -> void:
	if not is_instance_valid(hud):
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
	p.x = clampf(p.x, -_arena_size + 1.5, _arena_size - 1.5)
	p.z = clampf(p.z, -_arena_size + 1.5, _arena_size - 1.5)
	p.y = 0.0
	return _spawn_person_at(p)

func clear_people() -> void:
	for p in people:
		if is_instance_valid(p):
			p.queue_free()
	people.clear()
	spawned_total = 0
	downed = 0
	_aim_target = null
	_aim_t = 0.0
	if is_instance_valid(hud):
		hud.target_person = null
		hud.target_t = 0.0
		hud.out_cold = 0

# ---------------------------------------------------------------- crowd

func _start_crowd(anchors: Dictionary) -> void:
	crowd = CrowdDirectorScript.new()
	crowd.name = "CrowdDirector"
	add_child(crowd)
	crowd.setup(self, anchors)

func _stop_crowd() -> void:
	if crowd != null and is_instance_valid(crowd):
		crowd.stop()
		crowd.queue_free()
	crowd = null

## CrowdDirector: an ambient person was added to the living crowd.
func register_crowd_person(p) -> void:
	people.append(p)
	spawned_total += 1

## CrowdDirector: an ambient person left the crowd (promoted or cleaned up).
func unregister_crowd_person(p) -> void:
	people.erase(p)
	_forget_crowd_ref(p)

## Drop any aim/HUD reference to a person the crowd just removed or retired so
## the readout cannot point at a body that is about to be freed.
func _forget_crowd_ref(p) -> void:
	if _aim_target == p:
		_aim_target = null
		_aim_t = 0.0
	# The HUD readout only mirrors `_aim_target`; bring it back in sync when it
	# was pointing at the person that just left.
	if is_instance_valid(hud) and hud.target_person != _aim_target:
		hud.target_person = _aim_target
		hud.target_t = _aim_t

## CrowdDirector: a full dummy taking over from an ambient person. It starts
## frozen in the ambient's pose and joins `people` without changing the
## spawned count (it replaces the ambient that was already counted).
func spawn_crowd_promoted(pos: Vector3, yaw: float, cfg: Dictionary, hold_xf: Dictionary) -> Node3D:
	var person: Node3D = PersonScript.new()
	person.configure(int(cfg.get("seed", 0)), float(cfg.get("height", -1.0)), float(cfg.get("build", -1.0)), String(cfg.get("personality", "")))
	person.ai_enabled = ai_on
	add_child(person)
	person.position = pos
	person.rotation.y = yaw
	person.died.connect(_on_person_died)
	person.gore_event.connect(_on_gore_event)
	person.enter_hold(hold_xf)
	people.append(person)
	return person

## CrowdDirector: remove a promoted dummy to keep the full-rig cost bounded.
## A living body demoted back to the ambient crowd lowers spawned_total by one
## (a replacement ambient raises it again); a corpse was already counted in
## downed and keeps its slot in the count.
func retire_crowd_person(p, was_alive: bool) -> void:
	people.erase(p)
	if was_alive:
		spawned_total = maxi(0, spawned_total - 1)
	_forget_crowd_ref(p)
	if is_instance_valid(p):
		p.queue_free()

func _unhandled_input(event: InputEvent) -> void:
	if current_mode != "sandbox":
		return
	if event is InputEventKey and event.echo:
		return
	if event.is_action_pressed("pause"):
		pause_game()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("spawn_person"):
		spawn_in_front()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("clear_people"):
		clear_people()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("clean_blood"):
		clean_blood()
		if hud:
			hud.feed("BLOOD CLEANED", "", hud.DIM)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("cycle_gore"):
		Settings.set_value("gore_level", (Gore.level + 1) % 4)
		if hud:
			hud.feed("GORE " + hud.GORE_NAMES[Gore.level], "", hud.ACC)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_ai"):
		Settings.set_value("ai_on", not ai_on)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("xray"):
		xray_on = not xray_on
		if hud:
			hud.xray_on = xray_on
			hud.feed("X-RAY " + ("ON" if xray_on else "OFF"), "", Color(0.4, 0.95, 1.0, 0.95))
		if _aim_target != null and is_instance_valid(_aim_target) and _aim_target.has_method("set_xray"):
			_aim_target.set_xray(xray_on)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("revive"):
		_try_revive()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_view"):
		set_third_person(not third_person)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if not paused and not game_ui.visible and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
