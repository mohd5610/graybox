extends Node3D
## The player's own soldier standing in the map. It uses the same Rthro body as
## the battle units, walks with the same procedural animation, and simply
## follows the simulation clock so pausing freezes it like everything else.

const SoldierScript = preload("res://scripts/war/war_soldier_view.gd")

## Duck-typed stand-in for a simulation unit: the soldier view only reads these.
class Body:
	var team = "blue"
	var key = "ak47_soldier"
	var seed = 0.0
	var anim_t = 0.0
	var walk = 0.0
	var target = null
	var muzzle_t = 0.0
	var dead = false
	var death_t = 0.0
	var hit_t = -10.0
	var hit_dir = Vector3.ZERO
	var yaw = 0.0
	var prev_yaw = 0.0
	var pos = Vector3.ZERO
	var prev_pos = Vector3.ZERO
	var aim = 0.0
	var fall_dir = Vector3.FORWARD
	var corpse_slot = -1
	var death_style = 0
	# the view reads wounds and posture; the avatar just stays whole
	var hits = 0
	var arm_hits = 0
	var leg_hits = 0
	var arm_hurt = 0.0
	var leg_hurt = 0.0
	var arm_side = "r"
	var wounded = false
	var crouch = 0.0
	var crawl = 0.0
	var hit_zone = ""
	var mag = 30
	var ammo = 30
	var reload_t = 0.0
	var reload_dur = 2.1
	var role = "assault"
	var bound_t = 0.0
	var bound_move = true

var body
var view
var pos = Vector3.ZERO
var yaw = 0.0
var _yaw_start = 0.0
var _moving = 0.0

func setup(at: Vector3, team = "blue") -> void:
	body = Body.new()
	body.team = team
	body.seed = 0.0
	body.pos = at
	body.prev_pos = at
	pos = at
	view = SoldierScript.new()
	add_child(view)
	view.setup(body)
	view.sync(1.0, 8.0, false, 0.0)

func place(p: Vector3) -> void:
	pos = p
	body.pos = p
	body.prev_pos = p

## Advance the walk cycle and face `face_yaw`. Called once per simulated tick.
func advance(dt: float, moved: bool, face_yaw: float) -> void:
	body.prev_pos = body.pos
	body.pos = pos
	body.anim_t += dt
	body.prev_yaw = body.yaw
	var diff = wrapf(face_yaw - body.yaw, -PI, PI)
	body.yaw = wrapf(body.yaw + clampf(diff, -12.0 * dt, 12.0 * dt), -PI, PI)
	yaw = body.yaw
	_moving = lerpf(_moving, 1.0 if moved else 0.0, minf(1.0, dt * 9.0))
	body.walk = _moving
	view.sync(1.0, 8.0, false, body.anim_t)
