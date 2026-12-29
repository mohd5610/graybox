extends Node
## Core settings autoload: persists player/display preferences in user://settings.cfg
## and applies them live. Shared by the menu, sandbox and (later) every mode.
## Also owns the default input map so every mode reads the same actions.

signal changed(key: String, value)

var config_path := "user://settings.cfg"
const CONFIG_VERSION := 3
const SAVE_DELAY := 0.25

const DEFAULTS := {
	"mouse_sensitivity": 0.0022,
	"fov": 82.0,
	"master_volume": 0.85,
	"fullscreen": false,
	"vsync": true,
	"voxel_graphics": true,
	"voxel_quality": 1,
	"gore_level": 3,
	"ai_on": true,
	"show_hints": true,
	"show_crosshair": true,
	"show_fps": false,
}

const RANGES := {
	"mouse_sensitivity": [0.0002, 0.02],
	"fov": [60.0, 120.0],
	"master_volume": [0.0, 1.0],
	"gore_level": [0, 3],
	"voxel_quality": [0, 2],
}

## Render resolutions for the VOXEL GRAPHICS setting (1/2, 1/3, 1/4).
const VOXEL_SCALES := [0.5, 0.3333, 0.25]

var values: Dictionary = {}
var _dirty := false
var _save_t := 0.0


func _ready() -> void:
	# Settings must keep working while the tree is paused (pause menu sliders).
	process_mode = Node.PROCESS_MODE_ALWAYS
	values = DEFAULTS.duplicate()
	_register_input_actions()
	_load()
	apply_all()


func _process(delta: float) -> void:
	if not _dirty:
		return
	_save_t -= delta
	if _save_t <= 0.0:
		save()


func _exit_tree() -> void:
	flush()


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(config_path) != OK:
		return
	var ver := int(cfg.get_value("meta", "version", 0))
	for key in DEFAULTS:
		var v = cfg.get_value("settings", key, DEFAULTS[key])
		# Guard against a hand-edited or corrupted config file.
		if typeof(v) != typeof(DEFAULTS[key]):
			if typeof(DEFAULTS[key]) == TYPE_FLOAT and typeof(v) == TYPE_INT:
				v = float(v)
			else:
				v = DEFAULTS[key]
		values[key] = _sanitize(key, v)
	# v3 introduced the ULTRA gore tier: move old EXTREME configs up once
	if ver < CONFIG_VERSION and int(values.get("gore_level", 0)) == 2:
		values["gore_level"] = 3
		_dirty = true
		_save_t = SAVE_DELAY


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("meta", "version", CONFIG_VERSION)
	for key in values:
		cfg.set_value("settings", key, values[key])
	var err := cfg.save(config_path)
	if err != OK:
		push_warning("Settings: failed to save %s (%s)" % [config_path, error_string(err)])
	_dirty = false
	_save_t = 0.0


## Write pending changes now. Safe to call at shutdown or when leaving a screen.
func flush() -> void:
	if _dirty:
		save()


func get_value(key: String):
	return values.get(key, DEFAULTS.get(key))


func set_value(key: String, value, write := true) -> void:
	if not DEFAULTS.has(key):
		return
	value = _sanitize(key, value)
	if values.get(key) == value:
		return
	values[key] = value
	_apply(key, value)
	changed.emit(key, value)
	if write:
		# Sliders fire every tick: batch disk writes instead of saving per change.
		_dirty = true
		_save_t = SAVE_DELAY


func reset_defaults() -> void:
	for key in DEFAULTS:
		set_value(key, DEFAULTS[key], false)
	apply_all()
	save()


func apply_all() -> void:
	for key in DEFAULTS:
		_apply(key, values.get(key, DEFAULTS[key]))


## Keep numeric types stable and reject hand-edited or out-of-range values.
func _sanitize(key: String, value):
	var kind := typeof(DEFAULTS[key])
	if kind == TYPE_FLOAT:
		value = float(value)
		if not is_finite(value):
			value = float(DEFAULTS[key])
		if RANGES.has(key):
			value = clampf(value, float(RANGES[key][0]), float(RANGES[key][1]))
	elif kind == TYPE_BOOL:
		value = bool(value)
	elif kind == TYPE_INT:
		value = int(value)
		if RANGES.has(key):
			value = clampi(value, int(RANGES[key][0]), int(RANGES[key][1]))
	return value


func _apply(key: String, value) -> void:
	match key:
		"master_volume":
			var bus := AudioServer.get_bus_index("Master")
			if bus >= 0:
				var v := clampf(float(value), 0.0, 1.0)
				AudioServer.set_bus_mute(bus, v <= 0.001)
				AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(v, 0.001)))
		"fullscreen":
			if DisplayServer.get_name() != "headless":
				var full_on := DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
				if bool(value) != full_on:
					DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if bool(value) else DisplayServer.WINDOW_MODE_WINDOWED)
		"vsync":
			if DisplayServer.get_name() != "headless":
				var vsync_on := DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
				if bool(value) != vsync_on:
					DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(value) else DisplayServer.VSYNC_DISABLED)
		"voxel_graphics":
			_apply_voxel(bool(value))
		"voxel_quality":
			if bool(values.get("voxel_graphics", true)):
				_apply_voxel(true)
		"gore_level":
			var gore := get_node_or_null("/root/Gore")
			if gore != null:
				gore.level = clampi(int(value), 0, 3)


## VOXEL graphics: renders the 3D scene at a third of the resolution and scales
## it up with nearest-neighbor filtering, so the world breaks into chunky blocks
## while the HUD and menus stay sharp.
func _apply_voxel(on: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var vp := get_viewport()
	if vp == null:
		return
	if on:
		var q := clampi(int(values.get("voxel_quality", 1)), 0, VOXEL_SCALES.size() - 1)
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_NEAREST
		vp.scaling_3d_scale = float(VOXEL_SCALES[q])
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 1.0


# ---------------------------------------------------------------- input map

func _register_input_actions() -> void:
	_register_key_action("move_forward", [KEY_W])
	_register_key_action("move_back", [KEY_S])
	_register_key_action("move_left", [KEY_A])
	_register_key_action("move_right", [KEY_D])
	_register_key_action("jump", [KEY_SPACE])
	_register_key_action("sprint", [KEY_SHIFT])
	_register_key_action("reload", [KEY_R])
	_register_key_action("fly", [KEY_N])
	_register_key_action("fly_down", [KEY_CTRL])
	_register_key_action("crouch", [KEY_CTRL])
	_register_mouse_action("fire", MOUSE_BUTTON_LEFT)
	_register_mouse_action("aim", MOUSE_BUTTON_RIGHT)
	_register_key_action("weapon_1", [KEY_1])
	_register_key_action("weapon_2", [KEY_2])
	_register_key_action("weapon_3", [KEY_3])
	_register_key_action("pause", [KEY_ESCAPE])
	_register_key_action("spawn_person", [KEY_G])
	_register_key_action("clear_people", [KEY_X])
	_register_key_action("clean_blood", [KEY_C])
	_register_key_action("cycle_gore", [KEY_B])
	_register_key_action("toggle_ai", [KEY_T])
	_register_key_action("xray", [KEY_H])
	_register_key_action("revive", [KEY_F])
	# V is the quick third-person toggle; F5 stays as an alias.
	_register_key_action("toggle_view", [KEY_V, KEY_F5])
	# Third-person controller (addons/JehenoThirdPersonController) actions.
	# Kept as their own play_char_* set so the addon's input checker accepts
	# them and so keys like G/B/T/V/CTRL stay free for GRAYBOX's own sandbox
	# actions. The mouse-release action has no events: GRAYBOX owns mouse
	# capture and the pause menu, and the addon's aim toggle is overridden by
	# the hold-to-aim logic in scripts/player_tp.gd.
	_register_key_action("play_char_move_forward_action", [KEY_W, KEY_UP])
	_register_key_action("play_char_move_backward_action", [KEY_S, KEY_DOWN])
	_register_key_action("play_char_move_left_action", [KEY_A, KEY_LEFT])
	_register_key_action("play_char_move_right_action", [KEY_D, KEY_RIGHT])
	_register_key_action("play_char_run_action", [KEY_SHIFT])
	_register_key_action("play_char_jump_action", [KEY_SPACE])
	if not InputMap.has_action("play_char_mouse_mode_action"):
		InputMap.add_action("play_char_mouse_mode_action", 0.2)
	_register_mouse_action("play_char_aim_cam_action", MOUSE_BUTTON_RIGHT)
	_register_key_action("play_char_aim_cam_side_action", [KEY_Z])
	_register_mouse_action("play_char_cam_zoom_in_action", MOUSE_BUTTON_WHEEL_UP)
	_register_mouse_action("play_char_cam_zoom_out_action", MOUSE_BUTTON_WHEEL_DOWN)
	_register_key_action("play_char_change_cam_collision_action", [KEY_P])


func _register_key_action(action: String, keys: Array) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for key in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = key
		InputMap.action_add_event(action, ev)


func _register_mouse_action(action: String, button: int) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	InputMap.action_add_event(action, ev)
