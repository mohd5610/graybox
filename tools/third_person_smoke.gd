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

func _has_key(action: String, key: Key) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var ke := ev as InputEventKey
			if ke.physical_keycode == key or ke.keycode == key:
				return true
	return false

func _speed(p) -> float:
	return Vector2(p.velocity.x, p.velocity.z).length()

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
	# Walking must keep each foot on its own side of the body (no catwalk
	# crossover) and still swing the legs.
	anim_bot.speed = 1.7
	anim_bot.run_state = false
	var walk_min_l := INF
	var walk_max_r := -INF
	var walk_a := Vector3.ZERO
	var walk_b := Vector3.ZERO
	for i in 90:
		anim_bot.update_pose(1.0 / 60.0)
		var fl: Vector3 = (anim_bot._parts["foot_l"] as Node3D).position
		var fr: Vector3 = (anim_bot._parts["foot_r"] as Node3D).position
		walk_min_l = minf(walk_min_l, fl.x)
		walk_max_r = maxf(walk_max_r, fr.x)
		if i == 20:
			walk_a = fl
		elif i == 30:
			walk_b = fl
	_check(walk_min_l > 0.02 and walk_max_r < -0.02, "UAL walk keeps feet on their own sides (foot_l x >= %.3f, foot_r x <= %.3f)" % [walk_min_l, walk_max_r])
	_check(walk_a.distance_to(walk_b) > 0.05, "UAL walk clip animates the legs while moving (%.3f m)" % walk_a.distance_to(walk_b))
	# Sprint must also keep the legs under the hips rather than crossing.
	anim_bot.speed = 9.0
	anim_bot.run_state = true
	var sprint_min_l := INF
	var sprint_max_r := -INF
	var sprint_a := Vector3.ZERO
	var sprint_b := Vector3.ZERO
	for i in 80:
		anim_bot.update_pose(1.0 / 60.0)
		var sfl: Vector3 = (anim_bot._parts["foot_l"] as Node3D).position
		var sfr: Vector3 = (anim_bot._parts["foot_r"] as Node3D).position
		sprint_min_l = minf(sprint_min_l, sfl.x)
		sprint_max_r = maxf(sprint_max_r, sfr.x)
		if i == 20:
			sprint_a = sfl
		elif i == 30:
			sprint_b = sfl
	_check(sprint_min_l > 0.02 and sprint_max_r < -0.02, "UAL sprint keeps feet on their own sides (foot_l x >= %.3f, foot_r x <= %.3f)" % [sprint_min_l, sprint_max_r])
	_check(sprint_a.distance_to(sprint_b) > 0.05, "UAL sprint clip animates the legs while moving (%.3f m)" % sprint_a.distance_to(sprint_b))
	anim_bot.run_state = false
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
	# Aim bend: while aiming the upper body pitches with the camera so the
	# shoulders and rifle track the crosshair (template-style aim modifier).
	for i in 45:
		anim_bot.update_pose(1.0 / 60.0)
	anim_bot.aiming = true
	anim_bot.speed = 0.0
	anim_bot.run_state = false
	anim_bot.aim_pitch = deg_to_rad(35.0)
	for i in 20:
		anim_bot.update_pose(1.0 / 60.0)
	var torso_up: float = (anim_bot._parts["torso"] as Node3D).transform.basis.get_euler().x
	var head_up: float = (anim_bot._parts["head"] as Node3D).transform.basis.get_euler().x
	anim_bot.aim_pitch = deg_to_rad(-35.0)
	for i in 20:
		anim_bot.update_pose(1.0 / 60.0)
	var torso_down: float = (anim_bot._parts["torso"] as Node3D).transform.basis.get_euler().x
	var head_down: float = (anim_bot._parts["head"] as Node3D).transform.basis.get_euler().x
	_check(torso_up - torso_down > deg_to_rad(15.0), "aiming pitches the torso toward the crosshair (delta %.1f deg)" % rad_to_deg(torso_up - torso_down))
	_check(head_up - head_down > torso_up - torso_down, "aiming bends the head further than the torso to track the reticle (delta %.1f deg)" % rad_to_deg(head_up - head_down))
	anim_bot.aiming = false
	anim_bot.aim_pitch = 0.0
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

	# Locomotion: WASD walks, Shift is hold-to-sprint.
	_check(_has_key("sprint", KEY_SHIFT) and _has_key("play_char_run_action", KEY_SHIFT), "Shift is bound to first-person sprint and third-person run/sprint")
	_check(is_equal_approx(p.walk_speed, p.WALK_SPEED) and is_equal_approx(p.run_speed, p.SPRINT_SPEED), "third-person walk/sprint speeds are configured (%.2f / %.2f m/s)" % [p.walk_speed, p.run_speed])
	_check(p.walk_speed < p.run_speed * 0.5, "walk speed is clearly slower than sprint")
	_check(not p.continious_run, "sprint is hold-to-run, not a sticky toggle")
	_check(is_equal_approx(p.in_air_move_speed[0].sample(5.0), p.WALK_SPEED) and is_equal_approx(p.in_air_move_speed[1].sample(5.0), p.SPRINT_SPEED), "in-air control targets walk/sprint speed (no jump boost)")
	Input.action_press("play_char_move_forward_action")
	for i in 40:
		await get_tree().physics_frame
	var walk_spd := _speed(p)
	_check(String(p.state_machine.curr_state_name) == "Walk", "forward without Shift enters Walk (got %s)" % str(p.state_machine.curr_state_name))
	_check(absf(walk_spd - p.WALK_SPEED) < 0.2, "third-person walk speed %.2f m/s matches WALK_SPEED (%.2f)" % [walk_spd, p.WALK_SPEED])
	_check(p._bot_visual != null and absf(p._bot_visual.speed - walk_spd) < 0.05, "bot visual is driven at walking speed")
	Input.action_press("play_char_run_action")
	for i in 40:
		await get_tree().physics_frame
	var sprint_spd := _speed(p)
	_check(String(p.state_machine.curr_state_name) == "Run", "holding Shift enters Run (got %s)" % str(p.state_machine.curr_state_name))
	_check(absf(sprint_spd - p.SPRINT_SPEED) < 0.2, "third-person sprint speed %.2f m/s matches SPRINT_SPEED (%.2f)" % [sprint_spd, p.SPRINT_SPEED])
	for i in 15:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Run" and _speed(p) > p.SPRINT_SPEED - 0.2, "holding Shift keeps sprinting without toggling")
	Input.action_release("play_char_run_action")
	for i in 30:
		await get_tree().physics_frame
	var walk_again := _speed(p)
	_check(String(p.state_machine.curr_state_name) == "Walk", "releasing Shift returns to Walk (got %s)" % str(p.state_machine.curr_state_name))
	_check(absf(walk_again - p.WALK_SPEED) < 0.2, "speed falls back to walk speed %.2f m/s" % walk_again)
	for i in 20:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Walk", "walk stays Walk after Shift release (no sticky run)")
	Input.action_release("play_char_move_forward_action")
	for i in 30:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Idle" and _speed(p) < 0.1, "stopping movement returns to Idle")
	# Shift held from Idle starts sprinting as soon as forward is pressed.
	p.global_position = Vector3(0, 0.1, 9.0)
	p.velocity = Vector3.ZERO
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_press("play_char_run_action")
	for i in 3:
		await get_tree().physics_frame
	Input.action_press("play_char_move_forward_action")
	for i in 45:
		await get_tree().physics_frame
	var idle_sprint := _speed(p)
	_check(String(p.state_machine.curr_state_name) == "Run" and absf(idle_sprint - p.SPRINT_SPEED) < 0.2, "holding Shift from Idle starts sprinting (state %s, %.2f m/s)" % [str(p.state_machine.curr_state_name), idle_sprint])
	Input.action_release("play_char_move_forward_action")
	Input.action_release("play_char_run_action")
	for i in 30:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Idle", "returns to Idle after sprinting")

	# Upgrade checks (template-inspired TPS features): vertical look range,
	# aim-mode sprint block + slower walk + zoom, ADS crosshair, Z shoulder swap.
	_check(p.cam_holder.max_limit_x >= 45.0 and p.cam_holder.min_limit_x <= -60.0, "third-person camera has a usable vertical look range (%.0f up / %.0f down)" % [p.cam_holder.max_limit_x, p.cam_holder.min_limit_x])
	_check(_has_key("play_char_aim_cam_side_action", KEY_Z), "Z is bound to the shoulder-swap action")
	p.global_position = Vector3(0, 0.05, 9.0)
	p.velocity = Vector3.ZERO
	for i in 3:
		await get_tree().physics_frame
	Input.action_press("play_char_move_forward_action")
	Input.action_press("play_char_run_action")
	for i in 35:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Run" and _speed(p) > p.SPRINT_SPEED - 0.3, "sprinting before aiming (state %s, %.2f m/s)" % [str(p.state_machine.curr_state_name), _speed(p)])
	Input.action_press("aim")
	for i in 60:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Walk", "aiming while holding Shift drops sprint to Walk (got %s)" % str(p.state_machine.curr_state_name))
	_check(p.sprint_blocked and p.cam_holder.cam_aimed and p.ads_blend > 0.8, "RMB enters aim mode, blocks sprint and blends ADS")
	var aim_spd := _speed(p)
	_check(absf(aim_spd - p.AIM_WALK_SPEED) < 0.15, "aiming walk speed %.2f m/s matches AIM_WALK_SPEED (%.2f)" % [aim_spd, p.AIM_WALK_SPEED])
	_check(absf(p.camera.fov - p.AIM_FOV) < 1.5, "aiming zooms the camera to AIM_FOV (%.1f, base %.1f)" % [p.camera.fov, p.base_fov])
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.hud.ads_blend > 0.5, "HUD crosshair receives the ADS blend")
	Input.action_release("aim")
	for i in 45:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Run" and _speed(p) > p.SPRINT_SPEED - 0.3, "releasing RMB resumes sprint while Shift is held (state %s, %.2f m/s)" % [str(p.state_machine.curr_state_name), _speed(p)])
	Input.action_release("play_char_run_action")
	Input.action_release("play_char_move_forward_action")
	for i in 35:
		await get_tree().physics_frame
	_check(String(p.state_machine.curr_state_name) == "Idle" and _speed(p) < 0.1, "returns to Idle after aim/sprint test")
	# Z camera shoulder side mirrors the over-the-shoulder offset.
	var arm_side_before: float = p.cam_holder.spring_arm.position.x
	p.cam_holder.aim_cam_pos_side = false
	for i in 25:
		await get_tree().process_frame
	_check(arm_side_before > 0.0 and p.cam_holder.spring_arm.position.x < 0.0, "shoulder swap mirrors the camera offset (%.2f -> %.2f)" % [arm_side_before, p.cam_holder.spring_arm.position.x])
	p.cam_holder.aim_cam_pos_side = true
	for i in 25:
		await get_tree().process_frame

	# Weapons still work: spawn a person and fire the rifle.
	p.global_position = Vector3(0, 0.05, 9.0)
	p.velocity = Vector3.ZERO
	await get_tree().physics_frame
	var person = main.spawn_in_front()
	await get_tree().physics_frame
	p.fire_cd = 0.0
	p._switch_t = 0.0
	var ammo_before: int = p.ammo
	p._try_fire()
	_check(p.ammo == ammo_before - 1, "third-person rifle consumes ammo")
	_check(is_instance_valid(person), "third-person mode can spawn a person")
	# Firing kicks the view; the kick recovers to center.
	for i in 2:
		await get_tree().process_frame
	_check(p.camera.rotation.x > 0.0, "firing kicks the third-person camera upward (%.3f rad)" % p.camera.rotation.x)
	for i in 90:
		await get_tree().process_frame
	_check(absf(p.camera.rotation.x) < 0.001, "camera recoil kick recovers to center (%.4f rad)" % p.camera.rotation.x)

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
