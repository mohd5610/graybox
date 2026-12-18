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

func _run() -> void:
	await get_tree().process_frame
	get_viewport().size = Vector2i(1280, 720)
	var war = main.war_mode
	_check(main.current_mode == "war", "war mode opens without the FPS player")
	_check(war.units.is_empty() and not war.is_running, "the battle waits for the first spawned unit")

	main._spawn_war_units("blue", "rifle", 5)
	main._spawn_war_units("red", "shotgun", 1)
	_check(war.units.size() == 6 and war.is_running, "team and weapon spawn controls add units and start the battle")
	_check(war._living_count("blue") == 5 and war._living_count("red") == 1, "blue and red teams are tracked separately")
	_check(war.units[0].weapon == "rifle" and war.units[5].weapon == "shotgun", "riflemen and shotgunners receive the selected weapon")

	var selected_unit = war.units[0]
	var unit_screen_position: Vector2 = war.camera.unproject_position(selected_unit.global_position + Vector3.UP * 0.85)
	war._handle_world_click(unit_screen_position)
	_check(war.selected_units.has(selected_unit), "clicking a unit selects it")
	var move_screen_position: Vector2 = war.camera.unproject_position(Vector3.ZERO)
	war._handle_world_click(move_screen_position)
	_check(selected_unit.manual_goal_active, "clicking the ground assigns the selected unit a move order")

	var ui = main.game_ui
	ui._order_buttons["flank"].pressed.emit()
	_check(war.current_order == "flank", "flank is available as a unit order")
	ui._team_buttons["red"].pressed.emit()
	ui._batch_buttons[5].pressed.emit()
	var units_before_batch: int = war.units.size()
	ui._spawn_buttons[0].pressed.emit()
	_check(war.units.size() == units_before_batch + 5 and war.units.back().team == "red", "team and 5x buttons control infantry spawning")

	ui._speed_buttons[0.5].pressed.emit()
	_check(is_equal_approx(war.game_speed, 0.5), "half-speed simulation is selectable")
	ui._pause_button.pressed.emit()
	var paused_position: Vector3 = war.units[0].global_position
	for _frame in 6:
		await get_tree().process_frame
	_check(war.units[0].global_position.is_equal_approx(paused_position), "pausing stops unit movement")
	ui._pause_button.pressed.emit()
	ui._speed_buttons[2.0].pressed.emit()
	_check(is_equal_approx(war.game_speed, 2.0), "double-speed simulation is selectable")
	ui._speed_buttons[1.0].pressed.emit()

	var shooter = war.units[0]
	var target = war.units[5]
	target.global_position = shooter.global_position + Vector3(0.0, 0.0, -4.0)
	var old_health: float = target.health
	_check(war.fire_unit(shooter, target), "weapons create moving projectile and tracer effects")
	for _frame in 20:
		await get_tree().process_frame
	_check(target.health < old_health, "a projectile applies damage when it reaches its target")
	target.take_damage(1000.0)
	_check(target.dead and war.casualties == 1, "eliminations increment total casualties")

	war.spawn_units("blue", "rifle", 1)
	war.spawn_units("red", "shotgun", 1)
	var advancing_blue = war.units[-2]
	var advancing_red = war.units[-1]
	advancing_blue.global_position = Vector3(-1.0, 0.0, -1.0)
	advancing_red.global_position = Vector3(1.0, 0.0, -1.0)
	for _frame in 150:
		await get_tree().process_frame
	_check(war.casualties > 1, "opposing infantry autonomously engage and eliminate each other")

	print("WAR SMOKE TEST: %d failure(s)" % failures)
	get_tree().quit(1 if failures > 0 else 0)
