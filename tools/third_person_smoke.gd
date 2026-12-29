extends Node
## Third-person sandbox smoke test. Run with:
##   godot --headless --path . --fixed-fps 60 -- --tp-smoke

var main
var failures := 0

func _ready() -> void:
	main = get_parent()
	call_deferred("_run")

func _check(condition: bool, description: String) -> void:
	if condition:
		print("PASS  " + description)
	else:
		failures += 1
		print("FAIL  " + description)

func _find_button(root: Node, text: String) -> Button:
	if root is Button and root.text == text:
		return root
	for child in root.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null

func _press(text: String) -> bool:
	var button := _find_button(main, text)
	if button == null:
		_check(false, "menu contains button: " + text)
		return false
	button.pressed.emit()
	return true

func _run() -> void:
	get_viewport().size = Vector2i(1280, 720)
	_press("PLAY")
	_check(main.game_ui._page == "modes", "Play opens the mode selection")
	_check(_find_button(main, "THIRD PERSON") == null, "mode select has no separate THIRD PERSON mode")
	_check(_press("SANDBOX"), "mode select has a SANDBOX button")
	_check(main.game_ui._page == "maps", "Sandbox opens the map picker")
	var card := main.game_ui.find_child("MapCard", true, false) as Button
	if card == null:
		_check(false, "map picker has the Gray Box card")
		print("THIRD PERSON SMOKE TEST: %d failure(s)" % failures)
		get_tree().quit(1)
		return
	card.pressed.emit()
	await get_tree().process_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(main.current_mode == "sandbox", "Sandbox starts the sandbox mode")
	_check(not main.third_person, "sandbox starts in first person")
	_check(is_instance_valid(main.player) and String(main.player.get_script().resource_path).ends_with("player.gd"), "sandbox starts with the first-person player")
	# V enters third person.
	var ev := InputEventKey.new()
	ev.keycode = KEY_V
	ev.physical_keycode = KEY_V
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().physics_frame
	_check(main.third_person, "V switches the sandbox to third-person mode")
	_check(is_instance_valid(main.player), "third-person player exists")
	var p = main.player
	_check(p != null and p.get_script() != null and String(p.get_script().resource_path).ends_with("player_tp.gd"), "player uses player_tp.gd (addon controller)")
	_check(p.has_node("CameraHolder") and p.get_node("CameraHolder").has_node("SpringArm3D/Camera3D"), "addon CameraHolder / SpringArm3D / Camera3D exist")
	_check(p.has_node("VisualRoot/GodotPlushSkin"), "addon animated character is instanced")
	_check(not p.godot_plush_skin.visible, "addon plush visual is hidden")
	_check(p.has_node("VisualRoot/BotModel/head") and p.has_node("VisualRoot/BotModel/torso"), "Rthro bot model replaces the plush")
	_check(p.has_node("VisualRoot/BotModel/hand_l") and p.has_node("VisualRoot/BotModel/hand_r"), "bot body parts are built from the dummy model")
	var bot_head := p.get_node_or_null("VisualRoot/BotModel/head") as MeshInstance3D
	var bot_mat := bot_head.material_override as StandardMaterial3D if bot_head != null else null
	_check(bot_mat != null and absf(bot_mat.albedo_color.r - 0.5) < 0.01 and absf(bot_mat.albedo_color.b - 0.54) < 0.01, "bot uses the dummy gray skin material")
	# The bot is animated by the retargeted Quaternius UAL clips (assets/ual).
	var anim_bot = load("res://scripts/tp_bot_visual.gd").new()
	main.add_child(anim_bot)
	await get_tree().process_frame
	var bank = anim_bot._bank
	_check(bank != null, "bot loads the retargeted UAL clip bank")
	_check(bank != null and bank.has_clip("idle") and bank.has_clip("walk") and bank.has_clip("jog") and bank.has_clip("sprint"), "UAL bank provides idle/walk/jog/sprint clips")
	_check(bank != null and bank.has_clip("jump_start") and bank.has_clip("jump_loop") and bank.has_clip("jump_land"), "UAL bank provides jump/land clips")
	anim_bot.speed = 5.0
	anim_bot.on_floor = true
	anim_bot.vel_y = 0.0
	anim_bot.run_state = false
	for i in 20:
		anim_bot.update_pose(1.0 / 60.0)
	var leg_a: Vector3 = (anim_bot._parts["foot_l"] as Node3D).position
	for i in 6:
		anim_bot.update_pose(1.0 / 60.0)
	var leg_b: Vector3 = (anim_bot._parts["foot_l"] as Node3D).position
	_check(leg_a.distance_to(leg_b) > 0.05, "UAL jog clip animates the legs while moving (%.3f m)" % leg_a.distance_to(leg_b))
	anim_bot.speed = 0.0
	anim_bot.on_floor = false
	anim_bot.vel_y = 8.0
	for i in 8:
		anim_bot.update_pose(1.0 / 60.0)
	_check(anim_bot._airborne, "bot switches to the UAL airborne clips when leaving the floor")
	anim_bot.on_floor = true
	anim_bot.vel_y = 0.0
	anim_bot.update_pose(1.0 / 60.0)
	_check(anim_bot._land_t >= 0.0, "bot plays the UAL landing recovery after touchdown")
	anim_bot.queue_free()
	await get_tree().process_frame
	_check(p.has_node("StateMachine"), "addon state machine is instanced")
	_check(p.camera != null and p.camera.current, "third-person camera is active")
	_check(main.game_ui.visible == false, "menu hides while third person runs")

	# Wait for the addon state machine's 0.1 s delayed start.
	for i in 12:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Idle", "addon state machine starts in Idle (got %s)" % str(p.state_machine.curr_state_name))

	# Addon HUD overlay must be hidden (GRAYBOX HUD owns the screen).
	var addon_hud = p.get_node_or_null("HUD")
	_check(addon_hud == null or not addon_hud.visible, "addon debug HUD is hidden")

	# Weapons still work: spawn a person and fire the rifle.
	var person = main.spawn_in_front()
	await get_tree().physics_frame
	p.fire_cd = 0.0
	p._switch_t = 0.0
	var ammo_before: int = p.ammo
	p._try_fire()
	_check(p.ammo == ammo_before - 1, "third-person rifle consumes ammo")
	_check(is_instance_valid(person), "third-person mode can spawn a person")

	# Pause menu no longer exposes a 3rd-person toggle; V owns it.
	main.pause_game()
	await get_tree().process_frame
	_check(main.game_ui._page == "pause", "ESC/pause shows pause menu")
	_check(main.game_ui.find_child("ViewToggle", true, false) == null, "pause menu has no 3rd-person toggle")
	main.resume_game()
	await get_tree().process_frame

	# V toggles back to first person and into third person again.
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not main.third_person, "V toggles third person -> first person")
	_check(is_instance_valid(main.player) and String(main.player.get_script().resource_path).ends_with("player.gd"), "first-person player restored")
	_check(is_instance_valid(main.player) and not main.player.flying, "V does not toggle fly mode in first person")
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.third_person, "V toggles first person -> third person")
	_check(is_instance_valid(main.player) and String(main.player.get_script().resource_path).ends_with("player_tp.gd"), "third-person player restored")
	_check(is_instance_valid(main.player) and main.player.camera.current, "third-person camera becomes current again")
	# F5 remains as an alias.
	var ev5 := InputEventKey.new()
	ev5.keycode = KEY_F5
	ev5.physical_keycode = KEY_F5
	ev5.pressed = true
	Input.parse_input_event(ev5)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not main.third_person, "F5 still toggles third person -> first person")
	Input.parse_input_event(ev5)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.third_person, "F5 still toggles first person -> third person")

	# Switching to War must not use the third-person sandbox player.
	main.return_to_menu()
	await get_tree().process_frame
	await get_tree().process_frame
	_press("PLAY")
	_press("WAR")
	var card2 := main.game_ui.find_child("MapCard", true, false) as Button
	card2.pressed.emit()
	await get_tree().process_frame
	_check(main.current_mode == "war" and is_instance_valid(main.war_mode), "War still starts after using third person")
	_check(not is_instance_valid(main.player), "War does not spawn the sandbox player")

	print("THIRD PERSON SMOKE TEST: %d failure(s)" % failures)
	get_tree().quit(1 if failures > 0 else 0)
