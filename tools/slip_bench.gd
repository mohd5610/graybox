extends Node3D
## Blood-slick footing bench.
##
##   godot --headless --path . res://tools/slip_bench.tscn [-- seed]
##
## Walks one body over a clean floor, then over a pool of fresh blood, and
## checks:
##   * nothing slips on a dry floor (the slip code has to be invisible normally)
##   * fresh blood there reads as low grip, and dry floor as full grip
##   * feet actually go out from under a body crossing the blood
##   * the body reacts to it (balance arms come up) and stays physical: no NaN,
##     no explosion, no falling through the floor, and it does not die
##
## The pool is written straight into the gore blood list because in the game a
## pool of blood on the floor only forms under a body that bled out; the
## bleeding that makes it is covered by the gore tests.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const WALK := Vector3(1.25, 0.0, 0.0)
const CLEAN_TIME := 3.0
const WET_TIME := 7.0
const NEW_SLIPS := 2           # a body crossing a pool must lose its footing
const MIN_GRIP_DROP := 0.4

var body
var rng := RandomNumberGenerator.new()

var t := 0.0
var t_phase := 0.0
var phase := "clean"
var failures := 0
var checks := 0

var slips_clean := 0
var slips_wet := 0
var slips_at_wet_start := 0
var grip_dry := 1.0
var grip_wet := 1.0
var wet_here := 0.0
var flail_seen := 0.0
var nan_hits := 0
var deepest := 0.0
var fastest := 0.0
var pool := Vector3.ZERO
var _last_pos := Vector3.ZERO
var _move := Vector3(1.0, 0.0, 0.0)

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if args.size() > 0 else 5150

	var floor_body := StaticBody3D.new()
	add_child(floor_body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 0.5, 200)
	col.shape = bs
	col.position.y = -0.25
	floor_body.add_child(col)

	body = PERSON.new()
	add_child(body)
	body.position = Vector3.ZERO
	body.ai_enabled = false
	body.rotation.y = 0.0

func _physics_process(delta: float) -> void:
	t += delta
	t_phase += delta
	_track_motion(delta)
	_watch()
	match phase:
		"clean":
			body.loco.v_des = WALK
			if t_phase > CLEAN_TIME:
				_start_wet()
		"wet":
			body.loco.v_des = WALK
			if t_phase > WET_TIME:
				_finish()
		"done":
			pass

## Which way the body is actually travelling (facing can lag behind it).
func _track_motion(delta: float) -> void:
	if body == null or not is_instance_valid(body):
		return
	var d: Vector3 = body.global_position - _last_pos
	_last_pos = body.global_position
	d.y = 0.0
	if delta > 0.0 and d.length() > 0.004:
		_move = d / delta
	if _move.length() > 0.01:
		_move = _move.normalized()

## Every frame: the body must stay a body, and a slip has to show in its arms.
func _watch() -> void:
	if body == null or not is_instance_valid(body):
		return
	flail_seen = maxf(flail_seen, float(body.loco.slip_t))
	for pname in body.parts:
		var rb = body.parts[pname]
		if not is_instance_valid(rb):
			continue
		var pos: Vector3 = rb.global_position
		if is_nan(pos.x) or is_nan(pos.y) or is_nan(pos.z):
			nan_hits += 1
			continue
		deepest = maxf(deepest, -pos.y)
		fastest = maxf(fastest, (rb.linear_velocity as Vector3).length())

func _start_wet() -> void:
	slips_clean = int(body.loco.slips)
	grip_dry = float(body._ground_grip(body.global_position))
	_check(slips_clean == 0, "dry_floor_never_slips", "slips=%d" % slips_clean)
	_check(grip_dry > 0.99, "dry_floor_has_grip", "grip=%.3f" % grip_dry)

	# a pool in front of the body, where it is about to walk
	pool = body.global_position + _move * 2.2
	pool.y = 0.02
	_put_blood(pool, 1.0)
	grip_wet = float(body._ground_grip(pool))
	wet_here = float(body.gfx.gore.blood_at(pool, 0.14))
	_check(wet_here > 0.5, "blood_reads_wet", "wet=%.2f" % wet_here)
	_check(grip_dry - grip_wet > MIN_GRIP_DROP, "blood_lowers_grip",
		"dry=%.2f wet=%.2f" % [grip_dry, grip_wet])
	slips_at_wet_start = int(body.loco.slips)
	phase = "wet"
	t_phase = 0.0

## Drop a fresh pool of blood on the floor at `pos` in the gore system.
func _put_blood(pos: Vector3, radius: float) -> void:
	var g = body.gfx.gore
	if g == null:
		return
	var h: int = g.start_pool(pos, Vector3.UP, radius * 0.5)
	if h < 0:
		return
	var idx: int = int(g._pool_handles[h].idx)
	# the list blood_at() reads: pools that carry blood volume
	g._pools.append({"idx": idx, "pos": pos, "r": radius, "vol": 1.0})
	g._splat_birth[idx] = g._time

func _finish() -> void:
	phase = "done"
	body.loco.v_des = Vector3.ZERO
	slips_wet = int(body.loco.slips) - slips_at_wet_start
	_check(slips_wet >= NEW_SLIPS, "wet_floor_takes_the_feet", "slips=%d" % slips_wet)
	_check(flail_seen > 0.05, "slip_raises_the_arms", "slip_t=%.2f" % flail_seen)
	_check(nan_hits == 0, "no_nan", "hits=%d" % nan_hits)
	_check(deepest < 0.25, "no_falling_through", "deepest=%.3f" % deepest)
	_check(fastest < 25.0, "no_explosion", "fastest=%.1f" % fastest)
	_check(not body.dead, "slip_is_not_lethal", "dead=%s" % str(body.dead))
	var dead := 0 if failures == 0 else 1
	print("SLIP_BENCH_RESULT failures=%d checks=%d slips_dry=%d slips_wet=%d grip_dry=%.2f grip_wet=%.2f" % [
		failures, checks, slips_clean, slips_wet, grip_dry, grip_wet])
	get_tree().quit(dead)

func _check(ok: bool, name: String, detail: String) -> void:
	checks += 1
	if ok:
		print("SLIP_BENCH PASS %s %s" % [name, detail])
	else:
		failures += 1
		print("SLIP_BENCH FAIL %s %s" % [name, detail])
