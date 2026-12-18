extends Node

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
	var button := _find_button(main.game_ui, text)
	if button == null:
		_check(false, "menu contains button: " + text.replace("\n", " / "))
		return false
	button.pressed.emit()
	return true

func _run() -> void:
	get_viewport().size = Vector2i(1280, 720)
	_check(main.game_ui._page == "start", "the first screen is the Play menu")
	_press("PLAY")
	_check(main.game_ui._page == "modes", "Play opens the mode selection")
	_press("SANDBOX\nExplore, spawn and experiment")
	_check(main.game_ui._page == "maps", "Sandbox opens the map picker")
	_press("PLAY GRAYBOX")
	_check(main.current_mode == "sandbox" and is_instance_valid(main.player), "the Graybox map starts the existing sandbox")
	_check(main.player.camera.current, "sandbox transition activates the first-person camera")

	main._return_to_menu()
	await get_tree().process_frame
	_press("PLAY")
	_press("WAR\nCommand blue and red infantry")
	_check(main.current_mode == "war" and is_instance_valid(main.war_mode), "War opens directly without a separate start button")
	_check(not main.war_mode.is_running, "war waits for units to be spawned")
	_press("MENU")
	_check(main.current_mode == "menu", "the war HUD returns to the main menu")

	print("MENU SMOKE TEST: %d failure(s)" % failures)
	get_tree().quit(1 if failures > 0 else 0)
