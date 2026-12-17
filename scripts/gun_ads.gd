extends Node
## Optional AKM aim-down-sights add-on. Attach as child of Player.
## Runs after Player's normal viewmodel update; no changes to existing weapon model.
@export var enabled := true
@export var aim_fov := 60.0
@export var aim_speed := 12.0
# ADS pose derived from the AKM mesh's own iron sights, not eyeballed:
#  - rear sight notch: model (0, 0.136, -0.076)
#  - front sight post top: model (0, 0.136, 0.310)
# The model is rotated 180° about Y (muzzle -Z), scaled 0.72 and offset
# (-0.005, 0, -0.12) inside gun_root, so both sights sit at gun_root local
# (-0.005, 0.09792) and the sight line is already parallel to -Z.
# Removing the hip-fire rotation.y of -1.5° and placing gun_root at
# (0.005, -0.09792, -0.18) puts the whole sight line on the camera's forward
# axis through screen centre. sight_offset = target - GUN_BASE (0.24,-0.24,-0.42).
@export var sight_offset := Vector3(-0.235, 0.14208, 0.24)
@export var aimed_spread_multiplier := 0.55
var player: CharacterBody3D
var blend := 0.0
var base_fov := 82.0

func _ready() -> void:
	# Run after Player._process so the ADS offset is added on top of the
	# freshly reset gun_root position (base + recoil kick) each frame.
	process_priority = 10
	player = get_parent() as CharacterBody3D
	if player == null:
		push_warning("gun_ads.gd must be a child of Player")
		set_process(false)
		return
	if player.camera:
		base_fov = player.camera.fov
	if not InputMap.has_action("aim"):
		InputMap.add_action("aim")
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTON_RIGHT
		InputMap.action_add_event("aim", mouse)

func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player) or not player.camera or not player.gun_root:
		return
	var aiming: bool = enabled and int(player.weapon) != 2 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and Input.is_action_pressed("aim") and not player.reloading
	blend = move_toward(blend, 1.0 if aiming else 0.0, delta * aim_speed)
	var t := blend * blend * (3.0 - 2.0 * blend)
	player.camera.fov = lerpf(base_fov, aim_fov, t)
	player.gun_root.position += player.sight_offset * t
	player.gun_root.rotation.y = lerpf(deg_to_rad(-1.5), 0.0, t)
	player.aim_spread_scale = lerpf(1.0, aimed_spread_multiplier, t)
