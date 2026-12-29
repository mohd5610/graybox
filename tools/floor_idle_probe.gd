extends Node3D
## Probe: a body shot in the thigh and pelvis, watched every second, to see what
## it is actually doing while it is "down". Used to understand the smoke test
## "a downed person doesn't lie frozen", which only looks at the state name.
##
##   godot --headless --path . --fixed-fps 60 res://tools/floor_idle_probe.tscn -- seed

const PERSON := preload("res://scripts/dummy/dummy.gd")

var body
var t := 0.0
var f := 0
var _last_pos := Vector3.ZERO
var _down_run := 0
var _longest := 0
var _picks: Array = []

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	seed(int(args[0]) if args.size() > 0 else 1)
	var fb := StaticBody3D.new()
	add_child(fb)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 0.5, 200)
	col.shape = bs
	col.position.y = -0.25
	fb.add_child(col)

	body = PERSON.new()
	add_child(body)
	body.position = Vector3(-2.0, 0.0, 2.0)
	body.ai_enabled = false
	body.traits.kneel = 0.0
	body.traits.knock = 1.0
	body.bleed_mult = 0.0
	body.take_hit("thigh_r", body.parts["thigh_r"].global_position, Vector3(0, 0, -1), 40.0)
	body.take_hit("pelvis", body.parts["pelvis"].global_position, Vector3(0, 0, -1), 60.0)
	_last_pos = body.global_position

func _physics_process(delta: float) -> void:
	t += delta
	f += 1
	if body.state == "down":
		_down_run += 1
		_longest = maxi(_longest, _down_run)
	else:
		_down_run = 0
	if f % 60 == 0:
		var moved: float = body.global_position.distance_to(_last_pos)
		_last_pos = body.global_position
		print("PROBE t=%.0f state=%s phys=%.1f rest=%.2f kind=%s roll=%.2f next=%.1f tries=%d moved=%.3f" % [
			t, body.state, body._phys_t, body._rest_t, body._floor_kind, body._roll_t,
			body._floor_next, body._getup_tries, moved])
	if t > 30.0 or body.state == "idle":
		print("PROBE_RESULT longest_down=%.1f s" % (_longest / 60.0))
		get_tree().quit()
