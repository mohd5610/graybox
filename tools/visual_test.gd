extends Node
## Drives the front end and the battle for screenshot checks.

var main
var out_dir := "/tmp/shots"
var _frame := 0

func _ready() -> void:
	main = get_parent()
	var args := OS.get_cmdline_user_args()
	var scenario := "all"
	for i in args.size():
		if args[i] == "--scene" and i + 1 < args.size():
			scenario = args[i + 1]
		if args[i] == "--out" and i + 1 < args.size():
			out_dir = args[i + 1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	await _settle(6)
	match scenario:
		"menu":
			await _shot("01_title")
		"modes":
			main.game_ui.show_modes()
			await _settle(4)
			await _shot("02_modes")
		"maps":
			main.game_ui.show_modes()
			main.game_ui.show_maps()
			await _settle(4)
			await _shot("03_maps")
		"war":
			await _war(false)
		"fight":
			await _war(true)
		"soldier":
			await _soldier()
		"akm":
			await _akm()
		"wounded":
			await _wounded()
		"wounds":
			await _wounds()
		"poses":
			await _poses()
		"hud":
			await _hud()
		"click":
			await _click_test()
		"perf":
			await _perf_test()
		"death":
			await _death_test()
		_:
			await _shot("01_title")
			main.game_ui.show_modes()
			await _settle(4)
			await _shot("02_modes")
			main.game_ui.show_maps()
			await _settle(4)
			await _shot("03_maps")
			await _war(true)
	get_tree().quit()

## Close look at the moment of death: ragdoll falls and the gore that comes with it.
func _death_test() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.corpses.enabled = true
	battle.debug_camera(Vector3(0, 1.1, 0), 9.0, 0.30)
	battle.sim.spawn("ak47_soldier", "blue", "attack", Vector3(-4.5, 0, 0), 4)
	battle.sim.spawn("ak47_soldier", "red", "attack", Vector3(0.5, 0, 0), 4)
	var waited = 0.0
	while battle.sim.casualties["blue"] + battle.sim.casualties["red"] < 1 and waited < 12.0:
		battle.debug_simulate(0.1)
		waited += 0.1
	await _settle(2)
	await _shot("15_death_a")
	await _settle(10)
	await _shot("15_death_b")
	await _settle(24)
	await _shot("15_death_c")
	battle.debug_simulate(0.4)
	await _settle(8)
	await _shot("15_death_d")
	print("DEATHTEST spawned ", battle.corpses.spawned, " dead ", battle.sim.casualties["blue"] + battle.sim.casualties["red"])
	# pause must hold the ragdolls exactly where they are
	var b0 = battle.corpses.bodies[0]["node"] if battle.corpses.bodies.size() > 0 else null
	if b0 != null:
		battle.toggle_pause()
		var p0: Vector3 = b0.parts["torso"].global_position
		await _settle(30)
		var p1: Vector3 = b0.parts["torso"].global_position
		print("DEATHTEST paused_drift ", snappedf(p0.distance_to(p1), 0.0001))
		battle.toggle_pause()
		await _settle(12)
		var p2: Vector3 = b0.parts["torso"].global_position
		print("DEATHTEST resumed_drift ", snappedf(p0.distance_to(p2), 0.0001))

## Big battle with lots of deaths: checks that ragdoll corpses stay affordable.
func _perf_test() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.debug_camera(Vector3(0, 0, 0), 34.0, 0.95)
	for i in 5:
		battle.sim.spawn("ak47_soldier", "blue", "attack", Vector3(-14 + i * 2, 0, 10), 10)
		battle.sim.spawn("shotgun_soldier", "red", "attack", Vector3(-8 + i * 2, 0, -10), 10)
	print("PERF units ", battle.sim.alive_count(""))
	var t0 = Time.get_ticks_msec()
	await _settle(120)
	var ms = float(Time.get_ticks_msec() - t0) / 120.0
	print("PERF ragdoll frame_ms ", snappedf(ms, 0.01), " fps ", Engine.get_frames_per_second())
	print("PERF corpses ", battle.corpses.alive_bodies(), " spawned ", battle.corpses.spawned)
	print("PERF dead ", battle.sim.casualties["blue"] + battle.sim.casualties["red"])
	await _shot("14_perf")
	# same battle, ragdolls off, for a baseline on the same renderer
	battle.clear_all()
	await _settle(4)
	battle.corpses.enabled = false
	for i in 5:
		battle.sim.spawn("ak47_soldier", "blue", "attack", Vector3(-14 + i * 2, 0, 10), 10)
		battle.sim.spawn("shotgun_soldier", "red", "attack", Vector3(-8 + i * 2, 0, -10), 10)
	var t1 = Time.get_ticks_msec()
	await _settle(120)
	var ms2 = float(Time.get_ticks_msec() - t1) / 120.0
	print("PERF baseline frame_ms ", snappedf(ms2, 0.01), " fps ", Engine.get_frames_per_second())
	print("PERF baseline dead ", battle.sim.casualties["blue"] + battle.sim.casualties["red"])

## Exercises the real click path: spawn by clicking the ground, then box
## select and a move order, using the same call the input handler makes.
func _click_test() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	var cam: Camera3D = battle.camera
	var target = Vector3(2, 0, -4)
	var screen = cam.unproject_position(target)
	print("CLICKTEST screen ", screen)
	battle.arm_spawn("ak47_soldier", "blue", "defend", 5)
	battle._click(screen)
	await _settle(2)
	print("CLICKTEST spawned ", battle.sim.alive_count("blue"))
	var first = battle.sim.units[0]
	print("CLICKTEST near_target ", first.pos.distance_to(target))
	battle.disarm()
	# box select everything, then move it somewhere else
	battle.debug_camera(Vector3(0, 0, 0), 30.0, 1.2)
	await _settle(2)
	var a = cam.unproject_position(Vector3(-14, 0, 14))
	var b = cam.unproject_position(Vector3(14, 0, -14))
	battle._box_select(a, b)
	print("CLICKTEST selected ", battle.selected.size())
	var dest = Vector3(-6, 0, 8)
	battle._click(cam.unproject_position(dest))
	await _settle(2)
	battle.debug_simulate(2.0)
	print("CLICKTEST moved ", battle.sim.units[0].pos.distance_to(dest))
	print("CLICKTEST total ", battle.sim.alive_count(""))
	await _shot("13_click_result")

func _hud() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.sim.spawn("ak47_soldier", "blue", "attack", Vector3(-8, 0, 6), 5)
	battle.sim.spawn("shotgun_soldier", "red", "defend", Vector3(8, 0, -6), 5)
	battle.debug_simulate(1.0)
	battle.debug_camera(Vector3(0, 0, 0), 24.0, 0.95)
	battle.select_all()
	battle.apply_order("defend")
	battle._sync_hud(true)
	await _settle(3)
	await _shot("10_war_selected")
	battle.hud.pick_category_by_id("infantry")
	await _settle(3)
	await _shot("11_infantry_panel")
	battle.hud.go_back()
	battle.hud._pick_team("red")
	battle.hud._pick_order("defend")
	battle.hud._pick_qty(10)
	battle.hud.pick_category_by_key(1)
	await _settle(3)
	await _shot("12_infantry_red")

func _soldier() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 0), 1)
	battle.sim.spawn("shotgun_soldier", "red", "defend", Vector3(3, 0, -1), 1)
	battle.debug_simulate(1.2)
	battle.debug_camera(Vector3(1.5, 1.0, 0), 5.2, 0.3, -0.5)
	await _settle(3)
	await _shot("07_soldiers_close")
	battle.debug_camera(Vector3(0, 1.0, 0), 3.4, 0.22, -0.9)
	await _settle(3)
	await _shot("08_soldier_single")
	# make them fight from close range so bullet holes show up
	battle.sim.set_order(battle.sim.units[0], "attack")
	battle.debug_simulate(2.5)
	battle.debug_camera(Vector3(1.8, 1.0, -0.5), 4.0, 0.2, -0.4)
	await _settle(3)
	await _shot("09_wounds")

## The rifle model and how a soldier holds it, from three angles.
func _akm() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 0), 1)
	battle.debug_simulate(0.4)
	battle.debug_camera(Vector3(0, 1.1, 0), 2.6, 0.12, -1.45)
	await _settle(4)
	await _shot("20_akm_side")
	battle.debug_camera(Vector3(0, 1.2, 0), 2.4, 0.1, -0.1)
	await _settle(4)
	await _shot("21_akm_front")
	battle.debug_camera(Vector3(0, 1.3, 0), 2.2, 0.3, 2.2)
	await _settle(4)
	await _shot("22_akm_back")
	# shouldered and firing at something down range
	battle.sim.spawn("ak47_soldier", "red", "defend", Vector3(0, 0, -16), 1)
	battle.debug_simulate(0.9)
	battle.debug_camera(Vector3(0, 1.15, 0), 3.8, 0.12, -1.4)
	await _settle(4)
	await _shot("25_akm_aim")

## Wounded poses: crouched behind cover, one arm out of action, limping.
func _wounded() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.sim.spawn("ak47_soldier", "blue", "defend", Vector3(-1.2, 0, 0), 1)
	battle.sim.spawn("ak47_soldier", "red", "defend", Vector3(9.0, 0, 0), 1)
	battle.debug_simulate(0.3)
	for u in battle.sim.units:
		var w: Dictionary = u.weapon.duplicate()
		w.damage = 0.0
		u.weapon = w
	var a = battle.sim.units[0]
	a.hits = 4
	a.wounded = true
	a.arm_hits = 1
	a.arm_hurt = 1.0
	a.arm_side = "r"
	var b = battle.sim.units[1]
	b.hits = 4
	b.wounded = true
	b.leg_hits = 2
	b.leg_hurt = 1.0
	battle.debug_simulate(1.6)
	battle.debug_camera(Vector3(4.0, 1.0, 0), 6.5, 0.2, -1.55)
	await _settle(4)
	await _shot("23_wounded_cover")
	battle.debug_camera(Vector3(a.pos.x, 1.0, a.pos.z), 3.2, 0.12, -1.4)
	await _settle(4)
	await _shot("24_wounded_akm")
	battle.debug_camera(Vector3(b.pos.x, 1.0, 0), 3.4, 0.12, -0.6)
	await _settle(4)
	await _shot("26_wounded_leg")

## Deterministic pose sheet: one soldier, no simulation, camera fixed.
class Stub:
	var team = "blue"
	var key = "ak47_soldier"
	var seed = 0.0
	var anim_t = 0.0
	var walk = 0.0
	var target = null
	var muzzle_t = 0.0
	var dead = false
	var death_t = 0.0
	var hit_t = -10.0
	var hit_dir = Vector3.ZERO
	var yaw = 0.0
	var prev_yaw = 0.0
	var pos = Vector3.ZERO
	var prev_pos = Vector3.ZERO
	var aim = 0.0
	var fall_dir = Vector3.FORWARD
	var corpse_slot = -1
	var death_style = 0
	var ragdolled = false
	var hits = 0
	var arm_hits = 0
	var leg_hits = 0
	var arm_hurt = 0.0
	var leg_hurt = 0.0
	var arm_side = "r"
	var wounded = false
	var crouch = 0.0
	var crawl = 0.0
	var hit_zone = ""
	var mag = 30
	var ammo = 30
	var reload_t = 0.0
	var reload_dur = 2.1
	var role = "assault"
	var bound_t = 0.0
	var bound_move = true

## Bullet holes punched straight into a standing soldier, seen up close from
## the front and the side, with no simulation involved.
func _wounds() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.avatar.visible = false
	battle.sim.spawn("ak47_soldier", "blue", "defend", Vector3(0, 0, 0), 1)
	battle.debug_simulate(0.4)
	var u = battle.sim.units[0]
	var v = battle.views.get(u.id)
	if v == null:
		print("WOUNDS no view")
		return
	# aim the body at a known heading so the wounds land on the camera side
	u.yaw = 0.0
	v.sync(1.0, 3.0, false, 1.0)
	await _settle(2)
	var dirs = [Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1)]
	var pts = [Vector3(0.02, 1.26, 0.16), Vector3(-0.03, 1.18, 0.16), Vector3(0.16, 1.22, 0.02), Vector3(-0.16, 1.24, 0.02), Vector3(0.04, 1.66, 0.12)]
	var names = ["torso", "torso", "upperarm_r", "upperarm_l", "head"]
	for i in pts.size():
		v.add_wound(names[i], pts[i], dirs[i])
	battle.debug_camera(Vector3(0, 1.3, 0), 1.9, 0.16, 0.0)
	await _settle(4)
	await _shot("40_wounds_front")
	battle.debug_camera(Vector3(0, 1.25, 0), 1.7, 0.2, -0.9)
	await _settle(4)
	await _shot("41_wounds_side")

func _poses() -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	battle.hud.visible = false
	battle.avatar.visible = false
	var shots := [
		{"name": "30_pose_stand_aim"},
		{"name": "31_pose_crouch_aim", "crouch": 1.0},
		{"name": "32_pose_one_arm", "crouch": 1.0, "arm_hurt": 1.0},
		{"name": "33_pose_limp", "leg_hurt": 1.0, "walk": 1.0},
		{"name": "34_pose_reload", "reload": 1.05},
		{"name": "35_pose_reload_mid", "reload": 0.5},
		{"name": "36_pose_crawl", "crawl": 1.0, "crouch": 1.0},
		{"name": "37_pose_flinch_head", "hit_zone": "head"},
		{"name": "38_pose_flinch_arm", "hit_zone": "arm", "arm_hurt": 0.6},
		{"name": "39_pose_flinch_legs", "hit_zone": "legs", "leg_hurt": 0.6},
	]
	for spec in shots:
		for c in battle.get_children():
			if String(c.name).begins_with("PoseView"):
				c.free()
		var v = load("res://scripts/war/war_soldier_view.gd").new()
		v.name = "PoseView"
		var st = Stub.new()
		st.target = st
		st.walk = float(spec.get("walk", 0.0))
		st.crouch = float(spec.get("crouch", 0.0))
		st.arm_hurt = float(spec.get("arm_hurt", 0.0))
		st.arm_side = "r"
		st.leg_hurt = float(spec.get("leg_hurt", 0.0))
		st.crawl = float(spec.get("crawl", 0.0))
		st.reload_t = float(spec.get("reload", 0.0))
		st.reload_dur = 2.1
		st.hit_zone = String(spec.get("hit_zone", ""))
		st.hit_t = 0.85
		st.hit_dir = Vector3(0, 0, 1) if spec.has("hit_zone") else Vector3.ZERO
		st.anim_t = 1.0
		st.pos = Vector3(0, 0, 0)
		st.prev_pos = Vector3(0, 0, 0)
		battle.add_child(v)
		v.setup(st)
		v.sync(1.0, 5.0, false, 1.0)
		battle.debug_camera(Vector3(0, 0.9, 0), 3.0, 0.1, -1.45)
		await _settle(4)
		await _shot(spec["name"])

func _settle(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir + "/" + name + ".png")
	print("SHOT ", name, " ", img.get_size())

func _war(fight: bool) -> void:
	main._start_war()
	await _settle(3)
	var battle = main.war_mode
	if fight:
		battle.sim.spawn("ak47_soldier", "blue", "attack", Vector3(-9, 0, 9), 8)
		battle.sim.spawn("shotgun_soldier", "blue", "attack", Vector3(-4, 0, 11), 5)
		battle.sim.spawn("ak47_soldier", "red", "attack", Vector3(9, 0, -9), 8)
		battle.sim.spawn("shotgun_soldier", "red", "attack", Vector3(4, 0, -11), 5)
		battle.debug_camera(Vector3(0, 0, 0), 30.0, 1.02)
		battle.debug_simulate(3.0)
		battle._sync_hud(true)
		await _settle(3)
		await _shot("04_war_fight")
		battle.debug_simulate(5.0)
		battle._sync_hud(true)
		await _settle(3)
		await _shot("05_war_fight_later")
		var focus = Vector3(0, 0, 0)
		for u in battle.sim.units:
			if not u.dead:
				focus = u.pos
				break
		battle.debug_camera(focus, 7.5, 0.42, 0.4)
		await _settle(3)
		await _shot("06_war_closeup")
	else:
		await _shot("04_war_empty")
		battle.debug_camera(battle.avatar.pos + Vector3(0, 1.4, 0), 8.0, 0.26, 0.0)
		await _settle(3)
		await _shot("04b_avatar")
