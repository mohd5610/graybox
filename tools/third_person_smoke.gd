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
	_check(_press("THIRD PERSON"), "mode select has a THIRD PERSON button")
	_check(main.game_ui._page == "maps", "Third Person opens the map picker")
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
	_check(main.current_mode == "sandbox", "Third Person starts the sandbox mode")
	_check(main.third_person, "main is in third-person mode")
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

	# Pause-menu button toggles back to first person and then to third person.
	main.pause_game()
	await get_tree().process_frame
	_check(main.game_ui._page == "pause", "ESC/pause shows pause menu")
	var toggle := main.game_ui.find_child("ViewToggle", true, false) as Button
	_check(toggle != null and toggle.text == "3RD PERSON: ON", "pause menu shows 3RD PERSON: ON while in third person")
	if toggle != null:
		toggle.pressed.emit()
		await get_tree().process_frame
		_check(not main.third_person, "pause button switches back to first person")
		_check(is_instance_valid(main.player) and String(main.player.get_script().resource_path).ends_with("player.gd"), "first-person player restored")
		_check(toggle.text == "3RD PERSON: OFF", "pause button label updates to OFF")
		toggle.pressed.emit()
		await get_tree().process_frame
		_check(main.third_person, "pause button switches to third person again")
		_check(is_instance_valid(main.player) and String(main.player.get_script().resource_path).ends_with("player_tp.gd"), "third-person player restored")
		_check(toggle.text == "3RD PERSON: ON", "pause button label updates to ON")
	main.resume_game()
	await get_tree().process_frame

	# V quick toggle through the input pipeline (primary key).
	var ev := InputEventKey.new()
	ev.keycode = KEY_V
	ev.physical_keycode = KEY_V
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not main.third_person, "V toggles third person -> first person")
	_check(is_instance_valid(main.player) and not main.player.flying, "V does not toggle fly mode in first person")
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.third_person, "V toggles first person -> third person")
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
