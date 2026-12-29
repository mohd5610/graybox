extends Node
## Front-end flow smoke test. Run with:
##   godot --headless --path . -- --menu-smoke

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

func _find_named(root: Node, target: String) -> Node:
	if root.name == target:
		return root
	for child in root.get_children():
		var found := _find_named(child, target)
		if found != null:
			return found
	return null

func _press(text: String) -> bool:
	var button := _find_button(main, text)
	if button == null:
		_check(false, "menu contains button: " + text.replace("\n", " / "))
		return false
	button.pressed.emit()
	return true

func _press_map_card() -> bool:
	var card := _find_named(main.game_ui, "MapCard") as Button
	if card == null:
		_check(false, "map picker contains the Gray Box card")
		return false
	card.pressed.emit()
	return true

func _run() -> void:
	get_viewport().size = Vector2i(1280, 720)
	_check(main.game_ui._page == "title", "the first screen is the title menu")
	_press("PLAY")
	_check(main.game_ui._page == "modes", "Play opens the mode selection")
	_press("BACK")
	_check(main.game_ui._page == "title", "Back returns to the title menu")

	_press("PLAY")
	_press("SANDBOX")
	_check(main.game_ui._page == "maps", "Sandbox opens the map picker")
	_press("BACK")
	_check(main.game_ui._page == "modes", "Back from the map picker returns to mode selection")
	_press("SANDBOX")
	_press_map_card()
	await get_tree().process_frame
	_check(main.current_mode == "sandbox" and is_instance_valid(main.player), "the Gray Box card starts the sandbox")
	_check(main.player.camera.current, "sandbox transition activates the first-person camera")
	_check(not main.game_ui.visible, "the menu hides while the sandbox runs")

	main.return_to_menu()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.current_mode == "menu" and main.game_ui.visible, "returning to the menu shows the title screen")
	_check(main.game_ui._page == "title", "the title page is reset after leaving a mode")

	_press("PLAY")
	_press("WAR")
	_check(main.game_ui._page == "maps", "War opens the map picker")
	_press_map_card()
	await get_tree().process_frame
	_check(main.current_mode == "war" and is_instance_valid(main.war_mode), "the Gray Box card starts War")
	_check(is_instance_valid(main.war_mode.hud), "War builds its HUD")
	_check(not main.war_mode.sim.running, "War waits for units to be spawned")
	_check(not main.game_ui.visible, "the menu is hidden while War runs")
	_press("MENU")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.current_mode == "menu" and main.game_ui.visible, "the War HUD MENU button returns to the main menu")
	_check(not is_instance_valid(main.war_mode), "leaving War frees the battle scene")

	# a second run through the front end must work from a clean menu state
	_press("PLAY")
	_press("SANDBOX")
	_press_map_card()
	await get_tree().process_frame
	_check(main.current_mode == "sandbox" and is_instance_valid(main.player) and main.player.camera.current, "the sandbox restarts cleanly after War")

	print("MENU SMOKE TEST: %d failure(s)" % failures)
	get_tree().quit(1 if failures > 0 else 0)
