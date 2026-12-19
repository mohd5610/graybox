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
		"hud":
			await _hud()
		"click":
			await _click_test()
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
