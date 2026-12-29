extends Node
## Core contract smoke test. Run with:
##   godot --headless --path . -- --core-smoke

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

func _press_esc() -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.physical_keycode = KEY_ESCAPE
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame

func _run() -> void:
	await get_tree().process_frame
	await get_tree().process_frame

	# Point autosave at a temp file so an aborted run can never clobber the
	# player's real settings.
	var real_config_path: String = Settings.config_path
	var test_config_path := "user://settings_smoke_test.cfg"
	Settings.config_path = test_config_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(test_config_path))

	# 1) Input actions are owned by the core and registered before any mode runs.
	var actions := [
		"move_forward", "move_back", "move_left", "move_right", "jump",
		"sprint", "reload", "fire", "aim", "fly", "fly_down", "crouch",
		"weapon_1", "weapon_2", "weapon_3", "pause", "spawn_person",
		"clear_people", "clean_blood", "cycle_gore", "toggle_ai",
	]
	var missing: Array = []
	for action in actions:
		if not InputMap.has_action(action) or InputMap.action_get_events(action).is_empty():
			missing.append(action)
	_check(missing.is_empty(), "core input map registers every action (missing: %s)" % str(missing))

	# 2) Settings is the single source of truth for gore level and AI.
	var saved_values: Dictionary = Settings.values.duplicate()
	var saved_ai: bool = main.ai_on
	Settings.set_value("gore_level", 0, false)
	_check(Gore.level == 0, "Settings gore_level drives Gore.level (0)")
	Settings.set_value("gore_level", 3, false)
	_check(Gore.level == 3, "Settings gore_level drives Gore.level (3, ULTRA)")
	Settings.set_value("fov", 500.0, false)
	_check(is_equal_approx(float(Settings.get_value("fov")), 120.0), "Settings clamps out-of-range values")
	Settings.set_value("gore_level", 9, false)
	_check(Gore.level == 3, "Settings clamps gore_level to its range")

	var person = main.people[0] if main.people.size() > 0 else null
	Settings.set_value("ai_on", false, false)
	_check(not main.ai_on and person != null and not person.ai_enabled, "Settings ai_on drives main and live people (off)")
	Settings.set_value("ai_on", true, false)
	_check(main.ai_on and person != null and person.ai_enabled, "Settings ai_on drives main and live people (on)")

	# 3) Slider changes are batched and still reach disk after the delay.
	Settings.set_value("gore_level", 1, true)
	_check(Settings._dirty, "setting a value marks the config dirty")
	await get_tree().create_timer(Settings.SAVE_DELAY + 0.2).timeout
	_check(not Settings._dirty, "debounced autosave flushes the config")
	var cfg := ConfigFile.new()
	var loaded := cfg.load(test_config_path) == OK
	_check(loaded and int(cfg.get_value("meta", "version", 0)) == Settings.CONFIG_VERSION, "saved config carries the schema version")
	_check(int(cfg.get_value("settings", "gore_level", -1)) == 1, "debounced save writes the latest value")

	# Restore whatever the player had before this test ran.
	for key in saved_values:
		Settings.set_value(key, saved_values[key], false)
	for key in Settings.DEFAULTS:
		if not saved_values.has(key):
			Settings.set_value(key, Settings.DEFAULTS[key], false)
	Settings._dirty = false
	Settings._save_t = 0.0
	DirAccess.remove_absolute(ProjectSettings.globalize_path(test_config_path))
	Settings.config_path = real_config_path
	main.ai_on = saved_ai
	for p in main.people:
		if is_instance_valid(p):
			p.set_ai(saved_ai)

	# 4) Sandbox pause freezes the tree and the shared effect services together.
	main.pause_game()
	await get_tree().process_frame
	_check(main.paused and get_tree().paused, "sandbox pause freezes the scene tree")
	_check(Gore.process_mode == Node.PROCESS_MODE_DISABLED and FX.process_mode == Node.PROCESS_MODE_DISABLED, "sandbox pause freezes FX and Gore")
	main.resume_game()
	await get_tree().process_frame
	_check(not main.paused and not get_tree().paused, "sandbox resume restores the scene tree")
	_check(Gore.process_mode == Node.PROCESS_MODE_ALWAYS and FX.process_mode == Node.PROCESS_MODE_ALWAYS, "sandbox resume restores FX and Gore")

	# 4b) ESC through the real input pipeline must not be swallowed after resuming.
	if not is_instance_valid(main.game_ui):
		main._build_game_ui()
	main.game_ui.hide_menu()
	await _press_esc()
	_check(main.paused and get_tree().paused and main.game_ui._page == "pause", "ESC pauses the sandbox through input")
	await _press_esc()
	_check(not main.paused and not get_tree().paused, "ESC resumes the sandbox through input")
	await _press_esc()
	_check(main.paused and get_tree().paused, "ESC pauses the sandbox again after resuming")
	main.resume_game()
	await get_tree().process_frame

	# 5) War follows the same mode contract: pause through core effects and route
	#    menu requests through the host instead of reaching for the parent.
	main._start_war()
	await get_tree().process_frame
	var battle = main.war_mode
	_check(main.current_mode == "war" and is_instance_valid(battle), "host starts War mode")
	_check(battle.has_method("set_paused") and battle.has_method("close") and battle.has_signal("menu_requested"), "War exposes the core mode contract")
	battle.set_paused(true)
	_check(battle.paused and Gore.process_mode == Node.PROCESS_MODE_DISABLED and FX.process_mode == Node.PROCESS_MODE_DISABLED, "War pause freezes its sim and shared effects")
	battle.set_paused(false)
	_check(not battle.paused and Gore.process_mode == Node.PROCESS_MODE_ALWAYS and FX.process_mode == Node.PROCESS_MODE_ALWAYS, "War resume restores shared effects")
	battle.request_menu()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(main.current_mode == "menu" and not is_instance_valid(main.war_mode), "War menu_requested returns to the host menu cleanly")

	# 6) War ESC opens the menu when nothing is armed or open.
	main._start_war()
	await get_tree().process_frame
	await _press_esc()
	_check(main.current_mode == "menu" and not is_instance_valid(main.war_mode), "War ESC returns to the host menu when nothing is armed")

	print("CORE SMOKE TEST: %d failure(s)" % failures)
	get_tree().quit(1 if failures > 0 else 0)
